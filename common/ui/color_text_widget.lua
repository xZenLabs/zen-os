-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

local Blitbuffer = require("ffi/blitbuffer")
local RenderText = require("ui/rendertext")
local TextWidget = require("ui/widget/textwidget")
local Screen = require("device").screen

---@class ZenColorTextWidget: ZenWidget
local ColorTextWidget = TextWidget:extend{}

---@param bb ZenBlitbuffer
---@param x number
---@param y number
function ColorTextWidget:paintTo(bb, x, y)
    self:updateSize()
    if self._is_empty then return end

    local color = self.fgcolor
    -- Cancel night-mode inversion for configured RGB colors.
    if color and not Blitbuffer.isColor8(color) and Screen.night_mode and self.invert_night_mode ~= false then
        color = color:invert()
    end
    if not color or Blitbuffer.isColor8(color) or not Screen:isColorScreen() or not self.use_xtext then
        local fgcolor = self.fgcolor
        self.fgcolor = color
        TextWidget.paintTo(self, bb, x, y)
        self.fgcolor = fgcolor
        return
    end

    if not self._xshaping then
        self._xshaping = self._xtext:shapeLine(self._shape_start, self._shape_end,
            self._shape_idx_to_substitute_with_ellipsis)
    end

    local text_width = bb:getWidth() - x
    if self.max_width and self.max_width < text_width then
        text_width = self.max_width
    end
    local pen_x = 0
    local baseline = self.forced_baseline or self._baseline_h
    for _i, xglyph in ipairs(self._xshaping) do
        if pen_x >= text_width then break end
        local face = self.face.getFallbackFont(xglyph.font_num)
        local glyph = RenderText:getGlyphByIndex(face, xglyph.glyph, self.bold)
        bb:colorblitFromRGB32(glyph.bb,
            x + pen_x + glyph.l + xglyph.x_offset,
            y + baseline - glyph.t - xglyph.y_offset,
            0, 0, glyph.bb:getWidth(), glyph.bb:getHeight(), color)
        pen_x = pen_x + xglyph.x_advance
    end
end

return ColorTextWidget
