-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

describe("Kobo pairing agent", function()
    local ffi = require("ffi")
    local load_stub, sent, inbox, registered, closed

    -- A libdbus that records what is sent and plays back queued signals.
    local function fake()
        local message = ffi.cast("DBusMessage *", 1)
        local current
        return {
            dbus_bus_get_private = function() return ffi.cast("DBusConnection *", 1) end,
            dbus_connection_set_exit_on_disconnect = function(_connection, exit) sent[#sent + 1] = "exit=" .. exit end,
            dbus_bus_add_match = function(_connection, rule) sent[#sent + 1] = rule end,
            dbus_message_new_method_call = function(_service, _path, _interface, method)
                sent[#sent + 1] = method
                current = method
                return message
            end,
            dbus_message_new_signal = function(path, interface, name)
                sent[#sent + 1] = path .. " " .. interface .. "." .. name
                return message
            end,
            dbus_message_append_args = function(_message, _kind, first, _next, second)
                sent[#sent + 1] = ffi.string(first[0]) .. (second and ffi.istype("const char *[1]", second)
                    and " " .. ffi.string(second[0]) or second and " " .. tostring(second[0]) or "")
                return 1
            end,
            dbus_connection_send_with_reply_and_block = function()
                if current == "RegisterAgent" and not registered then return nil end
                return message
            end,
            dbus_connection_send = function() return 1 end,
            dbus_connection_flush = function() end,
            dbus_connection_read_write = function() return 1 end,
            dbus_connection_pop_message = function()
                current = table.remove(inbox, 1)
                return current and message or nil
            end,
            dbus_message_is_signal = function(_message, _interface, name) return current.name == name and 1 or 0 end,
            dbus_message_get_args = function(_message, _error, _kind, device, _next, value)
                device[0] = current.device
                value[0] = current.value
                return 1
            end,
            dbus_message_unref = function() end,
            dbus_connection_close = function() closed = closed + 1 end,
            dbus_connection_unref = function() end,
        }
    end

    before_each(function()
        sent, inbox, registered, closed = {}, {}, true, 0
        ZenSpec.unload("modules/interface/bluetooth/kobo_agent")
    end)

    after_each(function()
        if load_stub then load_stub:revert() end
        load_stub = nil
        ZenSpec.unload("modules/interface/bluetooth/kobo_agent")
    end)

    it("does without where libdbus is missing or the service will not register it", function()
        load_stub = stub(ffi, "load", function() error("no such library") end)
        local Agent = require("modules/interface/bluetooth/kobo_agent")
        assert.is_false(Agent.start())
        Agent.poll(function() error("nothing to hear") end)
        Agent.stop()

        load_stub:revert()
        load_stub = stub(ffi, "load", fake)
        registered = false
        ZenSpec.unload("modules/interface/bluetooth/kobo_agent")
        Agent = require("modules/interface/bluetooth/kobo_agent")
        assert.is_false(Agent.start())
        assert.are.equal(1, closed) -- its connection is not left open
    end)

    it("registers on its own connection, and acknowledges each passkey from that connection", function()
        load_stub = stub(ffi, "load", function(path)
            assert.are.equal("/lib/libdbus-1.so.3", path)
            return fake()
        end)
        local Agent = require("modules/interface/bluetooth/kobo_agent")
        assert.is_true(Agent.start())
        assert.are.same({
            "exit=0", -- or libdbus would end KOReader with the bus
            "type='signal',interface='com.kobo.bluetooth.BroadcastAgentManager1'",
            "UnregisterAgent", "/org/zenos/agent", -- one a crash left registered
            "RegisterAgent", "/org/zenos/agent DisplayYesNo",
        }, sent)
        assert.is_true(Agent.start()) -- already there
        assert.are.equal(6, #sent)

        local device = "/org/bluez/hci0/dev_AA_BB_CC_DD_EE_FF"
        inbox = {
            { name = "RequestConfirmation", device = device, value = 4821 },
            { name = "InterfacesAdded" },
            { name = "DisplayPinCode", device = device, value = "0000" },
        }
        local codes = {}
        sent = {}
        Agent.poll(function(code) codes[#codes + 1] = code end)
        assert.are.same({ "004821", "0000" }, codes) -- a passkey is six digits, a PIN as given
        assert.are.same({
            "/org/zenos/agent com.kobo.bluetooth.BroadcastAgent1.RequestConfirmed", device .. " 1",
            "/org/zenos/agent com.kobo.bluetooth.BroadcastAgent1.DisplayedPinCode", device .. " 1",
        }, sent)

        sent = {}
        Agent.stop()
        assert.are.same({ "UnregisterAgent", "/org/zenos/agent" }, sent)
        assert.are.equal(1, closed)
        Agent.poll(function() error("stopped") end)
    end)
end)
