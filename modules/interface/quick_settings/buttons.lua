-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- The built-in buttons, by id.
return function(ctx)
    local Device = require("device")
    local Event = require("ui/event")
    local NetworkMgr = require("ui/network/manager")
    local ConfirmBox = require("ui/widget/confirmbox")
    local UIManager = require("ui/uimanager")
    local getFullRefreshMode = require("common/ui/refresh")
    local icon_utils = require("common/ui/icons/icon_utils")
    local shutdown = require("common/core/shutdown")
    local restart = require("common/core/restart")
    local SettingsTransition = require("common/ui/settings_transition")
    local LibraryNavigation = require("common/reader/library_navigation")
    local Bluetooth = require("modules/interface/bluetooth/bluetooth")
    local _ = require("gettext")
    local Dispatcher = require("dispatcher")
    local PluginScan = require("modules/interface/app_launcher/plugin_scan")
    local Features = require("common/core/features")
    local State = require("common/core/state")
    local zen_plugin, config, _icons_dir, filebrowser_slots = ctx.plugin, ctx.config, ctx.icons_dir, ctx.filebrowser_slots
    local rotate, rotate_actions, showUnavailable = ctx.rotate, ctx.rotate_actions, ctx.showUnavailable
    local refreshQuickSettings, refreshWhilePending = ctx.refreshQuickSettings, ctx.refreshWhilePending
    local refreshWifiQuickSettings, getWifiName = ctx.refreshWifiQuickSettings, ctx.getWifiName
    local isWifiConnected, isWifiDimmed = ctx.isWifiConnected, ctx.isWifiDimmed
    local getScreenshotTimerSeconds, showScreenshotTimerDialog = ctx.getScreenshotTimerSeconds, ctx.showScreenshotTimerDialog
    local resolveConfiguredIcon = ctx.resolveConfiguredIcon
    local hasPlugin, hasAnyPlugin, isCallable = ctx.hasPlugin, ctx.hasAnyPlugin, ctx.isCallable
    local getActiveUI, getCandidatePlugin = ctx.getActiveUI, ctx.getCandidatePlugin
    local filebrowser_plugins, getFilebrowserPlugin = ctx.filebrowser_plugins, ctx.getFilebrowserPlugin
    local toggleFilebrowserPlugin = ctx.toggleFilebrowserPlugin
    local getTailscalePlugin, isTailscaleRunning = ctx.getTailscalePlugin, ctx.isTailscaleRunning
    local isTailscaleConnected = ctx.isTailscaleConnected
    local zenfm_plugin, isZenFMRunning = ctx.zenfm_plugin, ctx.isZenFMRunning

    return {
        bluetooth = {
            icon = "quick_bluetooth",
            label = _("Bluetooth"),
            visible_func = Bluetooth.isAvailable,
            -- Cached state is refreshed on menu open and BluetoothStateChanged.
            active_func = function()
                local state = Bluetooth.getCachedState()
                if state == nil then return Bluetooth.isEnabled() end
                return state
            end,
            dim_func = Bluetooth.isChanging,
            callback = function(touch_menu)
                Bluetooth.toggle(function(success, reason)
                    if success then
                        UIManager:broadcastEvent(Event:new("BluetoothStateChanged"))
                    else
                        local InfoMessage = require("ui/widget/infomessage")
                        UIManager:show(InfoMessage:new{ text = reason or _("Could not change Bluetooth power.") })
                    end
                    if touch_menu.item_table and touch_menu.item_table.panel then
                        touch_menu:updateItems(1)
                    end
                end)
            end,
            hold_callback = function(touch_menu)
                return require("modules/interface/bluetooth/switcher").open(function()
                    refreshQuickSettings(touch_menu)
                end, false, zen_plugin)
            end,
        },
        wifi = {
            icon = "quick_wifi",
            label = _("Wi-Fi"),
            label_func = function()
                return getWifiName() or _("Wi-Fi")
            end,
            active_func = isWifiConnected,
            dim_func = isWifiDimmed,
            callback = function(touch_menu)
                local refresh = function() refreshWifiQuickSettings(touch_menu) end
                require("modules/interface/network/switcher").toggleWifi({
                    updateItems = refresh,
                }, refresh, false, zen_plugin)
            end,
            hold_callback = function(touch_menu)
                return require("modules/interface/network/switcher").open(function()
                    refreshWifiQuickSettings(touch_menu)
                end, false, zen_plugin)
            end,
        },
        night = {
            icon = "quick_nightmode",
            label = _("Night"),
            active_func = function() return G_reader_settings:isTrue("night_mode") end,
            callback = function(touch_menu)
                UIManager:broadcastEvent(Event:new("ToggleNightMode"))
                touch_menu:updateItems(1)
                UIManager:setDirty("all", getFullRefreshMode())
            end,
        },
        frontlight = {
            icon = "lightbulb",
            label = _("Light"),
            visible_func = function() return Device:hasFrontlight() end,
            active_func = function()
                local powerd = Device:getPowerDevice()
                if powerd and powerd.isFrontlightOn then
                    return powerd:isFrontlightOn()
                end
                return powerd and powerd.frontlightIntensity
                    and powerd:frontlightIntensity() > (powerd.fl_min or 0)
            end,
            callback = function(touch_menu)
                local powerd = Device:getPowerDevice()
                if not powerd then return end
                if powerd.isFrontlightOn and powerd:isFrontlightOn() then
                    if powerd.turnOffFrontlight then
                        powerd:turnOffFrontlight()
                    elseif powerd.setIntensity then
                        powerd:setIntensity(powerd.fl_min or 0)
                    end
                else
                    local target = powerd.fl_intensity
                    if type(target) ~= "number" or target <= (powerd.fl_min or 0) then
                        target = math.min(powerd.fl_max or 1, (powerd.fl_min or 0) + 1)
                    end
                    local turned_on = powerd.turnOnFrontlight and powerd:turnOnFrontlight()
                    if (not powerd.turnOnFrontlight or turned_on == false) and powerd.setIntensity then
                        powerd:setIntensity(target)
                    end
                end
                touch_menu:updateItems(1)
            end,
        },
        gyro = {
            visible_func = function() return Device:hasGSensor() end,
            active_func = function()
                return G_reader_settings:nilOrFalse("input_ignore_gsensor")
            end,
            callback = function(touch_menu)
                UIManager:broadcastEvent(Event:new("ToggleGSensor"))
                touch_menu:updateItems(1)
            end,
        },
        rotate = {
            icon = "quick_rotate",
            label = _("Rotate"),
            callback = function(touch_menu)
                rotate(touch_menu, config.rotate_action)
            end,
            -- One-off rotation; the saved tap action stays.
            hold_callback = function(touch_menu)
                local ButtonDialog = require("ui/widget/buttondialog")
                local dialog
                local rows = {}
                for _i, action in ipairs(rotate_actions) do
                    rows[_i] = {{
                        text = action.text,
                        align = "left",
                        callback = function()
                            UIManager:close(dialog)
                            rotate(touch_menu, action.id)
                        end,
                    }}
                end
                dialog = ButtonDialog:new{
                    title = _("Rotate"),
                    width_factor = 0.5,
                    buttons = require("common/ui/library_button_font")(rows),
                }
                UIManager:show(dialog)
            end,
        },
        usb = {
            icon = "quick_usb",
            label = _("USB"),
            callback = function()
                if Device.canToggleMassStorage and Device:canToggleMassStorage() then
                    UIManager:broadcastEvent(Event:new("RequestUSBMS"))
                end
            end,
        },
        restart = {
            icon = "quick_restart",
            label = _("Restart"),
            callback = function()
                UIManager:show(ConfirmBox:new{
                    text = _("Are you sure you want to restart KOReader?"),
                    ok_text = _("Restart"),
                    ok_callback = function()
                        restart.request()
                    end,
                })
            end,
        },
        exit = {
            icon = "quick_exit",
            label = _("Exit"),
            callback = function()
                UIManager:show(ConfirmBox:new{
                    text = _("Are you sure you want to exit KOReader?"),
                    ok_text = _("Exit"),
                    ok_callback = function()
                        shutdown.broadcastExit(zen_plugin)
                    end,
                })
            end,
        },
        sleep = {
            icon = "quick_sleep",
            label = _("Sleep"),
            callback = function(touch_menu)
                if touch_menu and touch_menu.closeMenu then
                    touch_menu:closeMenu()
                end
                if Device:canSuspend() then
                    UIManager:suspend()
                elseif Device:canPowerOff() then
                    UIManager:broadcastEvent(Event:new("RequestPowerOff"))
                end
            end,
        },
        search = {
            icon = "quick_search",
            label = _("Search"),
            callback = function()
                UIManager:broadcastEvent(Event:new("ShowFileSearch"))
            end,
        },
        quickrss = {
            icon = "quick_quickrss",
            label = _("QuickRSS"),
            visible_func = function() return PluginScan.quickRSS() ~= nil end,
            callback = function()
                local QuickRSSUI = PluginScan.quickRSS()
                if QuickRSSUI then
                    local view = QuickRSSUI:new{}
                    UIManager:show(view)
                    view:_fetch()
                else
                    local InfoMessage = require("ui/widget/infomessage")
                    UIManager:show(InfoMessage:new{
                        text = _("QuickRSS plugin is not installed."),
                    })
                end
            end,
        },
        cloud = {
            icon = "quick_cloud",
            label = _("Cloud"),
            callback = function()
                UIManager:broadcastEvent(Event:new("ShowCloudStorage"))
            end,
        },
        zlibrary = {
            icon = "quick_zlib",
            label = _("Z-Lib"),
            visible_func = function() return hasPlugin("zlibrary") end,
            callback = function()
                UIManager:broadcastEvent(Event:new("ZlibrarySearch"))
            end,
        },
        calibre_search = {
            icon = "quick_search",
            label = _("Search"),
            visible_func = function() return hasPlugin("calibre") end,
            callback = function(touch_menu)
                touch_menu:closeMenu()
                UIManager:broadcastEvent(Event:new("CalibreSearch"))
            end,
        },
        calibre = {
            icon = "quick_calibre",
            label = _("Calibre"),
            visible_func = function() return hasPlugin("calibre") end,
            active_func = function()
                local CW = package.loaded["wireless"]
                return CW ~= nil and CW.calibre_socket ~= nil
            end,
            callback = function(touch_menu)
                local CW = package.loaded["wireless"]
                if CW and CW.calibre_socket ~= nil then
                    UIManager:broadcastEvent(Event:new("CloseWirelessConnection"))
                else
                    UIManager:broadcastEvent(Event:new("StartWirelessConnection"))
                end
                UIManager:scheduleIn(1, function()
                    -- Skip if the menu closed meanwhile; rebuilding re-binds the clock to a dead menu.
                    if UIManager:isWidgetShown(touch_menu.show_parent or touch_menu) then
                        touch_menu:updateItems(1)
                    end
                end)
            end,
        },
        notion = {
            icon = "quick_notion",
            label = _("NotionSync"),
            visible_func = function() return hasPlugin("NotionSync") end,
            callback = function()
                local ok_r, ReaderUI = pcall(require, "apps/reader/readerui")
                local ok_f, FileManager = pcall(require, "apps/filemanager/filemanager")
                local ui = (ok_r and ReaderUI.instance) or (ok_f and FileManager.instance)
                if ui and ui.NotionSync then
                    ui.NotionSync:onSyncAllBooksRequested()
                end
            end,
        },
        streak = {
            icon = "quick_streak",
            label = _("Streak"),
            visible_func = function() return hasPlugin("readingstreak") end,
            callback = function()
                UIManager:broadcastEvent(Event:new("ShowReadingStreakCalendar"))
            end,
        },
        opds = {
            icon = "quick_opds",
            label = _("OPDS"),
            visible_func = function() return hasPlugin("opds") end,
            callback = function(touch_menu)
                touch_menu:closeMenu()
                UIManager:broadcastEvent(Event:new("ShowOPDSCatalog"))
            end,
        },
        airplanemode = {
            icon = icon_utils.resolveIcon(_icons_dir, "airplane"),
            label = _("Airplane mode"),
            visible_func = function() return hasPlugin("airplanemode") end,
            active_func = function()
                local api = package.loaded["utils/flight_utilities"]
                    or getCandidatePlugin({ key = "airplanemode", slots = { "airplanemode" } })
                local get_status = api and (api.getFlightStatus or api.getStatus)
                if type(get_status) ~= "function" then return false end
                local ok, active = pcall(get_status, api)
                return ok and active == true
            end,
            callback = function(touch_menu)
                touch_menu:closeMenu()
                UIManager:nextTick(function()
                    Dispatcher:execute({ airplanemode_toggle = true })
                end)
            end,
        },
        library_home = {
            icon = resolveConfiguredIcon(LibraryNavigation.defaultTabIcon(), "library"),
            label = _("Home"),
            callback = function(touch_menu)
                local ReaderUI = require("apps/reader/readerui")
                local ui = ReaderUI.instance or getActiveUI()
                LibraryNavigation.openDefault(ui, zen_plugin, function()
                    touch_menu:closeMenu()
                end)
            end,
        },
        zen_settings = {
            disabled_func = function()
                local lockdown = zen_plugin.config and zen_plugin.config.lockdown
                local features = zen_plugin.config and zen_plugin.config.features
                return type(lockdown) == "table" and lockdown.disable_settings_panel == true
                    and type(features) == "table" and features.lockdown_mode == true
            end,
            callback = function(touch_menu)
                UIManager:nextTick(function()
                    touch_menu:closeMenu()
                    require("modules/settings/page").show(zen_plugin)
                end)
            end,
        },
        launcher = {
            callback = function(touch_menu)
                local open = State.open_app_launcher
                if type(open) ~= "function" then
                    require("modules/interface/app_launcher").apply(zen_plugin)
                    open = State.open_app_launcher
                end
                if type(open) ~= "function" or open(touch_menu) == false then
                    showUnavailable()
                end
            end,
        },
        localsend = {
            icon = "quick_localsend",
            label = _("LocalSend"),
            visible_func = function() return hasPlugin("localsend") end,
            active_func = function()
                local f = io.open("/tmp/localsend_koreader.pid", "r")
                if f then f:close(); return true end
                return false
            end,
            callback = function(touch_menu)
                UIManager:broadcastEvent(Event:new("ToggleLocalSend"))
                UIManager:scheduleIn(1.5, function()
                    if touch_menu._zen_panel_refs then
                        touch_menu:updateItems(1)
                    end
                end)
            end,
        },
        tailscale = {
            icon = icon_utils.resolveIcon(_icons_dir, "quick_tailscale"),
            label = _("Tailscale"),
            visible_func = function() return getTailscalePlugin() ~= nil end,
            active_func = function()
                return isTailscaleConnected(getTailscalePlugin())
            end,
            callback = function(touch_menu)
                local plugin = getTailscalePlugin()
                if not plugin then
                    showUnavailable()
                    return
                end
                local was_connected = isTailscaleConnected(plugin)
                local function refresh()
                    refreshWhilePending(touch_menu, "_zen_tailscale_poll", function()
                        return isTailscaleRunning(plugin) and not isTailscaleConnected(plugin)
                    end)
                end
                local function toggle()
                    -- Plugin < 1.3 calls back without waiting for the daemon to exit; 1.5+ waits, no callback.
                    local called_back = false
                    plugin:onToggleTailscale(function() called_back = true end)
                    if was_connected and config.tailscale_toggle_wifi == true
                            and NetworkMgr:isWifiOn()
                            and (called_back or not isTailscaleRunning(plugin)) then
                        NetworkMgr:toggleWifiOff(refresh, true)
                    else
                        refresh()
                    end
                end
                if was_connected or isWifiConnected() then
                    toggle()
                elseif config.tailscale_toggle_wifi == true then
                    NetworkMgr:toggleWifiOn(toggle, false, true)
                else
                    NetworkMgr:runWhenConnected(toggle)
                end
            end,
        },
        zenfm = {
            icon = "zenfm",
            label = _("ZenFM"),
            visible_func = function() return getCandidatePlugin(zenfm_plugin) ~= nil end,
            active_func = isZenFMRunning,
            callback = function(touch_menu)
                local plugin = getCandidatePlugin(zenfm_plugin)
                if not (plugin and isCallable(plugin.onToggleZenFM)) then
                    showUnavailable()
                    return
                end
                plugin:onToggleZenFM(touch_menu)
                refreshQuickSettings(touch_menu)
            end,
            hold_callback = function(touch_menu)
                return ctx.open_quick_setting_settings("zenfm", touch_menu)
            end,
        },
        zenpm = {
            icon = "zenpm",
            label = _("ZenPM"),
            visible_func = function() return hasPlugin("zenpm") end,
            callback = function(touch_menu)
                touch_menu:closeMenu()
                SettingsTransition.close()
                UIManager:nextTick(function()
                    UIManager:broadcastEvent(Event:new("OpenZenPM"))
                end)
            end,
        },
        zen = {
            icon = icon_utils.resolveIcon(_icons_dir, "quick_zen"),
            label = _("Zen"),
            active_func = function()
                return Features.enabled(zen_plugin, "zen_mode")
            end,
            -- Grayed out and inert while lockdown is active (lockdown requires zen mode).
            disabled_func = function()
                return Features.enabled(zen_plugin, "lockdown_mode")
            end,
            callback = function(touch_menu)
                if zen_plugin.onToggleZenMode then
                    touch_menu:closeMenu()
                    zen_plugin:onToggleZenMode()
                end
            end,
        },
        lockdown = {
            icon = "quick_lockdown",
            label = _("Lockdown"),
            active_func = function()
                return Features.enabled(zen_plugin, "lockdown_mode")
            end,
            callback = function(touch_menu)
                if zen_plugin.onToggleLockdownMode then
                    zen_plugin:onToggleLockdownMode()
                end
                if touch_menu and touch_menu.updateItems then
                    touch_menu:updateItems(1)
                end
            end,
        },
        incognito = {
            icon = "quick_incognito",
            label = _("Incognito"),
            active_func = function()
                return Features.enabled(zen_plugin, "incognito_mode")
            end,
            callback = function(touch_menu)
                if zen_plugin.onToggleIncognitoMode then
                    zen_plugin:onToggleIncognitoMode()
                end
                if touch_menu and touch_menu.updateItems then
                    touch_menu:updateItems(1)
                end
            end,
        },
        pin_lock = {
            icon = "quick_lockdown",
            label = _("PIN lock"),
            visible_func = function() return require("modules/system/lockdown_mode/pin").supported() end,
            active_func = function()
                return require("modules/system/lockdown_mode/pin_lock").isEnabled(zen_plugin.config.pin)
            end,
            callback = function(touch_menu)
                require("modules/system/lockdown_mode/pin_lock").toggle(zen_plugin, nil, function() touch_menu:updateItems(1) end)
            end,
        },
        pin_next = {
            icon = "quick_pin_next",
            label = _("PIN next lock"),
            visible_func = function() return require("modules/system/lockdown_mode/pin").supported() end,
            active_func = function()
                return require("modules/system/lockdown_mode/pin_lock").asksNext(zen_plugin.config.pin)
            end,
            callback = function(touch_menu)
                require("modules/system/lockdown_mode/pin_lock").toggleNext(zen_plugin, function() touch_menu:updateItems(1) end)
            end,
        },
        connections = {
            icon = "quick_connections",
            label = _("Connections"),
            visible_func = function() return hasPlugin("nytconnections") end,
            callback = function(touch_menu)
                touch_menu:closeMenu()
                local ok_f, FileManager = pcall(require, "apps/filemanager/filemanager")
                local ok_r, ReaderUI = pcall(require, "apps/reader/readerui")
                local ui = (ok_f and FileManager.instance) or (ok_r and ReaderUI.instance)
                if ui and ui.nytconnections then
                    -- Extract the callback the plugin registered so we stay in sync with its implementation.
                    local items = {}
                    ui.nytconnections:addToMainMenu(items)
                    if items.nytconnections and items.nytconnections.callback then
                        items.nytconnections.callback()
                    end
                end
            end,
        },
        crossword = {
            icon = "quick_crossword",
            label = _("Crossword"),
            visible_func = function() return hasPlugin("crossword") end,
            callback = function(touch_menu)
                touch_menu:closeMenu()
                local ok_f, FileManager = pcall(require, "apps/filemanager/filemanager")
                local ok_r, ReaderUI = pcall(require, "apps/reader/readerui")
                local ui = (ok_f and FileManager.instance) or (ok_r and ReaderUI.instance)
                if ui and ui.crossword then
                    ui.crossword:showLibraryView()
                end
            end,
        },
        puzzle = {
            icon = "quick_puzzle",
            label = _("Puzzle"),
            visible_func = function() return hasPlugin("slidepuzzle") end,
            callback = function(touch_menu)
                touch_menu:closeMenu()
                UIManager:broadcastEvent(Event:new("SlidePuzzleOpen"))
            end,
        },
        stats_progress = {
            icon = "quick_stats_progress",
            label = _("Progress"),
            visible_func = function() return hasPlugin("statistics") end,
            callback = function(touch_menu)
                touch_menu:closeMenu()
                UIManager:broadcastEvent(Event:new("ShowReaderProgress"))
            end,
        },
        stats_calendar = {
            icon = "quick_stats_calendar",
            label = _("Calendar"),
            visible_func = function() return hasPlugin("statistics") end,
            callback = function(touch_menu)
                touch_menu:closeMenu()
                UIManager:broadcastEvent(Event:new("ShowCalendarView"))
            end,
        },
        annotations = {
            icon = icon_utils.resolveIcon(_icons_dir, "annotations"),
            label = _("Annotations"),
            callback = function(touch_menu)
                touch_menu:closeMenu()
                UIManager:nextTick(function() zen_plugin:onShowZenUIAnnotationViewer() end)
            end,
        },
        battery_stats = {
            icon = icon_utils.resolveIcon(_icons_dir, "quick_battery"),
            label = _("Battery"),
            callback = function(touch_menu)
                touch_menu:closeMenu()
                require("modules/settings/battery_stats_menu").open(zen_plugin)
            end,
        },
        kosync = {
            icon = "quick_sync",
            label = _("Sync"),
            visible_func = function() return hasPlugin("kosync") end,
            callback = function(touch_menu)
                touch_menu:closeMenu()
                if zen_plugin.onZenUIKOSyncSync then
                    zen_plugin:onZenUIKOSyncSync()
                end
            end,
        },
        filebrowser = {
            icon = "quick_filebrowser",
            label = _("Filebrowser"),
            visible_func = function() return hasAnyPlugin(filebrowser_slots) end,
            active_func = function()
                for _i, candidate in ipairs(filebrowser_plugins) do
                    local f = io.open(candidate.pid_path, "r")
                    if f then f:close() return true end
                end
                return false
            end,
            callback = function(touch_menu)
                local plugin, candidate = getFilebrowserPlugin(true)
                SettingsTransition.close()
                if toggleFilebrowserPlugin(plugin, candidate) then
                    UIManager:scheduleIn(1.5, function()
                        if touch_menu.item_table and touch_menu.item_table.panel then
                            touch_menu:updateItems(1)
                        end
                    end)
                else
                    local InfoMessage = require("ui/widget/infomessage")
                    UIManager:show(InfoMessage:new{
                        text = _("Filebrowser plugin is not installed."),
                    })
                end
            end,
        },
        screenshot = {
            icon = "quick_screenshot",
            label = _("Screenshot"),
            callback = function(touch_menu)
                touch_menu:closeMenu()
                UIManager:scheduleIn(0.3, function()
                    require("modules/interface/quick_settings/countdown_screenshot").run(getScreenshotTimerSeconds())
                end)
            end,
            hold_callback = showScreenshotTimerDialog,
        },
        chess = {
            icon = "quick_chess",
            label = _("Chess"),
            visible_func = function() return hasPlugin("kochess") end,
            callback = function(touch_menu)
                touch_menu:closeMenu()
                UIManager:broadcastEvent(Event:new("KochessStart"))
            end,
        },
        casualchess = {
            icon = "quick_chess",
            label = _("Chess"),
            visible_func = function() return hasPlugin("casualkochess") end,
            callback = function(touch_menu)
                touch_menu:closeMenu()
                UIManager:broadcastEvent(Event:new("CasualChessStart"))
            end,
        },

    }
end
