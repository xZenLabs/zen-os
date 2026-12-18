-- settings/zen_updater.lua
-- Checks the GitHub releases API for a newer ZenOS version, downloads the
-- matching plugin asset, unpacks it in-place, and prompts for a KOReader restart.

local _ = require("gettext")
local Archiver = require("ffi/archiver")
local ffiutil = require("ffi/util")
local json = require("json")
local logger = require("common/core/zen_logger").new("zen_updater")
local ConfigManager = require("config/manager")
local icons = require("common/ui/icons/inline_icon_map")
local MarkdownText = require("common/ui/markdown_text")
local WifiWait = require("common/device/wifi_wait")
local T = ffiutil.template

local GITHUB_OWNER = "xZenLabs"
local GITHUB_REPO = "zen-os"
local GITHUB_RELEASES_URL = string.format(
    "https://api.github.com/repos/%s/%s/releases",
    GITHUB_OWNER,
    GITHUB_REPO
)
local TRUSTED_RELEASE_REPOS = {
    [string.format("/%s/%s", GITHUB_OWNER, GITHUB_REPO):lower()] = true,
}

local TRUSTED_DL_HOSTS = {
    ["github.com"] = true,
    ["objects.githubusercontent.com"] = true,
    ["release-assets.githubusercontent.com"] = true,
    ["github-releases.githubusercontent.com"] = true,
}

-- Resolve the plugin root directory from this file's own path so the module
-- works regardless of where KOReader is installed.
local PLUGIN_ROOT = require("common/core/plugin_root")
local CANONICAL_PLUGIN_NAME = "zenos.koplugin"
local LEGACY_PLUGIN_NAME = "zen_ui.koplugin"
local CURRENT_PLUGIN_NAME = PLUGIN_ROOT:gsub("/+$", ""):match("([^/]+)$")
    or CANONICAL_PLUGIN_NAME
local RELEASE_ASSET_NAME = CURRENT_PLUGIN_NAME == LEGACY_PLUGIN_NAME
    and (LEGACY_PLUGIN_NAME .. ".zip")
    or (CANONICAL_PLUGIN_NAME .. ".zip")
local USER_AGENT = CANONICAL_PLUGIN_NAME

local M = {}

M._has_update       = false
M._latest_ver       = nil   -- latest version string without leading "v"
M._dl_url           = nil   -- download URL for the selected plugin asset
M._latest_sha256    = nil   -- expected SHA-256 digest for the selected plugin asset
M._update_notes     = nil   -- {version, notes} per release newer than the installed one, newest first
M._last_error       = nil   -- last update-check error message for UI
M._banner_loaded    = false -- true after init_banner() has run
M._wakeup_timer     = nil   -- pending UIManager scheduled function (for unschedule)
M._check_cancelled  = false -- set to true by cancel_wakeup_check to abort mid-poll
M._check_running    = false -- true while an automatic check task is in flight
M._on_update_found  = nil   -- optional callback fired when background check detects a new update

-- ---------------------------------------------------------------------------
-- Helpers
-- ---------------------------------------------------------------------------

--- Parse major/minor/patch integers from version strings like "v1.2.3",
--- "1.2.3", or "1.2.3-beta1". Returns nums + a boolean for pre-release and
--- the trailing integer from the pre-release label (e.g. 3 for "beta3") so
--- that "1.2.1-beta3" compares greater than "1.2.1-beta2".
local function parse_semver(v)
    v = (v or ""):match("^v?(.+)$") or ""
    local base = v:match("^([%d%.]+)") or ""
    local pre_str = v:match("^[%d%.]+[-+](.+)$") or ""
    local is_pre = pre_str ~= ""
    local pre_num = tonumber(pre_str:match("(%d+)$")) or 0
    local maj, min, pat = base:match("^(%d+)%.(%d+)%.?(%d*)$")
    return tonumber(maj) or 0, tonumber(min) or 0, tonumber(pat) or 0, is_pre, pre_num
end

local function semver_base(v)
    local maj, min, pat = parse_semver(v)
    return string.format("%d.%d.%d", maj, min, pat)
end

--- Returns true when version string a is strictly greater than b.
--- Stable "1.2.3" > pre-release "1.2.3-beta1" per semver precedence rules.
--- Among pre-releases with the same base, compares trailing number (beta3 > beta2).
local function semver_gt(a, b)
    local a1, a2, a3, a_pre, a_pn = parse_semver(a)
    local b1, b2, b3, b_pre, b_pn = parse_semver(b)
    if a1 ~= b1 then return a1 > b1 end
    if a2 ~= b2 then return a2 > b2 end
    if a3 ~= b3 then return a3 > b3 end
    -- same numbers: stable beats pre-release
    if a_pre ~= b_pre then return not a_pre end
    -- both pre-release: compare trailing number (e.g. beta3 > beta2)
    if a_pre then return a_pn > b_pn end
    return false
end

local function semver_eq(a, b)
    return (not semver_gt(a, b)) and (not semver_gt(b, a))
end

