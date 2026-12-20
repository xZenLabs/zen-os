-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Checks the GitHub releases API for a newer ZenOS version, downloads the
-- matching plugin asset, unpacks it in-place, and prompts for a KOReader restart.

local _ = require("gettext")
local logger = require("common/core/zen_logger").new("zen_updater")
local icons = require("common/ui/icons/inline_icon_map")
local MarkdownText = require("common/ui/markdown_text")
local WifiWait = require("common/device/wifi_wait")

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
-- require gives true, not nil, when plugin_root could not place itself.
local PLUGIN_ROOT = require("common/core/plugin_root")
PLUGIN_ROOT = type(PLUGIN_ROOT) == "string" and PLUGIN_ROOT or nil
local CANONICAL_PLUGIN_NAME = "zenos.koplugin"
local LEGACY_PLUGIN_NAME = "zen_ui.koplugin"
local CURRENT_PLUGIN_NAME = PLUGIN_ROOT and PLUGIN_ROOT:gsub("/+$", ""):match("([^/]+)$")
    or CANONICAL_PLUGIN_NAME
local RELEASE_ASSET_NAME = CURRENT_PLUGIN_NAME == LEGACY_PLUGIN_NAME
    and (LEGACY_PLUGIN_NAME .. ".zip")
    or (CANONICAL_PLUGIN_NAME .. ".zip")

local M = {}

-- Shared install steps; loaded on first use, not with the updater at boot.
local function Install() return require("common/core/package_install") end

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

local FETCH_ATTEMPTS        = 3          -- releases API tries for a user-initiated check
local NET_SETTLE_DELAY      = 15         -- seconds after resume before first network attempt
local NET_RETRY_DELAY       = 2 * 60    -- seconds to wait before retrying when no network
local NET_ERROR_BASE_DELAY  = 30         -- first retry delay (s) after API failure; doubles each retry
local NET_ERROR_MAX_RETRIES = 2          -- max error retries: 30s, 60s
local UP_KEY_TIME         = "last_update_check"
local UP_KEY_AVAIL        = "update_available"
local UP_KEY_CHANNEL      = "update_channel"
local UP_KEY_AUTO         = "update_auto_check"

local ctx = {
    M = M, logger = logger, Install = Install, PLUGIN_ROOT = PLUGIN_ROOT,
    CURRENT_PLUGIN_NAME = CURRENT_PLUGIN_NAME, RELEASE_ASSET_NAME = RELEASE_ASSET_NAME,
    TRUSTED_RELEASE_REPOS = TRUSTED_RELEASE_REPOS, TRUSTED_DL_HOSTS = TRUSTED_DL_HOSTS,
    GITHUB_RELEASES_URL = GITHUB_RELEASES_URL,
    UP_KEY_TIME = UP_KEY_TIME, UP_KEY_AVAIL = UP_KEY_AVAIL, UP_KEY_CHANNEL = UP_KEY_CHANNEL, UP_KEY_AUTO = UP_KEY_AUTO,
}
-- All parts load with the updater: after a swap the tree on disk is the new release's (ARCHITECTURE.md, rule 7).
for _i, part in ipairs({ "releases", "state", "network", "install" }) do
    require("modules/settings/zen_updater/" .. part)(ctx)
end
local parse_semver, semver_base, semver_gt, semver_eq = ctx.parse_semver, ctx.semver_base, ctx.semver_gt, ctx.semver_eq
local entries_between, get_current_version = ctx.entries_between, ctx.get_current_version
local render_release_text = ctx.render_release_text
local filter_changelog_entries_for_channel = ctx.filter_changelog_entries_for_channel
local load_updater_config, save_updater_config = ctx.load_updater_config, ctx.save_updater_config
local clear_release_details = ctx.clear_release_details
local clear_persisted_release_state = ctx.clear_persisted_release_state
local is_check_due, get_channel, is_auto_check_enabled = ctx.is_check_due, ctx.get_channel, ctx.is_auto_check_enabled
local persist_state, clear_update_state = ctx.persist_state, ctx.clear_update_state
local do_network_check, network_check_async = ctx.do_network_check, ctx.network_check_async
local show_result, _do_install = ctx.show_result, ctx.do_install

--- Acknowledge a version change detected outside ZenOS's updater; `unsaved` leaves the write to the caller.
function M.clear_update_state(cfg, unsaved)
    clear_update_state(cfg, unsaved)
end

local function load_bundled_changelog_entries(channel)
    local changelog = require("config/changelog")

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

-- Background check on resume: waits NET_SETTLE_DELAY for the network, retries once after NET_RETRY_DELAY
-- without one, and backs off on API failures (NET_ERROR_*). Cancelled on suspend.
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
