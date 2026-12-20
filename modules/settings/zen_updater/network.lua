-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Updater part: HTTPS requests with retries, and the release check run in a subprocess.
---@param ctx table
return function(ctx)
    local _ = require("gettext")
    local ffiutil = require("ffi/util")
    local WifiWait = require("common/device/wifi_wait")
    local T = ffiutil.template
    local M, Install = ctx.M, ctx.Install
    ---@type ZenLogger
    local logger = ctx.logger
    local GITHUB_RELEASES_URL, parse_release_api_url = ctx.GITHUB_RELEASES_URL, ctx.parse_release_api_url
    local get_channel, get_current_version = ctx.get_channel, ctx.get_current_version
    local clear_release_details, reset_release_state = ctx.clear_release_details, ctx.reset_release_state
    local parse_release_entries, filter_entries_for_channel = ctx.parse_release_entries, ctx.filter_entries_for_channel
    local entries_between, semver_gt = ctx.entries_between, ctx.semver_gt

    --- Best-effort HTTPS GET; returns the response body string, or nil plus the
    --- HTTP status (number) or LuaSocket error (string) when the request itself failed.
    --- Uses ssl.https (LuaSec, bundled with KOReader). Blocking -- use only
    --- for user-initiated checks.
    local function https_get(url, depth)
        depth = depth or 0
        local is_release_list = select(2, parse_release_api_url(url))
        if depth > 5 or not is_release_list then
            logger.warn("rejected releases API URL", url)
            return nil
        end
        local ok_ssl, https = pcall(require, "ssl.https")
        local ok_ltn, ltn12 = pcall(require, "ltn12")
        if not ok_ssl or not ok_ltn then
            logger.warn("ssl.https or ltn12 not available")
            return nil
        end

        logger.dbg("GET", url)
        local time = require("ui/time")
        local started = time.now()
        local NetworkMgr = package.loaded["ui/network/manager"]
        if NetworkMgr and NetworkMgr.logWifiDiagnostics then NetworkMgr:logWifiDiagnostics("update_request_start") end
        local body, failure = {}, nil
        local ok_req, req_err = pcall(function()
            local _body, code, headers, status = https.request{
                url     = url,
                headers = { ["User-Agent"] = Install().USER_AGENT },
                redirect = false,
                sink    = ltn12.sink.table(body),
            }
            logger.dbg("Update HTTPS response", "status_code=", type(code) == "number" and code or "transport_error",
                "timeout=", tostring(code):lower():find("timeout", 1, true) ~= nil,
                "elapsed_ms=", time.to_ms(time.now() - started))
            if (code == 301 or code == 302 or code == 307 or code == 308)
                and headers and headers.location then
                local next_url = Install().resolve_redirect(url, headers.location)
                local is_next_release_list = select(2, parse_release_api_url(next_url))
                if not is_next_release_list then
                    logger.warn("rejected releases API redirect", tostring(headers.location))
                    body = nil
                    return
                end
                body, failure = https_get(next_url, depth + 1)
                return
            end
            -- code can be a string error message on Kobo (e.g. "connection refused")
            if code ~= 200 then
                local body_text = table.concat(body)
                local snippet = body_text:sub(1, 200)
                logger.warn(
                    "https_get non-200 code=",
                    tostring(code),
                    "status=",
                    tostring(status),
                    "location=",
                    tostring(headers and headers.location),
                    "body=",
                    snippet
                )
                body, failure = nil, code or "no response"
            end
        end)
        logger.dbg("Update HTTPS request finished", "exception=", not ok_req,
            "elapsed_ms=", time.to_ms(time.now() - started))
        if NetworkMgr and NetworkMgr.logWifiDiagnostics then NetworkMgr:logWifiDiagnostics("update_request_finish") end
        if not ok_req then
            logger.warn("https_get error:", req_err)
            return nil, tostring(req_err)
        end
        if not body then return nil, failure end
        if type(body) == "string" then return body end
        return table.concat(body)
    end

    local RETRY_DELAY = 2 -- seconds before the first retry; doubles each time

    --- Calls request() up to `attempts` times under tighter socket timeouts than LuaSocket's 60 s.
    --- request returns result, failure; transport errors (strings) and 5xx are retried, a 4xx is final.
    --- Sleeps between tries: more than one attempt belongs in a subprocess.
    local function retrying(attempts, timeouts, request)
        local ok_su, socketutil = pcall(require, "socketutil")
        if ok_su then
            socketutil:set_timeout(socketutil[timeouts .. "_BLOCK_TIMEOUT"], socketutil[timeouts .. "_TOTAL_TIMEOUT"])
        end
        local result, failure, reason
        for attempt = 1, attempts do
            result, failure, reason = request()
            local transient = type(failure) == "string" or (type(failure) == "number" and failure >= 500)
            if result or not transient or attempt == attempts then break end
            logger.dbg("request failed, retrying", "failure=", tostring(failure), "attempt=", attempt)
            ffiutil.sleep(RETRY_DELAY * 2 ^ (attempt - 1))
        end
        if ok_su then socketutil:reset_timeout() end
        return result, failure, reason
    end

    --- User-facing text for a failed request (HTTP status or LuaSocket error string).
    --- Probes DNS to tell a dead uplink from an unreachable server: keep off the UI thread.
    local function network_failure_text(failure)
        local ok_nm, NetworkMgr = pcall(require, "ui/network/manager")
        if not ok_nm then NetworkMgr = nil end
        if NetworkMgr and not NetworkMgr:isConnected() then
            return WifiWait.no_connection_text()
        end
        if type(failure) == "number" then
            return T(_("The update server is unavailable (HTTP %1)."), failure) .. "\n" .. _("Try again later.")
        end
        if NetworkMgr and NetworkMgr.isOnline and not NetworkMgr:isOnline() then
            return _("No internet connection.") .. "\n" .. _("Wi-Fi is connected, but the internet is not reachable.")
        end
        return _("Could not reach update server.") .. "\n" .. _("Try again later.")
    end

    --- Perform an actual network check; returns true on success.
    --- attempts > 1 retries a failed request with delays, so only pass it in a subprocess.
    local function do_network_check(attempts)
        local channel = get_channel()
        local current = get_current_version()
        clear_release_details()
        M._last_error = nil
        logger.dbg("do_network_check channel=", channel, "current=", current)

        local body, failure = retrying(attempts or 1, "LARGE", function()
            return https_get(GITHUB_RELEASES_URL .. "?per_page=100")
        end)
        if not body then
            logger.warn("no response from releases API")
            M._last_error = network_failure_text(failure)
            return false
        end

        local entries = parse_release_entries(body)
        if not entries then
            M._last_error = _("Could not get release from update server.")
            return false
        end

        local channel_entries = filter_entries_for_channel(entries, channel)
        local selected
        for _i, entry in ipairs(channel_entries) do
            if Install().is_sha256(entry.sha256) then
                selected = entry
                break
            end
        end

        if not selected then
            logger.warn("no eligible tag with digest for channel", channel)
            reset_release_state()
            M._last_error = _("Release metadata is invalid or incomplete.")
            return false
        end

        M._latest_ver = selected.version
        M._dl_url     = selected.url
        M._latest_sha256 = selected.sha256
        M._update_notes = {}
        for _i, entry in ipairs(entries_between(channel_entries, current, selected.version)) do
            M._update_notes[_i] = { version = entry.version, notes = entry.notes }
        end
        M._has_update = semver_gt(selected.tag, current)
        M._last_error = nil
        logger.dbg("latest=", M._latest_ver, "has_update=", tostring(M._has_update))
        return true
    end

    local function call_device_bool(name)
        local ok_dev, Device = pcall(require, "device")
        if not ok_dev or not Device or type(Device[name]) ~= "function" then
            return false
        end
        local ok, value = pcall(Device[name], Device)
        if ok then return value == true end
        ok, value = pcall(Device[name])
        return ok and value == true
    end

    local function is_sdl_wayland_desktop()
        if os.getenv("WAYLAND_DISPLAY") == nil and os.getenv("SDL_VIDEODRIVER") ~= "wayland" then
            return false
        end
        if type(jit) == "table" and jit.os ~= "Linux" and jit.os ~= "BSD" and jit.os ~= "POSIX" then
            return false
        end
        return call_device_bool("isSDL") or call_device_bool("isDesktop")
    end

    local function dismissable_or_in_process(Trapper, task, trap_widget, task_returns_simple_string, quiet)
        if is_sdl_wayland_desktop() then
            if not quiet then
                logger.warn("running update task in-process on SDL/Wayland to avoid EGL fork crash")
            end
            return true, task()
        end
        return Trapper:dismissableRunInSubprocess(task, trap_widget, task_returns_simple_string)
    end

    local function run_without_updater_logs(fn)
        local dbg, info, warn, err = logger.dbg, logger.info, logger.warn, logger.err
        local function discard() end
        logger.dbg, logger.info, logger.warn, logger.err = discard, discard, discard, discard
        local ok, a, b, c, d, e, f, g = pcall(fn)
        logger.dbg, logger.info, logger.warn, logger.err = dbg, info, warn, err
        if not ok then error(a, 0) end
        return a, b, c, d, e, f, g
    end

    -- Runs do_network_check() in a Trapper subprocess (in-process on SDL/Wayland, where forking with live EGL
    -- state can abort). setup_fn(co) can wire a cancel via coroutine.resume(co, false); attempts defaults to 1.
    local function network_check_async(trap_widget, setup_fn, on_done, on_cancelled, quiet, attempts)
        local Trapper = require("ui/trapper")
        Trapper:wrap(function()
            local time = require("ui/time")
            local started = time.now()
            local co = coroutine.running()
            if setup_fn then setup_fn(co) end
            local completed, net_ok, has_upd, latest_ver, dl_url, latest_sha256, update_notes, last_error =
                dismissable_or_in_process(Trapper, function()
                    local function check()
                        local ok = do_network_check(attempts)
                        return ok, M._has_update, M._latest_ver, M._dl_url, M._latest_sha256, M._update_notes, M._last_error
                    end
                    if quiet then return run_without_updater_logs(check) end
                    return check()
                end, trap_widget, nil, quiet)
            if not quiet or not completed then
                logger.dbg("Update network task finished", "completed=", completed == true,
                    "network_ok=", net_ok == true, "elapsed_ms=", time.to_ms(time.now() - started))
                local NetworkMgr = package.loaded["ui/network/manager"]
                if NetworkMgr and NetworkMgr.logWifiDiagnostics then NetworkMgr:logWifiDiagnostics("update_task_finish") end
            end
            if completed and net_ok then
                M._has_update = has_upd
                M._latest_ver = latest_ver
                M._dl_url     = dl_url
                M._latest_sha256 = latest_sha256
                M._update_notes = update_notes
            end
            -- On the subprocess path, do_network_check() mutates child state, so
            -- copy the returned status back into the parent.
            if completed then
                M._last_error = last_error
            end
            if not completed then
                if on_cancelled then on_cancelled() end
            else
                on_done(net_ok)
            end
        end)
    end

    ctx.retrying, ctx.network_failure_text = retrying, network_failure_text
    ctx.dismissable_or_in_process, ctx.network_check_async = dismissable_or_in_process, network_check_async
    ctx.do_network_check = do_network_check
end
