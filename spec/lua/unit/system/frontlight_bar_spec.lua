-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

describe("frontlight bar", function()
    local real_utils = require("common/core/utils")
    local Event = require("ui/event")
    local Geom = require("ui/geometry")
    local names = {
        "ffi/blitbuffer", "device", "device/devicelistener", "ui/font", "ui/size", "ui/uimanager",
        "ui/widget/container/centercontainer", "ui/widget/container/framecontainer",
        "ui/widget/container/widgetcontainer", "ui/widget/horizontalgroup", "ui/widget/horizontalspan",
        "ui/widget/iconwidget", "ui/widget/textwidget", "common/ui/accent", "common/ui/zen_slider",
        "common/core/utils", "common/ui/icons/icon_utils", "common/ui/badges", "modules/system/frontlight_bar",
        "modules/system/frontlight_bar/edge_slide", "apps/reader/readerui",
    }
    local originals, powerd, DeviceListener, shown, closed, timers, ticks, stock, has_warmth, broken_icon, features

    local function widget_class(methods)
        methods = methods or {}
        methods.handleEvent = function() return false end
        return { new = function(_, opts) return setmetatable(opts or {}, { __index = methods }) end }
    end

    local function gesture(kind, x, y, direction)
        return Event:new("Gesture", { ges = kind, pos = Geom:new{ x = x, y = y, w = 0, h = 0 }, direction = direction })
    end

    local function run_ticks()
        local pending = ticks
        ticks = {}
        for _i, fn in ipairs(pending) do fn() end
    end

    -- Slider track spans x = 76.5..245.5 once placed.
    local function show_bar()
        DeviceListener:onShowIntensity()
        local bar = shown[#shown]
        bar.slider.dimen.x, bar.slider.dimen.y = 60, 26
        return bar
    end

    before_each(function()
        originals = {}
        for _i, name in ipairs(names) do
            originals[name] = package.loaded[name]
            ZenSpec.unload(name)
        end
        shown, closed, timers, ticks, stock, has_warmth, broken_icon = {}, {}, {}, {}, {}, true, false
        powerd = {
            fl_max = 24, fl_warmth_min = 0, fl_warmth_max = 10,
            intensity = 10, warmth = 40, is_on = true, broadcasts = 0, resume_updates = 0,
            frontlightIntensity = function(self) return self.is_on and self.intensity or 0 end,
            setIntensity = function(self, value)
                if value == self:frontlightIntensity() then return end
                self.intensity = value
                self:stateChanged()
            end,
            isFrontlightOff = function(self) return not self.is_on end,
            turnOffFrontlight = function(self) self.is_on = false end,
            turnOnFrontlight = function(self) self.is_on = true end,
            updateResumeFrontlightState = function(self) self.resume_updates = self.resume_updates + 1 end,
            stateChanged = function(self) self.broadcasts = self.broadcasts + 1 end,
            frontlightWarmth = function(self) return self.warmth end,
            toNativeWarmth = function(_self, value) return value / 10 end,
            fromNativeWarmth = function(_self, value) return value * 10 end,
            setWarmth = function(self, value) self.warmth = value end,
        }
        ZenSpec.replace("ffi/blitbuffer", { COLOR_WHITE = 0, COLOR_BLACK = 1 })
        ZenSpec.fake("device", {
            getPowerDevice = function() return powerd end,
            hasFrontlight = function() return true end,
            hasNaturalLight = function() return has_warmth end,
        })
        ZenSpec.replace("device/devicelistener", {
            onShowIntensity = function() stock[#stock + 1] = "intensity" end,
            onShowWarmth = function() stock[#stock + 1] = "warmth" end,
        })
        ZenSpec.replace("ui/font", { getFace = function() return {} end })
        ZenSpec.replace("ui/size", { padding = { large = 10 }, border = { window = 2 }, radius = { window = 8 } })
        ZenSpec.fake("ui/uimanager", {
            show = function(_self, widget) shown[#shown + 1] = widget end,
            close = function(_self, widget)
                closed[#closed + 1] = widget
                widget:handleEvent(Event:new("CloseWidget"))
            end,
            scheduleIn = function(_self, seconds, fn) timers[fn] = seconds end,
            unschedule = function(_self, fn) timers[fn] = nil end,
            nextTick = function(_self, fn) ticks[#ticks + 1] = fn end,
        })
        ZenSpec.replace("ui/widget/container/centercontainer", widget_class())
        ZenSpec.replace("ui/widget/container/framecontainer", {
            new = function(_, opts)
                opts.dimen = Geom:new{ x = 20, y = 16, w = 560, h = 59 }
                opts.getSize = function(self) return self.dimen end
                opts.handleEvent = function() return false end
                return opts
            end,
        })
        ZenSpec.replace("ui/widget/horizontalgroup", widget_class())
        ZenSpec.replace("ui/widget/horizontalspan", widget_class())
        ZenSpec.replace("ui/widget/iconwidget", {
            new = function(_, opts)
                if broken_icon then error("no icon") end
                return opts
            end,
        })
        ZenSpec.replace("ui/widget/textwidget", widget_class({
            getSize = function() return { w = 30, h = 20 } end,
            setText = function(self, text) self.text = text end,
            free = function() end,
        }))
        ZenSpec.replace("common/ui/accent", {
            color = function() return 1 end,
            isEnabled = function() return false end,
        })
        ZenSpec.replace("common/core/utils", {
            setFrontlightIntensity = real_utils.setFrontlightIntensity,
            withoutFrontlightBroadcast = real_utils.withoutFrontlightBroadcast,
        })
        ZenSpec.replace("common/ui/icons/icon_utils", {
            resolveIcon = function(_dir, name) return name end,
        })
        DeviceListener = require("device/devicelistener")
        features = {}
        ZenSpec.applyFeature("modules/system/frontlight_bar", { config = { features = features } })
    end)

    after_each(function()
        for _i, name in ipairs(names) do package.loaded[name] = originals[name] end
    end)

    it("shows one bar per light and updates it in place", function()
        assert.is_true(DeviceListener:onShowIntensity())
        local bar = shown[1]
        assert.are.equal("brightness", bar.mode)
        assert.are.equal(10, bar.slider:getValue())
        assert.are.equal(202, bar.slider.width)
        assert.are.equal(3, timers[bar.close])

        powerd.intensity = 12
        DeviceListener:onShowIntensity()
        assert.are.equal(1, #shown)
        assert.are.equal(12, bar.slider:getValue())
        assert.are.equal("12", bar.number.text)

        assert.is_true(DeviceListener:onShowWarmth())
        assert.same({ bar }, closed)
        assert.are.equal("warmth", shown[2].mode)
        assert.are.equal(4, shown[2].slider:getValue())
        assert.same({}, stock)
    end)

    it("keeps the stock notification as the fallback", function()
        has_warmth = false
        assert.is_true(DeviceListener:onShowWarmth())
        assert.same({}, stock)

        broken_icon = true
        DeviceListener:onShowIntensity()
        assert.same({ "intensity" }, stock)
        assert.are.equal(0, #shown)
    end)

    it("stays hidden in the reader with its setting off", function()
        features.reader_light_slider = false
        DeviceListener:onShowIntensity()
        assert.are.equal(1, #shown)
        ZenSpec.replace("apps/reader/readerui", { instance = {} })
        assert.is_true(DeviceListener:onShowWarmth())
        assert.are.equal(1, #shown)
        assert.same({}, stock)
    end)

    it("applies a touch on the bar and keeps it from the UI below", function()
        local bar = show_bar()
        local tap = gesture("tap", 161, 40)
        bar:handleEvent(tap)
        assert.are_not.equal("onGesture", tap.handler)
        assert.are.equal(12, powerd.intensity)
        assert.are.equal("12", bar.number.text)
        assert.are.equal(0, #ticks)

        bar:handleEvent(gesture("tap", 62, 40))
        assert.is_false(powerd.is_on)
        assert.are.equal(2, powerd.resume_updates)
    end)

    it("closes on outside input unless another light action follows", function()
        local bar = show_bar()
        local tap = gesture("tap", 300, 500)
        bar:handleEvent(tap)
        assert.are.equal("onGesture", tap.handler)
        DeviceListener:onShowIntensity()
        run_ticks()
        assert.same({}, closed)

        bar:handleEvent(Event:new("KeyPress", {}))
        run_ticks()
        assert.same({ bar }, closed)
        assert.is_nil(timers[bar.close])
    end)

    it("stays open through the events around a repeated light gesture", function()
        local bar = show_bar()
        for _i = 1, 2 do
            for _k, kind in ipairs({ "touch", "pan", "pan" }) do
                bar:handleEvent(gesture(kind, 20, 400))
                assert.are.equal(0, #ticks)
            end
            bar:handleEvent(gesture("swipe", 20, 400, "north"))
            DeviceListener:onShowIntensity()
            run_ticks()
        end
        for _i, kind in ipairs({ "touch", "hold_pan", "hold_release", "pan_release", "two_finger_pan" }) do
            bar:handleEvent(gesture(kind, 300, 500))
        end
        run_ticks()
        assert.same({}, closed)
        assert.are.equal(1, #shown)

        bar:handleEvent(gesture("swipe", 300, 500, "west"))
        run_ticks()
        assert.same({ bar }, closed)
    end)

    it("writes silently while dragging and broadcasts once on release", function()
        local bar = show_bar()
        bar:handleEvent(gesture("pan", 161, 40, "east"))
        assert.is_nil(timers[bar.close])
        bar:handleEvent(gesture("pan", 203, 300, "east"))
        assert.are.equal(18, powerd.intensity)
        assert.are.equal(0, powerd.broadcasts)
        DeviceListener:onShowIntensity() -- re-show mid-drag must not arm the timeout
        assert.is_nil(timers[bar.close])
        assert.are.equal(0, powerd.broadcasts)

        local release = gesture("pan_release", 203, 300)
        bar:handleEvent(release)
        assert.are_not.equal("onGesture", release.handler)
        assert.are.equal(1, powerd.broadcasts)
        assert.are.equal(1, powerd.resume_updates)
        assert.are.equal(3, timers[bar.close])
    end)
end)
