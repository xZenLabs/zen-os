-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

local SortWidget = require("ui/widget/sortwidget")
local UIManager = require("ui/uimanager")
local OptionalProvider = require("common/core/optional_provider")
local DispatcherMenu = require("common/core/dispatcher_menu")
local State = require("common/core/state")

---@class ZenArrangeList
local M = {}

local PARTS = "common/ui/zen_arrange_list/"
local pctx = {}
for _i, part in ipairs({ "footer", "rows", "items", "drag", "submenu" }) do
    require(PARTS .. part)(pctx)
end
local update_menu_enabled_state, update_dynamic_text = pctx.update_menu_enabled_state, pctx.update_dynamic_text
local ensure_submenu_callbacks, find_resume_item = pctx.ensure_submenu_callbacks, pctx.find_resume_item
local background_refresh_count, refresh_after_callbacks = pctx.background_refresh_count, pctx.refresh_after_callbacks
local complete_menu_callback, cancel_item_drag_hold = pctx.complete_menu_callback, pctx.cancel_item_drag_hold
local cancel_drag_unfocus, commit_arrange_order = pctx.cancel_drag_unfocus, pctx.commit_arrange_order
local back_to_settings_root, remember_settings_resume = pctx.back_to_settings_root, pctx.remember_settings_resume
local activate_keyboard_target = pctx.activate_keyboard_target
local move_focus_right_from_header = pctx.move_focus_right_from_header
local get_focused_arrange_target, open_submenu_for_item = pctx.get_focused_arrange_target, pctx.open_submenu_for_item
local get_focused_item, configure_title_bar = pctx.get_focused_item, pctx.configure_title_bar
local install_top_menu_gestures = pctx.install_top_menu_gestures
local apply_settings_row_metrics = pctx.apply_settings_row_metrics
local suppress_page_centering, suppress_footer_button = pctx.suppress_page_centering, pctx.suppress_footer_button
local suppress_footer_page_button = pctx.suppress_footer_page_button
local sync_pagination_footer, apply_icon_rows = pctx.sync_pagination_footer, pctx.apply_icon_rows
local install_arrange_handle_layout = pctx.install_arrange_handle_layout
local install_root_tap_handlers = pctx.install_root_tap_handlers
local install_arrange_movement, install_arrange_paging = pctx.install_arrange_movement, pctx.install_arrange_paging
local install_dpad_handle_controls = pctx.install_dpad_handle_controls
local install_touch_handle_drag, sync_done_action = pctx.install_touch_handle_drag, pctx.sync_done_action
local install_titlebar_focus = pctx.install_titlebar_focus
local discard_background_refreshes, open_resume_item = pctx.discard_background_refreshes, pctx.open_resume_item
local show_submenu, repopulate = pctx.show_submenu, pctx.repopulate

