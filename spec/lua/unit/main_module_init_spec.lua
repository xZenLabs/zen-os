-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

describe("ZenOS module initialization", function()
    local function noop() end

    -- main.lua with its boot step and lifecycle over stubbed modules; anything not listed loads as an empty table.
    local function load_main(modules, env)
        env = env or {}
        local function run(path)
            local chunk = assert(loadfile(ZenSpec.root .. "/" .. path))
            return setfenv(chunk, env)()
        end
        env._G = { __zen_ui_uimgr_guard = true }
        env.require = function(name)
            if name == "common/core/plugin_root" then return ZenSpec.root end
            if name == "fontlist" then return false end
            if name == "common/core/boot" then return run("common/core/boot.lua") end
            if name == "modules/lifecycle" then return run("modules/lifecycle.lua") end
            return modules[name] or {}
        end
        setmetatable(env, { __index = _G })
        return run("main.lua")
    end

    it("hands the manifest and the plugin to the loader", function()
        local calls, warnings = {}, {}
        local manifest = { { id = "feature", file = "feature-module" } }
        local battery_changes, rescans = 0, 0
        local wifi_changes, update_rechecks = 0, 0
        local icons_initialized, update_icon_resolved = false, false
        local providers, registered = {}, nil
        local modules = {
            ["common/device/battery_stats"] = {
                bluetoothChanged = function() battery_changes = battery_changes + 1 end,
                wifiChanged = function() wifi_changes = wifi_changes + 1 end,
            },
            ["modules/settings/zen_updater"] = {
                on_network_connected = function() update_rechecks = update_rechecks + 1 end,
            },
            ["common/device/hid_keys"] = { rescanSoon = function() rescans = rescans + 1 end },
            ["common/core/brand_migration"] = { detectStartup = function() return {} end },
            ["common/core/module_searcher"] = { install = noop },
            ["modules/library/integrations/incompatible_plugins_check"] = { apply = function() return false end },
            ["common/core/zen_logger"] = { new = function() return {
                info = noop, perf = noop, warn = function(...) warnings[#warnings + 1] = { ... } end,
            } end },
            ["common/core/i18n"] = { install = noop },
            ["common/core/recovery"] = { startBoot = noop },
            ["common/ui/status_bar_registry"] = { install = noop },
            ["common/core/plugin_api"] = { install = noop },
            ["ui/widget/container/widgetcontainer"] = { extend = function(_self, spec) return spec end },
            ["config/manager"] = { load = function() return {} end, register = noop },
            ["modules/providers"] = providers,
            ["common/core/optional_provider"] = { register = function(map) registered = map end },
            ["modules/manifest"] = manifest,
            ["common/core/loader"] = { boot = function(...) calls[#calls + 1] = { ... } end },
            ["modules/library/home/components/registry"] = {
                install = function() assert.is_true(icons_initialized) end,
            },
            ["common/ui/icons/icon_packs"] = { initialize = function() icons_initialized = true end },
            ["common/ui/glyph_icons"] = { install = noop },
            ["common/ui/icons/icon_utils"] = {
                pluginDir = function() return ZenSpec.root .. "/icons/" end,
                overrideIcons = noop,
                resolveIcon = function(dir, name)
                    assert.is_true(icons_initialized)
                    assert.equals(ZenSpec.root .. "/icons/", dir)
                    assert.equals("zen_ui_update", name)
                    update_icon_resolved = true
                    return "/icons/zen/selected/zen_ui_update.svg"
                end,
            },
            ["common/core/dispatch"] = { install = noop },
        }
        local plugin = load_main(modules)
        assert.equals(providers, registered)
        plugin:onBluetoothStateChanged()
        assert.equals(1, battery_changes)
        assert.equals(1, rescans)
        -- One handler feeds both the battery curve and the updater's skipped check.
        plugin:onNetworkConnected()
        assert.same({ 1, 1 }, { wifi_changes, update_rechecks })
        plugin._zenos_brand_inert = true
        plugin:onBluetoothStateChanged()
        plugin:onNetworkConnected()
        assert.equals(1, battery_changes)
        assert.equals(1, rescans)
        assert.same({ 1, 1 }, { wifi_changes, update_rechecks })
        plugin._zenos_brand_inert = nil
        assert.is_true(update_icon_resolved)
        plugin.config = {}
        plugin:_initModules()

        assert.same({ { manifest, plugin } }, calls)
        assert.equals(0, #warnings)
    end)

    it("undoes the Kindle HID system changes with the plugin settings, after its files are gone", function()
        local purged, torn_down, deleted = false, 0, 0
        local function loaded(module)
            return setmetatable(module, { __index = function() return noop end })
        end
        local stubs = setmetatable({
            ["common/core/brand_migration"] = {
                detectStartup = function() return {} end,
                deletePluginSettings = function() deleted = deleted + 1 end,
            },
            ["ui/widget/container/widgetcontainer"] = { extend = function(_self, spec) return spec end },
            ["config/manager"] = { load = function() return {} end, register = noop },
            ["modules/interface/bluetooth/adapters/kindle_hid"] = {
                teardown = function() torn_down = torn_down + 1; return true end,
            },
        }, { __index = function(_stubs, name)
            assert.is_false(purged, "required after the plugin was deleted: " .. name)
            return loaded({ new = function() return loaded({}) end })
        end })
        local plugin = load_main(stubs, { G_reader_settings = { readSetting = noop } })
        -- KOReader deletes the plugin before the hook: a late require would find nothing.
        for name in pairs(stubs) do stubs[name] = nil end
        purged = true
        assert.is_true(plugin:deletePluginSettings())
        assert.same({ 1, 1 }, { torn_down, deleted })
    end)
end)
