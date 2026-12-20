-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

---@class ZenBrandMigration
local M = {}

M.LEGACY_PLUGIN_DIR = "zen_ui.koplugin"
M.PLUGIN_DIR = "zenos.koplugin"
M.LEGACY_PLUGIN_ID = "zen_ui"
M.PLUGIN_ID = "zenos"
M.LEGACY_SETTINGS_DIR = "Zen UI"
M.SETTINGS_DIR = "ZenOS"

local GLOBAL_SETTINGS_KEYS = {
    "zen_ui_config",
    "zen_ui_folder_sort",
    "zen_ui_folder_display_mode",
    "zen_ui_just_updated",
    "zen_ui_last_update_check",
    "zen_ui_update_available",
    "zen_ui_latest_version",
    "zen_ui_update_dl_url",
    "zen_ui_update_sha256",
    "zen_ui_update_channel",
    "zen_ui_update_auto_check",
    "zen_tags_global_collate",
    "zen_tags_global_reverse",
    "zen_authors_reverse",
    "zen_series_reverse",
    "zen_page_browser_layout",
    "uniform_cover_ratio",
    "opds_default_url",
}
local GLOBAL_SETTINGS_PATTERNS = {
    "^zen_tags_global_.+",
    "^zen_.+_display_mode$",
    "^zen_.+_detail_collate_.+$",
    "^zen_.+_detail_reverse_.+$",
}
local USERPATCH_PATTERNS = {
    "^%d+%-zen.*%-suppress%-startup%-alerts%.lua$",
    "^%d+%-zen[%-_]ui[%-_].*%.lua$",
    "^%d+%-zenos[%-_].*%.lua$",
}
local BRAND_MIGRATION_MARKER = "zenos_brand_migration_v1"
local PRESERVED_LEGACY_MARKER = ".zenos-preserved-legacy"
local ROOT_GUARD_KEY = "__ZENOS_PLUGIN_ROOT_GUARD"
local _prepared -- startup's prepareSettings result

-- Copying and rewriting live apart, loaded only when a migration is pending.
local function migrator()
    return require("common/core/brand_migration/migrator")
end


local function trim_trailing_slashes(path)
    if type(path) ~= "string" then return nil end
    if path == "/" then return path end
    return (path:gsub("/+$", ""))
end

local function join(parent, child)
    parent = trim_trailing_slashes(parent)
    if not parent or parent == "" then return child end
    return parent .. "/" .. child
end

local function dirname(path)
    return type(path) == "string" and path:match("^(.*)/[^/]+$") or nil
end

local function basename(path)
    return type(path) == "string" and path:match("([^/]+)$") or nil
end

local function get_lfs(options)
    if options and options.lfs then return options.lfs end
    local ok, lfs = pcall(require, "libs/libkoreader-lfs")
    return ok and lfs or nil
end

local function get_mode(lfs, path)
    if not lfs or type(lfs.attributes) ~= "function" then return nil end
    local ok, mode = pcall(lfs.attributes, path, "mode")
    return ok and mode or nil
end

local function get_entry_mode(lfs, path)
    if lfs and type(lfs.symlinkattributes) == "function" then
        local ok, mode = pcall(lfs.symlinkattributes, path, "mode")
        if ok then return mode end
    end
    return get_mode(lfs, path)
end

local function is_directory_entry(lfs, path, entry_mode)
    entry_mode = entry_mode or get_entry_mode(lfs, path)
    return entry_mode == "directory"
        or (entry_mode == "link" and get_mode(lfs, path) == "directory")
end

