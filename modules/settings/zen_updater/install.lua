-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Updater part: download, verify and swap in a release, then restart.
---@param ctx table
return function(ctx)
    local _ = require("gettext")
    local M, logger, Install = ctx.M, ctx.logger, ctx.Install
    local CURRENT_PLUGIN_NAME, is_valid_asset_url = ctx.CURRENT_PLUGIN_NAME, ctx.is_valid_asset_url
    local retrying, network_failure_text = ctx.retrying, ctx.network_failure_text
    local dismissable_or_in_process, clear_update_state = ctx.dismissable_or_in_process, ctx.clear_update_state
    local load_updater_config, save_updater_config = ctx.load_updater_config, ctx.save_updater_config
    local DOWNLOAD_ATTEMPTS = 3
    local INSTALL_TIMEOUT = 120 -- max seconds for download + apply
    local UP_KEY_JUST_UPDATED = "just_updated_version"

    --- End a busy ZenScreen on a message the user dismisses.
    local function show_result(screen, subtitle)
        screen._on_button_action = nil
        screen:update{ subtitle = subtitle, button = _("OK"), dismissable = true }
    end

    -- One user-facing line per install step that can fail (common/core/package_install).
    local function install_failure(step)
        return ({
            restore = _("Update failed: could not restore previous plugin backup."),
            stage = _("Update failed: could not prepare staging area."),
            unpack = _("Update failed: could not unpack update package."),
            staged = _("Update failed: staged plugin validation failed."),
            active = _("Update failed: active plugin folder not found."),
            backup = _("Update failed: could not create backup."),
            activate = _("Update failed: could not activate new version."),
            invalid = _("Update failed: new version is invalid."),
            rollback = _("Update failed and rollback failed."),
        })[step]
    end

    local function plugins_dir_writable(plugins_dir)
        local probe = plugins_dir .. "/.zenos_update_write_probe"
        local file = io.open(probe, "wb")
        if not file then
            logger.warn("plugins dir write probe open failed path=", probe)
            return false
        end
        file:write("ok")
        file:close()
        os.remove(probe)
        return true
    end

    --- Download, unpack, and reboot using an existing ZenScreen for all UI feedback.
    --- Installs the release selected by the latest live check: refresh it first.
    local function _do_install(screen, plugin_root, plugins_dir)
        local UIManager = require("ui/uimanager")
        local Trapper   = require("ui/trapper")
        -- Bound now: after the swap the new tree may not have them.
        local restart   = require("common/core/restart")
        local Installer = Install()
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
        if not Installer.is_sha256(M._latest_sha256) then
            return fail_with(_("Update failed: missing checksum."))
        end

        local zip_path = plugins_dir .. "/zenos_update.zip"
        local plugin_name = plugin_root:match("([^/]+)$") or CURRENT_PLUGIN_NAME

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
                    return Installer.download(M._dl_url, zip_path, M._latest_sha256, is_valid_asset_url)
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

            -- Preflight checks before touching the active plugin folder.
            if not plugins_dir_writable(plugins_dir) then
                os.remove(zip_path)
                fail_with(_("Update failed: plugin directory is not writable."))
                return
            end

            local zip_ok, zip_reason = Installer.validate_zip(zip_path, plugin_name)
            if not zip_ok then
                os.remove(zip_path)
                if zip_reason == "zip list failed" then
                    fail_with(_("Update failed: corrupted update package."))
                else
                    logger.warn("rejected update zip layout:", tostring(zip_reason))
                    fail_with(_("Update failed: invalid package layout."))
                end
                return
            end

            screen:update{ subtitle = _("Installing") .. "...", button = false }
            UIManager:forceRePaint()

            local installed, step = Installer.install(zip_path, plugins_dir, plugin_name, ".zenos_update_stage")
            if not installed then return fail_with(install_failure(step)) end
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

    ctx.show_result, ctx.do_install = show_result, _do_install
end
