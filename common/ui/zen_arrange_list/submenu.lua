-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Arrange list part: submenus, their tap handlers and the settings row hold.
---@param pctx table
return function(pctx)
    local InfoMessage = require("ui/widget/infomessage")
    local SortWidget = require("ui/widget/sortwidget")
    local UIManager = require("ui/uimanager")
    local ButtonFeedback = require("common/ui/button_feedback")
    local TruncatedTextMessage = require("common/ui/truncated_text_message")
    local OptionalProvider = require("common/core/optional_provider")
    local ArrangeState = require("common/ui/arrange_state")
    local DispatcherMenu = require("common/core/dispatcher_menu")
    local has_submenu, item_is_enabled = pctx.has_submenu, pctx.item_is_enabled
    local commit_arrange_order, item_submenu_title = pctx.commit_arrange_order, pctx.item_submenu_title
    local repopulate, extend_settings_resume = pctx.repopulate, pctx.extend_settings_resume
    local update_menu_enabled_state, update_dynamic_text = pctx.update_menu_enabled_state, pctx.update_dynamic_text
    local find_resume_item, background_refresh_count = pctx.find_resume_item, pctx.background_refresh_count
    local complete_menu_callback, refresh_after_callbacks = pctx.complete_menu_callback, pctx.refresh_after_callbacks
    local back_to_settings_root, remember_settings_resume = pctx.back_to_settings_root, pctx.remember_settings_resume
    local move_focus_right_from_header, get_focused_item = pctx.move_focus_right_from_header, pctx.get_focused_item
    local configure_title_bar, install_top_menu_gestures = pctx.configure_title_bar, pctx.install_top_menu_gestures
    local apply_settings_row_metrics = pctx.apply_settings_row_metrics
    local suppress_page_centering, suppress_footer_button = pctx.suppress_page_centering, pctx.suppress_footer_button
    local suppress_footer_page_button = pctx.suppress_footer_page_button
    local sync_pagination_footer, apply_icon_rows = pctx.sync_pagination_footer, pctx.apply_icon_rows
    local sync_done_action, install_titlebar_focus = pctx.sync_done_action, pctx.install_titlebar_focus
    local discard_background_refreshes, is_toggle_tap = pctx.discard_background_refreshes, pctx.is_toggle_tap
    local is_arrange_handle_tap = pctx.is_arrange_handle_tap

    local show_submenu
    local install_submenu_tap_handlers
    local install_root_tap_handlers

    local function flash_submenu_row(row)
        local frame = row._zen_arrange_row_frame
        ButtonFeedback.flash(frame and frame.dimen)
    end

    local function open_submenu_for_item(sort_widget, item, resume_path, resume_in_background)
        if not (sort_widget and item and has_submenu(item)
                and item_is_enabled(item)) then
            return false
        end
        commit_arrange_order(sort_widget)
        local sub_items = item.sub_item_table
        if type(item.sub_item_table_func) == "function" then
            sub_items = item.sub_item_table_func(sort_widget._zen_menu_proxy)
        end
        local submenu = show_submenu(item_submenu_title(item), sub_items, function()
            if sort_widget._zen_arrange_refresh then
                sort_widget:_zen_arrange_refresh()
            else
                repopulate(sort_widget)
            end
        end, {
            close_arrange = sort_widget._zen_arrange_close_all,
            done_visible_func = sort_widget._zen_done_visible_func,
            hide_close = item._zen_arrange_no_close or sort_widget._zen_menu_proxy._zen_hide_close,
            menu_mode = sort_widget._zen_menu_mode,
            refresh_func = type(item.sub_item_table_func) == "function" and function()
                return item.sub_item_table_func(sort_widget._zen_menu_proxy)
            end or nil,
            plugin = sort_widget._zen_plugin,
            settings_resume = extend_settings_resume(sort_widget._zen_settings_resume, item),
            resume_path = resume_path,
            resume_in_background = resume_in_background,
            restore_parent = resume_in_background and sort_widget or nil,
        })
        return submenu ~= nil
    end

    local function open_resume_item(sort_widget, item, resume_path)
        if open_submenu_for_item(sort_widget, item, resume_path, true) then return true end
        if item._zen_settings_submenu ~= true then return false end
        local callback = item.callback
        if type(callback) ~= "function" and type(item.callback_func) == "function" then
            callback = item.callback_func()
        end
        if type(callback) ~= "function" then return false end
        local previous_resume_path = pctx.pending_callback_resume_path
        if #resume_path > 0 then
            pctx.pending_callback_resume_path = {}
            for _i, key in ipairs(resume_path) do
                pctx.pending_callback_resume_path[#pctx.pending_callback_resume_path + 1] = key
            end
        end
        sort_widget.invisible = false
        callback(sort_widget._zen_menu_proxy)
        pctx.pending_callback_resume_path = previous_resume_path
        return true
    end

    local function ensure_submenu_callbacks(items)
        if type(items) ~= "table" then return end
        for _i, item in ipairs(items) do
            if not item.hold_callback and has_submenu(item) then
                local submenu_item = item
                item._zen_arrange_submenu_hold = true
                item.hold_callback = function(parent, refresh)
                    local sub_items = submenu_item.sub_item_table
                    if type(submenu_item.sub_item_table_func) == "function" then
                        sub_items = submenu_item.sub_item_table_func()
                    end
                    show_submenu(item_submenu_title(submenu_item), sub_items, refresh, {
                        hide_close = submenu_item._zen_arrange_no_close or parent and parent._zen_hide_close,
                        plugin = parent and parent._zen_plugin,
                    })
                end
            end
            if item.hold_callback and has_submenu(item) then
                item._zen_arrange_submenu_on_tap = true
            end
            ensure_submenu_callbacks(item.sub_item_table)
        end
    end

    show_submenu = function(title, items, refresh, opts)
        if type(items) ~= "table" or #items == 0 then return end
        opts = opts or {}
        if opts.menu_mode then update_menu_enabled_state(items) end
        ensure_submenu_callbacks(items)
        update_dynamic_text(items)

        local resume_item
        if opts.resume_in_background and type(opts.resume_path) == "table" and #opts.resume_path > 0 then
            resume_item = find_resume_item(items, opts.resume_path[1])
        end
        local refresh_count = resume_item and background_refresh_count()

        local sort_widget
        local menu_proxy
        local close_submenu_and_arrange
        local refresh_lists
        local menu_callback_complete = opts.menu_mode and function(item)
            complete_menu_callback(item, refresh_lists, close_submenu_and_arrange)
        end
        refresh_lists = function()
            if menu_proxy and type(menu_proxy.item_table) == "table" and menu_proxy.item_table ~= items then
                items = menu_proxy.item_table
            elseif type(opts.refresh_func) == "function" then
                local refreshed = opts.refresh_func()
                if type(refreshed) == "table" then
                    items = refreshed
                    menu_proxy.item_table = items
                end
            end
            if opts.menu_mode then update_menu_enabled_state(items) end
            ensure_submenu_callbacks(items)
            update_dynamic_text(items)
            refresh_after_callbacks(items, refresh_lists, menu_proxy, menu_callback_complete)
            if sort_widget then
                sort_widget.item_table = items
                repopulate(sort_widget)
            end
            if refresh then refresh() end
        end

        menu_proxy = {
            _zen_settings_resume = opts.settings_resume,
            _zen_plugin = opts.plugin,
            _zen_hide_close = opts.hide_close, -- inherited by nested submenus
            item_table_stack = {},
            item_table = items,
            backToUpperMenu = function()
                if #menu_proxy.item_table_stack > 0 then
                    items = table.remove(menu_proxy.item_table_stack)
                    menu_proxy.item_table = items
                    refresh_lists()
                    return
                end
                if sort_widget then
                    local current = sort_widget
                    sort_widget = nil
                    current:onClose()
                end
            end,
            backToSettingsRoot = function()
                close_submenu_and_arrange()
                back_to_settings_root()
                return true
            end,
            updateItems = function(self)
                refresh_lists()
            end,
            closeMenu = function()
                close_submenu_and_arrange()
                return true
            end,
            onClose = function()
                close_submenu_and_arrange()
                return true
            end,
            handleEvent = function()
                return false
            end,
        }
        refresh_after_callbacks(items, refresh_lists, menu_proxy, menu_callback_complete)
        sort_widget = SortWidget:new{
            title = title,
            item_table = items,
            sort_disabled = false,
            covers_fullscreen = true,
            invisible = resume_item ~= nil,
        }
        sort_widget.item_margin = 0
        sort_widget:_populateItems()
        sort_widget.sort_disabled = true
        sort_widget._zen_arrange_close_all = opts.close_arrange
        sort_widget._zen_done_visible_func = opts.done_visible_func
        sort_widget._zen_menu_mode = opts.menu_mode == true
        sort_widget._zen_plugin = opts.plugin
        sort_widget._zen_menu_proxy = menu_proxy
        sort_widget._zen_arrange_refresh = refresh_lists
        sort_widget._zen_settings_resume = opts.settings_resume

        local orig_on_close = sort_widget.onClose
        local function close_submenu(self, restore_parent)
            if restore_parent and opts.restore_parent then
                opts.restore_parent.invisible = false
            end
            DispatcherMenu.flush(menu_proxy)
            remember_settings_resume(self)
            self.invisible = false -- as in close_arrange
            local result = orig_on_close(self)
            if refresh then refresh() end
            return result
        end
        sort_widget.onClose = function(self)
            return close_submenu(self, true)
        end
        sort_widget.onCancelOrClose = sort_widget.onClose

        sort_widget.key_events = sort_widget.key_events or {}
        sort_widget.key_events.FocusRight = nil
        sort_widget.key_events.AlternativeFocusRight = nil
        sort_widget.key_events.ZenArrangeOpenSubmenu = {
            { "Right" },
            event = "ZenArrangeOpenSubmenu",
        }
        sort_widget.onZenArrangeOpenSubmenu = function(self)
            if move_focus_right_from_header(self) then return true end
            open_submenu_for_item(self, get_focused_item(self))
            return true
        end

        close_submenu_and_arrange = function()
            if sort_widget then
                local current = sort_widget
                sort_widget = nil
                close_submenu(current, false)
            end
            if type(opts.close_arrange) == "function" then opts.close_arrange() end
        end
        sort_widget._zen_arrange_close_all = close_submenu_and_arrange
        configure_title_bar(sort_widget, {
            plugin = opts.plugin,
            hide_close = opts.hide_close,
            back_callback = function()
                menu_proxy:backToUpperMenu()
                return true
            end,
            back_hold_callback = function()
                back_to_settings_root()
                close_submenu_and_arrange()
                return true
            end,
            close_callback = function()
                close_submenu_and_arrange()
                OptionalProvider.get("settings_page").closeActive()
                return true
            end,
        })
        install_top_menu_gestures(sort_widget)
        apply_settings_row_metrics(sort_widget)
        sort_widget:_populateItems()
        suppress_page_centering(sort_widget)
        suppress_footer_button(sort_widget.footer_cancel)
        suppress_footer_button(sort_widget.footer_ok)
        suppress_footer_button(sort_widget.footer_first_up)
        suppress_footer_button(sort_widget.footer_last_down)
        suppress_footer_page_button(sort_widget)
        sync_pagination_footer(sort_widget)
        apply_icon_rows(sort_widget)
        install_submenu_tap_handlers(sort_widget)

        local orig_populate = sort_widget._populateItems
        sort_widget._populateItems = function(self, ...)
            update_dynamic_text(self.item_table)
            apply_settings_row_metrics(self)
            local result = orig_populate(self, ...)
            suppress_page_centering(self)
            suppress_footer_button(self.footer_cancel)
            suppress_footer_button(self.footer_ok)
            suppress_footer_button(self.footer_first_up)
            suppress_footer_button(self.footer_last_down)
            suppress_footer_page_button(self)
            sync_pagination_footer(self)
            apply_icon_rows(self)
            install_submenu_tap_handlers(self)
            sync_done_action(self)
            install_titlebar_focus(self)
            return result
        end
        sync_done_action(sort_widget)
        install_titlebar_focus(sort_widget)

        if resume_item then
            discard_background_refreshes(refresh_count)
            UIManager:show(sort_widget)
            table.remove(opts.resume_path, 1)
            if not open_resume_item(sort_widget, resume_item, opts.resume_path) then
                sort_widget.invisible = false
                UIManager:setDirty(sort_widget, "ui")
            end
        else
            UIManager:show(sort_widget)
        end
        return sort_widget
    end

    local function on_settings_row_hold(row)
        if row.show_parent._zen_arrange_enabled then return true end
        local item = row.item
        -- Native menus: same hold contract as TouchMenu:onMenuHold.
        if row.show_parent._zen_menu_mode and item_is_enabled(item) then
            local menu = row.show_parent._zen_menu_proxy
            local hold_callback = type(item.hold_callback_func) == "function"
                and item.hold_callback_func()
                or not item._zen_arrange_submenu_hold
                    and (item._zen_arrange_orig_hold_callback or item.hold_callback)
            if type(hold_callback) == "function" then
                if item.hold_keep_menu_open == false then menu:closeMenu() end
                hold_callback(menu, item)
                return true
            end
        end
        local help_text = type(item.help_text_func) == "function"
            and item.help_text_func(row.show_parent._zen_menu_proxy) or item.help_text
        if help_text then
            UIManager:show(InfoMessage:new{ text = help_text })
        elseif row._zen_settings_text_truncated then
            TruncatedTextMessage.show(ArrangeState.stripSubmenuCaret(item.text),
                row._zen_arrange_row_frame and row._zen_arrange_row_frame.dimen)
        end
        return true
    end

    install_submenu_tap_handlers = function(sort_widget)
        if not sort_widget or not sort_widget.main_content then return end
        for _i, child in ipairs(sort_widget.main_content) do
            local item = type(child) == "table" and child.item or nil
            if item and (sort_widget._zen_menu_mode or item.help_text or item.help_text_func)
                    and not child._zen_arrange_menu_hold_patched then
                child._zen_arrange_menu_hold_patched = true
                child.onHoldTouch = on_settings_row_hold
            end
            if item and (sort_widget._zen_menu_mode or item._zen_settings_submenu == true)
                    and not child._zen_arrange_menu_tap_patched then
                child._zen_arrange_menu_tap_patched = true
                local orig_on_tap = child.onTap
                child.onTap = function(row, arg, ges)
                    if not item_is_enabled(item) then return true end
                    if item._zen_settings_submenu == true then flash_submenu_row(row) end
                    return orig_on_tap(row, arg, ges)
                end
            end
            if item and item._zen_arrange_submenu_on_tap and not child._zen_arrange_submenu_tap_patched then
                child._zen_arrange_submenu_tap_patched = true
                child.onTap = function(row, _arg, ges)
                    if not item_is_enabled(item) then
                        return true
                    end
                    if item.checked_func and ges and is_toggle_tap(row, ges.pos) then
                        ArrangeState.toggleItem(item)
                        if not row.show_parent._zen_menu_mode then
                            repopulate(row.show_parent)
                        end
                        return true
                    end
                    flash_submenu_row(row)
                    open_submenu_for_item(row.show_parent, item)
                    return true
                end
            end
        end
    end

    install_root_tap_handlers = function(sort_widget)
        if not sort_widget or not sort_widget.main_content then return end
        for _i, child in ipairs(sort_widget.main_content) do
            local item = type(child) == "table" and child.item or nil
            if item and not child._zen_arrange_root_hold_patched then
                child._zen_arrange_root_hold_patched = true
                child.onHoldTouch = on_settings_row_hold
            end
            if item and not child._zen_arrange_root_tap_patched then
                child._zen_arrange_root_tap_patched = true
                child.onTap = function(row, _arg, ges)
                    if not item_is_enabled(item) then
                        return true
                    end
                    if ges and is_arrange_handle_tap(row, ges.pos) then return true end
                    local action = ArrangeState.rootTapAction(
                        item,
                        ges and is_toggle_tap(row, ges.pos)
                    )
                    if action == "toggle" then
                        ArrangeState.toggleItem(item)
                        if not row.show_parent._zen_menu_mode then
                            repopulate(row.show_parent)
                        end
                        return true
                    end
                    if action == "submenu" then
                        flash_submenu_row(row)
                        open_submenu_for_item(row.show_parent, item)
                    elseif action == "callback" then
                        if item._zen_settings_submenu == true then flash_submenu_row(row) end
                        item:callback()
                        if not row.show_parent._zen_menu_mode then
                            repopulate(row.show_parent)
                        end
                    end
                    return true
                end
            end
        end
    end

    pctx.show_submenu, pctx.install_root_tap_handlers = show_submenu, install_root_tap_handlers
    pctx.open_submenu_for_item, pctx.open_resume_item = open_submenu_for_item, open_resume_item
    pctx.ensure_submenu_callbacks = ensure_submenu_callbacks
end
