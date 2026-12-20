-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

---@param zen_plugin ZenPlugin
local function apply_status_bar(zen_plugin)
    -- Custom status bar for the KOReader File Manager title row.

    local Bluetooth = require("modules/interface/bluetooth/bluetooth")
    local SharedState = require("common/core/shared_state")
    local clock_timer = require("common/core/clock_timer")

    if not zen_plugin or type(zen_plugin.config) ~= "table" then
        return
    end

    local function is_enabled()
        return true
    end

    -- Shared with the parts: each builder reads what it needs and adds what it defines.
    local ctx = { plugin = zen_plugin, is_enabled = is_enabled }
    require("modules/library/status_bar/config")(ctx)

    local config = ctx.loadConfig()
    -- Prime Bluetooth state (LIPC/shell on Kindle) only when the item is shown.
    for _i, order in ipairs({ config.left_order, config.center_order, config.right_order }) do
        if type(order) == "table" and require("util").arrayContains(order, "bluetooth") then
            Bluetooth.getState(zen_plugin.ui)
            break
        end
    end
    ctx.config = config
    require("modules/library/status_bar/items")(ctx)
    require("modules/library/status_bar/title_row")(ctx)
    require("modules/library/status_bar/embedded_row")(ctx)
    local buildStatusRow = ctx.buildStatusRow

    rawset(_G, "__ZENOS_BUILD_STATUS_ROW", function(width, opts)
        opts = opts or {}
        if opts.show_bottom_border == nil then
            opts.show_bottom_border = config.show_bottom_border ~= false
        end
        return buildStatusRow(width, opts)
    end)

    -- Shared with other features through SharedState, per plugin instance.
    if type(zen_plugin) == "table" then
        local status_bar_api = {
            createStatusRow = ctx.createStatusRow,
            createStatusRowCustomBack = ctx.createStatusRowCustomBack,
            buildStatusRow = buildStatusRow,
            statusRowRefreshRegions = ctx.statusRowRefreshRegions,
            schedulePanelRefresh = ctx.schedulePanelRefresh,
            cancelPanelRefresh = ctx.cancelPanelRefresh,
            repaintTitleBar = ctx.repaintTitleBar,
            clockTimer = clock_timer,
        }
        local function register_status_bar_api(plugin)
            SharedState.register(plugin or zen_plugin, status_bar_api)
        end
        SharedState.registerLoader({
            "createStatusRow",
            "createStatusRowCustomBack",
            "buildStatusRow",
            "statusRowRefreshRegions",
            "schedulePanelRefresh",
            "cancelPanelRefresh",
            "repaintTitleBar",
            "clockTimer",
        }, register_status_bar_api)
        register_status_bar_api(zen_plugin)
    end

    require("modules/library/status_bar/refresh")(ctx)
end


return { apply = apply_status_bar }
