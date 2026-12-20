-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Metadata editor screen part: the metadata header, layout and the focus moves around it.
return function(MetadataEditor, ctx)
    local BD = require("ui/bidi")
    local Blitbuffer = require("ffi/blitbuffer")
    local CenterContainer = require("ui/widget/container/centercontainer")
    local Device = require("device")
    local FrameContainer = require("ui/widget/container/framecontainer")
    local Geom = require("ui/geometry")
    local HorizontalGroup = require("ui/widget/horizontalgroup")
    local HorizontalSpan = require("ui/widget/horizontalspan")
    local Menu = require("ui/widget/menu")
    local Size = require("ui/size")
    local IconItem = require("common/ui/icon_menu_item")
    local _ = require("gettext")
    local T = require("ffi/util").template
    local Screen = Device.screen
    local trim = require("common/core/utils").trim
    local zen_button = ctx.zen_button

    function MetadataEditor:_hardcoverText()
        if self.edition_summary ~= "" then
            local provider = trim(self.edition_provider)
            if provider == "" then provider = _("Hardcover") end
            return T(_("%1 · %2"), provider, self.edition_summary)
        end
        return _("Find metadata")
    end

    function MetadataEditor:_makeMetadataHeader()
        local pad = Screen:scaleBySize(5)
        local gap = Screen:scaleBySize(6)
        local button_count = self.can_restore and 3 or 2
        local button_w = math.min(Screen:scaleBySize(210),
            math.floor((self.width - 2 * pad - gap * (button_count - 1)) / button_count))
        local button_h = Screen:scaleBySize(32)
        local radius = Screen:scaleBySize(8)
        self._open_with_button = zen_button({
            text = _("Open with…"),
            width = button_w,
            height = button_h,
            bordersize = 0,
            padding_h = Screen:scaleBySize(6),
            padding_v = 0,
            text_font_size = 16,
            avoid_text_truncation = false,
            enabled = type(self.on_open_with) == "function",
            show_parent = self,
            callback = function() return self:_openWith() end,
        }, false, radius)
        self._hardcover_button = zen_button({
            text = self:_hardcoverText(),
            width = button_w,
            height = button_h,
            bordersize = 0,
            padding_h = Screen:scaleBySize(6),
            padding_v = 0,
            text_font_size = 16,
            avoid_text_truncation = false,
            enabled = type(self.on_hardcover) == "function",
            show_parent = self,
            callback = function() return self:_openHardcover() end,
        }, true, radius)
        self._restore_button = self.can_restore and zen_button({
            text = _("Restore"),
            width = button_w,
            height = button_h,
            bordersize = 0,
            padding_h = Screen:scaleBySize(6),
            padding_v = 0,
            text_font_size = 16,
            avoid_text_truncation = false,
            enabled = type(self.on_restore) == "function",
            show_parent = self,
            callback = function() return self:_requestRestore() end,
        }, false, radius) or nil
        local action_buttons = { self._open_with_button, self._hardcover_button }
        if self._restore_button then action_buttons[#action_buttons + 1] = self._restore_button end
        self._action_buttons = {}
        if BD.mirroredUILayout() then
            for index = #action_buttons, 1, -1 do
                self._action_buttons[#self._action_buttons + 1] = action_buttons[index]
            end
        else
            self._action_buttons = action_buttons
        end
        local row = HorizontalGroup:new{ align = "center" }
        for index, button in ipairs(self._action_buttons) do
            if index > 1 then table.insert(row, HorizontalSpan:new{ width = gap }) end
            table.insert(row, button)
        end
        local height = self._hardcover_button:getSize().h + 2 * pad
        return FrameContainer:new{
            width = self.width,
            height = height,
            padding = 0,
            bordersize = 0,
            background = Blitbuffer.COLOR_WHITE,
            CenterContainer:new{
                dimen = Geom:new{ w = self.width, h = height },
                row,
            },
        }
    end

    function MetadataEditor:_updateMetadataHeader()
        if self._hardcover_button then
            self._hardcover_button:setText(self:_hardcoverText(), self._hardcover_button.width)
        end
    end

    function MetadataEditor:_recalculateDimen(_no_recalculate_dimen)
        local requested_page = self.page or 1
        Menu._recalculateDimen(self, false)
        if not (self.available_height and self.item_dimen) then return end
        self.available_height = math.max(1,
            self.available_height - (self._metadata_header_h or 0))
        self.perpage = math.min(math.max(1, #self.item_table), 2)
        if self.perpage >= #self.item_table
                and self.page_return_arrow and self.page_info_text then
            self.available_height = self.available_height
                + math.max(self.page_return_arrow:getSize().h,
                    self.page_info_text:getSize().h)
                + Size.padding.button
        end
        self.font_size = IconItem.getSettingsFontSize()
        self.page_num = self:getPageNumber(#self.item_table)
        self.page = math.max(1, math.min(requested_page, self.page_num))
        self.item_dimen.h = math.max(1,
            math.floor(self.available_height / self.perpage))
    end

    function MetadataEditor:mergeTitleBarIntoLayout()
        if self.title_bar and self.title_bar.installFocusLayout then
            self.title_bar:installFocusLayout(self)
        end
        local details_index
        for index, row in ipairs(self.layout) do
            local item = row[1]
            if item and item.entry and item.entry._metadata_key == "details" then
                details_index = index
                break
            end
        end
        if details_index and self._cover_focus then
            local details = self.layout[details_index][1]
            local details_focused = self.selected and self.selected.y == details_index
            if details_focused and details.onUnfocus then details:onUnfocus() end
            self.layout[details_index] = { self._cover_focus }
            for index, row in ipairs(self._field_focus_rows or {}) do
                table.insert(self.layout, details_index + index, row)
            end
            if self.selected and self.selected.y > details_index then
                self.selected.y = self.selected.y + #(self._field_focus_rows or {})
            elseif details_focused then
                local target = self._cover_focus
                local target_y = details_index
                for index, row in ipairs(self._field_focus_rows or {}) do
                    if row[1]._metadata_key == self._metadata_focus_key then
                        target, target_y = row[1], details_index + index
                        break
                    end
                end
                self.selected.x, self.selected.y = 1, target_y
                target:onFocus()
            end
        end
        local buttons = {}
        for _i, button in ipairs(self._action_buttons or {}) do
            if button.enabled then buttons[#buttons + 1] = button end
        end
        if #buttons > 0 then
            table.insert(self.layout, buttons)
        end
        self._metadata_focus_key = nil
    end

    function MetadataEditor:_isHorizontalFocusRow()
        local row = self.layout and self.selected and self.layout[self.selected.y]
        return row and #row > 1 or false
    end

    function MetadataEditor:_moveDetailsFocus(direction)
        local focused = self.getFocusItem and self:getFocusItem()
        local target
        if direction < 0 and focused and focused ~= self._cover_focus
                and focused._metadata_key then
            self._metadata_last_field_key = focused._metadata_key
            target = self._cover_focus
        elseif direction > 0 and focused == self._cover_focus then
            for _i, row in ipairs(self._field_focus_rows or {}) do
                if row[1]._metadata_key == self._metadata_last_field_key then
                    target = row[1]
                    break
                end
            end
            target = target or (self._field_focus_rows[1] and self._field_focus_rows[1][1])
        end
        if not target then return false end
        local x, y = self:getFocusableWidgetXY(target)
        return x and y and self:moveFocusTo(x, y) or false
    end

    function MetadataEditor:onFocusMove(args)
        local direction = args and args[1] or 0
        if direction ~= 0 and self:_moveDetailsFocus(direction) then return true end
        return Menu.onFocusMove(self, args)
    end

    function MetadataEditor:onZenMetadataFocusLeft()
        if self:_isHorizontalFocusRow() then
            return self:onFocusMove({ -1, 0 })
        end
        if self:_moveDetailsFocus(-1) then return true end
        return self:_requestClose(false)
    end

    function MetadataEditor:onZenMetadataFocusRight()
        if self:_isHorizontalFocusRow() then
            return self:onFocusMove({ 1, 0 })
        end
        if self:_moveDetailsFocus(1) then return true end
        return Menu.onRight(self)
    end
end
