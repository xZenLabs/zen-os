-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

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
    bb:paintBorder(x, y, w, h, 1, Blitbuffer.COLOR_BLACK)
    local cell_w = (w - 2 * gap) / self.columns
    local cell_h = (h - 2 * gap) / self.rows
    local cover_h = math.min(cell_h - gap, (cell_w - gap) / self.ratio)
    local cover_w = cover_h * self.ratio
    for row = 1, self.rows do
        for col = 1, self.columns do
            local cx = math.floor(x + gap + (col - 1) * cell_w + (cell_w - cover_w) / 2)
            local cy = math.floor(y + gap + (row - 1) * cell_h + (cell_h - cover_h) / 2)
            bb:paintRect(cx, cy, math.floor(cover_w), math.floor(cover_h), Blitbuffer.COLOR_LIGHT_GRAY)
            bb:paintBorder(cx, cy, math.floor(cover_w), math.floor(cover_h), 1, Blitbuffer.COLOR_DARK_GRAY)
        end
    end
end

local M = {}

function M.new(options)
    return SliderPreviewDialog.new{
        title = options.title,
        preview = function(width)
            local w, h = SliderPreviewDialog.pageSize(width, options.portrait)
            return Preview:new{
                dimen = Geom:new{ w = w, h = h },
                ratio = require("common/books/cover_utils").getRatio(),
                columns = options.columns, rows = options.rows,
            }
        end,
        sliders = {
            { id = "columns", value = options.columns, min = 2, max = 8, ticks = true,
                label = function(value) return _("Columns") .. ": " .. value end },
            { id = "rows", value = options.rows, min = 2, max = 8, ticks = true,
                label = function(value) return _("Rows") .. ": " .. value end },
        },
        callback = function(values) options.callback(values.columns, values.rows) end,
    }
end

return M
