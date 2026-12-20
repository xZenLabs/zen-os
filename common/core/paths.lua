-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Path helpers: compare and gate on home_dir through these, not inline /sdcard substitutions.

---@class ZenPaths
local M = {}

-- Android's /sdcard symlink as /storage/emulated/0, so prefix comparisons match whichever form
-- KOReader or the SQLite cache stored.
---@generic T: string?
---@param p T
---@return T
function M.normPath(p)
    if not p then return p end
    return (p:gsub("^/sdcard/", "/storage/emulated/0/")
             :gsub("^/sdcard$",  "/storage/emulated/0"))
end

-- A folder's real path without trailing slashes, for per-folder settings keys.
---@param path? string
---@return string?
function M.folderKey(path)
    if type(path) ~= "string" then return nil end
    local real_path = require("ffi/util").realpath(path) or path
    real_path = real_path:gsub("/+$", "")
    return M.normPath(real_path ~= "" and real_path or "/")
end

local function normalize_dir(d)
    if type(d) ~= "string" or d == "" then return nil end
    return M.normPath(d:gsub("/*$", ""))
end

---@return string?
function M.getConfiguredHomeDir()
    local g = rawget(_G, "G_reader_settings")
    local d = g and g:readSetting("home_dir")
    return normalize_dir(d)
end

-- Match KOReader's effective home-folder resolution: prefer the configured
-- home_dir, then fall back to the device's default storage root.
---@return string?
function M.getHomeDir()
    local configured = M.getConfiguredHomeDir()
    if configured then return configured end
    local ok_device, Device = pcall(require, "device")
    return normalize_dir(ok_device and Device and Device.home_dir)
end

-- KOReader's Move to archive root: browsed like the library, but kept out of Home, stats and scans.
-- Cached by mtime/size: navbar calls this on every folder change.
local archive_cache = {}
---@return string?
function M.getArchiveDir()
    local ok_storage, DataStorage = pcall(require, "datastorage")
    if not ok_storage or not DataStorage then return nil end
    local path = DataStorage:getSettingsDir() .. "/move_to_archive_settings.lua"
    local ok_lfs, lfs = pcall(require, "libs/libkoreader-lfs")
    local attr = ok_lfs and lfs.attributes(path) or nil
    local stamp = attr and (attr.modification .. ":" .. attr.size) or "missing"
    if archive_cache.path == path and archive_cache.stamp == stamp then return archive_cache.dir end
    local dir
    if attr then
        local ok_settings, archive_settings = pcall(dofile, path)
        dir = ok_settings and type(archive_settings) == "table" and archive_settings.archive_dir_path or nil
    end
    dir = type(dir) == "string" and dir ~= "" and M.normPath(dir:gsub("/*$", "")) or nil
    archive_cache = { path = path, stamp = stamp, dir = dir }
    return dir
end

---@param path? string
---@return boolean
function M.isUnsafeFlatViewRoot(path)
    if type(path) ~= "string" then return false end
    local norm = M.normPath(path:gsub("/*$", ""))
    return norm == "/mnt/us"
        or norm == "/mnt/base-us"
        or norm == "/storage/emulated/0"
end

---@return boolean
function M.hasUnsafeFlatViewHomeRoot()
    if M.isUnsafeFlatViewRoot(M.getHomeDir()) then return true end

    local zen_cfg = require("config/manager").get()
    local extra = type(zen_cfg) == "table" and zen_cfg.additional_home_dirs
    if type(extra) == "table" then
        for _i, dir in ipairs(extra) do
            if M.isUnsafeFlatViewRoot(dir) then return true end
        end
    end
    return false
end

-- Returns true if path is exactly one of the configured home roots
-- (primary or additional), not merely below one.
---@param path? string
---@return boolean
function M.isHomeRoot(path)
    if not path then return false end
    local norm = M.normPath(path:gsub("/$", ""))

    local home = M.getHomeDir()
    if home and norm == home then return true end

    local zen_cfg = require("config/manager").get()
    local extra = type(zen_cfg) == "table" and zen_cfg.additional_home_dirs
    if type(extra) == "table" then
        for _i, dir in ipairs(extra) do
            local d = M.normPath(dir:gsub("/*$", ""))
            if d ~= "" and norm == d then return true end
        end
    end
    return false
end

-- Exactly the primary home_dir: additional home dirs get per-folder sort and display like any folder.
---@param path? string
---@return boolean
function M.isPrimaryHomeRoot(path)
    if not path then return false end
    local norm = M.normPath(path:gsub("/$", ""))
    local home = M.getHomeDir()
    return home ~= nil and norm == home
end

---@param path? string
---@return boolean
function M.isArchiveRoot(path)
    if not path then return false end
    local archive = M.getArchiveDir()
    return archive ~= nil and M.normPath(path:gsub("/*$", "")) == archive
end

-- At or under home_dir or an additional home dir; both sides normalized.
---@param path? string
---@return boolean
function M.isInHomeDir(path)
    if not path then return false end
    local norm = M.normPath(path:gsub("/$", ""))

    local home = M.getHomeDir()
    if home and (norm == home or norm:sub(1, #home + 1) == home .. "/") then
        return true
    end

    local zen_cfg = require("config/manager").get()
    local extra = type(zen_cfg) == "table" and zen_cfg.additional_home_dirs
    if type(extra) == "table" then
        for _i, dir in ipairs(extra) do
            local d = M.normPath(dir:gsub("/*$", ""))
            if d ~= "" and (norm == d or norm:sub(1, #d + 1) == d .. "/") then
                return true
            end
        end
    end

    return false
end

-- Browser presentation scope: normal library roots plus the external archive
-- configured by KOReader's Move to archive plugin.
---@param path? string
---@return boolean
function M.isInThemedDir(path)
    if M.isInHomeDir(path) then return true end
    if not path then return false end
    local norm = M.normPath(path:gsub("/+$", ""))
    local archive = M.getArchiveDir()
    return archive ~= nil
        and (norm == archive or norm:sub(1, #archive + 1) == archive .. "/")
end

---@return string "off", "zen" or "on"
function M.getHomeLockMode()
    local cfg = require("config/manager").get()
    local browser_cfg = type(cfg) == "table" and cfg.browser_hide_up_folder
    local mode = type(browser_cfg) == "table" and browser_cfg.lock_home_folder
    if mode == "off" or mode == "zen" or mode == "on" then
        return mode
    end
    return "zen"
end

---@return boolean
function M.isHomeLocked()
    local mode = M.getHomeLockMode()
    if mode == "on" then return true end
    if mode == "off" then return false end

    local cfg = require("config/manager").get()
    local features = type(cfg) == "table" and cfg.features
    return type(features) == "table" and features.zen_mode == true
end

return M
