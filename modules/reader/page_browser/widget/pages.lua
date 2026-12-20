-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Page numbering: publisher labels, hidden-flow page mapping, Go to page, and the carousel grid.
return function(ctx)
    local UIManager = require("ui/uimanager")
    local Geom = require("ui/geometry")
    local icon_utils = require("common/ui/icons/icon_utils")
    local Screen = require("device").screen
    local _ = require("gettext")
    local PageBrowserWidget = ctx.PageBrowserWidget
    local _plugin_ref, _stock_icons_dir = ctx.plugin, ctx.stock_icons_dir
    local preview_padding, format_progress = ctx.preview_padding, ctx.format_progress
    local content_rtl = ctx.content_rtl

    local function resolve_stock_icon(name)
        return icon_utils.resolveIcon(_stock_icons_dir, name)
    end

    -- Publisher page labels, only while the reader displays them.
    local function page_label_list(pbw)
        local pagemap = pbw.ui and pbw.ui.pagemap
        local labels = pbw.page_labels
        if pagemap and type(pagemap.wantsPageLabels) == "function"
            and pagemap:wantsPageLabels()
            and type(labels) == "table" and #labels > 0 then
            return labels, pagemap
        end
    end

    local function clean_page_label(pagemap, label)
        if type(pagemap.cleanPageLabel) ~= "function" then return label end
        return (pagemap:cleanPageLabel(label))
    end

    local function get_page_display_text(pbw, page_num)
        local fallback = tostring(page_num)
        local labels, pagemap = page_label_list(pbw)
        if not labels then return fallback end

        if pbw._zen_page_label_source ~= labels then
            pbw._zen_page_label_source = labels
            pbw._zen_page_label_text_cache = {}
        end
        local cache = pbw._zen_page_label_text_cache
        if cache[page_num] then
            return cache[page_num]
        end

        local lo, hi, best = 1, #labels, nil
        while lo <= hi do
            local mid = math.floor((lo + hi) / 2)
            local item = labels[mid]
            if item and item.page and item.page <= page_num then
                best = item
                lo = mid + 1
            else
                hi = mid - 1
            end
        end

        local text = best and best.label and clean_page_label(pagemap, best.label)
        text = text and tostring(text) or fallback
        cache[page_num] = text
        return text
    end

    local function visible_page_raw(pbw, page)
        local pages = pbw._zen_visible_pages
        return pages and pages[page] or page
    end

    local function page_progress_text(pbw, page)
        local np = math.max(1, pbw.nb_pages or 1)
        return format_progress(get_page_display_text(pbw, visible_page_raw(pbw, page)),
            get_page_display_text(pbw, visible_page_raw(pbw, np)), math.floor(page / np * 100))
    end

    local function visible_page_index(pbw, page)
        local pages = pbw._zen_visible_pages
        if not pages then return page end

        local index = (pbw._zen_visible_page_indexes or {})[page]
        if index then return index end

        -- A TOC entry may target a hidden fragment. Keep it hidden by
        -- focusing the next linear page (or the final one at the end).
        for i, visible_page in ipairs(pages) do
            if visible_page >= page then return i end
        end
        return #pages
    end

    -- Inverse of get_page_display_text: typed label or number to document page.
    local function page_from_display_text(pbw, text)
        local labels, pagemap = page_label_list(pbw)
        if not labels then return tonumber(text) end
        text = clean_page_label(pagemap, text)
        for _i, item in ipairs(labels) do
            if item.label and clean_page_label(pagemap, item.label) == text then return item.page end
        end
    end

    -- True for a tap on the "Page X of Y" text itself. Never from a slider touch, mid-scrub,
    -- or the settle window after one (a lifting finger can bounce a tap onto the line).
    local function progress_text_hit(pbw, pos)
        local slider, zone = pbw._zen_slider, pbw._zen_progress_zone
        if not (slider and zone) or slider._dragging or pbw._zen_scrubbing or pbw._zen_post_scrub
            or slider:hitTest(pos) then
            return false
        end
        local w = pbw._zen_progress_label:getSize().w
        local x = zone.x + math.floor((zone.w - w) / 2)
        return pos.x >= x and pos.x < x + w and pos.y >= zone.y and pos.y < zone.y + zone.h
    end

    -- Moves the browser focus only; the reader stays where it is.
    local function show_goto_page(pbw)
        local last = math.max(1, pbw.nb_pages or 1)
        local dialog = require("common/ui/zen_dialog"){
            title           = _("Go to page"),
            input_type      = "number",
            input_hint      = get_page_display_text(pbw, visible_page_raw(pbw, 1)) .. " - "
                .. get_page_display_text(pbw, visible_page_raw(pbw, last)),
            button_text     = require("common/ui/icons/inline_icon_map").go .. " " .. _("Go"),
            button_callback = function(dialog)
                local page = page_from_display_text(pbw, dialog:getInputText())
                if not page or page < 1 or page > (pbw._zen_raw_nb_pages or last) then return end
                UIManager:close(dialog)
                if pbw:updateFocusPage(visible_page_index(pbw, math.floor(page)), false) then pbw:update() end
            end,
        }
        UIManager:show(dialog)
        dialog:onShowKeyboard()
    end

    PageBrowserWidget._zenFocusedDocumentPage = function(self)
        return visible_page_raw(self, self.focus_page or self.cur_page or 1)
    end

    -- Opt-in, and only with KOReader's custom hidden flows and their edit mode on for this book.
    local function editing_hidden_flows(pbw)
        local cfg = _plugin_ref and _plugin_ref.config.page_browser
        local handmade = pbw.ui and pbw.ui.handmade
        return cfg and cfg.edit_hidden_flows and handmade
            and handmade:isHandmadeHiddenFlowsEnabled() and handmade:isHandmadeHiddenFlowsEditEnabled()
    end

    local function update_visible_pages(pbw)
        local document = pbw.ui and pbw.ui.document
        if not document then return false end

        local raw_nb_pages = type(document.getPageCount) == "function"
            and document:getPageCount() or pbw._zen_raw_nb_pages or pbw.nb_pages
        if type(raw_nb_pages) ~= "number" or raw_nb_pages < 1 then return false end

        local raw_focus = visible_page_raw(pbw, pbw.focus_page or pbw.cur_page or 1)
        local raw_current = visible_page_raw(pbw, pbw.cur_page or raw_focus)
        -- While editing, hidden pages stay in the grid (hatched natively) so a flow can be ended.
        local has_hidden_flows = type(document.hasHiddenFlows) == "function"
            and document:hasHiddenFlows()
            and type(document.getPageFlow) == "function"
            and not editing_hidden_flows(pbw)

        if not has_hidden_flows then
            pbw._zen_visible_pages = nil
            pbw._zen_visible_page_indexes = nil
            pbw._zen_raw_nb_pages = raw_nb_pages
            pbw.nb_pages = raw_nb_pages
            pbw.focus_page = math.max(1, math.min(raw_nb_pages, raw_focus))
            pbw.cur_page = math.max(1, math.min(raw_nb_pages, raw_current))
            return false
        end

        if pbw._zen_visible_pages
            and pbw._zen_visible_document == document
            and pbw._zen_raw_nb_pages == raw_nb_pages then
            return true
        end

        local pages, indexes = {}, {}
        for raw_page = 1, raw_nb_pages do
            if document:getPageFlow(raw_page) == 0 then
                table.insert(pages, raw_page)
                indexes[raw_page] = #pages
            end
        end
        if #pages == 0 or #pages == raw_nb_pages then
            pbw._zen_visible_pages = nil
            pbw._zen_visible_page_indexes = nil
            pbw._zen_raw_nb_pages = raw_nb_pages
            pbw.nb_pages = raw_nb_pages
            pbw.focus_page = math.max(1, math.min(raw_nb_pages, raw_focus))
            pbw.cur_page = math.max(1, math.min(raw_nb_pages, raw_current))
            return false
        end

        pbw._zen_visible_pages = pages
        pbw._zen_visible_page_indexes = indexes
        pbw._zen_visible_document = document
        pbw._zen_raw_nb_pages = raw_nb_pages
        pbw.nb_pages = #pages
        pbw.focus_page = visible_page_index(pbw, raw_focus)
        pbw.cur_page = visible_page_index(pbw, raw_current)
        return true
    end

    local function configure_carousel_grid(pbw)
        if pbw._zen_layout_mode ~= "carousel" or not pbw.grid
            or pbw.nb_grid_items ~= 3 then
            return false
        end
        local grid_w = pbw.grid_width or (pbw.dimen and pbw.dimen.w)
        local grid_h = pbw.grid_height
        if not grid_w or not grid_h then return false end

        local gap = Screen:scaleBySize(12)
        local item_w = math.max(1, math.floor(grid_w * 2 / 3))
        local item_h = math.max(1, grid_h - Screen:scaleBySize(preview_padding))
        if pbw._zen_active_tab ~= "aa" then
            item_w = math.max(item_w, math.ceil(item_h * Screen:getWidth() / Screen:getHeight()))
        end
        local center_x = math.floor((grid_w - item_w) / 2)
        local offsets = {
            center_x - item_w - gap,
            center_x,
            center_x + item_w + gap,
        }
        if content_rtl(pbw) then
            offsets[1], offsets[3] = offsets[3], offsets[1]
        end

        local size_changed = pbw.grid_item_width ~= item_w
            or pbw.grid_item_height ~= item_h
        pbw.grid_item_width = item_w
        pbw.grid_item_height = item_h
        pbw.grid_item_dimen = Geom:new{ w = item_w, h = item_h }
        pbw.focus_page_shift = 1

        for idx = 1, 3 do
            local page_frame = pbw.grid[idx]
            if page_frame and page_frame[1] then
                page_frame.overlap_offset = { offsets[idx], 0 }
                page_frame[1].dimen = pbw.grid_item_dimen:copy()
                page_frame.dimen = nil
            end
            local nav_frame = pbw.grid[pbw.nb_grid_items + idx]
            if nav_frame and nav_frame.is_nav_item and nav_frame[1] then
                nav_frame.initial_overlap_offset = { offsets[idx], 0 }
                nav_frame.overlap_offset = { offsets[idx], 0 }
                nav_frame[1].dimen = pbw.grid_item_dimen:copy()
                nav_frame.dimen = nil
            end
        end
        if size_changed then pbw._zen_tile_size = nil end
        return true
    end

    local function get_badge_bottom(pbw, item, item_h, is_focus_page)
        if pbw._zen_layout_mode ~= "carousel" or not is_focus_page then
            return item_h
        end

        local thumb_frame = item[1] and item[1][1]
        local image = thumb_frame and thumb_frame.is_page_thumbnail and thumb_frame[1]
        local image_size = image and type(image.getSize) == "function" and image:getSize()
        local thumb_h = image_size and image_size.h
        if not thumb_h then return nil end

        return math.floor((item_h - thumb_h) / 2) + thumb_h
    end

    PageBrowserWidget._zenConfigureCarouselGrid = configure_carousel_grid

    ctx.resolve_stock_icon, ctx.get_page_display_text, ctx.visible_page_raw = resolve_stock_icon,
        get_page_display_text, visible_page_raw
    ctx.page_progress_text, ctx.visible_page_index = page_progress_text, visible_page_index
    ctx.progress_text_hit, ctx.show_goto_page, ctx.editing_hidden_flows = progress_text_hit, show_goto_page,
        editing_hidden_flows
    ctx.update_visible_pages, ctx.configure_carousel_grid, ctx.get_badge_bottom = update_visible_pages,
        configure_carousel_grid, get_badge_bottom
end
