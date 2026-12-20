-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Wi-Fi switcher on Kobo: connections, reconnects, scans and Forget.
describe("network switcher", function()
    local ctx = require("fixtures/network_switcher")()

    it("logs Kobo link and packet state without probes or network identifiers", function()
        ZenSpec.replace("modules/settings/utils", {
            get_device_ip_address = function() return "192.168.1.23" end,
        })
        local now, input = 0, nil
        ZenSpec.replace("ui/time", { now = function() return now end, to_ms = function(value) return value end })
        package.loaded["ui/uimanager"].event_hook = {
            register = function(_self, name, callback)
                assert.are.equal("InputEvent", name)
                input = callback
            end,
        }
        local enabled = true
        local logger = {
            isEnabled = function() return enabled end,
            dbg = function(...) ctx.logs[#ctx.logs + 1] = { ... } end,
        }
        ZenSpec.replace("common/core/zen_logger", { new = function() return logger end })
        require("modules/interface/network/adapters/kobo").install(ctx.NetworkMgr)
        local values = {
            ["/sys/class/net/wlan0/operstate"] = "up",
            ["/sys/class/net/wlan0/statistics/rx_packets"] = "120",
            ["/sys/class/net/wlan0/statistics/tx_packets"] = "45",
        }
        local opened, files_closed = 0, 0
        local open = stub(io, "open", function(path)
            opened = opened + 1
            if not values[path] then return nil end
            return {
                read = function() return values[path] end,
                close = function() files_closed = files_closed + 1 end,
            }
        end)
        ctx.NetworkMgr.getCurrentNetwork = function() error("Diagnostics must not query wpa_supplicant") end
        ctx.NetworkMgr.canResolveHostnames = function() error("Diagnostics must not send network probes") end

        ctx.NetworkMgr:logWifiDiagnostics("update_start")
        local logged = {}
        for i = 2, #ctx.logs[1], 2 do logged[ctx.logs[1][i]] = ctx.logs[1][i + 1] end
        assert.is_true(logged["ipv4_assigned="])
        assert.is_false(logged["default_route="])
        assert.are.equal("up", logged["operstate="])
        assert.are.equal("120", logged["rx_packets="])
        assert.are.equal("45", logged["tx_packets="])
        assert.are.equal("unavailable", logged["rx_errors="])
        assert.are.equal(3, files_closed)
        for _i, value in ipairs(ctx.logs[1]) do assert.is_not_equal("192.168.1.23", value) end

        now = 4999
        input()
        assert.are.equal(1, #ctx.logs)
        now = 10000
        input()
        assert.are.equal("Kobo Wi-Fi input after idle", ctx.logs[2][1])
        assert.are.equal("input_after_idle", ctx.logs[3][3])
        ctx.NetworkMgr.wifi_on = false
        now = 16000
        input()
        local read_count = opened
        enabled = false
        now = 22000
        input()
        ctx.NetworkMgr:logWifiDiagnostics("update_finish")
        open:revert()
        assert.are.equal(read_count, opened)
        assert.are.equal(3, #ctx.logs)
    end)

    for _i, case in ipairs({
        { name = "accepts an unchanged IP when reconnecting with a default route",
            route = true, connected = true, sleeps = 0 },
        { name = "waits for a default route when reconnecting with an unchanged IP",
            route = true, connected = true, sleeps = 1 },
        { name = "rejects an unchanged IP when reconnecting without a default route",
            route = false, sleeps = 60 },
        { name = "handles a failed route check when reconnecting with an unchanged IP",
            route_error = true, sleeps = 60 },
        { name = "rejects a stale IP and route when switching to another network",
            switch_network = true, route = true, sleeps = 60 },
        { name = "checks the active SSID before accepting an unchanged IP",
            current_ssid = "Guest", route = true, sleeps = 60 },
        { name = "rejects an unchanged IP and route when authentication selects another SSID",
            actual_ssid = "Guest", route = true, sleeps = 60 },
    }) do
        it(case.name, function()
            local ip = "192.168.1.10"
            ZenSpec.replace("modules/settings/utils", {
                get_device_ip_address = function() return ip end,
            })
            ctx.NetworkMgr.hasDefaultRoute = function()
                if case.route_error then error("route unavailable") end
                return case.route and ctx.verification_sleeps >= (case.connected and case.sleeps or 0)
            end
            ctx.NetworkMgr.obtainIP = function(self)
                self.obtained = true
                if case.actual_ssid then self.current_ssid = case.actual_ssid end
            end
            local reported_network, reported_ip
            local Switcher = require("modules/interface/network/switcher")
            assert.is_true(Switcher.open(function(network, address)
                reported_network, reported_ip = network, address
            end))
            if case.switch_network then ctx.finish_scan() else ctx.scan_task() end
            local item = ctx.network_menu.item_table[case.switch_network and 2 or 1]
            local target_ssid = item.network.ssid
            ctx.network_menu:onMenuHold(item)
            ctx.button_dialog.buttons[2][1].callback()
            if case.current_ssid then ctx.NetworkMgr.current_ssid = case.current_ssid end
            local buttons = ctx.password_dialog.buttons[1]
            buttons[#buttons].callback()

            assert.are.equal(case.sleeps, ctx.verification_sleeps)
            assert.is_nil(ctx.NetworkMgr.released)
            assert.is_nil(ctx.NetworkMgr.disconnected)
            if case.connected then
                assert.are.equal(target_ssid, reported_network.ssid)
                assert.are.equal(ip, reported_ip)
                assert.are.equal(target_ssid, ctx.NetworkMgr.lease_ssid)
                assert.are.same({ "NetworkConnecting", "NetworkConnected" }, ctx.events)
            else
                assert.is_nil(reported_network)
                assert.is_nil(reported_ip)
                assert.is_nil(ctx.NetworkMgr.lease_ssid)
                assert.are.same(case.switch_network
                    and { "NetworkConnecting", "NetworkConnecting" }
                    or { "NetworkConnecting" }, ctx.events)
                if case.actual_ssid then
                    assert.are.equal("Connected to Guest instead of Home. The password may be incorrect.",
                        ctx.password_dialog.description)
                else
                    assert.are.equal("Connected to " .. target_ssid
                        .. ", but no IP address or default route was assigned.",
                        ctx.network_menu.item_table[1].text)
                end
            end
        end)
    end

    it("disconnects and clears a connected Kobo network when forgotten", function()
        ZenSpec.fake("device", {
            hasWifiManager = function() return true end,
            isKobo = function() return true end,
        })
        ctx.NetworkMgr.getCurrentNetwork = function()
            return { ssid = "Home", id = 7 }
        end
        ctx.NetworkMgr.getConfiguredNetworks = function() return {} end
        ctx.NetworkMgr.getAllSavedNetworks = function()
            return { readSetting = function()
                return { flags = "[WPA2]", password = "saved" }
            end }
        end
        local disconnect_fails = true
        ctx.NetworkMgr.disconnectNetwork = function(self, network)
            if disconnect_fails then return nil, "WPA client unavailable" end
            self.disconnected = network
            self.current_ssid = nil
        end
        local refreshes = 0
        local Switcher = require("modules/interface/network/switcher")
        assert.is_true(Switcher.open(function() refreshes = refreshes + 1 end))
        ctx.scan_task()
        ctx.network_menu.item_table[1].callback()
        ctx.button_dialog.buttons[4][1].callback()
        ctx.confirm_box.ok_callback()
        assert.is_nil(ctx.NetworkMgr.deleted)
        assert.is_true(ctx.network_menu.item_table[1].network.connected)
        disconnect_fails = false
        ctx.confirm_box.ok_callback()

        assert.are.equal(7, ctx.NetworkMgr.disconnected.wpa_supplicant_id)
        assert.is_true(ctx.NetworkMgr.released)
        assert.are.equal("Home", ctx.NetworkMgr.deleted.ssid)
        assert.are.equal(1, refreshes)
        assert.is_nil(ctx.network_menu.item_table[1].network.saved)
        assert.are.equal("Available", ctx.network_menu.item_table[1]._zen_settings_breadcrumb)
        ctx.network_menu:onMenuHold(ctx.network_menu.item_table[1])
        assert.are.equal(2, #ctx.button_dialog.buttons)
    end)

    it("persists Kobo Forget before deleting KOReader credentials", function()
        ZenSpec.fake("device", {
            hasWifiManager = function() return true end,
            isKobo = function() return true end,
        })
        ctx.NetworkMgr.wpa_supplicant = { ctrl_interface = "/var/run/wpa_supplicant/wlan0" }
        ctx.NetworkMgr.getCurrentNetwork = function(self)
            return self.current_ssid and { ssid = self.current_ssid, id = "7" } or nil
        end
        local profiles = {{ ssid = "Home", id = "7" }, { ssid = "Guest", id = "8" }}
        ctx.NetworkMgr.getConfiguredNetworks = function() return profiles end
        local saved = { flags = "[WPA2]", password = "saved" }
        ctx.NetworkMgr.getAllSavedNetworks = function()
            return { readSetting = function() return saved end }
        end
        ctx.NetworkMgr.deleteNetwork = function(self, network)
            self.deleted = network
            saved = nil
        end
        ctx.NetworkMgr.disconnectNetwork = function() error("profile was already removed") end
        local commands = {}
        local save_fails = true
        ZenSpec.replace("lj-wpaclient/wpaclient", {
            new = function()
                return {
                    sendCtrlCmd = function(_self, command)
                        commands[#commands + 1] = command
                        if command == "REMOVE_NETWORK 7" then
                            profiles = {{ ssid = "Guest", id = "8" }}
                            ctx.NetworkMgr.current_ssid = nil
                        elseif command == "RECONFIGURE" then
                            profiles = {{ ssid = "Home", id = "7" }, { ssid = "Guest", id = "8" }}
                            ctx.NetworkMgr.current_ssid = "Home"
                        elseif command == "SAVE_CONFIG" and save_fails then
                            return "FAIL\n"
                        end
                        return "OK\n"
                    end,
                    close = function() end,
                }
            end,
        })

        local Switcher = require("modules/interface/network/switcher")
        assert.is_true(Switcher.open())
        ctx.scan_task()
        ctx.network_menu.item_table[1].callback()
        ctx.button_dialog.buttons[4][1].callback()
        ctx.confirm_box.ok_callback()
        assert.are.same({ "REMOVE_NETWORK 7", "ENABLE_NETWORK all", "DISCONNECT",
            "SAVE_CONFIG", "RECONFIGURE" }, commands)
        assert.is_nil(ctx.NetworkMgr.deleted)
        assert.is_true(ctx.network_menu.item_table[1].network.connected)

        save_fails = false
        ctx.confirm_box.ok_callback()
        assert.are.same({ "REMOVE_NETWORK 7", "ENABLE_NETWORK all", "DISCONNECT",
            "SAVE_CONFIG", "RECONFIGURE", "REMOVE_NETWORK 7", "ENABLE_NETWORK all",
            "DISCONNECT", "SAVE_CONFIG" }, commands)
        assert.are.same({{ ssid = "Guest", id = "8" }}, profiles)
        assert.are.equal("Home", ctx.NetworkMgr.deleted.ssid)
        assert.is_true(ctx.NetworkMgr.released)
        assert.are.equal("Available", ctx.network_menu.item_table[1]._zen_settings_breadcrumb)
        ctx.network_menu.item_table[1].callback()
        assert.is_not_nil(ctx.password_dialog)
    end)

    it("keeps the normal Kobo reconnect fallback for scans, preferred networks and profile failures", function()
        local profiles, saved, rejected
        local reconnects, selected, completed = 0, 0, 0
        ctx.NetworkMgr.wpa_supplicant = { ctrl_interface = "/test/wlan0" }
        ctx.NetworkMgr.getConfiguredNetworks = function() return profiles end
        ctx.NetworkMgr.getAllSavedNetworks = function() return ZenSpec.memorySettings(saved) end
        ctx.NetworkMgr.reconnectOrShowNetworkMenu = function(_self, callback, interactive)
            assert.is_true(interactive)
            reconnects = reconnects + 1
            callback()
            return "fallback"
        end
        ZenSpec.replace("lj-wpaclient/wpaclient", {
            new = function()
                return {
                    attach = function() return true end,
                    sendCtrlCmd = function(_self, command)
                        if command == "SELECT_NETWORK 7" then
                            selected = selected + 1
                            return rejected and "FAIL" or "OK"
                        end
                        return "OK"
                    end,
                    getConnectedNetwork = function() return { id = "7" } end,
                    close = function() end,
                }
            end,
        })
        require("modules/interface/network/adapters/kobo").install(ctx.NetworkMgr)
        for _i, case in ipairs({ "none", "multiple", "preferred", "scan", "rejected", "single" }) do
            profiles = case == "none" and {} or {{ ssid = "Home", id = "7" }}
            if case == "multiple" then profiles[2] = { ssid = "Guest", id = "8" } end
            saved = case == "preferred" and { Guest = { password = "saved" } } or {}
            rejected = case == "rejected"
            ctx.NetworkMgr.wifi_toggle_long_press = case == "scan"
            local result = ctx.NetworkMgr:reconnectOrShowNetworkMenu(function() completed = completed + 1 end, true)
            assert.are.equal(case == "single" and true or "fallback", result)
            assert.are.equal(_i, completed)
        end
        assert.are.equal(5, reconnects)
        assert.are.equal(2, selected)
        assert.are.equal("Home", ctx.NetworkMgr.lease_ssid)
        assert.is_true(ctx.NetworkMgr.obtained)
    end)

    it("reuses a Kobo-configured network after disconnect without a KOReader password", function()
        ZenSpec.fake("device", {
            hasWifiManager = function() return true end,
            isKobo = function() return true end,
        })
        ctx.NetworkMgr.wpa_supplicant = { ctrl_interface = "/var/run/wpa_supplicant/wlan0" }
        ctx.NetworkMgr.getCurrentNetwork = function(self)
            return self.current_ssid and { ssid = self.current_ssid, id = "7" } or nil
        end
        ctx.NetworkMgr.getConfiguredNetworks = function()
            return {{ ssid = "Home", id = "7" }}
        end
        ctx.NetworkMgr.getNetworkList = function()
            return {{ ssid = "Home", flags = "[WPA2]", signal_quality = 80 }}
        end
        ctx.NetworkMgr.disconnectNetwork = function() error("Kobo profile must be preserved") end
        local commands = {}
        local association_checks = 0
        ZenSpec.replace("lj-wpaclient/wpaclient", {
            __index = { enableNetworkByID = function() end },
            new = function(path)
                assert.are.equal("/var/run/wpa_supplicant/wlan0", path)
                return {
                    sendCtrlCmd = function(_self, command)
                        commands[#commands + 1] = command
                        if command == "DISCONNECT" then ctx.NetworkMgr.current_ssid = nil end
                        if command == "SELECT_NETWORK 7" then ctx.NetworkMgr.current_ssid = "Home" end
                        return "OK\n"
                    end,
                    getConnectedNetwork = function()
                        association_checks = association_checks + 1
                        if association_checks == 1 then return nil end
                        return ctx.NetworkMgr.current_ssid and { id = "7" } or nil
                    end,
                    attach = function() return true end,
                    readAllEvents = function() end,
                    close = function() end,
                }
            end,
        })

        local Switcher = require("modules/interface/network/switcher")
        assert.is_true(Switcher.open())
        ctx.scan_task()
        ctx.network_menu.item_table[1].callback()
        ctx.button_dialog.buttons[2][1].callback()
        assert.are.same({ "DISCONNECT" }, commands)
        assert.is_true(ctx.NetworkMgr.released)
        assert.are.equal("Saved", ctx.network_menu.item_table[1]._zen_settings_breadcrumb)

        assert.is_true(Switcher.open())
        ctx.scan_task()
        assert.are.equal("Saved · 80%", ctx.network_menu.item_table[1]._zen_settings_breadcrumb)
        ctx.network_menu:onMenuHold(ctx.network_menu.item_table[1])
        assert.is_truthy(ctx.button_dialog.buttons[3][1].text:find("Forget", 1, true))
        ctx.network_menu.item_table[1].callback()
        assert.is_nil(ctx.password_dialog)
        assert.are.same({ "DISCONNECT", "DISABLE_NETWORK all", "SELECT_NETWORK 7",
            "ENABLE_NETWORK all" }, commands)
        assert.are.equal(2, association_checks)
        assert.are.equal(1, ctx.verification_sleeps)
        assert.is_nil(ctx.NetworkMgr.authenticated)
        assert.are.equal("Connected · 80%", ctx.network_menu.item_table[1]._zen_settings_breadcrumb)

        ctx.network_menu.item_table[1].callback()
        ctx.button_dialog.buttons[2][1].callback()
        ctx.ip_calls = 0
        ctx.password_dialog.buttons[1][3].callback()
        assert.are.equal("guest-password", ctx.NetworkMgr.authenticated.password)
        assert.are.same({ "DISCONNECT", "DISABLE_NETWORK all", "SELECT_NETWORK 7",
            "ENABLE_NETWORK all" }, commands)
    end)

    for _i, case in ipairs({
        { name = "keeps a successful Kobo DHCP lease", success_on = 1, attempts = 1, connected = true },
        { name = "keeps Kobo local IPv4 connectivity without a default route",
            success_on = 1, attempts = 1, connected = true, address = "192.168.1.10" },
        { name = "retries Kobo DHCP once after a timeout", success_on = 2, attempts = 2, connected = true },
        { name = "rejects Kobo link-local connectivity after both DHCP attempts fail",
            success_on = 3, attempts = 2, connected = false },
    }) do
        it(case.name, function()
            local attempts = 0
            ctx.NetworkMgr.obtainIP = function(self)
                assert.are.equal(ctx.NetworkMgr, self)
                attempts = attempts + 1
            end
            ZenSpec.replace("modules/settings/utils", {
                get_device_ip_address = function()
                    return attempts >= case.success_on and case.address or nil
                end,
            })
            ctx.NetworkMgr.hasDefaultRoute = function()
                return not case.address and attempts >= case.success_on
            end
            local Kobo = require("modules/interface/network/adapters/kobo")
            Kobo.install(ctx.NetworkMgr)
            local obtain_ip, is_connected = ctx.NetworkMgr.obtainIP, ctx.NetworkMgr.isConnected
            Kobo.install(ctx.NetworkMgr)
            assert.are.equal(obtain_ip, ctx.NetworkMgr.obtainIP)
            assert.are.equal(is_connected, ctx.NetworkMgr.isConnected)
            assert.is_false(ctx.NetworkMgr:isConnected())

            ctx.NetworkMgr:obtainIP()

            assert.are.equal(case.attempts, attempts)
            assert.are.equal(case.connected, ctx.NetworkMgr:isConnected())
            ctx.NetworkMgr.current_ssid = nil
            assert.is_false(ctx.NetworkMgr:isConnected())
        end)
    end

    for _i, recovered in ipairs({ false, true }) do
        it(recovered and "recovers a timed-out Nickel profile without KOReader credentials"
                or "stops a timed-out Nickel profile after one radio reset", function()
            ctx.NetworkMgr.wpa_supplicant = { ctrl_interface = "/var/run/wpa_supplicant/wlan0" }
            local resets, starts = 0, 0
            ctx.NetworkMgr.getConfiguredNetworks = function()
                return {{ ssid = "Home", id = resets == 0 and "7" or "9" }}
            end
            ctx.NetworkMgr.turnOffWifi = function() resets = resets + 1 end
            ctx.NetworkMgr.reconnectOrShowNetworkMenu = function() error("Must not recurse into authentication") end
            local reconnect = ctx.NetworkMgr.reconnectOrShowNetworkMenu
            ctx.NetworkMgr.turnOnWifi = function(self)
                starts = starts + 1
                return self:reconnectOrShowNetworkMenu()
            end
            ctx.NetworkMgr.authenticateNetwork = function() error("Nickel password is unavailable in KOReader") end
            local commands = {}
            local selected
            ZenSpec.replace("lj-wpaclient/wpaclient", {
                new = function()
                    return {
                        sendCtrlCmd = function(_self, command)
                            commands[#commands + 1] = command
                            if command == "SELECT_NETWORK 9" then selected = "9" end
                            return "OK\n"
                        end,
                        getConnectedNetwork = function()
                            if recovered and selected then return { id = selected } end
                            return nil, "ASSOCIATING"
                        end,
                        attach = function() return true end,
                        readAllEvents = function() end,
                        close = function() end,
                    }
                end,
            })
            local Kobo = require("modules/interface/network/adapters/kobo")
            local adapter = Kobo.new(ctx.NetworkMgr, require("common/core/zen_logger").new())
            local network = { ssid = "Home", wpa_supplicant_id = "4" }
            local connected, reason = adapter.connect(network)
            assert.are.equal(recovered, connected)
            assert.are.equal(recovered and "Authenticated" or "Timed out", reason)
            assert.are.equal(recovered and 120 or 240, ctx.verification_sleeps)
            assert.are.equal(1, resets)
            assert.are.equal(1, starts)
            assert.are.equal(reconnect, ctx.NetworkMgr.reconnectOrShowNetworkMenu)
            assert.is_nil(network.password)
            assert.is_nil(ctx.NetworkMgr.saved)
            assert.is_nil(ctx.NetworkMgr.deleted)
            if recovered then
                assert.are.equal("9", network.wpa_supplicant_id)
                assert.are.same({ "SELECT_NETWORK 7", "ENABLE_NETWORK all", "DISCONNECT",
                    "SELECT_NETWORK 9", "ENABLE_NETWORK all" }, commands)
            else
                assert.are.same({ "SELECT_NETWORK 7", "ENABLE_NETWORK all", "DISCONNECT",
                    "SELECT_NETWORK 9", "ENABLE_NETWORK all", "DISCONNECT" }, commands)
            end
        end)
    end

    for _i, case in ipairs({
        { name = "retries a rejected Kobo handshake once", failures = 2,
            message = "WPA: 4-Way Handshake failed - pre-shared key may be incorrect" },
        { name = "retries a rejected Kobo password once", failures = 2,
            message = 'CTRL-EVENT-SSID-TEMP-DISABLED id=7 ssid="Home" reason=WRONG_KEY' },
    }) do
        it(case.name .. " and asks for a new password", function()
            ZenSpec.fake("device", {
                hasWifiManager = function() return true end,
                isKobo = function() return true end,
            })
            ctx.NetworkMgr.current_ssid = nil
            ctx.NetworkMgr.wpa_supplicant = { ctrl_interface = "/var/run/wpa_supplicant/wlan0" }
            ctx.NetworkMgr.getConfiguredNetworks = function()
                return {{ ssid = "Home", id = "7" }}
            end
            ctx.NetworkMgr.getNetworkList = function()
                return {{ ssid = "Home", flags = "[WPA2]", password = "saved", signal_quality = 80 }}
            end
            local commands = {}
            local polls = 0
            local attached = false
            local client_closed = false
            ZenSpec.replace("lj-wpaclient/wpaclient", {
                __index = { enableNetworkByID = function() end },
                new = function()
                    return {
                        attach = function() attached = true return true end,
                        sendCtrlCmd = function(_self, command)
                            if command == "DISABLE_NETWORK all" then return "OK\n" end
                            assert.is_true(attached)
                            commands[#commands + 1] = command
                            return "OK\n", 3
                        end,
                        getConnectedNetwork = function() return nil end,
                        readAllEvents = function()
                            polls = polls + 1
                            return {{
                                msg = polls == 1
                                    and "CTRL-EVENT-DISCONNECTED reason=3 locally_generated=1"
                                    or case.message,
                                isAuthFailed = function(self)
                                    return self.msg:find("CTRL-EVENT-DISCONNECTED", 1, true) ~= nil
                                end,
                            }}
                        end,
                        close = function() client_closed = true end,
                    }
                end,
            })

            local Switcher = require("modules/interface/network/switcher")
            assert.is_true(Switcher.open())
            ctx.scan_task()
            ctx.network_menu.item_table[1].callback()
            assert.are.equal(case.failures + 1, polls)
            assert.is_true(client_closed)
            assert.are.same({ "SELECT_NETWORK 7", "ENABLE_NETWORK all", "DISCONNECT" }, commands)
            local stopped
            for _j, entry in ipairs(ctx.logs) do
                if entry[2] == "Kobo authentication stopped" then stopped = entry end
            end
            assert.are.same({ "dbg", "Kobo authentication stopped", "accepted=", true,
                "error_present=", false }, stopped)
            assert.is_nil(ctx.NetworkMgr.deleted)
            assert.is_nil(ctx.NetworkMgr.obtained)
            assert.are.equal("Home", ctx.password_dialog.title)
            assert.are.equal("Failed to authenticate", ctx.password_dialog.description)
            assert.are.equal("saved", ctx.password_dialog.input)

            ctx.ip_calls = 0
            ctx.password_dialog.buttons[1][3].callback()
            assert.are.equal("guest-password", ctx.NetworkMgr.authenticated.password)
            assert.are.equal("Connected · 80%", ctx.network_menu.item_table[1]._zen_settings_breadcrumb)
            assert.are.equal(case.failures + 1, polls)
        end)
    end

    it("logs Kobo rejection codes without identifiers and keeps retrying transient failures", function()
        ctx.NetworkMgr.wpa_supplicant = { ctrl_interface = "/var/run/wpa_supplicant/wlan0" }
        local polls = 0
        local messages = {
            "CTRL-EVENT-ASSOC-REJECT bssid=aa:bb:cc:dd:ee:ff status_code=16",
            "Authentication with aa:bb:cc:dd:ee:ff timed out.",
            "CTRL-EVENT-DISCONNECTED bssid=aa:bb:cc:dd:ee:ff reason=3 locally_generated=0",
            'CTRL-EVENT-SSID-TEMP-DISABLED id=7 ssid="Home" reason=CONN_FAILED',
        }
        ZenSpec.replace("lj-wpaclient/wpaclient", {
            new = function()
                return {
                    attach = function() return true end,
                    sendCtrlCmd = function() return "OK\n" end,
                    getConnectedNetwork = function()
                        if polls == 4 then return { id = "7" } end
                    end,
                    readAllEvents = function()
                        polls = polls + 1
                        return {{
                            msg = messages[polls],
                            isAuthFailed = function() return true end,
                        }}
                    end,
                    close = function() end,
                }
            end,
        })
        local adapter = require("modules/interface/network/adapters/kobo").new(
            ctx.NetworkMgr, require("common/core/zen_logger").new())
        assert.is_true(adapter.connect({ ssid = "Home", wpa_supplicant_id = "7" }))
        assert.are.equal(4, polls)
        local diagnostics = {}
        for _i, entry in ipairs(ctx.logs) do
            if entry[2] == "Kobo authentication event" then diagnostics[#diagnostics + 1] = entry end
            for _j, value in pairs(entry) do
                if type(value) == "string" then assert.is_nil(value:find("aa:bb:cc:dd:ee:ff", 1, true)) end
            end
        end
        assert.are.same({
            { "dbg", "Kobo authentication event", "event=", "CTRL-EVENT-ASSOC-REJECT",
                "status_code=", 16, "reason_code=", nil, "locally_generated=", nil, "wrong_key=", false },
            { "dbg", "Kobo authentication event", "event=", "CTRL-EVENT-DISCONNECTED",
                "status_code=", nil, "reason_code=", 3, "locally_generated=", 0, "wrong_key=", false },
            { "dbg", "Kobo authentication event", "event=", "CTRL-EVENT-SSID-TEMP-DISABLED",
                "status_code=", nil, "reason_code=", nil, "locally_generated=", nil, "wrong_key=", false },
        }, diagnostics)
    end)

    it("resets a stalled Kobo radio once with the same KOReader-only credentials", function()
        local attempts, resets, starts = 0, 0, 0
        local network = { ssid = "Home", password = "saved", psk = "saved-psk" }
        ctx.NetworkMgr.current_ssid = nil
        ctx.NetworkMgr.authenticateNetwork = function(_self, candidate)
            attempts = attempts + 1
            assert.are.equal(network, candidate)
            assert.are.equal("saved", candidate.password)
            assert.are.equal("saved-psk", candidate.psk)
            return attempts > 1, attempts == 1 and "Timed out" or "Authenticated"
        end
        ctx.NetworkMgr.turnOffWifi = function() resets = resets + 1 end
        ctx.NetworkMgr.reconnectOrShowNetworkMenu = function() error("Must not recurse into authentication") end
        ctx.NetworkMgr.turnOnWifi = function(self)
            starts = starts + 1
            return self:reconnectOrShowNetworkMenu()
        end
        local Kobo = require("modules/interface/network/adapters/kobo")
        Kobo.install(ctx.NetworkMgr)
        local reconnect = ctx.NetworkMgr.reconnectOrShowNetworkMenu
        assert.is_true(ctx.NetworkMgr:authenticateNetwork(network))
        assert.are.equal(2, attempts)
        assert.are.equal(1, resets)
        assert.are.equal(1, starts)
        assert.are.equal(reconnect, ctx.NetworkMgr.reconnectOrShowNetworkMenu)

        attempts = 0
        ctx.NetworkMgr._zen_kobo_authenticate = function() attempts = attempts + 1 return false, "Timed out" end
        assert.is_false(ctx.NetworkMgr:authenticateNetwork(network))
        assert.are.equal(2, attempts)
        assert.are.equal(2, resets)
        assert.are.equal(reconnect, ctx.NetworkMgr.reconnectOrShowNetworkMenu)
    end)

    it("cancels a pending connection before scanning Kobo networks", function()
        ZenSpec.fake("device", {
            hasWifiManager = function() return true end,
            isKobo = function() return true end,
        })
        ctx.NetworkMgr.current_ssid = nil
        ctx.NetworkMgr.pending_connection = true
        local cancellations = 0
        ctx.NetworkMgr.cancelWifiOperations = function(self)
            cancellations = cancellations + 1
            self.pending_connection = false
        end
        local action, callback, scans = nil, nil, 0
        local get_networks = ctx.NetworkMgr.getNetworkList
        ctx.NetworkMgr.getNetworkList = function(self)
            scans = scans + 1
            return get_networks(self)
        end
        ctx.NetworkMgr.runWifiAsync = function(_self, work, complete, queued_only)
            assert.is_true(queued_only)
            assert.is_false(ctx.NetworkMgr.pending_connection)
            action, callback = work, complete
        end
        assert.is_true(require("modules/interface/network/switcher").open())
        ctx.scan_task()
        assert.are.equal(0, scans)
        assert.are.equal("Searching for networks…", ctx.network_menu.item_table[1].text)
        ctx.network_menu.custom_title_bar.action.callback()
        assert.are.equal(2, cancellations)
        callback(action())
        assert.are.equal(1, scans)
        assert.are.equal("Home", ctx.network_menu.item_table[1].text)
        assert.is_false(ctx.NetworkMgr.pending_connection)
        assert.are.equal(2, cancellations)
        ctx.network_menu.custom_title_bar.action.callback()
        callback(nil, "Scan failed")
        assert.are.equal(1, scans)
        assert.are.equal("Scan failed", ctx.network_menu.item_table[1].text)
    end)

    it("lets Search cancel manual connection work and a pending power change", function()
        ZenSpec.fake("device", {
            hasWifiManager = function() return true end,
            isKobo = function() return true end,
        })
        ctx.NetworkMgr.current_ssid = nil
        local pending, cancellations, shutting_down = nil, 0, false
        ctx.NetworkMgr.runWifiAsync = function(self, action, callback, queued_only)
            if queued_only then
                if shutting_down then self.wifi_on = false end
                return callback(action())
            end
            pending = callback
        end
        ctx.NetworkMgr.cancelWifiOperations = function(self)
            cancellations = cancellations + 1
            pending = nil
            self.pending_connection = false
        end
        require("modules/interface/network/switcher").open()
        ctx.scan_task()
        ctx.network_menu.item_table[1].callback()
        assert.is_function(pending)
        ctx.network_menu.custom_title_bar.action.callback()
        assert.is_nil(pending)
        assert.are.equal("Home", ctx.network_menu.item_table[1].text)

        ctx.NetworkMgr.toggleWifiOff = function(_self, callback)
            pending = callback
            shutting_down = true
        end
        ctx.network_menu.custom_title_bar.toggle.callback()
        assert.is_function(pending)
        ctx.network_menu.custom_title_bar.action.callback()
        assert.is_nil(pending)
        assert.is_true(ctx.NetworkMgr.wifi_on)
        assert.are.equal("Home", ctx.network_menu.item_table[1].text)
        assert.are.equal(3, cancellations)
    end)

    it("finishes interrupted Kobo radio startup before scanning", function()
        ZenSpec.fake("device", {
            hasWifiManager = function() return true end,
            isKobo = function() return true end,
        })
        ctx.NetworkMgr.current_ssid = nil
        local ready, starts = false, 0
        package.loaded["util"].pathExists = function() return ready end
        ctx.NetworkMgr.turnOnWifi = function()
            ready = true
            starts = starts + 1
            return true
        end
        ctx.NetworkMgr.runWifiAsync = function(_self, action, callback) callback(action()) end
        require("modules/interface/network/switcher").open()
        ctx.scan_task()
        assert.are.equal(1, starts)
        assert.are.equal("Home", ctx.network_menu.item_table[1].text)
    end)

    it("pauses Kobo automatic connections during a scan and resumes the selected profile", function()
        ctx.NetworkMgr.current_ssid = nil
        ctx.NetworkMgr.getConfiguredNetworks = function()
            return {{ ssid = "Home", id = "7" }, { ssid = "Guest", id = "8" }}
        end
        local commands, selected = {}, nil
        ZenSpec.replace("lj-wpaclient/wpaclient", {
            new = function()
                return {
                    sendCtrlCmd = function(_self, command)
                        commands[#commands + 1] = command
                        if command == "SELECT_NETWORK 8" then selected = "8" end
                        return "OK\n"
                    end,
                    getConnectedNetwork = function() return selected and { id = selected } end,
                    attach = function() return true end,
                    close = function() end,
                }
            end,
        })
        local adapter = require("modules/interface/network/adapters/kobo").new(ctx.NetworkMgr,
            package.loaded["common/core/zen_logger"].new())
        assert.are.equal(2, #adapter.getNetworkList())
        assert.is_nil(selected)
        assert.is_true(adapter.connect({ ssid = "Guest" }))
        assert.are.same({ "DISABLE_NETWORK all", "SELECT_NETWORK 8", "ENABLE_NETWORK all" }, commands)
        assert.is_nil(ctx.NetworkMgr.deleted)
    end)

    it("preserves a working Kobo connection when searching", function()
        ZenSpec.replace("lj-wpaclient/wpaclient", {
            new = function() error("A scan must not disable connected profiles") end,
        })
        local adapter = require("modules/interface/network/adapters/kobo").new(ctx.NetworkMgr,
            package.loaded["common/core/zen_logger"].new())
        assert.are.equal("Home", adapter.getNetworkList()[1].ssid)
        assert.are.equal("Home", ctx.NetworkMgr.current_ssid)
    end)

    it("keeps paused Kobo profiles enabled on disk when forgetting another network", function()
        ctx.NetworkMgr.current_ssid = nil
        ctx.NetworkMgr.getConfiguredNetworks = function()
            return {{ ssid = "Home", id = "7" }, { ssid = "Guest", id = "8" }}
        end
        local commands, paused = {}, false
        ZenSpec.replace("lj-wpaclient/wpaclient", {
            new = function()
                return {
                    sendCtrlCmd = function(_self, command)
                        commands[#commands + 1] = command
                        if command == "DISABLE_NETWORK all" then paused = true end
                        if command == "ENABLE_NETWORK all" then paused = false end
                        if command == "SAVE_CONFIG" then assert.is_false(paused) end
                        return "OK\n"
                    end,
                    close = function() end,
                }
            end,
        })
        local adapter = require("modules/interface/network/adapters/kobo").new(ctx.NetworkMgr,
            package.loaded["common/core/zen_logger"].new())
        adapter.getNetworkList()
        assert.is_true(paused)
        assert.is_true(adapter.forgetNetwork({ ssid = "Guest" }))
        assert.are.same({ "DISABLE_NETWORK all", "REMOVE_NETWORK 8", "ENABLE_NETWORK all",
            "DISCONNECT", "SAVE_CONFIG" }, commands)
    end)

    it("keeps saved Kobo credentials after a connection timeout", function()
        ZenSpec.fake("device", {
            hasWifiManager = function() return true end,
            isKobo = function() return true end,
        })
        ctx.NetworkMgr.current_ssid = nil
        local complete
        ctx.NetworkMgr.runWifiAsync = function(_self, action, callback, queued_only)
            if queued_only then return callback(action()) end
            complete = callback
        end
        assert.is_true(require("modules/interface/network/switcher").open())
        ctx.scan_task()
        local network = ctx.network_menu.item_table[1].network
        ctx.network_menu.item_table[1].callback()
        complete({ failure = "authentication", auth_error = "Timed out" })
        assert.is_nil(ctx.password_dialog)
        assert.is_nil(ctx.NetworkMgr.deleted)
        assert.are.equal("saved", network.password)
        assert.are.equal("Timed out", ctx.network_menu.item_table[1].text)
    end)

    it("shows one Kobo network across bands and clears its credentials on Forget", function()
        ZenSpec.fake("device", {
            hasWifiManager = function() return true end,
            isKobo = function() return true end,
        })
        ctx.NetworkMgr.current_ssid = nil
        ctx.NetworkMgr.getConfiguredNetworks = function() return {} end
        local saved = ZenSpec.memorySettings()
        ctx.NetworkMgr.getAllSavedNetworks = function() return saved end
        ctx.NetworkMgr.saveNetwork = function(_self, network)
            saved:saveSetting(network.ssid, { password = network.password, psk = network.psk })
        end
        ctx.NetworkMgr.deleteNetwork = function(_self, network) saved:delSetting(network.ssid) end
        ctx.NetworkMgr.disconnectNetwork = function(self) self.current_ssid = nil end
        local connected_band
        ctx.NetworkMgr.getNetworkList = function()
            local credentials = saved:readSetting("Home")
            return {
                { ssid = "Home", flags = "[WPA2]", bssid = "strong", signal_quality = 68,
                    password = credentials and credentials.password },
                { ssid = "Home", flags = "[WPA2]", bssid = "weak", signal_quality = 58,
                    password = credentials and credentials.password, connected = connected_band },
                { ssid = "Other", flags = "[WPA2]", signal_quality = 20 },
            }
        end
        local Switcher = require("modules/interface/network/switcher")
        assert.is_true(Switcher.open())
        ctx.scan_task()
        assert.are.equal(2, #ctx.network_menu.item_table)
        assert.are.equal(68, ctx.network_menu.item_table[1].network.signal_quality)
        ctx.network_menu.item_table[1].callback()
        ctx.password_dialog.buttons[1][2].callback()
        assert.are.equal("Connected · 68%", ctx.network_menu.item_table[1]._zen_settings_breadcrumb)
        assert.is_false(ctx.network_menu.item_table[2].network.connected)

        connected_band = true
        ctx.network_menu.custom_title_bar.action.callback()
        assert.are.equal(2, #ctx.network_menu.item_table)
        assert.are.equal("Connected · 58%", ctx.network_menu.item_table[1]._zen_settings_breadcrumb)
        ctx.network_menu.item_table[1].callback()
        ctx.button_dialog.buttons[4][1].callback()
        ctx.confirm_box.ok_callback()
        assert.is_nil(saved:readSetting("Home"))
        assert.are.equal("58%", ctx.network_menu.item_table[1]._zen_settings_breadcrumb)
        ctx.password_dialog = nil
        ctx.network_menu.item_table[1].callback()
        assert.are.equal("", ctx.password_dialog.input)
    end)

    for _i, state in ipairs({ "DISCONNECTED", "INACTIVE" }) do
        it("retries an empty Kobo scan in " .. state .. " state", function()
            ZenSpec.fake("device", {
                hasWifiManager = function() return true end,
                isKobo = function() return true end,
            })
            ctx.NetworkMgr.current_ssid = nil
            ctx.NetworkMgr.wpa_supplicant = { ctrl_interface = "/var/run/wpa_supplicant/wlan0" }
            ctx.NetworkMgr.getConfiguredNetworks = function() return {} end
            local scans = 0
            local commands = {}
            local resumed = state ~= "DISCONNECTED"
            ctx.NetworkMgr.getNetworkList = function()
                scans = scans + 1
                if scans == 1 or not resumed then return {} end
                return {{ ssid = "Home", flags = "[WPA2]", signal_quality = 68 }}
            end
            ZenSpec.replace("lj-wpaclient/wpaclient", {
                new = function()
                    return {
                        getStatus = function() return { wpa_state = state } end,
                        sendCtrlCmd = function(_self, command)
                            commands[#commands + 1] = command
                            resumed = true
                            return "OK\n"
                        end,
                        close = function() ctx.scan_handle_closes = ctx.scan_handle_closes + 1 end,
                    }
                end,
            })
            assert.is_true(require("modules/interface/network/switcher").open())
            ctx.scan_task()
            assert.are.equal(2, scans)
            assert.are.same(state == "DISCONNECTED" and { "DISABLE_NETWORK all", "RECONNECT" }
                or { "DISABLE_NETWORK all" }, commands)
            assert.are.equal(2, ctx.scan_handle_closes)
            assert.are.equal("Home", ctx.network_menu.item_table[1].text)
        end)
    end

    it("resumes Kobo password authentication after Disconnect and Forget", function()
        ctx.NetworkMgr.wpa_supplicant = { ctrl_interface = "/var/run/wpa_supplicant/wlan0" }
        local profiles = {{ ssid = "Home", id = "7" }, { ssid = "Other", id = "8" }}
        ctx.NetworkMgr.getConfiguredNetworks = function() return profiles end
        local disconnected = false
        local current_id = "7"
        local other_enabled = true
        local auth_client
        local attached = false
        local removed_network
        local WpaClient = { __index = {} }
        WpaClient.new = function()
            return setmetatable({}, WpaClient)
        end
        local methods = WpaClient.__index
        methods.sendCtrlCmd = function(_self, command)
            if command == "DISCONNECT" then
                disconnected = true
                current_id = nil
            elseif command == "REMOVE_NETWORK 7" then
                table.remove(profiles, 1)
            elseif command == "SELECT_NETWORK 9" then
                assert.is_true(attached)
                disconnected = false
                other_enabled = false
                current_id = "9"
            elseif command == "ENABLE_NETWORK all" then
                other_enabled = true
            elseif command == "ENABLE_NETWORK 9" and not disconnected then
                current_id = "9"
            end
            return "OK\n"
        end
        methods.enableNetworkByID = function(self, id)
            return self:sendCtrlCmd("ENABLE_NETWORK " .. id)
        end
        local original_enable = methods.enableNetworkByID
        methods.addNetwork = function(self)
            auth_client = self
            return "9"
        end
        methods.setNetwork = function(_self, id, key, value)
            assert.are.equal("9", id)
            assert.are.equal(key == "ssid" and "Home" or "new-psk", value)
            return "OK"
        end
        methods.getConnectedNetwork = function()
            if current_id then return { id = current_id, ssid = "Home" } end
            return nil, "DISCONNECTED"
        end
        methods.attach = function() attached = true return true end
        methods.readEvent = function() end
        methods.readAllEvents = function() return {} end
        methods.waitForEvent = function() end
        methods.removeNetwork = function(_self, id) removed_network = id end
        methods.close = function(self) self.closed = true attached = false end
        ZenSpec.replace("lj-wpaclient/wpaclient", WpaClient)
        ZenSpec.replace("ffi/crypto", {
            pbkdf2_hmac_sha1 = function(password, ssid)
                assert.are.equal("new-password", password)
                assert.are.equal("Home", ssid)
                return "new-psk"
            end,
        })
        ZenSpec.replace("ffi/sha2", { bin_to_hex = function(value) return value end })
        ZenSpec.replace("util", {})
        ZenSpec.unload("ui/network/wpa_supplicant")
        ctx.NetworkMgr.authenticateNetwork = require("ui/network/wpa_supplicant").authenticateNetwork
        local Kobo = require("modules/interface/network/adapters/kobo")
        local adapter = Kobo.new(ctx.NetworkMgr, require("common/core/zen_logger").new())
        local network = { ssid = "Home", wpa_supplicant_id = "7", password = "new-password" }

        assert.is_true(adapter.disconnect(network, true))
        assert.is_true(adapter.forgetNetwork(network))
        assert.is_true(adapter.connect(network, true))
        assert.is_false(disconnected)
        assert.are.equal("9", network.wpa_supplicant_id)
        assert.are.equal("new-psk", ctx.NetworkMgr.saved.psk)
        assert.are.same({{ ssid = "Other", id = "8" }}, profiles)
        assert.is_true(other_enabled)
        assert.is_true(auth_client.closed)
        assert.are.equal(original_enable, methods.enableNetworkByID)

        assert.is_true(adapter.disconnect(network, true))
        local reconnected, reconnect_error = ctx.NetworkMgr:authenticateNetwork(network)
        assert.is_false(reconnected)
        assert.are.equal("Timed out", reconnect_error)
        assert.is_true(disconnected)

        Kobo.install(ctx.NetworkMgr)
        local installed_authenticate = ctx.NetworkMgr.authenticateNetwork
        Kobo.install(ctx.NetworkMgr)
        assert.are.equal(installed_authenticate, ctx.NetworkMgr.authenticateNetwork)
        assert.is_true(ctx.NetworkMgr:authenticateNetwork(network))
        assert.is_false(disconnected)
        assert.is_nil(ctx.password_dialog)
        assert.is_true(other_enabled)
        assert.is_true(auth_client.closed)
        assert.are.equal(original_enable, methods.enableNetworkByID)

        local failure_events = 0
        removed_network = nil
        local show = require("ui/uimanager").show
        methods.getConnectedNetwork = function() return nil, "4WAY_HANDSHAKE" end
        methods.readEvent = function()
            error("Password authentication should read events in order")
        end
        methods.readAllEvents = function(_self, queued)
            failure_events = failure_events + 1
            queued[1] = {
                msg = failure_events == 1
                    and "CTRL-EVENT-DISCONNECTED reason=3 locally_generated=1"
                    or 'CTRL-EVENT-SSID-TEMP-DISABLED id=9 ssid="Home" reason=WRONG_KEY',
                isAuthFailed = function(self)
                    return self.msg:find("CTRL-EVENT-DISCONNECTED", 1, true) ~= nil
                end,
                isAuthSuccessful = function() return false end,
                isScanEvent = function() return false end,
            }
            return queued
        end
        local authenticated, err = adapter.connect(network, true)
        assert.is_false(authenticated)
        assert.are.equal("Failed to authenticate", err)
        assert.are.equal(3, failure_events)
        assert.are.equal("9", removed_network)
        assert.is_true(disconnected)
        assert.is_true(other_enabled)
        assert.is_true(auth_client.closed)
        assert.are.equal(original_enable, methods.enableNetworkByID)
        assert.are.equal(show, require("ui/uimanager").show)
        assert.are.equal(ctx.shown[#ctx.shown], ctx.closed[#ctx.closed])

        failure_events = 0
        methods.getConnectedNetwork = function()
            if failure_events == 2 then return { id = "9", ssid = "Home" } end
            return nil, "4WAY_HANDSHAKE"
        end
        assert.is_true(adapter.connect(network, true))
        assert.are.equal(2, failure_events)
        assert.is_true(other_enabled)
        assert.is_true(auth_client.closed)

        ctx.NetworkMgr._zen_kobo_authenticate = function()
            auth_client = WpaClient.new()
            auth_client:enableNetworkByID("9")
            error("authentication interrupted")
        end
        authenticated, err = adapter.connect(network, true)
        assert.is_false(authenticated)
        assert.is_truthy(err:find("authentication interrupted", 1, true))
        assert.is_true(disconnected)
        assert.is_true(other_enabled)
        assert.is_true(auth_client.closed)
        assert.are.equal(original_enable, methods.enableNetworkByID)

        local clock = 0
        ZenSpec.replace("ui/time", {
            now = function() clock = clock + 10 return clock end,
            s = function(seconds) return seconds end,
        })
        ctx.NetworkMgr._zen_kobo_authenticate = require("ui/network/wpa_supplicant").authenticateNetwork
        methods.getConnectedNetwork = function() return nil, "ASSOCIATING" end
        methods.readAllEvents = function(_self, queued)
            queued[1] = {
                msg = "CTRL-EVENT-SCAN-RESULTS",
                isAuthFailed = function() return false end,
                isAuthSuccessful = function() return false end,
                isScanEvent = function() return true end,
            }
            return queued
        end
        local bounded = Kobo.new(ctx.NetworkMgr, require("common/core/zen_logger").new())
        authenticated, err = bounded.connect(network, true)
        assert.is_false(authenticated)
        assert.are.equal("Timed out", err)
        assert.are.equal(80, clock) -- Two attempts, bounded despite continuous events.
        assert.are.equal("9", removed_network)
        assert.is_true(auth_client.closed)
        assert.are.equal(original_enable, methods.enableNetworkByID)
    end)

    it("saves a Kobo connection and remembers Wi-Fi for restoration", function()
        ZenSpec.fake("device", {
            hasWifiManager = function() return true end,
            isKobo = function() return true end,
        })
        local saved_password
        local saves = 0
        ctx.NetworkMgr.wifi_on = false
        ctx.NetworkMgr.current_ssid = nil
        ctx.NetworkMgr.wifi_was_on = false
        G_reader_settings:saveSetting("wifi_was_on", false)
        ctx.NetworkMgr.getNetworkList = function()
            return {{
                ssid = "Guest", flags = "[WPA2]", signal_quality = 80,
                password = saved_password,
            }}
        end
        ctx.NetworkMgr.saveNetwork = function(_self, network)
            saves = saves + 1
            saved_password = network.password
        end
        ctx.NetworkMgr.getAllSavedNetworks = function()
            return { readSetting = function()
                return saved_password and { password = saved_password } or nil
            end }
        end
        ctx.NetworkMgr.isOnline = function() return true end
        local Switcher = require("modules/interface/network/switcher")
        assert.is_true(Switcher.open())
        ctx.scan_task()
        ctx.network_menu.item_table[1].callback()
        ctx.password_dialog.buttons[1][2].callback()

        assert.are.equal("guest-password", saved_password)
        assert.are.equal(1, saves)
        assert.is_true(ctx.NetworkMgr.wifi_was_on)
        assert.is_true(G_reader_settings:isTrue("wifi_was_on"))

        ctx.NetworkMgr.wifi_on = false
        ctx.NetworkMgr.current_ssid = nil
        ctx.ip_calls = 0
        ctx.password_dialog = nil
        assert.is_true(Switcher.open())
        ctx.scan_task()
        assert.are.equal("Saved · 80%", ctx.network_menu.item_table[1]._zen_settings_breadcrumb)
        ctx.network_menu.item_table[1].callback()
        assert.is_nil(ctx.password_dialog)
        assert.are.equal("Guest", ctx.NetworkMgr.authenticated.ssid)
        assert.are.equal(2, #ctx.follow_up_checks)
        ctx.follow_up_checks[2]()

        local messages = {}
        for _i, entry in ipairs(ctx.logs) do
            messages[#messages + 1] = entry[2]
            for _j, value in ipairs(entry) do
                assert.not_equal("guest-password", value)
            end
        end
        local output = table.concat(messages, "\n")
        assert.is_truthy(output:find("Kobo scan result", 1, true))
        assert.is_truthy(output:find("Kobo scan network", 1, true))
        assert.is_truthy(output:find("Kobo credentials saved", 1, true))
        assert.is_truthy(output:find("Kobo credentials before auth", 1, true))
        assert.is_truthy(output:find("Kobo connection result", 1, true))
        assert.is_truthy(output:find("Kobo connection follow-up", 1, true))
    end)
end)
