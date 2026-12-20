-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

require("ffi/loadlib")

describe("TouchMenu footer", function()
    local original_defaults
    local original_modules
    local original_plugin
    local original_reader_settings
    local module_names = {
        "apps/filemanager/filemanager",
        "apps/reader/readerui",
        "common/core/plugin_root",
        "common/reader/themes",
        "common/ui/hatching",
        "common/core/utils", "common/ui/icons/icon_utils", "common/ui/badges",
        "device",
        "ffi/blitbuffer",
        "ui/geometry",
        "ui/gesturerange",
        "ui/uimanager",
        "ui/widget/container/horizontalgroup",
        "ui/widget/container/inputcontainer",
        "ui/widget/iconwidget",
        "ui/widget/touchmenu",
        "modules/interface/touch_menu_footer",
    }

    before_each(function()
        original_defaults = _G.G_defaults
        original_plugin = rawget(_G, "ZEN_SPEC_PLUGIN")
        original_reader_settings = _G.G_reader_settings
        _G.G_reader_settings = ZenSpec.memorySettings()
        original_modules = {}
        for _i, name in ipairs(module_names) do
            original_modules[name] = package.loaded[name] or false
        end
    end)

    after_each(function()
        _G.G_defaults = original_defaults
        _G.ZEN_SPEC_PLUGIN = original_plugin
        _G.G_reader_settings = original_reader_settings
        for _i, name in ipairs(module_names) do
            package.loaded[name] = original_modules[name] or nil
        end
    end)

    it("redesigns the footer and optionally hatches the full screen behind the menu", function()
        local resolved
        local hatch_args
        local paint_order = {}
        local refresh
        local close_calls = 0
        local InputContainer = {}
        function InputContainer:extend(definition)
            definition.__index = definition
            return setmetatable(definition, { __index = self })
        end
        function InputContainer:new(values)
            values.ges_events = {}
            setmetatable(values, { __index = self })
            values:init()
            return values
        end

        local TouchMenu = {
            init = function(self)
                self.page_info = { id = "pagination" }
                self.footer = {{}, {}, {}}
                self.dimen = { h = 300 }
                self.screen_size = { w = 600, h = 800 }
                self.is_fresh = true
            end,
            paintTo = function()
                paint_order[#paint_order + 1] = "menu"
                return "painted"
            end,
            onCloseWidget = function(_self, reason)
                assert.are.equal("closing", reason)
                close_calls = close_calls + 1
                return "closed"
            end,
        }
        _G.G_defaults = { readSetting = function() return 40 end }
        _G.ZEN_SPEC_PLUGIN = {
            config = { quick_settings = { background_hatching = true } },
        }
        ZenSpec.replace("common/core/plugin_root", "/plugin")
        ZenSpec.replace("common/ui/icons/icon_utils", {
            resolveIcon = function(directory, name)
                resolved = { directory, name }
                return "/pack/large_chevron_up.svg"
            end,
        })
        ZenSpec.fake("device")
        ZenSpec.replace("ffi/blitbuffer", { COLOR_BLACK = "black" })
        ZenSpec.replace("ui/geometry", { new = function(_self, values) return values end })
        ZenSpec.replace("ui/gesturerange", { new = function(_self, values) return values end })
        ZenSpec.fake("ui/uimanager", {
            setDirty = function(_self, widget, refreshtype, region)
                refresh = { widget = widget, refreshtype = refreshtype, region = region }
            end,
        })
        ZenSpec.replace("ui/widget/container/horizontalgroup", {
            new = function(_self, values) return values end,
        })
        ZenSpec.replace("ui/widget/container/inputcontainer", InputContainer)
        ZenSpec.replace("ui/widget/iconwidget", {
            new = function(_self, values) return values end,
        })
        ZenSpec.replace("ui/widget/touchmenu", TouchMenu)
        ZenSpec.unload("common/ui/hatching")
        ZenSpec.unload("common/reader/themes")
        ZenSpec.unload("modules/interface/touch_menu_footer")

        ZenSpec.applyFeature("modules/interface/touch_menu_footer")
        local menu = setmetatable({}, { __index = TouchMenu })
        menu:init()

        assert.are.same({ "/plugin/icons/", "large_chevron_up" }, resolved)
        assert.are.equal("/pack/large_chevron_up.svg", menu.footer[2][1].image.file)
        assert.are.equal(80, menu.footer[2][1].image.width)
        assert.is_true(menu.footer[3][1] == menu.page_info)
        menu:onShow()
        assert.is_false(menu.is_fresh)
        assert.is_nil(refresh.widget)
        assert.are.equal("ui", refresh.refreshtype)

        local screen = require("device").screen
        screen.night_mode = true
        menu:onShow()
        assert.are.equal("full", refresh.refreshtype)
        assert.is_nil(refresh.region)
        G_reader_settings:saveSetting("avoid_flashing_ui", true)
        menu:onShow()
        assert.are.equal("ui", refresh.refreshtype)
        G_reader_settings:saveSetting("avoid_flashing_ui", false)
        screen.night_mode = false

        local restored, freed, copies = nil, 0, 0
        local background = {
            hatchRect = function(_self, ...)
                paint_order[#paint_order + 1] = "hatch"
                hatch_args = { ... }
            end,
            free = function() freed = freed + 1 end,
        }
        local bb = {
            copy = function() copies = copies + 1; return background end,
            blitFrom = function(_self, source, ...)
                assert.are.equal(background, source)
                -- Never full-width: older KOReader truncates those on padded framebuffers.
                if select(1, ...) == 0 then restored = {} end
                restored[#restored + 1] = { ... }
            end,
        }
        local result = menu:paintTo(bb, 0, 0)
        assert.are.equal("painted", result)
        assert.are.same({ "hatch", "menu" }, paint_order)
        assert.are.same({ 0, 300, 600, 500, 2, "black", 0.4 }, hatch_args)
        assert.are.same({ { 0, 300, 0, 300, 300, 500 }, { 300, 300, 300, 300, 300, 500 } }, restored)

        hatch_args = nil
        menu:paintTo(bb, 0, 0)
        assert.is_nil(hatch_args)
        assert.are.equal(1, copies)

        -- Shrinking hatches only the newly exposed rows, aligned to the stripe period.
        for _i, case in ipairs({ { 199, { 0, 196, 600, 104, 2, "black", 0.4 } }, { 600 }, { 300 } }) do
            local height = case[1]
            hatch_args = nil
            menu.dimen.h = height
            menu:paintTo(bb, 0, 0)
            assert.are.same({ { 0, height, 0, height, 300, 800 - height },
                { 300, height, 300, height, 300, 800 - height } }, restored)
            assert.are.same(case[2], hatch_args)
            assert.are.equal(1, copies)
        end

        local bottom_menu = setmetatable({}, { __index = TouchMenu })
        bottom_menu:init()
        bottom_menu.item_table = { id = "reader_controls" }
        refresh, restored, paint_order = nil, nil, {}
        bottom_menu:onShow()
        bottom_menu:paintTo(bb, 0, 500)
        assert.are.same({ "menu" }, paint_order)
        assert.is_nil(bottom_menu._zen_hatched_background)
        assert.is_nil(restored)
        assert.is_nil(refresh)
        assert.is_true(bottom_menu.is_fresh)
        assert.are.equal(1, copies)

        screen.night_mode = true
        menu:paintTo(bb, 0, 0)
        assert.are.equal(2, copies)
        assert.are.equal(1, freed)
        screen.night_mode = false
        menu:paintTo(bb, 0, 0)
        assert.are.equal(3, copies)
        assert.are.equal(2, freed)

        ZenSpec.replace("apps/reader/readerui", {
            instance = { config = { config_dialog = {{
                contentRange = function() return { y = 300 } end,
            }} } },
        })
        hatch_args = nil
        menu:paintTo({
            hatchRect = function(_self, ...)
                hatch_args = { ... }
            end,
        }, 0, 0)
        assert.is_nil(hatch_args)

        _G.ZEN_SPEC_PLUGIN.config.quick_settings.background_hatching = false
        paint_order = {}
        hatch_args = nil
        refresh = nil
        menu:onShow()
        menu:paintTo({ hatchRect = function() hatch_args = {} end }, 0, 0)
        assert.are.same({ "menu" }, paint_order)
        assert.is_nil(hatch_args)
        assert.is_nil(refresh)

        local FileManager = { instance = {} }
        ZenSpec.replace("apps/filemanager/filemanager", FileManager)
        local ReaderUI = require("apps/reader/readerui")
        ReaderUI.instance = nil
        local device = require("device")
        for _i, mode in ipairs({
            { color = true, night = false },
            { color = true, night = true },
            { color = false, night = true },
        }) do
            device.hasColorScreen = function() return mode.color end
            screen.night_mode = mode.night
            refresh = nil
            assert.are.equal("closed", menu:onCloseWidget("closing"))
            assert.is_nil(refresh.widget)
            assert.is_nil(refresh.region)
            assert.is_function(refresh.refreshtype)
            assert.are.same({ "full" }, { refresh.refreshtype() })
            G_reader_settings:saveSetting("avoid_flashing_ui", true)
            assert.are.equal("ui", refresh.refreshtype())
            G_reader_settings:saveSetting("avoid_flashing_ui", false)
        end
        assert.are.equal(3, close_calls)
        assert.are.equal(3, freed)
        assert.is_nil(menu._zen_hatched_background)

        screen.night_mode = false
        refresh = nil
        menu:onCloseWidget("closing")
        assert.is_nil(refresh)

        device.hasColorScreen = function() return true end
        FileManager.instance.tearing_down = true
        menu:onCloseWidget("closing")
        assert.is_nil(refresh)

        ReaderUI.instance = {}
        menu:onCloseWidget("closing")
        assert.are.equal("full", refresh.refreshtype())

        refresh = nil
        ReaderUI.instance.tearing_down = true
        menu:onCloseWidget("closing")
        assert.is_nil(refresh)

        local UIManager = require("ui/uimanager")
        local callback, flashes = nil, 0
        UIManager.nextTick = function(_self, action) callback = action end
        UIManager.forceRePaint = function()
            flashes = flashes + 1
            assert.are.equal(screen.night_mode and 2 or 8, screen.waveform_flashnight)
            assert.are.equal(ReaderUI.instance, UIManager._window_stack[#UIManager._window_stack].widget)
        end
        screen.waveform_full, screen.waveform_flashnight = 2, 8
        _G.G_reader_settings = ZenSpec.memorySettings()
        local config = _G.ZEN_SPEC_PLUGIN.config
        config.features = { reader_themes = true }
        config.reader_themes = { dark_mode = "dark_graphite", light_mode = "light_tan" }
        ReaderUI.instance = { document = {} }

        for _i, dark_mode in ipairs({ false, true }) do
            screen.night_mode = dark_mode
            G_reader_settings:saveSetting("night_mode", dark_mode)
            UIManager._window_stack = { { widget = ReaderUI.instance }, { widget = menu } }
            local before_close = flashes
            callback = nil
            assert.are.equal("closed", menu:onCloseWidget("closing"))
            assert.are.equal(before_close, flashes)
            assert.is_function(callback)
            UIManager._window_stack = { { widget = ReaderUI.instance } }
            callback()
            assert.are.equal(before_close + 1, flashes)
            assert.are.equal("all", refresh.widget)
            assert.are.equal("full", refresh.refreshtype)
            assert.are.equal(8, screen.waveform_flashnight)
            assert.are.equal(dark_mode, screen.night_mode)
        end

        menu:onCloseWidget("closing")
        ReaderUI.instance.tearing_down = true
        callback()
        assert.are.equal(2, flashes)
        ReaderUI.instance = nil
        callback()
        assert.are.equal(2, flashes)

        ReaderUI.instance = { document = {} }
        for _i, enabled in ipairs({ false, true }) do
            config.features.reader_themes = enabled
            config.reader_themes.dark_mode = "default"
            callback = nil
            menu:onCloseWidget("closing")
            assert.is_nil(callback)
        end
    end)
end)
