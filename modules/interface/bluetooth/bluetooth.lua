-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

local logger = require("common/core/zen_logger").new("bluetooth")

local M = {}
local cached_state
local request_serial = 0
local changing = false
local platform
local resume_on = false -- the backend powered the radio off for a sleep
local RESTORE_DELAY = 2 -- seconds awake first: a wake that goes straight back to sleep restores nothing
local wifi_off_at -- os.time() Wi-Fi started going off with the radio on
local WIFI_OFF_WINDOW = 30 -- seconds a Wi-Fi switch-off may take to report back
local radio_at_sleep = false -- on as the device went to sleep, where the firmware brings it back
local watch -- radio_after_wifi_off or radio_after_wake while one is scheduled
local looks = 0 -- reads left for it

-- Power backend: adapters/<platform> exposes readState/setPower
-- (+ optional isAvailable, conflict/resolveConflict, onSuspend: true when the radio goes off for
-- the sleep and stays off, sleepOffDeferred: that only happens once the device really suspends,
-- wifiOffPowersOff: switching Wi-Fi off takes the radio down with it, radioReturnsOnWake: the
-- firmware powers it off for a sleep and back on some seconds after the wake, and onRadioMissing:
-- called when it never did).
local function backend()
    if not platform then
        local Device = require("device")
        local name = Device.isKindle and Device:isKindle() and "kindle"
            or Device.isPocketBook and Device:isPocketBook() and "pocketbook" or "kobo"
        platform = require("modules/interface/bluetooth/adapters/" .. name)
    end
    return platform
end

local function cache_state(state)
    if state == nil then
        cached_state = nil
    else
        cached_state = state ~= 0
    end
    return cached_state
end

local function log_state(context)
    local state, source = backend().readState()
    cache_state(state)
    logger.info("state", context .. ":", state == nil and "unavailable" or tostring(state),
        "source=", source or "platform")
    return state
end

function M.getState(ui)
    return cache_state(backend().readState(ui))
end

function M.getCachedState()
    return cached_state
end

function M.isAvailable()
    local b = backend()
    return changing or (b.isAvailable ~= nil and b.isAvailable()) or M.getState() ~= nil
end

function M.isEnabled()
    if changing then return cached_state == true end
    return M.getState() == true
end

function M.isChanging()
    return changing
end

local function stop_watch()
    if watch then require("ui/uimanager"):unschedule(watch) end
    watch, looks = nil, 0
end

local function look_again(delay, callback)
    looks = looks - 1
    if looks <= 0 then return end
    watch = callback
    require("ui/uimanager"):scheduleIn(delay, callback)
end

-- The radio went off with Wi-Fi: it comes back on. Still on after a few looks: it stayed.
local function radio_after_wifi_off()
    watch = nil
    if changing then return end
    if M.getState() == false then
        logger.info("Wi-Fi off powered the radio off: turning it back on")
        return M.setEnabled(true)
    end
    look_again(1, radio_after_wifi_off)
end

-- The radio comes back some seconds after the wake: whatever read it meanwhile shows it again.
local function radio_after_wake()
    watch = nil
    if changing then return end
    if M.getState() ~= true then
        look_again(2, radio_after_wake)
        local b = backend()
        if not watch and b.onRadioMissing then b.onRadioMissing() end -- out of looks
        return
    end
    logger.info("radio back on after the wake")
    require("ui/uimanager"):broadcastEvent(require("ui/event"):new("BluetoothStateChanged"))
end

