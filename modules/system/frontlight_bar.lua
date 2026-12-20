-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Top slider shown in place of KOReader's text toast after a brightness/warmth dispatch action.
-- frontlight_bar/edge_slide makes the edge swipes bound to those actions follow the finger.

local Blitbuffer      = require("ffi/blitbuffer")
local Accent          = require("common/ui/accent")
local CenterContainer = require("ui/widget/container/centercontainer")
local Device          = require("device")
local Features        = require("common/core/features")
local Font            = require("ui/font")
local FrameContainer  = require("ui/widget/container/framecontainer")
local Geom            = require("ui/geometry")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan  = require("ui/widget/horizontalspan")
local IconWidget      = require("ui/widget/iconwidget")
local Size            = require("ui/size")
local TextWidget      = require("ui/widget/textwidget")
local UIManager       = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local ZenSlider       = require("common/ui/zen_slider")
local logger          = require("common/core/zen_logger").new("frontlight_bar")
local utils           = require("common/core/utils")
local icon_utils = require("common/ui/icons/icon_utils")
local Screen          = Device.screen

local TIMEOUT = 3
local FOLLOW_INTERVAL = 0.1 -- e-ink lags behind a finger: the light changes on every step, the bar less often
local ICONS_DIR = icon_utils.pluginDir()

-- `set` is the silent drag write; `commit` (default: set) is the final one.
local MODES = {
    brightness = {
        range = function(powerd) return 0, powerd.fl_max end,
        get = function(powerd) return powerd:frontlightIntensity() end,
        set = function(powerd, value) powerd:setIntensity(value) end,
        commit = utils.setFrontlightIntensity,
    },
    warmth = {
        range = function(powerd) return powerd.fl_warmth_min, powerd.fl_warmth_max end,
        get = function(powerd) return powerd:toNativeWarmth(powerd:frontlightWarmth()) end,
        set = function(powerd, value) powerd:setWarmth(powerd:fromNativeWarmth(value)) end,
    },
}
local SLIDER_GESTURES = {
    tap = "handleTap",
    pan = "handlePan",
    pan_release = "handlePanRelease",
    swipe = "handleSwipe",
    multiswipe = "handleMultiSwipe",
}

local shown -- the one visible bar

-- Contact down, drags and lifts carry no action: the bar outlives them.
local function passive(ges) return ges == "touch" or ges:find("pan$") or ges:find("release$") end

-- Toast: input and the repeated dispatch event still reach the UI below.
local Bar = WidgetContainer:extend{ toast = true }

function Bar:init()
    local powerd = Device:getPowerDevice()
    local mode = MODES[self.mode]
    local value_min, value_max = mode.range(powerd)
    local screen_w = Screen:getWidth()
    local margin, pad, border = Screen:scaleBySize(16), Size.padding.large, Size.border.window
    local icon_size = Screen:scaleBySize(24)
    local face = Font:getFace("cfont", 20)
    local sample = TextWidget:new{ text = tostring(value_max), face = face }
    local number_w = sample:getSize().w
    sample:free()

    local slider = ZenSlider:new{
        -- Bar spans half the short screen edge.
        width = math.floor(math.min(screen_w, Screen:getHeight()) / 2) - 2 * (border + pad) - icon_size - number_w - 2 * pad,
        value = mode.get(powerd),
        value_min = value_min,
        value_max = value_max,
        grab_anywhere = true,
    }
    local function write(value, final)
        if final then
            (mode.commit or mode.set)(powerd, value)
        else
            utils.withoutFrontlightBroadcast(powerd, function() mode.set(powerd, value) end)
        end
        self.unsent = not final or nil
    end
    slider.on_change = function(value)
        write(value, not slider._dragging)
        self:refresh(slider._dragging)
    end
    slider.on_drag_start = function() UIManager:unschedule(self.close) end
    -- Drag writes were silent: commit and broadcast once.
    self.commit = function()
        if not self.unsent then return end
        write(slider:getValue(), true)
        powerd:stateChanged()
    end
    slider.on_drag_end = self.commit

    self.slider = slider
    self.number = TextWidget:new{ text = tostring(slider:getValue()), face = face }
    self.close = function() UIManager:close(self) end
    self.redraw = function()
        self.redraw_due = nil
        slider:follow(mode.get(powerd))
        self:refresh(true)
    end
    self.frame = FrameContainer:new{
        background = Blitbuffer.COLOR_WHITE,
        radius = Size.radius.window,
        bordersize = border,
        padding = pad,
        HorizontalGroup:new{
            align = "center",
            IconWidget:new{
                file = icon_utils.resolveIcon(ICONS_DIR, self.mode),
                width = icon_size,
                height = icon_size,
                alpha = true,
            },
            HorizontalSpan:new{ width = pad },
            slider,
            HorizontalSpan:new{ width = pad },
            CenterContainer:new{ dimen = Geom:new{ w = number_w, h = slider:getSize().h }, self.number },
        },
    }
    self[1] = CenterContainer:new{
        dimen = Geom:new{ w = screen_w, h = self.frame:getSize().h + 2 * margin },
        self.frame,
    }
