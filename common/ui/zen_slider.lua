-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Horizontal slider with a pill track and round knob. Visual only: the parent handles gestures through
-- applyPosition() and hitTest().

local Blitbuffer = require("ffi/blitbuffer")
local Accent     = require("common/ui/accent")
local Device     = require("device")
local Geom       = require("ui/geometry")
local Math       = require("optmath")
local UIManager  = require("ui/uimanager")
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
    local paint = Blitbuffer.isColor8(color) and bb.paintRect or bb.paintRectRGB32
    for row = -r, r do
        local half = math.floor(math.sqrt(r * r - row * row) + 0.5)
        if half > 0 then
            paint(bb, cx - half, cy + row, half * 2, 1, color)
        end
    end
end

-- Plain table class, not an InputContainer.
---@class ZenSlider
---@field width? number
---@field height number
---@field value? number
---@field value_min number
---@field value_max number
---@field fractional_value? boolean
---@field default_value? number
---@field is_rtl? boolean
---@field grab_anywhere? boolean
---@field hide_knob? boolean
---@field track_height number
---@field fill_height number
---@field knob_radius number
---@field fill_color ZenBlitbuffer
---@field track_color ZenBlitbuffer
---@field knob_color ZenBlitbuffer
---@field knob_bg_color ZenBlitbuffer
---@field dimen table
---@field on_change? fun(value: number)
---@field on_drag_start? fun()
---@field on_drag_end? fun()
---@field _value number
---@field _dragging? boolean
---@field _night_mode? boolean
---@field _prev_knob_abs_x? number
---@field _accent_fill boolean
---@field _accent_track boolean
---@field _accent_knob boolean
local ZenSlider = {}
ZenSlider.__index = ZenSlider

---@param o table
---@return ZenSlider
function ZenSlider:new(o)
    local obj = setmetatable(o or {}, self)
    obj.track_height  = obj.track_height  or Screen:scaleBySize(1)   -- very thin rail
    obj.fill_height   = obj.fill_height   or Screen:scaleBySize(6)   -- thicker filled bar
    obj.knob_radius   = obj.knob_radius   or Screen:scaleBySize(16.5)
    obj._accent_fill  = not obj.fill_color
    obj._accent_track = not obj.track_color and obj._accent_fill
    obj._accent_knob  = not obj.knob_color
    obj._night_mode   = Screen.night_mode
    obj.fill_color    = obj.fill_color    or Accent.color()
    obj.track_color   = obj.track_color   or obj.fill_color -- Avoid black-to-color rail trails on e-ink.
    obj.knob_color    = obj.knob_color    or Accent.color()
    obj.knob_bg_color = obj.knob_bg_color or Blitbuffer.COLOR_WHITE
    local knob_d  = obj.knob_radius * 2
    obj.height    = knob_d + Screen:scaleBySize(6)
    obj.dimen     = Geom:new{ w = obj.width or 0, h = obj.height }
    obj._value    = math.max(obj.value_min,
                    math.min(obj.value_max,
                    obj.fractional_value and (obj.value or obj.value_min) or Math.round(obj.value or obj.value_min)))
    return obj
end

---@return number
---@return number
function ZenSlider:_trackBounds()
    local r = self.knob_radius
    return r, (self.width or 0) - r
end

---@param v number
---@return number
function ZenSlider:_valueToX(v)
    local x0, x1 = self:_trackBounds()
    local range   = self.value_max - self.value_min
    -- Zero range: the single value is both min and max, keep it at the RTL end.
    if range == 0 then return self.is_rtl and x1 or x0 end
    local frac    = (v - self.value_min) / range
    -- Right-to-left book: page 1 sits at the right end, so the axis is mirrored.
    if self.is_rtl then frac = 1 - frac end
    return x0 + frac * (x1 - x0)
end

---@param local_x number
---@return number
function ZenSlider:_xToValue(local_x)
    local x0, x1 = self:_trackBounds()
    if self.is_rtl then local_x = x0 + x1 - local_x end
    local frac    = (local_x - x0) / math.max(1, x1 - x0)
    frac          = math.max(0, math.min(1, frac))
    return math.max(self.value_min,
           math.min(self.value_max,
           Math.round(self.value_min + frac * (self.value_max - self.value_min))))
end

---@return number
function ZenSlider:getValue()
    return self._value
end

