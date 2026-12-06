-- Stands in for /usr/bin/ace_bt_cli where the firmware dropped it (5.19) but still ships its
-- commands as a module. Run by KOReader's luajit, never required: init makes the process the
-- bluetooth user. One command per stdin line; "exit" ends it.
local ffi = require("ffi")
ffi.cdef[[
typedef struct ace_cmd { const char *name; const char *desc; uint32_t flags; void *target; void *pad; } ace_cmd;
extern ace_cmd ace_bt_cli[];
typedef int (*ace_handler)(int argc, const char **argv);
int setvbuf(void *stream, char *buf, int mode, size_t size);
extern void *stdout;
]]
ffi.C.setvbuf(ffi.C.stdout, nil, 2, 0) -- unbuffered: the caller greps the output while this runs
local module = ffi.load("/usr/lib/libace_bt_cli_module.so")

local function run(line)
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
    print("unknown command: " .. line)
end

run("init") -- opens the session, as the bluetooth user
for line in io.lines() do
    if line == "exit" then break end
    run(line)
end
os.exit(0) -- straight out: the module's threads are still running
