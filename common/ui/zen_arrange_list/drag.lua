-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Arrange list part: keyboard and touch moves of arrange rows.
---@param pctx table
return function(pctx)
    local Device = require("device")
    local Event = require("ui/event")
    local GestureRange = require("ui/gesturerange")
    local UIManager = require("ui/uimanager")
    local ArrangeState = require("common/ui/arrange_state")
    local DRAG_UNFOCUS_DELAY = 0.1
    local ITEM_DRAG_HOLD_DELAY = 0.25
    local commit_arrange_order, item_is_enabled = pctx.commit_arrange_order, pctx.item_is_enabled
    local toggle_sort_item, is_arrange_handle_tap = pctx.toggle_sort_item, pctx.is_arrange_handle_tap
    local is_arrange_row_tap, is_toggle_tap = pctx.is_arrange_row_tap, pctx.is_toggle_tap

    local cancel_item_drag_hold

    local function get_focused_arrange_target(sort_widget)
        local focused = sort_widget and sort_widget.getFocusItem and sort_widget:getFocusItem()
        if focused and (focused._zen_arrange_handle
                or focused._zen_arrange_content
                or focused._zen_arrange_toggle) then
            return focused
        end
    end

    local function get_focused_arrange_handle(sort_widget)
        local focused = get_focused_arrange_target(sort_widget)
        if focused and focused._zen_arrange_handle then return focused end
    end

    local function focus_arrange_column(sort_widget, column)
        local selected = sort_widget and sort_widget.selected
        local row = selected and sort_widget.layout and sort_widget.layout[selected.y]
        if not (row and row[1] and row[1]._zen_arrange_handle and row[column]) then
            return false
        end
        sort_widget:moveFocusTo(column, selected.y)
        return true
    end

    local function toggle_focused_arrange_item(sort_widget)
        local focused = get_focused_arrange_target(sort_widget)
        local row = focused and focused._zen_arrange_row
        if not (row and row.index) then return false end
        local dropped = sort_widget._zen_handle_active == true
        sort_widget._zen_handle_active = not dropped
        sort_widget.marked = dropped and 0 or row.index
        sort_widget._zen_arrange_focus_column = 1
        sort_widget:_populateItems()
        focus_arrange_column(sort_widget, 1)
        if dropped then commit_arrange_order(sort_widget) end
        return true
    end

    local function toggle_keyboard_handle(sort_widget)
        local handle = get_focused_arrange_handle(sort_widget)
        if not handle then return false end
        return toggle_focused_arrange_item(sort_widget)
    end

    local function activate_keyboard_target(sort_widget)
        if toggle_keyboard_handle(sort_widget) then return true end
        local focused = get_focused_arrange_target(sort_widget)
        local item = focused and focused.item
        if not (focused and item) then return false end
        if not item_is_enabled(item) then return true end
        if focused._zen_arrange_toggle then
            sort_widget._zen_arrange_focus_column = 3
            local toggled = toggle_sort_item(sort_widget, item)
            focus_arrange_column(sort_widget, 3)
            return toggled
        end
        if focused._zen_arrange_content and pctx.open_submenu_for_item(sort_widget, item) then
            return true
        end
        if item.checked_func then return toggle_sort_item(sort_widget, item) end
        if item.callback then
            item:callback()
            if not sort_widget._zen_menu_mode then sort_widget:_populateItems() end
            return true
        end
        return true
    end

    local function move_arrange_item(sort_widget, target)
        if not (sort_widget and type(target) == "number") then return false end
        local moved, actual_target = ArrangeState.moveTableItem(
            sort_widget.item_table, sort_widget.marked, target)
        if not moved then
            return false
        end
        sort_widget.marked = actual_target
        sort_widget._zen_arrange_order_dirty = true
        sort_widget.show_page = math.ceil(actual_target / sort_widget.items_per_page)
        sort_widget:_populateItems()
        return true
    end

    local function install_arrange_movement(sort_widget)
        sort_widget.moveItem = function(self, diff)
            if type(diff) ~= "number" then return false end
            return move_arrange_item(self, self.marked + diff)
        end
        sort_widget.onMoveItemKB = function(self, diff)
            if self._zen_handle_active then self:moveItem(diff) end
            return true
        end
    end

    local function release_arrange_item(sort_widget)
        if not sort_widget then return false end
        cancel_item_drag_hold(sort_widget)
        if (sort_widget.marked or 0) == 0
                and not sort_widget._zen_handle_active
                and not sort_widget._zen_dragging then
            return false
        end
        sort_widget._zen_handle_active = false
        sort_widget._zen_dragging = false
        sort_widget._zen_drag_top = nil
        sort_widget._zen_drag_last_pos = nil
        sort_widget._zen_drag_page_latch = nil
        sort_widget._zen_arrange_focus_column = 2
        sort_widget.marked = 0
        commit_arrange_order(sort_widget)
        return true
    end

    local function install_arrange_paging(sort_widget)
        local orig_next_page = sort_widget.nextPage
        sort_widget.nextPage = function(self)
            local page = self.show_page
            local released = release_arrange_item(self)
            local result = orig_next_page(self)
            if released and self.show_page == page then self:_populateItems() end
            return result
        end

        local orig_prev_page = sort_widget.prevPage
        sort_widget.prevPage = function(self)
            local page = self.show_page
            local released = release_arrange_item(self)
            local result = orig_prev_page(self)
            if released and self.show_page == page then self:_populateItems() end
            return result
        end

        local orig_on_go_to_page = sort_widget.onGoToPage
        sort_widget.onGoToPage = function(self, page)
            release_arrange_item(self)
            return orig_on_go_to_page(self, page)
        end
    end

    local function install_dpad_handle_controls(sort_widget)
        if not Device:hasDPad() then return end

        local orig_on_focus_move = sort_widget.onFocusMove
        sort_widget.onFocusMove = function(self, args)
            if self._zen_handle_active and args then
                if args[1] ~= 0 then return true end
                if args[2] ~= 0 then
                    self:moveItem(args[2])
                    return true
                end
            end
            return orig_on_focus_move and orig_on_focus_move(self, args)
        end

        local confirm_key_down
        local orig_on_key_press = sort_widget.onKeyPress
        sort_widget.onKeyPress = function(self, key)
            local key_name = get_focused_arrange_target(self)
                and ArrangeState.confirmKeyName(key)
            if key_name then
                if confirm_key_down == key_name then return true end
                confirm_key_down = key_name
            end
            return orig_on_key_press and orig_on_key_press(self, key)
        end

        local orig_on_key_repeat = sort_widget.onKeyRepeat
        sort_widget.onKeyRepeat = function(self, key)
            if get_focused_arrange_target(self) and ArrangeState.confirmKeyName(key) then
                return true
            end
            return orig_on_key_repeat and orig_on_key_repeat(self, key)
        end

        local orig_on_key_release = sort_widget.onKeyRelease
        sort_widget.onKeyRelease = function(self, key)
            local key_name = ArrangeState.confirmKeyName(key)
            if key_name and confirm_key_down == key_name then
                confirm_key_down = nil
                if orig_on_key_release then orig_on_key_release(self, key) end
                return true
            end
            return orig_on_key_release and orig_on_key_release(self, key)
        end
    end

    local function move_dragged_item(sort_widget, ges)
        local pos = ges and ges.pos
        if not pos then return false end

        local item_count = #sort_widget.item_table
        local first = (sort_widget.show_page - 1) * sort_widget.items_per_page + 1
        local visible = math.min(sort_widget.items_per_page, item_count - first + 1)
        local row_height = sort_widget.item_height + sort_widget.item_margin
        local bottom = sort_widget._zen_drag_top + visible * row_height
        local page_direction = ArrangeState.dragPageDirection(
            pos.y,
            sort_widget._zen_drag_top,
            bottom
        )
        local target
        if page_direction ~= 0 then
            target = page_direction < 0 and first - 1 or first + visible
            if target < 1 or target > item_count then return false end
            if sort_widget._zen_drag_page_latch == page_direction then return false end
            sort_widget._zen_drag_page_latch = page_direction
        else
            sort_widget._zen_drag_page_latch = nil
            target = ArrangeState.dragTargetIndex(
                sort_widget.show_page,
                sort_widget.items_per_page,
                item_count,
                sort_widget._zen_drag_top,
                row_height,
                pos.y
            )
        end
        if target == sort_widget.marked then return false end
        return move_arrange_item(sort_widget, target)
    end

    local function cancel_drag_unfocus(sort_widget)
        local pending = sort_widget and sort_widget._zen_drag_unfocus
        if not pending then return end
        UIManager:unschedule(pending)
        sort_widget._zen_drag_unfocus = nil
    end

    cancel_item_drag_hold = function(sort_widget)
        local pending = sort_widget and sort_widget._zen_item_drag_hold
        if not pending then return end
        UIManager:unschedule(pending)
        sort_widget._zen_item_drag_hold = nil
    end

    local function unfocus_widget(widget)
        if widget and type(widget.handleEvent) == "function" then
            widget:handleEvent(Event:new("Unfocus"))
        end
    end

    local function schedule_drag_unfocus(sort_widget, dropped_index, focused_after_drop)
        cancel_drag_unfocus(sort_widget)
        local pending
        pending = function()
            if sort_widget._zen_drag_unfocus ~= pending then return end
            sort_widget._zen_drag_unfocus = nil
            if sort_widget._zen_dragging or sort_widget._zen_arrange_closing then return end
            if focused_after_drop
                    and get_focused_arrange_target(sort_widget) == focused_after_drop then
                unfocus_widget(focused_after_drop)
            end
            for _row_i, row in ipairs(sort_widget.main_content or {}) do
                if row.index == dropped_index then
                    unfocus_widget(row._zen_arrange_handle)
                    unfocus_widget(row._zen_arrange_row_frame)
                    break
                end
            end
            UIManager:setDirty(sort_widget, "ui")
        end
        sort_widget._zen_drag_unfocus = pending
        UIManager:scheduleIn(DRAG_UNFOCUS_DELAY, pending)
    end

    local function finish_touch_drag(sort_widget, ges)
        cancel_item_drag_hold(sort_widget)
        if not sort_widget._zen_dragging then return false end
        local drop_pos = ges and ges.pos
        if ges and ges.ges == "swipe" then
            drop_pos = ges.end_pos or sort_widget._zen_drag_last_pos
        end
        if drop_pos then
            move_dragged_item(sort_widget, {
                pos = drop_pos,
                relative = ges and ges.relative,
            })
        end
        local dropped_index = sort_widget.marked
        sort_widget._zen_dragging = false
        sort_widget._zen_drag_top = nil
        sort_widget._zen_drag_last_pos = nil
        sort_widget._zen_drag_page_latch = nil
        sort_widget._zen_arrange_focus_column = 2
        sort_widget.marked = 0
        sort_widget:_populateItems()
        schedule_drag_unfocus(
            sort_widget,
            dropped_index,
            get_focused_arrange_target(sort_widget)
        )
        commit_arrange_order(sort_widget)
        return true
    end

    local function start_touch_drag(sort_widget, pos, handle_only)
        if not pos then return false end
        for _row_i, row in ipairs(sort_widget.main_content or {}) do
            local matches = handle_only and is_arrange_handle_tap(row, pos)
                or not handle_only and is_arrange_row_tap(row, pos)
            if row.index and row.item and row.item.arrange_pinned_first ~= true
                    and row.item.arrange_pinned_last ~= true and matches then
                cancel_item_drag_hold(sort_widget)
                cancel_drag_unfocus(sort_widget)
                local first = (sort_widget.show_page - 1) * sort_widget.items_per_page + 1
                local row_height = sort_widget.item_height + sort_widget.item_margin
                sort_widget._zen_drag_top = row._zen_arrange_handle.dimen.y
                    - (row.index - first) * row_height
                sort_widget._zen_drag_last_pos = pos
                sort_widget._zen_drag_page_latch = nil
                sort_widget._zen_dragging = true
                sort_widget.marked = row.index
                sort_widget:_populateItems()
                return true
            end
        end
        return false
    end

    local function schedule_item_drag_hold(sort_widget, pos)
        if not pos then return false end
        local item_pos = false
        for _row_i, row in ipairs(sort_widget.main_content or {}) do
            if row.index and is_arrange_row_tap(row, pos)
                    and not is_arrange_handle_tap(row, pos)
                    and not is_toggle_tap(row, pos) then
                item_pos = true
                break
            end
        end
        if not item_pos then return false end

        cancel_item_drag_hold(sort_widget)
        local pending
        pending = function()
            if sort_widget._zen_item_drag_hold ~= pending then return end
            sort_widget._zen_item_drag_hold = nil
            if sort_widget._zen_arrange_closing or sort_widget._zen_dragging then return end
            start_touch_drag(sort_widget, pos, false)
        end
        sort_widget._zen_item_drag_hold = pending
        UIManager:scheduleIn(ITEM_DRAG_HOLD_DELAY, pending)
        return true
    end

    local function install_touch_handle_drag(sort_widget)
        if not Device:isTouchDevice() or not sort_widget._zen_arrange_enabled then return end

        local full = sort_widget.dimen
        sort_widget._zen_item_drag_hold_delay = ITEM_DRAG_HOLD_DELAY
        sort_widget.ges_events.ZenArrangeItemTouch = {
            GestureRange:new{ ges = "touch", range = full },
        }
        sort_widget.ges_events.ZenArrangeHold = {
            GestureRange:new{ ges = "hold", range = full },
        }
        sort_widget.ges_events.ZenArrangeHoldPan = {
            GestureRange:new{ ges = "hold_pan", range = full },
        }
        sort_widget.ges_events.ZenArrangeHoldRelease = {
            GestureRange:new{ ges = "hold_release", range = full },
        }
        sort_widget.ges_events.ZenArrangeHandlePan = {
            GestureRange:new{ ges = "pan", range = full },
        }
        sort_widget.ges_events.ZenArrangeHandlePanRelease = {
            GestureRange:new{ ges = "pan_release", range = full },
        }
        sort_widget.onZenArrangeHandlePan = function(self, _arg, ges)
            local pos = ges and ges.pos
            if not pos then return false end
            if not self._zen_dragging then
                local start_pos = ges.start_pos or pos
                if not start_touch_drag(self, start_pos, true) then return false end
            end
            self._zen_drag_last_pos = pos
            move_dragged_item(self, ges)
            return true
        end
        sort_widget.onZenArrangeHandlePanRelease = function(self, _arg, ges)
            return finish_touch_drag(self, ges)
        end
        sort_widget.onZenArrangeHold = function(self, _arg, ges)
            if self._zen_dragging then return true end
            return start_touch_drag(self, ges and ges.pos, false)
        end
        sort_widget.onZenArrangeHoldPan = function(self, _arg, ges)
            local pos = ges and ges.pos
            if not pos then return false end
            if not self._zen_dragging then
                local start_pos = ges.start_pos or pos
                if not start_touch_drag(self, start_pos, false) then return false end
            end
            self._zen_drag_last_pos = pos
            move_dragged_item(self, ges)
            return true
        end
        sort_widget.onZenArrangeHoldRelease = function(self, _arg, ges)
            return finish_touch_drag(self, ges)
        end

        local orig_on_swipe = sort_widget.onSwipe
        sort_widget.onSwipe = function(self, arg, ges)
            cancel_item_drag_hold(self)
            if not self._zen_dragging and ges then
                self:onZenArrangeHandlePan(nil, ges)
            end
            if self._zen_dragging then return finish_touch_drag(self, ges) end
            return orig_on_swipe and orig_on_swipe(self, arg, ges)
        end

        local orig_handle_event = sort_widget.handleEvent
        sort_widget.handleEvent = function(self, event)
            if event.handler == "onGesture" then
                local ges = event.args[1]
                if ges and ges.ges == "touch" then
                    if schedule_item_drag_hold(self, ges.pos) then return true end
                elseif ges and ges.ges == "tap" then
                    if self._zen_dragging then return finish_touch_drag(self, ges) end
                    cancel_item_drag_hold(self)
                elseif ges and ges.ges == "hold" then
                    cancel_item_drag_hold(self)
                    if self:onZenArrangeHold(nil, ges) then return true end
                elseif ges and ges.ges == "hold_pan" then
                    cancel_item_drag_hold(self)
                    if self:onZenArrangeHoldPan(nil, ges) then return true end
                elseif ges and ges.ges == "hold_release" and self._zen_dragging then
                    return self:onZenArrangeHoldRelease(nil, ges)
                elseif ges and ges.ges == "pan" then
                    cancel_item_drag_hold(self)
                    if self:onZenArrangeHandlePan(nil, ges) then return true end
                elseif ges and ges.ges == "pan_release" and self._zen_dragging then
                    return self:onZenArrangeHandlePanRelease(nil, ges)
                end
            end
            return orig_handle_event(self, event)
        end
    end

    pctx.cancel_item_drag_hold, pctx.get_focused_arrange_target = cancel_item_drag_hold, get_focused_arrange_target
    pctx.activate_keyboard_target, pctx.install_arrange_movement = activate_keyboard_target, install_arrange_movement
    pctx.install_arrange_paging = install_arrange_paging
    pctx.install_dpad_handle_controls, pctx.cancel_drag_unfocus = install_dpad_handle_controls, cancel_drag_unfocus
    pctx.install_touch_handle_drag = install_touch_handle_drag
end
