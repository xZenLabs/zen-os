-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Shared setup for the quick settings plugin controls specs; each part file calls it inside its describe.
return function()
    setfenv(1, getfenv(2)) -- the calling spec's busted globals: before_each, assert, spy
    local ctx = {}
    ctx.State = require("common/core/state")

    ctx.module_names = {
        "ffi/blitbuffer",
        "ffi/util",
        "ui/widget/container/centercontainer",
        "device",
        "ui/event",
        "ui/font",
        "ui/widget/container/framecontainer",
        "ui/geometry",
        "ui/gesturerange",
        "ui/widget/container/inputcontainer",
        "ui/widget/horizontalgroup",
        "ui/widget/horizontalspan",
        "ui/widget/iconwidget",
        "ui/network/manager",
        "ui/widget/confirmbox",
        "ui/widget/textwidget",
        "ui/uimanager",
        "common/ui/fonts/library_font",
        "ui/widget/verticalgroup",
        "ui/widget/verticalspan",
        "common/core/utils", "common/ui/icons/icon_utils", "common/ui/badges",
        "common/core/shutdown",
        "common/core/restart",
        "common/core/shared_state",
        "common/ui/settings_transition",
        "common/reader/library_navigation",
        "modules/interface/touch_menu/button_label_width",
        "common/ui/button_feedback",
        "common/ui/zen_button",
        "modules/interface/bluetooth/bluetooth",
        "modules/interface/quick_settings/brightness_slider",
        "modules/interface/quick_settings/warmth_slider",
        "gettext",
        "dispatcher",
        "common/core/dispatch",
        "common/ui/nav_button_model",
        "modules/interface/app_launcher/plugin_scan",
        "modules/interface/app_launcher/action_filter",
        "modules/interface/app_launcher/model",
        "modules/interface/reader_controls/book_info_card",
        "modules/interface/app_launcher/book_switcher_page",
        "modules/interface/app_launcher/page_plan",
        "modules/interface/app_launcher/menu_host",
        "modules/interface/app_launcher",
        "modules/settings/battery_stats_menu",
        "modules/settings/page",
        "common/core/plugin_root",
        "modules/interface/touch_menu/panel",
        "ui/widget/touchmenu",
        "apps/filemanager/filemanagermenu",
        "apps/reader/modules/readermenu",
        "apps/filemanager/filemanager",
        "apps/reader/readerui",
        "pluginloader",
        "utils/flight_utilities",
        "ui/widget/buttondialog",
        "common/ui/library_button_font",
    }

    ctx.apply_launcher = function(plugin)
        ZenSpec.replace("ui/widget/container/inputcontainer", {
            extend = function(_self, definition)
                definition.new = function(class, values)
                    return setmetatable(require("ui/widget/container/centercontainer"):new(values), { __index = class })
                end
                return definition
            end,
        })
        for _i, name in ipairs({
            "ui/gesturerange", "common/ui/zen_button",
            "modules/interface/app_launcher/action_filter", "modules/interface/app_launcher/model",
        }) do
            ZenSpec.replace(name, {})
        end
        ZenSpec.unload("modules/interface/reader_controls/book_info_card")
        ZenSpec.unload("modules/interface/app_launcher/book_switcher_page")
        ZenSpec.unload("modules/interface/app_launcher/page_plan")
        ZenSpec.unload("modules/interface/app_launcher")
        ZenSpec.applyFeature("modules/interface/app_launcher", plugin)
    end

    before_each(function()
        ctx.original_modules = {}
        for _i, name in ipairs(ctx.module_names) do
            ctx.original_modules[name] = package.loaded[name]
        end
        ctx.original_plugin = rawget(_G, "ZEN_SPEC_PLUGIN")
        ctx.original_quick_settings = ctx.State.quick_settings
        ctx.original_open_launcher = ctx.State.open_app_launcher
        ctx.original_launcher_preview = ctx.State.build_app_launcher_preview
        ctx.State.open_app_launcher = nil
        ctx.actions = {}
        ctx.dispatched_actions = {}
        ctx.launcher_apply_calls = 0
        ctx.launcher_apply_plugin = nil
        ctx.launcher_opens = 0
        ctx.settings_shows = 0
        ctx.save_calls = 0
        ctx.slider_options = nil
        ctx.library_open = nil
        ctx.default_tab_icon = "library"

        local no_op = {}
        local function widget_class()
            local class = {}
            function class:new(values)
                local widget = values or {}
                function widget:getSize()
                    local dimen = self.dimen or {}
                    return {
                        w = self.width or dimen.w or 64,
                        h = self.height or dimen.h or 64,
                    }
                end
                function widget:_render() end
                return widget
            end
            return class
        end
        local Widget = widget_class()
        ZenSpec.replace("ffi/blitbuffer", no_op)
        ZenSpec.replace("ffi/util", { template = function(text) return text end, strcoll = function(a, b) return a < b end })
        ZenSpec.replace("ui/widget/container/centercontainer", Widget)
        ZenSpec.fake("device", {
            screen = {
                DEVICE_ROTATED_UPRIGHT = 0,
                DEVICE_ROTATED_CLOCKWISE = 1,
                DEVICE_ROTATED_UPSIDE_DOWN = 2,
                DEVICE_ROTATED_COUNTER_CLOCKWISE = 3,
            },
            hasGSensor = function() return true end,
            getPowerDevice = function() end,
        })
        ZenSpec.replace("ui/event", { new = function(_self, name, ...) return { name = name, args = { ... } } end })
        ZenSpec.replace("ui/font", { sizemap = { xx_smallinfofont = 18, ffont = 24 } })
        ZenSpec.replace("ui/widget/container/framecontainer", Widget)
        ZenSpec.replace("ui/geometry", Widget)
        ZenSpec.replace("ui/widget/horizontalgroup", Widget)
        ZenSpec.replace("ui/widget/horizontalspan", Widget)
        ZenSpec.replace("ui/widget/iconwidget", Widget)
        ctx.NetworkMgr = {
            wifi_on = true,
            connected = true,
            run_when_connected_calls = 0,
            toggle_on_calls = 0,
            toggle_off_calls = 0,
            isWifiOn = function(self) return self.wifi_on end,
            isConnected = function(self) return self.connected end,
            runWhenConnected = function(self, callback)
                self.run_when_connected_calls = self.run_when_connected_calls + 1
                self.connected_callback = callback
            end,
            toggleWifiOn = function(self, callback)
                self.toggle_on_calls = self.toggle_on_calls + 1
                self.wifi_on = true
                self.wifi_on_callback = callback
                ctx.actions[#ctx.actions + 1] = "wifi_on"
            end,
            toggleWifiOff = function(self, callback)
                self.toggle_off_calls = self.toggle_off_calls + 1
                self.wifi_on = false
                self.connected = false
                ctx.actions[#ctx.actions + 1] = "wifi_off"
                if callback then callback() end
            end,
        }
        ZenSpec.replace("ui/network/manager", ctx.NetworkMgr)
        ZenSpec.replace("ui/widget/confirmbox", no_op)
        ZenSpec.replace("ui/widget/textwidget", Widget)
        ctx.scheduled = {}
        ZenSpec.fake("ui/uimanager", {
            nextTick = function(_self, callback) callback() end,
            scheduleIn = function(_self, _delay, callback) ctx.scheduled[#ctx.scheduled + 1] = callback end,
            unschedule = function(_self, callback)
                for index = #ctx.scheduled, 1, -1 do
                    if ctx.scheduled[index] == callback then table.remove(ctx.scheduled, index) end
                end
            end,
        })
        ZenSpec.replace("common/ui/button_feedback", { flash = function() end })
        ZenSpec.replace("common/ui/fonts/library_font", {
            getFace = function() return {} end,
        })
        ZenSpec.replace("ui/widget/verticalgroup", Widget)
        ZenSpec.replace("ui/widget/verticalspan", Widget)
        ZenSpec.replace("common/core/utils", {
            controlReplacesMenuTab = assert(loadfile(ZenSpec.root .. "/common/core/utils.lua"))().controlReplacesMenuTab,
            deepcopy = function(value)
                if type(value) ~= "table" then return value end
                local copy = {}
                for key, item in pairs(value) do copy[key] = item end
                return copy
            end,
        })
        ZenSpec.replace("common/ui/icons/icon_utils", {
            resolveLocalIcon = function(icons_dir, name)
                return icons_dir .. name .. ".svg"
            end,
            resolveIcon = function(icons_dir, name)
                return icons_dir .. name .. ".svg"
            end,
            iconOpticalScale = function() return 1 end,
            getIconPickerList = function() return {} end,
        })
        ZenSpec.replace("common/core/shutdown", no_op)
        ZenSpec.replace("common/core/restart", no_op)
        ZenSpec.replace("common/core/shared_state", { get = function() end })
        ZenSpec.replace("common/ui/settings_transition", { close = function() end })
        ZenSpec.replace("common/reader/library_navigation", {
            defaultTabIcon = function() return ctx.default_tab_icon end,
            openDefault = function(ui, plugin, close_menu)
                ctx.library_open = { ui = ui, plugin = plugin }
                close_menu()
            end,
        })
        ZenSpec.replace("modules/interface/touch_menu/button_label_width", {
            equalCellWidth = function(width, count) return width / count end,
            maxWidth = function(width) return width end,
            SIDE_PADDING = 0,
        })
        ZenSpec.replace("modules/interface/bluetooth/bluetooth", {
            isAvailable = function() return false end,
        })
        ZenSpec.replace("modules/interface/quick_settings/brightness_slider", function(_menu, opts)
            ctx.slider_options = opts
        end)
        ZenSpec.replace("modules/interface/quick_settings/warmth_slider", function() end)
        ZenSpec.fake("gettext")
        ZenSpec.replace("dispatcher", {
            execute = function(_self, action)
                ctx.dispatched_actions[#ctx.dispatched_actions + 1] = action
            end,
        })
        ZenSpec.replace("common/core/dispatch", no_op)
        ctx.destination_entries = {}
        ctx.hosted_menu = nil
        ZenSpec.replace("common/ui/nav_button_model", {
            label = function(_controls, entry) return entry.label end,
            execute = function(entry)
                ctx.destination_entries[#ctx.destination_entries + 1] = entry
                return true
            end,
        })
        ZenSpec.replace("modules/interface/app_launcher/plugin_scan", { quickRSS = function() end })
        ZenSpec.replace("modules/interface/app_launcher/menu_host", {
            show = function(options) ctx.hosted_menu = options end,
        })
        ZenSpec.replace("modules/interface/app_launcher", { apply = function(plugin)
            ctx.launcher_apply_calls = ctx.launcher_apply_calls + 1
            ctx.launcher_apply_plugin = plugin
            ctx.State.open_app_launcher = function(touch_menu)
                ctx.launcher_opens = ctx.launcher_opens + 1
                touch_menu.opened_launcher = true
                return true
            end
        end })
        ZenSpec.replace("modules/settings/page", {
            show = function(plugin)
                assert.are.equal(_G.ZEN_SPEC_PLUGIN, plugin)
                ctx.settings_shows = ctx.settings_shows + 1
            end,
        })
        ZenSpec.replace("common/core/plugin_root", "/tmp/zen-ui")
        ZenSpec.replace("modules/interface/touch_menu/panel", {
            install = function() end,
            showsTabBar = function() return true end,
        })
        ZenSpec.replace("ui/widget/touchmenu", {
            init = function() end,
            switchMenuTab = function() end,
        })
        ctx.FileManagerMenu = {
            setUpdateItemTable = function(self) self.tab_item_table = {} end,
        }
        ZenSpec.replace("apps/filemanager/filemanagermenu", ctx.FileManagerMenu)
        ZenSpec.replace("apps/reader/modules/readermenu", { setUpdateItemTable = function() end })
        ZenSpec.replace("apps/filemanager/filemanager", {})
        ZenSpec.replace("apps/reader/readerui", {})

        ctx.tailscale = {
            running = false,
            toggle_calls = 0,
            isRunning = function(self) return self.running end,
            onToggleTailscale = function(self, callback)
                self.toggle_calls = self.toggle_calls + 1
                ctx.actions[#ctx.actions + 1] = self.running and "tailscale_off" or "tailscale_on"
                self.running = not self.running
                callback()
            end,
        }
        ctx.zenfm = {
            running = false,
            toggle_calls = 0,
            daemon = {
                is_android = function() return false end,
                status = function() return ctx.zenfm.running end,
            },
            onToggleZenFM = function(self, touch_menu)
                self.toggle_calls = self.toggle_calls + 1
                self.touch_menu = touch_menu
                self.running = not self.running
            end,
            settings_menu = function(self)
                return {{
                    text_func = function()
                        return "Inactivity timeout: " .. tostring(self.timeout_minutes or 30) .. " min"
                    end,
                    checked_func = function() return self.timeout_enabled == true end,
                    checkmark_callback = function()
                        self.timeout_enabled = not self.timeout_enabled
                    end,
                    callback = function() self.timeout_dialog_calls = (self.timeout_dialog_calls or 0) + 1 end,
                }}
            end,
        }
        ZenSpec.replace("pluginloader", {
            loaded_plugins = { tailscale = ctx.tailscale, zenfm = ctx.zenfm },
        })
        ZenSpec.replace("utils/flight_utilities", nil)

        _G.ZEN_SPEC_PLUGIN = {
            config = {
                features = { quick_settings = true },
                quick_settings = {
                    layout_version = 2,
                    button_order = { "tailscale" },
                    show_buttons = { tailscale = true, zenfm = false },
                    custom_buttons = {},
                    next_custom_id = 0,
                },
            },
            saveConfig = function() ctx.save_calls = ctx.save_calls + 1 end,
        }
        ZenSpec.unload("modules/interface/quick_settings")
        ZenSpec.applyFeature("modules/interface/quick_settings")
    end)

    after_each(function()
        for _i, name in ipairs(ctx.module_names) do
            package.loaded[name] = ctx.original_modules[name]
        end
        ZenSpec.unload("modules/interface/quick_settings")
        _G.ZEN_SPEC_PLUGIN = ctx.original_plugin
        ctx.State.quick_settings = ctx.original_quick_settings
        ctx.State.open_app_launcher = ctx.original_open_launcher
        ctx.State.build_app_launcher_preview = ctx.original_launcher_preview
    end)

    -- Plugin 1.5+: the daemon outlives the connection and the toggle follows its backend state.
    ctx.use_backend_state = function(state)
        ctx.tailscale.running = true
        ctx.tailscale.state = state
        ctx.tailscale.getCachedBackendState = function(self) return self.state end
        ctx.tailscale.onToggleTailscale = function(self)
            local connected = self.state == "Running"
            ctx.actions[#ctx.actions + 1] = connected and "tailscale_off" or "tailscale_on"
            self.running = not connected
            self.state = not connected and "Starting" or nil
            return true
        end
    end
    return ctx
end
