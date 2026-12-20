-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Ink for charts and progress fills: the accent where one shows, else the caller's grays.
local Accent = require("common/ui/accent")
local Blitbuffer = require("ffi/blitbuffer")
local ZenCard = require("common/ui/zen_card")

---@class ZenChartInk
local M = {}

local function is_rgb(color)
    return Blitbuffer.isColor8 ~= nil and not Blitbuffer.isColor8(color)
end

-- The accent blended over white by `share` (0..1), or nil without an accent.
---@param share number
---@return ZenBlitbuffer?
function M.tint(share)
    if not Accent.isEnabled() then return nil end
    local color = Accent.color()
    if share >= 1 then return color end
    local mixed = Blitbuffer.COLOR_WHITE:getColorRGB32()
    mixed:blend(color, math.floor(share * 255 + 0.5))
    return mixed
end

-- Bars round their tops with Rounded corners (Library > Covers).
---@return boolean
function M.roundedBars()
    local manager = package.loaded["config/manager"]
    local config = manager and manager.get and manager.get()
    return type(config) == "table" and type(config.features) == "table"
        and config.features.browser_cover_rounded_corners == true
end

-- A filled rect in a gray or an RGB colour, its corners (or with top_only its top corners) rounded by r.
---@param bb ZenBlitbuffer
---@param x integer
---@param y integer
---@param w integer
---@param h integer
---@param color ZenBlitbuffer
---@param r? integer
---@param top_only? boolean
function M.fill(bb, x, y, w, h, color, r, top_only)
    if w <= 0 or h <= 0 then return end
    local paint = is_rgb(color) and bb.paintRectRGB32 or bb.paintRect
    if r and r > 0 then
        ZenCard.eachRoundedRow(x, y, w, h, r, function(fx, fy, fw, fh) paint(bb, fx, fy, fw, fh, color) end, top_only)
    else
        paint(bb, x, y, w, h, color)
    end
end

-- A filled circle in a gray or an RGB colour; a rounded rect this small looks octagonal.
---@param bb ZenBlitbuffer
---@param x integer
---@param y integer
---@param size integer diameter
---@param color ZenBlitbuffer
function M.dot(bb, x, y, size, color)
    for row = 0, size - 1 do
        local dy = row + 0.5 - size / 2
        local cut = math.floor(size / 2 - math.sqrt(size * size / 4 - dy * dy) + 0.5)
        M.fill(bb, x + cut, y + row, size - cut * 2, 1, color)
    end
end

-- A pill in a gray or an RGB colour.
---@param bb ZenBlitbuffer
---@param x integer
---@param y integer
---@param w integer
---@param h integer
---@param color ZenBlitbuffer
function M.pill(bb, x, y, w, h, color)
    local Pill = require("common/ui/pill")
    if is_rgb(color) then
        M.fill(bb, x, y, w, h, color, Pill.radius(w, h))
    else
        Pill.paint(bb, x, y, w, h, color)
    end
end

-- An outline in a gray or an RGB colour.
---@param bb ZenBlitbuffer
---@param x integer
---@param y integer
---@param w integer
---@param h integer
---@param bw integer
---@param color ZenBlitbuffer
---@param r? integer
---@param top_only? boolean round only the top corners, as `fill` does
function M.border(bb, x, y, w, h, bw, color, r, top_only)
    if top_only then
        r = math.max(0, math.min(r or 0, math.floor(w / 2), h))
        for j = 0, r - 1 do
            local cut, side = ZenCard.cornerCut(r, j), bw
            if j >= bw then side = bw + ZenCard.cornerCut(r - bw, j - bw) end
            if j < bw then
                M.fill(bb, x + cut, y + j, w - cut * 2, 1, color)
            else
                M.fill(bb, x + cut, y + j, side - cut, 1, color)
                M.fill(bb, x + w - side, y + j, side - cut, 1, color)
            end
        end
        local top = math.max(r, bw)
        M.fill(bb, x, y + r, w, top - r, color)
        M.fill(bb, x, y + top, bw, h - top, color)
        M.fill(bb, x + w - bw, y + top, bw, h - top, color)
        M.fill(bb, x, y + h - bw, w, bw, color)
    elseif is_rgb(color) and bb.paintBorderRGB32 then
        bb:paintBorderRGB32(x, y, w, h, bw, color, r)
    else
        bb:paintBorder(x, y, w, h, bw, color, r)
    end
end

return M
