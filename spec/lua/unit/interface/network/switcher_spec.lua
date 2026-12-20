-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Wi-Fi switcher: power, title bar reconnects, scans and opening per device.
describe("network switcher", function()
    local ctx = require("fixtures/network_switcher")()

    for _i, device in ipairs({ "kindle", "kobo" }) do
        for _j, use_password in ipairs({ false, true }) do
            it("connects " .. device .. " Wi-Fi in the background with "
                    .. (use_password and "a new password" or "saved credentials"), function()
                ZenSpec.fake("device", {
                    hasWifiManager = function() return true end,
                    isKobo = function() return device == "kobo" end,
                    isKindle = function() return device == "kindle" end,
                })
                ctx.NetworkMgr.current_ssid = nil
                local work, complete, reported_network
                local notices = {}
                ctx.NetworkMgr.showWifiNotice = function(_self, text) notices[#notices + 1] = text end
                ctx.NetworkMgr.showWifiConnected = function(_self, ssid)
                    notices[#notices + 1] = "Checking " .. ssid
                end
                ctx.NetworkMgr.runWifiAsync = function(_self, action, callback, queued_only)
                    if queued_only then return callback(action()) end
                    work, complete = action, callback
                end
                assert.is_true(require("modules/interface/network/switcher").open(function(network)
                    reported_network = network
                end))
                ctx.finish_scan()
                local item = ctx.network_menu.item_table[use_password and 2 or 1]
                if device == "kobo" then item.network.wpa_supplicant_id = nil end
                item.callback()
                if use_password then ctx.password_dialog.buttons[1][2].callback() end
                assert.is_function(work)
                assert.are.equal(0, ctx.authentication_attempts)
                assert.is_nil(ctx.created_profile)
                assert.is_nil(ctx.NetworkMgr.obtained)
                assert.is_nil(reported_network)
                assert.are.same({}, notices)
                assert.are.equal("Connecting to " .. item.network.ssid .. "…", ctx.network_menu.item_table[1].text)
                local result = work()
                assert.is_nil(reported_network)
                complete(result)
                assert.are.equal(item.network.ssid, reported_network.ssid)
                assert.are.equal(item.network.ssid, ctx.NetworkMgr.lease_ssid)
                assert.is_true(ctx.NetworkMgr.obtained)
                assert.are.same({ "NetworkConnecting", "NetworkConnected" }, ctx.events)
                assert.are.same({ "Checking " .. item.network.ssid }, notices)
            end)
        end
    end

    it("returns manual connection failures to the password dialog after the worker finishes", function()
        ctx.NetworkMgr.current_ssid = nil
        local work, complete
        ctx.NetworkMgr.showWifiNotice = function(_self, text)
            require("ui/uimanager"):show({ text = text })
        end
        ctx.NetworkMgr.runWifiAsync = function(_self, action, callback) work, complete = action, callback end
        assert.is_true(require("modules/interface/network/switcher").open())
        ctx.finish_scan()
        ctx.network_menu.item_table[1].callback()
        assert.is_nil(ctx.password_dialog)
        work()
        complete({ failure = "authentication", auth_error = "Wrong password" })
        assert.are.equal("Home", ctx.password_dialog.title)
        assert.are.equal("Wrong password", ctx.password_dialog.description)
        assert.are.equal("Wrong password", ctx.shown[#ctx.shown].text)
    end)

    it("reports Kobo DHCP failure instead of the successful authentication message", function()
        local notice, notice_timeout
        ctx.NetworkMgr.showWifiNotice = function(_self, text, timeout)
            notice, notice_timeout = text, timeout
        end
        ZenSpec.fake("device", {
            hasWifiManager = function() return true end,
            isKobo = function() return true end,
        })
        ctx.NetworkMgr.current_ssid = nil
        ZenSpec.replace("modules/settings/utils", {
            get_device_ip_address = function() end,
        })
        local reported_network
        assert.is_true(require("modules/interface/network/switcher").open(function(network)
            reported_network = network
        end))
        ctx.finish_scan()
        ctx.network_menu.item_table[1].network.wpa_supplicant_id = nil
        ctx.network_menu.item_table[1].callback()

        assert.is_nil(reported_network)
        assert.is_nil(ctx.password_dialog)
        assert.are.equal("Connected to Home, but no IP address or default route was assigned.",
            ctx.network_menu.item_table[1].text)
        assert.are.equal(ctx.network_menu.item_table[1].text, notice)
        assert.are.equal(8, notice_timeout)
        assert.are.same({ "NetworkConnecting" }, ctx.events)
    end)

    it("does not open a password retry after the Wi-Fi list was closed", function()
        ctx.NetworkMgr.current_ssid = nil
        local complete
        ctx.NetworkMgr.runWifiAsync = function(_self, _action, callback) complete = callback end
        assert.is_true(require("modules/interface/network/switcher").open())
        ctx.finish_scan()
        ctx.network_menu.item_table[1].callback()
        ctx.network_menu:onClose()
        complete({ failure = "authentication" })
        assert.is_nil(ctx.password_dialog)
    end)

    it("powers Wi-Fi on in the background before scanning the list", function()
        ctx.NetworkMgr.wifi_on, ctx.NetworkMgr.current_ssid = false, nil
        local work, complete, notices = nil, nil, 0
        ctx.NetworkMgr.runWifiAsync = function(_self, action, callback) work, complete = action, callback end
        ctx.NetworkMgr.showWifiStarting = function() notices = notices + 1 end
        assert.is_true(require("modules/interface/network/switcher").open())
        ctx.scan_task()
        assert.are.equal(1, notices)
        assert.is_false(ctx.NetworkMgr.wifi_on)
        assert.are.equal(0, ctx.kindle_scans)
        complete(work())
        assert.is_true(ctx.NetworkMgr.wifi_on)
        while #ctx.scheduled > 0 do table.remove(ctx.scheduled, 1)() end
        assert.are.equal("Home", ctx.network_menu.item_table[1].text)
    end)

    it("refreshes the list when the Wi-Fi toggle replaces a pending scan startup", function()
        ctx.NetworkMgr.wifi_on, ctx.NetworkMgr.current_ssid = false, nil
        ctx.NetworkMgr.runWifiAsync = function() end
        local Switcher = require("modules/interface/network/switcher")
        Switcher.toggleWifi = function(touch_menu)
            ctx.NetworkMgr.wifi_on, ctx.NetworkMgr.current_ssid = true, "Home"
            touch_menu:updateItems()
        end
        assert.is_true(Switcher.open())
        ctx.scan_task()
        ctx.network_menu.custom_title_bar.toggle.callback()
        assert.are.equal("Home", ctx.network_menu.item_table[1].text)
        assert.are.equal("Connected", ctx.network_menu.item_table[1]._zen_settings_breadcrumb)
    end)

    for _i, wifi_on in ipairs({ false, true }) do
        it("rejoins saved Kindle Wi-Fi with the radio " .. (wifi_on and "on" or "off"), function()
            ctx.NetworkMgr.wifi_on = wifi_on
            ctx.NetworkMgr.current_ssid = nil
            local updates = 0
            local UIManager = require("ui/uimanager")
            UIManager.topdown_widgets_iter = function() return function() end end
            ctx.NetworkMgr.getWifiMenuTable = function() error("Should connect without a prompt") end
            ctx.NetworkMgr.toggleWifiOn = function(self, callback, long_press, interactive)
                assert.is_false(long_press)
                assert.is_true(interactive)
                self:turnOnWifi()
                self.current_ssid = "Home"
                callback()
            end
            local Switcher = require("modules/interface/network/switcher")
            Switcher.open = function() error("Saved Wi-Fi should rejoin without the switcher") end

            Switcher.toggleWifi({ updateItems = function() updates = updates + 1 end })

            assert.is_true(ctx.NetworkMgr:isWifiOn())
            assert.are.equal("Home", ctx.NetworkMgr.current_ssid)
            assert.are.equal(1, updates)
            assert.is_nil(ctx.scan_task)
            assert.are.same({}, ctx.shown)
        end)
    end

    for _i, has_saved in ipairs({ false, true }) do
        it("opens the Kindle switcher when " .. (has_saved and "saved networks are out of range"
                or "no networks are saved"), function()
            ctx.native_profiles = has_saved and {
                Old = { essid = "Old", netid = 2, psk = "saved" },
            } or {}
            ctx.NetworkMgr.wifi_on = false
            ctx.NetworkMgr.current_ssid = nil
            local NetworkSetting = {}
            ZenSpec.replace("ui/widget/networksetting", NetworkSetting)
            local dialog = setmetatable({}, NetworkSetting)
            local UIManager = require("ui/uimanager")
            UIManager.topdown_widgets_iter = function()
                local index = #ctx.shown + 1
                return function()
                    index = index - 1
                    return ctx.shown[index]
                end
            end
            local attempts = 0
            ctx.NetworkMgr.toggleWifiOn = function(self)
                attempts = attempts + 1
                self:turnOnWifi()
                UIManager:show(dialog)
            end
            local Switcher = require("modules/interface/network/switcher")

            assert.is_true(Switcher.toggleWifi({}, function() end, false, {}))
            assert.are.equal(1, attempts)
            assert.are.same({ dialog }, ctx.closed)
            assert.are.equal("network_switcher", ctx.network_menu.name)
            ctx.scan_task()
            assert.is_true(ctx.NetworkMgr.wifi_on)
            assert.are.equal(1, ctx.kindle_scans)
            while #ctx.scheduled > 0 do table.remove(ctx.scheduled, 1)() end
            assert.are.equal("Home", ctx.network_menu.item_table[1].text)
        end)
    end

    it("reconnects Kindle Wi-Fi from the title bar and updates the same switcher", function()
        local changed = 0
        local complete_connection
        local name_ready = true
        ctx.NetworkMgr.getCurrentNetwork = function(self)
            return { ssid = name_ready and self.current_ssid or "" }
        end
        ctx.NetworkMgr.toggleWifiOff = function(self, callback, interactive)
            assert.is_true(interactive)
            self:turnOffWifi()
            callback()
        end
        ctx.NetworkMgr.toggleWifiOn = function(self, callback, long_press, interactive)
            assert.is_false(long_press)
            assert.is_true(interactive)
            self.wifi_on = true
            self.pending_connection = true
            complete_connection = function()
                self.current_ssid = "Home"
                self.pending_connection = false
                callback()
            end
        end
        require("modules/interface/network/switcher").open(function() changed = changed + 1 end, true)
        ctx.scan_task()
        local original_menu = ctx.network_menu
        local toggle = ctx.network_menu.custom_title_bar.toggle
        assert.is_true(toggle.value_func())

        toggle.callback()
        assert.is_false(toggle.value_func())
        assert.are.equal("Off", ctx.network_menu.item_table[1].text)
        assert.is_false(ctx.network_menu.item_table[1].select_enabled)
        assert.are.equal(1, changed)
        assert.are.equal(1, #ctx.shown)

        toggle.callback()
        assert.is_true(toggle.value_func())
        assert.are.equal(0, ctx.kindle_scans)
        assert.are.equal("Turning on Wi-Fi…", ctx.network_menu.item_table[1].text)
        assert.is_function(complete_connection)
        name_ready = false
        complete_connection()
        assert.are.equal("Connected", ctx.network_menu.item_table[1].text)
        assert.are.equal(1, #ctx.scheduled)
        table.remove(ctx.scheduled, 1)()
        assert.are.equal("Connected", ctx.network_menu.item_table[1].text)
        assert.are.equal(1, #ctx.scheduled)
        name_ready = true
        table.remove(ctx.scheduled, 1)()
        assert.are.equal(original_menu, ctx.network_menu)
        assert.are.equal("Home", ctx.network_menu.item_table[1].text)
        assert.are.equal("Connected", ctx.network_menu.item_table[1]._zen_settings_breadcrumb)
        assert.are.equal("wifi-on", ctx.network_menu.item_table[1].icon_glyph)
        assert.are.equal(0, #ctx.scheduled)
        assert.are.equal(0, ctx.kindle_scans)
        assert.are.equal(2, changed)
        assert.are.equal(1, #ctx.shown)
        ctx.network_menu.item_table[1].callback()
        assert.are.equal("Home", ctx.button_dialog.title)
        assert.is_truthy(ctx.button_dialog.buttons[3][1].text:find("Disconnect", 1, true))
        assert.is_truthy(ctx.button_dialog.buttons[4][1].text:find("Forget", 1, true))

        toggle.callback()
        toggle.callback()
        ctx.network_menu:onClose()
        complete_connection()
        assert.are.equal(3, changed)
        assert.are.equal("Turning on Wi-Fi…", ctx.network_menu.item_table[1].text)
    end)

    it("leaves Kindle Wi-Fi off when a disconnect lands while the switcher waits for the network name", function()
        local name_ready, turned_on = true, 0
        ctx.NetworkMgr.current_ssid = "Home"
        ctx.NetworkMgr.getCurrentNetwork = function(self) return { ssid = name_ready and self.current_ssid or "" } end
        ctx.NetworkMgr.turnOnWifi = function(self)
            turned_on = turned_on + 1
            self.wifi_on = true
            return true
        end
        require("modules/interface/network/switcher").open(nil, true)
        ctx.scan_task()
        assert.are.equal("Home", ctx.network_menu.item_table[1].text)

        name_ready = false -- wifid dropped the profile, the address lingers
        ctx.network_menu:onNetworkDisconnected()
        assert.are.equal("Connected", ctx.network_menu.item_table[1].text)
        assert.are.equal(1, #ctx.scheduled)
        ctx.NetworkMgr:turnOffWifi()
        table.remove(ctx.scheduled, 1)()
        assert.are.same({ 0, false, 0 }, { turned_on, ctx.NetworkMgr.wifi_on, ctx.kindle_scans })
        assert.are.equal("Off", ctx.network_menu.item_table[1].text)
    end)

    it("updates an open Kobo switcher when Wi-Fi restores externally", function()
        ZenSpec.fake("device", {
            hasWifiManager = function() return true end,
            isKobo = function() return true end,
        })
        ctx.NetworkMgr.getConfiguredNetworks = function() return {} end
        require("modules/interface/network/switcher").open(nil, true, {})
        ctx.scan_task()
        ctx.NetworkMgr.turnOnWifi = function() error("Events must not turn Wi-Fi on") end
        ctx.NetworkMgr.getNetworkList = function() error("Events must not scan") end
        local toggle = ctx.network_menu.custom_title_bar.toggle

        ctx.NetworkMgr:turnOffWifi()
        ctx.network_menu:onNetworkDisconnected()
        assert.is_false(toggle.value_func())
        assert.is_false(ctx.network_menu.repainted_wifi)
        assert.are.equal("Off", ctx.network_menu.item_table[1].text)
        local updates = ctx.network_menu.updates

        ctx.NetworkMgr.wifi_on = true
        ctx.network_menu:onNetworkStateChanged()
        assert.is_true(toggle.value_func())
        assert.is_true(ctx.network_menu.repainted_wifi)
        assert.are.equal(updates + 1, ctx.network_menu.updates)

        ctx.NetworkMgr.current_ssid = "Home"
        ctx.network_menu:onNetworkConnected()
        assert.are.equal("Home", ctx.network_menu.item_table[1].text)
        assert.are.equal("Connected", ctx.network_menu.item_table[1]._zen_settings_breadcrumb)

        local UIManager = require("ui/uimanager")
        UIManager:show({ covers_fullscreen = true })
        updates = ctx.network_menu.updates
        ctx.network_menu:onNetworkStateChanged()
        ctx.network_menu:onClose()
        table.remove(ctx.shown)
        ctx.network_menu:onNetworkStateChanged()
        assert.are.equal(updates, ctx.network_menu.updates)
    end)

    it("keeps scan results and repaints the power toggle during external changes", function()
        require("modules/interface/network/switcher").open()
        ctx.finish_scan()
        local scans = ctx.kindle_scans
        ctx.NetworkMgr.current_ssid = "Guest"
        ctx.network_menu:onNetworkConnected()
        assert.are.equal(2, #ctx.network_menu.item_table)
        assert.is_nil(ctx.network_menu.item_table[1].icon_glyph)
        assert.are.equal("wifi-on", ctx.network_menu.item_table[2].icon_glyph)

        ctx.NetworkMgr.current_ssid = nil
        ctx.network_menu:onNetworkDisconnected()
        assert.are.equal(2, #ctx.network_menu.item_table)
        assert.is_nil(ctx.network_menu.item_table[2].icon_glyph)
        assert.are.equal(scans, ctx.kindle_scans)

        ctx.network_menu.custom_title_bar.action.callback()
        local items = ctx.network_menu.item_table
        ctx.NetworkMgr.wifi_on = false
        ctx.network_menu:onNetworkStateChanged()
        assert.is_false(ctx.network_menu.repainted_wifi)
        assert.are.equal(items, ctx.network_menu.item_table)
        ctx.NetworkMgr.wifi_on = true
        ctx.network_menu:onNetworkStateChanged()
        assert.is_true(ctx.network_menu.repainted_wifi)
        assert.are.equal(items, ctx.network_menu.item_table)
        ctx.network_menu:onClose()
    end)

    it("refreshes the Kobo status bar after the list toggle turns Wi-Fi off", function()
        ZenSpec.fake("device", {
            hasWifiManager = function() return true end,
            isKobo = function() return true end,
        })
        ctx.NetworkMgr.getConfiguredNetworks = function() return {} end
        local complete_shutdown
        ctx.NetworkMgr.toggleWifiOff = function(_self, callback, interactive)
            assert.is_true(interactive)
            complete_shutdown = callback
        end
        assert.is_true(require("modules/interface/network/switcher").open(nil, true, {}))
        ctx.scan_task()
        local status_wifi_on = true
        local status_refreshes = 0
        ctx.network_menu._zen_status_refresh = function()
            status_refreshes = status_refreshes + 1
            status_wifi_on = ctx.NetworkMgr:isWifiOn()
        end

        ctx.network_menu.custom_title_bar.toggle.callback()
        assert.are.equal(0, status_refreshes)
        ctx.NetworkMgr:turnOffWifi()
        complete_shutdown()

        assert.are.equal("Off", ctx.network_menu.item_table[1].text)
        assert.is_false(ctx.network_menu.custom_title_bar.toggle.value_func())
        assert.are.equal(1, status_refreshes)
        assert.is_false(status_wifi_on)
    end)

    it("uses Kobo's saved-network reconnect from the title bar", function()
        ZenSpec.fake("device", {
            hasWifiManager = function() return true end,
            isKobo = function() return true end,
        })
        ctx.NetworkMgr.getConfiguredNetworks = function() return {} end
        ctx.NetworkMgr.getAllSavedNetworks = function()
            return { readSetting = function() return { password = "saved", flags = "[WPA2]" } end }
        end
        local reconnects = 0
        ctx.NetworkMgr.reconnectOrShowNetworkMenu = function(self, callback)
            reconnects = reconnects + 1
            self.current_ssid = "Home"
            callback()
            return true
        end
        ctx.NetworkMgr.turnOnWifi = function(self, callback)
            self.wifi_on = true
            return self:reconnectOrShowNetworkMenu(callback)
        end
        ctx.NetworkMgr.toggleWifiOn = function(self, callback) self:turnOnWifi(callback) end
        ctx.NetworkMgr.toggleWifiOff = function(self, callback) self:turnOffWifi() callback() end
        ctx.NetworkMgr.getWifiMenuTable = function(self)
            return { callback = function(menu)
                self:toggleWifiOn(function() menu:updateItems() end, false, true)
            end }
        end
        ctx.NetworkMgr.getNetworkList = function() error("Saved Wi-Fi should reconnect before listing") end
        local changed = 0
        assert.is_true(require("modules/interface/network/switcher").open(function()
            changed = changed + 1
        end, true))
        ctx.scan_task()
        local original_menu = ctx.network_menu
        local toggle = ctx.network_menu.custom_title_bar.toggle
        toggle.callback()
        assert.are.equal("Off", ctx.network_menu.item_table[1].text)
        toggle.callback()
        assert.are.equal(1, reconnects)
        assert.are.equal(original_menu, ctx.network_menu)
        assert.are.equal("Home", ctx.network_menu.item_table[1].text)
        assert.are.equal("Connected", ctx.network_menu.item_table[1]._zen_settings_breadcrumb)
        assert.are.equal("wifi-on", ctx.network_menu.item_table[1].icon_glyph)
        assert.are.equal(2, changed)
    end)

    for _i, platform in ipairs({ "kindle", "kobo" }) do
        it("keeps the " .. platform .. " switcher open when the header toggle cannot reconnect", function()
            ZenSpec.fake("device", {
                hasWifiManager = function() return true end,
                isKobo = function() return platform == "kobo" end,
                isKindle = function() return platform == "kindle" end,
            })
            ctx.NetworkMgr.getConfiguredNetworks = function() return {} end
            local NetworkSetting = {}
            ZenSpec.replace("ui/widget/networksetting", NetworkSetting)
            local dialog = setmetatable({
                onCloseWidget = function() ctx.NetworkMgr.pending_connection = false end,
            }, NetworkSetting)
            local UIManager = require("ui/uimanager")
            local close_widget = UIManager.close
            UIManager.close = function(self, widget)
                close_widget(self, widget)
                if widget.onCloseWidget then widget:onCloseWidget() end
            end
            local attempts = 0
            ctx.NetworkMgr.toggleWifiOn = function(self)
                attempts = attempts + 1
                self.wifi_on = true
                self.pending_connection = true
                UIManager:show({ text = "Connection failed" })
                UIManager:show(dialog)
            end
            ctx.NetworkMgr.getWifiMenuTable = function(self)
                return { callback = function() self:toggleWifiOn() end }
            end
            ctx.NetworkMgr.toggleWifiOff = function(self, callback) self:turnOffWifi() callback() end
            require("modules/interface/network/switcher").open()
            ctx.scan_task()
            local original_menu = ctx.network_menu
            local toggle = ctx.network_menu.custom_title_bar.toggle
            toggle.callback()
            toggle.callback()
            while #ctx.scheduled > 0 do table.remove(ctx.scheduled, 1)() end
            assert.are.equal(1, attempts)
            assert.are.equal(original_menu, ctx.network_menu)
            assert.is_false(ctx.NetworkMgr.pending_connection)
            assert.are.equal(2, #ctx.closed)
            assert.are.equal("Home", ctx.network_menu.item_table[1].text)
            assert.are.equal("Saved · 80%", ctx.network_menu.item_table[1]._zen_settings_breadcrumb)
        end)
    end

    it("still turns off a connected Kindle", function()
        local calls = 0
        package.loaded["ui/uimanager"].topdown_widgets_iter = function()
            return function() end
        end
        ctx.NetworkMgr.getWifiMenuTable = function()
            return { callback = function()
                calls = calls + 1
                ctx.NetworkMgr.wifi_on = false
            end }
        end
        local Switcher = require("modules/interface/network/switcher")

        Switcher.toggleWifi({}, nil, false, {})
        assert.are.equal(1, calls)
        assert.is_false(ctx.NetworkMgr.wifi_on)
        assert.are.equal(0, #ctx.shown)
    end)

    for _i, pending in ipairs({ "pending_connection", "pending_connectivity_check" }) do
        for _j, wifi_on in ipairs({ false, true }) do
            it("recovers Kobo Wi-Fi with " .. pending .. " and radio " .. (wifi_on and "on" or "off"), function()
                ZenSpec.fake("device", {
                    isKobo = function() return true end,
                })
                ctx.NetworkMgr.wifi_on = wifi_on
                ctx.NetworkMgr.current_ssid = nil
                ctx.NetworkMgr.pending_connection = false
                ctx.NetworkMgr.pending_connectivity_check = false
                ctx.NetworkMgr[pending] = true
                local updates, cancellations, connections = 0, 0, 0
                ctx.NetworkMgr.disableWifi = function(self, callback, interactive)
                    assert.is_true(interactive)
                    cancellations = cancellations + 1
                    self:turnOffWifi()
                    self.pending_connection = false
                    self.pending_connectivity_check = false
                    if callback then callback() end
                end
                ctx.NetworkMgr.toggleWifiOff = ctx.NetworkMgr.disableWifi
                ctx.NetworkMgr.getWifiMenuTable = function()
                    return { callback = function(menu)
                        assert.is_false(ctx.NetworkMgr.pending_connection)
                        assert.is_false(ctx.NetworkMgr.pending_connectivity_check)
                        connections = connections + 1
                        ctx.NetworkMgr.wifi_on = true
                        ctx.NetworkMgr.current_ssid = "Home"
                        menu:updateItems()
                    end }
                end
                local Switcher = require("modules/interface/network/switcher")
                Switcher.open = function() error("Recovery should not open the network picker") end
                local touch_menu = { updateItems = function() updates = updates + 1 end }

                Switcher.toggleWifi(touch_menu)
                assert.are.equal(1, cancellations)
                assert.are.equal(wifi_on and 0 or 1, connections)
                assert.are.equal(1, updates)
                assert.are.equal(not wifi_on, ctx.NetworkMgr.wifi_on)
                if wifi_on then
                    Switcher.toggleWifi(touch_menu)
                    assert.are.equal(1, connections)
                    assert.is_true(ctx.NetworkMgr.wifi_on)
                end
            end)
        end
    end

    it("uses KOReader's Wi-Fi toggle on Kobo with no saved Zen networks", function()
        ZenSpec.fake("device", {
            isKobo = function() return true end,
        })
        package.loaded["ui/uimanager"].topdown_widgets_iter = function()
            return function() end
        end
        local updates = 0
        local touch_menu = { updateItems = function() updates = updates + 1 end }
        ctx.NetworkMgr.wifi_on = false
        ctx.NetworkMgr.current_ssid = nil
        ctx.NetworkMgr.getAllSavedNetworks = function()
            error("Kobo toggle should not inspect Zen saved networks")
        end
        ctx.NetworkMgr.getWifiMenuTable = function()
            return { callback = function(menu)
                assert.are.equal(touch_menu, menu)
                ctx.NetworkMgr.wifi_on = not ctx.NetworkMgr.wifi_on
                menu:updateItems()
            end }
        end
        local Switcher = require("modules/interface/network/switcher")
        Switcher.open = function() error("Kobo toggle should not open the Zen switcher") end

        Switcher.toggleWifi(touch_menu, nil, true, {})
        assert.is_true(ctx.NetworkMgr.wifi_on)
        Switcher.toggleWifi(touch_menu, nil, true, {})
        assert.is_false(ctx.NetworkMgr.wifi_on)
        assert.are.equal(2, updates)
    end)

    it("reconnects Kobo in the background and preserves the asynchronous chooser fallback", function()
        ZenSpec.fake("device", {
            isKobo = function() return true end,
        })
        ctx.NetworkMgr._zen_nonblocking_wifi = true
        ctx.NetworkMgr.wifi_on = false
        ctx.NetworkMgr.current_ssid = nil
        local fallback
        local completed
        local updates = 0
        package.loaded["ui/uimanager"].topdown_widgets_iter = function() return function() end end
        ctx.NetworkMgr.getWifiMenuTable = function() error("Disconnected Wi-Fi must not show a prompt") end
        ctx.NetworkMgr.toggleWifiOn = function(_self, callback, long_press, interactive, on_failure)
            assert.is_false(long_press)
            assert.is_true(interactive)
            completed, fallback = callback, on_failure
        end
        local Switcher = require("modules/interface/network/switcher")
        local opened = 0
        local on_connected, plugin = function() end, {}
        Switcher.open = function(callback, settings_subpage, owner)
            assert.are.equal(on_connected, callback)
            assert.is_true(settings_subpage)
            assert.are.equal(plugin, owner)
            opened = opened + 1
        end
        Switcher.toggleWifi({ updateItems = function() updates = updates + 1 end }, on_connected, true, plugin)
        assert.are.equal(0, opened)
        assert.are.equal(0, #ctx.shown)
        completed()
        assert.are.equal(1, updates)
        fallback()
        assert.are.equal(1, opened)
    end)

    it("turns Kobo Wi-Fi off after a list disconnect before reconnecting from controls", function()
        ZenSpec.fake("device", {
            hasWifiManager = function() return true end,
            isKobo = function() return true end,
        })
        ctx.NetworkMgr._zen_nonblocking_wifi = true
        ctx.NetworkMgr.wpa_supplicant = { ctrl_interface = "/test/wlan0" }
        ctx.NetworkMgr.getCurrentNetwork = function(self)
            return self.current_ssid and { ssid = self.current_ssid, id = "7" } or nil
        end
        local profiles = {{ ssid = "Home", id = "7" }}
        ctx.NetworkMgr.getConfiguredNetworks = function() return profiles end
        ZenSpec.replace("lj-wpaclient/wpaclient", {
            new = function()
                return {
                    sendCtrlCmd = function(_self, command)
                        assert.are.equal("DISCONNECT", command)
                        ctx.NetworkMgr.current_ssid = nil
                        return "OK\n"
                    end,
                    close = function() end,
                }
            end,
        })
        local stops, starts, updates = 0, 0, 0
        ctx.NetworkMgr.toggleWifiOff = function(self, callback, interactive)
            assert.is_true(interactive)
            stops = stops + 1
            self:turnOffWifi()
            callback()
        end
        ctx.NetworkMgr.toggleWifiOn = function(self, callback)
            assert.is_false(self:isWifiOn(), "Must turn the radio off before restarting the supplicant")
            starts = starts + 1
            self:turnOnWifi()
            self.current_ssid = profiles[1].ssid
            callback()
        end
        local Switcher = require("modules/interface/network/switcher")
        assert.is_true(Switcher.open())
        ctx.scan_task()
        ctx.network_menu.item_table[1].callback()
        ctx.button_dialog.buttons[2][1].callback()
        assert.is_true(ctx.NetworkMgr:isWifiOn())
        assert.is_false(ctx.NetworkMgr:isConnected())
        assert.is_true(ctx.NetworkMgr.released)
        local controls = { updateItems = function() updates = updates + 1 end }

        Switcher.toggleWifi(controls)
        assert.is_false(ctx.NetworkMgr:isWifiOn())
        assert.are.equal(1, stops)
        assert.are.equal(0, starts)
        Switcher.toggleWifi(controls)
        assert.is_true(ctx.NetworkMgr:isConnected())
        assert.are.equal(1, starts)
        assert.are.equal(2, updates)
        assert.are.same({{ ssid = "Home", id = "7" }}, profiles)
        assert.is_nil(ctx.NetworkMgr.saved)
        assert.is_nil(ctx.NetworkMgr.deleted)
    end)

    it("opens and scans the switcher when KOReader has no saved networks", function()
        ZenSpec.fake("device", {
            hasWifiManager = function() return true end,
        })
        ctx.NetworkMgr.wifi_on = false
        ctx.NetworkMgr.current_ssid = nil
        ctx.NetworkMgr.getAllSavedNetworks = function() return { data = {} } end
        ctx.NetworkMgr.getWifiMenuTable = function()
            error("KOReader Wi-Fi toggle should not run")
        end
        local Switcher = require("modules/interface/network/switcher")

        assert.is_true(Switcher.toggleWifi({}, function() end, true, {}))
        assert.are.equal("network_switcher", ctx.network_menu.name)
        ctx.scan_task()
        assert.is_true(ctx.NetworkMgr.wifi_on)
        assert.are.equal("Home", ctx.network_menu.item_table[1].text)
    end)

    it("replaces Kobo's native network list with the Zen switcher", function()
        ZenSpec.fake("device", {
            isKobo = function() return true end,
        })
        ctx.NetworkMgr.wifi_on = false
        ctx.NetworkMgr.current_ssid = nil
        ctx.NetworkMgr.getAllSavedNetworks = function()
            error("Kobo toggle should not inspect Zen saved networks")
        end
        local NetworkSetting = {}
        ZenSpec.replace("ui/widget/networksetting", NetworkSetting)
        local UIManager = package.loaded["ui/uimanager"]
        local windows = {{ text = "Existing message" }}
        UIManager.topdown_widgets_iter = function()
            local index = #windows + 1
            return function()
                index = index - 1
                return windows[index]
            end
        end
        UIManager.close = function(_self, widget)
            ctx.closed[#ctx.closed + 1] = widget
            if widget.onCloseWidget then widget:onCloseWidget() end
            for index = #windows, 1, -1 do
                if windows[index] == widget then table.remove(windows, index) end
            end
        end
        local stock_calls, switcher_calls = 0, 0
        local dialog = setmetatable({
            network_list = {},
            onCloseWidget = function() ctx.NetworkMgr.pending_connection = false end,
        }, NetworkSetting)
        local notice = { text = "Connection failed" }
        ctx.NetworkMgr.getWifiMenuTable = function()
            return { callback = function(touch_menu)
                assert.are.equal("touch menu", touch_menu)
                stock_calls = stock_calls + 1
                if stock_calls == 1 then
                    windows[#windows + 1] = dialog
                    windows[#windows + 1] = notice
                    ctx.NetworkMgr.pending_connection = true
                end
            end }
        end
        local Switcher = require("modules/interface/network/switcher")
        Switcher.open = function(callback, settings_subpage, plugin)
            switcher_calls = switcher_calls + 1
            assert.is_false(ctx.NetworkMgr.pending_connection)
            assert.is_function(callback)
            assert.is_false(settings_subpage)
            assert.are.equal("plugin", plugin)
            return true
        end

        assert.is_true(Switcher.toggleWifi("touch menu", function() end, false, "plugin"))
        assert.are.same({ dialog, notice }, ctx.closed)
        assert.are.equal(1, switcher_calls)
        assert.is_nil(Switcher.toggleWifi("touch menu", function() end, false, "plugin"))
        assert.are.equal(2, stock_calls)
        assert.are.equal(1, switcher_calls)
    end)

    for _i, settings_subpage in ipairs({ false, true }) do
        it("toggles PocketBook Wi-Fi from " .. (settings_subpage and "Settings" or "Controls")
                .. " without opening settings", function()
            ZenSpec.fake("device", {
                isPocketBook = function() return true end,
            })
            ctx.NetworkMgr.wifi_on = false
            ctx.NetworkMgr.current_ssid = nil
            ctx.NetworkMgr.getAllSavedNetworks = function()
                error("PocketBook uses firmware-saved networks")
            end
            ctx.NetworkMgr.getWifiMenuTable = function()
                error("PocketBook power toggles should not prompt to connect")
            end
            local starts, stops, updates = 0, 0, 0
            ctx.NetworkMgr.toggleWifiOn = function(self, callback, long_press, interactive)
                assert.is_false(long_press)
                assert.is_true(interactive)
                starts = starts + 1
                self:turnOnWifi()
                callback()
            end
            ctx.NetworkMgr.toggleWifiOff = function(self, callback, interactive)
                assert.is_true(interactive)
                stops = stops + 1
                self:turnOffWifi()
                callback()
            end
            local Switcher = require("modules/interface/network/switcher")
            Switcher.open = function() error("Power toggles must not open PocketBook settings") end
            local touch_menu = { updateItems = function() updates = updates + 1 end }

            Switcher.toggleWifi(touch_menu, nil, settings_subpage, {})
            assert.is_true(ctx.NetworkMgr.wifi_on)
            assert.is_false(ctx.NetworkMgr:isConnected())
            Switcher.toggleWifi(touch_menu, nil, settings_subpage, {})
            assert.is_false(ctx.NetworkMgr.wifi_on)
            Switcher.toggleWifi(touch_menu, nil, settings_subpage, {})
            ctx.NetworkMgr.current_ssid = "Home"
            Switcher.toggleWifi(touch_menu, nil, settings_subpage, {})
            assert.is_false(ctx.NetworkMgr.wifi_on)
            assert.are.same({ 2, 2, 4 }, { starts, stops, updates })
            assert.are.same({}, ctx.shown)
        end)
    end

    it("opens PocketBook settings without changing an active connection", function()
        ZenSpec.fake("device", {
            model = "PB700",
            hasWifiToggle = function() return true end,
            isPocketBook = function() return true end,
        })
        local launches, callbacks = 0, 0
        ZenSpec.replace("ffi/inkview", {
            OpenBook = function(path, position, flags)
                assert.are.equal("/ebrmain/bin/settings.app", path)
                assert.is_nil(position)
                assert.are.equal(0, flags)
                launches = launches + 1
            end,
        })

        local Switcher = require("modules/interface/network/switcher")
        assert.is_true(Switcher.open(function() callbacks = callbacks + 1 end))
        assert.is_true(Switcher.open(nil, true, {}))

        assert.are.equal(2, launches)
        assert.are.equal(0, callbacks)
        assert.is_true(ctx.NetworkMgr.wifi_on)
        assert.are.equal("Home", ctx.NetworkMgr.current_ssid)
        assert.is_nil(ctx.NetworkMgr.disconnected)
        assert.is_nil(ctx.NetworkMgr.released)
        assert.is_nil(ctx.scan_task)
        assert.are.same({}, ctx.events)
        assert.are.same({}, ctx.shown)
    end)

    it("keeps devices without Wi-Fi unsupported", function()
        ZenSpec.fake("device", {
            isPocketBook = function() return true end,
        })
        local Switcher = require("modules/interface/network/switcher")
        assert.is_false(Switcher.open())
        assert.are.equal("Network selection is not supported on this device.", ctx.shown[1].text)
        assert.is_nil(ctx.scan_task)
    end)

    it("opens connected Wi-Fi without scanning or changing the connection", function()
        local Switcher = require("modules/interface/network/switcher")
        assert.is_true(Switcher.open())
        ctx.scan_task()

        assert.are.equal(0, ctx.kindle_scans)
        assert.are.equal(1, #ctx.network_menu.item_table)
        assert.are.equal("Home", ctx.network_menu.item_table[1].text)
        assert.are.equal("Connected", ctx.network_menu.item_table[1]._zen_settings_breadcrumb)
        assert.is_true(ctx.NetworkMgr.wifi_on)
        assert.is_nil(ctx.NetworkMgr.released)
        assert.is_nil(ctx.NetworkMgr.disconnected)
        assert.are.same({}, ctx.events)
        ctx.network_menu.item_table[1].callback()
        assert.are.equal(4, #ctx.button_dialog.buttons)
        assert.is_truthy(ctx.button_dialog.buttons[1][1].text:find("Info", 1, true))
        assert.is_truthy(ctx.button_dialog.buttons[2][1].text:find("Edit", 1, true))
        assert.is_truthy(ctx.button_dialog.buttons[3][1].text:find("Disconnect", 1, true))
        assert.is_truthy(ctx.button_dialog.buttons[4][1].text:find("Forget", 1, true))
        ctx.network_menu.dimen = { x = 20, y = 20 }
        ctx.network_menu.item_dimen = { w = 560, h = 80 }
        ctx.network_menu.title_bar = { getSize = function() return { h = 100 } end }
        ctx.network_menu.item_group = {{ entry = ctx.network_menu.item_table[1] }}
        local anchor, prefers_down = ctx.button_dialog.anchor()
        assert.are.same({ x = 152, y = 149, w = 22, h = 22 }, anchor)
        assert.is_true(prefers_down)
        ctx.button_dialog.buttons[4][1].callback()
        assert.are.equal("Forget Wi-Fi network Home?", ctx.confirm_box.text)
        ctx.confirm_box.ok_callback()
        assert.are.equal(1, ctx.kindle_deletes)
        assert.is_false(ctx.NetworkMgr.wifi_on)
        assert.are.equal(0, ctx.kindle_scans)
    end)

    it("does not scan connected non-Kindle Wi-Fi until refresh", function()
        ZenSpec.fake("device", {
            hasWifiManager = function() return true end,
        })
        local scans = 0
        ctx.NetworkMgr.getCurrentNetwork = function()
            return { ssid = "Home", id = 7 }
        end
        ctx.NetworkMgr.getAllSavedNetworks = function()
            return { readSetting = function(_self, ssid)
                assert.are.equal("Home", ssid)
                return { flags = "[WPA2]", password = "saved" }
            end }
        end
        ctx.NetworkMgr.getNetworkList = function()
            scans = scans + 1
            return {{ ssid = "Home", connected = true }}
        end

        local Switcher = require("modules/interface/network/switcher")
        assert.is_true(Switcher.open())
        ctx.scan_task()
        assert.are.equal(0, scans)
        assert.are.equal("Home", ctx.network_menu.item_table[1].text)
        ctx.network_menu.item_table[1].callback()
        assert.are.equal(4, #ctx.button_dialog.buttons)
        ctx.button_dialog.buttons[3][1].callback()
        assert.are.equal(7, ctx.NetworkMgr.disconnected.wpa_supplicant_id)
        assert.are.equal("saved", ctx.network_menu.item_table[1].network.password)
        assert.are.equal("Saved", ctx.network_menu.item_table[1]._zen_settings_breadcrumb)
        ctx.network_menu.item_table[1].callback()
        assert.is_nil(ctx.password_dialog)
        assert.are.equal("Home", ctx.NetworkMgr.authenticated.ssid)

        ctx.network_menu.custom_title_bar.action.callback()
        assert.are.equal(1, scans)
    end)

    it("scans automatically when there is no current network", function()
        ctx.NetworkMgr.current_ssid = nil
        local Switcher = require("modules/interface/network/switcher")
        assert.is_true(Switcher.open())
        ctx.scan_task()
        assert.are.equal(1, ctx.kindle_scans)
    end)

    it("limits network-name retries to eight over five seconds", function()
        local reads = 0
        local retry_time = 0
        local UIManager = require("ui/uimanager")
        local schedule_in = UIManager.scheduleIn
        UIManager.scheduleIn = function(self, delay, action)
            retry_time = retry_time + delay
            schedule_in(self, delay, action)
        end
        ctx.NetworkMgr.getCurrentNetwork = function()
            reads = reads + 1
            error("network name unavailable")
        end
        local Switcher = require("modules/interface/network/switcher")
        assert.is_true(Switcher.open())
        ctx.scan_task()
        for _i = 1, 8 do
            assert.are.equal(1, #ctx.scheduled)
            table.remove(ctx.scheduled, 1)()
        end
        assert.are.equal(9, reads)
        assert.are.equal(5, retry_time)
        assert.are.equal(0, #ctx.scheduled)
        assert.are.equal(0, ctx.kindle_scans)
        assert.are.equal("Connected", ctx.network_menu.item_table[1].text)
    end)

    for _i, action in ipairs({ "close", "off", "scan" }) do
        it("cancels network-name retries on " .. action, function()
            ctx.NetworkMgr.getCurrentNetwork = function() return { ssid = "" } end
            ctx.NetworkMgr.toggleWifiOff = function(self, callback) self:turnOffWifi() callback() end
            assert.is_true(require("modules/interface/network/switcher").open())
            ctx.scan_task()
            assert.are.equal(1, #ctx.scheduled)
            local pending = ctx.scheduled[1]
            if action == "close" then
                ctx.network_menu:onClose()
            elseif action == "off" then
                ctx.network_menu.custom_title_bar.toggle.callback()
            else
                ctx.network_menu.custom_title_bar.action.callback()
            end
            for _j, task in ipairs(ctx.scheduled) do assert.not_equal(pending, task) end
            while #ctx.scheduled > 0 do table.remove(ctx.scheduled, 1)() end
            assert.are.equal(action == "scan" and 1 or 0, ctx.kindle_scans)
            assert.are.equal(action == "scan" and "Home" or action == "off" and "Off" or "Connected",
                ctx.network_menu.item_table[1].text)
        end)
    end

    it("cancels an active scan and accepts idle results after reopening", function()
        local Switcher = require("modules/interface/network/switcher")
        assert.is_true(Switcher.open())
        ctx.scan_task()
        ctx.network_menu.custom_title_bar.action.callback()

        assert.are.equal(1, ctx.kindle_scans)
        assert.are.equal(1, #ctx.scheduled)
        local pending_poll = ctx.scheduled[1]

        ctx.network_menu.custom_title_bar.close_callback()

        assert.are.equal(0, #ctx.scheduled)
        assert.are.equal(1, ctx.scan_handle_closes)
        pending_poll()
        assert.are.equal("Searching for networks…", ctx.network_menu.item_table[1].text)

        ctx.kindle_scan_stays_idle = true
        assert.is_true(Switcher.open())
        ctx.finish_scan()
        assert.are.equal(2, ctx.kindle_scans)
        assert.are.equal("Guest", ctx.network_menu.item_table[2].text)
    end)

    it("restarts a pending scan from the title bar without overlapping polls", function()
        local Switcher = require("modules/interface/network/switcher")
        assert.is_true(Switcher.open())
        local refresh = ctx.network_menu.custom_title_bar.action
        assert.are.equal("/tmp/zen-ui/icons/quick_sync.svg", refresh.file)

        ctx.scan_task()
        refresh.callback()
        assert.are.equal(1, ctx.kindle_scans)
        while #ctx.scheduled > 0 do table.remove(ctx.scheduled, 1)() end

        refresh.callback()
        assert.are.equal("Searching for networks…", ctx.network_menu.item_table[1].text)
        assert.are.equal(2, ctx.kindle_scans)
        local pending_poll = ctx.scheduled[1]
        refresh.callback()
        assert.are.equal(3, ctx.kindle_scans)
        assert.are.equal(1, #ctx.scheduled)
        pending_poll()
        assert.are.equal(1, #ctx.scheduled)
        while #ctx.scheduled > 0 do table.remove(ctx.scheduled, 1)() end
        assert.are.equal("Guest", ctx.network_menu.item_table[2].text)
    end)

    it("uses settings back navigation when opened from Settings", function()
        local Switcher = require("modules/interface/network/switcher")
        local plugin = {}
        assert.is_true(Switcher.open(nil, true, plugin))
        assert.is_true(ctx.network_menu.custom_title_bar.back_visible)
        assert.is_false(ctx.network_menu.custom_title_bar.close_visible)
        assert.are.equal(plugin, ctx.network_menu.custom_title_bar.plugin)
        -- Hold returns to the settings root, which closes this subpage; without a page it just closes.
        local SettingsPage = { backToRoot = function() return true end }
        ZenSpec.replace("modules/settings/page", SettingsPage)
        assert.is_true(ctx.network_menu.custom_title_bar.back_hold_callback())
        assert.are.equal(ctx.network_menu.custom_title_bar.back_callback, ctx.network_menu.onCloseZenSettingsSubpages)

        ctx.network_menu.custom_title_bar.back_callback()
        ctx.scan_task()
        assert.are.equal(0, ctx.kindle_scans)

        assert.is_true(Switcher.open(nil, true))
        ctx.network_menu.dimen = { w = 600 }
        assert.is_true(ctx.network_menu:onSwipe(nil, {
            direction = "east",
            pos = { x = 100 },
        }))
        ctx.scan_task()
        assert.are.equal(0, ctx.kindle_scans)
    end)
end)