end

function Bar:restartTimer()
    UIManager:unschedule(self.close)
    UIManager:scheduleIn(TIMEOUT, self.close)
end

function Bar:refresh(dragging)
    self.number:setText(tostring(self.slider:getValue()))
    local frame = self.frame.dimen
    if dragging and frame then -- only the moved knob and the number
        local knob = self.slider:dirtyDimen()
        ZenSlider.refreshDrag(Geom:new{ x = knob.x, y = knob.y, w = frame.x + frame.w - knob.x, h = knob.h },
            Accent.isEnabled(), self)
    else
        UIManager:setDirty(self, "ui", frame)
    end
end

--- Catch up with a light changed by an edge slide.
function Bar:follow()
    if self.redraw_due then return end
    self.redraw_due = true
    UIManager:scheduleIn(FOLLOW_INTERVAL, self.redraw)
end

--- True when the gesture belongs to the bar.
function Bar:touch(ges)
    local slider, frame = self.slider, self.frame.dimen
    if not (slider._dragging or (frame and ges.pos and ges.pos:intersectWith(frame))) then return false end
    local handler = SLIDER_GESTURES[ges.ges]
    if handler then slider[handler](slider, ges, self, frame) end
    if not slider._dragging then self:restartTimer() end
    return true
end

--- Close after the current input unless it turns out to be another light action.
function Bar:closeSoon()
    if self.closing then return end
    self.closing = true
    UIManager:nextTick(function()
        if self.closing then self.close() end
    end)
end

function Bar:handleEvent(event)
    local handler = event.handler
    if handler == "onGesture" then
        local ges = event.args[1]
        if self:touch(ges) then
            event.handler = "onZenFrontlightBarTouch" -- toasts can't stop propagation: defuse it instead
        elseif not passive(ges.ges) then
            self:closeSoon()
        end
    elseif handler == "onKeyPress" or handler == "onKeyRepeat" then
        self:closeSoon()
    elseif handler == "onSuspend" then
        self.close()
    else
        return WidgetContainer.handleEvent(self, event)
    end
end

function Bar:onShow()
    UIManager:setDirty(self, function() return "ui", self.frame.dimen end)
    return true
end

function Bar:onCloseWidget()
    UIManager:unschedule(self.close)
    UIManager:unschedule(self.redraw)
    if shown == self then shown = nil end
    self.closing = nil
    self.commit()
    UIManager:setDirty(nil, function() return "ui", self.frame.dimen end)
end

local function show(mode)
    local bar = shown
    if bar and bar.mode == mode then
        bar.closing, bar.redraw_due = nil, nil
        UIManager:unschedule(bar.redraw)
        bar.slider:setValue(MODES[mode].get(Device:getPowerDevice()))
        bar:refresh()
    else
        if bar then bar.close() end
        bar = Bar:new{ mode = mode }
        shown = bar
        UIManager:show(bar)
    end
    if not bar.slider._dragging then bar:restartTimer() end -- drag end restarts it
end

local M = {}

---@param plugin ZenPlugin
function M.apply(plugin)
    local DeviceListener = require("device/devicelistener")
    if DeviceListener._zen_frontlight_bar then return end
    DeviceListener._zen_frontlight_bar = true
    local function hidden()
        local ReaderUI = package.loaded["apps/reader/readerui"]
        return ReaderUI and ReaderUI.instance and not Features.not_disabled(plugin, "reader_light_slider")
    end
    local function replace(name, mode, capability)
        local orig = DeviceListener[name]
        if not orig then return end
        DeviceListener[name] = function(listener)
            if not Device[capability](Device) or hidden() then return true end
            local ok, err = pcall(show, mode)
            if ok then return true end
            logger.warn("falling back to notification:", err)
            return orig(listener)
        end
    end
    replace("onShowIntensity", "brightness", "hasFrontlight")
    replace("onShowWarmth", "warmth", "hasNaturalLight")

    require("modules/system/frontlight_bar/edge_slide").install(MODES, {
        start = function(mode)
            if hidden() then return end
            local ok, err = pcall(show, mode)
            if ok then UIManager:unschedule(shown.close) else logger.warn("no bar for this slide:", err) end
        end,
        follow = function() if shown then shown:follow() end end,
        finish = function(mode) if shown then show(mode) end end,
    })
end

return M