---@param v number
function ZenSlider:setValue(v)
    self._value = math.max(self.value_min,
                  math.min(self.value_max, Math.round(v)))
end

--- Show a value set elsewhere, keeping dirtyDimen() to the knob's move.
---@param v number
function ZenSlider:follow(v)
    self._prev_knob_abs_x = self:_knobAbsX()
    self:setValue(v)
end

--- Update value from an absolute screen X; force_redraw repaints the whole slider.
---@param abs_x number
---@param force_redraw? boolean
function ZenSlider:applyPosition(abs_x, force_redraw)
    self._prev_knob_abs_x = not force_redraw and self:_knobAbsX() or nil
    local local_x = abs_x - (self.dimen and self.dimen.x or 0)
    local new_val = self:_xToValue(local_x)
    if new_val ~= self._value or force_redraw then
        self._value = new_val
        if self.on_change then self.on_change(new_val) end
    end
end

--- Returns a narrow Geom rect covering only the pixels that changed between
--- the previous and current knob positions.  Use as the dirty region during
--- drag to avoid refreshing the entire slider area.
---@return table
function ZenSlider:dirtyDimen()
    if not self.dimen or not self._prev_knob_abs_x then return self.dimen end
    local cur_x  = self:_knobAbsX()
    local prev_x = self._prev_knob_abs_x
    local pad    = self.knob_radius + 1
    local x0 = math.max(self.dimen.x, math.min(cur_x, prev_x) - pad)
    local x1 = math.min(self.dimen.x + self.dimen.w, math.max(cur_x, prev_x) + pad)
    return Geom:new{
        x = x0,
        y = self.dimen.y,
        w = x1 - x0,
        h = self.dimen.h,
    }
end

--- Refresh live drag repaints. DU can't render accent shades. Never dither: on Kaleido it
--- promotes to GLRC16 with a FULL update, flashing the whole region black.
--- Pass `widget` to have it repainted too (cheap for small standalone widgets).
---@param region table
---@param colored? boolean
---@param widget? table
function ZenSlider.refreshDrag(region, colored, widget)
    UIManager:setDirty(widget, colored and "ui" or "fast", region)
end

--- Returns true if pos (Geom point) is inside the slider widget area.
---@param pos table
---@return boolean
function ZenSlider:hitTest(pos)
    return self.dimen ~= nil and pos:intersectWith(self.dimen)
end

---@return table
function ZenSlider:getSize()
    return self.dimen
end

-- Also keeps dimen.x/y in sync for hit-testing.
---@param bb ZenBlitbuffer
---@param x number
---@param y number
function ZenSlider:paintTo(bb, x, y)
    if self._night_mode ~= Screen.night_mode then
        local color = Accent.color()
        if self._accent_fill then self.fill_color = color end
        if self._accent_track then self.track_color = color end
        if self._accent_knob then self.knob_color = color end
        self._night_mode = Screen.night_mode
    end
    self.dimen.x = x
    self.dimen.y = y

    local w  = self.width or 0
    local h  = self.height
    local th = self.track_height
    local r  = self.knob_radius

    -- Clear own area first so stale pixels (e.g. from a moved knob) never
    -- accumulate and corrupt the e-ink differential-update baseline.
    bb:paintRect(x, y, w, h, self.knob_bg_color)

    local track_cy = math.floor(y + h / 2)
    local track_y  = track_cy - math.floor(th / 2)

    -- Full track (very thin pill)
    paintPill(bb, x, track_y, w, th, self.track_color)

    -- Filled left portion (thicker pill, centred on same axis)
    local fh     = self.fill_height
    local fill_y = track_cy - math.floor(fh / 2)
    local knob_x = math.floor(x + self:_valueToX(self._value))
    -- Scale fill 0..w proportionally so it's empty at min and full at max,
    -- regardless of knob radius. Knob circle covers the overhang at mid-values.
    local range  = self.value_max - self.value_min
    local frac   = range > 0 and (self._value - self.value_min) / range or 0
    local fill_w = Math.round(frac * w)
    if fill_w > 0 then
        -- RTL: the read part grows from the right edge towards the left.
        paintPill(bb, self.is_rtl and (x + w - fill_w) or x, fill_y, fill_w, fh, self.fill_color)
    end

    if self.default_value ~= nil then
        local default = math.max(self.value_min, math.min(self.value_max, self.default_value))
        local tick_w, tick_h = Screen:scaleBySize(2), Screen:scaleBySize(14)
        bb:paintRect(math.floor(x + self:_valueToX(default)) - math.floor(tick_w / 2),
            track_cy - math.floor(tick_h / 2), tick_w, tick_h, Blitbuffer.COLOR_BLACK)
    end

    -- Knob: white outer circle, then black inner circle (hidden while dragging)
    if not self.hide_knob then
        paintCircle(bb, knob_x, track_cy, r,                         self.knob_bg_color)
        paintCircle(bb, knob_x, track_cy, r - Screen:scaleBySize(2), self.knob_color)
    end
