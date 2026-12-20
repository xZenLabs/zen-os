-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Status bar defaults and the config load that migrates the legacy show/order layout.
return function(ctx)
    local utils = require("common/core/utils")
    local status_bar_registry = require("common/ui/status_bar_registry")
    local zen_plugin = ctx.plugin

    -- Separator values (bar-specific spacing; labels live in common/core/constants.lua)
    local SEP_VALUES = {
        dot             = "  \xC2\xB7  ",
        bar             = "  |  ",
        dash            = "  -  ",
        bullet          = "  \xE2\x80\xA2  ",
        space           = "   ",
        ["small-space"] = " ",
        none            = "",
    }

    local function getRegistryFetcher(key)
        local entry = status_bar_registry.get(key)
        return type(entry) == "table" and entry.fetch or nil
    end

    local config_default = {
        custom_text = "",  -- shown by the "custom_text" item; empty = device model name
        separator_key = "dot",
        custom_separator = "  ",
        left_order   = { "time" },
        center_order = {},
        right_order  = { "bluetooth", "wifi", "battery" },
        date_format = "short",
        show_bottom_border = true,
        colored = false,
        bold_text = false,
        wifi_hide_when_off = false,
        battery_hide_percent = false,
        hide_browser_bar = true,
    }
    local logger = require("common/core/zen_logger").new("status_bar")

    local function _serializeOrder(t)
        if type(t) ~= "table" then return tostring(t) end
        return "{" .. table.concat(t, ", ") .. "}"
    end

    local function loadConfig()
        local config = zen_plugin.config.status_bar or {}
        logger.dbg("loadConfig raw: left_order=",
            _serializeOrder(config.left_order),
            "center_order=", _serializeOrder(config.center_order),
            "right_order=",  _serializeOrder(config.right_order))
        -- Migration: convert old show/order/show_time format to left_order/right_order
        if config.left_order == nil and config.right_order == nil then
            logger.info("migrating legacy status bar config to left/center/right order")
            local old_order = type(config.order) == "table" and config.order
                              or { "wifi", "disk", "ram", "frontlight", "battery" }
            local old_show  = type(config.show) == "table" and config.show or {}
            local migrated_right = {}
            for _i, key in ipairs(old_order) do
                if old_show[key] ~= false then
                    table.insert(migrated_right, key)
                end
            end
            if config.show_time ~= false then
                local tpos = config.time_position or "center"
                if tpos == "right" then
                    config.left_order   = {}
                    config.center_order = {}
                    table.insert(migrated_right, 1, "time")
                    config.right_order  = migrated_right
                elseif tpos == "center" then
                    config.left_order   = {}
                    config.center_order = { "time" }
                    config.right_order  = migrated_right
                else
                    config.left_order   = { "time" }
                    config.center_order = {}
                    config.right_order  = migrated_right
                end
            else
                config.left_order   = {}
                config.center_order = {}
                config.right_order  = migrated_right
            end
        end
        for k, v in pairs(config_default) do
            if config[k] == nil then
                logger.dbg("merging default for nil key:", k,
                    "->", type(v) == "table" and _serializeOrder(v) or tostring(v))
                config[k] = utils.deepcopy(v)
            end
        end
        logger.dbg("post-defaults: left_order=",
            _serializeOrder(config.left_order),
            "center_order=", _serializeOrder(config.center_order),
            "right_order=",  _serializeOrder(config.right_order))
        -- Preserve dormant external keys: their plugins may register after ZenOS.
        local seen = {}
        local function clean_order(list, side_name)
            local out = {}
            for _i, v in ipairs(type(list) == "table" and list or {}) do
                if type(v) ~= "string" or v == "" then
                    logger.warn("dropping invalid item on", side_name, ":", tostring(v))
                elseif seen[v] then
                    logger.warn("dropping duplicate item across sides:", tostring(v), "on", side_name)
                else
                    seen[v] = true
                    table.insert(out, v)
                end
            end
            return out
        end
        config.left_order   = clean_order(config.left_order, "left_order")
        config.center_order = clean_order(config.center_order, "center_order")
        config.right_order  = clean_order(config.right_order, "right_order")
        logger.dbg("final: left_order=",
            _serializeOrder(config.left_order),
            "center_order=", _serializeOrder(config.center_order),
            "right_order=",  _serializeOrder(config.right_order))
        zen_plugin.config.status_bar = config
        return config
    end

    ctx.SEP_VALUES, ctx.getRegistryFetcher, ctx.logger = SEP_VALUES, getRegistryFetcher, logger
    ctx.serializeOrder, ctx.loadConfig = _serializeOrder, loadConfig
end
