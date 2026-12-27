-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

local Features = require("common/core/features")
local State = require("common/core/state")
---@param zen_plugin ZenPlugin
local function apply_quick_settings(zen_plugin)
    -- Quick settings tab (Wi-Fi, action buttons, sliders) for FileManager and Reader, with optional buttons for
    -- NotionSync (CezaryPukownik/notionsync.koplugin), Reading Streak (advokatb/readingstreak.koplugin) and OPDS.

    local ffiUtil = require("ffi/util")
    local T = ffiUtil.template
    local UIManager = require("ui/uimanager")
    local icon_utils = require("common/ui/icons/icon_utils")
    local Bluetooth = require("modules/interface/bluetooth/bluetooth")
    local PluginActions = require("common/core/plugin_actions")
    local _ = require("gettext")

    if not zen_plugin or type(zen_plugin.config) ~= "table" then
        return
    end
    require("modules/interface/touch_menu/panel").install(zen_plugin)

    local _icons_dir = icon_utils.pluginDir()

    local function is_enabled()
        return Features.enabled(zen_plugin, "quick_settings")
    end

    local function getQuickSettingsTabIndex(touch_menu)
        local tab_table = touch_menu and touch_menu.tab_item_table
        if type(tab_table) ~= "table" then return 1 end
        for i, tab in ipairs(tab_table) do
            if tab.id == "quicksettings" then
                return i
            end
        end
        return 1
    end

    local function getLauncherTabIndex(touch_menu)
        for i, tab in ipairs((touch_menu and touch_menu.tab_item_table) or {}) do
            if tab.id == "app_launcher" then return i end
        end
    end

    local function launcher_opens_first()
        local features = zen_plugin.config and zen_plugin.config.features
        if type(features) ~= "table" or features.app_launcher ~= true then return false end
        return require("modules/interface/app_launcher/model").ensure().open_first == true
    end

    local QuickSettingsConfig = require("modules/interface/quick_settings/config")
    local config, config_default = QuickSettingsConfig.load(zen_plugin)
    -- Shared with the parts: each builder reads what it needs and adds what it defines.
    local ctx = {
        plugin = zen_plugin, config = config, config_default = config_default, icons_dir = _icons_dir,
        filebrowser_slots = QuickSettingsConfig.filebrowser_slots,
    }
    require("modules/interface/quick_settings/actions")(ctx)
    require("modules/interface/quick_settings/plugins")(ctx)
    local button_defs = require("modules/interface/quick_settings/buttons")(ctx)
    ctx.button_defs = button_defs
    require("modules/interface/quick_settings/custom_buttons")(ctx)
    local default_icons, install_custom_button_defs = ctx.default_icons, ctx.install_custom_button_defs
    local reset_custom_button_defs, refreshQuickSettings = ctx.reset_custom_button_defs, ctx.refreshQuickSettings
    local rotate_actions, showUnavailable, isCallable = ctx.rotate_actions, ctx.showUnavailable, ctx.isCallable
    local getScreenshotTimerSeconds, showScreenshotTimerDialog = ctx.getScreenshotTimerSeconds, ctx.showScreenshotTimerDialog
    local getCandidatePlugin, zenfm_plugin = ctx.getCandidatePlugin, ctx.zenfm_plugin

    -- `surface` also finds the buttons other plugins offer there.
    local function find_def(id, surface)
        install_custom_button_defs()
        return button_defs[id] or PluginActions.def(id, surface)
    end

    local function quick_setting_items(surface)
        install_custom_button_defs()
        local items = {}
        for id, def in pairs(button_defs) do
            if not def.visible_func or def.visible_func() then
                local label = def.label
                items[#items + 1] = { id = id, text = label, label = label, icon = def.icon }
            end
        end
        for _i, item in ipairs(surface and PluginActions.list(surface) or {}) do items[#items + 1] = item end
        table.sort(items, function(a, b)
            return ffiUtil.strcoll(a.label or "", b.label or "")
        end)
        return items
    end

    local function normalize_zenfm_settings(items)
        for _i, item in ipairs(type(items) == "table" and items or {}) do
            if type(item.checked_func) == "function"
                    and type(item.checkmark_callback) == "function"
                    and type(item.callback) == "function"
                    and item.sub_item_table == nil
                    and item.sub_item_table_func == nil then
                local open_callback = item.callback
                item.callback = item.checkmark_callback
                item.checkmark_callback = nil
                item.sub_item_table_func = function(touch_menu)
                    open_callback(touch_menu)
                    return {}
                end
            end
        end
        return items
    end

    local function quick_setting_config_items(id)
        if id == "rotate" then
            local items = {}
            for _i, option in ipairs(rotate_actions) do
                items[#items + 1] = {
                    text = option.text,
                    radio = true,
                    checked_func = function()
                        return config.rotate_action == option.id
                    end,
                    callback = function()
                        config.rotate_action = option.id
                        zen_plugin:saveConfig()
                    end,
                }
            end
            local directions, ccw = ctx.rotate_directions, ctx.cyclesCounterClockwise
            items[#items + 1] = {
                text_func = function()
                    return T(_("Cycle direction: %1"), directions[ccw() and 2 or 1].text)
                end,
                sub_item_table_func = function()
                    local sub = {}
                    for i, dir in ipairs(directions) do
                        sub[i] = {
                            text = dir.text,
                            radio = true,
                            checked_func = function() return (ccw() and "ccw" or "cw") == dir.id end,
                            callback = function()
                                config.rotate_direction = dir.id
                                zen_plugin:saveConfig()
                            end,
                        }
                    end
                    return sub
                end,
            }
            return items
        end
        if id == "screenshot" then
            return {{
                text_func = function()
                    return T(_("Timer: %1 s"), getScreenshotTimerSeconds())
                end,
                keep_menu_open = true,
                callback = showScreenshotTimerDialog,
            }}
        end
        if id == "incognito" then
            return require("modules/system/incognito_mode").timeoutMenuItems(zen_plugin)
        end
        if id == "tailscale" then
            return {{
                text = _("Toggle Wi-Fi with Tailscale"),
                checked_func = function() return config.tailscale_toggle_wifi == true end,
                callback = function()
                    config.tailscale_toggle_wifi = config.tailscale_toggle_wifi ~= true
                    zen_plugin:saveConfig()
                end,
            }}
        end
        if id == "zenfm" then
            local plugin = getCandidatePlugin(zenfm_plugin)
            if not (plugin and isCallable(plugin.settings_menu)) then return {} end
            local ok, items = pcall(plugin.settings_menu, plugin)
            if not ok or type(items) ~= "table" then return {} end
            return normalize_zenfm_settings(items)
        end
        return {}
    end

    local function open_quick_setting_settings(id, touch_menu)
        local items = quick_setting_config_items(id)
        if #items == 0 then
            showUnavailable()
            return false
        end
        if touch_menu and type(touch_menu.closeMenu) == "function" then
            touch_menu:closeMenu()
        end
        UIManager:nextTick(function()
            require("modules/interface/app_launcher/menu_host").show{
                title = button_defs[id] and button_defs[id].label or _("Control settings"),
                item_table = items,
                back_visible = false,
            }
        end)
        return true
    end
    ctx.open_quick_setting_settings = open_quick_setting_settings

    State.quick_settings = {
        getItems = quick_setting_items,
        getSettingsItems = quick_setting_config_items,
        defaultIcon = function(id)
            install_custom_button_defs()
            local plugin_def = PluginActions.def(id, "controls")
            return default_icons[id] or plugin_def and plugin_def.icon
        end,
        hold = function(id, touch_menu, surface)
            local def = find_def(id, surface)
            if not (def and type(def.hold_callback) == "function") then return false end
            return def.hold_callback(touch_menu) ~= false
        end,
        has = function(id, surface)
            local def = find_def(id, surface)
            return def ~= nil and (not def.visible_func or def.visible_func())
        end,
        isActive = function(id, surface)
            local def = find_def(id, surface)
            return def and (not def.disabled_func or not def.disabled_func())
                and def.active_func and def.active_func() or false
        end,
        isDisabled = function(id, surface)
            local def = find_def(id, surface)
            return def and def.disabled_func and def.disabled_func() or false
        end,
        isDimmed = function(id, surface)
            local def = find_def(id, surface)
            return def and def.dim_func and def.dim_func() or false
        end,
        activate = function(id, touch_menu, surface)
            local def = find_def(id, surface)
            if not def or (def.visible_func and not def.visible_func()) then return false end
            local host = touch_menu or not PluginActions.isAction(id) and {
                closeMenu = function() end,
                updateItems = function() end,
                item_table = { panel = true },
            } or nil
            if def.disabled_func and def.disabled_func() then return false end
            def.callback(host)
            return true
        end,
    }

    local createQuickSettingsPanel = require("modules/interface/quick_settings/panel")(ctx)

    State.build_quick_settings_preview = function(item_width)
        local touch_menu = {
            item_width = item_width,
            closeMenu = function() end,
        }
        return createQuickSettingsPanel(touch_menu)
    end

    local TouchMenu = require("ui/widget/touchmenu")

    for _i, event_name in ipairs({
        "onNetworkConnected", "onNetworkDisconnected", "onNetworkStateChanged", "onBluetoothStateChanged",
    }) do
        local original = TouchMenu[event_name]
        local bluetooth_event = event_name == "onBluetoothStateChanged"
        TouchMenu[event_name] = function(self, ...)
            if original then original(self, ...) end
            if bluetooth_event and self.item_table and self.item_table.panel
                    and not Bluetooth.isChanging() then
                Bluetooth.getState()
            end
            refreshQuickSettings(self)
        end
    end

    local orig_init = TouchMenu.init
    function TouchMenu:init()
        reset_custom_button_defs() -- Pick up Dispatcher actions registered since the last menu.
        orig_init(self)
    end

    -- Hook switchMenuTab to force quick settings tab on menu open
    local orig_switchMenuTab = TouchMenu.switchMenuTab

    function TouchMenu:switchMenuTab(tab_num)
        orig_switchMenuTab(self, tab_num)
        if not is_enabled() then
            return
        end
        self.last_index = launcher_opens_first()
            and (getLauncherTabIndex(self) or getQuickSettingsTabIndex(self))
            or getQuickSettingsTabIndex(self)
    end

    local function make_quick_settings_tab(library_context)
        return {
            id = "quicksettings",
            icon = "quicksettings",
            remember = true,
            panel = createQuickSettingsPanel,
            _zen_quick_settings_library = library_context == true,
        }
    end

    local function find_tab(menu, id)
        for i, tab in ipairs(menu.tab_item_table) do
            if tab.id == id then return i end
        end
    end

    -- Adds/removes the tab per features.quick_settings; main.lua then places it.
    local function sync_tab(menu, library_context)
        if type(menu.tab_item_table) ~= "table" then return end
        if library_context ~= nil then menu._zen_controls_library = library_context == true end
        local index = find_tab(menu, "quicksettings")
        if not is_enabled() then
            if index then table.remove(menu.tab_item_table, index) end
        elseif index then
            menu.tab_item_table[index]._zen_quick_settings_library = menu._zen_controls_library == true
        else
            table.insert(menu.tab_item_table, 1, make_quick_settings_tab(menu._zen_controls_library))
        end
    end
    State.quick_settings.syncTab = function(menu) sync_tab(menu) end

    local FileManagerMenu = require("apps/filemanager/filemanagermenu")

    local orig_fm_setUpdateItemTable = FileManagerMenu.setUpdateItemTable

    function FileManagerMenu:setUpdateItemTable()
        orig_fm_setUpdateItemTable(self)
        sync_tab(self, true)
    end

    require("common/core/on_require").whenLoaded("apps/reader/readerui", function()
        local ReaderMenu = require("apps/reader/modules/readermenu")
        local orig_reader_setUpdateItemTable = ReaderMenu.setUpdateItemTable

        function ReaderMenu:setUpdateItemTable()
            orig_reader_setUpdateItemTable(self)
            sync_tab(self, false)
        end
    end)
end

return { apply = apply_quick_settings }
