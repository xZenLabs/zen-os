-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- The steps config load runs over the stored settings, in order (ARCHITECTURE.md, Settings migrations).
local PresetStore = require("config/preset_store")
local plugin_root = require("common/core/plugin_root") or ""
local BrandMigration = require("common/core/brand_migration")

local logger = require("common/core/zen_logger").new("config/migrations")

---@class ZenConfigMigrations
local M = {}
-- The newest step's version. Every saved config carried 1 before anything read it, so 2 is the first.
M.VERSION = 2

local pctx = {}
for _i, part in ipairs({ "legacy_keys", "folders", "stores", "changed_defaults" }) do
    require("config/migrations/" .. part)(pctx)
end
local normalize_renamed_keys, migrate_legacy_rakuyomi_keys =
    pctx.normalize_renamed_keys, pctx.migrate_legacy_rakuyomi_keys
local migrate_legacy_group_view_keys = pctx.migrate_legacy_group_view_keys
local migrate_legacy_owned_keys, migrate_legacy_substring_search =
    pctx.migrate_legacy_owned_keys, pctx.migrate_legacy_substring_search
local migrate_legacy_updater_keys, migrate_folder_path_settings =
    pctx.migrate_legacy_updater_keys, pctx.migrate_folder_path_settings
local migrate_folder_cover_keys, migrate_bim_folder_cover_keys =
    pctx.migrate_folder_cover_keys, pctx.migrate_bim_folder_cover_keys
local load_reader_theme_settings, migrate_reader_preset_zen_settings =
    pctx.load_reader_theme_settings, pctx.migrate_reader_preset_zen_settings
local migrate_reader_footer_backup, migrate_page_browser_layout =
    pctx.migrate_reader_footer_backup, pctx.migrate_page_browser_layout
local ensure_stores, reclaim_status_bar_space = pctx.ensure_stores, pctx.reclaim_status_bar_space
local migrate_changed_defaults = pctx.migrate_changed_defaults

local function migrate_brand_plugin_paths(stored)
    if type(stored) ~= "table" then return false end
    local plugin_parent = plugin_root:match("^(.*)/" .. BrandMigration.PLUGIN_DIR .. "$")
    if not plugin_parent then return false end
    return BrandMigration.rewriteTablePaths(
        stored,
        plugin_parent .. "/" .. BrandMigration.LEGACY_PLUGIN_DIR,
        plugin_root
    )
end

local function migrate_home_lock(stored)
    local stored_hide_up = rawget(stored, "browser_hide_up_folder")
    if type(stored_hide_up) == "table" and stored_hide_up.lock_home_folder ~= nil then return false end
    local g = rawget(_G, "G_reader_settings")
    if not (g and g.isTrue and g:isTrue("lock_home_folder")) then return false end
    if type(stored_hide_up) ~= "table" then
        stored.browser_hide_up_folder = {}
        stored_hide_up = stored.browser_hide_up_folder
    end
    stored_hide_up.lock_home_folder = "on"
    return true
end

-- Existing install that predates the quickstart feature: stored config is
-- non-empty but lacks quickstart_shown_for_version. deepmerge would fill
-- it with false (new-install trigger), so set a sentinel before merging.
local function mark_pre_quickstart(stored)
    if next(stored) == nil then return false end
    local m = rawget(stored, "_meta")
    if type(m) == "table" and m.quickstart_shown_for_version ~= nil then return false end
    stored._meta = (type(m) == "table" and m) or {}
    stored._meta.quickstart_shown_for_version = "pre-quickstart"
    return true
end

-- Older configs only tracked whether Quickstart had been shown. Treat a
-- previously shown guide as completed so reruns preserve reader settings.
local function mark_quickstart_completed(stored)
    if next(stored) == nil then return false end
    local m = rawget(stored, "_meta")
    if type(m) ~= "table" or m.quickstart_completed ~= nil then return false end
    m.quickstart_completed = m.quickstart_shown_for_version ~= false
    return true
end

-- Saved by earlier versions, never read.
local function drop_unread_keys(stored)
    if rawget(stored, "localization") == nil then return false end
    stored.localization = nil
    return true
end

local function load_reader_themes(cfg, ctx)
    load_reader_theme_settings(cfg, ctx.reader())
    return false
end

