-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Rounded box around a widget: a background painted under it, so text and covers stay on top,
-- and an optional border. The widget's white fills are cleared so the background shows.
local Blitbuffer = require("ffi/blitbuffer")
local Geom = require("ui/geometry")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local WidgetResources = require("common/ui/widget_resources")
local _ = require("gettext")

---@class ZenCardStyle
---@field border? boolean|string true for black, "darker" for a darker shade of the background
---@field color? string a PALETTE key, "#RRGGBB", or "mixed" (a PALETTE colour per widget)
---@field opacity? number 0-100, how much the background hides what's behind it (default 100)

---@class ZenCard
---@field width integer
---@field height integer
---@field padding integer inset of the wrapped widget
---@field style ZenCardStyle
---@field dimen table
---@field new fun(self: ZenCard, o: table): ZenCard
local M = WidgetContainer:extend{
    padding = 0,
}

M.RADIUS = 10

-- Light enough that black text stays readable on grayscale and colour screens.
M.PALETTE = {
    { key = "gray_light", label = _("Light gray"), rgb = { 0xEB, 0xEB, 0xEB } },
    { key = "gray", label = _("Gray"), rgb = { 0xD6, 0xD6, 0xD6 } },
    { key = "blue", label = _("Blue"), rgb = { 0xCC, 0xD8, 0xF4 }, color = true },
    { key = "green", label = _("Green"), rgb = { 0xD5, 0xE8, 0xC8 }, color = true },
    { key = "yellow", label = _("Yellow"), rgb = { 0xF4, 0xEC, 0xBE }, color = true },
    { key = "orange", label = _("Orange"), rgb = { 0xF6, 0xDB, 0xC2 }, color = true },
    { key = "pink", label = _("Pink"), rgb = { 0xF3, 0xD3, 0xDD }, color = true },
    { key = "purple", label = _("Purple"), rgb = { 0xDE, 0xD5, 0xF2 }, color = true },
}

local by_key = {}
for _i, entry in ipairs(M.PALETTE) do by_key[entry.key] = entry end

---@param color any
---@return integer[]? rgb
local function hex_rgb(color)
    if type(color) ~= "string" then return nil end
    local r, g, b = color:match("^#(%x%x)(%x%x)(%x%x)$")
    if r then return { tonumber(r, 16), tonumber(g, 16), tonumber(b, 16) } end
end