function M.setEnabled(enabled, complete)
    request_serial = request_serial + 1
    local request_id = request_serial
    logger.info("power request:", "request=", request_id, "requested=", tostring(enabled))
    local UIManager = require("ui/uimanager")
    local Event = require("ui/event")
    wifi_off_at = nil -- the latest request decides
    stop_watch()
    changing = true
    UIManager:broadcastEvent(Event:new("BluetoothStateChanged"))
    UIManager:forceRePaint()
    if not enabled then
        local switcher = package.loaded["modules/interface/bluetooth/switcher"]
        if switcher and switcher.cancelScan then switcher.cancelScan() end
    end
    local finished = false
    local function done(success, reason)
        if finished then return end
        finished = true
        logger.info("power request complete:", "request=", request_id,
            "success=", tostring(success), "reason=", reason or "none")
        if request_id == request_serial then
            changing = false
            if success then cached_state = enabled else cached_state = nil end
            UIManager:broadcastEvent(Event:new("BluetoothStateChanged"))
        end
        if complete then complete(success, reason) end
    end
    -- Polls readState until it matches; fallback fires on attempt 4, exhausted before failing.
    local function verify(delays, fallback, exhausted)
        local attempts = 0
        local check
        check = function()
            attempts = attempts + 1
            local raw_state, source = backend().readState()
            local state = cache_state(raw_state)
            logger.info("power confirmation:", "request=", request_id,
                "requested=", tostring(enabled), "observed=", tostring(state),
                "raw=", tostring(raw_state), "source=", source or "platform", "attempt=", attempts)
            if state == enabled then
                done(true)
            else
                if attempts == 4 and fallback then fallback() end
                local delay
                if delays then delay = delays[attempts]
                elseif attempts < 10 then delay = 0.5 end
                if delay then
                    UIManager:scheduleIn(delay, check)
                else
                    if exhausted then exhausted() end
                    done(false, "Could not confirm Bluetooth power state.")
                end
            end
        end
        check()
    end
    local accepted = backend().setPower(enabled, {
        id = request_id, done = done, verify = verify, logState = log_state,
    })
    if not accepted then done(false, "Could not change Bluetooth power.") end
    return accepted
end

function M.toggle(complete)
    local b = backend()
    -- Something else holds the radio, whatever state the stock stack reports: the backend says what,
    -- and offers the way out.
    if b.conflict and b.conflict() then
        b.resolveConflict()
        return false
    end
    local state = M.getState()
    if state == nil then
        logger.warn("toggle refused: power state unavailable")
        if complete then complete(false, "Bluetooth is unavailable.") end
        return false
    end
    return M.setEnabled(not state, complete)
end

local function restore()
    resume_on = false
    if backend().sleepOffDeferred and M.getState() == true then return end -- a short sleep: it never went off
    logger.info("restoring Bluetooth after sleep")
    M.setEnabled(true)
end

-- Kindle Wi-Fi off is airplane mode, and btfd powers the radio off with it.
function M.onNetworkDisconnecting()
    wifi_off_at = backend().wifiOffPowersOff and not changing and M.getState() and os.time() or nil
end

function M.onNetworkDisconnected()
    local since = wifi_off_at
    wifi_off_at = nil
    if not since or os.time() - since > WIFI_OFF_WINDOW then return end
    stop_watch()
    looks = 5 -- a direct switch-off reports back before the radio is down
    radio_after_wifi_off()
end

function M.onSuspend()
    require("ui/uimanager"):unschedule(restore)
    stop_watch()
    wifi_off_at = nil
    local b = backend()
    -- A sleep that came before the restore ran still owes it.
    resume_on = b.onSuspend ~= nil and b.onSuspend() == true or resume_on
    radio_at_sleep = b.radioReturnsOnWake == true and M.getState() == true
    request_serial = request_serial + 1
    changing = false
    cached_state = nil
end

-- The radio a sleep powered off comes back on, and reconnects its paired devices.
function M.onResume()
    local UIManager = require("ui/uimanager")
    if resume_on then UIManager:scheduleIn(RESTORE_DELAY, restore) end
    if radio_at_sleep then
        looks = 10 -- 2 s apart: 5.20 brings it back 12 s in while audiomgrd is stopped
        watch = radio_after_wake
        UIManager:scheduleIn(2, radio_after_wake)
    end
end

return M
