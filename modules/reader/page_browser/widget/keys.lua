-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Keys: focus moves, confirm, the opening Menu key and event routing.
return function(ctx)
    local UIManager = require("ui/uimanager")
    local Event = require("ui/event")
    local PageBrowserWidget = ctx.PageBrowserWidget
    local key_matches_menu, content_rtl = ctx.key_matches_menu, ctx.content_rtl
    local move_carousel_to_page, visible_page_raw = ctx.move_carousel_to_page, ctx.visible_page_raw

    local _orig_onFocusMove = PageBrowserWidget.onFocusMove
    PageBrowserWidget.onFocusMove = function(self, args)
        if not (self._zen_focus_enabled and self._zen_focus_layout_ready) then
            return _orig_onFocusMove and _orig_onFocusMove(self, args)
        end
        local dx = args and args[1] or 0
        local dy = args and args[2] or 0
        local selected = self.selected or { x = 1, y = 1 }
        local selected_row = self.layout and self.layout[selected.y]
        local selected_widget = selected_row and selected_row[selected.x]
        local selected_id = selected_widget and selected_widget._zen_focus_id or ""
        -- Rows that own Left/Right (TOC folding) take them instead of moving focus.
        if dx ~= 0 and selected_widget and type(selected_widget.onHorizontalKey) == "function" then
            return selected_widget:onHorizontalKey(dx)
        end
        if dx ~= 0 and selected_id:sub(1, 7) ~= "footer:" then
            -- Follow the same direction the grid was laid out in, not the UI mirror flag.
            if content_rtl(self) then dx = -dx end
        end
        local row = selected_row
        if not row then return true end
        local target_x, target_y = selected.x, selected.y
        if dx ~= 0 then
            target_x = math.max(1, math.min(#row, selected.x + dx))
        elseif dy ~= 0 then
            target_y = math.max(1, math.min(#self.layout, selected.y + dy))
            local target_row = self.layout[target_y]
            if target_y ~= selected.y and target_row then
                target_x = math.floor((selected.x - 0.5) * #target_row / #row) + 1
                target_x = math.max(1, math.min(#target_row, target_x))
            end
        end
        if target_x == selected.x and target_y == selected.y then return true end
        local current = row[selected.x]
        local target = self.layout[target_y] and self.layout[target_y][target_x]
        if not target then return true end
        if current and type(current.handleEvent) == "function" then
            current:handleEvent(Event:new("Unfocus"))
        end
        self.selected = { x = target_x, y = target_y }
        if type(target.handleEvent) == "function" then
            target:handleEvent(Event:new("Focus"))
        end
        UIManager:setDirty(self, "fast")
        return true
    end

    local function handle_focus_key(pbw, key, allow_confirm)
        if not (pbw._zen_focus_enabled and key and type(key.match) == "function") then
            return false
        end
        local direction
        if key:match({ "Up" }) then
            direction = { 0, -1 }
        elseif key:match({ "Right" }) then
            direction = { 1, 0 }
        elseif key:match({ "Down" }) then
            direction = { 0, 1 }
        elseif key:match({ "Left" }) then
            direction = { -1, 0 }
        end
        local info = pbw._zen_active_tab == "book_details" and pbw._zen_content_panel
        if info and info._zen_focus_enabled then
            local leave_content = direction and direction[2] == -1
                and (info._zen_focus_area == "tags" or not info._tag_buttons
                    and (not info._description_widget or info:_descriptionAtTop()))
            if not leave_content then
                if allow_confirm then return info:onKeyPress(key) end
                return info:onKeyRepeat(key)
            end
        end
        if direction then
            pbw:onFocusMove(direction)
            return true
        end
        if allow_confirm and (key:match({ "Press" })
                or key:match({ "Return" }) or key:match({ "Enter" })) then
            local selected = pbw.selected
            local row = selected and pbw.layout and pbw.layout[selected.y]
            local focused = row and row[selected.x]
            local page_index = focused and focused._zen_focus_id
                and tonumber(focused._zen_focus_id:match("^page:(%d+)$"))
            local page = page_index and pbw.grid and pbw.grid[page_index]
                and pbw.grid[page_index].page_idx
            if move_carousel_to_page(pbw, page) then return true end
            if page then
                pbw:onClose(true)
                pbw.ui.link:addCurrentLocationToStack()
                pbw.ui:handleEvent(Event:new("GotoPage", visible_page_raw(pbw, page)))
                return true
            end
            if focused and focused.callback then focused.callback(); return true end
            pbw:onPress()
            return true
        end
        return false
    end

    local _orig_handleEvent = PageBrowserWidget.handleEvent
    PageBrowserWidget.handleEvent = function(self, event)
        local gesture = event.handler == "onGesture" and event.args[1]
            or event.handler == "onTap" and event.args[2]
        local tabs = self._zen_tab_bar
        if gesture and gesture.pos and tabs and tabs.dimen and tabs.dimen:contains(gesture.pos) then
            if gesture.ges == "tap" or event.handler == "onTap" then
                for _i, cell in ipairs(tabs.cells) do
                    if cell.dimen and cell.dimen:contains(gesture.pos) then cell.callback(); break end
                end
            end
            return true
        end
        if (event.handler == "onKeyPress" or event.handler == "onKeyRepeat")
            and handle_focus_key(self, event.args[1], event.handler == "onKeyPress") then
            return true
        end
        -- Children already saw the raw gesture. Re-propagating would loop holds forever via
        -- embedded Menus' FocusManager:onHold (TOC rows ignore holds) and page Menus twice per swipe.
        if event.handler == "onHold" or event.handler == "onSwipe" then
            return self[event.handler](self, unpack(event.args, 1, event.args.n))
        end
        return _orig_handleEvent(self, event)
    end

    local _orig_onKeyPress = PageBrowserWidget.onKeyPress
    PageBrowserWidget.onKeyPress = function(self, key)
        if handle_focus_key(self, key, true) then return true end
        return _orig_onKeyPress and _orig_onKeyPress(self, key)
    end

    local _orig_onKeyRepeat = PageBrowserWidget.onKeyRepeat
    PageBrowserWidget.onKeyRepeat = function(self, key)
        if handle_focus_key(self, key, false) then return true end
        if self._zen_ignore_opening_menu_key and key_matches_menu(key) then return true end
        return _orig_onKeyRepeat and _orig_onKeyRepeat(self, key)
    end

    local _orig_onKeyRelease = PageBrowserWidget.onKeyRelease
    PageBrowserWidget.onKeyRelease = function(self, key)
        if self._zen_ignore_opening_menu_key and key_matches_menu(key) then
            self._zen_ignore_opening_menu_key = nil
            return true
        end
        return _orig_onKeyRelease and _orig_onKeyRelease(self, key)
    end
end