-- The style of the `index`th boxed widget: "mixed" takes the next palette colour, the colour
-- ones only on colour screens.
---@param style ZenCardStyle
---@param index integer
---@return ZenCardStyle
function M.itemStyle(style, index)
    if style.color ~= "mixed" then return style end
    local colour = require("common/ui/accent").isSupported()
    local keys = {}
    for _i, entry in ipairs(M.PALETTE) do
        if (entry.color == true) == colour then keys[#keys + 1] = entry.key end
    end
    return { border = style.border, opacity = style.opacity, color = keys[(index - 1) % #keys + 1] }
end

-- Pixels a corner of radius r cuts off each end of row j (0 at the rect's edge).
---@param r integer
---@param j integer
---@return integer
function M.cornerCut(r, j)
    return math.ceil(r - math.sqrt(r * r - (r - j) * (r - j)))
end

-- Calls fill(x, y, w, h) over a rounded rect: the middle band, then each corner row. With
-- top_only the bottom corners stay square.
---@param x integer
---@param y integer
---@param w integer
---@param h integer
---@param r integer
---@param fill fun(x: integer, y: integer, w: integer, h: integer)
---@param top_only? boolean
function M.eachRoundedRow(x, y, w, h, r, fill, top_only)
    local ends = top_only and 1 or 2
    r = math.max(0, math.min(r, math.floor(w / 2), math.floor(h / ends)))
    if h - r * ends > 0 then fill(x, y + r, w, h - r * ends) end
    for j = 0, r - 1 do
        local cut = M.cornerCut(r, j)
        fill(x + cut, y + j, w - cut * 2, 1)
        if not top_only then fill(x + cut, y + h - 1 - j, w - cut * 2, 1) end
    end
end

-- A style that draws something, or nil.
---@param style any
---@return ZenCardStyle?
function M.active(style)
    if type(style) ~= "table" then return nil end
    local color = style.color
    if style.border == true or style.border == "darker" or by_key[color] or color == "mixed" or hex_rgb(color) then return style end
end

---@param style ZenCardStyle
---@return integer[]? rgb
local function style_rgb(style)
    local entry = by_key[style.color]
    return entry and entry.rgb or hex_rgb(style.color)
end

---@param style ZenCardStyle
---@return table? color a ColorRGB32 whose alpha is the opacity
local function fill_color(style)
    local rgb = style_rgb(style)
    local opacity = math.max(0, math.min(100, tonumber(style.opacity) or 100))
    if not rgb or opacity == 0 then return nil end
    return Blitbuffer.ColorRGB32(rgb[1], rgb[2], rgb[3], math.floor(opacity * 255 / 100 + 0.5))
end

-- The background, only inside `clip` when given (a partial repaint).
---@param bb ZenBlitbuffer
---@param x integer
---@param y integer
---@param w integer
---@param h integer
---@param style ZenCardStyle
---@param clip? table x, y, w, h
function M.paintFill(bb, x, y, w, h, style, clip)
    local color = fill_color(style)
    if not color then return end
    local fill
    if not bb.blendRectRGB32 then -- KOReader before 2024.11: solid gray
        local gray = Blitbuffer.Color8(math.floor(0.299 * color.r + 0.587 * color.g + 0.114 * color.b + 0.5))
        fill = function(fx, fy, fw, fh) bb:paintRect(fx, fy, fw, fh, gray) end
    elseif color.alpha == 0xFF then
        fill = function(fx, fy, fw, fh) bb:paintRectRGB32(fx, fy, fw, fh, color) end
    else
        fill = function(fx, fy, fw, fh) bb:blendRectRGB32(fx, fy, fw, fh, color) end
    end
    local r = require("device").screen:scaleBySize(M.RADIUS)
    M.eachRoundedRow(x, y, w, h, r, function(fx, fy, fw, fh)
        if clip then
            local cx, cy = math.max(fx, clip.x), math.max(fy, clip.y)
            fw, fh = math.min(fx + fw, clip.x + clip.w) - cx, math.min(fy + fh, clip.y + clip.h) - cy
            if fw <= 0 or fh <= 0 then return end
            fx, fy = cx, cy
        end
        fill(fx, fy, fw, fh)
    end)
end

function M:init()
    self.dimen = Geom:new{ w = self.width, h = self.height }
end

---@return table
function M:getSize()
    return self.dimen
end

---@param bb ZenBlitbuffer
---@param x integer
---@param y integer
function M:paintTo(bb, x, y)
    self.dimen.x, self.dimen.y = x, y
    M.paintFill(bb, x, y, self.width, self.height, self.style)
    local child = self[1]
    if child then
        -- Rebuilt rows swap the child, so clear each new one once.
        if self._cleared ~= child then
            require("common/ui/background").clearWhiteBackgrounds(child)
            self._cleared = child
        end
        local Background = require("common/ui/background")
        local filled = fill_color(self.style) and 1 or 0 -- cdata: never compared with nil
        Background.fill_depth = Background.fill_depth + filled
        child:paintTo(bb, x + self.padding, y + self.padding)
        Background.fill_depth = Background.fill_depth - filled
    end
    M.paintBorder(bb, x, y, self.width, self.height, self.style)
end

-- Black, or "darker": the background colour at 55%, dark gray without one.
---@param bb ZenBlitbuffer
---@param x integer
---@param y integer
---@param w integer
---@param h integer
---@param style ZenCardStyle
function M.paintBorder(bb, x, y, w, h, style)
    local border = style.border
    if border ~= true and border ~= "darker" then return end
    local bw, r = require("ui/size").border.thin, require("device").screen:scaleBySize(M.RADIUS)
    local rgb = border == "darker" and style_rgb(style)
    if not rgb then
        bb:paintBorder(x, y, w, h, bw, border == true and Blitbuffer.COLOR_BLACK or Blitbuffer.COLOR_DARK_GRAY, r)
        return
    end
    local c = Blitbuffer.ColorRGB32(math.floor(rgb[1] * 0.55), math.floor(rgb[2] * 0.55), math.floor(rgb[3] * 0.55), 0xFF)
    if bb.paintBorderRGB32 then bb:paintBorderRGB32(x, y, w, h, bw, c, r) else bb:paintBorder(x, y, w, h, bw, c:getColor8(), r) end
end

-- Repaints the background under part of the box, before its widget repaints there.
---@param bb ZenBlitbuffer
---@param region table x, y, w, h on screen
function M:paintFillIn(bb, region)
    local d = self.dimen
    if d.x then M.paintFill(bb, d.x, d.y, self.width, self.height, self.style, region) end
end

function M:free()
    WidgetResources.free(self[1])
end

return M
