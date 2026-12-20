-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Controls panel: control labels, icons and tap feedback.
describe("quick settings plugin controls", function()
    local ctx = require("fixtures/quick_settings_controls")()

    it("labels autorotate and resolves bundled control icons", function()
        local controls = {}
        for _i, item in ipairs(ctx.State.quick_settings.getItems()) do
            controls[item.id] = item
        end

        assert.are.equal("Autorotate", controls.gyro.label)
        assert.are.equal("/tmp/zen-ui/icons/quick_rotate.svg", controls.gyro.icon)
        assert.are.equal("/tmp/zen-ui/icons/quick_zen.svg", controls.zen.icon)
        assert.are.equal("Settings", controls.zen_settings.label)
        assert.are.equal("/tmp/zen-ui/icons/zen_ui.svg", controls.zen_settings.icon)
        assert.are.equal("Launcher", controls.launcher.label)
        assert.are.equal("/tmp/zen-ui/icons/app_launcher.svg", controls.launcher.icon)
    end)

    it("points the rotate icon in the rotation direction", function()
        local config = _G.ZEN_SPEC_PLUGIN.config.quick_settings
        local function rotate_icon(action, direction)
            config.rotate_action, config.rotate_direction = action, direction
            for _i, item in ipairs(ctx.State.quick_settings.getItems()) do
                if item.id == "rotate" then return item.icon end
            end
        end

        assert.are.equal("quick_rotate", rotate_icon("90"))
        assert.are.equal("quick_rotate_ccw", rotate_icon("270"))
        assert.are.equal("quick_rotate", rotate_icon("cycle"))
        assert.are.equal("quick_rotate_ccw", rotate_icon("cycle", "ccw"))
        assert.are.equal("quick_rotate", rotate_icon("180", "ccw"))

        local items = ctx.State.quick_settings.getSettingsItems("rotate")
        local directions = items[#items].sub_item_table_func()
        assert.is_true(directions[2].checked_func())
        directions[1].callback()
        assert.are.equal("cw", config.rotate_direction)
        assert.is_true(directions[1].checked_func())
    end)

    it("renders the selected pack's Zen toggle icon in Controls", function()
        local icon_utils = require("common/ui/icons/icon_utils")
        local resolve = icon_utils.resolveIcon
        local zen_icon = "/koreader/icons/zen/zen-solar-colour/quick_zen.svg"
        icon_utils.resolveIcon = function(icons_dir, name)
            if name == "quick_zen" then return zen_icon end
            return resolve(icons_dir, name)
        end
        ctx.FileManagerMenu.setUpdateItemTable = function(self) self.tab_item_table = {} end -- drop the before_each wrapper
        ZenSpec.applyFeature("modules/interface/quick_settings")
        local config = _G.ZEN_SPEC_PLUGIN.config.quick_settings
        config.button_order = { "zen" }
        config.show_buttons = { zen = true }
        local menu = {}
        ctx.FileManagerMenu.setUpdateItemTable(menu)
        local touch_menu = { item_width = 600 }
        menu.tab_item_table[1].panel(touch_menu)
        local zen = touch_menu._zen_panel_refs.buttons[1]
        assert.are.equal("zen", zen.id)
        assert.are.equal(zen_icon, zen.widget[1][1].file)
    end)

    it("resolves airplane, Tailscale, and battery controls from the selected pack", function()
        local icon_utils = require("common/ui/icons/icon_utils")
        local resolve = icon_utils.resolveIcon
        local names = { airplane = true, quick_tailscale = true, quick_battery = true }
        icon_utils.resolveIcon = function(icons_dir, name)
            if names[name] then return "/icons/zen/selected/" .. name .. ".svg" end
            return resolve(icons_dir, name)
        end
        ZenSpec.applyFeature("modules/interface/quick_settings")
        local controls = {}
        for _i, item in ipairs(ctx.State.quick_settings.getItems()) do controls[item.id] = item end
        assert.are.equal("/icons/zen/selected/airplane.svg", controls.airplanemode.icon)
        assert.are.equal("/icons/zen/selected/quick_tailscale.svg", controls.tailscale.icon)
        assert.are.equal("/icons/zen/selected/quick_battery.svg", controls.battery_stats.icon)
    end)

    it("flashes the tapped Controls circle before running its action", function()
        local menu, touch_menu = {}, { item_width = 600 }
        ctx.FileManagerMenu.setUpdateItemTable(menu)
        menu.tab_item_table[1].panel(touch_menu)
        local button = touch_menu._zen_panel_refs.buttons[1]
        button.widget.dimen = { x = 20, y = 30, w = 64, h = 64 }
        require("common/ui/button_feedback").flash = function(region, radius)
            assert.are.equal(button.widget.dimen, region)
            assert.are.equal(32, radius)
            ctx.actions[#ctx.actions + 1] = "flash"
        end
        button.callback()
        assert.are.same({ "flash", "tailscale_on" }, ctx.actions)
    end)

    it("flashes the Launcher circle for both cell and panel activation", function()
        local plugin = _G.ZEN_SPEC_PLUGIN
        plugin.config.features.app_launcher = true
        ctx.apply_launcher(plugin)
        require("device").screen.getHeight = function() return 800 end
        local TextWidget = require("ui/widget/textwidget")
        local original_new = TextWidget.new
        TextWidget.new = function(self, values)
            local widget = original_new(self, values)
            widget.free = function() end
            return widget
        end
        local cfg = { entries = {{ id = "folder", type = "folder", label = "Tools" }} }
        local Model = require("modules/interface/app_launcher/model")
        Model.ensure = function() return cfg end
        Model.enabled_entries = function(entries) return entries end
        Model.display_label = function(entry) return entry.label end
        local menu, touch_menu = {}, {
            item_width = 600,
            updateItems = function() ctx.actions[#ctx.actions + 1] = "open" end,
        }
        ctx.FileManagerMenu.setUpdateItemTable(menu)
        menu.tab_item_table[2].panel(touch_menu)
        local button = touch_menu._zen_panel_refs.buttons[1]
        local circle = button.widget.frame[1][1][2]
        circle.dimen = { x = 20, y = 30, w = 64, h = 64 }
        require("common/ui/button_feedback").flash = function(region, radius)
            assert.are.equal(circle.dimen, region)
            assert.are.equal(32, radius)
            ctx.actions[#ctx.actions + 1] = "flash"
        end
        assert.is_true(button.widget:onTapSelect())
        button.callback()
        assert.are.same({ "flash", "open", "flash", "open" }, ctx.actions)
    end)

    it("shows both unified controls while preserving separate visibility choices", function()
        local device = require("device")
        device.hasFrontlight = function() return true end
        device.hasNaturalLight = function() return true end
        local config = _G.ZEN_SPEC_PLUGIN.config.quick_settings
        config.show_frontlight = false
        config.show_warmth = false
        config.unified_light_slider = true
        local menu = {}
        ctx.FileManagerMenu.setUpdateItemTable(menu)
        menu.tab_item_table[1].panel({ item_width = 600 })

        assert.is_true(ctx.slider_options.unified)
        assert.is_true(ctx.slider_options.show_frontlight)
        assert.is_true(ctx.slider_options.show_warmth)
        assert.is_false(config.show_frontlight)
        assert.is_false(config.show_warmth)

        device.hasNaturalLight = function() return false end
        config.show_frontlight = true
        menu.tab_item_table[1].panel({ item_width = 600 })
        assert.is_false(ctx.slider_options.unified)
        assert.is_true(ctx.slider_options.show_frontlight)
        assert.is_false(ctx.slider_options.show_warmth)
    end)

    it("renders pending Wi-Fi gray even when the radio is still connected", function()
        local Blitbuffer = require("ffi/blitbuffer")
        Blitbuffer.COLOR_GRAY, Blitbuffer.COLOR_BLACK = "gray", "black"
        ctx.NetworkMgr.isWifiChanging = function() return true end
        ctx.NetworkMgr.getCurrentNetwork = function() error("Controls must not query the changing radio") end
        local config = _G.ZEN_SPEC_PLUGIN.config.quick_settings
        config.button_order = { "wifi" }
        config.show_buttons.wifi = true
        local menu, touch_menu = {}, { item_width = 600 }
        ctx.FileManagerMenu.setUpdateItemTable(menu)
        menu.tab_item_table[1].panel(touch_menu)
        assert.are.equal("gray", touch_menu._zen_panel_refs.buttons[1].widget.background)
        assert.are.equal(2, touch_menu._zen_panel_refs.buttons[1].widget.bordersize)

        ctx.NetworkMgr.isWifiChanging = function() return false end
        ctx.NetworkMgr.lease_ssid = "Home"
        menu.tab_item_table[1].panel(touch_menu)
        assert.are.equal("black", touch_menu._zen_panel_refs.buttons[1].widget.background)
        assert.are.equal(2, touch_menu._zen_panel_refs.buttons[1].widget.bordersize)

        ctx.NetworkMgr.connected = false
        menu.tab_item_table[1].panel(touch_menu)
        assert.are.equal("gray", touch_menu._zen_panel_refs.buttons[1].widget.background)
    end)

    it("updates configured labels and icons without reapplying the patch", function()
        local config = _G.ZEN_SPEC_PLUGIN.config.quick_settings
        config.gyro_label = "Turn with device"
        config.gyro_icon = "atom"
        config.zen_settings_label = "Preferences"
        config.zen_settings_icon = "settings"
        config.launcher_label = "Apps"
        config.launcher_icon = "grid"
        local autorotate, settings, launcher
        for _i, item in ipairs(ctx.State.quick_settings.getItems()) do
            if item.id == "gyro" then autorotate = item end
            if item.id == "zen_settings" then settings = item end
            if item.id == "launcher" then launcher = item end
        end

        assert.are.equal("Turn with device", autorotate.label)
        assert.are.equal("/tmp/zen-ui/icons/atom.svg", autorotate.icon)
        assert.are.equal("Preferences", settings.label)
        assert.are.equal("/tmp/zen-ui/icons/settings.svg", settings.icon)
        assert.are.equal("Apps", launcher.label)
        assert.are.equal("/tmp/zen-ui/icons/grid.svg", launcher.icon)
    end)

    it("applies and reverts icon overrides on any built-in control", function()
        local config = _G.ZEN_SPEC_PLUGIN.config.quick_settings
        local function wifi_icon()
            for _i, item in ipairs(ctx.State.quick_settings.getItems()) do
                if item.id == "wifi" then return item.icon end
            end
        end

        assert.are.equal("quick_wifi", wifi_icon())
        config.wifi_icon = "atom"
        assert.are.equal("/tmp/zen-ui/icons/atom.svg", wifi_icon())
        config.wifi_icon = nil
        assert.are.equal("quick_wifi", wifi_icon())
        assert.are.equal("quick_wifi", ctx.State.quick_settings.defaultIcon("wifi"))
    end)

    it("renders Settings icon changes and resets without a restart", function()
        local config = _G.ZEN_SPEC_PLUGIN.config.quick_settings
        config.button_order = { "zen_settings" }
        config.show_buttons = { zen_settings = true }
        local menu = {}
        ctx.FileManagerMenu.setUpdateItemTable(menu)
        local touch_menu = { item_width = 600 }

        for _i, choice in ipairs({
            { icon = "settings", label = "Preferences", expected = "settings" },
            { icon = "/koreader/icons/zen/solar/atom.svg", label = "Options",
                expected = "/koreader/icons/zen/solar/atom.svg" },
            { icon = "", label = "", expected = "zen_ui" },
        }) do
            config.zen_settings_icon = choice.icon
            config.zen_settings_label = choice.label
            menu.tab_item_table[1].panel(touch_menu)
            local button = touch_menu._zen_panel_refs.buttons[1]
            local expected = choice.expected:sub(1, 1) == "/" and choice.expected
                or "/tmp/zen-ui/icons/" .. choice.expected .. ".svg"
            assert.are.equal("zen_settings", button.id)
            assert.are.equal(expected, button.widget[1][1].file)
        end
    end)

    it("renders the default Home tab's selected-pack icon in Controls", function()
        local icon_utils = require("common/ui/icons/icon_utils")
        local resolve = icon_utils.resolveIcon
        local home_icon = "/koreader/icons/zen/solar/home.svg"
        icon_utils.resolveIcon = function(icons_dir, name)
            if name == "home" then return home_icon end
            if name == "quick_home" then error("Home must use the default navbar icon") end
            return resolve(icons_dir, name)
        end
        ctx.default_tab_icon = "home"
        local config = _G.ZEN_SPEC_PLUGIN.config.quick_settings
        config.button_order = { "library_home" }
        config.show_buttons = { library_home = true }
        local menu = {}
        ctx.FileManagerMenu.setUpdateItemTable(menu)
        local touch_menu = { item_width = 600 }
        menu.tab_item_table[1].panel(touch_menu)
        local home = touch_menu._zen_panel_refs.buttons[1]
        assert.are.equal("library_home", home.id)
        assert.are.equal(home_icon, home.widget[1][1].file)
    end)
end)
