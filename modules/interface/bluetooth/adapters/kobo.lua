-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

local Kobo = require("modules/interface/bluetooth/kobo_bluetooth")
local Agent = require("modules/interface/bluetooth/kobo_agent")
local Common = require("modules/interface/bluetooth/adapters/common")
local UIManager = require("ui/uimanager")

local M = {}

function M.isSupported(Device)
    return Device.isKobo and Device:isKobo() and Kobo.isAvailable()
end

function M.isAvailable() return Kobo.isAvailable() end
function M.onSuspend() return Kobo.onSuspend() end

function M.readState(ui)
    local state = Kobo.getState(ui)
    if state ~= nil then return state and 1 or 0 end
end

-- kobo_bluetooth verifies power itself.
function M.setPower(enabled, request)
    return Kobo.setEnabled(enabled, request.done)
end

function M.new()
    local adapter = { id = "kobo", getDeviceList = Kobo.getDeviceList }
    function adapter.scan(done) Kobo.startScan(done) end
    local function action(name, device, field, expected, done)
        local ok, err = Kobo.deviceAction(name, device)
        if not ok then done(false, err); return end
        Common.verify(adapter, device.address, field, expected, done)
    end
    -- MTK: in the background, with the agent that hears a passkey polled meanwhile.
    local function connect(device, done)
        Agent.start() -- ahead of the connect: the passkey is asked for within a second of it
        local finished, err = Kobo.startAction("connect", device)
        if not finished then
            Agent.stop()
            return done(false, err)
        end
        local polls = 0
        local function poll()
            polls = polls + 1
            Agent.poll(adapter.onPasskey)
            local ok, failure = finished()
            if ok == nil and polls < 120 then
                adapter.pending, adapter.pending_done = poll, done
                return UIManager:scheduleIn(0.5, poll)
            end
            Agent.stop()
            adapter.pending, adapter.pending_done = nil, nil
            if not ok then return done(false, failure or "Bluetooth device did not change state.") end
            Common.verify(adapter, device.address, "connected", true, done)
        end
        poll()
    end
    function adapter.pair(device, done)
        Kobo.finishScan()
        -- Trust first: MTK refuses to pair an untrusted device, and untrusted ones cannot reconnect by themselves.
        Kobo.deviceAction("trust", device)
        if Kobo.pairsOnConnect() then return connect(device, done) end
        action("pair", device, "paired", true, done)
    end
    function adapter.connect(device, done)
        Kobo.finishScan()
        if Kobo.pairsOnConnect() then return connect(device, done) end
        action("connect", device, "connected", true, done)
    end
    function adapter.disconnect(device, done) action("disconnect", device, "connected", false, done) end
    function adapter.forget(device, done) action("forget", device, "paired", false, done) end
    function adapter.close()
        Common.close(adapter)
        Agent.stop()
        Kobo.stopScan()
    end
    return adapter
end

return M