--- Entries newer than version `from` and no newer than `to`, in the order given.
local function entries_between(entries, from, to)
    local between = {}
    for _i, entry in ipairs(entries) do
        if semver_gt(entry.version, from) and not semver_gt(entry.version, to) then
            between[#between + 1] = entry
        end
    end
    return between
end

local function shell_result_ok(rc, how, code)
    if rc == true then
        return true
    elseif type(rc) == "number" then
        return rc == 0
    end
    return rc ~= nil and how == "exit" and code == 0
end

--- Read the current plugin version from _meta.lua.
local function get_current_version()
    local ok, meta = pcall(dofile, PLUGIN_ROOT .. "/_meta.lua")
    if ok and type(meta) == "table" and meta.version then
        return meta.version
    end
    return "0.0.0"
end

local function parse_url(url)
    if type(url) ~= "string" then return nil end
    local scheme, host, path = url:match("^(https?)://([^/%?#]+)([^#]*)$")
    if not scheme or not host then return nil end
    if path == "" then path = "/" end
    return scheme:lower(), host:lower(), path
end

local function is_valid_sha256_digest(sha)
    return type(sha) == "string" and sha:match("^[0-9a-fA-F]+$") ~= nil and #sha == 64
end

local function parse_sha256_digest(digest)
    if type(digest) ~= "string" then return nil end
    local sha = digest:match("^sha256:([0-9a-fA-F]+)$")
        or digest:match("^([0-9a-fA-F]+)$")
    if not is_valid_sha256_digest(sha) then return nil end
    return sha:lower()
end

--- Validate release asset origin URL before use.
local function is_valid_asset_url(url)
    local scheme, host, path = parse_url(url)
    if not scheme or scheme ~= "https" then return false end
    if not TRUSTED_DL_HOSTS[host] then return false end
    if not path then return false end
    if host == "github.com" then
        -- parse_url includes query string in path; strip query/fragment for filename checks.
        local asset_path = path:match("^([^%?#]+)") or path
        local normalized_path = asset_path:lower()
        local asset_suffix = ("/" .. RELEASE_ASSET_NAME):lower()
        local repo_path = normalized_path:match("^(/[^/]+/[^/]+)/releases/download/")
        if not repo_path or not TRUSTED_RELEASE_REPOS[repo_path] then return false end
        if normalized_path:sub(-#asset_suffix) ~= asset_suffix then return false end
    end
    return true
end

local function parse_release_api_url(url)
    local scheme, host, path = parse_url(url)
    if scheme ~= "https" or host ~= "api.github.com" or not path then return nil, false end
    local api_path = path:match("^([^%?#]+)") or path
    local owner, repo, release_id = api_path:match("^/repos/([^/]+)/([^/]+)/releases/?(%d*)$")
    if owner and repo then
        return string.format("/%s/%s", owner, repo):lower(), release_id == ""
    end
    if api_path:match("^/repositories/%d+/releases$") then
        return nil, true
    end
    return nil, false
end

local function resolve_redirect_url(base_url, location)
    if type(location) ~= "string" or location == "" then return nil end
    if location:match("^https?://") then return location end
    local scheme, host, base_path = parse_url(base_url)
    if not scheme or not host or not base_path then return nil end
    if location:sub(1, 1) == "/" then
        return string.format("%s://%s%s", scheme, host, location)
    end
    local base_dir = base_path:match("^(.*)/") or "/"
    if base_dir == "" then base_dir = "/" end
    return string.format("%s://%s%s%s", scheme, host, base_dir, location)
end

--- Get plugin asset metadata from a decoded release object.
local function get_asset_info(release)
    if not release or type(release.assets) ~= "table" then
        return nil, "missing_assets_table"
    end
    local canonical_repo = parse_release_api_url(release.url)
    if canonical_repo then
        TRUSTED_RELEASE_REPOS[canonical_repo] = true
    end
    for _i, asset in ipairs(release.assets) do
        if asset.name == RELEASE_ASSET_NAME then
            if is_valid_asset_url(asset.browser_download_url) then
                return {
                    url = asset.browser_download_url,
                    sha256 = parse_sha256_digest(asset.digest),
                }, nil
            end
            logger.warn(
                "rejected asset URL tag=",
                tostring(release.tag_name),
                "url=",
                tostring(asset.browser_download_url)
            )
            return nil, "invalid_asset_url"
        end
    end
    return nil, "missing_named_asset"
end

local function normalize_release_notes(notes)
    if type(notes) ~= "string" then
        return _("No changelog provided.")
    end
    notes = notes:gsub("\r\n", "\n"):gsub("\r", "\n")
    notes = notes:gsub("<details><summary>Benchmark</summary>.*", "") -- CI-appended report
    notes = notes:gsub("^%s+", ""):gsub("%s+$", "")
    if notes == "" then
        return _("No changelog provided.")
    end
    return notes
end

local function normalize_whats_changed_line(line)
    local heading = line:match("^%s*##%s*(.-)%s*$")
    if not heading then
        return nil
    end
    local lower = heading:lower()
    if lower == "what's changed" or lower == "what’s changed" then
        return "## " .. _("What's changed")
    end
    return nil
end

local function render_release_text(entry)
    local label = entry.version ~= "" and ("v" .. entry.version) or (entry.tag or _("unknown"))
    local lines = {}
    local notes = normalize_release_notes(entry.notes)
    for raw in (notes .. "\n"):gmatch("(.-)\n") do
        local line = raw:gsub("\r", "")
        local normalized = normalize_whats_changed_line(line)
        lines[#lines + 1] = normalized or line
    end
    return MarkdownText.bold(label) .. "\n"
        .. MarkdownText.render_fragment(table.concat(lines, "\n"))
end

local function sort_entries_most_recent(entries)
    table.sort(entries, function(a, b)
        local a_time = type(a.release_time) == "string" and a.release_time or ""
        local b_time = type(b.release_time) == "string" and b.release_time or ""
        if a_time ~= b_time then
            return a_time > b_time
        end
        local a_idx = tonumber(a.source_index) or 0
        local b_idx = tonumber(b.source_index) or 0
        return a_idx < b_idx
    end)
end

--- Decode a releases list JSON body into installable release entries.
local function parse_release_entries(body)
    local ok, releases = pcall(json.decode, body)
    if not ok or type(releases) ~= "table" then
        logger.warn("JSON decode failed")
        return nil
    end
    local decoded_count = #releases
    if decoded_count == 0 then
        if type(releases.message) == "string" then
            logger.warn(
                "releases API returned non-list payload message=",
                releases.message,
                "status=",
                tostring(releases.status)
            )
        else
            logger.warn("decoded releases list is empty")
        end
    end
    local entries = {}
    local drop_missing_assets_table = 0
    local drop_missing_named_asset = 0
    local drop_invalid_asset_url = 0
    for _i, release in ipairs(releases) do
        local asset, reason = get_asset_info(release)
        if asset then
            local tag = release.tag_name
            table.insert(entries, {
                tag = tag,
                version = tag and (tag:match("^v?(.+)$") or tag) or "",
                url = asset.url,
                sha256 = asset.sha256,
                prerelease = release.prerelease == true,
                notes = normalize_release_notes(release.body),
                release_time = release.published_at or release.created_at or "",
                source_index = _i,
            })
        elseif reason == "missing_assets_table" then
            drop_missing_assets_table = drop_missing_assets_table + 1
        elseif reason == "missing_named_asset" then
            drop_missing_named_asset = drop_missing_named_asset + 1
        elseif reason == "invalid_asset_url" then
            drop_invalid_asset_url = drop_invalid_asset_url + 1
        end
    end
    sort_entries_most_recent(entries)
    logger.dbg(
        "parse_release_entries total=",
        decoded_count,
        "accepted=",
        #entries,
        "drop_missing_assets_table=",
        drop_missing_assets_table,
        "drop_missing_named_asset=",
        drop_missing_named_asset,
        "drop_invalid_asset_url=",
        drop_invalid_asset_url
    )
    return entries
end

--- Filter installable entries by channel. Stable: releases only.
--- Beta: releases + beta prereleases, preferring stable for the same M.m.p base.
local function is_beta_release(entry)
    return not entry.prerelease or entry.version:match("%-beta%d*$") ~= nil
end

local function filter_entries_for_channel(entries, channel)
    local filtered = {}
    if channel == "stable" then
        local skipped_prerelease = 0
        for _i, entry in ipairs(entries) do
            if not entry.prerelease then
                table.insert(filtered, entry)
            else
                skipped_prerelease = skipped_prerelease + 1
            end
        end
        logger.dbg(
            "filter channel=stable in=",
            #entries,
            "out=",
            #filtered,
            "skipped_prerelease=",
            skipped_prerelease
        )
        return filtered
    end

    local base_index = {}
    local replaced_with_stable = 0
    for _i, entry in ipairs(entries) do
        if is_beta_release(entry) then
            local base = semver_base(entry.tag)
            local idx = base_index[base]
            if not idx then
                table.insert(filtered, entry)
                base_index[base] = #filtered
            else
                local existing = filtered[idx]
                if existing.prerelease and not entry.prerelease then
                    filtered[idx] = entry
                    replaced_with_stable = replaced_with_stable + 1
                end
            end
        end
    end
    logger.dbg(
        "filter channel=beta in=",
        #entries,
        "out=",
        #filtered,
        "replaced_with_stable=",
        replaced_with_stable
    )
    return filtered
end

-- Changelog should show all channel entries in chronological order without
-- collapsing prerelease/stable siblings that share the same semver base.
local function filter_changelog_entries_for_channel(entries, channel)
    if channel == "stable" then
        local stable = {}
        for _i, entry in ipairs(entries) do
            if not entry.prerelease then
                table.insert(stable, entry)
            end
        end
        logger.dbg(
            "changelog stable filter in=",
            #entries,
            "out=",
            #stable
        )
        return stable
    end

    local beta = {}
    for _i, entry in ipairs(entries) do
        if is_beta_release(entry) then
            table.insert(beta, entry)
        end
    end
    logger.dbg("changelog beta filter in=", #entries, "out=", #beta)
    return beta
end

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
            headers = { ["User-Agent"] = USER_AGENT },
            redirect = false,
            sink    = ltn12.sink.table(body),
        }
        logger.dbg("Update HTTPS response", "status_code=", type(code) == "number" and code or "transport_error",
            "timeout=", tostring(code):lower():find("timeout", 1, true) ~= nil,
            "elapsed_ms=", time.to_ms(time.now() - started))
        if (code == 301 or code == 302 or code == 307 or code == 308)
            and headers and headers.location then
            local next_url = resolve_redirect_url(url, headers.location)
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

local FETCH_ATTEMPTS    = 3 -- releases API tries for a user-initiated check
local DOWNLOAD_ATTEMPTS = 3
local RETRY_DELAY       = 2 -- seconds before the first retry; doubles each time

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

local function read_sha_from_command(cmd)
    local pipe = io.popen(cmd) -- lint: allow shell-out sha256 of the download: shasum, sha256sum or openssl
    if not pipe then return nil end
    local out = pipe:read("*a") or ""
    pcall(pipe.close, pipe)
    for token in out:gmatch("([0-9a-fA-F]+)") do
        if #token == 64 then
            return token:lower()
        end
    end
    return nil
end

-- Pure-Lua SHA-256 via KOReader's bundled ffi/sha2 (no external tools needed).
local function compute_sha256_native(path)
    local ok_sha, sha2 = pcall(require, "ffi/sha2")
    if not ok_sha or not sha2 or not sha2.sha256 then return nil end
    local f = io.open(path, "rb")
    if not f then return nil end
    local append = sha2.sha256()
    while true do
        local chunk = f:read(64 * 1024)
        if not chunk then break end
        append(chunk)
    end
    f:close()
    local ok_digest, digest = pcall(append)
    if not ok_digest or type(digest) ~= "string" then return nil end
    return digest:lower()
end

local function compute_sha256(path)
    local native = compute_sha256_native(path)
    if native then return native end
    local q = string.format("%q", path)
    return read_sha_from_command("shasum -a 256 " .. q .. " 2>/dev/null")
        or read_sha_from_command("sha256sum " .. q .. " 2>/dev/null")
        or read_sha_from_command("openssl dgst -sha256 " .. q .. " 2>/dev/null")
end

--- Download a file via HTTPS to dest_path, following up to 5 redirects.
--- Returns true on success. A failed transfer returns false + the HTTP status or
--- LuaSocket error; anything else returns false, nil + a reason ("write" when
--- dest_path cannot be created, otherwise why the download was rejected).
local function https_download(url, dest_path, expected_sha256)
    if not is_valid_asset_url(url) then
        return false, nil, "untrusted origin url"
    end
    if not is_valid_sha256_digest(expected_sha256) then
        return false, nil, "missing sha256 digest"
    end

    local ok_ssl, https = pcall(require, "ssl.https")
    local ok_ltn, ltn12 = pcall(require, "ltn12")
    if not ok_ssl or not ok_ltn then
        return false, nil, "ssl.https not available"
    end

    -- Resolve any redirect chain via HEAD requests (avoids writing partial data).
    local resolved_url = url
    for _attempt = 1, 5 do
        if not is_valid_asset_url(resolved_url) then
            return false, nil, "untrusted redirect origin"
        end
        local _body, r_code, r_headers = https.request{
            url     = resolved_url,
            method  = "HEAD",
            headers = { ["User-Agent"] = USER_AGENT },
            sink    = ltn12.sink.null(),
        }
        if (r_code == 301 or r_code == 302 or r_code == 307 or r_code == 308)
            and r_headers and r_headers.location then
            local next_url = resolve_redirect_url(resolved_url, r_headers.location)
            if not next_url or not is_valid_asset_url(next_url) then
                return false, nil, "untrusted redirect origin"
            end
            resolved_url = next_url
        else
            break
        end
    end

    if not is_valid_asset_url(resolved_url) then
        return false, nil, "untrusted download origin"
    end

    -- Perform the actual download.
    local f, ferr = io.open(dest_path, "wb")
    if not f then
        logger.warn("download target not writable:", ferr)
        return false, nil, "write"
    end

    local _body, dl_code = https.request{
        url     = resolved_url,
        headers = { ["User-Agent"] = USER_AGENT },
        sink    = ltn12.sink.file(f),
    }
    -- ltn12.sink.file closes f on EOF; pcall guards against double-close.
    pcall(f.close, f)

    if dl_code ~= 200 then
        os.remove(dest_path)
        return false, dl_code or "no response"
    end

    local actual_sha256 = compute_sha256(dest_path)
    if not actual_sha256 then
        os.remove(dest_path)
        return false, nil, "sha256 tool unavailable"
    end
    if actual_sha256 ~= expected_sha256:lower() then
        os.remove(dest_path)
        return false, nil, "sha256 mismatch"
    end

    return true
end

-- ---------------------------------------------------------------------------
-- Public API
-- ---------------------------------------------------------------------------

local CHECK_INTERVAL        = 24 * 3600  -- seconds between automatic checks
local NET_SETTLE_DELAY      = 15         -- seconds after resume before first network attempt
local NET_RETRY_DELAY       = 2 * 60    -- seconds to wait before retrying when no network
local NET_ERROR_BASE_DELAY  = 30         -- first retry delay (s) after API failure; doubles each retry
local NET_ERROR_MAX_RETRIES = 2          -- max error retries: 30s, 60s
local INSTALL_TIMEOUT       = 120        -- max seconds for download + apply
local UP_KEY_JUST_UPDATED = "just_updated_version"
local UP_KEY_TIME         = "last_update_check"
local UP_KEY_AVAIL        = "update_available"
local UP_KEY_CHANNEL      = "update_channel"
local UP_KEY_AUTO         = "update_auto_check"

local function load_updater_config()
    local ok, cfg = pcall(function() return ConfigManager.get() or ConfigManager.load() end)
    if not ok or type(cfg) ~= "table" then
        return nil, nil
    end
    if type(cfg.updater) ~= "table" then
        cfg.updater = {}
    end
    return cfg, cfg.updater
end

local function save_updater_config(cfg)
    if type(cfg) ~= "table" then return end
    pcall(ConfigManager.save, cfg)
end

local function clear_release_details()
    M._latest_ver = nil
    M._dl_url     = nil
    M._latest_sha256 = nil
    M._update_notes = nil
end

local function reset_release_state()
    M._has_update = false
    clear_release_details()
end

local function clear_persisted_release_state(updater)
    if type(updater) ~= "table" then return end
    updater.latest_version = nil
    updater.update_dl_url = nil
    updater.update_sha256 = nil
end

--- Returns true when the 24h check interval has elapsed since the last check.
local function is_check_due()
    local updater = select(2, load_updater_config())
    local now = os.time()
    local last = updater and updater[UP_KEY_TIME] or 0
    local last_num = type(last) == "number" and last or 0
    return now - last_num >= CHECK_INTERVAL
end

local function get_channel()
    local updater = select(2, load_updater_config())
    local ch = updater and updater[UP_KEY_CHANNEL]
    if ch == "beta" then return "beta" end
    return "stable"
end

local function is_auto_check_enabled()
    local updater = select(2, load_updater_config())
    if not updater then return true end
    return updater[UP_KEY_AUTO] ~= false
end

local function persist_state(now)
    local cfg, updater = load_updater_config()
    if not updater then return end
    updater[UP_KEY_TIME]  = now
    updater[UP_KEY_AVAIL] = M._has_update == true
    clear_persisted_release_state(updater)
    save_updater_config(cfg)
end

--- Clear all persisted update state after an install or version-change acknowledgement.
local function clear_update_state(cfg, unsaved)
    reset_release_state()
    M._last_error = nil
    local updater
    if type(cfg) == "table" then
        if type(cfg.updater) ~= "table" then
            cfg.updater = {}
        end
        updater = cfg.updater
    else
        cfg, updater = load_updater_config()
    end
    if not updater then return end
    updater[UP_KEY_AVAIL] = false
    clear_persisted_release_state(updater)
    if not unsaved then save_updater_config(cfg) end
end

--- Acknowledge a version change detected outside ZenOS's updater; `unsaved` leaves the write to the caller.
function M.clear_update_state(cfg, unsaved)
    clear_update_state(cfg, unsaved)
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
        if is_valid_sha256_digest(entry.sha256) then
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

local function load_bundled_changelog_entries(channel)
    local ok, changelog = pcall(require, "config/changelog")
    if not ok or type(changelog) ~= "table" then
        logger.warn("could not load bundled changelog")
        return {}
    end

    local entries = {}
    for version, items in pairs(changelog) do
        if type(version) == "string" and type(items) == "table" then
            local lines = {}
            for _i, item in ipairs(items) do
                if type(item) == "string" and item ~= "" then
                    lines[#lines + 1] = "- " .. item
                end
            end
            if #lines > 0 then
                entries[#entries + 1] = {
                    tag = "v" .. version,
                    version = version,
                    prerelease = select(4, parse_semver(version)),
                    notes = table.concat(lines, "\n"),
                }
            end
        end
    end
    table.sort(entries, function(a, b)
        return semver_gt(a.version, b.version)
    end)
    local filtered = filter_changelog_entries_for_channel(entries, channel)
    logger.dbg(
        "bundled changelog entries channel=",
        tostring(channel),
        "total=",
        #entries,
        "shown=",
        #filtered
    )
    return filtered
end

--- Renders the first `count` entries (default: all); also returns whether more remain.
local function build_changelog_text(entries, count)
    local shown = math.min(count or #entries, #entries)
    local blocks = {}
    for _i = 1, shown do
        local entry = entries[_i]
        blocks[#blocks + 1] = render_release_text(entry)
    end
    local text = table.concat(blocks, "\n\n")
    if text == "" then
        text = _("No changelog provided.")
    else
        text = MarkdownText.PTF_HEADER .. text
    end
    return text, shown < #entries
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

--- Run do_network_check() in a non-blocking subprocess via Trapper.
--- On SDL/Wayland desktop this falls back to an in-process call because
--- forking with live EGL state can abort inside egl-wayland.
--- setup_fn(co) -- optional; called with the coroutine so the caller can wire
---                  a cancel button via coroutine.resume(co, false).
--- on_done(net_ok) -- called when the subprocess completes.
--- on_cancelled()  -- called when dismissed before completion; may be nil.
--- attempts        -- request tries inside the subprocess; defaults to 1.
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

--- Load persisted banner state once per session; never makes network calls.
--- Called from settings.lua; release metadata is intentionally live-only.
function M.init_banner()
    if M._banner_loaded then return end
    M._banner_loaded = true
    local cfg, updater = load_updater_config()
    if updater then
        M._has_update = updater[UP_KEY_AVAIL] == true
        clear_release_details()
        -- Write only when stale release fields were actually present (avoids a flush every boot).
        local had_release = updater.latest_version ~= nil or updater.update_dl_url ~= nil
            or updater.update_sha256 ~= nil
        clear_persisted_release_state(updater)
        if had_release then save_updater_config(cfg) end
    end
end

--- Cancel any pending background wakeup check.
function M.cancel_wakeup_check()
    M._check_cancelled = true
    M._check_running = false
    local ok_um, UIManager = pcall(require, "ui/uimanager")
    if ok_um and UIManager and M._wakeup_timer then
        UIManager:unschedule(M._wakeup_timer)
    end
    M._wakeup_timer = nil
end

--- Schedule a background update check on device resume.
--- Waits NET_SETTLE_DELAY seconds for the network to reconnect, then runs a
--- blocking HTTPS check inside a UIManager timer (not on the resume handler itself).
--- If no network, retries once after NET_RETRY_DELAY, then gives up.
--- If network is up but the API call fails, retries with exponential backoff
--- (NET_ERROR_BASE_DELAY doubling each attempt, up to NET_ERROR_MAX_RETRIES).
--- Cancelled on suspend so nothing fires while asleep.
function M.schedule_wakeup_check()
    M.cancel_wakeup_check()  -- reset on every resume
    if not is_auto_check_enabled() then
        logger.info("automatic update check status=disabled")
        return
    end
    M._check_cancelled = false
    if not is_check_due() then
        logger.info("automatic update check status=skipped reason=interval")
        return
    end
    -- Radio off: no timers; on_network_connected() re-arms once it connects.
    local ok_nm, NetworkMgr = pcall(require, "ui/network/manager")
    if not ok_nm or not NetworkMgr or not NetworkMgr:isWifiOn() then
        logger.info("automatic update check status=skipped reason=wifi_off")
        return
    end

    local ok_um, UIManager = pcall(require, "ui/uimanager")
    if not ok_um or not UIManager then
        logger.warn("automatic update check status=failed reason=uimanager_unavailable")
        return
    end

    local function has_network()
        return NetworkMgr:isConnected()
    end

    -- Run the network check; on failure retry with exponential backoff.
    -- Uses a subprocess so the UI thread is never blocked.
    local run_check_with_retry
    local function schedule_retry(retry_count, delay)
        local function retry()
            M._wakeup_timer = nil
            run_check_with_retry(retry_count, delay * 2)
        end
        M._wakeup_timer = retry
        UIManager:scheduleIn(delay, retry)
    end

    run_check_with_retry = function(retry_count, error_delay)
        if M._check_cancelled then return end
        M._check_running = true
        network_check_async(
            nil,  -- invisible trap: taps pass through normally
            nil,
            function(net_ok)
                M._check_running = false
                if M._check_cancelled then return end
                if net_ok then
                    persist_state(os.time())
                    M._banner_loaded = true
                    logger.info("automatic update check status=ok has_update=", tostring(M._has_update), "latest=", tostring(M._latest_ver))
                    if M._has_update and type(M._on_update_found) == "function" then
                        M._on_update_found()
                    end
                elseif retry_count < NET_ERROR_MAX_RETRIES then
                    schedule_retry(retry_count + 1, error_delay)
                else
                    logger.warn("automatic update check status=failed attempts=", NET_ERROR_MAX_RETRIES + 1, "error=", tostring(M._last_error))
                end
            end,
            function()
                M._check_running = false
                -- Any tap dismisses the invisible trap and kills the check; retry later.
                if not M._check_cancelled and retry_count < NET_ERROR_MAX_RETRIES then
                    schedule_retry(retry_count + 1, error_delay)
                end
            end,
            true
        )
    end

    -- Deferred so the HTTPS call never blocks the onResume/init handler directly.
    local function attempt()
        M._wakeup_timer = nil
        if M._check_cancelled or not is_check_due() then return end
        local net_up = has_network()
        if not net_up then
            -- No network after settle delay -- retry once after NET_RETRY_DELAY.
            local function retry_check()
                M._wakeup_timer = nil
                if M._check_cancelled then return end
                local retry_net = has_network()
                if not retry_net then
                    logger.info("automatic update check status=skipped reason=network_unavailable")
                    return
                end
                run_check_with_retry(0, NET_ERROR_BASE_DELAY)
            end
            M._wakeup_timer = retry_check
            UIManager:scheduleIn(NET_RETRY_DELAY, retry_check)
            return
        end
        run_check_with_retry(0, NET_ERROR_BASE_DELAY)
    end

    M._wakeup_timer = attempt
    UIManager:scheduleIn(NET_SETTLE_DELAY, attempt)
end

--- Wi-Fi connected: start a due check unless one is already pending or running.
function M.on_network_connected()
    if M._wakeup_timer or M._check_running then return end
    M.schedule_wakeup_check()
end

--- Check for updates with a live network request.
--- Returns "ok" (live check succeeded) or "error" (network failure).
function M.check_for_update()
    local now = os.time()
    logger.dbg("check_for_update live now=", now)
    if not do_network_check() then
        logger.warn("live check failed")
        clear_release_details()
        return "error"
    end

    persist_state(now)
    return "ok"
end

--- Returns true when a newer release has been detected.
function M.has_update()
    return M._has_update == true
end

--- Returns the latest release version string (without leading "v"), or nil.
function M.latest_version()
    return M._latest_ver
end

local function run_shell_ok(cmd, label)
    logger.dbg("shell start", label or "", cmd)
    local rc, how, code = os.execute(cmd) -- lint: allow shell-out update swap: rm -rf, mv, mkdir -p and test on whole trees
    local ok = shell_result_ok(rc, how, code)
    logger.dbg("shell done", label or "", "ok=", tostring(ok), "rc=", tostring(rc), "how=", tostring(how), "code=", tostring(code))
    return ok
end

local function path_exists(path)
    return run_shell_ok(string.format("test -e %q", path))
end

local function path_is_dir(path)
    return run_shell_ok(string.format("test -d %q", path))
end

local function path_is_readable_file(path)
    return run_shell_ok(string.format("test -r %q", path))
end

local function get_file_size_bytes(path)
    local f = io.open(path, "rb")
    if not f then return nil end
    local size = tonumber(f:seek("end"))
    f:close()
    return size
end

local function collect_zip_entries(zip_path)
    local reader = Archiver.Reader:new()
    if not reader:open(zip_path) then
        logger.warn("archive open failed:", tostring(reader.err))
        return nil
    end

    local entries = {}
    for entry in reader:iterate() do
        entries[#entries + 1] = entry.path
    end
    local read_error = reader.err
    reader:close()

    if read_error then
        logger.warn("archive listing failed:", tostring(read_error))
        return nil
    end
    if #entries == 0 then
        logger.warn("archive contains no entries")
        return nil
    end

    logger.dbg("zip list parsed method=ffi_archiver entry_count=", #entries)
    return entries
end

local function check_zip_integrity(zip_path)
    logger.dbg(
        "check_zip_integrity zip_path=",
        zip_path,
        "exists=",
        tostring(path_exists(zip_path)),
        "size_bytes=",
        tostring(get_file_size_bytes(zip_path))
    )

    local entries = collect_zip_entries(zip_path)
    if entries then
        logger.dbg("zip integrity ffi/archiver passed")
        return true
    end
    logger.warn("zip integrity ffi/archiver failed")
    return false
end

local function is_unsafe_zip_entry(entry)
    if entry == "" or entry:sub(1, 1) == "/" or entry:sub(1, 1) == "\\" then
        return true
    end
    for component in entry:gmatch("[^/\\]+") do
        if component == ".." then
            return true
        end
    end
    return false
end

local function validate_zip_layout(zip_path, plugin_name)
    logger.dbg("validate_zip_layout zip=", zip_path, "plugin_name=", plugin_name)
    local entries = collect_zip_entries(zip_path)
    if not entries then
        logger.warn("validate_zip_layout failed to list zip entries")
        return false, "zip list failed"
    end

    local prefix = plugin_name .. "/"
    local saw_prefix = false
    local entry_count = #entries
    local sample_entries = {}
    for _i, entry in ipairs(entries) do
        if #sample_entries < 8 then
            sample_entries[#sample_entries + 1] = entry
        end
        if is_unsafe_zip_entry(entry) then
            logger.warn("validate_zip_layout unsafe entry:", entry)
            return false, "unsafe zip entry path"
        end
        if entry == plugin_name or entry:sub(1, #prefix) == prefix then
            saw_prefix = true
        else
            logger.warn("validate_zip_layout unexpected root entry:", entry)
            return false, "unexpected zip root"
        end
    end

    if not saw_prefix then
        logger.warn(
            "validate_zip_layout missing plugin root expected=",
            plugin_name,
            "entry_count=",
            entry_count,
            "sample=",
            table.concat(sample_entries, " | ")
        )
        return false, "zip missing plugin root"
    end
    logger.dbg(
        "validate_zip_layout ok expected=",
        plugin_name,
        "entry_count=",
        entry_count,
        "sample=",
        table.concat(sample_entries, " | ")
    )
    return true
end

local function extract_zip_with_archiver(zip_path, destination)
    local reader = Archiver.Reader:new()
    if not reader:open(zip_path) then
        return false, reader.err or "archive open failed"
    end

    local extracted = 0
    for entry in reader:iterate() do
        if entry.mode ~= "file" and entry.mode ~= "directory" then
            reader:close()
            return false, "unsupported archive entry type: " .. tostring(entry.mode)
        end
        if not reader:extractToPath(entry.path, destination .. "/" .. entry.path) then
            local extract_error = reader.err or ("failed to extract " .. entry.path)
            reader:close()
            return false, extract_error
        end
        extracted = extracted + 1
    end

    local read_error = reader.err
    reader:close()
    if read_error then
        return false, read_error
    end
    if extracted == 0 then
        return false, "archive contains no entries"
    end
    return true
end

local function validate_plugin_tree(root)
    logger.dbg("validate_plugin_tree root=", root)
    if not path_is_dir(root) then
        logger.warn("validate_plugin_tree missing dir:", root)
        return false, "plugin folder missing"
    end
    -- Frozen: installed copies run this check on every future package, whatever its layout.
    for _i, rel in ipairs({ "_meta.lua", "main.lua" }) do
        if not path_is_readable_file(root .. "/" .. rel) then
            logger.warn("validate_plugin_tree missing required file:", root .. "/" .. rel)
            return false, "missing " .. rel
        end
    end
    logger.dbg("validate_plugin_tree ok root=", root)
    return true
end

local function prepare_plugins_dir_writable(plugins_dir)
    logger.dbg("prepare_plugins_dir_writable dir=", plugins_dir)
    local probe = plugins_dir .. "/.zenos_update_write_probe"
    local f = io.open(probe, "wb")
    if not f then
        logger.warn("plugins dir write probe open failed path=", probe)
        return false
    end
    f:write("ok")
    f:close()
    os.remove(probe)
    logger.dbg("prepare_plugins_dir_writable ok")
    return true
end

local function safe_remove_tree(path)
    return run_shell_ok(string.format("rm -rf %q", path), "remove_tree")
end

local function safe_rename(src, dst)
    return run_shell_ok(string.format("mv %q %q", src, dst), "rename")
end

--- End a busy ZenScreen on a message the user dismisses.
local function show_result(screen, subtitle)
    screen._on_button_action = nil
    screen:update{ subtitle = subtitle, button = _("OK"), dismissable = true }
end

--- Download, unpack, and reboot using an existing ZenScreen for all UI feedback.
--- Installs the release selected by the latest live check: refresh it first.
local function _do_install(screen, plugin_root, plugins_dir)
    local UIManager = require("ui/uimanager")
    local Trapper   = require("ui/trapper")
    local restart   = require("common/core/restart") -- loaded now: after the swap the new tree may not have it
    local ok_nm, NetworkMgr = pcall(require, "ui/network/manager")

    local function has_network()
        return ok_nm and NetworkMgr and NetworkMgr:isConnected()
    end

    local function fail_with(msg)
        logger.warn("install fail:", msg)
        show_result(screen, msg)
    end

    logger.info("install begin plugin_root=", plugin_root, "plugins_dir=", plugins_dir)

    if not is_valid_asset_url(M._dl_url) then
        logger.warn("install abort invalid dl url:", tostring(M._dl_url))
        return fail_with(_("No update asset found."))
    end
    if not is_valid_sha256_digest(M._latest_sha256) then
        return fail_with(_("Update failed: missing checksum."))
    end

    local zip_path = plugins_dir .. "/zenos_update.zip"
    local plugin_name = plugin_root:match("([^/]+)$") or CURRENT_PLUGIN_NAME
    local active_dir = plugins_dir .. "/" .. plugin_name
    local backup_dir = plugins_dir .. "/" .. plugin_name .. ".backup"
    local stage_parent = plugins_dir .. "/.zenos_update_stage"
    local staged_dir = stage_parent .. "/" .. plugin_name
    logger.dbg(
        "install paths active=", active_dir,
        " backup=", backup_dir,
        " stage_parent=", stage_parent,
        " staged=", staged_dir,
        " zip=", zip_path
    )

    local function rollback_active_from_backup()
        logger.warn("rollback start from backup")
        -- Remove partial active tree before restoring backup.
        if path_exists(active_dir) then
            logger.dbg("rollback removing partial active:", active_dir)
            safe_remove_tree(active_dir)
        end
        local ok_restore = safe_rename(backup_dir, active_dir)
        logger.warn("rollback done ok=", tostring(ok_restore))
        return ok_restore
    end

    -- Trapper:wrap() runs the function as a coroutine so UIManager stays alive.
    Trapper:wrap(function()
        local co = coroutine.running()
        local timed_out = false
        local cancelled = false

        -- Point Cancel at the task now that co is available to receive the abort signal.
        -- Passing screen as trap_widget keeps ZenScreen on top (no invisible TrapWidget
        -- is stacked above it), so taps reach _on_button_action normally.
        screen._on_button_action = function()
            cancelled = true
            coroutine.resume(co, false)
        end

        local timeout_cb = function()
            timed_out = true
            coroutine.resume(co, false)
        end
        UIManager:scheduleIn(INSTALL_TIMEOUT, timeout_cb)

        local completed, ok, err = dismissable_or_in_process(Trapper, function()
            local done, failure, reason = retrying(DOWNLOAD_ATTEMPTS, "FILE", function()
                return https_download(M._dl_url, zip_path, M._latest_sha256)
            end)
            if done then return true end
            logger.warn("download failed failure=", tostring(failure), "reason=", tostring(reason))
            if failure then return false, network_failure_text(failure) end
            return false, reason == "write" and _("Update failed: plugin directory is not writable.")
                or _("Update failed: the download could not be verified.")
        end, screen)
        logger.dbg("download task result completed=", tostring(completed), "ok=", tostring(ok))

        UIManager:unschedule(timeout_cb)
        screen._on_button_action = nil  -- prevent stale cancel action on subsequent button states

        if not completed then
            os.remove(zip_path)
            if cancelled then
                screen:onClose()
            elseif timed_out then
                show_result(screen, _("Update failed: timed out."))
            elseif not has_network() then
                show_result(screen, _("Update failed: network connection lost."))
            else
                show_result(screen, _("Update cancelled."))
            end
            return
        end

        if not ok then return fail_with(err) end

        logger.dbg(
            "download artifact ready zip=",
            zip_path,
            "exists=",
            tostring(path_exists(zip_path)),
            "size_bytes=",
            tostring(get_file_size_bytes(zip_path))
        )

        -- Preflight checks before touching the active plugin folder.
        logger.dbg("preflight start")
        if not prepare_plugins_dir_writable(plugins_dir) then
            os.remove(zip_path)
            fail_with(_("Update failed: plugin directory is not writable."))
            return
        end

        if not check_zip_integrity(zip_path) then
            os.remove(zip_path)
            fail_with(_("Update failed: corrupted update package."))
            return
        end

        local zip_ok, zip_reason = validate_zip_layout(zip_path, plugin_name)
        if not zip_ok then
            os.remove(zip_path)
            logger.warn("rejected update zip layout:", tostring(zip_reason))
            fail_with(_("Update failed: invalid package layout."))
            return
        end
        logger.dbg("preflight checks passed")

        screen:update{ subtitle = _("Installing") .. "...", button = false }
        UIManager:forceRePaint()
        logger.dbg("install staging begin")

        -- Clean stale leftovers from previous interrupted updates.
        safe_remove_tree(stage_parent)

        if not path_exists(active_dir) and path_exists(backup_dir) then
            logger.warn("active folder missing; restoring from backup before update")
            if not safe_rename(backup_dir, active_dir) then
                os.remove(zip_path)
                fail_with(_("Update failed: could not restore previous plugin backup."))
                return
            end
        end

        safe_remove_tree(backup_dir)

        if not run_shell_ok(string.format("mkdir -p %q", stage_parent), "mkdir_stage_parent") then
            os.remove(zip_path)
            fail_with(_("Update failed: could not prepare staging area."))
            return
        end

        local unpack_ok, unpack_reason = extract_zip_with_archiver(zip_path, stage_parent)
        if not unpack_ok then
            logger.warn("ffi/archiver extraction failed:", tostring(unpack_reason))
            safe_remove_tree(stage_parent)
            os.remove(zip_path)
            fail_with(_("Update failed: could not unpack update package."))
            return
        end

        local staged_ok, staged_reason = validate_plugin_tree(staged_dir)
        if not staged_ok then
            logger.warn("staged validation failed:", tostring(staged_reason))
            safe_remove_tree(stage_parent)
            os.remove(zip_path)
            fail_with(_("Update failed: staged plugin validation failed."))
            return
        end

        if not path_exists(active_dir) then
            logger.warn("install active dir missing before backup rename:", active_dir)
            safe_remove_tree(stage_parent)
            os.remove(zip_path)
            fail_with(_("Update failed: active plugin folder not found."))
            return
        end

        logger.dbg("swap start moving active to backup")
        if not safe_rename(active_dir, backup_dir) then
            safe_remove_tree(stage_parent)
            os.remove(zip_path)
            fail_with(_("Update failed: could not create backup."))
            return
        end

        logger.dbg("swap activating staged plugin")
        if not safe_rename(staged_dir, active_dir) then
            logger.warn("activation rename failed, attempting rollback")
            safe_remove_tree(stage_parent)
            os.remove(zip_path)
            if rollback_active_from_backup() then
                fail_with(_("Update failed: could not activate new version."))
            else
                fail_with(_("Update failed and rollback failed."))
            end
            return
        end

        safe_remove_tree(stage_parent)

        local active_ok, active_reason = validate_plugin_tree(active_dir)
        if not active_ok then
            logger.warn("post-swap validation failed:", tostring(active_reason))
            os.remove(zip_path)
            if rollback_active_from_backup() then
                fail_with(_("Update failed: new version is invalid."))
            else
                fail_with(_("Update failed and rollback failed."))
            end
            return
        end

        safe_remove_tree(backup_dir)
        os.remove(zip_path)
        logger.info("install transaction completed successfully")

        local installed_version = M._latest_ver or ""
        clear_update_state()
        local cfg2, updater2 = load_updater_config()
        if updater2 then
            updater2[UP_KEY_JUST_UPDATED] = installed_version
            save_updater_config(cfg2)
        end

        screen:update{ subtitle = _("Restarting") .. "..." }
        UIManager:forceRePaint()
        restart.request{ show_notice = false }
    end)
end

--- Shows a busy ZenScreen with a Cancel button once Wi-Fi is connecting or connected,
--- then calls start(screen). Radio off: KOReader prompts first. No connection after the
--- wait: the screen ends on that message. before_show runs once, just ahead of the screen.
local function with_connection(title, busy_text, start, before_show)
    local UIManager = require("ui/uimanager")
    local ZenScreen = require("common/ui/zen_screen")
    local screen, cancel_wait
    local function run() start(screen) end
    local function show(subtitle)
        if screen then return screen:update{ subtitle = subtitle } end
        screen = ZenScreen:new{
            title        = title,
            subtitle     = subtitle,
            button       = _("Cancel"),
            later_button = false,
            dismissable  = false,
        }
        screen._on_button_action = function()
            cancel_wait()
            UIManager:unschedule(run)
            screen:onClose()
        end
        if before_show then before_show() end
        UIManager:show(screen)
    end
    cancel_wait = WifiWait.run(function()
        show(busy_text)
        UIManager:forceRePaint()
        UIManager:scheduleIn(0.1, run)
    end, function()
        show_result(screen, WifiWait.no_connection_text())
    end, function()
        show(_("Connecting to Wi-Fi…"))
    end)
end

local function no_update_text()
    local current = get_current_version()
    if M._latest_ver and semver_eq(M._latest_ver, current) then
        return _("ZenOS is up to date.")
    elseif M._latest_ver and semver_gt(current, M._latest_ver) then
        return _("Installed version is newer than the latest release.")
    end
    return M._last_error or _("Could not determine update status.")
end

--- Live release lookup behind a busy ZenScreen: retried, cancellable from its button.
--- on_update() runs once a newer release is selected; anything else ends the screen on the reason.
local function refresh_release(screen, on_update)
    network_check_async(
        screen,
        function(co)
            screen._on_button_action = function()
                screen._on_button_action = nil
                coroutine.resume(co, false)
            end
        end,
        function(net_ok)
            if not net_ok then
                clear_release_details()
                return show_result(screen, M._last_error or _("Could not determine update status."))
            end
            persist_state(os.time())
            if not M._has_update then return show_result(screen, no_update_text()) end
            on_update()
        end,
        function()
            screen._on_button_action = nil
            screen:onClose()
        end,
        false,
        FETCH_ATTEMPTS
    )
end

--- Show the update found by a live check with the changelog of every release it brings; "Update now" installs it.
local function show_update_screen(plugin)
    local UIManager = require("ui/uimanager")
    local ZenScreen = require("common/ui/zen_screen")

    local plugin_root = PLUGIN_ROOT
        or (plugin and type(plugin.path) == "string" and plugin.path ~= "" and plugin.path)
        or ""
    local plugins_dir = plugin_root:match("^(.*)/[^/]+$") or plugin_root

    local ver_label   = M._latest_ver and ("v" .. M._latest_ver) or _("latest")
    local changelog_text = build_changelog_text(M._update_notes or {})

    local screen = ZenScreen:new{
        title        = _("ZenOS"),
        title_icon   = true,
        subtitle     = _("Update available") .. ": " .. ver_label,
        scroll_text  = changelog_text,
        hide_logo    = true,
        button       = _("Update now"),
        later_button = _("Later"),
        dismissable  = true,
    }
    screen._on_button_action = function()
        with_connection(_("ZenOS"), _("Downloading") .. "...", function(progress_screen)
            -- Release metadata is live-only: download the asset a fresh lookup selects.
            refresh_release(progress_screen, function()
                _do_install(progress_screen, plugin_root, plugins_dir)
            end)
        end, function()
            UIManager:close(screen)
        end)
    end
    UIManager:show(screen)
end

--- Check for an update behind a ZenScreen, then offer it or report the outcome.
--- Called from the settings banner and the Updates > Update ZenOS item.
function M.run_update(plugin)
    with_connection(nil, _("Checking for updates") .. "...", function(screen)
        refresh_release(screen, function()
            require("ui/uimanager"):close(screen)
            show_update_screen(plugin)
        end)
    end)
end

--- Returns a header action for the ZenOS settings page when an update
--- is available, or nil when no update has been detected.
function M.build_update_available_action(plugin)
    if not M._has_update then return nil end
    return {
        text = icons.upgrade .. "  " .. _("Update available"),
        zen_button = true,
        callback = function()
            M.run_update(plugin)
        end,
    }
end

--- Returns the "Update ZenOS" menu item for the Updates section.
--- When a newer version has already been detected the text changes to reflect
--- the pending update and tapping it launches the download flow directly.
function M.build_update_now_item(plugin)
    return {
        text_func = function()
            if M._has_update then
                return icons.upgrade .. " " .. _("Update available")
            end
            return _("Update ZenOS")
        end,
        keep_menu_open = true,
        callback = function()
            -- Keep any persisted banner until the live check says otherwise;
            -- a failed or cancelled check leaves the automatic one due.
            clear_release_details()
            local cfg, updater = load_updater_config()
            if updater then
                updater[UP_KEY_TIME] = 0
                clear_persisted_release_state(updater)
                save_updater_config(cfg)
            end
            M.run_update(plugin)
        end,
    }
end

--- Returns a menu item that opens a scrollable release changelog viewer.
function M.build_changelog_item()
    return {
        text = _("Changelog"),
        keep_menu_open = true,
        callback = function()
            local UIManager = require("ui/uimanager")
            local ZenScreen = require("common/ui/zen_screen")
            local channel = get_channel()
            local entries = load_bundled_changelog_entries(channel)
            local shown = 5
            local text, has_more = build_changelog_text(entries, shown)
            local screen
            local function refresh_text()
                text, has_more = build_changelog_text(entries, shown)
                screen._on_button_action = nil
                screen:update{
                    scroll_text = text,
                    button = has_more and _("Load more") or false,
                    later_button = _("Close"),
                    dismissable = true,
                    preserve_scroll = true,
                }
                if has_more then
                    screen._on_button_action = function()
                        shown = math.min(shown + 5, #entries)
                        refresh_text()
                    end
                end
            end

            screen = ZenScreen:new{
                title        = _("Changelog"),
                title_icon   = true,
                scroll_text  = text,
                button       = has_more and _("Load more") or false,
                later_button = _("Close"),
                dismissable  = true,
            }
            if has_more then
                screen._on_button_action = function()
                    shown = math.min(shown + 5, #entries)
                    refresh_text()
                end
            end
            UIManager:show(screen)
        end,
    }
end

--- Bundled changelog of every version after `from` up to `to`, as scroll text;
--- nil unless that spans several versions.
function M.build_skipped_changelog_text(from, to)
    local entries = entries_between(load_bundled_changelog_entries(get_channel()), from, semver_base(to))
    if #entries < 2 then return nil end
    return (build_changelog_text(entries))
end

--- Returns the active update channel: "stable" (default) or "beta".
function M.get_channel()
    return get_channel()
end

--- Returns true when background update checks are enabled.
function M.is_auto_check_enabled()
    return is_auto_check_enabled()
end

--- Enable or disable automatic background update checks.
function M.set_auto_check_enabled(enabled)
    local cfg, updater = load_updater_config()
    if not updater then return end
    local on = enabled ~= false
    updater[UP_KEY_AUTO] = on
    save_updater_config(cfg)
    if on then
        M.schedule_wakeup_check()
    else
        M.cancel_wakeup_check()
    end
end

--- Set the update channel and reset cached state so the next check uses it.
function M.set_channel(ch)
    local cfg, updater = load_updater_config()
    if not updater then return end
    updater[UP_KEY_CHANNEL] = ch == "beta" and "beta" or "stable"
    -- Drop in-memory release details so the next check goes to the network.
    M._has_update = false
    M._latest_ver = nil
    M._dl_url     = nil
    M._latest_sha256 = nil
    M._update_notes = nil
    updater[UP_KEY_TIME] = 0
    save_updater_config(cfg)
end

--- Returns a radio-style "Update channel" sub-menu item for the Updates section.
function M.build_channel_item()
    return {
        text = _("Update channel"),
        sub_item_table = {
            {
                text = _("Stable"),
                checked_func = function() return get_channel() == "stable" end,
                callback = function() M.set_channel("stable") end,
            },
            {
                text = _("Beta"),
                checked_func = function() return get_channel() == "beta" end,
                callback = function() M.set_channel("beta") end,
            },
        },
    }
end

--- Returns a checkbox item to toggle automatic background checks.
function M.build_auto_check_item()
    return {
        text = _("Check for updates automatically"),
        checked_func = function()
            return is_auto_check_enabled()
        end,
        callback = function()
            M.set_auto_check_enabled(not is_auto_check_enabled())
        end,
        keep_menu_open = true,
    }
end

return M
