-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

describe("Kindle ACE Bluetooth CLI host", function()
    local HOST = ZenSpec.root .. "/modules/interface/bluetooth/adapters/kindle_ace_cli.lua"

    -- Stands in for the module's exported command table: C arrays are 0-based and end on a nil name.
    local function run(lines)
        local calls, printed, exited = {}, {}, nil
        local function handler(name)
            return function(argc, argv)
                local args = {}
                for i = 0, argc - 1 do args[#args + 1] = argv[i] end
                calls[#calls + 1] = name .. "(" .. table.concat(args, ",") .. ")"
            end
        end
        local function command(name) return { name = name, flags = 1, target = handler(name) } end
        local ble = { [0] = command("regble"), command("startdefbeaconscan"), {} }
        local module = { ace_bt_cli = {
            [0] = command("init"), command("enableHCI"), command("pair"),
            { name = "ble", flags = 0, target = ble }, {},
        } }
        local loads = {}
        local ffi = package.loaded.ffi
        ZenSpec.replace("ffi", {
            cdef = function() end,
            C = { stdout = {}, setvbuf = function(_stream, _buffer, mode) calls[#calls + 1] = "setvbuf:" .. mode end },
            load = function(path, global) loads[#loads + 1] = path .. (global and " global" or ""); return module end,
            string = function(text) return text end,
            cast = function(_type, target) return target end,
            new = function() return {} end,
        })
        local lines_stub = stub(io, "lines", function()
            local i = 0
            return function() i = i + 1; return lines[i] end
        end)
        local exit_stub = stub(os, "exit", function(code) exited = code end)
        local print_original = print
        _G.print = function(text) printed[#printed + 1] = text end -- luacheck: ignore
        local ok, err = pcall(dofile, HOST)
        _G.print = print_original -- luacheck: ignore
        exit_stub:revert()
        lines_stub:revert()
        package.loaded.ffi = ffi
        assert.is_true(ok, tostring(err))
        -- 5.20's module leaves libace_bt to its host: loaded first, for the module to resolve against.
        assert.are.same({ "/usr/lib/libace_bt.so global", "/usr/lib/libace_bt_cli_module.so" }, loads)
        return calls, printed, exited
    end

    it("opens the session, then runs each stdin command with its parameters until exit", function()
        local calls, printed, exited = run({
            "enableHCI", "ble regble", "pair AA:BB:CC:DD:EE:FF 2", "ble nosuch", "bogus", "", "exit", "enableHCI",
        })
        assert.are.same({
            "setvbuf:2", -- unbuffered: the scan script greps the output while the host runs
            "init()", "enableHCI()", "regble()", "pair(AA:BB:CC:DD:EE:FF,2)",
        }, calls)
        assert.are.same({ "unknown command: ble nosuch", "unknown command: bogus", "unknown command: " }, printed)
        assert.are.equal(0, exited)
    end)

    -- Firmware without the module: the host calls the library itself. status: what the beacon
    -- registration calls back with, nil for no callback.
    local function run_direct(lines, status)
        local calls, pending = {}, 0
        local C = {
            stdout = {}, setvbuf = function() end, usleep = function() end, getpid = "getpid",
            setgid = function(id) calls[#calls + 1] = "gid:" .. id; return 0 end,
            setuid = function(id) calls[#calls + 1] = "uid:" .. id; return 0 end,
        }
        function C.alarm(seconds)
            local left = pending
            pending = seconds
            return left
        end
        local ace = setmetatable({
            aceBT_openSession = function(_type, _callbacks, out) out[0] = "session"; return 0 end,
            aceBT_RegisterBeaconClient = function(_session, callbacks)
                if status then callbacks[5](status) end
                return 0
            end,
            aceBT_startBeaconScanWithDefaultParams = function(_session, _manufacturer, out) out[0] = "scan" end,
        }, { __index = function(_self, name)
            return function(target) calls[#calls + 1] = name:gsub("aceBT_", "") .. ":" .. target end
        end })
        local ffi, print_original = package.loaded.ffi, print
        package.loaded.ffi = {
            cdef = function() end, C = C,
            load = function(path) return path == "/usr/lib/libace_bt.so" and ace or error("no module") end,
            cast = function(_type, target) return target end,
            new = function(_type, ...) return { ... } end,
        }
        local i = 0
        local lines_stub = stub(io, "lines", function() return function() i = i + 1; return lines[i] end end)
        local exit_stub = stub(os, "exit", function() end)
        _G.print = function(text) calls[#calls + 1] = text end -- luacheck: ignore
        local ok, err = pcall(dofile, HOST)
        _G.print = print_original -- luacheck: ignore
        exit_stub:revert()
        lines_stub:revert()
        package.loaded.ffi = ffi
        assert.is_true(ok, tostring(err))
        return calls
    end

    it("drives the library itself where the firmware dropped the module too", function()
        assert.are.same({
            "gid:1003", "uid:1003", "enableHCI:session", "bleRegister:session", "Beacon Client Registered Success",
            "stopBeaconScan:scan", "stopDeviceDiscovery:session", "disableHCI:session", "unknown command: pair",
        }, run_direct({
            "enableHCI", "ble regble", "ble registerbeacon", "ble stopbeaconscan", "ble startdefbeaconscan",
            "ble stopbeaconscan", "classic stopscan", "disableHCI", "pair", "exit",
        }, 0))
        -- A failed or unanswered registration must not read as one: the scan would never stop.
        assert.are.same({ "gid:1003", "uid:1003" }, run_direct({ "ble registerbeacon", "exit" }, 5))
        assert.are.same({ "gid:1003", "uid:1003" }, run_direct({ "ble registerbeacon", "exit" }))
    end)
end)
