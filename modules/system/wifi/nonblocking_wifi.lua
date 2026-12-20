-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

local function apply_nonblocking_wifi()
    local Device = require("device")
    local pocketbook = Device.isPocketBook and Device:isPocketBook()
    if not (pocketbook or (Device.isKobo and Device:isKobo()) or (Device.isKindle and Device:isKindle())) then return end
    local NetworkMgr = require("ui/network/manager")
    if NetworkMgr._zen_nonblocking_wifi then return end

    local UIManager = require("ui/uimanager")
    local Event = require("ui/event")
    local ffi = require("ffi")
    local ffiutil = require("ffi/util")
    local buffer = require("string.buffer")
    local time = require("ui/time")
    local _ = require("gettext")
    local logger = require("common/core/zen_logger").new("nonblocking_wifi")
    local Alerts = require("modules/system/wifi/connection_alerts")
    local active
    local connection_failure
    local wifi_notice
    local connection_notice
    local connection_check
    local queued = {}
    local start_next
    -- Poll fast while most jobs finish, then back off to spare CPU wakeups.
    local function poll_delay(waited)
        return waited < 2 and 0.25 or waited < 4 and 0.5 or 1
    end
    local reported_changing = false
    local pocketbook_keepalive
    local pocketbook_turn_on
    if pocketbook then
        local inkview = require("ffi/inkview")
        ffi.cdef[[int NetConnectSilent(const char *name);]]
        pocketbook_turn_on = function(_self, callback)
            inkview.WiFiPower(1)
            -- NetConnect() can wait for firmware UI inside a forked worker.
            local status = tonumber(inkview.NetConnectSilent(nil))
            logger.dbg("PocketBook silent reconnect result", "status=", status)
            if status ~= ffi.C.NET_OK then return false end
            if callback then callback() end
            return true
        end
        local index = 1
        while true do
            local name, value = debug.getupvalue(NetworkMgr.turnOnWifi, index)
            if not name then break end
            if name == "keepWifiAlive" then pocketbook_keepalive = value; break end
            index = index + 1
        end
    end

    local function address_error(self)
        -- Firmware-managed Wi-Fi may not expose an interface name.
        if self.interface and not self:ifHasAnAddress() then
            return _("Wi-Fi connected, but no IP address was assigned. Try reconnecting.")
        end
        if not self:hasDefaultRoute() then
            return _("Wi-Fi connected, but no default route is available. Check your router or try reconnecting.")
        end
    end

    NetworkMgr.isWifiChanging = function(self)
        if self.pending_connection or self.pending_connectivity_check then return true end
        if active and not active.cancelled and not active.queued_only then return true end
        for _i, job in ipairs(queued) do
            if not job.queued_only then return true end
        end
        return false
    end

    local function notify_state()
        local changing = NetworkMgr:isWifiChanging()
        if changing == reported_changing then return end
        reported_changing = changing
        UIManager:broadcastEvent(Event:new("NetworkStateChanged"))
    end

    local function cancel()
        if connection_notice then UIManager:unschedule(connection_notice) end
        connection_notice = nil
        connection_check = nil
        queued = {}
        connection_failure = nil
        if active and not active.cancelled then
            active.cancelled = true
            if not ffiutil.isSubProcessDone(active.pid) then
                ffi.C.kill(-active.pid, 9)
                ffi.C.kill(active.pid, 9) -- Also cover cancellation before the process group exists.
            end
        end
    end

    start_next = function()
        if active or #queued == 0 then return end
        local job = table.remove(queued, 1)
        local pid, read_fd = ffiutil.runInSubProcess(function(worker_pid, write_fd)
            ffi.C.fcntl(write_fd, 2, ffi.cast("int", 1)) -- FD_CLOEXEC: keep Wi-Fi daemons out of the pipe.
            NetworkMgr._zen_wifi_worker = true
            NetworkMgr._zen_wifi_startup_error = nil
            if job.method_name then NetworkMgr[job.method_name] = job.method end
            NetworkMgr.wifi_toggle_long_press = job.long_press
            local completed, show_menu = false, false
            local no_known_networks
            UIManager.show = function(_self, widget)
                if widget.network_list then
                    show_menu = true
                    if Device.isKobo and Device:isKobo() then
                        local profiles = NetworkMgr:getConfiguredNetworks()
                        no_known_networks = profiles and #profiles == 0
                            and next(NetworkMgr:getAllSavedNetworks().data) == nil
                    end
                end
            end
            UIManager.close = function() end
            UIManager.forceRePaint = function() end
            UIManager.scheduleIn = function(_self, delay, callback, ...)
                if callback == pocketbook_keepalive then return end
                ffiutil.usleep(delay * 1000000)
                callback(...)
            end
            package.loaded["ui/widget/networksetting"] = { new = function(_self, options) return options end }
            local started = time.now()
            logger.dbg("Wi-Fi worker action started", "pid=", worker_pid, "method=", job.method_name or "task")
            local ok, status = pcall(function()
                if job.action then return job.action() end
                return job.method(NetworkMgr, function() completed = true end, job.interactive)
            end)
            logger.dbg("Wi-Fi worker action finished", "pid=", worker_pid, "ok=", ok,
                "failed=", not ok or status == false, "elapsed_ms=", time.to_ms(time.now() - started))
            if not ok then logger.warn("Wi-Fi worker failed", "error_type=", type(status)) end
            ffiutil.writeToFD(write_fd, buffer.encode({
                completed = completed,
                failed = not ok or status == false,
                show_menu = show_menu,
                no_known_networks = no_known_networks,
                lease_ssid = NetworkMgr.lease_ssid,
                value = job.action and ok and status or nil,
                error = not ok and tostring(status) or nil,
                startup_error = NetworkMgr._zen_wifi_startup_error,
            }), true)
        end, true)
        if not pid then
            logger.warn("Could not start Wi-Fi worker", "error_type=", type(read_fd))
            if job.action then
                job.complete_callback(nil, tostring(read_fd))
            elseif job.enabling then
                NetworkMgr:_abortWifiConnection(job.on_failure)
            elseif job.on_failure then
                job.on_failure()
            end
            start_next()
            notify_state()
            return
        end
        job.pid = pid
        job.started = time.now()
        active = job
        logger.dbg("Wi-Fi worker spawned", "pid=", pid, "method=", job.method_name or "task",
            "timeout_s=", job.timeout or 120)
        UIManager:preventStandby()
        notify_state()
        local polls = 0
        job.waited = 0
        local last_poll = job.started
        local function poll()
            polls = polls + 1
            local now = time.now()
            local gap_ms = time.to_ms(now - last_poll)
            last_poll = now
            if gap_ms > 1000 then logger.dbg("Wi-Fi worker poll delayed", "pid=", pid, "gap_ms=", gap_ms) end
            if not ffiutil.isSubProcessDone(pid) then
                -- ponytail: connection work caps at 120 s; split deadlines if many saved networks exceed it.
                if not job.timed_out and job.waited >= (job.timeout or 120) then
                    job.timed_out = true
                    ffi.C.kill(-pid, 9)
                    ffi.C.kill(pid, 9)
                end
                local delay = poll_delay(job.waited)
                job.waited = job.waited + delay
                UIManager:scheduleIn(delay, poll)
                return
            end
            local result
            local size = ffiutil.getNonBlockingReadSize(read_fd)
            if size and size > 0 then
                local data = ffi.new("char[?]", size)
                local count = tonumber(ffi.C.read(read_fd, data, size))
                if count and count > 0 then
                    local ok, decoded = pcall(buffer.decode, ffi.string(data, count))
                    if ok then result = decoded end
                end
            end
            ffi.C.close(read_fd)
            logger.dbg("Wi-Fi worker collected", "pid=", pid, "polls=", polls,
                "elapsed_ms=", time.to_ms(now - job.started), "result_received=", result ~= nil,
                "cancelled=", job.cancelled == true, "timed_out=", job.timed_out == true)
            active = nil
            UIManager:allowStandby()
            if not job.cancelled then
                NetworkMgr.wifi_toggle_long_press = nil
                NetworkMgr.nw_settings = nil -- Reload credentials saved by the worker.
                if result and result.startup_error then
                    NetworkMgr:unscheduleConnectivityCheck()
                    NetworkMgr.pending_connection = false
                    NetworkMgr.wifi_was_on = false
                    NetworkMgr.lease_ssid = nil
                    G_reader_settings:makeFalse("wifi_was_on")
                    if job.action then job.complete_callback(nil, result.startup_error) end
                    NetworkMgr:showWifiNotice(result.startup_error, 8)
                elseif job.action then
                    local value, err
                    if result and not job.timed_out then value, err = result.value, result.error end
                    if job.timed_out then err = "timeout" end
                    job.complete_callback(value, err)
                elseif result and not result.failed and not job.timed_out
                        and (not job.enabling or result.completed or result.show_menu) then
                    if job.enabling then NetworkMgr.lease_ssid = result.lease_ssid end
                    if job.enabling and result.completed and pocketbook_keepalive then pocketbook_keepalive() end
                    if result.completed and job.complete_callback then
                        if job.enabling and not result.show_menu then connection_failure = job.on_failure end
                        job.complete_callback()
                    end
                    if result.show_menu and job.on_failure then
                        if not result.completed then NetworkMgr:unscheduleConnectivityCheck() end
                        NetworkMgr.pending_connection = false
                        job.on_failure(result.no_known_networks)
                    end
                elseif job.enabling then
                    logger.warn("Background Wi-Fi connection failed")
                    NetworkMgr:_abortWifiConnection(job.on_failure)
                else
                    logger.warn("Background Wi-Fi shutdown failed")
                    if job.on_failure then job.on_failure() end
                end
            end
            start_next()
            notify_state()
        end
        job.waited = 0.25
        UIManager:scheduleIn(0.25, poll)
    end

    local function background(self, method_name, action, interactive, on_failure, after)
        local method = self[method_name]
        self[method_name] = function(_self, complete_callback)
            queued[#queued + 1] = {
                method = pocketbook and method_name == "turnOnWifi" and pocketbook_turn_on or method,
                method_name = method_name,
                enabling = method_name == "turnOnWifi",
                complete_callback = complete_callback or after,
                interactive = interactive,
                long_press = self.wifi_toggle_long_press,
                on_failure = on_failure,
            }
            start_next()
        end
        local ok, result = pcall(action)
        self[method_name] = method
        if not ok then error(result) end
        return result
    end

    NetworkMgr._zen_nonblocking_wifi = true
    -- routine: a state change, not a problem; "Hide connection alerts" drops it.
    NetworkMgr.showWifiNotice = function(_self, text, timeout, routine)
        if connection_notice then UIManager:unschedule(connection_notice) end
        connection_notice = nil
        connection_check = nil
        if wifi_notice then UIManager:close(wifi_notice) end
        if routine and Alerts.hidden() then wifi_notice = nil; return end
        wifi_notice = require("ui/widget/infomessage"):new{
            text = text,
            toast = true,
            timeout = timeout or 2,
            dismissable = true,
            dismiss_callback = function() wifi_notice = nil end,
        }
        UIManager:show(wifi_notice)
    end
    NetworkMgr.showWifiStarting = function(self)
        self:showWifiNotice(_("Turning on Wi-Fi…"), nil, true)
    end
    NetworkMgr.cancelWifiOperations = function(self)
        cancel()
        self:unscheduleConnectivityCheck()
        self.pending_connection = false
        self.wifi_toggle_long_press = nil
        self.nw_settings = nil
        if wifi_notice then UIManager:close(wifi_notice) end
        wifi_notice = nil
        notify_state()
    end
    NetworkMgr.runWifiAsync = function(self, action, complete_callback, queued_only, timeout)
        if not queued_only then
            cancel()
            self:unscheduleConnectivityCheck()
            self.pending_connection = true
        end
        queued[#queued + 1] = {
            action = action,
            queued_only = queued_only,
            timeout = timeout,
            complete_callback = function(...)
                if not queued_only then self.pending_connection = false end
                complete_callback(...)
            end,
        }
        start_next()
    end
    NetworkMgr.showWifiConnected = function(self, ssid)
        local check = {}
        connection_check = check
        self:runWifiAsync(function()
            local problem = address_error(self)
            if problem then return problem end
            if not self:canResolveHostnames() then
                return _("Wi-Fi connected, but DNS lookup failed. Internet access may be unavailable. Try reconnecting.")
            end
            return ""
        end, function(problem, err)
            if connection_check ~= check or not self:isWifiOn() then return end
            local current = self:getCurrentNetwork()
            if ssid and ssid ~= "" and current and current.ssid and current.ssid ~= ""
                    and current.ssid ~= ssid then return end
            if problem == nil then
                problem = err == "timeout"
                    and _("Wi-Fi connected, but the connection check timed out. Internet access may be unavailable.")
                    or _("Wi-Fi connected, but the connection check failed. Try reconnecting.")
            end
            if problem ~= "" then
                logger.warn("Wi-Fi connection check failed", problem)
                self:showWifiNotice(problem, 8)
                return
            end
            if not self:isConnected() then return end
            logger.dbg("Wi-Fi connection checks passed")
            self:showWifiNotice(ssid and ssid ~= ""
                and ffiutil.template(_("Connected to %1."):gsub("%.$", ""):gsub("。$", ""), ssid)
                or _("Connected."):gsub("%.$", ""):gsub("。$", ""), nil, true)
        end, true, 15)
    end
    if Device.isKobo and Device:isKobo() and Device.model == "Kobo_spaBW" then
        local function driver_ready()
            return require("util").pathExists("/proc/driver/wmt_dbg")
        end
        local turnOnWifi, turnOffWifi = NetworkMgr.turnOnWifi, NetworkMgr.turnOffWifi
        NetworkMgr.turnOnWifi = function(self, ...)
            self._zen_wifi_startup_error = nil
            -- Cold driver bring-up can reboot Clara BW before Nickel initializes Wi-Fi (#13197).
            if not driver_ready() then
                local problem = _("Wi-Fi is not initialized. Enable Wi-Fi once in Kobo's native interface, then reopen KOReader. Repeat after each device reboot.")
                self._zen_wifi_startup_error = problem
                self:unscheduleConnectivityCheck()
                self.pending_connection = false
                logger.warn("Blocked cold Clara BW Wi-Fi startup: /proc/driver/wmt_dbg is missing")
                if not self._zen_wifi_worker then self:showWifiNotice(problem, 8) end
                return false, problem
            end
            return turnOnWifi(self, ...)
        end
        NetworkMgr.turnOffWifi = function(self, callback, ...)
            if not driver_ready() then
                if callback then callback() end
                return
            end
            return turnOffWifi(self, callback, ...)
        end
    end
    local disableWifi = NetworkMgr.disableWifi
    NetworkMgr.disableWifi = function(self, callback, interactive)
        -- Startup can inherit a working Kobo connection without setting wifi_was_on.
        if Device.isKobo and Device:isKobo() and not interactive and self:isWifiOn() and self:isConnected() then
            self.wifi_was_on = true
            G_reader_settings:makeTrue("wifi_was_on")
        end
        cancel()
        if pocketbook_keepalive then UIManager:unschedule(pocketbook_keepalive) end
        return disableWifi(self, callback, interactive)
    end
    local abortWifiConnection = NetworkMgr._abortWifiConnection
    NetworkMgr._abortWifiConnection = function(self, after)
        after = after or connection_failure
        cancel()
        -- No disconnect events here, yet Kindle Wi-Fi off still takes Bluetooth down.
        local Bluetooth = require("modules/interface/bluetooth/bluetooth")
        Bluetooth.onNetworkDisconnecting()
        local function done(...)
            Bluetooth.onNetworkDisconnected()
            if after then return after(...) end
        end
        return background(self, "turnOffWifi", function()
            return abortWifiConnection(self)
        end, false, done, done)
    end
    local connectivityCheck = NetworkMgr.connectivityCheck
    NetworkMgr.connectivityCheck = function(self, iter, ...)
        -- Resume starts this timer while the worker is still authenticating.
        if active and active.enabling and not active.cancelled then
            UIManager:scheduleIn(poll_delay(active.waited or 0), self.connectivityCheck, self, iter, ...)
            return
        end
        if iter >= 180 and connection_failure and self:isWifiOn() then
            local current = self:getCurrentNetwork()
            local problem = current and current.ssid and current.ssid ~= "" and address_error(self)
            if problem then
                local after_failed = connection_failure
                connection_failure = function() after_failed(false, problem) end
            end
        end
        local result = connectivityCheck(self, iter, ...)
        if not self.pending_connection then connection_failure = nil end
        if not self.pending_connection then notify_state() end
        return result
    end
    NetworkMgr.toggleWifiOn = function(self, complete_callback, long_press, interactive, on_failure)
        if not self.pending_connection and interactive ~= false then self:showWifiStarting() end
        self.wifi_toggle_long_press = long_press
        local chooser_callback = complete_callback
        on_failure = interactive and (on_failure or function()
            if pocketbook then return chooser_callback and chooser_callback() end
            require("modules/interface/network/switcher").open(chooser_callback)
        end) or nil
        if interactive ~= false then
            local after_connected, after_failed = complete_callback, on_failure
            complete_callback = function()
                if after_connected then after_connected() end
                local attempts = 0
                local function show_connected()
                    if connection_notice ~= show_connected then return end
                    if not self:isWifiOn() or not self:isConnected() then
                        connection_notice = nil
                        return
                    end
                    local ssid = self.lease_ssid
                    if not ssid or ssid == "" then ssid = (self:getCurrentNetwork() or {}).ssid end
                    local has_ssid = type(ssid) == "string" and ssid ~= ""
                    -- Kindle can report an address before wifid publishes the SSID.
                    if not has_ssid and Device.isKindle and Device:isKindle() and attempts < 8 then
                        attempts = attempts + 1
                        UIManager:scheduleIn(5 / 8, show_connected)
                        return
                    end
                    self:showWifiConnected(ssid)
                end
                connection_notice = show_connected
                show_connected()
            end
            on_failure = function(no_known_networks, problem)
                if after_failed then after_failed() end
                if not no_known_networks then
                    self:showWifiNotice(problem or _("Error connecting to the network"), problem and 8 or 2)
                end
            end
        end
        return background(self, "turnOnWifi", function()
            return self:enableWifi(complete_callback, false)
        end, interactive, on_failure)
    end
    NetworkMgr.toggleWifiOff = function(self, complete_callback, interactive)
        return background(self, "turnOffWifi", function()
            return self:disableWifi(complete_callback, interactive)
        end)
    end
    if Device.isKobo and Device:isKobo() then
        -- The shell restore ignores networks saved only in KOReader.
        NetworkMgr.restoreWifiAsync = function(self)
            local was_on = self.wifi_was_on
            return background(self, "turnOnWifi", function()
                return self:requestToTurnOnWifi(nil, false)
            end, false, function()
                if not was_on then return end
                self.wifi_was_on = true
                G_reader_settings:makeTrue("wifi_was_on")
            end)
        end
    end
    local broadcastEvent = UIManager.broadcastEvent
    UIManager.broadcastEvent = function(self, event, ...)
        if event and event.handler == "onSuspend" and active then
            NetworkMgr:disableWifi(nil, false)
        end
        return broadcastEvent(self, event, ...)
    end
end

return { apply = apply_nonblocking_wifi }
