-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

describe("top menu swipe zones", function()
    local STUBBED = {
        "apps/reader/modules/readermenu",
        "apps/filemanager/filemanagermenu",
        "ui/widget/touchmenu",
        "device",
        "config/manager",
        "modules/interface/app_launcher/model",
        "common/core/gestures",
        "modules/interface/top_menu_swipe_zones",
    }
    local TABS = { { id = "zen_ui" }, { id = "quicksettings" }, { id = "app_launcher" }, { id = "history" } }
    local saved, config, launcher, features, ReaderMenu, FileManagerMenu

    local function swipe(x) return { ges = "swipe", direction = "south", pos = { x = x, y = 5 } } end

    -- Mirrors upstream onShowMenu: the location result becomes TouchMenu's last_index.
    local function open(menu_class, ges, tabs)
        local menu = setmetatable({ last_tab_index = menu_class == ReaderMenu and 4 or nil }, { __index = menu_class })
        local touch_menu = { last_index = menu:_getTabIndexFromLocation(ges), tab_item_table = tabs or TABS }
        require("ui/widget/touchmenu").init(touch_menu)
        return touch_menu.opened_on
    end

    before_each(function()
        saved = {}
        for _i, name in ipairs(STUBBED) do saved[name] = package.loaded[name] or false end
        config = { gestures = { top_swipe_split = true, top_swipe_left = "quicksettings", top_swipe_right = "app_launcher", back_swipe = true } }
        launcher = { open_first = false }
        features = { quick_settings = true, app_launcher = true }
        -- Upstream: ReaderMenu remembers on the instance, FileManagerMenu in G_reader_settings.
        ReaderMenu = { _getTabIndexFromLocation = function(self, ges) return not ges and self.last_tab_index or 1 end }
        FileManagerMenu = { _getTabIndexFromLocation = function(_self, ges) return not ges and 4 or 1 end }
        ZenSpec.replace("apps/reader/modules/readermenu", ReaderMenu)
        ZenSpec.replace("apps/filemanager/filemanagermenu", FileManagerMenu)
        ZenSpec.replace("ui/widget/touchmenu", { init = function(self) self.opened_on = self.last_index end })
        ZenSpec.fake("device", { screen = { getWidth = function() return 1000 end } })
        ZenSpec.replace("config/manager", { get = function() return config end })
        ZenSpec.replace("modules/interface/app_launcher/model", { ensure = function() return launcher end })
        ZenSpec.unload("common/core/gestures")
        ZenSpec.unload("modules/interface/top_menu_swipe_zones")
        -- interface.lua exposes the plugin only while patches apply.
        _G.ZEN_SPEC_PLUGIN = { config = { features = features } }
        ZenSpec.applyFeature("modules/interface/top_menu_swipe_zones")
        _G.ZEN_SPEC_PLUGIN = nil
    end)

    after_each(function()
        for _i, name in ipairs(STUBBED) do package.loaded[name] = saved[name] or nil end
    end)

    it("opens Controls from the left half and Launcher from the right half", function()
        for _i, menu_class in ipairs({ ReaderMenu, FileManagerMenu }) do
            assert.are.equal(2, open(menu_class, swipe(100)))
            assert.are.equal(2, open(menu_class, swipe(499)))
            assert.are.equal(3, open(menu_class, swipe(500)))
            assert.are.equal(3, open(menu_class, swipe(900)))
        end
    end)

    it("opens the default tab from either half while split is off", function()
        config.gestures.top_swipe_split = false
        assert.are.equal(2, open(ReaderMenu, swipe(100)))
        assert.are.equal(2, open(ReaderMenu, swipe(900)))
        launcher.open_first = true
        assert.are.equal(3, open(ReaderMenu, swipe(100)))
    end)

    it("follows the configured tab for each half", function()
        config.gestures.top_swipe_left, config.gestures.top_swipe_right = "app_launcher", "quicksettings"
        assert.are.equal(3, open(ReaderMenu, swipe(100)))
        assert.are.equal(2, open(ReaderMenu, swipe(900)))
    end)

    it("resolves the tab after the menu adds or removes tabs", function()
        local shifted = { { id = "app_launcher" }, { id = "history" }, { id = "quicksettings" } }
        assert.are.equal(3, open(FileManagerMenu, swipe(100), shifted))
        assert.are.equal(1, open(FileManagerMenu, swipe(900), shifted))
    end)

    it("keeps the default tab for taps", function()
        local tap = { ges = "tap", pos = { x = 100, y = 5 } }
        assert.are.equal(2, open(ReaderMenu, tap))
        launcher.open_first = true
        assert.are.equal(3, open(ReaderMenu, tap))
        assert.are.equal(3, open(ReaderMenu, nil))
    end)

    it("falls back to the default when the configured tab is missing", function()
        local no_launcher = { { id = "zen_ui" }, { id = "quicksettings" }, { id = "history" } }
        assert.are.equal(2, open(ReaderMenu, swipe(900), no_launcher))
        launcher.open_first = true
        assert.are.equal(2, open(ReaderMenu, swipe(900), no_launcher))
    end)

    it("reopens the remembered tab when neither Controls nor Launcher is on", function()
        features.quick_settings, features.app_launcher = false, false
        local plain = { { id = "zen_ui" }, { id = "history" }, { id = "settings" }, { id = "tools" } }
        for _i, menu_class in ipairs({ ReaderMenu, FileManagerMenu }) do
            assert.are.equal(4, open(menu_class, swipe(100), plain))
            assert.are.equal(4, open(menu_class, { ges = "tap", pos = { x = 100, y = 5 } }, plain))
        end
    end)

    it("leaves a single-tab menu without a preset tab untouched", function()
        local touch_menu = { tab_item_table = { { id = "reader_controls" } } }
        require("ui/widget/touchmenu").init(touch_menu)
        assert.is_nil(touch_menu.opened_on)
    end)
end)
