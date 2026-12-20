-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Controls panel: plugin-backed controls (Tailscale, ZenPM, ZenFM, Airplane mode) and Zen mode.
describe("quick settings plugin controls", function()
    local ctx = require("fixtures/quick_settings_controls")()

    it("uses the plugin's toggle and running state", function()
        local updates = 0
        local touch_menu = {
            item_table = { panel = true },
            _zen_panel_refs = {},
            updateItems = function() updates = updates + 1 end,
        }

        assert.is_true(ctx.State.quick_settings.has("tailscale"))
        assert.is_false(ctx.State.quick_settings.isActive("tailscale"))
        assert.is_true(ctx.State.quick_settings.activate("tailscale", touch_menu))
        assert.is_equal(1, ctx.tailscale.toggle_calls)
        assert.is_true(ctx.State.quick_settings.isActive("tailscale"))
        assert.is_equal(1, updates)
    end)

    it("shows Tailscale as on only while its daemon is connected", function()
        for _i, state in ipairs({ "Stopped", "NoState", "NeedsLogin", "Starting" }) do
            ctx.use_backend_state(state)
            assert.is_false(ctx.State.quick_settings.isActive("tailscale"), state)
        end
        ctx.use_backend_state("Running")
        assert.is_true(ctx.State.quick_settings.isActive("tailscale"))
        ctx.tailscale.running = false
        assert.is_false(ctx.State.quick_settings.isActive("tailscale"))
    end)

    for _i, linked in ipairs({ false, true }) do
        it("waits for Wi-Fi before connecting an idle daemon with linked=" .. tostring(linked), function()
            _G.ZEN_SPEC_PLUGIN.config.quick_settings.tailscale_toggle_wifi = linked
            ctx.use_backend_state("Stopped")
            ctx.NetworkMgr.wifi_on, ctx.NetworkMgr.connected = false, false

            ctx.State.quick_settings.activate("tailscale")
            assert.are.same(linked and { "wifi_on" } or {}, ctx.actions)

            ctx.NetworkMgr.connected = true
            local resume = linked and ctx.NetworkMgr.wifi_on_callback or ctx.NetworkMgr.connected_callback
            resume()
            assert.are.equal("tailscale_on", ctx.actions[#ctx.actions])
        end)
    end

    it("turns linked Wi-Fi off after disconnecting a connected daemon", function()
        _G.ZEN_SPEC_PLUGIN.config.quick_settings.tailscale_toggle_wifi = true
        ctx.use_backend_state("Running")
        ctx.State.quick_settings.activate("tailscale")
        assert.are.same({ "tailscale_off", "wifi_off" }, ctx.actions)
    end)

    it("refreshes the open panel again once Tailscale finishes connecting", function()
        ctx.use_backend_state("Stopped")
        local drawn = {}
        local touch_menu = {
            item_table = { panel = true },
            _zen_panel_refs = {},
            updateItems = function()
                drawn[#drawn + 1] = ctx.State.quick_settings.isActive("tailscale")
            end,
        }
        ctx.State.quick_settings.activate("tailscale", touch_menu)
        assert.are.same({ false }, drawn)
        assert.are.equal(1, #ctx.scheduled)

        ctx.tailscale.state = "Running"
        table.remove(ctx.scheduled)()
        assert.are.same({ false, true }, drawn)

        ctx.State.quick_settings.activate("tailscale", touch_menu)
        assert.are.same({ false, true, false }, drawn)
        assert.are.equal(0, #ctx.scheduled)
    end)

    it("does not poll Tailscale when no panel is open", function()
        ctx.use_backend_state("Stopped")
        ctx.State.quick_settings.activate("tailscale")
        assert.are.same({ "tailscale_on" }, ctx.actions)
        assert.are.equal(0, #ctx.scheduled)
    end)

    it("prompts for Wi-Fi and waits for a connection before starting Tailscale", function()
        ctx.NetworkMgr.wifi_on = false
        ctx.NetworkMgr.connected = false

        assert.is_true(ctx.State.quick_settings.activate("tailscale"))
        assert.are.equal(1, ctx.NetworkMgr.run_when_connected_calls)
        assert.are.equal(0, ctx.tailscale.toggle_calls)

        ctx.NetworkMgr.connected = true
        ctx.NetworkMgr.connected_callback()
        assert.are.same({ "tailscale_on" }, ctx.actions)
    end)

    it("turns Wi-Fi on before and off after Tailscale when linked", function()
        _G.ZEN_SPEC_PLUGIN.config.quick_settings.tailscale_toggle_wifi = true
        ctx.NetworkMgr.wifi_on = false
        ctx.NetworkMgr.connected = false

        ctx.State.quick_settings.activate("tailscale")
        assert.are.same({ "wifi_on" }, ctx.actions)
        assert.are.equal(0, ctx.tailscale.toggle_calls)

        ctx.NetworkMgr.connected = true
        ctx.NetworkMgr.wifi_on_callback()
        assert.are.same({ "wifi_on", "tailscale_on" }, ctx.actions)

        ctx.State.quick_settings.activate("tailscale")
        assert.are.same({ "wifi_on", "tailscale_on", "tailscale_off", "wifi_off" }, ctx.actions)
    end)

    it("refreshes and turns Wi-Fi off when Tailscale ignores the callback", function()
        _G.ZEN_SPEC_PLUGIN.config.quick_settings.tailscale_toggle_wifi = true
        ctx.tailscale.running = true
        ctx.tailscale.onToggleTailscale = function(self)
            ctx.actions[#ctx.actions + 1] = "tailscale_off"
            self.running = false
            return true
        end
        ctx.State.quick_settings.activate("tailscale")
        assert.are.same({ "tailscale_off", "wifi_off" }, ctx.actions)

        local updates = 0
        ctx.NetworkMgr.wifi_on = true
        ctx.NetworkMgr.connected = true
        ctx.State.quick_settings.activate("tailscale", {
            item_table = { panel = true },
            _zen_panel_refs = {},
            updateItems = function() updates = updates + 1 end,
        })
        assert.are.equal(1, updates)
    end)

    it("keeps Wi-Fi on when a signed-out Tailscale daemon connects", function()
        _G.ZEN_SPEC_PLUGIN.config.quick_settings.tailscale_toggle_wifi = true
        ctx.tailscale.running = true
        ctx.tailscale.onToggleTailscale = function()
            ctx.actions[#ctx.actions + 1] = "tailscale_connect"
            return true
        end
        ctx.State.quick_settings.activate("tailscale")
        assert.are.same({ "tailscale_connect" }, ctx.actions)
    end)

    it("turns Wi-Fi off when an older Tailscale daemon is still exiting", function()
        _G.ZEN_SPEC_PLUGIN.config.quick_settings.tailscale_toggle_wifi = true
        ctx.tailscale.running = true
        ctx.tailscale.onToggleTailscale = function(_self, callback)
            ctx.actions[#ctx.actions + 1] = "tailscale_off"
            callback()
        end
        ctx.State.quick_settings.activate("tailscale")
        assert.are.same({ "tailscale_off", "wifi_off" }, ctx.actions)
    end)

    it("offers the off-by-default linked Wi-Fi setting without a hold action", function()
        local items = ctx.State.quick_settings.getSettingsItems("tailscale")
        assert.are.equal("Toggle Wi-Fi with Tailscale", items[1].text)
        assert.is_false(items[1].checked_func())

        items[1].callback()
        assert.is_true(items[1].checked_func())
        assert.are.equal(1, ctx.save_calls)
        assert.is_false(ctx.State.quick_settings.hold("tailscale"))
    end)

    it("lists ZenPM only when installed and opens it after closing the menu", function()
        local controls = ctx.State.quick_settings
        local config = _G.ZEN_SPEC_PLUGIN.config
        config._meta = { installed_plugins = {} }
        assert.is_false(controls.has("zenpm"))
        assert.is_false(controls.activate("zenpm"))

        config._meta.installed_plugins.zenpm = true
        local zenpm_item
        for _i, item in ipairs(controls.getItems()) do
            if item.id == "zenpm" then zenpm_item = item end
        end
        assert.is_table(zenpm_item)
        assert.are.equal("ZenPM", zenpm_item.label)
        assert.are.equal("zenpm", zenpm_item.icon)
        assert.is_false(config.quick_settings.show_buttons.zenpm)

        local closes = 0
        local opens = 0
        require("ui/uimanager").broadcastEvent = function(_self, event)
            assert.are.equal("OpenZenPM", event.name)
            assert.are.equal(opens + 1, closes)
            opens = opens + 1
        end
        for _i, module_name in ipairs({ "apps/filemanager/filemanager", "apps/reader/readerui" }) do
            require(module_name).instance = {}
            assert.is_true(controls.activate("zenpm", {
                closeMenu = function() closes = closes + 1 end,
            }))
        end
        assert.are.equal(2, opens)
    end)

    it("lists and toggles ZenFM without closing the menu", function()
        local closes = 0
        local updates = 0
        local touch_menu = {
            closeMenu = function() closes = closes + 1 end,
            updateItems = function() updates = updates + 1 end,
            item_table = { panel = true },
        }
        local zenfm_item
        for _i, item in ipairs(ctx.State.quick_settings.getItems()) do
            if item.id == "zenfm" then zenfm_item = item end
        end

        assert.is_table(zenfm_item)
        assert.are.equal("zenfm", zenfm_item.icon)
        assert.is_false(ctx.State.quick_settings.isActive("zenfm"))
        assert.is_true(ctx.State.quick_settings.activate("zenfm", touch_menu))
        assert.are.equal(0, closes)
        assert.are.equal(1, ctx.zenfm.toggle_calls)
        assert.are.equal(touch_menu, ctx.zenfm.touch_menu)
        assert.are.equal(1, updates)
        assert.is_true(ctx.State.quick_settings.isActive("zenfm"))
    end)

    it("lists ZenFM based on plugin presence without requiring its daemon API", function()
        package.loaded["pluginloader"].loaded_plugins.zenfm = {}

        local found = false
        for _i, item in ipairs(ctx.State.quick_settings.getItems()) do
            if item.id == "zenfm" then found = true end
        end

        assert.is_true(found)
    end)

    it("uses the startup plugin directory list for visibility", function()
        _G.ZEN_SPEC_PLUGIN.config._meta = {
            installed_plugins = { localsend = true },
        }

        assert.is_true(ctx.State.quick_settings.has("localsend"))
        assert.is_false(ctx.State.quick_settings.has("notion"))
    end)

    it("shows and dispatches Airplane mode only when its plugin is installed", function()
        _G.ZEN_SPEC_PLUGIN.config._meta = { installed_plugins = {} }
        assert.is_false(ctx.State.quick_settings.has("airplanemode"))

        _G.ZEN_SPEC_PLUGIN.config._meta.installed_plugins.airplanemode = true
        local closes = 0
        local toggle
        require("ui/uimanager").nextTick = function(_self, callback) toggle = callback end
        assert.is_true(ctx.State.quick_settings.activate("airplanemode", {
            closeMenu = function() closes = closes + 1 end,
            updateItems = function() end,
            item_table = { panel = true },
        }))

        assert.are.equal(1, closes)
        assert.are.same({}, ctx.dispatched_actions)
        toggle()
        assert.are.same({ { airplanemode_toggle = true } }, ctx.dispatched_actions)
    end)

    it("reads the current Airplane mode state on every refresh", function()
        local flight = {
            active = true,
            getFlightStatus = function(self) return self.active end,
        }
        ZenSpec.replace("utils/flight_utilities", flight)

        assert.is_true(ctx.State.quick_settings.isActive("airplanemode"))
        flight.active = false
        assert.is_false(ctx.State.quick_settings.isActive("airplanemode"))
        flight.active = true
        assert.is_true(ctx.State.quick_settings.isActive("airplanemode"))
    end)

    it("reads the legacy Airplane mode state from the reader plugin", function()
        local airplane = {
            active = true,
            getStatus = function(self) return self.active end,
        }
        require("apps/reader/readerui").instance = { airplanemode = airplane }

        assert.is_true(ctx.State.quick_settings.isActive("airplanemode"))
        airplane.active = false
        assert.is_false(ctx.State.quick_settings.isActive("airplanemode"))
    end)

    it("handles unavailable or failing Airplane mode status APIs", function()
        assert.is_false(ctx.State.quick_settings.isActive("airplanemode"))
        ZenSpec.replace("utils/flight_utilities", {
            getFlightStatus = function() error("settings unavailable") end,
        })
        assert.is_false(ctx.State.quick_settings.isActive("airplanemode"))
    end)

    it("opens ZenFM settings on hold with a toggle and timeout submenu", function()
        local closes = 0
        local touch_menu = {
            closeMenu = function() closes = closes + 1 end,
        }

        assert.is_true(ctx.State.quick_settings.hold("zenfm", touch_menu))
        assert.are.equal(1, closes)
        assert.are.equal("ZenFM", ctx.hosted_menu.title)
        assert.is_false(ctx.hosted_menu.back_visible)

        local timeout = ctx.hosted_menu.item_table[1]
        assert.is_function(timeout.checked_func)
        assert.is_function(timeout.callback)
        assert.is_nil(timeout.sub_item_table)
        assert.is_function(timeout.sub_item_table_func)

        timeout.callback()
        assert.is_true(ctx.zenfm.timeout_enabled)
        assert.are.same({}, timeout.sub_item_table_func())
        assert.are.equal(1, ctx.zenfm.timeout_dialog_calls)
    end)

    it("closes the menu before toggling Zen mode", function()
        local calls = {}
        _G.ZEN_SPEC_PLUGIN.onToggleZenMode = function()
            calls[#calls + 1] = "toggle"
        end
        local touch_menu = {
            closeMenu = function() calls[#calls + 1] = "close" end,
            updateItems = function() end,
            item_table = { panel = true },
        }

        assert.is_true(ctx.State.quick_settings.activate("zen", touch_menu))
        assert.are.same({ "close", "toggle" }, calls)
    end)
end)
