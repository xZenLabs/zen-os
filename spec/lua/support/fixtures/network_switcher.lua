-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Shared setup for the network switcher specs; each part file calls it inside its describe.
return function()
    setfenv(1, getfenv(2)) -- the calling spec's busted globals: before_each, assert, spy
    local ctx = {}

    ctx.module_names = {
        "device",
        "libopenlipclua",
        "ui/event",
        "ui/widget/buttondialog",
        "ui/widget/confirmbox",
        "ui/widget/infomessage",
        "ui/widget/inputdialog",
        "ui/widget/menu",
        "ui/widget/networksetting",
        "ui/size",
        "ui/time",
        "ui/network/manager",
        "ui/uimanager",
        "ffi/util",
        "ffi/crypto",
        "ffi/sha2",
        "ffi/inkview",
        "liblipclua",
        "lj-wpaclient/wpaclient",
        "ui/network/wpa_supplicant",
        "util",
        "common/ui/icons/inline_icon_map",
        "common/core/plugin_root",
        "common/ui/icon_menu_item",
        "common/ui/zen_settings_titlebar",
        "common/core/utils", "common/ui/icons/icon_utils", "common/ui/badges",
        "common/core/zen_logger",
        "modules/interface/network/adapters/kindle",
        "modules/interface/network/adapters/kobo",
        "modules/settings/utils",
        "gettext",
    }

    before_each(function()
        ZenSpec.stub(_G, { G_reader_settings = ZenSpec.memorySettings() }) -- writes stay in this test
        ctx.original_modules = {}
        for _i, name in ipairs(ctx.module_names) do
            ctx.original_modules[name] = package.loaded[name]
        end
        ctx.shown = {}
        ctx.closed = {}
        ctx.events = {}
        ctx.verification_sleeps = 0
        ctx.authentication_attempts = 0
        ctx.fail_first_auth = false
        ctx.ip_calls = 0
        ctx.logs = {}
        ctx.password_dialog = nil
        ctx.button_dialog = nil
        ctx.scan_task = nil
        ctx.scheduled = {}
        ctx.follow_up_checks = {}
        ctx.scan_handle_closes = 0
        ctx.kindle_disconnects = 0
        ctx.kindle_connects = 0
        ctx.kindle_deletes = 0
        ctx.kindle_scans = 0
        ctx.kindle_scan_state = 0
        ctx.kindle_scan_stays_idle = false
        ctx.power_cycle_sleeps = 0
        ctx.created_profile = nil
        ctx.native_profiles = {
            Home = { essid = "Home", netid = 11, psk = "saved" },
        }
        ctx.profile_read_fails = false
        ctx.deleted_profile_id = nil
        ctx.kindle_guest_security = "WPA2-PSK"

        ZenSpec.fake("device", {
            isKindle = function() return true end,
        })
        ZenSpec.replace("ui/event", {
            new = function(_self, name) return { name = name } end,
        })
        ZenSpec.replace("ui/widget/buttondialog", {
            new = function(_self, options)
                options.kind = "actions"
                options.getContentSize = function() return { w = 400, h = 300 } end
                ctx.button_dialog = options
                return options
            end,
        })
        ZenSpec.replace("ui/widget/confirmbox", {
            new = function(_self, options)
                options.kind = "confirm"
                ctx.confirm_box = options
                return options
            end,
        })
        ZenSpec.replace("ui/widget/infomessage", {
            new = function(_self, options)
                options.kind = "message"
                return options
            end,
        })
        ZenSpec.replace("ui/widget/inputdialog", {
            new = function(_self, options)
                options.kind = "password"
                options.getInputText = function() return "guest-password" end
                options.onShowKeyboard = function() options.keyboard_shown = true end
                ctx.password_dialog = options
                return options
            end,
        })
        ZenSpec.replace("ui/widget/menu", {
            new = function(_self, options)
                options.kind = "menu"
                options.updateItems = function(self)
                    self.updates = (self.updates or 0) + 1
                end
                options.switchItemTable = function(self, _title, items, selected_index)
                    self.item_table = items
                    self.selected_index = selected_index
                    self:updateItems()
                end
                options.onMenuChoice = function(_menu, item)
                    if item.callback then return item.callback() end
                end
                options.onClose = function(self)
                    if self.close_callback then self.close_callback() end
                    return true
                end
                ctx.network_menu = options
                return options
            end,
        })
        ZenSpec.replace("common/ui/zen_settings_titlebar", {
            new = function(_self, options)
                options.root_icon = {}
                options.clearStatusRefresh = function(self)
                    self.status_refresh_clears = (self.status_refresh_clears or 0) + 1
                end
                options.clear = function(self) self.was_cleared = true end
                options.init = function(self) self.was_initialized = true end
                return options
            end,
        })
        ZenSpec.replace("ui/size", {
            padding = { large = 12, default = 8 },
        })
        ZenSpec.replace("util", { pathExists = function() return true end })

        ctx.NetworkMgr = {
            wifi_on = true,
            wpa_supplicant = { ctrl_interface = "/var/run/wpa_supplicant/wlan0" },
            isWifiOn = function(self) return self.wifi_on end,
            isConnected = function(self) return self.current_ssid ~= nil end,
            turnOffWifi = function(self)
                self.wifi_on = false
                self.current_ssid = nil
            end,
            turnOnWifi = function(self) self.wifi_on = true return true end,
            getNetworkList = function(self)
                if self.current_ssid then
                    return {{
                        ssid = self.current_ssid,
                        flags = "[WPA2]",
                        password = "saved",
                        signal_quality = 80,
                        connected = true,
                    }}
                end
                return {
                    {
                        ssid = "Home",
                        flags = "[WPA2]",
                        password = "saved",
                        signal_quality = 80,
                        connected = false,
                        wpa_supplicant_id = 1,
                    },
                    {
                        ssid = "Guest",
                        flags = "[WPA2]",
                        password = self.guest_password,
                        signal_quality = 60,
                    },
                }
            end,
            current_ssid = "Home",
            disconnectNetwork = function(self, network)
                self.disconnected = network
            end,
            releaseIP = function(self) self.released = true end,
            saveNetwork = function(self, network) self.saved = network end,
            deleteNetwork = function(self, network) self.deleted = network end,
            authenticateNetwork = function(self, network)
                ctx.authentication_attempts = ctx.authentication_attempts + 1
                self.authenticated = network
                self.current_ssid = ctx.fail_first_auth and ctx.authentication_attempts == 1
                    and "Home" or network.ssid
                return true, "Authenticated"
            end,
            obtainIP = function(self) self.obtained = true end,
            getNetworkInterfaceName = function() return "wlan0" end,
            getCurrentNetwork = function(self) return { ssid = self.current_ssid } end,
            getAllSavedNetworks = function()
                return { readSetting = function() return nil end }
            end,
            hasDefaultRoute = function() return false end,
            queryNetworkState = function(self) self.queried = true end,
        }
        ZenSpec.replace("ui/network/manager", ctx.NetworkMgr)
        ZenSpec.replace("lj-wpaclient/wpaclient", {
            __index = { enableNetworkByID = function() end },
            new = function()
                return {
                    sendCtrlCmd = function(_self, command)
                        assert.are.equal("DISABLE_NETWORK all", command)
                        return "OK\n"
                    end,
                    close = function() end,
                }
            end,
        })
        ZenSpec.replace("liblipclua", {
            init = function(name)
                assert.are.equal("com.github.koreader.networkmgr", name)
                return {
                    set_string_property = function(_self, service, property, value)
                        assert.are.equal("com.lab126.wifid", service)
                        if property == "cmDisconnect" then
                            assert.are.equal("", value)
                            ctx.kindle_disconnects = ctx.kindle_disconnects + 1
                            ctx.NetworkMgr.current_ssid = nil
                        elseif property == "scan" then
                            assert.are.equal("", value)
                            ctx.kindle_scans = ctx.kindle_scans + 1
                            ctx.kindle_scan_state = 1
                        else
                            assert.are.equal("cmConnect", property)
                            local profile
                            for _name, saved in pairs(ctx.native_profiles) do
                                if tostring(saved.netid) == value then profile = saved break end
                            end
                            assert.is_not_nil(profile)
                            ctx.kindle_connects = ctx.kindle_connects + 1
                            ctx.authentication_attempts = ctx.authentication_attempts + 1
                            ctx.NetworkMgr.authenticated = { ssid = profile.essid }
                            ctx.NetworkMgr.current_ssid = ctx.fail_first_auth
                                    and ctx.authentication_attempts == 1 and "Home" or profile.essid
                        end
                    end,
                    get_string_property = function(_self, service, property)
                        assert.are.equal("com.lab126.wifid", service)
                        if property == "scanState" then
                            if ctx.kindle_scan_stays_idle then return "idle" end
                            local states = { "idle", "scanning", "idle" }
                            local state = states[ctx.kindle_scan_state]
                            ctx.kindle_scan_state = ctx.kindle_scan_state + 1
                            return state
                        end
                        assert.are.equal("cmState", property)
                        return "READY"
                    end,
                    close = function() ctx.scan_handle_closes = ctx.scan_handle_closes + 1 end,
                }
            end,
        })
        ZenSpec.replace("libopenlipclua", {
            open_no_name = function()
                local profile_data = {}
                return {
                    new_hasharray = function()
                        return {
                            add_hash = function() end,
                            put_string = function(_self, index, key, value)
                                assert.are.equal(0, index)
                                profile_data[key] = value
                            end,
                            put_int = function(_self, index, key, value)
                                assert.are.equal(0, index)
                                profile_data[key] = value
                            end,
                            destroy = function() end,
                        }
                    end,
                    access_hash_property = function(_self, service, property)
                        assert.are.equal("com.lab126.wifid", service)
                        if property == "scanList" then
                            return {
                                to_table = function()
                                    return {
                                        {
                                            essid = "Home",
                                            key_mgmt = "WPA2-PSK",
                                            signal = 4,
                                            signal_max = 5,
                                        },
                                        {
                                            essid = "Guest",
                                            key_mgmt = ctx.kindle_guest_security,
                                            signal = 3,
                                            signal_max = 5,
                                        },
                                    }
                                end,
                                destroy = function() end,
                            }
                        elseif property == "profileData" then
                            if ctx.profile_read_fails then error("profileData unavailable") end
                            return {
                                to_table = function()
                                    local profiles = {}
                                    for _name, profile in pairs(ctx.native_profiles) do
                                        profiles[#profiles + 1] = profile
                                    end
                                    return profiles
                                end,
                                destroy = function() end,
                            }
                        end
                        assert.are.equal("createProfile", property)
                        assert.is_nil(profile_data.smethod, "Use KOReader's passphrase-based createProfile request")
                        ctx.created_profile = profile_data
                        ctx.native_profiles[profile_data.essid] = {
                            essid = profile_data.essid,
                            netid = 22,
                            psk = profile_data.psk,
                            smethod = profile_data.smethod,
                        }
                        return { destroy = function() end }
                    end,
                    set_int_property = function(_self, service, property, value)
                        assert.are.equal("com.lab126.wifid", service)
                        assert.are.equal("deleteProfile", property)
                        ctx.kindle_deletes = ctx.kindle_deletes + 1
                        ctx.deleted_profile_id = value
                        for name, profile in pairs(ctx.native_profiles) do
                            if profile.netid == value then ctx.native_profiles[name] = nil break end
                        end
                    end,
                    close = function() end,
                }
            end,
        })
        ZenSpec.fake("ui/uimanager", {
            show = function(_self, widget) ctx.shown[#ctx.shown + 1] = widget end,
            close = function(_self, widget) ctx.closed[#ctx.closed + 1] = widget end,
            topdown_widgets_iter = function()
                local index = #ctx.shown + 1
                return function()
                    index = index - 1
                    return ctx.shown[index]
                end
            end,
            setDirty = function(_self, widget)
                widget.repainted_wifi = widget.custom_title_bar.toggle.value_func()
            end,
            broadcastEvent = function(_self, event) ctx.events[#ctx.events + 1] = event.name end,
            tickAfterNext = function(_self, action) ctx.scan_task = action end,
            nextTick = function(_self, action) action() end,
            scheduleIn = function(_self, delay, action, ...)
                if delay == 3 then
                    ctx.follow_up_checks[#ctx.follow_up_checks + 1] = action
                    return
                end
                assert.is_true(delay == 0.25 or delay == 5 / 8)
                local args = { n = select("#", ...), ... }
                ctx.scheduled[#ctx.scheduled + 1] = args.n == 0 and action or setmetatable({ action = action }, {
                    __call = function() return action(unpack(args, 1, args.n)) end,
                })
            end,
            unschedule = function(_self, action)
                for i = #ctx.scheduled, 1, -1 do
                    local task = ctx.scheduled[i]
                    if task == action or type(task) == "table" and task.action == action then
                        table.remove(ctx.scheduled, i)
                    end
                end
            end,
        })
        ZenSpec.replace("ffi/util", {
            template = function(value, ...)
                local args = { ... }
                return (value:gsub("%%(%d)", function(index)
                    return tostring(args[tonumber(index)])
                end))
            end,
            usleep = function(delay)
                if delay == 2 * 1000 * 1000 then
                    ctx.power_cycle_sleeps = ctx.power_cycle_sleeps + 1
                    return
                end
                assert.are.equal(250 * 1000, delay)
                ctx.verification_sleeps = ctx.verification_sleeps + 1
            end,
        })
        ZenSpec.replace("common/core/zen_logger", {
            new = function()
                return {
                    dbg = function(...) ctx.logs[#ctx.logs + 1] = { "dbg", ... } end,
                    warn = function(...) ctx.logs[#ctx.logs + 1] = { "warn", ... } end,
                    isEnabled = function() return true end,
                }
            end,
        })
        ZenSpec.replace("common/ui/icon_menu_item", {
            SETTINGS_CARET_SIZE = 22,
            getSettingsFontSize = function() return 27 end,
            installMenuPatch = function() end,
        })
        ZenSpec.replace("common/ui/icons/inline_icon_map", {
            delete = "delete",
            details = "details",
            edit = "edit",
            wifi_off = "wifi-off",
            wifi_on = "wifi-on",
        })
        ZenSpec.replace("common/core/plugin_root", "/tmp/zen-ui")
        ZenSpec.replace("common/ui/icons/icon_utils", {
            resolveIcon = function(_path, name)
                return "/icons/zen/selected/" .. name .. ".svg"
            end,
            resolveLocalIcon = function(path, name)
                assert.are.equal("/tmp/zen-ui/icons/", path)
                return path .. name .. ".svg"
            end,
        })
        ZenSpec.replace("modules/settings/utils", {
            get_device_ip_address = function()
                ctx.ip_calls = ctx.ip_calls + 1
                if ctx.ip_calls == 1 then return "192.168.1.10" end
                if ctx.ip_calls == 2 then return nil end
                return "10.0.0.20"
            end,
        })
        ZenSpec.fake("gettext")
        ZenSpec.unload("modules/interface/network/switcher")
    end)

    after_each(function()
        for _i, name in ipairs(ctx.module_names) do
            package.loaded[name] = ctx.original_modules[name]
        end
        ZenSpec.unload("modules/interface/network/switcher")
        for _i, entry in ipairs(ctx.logs) do
            for _j, value in pairs(entry) do
                if type(value) == "string" then
                    for _k, private in ipairs({ "Home", "Guest", "guest-password", "192.168.1.10", "10.0.0.20" }) do
                        assert.is_nil(value:find(private, 1, true), "Wi-Fi logs contain private network details")
                    end
                end
            end
        end
    end)

    ctx.finish_scan = function()
        ctx.scan_task()
        ctx.network_menu.custom_title_bar.action.callback()
        while #ctx.scheduled > 0 do table.remove(ctx.scheduled, 1)() end
    end
    return ctx
end
