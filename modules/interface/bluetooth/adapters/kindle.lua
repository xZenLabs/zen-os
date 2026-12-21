-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

local Common = require("modules/interface/bluetooth/adapters/common")
local Hid = require("modules/interface/bluetooth/adapters/kindle_hid")
local UIManager = require("ui/uimanager")
local lfs = require("libs/libkoreader-lfs")
local _ = require("gettext")
local logger = require("common/core/zen_logger").new("bluetooth_kindle")

local M = {}
local SERVICE = "com.lab126.btfd"
local LEGACY_BTFD = lfs.attributes("/usr/lib/libacsbtfdlib.so", "mode") ~= nil -- before 5.19.5
local UNSUPPORTED = "Bluetooth device management is not supported by this Kindle firmware."
local next_scan_id = 0

local function with_handle(property, callback)
    local ok, lipc = pcall(require, "libopenlipclua")
    if not ok or type(lipc) ~= "table" or type(lipc.open_no_name) ~= "function" then
        logger.warn(property, "libopenlipclua unavailable:", ok and "open_no_name missing" or tostring(lipc))
        return nil, UNSUPPORTED
    end
    local opened, handle = pcall(lipc.open_no_name)
    if not opened or not handle then
        logger.warn(property, "LIPC handle unavailable:", tostring(handle))
        return nil, UNSUPPORTED
    end
    local success, result = pcall(callback, handle)
    pcall(handle.close, handle)
    if not success then
        logger.warn(property, "LIPC request failed:", tostring(result))
        return nil, UNSUPPORTED
    end
    return result
end

local function read_hash(property)
    return with_handle(property, function(handle)
        local input = handle:new_hasharray()
        local result
        local ok, values = pcall(function()
            result = handle:access_hash_property(SERVICE, property, input)
            return result and result:to_table()
        end)
        if result then pcall(result.destroy, result) end
        pcall(input.destroy, input)
        if not ok then error(values) end
        if values ~= nil and type(values) ~= "table" then error("non-table hash reply") end
        return values or {}
    end)
end

local function write_property(property, value, numeric)
    local result, err = with_handle(property, function(handle)
        local setter = numeric and handle.set_int_property or handle.set_string_property
        if type(setter) ~= "function" then error(UNSUPPORTED) end
        setter(handle, SERVICE, property, value)
        return true
    end)
    return result == true, err
end

-- state: read is_paired/is_connected; discoveries are a stale snapshot and must not set them.
local function normalize(raw, state)
    local address = raw.address or raw.Address or raw.addr or raw.mac or raw.MAC
        or raw.bdaddr or raw.BDAddr or raw.bd_address or raw.deviceAddress or raw.macAddress
    if not Common.validAddress(address) then return nil end
    address = address:upper()
    local name = raw.name or raw.Name or raw.bd_name or raw.deviceName or raw.friendlyName
    local item = {
        id = address, address = address,
        name = type(name) == "string" and name ~= "" and name or address,
        rssi = tonumber(raw.rssi or raw.RSSI), hid = raw.hid, le = raw.le,
    }
    if not state then return item end
    if raw.is_paired ~= nil then item.paired = raw.is_paired == 1 or raw.is_paired == true end
    if raw.is_connected ~= nil then item.connected = raw.is_connected == 1 or raw.is_connected == true end
    return item
end

