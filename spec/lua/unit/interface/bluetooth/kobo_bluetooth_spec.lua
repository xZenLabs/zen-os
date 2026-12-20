-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

describe("Kobo Bluetooth control", function()
    local saved_modules
    local open_stub, popen_stub, execute_stub
    local device, bluetooth, scheduled, commands, events, wifi_restored, wifi_disabled
    local owner, powered, prevented, allowed, managed_objects, action_reply

    before_each(function()
        saved_modules = {}
        for _i, name in ipairs({
            "device", "common/core/zen_logger", "ui/uimanager", "ui/event",
            "ui/network/manager", "pluginloader", "apps/reader/readerui",
            "apps/filemanager/filemanager", "modules/interface/bluetooth/kobo_bluetooth",
        }) do
            saved_modules[name] = package.loaded[name] or false
        end
        owner, powered = false, false
        managed_objects = ""
        action_reply = "method return sender=:1.2 -> dest=:1.3 reply_serial=2\n"
        prevented, allowed = 0, 0
        wifi_restored, wifi_disabled = 0, 0
        scheduled, commands, events = {}, {}, {}
        device = {
            model = "Kobo_monza",
            isKobo = function() return true end,
            isMTK = function() return true end,
        }
        ZenSpec.replace("device", device)
        ZenSpec.replace("common/core/zen_logger", {
            new = function() return { info = function() end, warn = function() end } end,
            now = os.clock,
        })
        ZenSpec.fake("ui/uimanager", {
            scheduleIn = function(_self, delay, callback)
                scheduled[#scheduled + 1] = { delay = delay, callback = callback }
            end,
            preventStandby = function() prevented = prevented + 1 end,
            allowStandby = function() allowed = allowed + 1 end,
            broadcastEvent = function(_self, event) events[#events + 1] = event end,
        })
        ZenSpec.replace("ui/event", {
            new = function(_self, name, data) return { name = name, data = data } end,
        })
        ZenSpec.replace("ui/network/manager", {
            isWifiOn = function() return false end,
            restoreWifiAsync = function() wifi_restored = wifi_restored + 1 end,
            disableWifi = function() wifi_disabled = wifi_disabled + 1 end,
        })
        ZenSpec.replace("pluginloader", { getPluginInstance = function() return nil end })
        ZenSpec.replace("apps/reader/readerui", {})
        ZenSpec.replace("apps/filemanager/filemanager", {})
        open_stub = stub(io, "open", function(path)
            if path:find("com.kobo.mtk.bluedroid.service", 1, true) then
                return { close = function() end }
            end
        end)
        popen_stub = stub(io, "popen", function(command)
            if command:find("GetManagedObjects", 1, true) then
                return {
                    read = function() return managed_objects end,
                    close = function() end,
                }
            end
            if command:find("Device1", 1, true) or command:find("RemoveDevice", 1, true) then
                commands[#commands + 1] = command
                return { read = function() return action_reply end, close = function() end }
            end
            local value = command:find("NameHasOwner", 1, true) and owner or powered
            return {
                read = function() return "   boolean " .. tostring(value) end,
                close = function() end,
            }
        end)
        execute_stub = stub(os, "execute", function(command)
            commands[#commands + 1] = command
            if command:find("BluedroidManager1.On", 1, true)
                    or command:find("bluetoothd", 1, true) then owner = true end
            if command:find("Powered variant:boolean:true", 1, true) then powered = true end
            if command:find("Powered variant:boolean:false", 1, true) then powered = false end
            return 0
        end)
        ZenSpec.unload("modules/interface/bluetooth/kobo_bluetooth")
        bluetooth = require("modules/interface/bluetooth/kobo_bluetooth")
    end)

    after_each(function()
        open_stub:revert()
        popen_stub:revert()
        execute_stub:revert()
        for name, module in pairs(saved_modules) do
            ZenSpec.replace(name, module or nil)
        end
    end)

    it("reconnects paired devices after powering Bluetooth on", function()
        local discovered_devices = [[
 object path "/org/bluez/hci0/dev_AA_BB_CC_DD_EE_FF"
  string "Paired"
   variant boolean true
  string "Connected"
   variant boolean false
 object path "/org/bluez/hci0/dev_11_22_33_44_55_66"
  string "Paired"
   variant boolean true
  string "Connected"
   variant boolean true
 object path "/org/bluez/hci0/dev_77_88_99_AA_BB_CC"
  string "Paired"
   variant boolean false
  string "Connected"
   variant boolean false
]]

        assert.is_true(bluetooth.setEnabled(true))
        scheduled[1].callback()
        assert.are.equal(1, prevented)
        assert.are.equal(0, allowed)
        assert.is_nil(table.concat(commands, "\n"):find("org.bluez.Device1.Connect", 1, true))

        managed_objects = discovered_devices
        assert.are.equal(1, scheduled[2].delay)
        scheduled[2].callback()

        local all_commands = table.concat(commands, "\n")
        -- The request waits longer than the stack's own attempt takes.
        assert.is_true(all_commands:find("--reply-timeout=25000 --dest=com.kobo.mtk.bluedroid"
            .. " /org/bluez/hci0/dev_AA_BB_CC_DD_EE_FF org.bluez.Device1.Connect", 1, true) ~= nil)
        -- Trusted again ahead of the connect, in the same background shell.
        assert.is_true(all_commands:find("/org/bluez/hci0/dev_AA_BB_CC_DD_EE_FF org.freedesktop.DBus.Properties.Set"
            .. " string:org.bluez.Device1 string:Trusted variant:boolean:true; ", 1, true) ~= nil)
        assert.is_nil(all_commands:find(
            "/org/bluez/hci0/dev_11_22_33_44_55_66 org.bluez.Device1.Connect", 1, true
        ))
        assert.is_nil(all_commands:find(
            "/org/bluez/hci0/dev_77_88_99_AA_BB_CC org.bluez.Device1.Connect", 1, true
        ))

        -- The scan waits for the connect: one made while it runs tends to time out.
        scheduled[3].callback()
        assert.is_nil(table.concat(commands, "\n"):find("Adapter1.StartDiscovery", 1, true))
        scheduled[4].callback()
        assert.is_true(commands[#commands]:find("Adapter1.StartDiscovery", 1, true) ~= nil)
        for _i = 5, 10 do scheduled[_i].callback() end
        assert.is_true(table.concat(commands, "\n"):find("Adapter1.StopDiscovery", 1, true) ~= nil)
        assert.are.equal(1, allowed)
        assert.is_true(bluetooth.getState())
    end)

    it("runs an MTK connect in the background, long enough for a passkey to be typed", function()
        assert.is_true(bluetooth.pairsOnConnect())
        local output
        open_stub:revert()
        open_stub = stub(io, "open", function(path)
            if path:find("com.kobo.mtk.bluedroid.service", 1, true) then return { close = function() end } end
            if path == "/tmp/zenos-bluetooth-action" and output then
                return { read = function() return output end, close = function() end }
            end
        end)
        local remove_stub = stub(os, "remove")
        local finished = bluetooth.startAction("connect", { path = "/org/bluez/hci0/dev_AA_BB_CC_DD_EE_FF" })
        local command = commands[#commands]
        assert.is_true(command:find("--reply-timeout=45000 --dest=com.kobo.mtk.bluedroid"
            .. " /org/bluez/hci0/dev_AA_BB_CC_DD_EE_FF org.bluez.Device1.Connect > ", 1, true) ~= nil)
        assert.are.equal("&", command:sub(-1))
        assert.is_nil(finished()) -- still running
        output = "method return sender=:1.2 -> dest=:1.3 reply_serial=2\n"
        assert.is_true(finished())
        output = "Error org.bluez.Error.Failed: connection timeout\n"
        assert.are.same({ false, "Bluetooth connect failed." }, { finished() })
        assert.is_nil(bluetooth.startAction("connect", { path = "/etc/passwd" })) -- not a device's path
        remove_stub:revert()
        device.model = "Kobo_io"
        assert.is_false(bluetooth.pairsOnConnect())
    end)

    it("lists and manages BlueZ devices without trusting a supplied path", function()
        device.model = "Kobo_io"
        managed_objects = [[
 object path "/org/bluez/hci0/dev_AA_BB_CC_DD_EE_FF"
  string "Address"
   variant string "AA:BB:CC:DD:EE:FF"
  string "Name"
   variant string "Page turner"
  string "Paired"
   variant boolean true
  string "Connected"
   variant boolean false
]]
        local devices = bluetooth.getDeviceList()
        assert.are.equal(1, #devices)
        assert.are.equal("Page turner", devices[1].name)
        assert.is_true(devices[1].paired)
        assert.is_false(devices[1].connected)
        assert.is_true(bluetooth.deviceAction("connect", devices[1]))
        assert.is_true(commands[#commands]:find("org.bluez.Device1.Connect", 1, true) ~= nil)
        assert.is_true(bluetooth.deviceAction("trust", devices[1]))
        assert.is_true(commands[#commands]:find("string:Trusted variant:boolean:true", 1, true) ~= nil)
        assert.is_true(bluetooth.deviceAction("forget", devices[1]))
        assert.is_true(commands[#commands]:find("Adapter1.RemoveDevice", 1, true) ~= nil)
        assert.is_false(bluetooth.deviceAction("connect", { path = "/org/bluez/hci0/dev_A;reboot" }))
        device.model = "Kobo_monza"
        assert.is_true(bluetooth.deviceAction("disconnect", devices[1]))
        assert.is_true(commands[#commands]:find("--dest=com.kobo.mtk.bluedroid", 1, true) ~= nil)
        -- Refused as already under way: left to the caller's state poll. Any other refusal fails.
        action_reply = "Error org.bluez.Error.InProgress: auto-pairing in progress\n"
        assert.is_true(bluetooth.deviceAction("connect", devices[1]))
        action_reply = "Error org.bluez.Error.Failed: br-connection-profile-unavailable\n"
        assert.is_false(bluetooth.deviceAction("connect", devices[1]))
    end)

    it("bounds manager discovery and stops it on close", function()
        device.model = "Kobo_io"
        local results = {}
        bluetooth.startScan(function(ok) results[#results + 1] = ok end)
        assert.are.equal(10, scheduled[1].delay)
        bluetooth.stopScan()
        assert.are.same({ false }, results)
        assert.is_true(commands[#commands]:find("Adapter1.StopDiscovery", 1, true) ~= nil)

        bluetooth.startScan(function(ok) results[#results + 1] = ok end)
        scheduled[2].callback()
        assert.are.same({ false, true }, results)

        -- Ended early for a pairing or a connect, a scan counts as run; with none, nothing happens.
        bluetooth.finishScan()
        assert.are.same({ false, true }, results)
        bluetooth.startScan(function(ok) results[#results + 1] = ok end)
        bluetooth.finishScan()
        assert.are.same({ false, true, true }, results)
        assert.is_true(commands[#commands]:find("Adapter1.StopDiscovery", 1, true) ~= nil)
    end)

    it("reads a bonded MTK device's transport and name from the stack's store, and claims none otherwise", function()
        open_stub:revert()
        open_stub = stub(io, "open", function(path)
            if path == "/data/misc/bluedroid/bt_config.conf" then
                return {
                    read = function()
                        return "[Adapter]\nName = Kobo\n\n[aa:bb:cc:dd:ee:ff]\nName = Pad\nDevClass = 1288\n"
                            .. "DevType = 2\n\n[11:22:33:44:55:66]\nDevType = 1\n"
                    end,
                    close = function() end,
                }
            end
            if path:find("com.kobo.mtk.bluedroid.service", 1, true) then return { close = function() end } end
        end)
        managed_objects = [[
 object path "/org/bluez/hci0/dev_AA_BB_CC_DD_EE_FF"
  string "Address"
   variant string "AA:BB:CC:DD:EE:FF"
  string "Class"
   variant uint32 1288
 object path "/org/bluez/hci0/dev_11_22_33_44_55_66"
  string "Address"
   variant string "11:22:33:44:55:66"
  string "Class"
   variant uint32 1288
 object path "/org/bluez/hci0/dev_77_88_99_AA_BB_CC"
  string "Address"
   variant string "77:88:99:AA:BB:CC"
  string "Class"
   variant uint32 1288
]]
        local devices = bluetooth.getDeviceList()
        assert.is_true(devices[1].le)
        assert.is_false(devices[2].le)
        assert.is_nil(devices[3].le) -- never bonded: its class says nothing here
        assert.is_true(devices[3].hid)
        -- and the name a device paired afresh reads back without
        assert.are.same({ "Pad", "11:22:33:44:55:66", "77:88:99:AA:BB:CC" },
            { devices[1].name, devices[2].name, devices[3].name })
    end)

    it("powers MTK Bluetooth after waking Wi-Fi, then restores Wi-Fi and suspends safely", function()
        assert.is_true(bluetooth.isAvailable())
        assert.is_false(bluetooth.getState())
        assert.is_false(bluetooth.needsRebootOnExit())
        assert.is_true(bluetooth.setEnabled(true))
        assert.are.equal(1, wifi_restored)
        assert.are.equal(1, #scheduled)
        assert.are.equal(1, scheduled[1].delay)
        assert.are.equal(0, #commands)

        scheduled[1].callback()
        assert.is_true(commands[1]:find("BluedroidManager1.On", 1, true) ~= nil)
        assert.is_true(commands[2]:find("Powered variant:boolean:true", 1, true) ~= nil)
        -- fresh from power-on the adapter takes no incoming link: setting this makes it connectable
        assert.is_true(commands[3]:find("Discoverable variant:boolean:false", 1, true) ~= nil)
        assert.is_true(bluetooth.getState())
        assert.is_true(bluetooth.needsRebootOnExit())
        assert.are.equal(1, wifi_disabled)
        assert.are.equal(1, prevented)
        assert.are.equal("BluetoothStateChanged", events[1].name)
        assert.is_true(events[1].data.state)

        assert.is_true(bluetooth.onSuspend())
        assert.is_false(bluetooth.getState())
        owner = false
        assert.is_true(bluetooth.needsRebootOnExit())
        assert.are.equal(1, allowed)
        assert.is_false(events[2].data.state)
        assert.is_nil(table.concat(commands, "\n"):find("Discovery", 1, true)) -- the scan had yet to start
    end)

    it("waits for the Wi-Fi KOReader is restoring after a wake-up, and leaves it on", function()
        local NetworkMgr, wifi_on = require("ui/network/manager"), false
        NetworkMgr.isWifiOn = function() return wifi_on end
        NetworkMgr.pending_connectivity_check = true
        assert.is_true(bluetooth.setEnabled(true))
        scheduled[1].callback()
        assert.are.equal(0, #commands) -- still coming up
        wifi_on = true
        scheduled[2].callback()
        assert.is_true(commands[1]:find("BluedroidManager1.On", 1, true) ~= nil)
        assert.is_true(bluetooth.getState())
        assert.are.same({ 0, 0 }, { wifi_restored, wifi_disabled })

        -- Its association goes first: no connect and no scan until it settles, or 15 s are up.
        managed_objects = ' object path "/org/bluez/hci0/dev_AA_BB_CC_DD_EE_FF"\n  string "Paired"\n'
            .. '   variant boolean true\n  string "Connected"\n   variant boolean false\n'
        for _i = 1, 14 do scheduled[#scheduled].callback() end
        assert.is_nil(table.concat(commands, "\n"):find("Device1.Connect", 1, true))
        scheduled[#scheduled].callback()
        assert.is_true(commands[#commands]:find("Device1.Connect", 1, true) ~= nil)

        -- A sleep that cuts the wait short still owes the radio to the next wake-up.
        powered, wifi_on = false, false
        ZenSpec.unload("modules/interface/bluetooth/kobo_bluetooth")
        bluetooth = require("modules/interface/bluetooth/kobo_bluetooth")
        assert.is_true(bluetooth.setEnabled(true))
        assert.is_true(bluetooth.onSuspend())
        assert.is_false(bluetooth.getState())

        -- A restore that gave up: Bluetooth comes on regardless.
        local sent = #commands
        assert.is_true(bluetooth.setEnabled(true))
        NetworkMgr.pending_connectivity_check = false
        scheduled[#scheduled].callback()
        assert.is_true(commands[sent + 1]:find("BluedroidManager1.On", 1, true) ~= nil)
        assert.are.same({ 0, 1 }, { wifi_restored, wifi_disabled }) -- the one from the sleep
    end)

    it("logs why the power state is unreadable, each command's duration and a failed confirmation", function()
        local lines = {}
        local function capture(...)
            local parts = { ... }
            for index, part in ipairs(parts) do parts[index] = tostring(part) end
            lines[#lines + 1] = table.concat(parts, " ")
        end
        ZenSpec.replace("common/core/zen_logger", {
            new = function() return { info = capture, warn = capture } end, now = os.clock,
        })
        local function reload() -- a fresh module: the state is cached for two seconds
            ZenSpec.unload("modules/interface/bluetooth/kobo_bluetooth")
            bluetooth = require("modules/interface/bluetooth/kobo_bluetooth")
        end
        local function logged(text) return table.concat(lines, "\n"):find(text, 1, true) ~= nil end

        reload()
        owner, powered = true, "Error org.freedesktop.DBus.Error.UnknownObject"
        assert.is_nil(bluetooth.getState())
        assert.is_true(logged("state unreadable reply= boolean Error org.freedesktop.DBus.Error.UnknownObject"))

        reload()
        owner, powered = false, false
        local results = {}
        -- The service takes the command and stays off.
        execute_stub:revert()
        execute_stub = stub(os, "execute", function(command)
            commands[#commands + 1] = command
            return 0
        end)
        package.loaded["ui/uimanager"].scheduleIn = function(_self, _delay, callback) callback() end
        bluetooth.setEnabled(true, function(ok) results[#results + 1] = ok end)
        assert.are.same({ false }, results)
        assert.is_true(logged("starting Bluetooth power sequence wifi_on= false"))
        assert.is_true(logged("command result operation= mtk-manager-on success= true"))
        assert.is_true(logged("elapsed_ms= 0"))
        assert.is_true(logged("power confirmation failed requested= true observed= false"))
    end)

    it("powers Bluetooth off for a sleep whoever turned it on", function()
        owner, powered = true, true -- up since Nickel, before this session
        assert.is_true(bluetooth.onSuspend())
        local all_commands = table.concat(commands, "\n")
        assert.is_true(all_commands:find("variant:boolean:false", 1, true) ~= nil)
        assert.is_true(all_commands:find("BluedroidManager1.Off", 1, true) ~= nil)
        assert.is_false(bluetooth.getState())

        local sent = #commands
        assert.is_false(bluetooth.onSuspend()) -- off already: the wake-up owes nothing
        assert.are.equal(sent, #commands)

        -- The service can die switching off: the radio was on, and is still owed.
        owner, powered = true, true
        execute_stub:revert()
        execute_stub = stub(os, "execute", function(command)
            commands[#commands + 1] = command
            if command:find("BluedroidManager1.Off", 1, true) then
                owner, powered = false, false
                return 256
            end
            return 0
        end)
        assert.is_true(bluetooth.onSuspend())

        device.model = "Kobo_io"
        owner, powered = true, true
        assert.is_true(bluetooth.onSuspend())
        assert.is_true(commands[#commands]:find("killall bluetoothd", 1, true) ~= nil)

        local enabled, turned_off = true, 0
        ZenSpec.replace("pluginloader", { getPluginInstance = function()
            return { kobo_bluetooth = {
                isDeviceSupported = function() return true end,
                isBluetoothEnabled = function() return enabled end,
                turnBluetoothOff = function()
                    turned_off = turned_off + 1
                    enabled = false
                end,
            } }
        end })
        assert.is_true(bluetooth.onSuspend())
        assert.is_false(bluetooth.onSuspend())
        assert.are.equal(1, turned_off)
    end)

    it("remembers an initialized MTK Bluetooth service even when its radio is off", function()
        assert.is_false(bluetooth.getState())
        owner = true
        assert.is_true(bluetooth.needsRebootOnExit())

        owner = false
        assert.is_true(bluetooth.needsRebootOnExit())
        device.model = "Kobo_io"
        assert.is_false(bluetooth.needsRebootOnExit())
    end)

    it("uses the Libra 2 BlueZ startup and shutdown path", function()
        device.model = "Kobo_io"
        managed_objects = [[
 object path "/org/bluez/hci0/dev_AA_BB_CC_DD_EE_FF"
  string "Paired"
   variant boolean true
  string "Connected"
   variant boolean false
]]
        assert.is_true(bluetooth.isAvailable())
        assert.is_false(bluetooth.getState())
        assert.is_true(bluetooth.setEnabled(true))
        assert.is_true(bluetooth.getState())
        assert.are.equal(0, wifi_restored)
        assert.is_true(table.concat(commands, "\n"):find("rtk_hciattach", 1, true) ~= nil)
        assert.is_true(table.concat(commands, "\n"):find(
            "--dest=org.bluez /org/bluez/hci0/dev_AA_BB_CC_DD_EE_FF org.bluez.Device1.Connect", 1, true
        ) ~= nil)
        assert.is_true(bluetooth.setEnabled(false))
        assert.is_false(bluetooth.getState())
        assert.are.equal(1, allowed)
    end)

    it("uses the Clara 2E BlueZ startup and shutdown path", function()
        device.model = "Kobo_goldfinch"
        device.isMTK = function() return false end

        assert.is_true(bluetooth.isAvailable())
        assert.is_false(bluetooth.getState())
        assert.is_true(bluetooth.setEnabled(true))
        assert.is_true(bluetooth.getState())

        local all_commands = table.concat(commands, "\n")
        assert.is_true(all_commands:find(
            "/sbin/hciattach -p ttymxc1 any 1500000 flow -t 20", 1, true
        ) ~= nil)
        assert.is_nil(all_commands:find("rtk_hciattach", 1, true))
        assert.is_true(all_commands:find("--dest=org.bluez", 1, true) ~= nil)

        assert.is_true(bluetooth.setEnabled(false))
        assert.is_false(bluetooth.getState())
        assert.is_true(table.concat(commands, "\n"):find(
            "killall bluetoothd hciattach", 1, true
        ) ~= nil)
    end)

    it("uses the Sage Realtek BlueZ startup and shutdown path", function()
        device.model = "Kobo_cadmus"
        device.isMTK = function() return false end

        assert.is_true(bluetooth.isAvailable())
        assert.is_false(bluetooth.getState())
        assert.is_true(bluetooth.setEnabled(true))
        assert.is_true(bluetooth.getState())
        assert.are.equal(0, wifi_restored)

        local all_commands = table.concat(commands, "\n")
        assert.is_true(all_commands:find("rfkill/rfkill0/state", 1, true) ~= nil)
        assert.is_true(all_commands:find("rtk_hciattach -n -s 115200 /dev/ttyS1 rtk_h5", 1, true) ~= nil)
        assert.is_true(all_commands:find("--dest=org.bluez", 1, true) ~= nil)
        assert.is_nil(all_commands:find("--dest=com.kobo.mtk.bluedroid", 1, true))

        assert.is_true(bluetooth.setEnabled(false))
        assert.is_false(bluetooth.getState())
        assert.are.equal(1, allowed)
        assert.is_true(table.concat(commands, "\n"):find("echo 0 > "
            .. "/sys/devices/platform/bt/rfkill/rfkill0/state", 1, true) ~= nil)
    end)

    it("restores Sage chip power after launcher shutdown and rolls back failed startup", function()
        device.model = "Kobo_cadmus"
        device.isMTK = function() return false end
        local chip_powered, fail_attach = false, false
        execute_stub:revert()
        execute_stub = stub(os, "execute", function(command)
            commands[#commands + 1] = command
            if command:find("ntx_io.lua 126 1", 1, true) then chip_powered = true end
            if command:find("ntx_io.lua 126 0", 1, true) then
                chip_powered, owner, powered = false, false, false
            end
            if command:find("test -e /sys/class/bluetooth/hci0", 1, true) then
                return chip_powered and not fail_attach and 0 or 1
            end
            if command:find("setsid /libexec/bluetooth/bluetoothd", 1, true) then owner = true end
            if command:find("Powered variant:boolean:true", 1, true) then powered = true end
            if command:find("Powered variant:boolean:false", 1, true) then powered = false end
            return 0
        end)

        local results = {}
        assert.is_true(bluetooth.setEnabled(true, function(ok) results[#results + 1] = ok end))
        assert.is_true(chip_powered)
        assert.is_true(bluetooth.getState())
        assert.is_true(bluetooth.setEnabled(false, function(ok) results[#results + 1] = ok end))
        assert.is_false(chip_powered)
        assert.is_false(bluetooth.getState())

        fail_attach = true
        assert.is_false(bluetooth.setEnabled(true, function(ok) results[#results + 1] = ok end))
        assert.is_false(chip_powered)
        assert.is_false(bluetooth.getState())
        assert.are.same({ true, true, false }, results)
        assert.are.equal(1, allowed)
    end)

    it("keeps the control off unsupported devices", function()
        device.isKobo = function() return false end
        assert.is_false(bluetooth.isAvailable())
        assert.is_nil(bluetooth.getState())
        assert.is_false(bluetooth.setEnabled(true))
        assert.are.equal(0, #commands)
    end)

    it("uses native Bluetooth when Kobo plugin lookup fails or is incomplete", function()
        for _i, lookup in ipairs({
            function() error("kobo plugin failed to load") end,
            function() return { kobo_bluetooth = true } end,
        }) do
            ZenSpec.replace("pluginloader", { getPluginInstance = lookup })
            assert.is_true(bluetooth.isAvailable())
            assert.is_false(bluetooth.getState())
        end
    end)

    it("uses native Bluetooth when a loaded Kobo plugin cannot report its state", function()
        for _i, controller in ipairs({
            { isDeviceSupported = function() return true end },
            { isDeviceSupported = function() return true end,
                isBluetoothEnabled = function() error("kobo plugin not initialized") end },
        }) do
            ZenSpec.replace("pluginloader", { getPluginInstance = function()
                return { kobo_bluetooth = controller }
            end })
            assert.is_false(bluetooth.getState())
        end
    end)

    it("uses an active Kobo plugin for its Bluetooth lifecycle", function()
        local calls = {}
        package.loaded["apps/filemanager/filemanager"].instance = { kobo_plugin = { kobo_bluetooth = {
            isDeviceSupported = function() return true end,
            isBluetoothEnabled = function() return false end,
            turnBluetoothOn = function(_self, resume) calls[#calls + 1] = resume end,
        } } }
        assert.is_true(bluetooth.setEnabled(true))
        assert.are.same({ false }, calls)
        assert.are.equal(0, #commands)
        assert.is_true(bluetooth.needsRebootOnExit())
    end)

    it("reads the Kobo plugin of the UI ZenOS boots with, before that UI is the instance", function()
        local ui = { kobo_plugin = { kobo_bluetooth = {
            isDeviceSupported = function() return true end,
            isBluetoothEnabled = function() return true end,
        } } }
        assert.is_true(bluetooth.getState(ui))
        assert.are.equal(0, #commands)
    end)

    it("finds kobo.koplugin by its loader key and waits for Bluetooth startup", function()
        local state, started, finished = false, nil, {}
        local controller = {
            isDeviceSupported = function() return true end,
            isBluetoothEnabled = function() return state end,
            turnBluetoothOn = function(_self, resume, done)
                assert.is_false(resume)
                started = done
            end,
            turnBluetoothOff = function(_self, popup)
                assert.is_false(popup)
                state = false
            end,
        }
        ZenSpec.replace("pluginloader", {
            getPluginInstance = function(_self, name)
                assert.are.equal("kobo", name)
                return { kobo_bluetooth = controller }
            end,
        })

        assert.is_true(bluetooth.setEnabled(true, function(ok) finished[#finished + 1] = ok end))
        assert.are.same({}, finished)
        assert.are.equal(0, #events)
        assert.are.equal(0, #commands)
        state = true
        started()
        started()
        assert.are.same({ true }, finished)
        assert.are.equal("BluetoothStateChanged", events[1].name)
        assert.is_true(events[1].data.state)

        assert.is_true(bluetooth.setEnabled(false, function(ok) finished[#finished + 1] = ok end))
        assert.are.same({ true, true }, finished)
        assert.is_false(events[2].data.state)
        assert.are.equal(0, #commands)
    end)

    it("finds the Kobo plugin through reader and file manager UI slots", function()
        local controller = {
            isDeviceSupported = function() return true end,
            isBluetoothEnabled = function() return true end,
        }
        package.loaded["apps/reader/readerui"].instance = { kobo = { kobo_bluetooth = controller } }
        assert.is_true(bluetooth.getState())
        package.loaded["apps/reader/readerui"].instance = nil
        package.loaded["apps/filemanager/filemanager"].instance = {
            kobo_plugin = { kobo_bluetooth = controller },
        }
        assert.is_true(bluetooth.getState())
        assert.are.equal(0, #commands)
    end)

    it("does not bypass a loaded Kobo plugin when its power request fails", function()
        ZenSpec.replace("pluginloader", { getPluginInstance = function()
            return { kobo_bluetooth = {
                isDeviceSupported = function() return true end,
                isBluetoothEnabled = function() return false end,
                turnBluetoothOn = function() error("plugin failed") end,
            } }
        end })
        local result
        assert.is_false(bluetooth.setEnabled(true, function(ok) result = ok end))
        assert.is_false(result)
        assert.are.equal(0, #commands)
    end)

    it("times out a plugin startup that never completes", function()
        local finish, result, calls = nil, nil, 0
        ZenSpec.replace("pluginloader", { getPluginInstance = function()
            return { kobo_bluetooth = {
                isDeviceSupported = function() return true end,
                isBluetoothEnabled = function() return false end,
                turnBluetoothOn = function(_self, _resume, done) finish = done end,
            } }
        end })
        assert.is_true(bluetooth.setEnabled(true, function(ok)
            result = ok
            calls = calls + 1
        end))
        assert.are.equal(15, scheduled[1].delay)
        assert.is_nil(result)
        scheduled[1].callback()
        assert.is_false(result)
        finish()
        assert.are.equal(1, calls)
        assert.are.equal(0, #events)
        assert.are.equal(0, #commands)
    end)

    it("does not report success when the plugin leaves Bluetooth on", function()
        ZenSpec.replace("pluginloader", { getPluginInstance = function()
            return { kobo_bluetooth = {
                isDeviceSupported = function() return true end,
                isBluetoothEnabled = function() return true end,
                turnBluetoothOff = function() end,
            } }
        end })
        local result
        assert.is_true(bluetooth.setEnabled(false, function(ok) result = ok end))
        for _i = 1, 9 do scheduled[_i].callback() end
        assert.is_false(result)
        assert.are.equal(0, #events)
        assert.are.equal(0, #commands)
    end)
end)
