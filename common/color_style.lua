-- Vivid colors: the color panel's own kernel-side boost, per device.
local Device = require("device")
local UIManager = require("ui/uimanager")
local lfs = require("libs/libkoreader-lfs")

local M = {
    -- Kindle: the stock Color Style setting writes one of these table paths to the cfa module.
    clut_param = "/sys/module/cfa/parameters/clut",
    clut_standard = "/etc/clut/clut_standard.bin.gz",
    clut_vivid = "/etc/clut/clut_vibrant.bin.gz",
    clut_stash = "/tmp/zenos-cfa-clut", -- table loaded before ZenOS changed it; like the param, gone on reboot
}

local function is_file(path)
    return lfs.attributes(path, "mode") == "file"
end

local function read_line(path)
    local file = io.open(path, "r")
    if not file then return nil end
    local line = file:read("*l")
    file:close()
    return line ~= "" and line or nil
end

local function write_line(path, line)
    local file = io.open(path, "w")
    if not file then return false end
    local written = file:write(line, "\n")
    return file:close() == true and written ~= nil
end

local function load_table(path)
    if read_line(M.clut_param) == path then return true end
    return is_file(path) and write_line(M.clut_param, path) and read_line(M.clut_param) == path
end

local kindle = {}

function kindle.supported()
    return Device.isKindle and Device:isKindle()
        and is_file(M.clut_param) and is_file(M.clut_standard) and is_file(M.clut_vivid)
end

function kindle.get(config)
    return type(config.kindle) == "table" and config.kindle.vivid_colors == true
end

local function apply_kindle(on)
    local original = read_line(M.clut_stash)
    if not original then
        original = read_line(M.clut_param)
        if not (original and write_line(M.clut_stash, original)) then return false end
    end
    -- The stock setting may already be Vivid: off still means standard while KOReader runs.
    return load_table(on and M.clut_vivid or original ~= M.clut_vivid and original or M.clut_standard)
end

function kindle.set(config, on)
    if not apply_kindle(on) then return false end
    if type(config.kindle) ~= "table" then config.kindle = {} end
    config.kindle.vivid_colors = on
    return true
end

function kindle.init(config)
    apply_kindle(kindle.get(config))
    local orig_exit = Device.exit
    Device.exit = function(self, ...)
        -- The table is kernel state: hand the stock UI back the one it had.
        local original = read_line(M.clut_stash)
        if original and load_table(original) then os.remove(M.clut_stash) end
        return orig_exit(self, ...)
    end
end

local kobo = { dither = true } -- G2 only rides on the color waveforms, which need a dithered refresh

-- Declared by the Kobo framebuffer's own header; nil where KOReader lacks it.
local function cfa_g2()
    local ok, flag = pcall(function() return require("ffi").C.HWTCON_FLAG_CFA_EINK_G2 end)
    return ok and flag or nil
end

function kobo.supported()
    return Device.isKobo and Device:isKobo()
        and Device.hasKaleidoWfm and Device:hasKaleidoWfm()
        and Device.screen.CFA_PROCESSING_FLAG ~= nil and cfa_g2() ~= nil
end

function kobo.get()
    return not G_reader_settings:isTrue("no_cfa_post_processing")
end

function kobo.set(_config, on)
    -- KOReader's own key, so its developer option agrees and it applies the choice at startup.
    if on then
        G_reader_settings:delSetting("no_cfa_post_processing")
    else
        G_reader_settings:saveSetting("no_cfa_post_processing", true)
    end
    Device.screen.CFA_PROCESSING_FLAG = on and cfa_g2() or 0
    return true
end

local backend

local function get_backend()
    if backend == nil then
        backend = kindle.supported() and kindle or kobo.supported() and kobo or false
    end
    return backend
end

function M.isSupported()
    return get_backend() ~= false
end

function M.isVivid(config)
    local b = get_backend()
    return b and b.get(config) or false
end

function M.setVivid(config, on)
    local b = get_backend()
    if not (b and b.set(config, on)) then return false end
    UIManager:setDirty("all", "full", nil, b.dither)
    return true
end

function M.init(config)
    local b = get_backend()
    if b and b.init then b.init(config) end
end

return M
