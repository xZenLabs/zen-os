-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Browser tab's bottom panel: chapter and progress labels, the scrub slider and navigation buttons.
return function(ctx)
    local UIManager = require("ui/uimanager")
    local time = require("ui/time")
    local Event = require("ui/event")
    local Font = require("ui/font")
    local Geom = require("ui/geometry")
    local VerticalGroup = require("ui/widget/verticalgroup")
    local VerticalSpan = require("ui/widget/verticalspan")
    local TextWidget = require("ui/widget/textwidget")
    local FrameContainer = require("ui/widget/container/framecontainer")
    local CenterContainer = require("ui/widget/container/centercontainer")
    local OverlapGroup = require("ui/widget/overlapgroup")
    local Blitbuffer = require("ffi/blitbuffer")
    local Size = require("ui/size")
    local Accent = require("common/ui/accent")
    local ZenSlider = require("common/ui/zen_slider")
    local ZenIconButton = require("common/ui/zen_icon_button")
    local icon_utils = require("common/ui/icons/icon_utils")
    local logger = require("common/core/zen_logger").new("page_browser")
    local Screen = require("device").screen
    local _ = require("gettext")
    local _icons_dir, chapter_padding, slider_gap = ctx.icons_dir, ctx.chapter_padding, ctx.slider_gap
    local make_progress_label, add_chapter_rows = ctx.make_progress_label, ctx.add_chapter_rows
    local set_page_browser_layout = ctx.set_page_browser_layout
    local content_rtl, preview_divider, header_divider = ctx.content_rtl, ctx.preview_divider, ctx.header_divider
    local header, rebuild_focus_layout, resolve_stock_icon = ctx.header, ctx.rebuild_focus_layout, ctx.resolve_stock_icon
    local visible_page_raw, visible_page_index = ctx.visible_page_raw, ctx.visible_page_index
    local page_progress_text, get_page_display_text = ctx.page_progress_text, ctx.get_page_display_text
    local get_badge_bottom = ctx.get_badge_bottom

    local zen_icon_size      = Screen:scaleBySize(32)
    local zen_icon_pad_v = Screen:scaleBySize(11)
    local zen_panel_pad_top = Screen:scaleBySize(chapter_padding)
    local SCRUB_PAINT_INTERVAL = time.ms(100)

    local function add_scrub_callbacks(self)
        -- Deferred full update used to debounce thumbnail re-render during drag.
        -- Fires after 250 ms of slider inactivity regardless of whether the
        -- finger is still down; if the user resumes dragging, on_change will
        -- re-enable scrubbing and reschedule.
        self._zen_deferred_update = function()
            logger.dbg("fired, setting post_scrub=true")
            self._zen_scrubbing = false
            self._zen_placeholders_painted = false
            self._zen_last_scrub_dirty = nil
            self._zen_post_scrub = true
            UIManager:unschedule(self._zen_post_scrub_clear)
            UIManager:scheduleIn(0.4, self._zen_post_scrub_clear)
            self:update()
        end

        -- Clears post-scrub suppression and fires one clean repaint to show
        -- all tiles that loaded during the suppression window without flashing.
        self._zen_post_scrub_clear = function()
            logger.dbg("fired, clearing post_scrub, scheduling setDirty")
            self._zen_post_scrub = false
            UIManager:setDirty(self, "ui", self._zen_scrub_dimen or self.dimen)
        end
    end

    local function make_scrub_painter(self, top_pad)
        -- Paints the slider and chapter label straight to Screen.bb, bypassing the widget tree.
        local function directPaintSlider(sl, label, label_text, page)
            if not sl or not sl.dimen or not sl.dimen.x then return end
            sl:paintTo(Screen.bb, sl.dimen.x, sl.dimen.y)
            if label and label_text then
                local zone = self._zen_chapter_zone
                local prog = self._zen_progress_label
                label:setText(label_text)
                prog:setText(page_progress_text(self, page))
                local ch = label:getSize().h
                local label_y = zone.y + math.floor((zone.h - ch - prog:getSize().h) / 2)
                Screen.bb:paintRect(zone.x, zone.y, zone.w, zone.h, Blitbuffer.COLOR_WHITE)
                label:paintTo(Screen.bb, zone.x + math.floor((zone.w - label:getSize().w) / 2), label_y)
                prog:paintTo(Screen.bb, zone.x + math.floor((zone.w - prog:getSize().w) / 2), label_y + ch)
            end
            -- No A2 here — the caller pushes one consolidated refresh.
        end

        -- Placeholders with page badges go straight to Screen.bb, then one A2 refresh over grid + slider. The first
        -- call after scrubbing starts erases thumbnails and draws the static borders; later calls redo only the badges.
        local badge_face_s = Font:getFace("cfont", 13)
        local ph_s         = Screen:scaleBySize(4)
        local pv_s         = Screen:scaleBySize(2)
        -- Pure B/W so A2 waveform renders the badge cleanly (same as chapter text).
        local bg_color_s   = Blitbuffer.COLOR_BLACK
        local fg_color_s   = Blitbuffer.COLOR_WHITE
        local gap_bot_s    = Screen:scaleBySize(3)
        local bs_s         = Size.border.thin

        -- Pre-measure the maximum badge height (constant for all cells).
        local _badge_h_sample = TextWidget:new{
            text = "0", face = badge_face_s, padding = 0,
        }
        local badge_max_h = _badge_h_sample:getSize().h + 2 * pv_s
        _badge_h_sample:free()

        local function directPaintScrub(focus_pg, chap_text)
            local pbw  = self
            local bb   = Screen.bb
            local sl   = pbw._zen_slider
            local clbl = pbw._zen_chap_label
            local grid = pbw.grid
            if not grid then return end

            local fp    = focus_pg or pbw.focus_page or 1
            local shift = pbw.focus_page_shift or 0
            local np    = pbw.nb_pages or 1
            local n     = pbw.nb_grid_items or 0

            -- Grid top-left in blitbuffer space
            local title_h = pbw.title_bar_h
            local gx = pbw.dimen.x or 0
            local gy = (pbw.dimen.y or 0) + title_h + top_pad

            local first_frame = not pbw._zen_placeholders_painted

            for i = 1, n do
                local item = grid[i]
                if item and item.overlap_offset then
                    local page_num = fp - shift + (i - 1)
                    local ox = item.overlap_offset[1]
                    local oy = item.overlap_offset[2]
                    local sz = item:getSize()

                    if first_frame then
                        -- Erase cell + draw static border (once)
                        bb:paintRect(gx + ox - bs_s, gy + oy - bs_s,
                                     sz.w + 2 * bs_s, sz.h + 2 * bs_s,
                                     Blitbuffer.COLOR_WHITE)
                        local tw = (pbw._zen_tile_size and pbw._zen_tile_size.w) or sz.w
                        local th = (pbw._zen_tile_size and pbw._zen_tile_size.h) or sz.h
                        local pdx = math.floor((sz.w - tw) / 2)
                        local pdy = math.floor((sz.h - th) / 2)
                        bb:paintBorder(gx + ox + pdx - bs_s, gy + oy + pdy - bs_s,
                                       tw + 2 * bs_s, th + 2 * bs_s,
                                       bs_s, Blitbuffer.COLOR_BLACK, 0)
                    end

                    -- Badge area: erase + repaint (every frame)
                    -- Clip to the interior of the border so we never
                    -- overwrite the bottom line or corner pixels.
                    local tw = (pbw._zen_tile_size and pbw._zen_tile_size.w) or sz.w
                    local th = (pbw._zen_tile_size and pbw._zen_tile_size.h) or sz.h
                    local pdx = math.floor((sz.w - tw) / 2)
                    local pdy = math.floor((sz.h - th) / 2)
                    local inner_x = gx + ox + pdx
                    local inner_bottom = gy + oy + pdy + th
                    local badge_bottom = get_badge_bottom(
                        pbw, item, sz.h, page_num == fp) or pdy + th
                    local badge_y = gy + oy + badge_bottom - badge_max_h - gap_bot_s
                    local erase_h = math.max(0, inner_bottom - badge_y)
                    if erase_h > 0 then
                        bb:paintRect(inner_x, badge_y, tw, erase_h,
                                 Blitbuffer.COLOR_WHITE)
                    end

                    if page_num >= 1 and page_num <= np then
                        local lbl = TextWidget:new{
                            text    = get_page_display_text(pbw, visible_page_raw(pbw, page_num)),
                            face    = badge_face_s,
                            fgcolor = fg_color_s,
                            padding = 0,
                        }
                        local lsz = lbl:getSize()
                        local bh  = lsz.h + 2 * pv_s
                        local bw  = math.max(lsz.w + 2 * ph_s, bh)
                        local bx  = gx + ox + math.floor((sz.w - bw) / 2)
                        local by  = gy + oy + badge_bottom - bh - gap_bot_s

                        local r_p = bh / 2
                        for row = 0, bh - 1 do
                            local dy = math.abs(row + 0.5 - r_p)
                            local dx = math.sqrt(math.max(0, r_p * r_p - dy * dy))
                            local x0 = math.ceil(bx + r_p - dx)
                            local x1 = math.floor(bx + bw - r_p + dx)
                            local w  = x1 - x0
                            if w > 0 then bb:paintRect(x0, by + row, w, 1, bg_color_s) end
                        end

                        lbl:paintTo(bb,
                            bx + math.floor((bw - lsz.w) / 2),
                            by + math.floor((bh - lsz.h) / 2))
                        lbl:free()
                    end
                end
            end

            pbw._zen_placeholders_painted = true

            directPaintSlider(sl, clbl, chap_text, fp)

            -- One A2 refresh over grid + label + slider avoids double flashes.
            -- DU can't render accent fills (ghosting), so a colored slider
            -- gets its own drag refresh; the 1px gap keeps UIManager from merging them.
            local scrub = pbw._zen_scrub_dimen or pbw.dimen
            if sl and sl.dimen and sl.dimen.y and Accent.isEnabled() then
                UIManager:setDirty(nil, "fast", Geom:new{ x = scrub.x, y = scrub.y,
                    w = scrub.w, h = math.max(0, sl.dimen.y - scrub.y - 1) })
                ZenSlider.refreshDrag(sl.dimen:copy(), true)
            else
                UIManager:setDirty(nil, "fast", scrub)
            end
        end
        return directPaintScrub
    end

    local function make_slider(self, nb_pages, slider_w, cp, directPaintScrub, chapter_title)
        -- Only create slider if there's more than 1 page
        local zen_slider
        if nb_pages > 1 then
            zen_slider = ZenSlider:new{
                width       = slider_w,
                value       = cp,
                value_min   = 1,
                value_max   = math.max(nb_pages, 1),
                is_rtl      = content_rtl(self),
                on_change   = function(v)
                    -- Set scrubbing BEFORE updateFocusPage so that any
                    -- showTile callbacks it triggers are already suppressed,
                    -- preventing a flash of stale tile bitmaps on drag start.
                    local dragging = self._zen_slider and self._zen_slider._dragging
                    if dragging then
                        self._zen_scrubbing = true
                        -- Cancel any pending post-scrub clear so resuming a
                        -- drag after a pause doesn't re-enable tile refreshes.
                        UIManager:unschedule(self._zen_post_scrub_clear)
                    end
                    if self:updateFocusPage(v, false) then
                        if dragging then
                            UIManager:unschedule(self._zen_deferred_update)
                            UIManager:scheduleIn(0.25, self._zen_deferred_update)
                            -- Paint grid placeholders + slider + label directly to Screen.bb
                            -- with one A2 refresh, at most every SCRUB_PAINT_INTERVAL.
                            UIManager:unschedule(self._zen_scrub_dirty_func)
                            local last = self._zen_last_scrub_dirty
                            if last and time.now() - last < SCRUB_PAINT_INTERVAL then
                                UIManager:scheduleIn(time.to_s(SCRUB_PAINT_INTERVAL), self._zen_scrub_dirty_func)
                            else
                                self._zen_last_scrub_dirty = time.now()
                                directPaintScrub(v, chapter_title(visible_page_raw(self, v)))
                            end
                        else
                            UIManager:unschedule(self._zen_deferred_update)
                            UIManager:unschedule(self._zen_scrub_dirty_func)
                            self._zen_scrubbing = false
                            self._zen_placeholders_painted = false
                            self._zen_last_scrub_dirty = nil
                            self._zen_post_scrub = true
                            UIManager:unschedule(self._zen_post_scrub_clear)
                            UIManager:scheduleIn(0.4, self._zen_post_scrub_clear)
                            self:update()
                        end
                    end
                end,
            }
        end
        return zen_slider
    end

    -- Layout menu, search, page chevrons and their chapter-skip holds.
    local function add_nav_buttons(self)
        local pbw = self
        local function make_button(icon, callback)
            return ZenIconButton:new{
                file = icon, width = zen_icon_size, height = zen_icon_size,
                padding = zen_icon_pad_v, show_parent = self, callback = callback,
            }
        end
        for _i, mode in ipairs({ "single", "carousel", "grid" }) do
            self["_zen_switch_" .. mode] = function()
                pbw._zen_layout_mode = mode
                set_page_browser_layout(mode)
                pbw:updateLayout()
                UIManager:setDirty(pbw, "ui")
            end
        end
        local layout_button
        layout_button = make_button(icon_utils.resolveIcon(_icons_dir, "grid"), function()
            local dialog, buttons = nil, {}
            local icon_size, gap = Screen:scaleBySize(24), Screen:scaleBySize(12)
            local padding = Size.padding.large + Screen:scaleBySize(6)
            local width = 0
            for i, entry in ipairs({ { "single", _("Single page"), "grid_slide" },
                { "carousel", _("Carousel"), "coverflow" }, { "grid", _("Grid"), "grid" } }) do
                local mode = entry[1]
                local text = entry[2] .. (pbw._zen_layout_mode == mode and " ✓" or "")
                local label = TextWidget:new{ text = text, face = Font:getFace("cfont", 20), bold = true }
                width = math.max(width, label:getSize().w)
                label:free()
                buttons[i] = { { text = text, align = "left", height = Screen:scaleBySize(32), padding_h = padding,
                    icon = icon_utils.resolveIcon(_icons_dir, entry[3]),
                    callback = function()
                        UIManager:close(dialog)
                        pbw["_zen_switch_" .. mode]()
                    end } }
            end
            dialog = require("common/ui/zen_anchored_menu").new{
                buttons = buttons, anchor = layout_button.dimen,
                width = math.min(Screen:getWidth() * 0.9, width + icon_size + gap + padding * 2
                    + Size.border.window * 2 + Size.padding.button * 2),
            }
            UIManager:show(dialog)
        end)
        local search_button = make_button(icon_utils.resolveIcon(_icons_dir, "quick_search"), function()
            if pbw.ui.search then pbw.ui.search._zen_page_browser = pbw end -- cleared in onClose
            pbw.ui:handleEvent(Event:new("ShowFulltextSearchInput"))
        end)
        -- A right-to-left book runs the other way, so the chevrons follow the finger (left
        -- advances, right goes back) instead of the page number. Ask at press time: the view's
        -- direction flags are not final while the layout is being built.
        local skip_left_btn = make_button(resolve_stock_icon("chevron.left"), function()
            if content_rtl(pbw) then pbw:onScrollPageDown() else pbw:onScrollPageUp() end
        end)
        local skip_right_btn = make_button(resolve_stock_icon("chevron.right"), function()
            if content_rtl(pbw) then pbw:onScrollPageUp() else pbw:onScrollPageDown() end
        end)
        -- Chapter-skip: jump to nearest TOC boundary before/after focus_page
        local function skip_to_prev_chapter()
            if not pbw.ui or not pbw.ui.toc or not pbw.ui.toc.toc then return end
            local cur = visible_page_raw(pbw, pbw.focus_page or pbw.cur_page or 1)
            for i = #pbw.ui.toc.toc, 1, -1 do
                local e = pbw.ui.toc.toc[i]
                if e.page and e.page < cur then
                    if pbw:updateFocusPage(visible_page_index(pbw, e.page), false) then pbw:update() end
                    return
                end
            end
        end
        local function skip_to_next_chapter()
            if not pbw.ui or not pbw.ui.toc or not pbw.ui.toc.toc then return end
            local cur = visible_page_raw(pbw, pbw.focus_page or pbw.cur_page or 1)
            for _i, e in ipairs(pbw.ui.toc.toc) do
                if e.page and e.page > cur then
                    if pbw:updateFocusPage(visible_page_index(pbw, e.page), false) then pbw:update() end
                    return
                end
            end
        end
        self._zen_skip_prev = skip_to_prev_chapter
        self._zen_skip_next = skip_to_next_chapter

        self._zen_layout_button = layout_button
        self._zen_search_button = search_button
        self._zen_btn_skip_left = skip_left_btn
        self._zen_btn_skip_right = skip_right_btn
        skip_left_btn.hold_callback = function()
            if content_rtl(pbw) then skip_to_next_chapter() else skip_to_prev_chapter() end
        end
        skip_right_btn.hold_callback = function()
            if content_rtl(pbw) then skip_to_prev_chapter() else skip_to_next_chapter() end
        end
    end

    -- Pins the panel to the screen bottom over the grid and records its tap zones.
    local function assemble_panel(self, grid_w, zen_panel_h, actions_h, top_pad)
        local layout_button, search_button = self._zen_layout_button, self._zen_search_button
        local skip_left_btn, skip_right_btn = self._zen_btn_skip_left, self._zen_btn_skip_right
        local zen_slider, chap_label, progress_label = self._zen_slider, self._zen_chap_label, self._zen_progress_label
        local button_size = layout_button:getSize()
        local row_h = button_size.h
        local panel_y = self.dimen.h - zen_panel_h
        local chapter_y = zen_panel_pad_top + actions_h
        local slider_y = chapter_y + row_h + Screen:scaleBySize(slider_gap)
        local contents = OverlapGroup:new{
            dimen = Geom:new{ w = grid_w, h = zen_panel_h }, allow_mirroring = false,
            preview_divider(self, actions_h),
        }
        if self._zen_page_actions then
            self._zen_page_actions.overlap_offset = { 0, 0 }
            contents[#contents + 1] = self._zen_page_actions
        end
        local chapter_w = math.floor(grid_w * 0.6)
        local chapter_x = math.floor((grid_w - chapter_w) / 2)
        local progress_y, progress_h = add_chapter_rows(contents, chapter_x, chapter_y, chapter_w, row_h,
            chap_label, progress_label)
        self._zen_chapter_zone = Geom:new{
            x = (self.dimen.x or 0) + chapter_x,
            y = (self.dimen.y or 0) + panel_y + chapter_y, w = chapter_w, h = row_h,
        }
        self._zen_progress_zone = Geom:new{
            x = self._zen_chapter_zone.x, y = (self.dimen.y or 0) + panel_y + progress_y,
            w = chapter_w, h = progress_h,
        }
        for i, button in ipairs({ layout_button, skip_left_btn, skip_right_btn, search_button }) do
            local x = math.floor(grid_w * (i <= 2 and 0.12 or 0.88) - button_size.w / 2)
            local y = (i == 1 or i == 4) and chapter_y or slider_y
            button.overlap_offset = { x, y }
            contents[#contents + 1] = button
            local zone = Geom:new{ x = (self.dimen.x or 0) + x, y = (self.dimen.y or 0) + panel_y + y,
                w = button_size.w, h = row_h }
            if i == 1 then self._zen_layout_zone = zone
            elseif i == 2 then self._zen_btn_skip_left_zone = zone
            elseif i == 3 then self._zen_btn_skip_right_zone = zone
            else self._zen_search_zone = zone end
        end
        if zen_slider then
            local slider_row = CenterContainer:new{
                dimen = Geom:new{ w = grid_w, h = row_h }, zen_slider,
                overlap_offset = { 0, slider_y },
            }
            contents[#contents + 1] = slider_row
        end
        self._zen_panel_h = zen_panel_h

        local panel = FrameContainer:new{
            width      = grid_w,
            height     = zen_panel_h,
            padding    = 0,
            margin     = 0,
            bordersize = 0,
            background = Blitbuffer.COLOR_WHITE,
            contents,
        }
        -- Pin panel to absolute screen bottom; grid gets the full space above.
        panel.overlap_offset = { 0, self.dimen.h - zen_panel_h }
        self._zen_row_panel = panel

        -- Use an OverlapGroup so the panel hovers over the bottom of the
        -- screen independently of the grid's natural height.  The
        -- VerticalGroup (title + small gap + grid) occupies the upper
        -- portion; the panel is drawn over the dead space below the grid.
        self[1] = FrameContainer:new{
            width      = self.dimen.w,
            height     = self.dimen.h,
            padding    = 0,
            margin     = 0,
            bordersize = 0,
            background = Blitbuffer.COLOR_WHITE,
            OverlapGroup:new{
                dimen = Geom:new{ w = self.dimen.w, h = self.dimen.h },
                VerticalGroup:new{
                    align = "center",
                    header(self),
                    VerticalSpan:new{ width = top_pad },
                    self.grid,
                },
                panel,
                header_divider(self, top_pad),
            }
        }
    end

    local function layout_browser_panel(self, zen_panel_h, actions_h, top_pad, desired_focus_id)
        local nb_pages  = self.nb_pages  or 1
        local cur_page  = self.focus_page or self.cur_page or 1
        local grid_w    = self.grid_width or Screen:getWidth()

        -- Derive the thumbnail-span width from the actual layout, then use
        -- roughly half of that for the slider so it sits as a short centred
        -- track rather than spanning edge-to-edge.
        local thumb_span
        if self._zen_layout_mode == "carousel" then
            thumb_span = self.grid_item_width or math.floor(grid_w * 2 / 3)
        else
            -- The rows already span grid_w. grid[1]'s offset is the *rightmost* column in a
            -- mirrored layout, so subtracting it collapsed the slider to width 0 (knob parked
            -- at the centre of the screen in grid mode).
            thumb_span = grid_w
        end
        local slider_w = math.floor(math.min(thumb_span * 0.95,
            grid_w * 0.76 - zen_icon_size - zen_icon_pad_v * 2 - Screen:scaleBySize(16)))

        local function chapter_title(pg)
            if not self.ui or not self.ui.toc then return "" end
            return self.ui.toc:getTocTitleByPage(pg) or ""
        end

        local label_face = Font:getFace("cfont", 18)

        -- Use focus_page consistently so slider position doesn't jump when switching views
        local cp = self.focus_page or cur_page
        local chap_label = TextWidget:new{
            text      = chapter_title(visible_page_raw(self, cp)),
            face      = label_face,
            max_width = math.floor(grid_w * 0.6),
            padding   = 0,
        }
        local progress_label = make_progress_label(page_progress_text(self, cp), math.floor(grid_w * 0.6))

        add_scrub_callbacks(self)
        local directPaintScrub = make_scrub_painter(self, top_pad)

        -- Trailing scrub paint: shows the latest page once pan events pause.
        self._zen_scrub_dirty_func = function()
            if not self._zen_scrubbing then return end
            self._zen_last_scrub_dirty = time.now()
            directPaintScrub(self.focus_page or self.cur_page or 1,
                chapter_title(visible_page_raw(self, self.focus_page or self.cur_page or 1)))
        end

        local zen_slider = make_slider(self, nb_pages, slider_w, cp, directPaintScrub, chapter_title)
        self._zen_slider     = zen_slider
        self._zen_chap_label = chap_label
        self._zen_progress_label = progress_label
        add_nav_buttons(self)
        assemble_panel(self, grid_w, zen_panel_h, actions_h, top_pad)
        self._zen_rebuilding_focus_layout = nil
        rebuild_focus_layout(self, desired_focus_id)
    end

    ctx.layout_browser_panel = layout_browser_panel
end
