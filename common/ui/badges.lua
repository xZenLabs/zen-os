-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Cover and list badges: size, colours and painting.
local Accent = require("common/ui/accent")
---@class ZenBadges
local M = {}

--- Scale multiplier for mosaic cover badge sizes (compact=1.0, normal=1.10, large=1.20).
--- Returns the corner inset for badge positioning (same value for all 4 corners).
--- Changing the factor here moves all badges in/out uniformly.
---@param r number badge radius, or half-height for pill badges
---@return number
function M.getBadgeInset(r)
    return math.floor(r * 0.40)
end

---@param bb ZenBlitbuffer
---@param cx number
---@param cy number
---@param radius number
---@param color ZenBlitbuffer
function M.paintBadgeCircle(bb, cx, cy, radius, color)
    for row = -radius, radius do
        local half = math.floor(math.sqrt(math.max(0, radius * radius - row * row)))
        if half > 0 then bb:paintRectRGB32(cx - half, cy + row, 2 * half, 1, color) end
    end
end

-- Row of a TextWidget where its drawn glyphs are centred; nil when it cannot be measured.
local function ink_center_row(widget)
    local xtext = widget._xtext
    if not xtext then return end
    local RenderText = require("ui/rendertext")
    widget._xshaping = widget._xshaping or xtext:shapeLine(widget._shape_start,
        widget._shape_end, widget._shape_idx_to_substitute_with_ellipsis)
    local top, low, high -- ink top, lowest and highest glyph bottom: rows above the baseline
    for _i, xglyph in ipairs(widget._xshaping) do
        local glyph = RenderText:getGlyphByIndex(
            widget.face.getFallbackFont(xglyph.font_num), xglyph.glyph, widget.bold)
        local ink_h = glyph.bb:getHeight()
        if ink_h > 0 then
            local t = glyph.t + xglyph.y_offset
            local b = t - ink_h
            top = math.max(top or t, t)
            low = math.min(low or b, b)
            high = math.max(high or b, b)
        end
    end
    if not top then return end
    -- The ink ends at the baseline unless every glyph floats above it or dips below it:
    -- a lone descender must not lift the digits beside it.
    local bottom = math.max(low, math.min(high, 0))
    return widget:getBaseline() - (top + bottom) / 2
end

--- Paints a TextWidget with its glyphs centred on (cx, cy), in pixel-edge coordinates.
--- Centring the line box leaves digits and icons high: they never use its descender space.
---@param bb ZenBlitbuffer
---@param widget table
---@param cx number
---@param cy number
function M.paintBadgeText(bb, widget, cx, cy)
    local size = widget:getSize()
    if widget._zen_ink_row == nil then
        local ok, row = pcall(ink_center_row, widget)
        widget._zen_ink_row = ok and row or size.h / 2
    end
    -- Half-pixel ties go up, where the line-box centring used to put them.
    widget:paintTo(bb, math.floor(cx - size.w / 2), math.ceil(cy - widget._zen_ink_row - 0.5))
end

--- Widest label that clears the edges of a progress badge `badge_w` px wide.
--- At the derived font, two digits fill up to ~0.935 of it and "100%" ~1.14.
---@param badge_w number
---@return number
function M.getBadgeLabelWidth(badge_w)
    return math.floor(badge_w * 0.94)
end

--- Bold badge label at font `size`, shrunk (not below 7) until at most `max_w` wide.
---@param text string
---@param size number
---@param color ZenBlitbuffer
---@param max_w? number
---@return table
function M.newBadgeText(text, size, color, max_w)
    local Font = require("ui/font")
    local TextWidget = require("ui/widget/textwidget")
    while true do
        local widget = TextWidget:new{
            text = text,
            face = Font:getFace("cfont", size),
            bold = true,
            fgcolor = color,
            padding = 0,
        }
        if not max_w or size <= 7 or widget:getSize().w <= max_w then return widget end
        widget:free()
        size = size - 1
    end
end

local function badge_line_painter(bb, width, height, color)
    local thickness = math.max(2, math.floor(math.min(width, height) / 8))
    return function(x0, y0, x1, y1)
        local steps = math.max(math.abs(x1 - x0), math.abs(y1 - y0))
        if steps == 0 then steps = 1 end
        for step = 0, steps do
            local t = step / steps
            bb:paintRectRGB32(math.floor(x0 + t * (x1 - x0)),
                math.floor(y0 + t * (y1 - y0)), thickness, thickness, color)
        end
    end
end

