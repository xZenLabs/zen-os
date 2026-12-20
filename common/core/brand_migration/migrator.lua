-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- The parts of the brand migration that copy and rewrite: loaded only while one is pending.
local M = require("common/core/brand_migration")
local H = M._shared
local join, get_lfs, get_mode, get_entry_mode, log = H.join, H.get_lfs, H.get_mode, H.get_entry_mode, H.log
local is_directory_entry, rename_path, remove_tree = H.is_directory_entry, H.rename_path, H.remove_tree
local deeply_equal, flush_settings, migrate_disabled_data = H.deeply_equal, H.flush_settings, H.migrate_disabled_data

---@class ZenBrandMigrator
local Migrator = {}

local SETTINGS_FILES = {
    "config.lua",
    "home.lua",
    "stats.lua",
    "reader.lua",
    "screensaver.lua",
    "app_launcher.lua",
    "quote_state.lua",
    "library_item_cache.lua",
}
local READER_BRAND_VALUES = {
    ["(Zen UI) Chapter Time + %"] = "(ZenOS) Chapter Time + %",
    ["(Zen UI) Pages and %"] = "(ZenOS) Pages and %",
    ["(Zen UI) Pages + Time + %"] = "(ZenOS) Pages + Time + %",
    ["(Zen UI) Centered Pages"] = "(ZenOS) Centered Pages",
    ["(Zen UI) L/C/R: Chapter Time | Page | %"] =
        "(ZenOS) L/C/R: Chapter Time | Page | %",
    ["(Zen UI) Pages | Bar | %"] = "(ZenOS) Pages | Bar | %",
}
local READER_BUILTIN_NAMES = {}
for legacy_name, current_name in pairs(READER_BRAND_VALUES) do
    READER_BUILTIN_NAMES[legacy_name] = true
    READER_BUILTIN_NAMES[current_name] = true
end

local function diagnostic_value(value)
    if value == nil then return "n/a" end
    return tostring(value)
end

local function migration_snapshot_status(result)
    if result.legacy_settings_snapshot_materialized then return "materialized" end
    if result.legacy_settings_snapshot_created then return "created" end
    if result.legacy_settings_preserved then return "preserved" end
    if result.snapshot_attempted then return "unavailable" end
    return "not_attempted"
end

local function migration_rollback_status(result)
    if not result.settings_rollback_attempted then return "not_needed" end
    return result.settings_rollback_succeeded and "succeeded" or "failed"
end

local function migration_conflict_count(result)
    if type(result.conflict_paths) == "table" then
        return #result.conflict_paths
    end
    return result.conflict_path and 1 or 0
end

---@param result? table
local function log_migration_result(result)
    if type(result) ~= "table" then return end
    local status = result.status or "unknown"
    if result.migration_result_logged_status == status then return end
    if (status == "current" and not result.legacy_settings_snapshot_materialized)
            or status == "development" or status == "unmanaged"
            or status == "legacy_pending" then
        return
    end
    result.migration_result_logged_status = status
    local settings = type(result.settings) == "table" and result.settings or {}
    local level = (result.restart or status == "settings_migrated"
        or result.legacy_settings_snapshot_materialized)
        and "info" or "warn"
    log(level, "result",
        "status=" .. status,
        "plugin_dir=" .. diagnostic_value(result.plugin_dir),
        "plugin_renamed=" .. diagnostic_value(result.plugin_renamed),
        "settings_status=" .. diagnostic_value(settings.status),
        "settings_renamed=" .. diagnostic_value(settings.renamed),
        "settings_copied=" .. diagnostic_value(settings.copied),
        "legacy_preserved="
            .. diagnostic_value(result.legacy_settings_preserved),
        "disabled_transferred="
            .. diagnostic_value(result.disabled_state_transferred),
        "disabled_saved=" .. diagnostic_value(result.disabled_state_saved),
        "paths_saved=" .. diagnostic_value(result.persisted_paths_saved),
        "files_rewritten="
            .. diagnostic_value(result.persisted_files_changed),
        "global_rewritten="
            .. diagnostic_value(result.persisted_global_changed),
        "rollback=" .. migration_rollback_status(result),
        "snapshot=" .. migration_snapshot_status(result),
        "conflicts=" .. migration_conflict_count(result),
        "restart=" .. diagnostic_value(result.restart == true))
