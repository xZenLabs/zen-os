describe("Zen logger branding", function()
    local backend
    local original_backend
    local captured
    -- Logs through the global logger as KOReader's own code would.
    local upstream_log = assert(loadstring([[return function(level, ...)
        require("logger")[level](...)
    end]], "@/koreader/frontend/device/input.lua"))()
    -- Calls a Zen logger method from a chunk loaded from `path`.
    local function at(path)
        return assert(loadstring("return function(log, ...) log(...) end", "@" .. path))()
    end
    local function from(module)
        return at(ZenSpec.root .. "/" .. module .. ".lua")
    end

    before_each(function()
        package.loaded["common/core/zen_logger"] = nil
        original_backend = package.loaded.logger
        captured = nil
        backend = { levels = { dbg = 1, info = 2, warn = 3, err = 4 } }
        local writers = {}
        for _i, level in ipairs({ "dbg", "info", "warn", "err" }) do
            writers[level] = function(...)
                captured = { ... }
            end
        end
        function backend:setLevel(new_level)
            for level, value in pairs(self.levels) do
                self[level] = value >= new_level and writers[level] or function() end
            end
        end
        backend:setLevel(backend.levels.info)
        ZenSpec.replace("logger", backend)
    end)

    after_each(function()
        package.loaded["common/core/zen_logger"] = nil
        package.loaded.logger = original_backend
    end)

    it("uses ZenOS and strips current and legacy product prefixes", function()
        local logger = require("common/core/zen_logger").new("test")

        from("modules/reader/status_bar")(logger.info, "Zen UI: legacy message")
        assert.are.equal("ZenOS: [modules/reader/status_bar] legacy message", captured[1])

        -- Same file name, another folder: the tag tells them apart.
        from("common/reader/status_bar")(logger.info, "ZenOS: current message")
        assert.are.equal("ZenOS: [common/reader/status_bar] current message", captured[1])

        -- Outside the plugin there is no path to name: the tag given to new() stands.
        at("/elsewhere/patch.lua")(logger.info, "outside")
        assert.are.equal("ZenOS: [test] outside", captured[1])
    end)

    it("follows KOReader log-level changes made after installation", function()
        local logger = require("common/core/zen_logger").new("test")

        assert.is_false(logger.isEnabled("dbg"))
        logger.dbg("hidden")
        assert.is_nil(captured)

        backend:setLevel(backend.levels.dbg)
        assert.is_true(logger.isEnabled("dbg"))
        from("main")(logger.dbg, "visible")
        assert.are.equal("ZenOS: [main] visible", captured[1])
    end)

    it("tags a line once when a second copy installs over the first", function()
        require("common/core/zen_logger").install()
        package.loaded["common/core/zen_logger"] = nil
        local logger = require("common/core/zen_logger").new("test")

        from("modules/reader/status_bar")(backend.info, "through KOReader's logger")
        assert.are.equal("ZenOS: [modules/reader/status_bar] through KOReader's logger", captured[1])
        from("modules/reader/status_bar")(logger.info, "through a Zen logger")
        assert.are.equal("ZenOS: [modules/reader/status_bar] through a Zen logger", captured[1])
    end)

    it("does not wrap its own wrappers when setLevel leaves them in place", function()
        function backend:setLevel() end -- swaps nothing in
        require("common/core/zen_logger").install()
        local wrapped = backend.info

        backend:setLevel(backend.levels.info)

        assert.are.equal(wrapped, backend.info)
        from("main")(backend.info, "once")
        assert.are.equal("ZenOS: [main] once", captured[1])
    end)

    it("keeps a debug level enabled before installation", function()
        backend:setLevel(backend.levels.dbg)
        local logger = require("common/core/zen_logger").new("test")

        from("main")(logger.dbg, "visible")

        assert.are.equal("ZenOS: [main] visible", captured[1])
    end)

    it("omits KOReader network identifiers at every enabled level", function()
        local logger = require("common/core/zen_logger").new("test")
        backend:setLevel(backend.levels.dbg)
        local messages = {
            { "NetworkMgr: interface", "wlan0", "is up @", "10.0.0.86" },
            { "NetworkMgr: interface", "wlan0", "is up @", "fe80::1234%wlan0" },
            { "NetworkMgr: lease_ssid set to", "Private Wi-Fi", "after async restore" },
            { "NetworkMgr: Connected to network", "Private Wi-Fi" },
            { "NetworkMgr: stale DHCP lease detected (lease_ssid=", "Private Wi-Fi", ")" },
            { "WpaSupplicant:getCurrentNetwork: Connected network:", { ssid = "Private Wi-Fi" } },
            { "active network", "ssid=", "Private Wi-Fi" },
            { '{"ssid": "Private Wi-Fi"}' },
            { "device address", "2001:db8::" },
            { "Wi-Fi ESSID: Private" },
            { "lease", "IP= assigned" },
        }
        for _i, level in ipairs({ "dbg", "info", "warn", "err" }) do
            for _j, args in ipairs(messages) do
                captured = nil
                upstream_log(level, unpack(args))
                assert.is_nil(captured)
                logger[level](unpack(args))
                assert.is_nil(captured)
            end
        end

        upstream_log("dbg", "NetworkMgr: socket.udp.setpeername:", "Network is unreachable")
        assert.are.same({ "NetworkMgr: socket.udp.setpeername:", "Network is unreachable" }, captured)
        logger.dbg("connection verified", "ip_assigned=", true)
        assert.is_true(captured[3])
    end)

    it("drops KOReader raw input event dumps but keeps key events", function()
        require("common/core/zen_logger").install()
        backend:setLevel(backend.levels.dbg)
        local key_event = "key event => code: 330 (BTN_TOUCH), value: 1, time: 1795961103.742049"

        upstream_log("dbg", "input event => type: 3 (EV_ABS), code: 53 (ABS_MT_POSITION_X), value: 308, time: 1795961103.742049")
        assert.is_nil(captured)
        upstream_log("dbg", "input event => type: 0 (EV_SYN), code: 0 (SYN_REPORT), value: 0, time: 1795961103.742049")
        assert.is_nil(captured)

        upstream_log("dbg", key_event)
        assert.are.same({ key_event }, captured)
        upstream_log("dbg", "slot", 0, "in tap state...")
        assert.are.same({ "slot", 0, "in tap state..." }, captured)
    end)

    it("skips stack inspection for disabled debug logging", function()
        local logger = require("common/core/zen_logger").new("test")
        local original_getinfo = debug.getinfo
        local inspections = 0
        local getinfo_stub = stub(debug, "getinfo", function(...)
            inspections = inspections + 1
            return original_getinfo(...)
        end)

        logger.dbg("hidden")
        logger.measure("hidden", 1)
        logger.perf("hidden", 1)
        getinfo_stub:revert()

        assert.are.equal(0, inspections)
    end)
end)
