-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Pill-shaped boolean toggle for e-ink. Visual only: the parent handles input through hitTest() and its callback.

local Blitbuffer = require("ffi/blitbuffer")
local Accent     = require("common/ui/accent")
local Device     = require("device")
local Geom       = require("ui/geometry")
local Screen     = Device.screen

-- Scanline drawing: bb:paintRect only.
local function paintPill(bb, px, py, pw, ph, color)
    if pw <= 0 or ph <= 0 then return end
    local paint = Blitbuffer.isColor8(color) and bb.paintRect or bb.paintRectRGB32
    local r = math.min(pw, ph) / 2.0
    for row = 0, ph - 1 do
        local dy    = (row + 0.5) - ph * 0.5
        local inset = 0
        if math.abs(dy) < r then
            inset = math.ceil(r - math.sqrt(r * r - dy * dy))
        end
        local rw = pw - 2 * inset
        if rw > 0 then
            paint(bb, px + inset, py + row, rw, 1, color)
        end
    end
end

local function paintCircle(bb, cx, cy, r, color)
    for row = -r, r do
        local half = math.floor(math.sqrt(r * r - row * row) + 0.5)
        if half > 0 then
            bb:paintRect(cx - half, cy + row, half * 2, 1, color)
        end
    end
end

-- Plain table class, not an InputContainer.
---@class ZenToggle
---@field width number
---@field height number
---@field value? boolean
---@field value_func? fun(): boolean
---@field on_change? fun(value: boolean)
---@field dimen table
---@field _value boolean
---@field _border number
---@field _pad number
---@field _knob_r number
local ZenToggle = {}
ZenToggle.__index = ZenToggle

---@param o? table
---@return ZenToggle
function ZenToggle:new(o)
    local obj   = setmetatable(o or {}, self)
    obj.height  = obj.height or Screen:scaleBySize(28)
    obj.width   = obj.width  or Screen:scaleBySize(56)
    obj._border = Screen:scaleBySize(2)  -- border width
    obj._pad    = Screen:scaleBySize(3)  -- gap between knob edge and pill edge
    obj._knob_r = math.max(1, math.floor(obj.height / 2) - obj._pad)
    obj._value  = obj.value and true or false
    obj.dimen   = Geom:new{ w = obj.width, h = obj.height }
    return obj
end

--- Returns the current boolean state.  value_func takes precedence for live reads.
---@return boolean
function ZenToggle:getValue()
    if self.value_func then return self.value_func() end
    return self._value
end

--- Update internal state without firing on_change.
---@param is_on? boolean
function ZenToggle:setValue(is_on)
    self._value = is_on and true or false
end

--- Flip internal state and fire on_change.
function ZenToggle:toggle()
    self._value = not self._value
    if self.on_change then self.on_change(self._value) end
end

--- Returns true if pos (Geom point) is inside the toggle area.
---@param pos table
---@return boolean
function ZenToggle:hitTest(pos)
    return self.dimen ~= nil and pos:intersectWith(self.dimen)
end

---@return table
function ZenToggle:getSize()
    return self.dimen
end

-- Also keeps dimen.x/y in sync for hit-testing.
---@param bb ZenBlitbuffer
---@param x number
---@param y number
function ZenToggle:paintTo(bb, x, y)
    self.dimen.x = x
    self.dimen.y = y

    local w   = self.width
    local h   = self.height
    local kr  = self._knob_r
    local pad = self._pad
    local bw  = self._border
    local cy  = y + math.floor(h / 2)

    if self:getValue() then
        paintPill(bb, x, y, w, h, Blitbuffer.COLOR_BLACK)
        paintPill(bb, x + bw, y + bw, w - 2 * bw, h - 2 * bw, Accent.color())
        paintCircle(bb, x + w - pad - kr, cy, kr, Accent.foreground())
    else
        -- OFF: black-bordered pill (white interior), black knob on the left
        -- Offset by bw so the visual gap from the inner wall matches ON-state gap
        paintPill(bb, x, y, w, h, Blitbuffer.COLOR_BLACK)
        paintPill(bb, x + bw, y + bw, w - 2 * bw, h - 2 * bw, Blitbuffer.COLOR_WHITE)
        paintCircle(bb, x + bw + pad + kr, cy, kr, Blitbuffer.COLOR_BLACK)
    end
end

-- Required by WidgetContainer.propagateEvent — we handle no events directly.
---@param _event table
---@return boolean
function ZenToggle:handleEvent(_event)
    return false
end

return ZenToggle
