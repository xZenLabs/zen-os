-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

local DataStorage = require("datastorage")
local lfs = require("libs/libkoreader-lfs")
local BrandMigration = require("common/core/brand_migration")

local settings_parent = DataStorage:getSettingsDir()
local settings_migration = BrandMigration.preparedSettings(settings_parent)
    or BrandMigration.prepareSettings(settings_parent, { lfs = lfs })
local ROOT_DIR = settings_migration.root

-- Resolve and, when needed, rename the complete settings tree before opening
-- any individual LuaSettings file.
local LuaSettings = require("luasettings")
local util = require("util")

---@class ZenPresetStore
local M = {}
local _store_cache = {} -- kind -> { mtime, size, data }; avoids re-parsing on hot reads

local VALID_KINDS = {
    home = true,
    stats = true,
    reader = true,
    screensaver = true,
}

local function ensure_dir(path)
    if lfs.attributes(path, "mode") == "directory" then return true end
    return lfs.mkdir(path) == true or lfs.attributes(path, "mode") == "directory"
end

local root_ready = false
local function ensure_root_dir()
    root_ready = root_ready or ensure_dir(ROOT_DIR)
    return ROOT_DIR
end

local function normalize_kind(kind)
    if VALID_KINDS[kind] then return kind end
end

local function kind_path(kind)
    kind = normalize_kind(kind)
    if not kind then return nil end
    return ensure_root_dir() .. "/" .. kind .. ".lua"
end

local function file_exists(path)
    return lfs.attributes(path, "mode") == "file"
end

local function empty_store()
    return {
        settings = {},
        presets = {},
        active_preset = nil,
        version = 1,
    }
end

local function is_valid_store(data)
    return type(data) == "table" and type(data.settings) == "table"
        and type(data.presets) == "table" and type(data.version) == "number"
end

local function normalize_store(data)
    if type(data) ~= "table" then data = {} end
    if type(data.settings) ~= "table" then data.settings = {} end
    if type(data.presets) ~= "table" then data.presets = {} end
    if type(data.active_preset) ~= "string" or data.active_preset == "" then
        data.active_preset = nil
    end
    if type(data.version) ~= "number" then data.version = 1 end
    return data
end

local function open_store(kind)
    local path = kind_path(kind)
    if not path then return nil end
    return LuaSettings:open(path)
end

-- Shared parsed store; callers must not mutate it.
local function read_store(kind)
    local path = kind_path(kind)
    if not path then return nil end
    local attr = lfs.attributes(path)
    local cached = _store_cache[kind]
    if cached and attr and cached.mtime == attr.modification and cached.size == attr.size then
        return cached.data, cached.valid
    end
    local raw = LuaSettings:open(path).data
    local valid = is_valid_store(raw)
    local data = normalize_store(raw)
    _store_cache[kind] = attr and {
        mtime = attr.modification, size = attr.size, data = data, valid = valid,
    } or nil
    return data, valid
end

---@return string
function M.rootDir()
    return ensure_root_dir()
end

---@param kind string
---@return string?
function M.kindPath(kind)
    return kind_path(kind)
end

---@param kind string
---@return table
function M.loadStore(kind)
    local data = read_store(kind)
    if not data then return empty_store() end
    return util.tableDeepCopy(data)
end

---@param kind string
---@param data table
---@return boolean
function M.saveStore(kind, data)
    local settings = open_store(kind)
    if not settings then return false end
    settings.data = normalize_store(data)
    settings:flush()
    _store_cache[kind] = nil
    return true
end

-- Private copy of the settings only; presets stay in the shared parse.
---@param kind string
---@return table
function M.getSettings(kind)
    local data = read_store(kind)
    return data and util.tableDeepCopy(data.settings) or {}
end

-- initial_settings may be a table or a function building it on demand.
---@param kind string
---@param initial_settings? table|fun(): table
---@return boolean
function M.ensureStore(kind, initial_settings)
    local path = kind_path(kind)
    if not path then return false end

    local exists = file_exists(path)
    -- Steady state: validate via the shared parse (seeds the read cache).
    if exists and select(2, read_store(kind)) then return false end

    local settings = LuaSettings:open(path)
    local store = normalize_store(settings.data)
    if not exists then
        if type(initial_settings) == "function" then initial_settings = initial_settings() end
        if type(initial_settings) == "table" then store.settings = initial_settings end
    end
    settings.data = store
    settings:flush()
    _store_cache[kind] = nil
    return true
end

local function put_settings(kind, store, settings_data)
    local previous = store.settings
    store.settings = type(settings_data) == "table" and settings_data or {}
    if kind == "reader" and store.settings.page_browser_layout == nil then
        local layout = type(previous) == "table" and previous.page_browser_layout
        if layout == "single" or layout == "carousel" or layout == "grid" then
            store.settings.page_browser_layout = layout
        end
    end
end

local function put_preset(store, name, preset)
    local copy = {}
    for key, value in pairs(preset) do
        if key ~= "_filename" then copy[key] = value end
    end
    copy.name = name
    store.presets[name] = copy
end

---@param kind string
---@param settings_data table
---@return boolean
function M.saveSettings(kind, settings_data)
    local store = M.loadStore(kind)
    put_settings(kind, store, settings_data)
    return M.saveStore(kind, store)
end

---@param kind string
---@return string?
function M.getActivePreset(kind)
    local data = read_store(kind)
    return data and data.active_preset
end

---@param kind string
---@param name? string
---@return boolean
function M.setActivePreset(kind, name)
    local store = M.loadStore(kind)
    store.active_preset = type(name) == "string" and name ~= "" and name or nil
    return M.saveStore(kind, store)
end

---@param kind string
---@return table[]
function M.list(kind)
    local store = M.loadStore(kind)
    local out = {}
    for name, preset in pairs(store.presets) do
        if type(preset) == "table" then
            if type(preset.name) ~= "string" or preset.name == "" then
                preset.name = tostring(name)
            end
            out[#out + 1] = preset
        end
    end
    table.sort(out, function(a, b)
        return tostring(a.name):lower() < tostring(b.name):lower()
    end)
    return out
end

---@param kind string
---@param name string
---@return table?
function M.find(kind, name)
    if type(name) ~= "string" then return nil end
    local preset = M.loadStore(kind).presets[name]
    if type(preset) == "table" then
        if type(preset.name) ~= "string" or preset.name == "" then preset.name = name end
        return preset
    end
end

---@param kind string
---@param name string
---@param preset table
---@return boolean
function M.save(kind, name, preset)
    if type(preset) ~= "table" then return false end
    name = tostring(name or ""):match("^%s*(.-)%s*$") or ""
    if name == "" then return false end

    local store = M.loadStore(kind)
    put_preset(store, name, preset)
    return M.saveStore(kind, store)
end

-- save, saveSettings and setActivePreset for one preset, in one write.
---@param kind string
---@param preset table
---@return boolean
function M.saveActive(kind, preset)
    local store = M.loadStore(kind)
    put_preset(store, preset.name, preset)
    put_settings(kind, store, preset)
    store.active_preset = preset.name
    return M.saveStore(kind, store)
end

---@param kind string
---@param name string
---@return boolean
function M.delete(kind, name)
    if type(name) ~= "string" then return false end
    local store = M.loadStore(kind)
    store.presets[name] = nil
    if store.active_preset == name then store.active_preset = nil end
    return M.saveStore(kind, store)
end

return M
