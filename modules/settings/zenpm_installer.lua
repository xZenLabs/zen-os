-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Installs the ZenPM KOReader plugin from its signed GitHub release asset.

local _ = require("gettext")
local json = require("json")
local logger = require("common/core/zen_logger").new("zenpm_installer")
local PLUGIN_ROOT = require("common/core/plugin_root")

local M = {}

local function Install() return require("common/core/package_install") end

local RELEASE_URL = "https://api.github.com/repos/xZenLabs/zen-pm/releases/latest"
local RELEASE_REPO_PATH = "/xzenlabs/zen-pm"
local DOWNLOAD_TIMEOUT = 60
local DOWNLOAD_HOSTS = {
    ["github.com"] = true,
    ["objects.githubusercontent.com"] = true,
    ["release-assets.githubusercontent.com"] = true,
    ["github-releases.githubusercontent.com"] = true,
}

--- Return the ZenPM asset filename template for a supported ARM architecture.
function M.select_assets(jit_os, jit_arch)
    if jit_os ~= "Linux" then return end
    if jit_arch == "arm64" or jit_arch == "aarch64" then
        return "ZenPM-koreader-linux-%s.zip"
    elseif jit_arch == "arm" or jit_arch == "arm32" or jit_arch == "armv7l" then
        return "ZenPM-koreader-ereader-%s.zip"
    end
end

function M.asset_prefix(template)
    if type(template) ~= "string" then return nil end
    return template:match("^(.-)%%s")
end

function M.detect_assets()
    return M.select_assets(
        type(jit) == "table" and jit.os or nil,
        type(jit) == "table" and jit.arch or nil
    )
end

local function is_release_url(url)
    local scheme, host, path = Install().parse_url(url)
    if scheme ~= "https" or host ~= "api.github.com" then return false end
    path = path:match("^[^%?#]+") or path
    return path == "/repos/xZenLabs/zen-pm/releases/latest"
        or path:match("^/repositories/%d+/releases/latest$") ~= nil
end

