describe("Kindle ACE Bluetooth CLI host", function()
    local HOST = ZenSpec.root .. "/modules/menu/bluetooth_adapters/kindle_ace_cli.lua"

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
        local loaded
        local ffi = package.loaded.ffi
        package.loaded.ffi = {
            cdef = function() end,
            C = { stdout = {}, setvbuf = function(_stream, _buffer, mode) calls[#calls + 1] = "setvbuf:" .. mode end },
            load = function(path) loaded = path; return module end,
            string = function(text) return text end,
            cast = function(_type, target) return target end,
            new = function() return {} end,
        }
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
        assert.are.equal("/usr/lib/libace_bt_cli_module.so", loaded)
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
end)