-- In load order. `stored` steps see the table as saved, where a missing key still means
-- never set; the others run after the defaults merge. A step with a `version` runs once, while
-- the stored _meta.schema_version is below it; the rest run on every start. Each returns
-- whether it changed anything.
local STORED = {
    { id = "brand_paths", version = 2, run = migrate_brand_plugin_paths },
    { id = "home_lock", run = migrate_home_lock },
    { id = "pre_quickstart", run = mark_pre_quickstart },
    { id = "quickstart_completed", run = mark_quickstart_completed },
    { id = "rakuyomi_keys", version = 2, run = migrate_legacy_rakuyomi_keys },
    { id = "group_view_keys", version = 2, run = migrate_legacy_group_view_keys },
    { id = "owned_keys", version = 2, run = migrate_legacy_owned_keys },
    { id = "unread_keys", version = 2, run = drop_unread_keys },
}
local LOADED = {
    { id = "renamed_keys", run = normalize_renamed_keys },
    { id = "substring_search", version = 2, run = migrate_legacy_substring_search },
    { id = "updater_keys", version = 2, run = migrate_legacy_updater_keys },
    { id = "folder_paths", run = migrate_folder_path_settings },
    { id = "folder_cover_keys", version = 2, run = migrate_folder_cover_keys },
    { id = "bim_folder_cover_keys", run = migrate_bim_folder_cover_keys },
    { id = "reader_footer_backup", version = 2, run = migrate_reader_footer_backup },
    { id = "status_bar_space", run = reclaim_status_bar_space },
    { id = "stores", run = ensure_stores },
    { id = "page_browser_layout", version = 2,
      run = function(cfg, ctx) return migrate_page_browser_layout(cfg, ctx.reader()) end },
    { id = "reader_themes", run = load_reader_themes },
    { id = "reader_presets", version = 2,
      run = function(_cfg, ctx) return migrate_reader_preset_zen_settings(ctx.reader()) end },
    { id = "changed_defaults", run = migrate_changed_defaults },
}

-- Steps that belong to a feature, handed over by main.lua before config loads: config/ never
-- requires modules/. They run after config's own, `stored` ones before the merge as above.
---@class ZenConfigStep
---@field id string
---@field stored? boolean run on the table as saved, before the defaults merge
---@field version? number
---@field run fun(cfg: table, ctx: { reader: fun(): table }): boolean?

local registered = { stored = {}, loaded = {} }

---@param steps ZenConfigStep[]
function M.register(steps)
    for _i, step in ipairs(steps) do
        local list = step.stored and registered.stored or registered.loaded
        local at = #list + 1
        for i, known in ipairs(list) do
            if known.id == step.id then at = i end -- a second process start in one Lua state
        end
        list[at] = step
    end
end

-- Releases before 5.0 merge `localization` from their defaults into every config they save, and
-- unread_keys drops it: beside a later stamp it means one of them rewrote config.lua after a
-- downgrade. Never write this key again.
local function rewritten_by_older(stored)
    return rawget(stored, "localization") ~= nil
end

-- The stamp as saved, before the defaults merge: missing or not a number counts as 0, and a
-- config an older release rewrote counts as theirs (1), so the one-time steps run again.
---@param stored table?
---@return number
function M.stamp(stored)
    local meta = type(stored) == "table" and rawget(stored, "_meta")
    local saved = type(meta) == "table" and meta.schema_version
    local stamp = type(saved) == "number" and saved or 0
    return stamp > 1 and rewritten_by_older(stored) and 1 or stamp
end

-- True when the last start left a one-time step failed on this same file, not on one restored
-- or rewritten since.
---@param stored table?
---@return boolean
function M.retrying(stored)
    local meta = type(stored) == "table" and rawget(stored, "_meta")
    return type(meta) == "table" and meta.migration_retry == true and not rewritten_by_older(stored)
end

-- Runs the steps around the defaults merge: stored(table) before it, loaded(cfg) after, then
-- finish(cfg) stamps the config. A one-time step that throws is logged and skipped, and leaves
-- the stamp where it was and a retry mark, so the next start runs it again.
---@param stamp number
---@return ZenConfigMigrationChain
function M.start(stamp)
    local reader_store, failed
    local ctx = {
        -- Read once the stores exist, shared by the reader store's steps.
        reader = function()
            reader_store = reader_store or PresetStore.loadStore("reader")
            return reader_store
        end,
    }
    local function run(steps, cfg)
        local changed = false
        for _i, step in ipairs(steps) do
            local result
            if not step.version then
                result = step.run(cfg, ctx)
            elseif stamp < step.version then
                local ok, value = xpcall(step.run, debug.traceback, cfg, ctx)
                if ok then
                    result = value
                else
                    failed = true
                    logger.warn("Settings migration failed", step.id, value)
                end
            end
            if result then changed = true end
        end
        return changed
    end
    ---@class ZenConfigMigrationChain
    ---@field pending boolean
    ---@field stored fun(stored: table): boolean
    ---@field loaded fun(cfg: ZenConfig): boolean
    ---@field finish fun(cfg: ZenConfig): boolean
    return {
        pending = stamp < M.VERSION,
        stored = function(stored)
            local changed = run(STORED, stored)
            return run(registered.stored, stored) or changed
        end,
        loaded = function(cfg)
            local changed = run(LOADED, cfg)
            return run(registered.loaded, cfg) or changed
        end,
        finish = function(cfg)
            if stamp >= M.VERSION then return false end
            if failed then
                -- Lowered too when an older release's rewrite raised it, or no start would retry.
                cfg._meta.schema_version = stamp > 0 and stamp or nil
                cfg._meta.migration_retry = true -- keeps config.lua.pre-migration for the next try
                return true
            end
            cfg._meta.migration_retry = nil
            cfg._meta.schema_version = M.VERSION
            logger.info("Settings migrated from schema", stamp, "to", M.VERSION)
            return true
        end,
    }
end

return M
