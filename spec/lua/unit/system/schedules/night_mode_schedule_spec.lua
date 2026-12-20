-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

local State = require("common/core/state")
describe("night mode schedule", function()
    local plugin
    local ui_manager
    local screen
    local device
    local ReaderUI
    local ReaderThemes
    local real_time, real_date = os.time, os.date
    local clock
    local scheduled

    local function set_clock(h, m, s)
        clock = real_time({ year = 2026, month = 12, day = 17, hour = h, min = m, sec = s or 0 })
    end

    -- Night 00:00-07:00, clock at h:m.
    local function boot_at(h, m)
        plugin.config.night_mode_schedule = { night_on_h = 0, night_on_m = 0, night_off_h = 7, night_off_m = 0 }
        set_clock(h, m)
        ZenSpec.applyFeature("modules/system/schedules/night_mode_schedule")
    end

    local function toggle_manually(enable)
        screen.night_mode = enable
        screen.hw_night_mode = enable
        G_reader_settings:saveSetting("night_mode", enable)
    end

    before_each(function()
        set_clock(12, 0, 30)
        rawset(os, "time", function(t) return t and real_time(t) or clock end)
        rawset(os, "date", function(fmt, t) return real_date(fmt, t or clock) end)
        scheduled = {}
        ZenSpec.stub(_G, { G_reader_settings = ZenSpec.memorySettings() })
        State.night_schedule = nil
        State.brightness_schedule = {
            apply_mode_value = function()
                _G.brightness_mode_reapplies = (_G.brightness_mode_reapplies or 0) + 1
            end,
        }
        State.warmth_schedule = {
            apply_mode_value = function()
                _G.warmth_mode_reapplies = (_G.warmth_mode_reapplies or 0) + 1
            end,
        }
        _G.brightness_mode_reapplies = nil
        _G.warmth_mode_reapplies = nil
        local now = os.date("*t")
        local night_off = (now.hour * 60 + now.min + 1) % 1440
        plugin = {
            config = {
                features = { night_mode_schedule = true, reader_themes = true },
                night_mode_schedule = {
                    night_on_h = now.hour,
                    night_on_m = now.min,
                    night_off_h = math.floor(night_off / 60),
                    night_off_m = night_off % 60,
                },
                reader_themes = { dark_mode = "dark_warm_gray" },
            },
        }
        ZenSpec.stub(_G, { ZEN_SPEC_PLUGIN = plugin })
        ui_manager = {
            setDirty = function() end,
            scheduleIn = function(_self, secs, fn) scheduled[fn] = secs end,
            unschedule = function() end,
            nextTick = function(_, callback) callback() end,
        }
        screen = {
            night_mode = false,
            setHWNightmode = function(self, enabled)
                self.hw_night_mode = enabled
            end,
        }
        device = { screen = screen, canHWInvert = function() return true end }
        screen.device = device
        screen.toggleNightMode = require("ffi/framebuffer").toggleNightMode
        ReaderUI = { instance = nil }
        ReaderThemes = {
            isEnabled = function()
                return true
            end,
            applyCurrent = function()
                ReaderThemes.applied = (ReaderThemes.applied or 0) + 1
            end,
        }
        ZenSpec.replace("ui/uimanager", ui_manager)
        ZenSpec.replace("device", device)
        ZenSpec.replace("apps/reader/readerui", ReaderUI)
        ZenSpec.replace("common/reader/themes", ReaderThemes)
        ZenSpec.unload("modules/system/schedules/night_mode_schedule")
    end)

    after_each(function()
        rawset(os, "time", real_time)
        rawset(os, "date", real_date)
        State.night_schedule = nil
        State.brightness_schedule = nil
        State.warmth_schedule = nil
        _G.brightness_mode_reapplies = nil
        _G.warmth_mode_reapplies = nil
        _G.ZEN_SPEC_PLUGIN = nil
    end)

    it("keeps hardware inversion on for an open themed reader", function()
        ReaderUI.instance = { document = {} }
        assert.is_nil(ZenSpec.applyFeature("modules/system/schedules/night_mode_schedule"))

        assert.is_true(G_reader_settings:isTrue("night_mode"))
        assert.is_true(screen.night_mode)
        assert.is_true(screen.hw_night_mode)
        assert.are.equal(1, ReaderThemes.applied)
        assert.are.equal(1, _G.brightness_mode_reapplies)
        assert.are.equal(1, _G.warmth_mode_reapplies)
    end)

    it("inverts the file manager at night", function()
        assert.is_nil(ZenSpec.applyFeature("modules/system/schedules/night_mode_schedule"))

        assert.is_true(G_reader_settings:isTrue("night_mode"))
        assert.is_true(screen.night_mode)
        assert.is_true(screen.hw_night_mode)
        assert.are.equal(1, ReaderThemes.applied)
        assert.are.equal(1, _G.brightness_mode_reapplies)
        assert.are.equal(1, _G.warmth_mode_reapplies)
    end)

    it("inverts the software framebuffer and preserves cover colors", function()
        ZenSpec.unload("ffi/blitbuffer")
        local Blitbuffer = require("ffi/blitbuffer")
        device.canHWInvert = function() return false end
        screen.bb = Blitbuffer.new(2, 2, Blitbuffer.TYPE_BBRGB32)
        screen.bb:fill(Blitbuffer.COLOR_WHITE)

        ZenSpec.applyFeature("modules/system/schedules/night_mode_schedule")

        assert.is_true(screen.night_mode)
        assert.are.equal(1, screen.bb:getInverse())
        screen.bb:fill(Blitbuffer.COLOR_WHITE)
        assert.are.equal(0, tonumber(screen.bb.data[0].r))
        State.night_schedule.force_reschedule()
        assert.are.equal(1, screen.bb:getInverse())

        local cover = Blitbuffer.new(1, 1, Blitbuffer.TYPE_BBRGB32)
        cover:setPixel(0, 0, Blitbuffer.ColorRGB32(220, 40, 20, 255))
        screen.bb:blitFrom(cover, 0, 0, 0, 0, 1, 1)
        screen.bb:invertRect(0, 0, 1, 1)
        assert.are.same({ 220, 40, 20 }, {
            tonumber(screen.bb.data[0].r), tonumber(screen.bb.data[0].g),
            tonumber(screen.bb.data[0].b),
        })

        plugin.config.night_mode_schedule.night_off_h = plugin.config.night_mode_schedule.night_on_h
        plugin.config.night_mode_schedule.night_off_m = plugin.config.night_mode_schedule.night_on_m
        State.night_schedule.reschedule()
        assert.is_false(screen.night_mode)
        assert.are.equal(0, screen.bb:getInverse())
        cover:free()
        screen.bb:free()
    end)

    it("restores hardware inversion on wake without restyling an unchanged reader", function()
        ReaderUI.instance = { document = {} }
        ZenSpec.applyFeature("modules/system/schedules/night_mode_schedule")
        screen.hw_night_mode = false

        State.night_schedule.force_reschedule()

        assert.is_true(screen.hw_night_mode)
        assert.are.equal(1, ReaderThemes.applied)
        assert.are.equal(2, _G.brightness_mode_reapplies)
        assert.are.equal(2, _G.warmth_mode_reapplies)

        screen.night_mode = false
        G_reader_settings:saveSetting("night_mode", false)
        State.night_schedule.force_reschedule()

        assert.is_false(screen.night_mode)
        assert.is_false(screen.hw_night_mode)
        assert.is_false(G_reader_settings:isTrue("night_mode"))
        assert.are.equal(1, ReaderThemes.applied)
    end)

    it("keeps a manual toggle across wake until the next boundary", function()
        boot_at(23, 0)
        assert.is_false(screen.night_mode)
        toggle_manually(true)

        set_clock(23, 30)
        State.night_schedule.force_reschedule()
        assert.is_true(screen.night_mode)
        assert.is_true(screen.hw_night_mode)

        toggle_manually(false)
        clock = clock + 3600
        State.night_schedule.force_reschedule()
        assert.is_true(screen.night_mode)
        assert.is_true(G_reader_settings:isTrue("night_mode"))
    end)

    it("applies the schedule after a sleep spanning both boundaries", function()
        boot_at(23, 0)
        toggle_manually(true)

        clock = clock + 9 * 3600
        State.night_schedule.force_reschedule()

        assert.is_false(screen.night_mode)
        assert.is_false(G_reader_settings:isTrue("night_mode"))
    end)

    it("keeps a manual toggle made after an early-firing boundary timer", function()
        boot_at(23, 0)
        local night_on_fn
        for fn, secs in pairs(scheduled) do
            if secs == 3600 then night_on_fn = fn end
        end
        set_clock(23, 59, 59)
        night_on_fn()
        assert.is_true(screen.night_mode)

        clock = clock + 600
        toggle_manually(false)
        clock = clock + 3000
        State.night_schedule.force_reschedule()

        assert.is_false(screen.night_mode)
    end)

    it("applies a settings change immediately", function()
        boot_at(23, 0)
        toggle_manually(true)

        State.night_schedule.reschedule()

        assert.is_false(screen.night_mode)
    end)

    it("skips the wake flash and frontlight rewrite when the hardware flag still matches", function()
        local dirty = 0
        ui_manager.setDirty = function() dirty = dirty + 1 end
        screen.getHWNightmode = function(self) return self.hw_night_mode == true end
        ZenSpec.applyFeature("modules/system/schedules/night_mode_schedule")
        local writes = 0
        screen.setHWNightmode = function(self, enabled)
            writes = writes + 1
            self.hw_night_mode = enabled
        end
        dirty = 0

        State.night_schedule.force_reschedule()

        assert.are.equal(0, dirty)
        assert.are.equal(0, writes)
        assert.are.equal(1, _G.brightness_mode_reapplies)

        screen.hw_night_mode = false
        State.night_schedule.force_reschedule()

        assert.are.equal(1, dirty)
        assert.are.equal(1, writes)
        assert.is_true(screen.hw_night_mode)
        assert.are.equal(1, ReaderThemes.applied)
    end)
end)
