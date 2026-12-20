-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Arrange list part: the page footer, pager zones and footer buttons.
---@param pctx table
return function(pctx)
    local Device = require("device")
    local UIManager = require("ui/uimanager")
    local pager = require("common/ui/zen_pager")
    local icon_utils = require("common/ui/icons/icon_utils")
    local ArrangeState = require("common/ui/arrange_state")

    local function background_refresh_count()
        local refreshes = UIManager._refresh_func_stack
        return type(refreshes) == "table" and #refreshes or nil
    end

    local function discard_background_refreshes(count)
        local refreshes = UIManager._refresh_func_stack
        if not (count and type(refreshes) == "table") then return end
        for i = #refreshes, count + 1, -1 do
            table.remove(refreshes, i)
        end
    end

    local function get_plus_icon_path()
        return icon_utils.resolveIcon(icon_utils.pluginDir(), "plus")
    end

    local function suppress_footer_button(button)
        if not button then return end
        button:disableWithoutDimming()
        button.callback = function() return true end
        button.onTapSelectButton = function() return true end
        button.onHoldSelectButton = function() return true end
        button.hidden = false
        button.skip_paint = true
        button:hide()
    end

    local function item_is_enabled(item)
        if type(item) ~= "table" or item.enabled == false then return false end
        if type(item.enabled_func) == "function" then
            return item.enabled_func() ~= false
        end
        return true
    end

    local function toggle_sort_item(sort_widget, item)
        if not (sort_widget and item and item.checked_func) then
            return false
        end
        if not item_is_enabled(item) then return false end
        if not ArrangeState.toggleItem(item) then return false end
        if sort_widget.marked and sort_widget.marked > 0 then
            sort_widget.marked = 0
        end
        sort_widget:_populateItems()
        return true
    end

    local function get_focused_item(sort_widget)
        local focused = sort_widget and sort_widget.getFocusItem and sort_widget:getFocusItem()
        return focused and focused.item
    end

    local function hide_button_icon(button)
        if not button then return end
        if button._zen_arrange_callback == nil then
            button._zen_arrange_callback = button.callback
            button._zen_arrange_on_tap = button.onTapSelectButton
            button._zen_arrange_on_hold = button.onHoldSelectButton
            button._zen_arrange_on_hold_release = button.onHoldReleaseSelectButton
        end
        button:disableWithoutDimming()
        button.callback = function() return true end
        button.onTapSelectButton = function() return true end
        button.onHoldSelectButton = function() return true end
        button.onHoldReleaseSelectButton = function() return true end
        button.hidden = false
        button.skip_paint = true
        button:hide()
    end

    local function restore_button_icon(button)
        if not button then return end
        button.skip_paint = false
        if button._zen_arrange_callback ~= nil then
            button.callback = button._zen_arrange_callback
            button.onTapSelectButton = button._zen_arrange_on_tap
            button.onHoldSelectButton = button._zen_arrange_on_hold
            button.onHoldReleaseSelectButton = button._zen_arrange_on_hold_release
        end
        button:show()
    end

    local function can_use_arrange_pager(sort_widget)
        return (sort_widget.pages or 0) > 1
    end

    local function update_arrange_pager_zones(sort_widget, paint_y, footer_h)
        sort_widget._zen_arrange_pager_y = paint_y
        local hit_h = pager.getChevronHitBottom(
            paint_y, footer_h, Device.screen:getHeight()
        ) - paint_y
        for _i, zone in ipairs(sort_widget._zen_arrange_pager_zones or {}) do
            zone.screen_zone.ratio_y = paint_y / Device.screen:getHeight()
            zone.screen_zone.ratio_h = hit_h / Device.screen:getHeight()
            local registered = sort_widget._zones and sort_widget._zones[zone.id]
            local range = registered and registered.gs_range and registered.gs_range.range
            if range then
                range.y = paint_y
                range.h = hit_h
            end
        end
    end

    local function install_arrange_pager_zones(sort_widget, bar_x, bar_w, footer_h)
        if sort_widget._zen_arrange_pager_zones then return end
        local screen_w = Device.screen:getWidth()
        local screen_h = Device.screen:getHeight()
        local footer_y = sort_widget.dimen.y + sort_widget.dimen.h - footer_h
        local chevron_w = pager.getChevronHitWidth(bar_w)
        local hit_h = pager.getChevronHitBottom(footer_y, footer_h, screen_h) - footer_y
        local function change_page(diff)
            if not can_use_arrange_pager(sort_widget) then return end
            pager.flashChevron(diff < 0 and "left" or "right", bar_x,
                sort_widget._zen_arrange_pager_y or footer_y, bar_w, footer_h)
            local pages = sort_widget.pages
            local target = ((sort_widget.show_page - 1 + diff) % pages) + 1
            sort_widget:onGoToPage(target)
            return true
        end
        sort_widget._zen_arrange_pager_zones = {
            {
                id = "zen_arrange_pager_left_tap",
                ges = "tap",
                screen_zone = {
                    ratio_x = bar_x / screen_w,
                    ratio_y = footer_y / screen_h,
                    ratio_w = chevron_w / screen_w,
                    ratio_h = hit_h / screen_h,
                },
                handler = function() return change_page(-1) end,
            },
            {
                id = "zen_arrange_pager_right_tap",
                ges = "tap",
                screen_zone = {
                    ratio_x = (bar_x + bar_w - chevron_w) / screen_w,
                    ratio_y = footer_y / screen_h,
                    ratio_w = chevron_w / screen_w,
                    ratio_h = hit_h / screen_h,
                },
                handler = function() return change_page(1) end,
            },
        }
        sort_widget:registerTouchZones(sort_widget._zen_arrange_pager_zones)
    end

    local function sync_pagination_footer(sort_widget)
        if not (sort_widget and sort_widget.page_info) then return end

        local has_pages = (sort_widget.pages or 0) > 1
        if has_pages then
            restore_button_icon(sort_widget.footer_left)
            restore_button_icon(sort_widget.footer_right)
        else
            hide_button_icon(sort_widget.footer_left)
            hide_button_icon(sort_widget.footer_right)
        end

        local page_info = sort_widget.page_info
        local show_footer = has_pages
        if page_info._zen_arrange_footer_visible == show_footer then return end
        page_info._zen_arrange_footer_visible = show_footer

        if page_info._zen_arrange_paint_to == nil then
            local original_paint_to = page_info.paintTo
            local bar_x, bar_w = pager.getFooterGeometry(
                sort_widget.dimen.x,
                sort_widget.dimen.w
            )
            install_arrange_pager_zones(sort_widget, bar_x, bar_w, page_info:getSize().h)
            page_info._zen_arrange_paint_to = function(self, bb, x, y)
                local perpage = tonumber(sort_widget.items_per_page) or 0
                local row_height = (tonumber(sort_widget.item_height) or 0)
                    + (tonumber(sort_widget.item_margin) or 0)
                local title_height = sort_widget.title_bar and sort_widget.title_bar:getHeight() or 0
                local content_bottom = sort_widget.dimen.y + title_height + perpage * row_height
                local paint_y = pager.getCenteredFooterY(
                    content_bottom,
                    y,
                    self:getSize().h,
                    perpage > 0 and row_height > 0
                )
                if not can_use_arrange_pager(sort_widget) then
                    return original_paint_to(self, bb, x, paint_y)
                end
                local footer_h = self:getSize().h
                update_arrange_pager_zones(sort_widget, paint_y, footer_h)
                pager.paint(
                    bb,
                    bar_x,
                    paint_y,
                    bar_w,
                    footer_h,
                    sort_widget.show_page,
                    sort_widget.pages,
                    "page_number"
                )
            end
        end

        local content = sort_widget[1] and sort_widget[1][1]
        local footer_group = content and content[2] and content[2][1]
        local footer_line = footer_group and footer_group[1]
        if footer_line then footer_line.style = "none" end

        if show_footer then
            page_info.paintTo = page_info._zen_arrange_paint_to
        else
            page_info.paintTo = function() end
        end
    end

    local function suppress_footer_page_button(sort_widget)
        local button = sort_widget and sort_widget.footer_page
        if not button then return end
        button.call_hold_input_on_tap = false
        button.tap_input = nil
        button.tap_input_func = nil
        button.hold_input = nil
        button.hold_input_func = nil
        button.callback = nil
        button:disableWithoutDimming()
        button.onTapSelectButton = function() return true end
        button.onHoldSelectButton = function() return true end
        button.onHoldReleaseSelectButton = function() return true end
        button.skip_paint = (sort_widget.pages or 0) <= 1
    end

    pctx.background_refresh_count = background_refresh_count
    pctx.discard_background_refreshes, pctx.get_plus_icon_path = discard_background_refreshes, get_plus_icon_path
    pctx.suppress_footer_button, pctx.item_is_enabled = suppress_footer_button, item_is_enabled
    pctx.toggle_sort_item, pctx.get_focused_item = toggle_sort_item, get_focused_item
    pctx.sync_pagination_footer = sync_pagination_footer
    pctx.suppress_footer_page_button = suppress_footer_page_button
end
