-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- The Authors, Series, Languages and Tags lists, and direct tag and status views.
return function(ctx)
    local State = require("common/core/state")
    local MetadataIndexer = require("modules/library/group_view/metadata_indexer")
    local StandalonePage = require("modules/library/pages/standalone_page")
    local M, get_root_menu, clear_root_menu = ctx.M, ctx.get_root_menu, ctx.clear_root_menu
    local reopen_root_view, refresh_shared_state, setup_display_mode = ctx.reopen_root_view, ctx.refresh_shared_state, ctx.setup_display_mode
    local clean_nav, build_group_item_table, any_root_open = ctx.clean_nav, ctx.build_group_item_table, ctx.any_root_open
    local rebuild_open_roots, show_select_mode_menu = ctx.rebuild_open_roots, ctx.show_select_mode_menu

    local showGroupView
    showGroupView = function(tab_id, injectNavbar, groups)
        local active_menu = get_root_menu(tab_id)
        if active_menu then return active_menu, false end
        local _ = require("gettext")
        local UIManager = require("ui/uimanager")

        local title
        if tab_id == "authors" then
            title = _("Authors")
        elseif tab_id == "languages" then
            title = _("Languages")
        elseif tab_id == "tags" then
            title = _("Tags")
        else
            title = _("Series")
        end
        local item_table = build_group_item_table(groups, tab_id)
        -- No up-folder at the root group list level.

        local menu = StandalonePage.create_menu{
            name = tab_id,
            title = title,
            item_table = item_table,
            onMenuSelect = function(menu_self, item)
                if item.is_go_up then
                    if menu_self.close_callback then menu_self.close_callback()
                    else UIManager:close(menu_self) end
                    return
                end
                if item._zen_files then
                    ctx.showDetailView(item, injectNavbar, tab_id)
                end
            end,
            onMenuHold = function(menu_self, item)
                if item._zen_files then
                    return M.showGroupContextMenu(
                        item.text, item._zen_files, tab_id, menu_self)
                end
                return show_select_mode_menu()
            end,
            updateItems = function() end,
        }
        StandalonePage.prepare_shell(menu)

        -- Install display mode (mosaic/list) and set _zen_group_view sentinel
        local mode_type = setup_display_mode(menu, true, tab_id)
        -- For classic mode (no CoverBrowser), restore the base updateItems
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
        local orig_group_on_close_widget = menu.onCloseWidget
        function menu:onCloseWidget(...)
            clear_root_menu(tab_id, self)
            if orig_group_on_close_widget then
                return orig_group_on_close_widget(self, ...)
            end
        end

        clean_nav(menu, title)

        if injectNavbar then
            injectNavbar(menu, tab_id)
        end

        if tab_id == "authors" then
            ctx.authors_menu = menu
        elseif tab_id == "languages" then
            ctx.languages_menu = menu
        elseif tab_id == "tags" then
            ctx.tags_menu = menu
        else
            ctx.series_menu = menu
        end

        -- Add blank-space hold gesture handler for context menu
        local Device2 = require("device")
        if Device2:isTouchDevice() then
            local GestureRange = require("ui/gesturerange")
            local Geom         = require("ui/geometry")
            if not menu.ges_events then
                menu.ges_events = {}
            end
            menu.ges_events.ZenGroupBlankHold = {
                GestureRange:new{
                    ges   = "hold",
                    range = Geom:new{
                        x = 0, y = 0,
                        w = Device2.screen:getWidth(),
                        h = Device2.screen:getHeight(),
                    },
                },
            }
            function menu:onZenGroupBlankHold(arg, ges)
                return M.showSourceContextMenu(tab_id, self, {
                    item_count = self.item_table and #self.item_table or 0,
                })
            end
        end

        UIManager:show(menu)
        -- updateItems was stubbed during Menu:new to skip the premature init-time call.
        -- Trigger the real render now via nextTick, after the menu has been dimensioned.
        UIManager:nextTick(function()
            -- Restore page if returning from reader
            local state = State.library_state
            local restore_detail = state and state.tab == tab_id and state.detail_group
            if state and state.tab == tab_id then
                menu.page = state.page or 1
            end
            if not restore_detail then
                State.library_state = nil
            end
            menu:updateItems()
            if menu._zen_status_refresh then menu:_zen_status_refresh() end
            -- Re-open the specific group folder that was open before reader.
            -- Guard: showFiles post-hook may have already opened it synchronously.
            if restore_detail then
                local detail_name = state.detail_group
                local already_open = false
                for _i, dm in ipairs(ctx.detail_menus) do
                    if dm._zen_group_name == detail_name then already_open = true; break end
                end
                if not already_open then
                    UIManager:nextTick(function()
                        for _i, item in ipairs(item_table) do
                            if item.text == detail_name and item._zen_files then
                                ctx.showDetailView(item, injectNavbar, tab_id)
                                break
                            end
                        end
                    end)
                end
            end
        end)
        -- Books never listed in the Library have no metadata to group by yet.
        MetadataIndexer.start(any_root_open, rebuild_open_roots)
        return menu, true
    end

    -- Public API for the navbar's tab callbacks.
    function M.showAuthorsView(injectNavbar)
        if ctx.authors_menu then return ctx.authors_menu, false end
        refresh_shared_state()
        local groups = require("common/data/db_bookinfo").getGroupedByAuthor()
        return showGroupView("authors", injectNavbar, groups)
    end

    function M.showSeriesView(injectNavbar)
        if ctx.series_menu then return ctx.series_menu, false end
        refresh_shared_state()
        local groups = require("common/data/db_bookinfo").getGroupedBySeries()
        return showGroupView("series", injectNavbar, groups)
    end

    function M.showLanguagesView(injectNavbar)
        if ctx.languages_menu then return ctx.languages_menu, false end
        refresh_shared_state()
        local groups = require("common/data/db_bookinfo").getGroupedByLanguage()
        return showGroupView("languages", injectNavbar, groups)
    end

    function M.showTagsView(injectNavbar)
        if ctx.tags_menu then return ctx.tags_menu, false end
        refresh_shared_state()
        local groups = require("common/data/db_bookinfo").getGroupedByTags()
        return showGroupView("tags", injectNavbar, groups)
    end

    -- Opens one tag directly, for custom navbar tabs that target a specific tag.
    function M.showTagDetail(tag_name, injectNavbar, navbar_tab_id)
        if type(tag_name) ~= "string" or tag_name == "" then return end
        refresh_shared_state()
        local files = require("common/data/db_bookinfo").getTagBooks(tag_name) or {}
        return ctx.showDetailView(
            { text = tag_name, _zen_files = files }, injectNavbar, "tags", navbar_tab_id)
    end

    function M.showStatusView(status, label, injectNavbar, navbar_tab_id)
        if type(status) ~= "string" or status == "" then return end
        refresh_shared_state()
        local index = require("common/books/tbr_index")
        return ctx.showDetailView({
            text = label or status,
            _zen_load_files = function()
                return index.getByStatuses({ [status] = true })
            end,
        }, injectNavbar, "status", navbar_tab_id)
    end
end
