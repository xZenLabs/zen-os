-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Slot-scoped header refreshes: the dogear refresh region, minute, charging, network and resume timers.
return function(ctx)
    local Blitbuffer = require("ffi/blitbuffer")
    local Size = require("ui/size")
    local Geom = require("ui/geometry")
    local Device = require("device")
    local UIManager = require("ui/uimanager")
    local ReaderThemes = require("common/reader/themes")
    local Screen = Device.screen
    local ReaderDogear = require("apps/reader/modules/readerdogear")
    local ReaderUI = require("apps/reader/readerui")
    local zen_plugin, DBG, should_show, is_view_active_top = ctx.plugin, ctx.DBG, ctx.should_show, ctx.is_view_active_top
    local RESUME_REFRESH_ITEMS, MINUTE_REFRESH_ITEMS = ctx.RESUME_REFRESH_ITEMS, ctx.MINUTE_REFRESH_ITEMS
    local buildHeader, freeHeaderCache, slotsContaining = ctx.buildHeader, ctx.freeHeaderCache, ctx.slotsContaining
    local itemValues, changedItems = ctx.itemValues, ctx.changedItems
    local _charging_refresh_timer
    local _resume_refresh_timer
    local repaintHeaderSlots, repaintActiveHeaderSlots

    local function offsetSlotRegions(slot_regions, x, y)
        local result = {}
        for slot, region in pairs(slot_regions or {}) do
            result[slot] = Geom:new{
                x = x + region.x, y = y + region.y, w = region.w, h = region.h,
            }
        end
        return result
    end

    local function unionRegions(first, second)
        if not first then return second end
        if not second then return first end
        local x = math.min(first.x, second.x)
        local y = math.min(first.y, second.y)
        return Geom:new{
            x = x,
            y = y,
            w = math.max(first.x + first.w, second.x + second.w) - x,
            h = math.max(first.y + first.h, second.y + second.h) - y,
        }
    end

    if not ReaderDogear._zen_top_status_bar_refresh_patched then
        ReaderDogear._zen_top_status_bar_refresh_patched = true
        local orig_getRefreshRegion = ReaderDogear.getRefreshRegion
        ReaderDogear.getRefreshRegion = function(self)
            local region = orig_getRefreshRegion(self)
            return should_show(self.view) and unionRegions(region, self.view._zen_header_dimen) or region
        end
    end

    -- Rebuilds the header, but clears and flushes only slots containing the
    -- given items or any other tracked item whose value changed since the last paint.
    function repaintHeaderSlots(view, item_keys)
        if not should_show(view) then return end
        local top_widget = UIManager:getTopmostVisibleWidget()
        if not (top_widget == view.ui or top_widget == (view.ui and view.ui.show_parent)) then return end
        if not view._zen_header_dimen then
            DBG("repaintHeaderSlots SKIP: no _zen_header_dimen (paintTo never ran?)")
            return
        end
        if not view.ui then
            DBG("repaintHeaderSlots SKIP: view.ui is nil")
            return
        end
        local cfg2 = zen_plugin and zen_plugin.config and zen_plugin.config.reader_top_status_bar
        local header, _widgets, header_h, screen_width, relative_slots, values = buildHeader(view)
        if not header then
            DBG("repaintHeaderSlots SKIP: buildHeader returned nil")
            return
        end
        values = values or itemValues(view, RESUME_REFRESH_ITEMS)
        local previous = view._zen_header_values or {}
        local keys = { unpack(item_keys) }
        for key, value in pairs(values) do
            if previous[key] ~= value then keys[#keys + 1] = key end
        end
        local target_slots = slotsContaining(cfg2, keys)
        if #target_slots == 0 then return end
        local show_border = type(cfg2) == "table" and cfg2.show_bottom_border
        local total_h = header_h + (show_border and Size.line.medium or 0)

        local dimen = view._zen_header_dimen
        dimen.h = total_h
        dimen.w = screen_width
        local current_slots = offsetSlotRegions(relative_slots, dimen.x, dimen.y)
        local previous_slots = view._zen_header_slots or {}
        local refresh_regions = {}
        for _i, slot in ipairs(target_slots) do
            local region = unionRegions(previous_slots[slot], current_slots[slot])
            if region then table.insert(refresh_regions, region) end
        end
        view._zen_header_slots = current_slots
        view._zen_header_values = values
        if #refresh_regions == 0 then return end

        local refresh_dither = top_widget and top_widget.dithered or nil
        local bb = Screen.bb
        if bb then
            local page_buffer = view.render_mode == nil and view.document and view.document.buffer
            local offset = view.state and view.state.offset
            local background = type(ReaderThemes.getBackgroundColor) == "function"
                and ReaderThemes.getBackgroundColor(zen_plugin) or Blitbuffer.COLOR_WHITE
            for _i, region in ipairs(refresh_regions) do
                if page_buffer and offset then
                    -- Restore the rendered backdrop with the page's exact colors and inversion.
                    bb:blitFrom(page_buffer, region.x, region.y,
                        region.x - dimen.x - offset.x, region.y - dimen.y - offset.y, region.w, region.h)
                else
                    bb:paintRectRGB32(region.x, region.y, region.w, region.h, background)
                end
            end
        end
        -- Clip unchanged slots to avoid darkening antialiased text on repeated paints.
        for _i, region in ipairs(refresh_regions) do
            local viewport = Screen.bb:viewport(region.x, region.y, region.w, region.h)
            header:paintTo(viewport, dimen.x - region.x, dimen.y - region.y)
            viewport:free()
        end
        if view.dogear_visible and view.dogear and type(view.dogear.paintTo) == "function" then
            view.dogear:paintTo(Screen.bb, dimen.x, dimen.y)
        end
        for _i, region in ipairs(refresh_regions) do
            UIManager:setDirty(nil, "ui", region, refresh_dither)
        end
    end

    local function activeReaderView(rui)
        local reader = rui and rui.view and rui or ReaderUI.instance
        return reader and reader.view
    end

    -- Repaints only when one of item_keys changed since the last paint.
    function repaintActiveHeaderSlots(item_keys, rui, repaint_reader)
        local view = activeReaderView(rui)
        if not (view and view.ui and view.ui.document) or not should_show(view)
                or not is_view_active_top(view) then return end
        local changed = changedItems(view, item_keys)
        if #changed == 0 then return end
        if repaint_reader then
            -- Match page turns: repaint the page and transparent header together.
            DBG("resume reader repaint", "mode=ui")
            UIManager:setDirty(view.ui.show_parent or view.ui, "ui")
        else
            repaintHeaderSlots(view, changed)
        end
    end

    local function autoRefresh()
        local view = activeReaderView()
        local cfg2 = zen_plugin and zen_plugin.config and zen_plugin.config.reader_top_status_bar
        if not (view and view.ui and view.ui.document) or not should_show(view)
                or #slotsContaining(cfg2, MINUTE_REFRESH_ITEMS) == 0 then
            ctx.autoRefresh = nil
            return
        end
        repaintActiveHeaderSlots(MINUTE_REFRESH_ITEMS)
        local t = os.date("*t")
        UIManager:scheduleIn(61 - t.sec, autoRefresh)
    end

    local function armAutoRefresh()
        if ctx.autoRefresh then return end -- autoRefresh disarms itself once no minute item is configured
        local cfg2 = zen_plugin and zen_plugin.config and zen_plugin.config.reader_top_status_bar
        if #slotsContaining(cfg2, MINUTE_REFRESH_ITEMS) == 0 then return end
        ctx.autoRefresh = autoRefresh
        local t = os.date("*t")
        UIManager:scheduleIn(61 - t.sec, ctx.autoRefresh)
    end

    local function cancelRefreshTimers(clear_auto_refresh)
        if ctx.autoRefresh then
            UIManager:unschedule(ctx.autoRefresh)
            if clear_auto_refresh then ctx.autoRefresh = nil end
        end
        if _charging_refresh_timer then UIManager:unschedule(_charging_refresh_timer) end
        if _resume_refresh_timer then UIManager:unschedule(_resume_refresh_timer) end
        if ctx.disk_refresh then UIManager:unschedule(ctx.disk_refresh) end
        _charging_refresh_timer, _resume_refresh_timer, ctx.disk_refresh = nil, nil, nil
    end

    local function scheduleChargingRefresh(rui)
        local view = activeReaderView(rui)
        if not should_show(view) then return end
        if _charging_refresh_timer then
            UIManager:unschedule(_charging_refresh_timer)
        end
        _charging_refresh_timer = function()
            _charging_refresh_timer = nil
            repaintActiveHeaderSlots({ "battery", "battery_icon", "battery_percent" })
        end
        UIManager:scheduleIn(1.5, _charging_refresh_timer)
    end

    if not ReaderUI._zen_top_status_bar_refresh_patched then
        ReaderUI._zen_top_status_bar_refresh_patched = true

        local orig_onSuspend = ReaderUI.onSuspend
        ReaderUI.onSuspend = function(rui, ...)
            if orig_onSuspend then orig_onSuspend(rui, ...) end
            cancelRefreshTimers(false)
        end

        local orig_onResume = ReaderUI.onResume
        ReaderUI.onResume = function(rui, ...)
            if orig_onResume then orig_onResume(rui, ...) end
            local view = activeReaderView(rui)
            if not should_show(view) or not ctx.autoRefresh then return end
            DBG("onResume fired, _autoRefresh=armed",
                "view._zen_header_dimen=", view._zen_header_dimen and "present" or "nil",
                "view.ui=", view.ui and "present" or "nil")
            UIManager:unschedule(ctx.autoRefresh)
            if _resume_refresh_timer then UIManager:unschedule(_resume_refresh_timer) end
            local repaint_reader = view.render_mode == nil and Device:isKindle()
                and Device:hasColorScreen() and ReaderThemes.getBackgroundColor(zen_plugin)
            -- One settled pass for values that changed while asleep.
            _resume_refresh_timer = function()
                _resume_refresh_timer = nil
                repaintActiveHeaderSlots(RESUME_REFRESH_ITEMS, nil, repaint_reader)
            end
            UIManager:scheduleIn(1.8, _resume_refresh_timer)
            local now_t = os.date("*t")
            UIManager:scheduleIn(61 - now_t.sec, ctx.autoRefresh)
        end

        local orig_onCharging = ReaderUI.onCharging
        ReaderUI.onCharging = function(rui, ...)
            if orig_onCharging then orig_onCharging(rui, ...) end
            scheduleChargingRefresh(rui)
        end

        local orig_onNotCharging = ReaderUI.onNotCharging
        ReaderUI.onNotCharging = function(rui, ...)
            if orig_onNotCharging then orig_onNotCharging(rui, ...) end
            scheduleChargingRefresh(rui)
        end

        local orig_onNetworkConnected = ReaderUI.onNetworkConnected
        ReaderUI.onNetworkConnected = function(rui, ...)
            if orig_onNetworkConnected then orig_onNetworkConnected(rui, ...) end
            repaintActiveHeaderSlots({ "wifi" }, rui)
        end

        local orig_onNetworkDisconnected = ReaderUI.onNetworkDisconnected
        ReaderUI.onNetworkDisconnected = function(rui, ...)
            if orig_onNetworkDisconnected then orig_onNetworkDisconnected(rui, ...) end
            repaintActiveHeaderSlots({ "wifi" }, rui)
        end

        local orig_onNetworkStateChanged = ReaderUI.onNetworkStateChanged
        ReaderUI.onNetworkStateChanged = function(rui, ...)
            if orig_onNetworkStateChanged then orig_onNetworkStateChanged(rui, ...) end
            repaintActiveHeaderSlots({ "wifi" }, rui)
        end

        local orig_onBluetoothStateChanged = ReaderUI.onBluetoothStateChanged
        ReaderUI.onBluetoothStateChanged = function(rui, ...)
            if orig_onBluetoothStateChanged then orig_onBluetoothStateChanged(rui, ...) end
            repaintActiveHeaderSlots({ "bluetooth" }, rui)
        end

        local orig_onClose = ReaderUI.onClose
        ReaderUI.onClose = function(rui, ...)
            cancelRefreshTimers(true)
            freeHeaderCache(rui and rui.view)
            if orig_onClose then return orig_onClose(rui, ...) end
        end
    end

    ctx.repaintActiveHeaderSlots, ctx.offsetSlotRegions = repaintActiveHeaderSlots, offsetSlotRegions
    ctx.armAutoRefresh = armAutoRefresh
end
