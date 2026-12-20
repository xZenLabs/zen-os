-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Long-press file/folder dialog for context_menu.lua; loaded on first hold
-- so its ~2k lines aren't compiled at boot. Each hold builds a fresh ctx
-- (the context menu's fields, the held item and its flags) for the parts.
local group_menu = require("modules/library/context_menu/file_dialog/group_menu")
local add_refresh = require("modules/library/context_menu/file_dialog/refresh")
local add_header = require("modules/library/context_menu/file_dialog/header")
local add_edit_menu = require("modules/library/context_menu/file_dialog/edit_menu")
local add_more_menu = require("modules/library/context_menu/file_dialog/more_menu")
local add_item_buttons = require("modules/library/context_menu/file_dialog/item_buttons")
local add_folder_buttons = require("modules/library/context_menu/file_dialog/folder_buttons")
local show_dialog = require("modules/library/context_menu/file_dialog/dialog")
return function(menu_ctx, self_fc, item)
    local UIManager = require("ui/uimanager")
    local paths = require("common/core/paths")
    local zen_plugin = menu_ctx.zen_plugin
    if item.is_go_up then return end

    if zen_plugin then
        local features = zen_plugin.config and zen_plugin.config.features
        local lc = zen_plugin.config and zen_plugin.config.lockdown
        if type(features) == "table" and features.lockdown_mode == true
                and type(lc) == "table" and lc.disable_context_menu == true then
            return  -- suppress context menu entirely in lockdown
        end
    end

    -- True when the held item is the folder currently being viewed
    -- (blank-hold), false when holding a sub-folder from its parent list.
    -- Captured before the series-view reassignment below overwrites item.
    local is_current_view = item._is_current_dir == true
    if item._is_current_dir
            and self_fc.item_table
            and self_fc.item_table.is_in_series_view
            and self_fc.item_table._zen_series_group_item then
        item = self_fc.item_table._zen_series_group_item
    end
    local is_virtual_folder = item.is_series_group == true

    local ctx = {}
    for k, v in pairs(menu_ctx) do ctx[k] = v end
    ctx.self_fc, ctx.item = self_fc, item
    ctx.is_current_view, ctx.is_virtual_folder = is_current_view, is_virtual_folder

    -- Group context menu (authors/series views)
    if item._zen_group_files then return group_menu(ctx) end

    local home_dir = paths.getHomeDir()
    local cur_path = self_fc.path or ""
    if home_dir and not item._zen_collection_name and not item._zen_home_context then
        if not paths.isInThemedDir(cur_path) then
            return menu_ctx.orig_showFileDialog(self_fc, item)
        end
    end

    local file               = item.path
    local is_file            = item.is_file
    local is_kindle_book     = item._zen_kindle_book == true
    local is_kindle_processed = item._zen_kindle_processed == true
    local is_rakuyomi_book = item._zen_rakuyomi_book == true
    local is_not_parent_folder = not item.is_go_up
    local is_home_dir = (not is_file) and paths.isHomeRoot(file)
    -- Only the primary library root uses global sort/display; additional
    -- home dirs behave like ordinary folders with per-folder overrides.
    local is_primary_home = (not is_file) and paths.isPrimaryHomeRoot(file)
    ctx.home_dir, ctx.file, ctx.is_file = home_dir, file, is_file
    ctx.is_kindle_book, ctx.is_kindle_processed = is_kindle_book, is_kindle_processed
    ctx.is_rakuyomi_book, ctx.is_not_parent_folder = is_rakuyomi_book, is_not_parent_folder
    ctx.is_home_dir, ctx.is_primary_home = is_home_dir, is_primary_home

    function ctx.close_dialog()
        UIManager:close(self_fc.file_dialog)
    end
    add_refresh(ctx)
    add_header(ctx)
    add_edit_menu(ctx)
    add_more_menu(ctx)
    ctx.buttons = {}
    add_item_buttons(ctx)
    add_folder_buttons(ctx)
    return show_dialog(ctx)
end