end

Migrator.logResult = log_migration_result

local function copy_file(from_path, to_path, options)
    if type(options.copy_file) == "function" then
        return options.copy_file(from_path, to_path)
    end
    local source, source_err = io.open(from_path, "rb")
    if not source then return false, source_err end
    local destination, destination_err = io.open(to_path, "wb")
    if not destination then
        source:close()
        return false, destination_err
    end
    local copied = true
    local copy_err
    while true do
        local chunk = source:read(64 * 1024)
        if not chunk then break end
        local ok, err = destination:write(chunk)
        if not ok then
            copied = false
            copy_err = err
            break
        end
    end
    source:close()
    local closed, close_err = destination:close()
    if not closed then
        copied = false
        copy_err = copy_err or close_err
    end
    return copied, copy_err
end

local function copy_tree(from_path, to_path, lfs, options, follow_root_link)
    local mode = get_entry_mode(lfs, from_path)
    if mode == "link" and follow_root_link
            and get_mode(lfs, from_path) == "directory" then
        mode = "directory"
    end
    if mode == "file" then return copy_file(from_path, to_path, options) end
    if mode == "link" then
        if type(lfs.link) ~= "function"
                or type(lfs.symlinkattributes) ~= "function" then
            return false, "symlink copy unavailable"
        end
        local ok_target, target = pcall(
            lfs.symlinkattributes, from_path, "target")
        if not ok_target or type(target) ~= "string" or target == "" then
            return false, "symlink target unavailable"
        end
        local ok_link, linked = pcall(lfs.link, target, to_path, true)
        return ok_link and linked == true,
            ok_link and "could not copy symlink" or linked
    end
    if mode ~= "directory" then return false, "unsupported settings entry" end
    local created = lfs.mkdir(to_path) == true
        or get_entry_mode(lfs, to_path) == "directory"
    if not created then return false, "could not create settings directory" end
    local ok_dir, iterator, state = pcall(lfs.dir, from_path)
    if not ok_dir or type(iterator) ~= "function" then
        return false, iterator
    end
    for entry in iterator, state do
        if entry ~= "." and entry ~= ".." then
            local copied, err = copy_tree(join(from_path, entry),
                join(to_path, entry), lfs, options, false)
            if not copied then return false, err end
        end
    end
    return true
end

-- prepareSettings' copy of the Zen UI tree; the untouched original stays as a rollback snapshot.
---@param legacy_root string
---@param root string
---@param lfs? table
---@param options table
---@return table
function Migrator.copySettings(legacy_root, root, lfs, options)
    local copied, err = copy_tree(legacy_root, root, lfs, options, true)
    if copied and H.mark_legacy_settings_preserved(root) then
        return {
            ok = true,
            status = "migrated",
            root = root,
            legacy_root = legacy_root,
            copied = true,
            legacy_preserved = true,
        }
    end
    remove_tree(root, lfs)
    return {
        ok = false,
        status = "settings_copy_failed",
        root = legacy_root,
        legacy_root = legacy_root,
        error = err,
    }
end

