-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

local Features = require("common/core/features")
---@param zen_plugin ZenPlugin
local function apply_reader_top_status_bar(zen_plugin)
    -- Three-zone reader header: left/center/right lists of item keys (config.reader_top_status_bar),
    -- painted by wrapping ReaderView.paintTo.

    local Blitbuffer    = require("ffi/blitbuffer")
    local Size     = require("ui/size")
    local Geom     = require("ui/geometry")
    local Device   = require("device")
    local UIManager = require("ui/uimanager")
    local ReaderThemes = require("common/reader/themes")
    local Screen = Device.screen
    local CreDocument = require("document/credocument")
    local ReaderTypeset = require("apps/reader/modules/readertypeset")
    local ReaderView = require("apps/reader/modules/readerview")
    local ReaderStatusBar = require("common/reader/status_bar")
    local HighlightViewport = require("modules/reader/selection/highlight_viewport")
    local _ReaderView_paintTo_orig = ReaderView.paintTo

    ReaderStatusBar.disableKoreaderAltStatusBar(nil, zen_plugin and zen_plugin.ui)

    local logger = require("common/core/zen_logger").new("modules/reader/status_bar")
    local DBG = function(...) logger.dbg("", ...) end

    local function is_enabled()
        local plugin = zen_plugin
        return Features.enabled(plugin, "reader_top_status_bar")
    end

    -- Bottom bar toggled off (tap/gesture) while it has something to show.
    local function footer_toggled_off(footer)
        if not (footer and footer.mode_list) or footer.mode ~= footer.mode_list.off then return false end
        if footer.has_no_mode and footer.settings.disable_progress_bar then return false end
        if ReaderStatusBar.getTapHide(zen_plugin) == "bottom" then return false end
        local fcfg = zen_plugin and zen_plugin.config and zen_plugin.config.reader_footer
        return not (type(fcfg) == "table" and fcfg.status_bar_enabled == false)
    end

    local function should_show(view)
        if not is_enabled() or not view or footer_toggled_off(view.footer)
                or ReaderStatusBar.isTopBarTapHidden(zen_plugin, view.footer) then return false end
        if view.render_mode ~= nil then
            local cfg = zen_plugin and zen_plugin.config and zen_plugin.config.reader_top_status_bar
            return type(cfg) == "table" and not cfg.hide_in_cbz
        end
        return view.view_mode == "page" or HighlightViewport.isScrolling(view)
    end

    local function header_text_color()
        return ReaderThemes.getTextColor(zen_plugin) or Blitbuffer.COLOR_BLACK
    end

    local function is_view_active_top(view)
        if not (view and view.ui) then return false end
        local top_widget = UIManager:getTopmostVisibleWidget()
        if not top_widget then return false end
        if top_widget == view.ui or top_widget == view.ui.show_parent then
            return true
        end
        local highlight = view.ui.highlight
        if highlight and top_widget == highlight.highlight_dialog then return true end
        local parent = top_widget.show_parent
        return parent ~= nil and (parent == view.ui or parent == view.ui.show_parent)
    end

    -- Items whose painted values are tracked so timers refresh only changed slots.
    local RESUME_REFRESH_ITEMS = {
        "time", "wifi", "bluetooth", "battery", "battery_icon", "battery_percent",
        "frontlight", "ram", "disk", "incognito",
    }
    local MINUTE_REFRESH_ITEMS = { "time", "battery", "battery_icon", "battery_percent" }
    local TRACKED_SET = {}
    for _i, key in ipairs(RESUME_REFRESH_ITEMS) do TRACKED_SET[key] = true end

    -- Shared with the parts: each builder reads what it needs and adds what it defines. autoRefresh holds the
    -- armed minute timer, so suspend/resume can cancel/restart it.
    local ctx = {
        plugin = zen_plugin, DBG = DBG, is_enabled = is_enabled, should_show = should_show,
        header_text_color = header_text_color, is_view_active_top = is_view_active_top,
        RESUME_REFRESH_ITEMS = RESUME_REFRESH_ITEMS, MINUTE_REFRESH_ITEMS = MINUTE_REFRESH_ITEMS,
        TRACKED_SET = TRACKED_SET,
    }
    require("modules/reader/status_bar/items")(ctx)
    require("modules/reader/status_bar/border")(ctx)
    require("modules/reader/status_bar/slots")(ctx)
    require("modules/reader/status_bar/header")(ctx)
    require("modules/reader/status_bar/refresh")(ctx)
    local getReservedHeaderHeight, buildHeader, paintBottomBorder = ctx.getReservedHeaderHeight, ctx.buildHeader,
        ctx.paintBottomBorder
    local offsetSlotRegions, itemValues = ctx.offsetSlotRegions, ctx.itemValues

    if not CreDocument._zen_top_status_bar_margins_patched then
        CreDocument._zen_top_status_bar_margins_patched = true
        local orig_setPageMargins = CreDocument.setPageMargins
        CreDocument.setPageMargins = function(self, left, top, right, bottom)
            local reserve = tonumber(self._zen_top_status_bar_margin_reserve) or 0
            self._zen_top_status_bar_base_top_margin = top
            self._zen_top_status_bar_reserved_height = reserve
            return orig_setPageMargins(self, left, top + reserve, right, bottom)
        end
    end

    if not ReaderTypeset._zen_top_status_bar_margins_patched then
        ReaderTypeset._zen_top_status_bar_margins_patched = true
        local orig_onSetPageMargins = ReaderTypeset.onSetPageMargins
        ReaderTypeset.onSetPageMargins = function(self, margins, ...)
            local document = self.ui and self.ui.document
            if document then
                document._zen_top_status_bar_margin_reserve = self.view
                    and self.view.view_mode == "page" and getReservedHeaderHeight() or 0
            end
            local result = orig_onSetPageMargins(self, margins, ...)
            if document then document._zen_top_status_bar_margin_reserve = nil end
            return result
        end
    end

    local ReaderFooter = require("apps/reader/modules/readerfooter")
    if not ReaderFooter._zen_top_status_bar_toggle_patched then
        ReaderFooter._zen_top_status_bar_toggle_patched = true
        local orig_applyFooterMode = ReaderFooter.applyFooterMode
        ReaderFooter.applyFooterMode = function(self, ...)
            local result = orig_applyFooterMode(self, ...)
            -- Callers set self.mode before calling, so compare with the last applied state.
            local view = self.view
            local was_off = self._zen_top_bar_footer_off
            self._zen_top_bar_footer_off = view and footer_toggled_off(self) -- view.footer is unset during init
            -- Callers only refresh the footer rect; refresh the header with it.
            if was_off ~= nil and is_enabled() and self._zen_top_bar_footer_off ~= was_off then
                local h = getReservedHeaderHeight()
                if h > 0 then
                    UIManager:setDirty(view.dialog, "ui", Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = h })
                end
            end
            return result
        end
    end

    if not ReaderView._zen_top_status_bar_view_mode_patched then
        ReaderView._zen_top_status_bar_view_mode_patched = true
        local orig_onSetViewMode = ReaderView.onSetViewMode
        ReaderView.onSetViewMode = function(self, new_mode, ...)
            local previous_mode = self.view_mode
            local result = orig_onSetViewMode(self, new_mode, ...)
            local typeset = self.ui and self.ui.typeset
            local highlight = self.ui and self.ui.highlight
            -- Corner selection temporarily scrolls; UpdatePos would drop its active touch.
            if previous_mode ~= self.view_mode and typeset and typeset.unscaled_margins
                    and not (highlight and highlight.restore_page_mode_func) then
                typeset:onSetPageMargins(typeset.unscaled_margins)
            end
            return result
        end
    end

    ReaderView.paintTo = function(self, bb, x, y)
        _ReaderView_paintTo_orig(self, bb, x, y)
        if bb ~= Screen.bb then return end -- offscreen renders, e.g. page-browser thumbnails
        local footer = self.footer
        if footer and footer._zen_top_bar_footer_off == nil then -- all_at_once init skips applyFooterMode
            footer._zen_top_bar_footer_off = footer_toggled_off(footer)
        end
        local cfg2 = zen_plugin and zen_plugin.config and zen_plugin.config.reader_top_status_bar
        if not should_show(self) then
            if ctx.autoRefresh then
                UIManager:unschedule(ctx.autoRefresh)
                ctx.autoRefresh = nil
            end
            return
        end
        if not self.document then return end
        -- Guard: don't paint when reader is not active (allow overlays that
        -- belong to this ReaderUI via show_parent, e.g., AutoDim on resume).
        if not is_view_active_top(self) then
            return
        end

        local header, _widgets, header_h, screen_width, slot_regions, values = buildHeader(self)
        if not header then
            DBG("paintTo: buildHeader returned nil, skipping header paint")
            return
        end

        header:paintTo(bb, x, y)

        if type(cfg2) == "table" and cfg2.show_bottom_border then
            paintBottomBorder(bb, x, y + header_h, screen_width, cfg2, self)
            header_h = header_h + Size.line.medium
        end

        -- Store geometry for slot-scoped autonomous refreshes.
        self._zen_header_dimen = Geom:new{ x = x, y = y, w = screen_width, h = header_h }
        self._zen_header_slots = offsetSlotRegions(slot_regions, x, y)
        self._zen_header_values = values or itemValues(self, RESUME_REFRESH_ITEMS)

        -- Periodic refresh aligned with KOReader's footer minute tick.
        ctx.armAutoRefresh()
    end
end

return { apply = apply_reader_top_status_bar }