---@param bb ZenBlitbuffer
---@param x number
---@param y number
---@param width number
---@param height number
---@param color ZenBlitbuffer
function M.paintBadgeCheck(bb, x, y, width, height, color)
    local line = badge_line_painter(bb, width, height, color)
    local lx0, ly0 = x + math.floor(width * 0.08), y + math.floor(height * 0.62)
    local lx1, ly1 = x + math.floor(width * 0.30), y + math.floor(height * 0.82)
    line(lx0, ly0, lx1, ly1)
    line(lx1, ly1, x + math.floor(width * 0.82), y + math.floor(height * 0.18))
end

-- Down arrow over a tray line.
---@param bb ZenBlitbuffer
---@param x number
---@param y number
---@param width number
---@param height number
---@param color ZenBlitbuffer
function M.paintBadgeDownload(bb, x, y, width, height, color)
    local line = badge_line_painter(bb, width, height, color)
    local cx = x + math.floor(width * 0.45)
    local tip = y + math.floor(height * 0.66)
    line(cx, y + math.floor(height * 0.04), cx, tip)
    line(x + math.floor(width * 0.18), y + math.floor(height * 0.40), cx, tip)
    line(x + math.floor(width * 0.72), y + math.floor(height * 0.40), cx, tip)
    local base = y + math.floor(height * 0.86)
    line(x + math.floor(width * 0.08), base, x + math.floor(width * 0.82), base)
end

---@param config? ZenConfig
---@return number
function M.getBadgeScale(config)
    local sz = type(config) == "table"
        and type(config.browser_cover_badges) == "table"
        and config.browser_cover_badges.badge_size
    if sz == "extra_large" then return 1.50 end
    if sz == "large"       then return 1.20 end
    if sz == "compact"     then return 1.0 end
    return 1.10
end

---@param config? ZenConfig
---@param size number
---@param ratio number
---@param minimum number
---@return number
function M.getBadgeFontSize(config, size, ratio, minimum)
    local Scale = require("common/ui/scale")
    local requested = type(config) == "table"
        and type(config.browser_cover_badges) == "table"
        and tonumber(config.browser_cover_badges.badge_font_size)
    if requested then
        -- The box is what the text must fit, so cap there: capping at the derived
        -- size instead would let this setting only shrink text, never raise it.
        local cap = math.max(1, math.floor(Scale.fontFromPx(size * 0.6)))
        return math.max(1, math.min(math.ceil(requested), cap))
    end
    return math.max(math.ceil(minimum * M.getBadgeScale(config)),
        Scale.fontFromTunedPx(size * ratio))
end

local function get_badge_rgb(config)
    local c = type(config) == "table"
        and type(config.browser_cover_badges) == "table"
        and config.browser_cover_badges.badge_color
    if type(c) == "table" then
        local r = math.max(0, math.min(255, tonumber(c[1] or c.r) or 0))
        local g = math.max(0, math.min(255, tonumber(c[2] or c.g) or 0))
        local b = math.max(0, math.min(255, tonumber(c[3] or c.b) or 0))
        local opacity = math.max(0, math.min(100, tonumber(config.browser_cover_badges.badge_opacity) or 100))
        if opacity < 100 then
            local Blitbuffer = require("ffi/blitbuffer")
            local color = Blitbuffer.COLOR_WHITE:getColorRGB32()
            color:blend(Blitbuffer.ColorRGB32(r, g, b, 255), math.floor(opacity * 255 / 100 + 0.5))
            return color:getR(), color:getG(), color:getB()
        end
        return r, g, b
    end
end

--- Returns the custom badge fill or accent, defaulting to black.
---@param config? ZenConfig
---@return ZenBlitbuffer
function M.getBadgeColor(config)
    local Blitbuffer = require("ffi/blitbuffer")
    local r, g, b = get_badge_rgb(config)
    if r then
        return Blitbuffer.ColorRGB32(r, g, b, 255)
    end
    if Accent.isEnabled(config) then return Accent.color(config) end
    return Blitbuffer.COLOR_BLACK
end

--- True when badge fill should use white contrast text/outline.
---@param config? ZenConfig
---@return boolean
function M.isBadgeDark(config)
    local r, g, b = get_badge_rgb(config)
    if r then return r == 0 and g == 0 and b == 0 end
    if Accent.isEnabled(config) then
        return Accent.foreground(config) == require("ffi/blitbuffer").COLOR_WHITE
    end
    return true
end

--- Returns the foreground color for text/icons drawn inside a badge.
---@param config? ZenConfig
---@return ZenBlitbuffer
function M.getBadgeTextColor(config)
    local Blitbuffer = require("ffi/blitbuffer")
    if M.isBadgeDark(config) then
        return Blitbuffer.COLOR_WHITE
    end
    return Blitbuffer.COLOR_BLACK
end

return M