---@param opts? table
---@return table
function M.show(opts)
    opts = opts or {}
    local callback_resume_path = pctx.pending_callback_resume_path
    pctx.pending_callback_resume_path = nil
    local arrange_enabled = opts.allow_arrange ~= false
    local menu_mode = opts.menu_mode == true
    local item_table = opts.item_table or {}
    if menu_mode then update_menu_enabled_state(item_table) end
    update_dynamic_text(item_table)
    ensure_submenu_callbacks(item_table)

    local settings_resume = type(opts.settings_resume) == "table"
        and opts.settings_resume or nil
    if not settings_resume and not menu_mode and State.settings_page then
        settings_resume = OptionalProvider.get("settings_page").claimArrangeRoute()
    end
    local resume_item
    local resume_path
    if type(callback_resume_path) == "table" and #callback_resume_path > 0 then
        resume_path = {}
        for _i, key in ipairs(callback_resume_path) do
            resume_path[#resume_path + 1] = key
        end
        resume_item = find_resume_item(item_table, resume_path[1])
    elseif settings_resume and #settings_resume.path > 0 then
        resume_path = {}
        for _i, key in ipairs(settings_resume.path) do
            resume_path[#resume_path + 1] = key
        end
        resume_item = find_resume_item(item_table, resume_path[1])
        if resume_item then
            settings_resume = {
                opener = settings_resume.opener,
                path = {},
                deferred_parent = settings_resume.deferred_parent,
            }
        end
    end
    local refresh_count = resume_item and background_refresh_count()

    local menu_proxy
    local menu_callback_complete
    local sort_widget = SortWidget:new{
        title = opts.title or "",
        item_table = item_table,
        callback = opts.callback,
        sort_disabled = not arrange_enabled,
        covers_fullscreen = true,
        invisible = resume_item ~= nil,
    }
    sort_widget.item_margin = 0
    sort_widget:_populateItems()
    sort_widget._zen_arrange_enabled = arrange_enabled
    sort_widget._zen_menu_mode = menu_mode
    sort_widget._zen_plugin = opts.plugin
    sort_widget._zen_arrange_refresh = function(self)
        if type(opts.refresh_func) == "function" then
            local refreshed = opts.refresh_func()
            if type(refreshed) == "table" then
                item_table = refreshed
                self.item_table = item_table
                ensure_submenu_callbacks(item_table)
                update_dynamic_text(item_table)
            end
        end
        if menu_mode then update_menu_enabled_state(item_table) end
        if menu_proxy then
            menu_proxy.item_table = item_table
            refresh_after_callbacks(item_table, function()
                sort_widget:_zen_arrange_refresh()
            end, menu_proxy, menu_callback_complete)
        end
        self:_populateItems()
    end
    menu_proxy = {
        _zen_settings_resume = settings_resume,
        _zen_plugin = opts.plugin,
        item_table = item_table,
        updateItems = function(self)
            if type(self.item_table) == "table" and self.item_table ~= item_table then
                item_table = self.item_table
                sort_widget.item_table = item_table
            end
            sort_widget:_zen_arrange_refresh()
        end,
        closeMenu = function()
            return sort_widget:_zen_arrange_close_all()
        end,
        onClose = function()
            return sort_widget:_zen_arrange_close_all()
        end,
        handleEvent = function()
            return false
        end,
    }
    sort_widget._zen_menu_proxy = menu_proxy
    sort_widget._zen_done_visible_func = opts.done_visible_func
    menu_callback_complete = menu_mode and function(item)
        complete_menu_callback(item, function()
            sort_widget:_zen_arrange_refresh()
        end, function()
            sort_widget:_zen_arrange_close_all()
        end)
    end
    refresh_after_callbacks(item_table, function()
        sort_widget:_zen_arrange_refresh()
    end, menu_proxy, menu_callback_complete)
    sort_widget._zen_arrange_order_dirty = false
    sort_widget._zen_arrange_commit_order = function(self)
        if not self._zen_arrange_order_dirty then return false end
        if self.callback then self:callback() end
        self._zen_arrange_order_dirty = false
        return true
    end
    local orig_on_close = sort_widget.onClose
    local function show_deferred_parent()
        local parent = settings_resume and settings_resume.deferred_parent
        if not parent then return end
        settings_resume.deferred_parent = nil
        if parent._deferred_arrange_parent then
            parent._deferred_arrange_parent = nil
            parent.invisible = false
        end
    end
    local function close_arrange(restore_parent)
        if sort_widget._zen_arrange_closing then return true end
        sort_widget._zen_arrange_closing = true
        if restore_parent then show_deferred_parent() end
        cancel_item_drag_hold(sort_widget)
        cancel_drag_unfocus(sort_widget)
        DispatcherMenu.flush(menu_proxy)
        commit_arrange_order(sort_widget)
        sort_widget.marked = 0
        sort_widget.orig_item_table = nil
        sort_widget.invisible = false -- UIManager repaints nothing under a hidden widget it closes
        return orig_on_close(sort_widget)
    end
    sort_widget._zen_arrange_close_all = function()
        return close_arrange(false)
    end
    local close_and_go_back
    if type(opts.back_callback) == "function" then
        close_and_go_back = function()
            if sort_widget._zen_arrange_closing then return true end
            sort_widget:_zen_arrange_close_all()
            return opts.back_callback()
        end
    end
    local close_and_restore_parent = function()
        return close_arrange(true)
    end
    sort_widget.onClose = close_and_go_back or close_and_restore_parent
    sort_widget.onCancelOrClose = sort_widget.onClose
    sort_widget._zen_settings_resume = settings_resume
    local title_opts = {
        add_title = opts.add_title,
        add_item_table = opts.add_item_table,
        add_callback = opts.add_callback,
        close_arrange = sort_widget._zen_arrange_close_all,
        plugin = opts.plugin,
        back_visible = opts.back_visible,
        back_callback = close_and_go_back or close_and_restore_parent,
        back_hold_callback = function()
            if close_and_go_back then return close_and_go_back() end
            if not menu_mode then back_to_settings_root() end
            sort_widget._zen_arrange_close_all()
            return true
        end,
        close_callback = function()
            if not menu_mode then remember_settings_resume(sort_widget) end
            sort_widget._zen_arrange_close_all()
            if not menu_mode then
                OptionalProvider.get("settings_page").closeActive()
            end
            return true
        end,
    }

    local orig_on_press = sort_widget.onPress
    sort_widget.onPress = function(self)
        if activate_keyboard_target(self) then return true end
        return orig_on_press and orig_on_press(self)
    end
    sort_widget.key_events = sort_widget.key_events or {}
    sort_widget.key_events.ZenArrangeToggleReturn = {
        { "Return" },
        event = "ZenArrangeToggle",
    }
    sort_widget.onZenArrangeToggle = function(self)
        return self:onPress()
    end
    sort_widget.key_events.FocusRight = nil
    sort_widget.key_events.AlternativeFocusRight = nil
    sort_widget.key_events.ZenArrangeOpenSubmenu = {
        { "Right" },
        event = "ZenArrangeOpenSubmenu",
    }
    sort_widget.onZenArrangeOpenSubmenu = function(self)
        if move_focus_right_from_header(self) then return true end
        if arrange_enabled and get_focused_arrange_target(self) then
            return self:onFocusMove({ 1, 0 })
        end
        if open_submenu_for_item(self, get_focused_item(self)) then return true end
        return true
    end

    configure_title_bar(sort_widget, title_opts)
    install_top_menu_gestures(sort_widget)
    apply_settings_row_metrics(sort_widget)
    sort_widget:_populateItems()
    suppress_page_centering(sort_widget)
    suppress_footer_button(sort_widget.footer_cancel)
    suppress_footer_button(sort_widget.footer_first_up)
    suppress_footer_button(sort_widget.footer_last_down)
    suppress_footer_button(sort_widget.footer_ok)
    suppress_footer_page_button(sort_widget)
    sync_pagination_footer(sort_widget)
    apply_icon_rows(sort_widget)
    install_arrange_handle_layout(sort_widget)
    install_root_tap_handlers(sort_widget)
    if arrange_enabled then
        install_arrange_movement(sort_widget)
        install_arrange_paging(sort_widget)
        install_dpad_handle_controls(sort_widget)
        install_touch_handle_drag(sort_widget)
    end
    local orig_populate = sort_widget._populateItems
    sort_widget._populateItems = function(self, ...)
        update_dynamic_text(self.item_table)
        apply_settings_row_metrics(self)
        local result = orig_populate(self, ...)
        suppress_page_centering(self)
        suppress_footer_button(self.footer_cancel)
        suppress_footer_button(self.footer_first_up)
        suppress_footer_button(self.footer_last_down)
        suppress_footer_button(self.footer_ok)
        suppress_footer_page_button(self)
        sync_pagination_footer(self)
        apply_icon_rows(self)
        install_arrange_handle_layout(self)
        install_root_tap_handlers(self)
        sync_done_action(self)
        install_titlebar_focus(self)
        return result
    end
    sync_done_action(sort_widget)
    install_titlebar_focus(sort_widget)

    if resume_item then
        discard_background_refreshes(refresh_count)
        UIManager:show(sort_widget)
        table.remove(resume_path, 1)
        if not open_resume_item(sort_widget, resume_item, resume_path) then
            sort_widget.invisible = false
            UIManager:setDirty(sort_widget, "ui")
        end
    else
        UIManager:show(sort_widget)
    end
    if opts.open_add_on_show and type(opts.add_item_table) == "table" and #opts.add_item_table > 0 then
        UIManager:nextTick(function()
            show_submenu(opts.add_title or "", opts.add_item_table, function()
                if sort_widget._zen_arrange_refresh then
                    sort_widget:_zen_arrange_refresh()
                else
                    repopulate(sort_widget)
                end
            end, {
                close_arrange = sort_widget._zen_arrange_close_all,
                plugin = opts.plugin,
            })
        end)
    end
    return sort_widget
end

return M
