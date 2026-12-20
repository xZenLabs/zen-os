-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Other plugins and user patches, as the crash-loop guard sees them (ARCHITECTURE.md > Recovery).
local lfs = require("libs/libkoreader-lfs")

---@alias ZenThirdPartyItem {kind: "plugin"|"patch", name: string}

---@class ZenThirdParty
local M = {}
M.GUARD = "zenos-crash-guard.lua" -- ZenOS's own patch (common/core/crash_marker), never third party

-- ZenOS under either name, and the emulator tests' driver.
local OWN = { zenos = true, zen_ui = true, zen_ui_test_driver = true }
-- Off only when named: ZenPM is how the user repairs what a loop turned off.
local KEEP = { zenpm = true }
-- KOReader 2026.03's stock plugins, for versions without PluginLoader's own list.
local STOCK = {}
for name in ([[archiveviewer autodim autostandby autosuspend autoturn autowarmth batterystat bookshortcuts calibre
        cloudstorage coverbrowser coverimage docsettingtweak exporter externalkeyboard gestures hello hotkeys
        httpinspector japanese keepalive kosync movetoarchive newsdownloader opds perceptionexpander profiles
        qrclipboard readtimer SSH statistics systemstat terminal texteditor timesync vocabbuilder wallabag]]):gmatch("%S+") do
    STOCK[name] = true
end
-- Patch priorities run before the first frame: early_once, early and late.
local START_PATCH = "^[012]%d*%-.*%.lua$"

local stock -- KOReader's BUILTIN_PLUGINS (2026.07+), else STOCK

local function is_stock(name)
    if not stock then
        stock = STOCK
        local discover = require("pluginloader")._discover
        for i = 1, type(discover) == "function" and math.huge or 0 do
            local key, value = debug.getupvalue(discover, i)
            if not key then break end
            if key == "BUILTIN_PLUGINS" and type(value) == "table" then stock = value break end
        end
    end
    return stock[name] == true
end

local function patch_dir()
    return require("datastorage"):getDataDir() .. "/patches"
end
M.patchDir = patch_dir

local function own_patch(name)
    return name:sub(-#M.GUARD) == M.GUARD
end

local function patches_on()
    local userpatch = require("userpatch")
    return type(userpatch.arePatchesDisabled) ~= "function" or not userpatch.arePatchesDisabled()
end

local function disabled_plugins()
    local list = G_reader_settings:readSetting("plugins_disabled")
    return type(list) == "table" and list or {}
end

---Every installed plugin folder across KOReader's lookup paths, by name.
---@return table<string, string> name to its folder
function M.installedPlugins()
    local paths = { "plugins" }
    local extra = G_reader_settings:readSetting("extra_plugin_paths")
    if type(extra) == "string" then extra = { extra } end
    if type(extra) == "table" then
        for _i, path in ipairs(extra) do paths[#paths + 1] = path end
    end
    local found = {}
    for _i, path in ipairs(paths) do
        if type(path) == "string" then
            path = path:gsub("/+$", "")
            pcall(function()
                for entry in lfs.dir(path) do
                    local name = entry:match("^(.+)%.koplugin$")
                    local dir = path .. "/" .. entry
                    if name and not found[name] and lfs.attributes(dir, "mode") == "directory" then
                        found[name] = dir
                    end
                end
            end)
        end
    end
    return found
end

---The third-party plugin or patch a Lua source path belongs to; `false` for ZenOS's own code, nil
---for KOReader's.
---@param source string? a debug.getinfo source
---@return ZenThirdPartyItem|false|nil
function M.owner(source)
    if type(source) ~= "string" then return nil end
    local plugin = source:match("([^/]+)%.koplugin/")
    if plugin then
        if OWN[plugin] then return false end
        if is_stock(plugin) then return nil end
        return { kind = "plugin", name = plugin }
    end
    local patch = source:match("/patches/([^/]+%.lua)$")
    if patch and own_patch(patch) then return false end
    local path = patch and patch_dir() .. "/" .. patch
    -- Still blamed once turned off: what it patched stays for the rest of that process.
    if path and (lfs.attributes(path, "mode") == "file" or lfs.attributes(path .. ".disabled", "mode") == "file") then
        return { kind = "patch", name = patch }
    end
end

---The innermost third-party frame on the stack, unless ZenOS's own code is nearer the error.
---@param level integer the first stack level to look at, as the caller counts them
---@return ZenThirdPartyItem?
function M.onStack(level)
    level = level + 1
    while true do
        local info = debug.getinfo(level, "S")
        if not info then return nil end
        local owner = M.owner(info.source)
        if owner ~= nil then return owner or nil end
        level = level + 1
    end
end

---Third-party plugins and start-up patches that are on.
---@param kind? "plugin"|"patch" only these
---@return ZenThirdPartyItem[]
function M.enabled(kind)
    local items = {}
    if kind ~= "patch" and G_reader_settings:nilOrFalse("plugins_disable_external") then
        local off = disabled_plugins()
        for name in pairs(M.installedPlugins()) do
            if not OWN[name] and not KEEP[name] and not is_stock(name) and not off[name] then
                items[#items + 1] = { kind = "plugin", name = name }
            end
        end
    end
    if kind ~= "plugin" and patches_on() then
        pcall(function()
            for entry in lfs.dir(patch_dir()) do
                if entry:match(START_PATCH) and not own_patch(entry) then
                    items[#items + 1] = { kind = "patch", name = entry }
                end
            end
        end)
    end
    table.sort(items, function(a, b) return a.kind .. a.name < b.kind .. b.name end)
    return items
end

---Turns items off the way KOReader's Plugin and Patch management do. Only those that were on.
---Patches only before KOReader's settings load, as the guard patch does.
---@param items ZenThirdPartyItem[]
---@return ZenThirdPartyItem[] turned_off
function M.turnOff(items)
    local done, off, changed = {}, nil, false
    for _i, item in ipairs(items) do
        if item.kind == "plugin" then
            off = off or disabled_plugins()
            if not off[item.name] and not OWN[item.name] then
                off[item.name] = true
                changed = true
                done[#done + 1] = item
            end
        else
            local path = patch_dir() .. "/" .. item.name
            if not own_patch(item.name) and lfs.attributes(path, "mode") == "file"
                    and os.rename(path, path .. ".disabled") then
                done[#done + 1] = item
            end
        end
    end
    if changed then
        G_reader_settings:saveSetting("plugins_disabled", off)
        G_reader_settings:flush()
    end
    return done
end

return M