local function rewrite_string(value, old_root, new_root, replacements)
    if replacements and replacements[value] then return replacements[value], true end
    if type(old_root) == "string" and old_root ~= "" then
        if value == old_root then return new_root, true end
        local prefix = old_root .. "/"
        if value:sub(1, #prefix) == prefix then
            return new_root .. value:sub(#old_root + 1), true
        end
    end
    return value, false
end

local function unique_migrated_key(value, rewritten_key, old_key, label)
    local suffix = label or ("migrated from " .. old_key)
    local base = rewritten_key .. " (" .. suffix .. ")"
    local candidate = base
    local index = 2
    while value[candidate] ~= nil do
        candidate = base .. " " .. index
        index = index + 1
    end
    return candidate
end

local function rewrite_table(value, old_root, new_root, replacements, seen)
    if type(value) ~= "table" then return false end
    seen = seen or {}
    if seen[value] then return false end
    seen[value] = true

    local changed = false
    local key_moves = {}
    for key, item in pairs(value) do
        if type(item) == "string" then
            local rewritten, item_changed = rewrite_string(
                item, old_root, new_root, replacements)
            if item_changed then
                value[key] = rewritten
                changed = true
            end
        elseif type(item) == "table"
                and rewrite_table(item, old_root, new_root, replacements, seen) then
            changed = true
        end

        if type(key) == "string" then
            local rewritten_key, key_changed = rewrite_string(
                key, old_root, new_root, replacements)
            if key_changed and rewritten_key ~= key then
                key_moves[#key_moves + 1] = { old = key, new = rewritten_key }
            end
        end
    end
    table.sort(key_moves, function(left, right)
        if left.new == right.new then return left.old < right.old end
        return left.new < right.new
    end)
    for _i, move in ipairs(key_moves) do
        if value[move.new] == nil then
            value[move.new] = value[move.old]
            value[move.old] = nil
            changed = true
        elseif deeply_equal(value[move.old], value[move.new]) then
            value[move.old] = nil
            changed = true
        else
            local collision_key = unique_migrated_key(
                value, move.new, move.old)
            local migrated_value = value[move.old]
            value[collision_key] = migrated_value
            value[move.old] = nil
            if type(migrated_value) == "table"
                    and migrated_value.name == move.new then
                migrated_value.name = collision_key
            end
            changed = true
        end
    end
    return changed
end

---@param value table
---@param old_root? string
---@param new_root? string
---@param replacements? table<string, string>
---@return boolean
function Migrator.rewriteTablePaths(value, old_root, new_root, replacements)
    if type(old_root) ~= "string" or old_root == ""
            or type(new_root) ~= "string" or new_root == ""
            or old_root == new_root then return false end
    return rewrite_table(value, old_root, new_root, replacements)
end

local function rewrite_global_settings(g_settings, old_root, new_root,
        migrate_builtin_custom_text, prevent_backup)
    if type(g_settings) ~= "table" then return false, true end
    local changed = false
    local saved = true
    if type(g_settings.data) == "table" then
        changed = Migrator.rewriteTablePaths(g_settings.data, old_root, new_root) or changed
        local migrated_disabled = migrate_disabled_data(g_settings.data)
        changed = migrated_disabled or changed
    else
        for _i, key in ipairs({ "footer", "screensaver_document_cover" }) do
            if type(g_settings.readSetting) == "function" then
                local ok_read, value = pcall(g_settings.readSetting, g_settings, key)
                if ok_read then
                    if type(value) == "table" then
                        if Migrator.rewriteTablePaths(value, old_root, new_root) then
                            if type(g_settings.saveSetting) == "function" then
                                local ok_save, save_result = pcall(
                                    g_settings.saveSetting, g_settings, key, value)
                                saved = saved and ok_save and save_result ~= false
                            else
                                saved = false
                            end
                            changed = true
                        end
                    elseif type(value) == "string" then
                        local rewritten, value_changed = rewrite_string(
                            value, old_root, new_root)
                        if value_changed then
                            if type(g_settings.saveSetting) == "function" then
                                local ok_save, save_result = pcall(
                                    g_settings.saveSetting, g_settings, key, rewritten)
                                saved = saved and ok_save and save_result ~= false
                            else
                                saved = false
                            end
                            changed = true
                        end
                    end
                end
            end
        end
    end

    if migrate_builtin_custom_text
            and type(g_settings.readSetting) == "function" then
        local ok_read, custom_text = pcall(
            g_settings.readSetting, g_settings, "reader_footer_custom_text")
        if ok_read and custom_text == "Zen UI" then
            if type(g_settings.saveSetting) == "function" then
                local ok_save, save_result = pcall(g_settings.saveSetting,
                    g_settings, "reader_footer_custom_text", "ZenOS")
                saved = saved and ok_save and save_result ~= false
            else
                saved = false
            end
            changed = true
        end
    end
    if changed then
        local flushed = flush_settings(g_settings, prevent_backup)
        saved = saved and flushed
    end
    return changed, saved
end

local function migrate_reader_key_collisions(data)
    if type(data) ~= "table" or type(data.presets) ~= "table" then return false end
    local legacy_names = {}
    for legacy_name in pairs(READER_BRAND_VALUES) do
        legacy_names[#legacy_names + 1] = legacy_name
    end
    table.sort(legacy_names)
    local changed = false
    for _i, legacy_name in ipairs(legacy_names) do
        local current_name = READER_BRAND_VALUES[legacy_name]
        local legacy_preset = data.presets[legacy_name]
        local current_preset = data.presets[current_name]
        if legacy_preset ~= nil and current_preset ~= nil then
            local migrated_name = current_name
            if not deeply_equal(legacy_preset, current_preset) then
                migrated_name = unique_migrated_key(
                    data.presets, current_name, legacy_name, "migrated from Zen UI")
                data.presets[migrated_name] = legacy_preset
                if type(legacy_preset) == "table" then
                    legacy_preset.name = migrated_name
                    legacy_preset.builtin = false
                end
            end
            data.presets[legacy_name] = nil
            if data.active_preset == legacy_name then data.active_preset = migrated_name end
            if type(data.settings) == "table"
                    and data.settings.active_preset == legacy_name then
                data.settings.active_preset = migrated_name
            end
            changed = true
        end
    end
    return changed
end

local function rewrite_reader_builtins(data)
    if type(data) ~= "table" then return false, false end
    local active_preset = data.active_preset
    if type(data.settings) == "table" and data.settings.active_preset then
        active_preset = data.settings.active_preset
    end
    local builtin_active = READER_BUILTIN_NAMES[active_preset] == true
    local changed = false

    if type(data.presets) == "table" then
        for name, preset in pairs(data.presets) do
            local is_builtin = READER_BUILTIN_NAMES[name] == true
                or (type(preset) == "table"
                    and READER_BUILTIN_NAMES[preset.name] == true)
            if is_builtin and type(preset) == "table"
                    and preset.reader_footer_custom_text == "Zen UI" then
                preset.reader_footer_custom_text = "ZenOS"
                changed = true
            end
        end
    end
    if migrate_reader_key_collisions(data) then changed = true end
    if builtin_active and type(data.settings) == "table"
            and data.settings.reader_footer_custom_text == "Zen UI" then
        data.settings.reader_footer_custom_text = "ZenOS"
        changed = true
    end
    if rewrite_table(data, nil, nil, READER_BRAND_VALUES) then
        changed = true
    end
    return changed, builtin_active
end

local function rewrite_settings_files(settings_root, old_root, new_root, options)
    local lfs = get_lfs(options)
    local LuaSettings = options and options.lua_settings
    if not LuaSettings then
        local ok, loaded = pcall(require, "luasettings")
        if ok then LuaSettings = loaded end
    end
    if not LuaSettings or type(LuaSettings.open) ~= "function" then
        for _i, filename in ipairs(SETTINGS_FILES) do
            local path = join(settings_root, filename)
            if get_mode(lfs, path) == "file"
                    or get_mode(lfs, path .. ".old") == "file" then
                return 0, false, false, false
            end
        end
        return 0, false, false, true
    end

    local changed_count = 0
    local reader_builtin_active = false
    local reader_backup_builtin_active = false
    local saved = true
    for _i, filename in ipairs(SETTINGS_FILES) do
        local path = join(settings_root, filename)
        for backup_index = 0, 1 do
            local is_backup = backup_index == 1
            local candidate = is_backup and path .. ".old" or path
            if get_mode(lfs, candidate) == "file" then
                local ok_open, settings = pcall(
                    LuaSettings.open, LuaSettings, candidate)
                local changed = ok_open and type(settings) == "table"
                    and type(settings.data) == "table"
                    and Migrator.rewriteTablePaths(
                        settings.data, old_root, new_root,
                        options.path_replacements) or false
                if options.rewrite_brand_values ~= false
                        and filename == "reader.lua" and ok_open
                        and type(settings) == "table" then
                    local reader_changed, is_builtin_active =
                        rewrite_reader_builtins(settings.data)
                    changed = reader_changed or changed
                    if is_backup then
                        reader_backup_builtin_active = is_builtin_active
                    else
                        reader_builtin_active = is_builtin_active
                    end
                end
                if changed then
                    local ok_flush = flush_settings(settings, is_backup)
                    if ok_flush then
                        changed_count = changed_count + 1
                    else
                        saved = false
                        log("warn", "could not save migrated paths in", candidate)
                    end
                elseif not ok_open then
                    saved = false
                end
            end
            -- The live flush above may have created a new legacy .old file;
            -- inspect the backup only after processing the live file.
        end
    end
    return changed_count, reader_builtin_active,
        reader_backup_builtin_active, saved
end

local function legacy_snapshot_replacements(current_root)
    local replacements = {}
    for _i, filename in ipairs({
        "Hyperreadable-Bold.ttf",
        "Hyperreadable-Italic.ttf",
        "Hyperreadable-Regular.ttf",
        "Hyperreadable-SemiBold.ttf",
    }) do
        local relative_path = "fonts/hyperreadable/" .. filename
        replacements[join(current_root, relative_path)] = "default"
        replacements[relative_path] = "default"
    end
    return replacements
end

-- ensureLegacySettingsSnapshot for a Zen UI settings alias: turn it into a real snapshot.
---@param settings_parent string
---@param legacy_root string
---@param root string
---@param legacy_plugin_root string
---@param current_plugin_root string
---@param lfs table
---@param options table
---@return boolean
---@return boolean
---@return string
function Migrator.materializeSnapshot(settings_parent, legacy_root, root, legacy_plugin_root,
        current_plugin_root, lfs, options)
    local temp_root = join(settings_parent, M.LEGACY_SETTINGS_DIR
        .. ".zenos-snapshot-tmp")
    if get_entry_mode(lfs, temp_root) ~= nil then remove_tree(temp_root, lfs) end
    local copied, copy_err = copy_tree(root, temp_root, lfs, options, true)
    if not copied then
        remove_tree(temp_root, lfs)
        return false, false, copy_err or "copy_failed"
    end

    local rewrite_options = {}
    for key, value in pairs(options) do rewrite_options[key] = value end
    rewrite_options.path_replacements =
        legacy_snapshot_replacements(current_plugin_root)
    rewrite_options.rewrite_brand_values = false
    local saved = select(4, rewrite_settings_files(temp_root,
        current_plugin_root, legacy_plugin_root, rewrite_options))
    if not saved then
        remove_tree(temp_root, lfs)
        return false, false, "rewrite_failed"
    end
    pcall(os.remove, H.preserved_legacy_marker_path(temp_root))
    if not H.has_preserved_legacy_marker(lfs, root)
            and not H.mark_legacy_settings_preserved(root) then
        remove_tree(temp_root, lfs)
        return false, false, "marker_failed"
    end

    if not pcall(os.remove, legacy_root)
            or get_entry_mode(lfs, legacy_root) ~= nil then
        remove_tree(temp_root, lfs)
        return false, false, "alias_remove_failed"
    end
    local renamed, rename_err = rename_path(temp_root, legacy_root, options)
    if not renamed then
        if type(lfs.link) == "function" then
            pcall(lfs.link, M.SETTINGS_DIR, legacy_root, true)
        end
        remove_tree(temp_root, lfs)
        return false, false, rename_err or "snapshot_activate_failed"
    end
    return true, true, "materialized"
end

local function rewrite_global_backup(g_settings, old_root, new_root,
        migrate_builtin_custom_text, options)
    local path = type(g_settings) == "table" and g_settings.file or nil
    local lfs = get_lfs(options)
    if type(path) ~= "string" or get_mode(lfs, path .. ".old") ~= "file" then
        return false, true
    end
    local LuaSettings = options and options.lua_settings
    if not LuaSettings then
        local ok, loaded = pcall(require, "luasettings")
        if ok then LuaSettings = loaded end
    end
    if not LuaSettings or type(LuaSettings.open) ~= "function" then
        return false, false
    end
    local ok, backup = pcall(LuaSettings.open, LuaSettings, path .. ".old")
    if not ok then return false, false end
    return rewrite_global_settings(backup, old_root, new_root,
        migrate_builtin_custom_text, true)
end

local function mark_migration_complete(settings_root, options)
    local lfs = get_lfs(options)
    if get_mode(lfs, join(settings_root, "config.lua")) ~= "file" then return true end
    local settings = H.config_store(settings_root, options)
    if not settings or type(settings.data) ~= "table"
            or type(settings.flush) ~= "function" then return false end
    if next(settings.data) == nil then return true end
    if not M.markConfigMigrationComplete(settings.data) then return true end
    return flush_settings(settings)
end

---@param settings_root string
---@param old_root string
---@param new_root string
---@param options table
---@return boolean
---@return integer
---@return boolean
function Migrator.rewritePersistedPaths(settings_root, old_root, new_root, options)
    local g_settings = options.g_settings
    if g_settings == nil then g_settings = rawget(_G, "G_reader_settings") end
    local files_changed, reader_builtin_active,
        reader_backup_builtin_active, files_saved = rewrite_settings_files(
            settings_root, old_root, new_root, options)
    local global_changed, global_saved = rewrite_global_settings(
        g_settings, old_root, new_root, reader_builtin_active)
    local global_backup_changed, global_backup_saved = rewrite_global_backup(
        g_settings, old_root, new_root, reader_backup_builtin_active, options)
    local saved = files_saved and global_saved and global_backup_saved
    if saved then saved = mark_migration_complete(settings_root, options) end
    return global_changed or global_backup_changed, files_changed, saved
end

-- startup for a plugin still in zen_ui.koplugin: rename it, carry its state over, restart.
---@param result table
---@param settings table
---@param g_settings? table
---@param options table
---@return table
function Migrator.migrateLegacyPlugin(result, settings, g_settings, options)
    local lfs = get_lfs(options)
    local legacy_root, new_root = result.legacy_plugin_root, result.plugin_root
    local settings_parent = result.settings_parent
    result.plugin_renamed = false
    local renamed, err = rename_path(legacy_root, new_root, options)
    if not renamed then
        local rename_completed = get_entry_mode(lfs, legacy_root) == nil
            and is_directory_entry(lfs, new_root)
        if not rename_completed then
            local rollback_error
            if settings.copied then
                result.settings_rollback_attempted = true
                remove_tree(settings.root, lfs)
                result.settings_rollback_succeeded =
                    get_entry_mode(lfs, settings.root) == nil
                if not result.settings_rollback_succeeded then
                    rollback_error = "could not remove copied settings"
                end
            elseif settings.renamed then
                local rolled_back, rollback_err = rename_path(
                    settings.root, settings.legacy_root, options)
                result.settings_rollback_attempted = true
                result.settings_rollback_succeeded = rolled_back == true
                if not rolled_back then rollback_error = rollback_err end
            end
            result.proceed = false
            result.inert = true
            result.status = rollback_error
                and "plugin_rename_failed_settings_rollback_failed"
                or "plugin_rename_failed"
            result.error = err
            result.rollback_error = rollback_error
            log("warn", "plugin directory migration failed:", err or "")
            return result
        end
    end
    result.plugin_renamed = true
    local disabled_result = { H.transfer_disabled_key(g_settings) }
    local disabled_transferred = disabled_result[1]
    local disabled_saved = disabled_result[3]
    result.disabled_state_transferred = disabled_transferred
    result.disabled_state_saved = disabled_saved
    local global_changed, files_changed, paths_saved =
        M.rewritePersistedPaths(settings.root, legacy_root, new_root, {
            force = true,
            g_settings = g_settings,
            lfs = lfs,
            lua_settings = options.lua_settings,
    })
    result.persisted_global_changed = global_changed
    result.persisted_files_changed = files_changed
    result.persisted_paths_saved = paths_saved
    if not disabled_saved or not paths_saved then
        return H.as_state_save_failure(result, disabled_saved, paths_saved)
    end
    if not H.preserve_legacy_settings_snapshot(
            result, settings_parent, legacy_root, new_root, options) then
        return H.as_snapshot_failure(result)
    end
    result.proceed = false
    result.inert = true
    result.restart = true
    result.status = "migrated"
    log("info", "plugin and settings migrated; restart requested")
    return result
end

local function notice_text(result)
    if result.restart then
        if result.status == "disabled_state_migrated" then
            return "ZenOS preserved the disabled plugin setting. Restarting..."
        end
        return "ZenOS upgrade complete. Restarting..."
    end
    if result.status == "plugin_conflict" then
        return "ZenOS found more than one plugin copy. Close KOReader, keep "
            .. "one zenos.koplugin folder, move or remove every duplicate "
            .. "and zen_ui.koplugin folder, then restart."
    end
    if result.status == "settings_conflict" then
        return "ZenOS found both Zen UI and ZenOS settings. Close KOReader, "
            .. "back up both folders, move one aside, then restart. Neither "
            .. "folder was overwritten."
    end
    if result.status == "migration_save_failed" then
        return "ZenOS could not save migrated settings. Check available "
            .. "storage and folder permissions, then restart KOReader to retry. "
            .. "Existing files were kept."
    end
    if result.status == "settings_snapshot_failed" then
        return "ZenOS could not preserve the Zen UI settings snapshot. Check "
            .. "available storage and folder permissions, then restart KOReader "
            .. "to retry. Existing files were kept."
    end
    return "ZenOS could not finish migrating. Check available storage and "
        .. "folder permissions, then restart KOReader to retry. Existing files "
        .. "were kept."
end

---@param result? table
function Migrator.notify(result)
    if type(result) ~= "table" or not result.inert then return end
    log_migration_result(result)
    if rawget(_G, "__ZENOS_BRAND_MIGRATION_NOTICE") then return end
    _G.__ZENOS_BRAND_MIGRATION_NOTICE = true

    local ok_ui, UIManager = pcall(require, "ui/uimanager")
    local ok_info, InfoMessage = pcall(require, "ui/widget/infomessage")
    if ok_ui and ok_info then
        UIManager:show(InfoMessage:new{ text = notice_text(result) })
    end
    if not result.restart or not ok_ui then return end

    local ok_event, Event = pcall(require, "ui/event")
    if not ok_event then return end
    local restart = function()
        UIManager:broadcastEvent(Event:new("Restart"))
    end
    if type(UIManager.tickAfterNext) == "function" then
        UIManager:tickAfterNext(restart)
    elseif type(UIManager.nextTick) == "function" then
        UIManager:nextTick(restart)
    else
        restart()
    end
end

return Migrator
