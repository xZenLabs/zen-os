-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Home strip part: badge shapes, page dots and the cover decorations.
local Blitbuffer = require("ffi/blitbuffer")
local CornerBanner = require("modules/library/cover_art/corner_banner")
local TextWidget = require("ui/widget/textwidget")
local cover_common = require("modules/library/cover_art/cover_common")
local Font = require("ui/font")
local Device = require("device")
local utils = require("common/core/utils")
local Badges = require("common/ui/badges")
local WidgetResources = require("common/ui/widget_resources")
local _ = require("gettext")
local icons = require("common/ui/icons/inline_icon_map")
local BadgeIcon = require("common/ui/icons/badge_icon")

local function paintPentagon(bb, bx, by, bw, bh, color)
    local rect_h = math.floor(bh * 30 / 42)
    local tip_h  = bh - rect_h
    bb:paintRectRGB32(bx, by, bw, rect_h, color)
    for row = 0, tip_h - 1 do
        local frac = (row + 1) / tip_h
        local rw   = math.max(2, math.floor(bw * (1 - frac)))
        local rx   = bx + math.floor((bw - rw) / 2)
        bb:paintRectRGB32(rx, by + rect_h + row, rw, 1, color)
    end
end

local function paintCheck(bb, bx, by, bw, bh, color)
    local tk = math.max(2, math.floor(math.min(bw, bh) / 8))
    local function drawLine(x0, y0, x1, y1)
        local steps = math.max(math.abs(x1 - x0), math.abs(y1 - y0))
        if steps == 0 then steps = 1 end
        for i = 0, steps do
            local t = i / steps
            bb:paintRectRGB32(math.floor(x0 + t*(x1-x0)), math.floor(y0 + t*(y1-y0)), tk, tk, color)
        end
    end
    local lx0 = bx + math.floor(bw * 0.08); local ly0 = by + math.floor(bh * 0.62)
    local lx1 = bx + math.floor(bw * 0.30); local ly1 = by + math.floor(bh * 0.82)
    drawLine(lx0, ly0, lx1, ly1)
    drawLine(lx1, ly1, bx + math.floor(bw * 0.82), by + math.floor(bh * 0.18))
end

local function paintCircle(bb, cx, cy, r, color)
    for row = -r, r do
        local hw = math.floor(math.sqrt(math.max(0, r*r - row*row)))
        if hw > 0 then bb:paintRectRGB32(cx - hw, cy + row, 2*hw, 1, color) end
    end
end

local function paintPill(bb, bx, by, bw, bh, color)
    local r = bh / 2
    for row = 0, bh - 1 do
        local dy = math.abs(row + 0.5 - r)
        local dx = math.sqrt(math.max(0, r*r - dy*dy))
        local x0 = math.ceil(bx + r - dx)
        local x1 = math.floor(bx + bw - r + dx)
        local w  = x1 - x0
        if w > 0 then bb:paintRectRGB32(x0, by + row, w, 1, color) end
    end
end

-- Page dots in the Library pager's "dots" style, in a band (metrics.dots_h) kept whenever the indicator is on.
-- zen_pager is mirrored (paint_dot), not required: at load it reads Screen and icons, which widget specs lack.
-- 20 dots: HOME_STRIP_MAX_BOOKS (40) at the smallest page size (2).
local MAX_PAGE_DOTS = 20

local function page_info_for(ctx, module_cfg, source, count)
    local data = type(ctx) == "table" and ctx.data or nil
    if module_cfg.show_page_indicator == false or type(data) ~= "table"
            or type(data.getStripPageInfo) ~= "function" or type(source) ~= "table" then
        return nil
    end
    local ok, info = pcall(data.getStripPageInfo, data, source, count,
        module_cfg.order or "default", ctx.component_id or "strip", 0)
    if ok and type(info) == "table" and (tonumber(info.total_pages) or 1) > 1 then
        return info
    end
    return nil
end

-- One filled dot, scanline-painted exactly like zen_pager.paintPill does for
-- a square, so the strip dots keep the Library pager's shape.
local function paint_dot(bb, px, py, d, color)
    local r = d / 2
    for row = 0, d - 1 do
        local dy = (row + 0.5) - r
        local inset = 0
        if math.abs(dy) < r then
            inset = math.ceil(r - math.sqrt(r * r - dy * dy))
        end
        local rw = d - 2 * inset
        if rw > 0 then bb:paintRect(px + inset, py + row, rw, 1, color) end
    end
end

