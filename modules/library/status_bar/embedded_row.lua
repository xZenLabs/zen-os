-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Item rows embedded in other panels, their changed-item refresh regions, and TouchMenu panel refreshes.
return function(ctx)
    local Device = require("device")
    local Font = require("ui/font")
    local Geom = require("ui/geometry")
    local HorizontalGroup = require("ui/widget/horizontalgroup")
    local HorizontalSpan = require("ui/widget/horizontalspan")
    local LeftContainer = require("ui/widget/container/leftcontainer")
    local OverlapGroup = require("ui/widget/overlapgroup")
    local RightContainer = require("ui/widget/container/rightcontainer")
    local UIManager = require("ui/uimanager")
    local Screen = Device.screen
    local Blitbuffer = require("ffi/blitbuffer")
    local LineWidget = require("ui/widget/linewidget")
    local Size = require("ui/size")
    local VerticalGroup = require("ui/widget/verticalgroup")
    local WidgetResources = require("common/ui/widget_resources")
    local clock_timer = require("common/core/clock_timer")
    local library_font = require("common/ui/fonts/library_font")
    local config, h_padding, getBarFont, _buildGroup = ctx.config, ctx.h_padding, ctx.getBarFont, ctx.buildGroup
    local topmost_non_toast_widget = ctx.topmost_non_toast_widget

    -- OverlapGroup/VerticalGroup do not track their painted origin; tap hit-tests need it.
    local function track_origin(widget)
        local paint = widget.paintTo
        widget.paintTo = function(w, bb, x, y)
            w.dimen.x, w.dimen.y = x, y
            return paint(w, bb, x, y)
        end
    end

    -- Item row without file-browser navigation, for other panels. opts: padding (default h_padding), font_name
    -- (sizemap key, default xx_smallinfofont), font_size_delta, bold_text, show_bottom_border (default false).
    local function buildStatusRow(width, opts)
        opts = opts or {}
        local edge_pad = opts.padding ~= nil and opts.padding or h_padding
        local face
        if opts.font_name then
            local sized = Font.sizemap and Font.sizemap[opts.font_name]
            if sized then
                if type(opts.font_size_delta) == "number" then
                    sized = math.max(8, sized + opts.font_size_delta)
                end
                face = library_font.getFace(sized)
            end
        end
        if not face then face = getBarFont() end

        -- Too narrow for every item: the ones nearest the middle drop out until nothing overlaps.
        local orders, groups = {}, {}
        for side, key in pairs{ left = "left_order", center = "center_order", right = "right_order" } do
            orders[side] = {}
            for _i, item in ipairs(config[key] or {}) do orders[side][#orders[side] + 1] = item end
        end
        local function build()
            for _i, side in ipairs{ "left", "center", "right" } do
                local content, items, values = _buildGroup(orders[side], face, opts.bold_text)
                groups[side] = { content, items, values, w = content and content:getSize().w or 0 }
            end
        end
        local gap = Screen:scaleBySize(6)
        local function crowded_side()
            local l, c, r, inner = groups.left.w, groups.center.w, groups.right.w, width - edge_pad * 2
            if c > inner then return "center" end
            if c > 0 then
                local c_x = math.floor((width - c) / 2)
                local over_l = l > 0 and edge_pad + l + gap > c_x
                local over_r = r > 0 and c_x + c + gap > width - edge_pad - r
                if over_l and over_r then return l >= r and "left" or "right" end
                return over_l and "left" or over_r and "right" or nil
            end
            if l > 0 and r > 0 and l + gap + r > inner then return l >= r and "left" or "right" end
            return l > inner and "left" or r > inner and "right" or nil
        end
        build()
        for _i = 1, #orders.left + #orders.center + #orders.right do
            local side = crowded_side()
            if not side then break end
            if side == "right" then table.remove(orders.right, 1) else table.remove(orders[side]) end
            for _k, group in pairs(groups) do if group[1] then group[1]:free() end end
            build()
        end
        local left_content, left_items, left_values = unpack(groups.left, 1, 3)
        local center_content, center_items, center_values = unpack(groups.center, 1, 3)
        local right_content, right_items, right_values = unpack(groups.right, 1, 3)

        local row_height = Screen:scaleBySize(opts.row_height or 16)
        local function upd(w)
            if w then local s = w:getSize(); if s and s.h > row_height then row_height = s.h end end
        end
        upd(left_content); upd(center_content); upd(right_content)

        local left_group = HorizontalGroup:new{}
        table.insert(left_group, HorizontalSpan:new{ width = edge_pad })
        if left_content then table.insert(left_group, left_content) end

        local row = OverlapGroup:new{
            dimen = Geom:new{ w = width, h = row_height },
            LeftContainer:new{
                dimen = Geom:new{ w = width, h = row_height },
                left_group,
            },
        }
        track_origin(row)
        if center_content then
            local CenterContainer = require("ui/widget/container/centercontainer")
            table.insert(row, CenterContainer:new{
                dimen = Geom:new{ w = width, h = row_height },
                center_content,
            })
        end
        if right_content then
            table.insert(row, RightContainer:new{
                dimen = Geom:new{ w = width, h = row_height },
                HorizontalGroup:new{
                    right_content,
                    HorizontalSpan:new{ width = edge_pad },
                },
            })
        end
        local item_regions = {}
        local function add_item_regions(items, offset)
            for key, region in pairs(items or {}) do
                item_regions[key] = Geom:new{
                    x = offset + region.x, y = 0, w = region.w, h = row_height,
                }
            end
        end
        add_item_regions(left_items, edge_pad)
        if center_content then
            add_item_regions(center_items,
                math.floor((width - center_content:getSize().w) / 2))
        end
        if right_content then
            add_item_regions(right_items,
                width - edge_pad - right_content:getSize().w)
        end
        row._zen_status_item_regions = item_regions
        row._zen_status_item_values = {}
        for key, value in pairs(left_values) do row._zen_status_item_values[key] = value end
        for key, value in pairs(center_values) do row._zen_status_item_values[key] = value end
        for key, value in pairs(right_values) do row._zen_status_item_values[key] = value end
        if opts.show_bottom_border ~= true then
            return row
        end
        local border = LineWidget:new{
            dimen = Geom:new{ w = math.max(1, width - edge_pad * 2), h = Size.line.medium },
            background = Blitbuffer.COLOR_LIGHT_GRAY,
        }
        local CenterContainer = require("ui/widget/container/centercontainer")
        local vg = VerticalGroup:new{ align = "center", row }
        table.insert(vg, CenterContainer:new{
            dimen = Geom:new{ w = width, h = Size.line.medium },
            border,
        })
        vg.dimen = Geom:new{ w = width, h = row_height + Size.line.medium }
        track_origin(vg)
        vg._zen_status_item_regions = item_regions
        vg._zen_status_item_values = row._zen_status_item_values
        return vg
    end

    local function statusRowRefreshRegions(previous, current)
        local old_regions = previous and previous._zen_status_item_regions or {}
        local new_regions = current and current._zen_status_item_regions or {}
        local old_values = previous and previous._zen_status_item_values
        local new_values = current and current._zen_status_item_values
        local wanted = {}
        if type(old_values) == "table" and type(new_values) == "table" then
            for key, value in pairs(old_values) do
                if value ~= new_values[key] then wanted[key] = true end
            end
            for key, value in pairs(new_values) do
                if value ~= old_values[key] then wanted[key] = true end
            end
        else
            for key in pairs(old_regions) do wanted[key] = true end
            for key in pairs(new_regions) do wanted[key] = true end
        end

        local function moved(first, second)
            return not first or not second
                or first.x ~= second.x or first.y ~= second.y
                or first.w ~= second.w or first.h ~= second.h
        end
        for key, region in pairs(old_regions) do
            if moved(region, new_regions[key]) then wanted[key] = true end
        end
        for key, region in pairs(new_regions) do
            if moved(old_regions[key], region) then wanted[key] = true end
        end

        local regions = {}
        for key in pairs(wanted) do
            local first, second = old_regions[key], new_regions[key]
            if first or second then
                local x = math.min(first and first.x or second.x, second and second.x or first.x)
                local y = math.min(first and first.y or second.y, second and second.y or first.y)
                regions[#regions + 1] = Geom:new{
                    x = x,
                    y = y,
                    w = math.max(first and first.x + first.w or 0,
                        second and second.x + second.w or 0) - x,
                    h = math.max(first and first.y + first.h or 0,
                        second and second.y + second.h or 0) - y,
                }
            end
        end
        return regions
    end

    -- Refresh TouchMenu panels from the shared minute heartbeat.
    local function schedulePanelRefresh(menu)
        if menu._zen_status_timer then
            clock_timer.unbind(menu)
        end
        local function tick(target)
            if not (target.item_table and target.item_table.panel) then
                target._zen_status_timer = nil
                clock_timer.unbind(target)
                return
            end
            local top_widget = topmost_non_toast_widget()
            if not top_widget or (top_widget ~= target and top_widget ~= target.show_parent) then return end
            local status = target._zen_panel_refs and target._zen_panel_refs.status_row
            local previous = status and status.parent[status.index]
            if not (previous and previous.dimen) then return end
            local current = status.build()
            local old_size, new_size = previous:getSize(), current:getSize()
            if old_size.w ~= new_size.w or old_size.h ~= new_size.h then
                WidgetResources.free(current)
                target:updateItems()
                return
            end
            local regions = statusRowRefreshRegions(previous, current)
            if #regions == 0 then WidgetResources.free(current); return end
            local x, y = previous.dimen.x, previous.dimen.y
            WidgetResources.replaceChild(status.parent, status.index, current)
            for _i, region in ipairs(regions) do
                region.x, region.y, region.w, region.h = Screen.bb:getBoundedRect(
                    x + region.x, y + region.y, region.w, region.h)
                if region.w > 0 and region.h > 0 then
                    -- Clip painting as well as the display refresh to changed items.
                    local bb = Blitbuffer.new(region.w, region.h, Screen.bb:getType())
                    bb:setInverse(Screen.bb:getInverse())
                    bb:fill(Blitbuffer.COLOR_WHITE)
                    current:paintTo(bb, x - region.x, y - region.y)
                    Screen.bb:blitFrom(bb, region.x, region.y, 0, 0, region.w, region.h)
                    bb:free()
                    UIManager:setDirty(nil, "ui", region, target.dithered)
                end
            end
            current.dimen.x, current.dimen.y = x, y
        end
        menu._zen_status_timer = tick
        clock_timer.bind(menu, tick)
    end

    local function cancelPanelRefresh(menu)
        if menu._zen_status_timer then
            clock_timer.unbind(menu)
            menu._zen_status_timer = nil
        end
    end

    ctx.buildStatusRow, ctx.statusRowRefreshRegions = buildStatusRow, statusRowRefreshRegions
    ctx.schedulePanelRefresh, ctx.cancelPanelRefresh = schedulePanelRefresh, cancelPanelRefresh
end
