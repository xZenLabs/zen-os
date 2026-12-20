-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Updater part: the persisted updater config and in-memory release state.
---@param ctx table
return function(ctx)
    local ConfigManager = require("config/manager")
    local M = ctx.M
    local UP_KEY_TIME, UP_KEY_AVAIL = ctx.UP_KEY_TIME, ctx.UP_KEY_AVAIL
    local UP_KEY_CHANNEL, UP_KEY_AUTO = ctx.UP_KEY_CHANNEL, ctx.UP_KEY_AUTO
    local CHECK_INTERVAL = 24 * 3600 -- seconds between automatic checks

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

    ctx.load_updater_config, ctx.save_updater_config = load_updater_config, save_updater_config
    ctx.clear_release_details, ctx.reset_release_state = clear_release_details, reset_release_state
    ctx.clear_persisted_release_state, ctx.is_check_due = clear_persisted_release_state, is_check_due
    ctx.get_channel, ctx.is_auto_check_enabled = get_channel, is_auto_check_enabled
    ctx.persist_state, ctx.clear_update_state = persist_state, clear_update_state
end
