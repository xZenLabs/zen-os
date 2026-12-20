-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Stands in for /usr/bin/ace_bt_cli where the firmware dropped it (5.19+): hosts its commands where
-- they ship as a module, else (Paperwhite 5) makes the same library calls itself. Run by KOReader's
-- luajit, never required: init makes the process the bluetooth user. One command per stdin line;
-- "exit" ends it.
local ffi = require("ffi")
ffi.cdef[[
typedef struct ace_cmd { const char *name; const char *desc; uint32_t flags; void *target; void *pad; } ace_cmd;
extern ace_cmd ace_bt_cli[];
typedef int (*ace_handler)(int argc, const char **argv);
int setvbuf(void *stream, char *buf, int mode, size_t size);
extern void *stdout;
int setgid(unsigned int gid);
int setuid(unsigned int uid);
int getpid(void);
int usleep(unsigned int usec);
unsigned int alarm(unsigned int seconds);
int aceBT_openSession(int type, void *callbacks, void **session);
int aceBT_enableHCI(void *session);
int aceBT_disableHCI(void *session);
int aceBT_bleRegister(void *session, void *callbacks);
int aceBT_RegisterBeaconClient(void *session, void *callbacks);
int aceBT_startBeaconScanWithDefaultParams(void *session, uint16_t manufacturer, void **scan);
int aceBT_stopBeaconScan(void *scan);
int aceBT_stopDeviceDiscovery(void *session);
]]
ffi.C.setvbuf(ffi.C.stdout, nil, 2, 0) -- unbuffered: the caller greps the output while this runs
local ace = ffi.load("/usr/lib/libace_bt.so", true) -- global: 5.20's module no longer links it itself
local hosted, module = pcall(ffi.load, "/usr/lib/libace_bt_cli_module.so")

-- The stack calls back on its own threads, where Lua must not run: every callback is a libc function.
local function direct()
    local session, scan = ffi.new("void *[1]"), ffi.new("void *[1]")
    local function address(fn) return ffi.cast("uintptr_t", ffi.cast("void *", fn)) end
    local noop, alarm = address(ffi.C.getpid), address(ffi.C.alarm)
    -- Callback structs, each led by its size in bytes.
    local session_callbacks = ffi.new("uintptr_t[2]", 8, noop)
    local ble_callbacks = ffi.new("uintptr_t[9]", 36, 16, noop, noop) -- 16: the nested common struct
    local beacon_callbacks = ffi.new("uintptr_t[5]", 20, noop, noop, noop, alarm) -- last: alarm(status)
    local commands = {
        enableHCI = function() ace.aceBT_enableHCI(session[0]) end,
        disableHCI = function() ace.aceBT_disableHCI(session[0]) end,
        ["ble regble"] = function() ace.aceBT_bleRegister(session[0], ble_callbacks) end,
        ["ble registerbeacon"] = function()
            ffi.C.alarm(60)
            local status = ace.aceBT_RegisterBeaconClient(session[0], beacon_callbacks)
            ffi.C.usleep(1000000)
            -- Status 0 cleared the alarm; with an error or no callback it is still pending.
            -- lint: allow no-print standalone luajit CLI: stdout is its reply
            if ffi.C.alarm(0) == 0 and status == 0 then print("Beacon Client Registered Success") end
        end,
        ["ble startdefbeaconscan"] = function()
            ace.aceBT_startBeaconScanWithDefaultParams(session[0], 2, scan)
        end,
        ["ble stopbeaconscan"] = function()
            if scan[0] ~= nil then ace.aceBT_stopBeaconScan(scan[0]) end
        end,
        ["classic stopscan"] = function() ace.aceBT_stopDeviceDiscovery(session[0]) end,
    }
    function commands.init()
        local bluetooth = 1003 -- uid and gid
        if ffi.C.setgid(bluetooth) ~= 0 or ffi.C.setuid(bluetooth) ~= 0
            or ace.aceBT_openSession(1, session_callbacks, session) ~= 0 then
            print("no Bluetooth session") -- lint: allow no-print standalone luajit CLI: stdout is its reply
            os.exit(1)
        end
    end
    return function(line)
        if commands[line] then return commands[line]() end
        print("unknown command: " .. line) -- lint: allow no-print standalone luajit CLI: stdout is its reply
    end
end

local function host(line)
    local words = {}
    for word in line:gmatch("%S+") do words[#words + 1] = word end
    local commands, at = module.ace_bt_cli, 1
    while words[at] do
        local entry, i = nil, 0
        while commands[i].name ~= nil do
            if ffi.string(commands[i].name) == words[at] then entry = commands[i]; break end
            i = i + 1
        end
        if not entry then break end
        at = at + 1
        if entry.flags == 0 then -- a group ("ble", "classic")
            commands = ffi.cast("ace_cmd *", entry.target)
        else
            local argc = #words - at + 1
            local argv = ffi.new("const char *[?]", argc + 1)
            for n = 0, argc - 1 do argv[n] = words[at + n] end
            return ffi.cast("ace_handler", entry.target)(argc, argv)
        end
    end
    print("unknown command: " .. line) -- lint: allow no-print standalone luajit CLI: stdout is its reply
end

local run = hosted and host or direct()
run("init") -- opens the session, as the bluetooth user
for line in io.lines() do
    if line == "exit" then break end
    run(line)
end
os.exit(0) -- straight out: the module's threads are still running
