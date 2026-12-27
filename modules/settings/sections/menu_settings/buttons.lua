-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Controls settings part: the button list, labels, limits and the built-in buttons' own rows.
return function(pctx, ctx)
    local _ = require("gettext")
    local T = require("ffi/util").template
    local Device = require("device")
    local UIManager = require("ui/uimanager")
    local icons = require("common/ui/icons/inline_icon_map")
    local IconItem = require("common/ui/icon_menu_item")
    local PluginActions = require("common/core/plugin_actions")
    local PluginScan = require("modules/interface/app_launcher/plugin_scan")
    local zen_utils = require("common/core/utils")
    local Destination = require("common/ui/library_destination")
    local Bluetooth = require("modules/interface/bluetooth/bluetooth")
    local State = require("common/core/state")
    local save_and_apply, config = ctx.save_and_apply, ctx.config

    local function save_and_apply_quick_settings() save_and_apply("quick_settings") end

    local function is_draft_button(cb)
        return type(cb) == "table" and type(cb._zen_draft_commit) == "function"
    end

    local function hasPlugin(name)
        local meta = type(config) == "table" and config._meta
        local installed = type(meta) == "table" and meta.installed_plugins
        return type(installed) ~= "table" or installed[name:lower()] == true
    end

    local function hasAnyPlugin(slots)
        for _i, slot in ipairs(slots) do
            if hasPlugin(slot) then return true end
        end
        return false
    end

    local filebrowser_slots = { "filebrowser", "FilebrowserPlus", "filebrowserplus" }

    local function getAutorotateLabel()
        local label = config.quick_settings.gyro_label
        return type(label) == "string" and label ~= "" and label or _("Autorotate")
    end

    local function getZenSettingsLabel()
        local label = config.quick_settings.zen_settings_label
        return type(label) == "string" and label ~= "" and label or _("Settings")
    end

    local function getLauncherLabel()
        local label = config.quick_settings.launcher_label
        return type(label) == "string" and label ~= "" and label or _("Launcher")
    end

    -- Picker name of a control's icon: its override, else the built-in default.
    local function getControlIcon(id)
        local icon = config.quick_settings[id .. "_icon"]
        if type(icon) ~= "string" or icon == "" then
            local controls = State.quick_settings
            icon = controls and controls.defaultIcon and controls.defaultIcon(id)
        end
        if type(icon) ~= "string" then return nil end
        -- Paths become picker names; plain names may contain dots (appbar.settings).
        return icon:find("/", 1, true) and icon:match("([^/]+)%.%w+$") or icon
    end

    local quick_button_items = {
        { key = "wifi",    text = _("Wi-Fi")       },
        { key = "bluetooth", text = _("Bluetooth"), detect = Bluetooth.isAvailable },
        { key = "night",   text = _("Night mode")  },
        { key = "frontlight", text = _("Frontlight"), detect = function() return Device:hasFrontlight() end },
        { key = "gyro", text = getAutorotateLabel(), detect = function() return Device:hasGSensor() end },
        { key = "zen",     text = _("Zen mode")    },
        { key = "lockdown",text = _("Lockdown")    },
        { key = "incognito", text = _("Incognito")  },
        { key = "pin_lock", text = _("PIN lock"), detect = require("modules/system/lockdown_mode/pin").supported },
        { key = "pin_next", text = _("PIN next lock"), detect = require("modules/system/lockdown_mode/pin").supported },
        { key = "rotate",  text = _("Rotate")      },
        { key = "usb",     text = _("USB")         },
        { key = "search",  text = _("File search") },
        { key = "restart", text = _("Restart")     },
        { key = "exit",    text = _("Exit")        },
        { key = "sleep",   text = _("Sleep")       },
        { key = "zen_settings", text = getZenSettingsLabel() },
        { key = "library_home", text = _("Home") },
        { key = "launcher", text = getLauncherLabel() },
        -- Optional: only shown when the plugin/feature is detected.
        { key = "quickrss",       text = _("QuickRSS"),        detect = function() return PluginScan.quickRSS() ~= nil end },
        { key = "cloud",          text = _("Cloud storage") },
        { key = "zlibrary",       text = _("Z-Library"),       detect = function() return hasPlugin("zlibrary") end },
        { key = "calibre",        text = _("Calibre"),         detect = function() return hasPlugin("calibre") end },
        { key = "calibre_search", text = _("Calibre Search"),  detect = function() return hasPlugin("calibre") end },
        { key = "notion",         text = _("Notion"),          detect = function() return hasPlugin("NotionSync") end },
        { key = "streak",         text = _("Streak"),          detect = function() return hasPlugin("readingstreak") end },
        { key = "opds",           text = _("OPDS"),            detect = function() return hasPlugin("opds") end },
        { key = "airplanemode",   text = _("Airplane mode"),   detect = function() return hasPlugin("airplanemode") end },
        { key = "localsend",      text = _("LocalSend"),       detect = function() return hasPlugin("localsend") end },
        { key = "tailscale",      text = _("Tailscale"),       detect = function() return hasPlugin("tailscale") end },
        { key = "zenfm",          text = _("ZenFM"),           detect = function() return hasPlugin("zenfm") end },
        { key = "zenpm",          text = _("ZenPM"),           detect = function() return hasPlugin("zenpm") end },
        { key = "filebrowser",    text = _("Filebrowser"),     detect = function() return hasAnyPlugin(filebrowser_slots) end },
        { key = "puzzle",         text = _("Slide Puzzle"),    detect = function() return hasPlugin("slidepuzzle") end },
        { key = "crossword",      text = _("Crossword"),       detect = function() return hasPlugin("crossword") end },
        { key = "connections",    text = _("Connections"),      detect = function() return hasPlugin("nytconnections") end },
        { key = "chess",          text = _("Chess"),            detect = function() return hasPlugin("kochess") end },
        { key = "casualchess",    text = _("Casual Chess"),     detect = function() return hasPlugin("casualkochess") end },
        { key = "stats_progress", text = _("Stats: Progress"), detect = function() return hasPlugin("statistics") end },
        { key = "stats_calendar", text = _("Stats: Calendar"), detect = function() return hasPlugin("statistics") end },
        { key = "battery_stats",  text = _("Battery Stats") },
        { key = "annotations",    text = _("Annotations") },
        { key = "kosync",         text = _("Sync") },
        { key = "screenshot",     text = _("Screenshot") },
    }

    -- Remove any button whose plugin/feature is not detected.
    do
        local filtered = {}
        for _i, item in ipairs(quick_button_items) do
            if not item.detect or item.detect() then
                filtered[#filtered + 1] = item
            end
        end
        quick_button_items = filtered
    end

    for _i, item in ipairs(PluginActions.list("controls")) do
        quick_button_items[#quick_button_items + 1] = { key = item.id, text = item.label }
    end

    table.sort(quick_button_items, function(a, b) return a.text < b.text end)

    local quick_button_label_by_id = {}
    for _i, quick_item in ipairs(quick_button_items) do
        quick_button_label_by_id[quick_item.key] = quick_item.text
    end
    local quick_button_custom_by_id = {}

    local quick_buttons_max = 9

    local rotate_action_options = {
        { key = "cycle", text = _("Cycle") },
        { key = "90",    text = _("90°")   },
        { key = "180",   text = _("180°")  },
        { key = "270",   text = _("270°")  },
    }

    local rotate_action_labels = {}
    for _i, item in ipairs(rotate_action_options) do
        rotate_action_labels[item.key] = item.text
    end

    local function getRotateAction()
        local action = config.quick_settings.rotate_action
        return rotate_action_labels[action] and action or "cycle"
    end

    local function getRotateActionLabel()
        return rotate_action_labels[getRotateAction()]
    end

    local function getScreenshotTimerSeconds()
        local seconds = tonumber(config.quick_settings.screenshot_timer_seconds) or 3
        return math.max(0, math.min(10, math.floor(seconds)))
    end

    -- only count buttons that are actually toggleable in the UI
    local quick_button_key_set = {}
    for _i, item in ipairs(quick_button_items) do
        quick_button_key_set[item.key] = true
    end

    -- Register custom buttons so they appear in arrange widget and count toward limit
    local ok_disp, Dispatcher = pcall(require, "dispatcher")
    if type(config.quick_settings.custom_buttons) == "table" then
        for _i, cb in ipairs(config.quick_settings.custom_buttons) do
            if type(cb.id) == "string" then
                quick_button_custom_by_id[cb.id] = cb
                local lbl
                if cb.label and cb.label ~= "" then
                    lbl = cb.label
                elseif cb.type == "plugin" then
                    lbl = cb.plugin_title
                elseif cb.type == "koreader_menu" then
                    lbl = cb.koreader_menu and cb.koreader_menu.title
                elseif cb.type == "folder" then
                    lbl = Destination.folderLabel(cb.folder)
                elseif cb.type == "tag" then
                    lbl = cb.tag
                elseif ok_disp and cb.action and next(cb.action) then
                    lbl = zen_utils.stripZenPrefix(Dispatcher:menuTextFunc(cb.action))
                end
                quick_button_label_by_id[cb.id] = lbl or _("Custom")
                quick_button_key_set[cb.id] = true
            end
        end
    end

    local function countEnabledButtons()
        local count = 0
        for _i, id in ipairs(config.quick_settings.button_order) do
            if config.quick_settings.show_buttons[id] == true and quick_button_key_set[id] then
                count = count + 1
            end
        end
        return count
    end

    local function buildRotateButtonSubItems()
        local items = {}
        for _i, item in ipairs(rotate_action_options) do
            local key = item.key
            table.insert(items, {
                text = item.text,
                radio = true,
                checked_func = function()
                    return getRotateAction() == key
                end,
                callback = function()
                    config.quick_settings.rotate_action = key
                    save_and_apply_quick_settings()
                end,
            })
        end
        local directions = {
            { key = "cw", text = _("Clockwise") },
            { key = "ccw", text = _("Counter-clockwise") },
        }
        local function getDirection()
            return config.quick_settings.rotate_direction == "ccw" and "ccw" or "cw"
        end
        table.insert(items, {
            text_func = function()
                return T(_("Cycle direction: %1"), directions[getDirection() == "ccw" and 2 or 1].text)
            end,
            sub_item_table_func = function()
                local sub = {}
                for i, dir in ipairs(directions) do
                    sub[i] = {
                        text = dir.text,
                        radio = true,
                        checked_func = function() return getDirection() == dir.key end,
                        callback = function()
                            config.quick_settings.rotate_direction = dir.key
                            save_and_apply_quick_settings()
                        end,
                    }
                end
                return sub
            end,
        })
        return items
    end

    local function buildTailscaleButtonSubItems()
        return {{
            text = _("Toggle Wi-Fi with Tailscale"),
            checked_func = function()
                return config.quick_settings.tailscale_toggle_wifi == true
            end,
            callback = function()
                config.quick_settings.tailscale_toggle_wifi =
                    config.quick_settings.tailscale_toggle_wifi ~= true
                save_and_apply_quick_settings()
            end,
        }}
    end

    local function buildScreenshotButtonSubItems()
        return {
            {
                text_func = function()
                    return T(_("Timer: %1 s"), getScreenshotTimerSeconds())
                end,
                keep_menu_open = true,
                callback = function(touch_menu)
                    local SpinWidget = require("ui/widget/spinwidget")
                    UIManager:show(SpinWidget:new{
                        title_text = _("Screenshot timer"),
                        value = getScreenshotTimerSeconds(),
                        value_min = 0,
                        value_max = 10,
                        default_value = 3,
                        callback = function(spin)
                            config.quick_settings.screenshot_timer_seconds = spin.value
                            save_and_apply_quick_settings()
                            if touch_menu and touch_menu.updateItems then touch_menu:updateItems() end
                        end,
                    })
                end,
            },
        }
    end

    local function ensureButtonOrder(id)
        for _i, ordered_id in ipairs(config.quick_settings.button_order) do
            if ordered_id == id then return end
        end
        table.insert(config.quick_settings.button_order, id)
    end

    local function toggleQuickButton(id)
        if config.quick_settings.show_buttons[id] == true then
            config.quick_settings.show_buttons[id] = false
        else
            if countEnabledButtons() >= quick_buttons_max then
                local InfoMessage = require("ui/widget/infomessage")
                UIManager:show(InfoMessage:new{
                    text = _("Maximum 9 buttons allowed"),
                })
                return false
            end
            ensureButtonOrder(id)
            config.quick_settings.show_buttons[id] = true
        end
        save_and_apply_quick_settings()
        return true
    end

    -- Buttons that stand in for a top menu tab: showing one in Controls removes the tab (utils.controlReplacesMenuTab).
    local tab_buttons = {
        library_home = { text = _("Show Home in Controls"), icon = icons.settings_home },
        launcher = { text = _("Show Launcher in Controls"), icon = icons.settings_launcher },
        zen_settings = { text = _("Show Zen Settings in Controls"), icon = icons.settings },
    }
    local function tabButtonToggle(id)
        return IconItem.decorate({
            text = tab_buttons[id].text, zen_id = "show_in_controls",
            help_text = _("Turning this on removes its tab from the top menu."),
            checked_func = function() return config.quick_settings.show_buttons[id] == true end,
            callback = function(touch_menu)
                toggleQuickButton(id)
                if touch_menu and touch_menu.updateItems then touch_menu:updateItems(1) end
            end,
        }, tab_buttons[id].icon)
    end

    pctx.save_and_apply_quick_settings, pctx.is_draft_button = save_and_apply_quick_settings, is_draft_button
    pctx.getAutorotateLabel, pctx.getZenSettingsLabel = getAutorotateLabel, getZenSettingsLabel
    pctx.getLauncherLabel, pctx.getControlIcon = getLauncherLabel, getControlIcon
    pctx.quick_button_items, pctx.quick_button_label_by_id = quick_button_items, quick_button_label_by_id
    pctx.quick_button_custom_by_id, pctx.quick_buttons_max = quick_button_custom_by_id, quick_buttons_max
    pctx.getRotateActionLabel, pctx.getScreenshotTimerSeconds = getRotateActionLabel, getScreenshotTimerSeconds
    pctx.quick_button_key_set, pctx.ok_disp, pctx.Dispatcher = quick_button_key_set, ok_disp, Dispatcher
    pctx.countEnabledButtons, pctx.buildRotateButtonSubItems = countEnabledButtons, buildRotateButtonSubItems
    pctx.buildTailscaleButtonSubItems = buildTailscaleButtonSubItems
    pctx.buildScreenshotButtonSubItems, pctx.ensureButtonOrder = buildScreenshotButtonSubItems, ensureButtonOrder
    pctx.toggleQuickButton, pctx.tab_buttons, pctx.tabButtonToggle = toggleQuickButton, tab_buttons, tabButtonToggle
end
