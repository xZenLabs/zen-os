-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Sliders under a live preview, with Cancel/Accept. The preview gets each slider's value as a field of its id.
local _ = require("gettext")
local Blitbuffer = require("ffi/blitbuffer")
local ButtonDialog = require("ui/widget/buttondialog")
local CenterContainer = require("ui/widget/container/centercontainer")
local Device = require("device")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local TextWidget = require("ui/widget/textwidget")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")
local ZenSlider = require("common/ui/zen_slider")
local Screen = Device.screen

local M = {}

-- Preview size for a page of the given orientation (nil: the current one) that fits width.
---@param width number
---@param portrait? boolean
---@return number w, number h
function M.pageSize(width, portrait)
    local w, h = Screen:getWidth(), Screen:getHeight()
    local ratio = w / h
    if portrait ~= nil then
        local short, long = math.min(w, h), math.max(w, h)
        ratio = portrait and short / long or long / short
    end
    local preview_h = math.min(math.floor(h * 0.2), math.floor(width / ratio))
    return math.floor(preview_h * ratio), preview_h
end

---@class ZenSliderPreviewSpec
---@field id string
---@field value number
---@field min number
---@field max number
---@field ticks? boolean|number[] true: one per value
---@field label fun(value: number): string

---@class ZenSliderPreviewOptions
---@field title string
---@field preview fun(width: number): table widget with a dimen
---@field sliders ZenSliderPreviewSpec[]
---@field callback fun(values: table<string, number>)

---@param o ZenSliderPreviewOptions
---@return table dialog
function M.new(o)
    local dialog, preview
    local sliders, labels = {}, {}
    local function update(spec, value)
        local slider = sliders[spec.id]
        slider:setValue(value)
        preview[spec.id] = slider:getValue()
        labels[spec.id]:setText(spec.label(preview[spec.id]))
        UIManager:setDirty(dialog, "ui")
    end
    dialog = ButtonDialog:new{
        title = o.title,
        buttons = {
            {
                { text = _("Cancel"), id = "cancel", callback = function() dialog:onClose() end },
                { text = _("Accept"), id = "accept", callback = function()
                    local values = {}
                    for id, slider in pairs(sliders) do values[id] = slider:getValue() end
                    o.callback(values)
                    dialog:onClose()
                end },
            },
        },
    }
    local width = dialog:getAddedWidgetAvailableWidth()
    preview = o.preview(width)
    local content = VerticalGroup:new{ align = "center", not_focusable = true, parent = dialog }
    table.insert(content, CenterContainer:new{ dimen = Geom:new{ w = width, h = preview.dimen.h }, preview })
    for _i, spec in ipairs(o.sliders) do
        labels[spec.id] = TextWidget:new{ text = "", face = Font:getFace("cfont", 20) }
        local slider = ZenSlider:new{
            width = width, value = spec.value, value_min = spec.min, value_max = spec.max,
            on_change = function(value) update(spec, value) end,
        }
        sliders[spec.id] = slider
        if spec.ticks then
            local ticks = type(spec.ticks) == "table" and spec.ticks --[[@as number[] ]] or {}
            if spec.ticks == true then
                for value = spec.min, spec.max do ticks[#ticks + 1] = value end
            end
            local paint = slider.paintTo
            function slider:paintTo(bb, x, y)
                paint(self, bb, x, y)
                for _k, value in ipairs(ticks) do
                    bb:paintRect(math.floor(x + self:_valueToX(value)), y + self.height - 3,
                        1, 3, Blitbuffer.COLOR_DARK_GRAY)
                end
            end
        end
        update(spec, spec.value)
        table.insert(content, VerticalSpan:new{ width = Screen:scaleBySize(8) })
        table.insert(content, labels[spec.id])
        table.insert(content, slider)
    end
    dialog:addWidget(content)
    dialog.movable.ges_events = {} -- Slider drags must reach the dialog.
    dialog._sliders = sliders
    dialog._preview = preview
    local full = Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight() }
    for _i, event in ipairs({ "pan", "pan_release", "swipe" }) do
        local name = "SliderPreview_" .. event
        dialog.ges_events[name] = { GestureRange:new{ ges = event, range = full } }
        dialog["on" .. name] = function(self, _arg, ges)
            for _k, slider in pairs(sliders) do
                if event == "pan" then
                    if slider:handlePan(ges) then return true end
                elseif event == "pan_release" then
                    if slider:handlePanRelease(ges, self, self.dimen) then return true end
                elseif slider:handleSwipe(ges, self, self.dimen) then
                    return true
                end
            end
            return true
        end
    end
    local original_tap = dialog.onTapClose
    function dialog:onTapClose(arg, ges)
        for _k, slider in pairs(sliders) do
            if slider:handleTap(ges) then return true end
        end
        return original_tap(self, arg, ges)
    end
    return dialog
end

return M
