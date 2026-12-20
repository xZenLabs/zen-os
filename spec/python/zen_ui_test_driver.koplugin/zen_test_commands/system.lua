-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Process, config, plugin, language and capture commands.
local H = require("zen_test_commands/helpers")
local Event = require("ui/event")
local UIManager = require("ui/uimanager")
local brand_migration_state, cover_cache_comparison = H.brand_migration_state, H.cover_cache_comparison
local enable_legacy_plugin, get_zen_plugin = H.enable_legacy_plugin, H.get_zen_plugin
local legacy_plugin_manager_state, screenshot = H.legacy_plugin_manager_state, H.screenshot
local visible_ui, unknown = H.visible_ui, H.unknown

return {
    shutdown = function(params)
        return { ok = true }
    end,
    zen_config = function(params)
        if type(params.path) ~= "table" then return unknown() end
        local value = get_zen_plugin().config
        for _i, key in ipairs(params.path) do
            if type(value) == "table" then value = value[key] else value = nil end -- keeps false
        end
        return { ok = true, value = value, home = require("config/preset_store").getSettings("home"),
            reader = { cre_font = G_reader_settings:readSetting("cre_font"),
                copt_font_size = G_reader_settings:readSetting("copt_font_size") } }
    end,
    visible_ui = function(params)
        return { ok = true, ui = visible_ui() }
    end,
    screen_tap = function(params)
        if type(params.x) ~= "number" or type(params.y) ~= "number" then return unknown() end
        UIManager:sendEvent(Event:new("Gesture", {
            ges = "tap", pos = require("ui/geometry"):new{ x = params.x, y = params.y, w = 0, h = 0 },
        }))
        return { ok = true }
    end,
    plugin_loaded = function(params)
        if type(params.name) ~= "string" then return unknown() end
        local PluginLoader = require("pluginloader")
        return { ok = true, loaded = PluginLoader:isPluginLoaded(params.name) }
    end,
    legacy_plugin_manager_state = function(params)
        return legacy_plugin_manager_state()
    end,
    enable_legacy_plugin = function(params)
        return enable_legacy_plugin()
    end,
    brand_migration_state = function(params)
        return brand_migration_state()
    end,
    set_language = function(params)
        if type(params.language) ~= "string" then return unknown() end
        G_reader_settings:saveSetting("language", params.language)
        local GetText = require("gettext") -- lint: allow gettext-import changes the language through the module
        local result = GetText.changeLang(params.language)
        return { ok = result ~= false, language = GetText.current_lang }
    end,
    refresh_clock = function(params)
        require("common/core/clock_timer").refreshNow()
        return { ok = true }
    end,
    cover_cache_comparison = function(params)
        local result, err = cover_cache_comparison()
        return result and { ok = true, measurement = result }
            or { ok = false, error = err }
    end,
    checkpoint = function(params)
        return { ok = true, name = params.name }
    end,
    screenshot = function(params)
        if type(params.output) ~= "string" then return unknown() end
        return screenshot(params.output)
    end,
    -- One finger through `points` (shares of the screen), `step_ms` apart, fed to the gesture detector.
    -- `levels` is the brightness after each point, `bar` the light slider at the end.
    finger_slide = function(params)
        local Device = require("device")
        local time = require("ui/time")
        local detector, powerd = Device.input.gesture_detector, Device:getPowerDevice()
        local w, h = Device.screen:getWidth(), Device.screen:getHeight()
        if params.level then powerd:setIntensity(params.level) end
        local tev = { slot = Device.input.main_finger_slot, id = 1 } -- the detector keeps this table
        local now, levels, kinds = time.now(), {}, {}
        local function feed(id)
            tev.id, tev.timev = id, now
            for _i, ges in ipairs(detector:feedEvent({ tev })) do
                kinds[#kinds + 1] = ges.ges
                UIManager:sendEvent(Event:new("Gesture", detector:adjustGesCoordinate(ges)))
            end
        end
        for _i, point in ipairs(params.points) do
            tev.x, tev.y = math.floor(point[1] * w), math.floor(point[2] * h)
            feed(1)
            levels[#levels + 1] = powerd:frontlightIntensity()
            now = now + time.ms(params.step_ms or 100)
        end
        feed(-1)
        local bar = false
        for _i, window in ipairs(UIManager._window_stack) do
            if window.widget.toast and window.widget.slider then bar = window.widget.slider:getValue() end
        end
        return { ok = true, levels = levels, level = powerd:frontlightIntensity(), kinds = kinds, bar = bar,
            on_level = powerd.fl_intensity }
    end,
    -- Rotates as a rotation gesture does: the top widget (a standalone page) gets the event first.
    set_orientation = function(params)
        if params.orientation ~= "portrait" and params.orientation ~= "landscape" then return unknown() end
        local Screen = require("device").screen
        if (Screen:getWidth() > Screen:getHeight()) ~= (params.orientation == "landscape") then
            local current = tonumber(Screen:getRotationMode()) or Screen.DEVICE_ROTATED_UPRIGHT
            UIManager:sendEvent(Event:new("SetRotationMode", current % 2 == 0
                and Screen.DEVICE_ROTATED_CLOCKWISE or Screen.DEVICE_ROTATED_UPRIGHT))
        end
        return { ok = (Screen:getWidth() > Screen:getHeight()) == (params.orientation == "landscape") }
    end,
}
