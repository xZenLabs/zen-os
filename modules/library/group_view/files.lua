-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Book actions in the lists: delete and book-source refreshes, selection mode.
return function(ctx)
    local icons = require("common/ui/icons/inline_icon_map")
    local M, build_group_item_table, any_root_open = ctx.M, ctx.build_group_item_table, ctx.any_root_open
    local rebuild_open_roots = ctx.rebuild_open_roots

    local function remove_file(files, path)
        for index = #files, 1, -1 do
            if files[index] == path then table.remove(files, index) end
        end
    end

    local function refresh_after_delete(path)
        require("common/data/db_bookinfo").invalidate()
        for tab_id, menu in pairs({
            authors = ctx.authors_menu, series = ctx.series_menu,
            languages = ctx.languages_menu, tags = ctx.tags_menu,
        }) do
            for index = #menu.item_table, 1, -1 do
                local item = menu.item_table[index]
                if item._zen_files then
                    remove_file(item._zen_files, path)
                    if #item._zen_files == 0 then
                        table.remove(menu.item_table, index)
                    else
                        item.mandatory = tostring(#item._zen_files) .. " " .. icons.file_count
                    end
                end
            end
            if #menu.item_table == 0 then
                menu.item_table = build_group_item_table({}, tab_id)
            end
            menu:updateItems()
        end
        for _i, menu in ipairs(ctx.detail_menus) do
            menu._zen_remove_file(path)
        end
        if ctx.tbr_menu then ctx.tbr_menu._zen_tbr_refresh() end
    end

    -- A book source reported a change (BookSources.onChanged): open group
    -- pages, their book lists and To Be Read are rebuilt on the next tick (one
    -- refresh for any number of reports).
    local sources_refresh_scheduled = false
    local function sources_changed()
        if sources_refresh_scheduled then return end
        if not (any_root_open() or #ctx.detail_menus > 0 or ctx.tbr_menu) then return end
        sources_refresh_scheduled = true
        require("ui/uimanager"):nextTick(function()
            sources_refresh_scheduled = false
            rebuild_open_roots()
            for _i, menu in ipairs(ctx.detail_menus) do
                if type(menu._zen_sources_refresh) == "function" then
                    menu._zen_sources_refresh()
                end
            end
            M.refreshTBRView()
        end)
    end

    -- Refresh library data after a delete, or redraw after a status change. One-shot: restores the original
    -- after the first call or on the next refresh.
    local function show_file_dialog_with_refresh(fc, menu_self, item)
        local orig = fc.refreshPath
        fc.refreshPath = function(self2, ...)
            fc.refreshPath = orig  -- restore before doing anything
            orig(self2, ...)
            local UIManager2 = require("ui/uimanager")
            local is_shown
            if type(UIManager2.isShown) == "function" then
                is_shown = UIManager2:isShown(menu_self)
            else
                -- Fallback for older KOReader: scan window stack directly
                is_shown = false
                if type(UIManager2._window_stack) == "table" then
                    for _i, entry in ipairs(UIManager2._window_stack) do
                        if entry.widget == menu_self then is_shown = true; break end
                    end
                end
            end
            if is_shown then
                if not require("libs/libkoreader-lfs").attributes(item.path) then
                    refresh_after_delete(item.path)
                else
                    menu_self:updateItems()
                end
            end
        end
        fc:showFileDialog(item)
    end

    local function get_file_manager()
        local FileManager = require("apps/filemanager/filemanager")
        return FileManager.instance
    end

    local function is_file_selected(path)
        local file_manager = get_file_manager()
        return file_manager and file_manager.selected_files
            and file_manager.selected_files[path] == true or nil
    end

    local function toggle_file_selection(menu, item)
        local file_manager = get_file_manager()
        if not (file_manager and file_manager.selected_files ~= nil and item.path) then
            return false
        end
        if not item.dim and not require("common/books/book_sources").selectable(item.path) then
            -- A book without a file (a book source's): nothing to delete, move or copy.
            local _ = require("gettext")
            require("ui/widget/notification"):notify(_("Not on this device: can't be selected"))
            return true
        end
        item.dim = not item.dim and true or nil
        file_manager.selected_files[item.path] = item.dim
        menu:updateItems()
        return true
    end

    local function show_select_mode_menu()
        local file_manager = get_file_manager()
        if file_manager and file_manager.selected_files ~= nil
                and type(file_manager.onShowPlusMenu) == "function" then
            file_manager:onShowPlusMenu()
            return true
        end
        return false
    end

    ctx.remove_file, ctx.sources_changed, ctx.show_file_dialog_with_refresh = remove_file, sources_changed, show_file_dialog_with_refresh
    ctx.get_file_manager, ctx.is_file_selected, ctx.toggle_file_selection = get_file_manager, is_file_selected, toggle_file_selection
    ctx.show_select_mode_menu = show_select_mode_menu
end