local function normalize_path(path)
    if type(path) ~= "string" then return nil end
    path = path:gsub("\\", "/")
    local drive = path:match("^(%a:)/")
    local absolute = path:sub(1, 1) == "/" or drive ~= nil
    if drive then path = path:sub(4) end
    local parts = {}
    for part in path:gmatch("[^/]+") do
        if part == ".." then
            if #parts > 0 and parts[#parts] ~= ".." then
                table.remove(parts)
            elseif not absolute then
                parts[#parts + 1] = part
            end
        elseif part ~= "." and part ~= "" then
            parts[#parts + 1] = part
        end
    end
    local prefix = drive and (drive .. "/") or (absolute and "/" or "")
    local normalized = prefix .. table.concat(parts, "/")
    return normalized ~= "" and normalized or (absolute and prefix or ".")
end

local function absolute_path(path, lfs)
    path = trim_trailing_slashes(path)
    if not path or path == "" then return nil end
    path = path:gsub("\\", "/")
    if path:sub(1, 1) ~= "/" and not path:match("^%a:/")
            and lfs and type(lfs.currentdir) == "function" then
        local ok, cwd = pcall(lfs.currentdir)
        if ok and type(cwd) == "string" and cwd ~= "" then
            path = join(cwd, path)
        end
    end
    return normalize_path(path)
end

local function is_exact_settings_alias(lfs, legacy_root, root)
    if get_entry_mode(lfs, legacy_root) ~= "link"
            or not is_directory_entry(lfs, legacy_root, "link")
            or not is_directory_entry(lfs, root) then
        return false
    end
    local ok, target = pcall(lfs.symlinkattributes, legacy_root, "target")
    if not ok or type(target) ~= "string" or target == "" then return false end
    target = target:gsub("\\", "/")
    if target:sub(1, 1) ~= "/" and not target:match("^%a:/") then
        target = join(dirname(legacy_root), target)
    end
    return normalize_path(target) == normalize_path(root)
end

local function is_empty_directory(lfs, path)
    if get_entry_mode(lfs, path) ~= "directory" then return false end
    local ok, iterator, state = pcall(lfs.dir, path)
    if not ok or type(iterator) ~= "function" then return false end
    for entry in iterator, state do
        if entry ~= "." and entry ~= ".." then return false end
    end
    return true
end

local function rename_path(from_path, to_path, options)
    local rename = options and options.rename or os.rename
    local ok, result, err = pcall(rename, from_path, to_path)
    if not ok then return false, result end
    if result then return true end
    return false, err
end

local function log(level, ...)
    -- lint: allow logger runs before zen_logger is installed, and in the inert legacy package
    local ok, logger = pcall(require, "logger")
    local writer = ok and logger and logger[level]
    if type(writer) == "function" then
        writer("ZenOS: [migration]", ...)
    end
end

local function settings_parent_path(options)
    options = options or {}
    if options.settings_dir then return trim_trailing_slashes(options.settings_dir) end
    local data_storage = options.data_storage
    if not data_storage then
        local ok, loaded = pcall(require, "datastorage")
        if ok then data_storage = loaded end
    end
    if not data_storage then return nil end
    local ok_settings, settings_dir = pcall(data_storage.getSettingsDir, data_storage)
    if not ok_settings then return nil end
    return trim_trailing_slashes(settings_dir)
end

local function data_dir_path(options)
    options = options or {}
    if options.data_dir then return trim_trailing_slashes(options.data_dir) end
    local data_storage = options.data_storage
    if not data_storage then
        local ok, loaded = pcall(require, "datastorage")
        if ok then data_storage = loaded end
    end
    if not data_storage or type(data_storage.getDataDir) ~= "function" then return nil end
    local ok_data, data_dir = pcall(data_storage.getDataDir, data_storage)
    return ok_data and trim_trailing_slashes(data_dir) or nil
end

local function source_root(main_source, lfs)
    local source = main_source
    if type(source) ~= "string" or source == "" then
        source = debug.getinfo(2, "S").source or ""
    end
    if source:sub(1, 1) == "@" then source = source:sub(2) end
    local root = source:match("^(.*)/main%.lua$")
    if not root then return nil end
    if root:sub(1, 1) ~= "/" and lfs and type(lfs.currentdir) == "function" then
        local ok, cwd = pcall(lfs.currentdir)
        if ok and type(cwd) == "string" and cwd ~= "" then
            root = join(cwd, root)
        end
    end
    return trim_trailing_slashes(root)
end

local function remove_tree(path, lfs)
    local mode = get_entry_mode(lfs, path)
    if mode == "file" or mode == "link" then
        pcall(os.remove, path)
        return
    end
    if mode ~= "directory" then return end
    local ok_dir, iterator, state = pcall(lfs.dir, path)
    if ok_dir and type(iterator) == "function" then
        for entry in iterator, state do
            if entry ~= "." and entry ~= ".." then
                remove_tree(join(path, entry), lfs)
            end
        end
    end
    pcall(lfs.rmdir, path)
end

local function preserved_legacy_marker_path(root)
    return join(root, PRESERVED_LEGACY_MARKER)
end

local function has_preserved_legacy_marker(lfs, root)
    return get_mode(lfs, preserved_legacy_marker_path(root)) == "file"
end

local function mark_legacy_settings_preserved(root)
    local file = io.open(preserved_legacy_marker_path(root), "wb")
    if not file then return false end
    local written = file:write("v1\n")
    local closed = file:close()
    return written ~= nil and closed ~= nil
end

-- Copy the complete settings tree before any LuaSettings file is opened.
-- The untouched Zen UI tree remains a rollback snapshot; only the ZenOS copy
-- is migrated.
---@param settings_parent? string
---@param options? table
---@return table
function M.prepareSettings(settings_parent, options)
    options = options or {}
    local lfs = get_lfs(options)
    settings_parent = trim_trailing_slashes(settings_parent)
    local legacy_root = join(settings_parent, M.LEGACY_SETTINGS_DIR)
    local root = join(settings_parent, M.SETTINGS_DIR)
    local legacy_mode = get_entry_mode(lfs, legacy_root)
    local root_mode = get_entry_mode(lfs, root)
    local legacy_is_directory = is_directory_entry(lfs, legacy_root, legacy_mode)
    local root_is_directory = is_directory_entry(lfs, root, root_mode)

    if is_exact_settings_alias(lfs, legacy_root, root) then
        return {
            ok = true,
            status = "current",
            root = root,
            legacy_root = legacy_root,
            legacy_alias = true,
        }
    end

    if legacy_mode and not legacy_is_directory then
        return {
            ok = false,
            status = "legacy_settings_invalid",
            root = root,
            legacy_root = legacy_root,
        }
    end
    if root_mode and not root_is_directory then
        return {
            ok = false,
            status = "settings_destination_invalid",
            root = legacy_is_directory and legacy_root or root,
            legacy_root = legacy_root,
        }
    end
    if legacy_is_directory and root_is_directory then
        if is_empty_directory(lfs, root) then
            local removed = pcall(lfs.rmdir, root)
            root_mode = get_entry_mode(lfs, root)
            root_is_directory = is_directory_entry(lfs, root, root_mode)
            if not removed or root_mode ~= nil then
                return {
                    ok = false,
                    status = "settings_destination_remove_failed",
                    root = legacy_root,
                    legacy_root = legacy_root,
                }
            end
        elseif is_empty_directory(lfs, legacy_root) then
            pcall(lfs.rmdir, legacy_root)
            if get_entry_mode(lfs, legacy_root) == nil then
                return {
                    ok = true,
                    status = "current",
                    root = root,
                    legacy_root = legacy_root,
                }
            end
        end
        if root_is_directory then
            if has_preserved_legacy_marker(lfs, root) then
                return {
                    ok = true,
                    status = "current",
                    root = root,
                    legacy_root = legacy_root,
                    legacy_preserved = true,
                }
            end
            return {
                ok = false,
                status = "settings_conflict",
                root = root,
                legacy_root = legacy_root,
            }
        end
    end
    if not legacy_is_directory then
        return {
            ok = true,
            status = root_is_directory and "current" or "absent",
            root = root,
            legacy_root = legacy_root,
        }
    end

    return migrator().copySettings(legacy_root, root, lfs, options)
end

-- One-shot reuse of startup's prepareSettings result by the preset store.
---@param settings_parent? string
---@return table?
function M.preparedSettings(settings_parent)
    local prepared = _prepared
    _prepared = nil
    if prepared and prepared.parent == trim_trailing_slashes(settings_parent) then
        return prepared.settings
    end
end

---@param options? table
---@return boolean
function M.removeSettings(options)
    options = options or {}
    local lfs = get_lfs(options)
    local settings_parent = settings_parent_path(options)
    if not lfs or not settings_parent then return false end
    remove_tree(join(settings_parent, M.SETTINGS_DIR), lfs)
    remove_tree(join(settings_parent, M.LEGACY_SETTINGS_DIR), lfs)
    return true
end

local function deeply_equal(left, right, seen)
    if left == right then return true end
    if type(left) ~= "table" or type(right) ~= "table" then return false end
    seen = seen or {}
    if seen[left] then return seen[left] == right end
    seen[left] = right
    for key, value in pairs(left) do
        if not deeply_equal(value, right[key], seen) then return false end
    end
    for key in pairs(right) do
        if left[key] == nil then return false end
    end
    return true
end

---@param value table
---@param old_root? string
---@param new_root? string
---@param replacements? table<string, string>
---@return boolean
function M.rewriteTablePaths(value, old_root, new_root, replacements)
    return migrator().rewriteTablePaths(value, old_root, new_root, replacements)
end

---@param config? table
---@return boolean
function M.markConfigMigrationComplete(config)
    if type(config) ~= "table" then return false end
    if type(config._meta) ~= "table" then config._meta = {} end
    if config._meta[BRAND_MIGRATION_MARKER] == true then return false end
    config._meta[BRAND_MIGRATION_MARKER] = true
    return true
end

---@param config? table
---@return boolean
function M.isConfigMigrationComplete(config)
    local meta = type(config) == "table" and config._meta or nil
    return type(meta) == "table" and meta[BRAND_MIGRATION_MARKER] == true
end

local function migrate_disabled_data(data)
    local disabled = type(data) == "table" and data.plugins_disabled or nil
    if type(disabled) ~= "table" or disabled[M.LEGACY_PLUGIN_ID] == nil then
        return false, false
    end
    if disabled[M.PLUGIN_ID] == nil then
        disabled[M.PLUGIN_ID] = disabled[M.LEGACY_PLUGIN_ID]
    end
    disabled[M.LEGACY_PLUGIN_ID] = nil
    return true, disabled[M.PLUGIN_ID] == true
end

local function flush_settings(settings, prevent_backup)
    if type(settings) ~= "table" then return false end
    if type(settings.flush) ~= "function" then return settings.file == nil end
    if prevent_backup then settings.backup = function() return false end end
    local ok, result = pcall(settings.flush, settings)
    if not ok or result == false then return false end
    if type(settings.file) ~= "string" or settings.file == "" then return true end
    local ok_read, persisted = pcall(dofile, settings.file)
    return ok_read and deeply_equal(persisted, settings.data)
end

---@param options? table
---@return boolean
function M.deletePluginSettings(options)
    options = options or {}
    M.removeSettings(options)

    local g_settings = options.g_settings
    if g_settings == nil then g_settings = rawget(_G, "G_reader_settings") end
    if type(g_settings) == "table" and type(g_settings.delSetting) == "function" then
        local owned_keys = {}
        for _i, key in ipairs(GLOBAL_SETTINGS_KEYS) do
            owned_keys[key] = true
        end

        local setting_keys = {}
        if type(g_settings.pairs) == "function" then
            local ok, iterator, state, first_key = pcall(
                g_settings.pairs, g_settings)
            if ok and type(iterator) == "function" then
                local key = first_key
                while true do
                    local ok_next, next_key = pcall(iterator, state, key)
                    if not ok_next or next_key == nil then break end
                    if type(next_key) == "string" then setting_keys[next_key] = true end
                    key = next_key
                end
            end
        end
        for _i, field in ipairs({ "data", "settings", "_data" }) do
            local values = rawget(g_settings, field)
            if type(values) == "table" then
                for key in pairs(values) do
                    if type(key) == "string" then setting_keys[key] = true end
                end
            end
        end
        for key in pairs(g_settings) do
            if type(key) == "string" then setting_keys[key] = true end
        end
        for key in pairs(setting_keys) do
            for _i, pattern in ipairs(GLOBAL_SETTINGS_PATTERNS) do
                if key:match(pattern) then
                    owned_keys[key] = true
                    break
                end
            end
        end

        local sorted_keys = {}
        for key in pairs(owned_keys) do sorted_keys[#sorted_keys + 1] = key end
        table.sort(sorted_keys)
        for _i, key in ipairs(sorted_keys) do
            pcall(g_settings.delSetting, g_settings, key)
        end
        flush_settings(g_settings)
    end

    local lfs = get_lfs(options)
    local data_dir = data_dir_path(options)
    local patches_dir = data_dir and join(data_dir, "patches") or nil
    if lfs and patches_dir and get_mode(lfs, patches_dir) == "directory" then
        local ok_dir, iterator, state = pcall(lfs.dir, patches_dir)
        if ok_dir and type(iterator) == "function" then
            for entry in iterator, state do
                local matches = false
                for _i, pattern in ipairs(USERPATCH_PATTERNS) do
                    if entry:match(pattern) then
                        matches = true
                        break
                    end
                end
                local fullpath = matches and join(patches_dir, entry) or nil
                local mode = fullpath and get_entry_mode(lfs, fullpath) or nil
                if mode == "file" or mode == "link" then
                    pcall(os.remove, fullpath)
                end
            end
        end
    end

    -- Rebuildable caches kept outside the ZenOS settings tree.
    if lfs then
        local settings_parent = settings_parent_path(options)
        if settings_parent then
            for _i, suffix in ipairs({ "", "-wal", "-shm", "-journal" }) do
                remove_tree(join(settings_parent, "docprops_cache.sqlite" .. suffix), lfs)
            end
        end
        if data_dir then remove_tree(join(data_dir, "cache/zen-opds-covers"), lfs) end
    end
    return true
end

---@param settings_parent? string
---@param legacy_plugin_root string
---@param current_plugin_root string
---@param options? table
---@return boolean
---@return boolean
---@return string
function M.ensureLegacySettingsSnapshot(settings_parent, legacy_plugin_root,
        current_plugin_root, options)
    options = options or {}
    local lfs = get_lfs(options)
    settings_parent = trim_trailing_slashes(settings_parent)
    if not lfs or not settings_parent then return false, false, "unavailable" end

    local legacy_root = join(settings_parent, M.LEGACY_SETTINGS_DIR)
    local root = join(settings_parent, M.SETTINGS_DIR)
    local legacy_mode = get_entry_mode(lfs, legacy_root)
    if legacy_mode == "directory"
            or (legacy_mode == "link"
                and not is_exact_settings_alias(lfs, legacy_root, root)) then
        if not has_preserved_legacy_marker(lfs, root)
                and not mark_legacy_settings_preserved(root) then
            return false, false, "marker_failed"
        end
        return true, false, "preserved"
    end
    if legacy_mode == nil then return true, false, "absent" end
    if not is_exact_settings_alias(lfs, legacy_root, root) then
        return false, false, "legacy_settings_invalid"
    end
    return migrator().materializeSnapshot(settings_parent, legacy_root, root, legacy_plugin_root,
        current_plugin_root, lfs, options)
end

-- config.lua is parsed once per boot and handed to ConfigManager's first open.
local _boot_config -- { path, stamp, class, settings }

local function file_stamp(lfs, path)
    if not lfs or type(lfs.attributes) ~= "function" then return nil end
    local ok, attr = pcall(lfs.attributes, path)
    if ok and type(attr) == "table" and attr.mode == "file" then
        return attr.size .. ":" .. tostring(attr.modification)
    end
end

local function open_boot_config(path, LuaSettings, lfs)
    local stamp = file_stamp(lfs, path)
    if not stamp then return nil end
    local cached = _boot_config
    if cached and cached.path == path and cached.stamp == stamp
            and cached.class == LuaSettings then
        return cached.settings
    end
    local ok, settings = pcall(LuaSettings.open, LuaSettings, path)
    if not ok or type(settings) ~= "table" then return nil end
    _boot_config = { path = path, stamp = stamp, class = LuaSettings, settings = settings }
    return settings
end

local function config_store(settings_root, options)
    local LuaSettings = options and options.lua_settings
    if not LuaSettings then
        local ok, loaded = pcall(require, "luasettings")
        if ok then LuaSettings = loaded end
    end
    if not LuaSettings or type(LuaSettings.open) ~= "function" then return nil end
    return open_boot_config(join(settings_root, "config.lua"), LuaSettings, get_lfs(options))
end

-- Read-only view of config.lua's data, shared with the boot-time parse.
---@param path string
---@return table?
function M.readConfigData(path)
    local ok, LuaSettings = pcall(require, "luasettings")
    if not ok or type(LuaSettings) ~= "table" then return nil end
    local settings = open_boot_config(path, LuaSettings, get_lfs())
    return settings and type(settings.data) == "table" and settings.data or nil
end

-- One-shot handoff of the boot-time parse to its long-lived (mutating) owner.
---@param path string
---@return table?
function M.takeConfigSettings(path)
    local cached = _boot_config
    _boot_config = nil
    if cached and cached.path == path
            and cached.class == package.loaded["luasettings"]
            and cached.stamp == file_stamp(get_lfs(), path) then
        return cached.settings
    end
end

local function migration_marked(settings_root, options)
    local settings = config_store(settings_root, options)
    local meta = settings and type(settings.data) == "table"
        and settings.data._meta or nil
    return type(meta) == "table" and meta[BRAND_MIGRATION_MARKER] == true
end

---@param settings_root string
---@param old_root string
---@param new_root string
---@param options? table
---@return boolean
---@return integer
---@return boolean
function M.rewritePersistedPaths(settings_root, old_root, new_root, options)
    options = options or {}
    if not options.force and migration_marked(settings_root, options) then
        return false, 0, true
    end
    _boot_config = nil -- config.lua is rewritten through separate handles
    local global_changed, files_changed, saved = migrator().rewritePersistedPaths(
        settings_root, old_root, new_root, options)
    _boot_config = nil
    return global_changed, files_changed, saved
end

local function transfer_disabled_key(g_settings)
    if type(g_settings) ~= "table" then return false, false, true end
    if type(g_settings.readSetting) ~= "function" then
        return false, false, false
    end
    local ok_read, disabled = pcall(
        g_settings.readSetting, g_settings, "plugins_disabled")
    if not ok_read then return false, false, false end
    if type(disabled) ~= "table" then return false, false, true end
    local changed, disabled_value = migrate_disabled_data({
        plugins_disabled = disabled,
    })
    if not changed then return false, false, true end
    local saved = type(g_settings.data) == "table"
    if type(g_settings.saveSetting) == "function" then
        local ok_save, save_result = pcall(
            g_settings.saveSetting, g_settings, "plugins_disabled", disabled)
        saved = ok_save and save_result ~= false
    end
    local flushed = flush_settings(g_settings)
    return true, disabled_value, saved and flushed
end

---@param plugin ZenPlugin
---@param options? table
---@return boolean
---@return boolean
function M.installLegacyRuntimeAliases(plugin, options)
    if type(plugin) ~= "table" then return false, false end
    options = options or {}
    local plugin_loader = options.plugin_loader
    if plugin_loader == nil then
        local ok, loaded = pcall(require, "pluginloader")
        if ok then plugin_loader = loaded end
    end

    local loader_aliased = false
    local loaded_plugins = type(plugin_loader) == "table"
        and plugin_loader.loaded_plugins or nil
    if type(loaded_plugins) == "table" then
        local legacy = loaded_plugins[M.LEGACY_PLUGIN_ID]
        local current = loaded_plugins[M.PLUGIN_ID]
        if (current == nil or current == plugin)
                and (legacy == nil or legacy == current or legacy == plugin) then
            loaded_plugins[M.LEGACY_PLUGIN_ID] = plugin
            loader_aliased = true
        end
    end

    local ui_aliased = false
    if type(plugin.ui) == "table" then
        local legacy = rawget(plugin.ui, M.LEGACY_PLUGIN_ID)
        if legacy == nil or legacy == plugin then
            rawset(plugin.ui, M.LEGACY_PLUGIN_ID, plugin)
            ui_aliased = true
        end
    end
    return loader_aliased, ui_aliased
end

local function add_brand_root(roots, root, lfs)
    root = trim_trailing_slashes(root)
    if type(root) == "string" then root = root:gsub("\\", "/") end
    local plugin_dir = basename(root)
    if plugin_dir ~= M.LEGACY_PLUGIN_DIR and plugin_dir ~= M.PLUGIN_DIR then
        return false
    end
    local normalized = absolute_path(root, lfs)
    if not normalized or get_mode(lfs, normalized) ~= "directory" then
        return false
    end
    roots[normalized] = plugin_dir
    return true
end

local function add_lookup_path(paths, seen, path, lfs)
    local normalized = absolute_path(path, lfs)
    if normalized and not seen[normalized]
            and get_mode(lfs, normalized) == "directory" then
        seen[normalized] = true
        paths[#paths + 1] = normalized
    end
end

local function fallback_lookup_paths(plugin_root, options, lfs)
    local paths = {}
    local seen = {}
    add_lookup_path(paths, seen, dirname(plugin_root), lfs)
    add_lookup_path(paths, seen, options.default_plugin_path or "plugins", lfs)

    local g_settings = options.g_settings
    if g_settings == nil then g_settings = rawget(_G, "G_reader_settings") end
    local extra_paths
    if type(g_settings) == "table" and type(g_settings.readSetting) == "function" then
        local ok, value = pcall(
            g_settings.readSetting, g_settings, "extra_plugin_paths")
        if ok then extra_paths = value end
    end
    if type(extra_paths) == "string" then extra_paths = { extra_paths } end
    if type(extra_paths) == "table" then
        for _i, path in ipairs(extra_paths) do
            add_lookup_path(paths, seen, path, lfs)
        end
    elseif extra_paths == nil then
        local data_dir = data_dir_path(options)
        if data_dir and data_dir ~= "." then
            add_lookup_path(paths, seen, join(data_dir, "plugins"), lfs)
        end
    end
    return paths
end

-- Probes PluginLoader's lookup paths for both brand dirs; cheaper than _discover().
local function discovered_root_conflict(plugin_root, options, lfs)
    local roots = {}
    add_brand_root(roots, plugin_root, lfs)
    for _i, lookup_path in ipairs(
            fallback_lookup_paths(plugin_root, options, lfs)) do
        for _j, plugin_dir in ipairs({ M.LEGACY_PLUGIN_DIR, M.PLUGIN_DIR }) do
            add_brand_root(roots, join(lookup_path, plugin_dir), lfs)
        end
    end

    local conflict_paths = {}
    for root in pairs(roots) do conflict_paths[#conflict_paths + 1] = root end
    if #conflict_paths < 2 then return nil end
    table.sort(conflict_paths)
    return conflict_paths
end

local function registered_root_conflict(plugin_root, plugin_dir)
    local roots = rawget(_G, ROOT_GUARD_KEY)
    if type(roots) ~= "table" then
        roots = {}
        rawset(_G, ROOT_GUARD_KEY, roots)
    end
    if plugin_root then roots[plugin_root] = plugin_dir or true end

    local conflict_paths = {}
    for root in pairs(roots) do
        conflict_paths[#conflict_paths + 1] = root
    end
    if #conflict_paths < 2 then return nil end
    table.sort(conflict_paths)
    return conflict_paths
end

local function as_plugin_conflict(result, conflict_paths)
    local conflict = {}
    for key, value in pairs(result or {}) do conflict[key] = value end
    conflict.proceed = false
    conflict.inert = true
    conflict.pending = nil
    conflict.restart = nil
    conflict.status = "plugin_conflict"
    conflict.conflict_paths = conflict_paths
    return conflict
end

---@param result table
---@return table
function M.checkRootConflict(result)
    if type(result) ~= "table" or not result.source_plugin_root then return result end
    local paths = registered_root_conflict(
        result.source_plugin_root, result.plugin_dir)
    return paths and as_plugin_conflict(result, paths) or result
end

local function as_state_save_failure(result, disabled_saved, paths_saved)
    result.proceed = false
    result.inert = true
    result.pending = nil
    result.restart = nil
    result.status = "migration_save_failed"
    result.disabled_state_saved = disabled_saved
    result.persisted_paths_saved = paths_saved
    log("warn", "persisted migration state could not be saved")
    return result
end

local function as_snapshot_failure(result)
    result.proceed = false
    result.inert = true
    result.pending = nil
    result.restart = nil
    result.status = "settings_snapshot_failed"
    log("warn", "legacy settings snapshot could not be saved:",
        result.legacy_settings_snapshot_status or "unknown")
    return result
end

local function preserve_legacy_settings_snapshot(result, settings_parent,
        legacy_root, new_root, options)
    result.snapshot_attempted = true
    local saved, materialized, status = M.ensureLegacySettingsSnapshot(
        settings_parent, legacy_root, new_root, options)
    result.legacy_settings_snapshot_saved = saved
    result.legacy_settings_snapshot_materialized = materialized
    result.legacy_settings_preserved = status == "preserved"
        or status == "materialized"
    result.legacy_settings_snapshot_created = result.settings
        and result.settings.copied == true
    result.legacy_settings_snapshot_status = status
    return saved
end

---@param main_source? string
---@param options? table
---@return table
function M.startup(main_source, options)
    options = options or {}
    local lfs = get_lfs(options)
    local root = options.plugin_root or source_root(main_source, lfs)
    local settings_parent = settings_parent_path(options)
    local result = {
        proceed = true,
        status = "unmanaged",
        plugin_root = root,
    }
    if not root or not settings_parent then return result end

    local development_root = os.getenv and os.getenv("ZEN_UI_ROOT") or nil
    if development_root and trim_trailing_slashes(development_root) == root then
        result.status = "development"
        return result
    end

    local plugin_dir = basename(root)
    if plugin_dir ~= M.LEGACY_PLUGIN_DIR and plugin_dir ~= M.PLUGIN_DIR then
        return result
    end
    local plugin_parent = dirname(root)

    local legacy_root = join(plugin_parent, M.LEGACY_PLUGIN_DIR)
    local new_root = join(plugin_parent, M.PLUGIN_DIR)
    result.legacy_plugin_root = legacy_root
    result.plugin_root = new_root
    result.source_plugin_root = root
    result.settings_parent = settings_parent
    result.plugin_dir = plugin_dir

    if not lfs then
        result.proceed = false
        result.inert = true
        result.status = "filesystem_unavailable"
        return result
    end
    local discovered_paths = discovered_root_conflict(root, options, lfs)
    if discovered_paths then
        log("warn", "multiple plugin roots discovered; startup is disabled")
        return as_plugin_conflict(result, discovered_paths)
    end
    local guarded_paths = registered_root_conflict(root, plugin_dir)
    if guarded_paths then
        log("warn", "multiple plugin roots detected; startup is disabled")
        return as_plugin_conflict(result, guarded_paths)
    end

    local sibling_root = plugin_dir == M.LEGACY_PLUGIN_DIR and new_root or legacy_root
    if get_entry_mode(lfs, sibling_root) ~= nil then
        result.proceed = false
        result.inert = true
        result.status = "plugin_conflict"
        result.conflict_path = sibling_root
        log("warn", "both plugin directories exist; startup is disabled")
        return result
    end

    if plugin_dir == M.LEGACY_PLUGIN_DIR and options.defer_legacy then
        result.proceed = false
        result.inert = true
        result.pending = true
        result.status = "legacy_pending"
        result.options = options
        return result
    end

    local settings = M.prepareSettings(settings_parent, options)
    result.settings = settings
    _prepared = settings.ok and { parent = settings_parent, settings = settings } or nil
    if not settings.ok then
        result.proceed = false
        result.inert = true
        result.status = settings.status
        log("warn", "settings migration stopped:", settings.status,
            settings.error or "")
        return result
    end

    local g_settings = options.g_settings
    if g_settings == nil then g_settings = rawget(_G, "G_reader_settings") end

    if plugin_dir == M.LEGACY_PLUGIN_DIR then
        return migrator().migrateLegacyPlugin(result, settings, g_settings, options)
    end

    local disabled_transferred, disabled, disabled_saved =
        transfer_disabled_key(g_settings)
    result.disabled_state_transferred = disabled_transferred
    result.disabled_state_saved = disabled_saved
    local global_changed, files_changed, paths_saved =
        M.rewritePersistedPaths(settings.root, legacy_root, new_root, {
            force = settings.status == "migrated",
            g_settings = g_settings,
            lfs = lfs,
            lua_settings = options.lua_settings,
    })
    result.persisted_global_changed = global_changed
    result.persisted_files_changed = files_changed
    result.persisted_paths_saved = paths_saved
    if not disabled_saved or not paths_saved then
        return as_state_save_failure(result, disabled_saved, paths_saved)
    end
    if not preserve_legacy_settings_snapshot(
            result, settings_parent, legacy_root, new_root, options) then
        return as_snapshot_failure(result)
    end
    result.status = settings.status == "migrated"
        and "settings_migrated" or "current"
    if disabled then
        result.proceed = false
        result.inert = true
        result.restart = true
        result.status = "disabled_state_migrated"
    end
    return result
end

local function copy_options(options)
    local copy = {}
    for key, value in pairs(options or {}) do copy[key] = value end
    return copy
end

-- Only a migration or a failure has something to log.
local function log_result(result)
    if type(result) ~= "table" then return end
    local status = result.status
    if (status == "current" and not result.legacy_settings_snapshot_materialized)
            or status == "development" or status == "unmanaged"
            or status == "legacy_pending" then
        return
    end
    migrator().logResult(result)
end

---@param main_source? string
---@param options? table
---@return table
function M.detectStartup(main_source, options)
    local detection_options = copy_options(options)
    detection_options.defer_legacy = true
    local result = M.startup(main_source, detection_options)
    if not result.pending then log_result(result) end
    return result
end

---@param result table
---@param options? table
---@return table
function M.performPending(result, options)
    if type(result) ~= "table" or not result.pending then return result end
    migrator() -- before the plugin folder is renamed away from package.path
    local perform_options = copy_options(result.options)
    for key, value in pairs(options or {}) do perform_options[key] = value end
    perform_options.defer_legacy = false
    perform_options.plugin_root = result.source_plugin_root
    perform_options.settings_dir = result.settings_parent
    local completed = M.startup(nil, perform_options)
    log_result(completed)
    return completed
end

---@param result? table
function M.notify(result)
    if type(result) == "table" and result.inert then migrator().notify(result) end
end

-- For the migrator only.
M._shared = {
    join = join, get_lfs = get_lfs, get_mode = get_mode, get_entry_mode = get_entry_mode, log = log,
    is_directory_entry = is_directory_entry, rename_path = rename_path, remove_tree = remove_tree,
    deeply_equal = deeply_equal, flush_settings = flush_settings, migrate_disabled_data = migrate_disabled_data,
    config_store = config_store, transfer_disabled_key = transfer_disabled_key,
    preserved_legacy_marker_path = preserved_legacy_marker_path,
    has_preserved_legacy_marker = has_preserved_legacy_marker,
    mark_legacy_settings_preserved = mark_legacy_settings_preserved,
    preserve_legacy_settings_snapshot = preserve_legacy_settings_snapshot,
    as_state_save_failure = as_state_save_failure, as_snapshot_failure = as_snapshot_failure,
}

return M
