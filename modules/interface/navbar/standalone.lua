-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Putting the bar under standalone views such as History, Favorites and Collections.
return function(ctx)
    local Blitbuffer = require("ffi/blitbuffer")
    local Device = require("device")
    local FileManager = require("apps/filemanager/filemanager")
    local UIManager = require("ui/uimanager")
    local VerticalGroup = require("ui/widget/verticalgroup")
    local utils = require("common/core/utils")
    local StandalonePage = require("modules/library/pages/standalone_page")
    local State = require("common/core/state")
    local Screen = require("device").screen
    local closeStandaloneView, createNavBar = ctx.closeStandaloneView, ctx.createNavBar
    local getVisibleTabs, get_shared, isGroupViewTab = ctx.getVisibleTabs, ctx.get_shared, ctx.isGroupViewTab
    local is_navbar_enabled, onStandaloneNavbarInjected = ctx.is_navbar_enabled, ctx.onStandaloneNavbarInjected
    local open_default_tab, open_tab = ctx.open_default_tab, ctx.open_tab
    local preventStandaloneSwipeClose = ctx.preventStandaloneSwipeClose
    local refreshAfterNavbarPageSwitch = ctx.refreshAfterNavbarPageSwitch
    local refreshStandaloneAfterResize = ctx.refreshStandaloneAfterResize
    local retainHomeBelowFileManager = ctx.retainHomeBelowFileManager
    local runTabCallback, setActiveTab = ctx.runTabCallback, ctx.setActiveTab
    local setSelectedWidgetFocus = ctx.setSelectedWidgetFocus
    local shouldCloseStandaloneBeforeAction = ctx.shouldCloseStandaloneBeforeAction
    local shouldTrackActiveTab, zen_plugin = ctx.shouldTrackActiveTab, ctx.zen_plugin

    -- Inject the navbar into standalone views (History, Favorites, Collections).

    ctx.injectStandaloneNavbar = function(menu, view_tab_id)
        if not menu or not menu[1] then return end
        menu._zen_navbar_tab_id = view_tab_id
        if type(menu._zen_library_bg_reopen) ~= "function" then
            menu._zen_library_bg_reopen = function()
                return open_tab(view_tab_id)
            end
        end
        if menu._zen_standalone_navbar_injected then return end
        ctx.syncActiveTabLabel(view_tab_id)
        StandalonePage.enable_filemanager_dispatch(menu)
        preventStandaloneSwipeClose(menu)
        if not is_navbar_enabled() then
            return
        end

        -- Suppress the invisible page-info tap target ("go to letter/page" dialog)
        if menu.page_info_text then
            menu.page_info_text.tap_input  = nil
            menu.page_info_text.hold_input = nil
        end

        local onStandaloneTap
        -- Highlights the view's tab; nil while no tab is visible.
        local function buildStandaloneNavBar()
            local saved_active = ctx.active_tab
            ctx.active_tab = view_tab_id
            local nb = createNavBar()
            ctx.active_tab = saved_active
            if nb then
                nb.onTapNavBar = onStandaloneTap
                -- The view may put its own bar in the navbar's place (Home's edit mode).
                if menu._zen_navbar_override then menu._zen_navbar_override(nb) end
            end
            return nb
        end
        menu._zen_standalone_navbar_injected = true

        -- Override tap handler for standalone view context
        onStandaloneTap = function(self_nb, _arg, ges)
            local tapped_id = self_nb:getTappedTabId(ges.pos)
            if not tapped_id then return false end

            -- Already in this view: close detail to return to group, or scroll to first page
            if tapped_id == view_tab_id then
                if view_tab_id == "home" and State.home_advance and State.home_advance() then
                    return true
                end
                local is_collection_detail = menu._zen_collection_detail == true
                local is_detail = menu.name == "authors_detail"
                    or menu.name == "series_detail"
                    or menu.name == "languages_detail"
                    or menu.name == "tags_detail"
                    or is_collection_detail
                local page_changed = is_detail or (menu.page or 1) ~= 1
                if is_collection_detail and type(menu.onReturn) == "function" then
                    menu:onReturn()
                    local features = zen_plugin.config and zen_plugin.config.features
                    local manager = menu._manager
                    local hide_underlines = get_shared("hideMenuUnderlines")
                    if type(features) == "table"
                            and features.browser_hide_underline == true
                            and manager and manager.coll_list
                            and type(hide_underlines) == "function" then
                        hide_underlines(manager.coll_list)
                    end
                elseif is_detail then
                    if menu.close_callback then
                        menu.close_callback()
                    elseif menu.onClose then
                        menu:onClose()
                    else
                        UIManager:close(menu)
                    end
                else
                    menu.page = 1
                    menu:updateItems()
                end
                if page_changed then refreshAfterNavbarPageSwitch() end
                return true
            end

            if not shouldTrackActiveTab(tapped_id) then
                if shouldCloseStandaloneBeforeAction(menu, tapped_id) then
                    closeStandaloneView(menu)
                end
                runTabCallback(tapped_id, view_tab_id)
                return true
            end

            -- Close this standalone view first
            if tapped_id == "books" then
                setActiveTab(tapped_id)
                if menu.name ~= "home"
                        or not retainHomeBelowFileManager(FileManager.instance, menu) then
                    closeStandaloneView(menu)
                end
                runTabCallback(tapped_id, view_tab_id)
                return true
            end

            local keep_home = menu.name == "home"
                and isGroupViewTab(tapped_id)
            if not keep_home then closeStandaloneView(menu) end

            -- Update FM navbar active tab only for persistent views.
            if shouldTrackActiveTab(tapped_id) then
                setActiveTab(tapped_id)
            end

            -- Execute the tapped tab's callback
            runTabCallback(tapped_id, view_tab_id)

            return true
        end
        local navbar = buildStandaloneNavBar()

        -- Expand dimen to full screen so gestures and repaints cover the navbar area
        menu.dimen.h = Screen:getHeight()
        onStandaloneNavbarInjected(menu)
        -- Suppress the spurious partial_page_repaint nextTick forceRePaint that fires
        -- after updateItems on initial load — the UIManager:show() paint already covers it.
        menu._zen_no_forced_repaint = true

        -- Wrap with navbar below,
        -- opaque background to prevent FM navbar bleed-through
        local FrameContainer = require("ui/widget/container/framecontainer")
        local body_widget = menu[1]
        local vg_children = { align = "left" }
        table.insert(vg_children, body_widget)
        if navbar then table.insert(vg_children, navbar) end

        local vg = VerticalGroup:new(vg_children)
        menu._zen_navbar_height = navbar and navbar:getSize().h or 0
        local function resizeStandaloneBody(navbar_h)
            local screen_w = Screen:getWidth()
            local screen_h = Screen:getHeight()
            local body_h = screen_h - navbar_h
            if body_h < 1 then body_h = screen_h end
            menu.width = screen_w
            menu.height = body_h
            if menu.dimen then
                menu.dimen.w = screen_w
                menu.dimen.h = screen_h
            end
            if menu.inner_dimen then
                menu.inner_dimen.w = screen_w - 2 * (menu.border_size or 0)
                menu.inner_dimen.h = body_h
            end
            if type(body_widget) == "table" then
                body_widget.width = screen_w
                body_widget.height = body_h
                if body_widget.dimen then
                    body_widget.dimen.w = screen_w
                    body_widget.dimen.h = body_h
                end
                if body_widget.inner_dimen then
                    body_widget.inner_dimen.w = screen_w - 2 * (menu.border_size or 0)
                    body_widget.inner_dimen.h = body_h
                end
                local content_widget = body_widget[1]
                if type(content_widget) == "table" then
                    if content_widget.dimen then
                        content_widget.dimen.w = menu.inner_dimen.w
                        content_widget.dimen.h = menu.inner_dimen.h
                    end
                    for i = 1, #content_widget do
                        local child = content_widget[i]
                        if type(child) == "table" and child.dimen then
                            child.dimen.w = menu.inner_dimen.w
                            child.dimen.h = menu.inner_dimen.h
                        end
                    end
                end
                if body_widget.resetLayout then body_widget:resetLayout() end
            end
            if menu._zen_stats_rebuild then menu:_zen_stats_rebuild() end
            refreshStandaloneAfterResize(menu)
            if vg.resetLayout then vg:resetLayout() end
            if menu[1] and menu[1].resetLayout then menu[1]:resetLayout() end
        end
        resizeStandaloneBody(menu._zen_navbar_height)
        local reopenStandaloneAfterResize
        menu._zen_reinject_navbar = function()
            local new_nb = buildStandaloneNavBar()
            menu._zen_navbar_refresh_pending = nil
            local new_h = new_nb and new_nb:getSize().h or 0
            local old_h = menu._zen_navbar_height or new_h
            if new_h ~= old_h and menu.name == "home" then
                local Home = get_shared("home")
                if Home and Home.showHomeView then
                    UIManager:close(menu)
                    Home.showHomeView(ctx.injectStandaloneNavbar)
                    return "reopened"
                end
            end
            local is_group_view = menu.name == "authors"
                or menu.name == "series"
                or menu.name == "languages"
                or menu.name == "tags"
                or menu.name == "to_be_read"
                or menu.name == "authors_detail"
                or menu.name == "series_detail"
                or menu.name == "languages_detail"
                or menu.name == "tags_detail"
                or menu.name == "status_detail"
            local is_booklist_view = view_tab_id == "history"
                or view_tab_id == "favorites"
                or view_tab_id == "collections"
                or view_tab_id == "kindle"
            if new_h ~= old_h
                    and (is_group_view or is_booklist_view)
                    and reopenStandaloneAfterResize then
                reopenStandaloneAfterResize()
                return "reopened"
            end
            menu._zen_navbar_height = new_h
            vg[2] = new_nb
            resizeStandaloneBody(new_h)
            menu[1].background = Blitbuffer.COLOR_WHITE -- Wallpaper painting clears this retained fill.
            UIManager:setDirty(menu, "ui")
        end

        -- Rebuilds the bar in place when its height stays, else as a new navbar.
        menu._zen_rebuild_navbar_in_place = function()
            local new_nb = buildStandaloneNavBar()
            local old_nb = vg[2]
            if not (new_nb and old_nb and new_nb:getSize().h == old_nb:getSize().h) then
                if new_nb then new_nb:free() end
                return menu._zen_reinject_navbar()
            end
            old_nb:free()
            vg[2] = new_nb
            vg:resetLayout()
            return true
        end

        reopenStandaloneAfterResize = function()
            if menu._zen_standalone_reopen_scheduled then return false end
            menu._zen_standalone_reopen_scheduled = true
            utils.closeWidgetsAbove(menu)
            if menu.close_callback then menu.close_callback()
            elseif menu.onClose then menu:onClose()
            else UIManager:close(menu) end
            if menu._zen_close_stack then menu._zen_close_stack() end
            UIManager:nextTick(function()
                setActiveTab(view_tab_id)
                runTabCallback(view_tab_id)
            end)
            return false
        end

        function menu:onSetRotationMode(rotation)
            if rotation ~= nil and rotation ~= Screen:getRotationMode() then
                local fm = FileManager.instance
                if fm and type(fm.onSetRotationMode) == "function" then
                    fm:onSetRotationMode(rotation)
                else
                    Screen:setRotationMode(rotation)
                    UIManager:onRotation()
                end
                reopenStandaloneAfterResize()
                return true
            end
            return false
        end

        function menu:onScreenResize()
            return reopenStandaloneAfterResize()
        end

        function menu:onSetDimensions()
            return reopenStandaloneAfterResize()
        end

        menu[1] = FrameContainer:new{
            background = Blitbuffer.COLOR_WHITE,
            bordersize = 0,
            padding = 0,
            margin = 0,
            vg,
        }

        -- Key nav for standalone views (group view, history, favorites, etc.)
        local has_keys = Device:hasKeys()
        if has_keys and not menu._zen_navbar_key_patched then
            menu._zen_navbar_key_patched = true

            menu.key_events = menu.key_events or {}
            menu.key_events.ZenNavbarFocusLeft = {
                { "Left" },
                event = "ZenNavbarFocusLeft",
            }
            menu.key_events.ZenNavbarFocusRight = {
                { "Right" },
                event = "ZenNavbarFocusRight",
            }
            menu.key_events.ZenNavbarFocusUp = {
                { "Up" },
                event = "ZenNavbarFocusUp",
            }
            menu.key_events.ZenNavbarFocusDown = {
                { "Down" },
                event = "ZenNavbarFocusDown",
            }
            menu.key_events.ZenNavbarConfirm = {
                { "Press" },
                { "Return" },
                event = "ZenNavbarConfirm",
            }

            local function repaintStandaloneNavbar()
                if menu._zen_reinject_navbar then
                    menu._zen_reinject_navbar()
                end
            end

            local function focusStandaloneNavbar(vis_tabs)
                setSelectedWidgetFocus(menu, false)
                ctx.navbar_focused_idx = 1
                for i, tab in ipairs(vis_tabs) do
                    if tab.id == view_tab_id then
                        ctx.navbar_focused_idx = i; break
                    end
                end
            end

            local function activateStandaloneTab()
                local vis_tabs = getVisibleTabs()
                local idx = ctx.navbar_focused_idx
                ctx.navbar_focused_idx = nil
                local tab = vis_tabs and vis_tabs[idx]
                if not tab then return end
                local tapped_id = tab.id
                if tapped_id == view_tab_id then
                    if view_tab_id == "home" and State.home_advance and State.home_advance() then return end
                    local page_changed = (menu.page or 1) ~= 1
                    menu.page = 1; menu:updateItems()
                    if page_changed then refreshAfterNavbarPageSwitch() end
                    return
                end
                if not shouldTrackActiveTab(tapped_id) then
                    if shouldCloseStandaloneBeforeAction(menu, tapped_id) then
                        closeStandaloneView(menu)
                    end
                    runTabCallback(tapped_id, view_tab_id)
                    return
                end
                if tapped_id == "books" then
                    setActiveTab(tapped_id)
                    if menu.name ~= "home"
                            or not retainHomeBelowFileManager(FileManager.instance, menu) then
                        closeStandaloneView(menu)
                    end
                    runTabCallback(tapped_id, view_tab_id)
                    return
                end
                closeStandaloneView(menu)
                if shouldTrackActiveTab(tapped_id) then
                    setActiveTab(tapped_id)
                end
                runTabCallback(tapped_id, view_tab_id)
            end

            local function moveStandaloneNavbar(m, dx, dy)
                local vis_tabs = getVisibleTabs()
                local n = #vis_tabs
                if n > 0 then
                    if ctx.navbar_focused_idx then
                        if dy == -1 then
                            ctx.navbar_focused_idx = nil
                            setSelectedWidgetFocus(m, true)
                            repaintStandaloneNavbar(); return true
                        elseif dx == -1 then
                            ctx.navbar_focused_idx = ((ctx.navbar_focused_idx - 2) % n) + 1
                            repaintStandaloneNavbar(); return true
                        elseif dx == 1 then
                            ctx.navbar_focused_idx = (ctx.navbar_focused_idx % n) + 1
                            repaintStandaloneNavbar(); return true
                        end
                        return true
                    end
                    if dy == 1 and (not m.selected or not m.layout
                            or not m.layout[m.selected.y + 1]) then
                        focusStandaloneNavbar(vis_tabs)
                        repaintStandaloneNavbar(); return true
                    end
                end
                return false
            end

            local cls_sfm = menu.onFocusMove
            local cls_sp = menu.onPress

            function menu:onZenNavbarFocusLeft()
                if moveStandaloneNavbar(self, -1, 0) then return true end
                return cls_sfm and cls_sfm(self, { -1, 0 })
            end

            function menu:onZenNavbarFocusRight()
                if moveStandaloneNavbar(self, 1, 0) then return true end
                return cls_sfm and cls_sfm(self, { 1, 0 })
            end

            function menu:onZenNavbarFocusUp()
                if moveStandaloneNavbar(self, 0, -1) then return true end
                return cls_sfm and cls_sfm(self, { 0, -1 })
            end

            function menu:onZenNavbarFocusDown()
                if moveStandaloneNavbar(self, 0, 1) then return true end
                return cls_sfm and cls_sfm(self, { 0, 1 })
            end

            function menu:onZenNavbarConfirm()
                if ctx.navbar_focused_idx then
                    activateStandaloneTab(); return true
                end
                return cls_sp and cls_sp(self)
            end

            -- D-pad moves arrive as FocusMove events, not onKeyPress.
            menu.onFocusMove = function(m, args)
                local dx = args and args[1] or 0
                local dy = args and args[2] or 0
                if moveStandaloneNavbar(m, dx, dy) then return true end
                return cls_sfm and cls_sfm(m, args)
            end

            local cls_skp = menu.onKeyPress
            menu.onKeyPress = function(m, key)
                local is_menu_key = key == "Menu"
                if not is_menu_key and type(key) == "table"
                        and type(key.match) == "function" then
                    is_menu_key = key:match({ "Menu" })
                end
                if is_menu_key then
                    local fm = FileManager.instance
                    local fm_menu = fm and fm.menu
                    if fm_menu and type(fm_menu.onShowMenu) == "function" then
                        return fm_menu:onShowMenu()
                    end
                end
                local vis_tabs = getVisibleTabs()
                if #vis_tabs > 0 and ctx.navbar_focused_idx then
                    if key == "Return" or key == "Press" then
                        activateStandaloneTab(); return true
                    end
                end
                return cls_skp and cls_skp(m, key)
            end

            menu.onPress = function(m)
                if ctx.navbar_focused_idx then
                    activateStandaloneTab(); return true
                end
                return cls_sp and cls_sp(m)
            end

            -- Back event (fired by key_events regardless of physical key name).
            menu.onBack = function(m)
                if ctx.navbar_focused_idx then
                    ctx.navbar_focused_idx = nil
                    setSelectedWidgetFocus(m, true)
                    repaintStandaloneNavbar(); return true
                end
                local fm = FileManager.instance
                if view_tab_id == "home" and fm then
                    setActiveTab("books")
                    if not retainHomeBelowFileManager(fm, m) then
                        closeStandaloneView(m)
                    end
                    runTabCallback("books", view_tab_id)
                    return true
                end
                if m.close_callback then m.close_callback()
                elseif m.onClose then m:onClose()
                else UIManager:close(m) end
                return true
            end
        end

        if not has_keys and view_tab_id == "home" then
            menu.onBack = function(m)
                local fm = FileManager.instance
                if fm then
                    setActiveTab("books")
                    if not retainHomeBelowFileManager(fm, m) then
                        closeStandaloneView(m)
                    end
                    runTabCallback("books", view_tab_id)
                    return true
                end
                if m.close_callback then m.close_callback()
                elseif m.onClose then m:onClose()
                else UIManager:close(m) end
                return true
            end

            -- Physical Home button: close this standalone view and return to
            -- the default navbar tab, same as pressing Home from the main FM.
            menu.key_events = menu.key_events or {}
            menu.key_events.Home = { { "Home" } }
            function menu:onHome()
                ctx.navbar_focused_idx = nil
                closeStandaloneView(self)
                open_default_tab()
                return true
            end
        end

        -- Top south swipe → open KOReader menu is handled globally by
        -- menu_top_swipe (class-level patch on Menu.onSwipe).
    end
end
