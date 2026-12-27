-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Icon files: the plugin's icons, KOReader's, the user's and the active pack's.
local utils = require("common/core/utils")
---@class ZenIconUtils
local M = {}

-- The plugin's own icons, "<root>/icons/"; read per call, so a spec can swap the root.
---@return string?
function M.pluginDir()
    local root = require("common/core/plugin_root")
    return type(root) == "string" and root .. "/icons/" or nil
end

-- KOReader's stock icons.
---@return string
function M.stockDir()
    return require("libs/libkoreader-lfs").currentdir() .. "/resources/icons/mdlight/"
end

local OPTICAL_ICON_SCALES = {
    zenfm = 1.25,
    zenpm = 1.25,
    zen_ui = 1.25,
}

-- Logo scaling only: pack replacements render at normal size.
---@param name? string
---@param path? string
---@return number
function M.iconOpticalScale(name, path)
    if type(name) ~= "string" then return 1 end
    if path and package.loaded["common/ui/icons/icon_packs"]
            and package.loaded["common/ui/icons/icon_packs"].isPackIcon(path) then return 1 end
    local filename = name:match("([^/]+)$") or name
    local stem = filename:gsub("%.[^.]+$", "")
    return OPTICAL_ICON_SCALES[stem] or 1
end

--- Resolve an icon name to an absolute file path (checks .svg then .png).
---@param icons_dir? string ending with "/"
---@param name string without extension
---@return string?
function M.resolveLocalIcon(icons_dir, name)
    if not icons_dir or not name then return nil end
    local lfs = require("libs/libkoreader-lfs")
    for _i, ext in ipairs({ ".svg", ".png" }) do
        local p = icons_dir .. name .. ext
        if lfs.attributes(p, "mode") == "file" then return p end
    end
    return nil
end

--- Absolute path (with trailing slash) to KOReader's user icons directory.
---@return string?
function M.getUserIconsDir()
    local ok, DataStorage = pcall(require, "datastorage")
    if not ok or not DataStorage then return nil end
    return DataStorage:getDataDir() .. "/icons/"
end

--- Copy the selected default-tab icon into KOReader's user icons dir.
--- Existing user icons are left untouched so a user's override always wins.
---@param plugin_icons_dir? string ending with "/"
---@param navbar? ZenConfig.Navbar
---@return boolean
function M.copyDefaultCustomTabIcon(plugin_icons_dir, navbar)
    if type(navbar) ~= "table" or type(navbar.default_tab) ~= "string" then
        return false
    end

    local icon_name = navbar.default_tab == "folder" and navbar.folder_icon or nil
    if type(navbar.custom_tabs) == "table" then
        for _i, tab in ipairs(navbar.custom_tabs) do
            if type(tab) == "table" and tab.id == navbar.default_tab then
                icon_name = tab.icon
                break
            end
        end
    end
    if type(icon_name) ~= "string" or not icon_name:match("^[%w._-]+$") then
        return false
    end

    local ok, lfs = pcall(require, "libs/libkoreader-lfs")
    local user_dir = M.getUserIconsDir()
    if not ok or not lfs or not user_dir then return false end
    if M.resolveLocalIcon(user_dir, icon_name) then return true end

    local source
    if plugin_icons_dir then
        source = M.resolveLocalIcon(plugin_icons_dir, icon_name)
    end
    if not source then
        source = M.resolveLocalIcon(M.stockDir(), icon_name)
    end
    if not source then return false end

    local parent_dir = user_dir:sub(1, -2)
    if lfs.attributes(parent_dir, "mode") ~= "directory" and not lfs.mkdir(parent_dir) then
        return false
    end
    local ext = source:match("(%.[^./]+)$") or ".svg"
    local ok_copy, ffiutil = pcall(require, "ffi/util")
    if not ok_copy or not ffiutil then return false end
    return ffiutil.copyFile(source, user_dir .. icon_name .. ext) == true
end

local _custom_icons_enabled
---@return boolean
function M.isCustomIconsEnabled()
    if _custom_icons_enabled ~= nil then return _custom_icons_enabled end
    _custom_icons_enabled = false
    pcall(function()
        local ConfigManager = require("config/manager")
        local cfg = ConfigManager.get() or ConfigManager.load()
        if cfg and cfg.features and cfg.features.custom_icons_enabled == true then
            _custom_icons_enabled = true
        end
    end)
    return _custom_icons_enabled
end

