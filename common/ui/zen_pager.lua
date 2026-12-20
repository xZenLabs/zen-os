-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Shared page-indicator rendering: the library scroll bar, pickers, menus and reader panels.
-- All visual constants and config accessors live here; callers only paint.

local Blitbuffer = require("ffi/blitbuffer")
local ButtonFeedback = require("common/ui/button_feedback")
local Font       = require("ui/font")
local Geom       = require("ui/geometry")
local IconWidget = require("ui/widget/iconwidget")
local Pill       = require("common/ui/pill")
local RenderText = require("ui/rendertext")
local Screen     = require("device").screen
local library_font = require("common/ui/fonts/library_font")

---@class ZenPager
local M = {}

-- Plugin reference captured via setPlugin() at apply time.
local _plugin = nil

---@param p ZenPlugin
function M.setPlugin(p)
    _plugin = p
end

-- Scaled constants (exported so callers can size tap zones and reservations).
M.BAR_H       = Screen:scaleBySize(5)
M.DOT_DIAM    = Screen:scaleBySize(10)
M.DOT_GAP     = Screen:scaleBySize(12)
M.BAR_PAD     = Screen:scaleBySize(5)
M.CHEV_W      = Screen:scaleBySize(60)
M.CHEV_HIT_W  = Screen:scaleBySize(96)
M.CHEV_HIT_PAD_BOTTOM = Screen:scaleBySize(24)
M.PN_ICON_SZ  = Screen:scaleBySize(36)
M.FOOTER_H    = math.max(M.BAR_H, M.DOT_DIAM) + M.BAR_PAD * 2
M.PN_FOOTER_H = math.max(M.FOOTER_H, M.PN_ICON_SZ + Screen:scaleBySize(6))
M.FOOTER_WIDTH_PCT = 0.92

local TRACK_COLOR = Blitbuffer.COLOR_LIGHT_GRAY
local THUMB_COLOR = Blitbuffer.COLOR_BLACK
local DOT_INACT   = Blitbuffer.COLOR_DARK_GRAY

local _pn_face, _pn_face_key
local _icon_l, _icon_r  -- lazy: only created when page_number style is first painted

local function get_pn_face()
    local base = Font.sizemap and Font.sizemap["xx_smallinfofont"] or 18
    local key = library_font.getFontName() .. ":" .. tostring(base)
    if _pn_face_key ~= key or not _pn_face then
        _pn_face = library_font.getFace(base)
        _pn_face_key = key
    end
    return _pn_face
end

local function get_pn_icons()
    if not _icon_l then
        _icon_l = IconWidget:new{ icon = "chevron.left",  width = M.PN_ICON_SZ, height = M.PN_ICON_SZ, alpha = true }
        _icon_r = IconWidget:new{ icon = "chevron.right", width = M.PN_ICON_SZ, height = M.PN_ICON_SZ, alpha = true }
    end
    return _icon_l, _icon_r
end

-- Read live so style changes take effect on next repaint. Without a plugin (safe mode skips the
-- scroll bar feature that sets it) or a stored key: the defaults a fresh config has.
local function setting(key)
    local c = _plugin and type(_plugin.config) == "table" and _plugin.config.zen_scroll_bar
    local value
    if type(c) == "table" then value = c[key] end
    if value == nil then value = require("config/defaults").zen_scroll_bar[key] end
    return value
end

---@return string
function M.getStyle()
    local s = setting("style")
    if s == "dots" or s == "bar" or s == "page_number" then return s end
    return "page_number"
end

---@return string
function M.getPageFormat()
    return setting("page_number_format")
end

---@return string
function M.getHoldSkip()
    return setting("hold_skip")
end

-- page_number always has chevrons; bar and dots only with the page_buttons option.
---@param style? string
---@return boolean
function M.hasPageButtons(style)
    return (style or M.getStyle()) == "page_number" or setting("page_buttons") == true
end

---@return number
function M.getFooterHeight()
    return M.hasPageButtons() and M.PN_FOOTER_H or M.FOOTER_H
end

---@param content_bottom? number
---@param footer_y number
---@param footer_h number
---@param should_center? boolean
---@return number
function M.getCenteredFooterY(content_bottom, footer_y, footer_h, should_center)
    if not should_center
            or type(content_bottom) ~= "number"
            or type(footer_y) ~= "number"
            or type(footer_h) ~= "number" then
        return footer_y
    end
    local gap_h = footer_y + footer_h - content_bottom
    if gap_h > footer_h then
        return content_bottom + math.floor((gap_h - footer_h) / 2)
    end
    return footer_y
end

---@param container_x number
---@param container_w number
---@return number
---@return number
function M.getFooterGeometry(container_x, container_w)
    local width = math.floor(container_w * M.FOOTER_WIDTH_PCT)
    return container_x + math.floor((container_w - width) / 2), width
end

---@param footer_w number
---@return number
function M.getChevronHitWidth(footer_w)
    return math.min(footer_w / 2, M.CHEV_HIT_W or M.CHEV_W)
end

---@param footer_y number
---@param footer_h number
---@param available_bottom? number
---@return number
function M.getChevronHitBottom(footer_y, footer_h, available_bottom)
    local footer_bottom = footer_y + footer_h
    local hit_bottom = footer_bottom + M.CHEV_HIT_PAD_BOTTOM
    return math.max(footer_bottom, math.min(hit_bottom, available_bottom or hit_bottom))
