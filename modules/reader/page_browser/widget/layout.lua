-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- updateLayout: reserves the bottom panel, runs the native layout around it, then builds the tab's view.
return function(ctx)
    local Event = require("ui/event")
    local Geom = require("ui/geometry")
    local VerticalGroup = require("ui/widget/verticalgroup")
    local VerticalSpan = require("ui/widget/verticalspan")
    local FrameContainer = require("ui/widget/container/framecontainer")
    local OverlapGroup = require("ui/widget/overlapgroup")
    local Blitbuffer = require("ffi/blitbuffer")
    local Size = require("ui/size")
    local References = require("modules/reader/references/api")
    local logger = require("common/core/zen_logger").new("page_browser")
    local Screen = require("device").screen
    local settings_panel_height = 226
    local PageBrowserWidget = ctx.PageBrowserWidget
    local _plugin_ref, panel_height, preview_padding = ctx.plugin, ctx.panel_height, ctx.preview_padding
    local is_content_tab, is_full_page = ctx.is_content_tab, ctx.is_full_page
    local preview_divider, header_divider = ctx.preview_divider, ctx.header_divider
    local force_grid_size, drop_page_num_widgets = ctx.force_grid_size, ctx.drop_page_num_widgets
    local current_focus_id, unfocus_current = ctx.current_focus_id, ctx.unfocus_current
    local rebuild_focus_layout, update_visible_pages = ctx.rebuild_focus_layout, ctx.update_visible_pages
    local pad_header, header, layout_browser_panel = ctx.pad_header, ctx.header, ctx.layout_browser_panel

    -- 2. Patch updateLayout: swap BookMapRow ribbon for ZenSlider+labels.
    local _orig_updateLayout = PageBrowserWidget.updateLayout

    local function reset_layout(self)
        pad_header(self)
        self._zen_page_actions = nil
        self._zen_controls_state = self._zen_row_panel and self._zen_row_panel._reader_controls_state
            or self._zen_controls_state
        if self._zen_full_page_preview then
            self._zen_full_page_preview:free()
            self._zen_full_page_preview = nil
        end
        if self._zen_content_panel then
            self._zen_content_panel:free()
            self._zen_content_panel = nil
        end
    end

    -- Content tabs replace grid and panel with one full-height panel.
    local function layout_content_tab(self)
        if self._zen_row_panel then self._zen_row_panel:free(); self._zen_row_panel = nil end
        if self.requests_batch_id then self.ui.thumbnail:cancelPageThumbnailRequests(self.requests_batch_id) end
        self._zen_slider = nil
        local panel = require("modules/reader/page_browser/panels").build(self, self._zen_active_tab,
            self.dimen.w, self.dimen.h - self.title_bar_h - self._zen_header_top_padding, function(page, item)
                self:onClose(true)
                if self.ui.link then self.ui.link:addCurrentLocationToStack() end
                if item and item._zen_bookmark then
                    self.ui.bookmark:gotoBookmark(item.page, item.pos0)
                else
                    self.ui:handleEvent(Event:new("GotoPage", page))
                end
            end)
        -- A plugin's panel that can't be shown.
        if not panel then return self:_zenSelectTab(require("modules/reader/page_browser/tabs").fallback(_plugin_ref.config)) end
        self._zen_content_panel = panel
        self[1] = FrameContainer:new{
            width = self.dimen.w, height = self.dimen.h, padding = 0, margin = 0,
            bordersize = 0, background = Blitbuffer.COLOR_WHITE,
            VerticalGroup:new{ header(self), panel,
                VerticalSpan:new{ width = self._zen_header_top_padding } },
        }
        rebuild_focus_layout(self)
    end

    -- Panel height is measured up front so _orig_updateLayout sizes the grid around it (no thumbnail overlap).
    local function measure_panel(self, is_aa)
        local controls_h = math.min(Screen:scaleBySize(is_aa and settings_panel_height or panel_height),
            math.floor(self.dimen.h * 0.45))
        local actions = not is_aa and References.actions(self.ui, function() self:onClose(true) end) or {}
        self._zen_page_actions = #actions > 0
            and require("modules/reader/page_browser/page_actions").new(actions, self.dimen.w) or nil
        local actions_h = self._zen_page_actions and self._zen_page_actions:getSize().h or 0
        local zen_panel_h = controls_h + actions_h
        return controls_h, actions_h, zen_panel_h
    end

    -- Set span_height so the native row_height formula yields our panel height; restored after _orig_updateLayout.
    local function run_native_layout(self, zen_panel_h, top_pad)
        local nb_toc_pre
        if self.ui.handmade and self.ui.handmade:isHandmadeTocEnabled() then
            nb_toc_pre = self.ui.doc_settings:readSetting("page_browser_toc_depth_handmade_toc") or self.max_toc_depth
        else
            nb_toc_pre = self.ui.doc_settings:readSetting("page_browser_toc_depth") or self.max_toc_depth
        end
        nb_toc_pre = nb_toc_pre or 0
        local stats_on = self.ui.statistics and self.ui.statistics:isEnabled()
        local psr      = (not stats_on and nb_toc_pre > 0) and 0.2 or 1
        local BookMapRow = require("ui/widget/bookmapwidget").BookMapRow
        local border2    = 2 * BookMapRow.pages_frame_border
        local factor     = nb_toc_pre + psr + 1
        -- Solve: factor * span_height + border2 = zen_panel_h + top_pad
        local target_span = math.max(1, math.floor((zen_panel_h + top_pad - border2) / factor))
        local orig_span_h = self.span_height
        self.span_height  = target_span

        -- _orig_updateLayout UNCONDITIONALLY overwrites self.nb_cols/nb_rows
        -- by reading from doc_settings (key: "page_browser_nb_cols/rows").
        -- Temporarily patch those keys so our forced layout survives.
        local ds = self.ui and self.ui.doc_settings
        local _saved_ds_cols, _saved_ds_rows, _zen_ds_patched
        if self._zen_nb_cols_override then
            local nc = self._zen_nb_cols_override
            local nr = self._zen_nb_rows_override or nc
            self._zen_nb_cols_override = nil
            self._zen_nb_rows_override = nil
            logger.dbg("forcing cols=", nc, "rows=", nr)
            if ds then
                _saved_ds_cols = ds:readSetting("page_browser_nb_cols")
                _saved_ds_rows = ds:readSetting("page_browser_nb_rows")
                logger.dbg("saved ds cols=", _saved_ds_cols, "rows=", _saved_ds_rows)
                ds:saveSetting("page_browser_nb_cols", nc)
                ds:saveSetting("page_browser_nb_rows", nr)
                _zen_ds_patched = true
            else
                -- no doc_settings: set directly (won't be overwritten)
                self.nb_cols = nc
                self.nb_rows = nr
            end
        end

        -- Reset cached tile size; the new layout will re-seed it on
        -- the first showTile call.
        self._zen_tile_size = nil

        _orig_updateLayout(self)

        logger.dbg("after orig nb_cols=", self.nb_cols, "nb_rows=", self.nb_rows, "nb_grid_items=", self.nb_grid_items)

        -- Restore span_height so the detached BookMapRow is self-consistent.
        self.span_height = orig_span_h
        -- Restore doc_settings to original values (undo temporary patch).
        -- If the key didn't exist before, delete it rather than saveSetting(nil).
        if _zen_ds_patched and ds then
            if _saved_ds_cols ~= nil then
                ds:saveSetting("page_browser_nb_cols", _saved_ds_cols)
            else
                ds:delSetting("page_browser_nb_cols")
            end
            if _saved_ds_rows ~= nil then
                ds:saveSetting("page_browser_nb_rows", _saved_ds_rows)
            else
                ds:delSetting("page_browser_nb_rows")
            end
            logger.dbg("restored ds cols=", _saved_ds_cols, "rows=", _saved_ds_rows)
        end
    end

    -- Our paintTo draws the page badges: clear show_pagenum so showTile stops adding native page numbers,
    -- and drop the ones the update inside _orig_updateLayout already added.
    local function strip_native_page_numbers(self)
        for i = 1, (self.nb_grid_items or 0) do
            if self.grid[i] then
                self.grid[i].show_pagenum = false
            end
        end
        drop_page_num_widgets(self)
    end

    local function cache_scrub_regions(self, top_pad)
        -- After _orig_updateLayout: row_height ≈ zen_panel_h + top_pad, grid (OverlapGroup) fills
        -- screen_h - title_h - zen_panel_h - top_pad, row (CenterContainer) stays detached.

        -- Cache the grid screen region for targeted dirty calls while
        -- scrubbing.  Expand by Size.border.thin on the top edge so that
        -- the first row's border overflow is included in every screen flush.
        local _gd_bs = Size.border.thin
        local _scrub_top = math.max(0, self.dimen.y + (self.title_bar_h or 0) + top_pad - _gd_bs)
        self._zen_grid_dimen = Geom:new{
            x = self.dimen.x,
            y = _scrub_top,
            w = self.grid_width or self.dimen.w,
            h = (self.grid_height or 0) + _gd_bs,
        }
        -- Combined region covering grid + panel (including the slider).
        -- Using one dirty call with the correct waveform is crucial: the
        -- "fast" (A2) waveform is black/white-only and corrupts the gray
        -- badge backgrounds; "ui" (GL16) handles gray correctly.
        self._zen_scrub_dimen = Geom:new{
            x = self.dimen.x,
            y = _scrub_top,
            w = self.dimen.w,
            h = self.dimen.h + self.dimen.y - _scrub_top,
        }
    end

    -- Aa tab: reader controls under the grid, or under a full-page preview.
    local function layout_controls_tab(self, controls_h, zen_panel_h, top_pad, desired_focus_id)
        if not self.ui.menu.createZenReaderControlsPanel then
            require("modules/interface/reader_controls").apply(_plugin_ref)
        end
        local panel = self.ui.menu:createZenReaderControlsPanel{
            ui = self.ui, width = self.dimen.w, height = controls_h,
            state = self._zen_controls_state,
            padding_bottom = self._zen_header_top_padding,
            show_parent = self, close_callback = function() self:onClose() end,
            on_change = function() self:_zenRefreshPreview() end,
            on_layout_changed = function() rebuild_focus_layout(self) end,
        }
        panel.overlap_offset = { 0, self.dimen.h - controls_h }
        self._zen_row_panel = panel
        self._zen_controls_state = panel._reader_controls_state
        self._zen_panel_h = zen_panel_h
        self._zen_slider = nil
        if is_full_page(self) then
            self.ui.thumbnail:cancelPageThumbnailRequests(self.requests_batch_id)
            local preview = require("modules/reader/widgets/page_browser_preview"):new{
                ui = self.ui, width = self.dimen.w, height = self.dimen.h,
                top = self.title_bar_h + top_pad, bottom = zen_panel_h,
                page = self:_zenFocusedDocumentPage(),
                callback = function() self:_zenOpenFocusedPage() end,
            }
            self._zen_full_page_preview = preview
            self[1] = FrameContainer:new{
                width = self.dimen.w, height = self.dimen.h, padding = 0, margin = 0,
                bordersize = 0, background = Blitbuffer.COLOR_WHITE,
                OverlapGroup:new{
                    dimen = Geom:new{ w = self.dimen.w, h = self.dimen.h }, preview,
                    FrameContainer:new{
                        width = self.dimen.w, height = preview.top, bordersize = 0, padding = 0,
                        background = Blitbuffer.COLOR_WHITE,
                        VerticalGroup:new{ align = "center", header(self),
                            VerticalSpan:new{ width = top_pad } },
                    },
                    FrameContainer:new{
                        width = self.dimen.w, height = controls_h, bordersize = 0, padding = 0,
                        background = Blitbuffer.COLOR_WHITE,
                        overlap_offset = { 0, self.dimen.h - controls_h }, panel,
                    },
                    preview_divider(self, self.dimen.h - controls_h),
                    header_divider(self, top_pad),
                },
            }
            self._zen_rebuilding_focus_layout = nil
            rebuild_focus_layout(self, desired_focus_id)
            return
        end
        self[1] = FrameContainer:new{
            width = self.dimen.w, height = self.dimen.h, padding = 0, margin = 0,
            bordersize = 0, background = Blitbuffer.COLOR_WHITE,
            OverlapGroup:new{
                dimen = Geom:new{ w = self.dimen.w, h = self.dimen.h },
                VerticalGroup:new{ align = "center", header(self),
                    VerticalSpan:new{ width = top_pad }, self.grid }, panel,
                preview_divider(self, self.dimen.h - controls_h),
                header_divider(self, top_pad),
            },
        }
        self._zen_rebuilding_focus_layout = nil
        rebuild_focus_layout(self, desired_focus_id)
    end

    PageBrowserWidget.updateLayout = function(self)
        reset_layout(self)
        if is_content_tab(self._zen_active_tab) then
            layout_content_tab(self)
            return
        end
        local desired_focus_id = current_focus_id(self)
        if self._zen_focus_enabled then
            unfocus_current(self)
            self._zen_rebuilding_focus_layout = true
        end
        update_visible_pages(self)
        if not self._zen_panel_only_rebuild and not self._zen_nb_cols_override then
            force_grid_size(self)
        end
        -- Free any panel we built in a previous updateLayout call.
        if self._zen_row_panel then
            if self._zen_row_panel.free then self._zen_row_panel:free() end
            self._zen_row_panel = nil
        end

        local is_aa = self._zen_active_tab == "aa"
        local controls_h, actions_h, zen_panel_h = measure_panel(self, is_aa)

        -- When _zen_panel_only_rebuild is set (second call during init, no
        -- layout change needed), skip _orig_updateLayout entirely so the
        -- async tile rendering queue started by the first call is not
        -- cancelled and restarted, which caused ~11s delays on slow devices.
        local top_pad = Screen:scaleBySize(preview_padding)
        if self._zen_panel_only_rebuild then
            logger.dbg("panel-only rebuild, skipping _orig_updateLayout")
        else
            run_native_layout(self, zen_panel_h, top_pad)
        end
        strip_native_page_numbers(self)
        cache_scrub_regions(self, top_pad)
        if is_aa then
            layout_controls_tab(self, controls_h, zen_panel_h, top_pad, desired_focus_id)
            return
        end
        layout_browser_panel(self, zen_panel_h, actions_h, top_pad, desired_focus_id)
    end
end
