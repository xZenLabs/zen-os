-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

local Blitbuffer = require("ffi/blitbuffer")
local ChartInk = require("common/ui/chart_ink")
local Geom = require("ui/geometry")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local Pill = require("common/ui/pill")
local TextWidget = require("ui/widget/textwidget")
local utils = require("common/core/utils")

---@class ZenBookProgress
local M = {}

local function clamp_ratio(value)
    value = tonumber(value)
    if not value then return nil end
    if value < 0 then return 0 end
    if value > 1 then return 1 end
    return value
end

---@param ratio number?
---@param width number?
---@param height number?
---@param fill? ZenBlitbuffer the filled part's colour, gray by default
---@param track? ZenBlitbuffer the unfilled part's colour on a dark background, which drops the outline
---@return table a pill with a thin black outline
function M.bar(ratio, width, height, fill, track)
    ratio = clamp_ratio(ratio) or 0
    width = math.max(1, math.floor(tonumber(width) or 1))
    height = math.max(1, math.floor(tonumber(height) or 1))
    local fill_w = math.floor(width * ratio)
    local border = require("ui/size").border.thin
    return {
        dimen = Geom:new{ w = width, h = height },
        getSize = function(self) return self.dimen end,
        handleEvent = function() return false end,
        free = function() end,
        paintTo = function(_self, bb, x, y)
            Pill.paint(bb, x, y, width, height, track or Blitbuffer.COLOR_LIGHT_GRAY)
            if fill_w > 0 then
                ChartInk.pill(bb, x, y, math.min(width, math.max(fill_w, height)),
                    height, fill or Blitbuffer.COLOR_GRAY_5)
            end
            if not track and height >= border * 3 then
                bb:paintBorder(x, y, width, height, border, Blitbuffer.COLOR_BLACK, Pill.radius(width, height))
            end
        end,
    }
end

---@param opts? table
---@return table?
function M.build(opts)
    opts = opts or {}
    local ratio = clamp_ratio(opts.ratio)
    if ratio == nil then return nil end

    local width = math.max(1, math.floor(tonumber(opts.width) or 1))
    local bar_h = math.max(1, math.floor(tonumber(opts.bar_height) or 1))
    local left_text = opts.left_text
        or string.format("%d%%", math.floor(ratio * 100 + 0.5))
    local pages = tonumber(opts.pages)
    local right_text = opts.right_text
        or (pages and pages > 0 and utils.formatPageCount(pages) or "")
    local left = TextWidget:new{
        text = left_text,
        face = opts.face,
        bold = opts.bold == true,
        fgcolor = Blitbuffer.COLOR_BLACK,
        padding = 0,
    }
    local right = TextWidget:new{
        text = right_text,
        face = opts.face,
        bold = opts.bold == true,
        fgcolor = Blitbuffer.COLOR_BLACK,
        padding = 0,
    }
    local gap = math.max(2, math.floor(tonumber(opts.gap) or width * 0.02))
    local bar_w = math.max(20,
        width - left:getSize().w - right:getSize().w - gap * 2)
    return HorizontalGroup:new{
        align = "center",
        left,
        HorizontalSpan:new{ width = gap },
        M.bar(ratio, bar_w, bar_h, opts.fill),
        HorizontalSpan:new{ width = gap },
        right,
    }
end

return M
