-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

local defaults = require("config/defaults")
local Migrations = require("config/migrations")
local PresetStore = require("config/preset_store")
local utils = require("common/core/utils")
local plugin_root = require("common/core/plugin_root") or ""
local BrandMigration = require("common/core/brand_migration")
local lfs = require("libs/libkoreader-lfs")
local logger = require("common/core/zen_logger").new("config/manager")

local LEGACY_KEY = "zen_ui_config"  -- legacy G_reader_settings key; cleanup only
local KEPT_BROKEN = 2 -- damaged config.lua files kept: the oldest, most likely the user's own, and the newest
-- One-time steps that write KOReader settings, presets or other stores the user already has.
local FIRST_RUN_STEPS = {
    "screensaver_backup_created", "footer_backup_created", "sort_defaults_applied", "files_per_page_defaulted",
    "tbr_collection_migrated", "kindle_launcher_added", "end_book_action_migrated", "end_book_default_applied",
    "statistics_freeze_finished_default_applied", "reader_vertical_margins_migrated",
    "reader_status_bar_space_migrated", "home_strip_titles_seeded",
}

local _zen_settings_file = nil  -- cached LuaSettings instance
local _current_config    = nil  -- in-memory cache for M.get()
local _recovery          = nil  -- { kept = path, restored = bool } once a damaged config.lua was set aside

---@class ZenConfigManager
local M = {}

local function get_settings_path()
    return PresetStore.rootDir() .. "/config.lua"
end

-- config.lua's own table: nil without a file (a fresh install), false when it is unreadable,
-- invalid, empty or not a table. LuaSettings:open would quietly take .old or {} for those.
local function read_config_file(path)
    if lfs.attributes(path, "mode") ~= "file" then return nil end
    local ok, data = pcall(dofile, path)
    return ok and type(data) == "table" and next(data) ~= nil and data or false
end

