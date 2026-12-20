-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Rendering: update() around the native one, tile refresh suppression, preloads and the page badges.
return function(ctx)
    local UIManager = require("ui/uimanager")
    local Font = require("ui/font")
    local TextWidget = require("ui/widget/textwidget")
    local Blitbuffer = require("ffi/blitbuffer")
    local Size = require("ui/size")
    local References = require("modules/reader/references/api")
    local logger = require("common/core/zen_logger").new("page_browser")
    local Screen = require("device").screen
    local PageBrowserWidget = ctx.PageBrowserWidget
    local preview_padding = ctx.preview_padding
    local is_full_page, is_content_tab, content_rtl = ctx.is_full_page, ctx.is_content_tab, ctx.content_rtl
    local current_focus_id, rebuild_focus_layout = ctx.current_focus_id, ctx.rebuild_focus_layout
    local configure_carousel_grid, get_badge_bottom = ctx.configure_carousel_grid, ctx.get_badge_bottom
    local visible_page_raw, page_progress_text = ctx.visible_page_raw, ctx.page_progress_text
    local get_page_display_text, drop_page_num_widgets = ctx.get_page_display_text, ctx.drop_page_num_widgets

    -- 3. Update slider/labels whenever the focus page changes.
    local _orig_update = PageBrowserWidget.update
    PageBrowserWidget.update = function(self)
        if is_full_page(self) then
            if self._zen_full_page_preview then
                self._zen_full_page_preview:setPage(self:_zenFocusedDocumentPage())
            end
            if not self._zen_rebuilding_focus_layout then rebuild_focus_layout(self) end
            UIManager:setDirty(self, "ui")
            return
        end
        local desired_focus_id = current_focus_id(self)
        logger.dbg("focus_page=", self.focus_page, "cur_page=", self.cur_page,
            "scrubbing=", self._zen_scrubbing, "post_scrub=", self._zen_post_scrub,
            "nb_grid_items=", self.nb_grid_items, "nb_pages=", self.nb_pages)
        configure_carousel_grid(self)
        -- First call (focus_page nil, from init): seed focus_page from cur_page, clamped so the grid never shows
        -- blank leading/trailing slots.
        local shift = self.focus_page_shift
        local items = self.nb_grid_items
        local total = self.nb_pages
        if self._zen_layout_mode ~= "carousel"
            and not self.focus_page and shift and items and total and total >= items then
            local fp     = self.cur_page or 1
            local min_fp = shift + 1
            local max_fp = math.max(min_fp, total - items + 1 + shift)
            self.focus_page = math.max(min_fp, math.min(max_fp, fp))
            logger.dbg("clamped focus_page to", self.focus_page)
        end

        -- Block showTile() from re-adding native page number widgets.
        for i = 1, (self.nb_grid_items or 0) do
            if self.grid[i] then self.grid[i].show_pagenum = false end
        end

        -- _orig_update writes BookMapRow into self.row (detached CenterContainer).
        -- When non-linear fragments are hidden, make its logical page slots
        -- request thumbnails for the matching linear document page instead.
        local t0 = os.clock()
        local thumbnail = self._zen_visible_pages and self.ui and self.ui.thumbnail
        local orig_get_thumbnail = thumbnail and thumbnail.getPageThumbnail
        local orig_has_hidden_flows = self.has_hidden_flows
        if orig_get_thumbnail then
            thumbnail.getPageThumbnail = function(thumb, page, ...)
                return orig_get_thumbnail(thumb, visible_page_raw(self, page), ...)
            end
            -- The native stripe overlay is for visible hidden fragments.
            self.has_hidden_flows = false
            self._zen_mapping_thumbnails = true
        end
        local restore_focus_layout = self._zen_focus_enabled
            and self._zen_focus_layout_ready and self.build_focus_layout
        if restore_focus_layout then self.build_focus_layout = false end
        local ok, err = pcall(_orig_update, self)
        if restore_focus_layout then self.build_focus_layout = true end
        if orig_get_thumbnail then
            thumbnail.getPageThumbnail = orig_get_thumbnail
            self.has_hidden_flows = orig_has_hidden_flows
            self._zen_mapping_thumbnails = nil
        end
        if not ok then error(err, 0) end

        -- Keep the next page that can enter from either edge warm. The
        -- native update already requests focus-1/focus/focus+1; KOReader's
        -- optional broader preloader covers these lookahead pages too.
        if self._zen_layout_mode == "carousel"
            and not G_reader_settings:isTrue("page_browser_preload_thumbnails") then
            local focus_page = self.focus_page or self.cur_page or 1
            self:preloadThumbnail(focus_page - 2, "preload carousel previous")
            self:preloadThumbnail(focus_page + 2, "preload carousel next")
        end

        self._zen_page_label_text_cache = nil
        self._zen_page_label_source = nil
        logger.perf("Original update completed", (os.clock() - t0) * 1000)

        -- Clean up any page num widgets that slipped through (e.g. async tiles).
        drop_page_num_widgets(self)

        -- Display info for the focus page.
        local fp    = self.focus_page or self.cur_page or 1
        local np    = self.nb_pages or 1
        local cp    = math.max(1, math.min(np, fp))

        if self._zen_slider then
            self._zen_slider.is_rtl = content_rtl(self)
            self._zen_slider:setValue(cp)
        end
        if self._zen_chap_label then
            local title = ""
            if self.ui and self.ui.toc then
                title = self.ui.toc:getTocTitleByPage(visible_page_raw(self, cp)) or ""
            end
            self._zen_chap_label:setText(title)
        end
        if self._zen_progress_label then
            self._zen_progress_label:setText(page_progress_text(self, cp))
        end
        if not self._zen_rebuilding_focus_layout then
            rebuild_focus_layout(self, desired_focus_id)
        end
    end

    -- 3a. showTile: cache the real tile size so scrubbing placeholders draw borders where tiles sit.
    local _orig_showTile = PageBrowserWidget.showTile
    local function show_tile(self, grid_idx, page, tile, do_refresh)
        local cur_page = self.cur_page
        local has_hidden_flows = self.has_hidden_flows
        if self._zen_layout_mode == "carousel" then
            self.cur_page = self.focus_page or cur_page
        end
        if self._zen_visible_pages then self.has_hidden_flows = false end
        local ok, result = pcall(_orig_showTile, self, grid_idx, page, tile, do_refresh)
        self.cur_page = cur_page
        self.has_hidden_flows = has_hidden_flows
        if not ok then error(result, 0) end
        return result
    end

    PageBrowserWidget.showTile = function(self, grid_idx, page, tile, do_refresh)
        local has_bitmap = tile and tile.bb ~= nil
        if tile and tile.bb and not self._zen_tile_size then
            self._zen_tile_size = {
                w = tile.bb:getWidth(),
                h = tile.bb:getHeight(),
            }
            logger.dbg("first tile bitmap seen, size", self._zen_tile_size.w, self._zen_tile_size.h)
        end
        -- No per-tile refreshes while scrubbing and for one repaint after (_zen_post_scrub, cleared by the next
        -- paintTo): each async tile would otherwise flash the panel.
        local suppressed = (self._zen_scrubbing or self._zen_post_scrub) and do_refresh
        logger.dbg("idx=", grid_idx, "page=", page, "has_bitmap=", has_bitmap,
            "do_refresh=", do_refresh, "suppressed=", suppressed ~= nil and suppressed ~= false,
            "scrubbing=", self._zen_scrubbing, "post_scrub=", self._zen_post_scrub)
        if suppressed then
            return show_tile(self, grid_idx, page, tile, false)
        end
        return show_tile(self, grid_idx, page, tile, do_refresh)
    end

    local _orig_preloadThumbnail = PageBrowserWidget.preloadThumbnail
    if _orig_preloadThumbnail then
        PageBrowserWidget.preloadThumbnail = function(self, page, dbg_msg)
            if not self._zen_visible_pages or self._zen_mapping_thumbnails then
                return _orig_preloadThumbnail(self, page, dbg_msg)
            end
            if page < 1 or page > self.nb_pages then return end
            self.ui.thumbnail:getPageThumbnail(
                visible_page_raw(self, page),
                self.grid_item_width,
                self.grid_item_height,
                self.requests_batch_id,
                function() end
            )
        end
    end

    -- 4. paintTo: suppress the viewfinder overlay; page-number badges.
    PageBrowserWidget.paintTo = function(self, bb, x, y)
        local InputContainer = require("ui/widget/container/inputcontainer")
        InputContainer.paintTo(self, bb, x, y)
        -- viewfinder border and row-lines intentionally omitted

        if is_full_page(self) then return end
        if is_content_tab(self._zen_active_tab) then return end
        if not (self.grid and self.focus_page) then return end

        local fp    = self.focus_page
        local shift = self.focus_page_shift or 0
        local np    = self.nb_pages or 1

        -- Grid top-left in blitbuffer coordinate space.
        -- OverlapGroup child 1 = VerticalGroup: header → span(top_pad) → grid.
        local title_h = self.title_bar_h
        local gx      = x
        local gy      = y + title_h + Screen:scaleBySize(preview_padding)

        local badge_face = Font:getFace("cfont", 13)
        local ph         = Screen:scaleBySize(4)   -- badge horiz padding
        local pv         = Screen:scaleBySize(2)   -- badge vert  padding
        local bg_color   = Blitbuffer.gray(0x33)   -- dark badge fill
        local fg_color   = Blitbuffer.gray(0xFF)   -- white badge text
        local gap_bot    = Screen:scaleBySize(3)   -- badge offset from thumb bottom

        -- paintPill: horizontal capsule (rounded left/right, flat top/bottom).
        -- Matches the library page-count badge.
        local function paintPill(bx, by, bw, bh, color)
            local r = bh / 2
            for row = 0, bh - 1 do
                local dy = math.abs(row + 0.5 - r)
                local dx = math.sqrt(math.max(0, r * r - dy * dy))
                local x0 = math.ceil(bx + r - dx)
                local x1 = math.floor(bx + bw - r + dx)
                local w  = x1 - x0
                if w > 0 then bb:paintRect(x0, by + row, w, 1, color) end
            end
        end

        -- Only iterate the real thumbnail slots (1..nb_grid_items).
        local n = self.nb_grid_items or 0
        for i = 1, n do
            local item = self.grid[i]
            if item and item.overlap_offset then
                local page_num = fp - shift + (i - 1)
                if page_num >= 1 and page_num <= np then
                    local ox = item.overlap_offset[1]
                    local oy = item.overlap_offset[2]
                    local sz = item:getSize()

                    -- While scrubbing: blank the cell then draw a bordered
                    -- placeholder sized to match the actual thumbnail.
                    if self._zen_scrubbing then
                        local bs = Size.border.thin
                        -- Erase full cell + overflow so stale thumbnail +
                        -- its border are completely hidden.
                        bb:paintRect(gx + ox - bs, gy + oy - bs,
                                     sz.w + 2 * bs, sz.h + 2 * bs,
                                     Blitbuffer.COLOR_WHITE)
                        -- Border sized to the cached tile pixel dimensions,
                        -- centred in the cell exactly as CenterContainer would.
                        -- Falls back to full cell until the first tile is seen.
                        local tw = (self._zen_tile_size and self._zen_tile_size.w) or sz.w
                        local th = (self._zen_tile_size and self._zen_tile_size.h) or sz.h
                        local pdx = math.floor((sz.w - tw) / 2)
                        local pdy = math.floor((sz.h - th) / 2)
                        bb:paintBorder(gx + ox + pdx - bs, gy + oy + pdy - bs,
                                       tw + 2 * bs, th + 2 * bs,
                                       bs, Blitbuffer.COLOR_BLACK, 0)
                    end

                    if not self._zen_scrubbing then
                        local thumb = item[1] and item[1][1]
                        local image = thumb and thumb.is_page_thumbnail and thumb[1]
                        local dimen = image and image.dimen
                        if dimen then
                            References.paintPin(self.ui, visible_page_raw(self, page_num), bb,
                                dimen.x, dimen.y, dimen.w, dimen.h)
                        end
                    end
                    local badge_bottom = get_badge_bottom(
                        self, item, sz.h, page_num == fp)
                    if badge_bottom then
                        local label = TextWidget:new{
                            text    = get_page_display_text(self, visible_page_raw(self, page_num)),
                            face    = badge_face,
                            fgcolor = fg_color,
                            padding = 0,
                        }
                        local lsz = label:getSize()
                        local bh  = lsz.h + 2 * pv
                        local bw  = math.max(lsz.w + 2 * ph, bh)  -- never narrower than a circle
                        local bx  = gx + ox + math.floor((sz.w - bw) / 2)
                        local by  = gy + oy + badge_bottom - bh - gap_bot

                        paintPill(bx, by, bw, bh, bg_color)
                        label:paintTo(bb,
                            bx + math.floor((bw - lsz.w) / 2),
                            by + math.floor((bh - lsz.h) / 2))
                        label:free()
                    end
                end
            end
        end
    end
end
