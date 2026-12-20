-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

local Button = require("ui/widget/button")
local Scale = require("common/ui/scale")
local Screen = require("device").screen

---@class ZenSliderStepButton
local SliderStepButton = { width = Screen:scaleBySize(56) }

---@param opts table
---@return table
function SliderStepButton:new(opts)
    opts.width = opts.width or self.width
    opts.text_font_size = opts.text_font_size or Scale.font(14)
    opts.text_font_face = require("common/ui/fonts/library_font").getFontName()
    opts.text_font_bold, opts.bordersize, opts.allow_flash = false, 0, false
    return Button:new(opts)
end

return SliderStepButton
