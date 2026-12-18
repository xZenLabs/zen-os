describe("quick settings plugin controls", function()
    local original_modules
    local original_plugin
    local original_quick_settings
    local original_open_launcher
    local original_launcher_preview
    local tailscale
    local scheduled
    local zenfm
    local destination_entries
    local hosted_menu
    local FileManagerMenu
    local NetworkMgr
    local actions
    local dispatched_actions
    local launcher_apply_calls
    local launcher_apply_plugin
    local launcher_opens
    local settings_shows
    local save_calls
    local slider_options
    local library_open
    local default_tab_icon

    local module_names = {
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
        "common/core/utils",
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

    local function apply_launcher(plugin)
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
        original_modules = {}
        for _i, name in ipairs(module_names) do
            original_modules[name] = package.loaded[name]
        end
        original_plugin = rawget(_G, "__ZEN_UI_PLUGIN")
        original_quick_settings = rawget(_G, "__ZEN_UI_QUICK_SETTINGS")
        original_open_launcher = rawget(_G, "__ZEN_UI_OPEN_APP_LAUNCHER")
        original_launcher_preview = rawget(_G, "__ZEN_UI_BUILD_APP_LAUNCHER_PREVIEW")
        _G.__ZEN_UI_OPEN_APP_LAUNCHER = nil
        actions = {}
        dispatched_actions = {}
        launcher_apply_calls = 0
        launcher_apply_plugin = nil
        launcher_opens = 0
        settings_shows = 0
        save_calls = 0
        slider_options = nil
        library_open = nil
        default_tab_icon = "library"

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
        ZenSpec.replace("device", {
            screen = {
                scaleBySize = function(_self, value) return value end,
                DEVICE_ROTATED_UPRIGHT = 0, DEVICE_ROTATED_CLOCKWISE = 1,
                DEVICE_ROTATED_UPSIDE_DOWN = 2, DEVICE_ROTATED_COUNTER_CLOCKWISE = 3,
            },
            hasFrontlight = function() return false end,
            hasNaturalLight = function() return false end,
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
        NetworkMgr = {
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
                actions[#actions + 1] = "wifi_on"
            end,
            toggleWifiOff = function(self, callback)
                self.toggle_off_calls = self.toggle_off_calls + 1
                self.wifi_on = false
                self.connected = false
                actions[#actions + 1] = "wifi_off"
                if callback then callback() end
            end,
        }
        ZenSpec.replace("ui/network/manager", NetworkMgr)
        ZenSpec.replace("ui/widget/confirmbox", no_op)
        ZenSpec.replace("ui/widget/textwidget", Widget)
        scheduled = {}
        ZenSpec.replace("ui/uimanager", {
            broadcastEvent = function() end,
            nextTick = function(_self, callback) callback() end,
            scheduleIn = function(_self, _delay, callback) scheduled[#scheduled + 1] = callback end,
            unschedule = function(_self, callback)
                for index = #scheduled, 1, -1 do
                    if scheduled[index] == callback then table.remove(scheduled, index) end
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
            defaultTabIcon = function() return default_tab_icon end,
            openDefault = function(ui, plugin, close_menu)
                library_open = { ui = ui, plugin = plugin }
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
            slider_options = opts
        end)
        ZenSpec.replace("modules/interface/quick_settings/warmth_slider", function() end)
        ZenSpec.replace("gettext", function(text) return text end)
        ZenSpec.replace("dispatcher", {
            execute = function(_self, action)
                dispatched_actions[#dispatched_actions + 1] = action
            end,
        })
        ZenSpec.replace("common/core/dispatch", no_op)
        destination_entries = {}
        hosted_menu = nil
        ZenSpec.replace("common/ui/nav_button_model", {
            label = function(_controls, entry) return entry.label end,
            execute = function(entry)
                destination_entries[#destination_entries + 1] = entry
                return true
            end,
        })
        ZenSpec.replace("modules/interface/app_launcher/plugin_scan", no_op)
        ZenSpec.replace("modules/interface/app_launcher/menu_host", {
            show = function(options) hosted_menu = options end,
        })
        ZenSpec.replace("modules/interface/app_launcher", { apply = function(plugin)
            launcher_apply_calls = launcher_apply_calls + 1
            launcher_apply_plugin = plugin
            _G.__ZEN_UI_OPEN_APP_LAUNCHER = function(touch_menu)
                launcher_opens = launcher_opens + 1
                touch_menu.opened_launcher = true
                return true
            end
        end })
        ZenSpec.replace("modules/settings/page", {
            show = function(plugin)
                assert.are.equal(_G.__ZEN_UI_PLUGIN, plugin)
                settings_shows = settings_shows + 1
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
        FileManagerMenu = {
            setUpdateItemTable = function(self) self.tab_item_table = {} end,
        }
        ZenSpec.replace("apps/filemanager/filemanagermenu", FileManagerMenu)
        ZenSpec.replace("apps/reader/modules/readermenu", { setUpdateItemTable = function() end })
        ZenSpec.replace("apps/filemanager/filemanager", {})
        ZenSpec.replace("apps/reader/readerui", {})

        tailscale = {
            running = false,
            toggle_calls = 0,
            isRunning = function(self) return self.running end,
            onToggleTailscale = function(self, callback)
                self.toggle_calls = self.toggle_calls + 1
                actions[#actions + 1] = self.running and "tailscale_off" or "tailscale_on"
                self.running = not self.running
                callback()
            end,
        }
        zenfm = {
            running = false,
            toggle_calls = 0,
            daemon = {
                is_android = function() return false end,
                status = function() return zenfm.running end,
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
            loaded_plugins = { tailscale = tailscale, zenfm = zenfm },
        })
        ZenSpec.replace("utils/flight_utilities", nil)

        _G.__ZEN_UI_PLUGIN = {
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
            saveConfig = function() save_calls = save_calls + 1 end,
        }
        ZenSpec.unload("modules/interface/quick_settings")
        ZenSpec.applyFeature("modules/interface/quick_settings")
    end)

    after_each(function()
        for _i, name in ipairs(module_names) do
            package.loaded[name] = original_modules[name]
        end
        ZenSpec.unload("modules/interface/quick_settings")
        _G.__ZEN_UI_PLUGIN = original_plugin
        _G.__ZEN_UI_QUICK_SETTINGS = original_quick_settings
        _G.__ZEN_UI_OPEN_APP_LAUNCHER = original_open_launcher
        _G.__ZEN_UI_BUILD_APP_LAUNCHER_PREVIEW = original_launcher_preview
    end)

    -- Plugin 1.5+: the daemon outlives the connection and the toggle follows its backend state.
    local function use_backend_state(state)
        tailscale.running = true
        tailscale.state = state
        tailscale.getCachedBackendState = function(self) return self.state end
        tailscale.onToggleTailscale = function(self)
            local connected = self.state == "Running"
            actions[#actions + 1] = connected and "tailscale_off" or "tailscale_on"
            self.running = not connected
            self.state = not connected and "Starting" or nil
            return true
        end
    end

    it("uses the plugin's toggle and running state", function()
        local updates = 0
        local touch_menu = {
            item_table = { panel = true },
            _zen_panel_refs = {},
            updateItems = function() updates = updates + 1 end,
        }

        assert.is_true(_G.__ZEN_UI_QUICK_SETTINGS.has("tailscale"))
        assert.is_false(_G.__ZEN_UI_QUICK_SETTINGS.isActive("tailscale"))
        assert.is_true(_G.__ZEN_UI_QUICK_SETTINGS.activate("tailscale", touch_menu))
        assert.is_equal(1, tailscale.toggle_calls)
        assert.is_true(_G.__ZEN_UI_QUICK_SETTINGS.isActive("tailscale"))
        assert.is_equal(1, updates)
    end)

    it("shows Tailscale as on only while its daemon is connected", function()
        for _i, state in ipairs({ "Stopped", "NoState", "NeedsLogin", "Starting" }) do
            use_backend_state(state)
            assert.is_false(_G.__ZEN_UI_QUICK_SETTINGS.isActive("tailscale"), state)
        end
        use_backend_state("Running")
        assert.is_true(_G.__ZEN_UI_QUICK_SETTINGS.isActive("tailscale"))
        tailscale.running = false
        assert.is_false(_G.__ZEN_UI_QUICK_SETTINGS.isActive("tailscale"))
    end)

    for _i, linked in ipairs({ false, true }) do
        it("waits for Wi-Fi before connecting an idle daemon with linked=" .. tostring(linked), function()
            _G.__ZEN_UI_PLUGIN.config.quick_settings.tailscale_toggle_wifi = linked
            use_backend_state("Stopped")
            NetworkMgr.wifi_on, NetworkMgr.connected = false, false

            _G.__ZEN_UI_QUICK_SETTINGS.activate("tailscale")
            assert.are.same(linked and { "wifi_on" } or {}, actions)

            NetworkMgr.connected = true
            local resume = linked and NetworkMgr.wifi_on_callback or NetworkMgr.connected_callback
            resume()
            assert.are.equal("tailscale_on", actions[#actions])
        end)
    end

    it("turns linked Wi-Fi off after disconnecting a connected daemon", function()
        _G.__ZEN_UI_PLUGIN.config.quick_settings.tailscale_toggle_wifi = true
        use_backend_state("Running")
        _G.__ZEN_UI_QUICK_SETTINGS.activate("tailscale")
        assert.are.same({ "tailscale_off", "wifi_off" }, actions)
    end)

    it("refreshes the open panel again once Tailscale finishes connecting", function()
        use_backend_state("Stopped")
        local drawn = {}
        local touch_menu = {
            item_table = { panel = true },
            _zen_panel_refs = {},
            updateItems = function()
                drawn[#drawn + 1] = _G.__ZEN_UI_QUICK_SETTINGS.isActive("tailscale")
            end,
        }
        _G.__ZEN_UI_QUICK_SETTINGS.activate("tailscale", touch_menu)
        assert.are.same({ false }, drawn)
        assert.are.equal(1, #scheduled)

        tailscale.state = "Running"
        table.remove(scheduled)()
        assert.are.same({ false, true }, drawn)

        _G.__ZEN_UI_QUICK_SETTINGS.activate("tailscale", touch_menu)
        assert.are.same({ false, true, false }, drawn)
        assert.are.equal(0, #scheduled)
    end)

    it("does not poll Tailscale when no panel is open", function()
        use_backend_state("Stopped")
        _G.__ZEN_UI_QUICK_SETTINGS.activate("tailscale")
        assert.are.same({ "tailscale_on" }, actions)
        assert.are.equal(0, #scheduled)
    end)

    it("prompts for Wi-Fi and waits for a connection before starting Tailscale", function()
        NetworkMgr.wifi_on = false
        NetworkMgr.connected = false

        assert.is_true(_G.__ZEN_UI_QUICK_SETTINGS.activate("tailscale"))
        assert.are.equal(1, NetworkMgr.run_when_connected_calls)
        assert.are.equal(0, tailscale.toggle_calls)

        NetworkMgr.connected = true
        NetworkMgr.connected_callback()
        assert.are.same({ "tailscale_on" }, actions)
    end)

    it("turns Wi-Fi on before and off after Tailscale when linked", function()
        _G.__ZEN_UI_PLUGIN.config.quick_settings.tailscale_toggle_wifi = true
        NetworkMgr.wifi_on = false
        NetworkMgr.connected = false

        _G.__ZEN_UI_QUICK_SETTINGS.activate("tailscale")
        assert.are.same({ "wifi_on" }, actions)
        assert.are.equal(0, tailscale.toggle_calls)

        NetworkMgr.connected = true
        NetworkMgr.wifi_on_callback()
        assert.are.same({ "wifi_on", "tailscale_on" }, actions)

        _G.__ZEN_UI_QUICK_SETTINGS.activate("tailscale")
        assert.are.same({ "wifi_on", "tailscale_on", "tailscale_off", "wifi_off" }, actions)
    end)

    it("refreshes and turns Wi-Fi off when Tailscale ignores the callback", function()
        _G.__ZEN_UI_PLUGIN.config.quick_settings.tailscale_toggle_wifi = true
        tailscale.running = true
        tailscale.onToggleTailscale = function(self)
            actions[#actions + 1] = "tailscale_off"
            self.running = false
            return true
        end
        _G.__ZEN_UI_QUICK_SETTINGS.activate("tailscale")
        assert.are.same({ "tailscale_off", "wifi_off" }, actions)

        local updates = 0
        NetworkMgr.wifi_on = true
        NetworkMgr.connected = true
        _G.__ZEN_UI_QUICK_SETTINGS.activate("tailscale", {
            item_table = { panel = true },
            _zen_panel_refs = {},
            updateItems = function() updates = updates + 1 end,
        })
        assert.are.equal(1, updates)
    end)

    it("keeps Wi-Fi on when a signed-out Tailscale daemon connects", function()
        _G.__ZEN_UI_PLUGIN.config.quick_settings.tailscale_toggle_wifi = true
        tailscale.running = true
        tailscale.onToggleTailscale = function()
            actions[#actions + 1] = "tailscale_connect"
            return true
        end
        _G.__ZEN_UI_QUICK_SETTINGS.activate("tailscale")
        assert.are.same({ "tailscale_connect" }, actions)
    end)

    it("turns Wi-Fi off when an older Tailscale daemon is still exiting", function()
        _G.__ZEN_UI_PLUGIN.config.quick_settings.tailscale_toggle_wifi = true
        tailscale.running = true
        tailscale.onToggleTailscale = function(_self, callback)
            actions[#actions + 1] = "tailscale_off"
            callback()
        end
        _G.__ZEN_UI_QUICK_SETTINGS.activate("tailscale")
        assert.are.same({ "tailscale_off", "wifi_off" }, actions)
    end)

    it("offers the off-by-default linked Wi-Fi setting without a hold action", function()
        local items = _G.__ZEN_UI_QUICK_SETTINGS.getSettingsItems("tailscale")
        assert.are.equal("Toggle Wi-Fi with Tailscale", items[1].text)
        assert.is_false(items[1].checked_func())

        items[1].callback()
        assert.is_true(items[1].checked_func())
        assert.are.equal(1, save_calls)
        assert.is_false(_G.__ZEN_UI_QUICK_SETTINGS.hold("tailscale"))
    end)

    it("labels autorotate and resolves bundled control icons", function()
        local controls = {}
        for _i, item in ipairs(_G.__ZEN_UI_QUICK_SETTINGS.getItems()) do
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

    it("renders the selected pack's Zen toggle icon in Controls", function()
        local utils = require("common/core/utils")
        local resolve = utils.resolveIcon
        local zen_icon = "/koreader/icons/zen/zen-solar-colour/quick_zen.svg"
        utils.resolveIcon = function(icons_dir, name)
            if name == "quick_zen" then return zen_icon end
            return resolve(icons_dir, name)
        end
        FileManagerMenu.setUpdateItemTable = function(self) self.tab_item_table = {} end -- drop the before_each wrapper
        ZenSpec.applyFeature("modules/interface/quick_settings")
        local config = _G.__ZEN_UI_PLUGIN.config.quick_settings
        config.button_order = { "zen" }
        config.show_buttons = { zen = true }
        local menu = {}
        FileManagerMenu.setUpdateItemTable(menu)
        local touch_menu = { item_width = 600 }
        menu.tab_item_table[1].panel(touch_menu)
        local zen = touch_menu._zen_panel_refs.buttons[1]
        assert.are.equal("zen", zen.id)
        assert.are.equal(zen_icon, zen.widget[1][1].file)
    end)

    it("resolves airplane, Tailscale, and battery controls from the selected pack", function()
        local utils = require("common/core/utils")
        local resolve = utils.resolveIcon
        local names = { airplane = true, quick_tailscale = true, quick_battery = true }
        utils.resolveIcon = function(icons_dir, name)
            if names[name] then return "/icons/zen/selected/" .. name .. ".svg" end
            return resolve(icons_dir, name)
        end
        ZenSpec.applyFeature("modules/interface/quick_settings")
        local controls = {}
        for _i, item in ipairs(_G.__ZEN_UI_QUICK_SETTINGS.getItems()) do controls[item.id] = item end
        assert.are.equal("/icons/zen/selected/airplane.svg", controls.airplanemode.icon)
        assert.are.equal("/icons/zen/selected/quick_tailscale.svg", controls.tailscale.icon)
        assert.are.equal("/icons/zen/selected/quick_battery.svg", controls.battery_stats.icon)
    end)

    it("offers Battery Stats as a control and opens the Zen page", function()
        _G.__ZEN_UI_PLUGIN.config._meta = { installed_plugins = {} }
        local controls = {}
        for _i, item in ipairs(_G.__ZEN_UI_QUICK_SETTINGS.getItems()) do
            controls[item.id] = item
        end
        assert.are.equal("/tmp/zen-ui/icons/quick_battery.svg", controls.battery_stats.icon)

        local opened_plugin, closes
        ZenSpec.replace("modules/settings/battery_stats_menu", {
            open = function(plugin) opened_plugin = plugin end,
        })
        local touch_menu = { closeMenu = function() closes = (closes or 0) + 1 end }
        assert.is_true(_G.__ZEN_UI_QUICK_SETTINGS.activate("battery_stats", touch_menu))
        assert.are.equal(1, closes)
        assert.are.equal(_G.__ZEN_UI_PLUGIN, opened_plugin)
    end)

    it("preserves configured controls while the setup tour is pending", function()
        _G.__ZEN_UI_PLUGIN.config._meta = { quickstart_menu_tour_pending = true }
        local menu = {}
        FileManagerMenu.setUpdateItemTable(menu)
        local function rendered_ids()
            local touch_menu = { item_width = 600 }
            menu.tab_item_table[1].panel(touch_menu)
            local ids = {}
            for _i, ref in ipairs(touch_menu._zen_panel_refs.buttons) do
                ids[#ids + 1] = ref.id
            end
            return ids
        end

        assert.are.same({ "tailscale" }, rendered_ids())
        assert.are.same({ "tailscale" }, _G.__ZEN_UI_PLUGIN.config.quick_settings.button_order)

        _G.__ZEN_UI_PLUGIN.config._meta.quickstart_menu_tour_pending = false
        assert.are.same({ "tailscale" }, rendered_ids())
    end)

    it("hides reader controls only in the library without changing their saved order", function()
        local config = _G.__ZEN_UI_PLUGIN.config.quick_settings
        local settingsList = {
            reader_action = { reader = true },
            rolling_action = { rolling = true },
            paging_action = { paging = true },
        }
        require("dispatcher").registerAction = function(key) return settingsList[key] end
        require("common/core/dispatch").isActionActive = function() return false end
        ZenSpec.unload("modules/interface/app_launcher/action_filter")
        ZenSpec.unload("modules/interface/quick_settings")
        ZenSpec.applyFeature("modules/interface/quick_settings")
        config.custom_buttons = {
            { id = "cb_1", type = "action", label = "Reader", action = { reader_action = true } },
            { id = "cb_2", type = "action", label = "Rolling", action = { rolling_action = true } },
            { id = "cb_3", type = "action", label = "Paging", action = { paging_action = true } },
            { id = "cb_4", type = "folder", label = "Folder", reader_action = true },
            { id = "cb_5", type = "action", label = "Override",
                action = { reader_action = true }, reader_action = false },
        }
        config.button_order = { "tailscale", "cb_1", "cb_2", "cb_3", "cb_4", "cb_5" }
        local order = { unpack(config.button_order) }
        for _i, id in ipairs(order) do config.show_buttons[id] = true end
        config.reader_actions = { tailscale = true }
        local menu, reader_menu = {}, { tab_item_table = {} }
        FileManagerMenu.setUpdateItemTable(menu)
        require("apps/reader/modules/readermenu").setUpdateItemTable(reader_menu)
        local library_host, reader_host = {}, {}
        require("apps/filemanager/filemanager").instance = { menu = menu }
        require("apps/reader/readerui").instance = { document = {} }
        local function rendered_ids(host)
            local tab = (host == library_host and menu or reader_menu).tab_item_table[1]
            local touch_menu = { item_width = 600, show_parent = host, item_table = tab }
            tab.panel(touch_menu)
            local ids = {}
            for _i, ref in ipairs(touch_menu._zen_panel_refs.buttons) do ids[#ids + 1] = ref.id end
            return ids
        end

        assert.are.same({ "cb_5" }, rendered_ids(library_host))
        assert.are.same(order, rendered_ids(reader_host))
        menu.menu_container = library_host
        assert.are.same({ "cb_5" }, rendered_ids(library_host))
        assert.are.same(order, config.button_order)
        for _i, id in ipairs(order) do assert.is_true(config.show_buttons[id]) end
        config.custom_buttons[5].reader_action = true
        assert.are.same({}, rendered_ids(library_host))
        assert.are.same(order, rendered_ids(reader_host))
        config.custom_buttons[5].reader_action = false
        config.custom_buttons[1].reader_action = false
        assert.are.same({ "cb_1", "cb_5" }, rendered_ids(library_host))
    end)

    it("flashes the tapped Controls circle before running its action", function()
        local menu, touch_menu = {}, { item_width = 600 }
        FileManagerMenu.setUpdateItemTable(menu)
        menu.tab_item_table[1].panel(touch_menu)
        local button = touch_menu._zen_panel_refs.buttons[1]
        button.widget.dimen = { x = 20, y = 30, w = 64, h = 64 }
        require("common/ui/button_feedback").flash = function(region, radius)
            assert.are.equal(button.widget.dimen, region)
            assert.are.equal(32, radius)
            actions[#actions + 1] = "flash"
        end
        button.callback()
        assert.are.same({ "flash", "tailscale_on" }, actions)
    end)

    it("flashes the Launcher circle for both cell and panel activation", function()
        local plugin = _G.__ZEN_UI_PLUGIN
        plugin.config.features.app_launcher = true
        apply_launcher(plugin)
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
            updateItems = function() actions[#actions + 1] = "open" end,
        }
        FileManagerMenu.setUpdateItemTable(menu)
        menu.tab_item_table[2].panel(touch_menu)
        local button = touch_menu._zen_panel_refs.buttons[1]
        local circle = button.widget.frame[1][1][2]
        circle.dimen = { x = 20, y = 30, w = 64, h = 64 }
        require("common/ui/button_feedback").flash = function(region, radius)
            assert.are.equal(circle.dimen, region)
            assert.are.equal(32, radius)
            actions[#actions + 1] = "flash"
        end
        assert.is_true(button.widget:onTapSelect())
        button.callback()
        assert.are.same({ "flash", "open", "flash", "open" }, actions)
    end)

    it("shows both unified controls while preserving separate visibility choices", function()
        local device = require("device")
        device.hasFrontlight = function() return true end
        device.hasNaturalLight = function() return true end
        local config = _G.__ZEN_UI_PLUGIN.config.quick_settings
        config.show_frontlight = false
        config.show_warmth = false
        config.unified_light_slider = true
        local menu = {}
        FileManagerMenu.setUpdateItemTable(menu)
        menu.tab_item_table[1].panel({ item_width = 600 })

        assert.is_true(slider_options.unified)
        assert.is_true(slider_options.show_frontlight)
        assert.is_true(slider_options.show_warmth)
        assert.is_false(config.show_frontlight)
        assert.is_false(config.show_warmth)

        device.hasNaturalLight = function() return false end
        config.show_frontlight = true
        menu.tab_item_table[1].panel({ item_width = 600 })
        assert.is_false(slider_options.unified)
        assert.is_true(slider_options.show_frontlight)
        assert.is_false(slider_options.show_warmth)
    end)

    it("renders pending Wi-Fi gray even when the radio is still connected", function()
        local Blitbuffer = require("ffi/blitbuffer")
        Blitbuffer.COLOR_GRAY, Blitbuffer.COLOR_BLACK = "gray", "black"
        NetworkMgr.isWifiChanging = function() return true end
        NetworkMgr.getCurrentNetwork = function() error("Controls must not query the changing radio") end
        local config = _G.__ZEN_UI_PLUGIN.config.quick_settings
        config.button_order = { "wifi" }
        config.show_buttons.wifi = true
        local menu, touch_menu = {}, { item_width = 600 }
        FileManagerMenu.setUpdateItemTable(menu)
        menu.tab_item_table[1].panel(touch_menu)
        assert.are.equal("gray", touch_menu._zen_panel_refs.buttons[1].widget.background)
        assert.are.equal(2, touch_menu._zen_panel_refs.buttons[1].widget.bordersize)

        NetworkMgr.isWifiChanging = function() return false end
        NetworkMgr.lease_ssid = "Home"
        menu.tab_item_table[1].panel(touch_menu)
        assert.are.equal("black", touch_menu._zen_panel_refs.buttons[1].widget.background)
        assert.are.equal(2, touch_menu._zen_panel_refs.buttons[1].widget.bordersize)

        NetworkMgr.connected = false
        menu.tab_item_table[1].panel(touch_menu)
        assert.are.equal("gray", touch_menu._zen_panel_refs.buttons[1].widget.background)
    end)

    it("updates configured labels and icons without reapplying the patch", function()
        local config = _G.__ZEN_UI_PLUGIN.config.quick_settings
        config.gyro_label = "Turn with device"
        config.gyro_icon = "atom"
        config.zen_settings_label = "Preferences"
        config.zen_settings_icon = "settings"
        config.launcher_label = "Apps"
        config.launcher_icon = "grid"
        local autorotate, settings, launcher
        for _i, item in ipairs(_G.__ZEN_UI_QUICK_SETTINGS.getItems()) do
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
        local config = _G.__ZEN_UI_PLUGIN.config.quick_settings
        local function wifi_icon()
            for _i, item in ipairs(_G.__ZEN_UI_QUICK_SETTINGS.getItems()) do
                if item.id == "wifi" then return item.icon end
            end
        end

        assert.are.equal("quick_wifi", wifi_icon())
        config.wifi_icon = "atom"
        assert.are.equal("/tmp/zen-ui/icons/atom.svg", wifi_icon())
        config.wifi_icon = nil
        assert.are.equal("quick_wifi", wifi_icon())
        assert.are.equal("quick_wifi", _G.__ZEN_UI_QUICK_SETTINGS.defaultIcon("wifi"))
    end)

    it("renders Settings icon changes and resets without a restart", function()
        local config = _G.__ZEN_UI_PLUGIN.config.quick_settings
        config.button_order = { "zen_settings" }
        config.show_buttons = { zen_settings = true }
        local menu = {}
        FileManagerMenu.setUpdateItemTable(menu)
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

    it("lists ZenPM only when installed and opens it after closing the menu", function()
        local controls = _G.__ZEN_UI_QUICK_SETTINGS
        local config = _G.__ZEN_UI_PLUGIN.config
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
        for _i, item in ipairs(_G.__ZEN_UI_QUICK_SETTINGS.getItems()) do
            if item.id == "zenfm" then zenfm_item = item end
        end

        assert.is_table(zenfm_item)
        assert.are.equal("zenfm", zenfm_item.icon)
        assert.is_false(_G.__ZEN_UI_QUICK_SETTINGS.isActive("zenfm"))
        assert.is_true(_G.__ZEN_UI_QUICK_SETTINGS.activate("zenfm", touch_menu))
        assert.are.equal(0, closes)
        assert.are.equal(1, zenfm.toggle_calls)
        assert.are.equal(touch_menu, zenfm.touch_menu)
        assert.are.equal(1, updates)
        assert.is_true(_G.__ZEN_UI_QUICK_SETTINGS.isActive("zenfm"))
    end)

    it("lists ZenFM based on plugin presence without requiring its daemon API", function()
        package.loaded["pluginloader"].loaded_plugins.zenfm = {}

        local found = false
        for _i, item in ipairs(_G.__ZEN_UI_QUICK_SETTINGS.getItems()) do
            if item.id == "zenfm" then found = true end
        end

        assert.is_true(found)
    end)

    it("uses the startup plugin directory list for visibility", function()
        _G.__ZEN_UI_PLUGIN.config._meta = {
            installed_plugins = { localsend = true },
        }

        assert.is_true(_G.__ZEN_UI_QUICK_SETTINGS.has("localsend"))
        assert.is_false(_G.__ZEN_UI_QUICK_SETTINGS.has("notion"))
    end)

    it("shows and dispatches Airplane mode only when its plugin is installed", function()
        _G.__ZEN_UI_PLUGIN.config._meta = { installed_plugins = {} }
        assert.is_false(_G.__ZEN_UI_QUICK_SETTINGS.has("airplanemode"))

        _G.__ZEN_UI_PLUGIN.config._meta.installed_plugins.airplanemode = true
        local closes = 0
        local toggle
        require("ui/uimanager").nextTick = function(_self, callback) toggle = callback end
        assert.is_true(_G.__ZEN_UI_QUICK_SETTINGS.activate("airplanemode", {
            closeMenu = function() closes = closes + 1 end,
            updateItems = function() end,
            item_table = { panel = true },
        }))

        assert.are.equal(1, closes)
        assert.are.same({}, dispatched_actions)
        toggle()
        assert.are.same({ { airplanemode_toggle = true } }, dispatched_actions)
    end)

    it("reads the current Airplane mode state on every refresh", function()
        local flight = {
            active = true,
            getFlightStatus = function(self) return self.active end,
        }
        ZenSpec.replace("utils/flight_utilities", flight)

        assert.is_true(_G.__ZEN_UI_QUICK_SETTINGS.isActive("airplanemode"))
        flight.active = false
        assert.is_false(_G.__ZEN_UI_QUICK_SETTINGS.isActive("airplanemode"))
        flight.active = true
        assert.is_true(_G.__ZEN_UI_QUICK_SETTINGS.isActive("airplanemode"))
    end)

    it("reads the legacy Airplane mode state from the reader plugin", function()
        local airplane = {
            active = true,
            getStatus = function(self) return self.active end,
        }
        require("apps/reader/readerui").instance = { airplanemode = airplane }

        assert.is_true(_G.__ZEN_UI_QUICK_SETTINGS.isActive("airplanemode"))
        airplane.active = false
        assert.is_false(_G.__ZEN_UI_QUICK_SETTINGS.isActive("airplanemode"))
    end)

    it("handles unavailable or failing Airplane mode status APIs", function()
        assert.is_false(_G.__ZEN_UI_QUICK_SETTINGS.isActive("airplanemode"))
        ZenSpec.replace("utils/flight_utilities", {
            getFlightStatus = function() error("settings unavailable") end,
        })
        assert.is_false(_G.__ZEN_UI_QUICK_SETTINGS.isActive("airplanemode"))
    end)

    it("closes Controls and opens Zen Settings in the same UI tick", function()
        local closes = 0
        local callbacks = {}
        local UIManager = require("ui/uimanager")
        UIManager.nextTick = function(_self, callback)
            callbacks[#callbacks + 1] = callback
        end
        assert.is_true(_G.__ZEN_UI_QUICK_SETTINGS.activate("zen_settings", {
            closeMenu = function()
                closes = closes + 1
                UIManager:nextTick(function()
                    assert.are.equal(1, settings_shows)
                end)
            end,
            updateItems = function() end,
            item_table = { panel = true },
        }))

        assert.are.equal(0, closes)
        assert.are.equal(0, settings_shows)
        assert.are.equal(1, #callbacks)
        callbacks[1]()
        assert.are.equal(1, closes)
        assert.are.equal(1, settings_shows)
        assert.are.equal(2, #callbacks)
        callbacks[2]()
    end)

    it("opens Home from the active reader and refreshes its default navbar icon", function()
        local reader = { document = {} }
        require("apps/reader/readerui").instance = reader
        require("apps/filemanager/filemanager").instance = {}
        default_tab_icon = "tab_series"
        local home
        for _i, item in ipairs(_G.__ZEN_UI_QUICK_SETTINGS.getItems()) do
            if item.id == "library_home" then home = item end
        end
        assert.are.equal("Home", home.label)
        assert.are.equal("/tmp/zen-ui/icons/tab_series.svg", home.icon)
        local closes = 0
        assert.is_true(_G.__ZEN_UI_QUICK_SETTINGS.activate("library_home", {
            closeMenu = function() closes = closes + 1 end,
        }))
        assert.are.equal(reader, library_open.ui)
        assert.are.equal(_G.__ZEN_UI_PLUGIN, library_open.plugin)
        assert.are.equal(1, closes)
        default_tab_icon = "/tmp/zen-ui/icons/archive.svg"
        for _i, item in ipairs(_G.__ZEN_UI_QUICK_SETTINGS.getItems()) do
            if item.id == "library_home" then
                assert.are.equal(default_tab_icon, item.icon)
            end
        end
    end)

    it("renders the default Home tab's selected-pack icon in Controls", function()
        local utils = require("common/core/utils")
        local resolve = utils.resolveIcon
        local home_icon = "/koreader/icons/zen/solar/home.svg"
        utils.resolveIcon = function(icons_dir, name)
            if name == "home" then return home_icon end
            if name == "quick_home" then error("Home must use the default navbar icon") end
            return resolve(icons_dir, name)
        end
        default_tab_icon = "home"
        local config = _G.__ZEN_UI_PLUGIN.config.quick_settings
        config.button_order = { "library_home" }
        config.show_buttons = { library_home = true }
        local menu = {}
        FileManagerMenu.setUpdateItemTable(menu)
        local touch_menu = { item_width = 600 }
        menu.tab_item_table[1].panel(touch_menu)
        local home = touch_menu._zen_panel_refs.buttons[1]
        assert.are.equal("library_home", home.id)
        assert.are.equal(home_icon, home.widget[1][1].file)
    end)

    it("keeps the Zen Settings control inert when Lockdown disables settings", function()
        _G.__ZEN_UI_PLUGIN.config.lockdown = { disable_settings_panel = true }
        _G.__ZEN_UI_PLUGIN.config.features.lockdown_mode = true

        assert.is_true(_G.__ZEN_UI_QUICK_SETTINGS.isDisabled("zen_settings"))
        assert.is_false(_G.__ZEN_UI_QUICK_SETTINGS.activate("zen_settings"))
        assert.are.equal(0, settings_shows)
    end)

    it("opens Launcher inside Controls when disabled and its patch was not loaded", function()
        local plugin = _G.__ZEN_UI_PLUGIN
        plugin.config.features.app_launcher = false
        _G.__ZEN_UI_PLUGIN = nil
        local touch_menu = {
            closeMenu = function() error("Launcher should remain inside Controls") end,
            updateItems = function() end,
            item_table = { panel = true },
        }

        assert.is_true(_G.__ZEN_UI_QUICK_SETTINGS.activate("launcher", touch_menu))
        assert.are.equal(1, launcher_apply_calls)
        assert.are.equal(plugin, launcher_apply_plugin)
        assert.are.equal(1, launcher_opens)
        assert.is_true(touch_menu.opened_launcher)
    end)

    it("adds and removes the Controls tab live with the remembered menu context", function()
        local features = _G.__ZEN_UI_PLUGIN.config.features
        local ReaderMenu = require("apps/reader/modules/readermenu")
        for _i, case in ipairs({ { FileManagerMenu, true }, { ReaderMenu, false } }) do
            local menu = { tab_item_table = {} }
            case[1].setUpdateItemTable(menu)
            local function ids()
                local out = {}
                for _j, tab in ipairs(menu.tab_item_table) do out[#out + 1] = tab.id end
                return out
            end
            menu.tab_item_table[#menu.tab_item_table + 1] = { id = "zen_ui" }
            assert.are.same({ "quicksettings", "zen_ui" }, ids())

            features.quick_settings = false
            _G.__ZEN_UI_QUICK_SETTINGS.syncTab(menu)
            assert.are.same({ "zen_ui" }, ids())

            features.quick_settings = true
            _G.__ZEN_UI_QUICK_SETTINGS.syncTab(menu)
            assert.are.same({ "quicksettings", "zen_ui" }, ids())
            assert.are.equal(case[2], menu.tab_item_table[1]._zen_quick_settings_library)
        end
    end)

    it("preserves the Settings and Home pair when restoring the Launcher tab", function()
        local plugin = _G.__ZEN_UI_PLUGIN
        plugin.config.features.app_launcher = true
        _G.__ZEN_UI_PLUGIN = nil
        local ReaderMenu = require("apps/reader/modules/readermenu")
        for _i, Menu in ipairs({ FileManagerMenu, ReaderMenu }) do
            Menu.onShowMenu = function(self) return self.tab_item_table end
        end
        apply_launcher(plugin)

        for _i, Menu in ipairs({ FileManagerMenu, ReaderMenu }) do
            for _j, case in ipairs({
                {
                    { "quicksettings", "zen_ui", "zen_library_home" },
                    { "quicksettings", "app_launcher", "zen_ui", "zen_library_home" },
                },
                {
                    { "zen_ui", "zen_library_home" },
                    { "app_launcher", "zen_ui", "zen_library_home" },
                },
                {
                    { "zen_library_home", "zen_ui", "quicksettings" },
                    { "zen_library_home", "zen_ui", "app_launcher", "quicksettings" },
                },
                {
                    { "zen_library_home", "zen_ui" },
                    { "zen_library_home", "zen_ui", "app_launcher" },
                },
            }) do
                local menu = setmetatable({ tab_item_table = {} }, { __index = Menu })
                for _k, id in ipairs(case[1]) do
                    menu.tab_item_table[#menu.tab_item_table + 1] = { id = id }
                end
                local actual = {}
                for _k, tab in ipairs(menu:onShowMenu()) do actual[#actual + 1] = tab.id end
                assert.are.same(case[2], actual)
            end
        end
    end)

    it("opens the same optional Launcher pages from Controls and the menu tab", function()
        local plugin = _G.__ZEN_UI_PLUGIN
        plugin.ui = { file_chooser = {} }
        _G.__ZEN_UI_PLUGIN = nil
        local ReaderMenu = require("apps/reader/modules/readermenu")
        for _i, Menu in ipairs({ FileManagerMenu, ReaderMenu }) do
            Menu.onShowMenu = function(self) return self.tab_item_table end
        end
        apply_launcher(plugin)
        local ReaderUI = require("apps/reader/readerui")
        local PagePlan = require("modules/interface/app_launcher/page_plan")
        local cfg = {
            show_book_switcher = true,
            book_switcher_reader_only = true,
        }
        for _i, case in ipairs({
            { ReaderMenu, { document = { file = "/books/current.epub" } }, {
                { kind = "book_switcher" }, { kind = "buttons", index = 1 },
            } },
            { FileManagerMenu, false, { { kind = "buttons", index = 1 } } },
        }) do
            ReaderUI.instance = case[2] or nil
            plugin.config.features.app_launcher = true
            plugin.config.quick_settings.show_buttons.launcher = false
            local menu = setmetatable({ tab_item_table = {} }, { __index = case[1] })
            menu:setUpdateItemTable()
            local launcher
            for _j, tab in ipairs(menu.tab_item_table) do
                if tab.id == "app_launcher" then launcher = tab end
            end
            local controls = {
                item_table = { id = "quicksettings" },
                tab_item_table = menu.tab_item_table,
                updateItems = function() end,
            }
            assert.is_true(_G.__ZEN_UI_QUICK_SETTINGS.activate("launcher", controls))
            assert.are.equal(launcher, controls.item_table)
            assert.are.same(case[3], PagePlan.build(1, cfg,
                controls.item_table._zen_app_launcher_library))

            plugin.config.features.app_launcher = false
            controls.item_table = { id = "quicksettings" }
            controls.tab_item_table = {}
            assert.is_true(_G.__ZEN_UI_QUICK_SETTINGS.activate("launcher", controls))
            assert.are.same(case[3], PagePlan.build(1, cfg,
                controls.item_table._zen_app_launcher_library))

            plugin.config.features.app_launcher = true
            plugin.config.quick_settings.show_buttons.launcher = true
            menu:setUpdateItemTable()
            for _j, tab in ipairs(menu:onShowMenu()) do
                assert.are_not.equal("app_launcher", tab.id)
            end
            controls.item_table = { id = "quicksettings" }
            controls.tab_item_table = menu.tab_item_table
            assert.is_true(_G.__ZEN_UI_QUICK_SETTINGS.activate("launcher", controls))
            assert.are.equal("app_launcher", controls.item_table.id)
            assert.are.same(case[3], PagePlan.build(1, cfg,
                controls.item_table._zen_app_launcher_library))
        end
    end)

    it("places the shared status row like Controls and reserves space on every Launcher page", function()
        local plugin = _G.__ZEN_UI_PLUGIN
        plugin.config.features.app_launcher = true
        apply_launcher(plugin)
        local Widget = require("ui/widget/container/centercontainer")
        local TextWidget = require("ui/widget/textwidget")
        local original_new = TextWidget.new
        TextWidget.new = function(self, values)
            local widget = original_new(self, values)
            widget.free = function() end
            return widget
        end
        require("device").screen.getHeight = function() return 600 end
        local cfg = {
            entries = {},
            show_book_switcher = true,
            page_order = { "buttons", "book_switcher" },
        }
        for index = 1, 18 do
            cfg.entries[index] = { type = "folder", label = "Folder", children = {} }
        end
        local Model = require("modules/interface/app_launcher/model")
        Model.ensure = function() return cfg end
        Model.enabled_entries = function(entries) return entries end
        Model.display_label = function(entry) return entry.label end
        Model.find_by_id = function() return nil, nil, cfg.entries[1] end
        local content_height
        require("modules/interface/app_launcher/book_switcher_page").build = function(opts)
            content_height = opts.height
            return Widget:new{ width = opts.width, height = opts.height },
                { buttons = {}, layout_rows = {} }
        end
        local status_row = Widget:new{ width = 600, height = 32 }
        local status_enabled = true
        require("common/core/shared_state").get = function(owner, key)
            assert.are.equal(plugin, owner)
            if key == "buildStatusRow" then
                return function(width, opts)
                    assert.are.equal(600, width)
                    assert.are.same({ padding = 6, font_name = "x_smallinfofont" }, opts)
                    return status_enabled and status_row or nil
                end
            end
        end
        local menu = {}
        FileManagerMenu.setUpdateItemTable(menu)
        local controls_menu = { item_width = 600 }
        local controls = menu.tab_item_table[1].panel(controls_menu)
        assert.are.equal(8, controls[1].width)
        assert.are.equal(status_row, controls[2])
        local controls_status = controls_menu._zen_panel_refs.status_row
        assert.are.equal(controls, controls_status.parent)
        assert.are.equal(status_row, controls[controls_status.index])
        assert.are.equal(status_row, controls_status.build())
        local launcher = _G.__ZEN_UI_BUILD_APP_LAUNCHER_PREVIEW
        for _i, enabled in ipairs({ true, false }) do
            status_enabled = enabled
            local button_pages = enabled and 2 or 1
            for page = 1, button_pages + 1 do
                local touch_menu = {
                    item_width = 600, height = 504, screen_size = { h = 600 },
                    bar = Widget:new{ height = 40 },
                    footer = Widget:new{ height = 40 },
                    footer_top_margin = Widget:new{ height = 8 },
                    _app_launcher_page = page,
                }
                local panel = menu.tab_item_table[2].panel(touch_menu)
                assert.are.equal(button_pages + 1, touch_menu._zen_panel_refs.page_num)
                if enabled then
                    assert.are.equal(controls[1].width, panel[1].width)
                    assert.are.equal(status_row, panel[2])
                    local status = touch_menu._zen_panel_refs.status_row
                    assert.are.equal(panel, status.parent)
                    assert.are.equal(status_row, panel[status.index])
                    assert.are.equal(status_row, status.build())
                else
                    assert.is_nil(touch_menu._zen_panel_refs.status_row)
                end
                if page > button_pages then
                    assert.are.equal(enabled and 376 or 416, content_height)
                end
            end
            cfg.entries = {}
            cfg.show_book_switcher = false
            local empty = launcher(600)
            assert.are.equal(enabled and status_row or "Launcher",
                enabled and empty[2] or empty[2].text)
            cfg.entries = {{ type = "folder", label = "Folder", children = {} }}
            local folder_menu = { item_width = 600, _app_launcher_folder_id = "folder" }
            local folder = menu.tab_item_table[2].panel(folder_menu)
            assert.are.equal(1, folder_menu._zen_panel_refs.page_num)
            if enabled then assert.are.equal(status_row, folder[2]) end
            for index = 2, 18 do
                cfg.entries[index] = { type = "folder", label = "Folder", children = {} }
            end
            cfg.show_book_switcher = true
        end

        -- The launcher sizes its own grid: columns round up against the 96dp
        -- target, cells stretch across the longest row, and rows fill before wrapping.
        -- The status-row stub above pins its own call contract at scale 1, so
        -- these grid scenarios exercise the button rows without the status row.
        require("common/core/shared_state").get = function() return nil end

        local function grid_menu()
            return {
                item_width = 600, height = 2000, screen_size = { h = 600 },
                bar = Widget:new{ height = 40 },
                footer = Widget:new{ height = 40 },
                footer_top_margin = Widget:new{ height = 8 },
                _app_launcher_page = 1,
            }
        end
        local function set_entries(count)
            cfg.entries = {}
            for index = 1, count do
                cfg.entries[index] = { type = "folder", label = "Folder", children = {} }
            end
        end

        -- Rounding down at the 96dp target is what dropped a fifth icon onto a
        -- row of its own while the Controls tab fitted all five.
        require("device").screen.scaleBySize = function(_self, value)
            return math.floor(value * 1.25)
        end
        set_entries(5)
        local packed = grid_menu()
        menu.tab_item_table[2].panel(packed)
        assert.are.equal(1, #packed._zen_panel_refs.layout_rows)
        assert.are.equal(5, #packed._zen_panel_refs.layout_rows[1])
        -- Every cell is 576/5 wide and the row fills the 10dp inset box.
        assert.are.equal(576 / 5, packed._zen_panel_refs.buttons[1].widget.width)

        -- Where only four columns fit, rows fill before wrapping: 4+1.
        require("device").screen.scaleBySize = function(_self, value)
            return math.floor(value * 1.5)
        end
        set_entries(5)
        local filled = grid_menu()
        menu.tab_item_table[2].panel(filled)
        local rows = filled._zen_panel_refs.layout_rows
        assert.are.equal(2, #rows)
        assert.are.equal(4, #rows[1])
        assert.are.equal(1, #rows[2])
        assert.are.equal(570 / 4, filled._zen_panel_refs.buttons[1].widget.width)

        -- A fixed items-per-row setting overrides the auto column count.
        cfg.columns = 3
        local fixed = grid_menu()
        menu.tab_item_table[2].panel(fixed)
        rows = fixed._zen_panel_refs.layout_rows
        assert.are.equal(2, #rows)
        assert.are.equal(3, #rows[1])
        assert.are.equal(2, #rows[2])
        cfg.columns = 0
    end)

    it("runs plugin menu and rotate holds from Controls and Launcher buttons", function()
        local plugin = _G.__ZEN_UI_PLUGIN
        local target, holds = { key = "marked", method = "__menu_callback" }, {}
        local PluginScan = require("modules/interface/app_launcher/plugin_scan")
        PluginScan.exists = function() return true end
        PluginScan.hold = function(held, menu) holds[#holds + 1] = { plugin = held, menu = menu }; return true end

        local config = plugin.config.quick_settings
        config.custom_buttons = {{ id = "cb_1", type = "plugin", label = "Marked", plugin = target }}
        config.button_order, config.show_buttons.cb_1 = { "cb_1" }, true
        plugin.config.features.app_launcher = true
        apply_launcher(plugin)
        local Widget = require("ui/widget/container/centercontainer")
        local TextWidget = require("ui/widget/textwidget")
        local original_new = TextWidget.new
        TextWidget.new = function(self, values)
            local widget = original_new(self, values)
            widget.free = function() end
            return widget
        end
        local cfg = { entries = {
            { type = "plugin", label = "Marked", plugin = target },
            { type = "folder", label = "Folder", children = {} },
            { type = "quick_setting", label = "Rotate", quick_setting_id = "rotate" },
        } }
        local Model = require("modules/interface/app_launcher/model")
        Model.ensure = function() return cfg end
        Model.enabled_entries = function(entries) return entries end
        Model.display_label = function(entry) return entry.label end
        require("common/core/shared_state").get = function() return nil end
        require("device").screen.getHeight = function() return 600 end
        local menu = {}
        FileManagerMenu.setUpdateItemTable(menu)

        local controls = { item_width = 600 }
        menu.tab_item_table[1].panel(controls)
        controls._zen_panel_refs.buttons[1].hold_callback()
        local launcher = {
            item_width = 600, height = 2000, screen_size = { h = 600 },
            bar = Widget:new{ height = 40 }, footer = Widget:new{ height = 40 },
            footer_top_margin = Widget:new{ height = 8 }, _app_launcher_page = 1,
        }
        menu.tab_item_table[2].panel(launcher)
        local tiles = launcher._zen_panel_refs.buttons
        assert.is_true(tiles[1].hold_callback())
        assert.is_nil(tiles[2].hold_callback)
        local picker
        require("ui/uimanager").show = function(_self, widget) picker = widget end
        ZenSpec.replace("ui/widget/buttondialog", { new = function(_self, values) return values end })
        ZenSpec.replace("common/ui/library_button_font", function(rows) return rows end)
        assert.is_true(tiles[3].hold_callback())
        assert.are.equal(4, #picker.buttons)

        assert.are.equal(2, #holds)
        assert.are.equal(target, holds[1].plugin)
        assert.are.equal(controls, holds[1].menu)
        assert.are.equal(target, holds[2].plugin)
        assert.are.equal(launcher, holds[2].menu)
    end)

    it("rotates once by a held choice without changing the tap action", function()
        local Screen = require("device").screen
        local UIManager = require("ui/uimanager")
        local config = _G.__ZEN_UI_PLUGIN.config.quick_settings
        local shown, closed, closes, modes = nil, nil, 0, {}
        Screen.getRotationMode = function() return Screen.DEVICE_ROTATED_UPRIGHT end
        UIManager.show = function(_self, widget) shown = widget end
        UIManager.close = function(_self, widget) closed = widget end
        UIManager.broadcastEvent = function(_self, event)
            assert.are.equal("SetRotationMode", event.name)
            modes[#modes + 1] = event.args[1]
        end
        ZenSpec.replace("ui/widget/buttondialog", { new = function(_self, values) return values end })
        ZenSpec.replace("common/ui/library_button_font", function(rows) return rows end)
        config.rotate_action = "90"
        local saves = save_calls
        local touch_menu = { closeMenu = function() closes = closes + 1 end }

        assert.is_true(_G.__ZEN_UI_QUICK_SETTINGS.hold("rotate", touch_menu))
        local labels = {}
        assert.are.equal("Rotate", shown.title)
        for _i, row in ipairs(shown.buttons) do labels[_i] = #row == 1 and row[1].text end
        assert.are.same({ "Cycle", "90°", "180°", "270°" }, labels)

        shown.buttons[3][1].callback()
        assert.are.equal(shown, closed)
        assert.are.equal(1, closes)
        assert.are.same({ Screen.DEVICE_ROTATED_UPSIDE_DOWN }, modes)
        assert.are.equal("90", config.rotate_action)
        assert.are.equal(saves, save_calls)

        assert.is_true(_G.__ZEN_UI_QUICK_SETTINGS.activate("rotate", touch_menu))
        assert.are.same({ Screen.DEVICE_ROTATED_UPSIDE_DOWN, Screen.DEVICE_ROTATED_CLOCKWISE }, modes)
    end)

    it("opens ZenFM settings on hold with a toggle and timeout submenu", function()
        local closes = 0
        local touch_menu = {
            closeMenu = function() closes = closes + 1 end,
        }

        assert.is_true(_G.__ZEN_UI_QUICK_SETTINGS.hold("zenfm", touch_menu))
        assert.are.equal(1, closes)
        assert.are.equal("ZenFM", hosted_menu.title)
        assert.is_false(hosted_menu.back_visible)

        local timeout = hosted_menu.item_table[1]
        assert.is_function(timeout.checked_func)
        assert.is_function(timeout.callback)
        assert.is_nil(timeout.sub_item_table)
        assert.is_function(timeout.sub_item_table_func)

        timeout.callback()
        assert.is_true(zenfm.timeout_enabled)
        assert.are.same({}, timeout.sub_item_table_func())
        assert.are.equal(1, zenfm.timeout_dialog_calls)
    end)

    it("closes the menu before toggling Zen mode", function()
        local calls = {}
        _G.__ZEN_UI_PLUGIN.onToggleZenMode = function()
            calls[#calls + 1] = "toggle"
        end
        local touch_menu = {
            closeMenu = function() calls[#calls + 1] = "close" end,
            updateItems = function() end,
            item_table = { panel = true },
        }

        assert.is_true(_G.__ZEN_UI_QUICK_SETTINGS.activate("zen", touch_menu))
        assert.are.same({ "close", "toggle" }, calls)
    end)

    it("runs independently configured folder and tag destination buttons", function()
        local config = _G.__ZEN_UI_PLUGIN.config.quick_settings
        config.custom_buttons = {
            { id = "cb_1", type = "folder", folder = "/library/Fiction",
                label = "Fiction", icon = "tab_folder" },
            { id = "cb_2", type = "folder", folder = "/library/Nonfiction",
                label = "Nonfiction", icon = "tab_folder" },
            { id = "cb_3", type = "tag", tag = "Science",
                label = "Science", icon = "tab_tags" },
        }
        local closes = 0
        local touch_menu = {
            closeMenu = function() closes = closes + 1 end,
            updateItems = function() end,
            item_table = { panel = true },
        }

        assert.is_true(_G.__ZEN_UI_QUICK_SETTINGS.activate("cb_1", touch_menu))
        assert.is_true(_G.__ZEN_UI_QUICK_SETTINGS.activate("cb_2", touch_menu))
        assert.is_true(_G.__ZEN_UI_QUICK_SETTINGS.activate("cb_3", touch_menu))

        assert.are.equal(3, closes)
        assert.are.same(config.custom_buttons, destination_entries)
    end)
end)
