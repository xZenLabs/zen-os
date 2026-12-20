-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Keypad position sliders over a screen preview, placed as pin.lua lays out the lock screen.
local _ = require("gettext")
local T = require("ffi/util").template
local Blitbuffer = require("ffi/blitbuffer")
local Geom = require("ui/geometry")
local SliderPreviewDialog = require("modules/settings/slider_preview_dialog")
local WidgetContainer = require("ui/widget/container/widgetcontainer")

local ROWS = 5.5 -- lock screen keypad height in key steps

local Preview = WidgetContainer:extend{}

function Preview:paintTo(bb, x, y)
    local w, h = self.dimen.w, self.dimen.h
    bb:paintRect(x, y, w, h, Blitbuffer.COLOR_LIGHT_GRAY)
    bb:paintBorder(x, y, w, h, 1, Blitbuffer.COLOR_BLACK)
    local step = math.floor(math.min(w / 3.4, h / (ROWS + 0.6)) * (0.4 + 0.6 * self.size / 100))
    local margin = math.floor(step / 6)
    local left = x + margin + math.floor(math.max(0, w - 3 * step - 2 * margin) * self.pos_x / 100)
    local top = y + margin + math.floor(math.max(0, h - ROWS * step - 2 * margin) * (1 - self.pos_y / 100))
    local inset = math.max(1, math.floor(step / 10))
    local pw, ph = 3 * step + 2 * inset, math.floor(ROWS * step) + 2 * inset
    bb:paintRect(left - inset, top - inset, pw, ph, Blitbuffer.COLOR_WHITE)
    bb:paintBorder(left - inset, top - inset, pw, ph, 1, Blitbuffer.COLOR_DARK_GRAY)
    local gap = math.max(1, math.floor(step / 8))
    bb:paintRect(left + step, top + math.floor(step / 4), step, math.max(1, gap), Blitbuffer.COLOR_DARK_GRAY)
    for slot = 0, 11 do
        bb:paintBorder(left + slot % 3 * step + gap, top + (math.floor(slot / 3) + 1) * step + gap,
            step - 2 * gap, step - 2 * gap, 1, Blitbuffer.COLOR_BLACK)
    end
end

local M = {}

-- Name of a position on one axis: the stop's name, else a percentage.
local function name(value, stops)
    return stops[value] or value .. " %"
end
function M.horizontal(value) return name(value, { [0] = _("Left"), [50] = _("Center"), [100] = _("Right") }) end
function M.vertical(value) return name(value, { [0] = _("Bottom"), [50] = _("Center"), [100] = _("Top") }) end

---@param cfg table config.pin
---@param callback fun(pos_x: number, pos_y: number)
function M.show(cfg, callback)
    require("ui/uimanager"):show(SliderPreviewDialog.new{
        title = _("Keypad position"),
        preview = function(width)
            local w, h = SliderPreviewDialog.pageSize(width)
            return Preview:new{ dimen = Geom:new{ w = w, h = h }, size = tonumber(cfg.size) or 40 }
        end,
        sliders = {
            { id = "pos_x", value = tonumber(cfg.pos_x) or 50, min = 0, max = 100, ticks = { 0, 50, 100 },
                label = function(value) return T(_("Horizontal: %1"), M.horizontal(value)) end },
            { id = "pos_y", value = tonumber(cfg.pos_y) or 50, min = 0, max = 100, ticks = { 0, 50, 100 },
                label = function(value) return T(_("Vertical: %1"), M.vertical(value)) end },
        },
        callback = function(values) callback(values.pos_x, values.pos_y) end,
    })
end

return M
