-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Horizontal battery icon for the status bars, drawn so its fill steps every 10%.
local Blitbuffer = require("ffi/blitbuffer")
local Geom = require("ui/geometry")
local Widget = require("ui/widget/widget")
local raw_paint = require("common/ui/raw_paint")

---@class ZenBatteryIcon: ZenWidget
local BatteryIcon = Widget:extend{
    face = nil,       -- text face the icon is sized against
    fgcolor = Blitbuffer.COLOR_BLACK, -- outline and charging bolt
    fill_color = nil, -- level color; defaults to fgcolor
    label_after = false, -- percent text follows: widen the trailing gap
}

-- Point-symmetric bolt in a unit box; every scanline crosses it once.
local BOLT = { { 0.75, 0 }, { 0, 0.6 }, { 0.45, 0.6 }, { 0.25, 1 }, { 1, 0.4 }, { 0.55, 0.4 } }

-- Nearest 10% so repaints only happen on visible steps; any charge keeps a sliver.
local function bucket(level)
    if level <= 0 then return 0 end
    return math.min(100, math.max(10, math.floor(level / 10 + 0.5) * 10))
end

-- Returns (fill bucket, plugged in), or nil without a battery.
---@return number?
---@return boolean?
function BatteryIcon.readState()
    local Device = require("device")
    if not Device:hasBattery() then return nil end
    local powerd = Device:getPowerDevice()
    return bucket(powerd:getCapacity()), powerd:isCharging() or powerd:isCharged()
end

-- Changes exactly when the drawn icon does; bars track it to decide repaints.
---@return string?
function BatteryIcon.stateKey()
    local level, charging = BatteryIcon.readState()
    if not level then return nil end
    return level .. (charging and "+" or "")
end

local function round(v) return math.floor(v + 0.5) end

-- Bolt scaled to w x h as one {x0, x1} span per row (0-based), at least 2px wide.
local function boltSpans(w, h)
    local spans, n = {}, #BOLT
    for row = 0, h - 1 do
        local py = (row + 0.5) / h
        local lo, hi = 1, 0
        for i = 1, n do
            local a, b = BOLT[i], BOLT[i % n + 1]
            if (a[2] <= py) ~= (b[2] <= py) then
                local px = a[1] + (py - a[2]) / (b[2] - a[2]) * (b[1] - a[1])
                lo, hi = math.min(lo, px), math.max(hi, px)
            end
        end
        local x0 = round(lo * w)
        spans[row] = { x0, math.max(x0 + 2, round(hi * w)) }
    end
    return spans
end

function BatteryIcon:init()
    if self.level == nil then self.level, self.charging = BatteryIcon.readState() end
    self.level = self.level or 0
    local size = self.face and self.face.size or require("device").screen:scaleBySize(14)
    -- Widths scale off u, height a bit more, so the icon grows taller without widening its slot.
    local u = size * 0.6
    local h = math.max(6, round(size * 0.7))
    self._h = h
    self._border = math.max(1, round(u / 9))
    self._body_w = round(u * 1.9)
    self._nub_w = math.max(2, self._border * 2)
    self._pad = math.max(1, round(u * 0.2))
    self._gap = self._pad + (self.label_after and math.max(1, round(u * 0.25)) or 0)
    if self.charging then
        -- Full battery height: the tips cut through the top and bottom walls.
        self._bolt_h = h
        self._bolt_w = round(h * 0.6)
        self._bolt = boltSpans(self._bolt_w, self._bolt_h)
    end
    self.width = self._pad + self._gap + self._body_w + self._nub_w
    self.height = h
    self.dimen = Geom:new{ w = self.width, h = self.height }
end

---@return table
function BatteryIcon:getSize()
    return self.dimen
end

-- Slot fitting: a drawing can't truncate like text, so it hides when capped below its width.
---@param max_width number
function BatteryIcon:setMaxWidth(max_width)
    if max_width < self.width then self.dimen.w, self._hidden = 0, true end
end

local function fillRect(bb, x, y, w, h, color)
    if w <= 0 or h <= 0 then return end
    if Blitbuffer.isColor8(color) then
        bb:paintRect(x, y, w, h, color)
    else
        raw_paint.run(bb, bb.paintRectRGB32, bb, x, y, w, h, color)
    end
end