local function log_reply_shape(property, list)
    local samples, count = {}, 0
    for key, value in pairs(list) do
        count = count + 1
        if #samples < 2 then
            local fields = {}
            if type(value) == "table" then
                for field, item in pairs(value) do
                    fields[#fields + 1] = (Common.validAddress(field) and "<address>" or tostring(field))
                        .. ":" .. type(item)
                end
                table.sort(fields)
            end
            samples[#samples + 1] = (Common.validAddress(key) and "<address>" or tostring(key))
                .. ":" .. type(value) .. "{" .. table.concat(fields, ",") .. "}"
        end
    end
    logger.warn(property, "reply shape:", "entries=", count, "array=", #list,
        "samples=", table.concat(samples, ";"))
end

function M.isSupported(Device)
    return Device.isKindle and Device:isKindle()
end

-- Kindle HID Passthrough stops the stock stack this adapter drives, on any Kindle.
M.conflict = Hid.passthroughInstalled
M.isAvailable = M.conflict -- btfd may be down with it: the Bluetooth entries stay, to reach the offer

-- Runs its uninstaller, then the restart that brings the stock stack back. failed: runs once
-- the failure notice is dismissed.
function M.removeConflict(failed)
    local InfoMessage = require("ui/widget/infomessage")
    local notice = InfoMessage:new{ text = _("Uninstalling…") }
    UIManager:show(notice)
    UIManager:tickAfterNext(function() -- the notice paints before the uninstaller blocks
        local ok = Hid.removePassthrough()
        UIManager:close(notice)
        if not ok then
            return UIManager:show(InfoMessage:new{
                text = _("Could not uninstall Kindle HID Passthrough. Remove it with its own installer, then restart the Kindle."),
                dismiss_callback = failed,
            })
        end
        UIManager:show(require("ui/widget/confirmbox"):new{
            text = _("Kindle HID Passthrough was uninstalled. After the restart, set up your Bluetooth devices in Zen Settings > General > Bluetooth."),
            dismissable = false,
            no_ok_button = true,
            cancel_text = _("Restart Kindle"),
            cancel_callback = Hid.reboot,
        })
    end)
end

-- Offers the removal where our own HID support can stand in for it; elsewhere it keeps Bluetooth.
-- proceed: runs on "Not now".
function M.resolveConflict(proceed)
    if not Hid.isSupported() then
        return UIManager:show(require("ui/widget/infomessage"):new{
            text = _("Kindle HID Passthrough handles Bluetooth on this Kindle while it is installed. Pair your devices and map their buttons in it."),
        })
    end
    UIManager:show(require("ui/widget/confirmbox"):new{
        text = _("Kindle HID Passthrough is installed and conflicts with Bluetooth in ZenOS. Uninstall it and restart the Kindle? Remotes and controllers will need pairing again."),
        ok_text = _("Uninstall and restart"),
        cancel_text = _("Not now"),
        ok_callback = function() M.removeConflict() end,
        cancel_callback = proceed,
    })
end

function M.logServiceState(context, handle)
    local function read(property)
        if type(handle.get_int_property) ~= "function" then return "unavailable" end
        local ok, value = pcall(handle.get_int_property, handle, SERVICE, property)
        return ok and tostring(value) or "error:" .. tostring(value)
    end
    logger.info("btfd", context,
        "BTstate=", read("BTstate"), "mode=", read("currentBTOperatingMode"),
        "btch_running=", read("isBtchRunning"),
        "btch_queued=", read("isBtchQueuedOrRunning"))
end

local function with_lipc(callback)
    local ok, lipc = pcall(require, "liblipclua")
    if not ok or not lipc then return nil end
    local handle = lipc.init("com.github.koreader.zenui.bluetooth")
    if not handle then return nil end
    local result = callback(handle)
    pcall(handle.close, handle)
    return result
end

local function log_service(context)
    with_lipc(function(handle) M.logServiceState(context, handle) end)
end

local function read_state_from_command()
    -- lint: allow shell-out fallback when the LIPC library gives no value
    local out = io.popen("lipc-get-prop -i " .. SERVICE .. " BTstate 2>/dev/null", "r")
    if not out then return nil end
    local value = out:read("*n")
    out:close()
    return value
end

-- Short cache: Controls rebuilds poll availability; power requests (facade changing) read live.
local cached_value, cached_source, cached_at
local function power_changing()
    local facade = package.loaded["modules/interface/bluetooth/bluetooth"]
    return type(facade) == "table" and facade.isChanging and facade.isChanging()
end

-- btfd powers the radio off for a suspend. 5.19.5+ brings it back some seconds after the wake;
-- the older one only restores its own modes, never our mode 6, so we ask for it back.
M.radioReturnsOnWake = not LEGACY_BTFD
M.sleepOffDeferred = true -- at powerd's readyToSuspend, not as the screensaver shows
function M.onSuspend()
    cached_at = nil
    return LEGACY_BTFD and (M.readState() or 0) ~= 0
end
-- The radio never came back after the wake: the radio chip it shares with Wi-Fi may be stuck.
function M.onRadioMissing() require("modules/system/kindle/radio_chip").checkStuck() end
-- Wi-Fi off writes cmd wirelessEnable 0, airplane mode, which can power the radio off too.
M.wifiOffPowersOff = true

function M.readState()
    local now = os.time()
    if cached_at and now - cached_at < 2 and not power_changing() then
        return cached_value, cached_source
    end
    local value = with_lipc(function(handle)
        local ok, state = pcall(handle.get_int_property, handle, SERVICE, "BTstate")
        return ok and state or nil
    end)
    local source = "LIPC"
    if type(value) ~= "number" then
        value = read_state_from_command()
        source = "command"
    end
    cached_value, cached_source, cached_at = type(value) == "number" and value or nil, source, now
    return cached_value, source
end

local function run(command)
    local ok, _r, code = os.execute(command) -- lint: allow shell-out Kindle services: start, stop and lipc-set-prop
    return ok == true or ok == 0 or code == 0, code
end

-- 5.19's audiomgrd takes any linked device for headphones and dies on one without A2DP. 5.19.5's
-- btfd switches the radio off whenever audiomgrd stops, and turns it on without it after a 10 s
-- wait. Older btfd (libacsbtfdlib) refuses to, and outlives the crash.
local AUDIO_STOPPED = "/tmp/zenos-audiomgrd-stopped" -- we stopped it; a reboot starts it again
local audio_kept -- the radio did not come on without it: no more tries this session
local hid_restart
local function holds_audio()
    return not audio_kept and Hid.audioDiesOnHid() and not LEGACY_BTFD
end

-- Leave audio ready for first pairing and for headphones that reconnect on their own.
local function hid_only()
    if not Hid.isSupported() then return false end
    local bonds = Hid.bonded()
    for _address, bond in pairs(bonds) do
        if not bond.hid then return false end
    end
    return next(bonds) ~= nil
end

local function audio_stopped() return lfs.attributes(AUDIO_STOPPED, "mode") ~= nil end

local function stop_audio()
    local ok = run("stop audiomgrd >/dev/null 2>&1 && touch " .. AUDIO_STOPPED)
    logger.info("audiomgrd stop:", tostring(ok))
    return ok
end

-- Only the one we stopped. Also on a real exit, so the Kindle's own audio works again.
---@return boolean
function M.restoreAudio()
    if not audio_stopped() then return true end
    local ok = run("(start audiomgrd >/dev/null 2>&1 || status audiomgrd | grep -q 'start/running') && rm " .. AUDIO_STOPPED)
    logger.info("audiomgrd start:", tostring(ok))
    return ok
end
-- A KOReader restart can inherit a stop from an older ZenOS.
if audio_stopped() and not (holds_audio() and hid_only()) then M.restoreAudio() end

-- A HID device linked while audiomgrd runs, as after a restart with the radio on: it would die
-- some 15 s in and take the radio with it. Off and on again stops it once, on our terms.
function M.onHidLinked()
    if power_changing() or audio_stopped() or not holds_audio() then return end
    for _i, device in ipairs(M.new().getDeviceList(true) or {}) do
        if device.connected and not device.hid then return end -- leave a live audio link alone
    end
    logger.info("HID link with audiomgrd running: restarting Bluetooth without it")
    local Bluetooth = require("modules/interface/bluetooth/bluetooth")
    Bluetooth.setEnabled(false, function(ok)
        if not ok then return end
        hid_restart = true
        Bluetooth.setEnabled(true)
        hid_restart = nil
    end)
end

-- A HID link ended. If the radio went off with it unasked, log why: what btfd did, whether
-- audiomgrd died on it, its last lines, and the daemons' crash output.
local DROPOUT = [[
grep btfd-acsv2 /var/log/messages | grep -v ipc_server_handler | tail -n 30
grep -E 'audiomgrd.*(VBNM|[Ff]eed|Disconnected|Change output)|dump-stack|init: audiomgrd' /var/log/messages | tail -n 20
grep 'audiomgrd\[' /var/log/messages | tail -n 40
for f in /tmp/btmanagerd.err /tmp/btfd-acs.err /tmp/audiomgrd.err; do ls -l $f; tail -n 10 $f; done]]
-- What a script finds in the system logs, addresses removed.
local function system_log(script)
    local out = io.popen("{ " .. script .. "\n} 2>&1", "r") -- lint: allow shell-out diagnostics: greps the system logs
    if not out then return nil end
    local text = out:read("*a"):gsub("%x%x:%x%x:%x%x:%x%x:%x%x:%x%x", "<address>")
    out:close()
    return text
end

local dropout_looks
local function log_dropout()
    if power_changing() then return end
    dropout_looks = dropout_looks + 1
    if M.readState() ~= 0 then -- the radio can outlive the link by some seconds
        if dropout_looks < 2 then UIManager:scheduleIn(10, log_dropout) end
        return
    end
    local text = system_log(DROPOUT)
    if text then logger.warn("Bluetooth went off during a HID link:\n" .. text) end
end

function M.onHidRemoved()
    -- btfd powers the radio off for every suspend: nothing to explain behind the sleep screen.
    if power_changing() or not Hid.radioNeedsAudio() or require("device").screen_saver_mode then return end
    dropout_looks = 0
    UIManager:unschedule(log_dropout)
    UIManager:scheduleIn(3, log_dropout)
end

-- A mapping waited for a button and none came, with no remote's input node open. Log what the stack
-- made of its remotes: their bonds, the HID devices the kernel has, its HID host's last lines.
local SILENT = [[
ls -l /dev/uhid /sys/bus/hid/devices
grep -iE 'uhid|hogp|_hh_|hidh|hid[-_ ]' /var/log/messages | tail -n 30]]
function M.onNoPress()
    local hid, le = 0, 0
    for _address, bond in pairs(Hid.bonded()) do
        hid, le = hid + (bond.hid and 1 or 0), le + (bond.le and 1 or 0)
    end
    logger.warn("no button press and no remote's input node:", "BTstate=", tostring(M.readState()),
        "bonds hid=", hid, "le=", le, "\n" .. (system_log(SILENT) or ""))
end

-- request: { id, done, verify, logState } from bluetooth.setEnabled.
function M.setPower(enabled, request)
    local request_id, done = request.id, request.done
    local function log_state(context)
        local state = request.logState(context)
        log_service(context)
        return state
    end
    if log_state("before request") == nil then
        logger.warn("toggle unavailable: could not read BTstate")
        done(false, "Bluetooth is unavailable.")
        return false
    end

    logger.info("toggle requested:", enabled and "on" or "off", "request=", request_id)
    local function set_property(property, value, numeric)
        local accepted = with_lipc(function(handle)
            local setter = numeric and handle.set_int_property or handle.set_string_property
            local ok, result = pcall(setter, handle, SERVICE, property, value)
            logger.info(property .. " LIPC:", "request=", request_id, tostring(ok), "result=",
                type(result) == "number" and tostring(result) or type(result))
            return ok
        end)
        if not accepted then
            local code
            accepted, code = run("lipc-set-prop " .. (numeric and "-i " or "-s ") .. SERVICE
                .. " " .. property .. " " .. value .. " >/dev/null 2>&1")
            logger.info(property .. " command fallback:", "request=", request_id,
                tostring(accepted), "exit=", tostring(code))
        end
        logger.info(property .. " request:", "request=", request_id,
            tostring(value), tostring(accepted))
        return accepted
    end

    -- Mode 6 is the Settings switch. Mode 1 is VoiceView's: on 5.19 it starts a wizard that holds
    -- discovery for minutes and pairs with whatever is in range. held: audiomgrd is stopped, so
    -- btfd waits 10 s for it first.
    local function request_power(held)
        local btenable = set_property("BTenable", enabled and "1:6" or "0:6")
        -- 5.17 tracks each mode apart: a radio an older ZenOS switched on only goes off in mode 1.
        if btenable and not enabled then set_property("BTenable", "0:1") end
        local accepted = btenable or set_property("BTflightMode", enabled and 0 or 1, true)
        log_state("immediately after power request")
        if accepted then
            if not enabled then M.restoreAudio() end
            request.verify(held and { 1, 1, 13, 2, 4, 8, 8 } or { 0.5, 0.5, 1, 2, 4, 8, 8 }, held and function()
                logger.info("BTenable state unchanged without audiomgrd; starting it")
                audio_kept = true
                M.restoreAudio()
                return set_property("BTenable", "1:6")
            -- 5.19.5+ btfd always has mode 6, and airplane mode there is cmd's to end.
            end or btenable and not (enabled and Hid.radioNeedsAudio() and not LEGACY_BTFD) and function()
                logger.info("BTenable state unchanged; trying mode 1 and BTflightMode")
                if enabled then set_property("BTenable", "1:1") end -- firmware without mode 6
                return set_property("BTflightMode", enabled and 0 or 1, true)
            end, function()
                logger.warn("power confirmation exhausted:", "request=", request_id,
                    "command BTstate=", tostring(read_state_from_command()))
                log_service("power confirmation exhausted")
            end)
        else
            done(false, "Could not change Bluetooth power.")
        end
        return accepted
    end
    if enabled then
        if not holds_audio() or not (hid_restart or hid_only()) then
            M.restoreAudio()
            return request_power()
        end
        if audio_stopped() then return request_power(true) end
        if not stop_audio() then return request_power() end
        -- btfd answers the stop by clearing every intent: it must come before ours.
        UIManager:scheduleIn(1, function() request_power(true) end)
        return true
    end

    local adapter = M.new()
    local devices, err = adapter.getDeviceList()
    if not devices then logger.warn("could not inspect devices before power-off:", err) end
    local connected = {}
    for _i, device in ipairs(devices or {}) do
        if device.connected then connected[#connected + 1] = device end
    end
    logger.info("power-off connections:", "request=", request_id, "connected=", #connected)
    if #connected == 0 then
        adapter.close()
        return request_power()
    end
    local index, accepted = 0, true
    local function disconnect_next()
        index = index + 1
        if index > #connected then
            adapter.close()
            accepted = request_power()
            return
        end
        adapter.disconnect(connected[index], function(ok, reason)
            if not ok then logger.warn("disconnect before power-off failed:", reason) end
            disconnect_next()
        end)
    end
    disconnect_next()
    return accepted
end

function M.new()
    local adapter = { id = "kindle" }
    local function finish_capture(keep)
        if not adapter.capturing then return end
        adapter.capturing = nil
        local found = Hid.finishCapture()
        if keep then adapter.hid_found = found end
        logger.info("scan", tostring(adapter.scan_id), "HID capture:", #found)
    end
    local function finish_scan(reason)
        finish_capture()
        local handle = adapter.scan_handle
        if not handle then return end
        adapter.scan_handle = nil
        logger.info("scan", adapter.scan_id, "finishing:", reason)
        M.logServiceState("scan " .. adapter.scan_id .. " before DiscoverA2DP cancel", handle)
        local cancelled, cancel_result = pcall(handle.set_int_property, handle, SERVICE, "DiscoverA2DP", 0)
        logger.info("DiscoverA2DP cancel LIPC:", tostring(cancelled), "result=", tostring(cancel_result))
        M.logServiceState("scan " .. adapter.scan_id .. " after DiscoverA2DP cancel", handle)
        local closed, close_result = pcall(handle.close, handle)
        logger.info("scan", adapter.scan_id, "handle close:", tostring(closed), tostring(close_result))
    end

    -- known_only: paired and connected devices, without the last scan's discoveries.
    function adapter.getDeviceList(known_only)
        local discovered, err = {}, nil
        if not known_only then discovered, err = read_hash("ListDiscovered") end
        if not discovered then return nil, err end
        local paired, pair_error = read_hash("ListPaired")
        if not paired then return nil, pair_error end
        local connected, connection_error = read_hash("ListConnected")
        if not connected then return nil, connection_error end
        logger.info("device list counts:", "scan=", tostring(adapter.scan_id),
            "discovered=", #discovered, "paired=", #paired, "connected=", #connected)
        local devices, by_address, invalid = {}, {}, false
        local function merge(list, field, property)
            local malformed = next(list) and #list == 0 or false
            for _i, raw in ipairs(list) do
                if type(raw) == "table" then
                    local item = normalize(raw, field ~= nil)
                    if item then
                        local key = item.address:upper()
                        local existing = by_address[key]
                        if not existing then
                            existing = item
                            by_address[key] = item
                            devices[#devices + 1] = item
                        elseif existing.name == existing.address and item.name ~= item.address then
                            existing.name = item.name
                        end
                        if item.rssi then existing.rssi = item.rssi end
                        if item.paired ~= nil then existing.paired = item.paired end
                        if item.connected ~= nil then existing.connected = item.connected end
                        if existing.hid == nil then existing.hid = item.hid end
                        if existing.le == nil then existing.le = item.le end
                        if field and item[field] == nil then existing[field] = true end
                    else
                        malformed = true
                    end
                else
                    malformed = true
                end
            end
            if malformed then
                invalid = true
                log_reply_shape(property, list)
            end
        end
        merge(discovered, nil, "ListDiscovered")
        merge(not known_only and adapter.hid_found or {}, nil, "HID capture")
        merge(paired, "paired", "ListPaired")
        merge(connected, "connected", "ListConnected")
        if invalid then
            logger.warn("unsupported ListDiscovered/ListPaired/ListConnected reply shape")
            return nil, UNSUPPORTED
        end
        -- Transport and HID come from the bond store; btfd's lists don't say.
        local bonded = Hid.isSupported() and Hid.bonded() or {}
        for _i, device in ipairs(devices) do
            local info = bonded[device.address:upper()]
            if info then
                device.hid = device.hid or info.hid or nil
                device.le = info.le
            end
        end
        return devices
    end

    local function discover(done)
        next_scan_id = next_scan_id + 1
        adapter.scan_id = next_scan_id
        logger.info("scan", adapter.scan_id, "starting")
        local available, lipc = pcall(require, "liblipclua")
        if not available or type(lipc) ~= "table" or type(lipc.init) ~= "function" then
            done(false, UNSUPPORTED)
            return
        end
        local opened, handle = pcall(lipc.init, "com.github.koreader.zenui.bluetooth.scan")
        if not opened or not handle then done(false, UNSUPPORTED); return end
        M.logServiceState("scan " .. adapter.scan_id .. " before DiscoverA2DP", handle)
        local ok, result = pcall(handle.set_int_property, handle, SERVICE, "DiscoverA2DP", 1)
        logger.info("scan", adapter.scan_id, "DiscoverA2DP LIPC:", tostring(ok),
            "result=", tostring(result))
        if not ok then
            pcall(handle.close, handle)
            done(false, UNSUPPORTED)
            return
        end
        M.logServiceState("scan " .. adapter.scan_id .. " after DiscoverA2DP", handle)
        adapter.scan_handle = handle
        adapter.scan_done = done
        local timer
        timer = function()
            if adapter.closed or adapter.scan_timer ~= timer then return end
            adapter.scan_timer = nil
            adapter.scan_done = nil
            logger.info("scan", adapter.scan_id, "timer elapsed; reading results")
            finish_capture(true)
            local completed, callback_error = pcall(done, true)
            finish_scan("timer")
            if not completed then error(callback_error) end
        end
        adapter.scan_timer = timer
        UIManager:scheduleIn(10, timer)
    end

    -- btfd's own scan only lists audio devices: where supported, a HID capture runs with it.
    function adapter.scan(done)
        if not Hid.isSupported() then return discover(done) end
        UIManager:forceRePaint() -- known devices show before the capture start blocks
        Hid.startCapture()
        adapter.capturing = true
        adapter.hid_found = nil -- finds end with the scan that made them
        adapter.scan_done = done
        local timer
        timer = function()
            if adapter.closed or adapter.scan_timer ~= timer then return end
            adapter.scan_timer = nil
            adapter.scan_done = nil
            discover(done)
            if not adapter.scan_handle then finish_capture() end
        end
        adapter.scan_timer = timer
        UIManager:scheduleIn(2, timer) -- capture must be live before the inquiry starts
    end

    local function action(property, device, field, expected, done)
        if not Common.validAddress(device.address) then
            done(false, "Invalid Bluetooth address.")
            return
        end
        if expected and not device.hid and not M.restoreAudio() then
            done(false, _("Could not start Bluetooth audio."))
            return
        end
        local ok, err = write_property(property, device.address, false)
        if not ok then done(false, err); return end
        Common.verify(adapter, device.address, field, expected, done)
    end
    function adapter.pair(device, done) action("Bond", device, "paired", true, done) end
    -- HID devices need one-time system changes; the switcher asks before setupHid.
    function adapter.hidSetupNeeded() return Hid.isSupported() and not Hid.isSetUp() end
    adapter.setupHid = Hid.setup
    adapter.hidRebootNeeded = Hid.rebootNeeded
    adapter.reboot = Hid.reboot
    function adapter.connect(device, done)
        -- btfd Connect is A2DP-only; HID devices connect themselves once bonded and awake.
        if device.hid then
            -- btfd only tracks audio links for sure: an open input node also proves a HID one.
            local Keys = require("common/device/hid_keys")
            Common.verify(adapter, device.address, "connected", true, done, function()
                Keys.rescan() -- a remote that just linked may not be open yet
                return Keys.connected(device.address)
            end)
        else
            action("Connect", device, "connected", true, done)
        end
    end
    function adapter.disconnect(device, done) action("Disconnect", device, "connected", false, done) end
    function adapter.forget(device, done) action("Unbond", device, "paired", false, done) end
    function adapter.cancelScan()
        if adapter.scan_timer then
            logger.info("scan", adapter.scan_id, "cancel requested")
            UIManager:unschedule(adapter.scan_timer)
            finish_scan("cancel")
        end
        adapter.scan_timer = nil
        local done = adapter.scan_done
        adapter.scan_done = nil
        if done then done(false, "Cancelled.") end
    end
    function adapter.close()
        Common.close(adapter)
        adapter.cancelScan()
    end
    return adapter
end

return M
