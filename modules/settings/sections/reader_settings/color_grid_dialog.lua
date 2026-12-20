-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Color picker columns and colors per column, over a preview of the first page of swatches.
local _ = require("gettext")
local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Geom = require("ui/geometry")
local SliderPreviewDialog = require("modules/settings/slider_preview_dialog")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local Screen = Device.screen

local Preview = WidgetContainer:extend{}

function Preview:paintTo(bb, x, y)
    local w, h = self.dimen.w, self.dimen.h
    local gap = math.max(2, Screen:scaleBySize(4))
    bb:paintRect(x, y, w, h, Blitbuffer.COLOR_WHITE)
    local cell_w = math.floor((w - gap) / self.columns)
    local cell_h = math.min(math.floor((h - gap) / self.rows), math.floor(cell_w / 2))
    local left = x + math.floor((w - cell_w * self.columns) / 2)
    local top = y + math.floor((h - cell_h * self.rows) / 2)
    for col = 1, self.columns do
        for row = 1, self.rows do
            local color = self.colors[(col - 1) * self.rows + row]
            local cx, cy = left + (col - 1) * cell_w + gap, top + (row - 1) * cell_h + gap
            local cw, ch = cell_w - gap, cell_h - gap
            if color then
                local paint = Blitbuffer.isColor8(color) and bb.paintRect or bb.paintRectRGB32
                paint(bb, cx, cy, cw, ch, color)
            end
            bb:paintBorder(cx, cy, cw, ch, 1, color and Blitbuffer.COLOR_BLACK or Blitbuffer.COLOR_LIGHT_GRAY)
        end
    end
end

local M = {}

---@param hexes string[] colors in picker order
---@param columns number
---@param rows number
---@param callback fun(columns: number, rows: number)
function M.show(hexes, columns, rows, callback)
    local colors = {}
    for i, hex in ipairs(hexes) do
        local color = Blitbuffer.colorFromString(hex) or Blitbuffer.COLOR_GRAY
        colors[i] = Screen.night_mode and color:invert() or color -- shown true under the inverted screen
    end
    require("ui/uimanager"):show(SliderPreviewDialog.new{
        title = _("Color picker layout"),
        preview = function(width)
            return Preview:new{ dimen = Geom:new{ w = width, h = math.floor(Screen:getHeight() * 0.25) },
                colors = colors, columns = columns, rows = rows }
        end,
        sliders = {
            { id = "columns", value = columns, min = 1, max = 4, ticks = true,
                label = function(value) return _("Columns") .. ": " .. value end },
            { id = "rows", value = rows, min = 1, max = 12, ticks = true,
                label = function(value) return _("Colors per column") .. ": " .. value end },
        },
        callback = function(values) callback(values.columns, values.rows) end,
    })
end

return M
