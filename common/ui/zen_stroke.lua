-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Anti-aliased chart strokes: lines of any thickness with round ends, and dots.
-- Coverage collects in a buffer first, so the overlapping segments of a polyline do not
-- darken each other's edges; paint() then blends it in one color.

local ffi = require("ffi")

---@class ZenStroke
---@field x number
---@field y number
---@field w number
---@field h number
---@field coverage ffi.cdata* uint8_t[w * h]
---@field smooth boolean
---@field left? number
---@field right? number
---@field top? number
---@field bottom? number
local Stroke = {}
Stroke.__index = Stroke

---@param x number
---@param y number
---@param w number
---@param h number
---@return ZenStroke
function Stroke.new(x, y, w, h)
    w, h = math.max(1, w), math.max(1, h)
    local settings = rawget(_G, "G_reader_settings")
    return setmetatable({
        x = x, y = y, w = w, h = h,
        coverage = ffi.new("uint8_t[?]", w * h),
        smooth = not settings or settings:nilOrTrue("anti_alias_ui"),
    }, Stroke)
end

---@param x0 number
---@param y0 number
---@param x1 number
---@param y1 number
---@param thickness number
function Stroke:line(x0, y0, x1, y1, thickness)
    -- An even thickness is centred between two pixels, which keeps straight lines crisp.
    local shift = thickness % 2 == 0 and 0.5 or 0
    x0, y0 = x0 - self.x - shift, y0 - self.y - shift
    x1, y1 = x1 - self.x - shift, y1 - self.y - shift
    local reach = thickness / 2 + 0.5
    local left = math.max(0, math.ceil(math.min(x0, x1) - reach))
    local right = math.min(self.w - 1, math.floor(math.max(x0, x1) + reach))
    local top = math.max(0, math.ceil(math.min(y0, y1) - reach))
    local bottom = math.min(self.h - 1, math.floor(math.max(y0, y1) + reach))
    if left > right or top > bottom then return end
    local dx, dy = x1 - x0, y1 - y0
    local length2 = dx * dx + dy * dy
    local coverage, smooth = self.coverage, self.smooth
    for py = top, bottom do
        local row = py * self.w
        for px = left, right do
            -- Distance from the pixel to the nearest point of the segment.
            local t = length2 > 0 and ((px - x0) * dx + (py - y0) * dy) / length2 or 0
            t = t < 0 and 0 or t > 1 and 1 or t
            local ex, ey = px - x0 - t * dx, py - y0 - t * dy
            local cover = reach - math.sqrt(ex * ex + ey * ey)
            if not smooth then cover = cover >= 0.5 and 1 or 0 end
            if cover > 0 then
                local value = cover >= 1 and 255 or math.floor(cover * 255)
                if value > coverage[row + px] then coverage[row + px] = value end
            end
        end
    end
    self.left = math.min(self.left or left, left)
    self.right = math.max(self.right or right, right)
    self.top = math.min(self.top or top, top)
    self.bottom = math.max(self.bottom or bottom, bottom)
end

-- Dashes `dash` long and `gap` apart along a line. `offset` is how far into that pattern
-- the line starts; returns it for the line that follows, so dashes run on along a polyline.
---@param x0 number
---@param y0 number
---@param x1 number
---@param y1 number
---@param thickness number
---@param dash number
---@param gap number
---@param offset? number
---@return number
function Stroke:dashes(x0, y0, x1, y1, thickness, dash, gap, offset)
    local dx, dy = x1 - x0, y1 - y0
    local length = math.sqrt(dx * dx + dy * dy)
    if length == 0 then return offset or 0 end
    local at = -(offset or 0)
    while at < length do
        local from, to = math.max(0, at), math.min(length, at + dash)
        if to > from then
            self:line(x0 + dx * from / length, y0 + dy * from / length,
                x0 + dx * to / length, y0 + dy * to / length, thickness)
        end
        at = at + dash + gap
    end
    return ((offset or 0) + length) % (dash + gap)
end

---@param cx number
---@param cy number
---@param diameter number
---@return nil
function Stroke:dot(cx, cy, diameter)
    return self:line(cx, cy, cx, cy, diameter)
end

---@param bb ZenBlitbuffer
---@param color ZenBlitbuffer
function Stroke:paint(bb, color)
    if not self.left then return end
    local ink = color:getColorRGB32()
    local coverage = self.coverage
    -- setPixelBlend does no bounds checking.
    local left = math.max(self.left, -self.x)
    local right = math.min(self.right, bb:getWidth() - 1 - self.x)
    for py = math.max(self.top, -self.y), math.min(self.bottom, bb:getHeight() - 1 - self.y) do
        local row = py * self.w
        for px = left, right do
            local value = coverage[row + px]
            if value > 0 then
                ink.alpha = value
                bb:setPixelBlend(self.x + px, self.y + py, ink)
            end
        end
    end
end

return Stroke
