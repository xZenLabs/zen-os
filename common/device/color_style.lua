-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Vivid colors: the color panel's own kernel-side boost, per device.
local Device = require("device")
local UIManager = require("ui/uimanager")
local lfs = require("libs/libkoreader-lfs")

---@class ZenColorStyle
local M = {
    stash = "/tmp/zenos-cfa-clut", -- value found before ZenOS changed it; like the kernel state, gone on reboot
    -- Kindle: the stock Color Style setting writes a color table's path to the cfa module.
    kindle = {
        param = "/sys/module/cfa/parameters/clut",
        vivid = "/etc/clut/clut_vibrant.bin.gz",
        files = true, -- values are paths that must exist
    },
    -- Kobo: the driver's default CFA mode, for refreshes that name none (KOReader names G2 on images only).
    kobo = {
        param = "/sys/class/graphics/fb0/device/cfa_mode",
        vivid = "EINK_G2",
    },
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

local backend, group -- backend is false where the device has no such setting

local function get_backend()
    if backend == nil then
        group = Device.isKindle and Device:isKindle() and "kindle"
            or Device.isKobo and Device:isKobo() and Device:hasColorScreen() and "kobo"
        local b = group and M[group]
        backend = b and is_file(b.param) and (not b.files or is_file(b.vivid)) and b or false
    end
    return backend
end

local function set_param(value)
    if read_line(backend.param) == value then return true end
    return (not backend.files or is_file(value)) and write_line(backend.param, value)
        and read_line(backend.param) == value
end

-- Off never overrides the device: it only hands back what ZenOS replaced.
local function restore()
    local original = read_line(M.stash)
    if not original then return true end
    if not set_param(original) then return false end
    os.remove(M.stash)
    return true
end

local function apply(on)
    if not on then return restore() end
    if not read_line(M.stash) then
        local original = read_line(backend.param)
        if not (original and write_line(M.stash, original)) then return false end
    end
    return set_param(backend.vivid)
end

---@return boolean
function M.isSupported()
    return get_backend() ~= false
end

---@param config ZenConfig
---@return boolean
function M.isVivid(config)
    return get_backend() and type(config[group]) == "table" and config[group].vivid_colors == true or false
end

---@param config ZenConfig
---@param on boolean
---@return boolean
function M.setVivid(config, on)
    if not (get_backend() and apply(on)) then return false end
    if type(config[group]) ~= "table" then config[group] = {} end
    config[group].vivid_colors = on
    UIManager:setDirty("all", "full")
    return true
end

local exit_wrapped

---@param config ZenConfig
function M.init(config)
    if not get_backend() then return end
    apply(M.isVivid(config))
    if exit_wrapped then return end
    exit_wrapped = true
    local orig_exit = Device.exit
    Device.exit = function(self, ...)
        restore() -- kernel state: the stock UI gets back what it had
        return orig_exit(self, ...)
    end
end

return M