-- Horizontal inset of each row of a w x h rect with corner radius r.
local function cornerInset(row, h, r)
    local d = row < r and r - row - 0.5 or row >= h - r and row - h + r + 0.5 or 0
    return d > 0 and round(r - math.sqrt(math.max(0, r * r - d * d))) or 0
end

-- Paints [x0, x1) on row y; cut(y) may return an x span to leave out.
local function paintRow(bb, x0, x1, y, color, cut)
    local c0, c1
    if cut then c0, c1 = cut(y) end
    if c0 and c0 < x1 and c1 > x0 then
        fillRect(bb, x0, y, c0 - x0, 1, color)
        fillRect(bb, c1, y, x1 - c1, 1, color)
    else
        fillRect(bb, x0, y, x1 - x0, 1, color)
    end
end

local function fillRounded(bb, x, y, w, h, r, color, cut)
    r = math.min(r, math.floor(w / 2), math.floor(h / 2))
    for row = 0, h - 1 do
        local i = cornerInset(row, h, r)
        paintRow(bb, x + i, x + w - i, y + row, color, cut)
    end
end

-- Ring of width b; inner corners use radius r - b so the wall keeps an even thickness.
local function strokeRounded(bb, x, y, w, h, r, b, color, cut)
    local ir = math.max(0, r - b)
    for row = 0, h - 1 do
        local o = cornerInset(row, h, r)
        local ir_row = row - b
        if ir_row < 0 or ir_row >= h - 2 * b then
            paintRow(bb, x + o, x + w - o, y + row, color, cut)
        else
            local i = b + cornerInset(ir_row, h - 2 * b, ir)
            fillRect(bb, x + o, y + row, i - o, 1, color)
            fillRect(bb, x + w - i, y + row, i - o, 1, color)
        end
    end
end

---@param bb ZenBlitbuffer
---@param x number
---@param y number
function BatteryIcon:paintTo(bb, x, y)
    self.dimen.x, self.dimen.y = x, y
    if self._hidden then return end
    local h, b, fg = self._h, self._border, self.fgcolor
    local bx = x + self._pad
    local inset = 2 * b
    local inner_w, inner_h = self._body_w - 2 * inset, h - 2 * inset
    local fill_w, fill_r = round(inner_w * self.level / 100), math.min(round(inner_h * 0.3), math.floor(inner_h / 2))

    -- Bolt sits mid-body; outline and fill are cut a border's width around it, never painted over,
    -- so any fill color and bar background show through the gap.
    local spans, bh = self._bolt, self._bolt_h
    local ox, cut
    if spans then
        ox = bx + round((self._body_w - self._bolt_w) / 2)
        cut = function(py)
            local lo, hi
            for row = math.max(0, py - y - b), math.min(bh - 1, py - y + b) do
                local s = spans[row]
                lo, hi = math.min(lo or s[1], s[1]), math.max(hi or s[2], s[2])
            end
            if lo then return ox + lo - b, ox + hi + b end
        end
        -- An edge inside the cut would leave dashes on some rows: stop clear of the bolt, or wrap it up
        -- to the first column that spans every fill row past the rounded corner, whichever is nearer.
        local left, right = math.huge, 0
        for py = y + inset, y + h - inset - 1 do
            local c0, c1 = cut(py)
            left, right = math.min(left, c0), math.max(right, c1)
        end
        right = right + 1 + cornerInset(0, inner_h, fill_r)
        local fx = bx + inset + fill_w
        if fx > left and fx < right then
            fill_w = math.min(inner_w, (fx - left < right - fx and left or right) - bx - inset)
        end
    end

    strokeRounded(bb, bx, y, self._body_w, h, round(h * 0.3), b, fg, cut)
    -- Nub tucks under the right wall so only its outer corners show rounded.
    local nub_h = math.max(2, round(h * 0.4))
    fillRounded(bb, bx + self._body_w - b, y + round((h - nub_h) / 2), self._nub_w + b, nub_h, b, fg)

    local fill = self.fill_color
    -- Pre-invert level RGB so night mode shows the real color, as ColorTextWidget does.
    if fill and not Blitbuffer.isColor8(fill) and require("device").screen.night_mode then fill = fill:invert() end
    fillRounded(bb, bx + inset, y + inset, fill_w, inner_h, fill_r, fill or fg, cut)
    if spans then
        for row = 0, bh - 1 do
            fillRect(bb, ox + spans[row][1], y + row, spans[row][2] - spans[row][1], 1, fg)
        end
    end
end

return BatteryIcon
