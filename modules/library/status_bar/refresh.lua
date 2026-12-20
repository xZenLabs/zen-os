-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- FileManager hooks that build the title row and refresh it on events, the minute heartbeat and resume.
return function(ctx)
    local FileManager = require("apps/filemanager/filemanager")
    local Geom = require("ui/geometry")
    local UIManager = require("ui/uimanager")
    local clock_timer = require("common/core/clock_timer")
    local constants = require("common/core/constants")
    local is_enabled, logger, _serializeOrder, config = ctx.is_enabled, ctx.logger, ctx.serializeOrder, ctx.config
    local createStatusRow, statusRowRefreshRegions = ctx.createStatusRow, ctx.statusRowRefreshRegions
    local repaintTitleBar, topmost_non_toast_widget = ctx.repaintTitleBar, ctx.topmost_non_toast_widget

    -- Intercept taps in the back button zone before FileChooser consumes them.
    -- The hitbox in the OverlapGroup only works within the title bar's gesture area;
    -- taps in the extended zone (into the file list) are eaten by FileChooser first.
    do
        local orig_fm_handleEvent = FileManager.handleEvent
        FileManager.handleEvent = function(self_fm, event)
            if event.name == "Gesture" and is_enabled() and self_fm._zen_back_tap_zone then
                local ges_ev = event.args and event.args[1]
                if ges_ev and ges_ev.ges == "tap" then
                    local zone = self_fm._zen_back_tap_zone
                    local pos  = ges_ev.pos
                    if pos and pos.x >= 0 and pos.x < zone.w
                            and pos.y >= 0 and pos.y < zone.h then
                        zone.callback()
                        return true
                    end
                end
            end
            return orig_fm_handleEvent(self_fm, event)
        end
    end

    local function home_without_status_bar_is_on_top()
        local widget = topmost_non_toast_widget()
        return widget and widget._zen_home_show_status_bar == false
    end

    local _fm_autoRefresh, syncMinuteRefresh
    function FileManager:_updateStatusBar(no_repaint, diff_only)
        if not is_enabled() or home_without_status_bar_is_on_top() then
            return
        end

        local tb = self.title_bar
        if not tb or not tb.title_group then return end

        local title_group = tb.title_group
        if #title_group < 2 then return end

        local current_path = self.file_chooser and self.file_chooser.path
        logger.dbg("_updateStatusBar: left=",
            _serializeOrder(config.left_order),
            "center=", _serializeOrder(config.center_order),
            "right=",  _serializeOrder(config.right_order))
        local previous_row = title_group[2]
        local status_row = createStatusRow(current_path, self)
        local regions
        if diff_only and previous_row and previous_row._zen_status_item_values
                and status_row._zen_status_item_values then
            local old_size, new_size = previous_row:getSize(), status_row:getSize()
            if old_size.w == new_size.w and old_size.h == new_size.h then
                local relative = statusRowRefreshRegions(previous_row, status_row)
                regions = {}
                local row_y = tb.dimen and tb.dimen.y
                    and tb.dimen.y + title_group[1]:getSize().h or nil
                if row_y then
                    for _i, region in ipairs(relative) do
                        regions[#regions + 1] = Geom:new{
                            x = tb.dimen.x + region.x, y = row_y + region.y,
                            w = region.w, h = region.h,
                        }
                    end
                else
                    regions = nil
                end
            end
        end
        title_group[2] = status_row
        title_group:resetLayout()

        -- title_group: [1] VerticalSpan, [2] status_row, [3] VerticalSpan, [4] subtitle
        local subtitle_y = 0
        for i = 1, math.min(3, #title_group) do
            subtitle_y = subtitle_y + title_group[i]:getSize().h
        end

        local subtitle_h = 0
        if #title_group >= 4 then
            subtitle_h = title_group[4]:getSize().h
        end

        local area_h = tb.titlebar_height - subtitle_y
        local subtitle_center_y = subtitle_y + math.floor((area_h - subtitle_h) / 2)

        -- Center button icons with subtitle text
        local btn_padding = tb.button_padding
        local icon_h = tb.left_button and tb.left_button.width or 0
        local target_center = subtitle_center_y + math.floor(subtitle_h / 2)
        local button_y = target_center - btn_padding - math.floor(icon_h / 2)

        if tb.left_button then
            tb.left_button.overlap_align = nil
            tb.left_button.overlap_offset = {0, button_y}
        end
        if tb.right_button then
            local btn_w = tb.right_button:getSize().w
            tb.right_button.overlap_align = nil
            tb.right_button.overlap_offset = {tb.width - btn_w, button_y}
        end

        -- Center subtitle vertically in the area
        if #title_group >= 3 then
            local VerticalSpan = require("ui/widget/verticalspan")
            local status_row_bottom = 0
            for i = 1, 2 do
                status_row_bottom = status_row_bottom + title_group[i]:getSize().h
            end
            local new_padding = subtitle_center_y - status_row_bottom
            if new_padding > 0 then
                title_group[3] = VerticalSpan:new{ width = new_padding }
                title_group:resetLayout()
            end
        end

        if syncMinuteRefresh and _fm_autoRefresh and FileManager.instance == self then
            syncMinuteRefresh(self)
        end

        local top_widget = topmost_non_toast_widget()
        if not no_repaint and (not regions or #regions > 0)
                and FileManager.instance == self and self.invisible ~= true
                and (top_widget == self or top_widget == self.show_parent) then
            -- Clear old item bounds so shrinking text leaves no ghosts.
            repaintTitleBar(tb, regions, regions and status_row or nil)
        end
    end

    -- Holds the current autoRefresh callback so resume can rebind it after
    -- pausing the shared heartbeat during suspend.
    syncMinuteRefresh = function(fm)
        local row = fm.title_bar and fm.title_bar.title_group
            and fm.title_bar.title_group[2]
        local values = row and row._zen_status_item_values
        local visible = values == nil
        for _i, key in ipairs(constants.FILEMANAGER_MINUTE_STATUS_ITEMS) do
            if values and (values["left:" .. key] or values["center:" .. key]
                    or values["right:" .. key]) then
                visible = true
                break
            end
        end
        if visible and _fm_autoRefresh then
            clock_timer.subscribe("filemanager_status_bar", _fm_autoRefresh)
        else
            clock_timer.unsubscribe("filemanager_status_bar")
        end
    end
    local rakuyomi_view_names = {
        chapter_listing = true,
        library_view = true,
    }

    local function suppresses_status_bar(widget)
        if not widget then return false end
        if rakuyomi_view_names[widget.name] == true then return true end
        if widget._zen_home_show_status_bar == false then
            -- Home page without a top status bar. Still allow event-driven
            -- refresh of an embedded featured status bar (or other clock-refresh
            -- widgets) so its Wi-Fi/battery indicators update on toggle.
            if widget._zen_home_refresh_clock_widgets
                    and widget._zen_home_has_clock_refreshers then
                return false
            end
            return true
        end
        return false
    end

    -- Event-driven refreshes repaint only changed items; explicit _updateStatusBar() calls stay full.
    -- Returns true once a visible bar was handled.
    local function refreshVisibleStatusBar(fm, clock_tick, item_keys)
        if FileManager.instance ~= fm then return end
        local top_widget = topmost_non_toast_widget()

        if suppresses_status_bar(top_widget) then return end
        if top_widget == fm or top_widget == fm.show_parent then
            fm:_updateStatusBar(false, true)
        elseif top_widget and top_widget._zen_status_refresh then
            if clock_tick and top_widget._zen_status_clock_bound then return true end
            top_widget._zen_status_refresh(top_widget, false, item_keys, true)
        elseif top_widget and top_widget._zen_home_refresh_clock_widgets then
            -- Featured embedded status bar: no _zen_status_refresh, refreshes via
            -- its clock-widget refreshers instead. Skip clock ticks it handles
            -- through its own heartbeat binding to avoid a double refresh.
            if clock_tick and top_widget._zen_status_clock_bound then return true end
            top_widget:_zen_home_refresh_clock_widgets(false, item_keys)
        else
            return
        end
        return true
    end

    local show_refresh_pending = false
    local function scheduleShowStatusRefresh(fm)
        if not fm or show_refresh_pending then return end
        show_refresh_pending = true
        UIManager:nextTick(function()
            show_refresh_pending = false
            refreshVisibleStatusBar(fm, false)
        end)
    end

    local function has_refreshable_status_bar(widget, fm)
        return widget == fm
            or widget == fm.show_parent
            or widget._zen_status_refresh
            or widget._zen_home_refresh_clock_widgets
    end

    local Menu = require("ui/widget/menu")
    Menu._zen_status_bar_on_show_refresh = function(menu)
        local fm = FileManager.instance
        if fm and is_enabled() and has_refreshable_status_bar(menu, fm) then
            scheduleShowStatusRefresh(fm)
        end
    end
    if not Menu._zen_status_bar_on_show_patched then
        Menu._zen_status_bar_on_show_patched = true
        local orig_menu_onShow = Menu.onShow
        Menu.onShow = function(menu, ...)
            local result
            if orig_menu_onShow then
                result = orig_menu_onShow(menu, ...)
            end
            if Menu._zen_status_bar_on_show_refresh then
                Menu._zen_status_bar_on_show_refresh(menu)
            end
            return result
        end
    end

    local orig_setupLayout = FileManager.setupLayout

    function FileManager:setupLayout()
        if not is_enabled() then
            return orig_setupLayout(self)
        end

        if config.hide_browser_bar then
            -- Patch TitleBar constructor to suppress only the subtitle row and
            -- icon buttons.  Our custom status row (the title area) is kept so
            -- the height accounts for it and _updateStatusBar can still paint it.
            local TitleBar = require("ui/widget/titlebar")
            local orig_new = TitleBar.new
            TitleBar.new = function(cls, t)
                if type(t) == "table" then
                    t.subtitle            = nil
                    t.subtitle_truncate_left = nil
                    t.subtitle_fullwidth  = nil
                    t.left_icon           = nil
                    t.left_icon_tap_callback  = nil
                    t.left_icon_hold_callback = nil
                    t.right_icon          = nil
                    t.right_icon_tap_callback  = nil
                    t.right_icon_hold_callback = nil
                    t.title_tap_callback  = nil
                    t.title_hold_callback = nil
                    t.bottom_v_padding    = 0
                    -- Replace title text with a space so the slot has correct
                    -- height but shows nothing before _updateStatusBar paints
                    -- our custom row over it.
                    t.title               = " "
                end
                return orig_new(cls, t)
            end
            -- Always restore: a layout error must not strip every TitleBar app-wide.
            local ok, err = pcall(orig_setupLayout, self)
            TitleBar.new = orig_new
            if not ok then error(err, 0) end
        else
            orig_setupLayout(self)
        end

        -- Build immediately so KOReader's queued layout paint shows our custom row.
        self:_updateStatusBar(true)

        -- Finish titlebar setup after all plugins (coverbrowser etc.) initialize.
        local fm = self
        UIManager:nextTick(function()
            -- Restore subtitle path only when subtitle widget exists
            if not config.hide_browser_bar and fm.file_chooser
                    and fm.file_chooser.path then
                fm:updateTitleBarPath(fm.file_chooser.path)
            end

            -- Disable page_info_text to prevent ghost search dialog when tapping title area
            if config.hide_browser_bar and fm.file_chooser then
                if fm.file_chooser.page_info then
                    fm.file_chooser.page_info.dimen = Geom:new{w = 0, h = 0}
                    fm.file_chooser.page_info.handleEvent = function() return false end
                end
                -- Also disable the text button itself as extra safety
                if fm.file_chooser.page_info_text then
                    fm.file_chooser.page_info_text.readonly = true
                    fm.file_chooser.page_info_text.dimen = Geom:new{w = 0, h = 0}
                end
            end
        end)

        -- Periodic refresh for time/battery/disk. The shared heartbeat is
        -- minute-aligned and also drives home/group standalone pages.
        _fm_autoRefresh = function()
            refreshVisibleStatusBar(fm, true, constants.FILEMANAGER_MINUTE_STATUS_ITEMS)
        end
        syncMinuteRefresh(fm)
    end

    local orig_onPathChanged = FileManager.onPathChanged

    function FileManager:onPathChanged(path)
        if orig_onPathChanged then
            orig_onPathChanged(self, path)
        end
        if is_enabled() then
            -- Synchronous, so the titlebar joins updateItems' paint: nextTick meant a second e-ink refresh (flash)
            -- and ghosts on the right edge where the two partial repaints did not overlap.
            self:_updateStatusBar()
        end
    end

    local function chainHook(event_name, item_keys)
        local orig = FileManager[event_name]
        FileManager[event_name] = function(self, ...)
            if orig then orig(self, ...) end
            if not is_enabled() then return end
            -- Only refresh the topmost widget.  If a screensaver, dialog, or
            -- TouchMenu is on top, skip — avoids painting behind overlays
            -- and into the sleep screen.
            refreshVisibleStatusBar(self, false, item_keys)
        end
    end

    chainHook("onNetworkConnected", { "wifi" })
    chainHook("onNetworkDisconnected", { "wifi" })
    chainHook("onNetworkStateChanged", { "wifi" })
    chainHook("onBluetoothStateChanged", { "bluetooth" })
    chainHook("onTimeFormatChanged", { "time" })

    -- Charging events come in pairs during USB negotiation; a rebuild per event stacks partial refreshes,
    -- so coalesce them into one refresh 1.5 s after the last.
    local _charging_refresh_timer = nil
    local function scheduleChargingRefresh(fm)
        if _charging_refresh_timer then
            UIManager:unschedule(_charging_refresh_timer)
        end
        _charging_refresh_timer = function()
            _charging_refresh_timer = nil
            refreshVisibleStatusBar(fm, false, { "battery" })
        end
        UIManager:scheduleIn(1.5, _charging_refresh_timer)
    end

    do
        local function hookCharging(event_name)
            local orig = FileManager[event_name]
            FileManager[event_name] = function(self)
                if orig then orig(self) end
                if not is_enabled() then return end
                scheduleChargingRefresh(self)
            end
        end
        hookCharging("onCharging")
        hookCharging("onNotCharging")
    end

    -- main.lua pauses the shared heartbeat on suspend.
    local orig_onSuspend = FileManager.onSuspend
    FileManager.onSuspend = function(self)
        if orig_onSuspend then orig_onSuspend(self) end
        -- Cancel any pending charging debounce so it doesn't paint into the screensaver.
        if _charging_refresh_timer then
            UIManager:unschedule(_charging_refresh_timer)
            _charging_refresh_timer = nil
        end
    end

    -- Refresh the bar whenever a TouchMenu closes (settings, night mode, ...); refreshVisibleStatusBar
    -- skips it under a fullscreen overlay.
    local TouchMenu = require("ui/widget/touchmenu")
    local orig_tm_close = TouchMenu.onCloseWidget
    TouchMenu.onCloseWidget = function(self_tm)
        if orig_tm_close then orig_tm_close(self_tm) end
        local fm = FileManager.instance
        if fm and is_enabled() then
            UIManager:nextTick(function()
                refreshVisibleStatusBar(fm, false)
            end)
        end
    end

    -- onResume: defer past the screensaver's flash and titlebar layout; nextTick
    -- races paintTo geometry and paints children at (0,0). The topmost-widget
    -- guard prevents painting under any modal still on top.
    local orig_onResume = FileManager.onResume
    FileManager.onResume = function(self)
        if orig_onResume then orig_onResume(self) end
        local fm = self
        if is_enabled() then
            -- Retry once if the screensaver is still topmost on the first try.
            UIManager:scheduleIn(0.5, function()
                if not refreshVisibleStatusBar(fm, false) then
                    UIManager:scheduleIn(1, function() refreshVisibleStatusBar(fm, false) end)
                end
            end)
            if FileManager.instance == fm and _fm_autoRefresh then syncMinuteRefresh(fm) end
        end
    end

    local orig_onCloseWidget = FileManager.onCloseWidget
    FileManager.onCloseWidget = function(self, ...)
        clock_timer.unsubscribe("filemanager_status_bar")
        _fm_autoRefresh = nil
        if _charging_refresh_timer then
            UIManager:unschedule(_charging_refresh_timer)
            _charging_refresh_timer = nil
        end
        if orig_onCloseWidget then return orig_onCloseWidget(self, ...) end
    end
end
