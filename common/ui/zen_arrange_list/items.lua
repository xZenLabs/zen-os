-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Arrange list part: title bar, top menu gestures, item labels, resume and callback refresh.
---@param pctx table
return function(pctx)
    local Geom = require("ui/geometry")
    local GestureRange = require("ui/gesturerange")
    local UIManager = require("ui/uimanager")
    local _ = require("gettext")
    local SettingsTitleBar = require("common/ui/zen_settings_titlebar")
    local OptionalProvider = require("common/core/optional_provider")
    local ArrangeState = require("common/ui/arrange_state")
    local icons = require("common/ui/icons/inline_icon_map")
    local State = require("common/core/state")
    local get_plus_icon_path, item_is_enabled = pctx.get_plus_icon_path, pctx.item_is_enabled

    local function top_menu() return OptionalProvider.get("menu_top_swipe") end

    local repopulate
    local function back_to_settings_root()
        local settings_page = State.settings_page
        if settings_page and settings_page.backToRootMenu then
            if settings_page._deferred_arrange_parent then
                settings_page._deferred_arrange_parent = nil
                settings_page.invisible = false
            end
            return settings_page:backToRootMenu()
        end
        return false
    end

    local function commit_arrange_order(sort_widget)
        if sort_widget and type(sort_widget._zen_arrange_commit_order) == "function" then
            return sort_widget:_zen_arrange_commit_order()
        end
        return false
    end

    local function configure_title_bar(sort_widget, opts)
        opts = opts or {}
        local old_title_bar = sort_widget and sort_widget.title_bar
        local content = sort_widget and sort_widget[1] and sort_widget[1][1]
        local frame_content = content and content[1]
        local vertical_group = frame_content and frame_content[1]
        if not (old_title_bar and vertical_group) then return end

        -- add_callback(menu_proxy) runs directly; add_item_table opens a submenu.
        local add_callback = opts.add_callback
        if not add_callback and type(opts.add_item_table) == "table" and #opts.add_item_table > 0 then
            add_callback = function(_menu_proxy)
                pctx.show_submenu(opts.add_title or "", opts.add_item_table, function()
                    if sort_widget._zen_arrange_refresh then
                        sort_widget:_zen_arrange_refresh()
                    else
                        repopulate(sort_widget)
                    end
                end, {
                    close_arrange = opts.close_arrange,
                    plugin = opts.plugin,
                })
            end
        end
        local default_action = add_callback and {
            file = get_plus_icon_path(),
            icon = "plus",
            callback = function()
                commit_arrange_order(sort_widget)
                add_callback(sort_widget._zen_menu_proxy)
                return true
            end,
        } or nil

        local function close_with(callback)
            if type(callback) == "function" then return callback() end
            return sort_widget:onClose()
        end

        local title_bar = SettingsTitleBar:new{
            width = sort_widget.dimen.w,
            title = sort_widget.title,
            back_visible = opts.back_visible ~= false,
            close_visible = not opts.hide_close,
            search_visible = false,
            title_full_width = true,
            action = default_action,
            plugin = opts.plugin,
            show_parent = sort_widget,
            back_callback = function() return close_with(opts.back_callback) end,
            back_hold_callback = function() return close_with(opts.back_hold_callback) end,
            close_callback = function() return close_with(opts.close_callback) end,
        }
        title_bar._zen_arrange_default_action = default_action
        vertical_group[1] = title_bar
        sort_widget.title_bar = title_bar
        sort_widget.onShowWidgetMenu = function() return top_menu().open() end
        if vertical_group.resetLayout then vertical_group:resetLayout() end
        old_title_bar:free()

        local orig_onCloseWidget = sort_widget.onCloseWidget
        sort_widget.onCloseWidget = function(self, ...)
            title_bar:clearStatusRefresh()
            if orig_onCloseWidget then return orig_onCloseWidget(self, ...) end
        end
    end

    local function install_top_menu_gestures(sort_widget)
        if not sort_widget or sort_widget._zen_top_menu_gestures then return end
        sort_widget._zen_top_menu_gestures = true
        sort_widget.ges_events.Tap = {
            GestureRange:new{
                ges = "tap",
                range = Geom:new{
                    x = sort_widget.dimen.x,
                    y = sort_widget.dimen.y,
                    w = sort_widget.dimen.w,
                    h = top_menu().getTapHeight(sort_widget.title_bar),
                },
            },
        }

        local original_handle_event = sort_widget.handleEvent
        sort_widget.handleEvent = function(self, event)
            if event.handler == "onGesture" then
                local gesture = event.args[1]
                if gesture and gesture.ges == "tap"
                        and not top_menu().isInsideHeaderControl(self.title_bar, gesture.pos) then
                    local handled = top_menu().handleTap(self.title_bar, gesture)
                    if handled ~= nil then return handled end
                end
            elseif event.handler == "onTap" then -- the header band's tap: the rows would take it as theirs
                self:onTap(nil, event.args[2])
                return true
            end
            return original_handle_event(self, event)
        end

        local original_on_tap = sort_widget.onTap
        sort_widget.onTap = function(self, arg, gesture)
            local handled = top_menu().handleTap(self.title_bar, gesture)
            if handled ~= nil then return handled end
            if original_on_tap then return original_on_tap(self, arg, gesture) end
        end

        local original_on_swipe = sort_widget.onSwipe
        sort_widget.onSwipe = function(self, arg, gesture)
            local handled = top_menu().handleSwipe(gesture)
            if handled ~= nil then return handled end
            if original_on_swipe then return original_on_swipe(self, arg, gesture) end
        end
    end

    local function strip_submenu_caret(text)
        return ArrangeState.stripSubmenuCaret(text)
    end

    local function has_submenu(item)
        return type(item) == "table"
            and (type(item.sub_item_table) == "table"
                or type(item.sub_item_table_func) == "function")
    end

    local function item_base_text(item)
        if type(item) ~= "table" then return nil end
        if type(item.text_func) == "function" then
            return strip_submenu_caret(item.text_func())
        end
        if item._zen_arrange_base_text == nil then
            item._zen_arrange_base_text = strip_submenu_caret(item.text)
        end
        return item._zen_arrange_base_text
    end

    local function strip_value_suffix(text)
        return ArrangeState.stripValueSuffix(text)
    end

    local function item_submenu_title(item)
        return item.sub_title or strip_value_suffix(item_base_text(item)) or item.text
    end

    local function resume_item_key(item)
        return item and (item._zen_settings_resume_key or item.orig_item or item_base_text(item))
    end

    local function find_resume_item(items, key)
        for _i, item in ipairs(items or {}) do
            if resume_item_key(item) == key then return item end
        end
    end

    local function extend_settings_resume(resume, item)
        if not (resume and resume.opener) then return nil end
        local path = {}
        for _i, key in ipairs(resume.path or {}) do path[#path + 1] = key end
        local key = resume_item_key(item)
        if type(key) ~= "string" then return nil end
        path[#path + 1] = key
        return { opener = resume.opener, path = path }
    end

    local function remember_settings_resume(sort_widget)
        local resume = sort_widget and sort_widget._zen_settings_resume
        if not (resume and resume.opener) then return end
        OptionalProvider.get("settings_page").noteArrangeRoute(resume)
    end

    local function update_dynamic_text(items)
        if type(items) ~= "table" then return end
        for _i, item in ipairs(items) do
            local text = item_base_text(item)
            if has_submenu(item) and type(text) == "string" then
                item.text = text .. ArrangeState.SUBMENU_CARET
            elseif text ~= nil then
                item.text = text
            end
        end
    end

    local function update_menu_enabled_state(items)
        if type(items) ~= "table" then return end
        for _i, item in ipairs(items) do
            if type(item) == "table" then
                if not item._zen_menu_original_dim_set then
                    item._zen_menu_original_dim = item.dim
                    item._zen_menu_original_dim_set = true
                end
                item.dim = not item_is_enabled(item) or item._zen_menu_original_dim
                update_menu_enabled_state(item.sub_item_table)
            end
        end
    end

    repopulate = function(sort_widget)
        if not sort_widget then return end
        sort_widget:_populateItems()
        UIManager:setDirty(sort_widget, "ui")
    end

    -- Show a Done action that closes the whole stack while done_visible_func is true.
    local function sync_done_action(sort_widget)
        local visible = sort_widget._zen_done_visible_func
        local title_bar = sort_widget.title_bar
        if not (visible and title_bar and type(title_bar.setAction) == "function") then return end
        title_bar:setAction(visible() and {
            text = icons.check .. "  " .. _("Done"),
            callback = function()
                sort_widget._zen_menu_proxy:closeMenu()
                return true
            end,
        } or title_bar._zen_arrange_default_action)
    end

    local function install_titlebar_focus(sort_widget)
        if not (sort_widget and sort_widget.layout) then return end
        local title_bar = sort_widget.title_bar
        if title_bar and type(title_bar.installFocusLayout) == "function" then
            title_bar:installFocusLayout(sort_widget)
            return
        end
        local left_button = title_bar and title_bar.left_button
        if not left_button then return end
        local first = sort_widget.layout[1]
        if first and first[1] == left_button then return end
        table.insert(sort_widget.layout, 1, { left_button })
        if sort_widget.selected then
            sort_widget.selected.y = (sort_widget.selected.y or 1) + 1
        end
    end

    local function move_focus_right_from_header(sort_widget)
        local title_bar = sort_widget and sort_widget.title_bar
        local focused = sort_widget and sort_widget.getFocusItem and sort_widget:getFocusItem()
        if title_bar and type(title_bar.containsFocus) == "function"
                and title_bar:containsFocus(focused) then
            sort_widget:onFocusMove({ 1, 0 })
            return true
        end
        return false
    end

    local function refresh_after_callbacks(items, refresh, menu_proxy, callback_complete)
        if type(items) ~= "table" or type(refresh) ~= "function" then return end
        for _i, item in ipairs(items) do
            if (type(item.callback) == "function" or type(item.callback_func) == "function")
                    and (not item._zen_arrange_refresh_wrapped
                        or item._zen_arrange_refresh_proxy ~= menu_proxy) then
                local orig_callback = item._zen_arrange_orig_callback or item.callback
                item.callback = function(...)
                    local callback = type(item.callback_func) == "function"
                        and item.callback_func() or orig_callback
                    if type(callback) ~= "function" then return end
                    local result = callback(menu_proxy, select(2, ...))
                    if callback_complete then
                        callback_complete(item)
                    else
                        refresh()
                    end
                    return result
                end
                item._zen_arrange_orig_callback = orig_callback
                item._zen_arrange_refresh_proxy = menu_proxy
                item._zen_arrange_refresh_wrapped = true
            end
            if type(item.hold_callback) == "function"
                    and (not item._zen_arrange_hold_wrapped
                        or item._zen_arrange_hold_proxy ~= menu_proxy) then
                local orig_hold_callback = item._zen_arrange_orig_hold_callback
                    or item.hold_callback
                item.hold_callback = function(_item, callback_refresh, ...)
                    return orig_hold_callback(menu_proxy, callback_refresh, ...)
                end
                item._zen_arrange_orig_hold_callback = orig_hold_callback
                item._zen_arrange_hold_proxy = menu_proxy
                item._zen_arrange_hold_wrapped = true
            end
            refresh_after_callbacks(item.sub_item_table, refresh, menu_proxy, callback_complete)
        end
    end

    local function complete_menu_callback(item, refresh, close)
        if type(item.checked_func) == "function" then
            if item.check_callback_closes_menu then
                close()
            elseif not item.check_callback_updates_menu then
                refresh()
            end
        elseif item.keep_menu_open then
            refresh()
        else
            close()
        end
    end

    pctx.repopulate, pctx.back_to_settings_root = repopulate, back_to_settings_root
    pctx.commit_arrange_order, pctx.configure_title_bar = commit_arrange_order, configure_title_bar
    pctx.install_top_menu_gestures, pctx.has_submenu = install_top_menu_gestures, has_submenu
    pctx.item_submenu_title, pctx.find_resume_item = item_submenu_title, find_resume_item
    pctx.extend_settings_resume, pctx.remember_settings_resume = extend_settings_resume, remember_settings_resume
    pctx.update_dynamic_text, pctx.update_menu_enabled_state = update_dynamic_text, update_menu_enabled_state
    pctx.sync_done_action, pctx.install_titlebar_focus = sync_done_action, install_titlebar_focus
    pctx.move_focus_right_from_header = move_focus_right_from_header
    pctx.refresh_after_callbacks, pctx.complete_menu_callback = refresh_after_callbacks, complete_menu_callback
end
