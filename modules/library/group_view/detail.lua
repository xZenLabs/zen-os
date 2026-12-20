-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- One group's book list, and the group and source context menus.
return function(ctx)
    local book_status = require("common/books/book_status")
    local State = require("common/core/state")
    local StandalonePage = require("modules/library/pages/standalone_page")
    local M, reopen_root_view, is_detail_open = ctx.M, ctx.reopen_root_view, ctx.is_detail_open
    local remove_detail_menu, get_detail_collate, get_tags_global_collate = ctx.remove_detail_menu, ctx.get_detail_collate, ctx.get_tags_global_collate
    local is_tags_global_reverse, get_detail_reverse, should_show_up_folder = ctx.is_tags_global_reverse, ctx.get_detail_reverse, ctx.should_show_up_folder
    local setup_display_mode, clean_nav, group_empty_message = ctx.setup_display_mode, ctx.clean_nav, ctx.group_empty_message
    local build_group_item_table, group_getters, showDisplayModeDialog = ctx.build_group_item_table, ctx.group_getters, ctx.showDisplayModeDialog
    local showGroupSortDialog, sortDetailFiles, group_series_book_items = ctx.showGroupSortDialog, ctx.sortDetailFiles, ctx.group_series_book_items
    local apply_status_filter, showDetailSortDialog, remove_file = ctx.apply_status_filter, ctx.showDetailSortDialog, ctx.remove_file
    local show_file_dialog_with_refresh, get_file_manager, is_file_selected = ctx.show_file_dialog_with_refresh, ctx.get_file_manager, ctx.is_file_selected
    local toggle_file_selection, show_select_mode_menu = ctx.toggle_file_selection, ctx.show_select_mode_menu

    local showDetailView
    -- Book list for one group, opened from the group list's onMenuSelect.
    showDetailView = function(group_item, injectNavbar, tab_id, navbar_tab_id, opener)
        local _ = require("gettext")
        local UIManager = require("ui/uimanager")

        local files      = type(group_item._zen_load_files) == "function"
            and group_item._zen_load_files() or group_item._zen_files or {}
        local group_name = group_item.text or ""
        local detail_name
        if tab_id == "authors" then
            detail_name = "authors_detail"
        elseif tab_id == "languages" then
            detail_name = "languages_detail"
        elseif tab_id == "tags" then
            detail_name = "tags_detail"
        elseif tab_id == "series" then
            detail_name = "series_detail"
        else
            detail_name = tab_id .. "_detail"
        end
        for _i, active_menu in ipairs(ctx.detail_menus) do
            if active_menu.name == detail_name then
                return active_menu, false
            end
        end

        -- Series default to series_index, tags to the global tags sort, authors to title.
        local default_collate
        if tab_id == "series" then
            default_collate = "series_index"
        elseif tab_id == "tags" then
            default_collate = get_tags_global_collate()
        else
            default_collate = "title"
        end
        local reverse_fallback = tab_id == "tags" and is_tags_global_reverse() or false
        local lfs_mod  = require("libs/libkoreader-lfs")
        local util_mod = require("util")
        local sorted_files
        local function buildItems()
            local cur_collate = get_detail_collate(tab_id, group_name, default_collate)
            local cur_reverse = get_detail_reverse(tab_id, group_name, reverse_fallback)
            sorted_files = apply_status_filter(sortDetailFiles(files, cur_collate, cur_reverse), tab_id)
            local book_items = {}
            for _i, fpath in ipairs(sorted_files) do
                local fname = fpath:match("([^/]+)$") or fpath
                local display = fname:gsub("%.[^%.]+$", "")
                local attr = lfs_mod.attributes(fpath)
                table.insert(book_items, {
                    text      = display,
                    path      = fpath,
                    filepath  = fpath,
                    is_file   = true,
                    dim       = is_file_selected(fpath),
                    mandatory = attr and util_mod.getFriendlySize(attr.size or 0) or "",
                })
            end
            book_items = group_series_book_items(book_items, tab_id)
            if #book_items == 0 then
                table.insert(book_items, {
                    text                   = group_empty_message(tab_id),
                    dim                    = true,
                    callback               = function() end,
                    _zen_empty_placeholder = true,
                })
            end
            if should_show_up_folder() then
                table.insert(book_items, 1, { text = "\u{2B06} ..", is_go_up = true, mandatory = "" })
            end
            return book_items
        end

        local detail_menu
        detail_menu = StandalonePage.create_menu{
            name = detail_name,
            title = group_name,
            item_table = buildItems(),
            onMenuSelect = function(menu_self, item)
                if item.is_go_up then
                    if menu_self.close_callback then menu_self.close_callback()
                    else UIManager:close(menu_self) end
                    return
                end
                if item.is_series_group then
                    local series_menu = showDetailView(
                        item, injectNavbar, "series", navbar_tab_id or tab_id, detail_menu)
                    if series_menu then
                        series_menu._zen_restore_parent = {
                            group_name = group_name,
                            tab_id = tab_id,
                            page = menu_self.page,
                        }
                    end
                    return
                end
                if item.path then
                    if toggle_file_selection(menu_self, item) then return end
                    local fm = get_file_manager()
                    if require("common/books/book_sources").open(item.path, fm) then return end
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
                if item.is_series_group then
                    return M.showGroupContextMenu(item.text, item._zen_files,
                        "series", menu_self)
                end
                if not item.path then return end
                if require("common/books/book_sources").showContextMenu(menu_self, item, function()
                            menu_self:updateItems()
                        end) then
                    return true
                end
                local fm = get_file_manager()
                if fm and fm.file_chooser and fm.file_chooser.showFileDialog then
                    show_file_dialog_with_refresh(fm.file_chooser, menu_self, {
                        path = item.path,
                        is_file = true,
                        text = item.text,
                        _zen_select_cb = function()
                            return toggle_file_selection(menu_self, item)
                        end,
                        _zen_after_status_change = group_item._zen_load_files and function(path)
                            fm.file_chooser:refreshPath(path)
                            detail_menu.close_callback()
                            showDetailView(group_item, injectNavbar, tab_id, navbar_tab_id, opener)
                        end or nil,
                    })
                end
            end,
            updateItems = function() end,
        }
        StandalonePage.prepare_shell(detail_menu)

        local mode_type = setup_display_mode(detail_menu, false, tab_id, group_name)
        if mode_type == "classic" or not mode_type then
            local Menu_class = require("ui/widget/menu")
            detail_menu.updateItems = Menu_class.updateItems
        end

        table.insert(ctx.detail_menus, detail_menu)
        detail_menu._zen_remove_file = function(path)
            remove_file(files, path)
            detail_menu.item_table = buildItems()
            detail_menu:updateItems()
        end
        -- Book sources changed: the group's books are looked up again, then
        -- redrawn with their current metadata and statuses. A series opened
        -- from another group's list takes its books from that list's series
        -- group (the list is refreshed first: it opened first).
        detail_menu._zen_sources_refresh = function()
            if type(group_item._zen_load_files) == "function" then
                files = group_item._zen_load_files() or {}
            elseif opener then
                -- Taken from the list's refreshed books and their series, not its
                -- items: a series left with one book is shown as that book.
                if is_detail_open(opener) and type(opener._zen_current_files) == "function" then
                    local db = require("common/data/db_bookinfo")
                    local metadata = db.getLightMetadata() or {}
                    local found = {}
                    for _i, path in ipairs(opener._zen_current_files() or {}) do
                        local info = metadata[path]
                        if info and info.series == group_name then found[#found + 1] = path end
                    end
                    table.sort(found, function(a, b)
                        local a_index = tonumber(metadata[a].series_index) or 0
                        local b_index = tonumber(metadata[b].series_index) or 0
                        return a_index == b_index and a < b or a_index < b_index
                    end)
                    files = found
                end
            elseif group_getters[tab_id] then
                local getter = require("common/data/db_bookinfo")[group_getters[tab_id]]
                if type(getter) == "function" then
                    local found = {}
                    for _i, item in ipairs(build_group_item_table(getter(), tab_id)) do
                        if item.text == group_name and type(item._zen_files) == "table" then
                            found = item._zen_files
                            break
                        end
                    end
                    files = found
                end
            end
            -- Reopening (a filter change) takes the books from group_item: keep
            -- it to the ones just looked up. Loader groups look theirs up again.
            if type(group_item._zen_load_files) ~= "function" then
                group_item._zen_files = files
            end
            detail_menu.item_table = buildItems()
            detail_menu:updateItems()
        end
        detail_menu._zen_current_files = function() return files end
        detail_menu._zen_group_name = group_name
        detail_menu._zen_tab_id     = tab_id
        detail_menu.close_callback = function()
            UIManager:close(detail_menu)
            remove_detail_menu(detail_menu)
        end
        local orig_detail_on_close_widget = detail_menu.onCloseWidget
        function detail_menu:onCloseWidget(...)
            remove_detail_menu(self)
            if orig_detail_on_close_widget then
                return orig_detail_on_close_widget(self, ...)
            end
        end

        -- Close the parent group menu too (used by navbar tap to unwind the full stack)
        detail_menu._zen_close_stack = function()
            if opener then -- nested series: unwind the detail that opened it, then its root
                if is_detail_open(opener) then opener.close_callback() end
                return opener._zen_close_stack()
            end
            local parent
            if tab_id == "authors" then
                parent = ctx.authors_menu
            elseif tab_id == "languages" then
                parent = ctx.languages_menu
            elseif tab_id == "tags" then
                parent = ctx.tags_menu
            elseif tab_id == "series" then
                parent = ctx.series_menu
            end
            if parent then
                UIManager:close(parent)
                if tab_id == "authors" then ctx.authors_menu = nil
                elseif tab_id == "languages" then ctx.languages_menu = nil
                elseif tab_id == "tags" then ctx.tags_menu = nil
                elseif tab_id == "series" then ctx.series_menu = nil end
            end
        end

        local back_to_group = function() UIManager:close(detail_menu) end
        clean_nav(detail_menu, group_name, back_to_group)

        if injectNavbar then
            injectNavbar(detail_menu, navbar_tab_id or tab_id)
        end
        if not navbar_tab_id or navbar_tab_id == tab_id then
            detail_menu._zen_library_bg_reopen = function()
                if not reopen_root_view(tab_id, injectNavbar) then return false end
                return M.restoreDetail(group_name, tab_id, injectNavbar) ~= nil
            end
        end

        -- Add blank-space hold gesture handler for context menu
        local Device3 = require("device")
        if Device3:isTouchDevice() then
            local GestureRange2 = require("ui/gesturerange")
            local Geom2         = require("ui/geometry")
            if not detail_menu.ges_events then
                detail_menu.ges_events = {}
            end
            detail_menu.ges_events.ZenDetailBlankHold = {
                GestureRange2:new{
                    ges   = "hold",
                    range = Geom2:new{
                        x = 0, y = 0,
                        w = Device3.screen:getWidth(),
                        h = Device3.screen:getHeight(),
                    },
                },
            }
            function detail_menu:onZenDetailBlankHold(arg, ges)
                if show_select_mode_menu() then return true end
                local fm = get_file_manager()
                if fm and fm.file_chooser and fm.file_chooser.showFileDialog then
                    fm.file_chooser:showFileDialog({
                        _zen_group_files       = sorted_files,
                        _zen_group_name        = group_name,
                        _zen_is_folder_view    = tab_id ~= "status",
                        _zen_sort_cb           = function()
                            -- Sorts the books shown when an option is picked:
                            -- book sources may change them while it's open.
                            showDetailSortDialog(group_name, tab_id, self, files,
                                function(collate, reverse)
                                    return sortDetailFiles(files, collate, reverse)
                                end)
                        end,
                        _zen_display_cb        = function()
                            showDisplayModeDialog(self, tab_id, group_name)
                        end,
                        _zen_filter_refresh_cb = function()
                            -- Rebuild item_table with new filter: close and reopen.
                            UIManager:close(detail_menu)
                            showDetailView(group_item, injectNavbar, tab_id, navbar_tab_id, opener)
                        end,
                    })
                end
                return true
            end
        end
        UIManager:show(detail_menu)
        UIManager:nextTick(function()
            -- Restore page if returning from reader (detail view was open)
            local dstate = State.library_state
            if dstate and dstate.detail_group == group_name then
                detail_menu.page = dstate.detail_page or 1
                State.library_state = nil
            end
            detail_menu:updateItems()
            if detail_menu._zen_status_refresh then detail_menu:_zen_status_refresh() end
        end)
        return detail_menu, true
    end

    function M.showGroupContextMenu(group_name, files, tab_id, menu, options)
        if show_select_mode_menu() then return true end
        if type(group_name) ~= "string" or type(files) ~= "table" then return false end
        local fm = get_file_manager()
        if not (fm and fm.file_chooser and fm.file_chooser.showFileDialog) then
            return false
        end
        local hide_actions = type(options) == "table" and options.hide_actions == true
        fm.file_chooser:showFileDialog({
            _zen_group_files = files,
            _zen_group_name = group_name,
            _zen_sort_cb = not hide_actions and function()
                showDetailSortDialog(group_name, tab_id, nil, files)
            end or nil,
            _zen_display_cb = not hide_actions and function()
                showDisplayModeDialog(menu, tab_id, group_name)
            end or nil,
        })
        return true
    end

    function M.showSourceContextMenu(tab_id, menu, options)
        if show_select_mode_menu() then return true end
        options = type(options) == "table" and options or {}
        local fm = get_file_manager()
        if not (fm and fm.file_chooser and fm.file_chooser.showFileDialog) then
            return false
        end

        local _ = require("gettext")
        if tab_id == "to_be_read" then
            local files = options.files
            if type(files) ~= "table" then
                files = require("common/books/tbr_index").getAll({
                    include_new = book_status.includeNewInTBREnabled(),
                    collate = get_detail_collate(tab_id, tab_id, "title"),
                    reverse = get_detail_reverse(tab_id, tab_id, false),
                })
                files = apply_status_filter(files, tab_id)
            end
            local count = tonumber(options.item_count) or #files
            fm.file_chooser:showFileDialog({
                _zen_group_files = files,
                _zen_group_name = _("To Be Read"),
                _zen_group_subtitle = count == 1 and _("1 book")
                    or (tostring(count) .. " " .. _("books")),
                _zen_sort_cb = options.sort_cb or function()
                    showDetailSortDialog(tab_id, tab_id, menu, files)
                end,
                _zen_display_cb = function()
                    showDisplayModeDialog(menu, tab_id)
                end,
            })
            return true
        end

        if tab_id ~= "authors" and tab_id ~= "series"
                and tab_id ~= "languages" and tab_id ~= "tags" then
            return false
        end
        local label = tab_id == "authors" and _("Authors")
            or tab_id == "languages" and _("Languages")
            or tab_id == "tags" and _("Tags") or _("Series")
        local count = tonumber(options.item_count)
        if not count then
            local db = require("common/data/db_bookinfo")
            local groups = tab_id == "authors" and db.getGroupedByAuthor()
                or tab_id == "languages" and db.getGroupedByLanguage()
                or tab_id == "tags" and db.getGroupedByTags()
                or db.getGroupedBySeries()
            count = type(groups) == "table" and #groups or 0
        end
        local subtitle
        if tab_id == "authors" then
            subtitle = count == 1 and _("1 author")
                or (tostring(count) .. " " .. _("authors"))
        elseif tab_id == "languages" then
            subtitle = count == 1 and _("1 language")
                or (tostring(count) .. " " .. _("languages"))
        elseif tab_id == "tags" then
            subtitle = count == 1 and _("1 tag")
                or (tostring(count) .. " " .. _("tags"))
        else
            subtitle = count == 1 and _("1 series")
                or (tostring(count) .. " " .. _("series"))
        end
        fm.file_chooser:showFileDialog({
            _zen_group_files = {},
            _zen_group_name = label,
            _zen_group_subtitle = subtitle,
            _zen_sort_cb = function() showGroupSortDialog(tab_id, menu) end,
            _zen_display_cb = function() showDisplayModeDialog(menu, tab_id) end,
        })
        return true
    end

    ctx.showDetailView = showDetailView
end
