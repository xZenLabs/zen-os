-- common/ui/icons/badge_icon.lua
-- Icons drawn on cover badges in the badge's colours. An icon pack (or the
-- custom icons folder) can replace the marks on ZenOS's own cover badges:
-- "favorite_badge" for the favorite star, and "complete_badge",
-- "tbr_badge" and "on_hold_badge" for the read status badge. The icon is
-- an SVG or PNG; only its shape counts, as its dark, opaque pixels are
-- painted in the badge's text colour.

local Blitbuffer = require("ffi/blitbuffer")
local logger = require("common/core/zen_logger").new("badge_icon")

local M = {}

-- icon .. "|" .. size -> alpha mask (BB8), or false when it can't be drawn.
local masks = {}
local mask_count = 0
local MAX_MASKS = 64

--- The active icon pack's (or custom icons folder's) icon by this name, or
-- nil when custom icons are off or there's none (see IconPacks.custom()).
function M.packIcon(name)
    local IconPacks = package.loaded["common/ui/icons/icon_packs"]
    if type(IconPacks) ~= "table" or type(IconPacks.custom) ~= "function" then return nil end
    local ok, path = pcall(IconPacks.custom, name)
    return ok and type(path) == "string" and path or nil
end

-- The width and height in a PNG file's header (its IHDR chunk), or nil
-- when it isn't a PNG. Reading them doesn't decode the image.
local function png_size(icon)
    local f = io.open(icon, "rb")
    if not f then return nil end
    local header = f:read(24)
    f:close()
    if not header or #header < 24 or header:sub(1, 8) ~= "\137PNG\r\n\26\n"
            or header:sub(13, 16) ~= "IHDR" then
        return nil
    end
    local function u32(i)
        local a, b, c, d = header:byte(i, i + 3)
        return ((a * 256 + b) * 256 + c) * 256 + d
    end
    return u32(17), u32(21)
end

-- The icon drawn to fit a size × size square: an SVG by its own rules, any
-- other image (a PNG) at its own proportions (KOReader stretches an image
-- to the size it's asked for). A PNG's size comes from its header, so it's
-- decoded once, straight to the size drawn; any other image is decoded
-- once and the decoded image scaled. Also returns true when the pixels are
-- straight alpha (NanoSVG) rather than premultiplied (MuPDF).
local function render(icon, size)
    local RenderImage = require("ui/renderimage")
    if icon:lower():sub(-4) == ".svg" then
        return RenderImage:renderSVGImageFile(icon, size, size)
    end
    local function fit(w, h)
        local scale = size / math.max(w, h)
        return math.max(1, math.floor(w * scale + 0.5)), math.max(1, math.floor(h * scale + 0.5))
    end
    local w, h = png_size(icon)
    if w and h then
        if w <= 0 or h <= 0 then return nil end
        return RenderImage:renderImageFile(icon, false, fit(w, h))
    end
    local natural = RenderImage:renderImageFile(icon, false)
    if not natural then return nil end
    w, h = natural:getWidth(), natural:getHeight()
    if w <= 0 or h <= 0 then
        natural:free()
        return nil
    end
    local tw, th = fit(w, h)
    if tw == w and th == h then return natural end
    return RenderImage:scaleBlitBuffer(natural, tw, th, true)
end

-- The icon as an alpha mask (ink = 255), so it can be painted in any colour.
local function mask(icon, size)
    local key = icon .. "|" .. size
    local cached = masks[key]
    if cached ~= nil then return cached or nil end
    local ok, src, straight = pcall(render, icon, size)
    local result = false
    if ok and src then
        local w, h = src:getWidth(), src:getHeight()
        local out = Blitbuffer.new(w, h, Blitbuffer.TYPE_BB8)
        for y = 0, h - 1 do
            for x = 0, w - 1 do
                local c = src:getPixel(x, y)
                -- Dark, opaque pixels are ink: works for an icon drawn on a
                -- transparent background and for one on white. Premultiplied
                -- pixels already hold grey × alpha, so ink is alpha - grey.
                local alpha, grey = c:getAlpha(), c:getColor8().a
                local ink
                if straight then
                    ink = math.floor(alpha * (255 - grey) / 255 + 0.5)
                else
                    ink = math.max(0, alpha - grey)
                end
                out:setPixel(x, y, Blitbuffer.Color8(ink))
            end
        end
        src:free()
        result = out
    else
        logger.warn("badge icon can't be drawn", icon, src)
    end
    if mask_count >= MAX_MASKS then
        M.clear()
    end
    masks[key] = result
    mask_count = mask_count + 1
    return result or nil
end

--- Paints icon (an SVG or PNG file) centred on cx, cy, fitted to a
-- size × size square, its dark shapes in foreground. Returns false when
-- the icon can't be drawn, so the caller can draw its own mark instead.
function M.paint(bb, icon, cx, cy, size, foreground)
    local m = mask(icon, math.max(1, math.floor(size)))
    if not m then return false end
    local mw, mh = m:getWidth(), m:getHeight()
    local mx, my = cx - math.floor(mw / 2), cy - math.floor(mh / 2)
    if Blitbuffer.isColor8 and not Blitbuffer.isColor8(foreground) then
        bb:colorblitFromRGB32(m, mx, my, 0, 0, mw, mh, foreground)
    else
        bb:colorblitFrom(m, mx, my, 0, 0, mw, mh, foreground)
    end
    return true
end

--- Paints the icon pack's icon by this name as paint() does. False when
-- the pack has none or it can't be drawn: the caller draws its own mark.
function M.paintPack(bb, name, cx, cy, size, foreground)
    local icon = M.packIcon(name)
    return icon ~= nil and M.paint(bb, icon, cx, cy, size, foreground)
end

--- Frees the cached icon masks.
function M.clear()
    for _k, m in pairs(masks) do if m then m:free() end end
    masks, mask_count = {}, 0
end

-- A pack installed over another keeps its icons' paths: drop the icons
-- drawn from the old files.
do
    local ok, IconPacks = pcall(require, "common/ui/icons/icon_packs")
    if ok and type(IconPacks) == "table" and type(IconPacks.onPacksActivated) == "function" then
        IconPacks.onPacksActivated("badge_icon", function() M.clear() end)
    end
end

return M