-- Out of the way of the next save, which would otherwise rotate it over a good .old.
local function set_aside(path)
    local stamp = path .. ".broken-" .. os.date("%Y%m%d-%H%M%S")
    local kept, count = stamp, 1
    while lfs.attributes(kept, "mode") do
        count = count + 1
        kept = stamp .. "-" .. count
    end
    if not os.rename(path, kept) then return path end
    local dir, name = path:match("^(.*)/([^/]+)$")
    local prefix, broken = name .. ".broken-", {}
    for entry in lfs.dir(dir) do
        if entry:sub(1, #prefix) == prefix then broken[#broken + 1] = entry end
    end
    table.sort(broken)
    for index = 2, #broken - KEPT_BROKEN + 1 do os.remove(dir .. "/" .. broken[index]) end
    return kept
end

-- The file as it was before a migration rewrote it; each migration replaces the last copy. A
-- start retrying a failed step keeps the copy from before the first try.
local function copy_aside(path, retrying)
    local target = path .. ".pre-migration"
    if retrying and read_config_file(target) then return end
    local source = io.open(path, "rb")
    if not source then return end
    local text = source:read("*a")
    source:close()
    local copy = text and io.open(target, "wb")
    if not copy then return end
    copy:write(text)
    copy:close()
end

-- Defaults for an install whose settings were lost: setup does not replay and first-run steps
-- leave the user's KOReader settings and presets alone.
local function reset_config()
    local meta = { quickstart_shown_for_version = "pre-quickstart", quickstart_completed = true }
    for _i, step in ipairs(FIRST_RUN_STEPS) do meta[step] = true end
    if plugin_root:match("/" .. BrandMigration.PLUGIN_DIR .. "$") then
        BrandMigration.markConfigMigrationComplete({ _meta = meta })
    end
    return { _meta = meta }
end

local function open_config(path)
    local LuaSettings = require("luasettings")
    local data = read_config_file(path)
    if data == nil then return LuaSettings:open(path) end -- a fresh install, or KOReader's own .old
    if data == false then
        _recovery = { kept = set_aside(path) }
        data = read_config_file(path .. ".old")
        _recovery.restored = data and true or false
        data = data or reset_config()
    end
    return LuaSettings:extend{ file = path, data = data }
end

local function open_zen_file()
    if not _zen_settings_file then
        local path = get_settings_path()
        -- Not the brand migration's parse (made only with autowarmth or mid-migration): LuaSettings:open
        -- hides a damaged file behind .old, and the next save would rotate it over that .old.
        BrandMigration.takeConfigSettings(path)
        _zen_settings_file = open_config(path)
    end
    return _zen_settings_file
end

-- Returns the stored config table and whether it came from settings.reader.lua.
local function load_raw_config()
    local f = open_zen_file()
    if type(f.data) == "table" and next(f.data) ~= nil then
        return f.data, false
    end
    local g = rawget(_G, "G_reader_settings")
    local legacy = g and g:readSetting(LEGACY_KEY)
    if type(legacy) == "table" then
        return legacy, true
    end
    return {}, false
end

local function merged_with_defaults(stored)
    local cfg = type(stored) == "table" and stored or {}
    utils.deepmerge(cfg, defaults)
    return cfg
end

-- Recover the sparse config produced when an empty table was mistaken for an
-- array and therefore received none of the defaults during a fresh ZenOS boot.
local function is_incomplete_fresh_config(stored)
    if type(stored) ~= "table"
            or not BrandMigration.isConfigMigrationComplete(stored) then
        return false
    end
    local meta = type(stored._meta) == "table" and stored._meta or {}
    local features = stored.features
    local shown = meta.quickstart_shown_for_version
    return type(features) == "table" and next(features) == nil
        and (shown == nil or shown == "pre-quickstart")
end

-- A feature's own load steps, before the first load (config/migrations).
M.register = Migrations.register

---@return ZenConfig? nil before load
function M.get()
    return _current_config
end

---@return string
function M.settingsPath()
    return get_settings_path()
end

local function load_config()
    local stored, migrated_file_config = load_raw_config()
    local recovered_fresh_config = is_incomplete_fresh_config(stored)
    if recovered_fresh_config then
        stored._meta.quickstart_shown_for_version = false
        stored._meta.quickstart_completed = false
    end
    local fresh_config = next(stored) == nil or recovered_fresh_config
    local stamp = Migrations.stamp(stored)
    local chain = Migrations.start(stamp)
    if chain.pending then copy_aside(get_settings_path(), Migrations.retrying(stored)) end
    local migrated = chain.stored(stored)
    local cfg = merged_with_defaults(stored)
    migrated = chain.loaded(cfg) or migrated
    migrated = chain.finish(cfg) or migrated
    local initialized_brand_marker = fresh_config
        and plugin_root:match("/" .. BrandMigration.PLUGIN_DIR .. "$") ~= nil
        and BrandMigration.markConfigMigrationComplete(cfg)
    local g = rawget(_G, "G_reader_settings")
    local has_legacy_config = g and g:readSetting(LEGACY_KEY) ~= nil
    if migrated or migrated_file_config or initialized_brand_marker
            or recovered_fresh_config or has_legacy_config
            -- With config.lua set aside, a crash before any save would look like a fresh install.
            or _recovery then
        local saved = M.save(cfg, has_legacy_config)
        if saved and has_legacy_config and type(g.delSetting) == "function" then
            pcall(g.delSetting, g, LEGACY_KEY)
            pcall(g.flush, g)
        end
    end
    _current_config = cfg
    return cfg
end

-- A throw here would make KOReader skip the whole plugin: start on reset defaults instead,
-- keeping the file that may have caused it.
---@return ZenConfig
function M.load()
    local ok, cfg = xpcall(load_config, debug.traceback)
    if ok then return cfg end
    logger.warn("Settings failed to load, starting on defaults", cfg)
    local path = get_settings_path()
    if lfs.attributes(path, "mode") == "file" then _recovery = { kept = set_aside(path) } end
    if _recovery then _recovery.restored = false end
    _zen_settings_file = require("luasettings"):extend{ file = path, data = {} }
    cfg = merged_with_defaults(reset_config())
    M.save(cfg)
    _current_config = cfg
    return cfg
end

-- Once: where a damaged config.lua went and whether its .old stood in, for the start-up notice.
---@return { kept: string, restored: boolean }?
function M.takeRecovery()
    local recovery = _recovery
    _recovery = nil
    return recovery
end

---@param config ZenConfig
---@param verify? boolean
---@return true?
---@return string?
function M.save(config, verify)
    local f = open_zen_file()
    f.data = config

    local ok, saved, err = pcall(function()
        if verify and type(f.file) == "string" and type(f.backup) == "function" then
            local dump = require("dump")
            local file_util = require("util")
            local serialized = dump(config, nil, true)
            local directory_updated = f:backup()
            local write_ok, write_err = file_util.writeToFile(
                serialized, f.file, true, true, directory_updated)
            if not write_ok then return nil, write_err end
            local stored, read_err = file_util.readFromFile(f.file)
            local expected = "-- " .. f.file .. "\nreturn " .. serialized .. "\n"
            if stored ~= expected then
                return nil, read_err or "settings verification failed"
            end
            return true
        end

        local result = f:flush()
        if result == false then return nil, "settings flush failed" end
        return true
    end)
    if not ok then return nil, saved --[[@as string]] end -- pcall's error, not the closure's return
    if not saved then return nil, err end
    _current_config = config
    return true
end

---@param from_path string
---@param to_path string
---@return boolean
function M.movePathSettings(from_path, to_path)
    if type(from_path) ~= "string" or type(to_path) ~= "string" then return false end

    local paths = require("common/core/paths")
    local function normalize(path)
        path = paths.normPath(path:gsub("/+$", ""))
        return path ~= "" and path or "/"
    end

    local source = normalize(from_path)
    local destination = normalize(to_path)
    if source == destination then return false end

    local cfg = M.get()
    if type(cfg) ~= "table" then cfg = M.load() end
    local changed = false

    for _i, map_name in ipairs({
        "folder_sort", "folder_display_mode", "folder_cover_paths",
    }) do
        local settings = cfg[map_name]
        if type(settings) == "table" then
            local moves = {}
            for key, value in pairs(settings) do
                if type(key) == "string" then
                    local normalized_key = normalize(key)
                    if normalized_key == source
                            or normalized_key:sub(1, #source + 1) == source .. "/" then
                        moves[#moves + 1] = {
                            from = key,
                            to = destination .. normalized_key:sub(#source + 1),
                            value = value,
                        }
                    end
                end
            end
            for _j, move in ipairs(moves) do
                settings[move.from] = nil
                if settings[move.to] == nil then
                    settings[move.to] = move.value
                end
                changed = true
            end
        end
    end

    local cover_paths = cfg.folder_cover_paths
    if type(cover_paths) == "table" then
        for _folder, slots in pairs(cover_paths) do
            if type(slots) == "table" then
                for slot, image_path in pairs(slots) do
                    if type(image_path) == "string" then
                        local normalized_path = normalize(image_path)
                        if normalized_path == source
                                or normalized_path:sub(1, #source + 1) == source .. "/" then
                            slots[slot] = destination .. normalized_path:sub(#source + 1)
                            changed = true
                        end
                    end
                end
            end
        end
    end

    if changed then return M.save(cfg, true) == true end
    return false
end

M.moveFolderPathSettings = M.movePathSettings

-- Kept for deletePluginSettings: identifies the legacy G_reader_settings key
-- so it can be cleaned up alongside the dedicated file.
---@return string
function M.key()
    return LEGACY_KEY
end

return M
