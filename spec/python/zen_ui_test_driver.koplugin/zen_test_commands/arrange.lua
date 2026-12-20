-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Arrange page commands.
local H = require("zen_test_commands/helpers")
local Event = require("ui/event")
local UIManager = require("ui/uimanager")
local active_arrange_widget, filemanager_status_height = H.active_arrange_widget, H.filemanager_status_height
local filemanager_status_y, find_settings_row_style = H.filemanager_status_y, H.find_settings_row_style
local focus_position, has_focus_feedback = H.focus_position, H.has_focus_feedback
local is_focus_target, settings_row_alignment = H.is_focus_target, H.settings_row_alignment
local settings_row_standard, widget_height, widget_y = H.settings_row_standard, H.widget_height, H.widget_y
local unknown = H.unknown

local function row_id(item)
    return item.zen_id or type(item.orig_item) == "string" and item.orig_item
        or type(item.orig_entry) == "table" and item.orig_entry.id or false
end

return {
    arrange_page_state = function(params)
        local widget = active_arrange_widget()
        local title_bar = widget and widget.title_bar
        if not title_bar then
            return { ok = false, error = "arrange page unavailable" }
        end
        local labels, ids = {}, {} -- ids[i] is false for a row without an id
        local checked = {}
        local submenu_indices = {}
        for item_i, item in ipairs(widget.item_table or {}) do
            ids[#ids + 1] = row_id(item)
            local label = item._zen_arrange_base_text or item.text or ""
            if type(item.text_func) == "function" then
                local ok_text, value = pcall(item.text_func)
                if ok_text and type(value) == "string" then label = value end
            end
            labels[#labels + 1] = label
            local value = false
            if type(item.checked_func) == "function" then
                local ok_checked, is_checked = pcall(item.checked_func)
                if ok_checked then value = is_checked == true end
            end
            checked[#checked + 1] = value
            if type(item.sub_item_table) == "table"
                    or type(item.sub_item_table_func) == "function" or item._zen_settings_submenu == true then
                submenu_indices[#submenu_indices + 1] = item_i
            end
        end
        local first_row = widget.main_content and widget.main_content[2]
        local focus_frame = first_row and first_row[1] and first_row[1][1]
        local focused = widget.getFocusItem and widget:getFocusItem()
        local drop_refresh_modes = widget._zen_test_refresh_modes
        widget._zen_test_capture_refresh_modes = false
        local handle_focus_visible = false
        for _row_i, row in ipairs(widget.main_content or {}) do
            local handle = row._zen_arrange_handle
            if handle and (handle.invert == true or handle._focused == true
                    or (handle.inner_bordersize or 0) > 0) then
                handle_focus_visible = true
                break
            end
        end
        return {
            ok = true,
            arrange = {
                title = title_bar.title,
                back_visible = title_bar.back_button ~= nil,
                has_search = title_bar.search_input ~= nil,
                has_more = title_bar.more_button ~= nil,
                has_close = title_bar.close_button ~= nil,
                has_action = title_bar.action_button ~= nil,
                action_icon = title_bar.action_button and title_bar.action_button.image
                    and title_bar.action_button.image.file,
                status_visible = title_bar.status_widget ~= nil,
                status_height = widget_height(title_bar.status_widget),
                status_y = widget_y(title_bar.status_widget),
                status_identity = tostring(title_bar.status_widget),
                filemanager_status_height = filemanager_status_height(),
                filemanager_status_y = filemanager_status_y(),
                marked = widget.marked,
                handle_focused = focused and focused._zen_arrange_handle == true,
                handle_focus_visible = handle_focus_visible,
                item_focused = focused and focused._zen_arrange_content == true,
                toggle_focused = focused and focused._zen_arrange_toggle == true,
                focused_index = focused and focused.index,
                handle_active = widget._zen_handle_active == true,
                dragging = widget._zen_dragging == true,
                item_drag_hold_pending = widget._zen_item_drag_hold ~= nil,
                item_drag_hold_delay = widget._zen_item_drag_hold_delay,
                drag_unfocus_pending = widget._zen_drag_unfocus ~= nil,
                drop_refresh_modes = drop_refresh_modes,
                handle_visible = first_row and first_row._zen_arrange_handle ~= nil,
                item_focusable = first_row
                    and is_focus_target(widget, first_row._zen_arrange_content_focus),
                toggle_focusable = first_row
                    and is_focus_target(widget, first_row._zen_arrange_toggle_focus),
                toggle_focus_border_size = first_row
                    and first_row._zen_arrange_toggle_focus
                    and first_row._zen_arrange_toggle_focus.focus_border_size,
                toggle_focus_feedback = first_row
                    and has_focus_feedback(first_row._zen_arrange_toggle_focus),
                page_count = widget.pages,
                items_per_page = widget.items_per_page,
                pagination_visible = widget.page_info
                    and widget.page_info._zen_arrange_footer_visible == true,
                footer_cancel_hidden = widget.footer_cancel
                    and widget.footer_cancel.skip_paint == true,
                footer_first_hidden = widget.footer_first_up
                    and widget.footer_first_up.skip_paint == true,
                footer_last_hidden = widget.footer_last_down
                    and widget.footer_last_down.skip_paint == true,
                footer_ok_hidden = widget.footer_ok
                    and widget.footer_ok.skip_paint == true,
                row_focusable = focus_frame and focus_frame.focusable == true,
                row_focus_border_size = focus_frame and focus_frame.focus_border_size,
                row_focus_inner_border = focus_frame and focus_frame.focus_inner_border == true,
                row_focus_feedback = has_focus_feedback(focus_frame),
                action_focusable = is_focus_target(widget, title_bar.action_button),
                close_focusable = is_focus_target(widget, title_bar.close_button),
                action_focus_feedback = has_focus_feedback(title_bar.action_button),
                close_focus_feedback = has_focus_feedback(title_bar.close_button),
                row_style = find_settings_row_style(widget.main_content),
                row_alignment = settings_row_alignment(widget.main_content),
                standard_style = settings_row_standard(),
                labels = labels,
                ids = ids,
                checked = checked,
                submenu_indices = submenu_indices,
            },
        }
    end,
    arrange_page_focus_header = function(params)
        local widget = active_arrange_widget()
        local title_bar = widget and widget.title_bar
        local controls = title_bar and title_bar.generateHorizontalLayout
            and title_bar:generateHorizontalLayout()[1]
        local back_x, back_y = focus_position(widget, title_bar and title_bar.back_button)
        local action_x, action_y = focus_position(widget, title_bar and title_bar.action_button)
        local close_x, close_y = focus_position(widget, title_bar and title_bar.close_button)
        if not (back_x and action_x and close_x and controls) then
            return { ok = false, error = "arrange header controls unavailable" }
        end
        widget.selected = { x = back_x, y = back_y }
        widget:onZenArrangeOpenSubmenu()
        local action_focused = widget.selected.x == action_x and widget.selected.y == action_y
        widget:onZenArrangeOpenSubmenu()
        local close_focused = widget.selected.x == close_x and widget.selected.y == close_y
        title_bar.close_button:handleEvent(Event:new("Unfocus"))
        widget.selected = { x = 1, y = back_y + 1 }
        return { ok = true, action_focused = action_focused, close_focused = close_focused }
    end,
    arrange_page_key = function(params)
        local widget = active_arrange_widget()
        if not widget then return { ok = false, error = "arrange page unavailable" } end
        local Key = require("device/key")
        local event_name = params.phase == "release" and "KeyRelease"
            or params.phase == "repeat" and "KeyRepeat"
            or "KeyPress"
        local handled = widget:handleEvent(Event:new(
            event_name,
            Key:new(params.key or "Press", {})
        ))
        return { ok = handled == true, marked = widget.marked }
    end,
    arrange_page_menu = function(params)
        local widget = active_arrange_widget()
        if not widget then return { ok = false, error = "arrange page unavailable" } end
        local FileManager = require("apps/filemanager/filemanager")
        local menu = FileManager.instance and FileManager.instance.menu
        local Key = require("device/key")
        local handled = widget:handleEvent(Event:new(
            "KeyPress",
            Key:new("Menu", {})
        ))
        local menu_open = menu and menu.menu_container ~= nil
        if menu_open and params.close_menu == true
                and type(menu.onCloseFileManagerMenu) == "function" then
            menu:onCloseFileManagerMenu()
        end
        return {
            ok = handled == true,
            marked = widget.marked,
            handle_active = widget._zen_handle_active == true,
            menu_open = menu_open,
        }
    end,
    arrange_page_drag = function(params)
        local widget = active_arrange_widget()
        if not widget then return { ok = false, error = "arrange page unavailable" } end
        if params.track_refresh_modes == true then
            widget._zen_test_refresh_modes = {}
            widget._zen_test_capture_refresh_modes = true
        end
        local rows = {}
        for _i, row in ipairs(widget.main_content or {}) do
            if row._zen_arrange_handle and row._zen_arrange_handle.dimen then
                rows[#rows + 1] = row
            end
        end
        local from_row = rows[tonumber(params.from) or 1]
        local to_row = rows[tonumber(params.to) or 2]
        if not from_row or (not to_row and not params.edge) then
            return { ok = false, error = "arrange handles unavailable" }
        end
        local Geom = require("ui/geometry")
        local function center(dimen)
            return Geom:new{
                x = dimen.x + math.floor(dimen.w / 2),
                y = dimen.y + math.floor(dimen.h / 2),
                w = 0,
                h = 0,
            }
        end
        local from_pos = center(params.start_area == "row"
            and from_row.dimen or from_row._zen_arrange_handle.dimen)
        local to_pos = to_row and center(params.start_area == "row"
            and to_row.dimen or to_row._zen_arrange_handle.dimen)
            or from_pos:copy()
        if params.edge == "left" then
            to_pos = from_pos:copy()
            to_pos.x = widget.dimen.x
        elseif params.edge == "right" then
            to_pos = from_pos:copy()
            to_pos.x = widget.dimen.x + widget.dimen.w - 1
        elseif params.edge == "up" then
            to_pos.y = rows[1]._zen_arrange_handle.dimen.y - 1
        elseif params.edge == "down" then
            local last = rows[#rows]._zen_arrange_handle.dimen
            to_pos.y = last.y + last.h
        end
        local relative = Geom:new{
            x = to_pos.x - from_pos.x,
            y = to_pos.y - from_pos.y,
            w = 0,
            h = 0,
        }
        local started
        local moved = true
        if params.start_gesture == "touch" then
            started = widget:handleEvent(Event:new("Gesture", {
                ges = "touch",
                pos = from_pos,
            }))
        elseif params.start_gesture == "continue" then
            started = widget._zen_dragging == true
            moved = started and widget:handleEvent(Event:new("Gesture", {
                ges = "pan",
                pos = to_pos,
                start_pos = from_pos,
                relative = relative,
            })) or false
        elseif params.start_gesture == "hold" then
            if params.touch_first == true then
                widget:handleEvent(Event:new("Gesture", {
                    ges = "touch",
                    pos = from_pos,
                }))
            end
            started = widget:handleEvent(Event:new("Gesture", {
                ges = "hold",
                pos = from_pos,
            }))
            if params.edge or to_pos.x ~= from_pos.x or to_pos.y ~= from_pos.y then
                moved = widget:handleEvent(Event:new("Gesture", {
                    ges = "hold_pan",
                    pos = to_pos,
                    start_pos = from_pos,
                    relative = relative,
                }))
            end
        elseif params.edge then
            started = widget:handleEvent(Event:new("Gesture", {
                ges = "pan",
                pos = to_pos,
                start_pos = from_pos,
                relative = relative,
            }))
        else
            started = widget:handleEvent(Event:new("Gesture", {
                ges = "pan",
                pos = from_pos,
            }))
            moved = widget:handleEvent(Event:new("Gesture", {
                ges = "pan",
                pos = to_pos,
                start_pos = from_pos,
                relative = relative,
            }))
        end
        local released = true
        if params.release_gesture == "swipe" then
            released = widget:handleEvent(Event:new("Gesture", {
                ges = "swipe",
                direction = to_pos.y >= from_pos.y and "south" or "north",
                pos = from_pos,
                end_pos = to_pos,
                start_pos = from_pos,
                relative = relative,
            }))
        elseif params.release ~= false then
            released = widget:handleEvent(Event:new("Gesture", {
                ges = params.start_gesture == "hold" and "hold_release" or "pan_release",
                pos = to_pos,
                start_pos = from_pos,
                relative = relative,
            }))
        end
        if params.focus_without_unfocus == true then
            local focused = widget.getFocusItem and widget:getFocusItem()
            if focused then focused.onUnfocus = false end
        end
        return {
            ok = started == true and moved == true and released == true,
            marked = widget.marked,
            page = widget.show_page,
            dragging = widget._zen_dragging == true,
            item_drag_hold_pending = widget._zen_item_drag_hold ~= nil,
            item_drag_hold_delay = widget._zen_item_drag_hold_delay,
            drag_unfocus_pending = widget._zen_drag_unfocus ~= nil,
        }
    end,
    arrange_page_turn = function(params)
        local widget = active_arrange_widget()
        if not widget then return { ok = false, error = "arrange page unavailable" } end
        if params.direction == "previous" then
            widget:onPrevPage()
        else
            widget:onNextPage()
        end
        return {
            ok = true,
            marked = widget.marked,
            page = widget.show_page,
            dragging = widget._zen_dragging == true,
            handle_active = widget._zen_handle_active == true,
        }
    end,
    arrange_page_select = function(params)
        local widget = active_arrange_widget()
        local index = tonumber(params.index) or 1
        if not widget then return { ok = false, error = "arrange page unavailable" } end
        if params.id ~= nil then -- the row with this zen_id
            index = nil
            for item_i, item in ipairs(widget.item_table or {}) do
                if row_id(item) == params.id then index = item_i end
            end
            if not index then return { ok = false, error = "arrange row id unavailable" } end
        end
        for _i, row in ipairs(widget.main_content or {}) do
            if row.index == index and type(row.onTap) == "function" then
                local gesture = {}
                if params.toggle then
                    local toggle = row.checkmark_widget
                    if not toggle then return { ok = false, error = "arrange toggle unavailable" } end
                    local pos = toggle.dimen:copy()
                    pos.x, pos.y = pos.x + pos.w / 2, pos.y + pos.h / 2
                    gesture.pos = pos
                end
                local handled = row:onTap(nil, gesture)
                return { ok = handled == true }
            end
        end
        return { ok = false, error = "arrange row unavailable" }
    end,
    arrange_page_back = function(params)
        local widget = active_arrange_widget()
        local button = widget and widget.title_bar and widget.title_bar.back_button
        if not (button and type(button.callback) == "function") then
            return { ok = false, error = "arrange back unavailable" }
        end
        button.callback()
        return { ok = true }
    end,
    arrange_page_hardware_back = function(params)
        local widget = active_arrange_widget()
        if not widget then
            return { ok = false, error = "arrange page unavailable" }
        end
        local Key = require("device/key")
        local handled = widget:handleEvent(Event:new(
            "KeyPress",
            Key:new("Back", {})
        ))
        return { ok = handled == true }
    end,
    arrange_page_close_button = function(params)
        local widget = active_arrange_widget()
        local button = widget and widget.title_bar and widget.title_bar.close_button
        if not (button and type(button.callback) == "function") then
            return { ok = false, error = "arrange close unavailable" }
        end
        button.callback()
        return { ok = true }
    end,
    arrange_page_go_to = function(params)
        local widget = active_arrange_widget()
        local page = tonumber(params.page)
        if not (widget and page and page >= 1 and page <= widget.pages) then
            return { ok = false, error = "arrange page unavailable" }
        end
        widget:onGoToPage(page)
        return { ok = true, page = widget.show_page }
    end,
    arrange_page_top_tap = function(params)
        local widget = active_arrange_widget()
        if not widget then return { ok = false, error = "arrange page unavailable" } end
        local Device = require("device")
        local Geom = require("ui/geometry")
        local FileManager = require("apps/filemanager/filemanager")
        local menu = FileManager.instance and FileManager.instance.menu
        local gesture = {
            ges = "tap",
            pos = Geom:new{
                x = math.floor(Device.screen:getWidth() * (tonumber(params.x_ratio) or 0.5)),
                y = math.floor(Device.screen:getHeight() * (tonumber(params.y_ratio) or 0.01)),
                w = 0,
                h = 0,
            },
        }
        local handled = widget:handleEvent(Event:new("Gesture", gesture))
        local current = active_arrange_widget()
        local menu_open = menu and menu.menu_container ~= nil
        if menu_open and params.close_menu == true
                and type(menu.onCloseFileManagerMenu) == "function" then
            menu:onCloseFileManagerMenu()
        end
        return {
            ok = handled == true,
            same_widget = current == widget,
            marked = current and current.marked,
            title = current and current.title_bar and current.title_bar.title,
            menu_open = menu_open,
        }
    end,
    arrange_page_top_swipe = function(params)
        local widget = active_arrange_widget()
        if not widget then return { ok = false, error = "arrange page unavailable" } end
        local Device = require("device")
        local Geom = require("ui/geometry")
        local FileManager = require("apps/filemanager/filemanager")
        local menu = FileManager.instance and FileManager.instance.menu
        local pos = Geom:new{
            x = math.floor(Device.screen:getWidth() * 0.5),
            y = math.floor(Device.screen:getHeight() * 0.01),
            w = 0,
            h = 0,
        }
        local handled = widget:handleEvent(Event:new("Gesture", {
            ges = "swipe",
            direction = "south",
            pos = pos,
            start_pos = pos,
        }))
        local menu_open = menu and menu.menu_container ~= nil
        if menu_open and params.close_menu == true
                and type(menu.onCloseFileManagerMenu) == "function" then
            menu:onCloseFileManagerMenu()
        end
        return {
            ok = handled == true,
            marked = widget.marked,
            dragging = widget._zen_dragging == true,
            menu_open = menu_open,
        }
    end,
    arrange_page_action = function(params)
        local widget = active_arrange_widget()
        local title_bar = widget and widget.title_bar
        local button = title_bar and title_bar.action_button
        if not (button and type(button.callback) == "function") then
            return { ok = false, error = "arrange action unavailable" }
        end
        button.callback()
        return { ok = true }
    end,
    arrange_page_search = function(params)
        if type(params.query) ~= "string" then return unknown() end
        local widget = active_arrange_widget()
        local title_bar = widget and widget.title_bar
        if not (title_bar and type(title_bar.search_callback) == "function") then
            return { ok = false, error = "arrange search unavailable" }
        end
        title_bar.search_callback(params.query)
        return { ok = true }
    end,
    close_arrange_page = function(params)
        local widget = active_arrange_widget()
        if not widget then return { ok = false, error = "arrange page unavailable" } end
        -- button: the title bar's X; recorded text boxes are forgotten, so home_state holds what the close painted.
        if params.button then
            H.reset_text_rects()
            return { ok = widget.title_bar.close_callback() == true }
        end
        if type(widget._zen_arrange_close_all) == "function" then
            widget:_zen_arrange_close_all()
        else
            UIManager:close(widget)
        end
        return { ok = true }
    end,
}
