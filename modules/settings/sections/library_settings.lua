-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Receives ctx: { plugin, config, save_and_apply, apply_feature }

local _ = require("gettext")
local SharedState = require("common/core/shared_state")
local icons = require("common/ui/icons/inline_icon_map")
local IconItem = require("common/ui/icon_menu_item")
local settings_apply = require("modules/settings/apply")

local PARTS = "modules/settings/sections/library_settings/"
local book_details_editor = require(PARTS .. "book_details")

local M = {}

local function schedule_home_rebuild_on_menu_close(plugin)
    if not plugin or not settings_apply.defer_until_settings_close then return end
    settings_apply.defer_until_settings_close("home_rebuild", function()
        local home = SharedState.get(plugin, "home")
        if home and home.rebuildActive then
            home.rebuildActive()
        end
    end)
end

function M.showBookDetails(config, plugin)
    local show = book_details_editor(config, plugin)
    show()
end

function M.build(ctx)
    local config        = ctx.config
    local plugin        = ctx.plugin
    local save_and_apply = ctx.save_and_apply
    local pctx = {}

    local function fbc()
        if type(config.browser_folder_cover) ~= "table" then
            config.browser_folder_cover = {}
        end
        return config.browser_folder_cover
    end
    local function rebuild_filechooser()
        local ui = require("apps/filemanager/filemanager").instance
        if ui and ui.file_chooser then ui.file_chooser:updateItems() end
    end
    local function save_fbc_and_update()
        plugin:saveConfig()
        rebuild_filechooser()
        schedule_home_rebuild_on_menu_close(plugin)
    end
    local function get_home_lock_mode()
        local cfg = config.browser_hide_up_folder
        local mode = type(cfg) == "table" and cfg.lock_home_folder
        if mode == "off" or mode == "zen" or mode == "on" then
            return mode
        end
        return "zen"
    end
    local function set_home_lock_mode(mode)
        if type(config.browser_hide_up_folder) ~= "table" then
            config.browser_hide_up_folder = {}
        end
        config.browser_hide_up_folder.lock_home_folder = mode
        G_reader_settings:saveSetting("lock_home_folder", mode == "on")
        plugin:saveConfig()
        pctx.refresh_filechooser()
    end

    local appearance_items = {}
    local book_items = {}
    -- Folders

    local function save_and_refresh_series_grouping()
        plugin:saveConfig()
        local home = SharedState.get(plugin, "home")
        if home and type(home.invalidateLibraryCache) == "function" then
            home.invalidateLibraryCache()
        end
        local ok_fm, FileManager = pcall(require, "apps/filemanager/filemanager")
        local fc = ok_fm and FileManager and FileManager.instance
            and FileManager.instance.file_chooser
        if fc and fc._zen_clear_item_table_cache then
            fc:_zen_clear_item_table_cache()
        end
        if fc and fc.path and fc.changeToPath then
            fc:changeToPath(fc.path)
        else
            save_and_apply("automatic_series_grouping")
        end
    end

    pctx.fbc, pctx.rebuild_filechooser, pctx.save_fbc_and_update = fbc, rebuild_filechooser, save_fbc_and_update
    pctx.get_home_lock_mode, pctx.set_home_lock_mode = get_home_lock_mode, set_home_lock_mode
    pctx.appearance_items, pctx.book_items = appearance_items, book_items
    pctx.save_and_refresh_series_grouping = save_and_refresh_series_grouping
    pctx.schedule_home_rebuild_on_menu_close = schedule_home_rebuild_on_menu_close
    pctx.book_details_editor = book_details_editor
    for _i, part in ipairs({ "folders", "covers", "layout", "home_folder" }) do
        require(PARTS .. part)(pctx, ctx)
    end
    local context_item = require(PARTS .. "books")(pctx, ctx)
    return {
        IconItem.decorate({ text = _("Appearance"), zen_id = "appearance", sub_item_table = appearance_items }, icons.navbar_styling),
        IconItem.decorate(pctx.folders_item, icons.settings_folders),
        IconItem.decorate({ text = _("Books"), zen_id = "books", sub_item_table = book_items }, icons.reading),
        context_item,
    }
end

return M
