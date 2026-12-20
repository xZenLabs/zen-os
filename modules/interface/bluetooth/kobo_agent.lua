-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Pairing agent for Kobo's MTK Bluetooth service. A device that wants a passkey makes the service
-- broadcast it and wait for an acknowledgement, which only counts from the connection that
-- registered the agent. dbus-send opens one per call, so this keeps its own through libdbus.
-- With no agent the request is never answered, and the service jams.
local ffi = require("ffi")

local SERVICE = "com.kobo.mtk.bluedroid"
local MANAGER, REPLY = "com.kobo.bluetooth.BroadcastAgentManager1", "com.kobo.bluetooth.BroadcastAgent1"
local PATH = "/org/zenos/agent"
local REQUESTS = { RequestConfirmation = "RequestConfirmed", DisplayPinCode = "DisplayedPinCode" } -- signal -> acknowledgement
local OBJECT, STRING, BOOLEAN, UINT32 = ("o"):byte(), ("s"):byte(), ("b"):byte(), ("u"):byte()
local END = ffi.cast("int", 0) -- variadic: a bare number would go as a double

pcall(ffi.cdef, [[
typedef struct DBusConnection DBusConnection;
typedef struct DBusMessage DBusMessage;
DBusConnection *dbus_bus_get_private(int, void *);
void dbus_connection_set_exit_on_disconnect(DBusConnection *, unsigned int);
void dbus_bus_add_match(DBusConnection *, const char *, void *);
DBusMessage *dbus_message_new_method_call(const char *, const char *, const char *, const char *);
DBusMessage *dbus_message_new_signal(const char *, const char *, const char *);
unsigned int dbus_message_append_args(DBusMessage *, int, ...);
unsigned int dbus_message_get_args(DBusMessage *, void *, int, ...);
DBusMessage *dbus_connection_send_with_reply_and_block(DBusConnection *, DBusMessage *, int, void *);
unsigned int dbus_connection_send(DBusConnection *, DBusMessage *, void *);
void dbus_connection_flush(DBusConnection *);
unsigned int dbus_connection_read_write(DBusConnection *, int);
DBusMessage *dbus_connection_pop_message(DBusConnection *);
unsigned int dbus_message_is_signal(DBusMessage *, const char *, const char *);
void dbus_message_unref(DBusMessage *);
void dbus_connection_close(DBusConnection *);
void dbus_connection_unref(DBusConnection *);
]])

local M = {}
local dbus, connection

local function text(value) return ffi.new("const char *[1]", { value }) end

local function call(method, capability)
    local message = dbus.dbus_message_new_method_call(SERVICE, "/org/bluez", MANAGER, method)
    if capability then
        dbus.dbus_message_append_args(message, OBJECT, text(PATH), ffi.cast("int", STRING), text(capability), END)
    else
        dbus.dbus_message_append_args(message, OBJECT, text(PATH), END)
    end
    local reply = dbus.dbus_connection_send_with_reply_and_block(connection, message, 3000, nil)
    dbus.dbus_message_unref(message)
    if reply == nil then return false end
    dbus.dbus_message_unref(reply)
    return true
end

function M.stop()
    if not connection then return end
    call("UnregisterAgent")
    dbus.dbus_connection_close(connection)
    dbus.dbus_connection_unref(connection)
    connection = nil
end

-- false where no agent is to be had: a pairing then goes on without one, as it used to.
function M.start()
    if connection then return true end
    if dbus == nil then
        local ok, library = pcall(ffi.load, "/lib/libdbus-1.so.3")
        dbus = ok and library or false
    end
    if not dbus then return false end
    connection = dbus.dbus_bus_get_private(1, nil) -- the system bus
    if connection == nil then
        connection = nil
        return false
    end
    dbus.dbus_connection_set_exit_on_disconnect(connection, 0) -- or libdbus ends KOReader with the bus
    dbus.dbus_bus_add_match(connection, "type='signal',interface='" .. MANAGER .. "'", nil)
    call("UnregisterAgent") -- one a crash left registered
    if call("RegisterAgent", "DisplayYesNo") then return true end -- the only capability the service takes
    M.stop()
    return false
end

-- Hands each passkey the service has broadcast to on_code, then acknowledges it.
function M.poll(on_code)
    if not connection then return end
    dbus.dbus_connection_read_write(connection, 0)
    while true do
        local message = dbus.dbus_connection_pop_message(connection)
        if message == nil then break end
        for request, acknowledgement in pairs(REQUESTS) do
            if dbus.dbus_message_is_signal(message, MANAGER, request) ~= 0 then
                local device, pin, passkey = text(nil), text(nil), ffi.new("uint32_t[1]")
                local numeric = request == "RequestConfirmation"
                if dbus.dbus_message_get_args(message, nil, OBJECT, device, ffi.cast("int", numeric and UINT32 or STRING),
                        numeric and passkey or pin, END) ~= 0 then
                    if on_code then on_code(numeric and ("%06d"):format(passkey[0]) or ffi.string(pin[0])) end
                    local signal = dbus.dbus_message_new_signal(PATH, REPLY, acknowledgement)
                    dbus.dbus_message_append_args(signal, OBJECT, device, ffi.cast("int", BOOLEAN),
                        ffi.new("uint32_t[1]", 1), END)
                    dbus.dbus_connection_send(connection, signal, nil)
                    dbus.dbus_connection_flush(connection)
                    dbus.dbus_message_unref(signal)
                end
            end
        end
        dbus.dbus_message_unref(message)
    end
end

return M
