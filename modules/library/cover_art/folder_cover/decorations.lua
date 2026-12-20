-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Folder cover part: item count badge and spine lines painted around a cover.
---@param ctx table
return function(ctx)
    local M, get_config = ctx.M, ctx.get_config
    local Blitbuffer, Screen, Size

    local function paint_circle(bb, cx, cy, radius, color)
        for row = -radius, radius do
            local half = math.floor(math.sqrt(math.max(0, radius * radius - row * row)))
            if half > 0 then
                bb:paintRectRGB32(cx - half, cy + row, 2 * half, 1, color)
            end
        end
    end

    function M.paintDecorations(item, bb, config, x, y)
        config = get_config(config)
        local folder = config.browser_folder_cover or {}
        local frame = item and item._zen_cover_frame
        if not (frame and frame.dimen) then return end
        if folder.show_spine_lines == true then
            local features = config.features or {}
            M.paintSpines(bb, frame, x, y, {
                rounded = features.browser_cover_rounded_corners == true,
            })
        end

        local count = item._zen_folder_count
        if folder.show_item_count == false or not count then return end
        local Font = require("ui/font")
        local TextWidget = require("ui/widget/textwidget")
        local Badges = require("common/ui/badges")
        local ScreenUI = require("device").screen
        local size = math.floor(math.max(ScreenUI:scaleBySize(20),
            math.floor(frame.dimen.w * 0.14)) * Badges.getBadgeScale(config))
        local radius = math.floor(size / 2)
        local color = Badges.getBadgeColor(config)
        local foreground = Badges.getBadgeTextColor(config)
        local text = tostring(count)
        -- The cache key is the size the setting asks for, not the size the widget
        -- ended up with: comparing against the shrunk size would miss on every
        -- paint and rebuild the text widget each time.
        local requested_size = Badges.getBadgeFontSize(config, size, 0.26, 7)
        local fit_limit = math.floor(radius * 1.3)
        local font_size = requested_size
        local function build_widget(fs)
            return TextWidget:new{
                text = text,
                face = Font:getFace("cfont", fs),
                bold = true,
                fgcolor = foreground,
                padding = 0,
            }
        end
        -- A badge size change moves the circle, not the requested size, so the fit
        -- limit is part of the key: without it a shrink reuses a label fitted for
        -- the larger badge.
        local cached = item._zen_folder_count_badge
        if cached and (cached.text ~= text or cached.requested ~= requested_size
                or cached.fit_limit ~= fit_limit or cached.color ~= foreground) then
            cached.widget:free()
            cached = nil
        end
        if not cached then
            local widget = build_widget(font_size)
            -- A wide count (four digits) can still exceed the circle at a large
            -- setting; shrink it the way the series badge does. The loop starts at
            -- the requested size and goes below the 7dp default floor only when
            -- even that would paint outside the badge.
            local fitted_w = widget:getSize().w
            while font_size > 1 and fitted_w > fit_limit do
                widget:free()
                font_size = font_size - 1
                widget = build_widget(font_size)
                fitted_w = widget:getSize().w
            end
            cached = {
                text = text,
                requested = requested_size,
                fit_limit = fit_limit,
                size = font_size,
                color = foreground,
                widget = widget,
            }
            item._zen_folder_count_badge = cached
        end
        local inset = Badges.getBadgeInset(radius)
        local badge_x = frame.dimen.x + frame.dimen.w - radius - inset
        local badge_y = frame.dimen.y + radius + inset
        paint_circle(bb, badge_x, badge_y, radius + 2, foreground)
        paint_circle(bb, badge_x, badge_y, radius, color)
        Badges.paintBadgeText(bb, cached.widget, badge_x, badge_y + 0.5)
    end

    function M.decorateWidget(widget, frame, count, config)
        if not (widget and type(widget.paintTo) == "function") then return widget end
        local state = {
            _zen_cover_frame = frame,
            _zen_folder_count = count and count > 0 and count or nil,
        }
        local original_paint = widget.paintTo
        widget.paintTo = function(self, bb, x, y)
            original_paint(self, bb, x, y)
            M.paintDecorations(state, bb, config, x, y)
        end
        local original_free = widget.free
        if type(original_free) == "function" then
            widget.free = function(self, ...)
                if state._zen_folder_count_badge then
                    state._zen_folder_count_badge.widget:free()
                    state._zen_folder_count_badge = nil
                end
                return original_free(self, ...)
            end
        end
        return widget
    end

    function M.paintSpines(bb, frame, item_x, item_y, options)
        local dimen = frame and frame.dimen
        if not (bb and dimen and dimen.x and dimen.y and dimen.w and dimen.h) then return end
        options = options or {}

        if not Screen then
            Blitbuffer = require("ffi/blitbuffer")
            Screen = require("device").screen
            Size = require("ui/size")
        end
        local thickness = math.max(1, Screen:scaleBySize(2))
        local margin = Size.line.medium
        local cover_gap = math.max(1, Screen:scaleBySize(1))
        local spine_gap = 2 * thickness + margin + cover_gap
        local lines_h = 2 * thickness + margin
        local top_h = lines_h + cover_gap
        local orientation = options.orientation
        if not orientation then
            local top_gap = dimen.y - (item_y or 0)
            local left_gap = dimen.x - (item_x or 0)
            orientation = (top_gap >= top_h or left_gap < spine_gap) and "top" or "left"
        end

        local inset = options.rounded and Screen:scaleBySize(4) or 0
        local extent = options.line_extent
            or (orientation == "top" and dimen.w or dimen.h)
        local first_length = math.max(0, math.floor(extent * (0.97 ^ 2)) - 2 * inset)
        local second_length = math.max(0, math.floor(extent * 0.97) - 2 * inset)
        local color = Blitbuffer.COLOR_GRAY_4 or Blitbuffer.COLOR_BLACK

        local function paint_spine(x, y, width, height)
            if bb.paintRoundedRect then
                bb:paintRoundedRect(x, y, width, height, color,
                    math.max(1, math.floor(math.min(width, height) / 2)))
            else
                bb:paintRect(x, y, width, height, color)
            end
        end

        if orientation == "top" then
            local first_y = dimen.y - top_h
            if first_length > 0 then
                paint_spine(dimen.x + math.floor((dimen.w - first_length) / 2),
                    first_y, first_length, thickness)
            end
            if second_length > 0 then
                paint_spine(dimen.x + math.floor((dimen.w - second_length) / 2),
                    first_y + thickness + margin, second_length, thickness)
            end
        else
            local center_y = options.center_y or dimen.y + dimen.h / 2
            local first_x = dimen.x - spine_gap
            if first_length > 0 then
                paint_spine(first_x, math.floor(center_y - first_length / 2),
                    thickness, first_length)
            end
            if second_length > 0 then
                paint_spine(first_x + thickness + margin,
                    math.floor(center_y - second_length / 2),
                    thickness, second_length)
            end
        end
        return orientation
    end
end
