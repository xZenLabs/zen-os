-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- The To Be Read list.
return function(ctx)
    local book_status = require("common/books/book_status")
    local State = require("common/core/state")
    local StandalonePage = require("modules/library/pages/standalone_page")
    local M, clear_root_menu, reopen_root_view = ctx.M, ctx.clear_root_menu, ctx.reopen_root_view
    local refresh_shared_state, get_detail_collate, get_detail_reverse = ctx.refresh_shared_state, ctx.get_detail_collate, ctx.get_detail_reverse
    local should_show_up_folder, setup_display_mode, clean_nav = ctx.should_show_up_folder, ctx.setup_display_mode, ctx.clean_nav
    local group_empty_message, apply_status_filter, showDetailSortDialog = ctx.group_empty_message, ctx.apply_status_filter, ctx.showDetailSortDialog
    local show_file_dialog_with_refresh, get_file_manager, is_file_selected = ctx.show_file_dialog_with_refresh, ctx.get_file_manager, ctx.is_file_selected
    local toggle_file_selection, show_select_mode_menu = ctx.toggle_file_selection, ctx.show_select_mode_menu

    -- Flat view of the To Be Read collection plus optional new books.
    function M.showTBRView(injectNavbar)
        local _          = require("gettext")
        local UIManager  = require("ui/uimanager")
        if ctx.tbr_menu then
            if UIManager:isWidgetShown(ctx.tbr_menu) then return ctx.tbr_menu, false end
            ctx.tbr_menu = nil
        end
        refresh_shared_state()

        local tab_id     = "to_be_read"
        local SORT_GROUP = "to_be_read"
        local group_name = _("To Be Read")

        local cur_collate = get_detail_collate(tab_id, SORT_GROUP, "title")
        local cur_reverse = get_detail_reverse(tab_id, SORT_GROUP, false)

        local tbr_index = require("common/books/tbr_index")

        local function loadFiles()
            local loaded = tbr_index.getAll({
                include_new = book_status.includeNewInTBREnabled(),
                collate = cur_collate,
                reverse = cur_reverse,
            })
            return apply_status_filter(loaded, tab_id)
        end

        local files = loadFiles()
        local menu
        local buildItems

        local function refreshCollectionView()
            cur_collate = get_detail_collate(tab_id, SORT_GROUP, "title")
            cur_reverse = get_detail_reverse(tab_id, SORT_GROUP, false)
            tbr_index.collectionChanged(tbr_index.collectionName())
            files = loadFiles()
            if menu then
                local refreshed = buildItems(files)
                if should_show_up_folder() then
                    table.insert(refreshed, 1,
                        { text = "\u{2B06} ..", is_go_up = true, mandatory = "" })
                end
                menu.item_table = refreshed
                menu:updateItems()
            end
        end

        buildItems = function(flist)
            local lfs_mod  = require("libs/libkoreader-lfs")
            local util_mod = require("util")
            local items = {}
            for _i, fpath in ipairs(flist) do
                local fname   = fpath:match("([^/]+)$") or fpath
                local display = fname:gsub("%.[^%.]+$", "")
                local attr = lfs_mod.attributes(fpath)
                table.insert(items, {
                    text      = display,
                    path      = fpath,
                    filepath  = fpath,
                    is_file   = true,
                    dim       = is_file_selected(fpath),
                    mandatory = attr and util_mod.getFriendlySize(attr.size or 0) or "",
                    _zen_collection_name = tbr_index.isExplicit(fpath)
                        and tbr_index.collectionName() or nil,
                    _zen_collection_refresh = refreshCollectionView,
                })
            end
            if #items == 0 then
                table.insert(items, {
                    text                   = group_empty_message(tab_id),
                    dim                    = true,
                    callback               = function() end,
                    _zen_empty_placeholder = true,
                })
            end
            return items
        end

        local items = buildItems(files)
        if should_show_up_folder() then
            table.insert(items, 1, { text = "\u{2B06} ..", is_go_up = true, mandatory = "" })
        end

        menu = StandalonePage.create_menu{
            name = "to_be_read",
            title = group_name,
            item_table = items,
            onMenuSelect = function(menu_self, item)
                if item.is_go_up then
                    if menu_self.close_callback then menu_self.close_callback()
                    else UIManager:close(menu_self) end
                    return
                end
                if item.path then
                    if toggle_file_selection(menu_self, item) then return end
                    local fm = get_file_manager()
                    local fmu = require("apps/filemanager/filemanagerutil")
                    if fmu.openFile then
                        fmu.openFile(fm, item.path)
                    elseif fm then
                        fm:openFile(item.path)
                    end
                end
            end,
            onMenuHold = function(menu_self, item)
                if show_select_mode_menu() then return true end
                if not item.path then return end
                local fm = get_file_manager()
                if fm and fm.file_chooser and fm.file_chooser.showFileDialog then
                    show_file_dialog_with_refresh(fm.file_chooser, menu_self, {
                        path    = item.path,
                        is_file = true,
                        text    = item.text,
                        _zen_select_cb = function()
                            return toggle_file_selection(menu_self, item)
                        end,
                        _zen_collection_name = item._zen_collection_name,
                        _zen_collection_refresh = item._zen_collection_refresh,
                    })
                end
            end,
            updateItems = function() end,
        }
        StandalonePage.prepare_shell(menu)

        -- Tag TBR as a library menu for Zen's renderer and preload pipeline.
        menu._zen_tab_id = tab_id
        menu._zen_tbr_refresh = refreshCollectionView

        local mode_type = setup_display_mode(menu, true, tab_id)
        if mode_type == "classic" or not mode_type then
            local Menu_class = require("ui/widget/menu")
            menu.updateItems = Menu_class.updateItems
        end

        menu.close_callback = function()
            UIManager:close(menu)
            clear_root_menu(tab_id, menu)
        end
        menu._zen_library_bg_reopen = function()
            return reopen_root_view(tab_id, injectNavbar)
        end
        local orig_tbr_on_close_widget = menu.onCloseWidget
        function menu:onCloseWidget(...)
            clear_root_menu(tab_id, self)
            if orig_tbr_on_close_widget then
                return orig_tbr_on_close_widget(self, ...)
            end
        end

        clean_nav(menu, group_name)

        if injectNavbar then
            injectNavbar(menu, tab_id)
        end

        ctx.tbr_menu = menu

        local Device_tbr = require("device")
        if Device_tbr:isTouchDevice() then
            local GestureRange_tbr = require("ui/gesturerange")
            local Geom_tbr         = require("ui/geometry")
            if not menu.ges_events then
                menu.ges_events = {}
            end
            menu.ges_events.ZenTBRBlankHold = {
                GestureRange_tbr:new{
                    ges   = "hold",
                    range = Geom_tbr:new{
                        x = 0, y = 0,
                        w = Device_tbr.screen:getWidth(),
                        h = Device_tbr.screen:getHeight(),
                    },
                },
            }
            function menu:onZenTBRBlankHold(arg, ges)
                return M.showSourceContextMenu(tab_id, self, {
                    files = files,
                    item_count = self.item_table and #self.item_table or 0,
                    sort_cb = function()
                        showDetailSortDialog(SORT_GROUP, tab_id, self, files,
                            function(collate, reverse)
                                cur_collate, cur_reverse = collate, reverse
                                files = loadFiles()
                                return files
                            end)
                    end,
                })
            end
        end

        UIManager:show(menu)
        UIManager:nextTick(function()
            -- Restore page if returning from reader
            local state = State.library_state
            if state and state.tab == "to_be_read" and state.page and state.page > 1 then
                menu.page = state.page
                State.library_state = nil
            end
            menu:updateItems()
            if menu._zen_status_refresh then menu:_zen_status_refresh() end
        end)
        return menu, true
    end

    function M.refreshTBRView()
        local UIManager = require("ui/uimanager")
        if not (ctx.tbr_menu and UIManager:isWidgetShown(ctx.tbr_menu)
                and type(ctx.tbr_menu._zen_tbr_refresh) == "function") then
            ctx.tbr_menu = nil
            return false
        end
        ctx.tbr_menu._zen_tbr_refresh()
        return true
    end
end