function M.is_valid_asset_url(url, asset_name)
    local scheme, host, path = Install().parse_url(url)
    if scheme ~= "https" or not DOWNLOAD_HOSTS[host] then return false end
    if host ~= "github.com" then return true end
    path = (path:match("^[^%?#]+") or path):lower()
    local expected = "/" .. asset_name:lower()
    return path:sub(-#expected) == expected
        and path:find(RELEASE_REPO_PATH .. "/releases/download/", 1, true) == 1
end

local function get_release()
    local ok_https, https = pcall(require, "ssl.https")
    local ok_ltn, ltn12 = pcall(require, "ltn12")
    if not ok_https or not ok_ltn then return nil, "HTTPS support is unavailable." end

    local function request(url, depth)
        if depth > 5 or not is_release_url(url) then return nil, "Invalid release URL." end
        local body = {}
        local _body, code, headers = https.request{
            url = url,
            headers = { ["User-Agent"] = Install().USER_AGENT },
            redirect = false,
            sink = ltn12.sink.table(body),
        }
        if (code == 301 or code == 302 or code == 307 or code == 308) and headers and headers.location then
            local next_url = Install().resolve_redirect(url, headers.location)
            return request(next_url, depth + 1)
        end
        if code ~= 200 then return nil, "GitHub returned HTTP " .. tostring(code) .. "." end
        return table.concat(body)
    end

    local body, err = request(RELEASE_URL, 0)
    if not body then return nil, err end
    local ok, release = pcall(json.decode, body)
    if not ok or type(release) ~= "table" then return nil, "Invalid release metadata." end
    return release
end

local function release_asset(release, name_prefix)
    if type(release.assets) ~= "table" then return nil end
    local normalized_prefix = type(name_prefix) == "string" and name_prefix:lower() or ""
    for _i, asset in ipairs(release.assets) do
        local name = type(asset) == "table" and asset.name
        local normalized_name = type(name) == "string" and name:lower() or ""
        local prefix_match = normalized_name:sub(1, #normalized_prefix) == normalized_prefix
        local zip_match = normalized_name:sub(-4) == ".zip"
        local valid_url = prefix_match and M.is_valid_asset_url(asset.browser_download_url, name)
        local valid_digest = type(asset) == "table" and type(asset.digest) == "string"
        if prefix_match then
            logger.info(
                "release asset name=", tostring(name),
                " zip_match=", tostring(zip_match),
                " valid_url=", tostring(valid_url),
                " has_digest=", tostring(valid_digest)
            )
        end
        if prefix_match and zip_match and valid_url and valid_digest then
            local sha = asset.digest:match("^sha256:([0-9a-fA-F]+)$")
            if sha and #sha == 64 then
                return { name = asset.name, url = asset.browser_download_url, sha256 = sha:lower() }
            end
        end
    end
end

-- Install's refusals in ZenPM's words; a failed transfer shows its HTTP status.
local function download(asset, destination)
    local done, failure, reason, write_err = Install().download(asset.url, destination, asset.sha256,
        function(url) return M.is_valid_asset_url(url, asset.name) end)
    if done then return true end
    if failure then return false, "GitHub returned HTTP " .. tostring(failure) .. "." end
    if reason == "ssl.https not available" then return false, "HTTPS support is unavailable." end
    if reason == "write" then return false, write_err end
    if reason == "sha256 mismatch" or reason == "sha256 tool unavailable" then
        return false, "Checksum verification failed."
    end
    return false, "Untrusted download URL."
end

local INSTALL_FAILURES = {
    restore = "Could not back up the existing ZenPM plugin.",
    backup = "Could not back up the existing ZenPM plugin.",
    activate = "Could not activate ZenPM.",
    rollback = "Could not activate ZenPM.",
    invalid = "Could not activate ZenPM.",
}

local function install_asset(asset, plugins_dir, zip_path)
    logger.info("install start asset=", asset.name, " plugins_dir=", plugins_dir)
    local Installer = Install()
    if not Installer.validate_zip(zip_path, "zenpm.koplugin") then
        logger.warn("package validation failed asset=", asset.name)
        os.remove(zip_path)
        return false, "Invalid ZenPM package."
    end
    local ok, step = Installer.install(zip_path, plugins_dir, "zenpm.koplugin", ".zenpm_install_stage",
        { allow_fresh = true })
    if not ok then
        logger.warn("install failed step=", step)
        return false, INSTALL_FAILURES[step] or "Could not unpack ZenPM."
    end
    logger.info("install completed asset=", asset.name)
    return true
end

local function restart_koreader()
    require("common/core/restart").request()
end

local function show_install_prompt(plugin)
    local ConfirmBox = require("ui/widget/confirmbox")
    local UIManager = require("ui/uimanager")
    local plugin_template = M.detect_assets()
    logger.info("install requested asset_template=", plugin_template)
    UIManager:show(ConfirmBox:new{
        text = _("Are you sure you want to install the ZenPM plugin?"),
        ok_text = _("Install"),
        ok_callback = function()
            local ZenScreen = require("common/ui/zen_screen")
            local Trapper = require("ui/trapper")
            local screen = ZenScreen:new{
                title = _("ZenPM"),
                subtitle = _("Downloading ZenPM") .. "...",
                button = false,
                dismissable = false,
            }
            UIManager:show(screen)
            UIManager:forceRePaint()
            UIManager:nextTick(function()
                Trapper:wrap(function()
                    local co = coroutine.running()
                    local timed_out = false
                    screen._on_button_action = function()
                        coroutine.resume(co, false)
                    end
                    screen:update{ button = _("Cancel") }
                    UIManager:forceRePaint()
                    local timeout_cb = function()
                        timed_out = true
                        coroutine.resume(co, false)
                    end
                    UIManager:scheduleIn(DOWNLOAD_TIMEOUT, timeout_cb)

                    logger.info("fetching latest ZenPM release")
                    local asset_prefix = M.asset_prefix(plugin_template)
                    local root = PLUGIN_ROOT or (plugin and plugin.path) or ""
                    local plugins_dir = root:match("^(.*)/[^/]+$") or root
                    local zip_path = plugins_dir .. "/.zenpm_download.zip"
                    os.remove(zip_path)
                    local completed, ok, err, asset = Trapper:dismissableRunInSubprocess(function()
                        local release, err = get_release()
                        if not release then return false, err end
                        local selected = release_asset(release, asset_prefix)
                        if not selected then return false end
                        local downloaded, download_err = download(selected, zip_path)
                        return downloaded, download_err, selected
                    end, screen)
                    UIManager:unschedule(timeout_cb)
                    screen._on_button_action = nil
                    if not completed then
                        os.remove(zip_path)
                        if timed_out then
                            screen:update{ subtitle = _("Timeout"), button = _("OK"), dismissable = true }
                        else
                            screen:onClose()
                        end
                        return
                    end
                    if not asset then
                        if err then
                            screen:update{ subtitle = err, button = _("OK"), dismissable = true }
                        else
                            logger.warn("no matching release asset prefix=", asset_prefix)
                            screen:update{ subtitle = _("No ZenPM package is available for this device."), button = _("OK"), dismissable = true }
                        end
                        return
                    end
                    logger.info("selected release asset=", asset.name)
                    if not ok then
                        os.remove(zip_path)
                        logger.warn("download failed: ", tostring(err))
                        screen:update{ subtitle = err or _("Could not install ZenPM."), button = _("OK"), dismissable = true }
                        return
                    end
                    logger.info("download verified asset=", asset.name)
                    screen:update{ subtitle = _("Installing ZenPM") .. "...", button = false }
                    UIManager:forceRePaint()
                    ok, err = install_asset(asset, plugins_dir, zip_path)
                    if not ok then
                        logger.warn("install failed: ", tostring(err))
                        screen:update{ subtitle = err or _("Could not install ZenPM."), button = _("OK"), dismissable = true }
                        return
                    end
                    local subtitle = _("ZenPM has been installed. Restart KOReader to use it.")
                        .. "\n\n" .. _("A launcher button has been added for ZenPM.")
                    screen:update{
                        subtitle = subtitle,
                        button = _("Restart now"),
                        later_button = _("Later"),
                        dismissable = true,
                    }
                    screen._on_button_action = restart_koreader
                end)
            end)
        end,
    })
end

function M.prompt_install(plugin)
    local ok_nm, NetworkMgr = pcall(require, "ui/network/manager")
    if ok_nm and NetworkMgr and not NetworkMgr:isWifiOn() then
        NetworkMgr:runWhenOnline(function() show_install_prompt(plugin) end)
    else
        show_install_prompt(plugin)
    end
end

function M.build_item(plugin)
    if require("pluginloader"):getPluginInstance("zenpm") then
        return {
            text = _("Open ZenPM"), zen_id = "open_zenpm",
            callback = function()
                require("common/ui/settings_transition").close()
                local UIManager = require("ui/uimanager")
                UIManager:nextTick(function()
                    UIManager:broadcastEvent(require("ui/event"):new("OpenZenPM"))
                end)
            end,
        }
    end
    local Device = require("device")
    if (Device.isAndroid and Device:isAndroid()) or not M.detect_assets() then return end
    return {
        text = _("Install ZenPM"),
        help_text = _("Download and install the Zen Package Manager for this device."),
        keep_menu_open = true,
        callback = function() M.prompt_install(plugin) end,
    }
end

return M
