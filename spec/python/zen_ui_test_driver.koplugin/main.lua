-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- This companion plugin is copied only into the isolated test runtime.
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local Event = require("ui/event")
local ffi = require("ffi")
local C = ffi.C
local rapidjson = require("rapidjson")
local UIManager = require("ui/uimanager")
local unknown = require("zen_test_commands/helpers").unknown

if ffi.os == "OSX" then
    ffi.cdef[[
struct zen_test_sockaddr_un {
    unsigned char sun_len;
    unsigned char sun_family;
    char sun_path[104];
};
]]
else
    ffi.cdef[[
struct zen_test_sockaddr_un { unsigned short sun_family; char sun_path[108]; };
]]
end
ffi.cdef[[
int socket(int domain, int type, int protocol);
int bind(int sockfd, const struct sockaddr *addr, unsigned int addrlen);
int listen(int sockfd, int backlog);
int accept(int sockfd, struct sockaddr *addr, unsigned int *addrlen);
int close(int fd);
long read(int fd, void *buf, unsigned long count);
long write(int fd, const void *buf, unsigned long count);
int unlink(const char *pathname);
int poll(struct pollfd *fds, unsigned long nfds, int timeout);
]]

local AF_UNIX = 1
local SOCK_STREAM = 1
local POLLIN = 1
local SOCKET_PATH_MAX = ffi.os == "OSX" and 104 or 108

-- One file per area, each mapping command names to handlers.
local commands = {}
for _i, area in ipairs({ "system", "showcase", "onboarding", "library", "home", "interface", "reader", "end_book", "settings", "arrange", "opds", "updates", "ids" }) do
    for name, handler in pairs(require("zen_test_commands/" .. area)) do
        assert(commands[name] == nil, "driver command registered twice: " .. name)
        commands[name] = handler
    end
end

local Driver = WidgetContainer:extend{}

function Driver:init()
    self.socket_path = os.getenv("ZEN_UI_TEST_SOCKET")
    self.testing = os.getenv("ZEN_UI_TESTING") == "1"
    if os.getenv("ZEN_UI_BENCH") == "1" then
        -- No socket polling: its 20 ms wakeups would add noise to measurements.
        require("zen_bench").start()
        return
    end
    if self.testing and self.socket_path and #self.socket_path < SOCKET_PATH_MAX then
        -- Let FileManager/Reader finish opening and paint before serving commands.
        UIManager:tickAfterNext(function() self:startServer() end)
    end
end

function Driver:startServer()
    pcall(C.unlink, self.socket_path)
    local fd = C.socket(AF_UNIX, SOCK_STREAM, 0)
    if fd < 0 then return end
    local address = ffi.new("struct zen_test_sockaddr_un")
    if ffi.os == "OSX" then address.sun_len = ffi.sizeof(address) end
    address.sun_family = AF_UNIX
    ffi.copy(address.sun_path, self.socket_path)
    if C.bind(fd, ffi.cast("struct sockaddr *", address), ffi.sizeof(address)) < 0
            or C.listen(fd, 4) < 0 then
        C.close(fd)
        return
    end
    self.server_fd = fd
    self:pollServer()
end

function Driver:reply(client, payload)
    local encoded = rapidjson.encode(payload) .. "\n"
    C.write(client, encoded, #encoded)
    C.close(client)
end

function Driver:handleCommand(command)
    local kind = command and command.type
    local handler = commands[kind]
    if not handler then return unknown() end
    return handler(command.params or {}, self, kind)
end

function Driver:pollServer()
    if not self.server_fd then return end
    local pollfd = ffi.new("struct pollfd")
    pollfd.fd = self.server_fd
    pollfd.events = POLLIN
    if C.poll(pollfd, 1, 0) > 0 then
        local client = C.accept(self.server_fd, nil, nil)
        if client >= 0 then
            local buffer = ffi.new("char[65536]")
            local count = C.read(client, buffer, 65535)
            if count > 0 then
                local ok, command = pcall(rapidjson.decode, ffi.string(buffer, count))
                local payload = ok and self:handleCommand(command) or {
                    ok = false,
                    error = "invalid JSON",
                }
                -- Finish deferred UI callbacks and repaint before the next command.
                UIManager:tickAfterNext(function()
                    self:reply(client, payload)
                    if ok and command.type == "shutdown" then
                        UIManager:broadcastEvent(Event:new("Close"))
                        UIManager:nextTick(function() UIManager:quit() end)
                    end
                end)
            else
                C.close(client)
            end
        end
    end
    UIManager:scheduleIn(0.02, function() self:pollServer() end)
end

function Driver:onClose()
    if self.server_fd then C.close(self.server_fd) end
    self.server_fd = nil
    if self.socket_path then pcall(C.unlink, self.socket_path) end
end

return Driver