--- Resolve an icon from the active pack or loose icons, then Zen and KOReader icons.
---@param plugin_icons_dir? string ending with "/"
---@param name string without extension, or an absolute path (a plugin's own icon)
---@return string?
function M.resolveIcon(plugin_icons_dir, name)
    if not plugin_icons_dir or not name then return nil end
    if name:sub(1, 1) == "/" then return name end
    return require("common/ui/icons/icon_packs").resolve(name, plugin_icons_dir)
end

-- Plugin version + icon list hash; changes after install/update or icon list edits.
local function plugin_icons_stamp(icons_dir, icons)
    local ok, meta = pcall(dofile, icons_dir .. "../_meta.lua")
    local entries = {}
    for name, filename in pairs(icons) do entries[#entries + 1] = name .. "=" .. filename end
    table.sort(entries)
    local text, hash = table.concat(entries, ","), 5381
    for i = 1, #text do hash = (hash * 33 + text:byte(i)) % 4294967296 end
    return (ok and type(meta) == "table" and tostring(meta.version) or "?") .. ":" .. hash, entries[1]
end

--- Register plugin icons so short names resolve via IconWidget at runtime.
--- Optionally copies files to the user icons dir for cold-start resolution.
---
---@param icons_dir string ending with "/"
---@param icons table<string, string> icon name -> file name in icons_dir
---@param copy_to_user_dir? boolean also copy files to DataStorage icons dir
function M.registerPluginIcons(icons_dir, icons, copy_to_user_dir)
    if not icons_dir or type(icons) ~= "table" then return end
    pcall(function()
        local lfs = require("libs/libkoreader-lfs")
        local user_icons_dir = M.isCustomIconsEnabled() and M.getUserIconsDir() or nil
        local settings = rawget(_G, "G_reader_settings")
        -- Skip the per-icon copy and stat pass when this version already ran and a sentinel copy exists.
        local stamp, sentinel, current
        if copy_to_user_dir and settings then
            stamp, sentinel = plugin_icons_stamp(icons_dir, icons)
            local name, filename = (sentinel or ""):match("^(.-)=(.*)$")
            local dst = name and M.getUserIconsDir()
                and M.getUserIconsDir() .. name .. (filename:match("%.[^%.]+$") or ".svg")
            current = settings:readSetting("zen_ui_plugin_icons_stamp") == stamp
                and dst and lfs.attributes(dst, "mode") == "file"
        end

        if copy_to_user_dir and not current then
            pcall(function()
                local DataStorage = require("datastorage")
                local ffiutil = require("ffi/util")
                local dest_icons_dir = DataStorage:getDataDir() .. "/icons"
                if lfs.attributes(dest_icons_dir, "mode") ~= "directory" then
                    lfs.mkdir(dest_icons_dir)
                end
                for name, filename in pairs(icons) do
                    -- Use icon short-name as dest so ICONS_DIRS lookup finds it by name
                    local ext = filename:match("%.[^%.]+$") or ".svg"
                    local dst = dest_icons_dir .. "/" .. name .. ext
                    if lfs.attributes(dst, "mode") ~= "file" then
                        local src = icons_dir .. filename
                        if lfs.attributes(src, "mode") == "file" then
                            ffiutil.copyFile(src, dst)
                        end
                    end
                end
                if stamp then settings:saveSetting("zen_ui_plugin_icons_stamp", stamp) end
            end)
        end

        -- Inject into IconWidget's runtime upvalue caches
        local iw = require("ui/widget/iconwidget")
        local iw_init = rawget(iw, "init")
        if type(iw_init) ~= "function" then return end
        local icons_path, icons_dirs
        for i = 1, 64 do
            local uname, uval = debug.getupvalue(iw_init, i)
            if uname == nil then break end
            if uname == "ICONS_PATH" and type(uval) == "table" then
                icons_path = uval
            elseif uname == "ICONS_DIRS" and type(uval) == "table" then
                icons_dirs = uval
            end
            if icons_path and icons_dirs then break end
        end
        -- Ensure user icons dir is in ICONS_DIRS (may have been absent at widget load time)
        if icons_dirs and copy_to_user_dir then
            pcall(function()
                local DataStorage = require("datastorage")
                local user_dir = DataStorage:getDataDir() .. "/icons"
                local found = false
                for _i, d in ipairs(icons_dirs) do
                    if d == user_dir then found = true; break end
                end
                if not found then table.insert(icons_dirs, 1, user_dir) end
            end)
        end
        if not icons_path then return end
        for name, filename in pairs(icons) do
            if not icons_path[name] then
                local user_p = user_icons_dir and M.resolveLocalIcon(user_icons_dir, name) or nil
                if user_p then
                    icons_path[name] = user_p
                else
                    local p = icons_dir .. filename
                    if current or lfs.attributes(p, "mode") == "file" then
                        icons_path[name] = p
                    end
                end
            end
        end
    end)
end

--- Override built-in KOReader icons by name at runtime (does not modify disk).
---@param overrides table<string, string> icon name -> absolute replacement path
---@param prefer_user_icon? boolean false keeps loose user icons from taking precedence
function M.overrideIcons(overrides, prefer_user_icon)
    local lfs = require("libs/libkoreader-lfs")
    local user_icons_dir = prefer_user_icon ~= false and M.isCustomIconsEnabled()
        and M.getUserIconsDir() or nil
    local valid = {}
    for name, path in pairs(overrides) do
        local user_p = user_icons_dir and M.resolveLocalIcon(user_icons_dir, name) or nil
        local chosen = user_p or path
        if lfs.attributes(chosen, "mode") == "file" then
            valid[name] = chosen
        end
    end
    if not next(valid) then return end

    local iw = require("ui/widget/iconwidget")
    local orig_init = iw.init
    function iw:init()
        orig_init(self)
        if valid[self.icon] then
            self.file = valid[self.icon]
        end
    end
end

-- Plugin icons the pickers leave out: variants of the ZenOS logo.
M.PICKER_EXCLUDED = { zen_ui_light = true, zen_ui_update = true }

--- Return a canonical UI label without changing compatibility icon IDs.
---@param name string
---@return string
function M.getIconDisplayName(name)
    return name == "zen_ui" and "ZenOS" or name:match("^/.*/([^/]+)%.%w+$") or name
end

--- Build the combined {name, file} icon list for the icon picker.
--- Sources are ordered by the active pack resolution precedence.
---@param excluded? table<string, boolean> skipped in the plugin group
---@return {name: string, file: string}[]
function M.getIconPickerList(excluded)
    local ok, lfs = pcall(require, "libs/libkoreader-lfs")
    if not ok or not lfs then return {} end
    local plugin_root = require("common/core/plugin_root")
    if type(plugin_root) ~= "string" then plugin_root = nil end
    local seen = {}
    local all  = {}
    local function addDir(dir, filter, allow)
        if not dir then return end
        dir = dir:match("^(.*[^/])/*$") or dir  -- strip trailing slash
        if lfs.attributes(dir, "mode") ~= "directory" then return end
        local entries = {}
        for f in lfs.dir(dir) do
            if f:sub(1, 1) ~= "." and f:match("%.svg$") and not f:match("%.bak%.svg$") then
                local name = f:sub(1, -5)
                if not seen[name] and (not filter or not filter[name])
                        and (not allow or allow(name)) then
                    entries[#entries + 1] = { name = name, file = dir .. "/" .. f }
                end
            end
        end
        table.sort(entries, function(a, b) return a.name < b.name end)
        for _i, item in ipairs(entries) do
            seen[item.name] = true
            all[#all + 1] = item
        end
    end
    local icon_packs = require("common/ui/icons/icon_packs")
    local dirs = icon_packs.getPickerDirectories(plugin_root)
    local active_pack_dir = icon_packs.getActivePackDirectory()
    for _i, dir in ipairs(dirs) do
        addDir(
            dir,
            dir == (plugin_root and plugin_root .. "/icons") and excluded or nil,
            dir == active_pack_dir and icon_packs.isPackPickerIconAllowed or nil)
    end
    return all
end

--- Suggest an icon from the picker directories. A preferred icon is accepted by
--- filename only when that name exists in those directories.
---@param label? string
---@param strip_zen_prefix? boolean
---@param preferred? string icon name or file path
---@param fallback? string
---@return string
function M.suggestIcon(label, strip_zen_prefix, preferred, fallback)
    local text = type(label) == "string" and label or ""
    if strip_zen_prefix then text = utils.stripZenPrefix(text) end
    local needle = text:lower():gsub("[^%w]", "")
    if #needle < 3 then return fallback or "lightning" end
    local best, best_score
    local tokens = {}
    for token in text:lower():gmatch("[%w]+") do
        if #token >= 3 then tokens[#tokens + 1] = token end
    end
    local preferred_name
    if type(preferred) == "string" then
        local filename = preferred:match("([^/\\]+)$") or preferred
        preferred_name = filename:match("^(.*)%.[Ss][Vv][Gg]$")
            or filename:match("^(.*)%.[Pp][Nn][Gg]$")
            or filename:match("^[%w._-]+$") and filename
    end
    local picker_items = M.getIconPickerList()
    if preferred_name then
        for _i, item in ipairs(picker_items) do
            if item.name == preferred_name then return item.name end
        end
    end
    for _i, item in ipairs(picker_items) do
        local name = item.name:lower():gsub("[^%w]", "")
        local score
        if name == needle then
            score = 3
        elseif name:find(needle, 1, true) then
            score = 2
        elseif needle:find(name, 1, true) then
            score = 1
        end
        if not score then
            local token_score
            for _j, token in ipairs(tokens) do
                if name:find(token, 1, true) and (not token_score or #token > token_score) then
                    token_score = #token
                end
            end
            score = token_score and token_score / 100 or nil
        end
        if score and (not best_score or score > best_score) then
            best, best_score = item.name, score
        end
    end
    return best or fallback or "lightning"
end

return M