end

--- Absolute screen X of the knob centre (valid after first paintTo call).
---@return number
function ZenSlider:_knobAbsX()
    return math.floor((self.dimen and self.dimen.x or 0) + self:_valueToX(self._value))
end

--- True when abs_x is within a 4× knob-radius touch zone around the knob.
---@param abs_x number
---@return boolean
function ZenSlider:_isNearKnob(abs_x)
    return math.abs(abs_x - self:_knobAbsX()) <= self.knob_radius * 4
end

--- Tap on the track (away from the knob): jump knob to that position.
-- Taps near the knob are intentionally ignored — they are likely the
-- beginning of a drag and should not trigger a navigation jump.
---@param ges table
---@return boolean
function ZenSlider:handleTap(ges)
    if not self.dimen or not ges.pos:intersectWith(self.dimen) then return false end
    if not self.grab_anywhere and self:_isNearKnob(ges.pos.x) then return false end
    self:applyPosition(ges.pos.x)
    return true
end

--- Pan: starts a drag near the knob for any direction with a horizontal part (a fast grab's first pan is
-- rarely pure east/west). Once dragging, every pan is tracked.
---@param ges table
---@return boolean
function ZenSlider:handlePan(ges)
    if self._dragging then
        self:applyPosition(ges.pos.x)
        return true
    end
    -- Initial contact: must be on the slider and near the knob, and the
    -- motion must not be purely vertical.
    if not (self.dimen and ges.pos:intersectWith(self.dimen)) then return false end
    local dir = ges.direction
    if dir == "north" or dir == "south" then return false end
    if not (self.grab_anywhere or self:_isNearKnob(ges.pos.x)) then return false end
    if self.on_drag_start then self.on_drag_start() end
    self._dragging = true
    self.hide_knob = true
    self:applyPosition(ges.pos.x, true)
    return true
end

--- Pan release: commit final value and repaint the knob.
---@param ges table
---@param show_parent? table
---@param dirty_dimen? table
---@return boolean
function ZenSlider:handlePanRelease(ges, show_parent, dirty_dimen)
    if not self._dragging then return false end
    self._dragging = false
    self.hide_knob = false
    self:applyPosition(ges.pos.x)
    if self.on_drag_end then self.on_drag_end() end
    UIManager:setDirty(show_parent, "ui", dirty_dimen)
    return true
end

--- Returns true for any direction with a dominant horizontal component.
local function isHorizontalish(dir)
    return dir == "east" or dir == "west"
        or dir == "northeast" or dir == "northwest"
        or dir == "southeast" or dir == "southwest"
end

--- Returns +1 / -1 sign for the horizontal component of a direction.
local function hSign(dir)
    if dir == "east" or dir == "northeast" or dir == "southeast" then
        return 1
    end
    return -1
end

--- Swipe (fast drag): any direction with a horizontal component, starting near the knob.
-- ges.pos is the swipe START, so end position is reconstructed from direction + distance.
---@param ges table
---@param show_parent? table
---@param dirty_dimen? table
---@return boolean
function ZenSlider:handleSwipe(ges, show_parent, dirty_dimen)
    if not isHorizontalish(ges.direction) then return false end
    if not self._dragging then
        if not (self.dimen and ges.pos:intersectWith(self.dimen)) then return false end
        if not (self.grab_anywhere or self:_isNearKnob(ges.pos.x)) then return false end
    end
    local was_dragging = self._dragging
    if not was_dragging and self.on_drag_start then self.on_drag_start() end
    self._dragging = false
    self.hide_knob = false
    if not was_dragging then
        local dist  = ges.distance or 0
        local end_x = ges.pos.x + hSign(ges.direction) * dist
        self:applyPosition(end_x)
    else
        -- Pan events already positioned the knob; repaint to restore it.
        UIManager:setDirty(show_parent, "ui", dirty_dimen)
    end
    if self.on_drag_end then self.on_drag_end() end
    return true