end

-- Side hitboxes may extend below the painted footer; the center never does.
---@param x number
---@param y number
---@param footer_x number
---@param footer_y number
---@param footer_w number
---@param footer_h number
---@param available_bottom? number
---@return "left"|"right"|"center"|nil
function M.getPageNumberZone(x, y, footer_x, footer_y, footer_w, footer_h, available_bottom)
    local footer_bottom = footer_y + footer_h
    local hit_bottom = M.getChevronHitBottom(footer_y, footer_h, available_bottom)
    if x < footer_x or x >= footer_x + footer_w
            or y < footer_y or y >= hit_bottom then
        return nil
    end
    local chevron_w = M.getChevronHitWidth(footer_w)
    if x < footer_x + chevron_w then return "left" end
    if x >= footer_x + footer_w - chevron_w then return "right" end
    if y < footer_bottom then return "center" end
end

---@param side? string
---@param x number
---@param y number
---@param w number
---@param h number
function M.flashChevron(side, x, y, w, h)
    if side ~= "left" and side ~= "right" or G_reader_settings:isFalse("flash_ui") then return end
    local region = Geom:new{
        x = x + (side == "right" and w - M.CHEV_W or 0)
            + math.floor((M.CHEV_W - M.PN_ICON_SZ) / 2),
        y = y + math.floor((h - M.PN_ICON_SZ) / 2),
        w = M.PN_ICON_SZ, h = M.PN_ICON_SZ,
    }
    ButtonFeedback.flash(ButtonFeedback.paddedRegion(region))
end

M.paintPill = Pill.paint

local function paint_chevrons(bb, x, y, w, h, mirrored)
    local icon_y = y + math.floor((h - M.PN_ICON_SZ) / 2)
    local inset = math.floor((M.CHEV_W - M.PN_ICON_SZ) / 2)
    local il, ir = get_pn_icons()
    if mirrored then il, ir = ir, il end
    il:paintTo(bb, x + inset, icon_y)
    ir:paintTo(bb, x + w - M.CHEV_W + inset, icon_y)
end

-- Paints the page indicator in the footer strip at (x, y, w, h); no-op when total_pages <= 1.
---@param bb ZenBlitbuffer
---@param x number
---@param y number
---@param w number
---@param h number
---@param cur_page number
---@param total_pages number
---@param force_style? string
---@param mirrored? boolean
---@param dot_size? number
function M.paint(bb, x, y, w, h, cur_page, total_pages, force_style, mirrored, dot_size)
    if total_pages <= 1 then return end
    local style = force_style or M.getStyle()
    local bar_y = y + M.BAR_PAD
    -- Configured bar/dots with page buttons: chevrons outside, indicator centered between.
    if not force_style and style ~= "page_number" and M.hasPageButtons(style) then
        paint_chevrons(bb, x, y, w, h, mirrored)
        x, w = x + M.CHEV_W, w - M.CHEV_W * 2
        bar_y = y + math.floor((h - M.BAR_H) / 2)
    end

    if style == "dots" and total_pages <= 20 then
        local diam, gap = dot_size or M.DOT_DIAM, dot_size or M.DOT_GAP
        local step = diam + gap
        if step * total_pages - gap > w then
            step = math.max(2, math.floor(w / total_pages))
            diam = math.max(1, step - 1)
        end
        local dots_w  = step * (total_pages - 1) + diam
        local start_x = x + math.floor((w - dots_w) / 2)
        local dot_y   = y + math.floor((h - diam) / 2)
        for i = 1, total_pages do
            local color = (i == cur_page) and THUMB_COLOR or DOT_INACT
            M.paintPill(bb, start_x + (i - 1) * step, dot_y, diam, diam, color)
        end

    elseif style == "page_number" then
        local pn_face  = get_pn_face()
        local fmt      = M.getPageFormat()
        local text_str = fmt == "total"
            and (tostring(cur_page) .. " / " .. tostring(total_pages))
            or  tostring(cur_page)
        local text_w   = RenderText:sizeUtf8Text(0, 9999, pn_face, text_str, true, false).x
        local face_h   = pn_face.bb_size or pn_face.size or Screen:scaleBySize(10)
        local base_y   = y + math.floor(h / 2 + face_h * 0.25)
        local inner_w  = w - M.CHEV_W * 2
        local text_x   = x + M.CHEV_W + math.floor((inner_w - text_w) / 2)
        RenderText:renderUtf8Text(bb, text_x, base_y, pn_face, text_str, false, false, THUMB_COLOR)
        paint_chevrons(bb, x, y, w, h, mirrored)

    else -- "bar" (default)
        M.paintPill(bb, x, bar_y, w, M.BAR_H, TRACK_COLOR)
        local thumb_w = math.max(M.BAR_H * 2, math.floor(w / total_pages))
        thumb_w       = math.min(thumb_w, w)
        local travel  = w - thumb_w
        local pct     = (cur_page - 1) / math.max(1, total_pages - 1)
        local thumb_x = x + math.floor(pct * travel)
        M.paintPill(bb, thumb_x, bar_y, thumb_w, M.BAR_H, THUMB_COLOR)
    end
end

return M
