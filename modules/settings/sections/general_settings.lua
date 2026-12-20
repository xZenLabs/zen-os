-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

local _ = require("gettext")
local NetworkMgr = require("ui/network/manager")
local Bluetooth = require("modules/interface/bluetooth/bluetooth")
local Device = require("device")
local Event = require("ui/event")
local UIManager = require("ui/uimanager")
local advanced_section = require("modules/settings/sections/advanced_settings")
local updates_section = require("modules/settings/sections/updates_settings")
local icons = require("common/ui/icons/inline_icon_map")
local IconItem = require("common/ui/icon_menu_item")

local PARTS = "modules/settings/sections/general_settings/"

local M = {}

function M.build(ctx)
    local plugin = ctx.plugin
    local items = {
        IconItem.decorate({
            text = _("Wi-Fi"), zen_id = "wifi",
            checked_func = function()
                return NetworkMgr:isWifiOn()
            end,
            checkmark_callback = function(touch_menu)
                local refresh = function()
                    touch_menu:updateItems()
                    if touch_menu._zen_status_refresh then touch_menu:_zen_status_refresh() end
                end
                require("modules/interface/network/switcher").toggleWifi({
                    updateItems = refresh,
                }, refresh, true, plugin)
            end,
            _zen_settings_submenu = true,
            callback = function()
                require("modules/interface/network/switcher").open(nil, true, plugin)
            end,
            keep_menu_open = true,
        }, icons.wifi_on),
    }

    if Bluetooth.isAvailable() then
        table.insert(items, IconItem.decorate({
            text = _("Bluetooth"), zen_id = "bluetooth",
            checked_func = function()
                local state = Bluetooth.getCachedState()
                if state ~= nil then return state end
                return Bluetooth.isEnabled()
            end,
            checkmark_callback = function(touch_menu)
                Bluetooth.toggle(function(success, reason)
                    if success then
                        UIManager:broadcastEvent(Event:new("BluetoothStateChanged"))
                    else
                        local InfoMessage = require("ui/widget/infomessage")
                        UIManager:show(InfoMessage:new{ text = reason or _("Could not change Bluetooth power.") })
                    end
                    touch_menu:updateItems()
                    if touch_menu._zen_status_refresh then touch_menu:_zen_status_refresh() end
                end)
            end,
            _zen_settings_submenu = true,
            callback = function()
                require("modules/interface/bluetooth/switcher").open(nil, true, plugin)
            end,
            keep_menu_open = true,
        }, icons.bluetooth_on))
    elseif Device.isAndroid and Device:isAndroid() and require("common/device/hid_keys").supported() then
        -- Android pairs remotes itself and tells no device apart: one list of mappings for them all.
        table.insert(items, IconItem.decorate({
            text = _("Map buttons"),
            _zen_settings_submenu = true,
            callback = function()
                require("modules/interface/bluetooth/keys").show({
                    address = "android", name = _("Map buttons"), prompt = _("Press a button…"),
                }, plugin)
            end,
            keep_menu_open = true,
        }, icons.bluetooth_on))
    end

    table.insert(items, require(PARTS .. "schedules")(ctx))
    table.insert(items, require(PARTS .. "sleep")(ctx))
    if ctx.config.pin and require("modules/system/lockdown_mode/pin").supported() then
        table.insert(items, require(PARTS .. "pin")(ctx))
    end

    table.insert(items, IconItem.decorate({
        text = _("Battery"), zen_id = "battery",
        _zen_settings_submenu = true,
        callback = function()
            require("modules/settings/battery_stats_menu").open(plugin)
        end,
        keep_menu_open = true,
    }, icons.battery))

    local language_setting = require("ui/language"):getLangMenuTable()
    table.insert(items, IconItem.decorate({
        text = language_setting.text, zen_id = "language",
        sub_item_table = language_setting.sub_item_table,
    }, icons.language))
    local time_item = IconItem.decorate(require("ui/elements/common_settings_menu_table").time, icons.tbr)
    time_item.zen_id = "time"
    table.insert(items, time_item)

    table.insert(items, IconItem.decorate({
        text = _("Advanced"), zen_id = "advanced",
        sub_item_table = advanced_section.build(ctx),
    }, icons.settings_advanced))
    table.insert(items, IconItem.decorate({
        text = _("Updates"), zen_id = "updates",
        sub_item_table = updates_section.build(ctx),
    }, icons.upgrade))

    return items
end

return M
