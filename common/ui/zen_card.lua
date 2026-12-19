-- Rounded box around a widget: an optional border and a background colour multiplied over
-- the painted widget, so text and opaque white fills inside take the colour.
local Blitbuffer = require("ffi/blitbuffer")
local Geom = require("ui/geometry")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local WidgetResources = require("common/ui/widget_resources")
local _ = require("gettext")

---@class ZenCardStyle
---@field border? boolean
---@field color? string a PALETTE key, "#RRGGBB", or "mixed" (a PALETTE colour per widget)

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
    return { border = style.border, color = keys[(index - 1) % #keys + 1] }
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
    if style.border == true or by_key[color] or color == "mixed" or hex_rgb(color) then return style end
end

---@param bb ZenBlitbuffer
---@param x integer
---@param y integer
---@param w integer
---@param h integer
---@param style ZenCardStyle
function M.paint(bb, x, y, w, h, style)
    local Screen = require("device").screen
    local r = Screen:scaleBySize(M.RADIUS)
    local entry = by_key[style.color]
    local rgb = entry and entry.rgb or hex_rgb(style.color)
    if rgb then
        if require("common/ui/accent").isSupported() and bb.multiplyRectRGB then
            local color = Blitbuffer.ColorRGB32(rgb[1], rgb[2], rgb[3], 0xFF)
            M.eachRoundedRow(x, y, w, h, r, function(fx, fy, fw, fh) bb:multiplyRectRGB(fx, fy, fw, fh, color) end)
        else
            local by = 1 - (0.299 * rgb[1] + 0.587 * rgb[2] + 0.114 * rgb[3]) / 255
            M.eachRoundedRow(x, y, w, h, r, function(fx, fy, fw, fh) bb:darkenRect(fx, fy, fw, fh, by) end)
        end
    end
    if style.border == true then
        bb:paintBorder(x, y, w, h, require("ui/size").border.thin, Blitbuffer.COLOR_BLACK, r)
    end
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
    if self[1] then self[1]:paintTo(bb, x + self.padding, y + self.padding) end
    M.paint(bb, x, y, self.width, self.height, self.style)
end

function M:free()
    WidgetResources.free(self[1])
end

return M