-- (x, y): screen position of the strip's left edge / the top of the dots
-- (metrics.dot_gap_above under the covers). Same layout rule as zen_pager's
-- "dots" style: fixed step, shrunk only when the row is too narrow.
local function paint_page_dots(bb, x, y, width, diam, gap, info)
    local pages = math.min(MAX_PAGE_DOTS, math.max(1, math.floor(tonumber(info.total_pages) or 1)))
    local current = math.max(1, math.min(pages, math.floor(tonumber(info.current_page) or 1)))
    local step = diam + gap
    local dot_d = diam
    if step * pages - gap > width then
        step = math.max(2, math.floor(width / pages))
        dot_d = math.max(1, step - 1)
    end
    local dots_w = step * (pages - 1) + dot_d
    local start_x = x + math.floor((width - dots_w) / 2)
    local dot_y = y + math.floor((diam - dot_d) / 2)
    for i = 1, pages do
        local color = i == current and Blitbuffer.COLOR_BLACK or Blitbuffer.COLOR_DARK_GRAY
        paint_dot(bb, start_x + (i - 1) * step, dot_y, dot_d, color)
    end
end

-- Wraps a cover FrameContainer paintTo to draw library-style decorations.
-- Metadata and collection state must be resolved before this paint path.
local function apply_strip_cover_decorations(frame, book, config, show_badges)
    local orig_paintTo = frame.paintTo
    if type(orig_paintTo) ~= "function" then return end

    -- per-item cache (lives on closure, one per cover widget)
    local _cached_pct_tw, _cached_pct_str, _cached_pct_fs, _cached_pct_max_w, _cached_pct_dark
    local _cached_pause_tw, _cached_pause_icon, _cached_pause_fs, _cached_pause_dark
    local _cached_pages_tw, _cached_pages_str, _cached_pages_fs, _cached_pages_dark
    local _cached_series_tw, _cached_series_idx, _cached_series_fs, _cached_series_inner_w,
        _cached_series_dark
    local _cached_fav_mark, _cached_fav_size, _cached_fav_dark

    local function get_fav_mark(size, is_dark)
        if _cached_fav_mark and _cached_fav_size == size and _cached_fav_dark == is_dark then
            return _cached_fav_mark
        end
        WidgetResources.free(_cached_fav_mark)
        _cached_fav_mark = TextWidget:new{
            text    = icons.favorite,
            face    = Font:getFace("cfont", Badges.getBadgeFontSize(config, size, 0.45, 6)),
            fgcolor = is_dark and Blitbuffer.COLOR_WHITE or Blitbuffer.COLOR_BLACK,
            padding = 0,
        }
        _cached_fav_size = size
        _cached_fav_dark = is_dark
        return _cached_fav_mark
    end

    local function free_badge_cache()
        WidgetResources.free(_cached_pct_tw)
        WidgetResources.free(_cached_pause_tw)
        WidgetResources.free(_cached_pages_tw)
        WidgetResources.free(_cached_series_tw)
        WidgetResources.free(_cached_fav_mark)
        _cached_pct_tw, _cached_pause_tw, _cached_pages_tw, _cached_series_tw, _cached_fav_mark = nil, nil, nil, nil, nil
    end

    WidgetResources.wrapFree(frame, free_badge_cache)

    frame.paintTo = function(self, bb, x, y)
        orig_paintTo(self, bb, x, y)

        local d = self.dimen
        if not (d and d.w and d.h and d.w > 0 and d.h > 0) then return end

        local border = self.bordersize or 0
        local cover_badges = type(config) == "table" and type(config.browser_cover_badges) == "table"
            and config.browser_cover_badges or {}
        local dim_finished = cover_badges.dim_finished_books == true
            and book.status == "complete"
        cover_common.set_dimmed_border(self, dim_finished)

        local cov_w = d.w - 2 * border
        local cov_h = d.h - 2 * border
        if cov_w <= 0 or cov_h <= 0 then return end
        if dim_finished then
            bb:lightenRect(x + border, y + border, cov_w, cov_h, 0.4)
        end
        if not show_badges then return end

        local badge_col   = Badges.getBadgeColor(config)
        local badge_fg    = Badges.getBadgeTextColor(config)
        local outline     = badge_fg
        local is_dark     = Badges.isBadgeDark(config)
        local badge_scale = Badges.getBadgeScale(config)
        local show_favorite = cover_badges.show_favorite_badge == true
        local show_new = cover_badges.show_new_banner == true
        local show_progress = cover_badges.show_mosaic_progress == true
        local show_pages = type(config) == "table"
            and type(config.browser_page_count) == "table"
            and config.browser_page_count.show_page_count == true
        local show_series = book.chapter_label ~= nil or type(config) == "table"
            and type(config.browser_series_badge) == "table"
            and config.browser_series_badge.show_series_badge == true

        local ScreenDev = Device.screen
        local base_sz   = math.floor(math.max(ScreenDev:scaleBySize(20),
                            math.floor(d.w * 0.14)) * badge_scale)

        -- favorite: top-left circle with star
        if show_favorite and book.is_fav == true then
            local r      = math.floor(base_sz * 0.45)
            local inset  = Badges.getBadgeInset(r)
            local cx     = x + border + r + inset
            local cy     = y + border + r + inset
            paintCircle(bb, cx, cy, r + 2, outline)
            paintCircle(bb, cx, cy, r,     badge_col)
            -- An icon pack's favorite_badge icon, if it has one, or the star.
            if not BadgeIcon.paintPack(bb, "favorite_badge", cx, cy, math.floor(r * 1.45), badge_fg) then
                Badges.paintBadgeText(bb, get_fav_mark(r * 2, is_dark), cx, cy + 0.5)
            end
        end

        -- progress/status: top-right pentagon
        local pct    = type(book.percent) == "number" and book.percent or 0
        local status = book.status
        local is_new = status == "new"
        local do_check = status == "complete"
        local do_tbr = (status == "tbr")
        local do_pause = (status == "abandoned")
        local do_pct   = not is_new and not do_check and not do_tbr and not do_pause and pct > 0

        if show_progress and (do_check or do_tbr or do_pause or do_pct) then
            local bw  = math.floor(base_sz * 1.2)
            local bh  = math.floor(base_sz * 1.1)
            local bdg_x = x + d.w - bw - math.floor(bw * 0.25)
            local bdg_y = y + 2
            paintPentagon(bb, bdg_x - 2, bdg_y - 2, bw + 4, bh + 4, outline)
            paintPentagon(bb, bdg_x,     bdg_y,     bw,     bh,     badge_col)
            bb:paintRect(bdg_x - 2, bdg_y - 2, bw + 4, math.max(1, border), self.color or Blitbuffer.COLOR_BLACK)

            local rect_h = math.floor(bh * 30 / 42)
            local pad_x  = math.floor(bw * 0.12)
            local pad_y  = math.floor(rect_h * 0.15)
            local icon_x = bdg_x + pad_x
            local icon_y = bdg_y + pad_y
            local icon_w = bw - 2 * pad_x
            local icon_h = rect_h - 2 * pad_y
            -- An icon pack's icon for the status, if it has one, in the
            -- badge's square part; otherwise ZenOS's own.
            local pack_name = do_check and "complete_badge" or (do_tbr and "tbr_badge")
                or (do_pause and "on_hold_badge") or nil
            local pack_painted = pack_name ~= nil and BadgeIcon.paintPack(bb, pack_name,
                bdg_x + bw / 2, bdg_y + rect_h / 2, math.min(icon_w, icon_h), badge_fg)

            if do_check and not pack_painted then
                local sq   = math.min(icon_w, icon_h)
                paintCheck(bb, icon_x + math.floor((icon_w-sq)/2),
                               icon_y + math.floor((icon_h-sq)/2), sq, sq, badge_fg)
            elseif (do_tbr or do_pause) and not pack_painted then
                local fs = Badges.getBadgeFontSize(config, base_sz, 0.40, 7)
                local icon = do_tbr and icons.tbr or icons.on_hold
                if not _cached_pause_tw or _cached_pause_icon ~= icon
                        or _cached_pause_fs ~= fs or _cached_pause_dark ~= is_dark then
                    WidgetResources.free(_cached_pause_tw)
                    _cached_pause_tw   = TextWidget:new{
                        text = icon,
                        face = Font:getFace("cfont", fs),
                        fgcolor = badge_fg,
                        padding = 0,
                    }
                    _cached_pause_icon = icon
                    _cached_pause_fs   = fs
                    _cached_pause_dark = is_dark
                end
                Badges.paintBadgeText(bb, _cached_pause_tw, bdg_x + bw / 2, bdg_y + rect_h / 2)
            elseif do_pct then
                local pct_str = math.floor(100 * pct) .. "%"
                local fs = Badges.getBadgeFontSize(config, base_sz, 0.24, 7)
                local max_w = Badges.getBadgeLabelWidth(bw)
                if not _cached_pct_tw or _cached_pct_str ~= pct_str or _cached_pct_fs ~= fs
                        or _cached_pct_max_w ~= max_w or _cached_pct_dark ~= is_dark then
                    WidgetResources.free(_cached_pct_tw)
                    _cached_pct_tw   = Badges.newBadgeText(pct_str, fs, badge_fg, max_w)
                    _cached_pct_str  = pct_str
                    _cached_pct_fs   = fs
                    _cached_pct_max_w = max_w
                    _cached_pct_dark = is_dark
                end
                Badges.paintBadgeText(bb, _cached_pct_tw, bdg_x + bw / 2, bdg_y + rect_h / 2)
            end
        end

        -- page count: bottom-left pill
        local pages = tonumber(book.stable_pages) or tonumber(book.pages)
        if show_pages and pages and pages > 0 then
            local page_str = utils.formatPageCount(pages)
            local fs = Badges.getBadgeFontSize(config, base_sz, 0.24, 7)
            if not _cached_pages_tw or _cached_pages_str ~= page_str or _cached_pages_fs ~= fs or _cached_pages_dark ~= is_dark then
                WidgetResources.free(_cached_pages_tw)
                _cached_pages_tw   = TextWidget:new{ text=page_str, face=Font:getFace("cfont",fs), bold=true, fgcolor=badge_fg, padding=0 }
                _cached_pages_str  = page_str
                _cached_pages_fs   = fs
                _cached_pages_dark = is_dark
            end
            local tsz   = _cached_pages_tw:getSize()
            local bh    = math.floor(base_sz * 0.85)
            local h_pad = math.floor(base_sz * 0.12)
            local bw    = tsz.w + 2 * h_pad
            local inset = Badges.getBadgeInset(math.floor(bh / 2))
            local bx    = x + inset
            local by    = y + d.h - bh - inset
            paintPill(bb, bx - 2, by - 2, bw + 4, bh + 4, outline)
            paintPill(bb, bx,     by,     bw,     bh,     badge_col)
            Badges.paintBadgeText(bb, _cached_pages_tw, bx + bw / 2, by + bh / 2)
        end

        -- series: bottom-right circle
        if show_series then
            local series_idx = tonumber(book.series_index)
            if series_idx and series_idx > 0 then
                local idx_str
                if series_idx == math.floor(series_idx) then
                    idx_str = "#" .. tostring(math.floor(series_idx))
                else
                    idx_str = "#" .. string.format("%.1f", series_idx)
                end
                local r    = math.floor(base_sz / 2)
                local fs   = Badges.getBadgeFontSize(config, base_sz, 0.26, 7)
                -- The label is fitted to the circle, and an explicit badge font size
                -- keeps fs constant while the circle grows or shrinks with the badge
                -- size: the fitted width has to be part of the key, or a resized
                -- badge reuses a label fitted for the old circle.
                local inner_w = math.floor(r * 1.30)
                if not _cached_series_tw or _cached_series_idx ~= series_idx or _cached_series_fs ~= fs
                        or _cached_series_inner_w ~= inner_w or _cached_series_dark ~= is_dark then
                    WidgetResources.free(_cached_series_tw)
                    -- Drop the "#" before shrinking the font.
                    local tw = Badges.newBadgeText(idx_str, fs, badge_fg)
                    if tw:getSize().w > inner_w then
                        WidgetResources.free(tw)
                        tw = Badges.newBadgeText(idx_str:sub(2), fs, badge_fg, inner_w)
                    end
                    _cached_series_tw   = tw
                    _cached_series_idx  = series_idx
                    _cached_series_fs   = fs
                    _cached_series_inner_w = inner_w
                    _cached_series_dark = is_dark
                end
                local inset = Badges.getBadgeInset(r)
                local cx = x + d.w - r - inset
                local cy = y + d.h - r - inset
                paintCircle(bb, cx, cy, r + 2, outline)
                paintCircle(bb, cx, cy, r,     badge_col)
                Badges.paintBadgeText(bb, _cached_series_tw, cx, cy + 0.5)
            end
        end

        if show_new and is_new then
            local span = math.floor(base_sz * 2.5)
            local band_thick = math.floor(span * 0.35)
            local font_size = Badges.getBadgeFontSize(config, base_sz, 0.25, 6)
            CornerBanner.paint(
                bb, x, x + d.w, y, d.h,
                span, band_thick, _("New"), font_size, badge_col, badge_fg
            )
        end
    end
end

return {
    page_info_for = page_info_for,
    paint_page_dots = paint_page_dots,
    apply_strip_cover_decorations = apply_strip_cover_decorations,
}
