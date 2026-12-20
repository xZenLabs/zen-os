-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- What the buttons share: rotation, Wi-Fi state, panel refresh polling, the screenshot timer, icon lookup.
return function(ctx)
    local Device = require("device")
    local Event = require("ui/event")
    local NetworkMgr = require("ui/network/manager")
    local UIManager = require("ui/uimanager")
    local icon_utils = require("common/ui/icons/icon_utils")
    local _ = require("gettext")
    local Screen = Device.screen
    local zen_plugin, config, _icons_dir = ctx.plugin, ctx.config, ctx.icons_dir

    local function isFileManagerMenu(touch_menu)
        local ok_fm, FileManager = pcall(require, "apps/filemanager/filemanager")
        local fm = ok_fm and FileManager and FileManager.instance
        return fm and fm.menu and touch_menu
            and touch_menu.show_parent == fm.menu.menu_container
    end

    local function setRotationMode(touch_menu, mode)
        if isFileManagerMenu(touch_menu) then
            G_reader_settings:saveSetting("fm_rotation_mode", mode)
        end
        if touch_menu and touch_menu.closeMenu then
            touch_menu:closeMenu()
        end
        UIManager:broadcastEvent(Event:new("SetRotationMode", mode))
    end

    local function toggleRotationTarget(target_mode)
        if Screen:getRotationMode() == target_mode then
            return Screen.DEVICE_ROTATED_UPRIGHT
        end
        return target_mode
    end

    local function cyclesCounterClockwise()
        return config.rotate_direction == "ccw"
    end

    -- Modes 0-3 run clockwise.
    local function nextCycleRotationMode()
        return (Screen:getRotationMode() + (cyclesCounterClockwise() and 3 or 1)) % 4
    end

    local rotate_directions = {
        { id = "cw", text = _("Clockwise") },
        { id = "ccw", text = _("Counter-clockwise") },
    }

    -- Arrow matches KOReader's rotation labels: 90° turns clockwise, 270° counter-clockwise.
    local function rotateIcon()
        local action = config.rotate_action
        local ccw = action == "270" or (action ~= "90" and action ~= "180" and cyclesCounterClockwise())
        return ccw and "quick_rotate_ccw" or "quick_rotate"
    end

    -- Rotate actions in menu order; a fixed angle toggles back to upright.
    local rotate_actions = {
        { id = "cycle", text = _("Cycle") },
        { id = "90", text = _("90°"), mode = Screen.DEVICE_ROTATED_CLOCKWISE },
        { id = "180", text = _("180°"), mode = Screen.DEVICE_ROTATED_UPSIDE_DOWN },
        { id = "270", text = _("270°"), mode = Screen.DEVICE_ROTATED_COUNTER_CLOCKWISE },
    }

    local function rotate(touch_menu, id)
        for _i, action in ipairs(rotate_actions) do
            if action.id == id and action.mode then
                return setRotationMode(touch_menu, toggleRotationTarget(action.mode))
            end
        end
        setRotationMode(touch_menu, nextCycleRotationMode())
    end

    local function showUnavailable()
        local InfoMessage = require("ui/widget/infomessage")
        UIManager:show(InfoMessage:new{ text = _("Quick settings button is unavailable") })
    end

    local function getScreenshotTimerSeconds()
        local seconds = tonumber(config.screenshot_timer_seconds) or 3
        return math.max(0, math.min(10, math.floor(seconds)))
    end

    local function showScreenshotTimerDialog(touch_menu)
        local SpinWidget = require("ui/widget/spinwidget")
        UIManager:show(SpinWidget:new{
            title_text = _("Screenshot timer"),
            value = getScreenshotTimerSeconds(),
            value_min = 0,
            value_max = 10,
            default_value = 3,
            callback = function(spin)
                config.screenshot_timer_seconds = spin.value
                zen_plugin:saveConfig()
                if touch_menu and touch_menu.updateItems then touch_menu:updateItems(1) end
            end,
        })
    end

    local function refreshQuickSettings(touch_menu)
        if touch_menu and touch_menu.item_table and touch_menu.item_table.panel then
            touch_menu:updateItems(1)
        end
    end

    local function isWifiConnected()
        return NetworkMgr:isWifiOn()
            and (type(NetworkMgr.isConnected) ~= "function" or NetworkMgr:isConnected())
    end

    local function getWifiName()
        if not isWifiConnected()
                or NetworkMgr.isWifiChanging and NetworkMgr:isWifiChanging() then return end
        local ssid = NetworkMgr.lease_ssid
        if type(ssid) == "string" and ssid ~= "" then return ssid end
        local network = NetworkMgr.getCurrentNetwork and NetworkMgr:getCurrentNetwork()
        if network and type(network.ssid) == "string" and network.ssid ~= "" then return network.ssid end
    end

    -- Refreshes now, then again once pending() clears. One poll chain per menu and key.
    local POLL_DELAY, POLL_TRIES = 2, 23
    local function refreshWhilePending(touch_menu, key, pending)
        local function panel_open()
            return touch_menu._zen_panel_refs and touch_menu.item_table and touch_menu.item_table.panel
        end
        if not (touch_menu and panel_open()) then return end
        if touch_menu[key] then UIManager:unschedule(touch_menu[key]) end
        touch_menu[key] = nil
        refreshQuickSettings(touch_menu)
        local remaining = POLL_TRIES
        local function poll()
            touch_menu[key] = nil
            if not panel_open() then return end
            remaining = remaining - 1
            if remaining > 0 and pending() then
                touch_menu[key] = poll
                UIManager:scheduleIn(POLL_DELAY, poll)
                return
            end
            refreshQuickSettings(touch_menu)
        end
        if pending() then
            touch_menu[key] = poll
            UIManager:scheduleIn(POLL_DELAY, poll)
        end
    end

    -- Waits for the SSID; Network* events refresh the panel in between.
    local function refreshWifiQuickSettings(touch_menu)
        refreshWhilePending(touch_menu, "_zen_wifi_poll", function()
            return NetworkMgr:isWifiOn() and not getWifiName()
        end)
    end

    local function isWifiDimmed()
        return NetworkMgr.isWifiChanging and NetworkMgr:isWifiChanging()
            or not isWifiConnected()
            and (NetworkMgr:isWifiOn() or NetworkMgr.pending_connection or NetworkMgr.pending_connectivity_check)
    end

    -- Picker-list hits are memoized: the fallback lists four icon dirs on every panel build.
    local picker_icon_cache = {}
    local function resolveConfiguredIcon(name, fallback)
        if type(name) == "string" and name:sub(1, 1) == "/" then return name end
        local path = icon_utils.resolveIcon(_icons_dir, name)
        if path then return path end
        if type(name) == "string" and picker_icon_cache[name] == nil then
            picker_icon_cache[name] = false
            for _i, item in ipairs(icon_utils.getIconPickerList()) do
                if item.name == name then picker_icon_cache[name] = item.file; break end
            end
        end
        return type(name) == "string" and picker_icon_cache[name]
            or icon_utils.resolveLocalIcon(_icons_dir, fallback)
    end

    ctx.rotate_actions, ctx.rotate = rotate_actions, rotate
    ctx.rotate_directions, ctx.cyclesCounterClockwise, ctx.rotateIcon = rotate_directions, cyclesCounterClockwise, rotateIcon
    ctx.showUnavailable, ctx.refreshQuickSettings, ctx.refreshWhilePending = showUnavailable, refreshQuickSettings, refreshWhilePending
    ctx.getScreenshotTimerSeconds, ctx.showScreenshotTimerDialog = getScreenshotTimerSeconds, showScreenshotTimerDialog
    ctx.isWifiConnected, ctx.getWifiName, ctx.isWifiDimmed = isWifiConnected, getWifiName, isWifiDimmed
    ctx.refreshWifiQuickSettings, ctx.resolveConfiguredIcon = refreshWifiQuickSettings, resolveConfiguredIcon
end
