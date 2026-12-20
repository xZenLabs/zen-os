-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Arrange list part: icon rows, toggles, handles and row metrics.
---@param pctx table
return function(pctx)
    local Blitbuffer = require("ffi/blitbuffer")
    local BD = require("ui/bidi")
    local Device = require("device")
    local BottomContainer = require("ui/widget/container/bottomcontainer")
    local CenterContainer = require("ui/widget/container/centercontainer")
    local CheckMark = require("ui/widget/checkmark")
    local FrameContainer = require("ui/widget/container/framecontainer")
    local Geom = require("ui/geometry")
    local HorizontalGroup = require("ui/widget/horizontalgroup")
    local HorizontalSpan = require("ui/widget/horizontalspan")
    local IconWidget = require("ui/widget/iconwidget")
    local InputContainer = require("ui/widget/container/inputcontainer")
    local LeftContainer = require("ui/widget/container/leftcontainer")
    local LineWidget = require("ui/widget/linewidget")
    local OverlapGroup = require("ui/widget/overlapgroup")
    local RadioMark = require("ui/widget/radiomark")
    local RightContainer = require("ui/widget/container/rightcontainer")
    local Size = require("ui/size")
    local TextWidget = require("ui/widget/textwidget")
    local VerticalGroup = require("ui/widget/verticalgroup")
    local IconItem = require("common/ui/icon_menu_item")
    local TruncatedTextMessage = require("common/ui/truncated_text_message")
    local ZenToggle = require("common/ui/zen_toggle")
    local ArrangeState = require("common/ui/arrange_state")
    local item_is_enabled = pctx.item_is_enabled

    local function rebuild_icon_row(row)
        local item = row and row.item
        if not (item and row.width and row.height) then return end

        local item_checkable = false
        local item_checked = item.checked
        if item.checked_func then
            item_checkable = true
            item_checked = item.checked_func()
        end
        local item_disabled = item.dim == true or item_is_enabled(item) == false
        local toggle_h = IconItem.SETTINGS_TOGGLE_HEIGHT
        local check_w = IconItem.SETTINGS_TOGGLE_WIDTH
        if item_checkable then
            if item.radio == true then
                row.checkmark_widget = RadioMark:new{
                    checkable = true,
                    checked = not not item_checked,
                    enabled = not item_disabled,
                }
            else
                row.checkmark_widget = ZenToggle:new{
                    value = item_checked,
                    width = check_w,
                    height = toggle_h,
                }
            end
        else
            row.checkmark_widget = CheckMark:new{ checkable = false }
        end
        local left_padding = Size.padding.fullscreen
        local right_padding = Size.padding.default
        local icon_w = IconItem.SETTINGS_ICON_WIDTH
        local arrange_enabled = row.show_parent._zen_arrange_enabled == true
            and item.arrange_pinned_first ~= true
            and item.arrange_pinned_last ~= true
        local content_w = row.width - left_padding - right_padding
        local item_has_submenu = item._zen_arrange_no_caret ~= true
            and (type(item.sub_item_table) == "table"
                or type(item.sub_item_table_func) == "function"
                or item._zen_settings_submenu == true)
        local face = IconItem.getItemFace(item, item.face or row.face)
        local right_items = { align = "center" }
        if item_checkable then
            local toggle_control = row.checkmark_widget
            if arrange_enabled and Device:hasDPad() then
                local toggle_focus = FrameContainer:new{
                    padding = 0,
                    bordersize = 0,
                    focusable = true,
                    focus_border_size = Size.border.thick,
                    focus_inner_border = true,
                    toggle_control,
                }
                toggle_focus._zen_arrange_toggle = true
                toggle_focus._zen_arrange_row = row
                toggle_focus.item = item
                toggle_focus.index = row.index
                row._zen_arrange_toggle_focus = toggle_focus
                local orig_toggle_focus = toggle_focus.onFocus
                toggle_focus.onFocus = function(self)
                    row.show_parent._zen_arrange_focus_column = 3
                    return orig_toggle_focus(self)
                end
                table.insert(right_items, toggle_focus)
            else
                table.insert(right_items, toggle_control)
            end
        end
        if item_checkable and item_has_submenu then
            table.insert(right_items, HorizontalSpan:new{ width = Size.padding.large })
        end
        if item_has_submenu then
            table.insert(right_items, IconWidget:new{
                icon = BD.mirroredUILayout() and "chevron.left" or "chevron.right",
                width = IconItem.SETTINGS_CARET_SIZE,
                height = IconItem.SETTINGS_CARET_SIZE,
            })
        elseif item_checkable then
            table.insert(right_items, HorizontalSpan:new{
                width = Size.padding.large + IconItem.SETTINGS_CARET_SIZE,
            })
        end
        local right_group = HorizontalGroup:new(right_items)
        local right_w = right_group:getSize().w
        local icon_gap = Size.padding.default
        local controls_gap = right_w > 0 and Size.padding.default or 0
        local text_max_width = math.max(1,
            content_w - icon_w - icon_gap - right_w - controls_gap)
        local row_items = {
            align = "center",
        }
        local icon_state = not arrange_enabled and IconItem.makeSettingsIcon(item, row.height, face)
        table.insert(row_items, icon_state or HorizontalSpan:new{ width = icon_w })
        table.insert(row_items, HorizontalSpan:new{ width = icon_gap })
        row._zen_settings_style = {
            row_height = row.height,
            font_size = face.orig_size,
            icon_width = IconItem.SETTINGS_ICON_WIDTH,
            toggle_width = IconItem.SETTINGS_TOGGLE_WIDTH,
            toggle_height = IconItem.SETTINGS_TOGGLE_HEIGHT,
            caret_size = IconItem.SETTINGS_CARET_SIZE,
        }
        local display_text = ArrangeState.stripSubmenuCaret(item.text)
        local text_widget = TextWidget:new{
            text = display_text,
            max_width = text_max_width,
            face = face,
            fgcolor = item_disabled and Blitbuffer.COLOR_DARK_GRAY or nil,
        }
        row._zen_settings_text_truncated = text_widget:isTruncated()
        if row._zen_settings_text_truncated then
            row.onHoldTouch = function(self)
                local anchor = self._zen_arrange_row_frame
                    and self._zen_arrange_row_frame.dimen
                TruncatedTextMessage.show(display_text, anchor)
                return true
            end
        end
        table.insert(row_items, VerticalGroup:new{
            align = "left",
            text_widget,
            row.show_parent.underscore_checked_item and item_checked and LineWidget:new{
                dimen = Geom:new{ w = text_max_width, h = Size.line.thick },
                background = Blitbuffer.COLOR_DARK_GRAY,
            },
        })

        local content = OverlapGroup:new{
            dimen = Geom:new{ w = content_w, h = row.height },
            LeftContainer:new{
                dimen = Geom:new{ w = content_w, h = row.height },
                HorizontalGroup:new(row_items),
            },
        }
        if right_w > 0 then
            local EndContainer = BD.mirroredUILayout() and LeftContainer or RightContainer
            table.insert(content, EndContainer:new{
                dimen = Geom:new{ w = content_w, h = row.height },
                right_group,
            })
        end

        local frame_items = { align = "center" }
        if arrange_enabled then
            local handle = FrameContainer:new{
                dimen = Geom:new{ w = icon_w, h = row.height },
                padding = 0,
                bordersize = 0,
                focusable = true,
                focus_border_size = Size.border.thin,
                focus_inner_border = true,
                CenterContainer:new{
                    dimen = Geom:new{ w = icon_w, h = row.height },
                    IconWidget:new{
                        icon = "appbar.menu",
                        width = IconItem.SETTINGS_CARET_SIZE,
                        height = IconItem.SETTINGS_CARET_SIZE,
                    },
                },
            }
            handle._zen_arrange_handle = true
            handle._zen_arrange_row = row
            row._zen_arrange_handle = handle
            IconItem.enableFullRowFocus(handle, row.show_parent.marked == row.index)
            local orig_handle_focus = handle.onFocus
            local orig_handle_unfocus = handle.onUnfocus
            handle.onFocus = function(self)
                row.show_parent._zen_arrange_focus_column = 1
                return orig_handle_focus(self)
            end
            handle.onUnfocus = function(self)
                return orig_handle_unfocus(self)
            end
            local StartContainer = BD.mirroredUILayout() and RightContainer or LeftContainer
            table.insert(content, StartContainer:new{
                dimen = Geom:new{ w = content_w, h = row.height },
                handle,
            })
        end
        table.insert(frame_items, HorizontalSpan:new{ width = left_padding })
        table.insert(frame_items, content)
        table.insert(frame_items, HorizontalSpan:new{ width = right_padding })

        local frame = FrameContainer:new{
            padding = 0,
            bordersize = 0,
            focusable = true,
            focus_border_size = Size.border.thin,
            focus_inner_border = true,
            HorizontalGroup:new(frame_items),
        }
        row._zen_arrange_row_frame = frame
        if arrange_enabled then
            local focus_content = InputContainer:new{
                dimen = row.dimen,
                item = item,
                index = row.index,
            }
            focus_content._zen_arrange_content = true
            focus_content._zen_arrange_row = row
            focus_content.onFocus = function()
                row.show_parent._zen_arrange_focus_column = 2
                return frame:onFocus()
            end
            focus_content.onUnfocus = function()
                return frame:onUnfocus()
            end
            row._zen_arrange_content_focus = focus_content
        end
        row[1] = OverlapGroup:new{
            dimen = Geom:new{ w = row.width, h = row.height },
            frame,
            BottomContainer:new{
                dimen = Geom:new{ w = row.width, h = row.height },
                LineWidget:new{
                    -- Keep dividers edge-to-edge while the row content stays inset.
                    dimen = Geom:new{ w = row.show_parent.dimen.w, h = Size.line.thin },
                    background = Blitbuffer.COLOR_LIGHT_GRAY,
                },
            },
        }
        IconItem.enableFullRowFocus(frame, not arrange_enabled and row.invert)
    end

    local function is_arrange_handle_tap(row, pos)
        local handle = row and row._zen_arrange_handle
        return handle and handle.dimen and pos and pos:intersectWith(handle.dimen) or false
    end

    local function is_arrange_row_tap(row, pos)
        return row and row.dimen and pos and pos:intersectWith(row.dimen) or false
    end

    local function is_toggle_tap(row, pos)
        local toggle = row and row.checkmark_widget
        local dimen = toggle and toggle.dimen
        if not (dimen and pos) then return false end
        local padding = Size.padding.default
        return pos:intersectWith(Geom:new{
            x = dimen.x - padding,
            y = dimen.y - padding,
            w = dimen.w + 2 * padding,
            h = dimen.h + 2 * padding,
        })
    end

    local function apply_icon_rows(sort_widget)
        if not sort_widget or not sort_widget.main_content then return end
        for _i, child in ipairs(sort_widget.main_content) do
            rebuild_icon_row(child)
        end
    end

    local function install_arrange_handle_layout(sort_widget)
        if not Device:hasDPad() or not (sort_widget and sort_widget._zen_arrange_enabled) then
            return
        end
        for _row_i, layout_row in ipairs(sort_widget.layout or {}) do
            local row = #layout_row == 1 and layout_row[1]
            if row and row._zen_arrange_handle then
                sort_widget.layout[_row_i] = {
                    row._zen_arrange_handle,
                    row._zen_arrange_content_focus,
                    row._zen_arrange_toggle_focus,
                }
            end
        end

        local selected = sort_widget.selected
        local layout_row = selected and sort_widget.layout[selected.y]
        if not (layout_row and layout_row[1] and layout_row[1]._zen_arrange_handle) then
            return
        end
        local focus_column = sort_widget._zen_handle_active and 1
            or sort_widget._zen_arrange_focus_column or 2
        if not layout_row[focus_column] then focus_column = 2 end
        selected.x = focus_column
        for column, target in ipairs(layout_row) do
            if column == focus_column then
                target:onFocus()
            else
                target:onUnfocus()
            end
        end
    end

    local function suppress_page_centering(sort_widget)
        local content = sort_widget and sort_widget[1] and sort_widget[1][1]
        local frame_content = content and content[1]
        local vertical_group = frame_content and frame_content[1]
        local padding_span = vertical_group and vertical_group[2]
        if vertical_group and padding_span and vertical_group[3] == sort_widget.main_content then
            padding_span.width = 0
            if vertical_group.resetLayout then
                vertical_group:resetLayout()
            end
        end
    end

    local function apply_settings_row_metrics(sort_widget)
        if not (sort_widget and sort_widget.dimen and sort_widget.title_bar) then return end

        sort_widget.item_height = IconItem.getSettingsRowHeight()
        sort_widget.item_margin = 0

        local content = sort_widget[1] and sort_widget[1][1]
        local footer = content and content[2]
        local footer_group = footer and footer[1]
        local footer_size = footer_group and footer_group.getSize and footer_group:getSize()
        local footer_height = footer_size and footer_size.h or 0
        local content_height = sort_widget.dimen.h - sort_widget.title_bar:getHeight()
            - footer_height - Size.padding.large
        sort_widget.items_per_page = math.max(1,
            math.floor(content_height / sort_widget.item_height))
        sort_widget.pages = math.max(1,
            math.ceil(#sort_widget.item_table / sort_widget.items_per_page))
        sort_widget.show_page = math.min(sort_widget.show_page, sort_widget.pages)
    end

    pctx.is_arrange_handle_tap, pctx.is_arrange_row_tap = is_arrange_handle_tap, is_arrange_row_tap
    pctx.is_toggle_tap, pctx.apply_icon_rows = is_toggle_tap, apply_icon_rows
    pctx.install_arrange_handle_layout = install_arrange_handle_layout
    pctx.suppress_page_centering = suppress_page_centering
    pctx.apply_settings_row_metrics = apply_settings_row_metrics
end
