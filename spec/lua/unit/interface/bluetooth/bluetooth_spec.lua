describe("Bluetooth state cache", function()
    local originals
    local state
    local reads

    before_each(function()
        originals = {}
        for _i, name in ipairs({
            "device", "modules/interface/bluetooth/kobo_bluetooth", "common/core/zen_logger", "modules/interface/bluetooth/bluetooth",
            "modules/interface/bluetooth/switcher", "modules/interface/bluetooth/adapters/kindle",
            "modules/interface/bluetooth/adapters/kobo", "modules/interface/bluetooth/adapters/pocketbook",
            "modules/interface/bluetooth/adapters/common", "ui/uimanager", "ui/event", "liblipclua", "libopenlipclua",
            "libs/libkoreader-lfs",
        }) do
            originals[name] = package.loaded[name] or false
        end
        state, reads = false, 0
        ZenSpec.replace("device", { isKindle = function() return false end })
        ZenSpec.replace("ui/event", { new = function(_self, name) return { name = name } end })
        ZenSpec.replace("ui/uimanager", { broadcastEvent = function() end, forceRePaint = function() end })
        ZenSpec.replace("modules/interface/bluetooth/kobo_bluetooth", {
            getState = function()
                reads = reads + 1
                return state
            end,
            isAvailable = function() return true end,
            onSuspend = function() end,
        })
        ZenSpec.replace("common/core/zen_logger", {
            new = function() return { info = function() end, warn = function() end } end,
        })
        ZenSpec.replace("libopenlipclua", {})
        for _i, name in ipairs({ "kindle", "kobo", "pocketbook", "common" }) do
            ZenSpec.unload("modules/interface/bluetooth/adapters/" .. name)
        end
        ZenSpec.unload("modules/interface/bluetooth/bluetooth")
    end)

    after_each(function()
        for name, module in pairs(originals) do package.loaded[name] = module or nil end
    end)

    it("serves paint-time reads without querying hardware", function()
        local Bluetooth = require("modules/interface/bluetooth/bluetooth")
        assert.is_nil(Bluetooth.getCachedState())
        assert.is_false(Bluetooth.getState())
        assert.is_false(Bluetooth.getCachedState())
        assert.are.equal(1, reads)

        state = true
        assert.is_false(Bluetooth.getCachedState())
        assert.are.equal(1, reads)
        assert.is_true(Bluetooth.getState())
        assert.are.equal(2, reads)
    end)

    it("verifies PocketBook power changes and completes once", function()
        ZenSpec.replace("device", {
            isKindle = function() return false end,
            isPocketBook = function() return true end,
        })
        local enabled = false
        ZenSpec.replace("ui/uimanager", { broadcastEvent = function() end, forceRePaint = function() end,
            scheduleIn = function(_self, _delay, callback)
            callback()
        end })
        local popen_stub = stub(io, "popen", function()
            return {
                read = function() return enabled and "BT_STATE_READY" or "BT_STATE_OFF" end,
                close = function() return 0 end,
            }
        end)
        local execute_stub = stub(os, "execute", function()
            enabled = true
            return 0
        end)
        ZenSpec.unload("modules/interface/bluetooth/bluetooth")
        local Bluetooth = require("modules/interface/bluetooth/bluetooth")
        local calls = 0
        assert.is_true(Bluetooth.setEnabled(true, function(ok)
            assert.is_true(ok)
            calls = calls + 1
        end))
        assert.are.equal(1, calls)
        assert.is_true(Bluetooth.isEnabled())
        execute_stub:revert()
        popen_stub:revert()
    end)

    it("uses BTenable for Kindle power changes and verifies the resulting state", function()
        ZenSpec.replace("device", { isKindle = function() return true end })
        local scheduled, requests = {}, {}
        local cancelled = false
        ZenSpec.replace("modules/interface/bluetooth/switcher", { cancelScan = function()
            cancelled = true
        end })
        local request_ok, btenable_ok = true, true
        state = true
        ZenSpec.replace("ui/uimanager", { broadcastEvent = function() end, forceRePaint = function() end,
            scheduleIn = function(_self, _delay, callback)
            scheduled[#scheduled + 1] = callback
        end })
        ZenSpec.replace("liblipclua", { init = function()
            return {
                get_int_property = function() return state and 1 or 0 end,
                set_int_property = function(_self, _service, property, value)
                    requests[#requests + 1] = { property, value }
                    if not request_ok then error("LIPC request failed") end
                    state = value == 0
                    return 0
                end,
                set_string_property = function(_self, _service, property, value)
                    if value == "0:6" then assert.is_true(cancelled) end
                    requests[#requests + 1] = { property, value }
                    if not request_ok or (property == "BTenable" and not btenable_ok) then
                        error("LIPC request failed")
                    end
                    if property == "BTenable" then state = value == "1:6" end
                    return {} -- liblipclua may return a handle rather than a status code.
                end,
                close = function() end,
            }
        end })
        local Bluetooth = require("modules/interface/bluetooth/bluetooth")
        local results = {}
        local no_shell = stub(os, "execute", function() error("unexpected shell fallback") end)
        assert.is_true(Bluetooth.setEnabled(false, function(ok) results[#results + 1] = ok end))
        assert.is_true(cancelled)
        assert.are.same({ { "BTenable", "0:6" }, { "BTenable", "0:1" } }, requests)
        assert.are.same({ true }, results)
        assert.are.equal(0, #scheduled)
        assert.is_false(Bluetooth.getState())
        assert.is_true(Bluetooth.setEnabled(true, function(ok) results[#results + 1] = ok end))
        assert.are.same({ { "BTenable", "0:6" }, { "BTenable", "0:1" }, { "BTenable", "1:6" } }, requests)
        assert.are.same({ true, true }, results)
        assert.is_true(Bluetooth.getState())
        no_shell:revert()

        btenable_ok = false
        local enable_shell = stub(os, "execute", function() return 1 end)
        assert.is_true(Bluetooth.setEnabled(false, function(ok) results[#results + 1] = ok end))
        enable_shell:revert()
        assert.are.same({ { "BTenable", "0:6" }, { "BTenable", "0:1" }, { "BTenable", "1:6" },
            { "BTenable", "0:6" }, { "BTflightMode", 1 } }, requests)
        assert.are.same({ true, true, true }, results)
        assert.is_false(Bluetooth.getState())

        btenable_ok = true
        state = true
        request_ok = false
        local shell_requests = {}
        local execute_stub = stub(os, "execute", function(command)
            shell_requests[#shell_requests + 1] = command
            return 1
        end)
        local accepted = Bluetooth.setEnabled(false, function(ok) results[#results + 1] = ok end)
        assert.is_false(accepted)
        assert.are.equal(2, #shell_requests)
        assert.is_truthy(shell_requests[1]:find("BTenable 0:6", 1, true))
        assert.is_truthy(shell_requests[2]:find("BTflightMode 1", 1, true))
        assert.are.same({ true, true, true, false }, results)
        assert.is_true(Bluetooth.getState())

        require("modules/interface/bluetooth/adapters/kindle").new = function()
            return {
                getDeviceList = function() return { { address = "AA:BB:CC:DD:EE:FF", connected = true } } end,
                disconnect = function(_device, callback) callback(true) end,
                close = function() end,
            }
        end
        assert.is_false(Bluetooth.setEnabled(false, function(ok) results[#results + 1] = ok end))
        assert.is_false(results[#results])
        execute_stub:revert()
    end)

    -- A Kindle read through the same LIPC stubs as the power tests, on a clock the test moves: the
    -- adapter caches reads for 2 s.
    local function kindle_radio(scheduled, requests, broadcasts)
        ZenSpec.replace("device", { isKindle = function() return true end })
        ZenSpec.replace("ui/uimanager", {
            broadcastEvent = function(_self, event) broadcasts[#broadcasts + 1] = event.name end,
            forceRePaint = function() end,
            unschedule = function(_self, callback)
                for index = #scheduled, 1, -1 do
                    if scheduled[index] == callback then table.remove(scheduled, index) end
                end
            end,
            scheduleIn = function(_self, _delay, callback) scheduled[#scheduled + 1] = callback end,
        })
        ZenSpec.replace("liblipclua", { init = function()
            return {
                get_int_property = function() return state and 1 or 0 end,
                set_string_property = function(_self, _service, property, value)
                    requests[#requests + 1] = { property, value }
                    if property == "BTenable" then state = value == "1:6" end
                    return {}
                end,
                close = function() end,
            }
        end })
        local clock = { now = 1000 }
        local time_stub = stub(os, "time", function() return clock.now end)
        local shell_stub = stub(os, "execute", function() error("unexpected shell fallback") end)
        finally(function()
            time_stub:revert()
            shell_stub:revert()
        end)
        return require("modules/interface/bluetooth/bluetooth"), clock
    end

    it("turns the Kindle radio back on when switching Wi-Fi off took it down", function()
        local scheduled, requests, broadcasts = {}, {}, {}
        state = true
        local Bluetooth, clock = kindle_radio(scheduled, requests, broadcasts)
        local function run_scheduled()
            while #scheduled > 0 do
                clock.now = clock.now + 1
                table.remove(scheduled, 1)()
            end
        end
        local function switch_wifi_off(radio_off, reports_late)
            for index = #requests, 1, -1 do requests[index] = nil end
            clock.now = clock.now + 3
            Bluetooth.onNetworkDisconnecting()
            if radio_off and not reports_late then state = false end
            if not reports_late then clock.now = clock.now + 3 end
            Bluetooth.onNetworkDisconnected()
            if radio_off and reports_late then state = false end
            run_scheduled()
            return requests
        end

        assert.are.same({ { "BTenable", "1:6" } }, switch_wifi_off(true))
        assert.is_true(Bluetooth.getState())
        -- A direct switch-off reports back before the radio is down.
        assert.are.same({ { "BTenable", "1:6" } }, switch_wifi_off(true, true))
        assert.are.same({}, switch_wifi_off(false)) -- the radio stayed on
        state = false
        assert.are.same({}, switch_wifi_off(false)) -- off before Wi-Fi went: stays off
    end)

    it("shows the Kindle radio again once btfd brings it back after a wake", function()
        local scheduled, requests, broadcasts = {}, {}, {}
        state = true
        local Bluetooth, clock = kindle_radio(scheduled, requests, broadcasts)

        Bluetooth.onSuspend()
        state = false -- btfd powered it off for the suspend
        Bluetooth.onResume()
        assert.are.equal(1, #scheduled)
        clock.now = clock.now + 3
        assert.is_false(Bluetooth.getState()) -- the toggle, read inside btfd's restore wait
        clock.now = clock.now + 3
        table.remove(scheduled, 1)()
        assert.are.same({}, broadcasts)
        state = true -- restored
        clock.now = clock.now + 3
        table.remove(scheduled, 1)()
        assert.are.same({ "BluetoothStateChanged" }, broadcasts)
        assert.is_true(Bluetooth.getCachedState())
        assert.are.equal(0, #scheduled)

        state = false
        clock.now = clock.now + 3
        Bluetooth.onSuspend() -- off at sleep: nothing to watch for
        Bluetooth.onResume()
        assert.are.equal(0, #scheduled)
        assert.are.same({}, requests)
    end)

    it("turns the radio back on after a wake where the older Kindle btfd leaves it off", function()
        local lfs = require("libs/libkoreader-lfs")
        ZenSpec.replace("libs/libkoreader-lfs", setmetatable({
            attributes = function(path, ...)
                if path == "/usr/lib/libacsbtfdlib.so" then return "file" end
                return lfs.attributes(path, ...)
            end,
        }, { __index = lfs }))
        local scheduled, requests, broadcasts = {}, {}, {}
        state = true
        local Bluetooth, clock = kindle_radio(scheduled, requests, broadcasts)

        Bluetooth.onSuspend()
        state = false -- btfd powered it off for the suspend
        Bluetooth.onResume()
        assert.are.equal(1, #scheduled) -- the restore: no wait for btfd
        clock.now = clock.now + 3
        table.remove(scheduled, 1)()
        assert.are.same({ { "BTenable", "1:6" } }, requests)
        assert.is_true(Bluetooth.getState())

        requests[1] = nil
        clock.now = clock.now + 3
        Bluetooth.onSuspend() -- woken before btfd powered it off
        Bluetooth.onResume()
        clock.now = clock.now + 3
        table.remove(scheduled, 1)()
        assert.are.same({}, requests)

        state = false
        clock.now = clock.now + 3
        Bluetooth.onSuspend() -- off at sleep: stays off
        Bluetooth.onResume()
        assert.are.equal(0, #scheduled)
    end)

    it("keeps verifying delayed Kindle power changes if BTflightMode fallback fails", function()
        ZenSpec.replace("device", { isKindle = function() return true end })
        local scheduled, requests, delays = {}, {}, {}
        local radio_state = 2
        ZenSpec.replace("ui/uimanager", { broadcastEvent = function() end, forceRePaint = function() end,
            scheduleIn = function(_self, delay, callback)
            scheduled[#scheduled + 1] = callback
            delays[#delays + 1] = delay
        end })
        ZenSpec.replace("liblipclua", { init = function()
            return {
                get_int_property = function() return radio_state end,
                set_string_property = function(_self, _service, property, value)
                    requests[#requests + 1] = { property, value }
                    return 0
                end,
                set_int_property = function(_self, _service, property, value)
                    requests[#requests + 1] = { property, value }
                    error("BTflightMode unavailable")
                end,
                close = function() end,
            }
        end })
        local Bluetooth = require("modules/interface/bluetooth/bluetooth")
        local shell_stub = stub(os, "execute", function() return 1 end)
        local results = {}
        Bluetooth.setEnabled(false, function(ok) results[#results + 1] = ok end)
        assert.are.same({ { "BTenable", "0:6" }, { "BTenable", "0:1" } }, requests)
        for _i = 1, 5 do
            local callback = table.remove(scheduled, 1)
            assert.is_function(callback)
            callback()
        end
        assert.are.same({}, results)
        radio_state = 0
        table.remove(scheduled, 1)()
        assert.are.same({ true }, results)
        assert.are.same({ 0.5, 0.5, 1, 2, 4, 8 }, delays)
        assert.are.same({ { "BTenable", "0:6" }, { "BTenable", "0:1" }, { "BTflightMode", 1 } }, requests)
        assert.are.equal(0, #scheduled)

        Bluetooth.setEnabled(true, function(ok) results[#results + 1] = ok end)
        for _i = 1, 3 do table.remove(scheduled, 1)() end
        assert.are.same({ { "BTenable", "0:6" }, { "BTenable", "0:1" }, { "BTflightMode", 1 },
            { "BTenable", "1:6" }, { "BTenable", "1:1" }, { "BTflightMode", 0 } }, requests)
        radio_state = 1
        table.remove(scheduled, 1)()
        assert.are.same({ true, true }, results)
        assert.are.equal(0, #scheduled)

        local popen_stub = stub(io, "popen", function()
            return { read = function() return 1 end, close = function() end }
        end)
        Bluetooth.setEnabled(false, function(ok) results[#results + 1] = ok end)
        for _i = 1, 7 do table.remove(scheduled, 1)() end
        assert.are.same({ true, true, false }, results)
        popen_stub:revert()
        shell_stub:revert()
    end)

    it("reports pending before requesting Bluetooth power and clears it before completion", function()
        local Bluetooth = require("modules/interface/bluetooth/bluetooth")
        local finish
        local states = {}
        package.loaded["ui/uimanager"].broadcastEvent = function(_self, event)
            assert.are.equal("BluetoothStateChanged", event.name)
            states[#states + 1] = Bluetooth.isChanging()
        end
        package.loaded["modules/interface/bluetooth/kobo_bluetooth"].setEnabled = function(_enabled, callback)
            assert.is_true(Bluetooth.isChanging())
            finish = callback
            return true
        end
        local completed = 0
        for _i, success in ipairs({ true, false }) do
            Bluetooth.setEnabled(true, function(ok)
                assert.are.equal(success, ok)
                assert.is_false(Bluetooth.isChanging())
                completed = completed + 1
            end)
            assert.is_true(Bluetooth.isChanging())
            finish(success)
            assert.is_false(Bluetooth.isChanging())
        end
        assert.are.equal(2, completed)
        assert.are.same({ true, false, true, false }, states)
    end)

    it("offers the backend's way out of a conflict instead of reporting Bluetooth unavailable", function()
        local conflict, offered, reasons, radio_state = true, 0, {}, nil
        ZenSpec.replace("device", { isKindle = function() return true end })
        ZenSpec.replace("modules/interface/bluetooth/adapters/kindle", {
            readState = function() return radio_state end,
            setPower = function() error("radio requested") end,
            conflict = function() return conflict end,
            isAvailable = function() return conflict end,
            resolveConflict = function() offered = offered + 1 end,
        })
        local Bluetooth = require("modules/interface/bluetooth/bluetooth")
        local function toggle()
            return Bluetooth.toggle(function(_ok, reason) reasons[#reasons + 1] = reason end)
        end
        assert.is_true(Bluetooth.isAvailable()) -- the entry stays up to reach the offer
        assert.is_false(toggle())
        assert.are.same({ 1, {} }, { offered, reasons })
        radio_state = 0 -- the stock stack still answers, for a radio it no longer has
        assert.is_false(toggle())
        assert.are.same({ 2, {} }, { offered, reasons })
        conflict, radio_state = false, nil
        assert.is_false(Bluetooth.isAvailable())
        assert.is_false(toggle())
        assert.are.same({ 2, { "Bluetooth is unavailable." } }, { offered, reasons })
    end)

    it("keeps a newer Bluetooth request pending when the previous request completes", function()
        local Bluetooth = require("modules/interface/bluetooth/bluetooth")
        local callbacks = {}
        package.loaded["modules/interface/bluetooth/kobo_bluetooth"].setEnabled = function(_enabled, callback)
            callbacks[#callbacks + 1] = callback
            return true
        end
        Bluetooth.setEnabled(true)
        Bluetooth.setEnabled(false)
        callbacks[1](true)
        assert.is_true(Bluetooth.isChanging())
        callbacks[2](true)
        assert.is_false(Bluetooth.isChanging())
        assert.is_false(Bluetooth.getCachedState())
    end)

    it("turns the radio back on after a sleep that powered it off", function()
        local Bluetooth = require("modules/interface/bluetooth/bluetooth")
        local UIManager = package.loaded["ui/uimanager"]
        local Kobo = package.loaded["modules/interface/bluetooth/kobo_bluetooth"]
        local timers, requests, powered_off = {}, {}, true
        UIManager.scheduleIn = function(_self, delay, callback)
            assert.are.equal(2, delay)
            timers[#timers + 1] = callback
        end
        UIManager.unschedule = function(_self, callback)
            for index = #timers, 1, -1 do
                if timers[index] == callback then table.remove(timers, index) end
            end
        end
        Kobo.onSuspend = function() return powered_off end
        Kobo.setEnabled = function(enabled, done)
            requests[#requests + 1] = enabled
            done(true)
            return true
        end

        Bluetooth.onResume()
        assert.are.equal(0, #timers) -- nothing owed

        Bluetooth.onSuspend()
        Bluetooth.onResume()
        assert.are.equal(1, #timers)
        powered_off = false
        Bluetooth.onSuspend() -- asleep again before the restore ran
        assert.are.equal(0, #timers)
        Bluetooth.onResume()
        timers[1]()
        assert.are.same({ true }, requests)
        assert.is_true(Bluetooth.getCachedState())

        timers = {}
        Bluetooth.onSuspend() -- left on by the backend, or turned off by hand since
        Bluetooth.onResume()
        assert.are.equal(0, #timers)
    end)
end)
