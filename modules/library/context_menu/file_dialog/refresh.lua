-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Refresh and cache invalidation the menus share after a change.
return function(ctx)
    local SharedState = require("common/core/shared_state")
    local UIManager = require("ui/uimanager")
    local zen_plugin, self_fc, item = ctx.zen_plugin, ctx.self_fc, ctx.item
    local is_current_view, is_virtual_folder = ctx.is_current_view, ctx.is_virtual_folder

    local function refresh()
        UIManager:nextTick(function()
            self_fc:refreshPath()
        end)
    end

    local function invalidate_home_book()
        local home = zen_plugin and SharedState.get(zen_plugin, "home")
        if home and type(home.invalidateBookCache) == "function" then
            home.invalidateBookCache(ctx.file)
        end
        if home and type(home.rebuildActive) == "function" then
            home.rebuildActive()
        end
    end

    local function refresh_book_info()
        local ok_bim, BookInfoManager = pcall(require, "bookinfomanager")
        if not ok_bim then return end
        BookInfoManager:deleteBookInfo(ctx.file)
        invalidate_home_book()
        if self_fc.filemanager_menu then
            self_fc.filemanager_menu.files_updated = true
        end
        refresh()
    end

    local function refresh_after_sort_change(folder_path)
        if not folder_path then
            if self_fc._zen_clear_item_table_cache then
                self_fc:_zen_clear_item_table_cache()
            end
            if self_fc.clearSortingCache then self_fc:clearSortingCache() end
            self_fc:refreshPath()
            return
        end

        if is_virtual_folder
                and type(self_fc._zen_resort_series_group) == "function"
                and self_fc:_zen_resort_series_group(item, is_current_view) then
            if not is_current_view and type(self_fc.updateItems) == "function" then
                self_fc:updateItems()
            end
            return
        end

        if self_fc._zen_invalidate_item_table_path then
            self_fc:_zen_invalidate_item_table_path(folder_path)
        else
            require("modules/library/cover_art/folder_cover").clear(folder_path)
        end
        if self_fc.clearSortingCache then self_fc:clearSortingCache() end
        if is_current_view then
            self_fc:refreshPath()
        elseif type(self_fc.updateItems) == "function" then
            self_fc:updateItems()
        end
    end

    local function refresh_after_folder_cover_change(folder_path)
        UIManager:nextTick(function()
            refresh_after_sort_change(folder_path)
            local plug = zen_plugin
            local home = plug and SharedState.get(plug, "home")
            if home and type(home.invalidateLibraryCache) == "function" then
                home.invalidateLibraryCache()
            end
            if home and type(home.rebuildActive) == "function" then
                home.rebuildActive()
            end
        end)
    end
    ctx.refresh = refresh
    ctx.invalidate_home_book = invalidate_home_book
    ctx.refresh_book_info = refresh_book_info
    ctx.refresh_after_sort_change = refresh_after_sort_change
    ctx.refresh_after_folder_cover_change = refresh_after_folder_cover_change
end