end

--- Multiswipe (fast back-and-forth): only clean up an in-progress drag.
---@param ges table
---@param show_parent? table
---@param dirty_dimen? table
---@return boolean
function ZenSlider:handleMultiSwipe(ges, show_parent, dirty_dimen)
    if not self._dragging then return false end
    self._dragging = false
    self.hide_knob = false
    if self.on_drag_end then self.on_drag_end() end
    UIManager:setDirty(show_parent, "ui", dirty_dimen)
    return true
end

--- Gives a TouchMenu class slider-aware pan, pan_release, swipe and multiswipe handlers; once at init.
-- opts: in_panel_mode(tm), get_sliders(tm), is_locked(tm), swipe_fallback(tm, ges), multiswipe_fallback(tm, ges).
---@param TouchMenu table
---@param opts table
function ZenSlider.installTouchMenuHooks(TouchMenu, opts)
    local in_panel  = opts.in_panel_mode
    local get_sl    = opts.get_sliders
    local is_locked = opts.is_locked
    local swipe_fb  = opts.swipe_fallback
    local mswipe_fb = opts.multiswipe_fallback
    local orig_onPan = TouchMenu.onPan

    function TouchMenu:onPanCloseAllMenus(arg, ges_ev)
        if not in_panel(self) then
            if orig_onPan then return orig_onPan(self, arg, ges_ev) end
            return
        end
        if is_locked(self) then
            -- A pan arrived while the input lock is active (e.g. the same
            -- gesture that opened the menu). Mark it so the release is also
            -- consumed once the lock expires.
            self._zen_panel_opening_pan = true
            return true
        end
        self._zen_panel_opening_pan = false  -- clear stale flag once unlocked
        for _i, sl in ipairs(get_sl(self)) do
            if sl:handlePan(ges_ev) then return true end
        end
        if orig_onPan then return orig_onPan(self, arg, ges_ev) end
    end

    function TouchMenu:onPanReleaseCloseAllMenus(arg, ges_ev)
        if not in_panel(self) then return end
        -- Consume the release of the opening gesture whether the lock is still
        -- active or just expired (tracked via _zen_panel_opening_pan).
        if is_locked(self) or self._zen_panel_opening_pan then
            self._zen_panel_opening_pan = false
            return
        end
        for _i, sl in ipairs(get_sl(self)) do
            if sl:handlePanRelease(ges_ev, self.show_parent, self.dimen) then return true end
        end
    end

    local orig_onSwipe = TouchMenu.onSwipe
    function TouchMenu:onSwipe(arg, ges_ev)
        if in_panel(self) then
            if not is_locked(self) then
                if ges_ev.direction == "north" and orig_onSwipe then
                    return orig_onSwipe(self, arg, ges_ev)
                end
                for _i, sl in ipairs(get_sl(self)) do
                    if sl:handleSwipe(ges_ev, self.show_parent, self.dimen) then return true end
                end
                -- swipe_fb calls handlePanelGesture which can invoke handleTap;
                -- only call it when not locked so the opening swipe can never
                -- accidentally adjust a slider (dimen is {0,0} before paintTo).
                if swipe_fb then swipe_fb(self, ges_ev) end
            end
            return true
        end
        if orig_onSwipe then return orig_onSwipe(self, arg, ges_ev) end
    end

    local orig_onMultiSwipe = TouchMenu.onMultiSwipe
    function TouchMenu:onMultiSwipe(arg, ges_ev)
        if in_panel(self) then
            for _i, sl in ipairs(get_sl(self)) do
                if sl:handleMultiSwipe(ges_ev, self.show_parent, self.dimen) then return true end
            end
            if mswipe_fb then mswipe_fb(self, ges_ev) end
            return true
        end
        if orig_onMultiSwipe then return orig_onMultiSwipe(self, arg, ges_ev) end
    end
end

-- Required by WidgetContainer.propagateEvent — called on every child during
-- event dispatch.  We handle no events here; all interaction goes through the
-- parent TouchMenu gesture hooks.
---@param _event table
---@return boolean
function ZenSlider:handleEvent(_event)
    return false
end

return ZenSlider
