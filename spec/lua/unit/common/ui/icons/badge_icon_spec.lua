-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

require("ffi/loadlib")

describe("badge icons", function()
    local Blitbuffer = require("ffi/blitbuffer")
    local BadgeIcon, warnings, icon_base, icon_path, loaded

    -- A black square on a transparent background, inset in a 24x24 box.
    local SQUARE_SVG = [[<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24">
<rect x="4" y="4" width="16" height="16" fill="#000000"/></svg>]]

    -- A black bar 6 wide and 24 high on a transparent background.
    local BAR_PNG = "\137\80\78\71\13\10\26\10\0\0\0\13\73\72\68\82\0\0\0\6\0\0\0\24\8\6\0\0\0\217\16\140\163\0\0\0\21\73\68\65\84\120\218\99\96\96\96\248\143\3\143\74\140\74\144\43\1\0\76\57\143\113\130\0\155\185\0\0\0\0\73\69\78\68\174\66\96\130"

    -- Three pixels: opaque black, translucent white, translucent grey
    -- (128, 128, 128 at alpha 128).
    local TRANSLUCENT_PNG = "\137\80\78\71\13\10\26\10\0\0\0\13\73\72\68\82\0\0\0\3\0\0\0\1\8\6\0\0\0\27\224\20\180\0\0\0\17\73\68\65\84\120\218\99\96\96\96\248\15\4\13\32\0\0\37\111\6\125\13\238\15\148\0\0\0\0\73\69\78\68\174\66\96\130"

    before_each(function()
        warnings = {}
        -- Drawing loads ui/renderimage and more with the fake device below:
        -- put back exactly the modules there were, so later specs get the
        -- real ones.
        loaded = {}
        for name, module in pairs(package.loaded) do loaded[name] = module end
        ZenSpec.fake("device")
        ZenSpec.replace("common/core/zen_logger", {
            now = function() return 0 end,
            new = function()
                return {
                    warn = function(...) warnings[#warnings + 1] = { ... } end,
                    dbg = function() end,
                }
            end,
        })
        ZenSpec.unload("common/ui/icons/badge_icon")
        BadgeIcon = require("common/ui/icons/badge_icon")
        icon_base = os.tmpname() -- os.tmpname() creates this file
        icon_path = icon_base .. ".svg"
        local f = assert(io.open(icon_path, "w"))
        f:write(SQUARE_SVG)
        f:close()
    end)

    after_each(function()
        BadgeIcon.clear()
        os.remove(icon_path)
        os.remove(icon_base)
        for name in pairs(package.loaded) do
            if loaded[name] == nil then package.loaded[name] = nil end
        end
        for name, module in pairs(loaded) do package.loaded[name] = module end
    end)

    local function white_bb(w, h)
        local bb = Blitbuffer.new(w, h, Blitbuffer.TYPE_BB8)
        bb:fill(Blitbuffer.COLOR_WHITE)
        return bb
    end

    it("finds icons by name in the icon pack", function()
        ZenSpec.replace("common/ui/icons/icon_packs", {
            custom = function(n) if n == "favorite_badge" then return "/pack/favorite_badge.svg" end end,
        })
        assert.are.equal("/pack/favorite_badge.svg", BadgeIcon.packIcon("favorite_badge"))
        assert.is_nil(BadgeIcon.packIcon("other"))
        ZenSpec.replace("common/ui/icons/icon_packs", { custom = function() error("broken") end })
        assert.is_nil(BadgeIcon.packIcon("favorite_badge"))
        package.loaded["common/ui/icons/icon_packs"] = nil
        assert.is_nil(BadgeIcon.packIcon("favorite_badge"))
    end)

    it("paints an icon's shape centred where it's asked, in the colour asked", function()
        local bb = white_bb(100, 100)
        assert.is_true(BadgeIcon.paint(bb, icon_path, 30, 40, 20, Blitbuffer.COLOR_BLACK))
        -- The square's ink at the centre, nothing far from it.
        assert.are.equal(0x00, bb:getPixel(30, 40):getColor8().a)
        assert.are.equal(0xFF, bb:getPixel(80, 80):getColor8().a)
        -- The same shape in white on black.
        bb:fill(Blitbuffer.COLOR_BLACK)
        assert.is_true(BadgeIcon.paint(bb, icon_path, 30, 40, 20, Blitbuffer.COLOR_WHITE))
        assert.are.equal(0xFF, bb:getPixel(30, 40):getColor8().a)
        assert.are.equal(0x00, bb:getPixel(80, 80):getColor8().a)
        bb:free()
    end)

    it("says an icon it can't draw can't be drawn, and logs it once", function()
        local bb = white_bb(100, 100)
        assert.is_false(BadgeIcon.paint(bb, "/nonexistent/icon.svg", 30, 40, 20, Blitbuffer.COLOR_BLACK))
        assert.is_false(BadgeIcon.paint(bb, "/nonexistent/icon.svg", 30, 40, 20, Blitbuffer.COLOR_BLACK))
        assert.are.equal(1, #warnings)
        assert.are.equal(0xFF, bb:getPixel(30, 40):getColor8().a)
        bb:free()
    end)

    it("paints a PNG icon at its own proportions", function()
        local png_base = os.tmpname()
        local png_path = png_base .. ".png"
        local f = assert(io.open(png_path, "wb"))
        f:write(BAR_PNG)
        f:close()
        local bb = white_bb(100, 100)
        local ok = BadgeIcon.paint(bb, png_path, 50, 50, 40, Blitbuffer.COLOR_BLACK)
        os.remove(png_path)
        os.remove(png_base)
        assert.is_true(ok)
        -- The bar up the middle ...
        assert.are.equal(0x00, bb:getPixel(50, 32):getColor8().a)
        assert.are.equal(0x00, bb:getPixel(50, 68):getColor8().a)
        -- ... and not stretched to a square: white either side of it.
        assert.are.equal(0xFF, bb:getPixel(38, 50):getColor8().a)
        assert.are.equal(0xFF, bb:getPixel(62, 50):getColor8().a)
        bb:free()
    end)

    it("reads ink from a PNG's premultiplied pixels", function()
        local png_base = os.tmpname()
        local png_path = png_base .. ".png"
        local f = assert(io.open(png_path, "wb"))
        f:write(TRANSLUCENT_PNG)
        f:close()
        local bb = white_bb(100, 100)
        -- Drawn at its own size: the three pixels land at x = 49, 50, 51.
        local ok = BadgeIcon.paint(bb, png_path, 50, 50, 3, Blitbuffer.COLOR_BLACK)
        os.remove(png_path)
        os.remove(png_base)
        assert.is_true(ok)
        -- Opaque black is full ink.
        assert.are.equal(0x00, bb:getPixel(49, 50):getColor8().a)
        -- Translucent white is no ink at all.
        assert.are.equal(0xFF, bb:getPixel(50, 50):getColor8().a)
        -- Translucent mid grey is half its alpha in ink: about 64 of 255.
        local grey = bb:getPixel(51, 50):getColor8().a
        assert.is_true(math.abs(grey - (255 - 64)) <= 3, "got " .. grey)
        bb:free()
    end)

    it("paints the icon pack's icon by name, or says there's none", function()
        ZenSpec.replace("common/ui/icons/icon_packs", {
            custom = function(n) if n == "complete_badge" then return icon_path end end,
        })
        local bb = white_bb(100, 100)
        assert.is_false(BadgeIcon.paintPack(bb, "tbr_badge", 30, 40, 30, Blitbuffer.COLOR_BLACK))
        assert.are.equal(0xFF, bb:getPixel(30, 40):getColor8().a)
        assert.is_true(BadgeIcon.paintPack(bb, "complete_badge", 30, 40, 30, Blitbuffer.COLOR_BLACK))
        assert.are.equal(0x00, bb:getPixel(30, 40):getColor8().a)
        bb:free()
    end)

    it("draws an icon again after the cache is cleared", function()
        local bb = white_bb(100, 100)
        assert.is_true(BadgeIcon.paint(bb, icon_path, 30, 40, 20, Blitbuffer.COLOR_BLACK))
        -- The file goes away: the cached mask is used until the cache is
        -- cleared.
        os.remove(icon_path)
        assert.is_true(BadgeIcon.paint(bb, icon_path, 30, 40, 20, Blitbuffer.COLOR_BLACK))
        BadgeIcon.clear()
        assert.is_false(BadgeIcon.paint(bb, icon_path, 30, 40, 20, Blitbuffer.COLOR_BLACK))
        bb:free()
    end)

    it("draws an icon again after an icon pack scan replaced packs", function()
        local listener
        ZenSpec.replace("common/ui/icons/icon_packs", {
            onPacksActivated = function(key, fn)
                if key == "badge_icon" then listener = fn end
            end,
        })
        ZenSpec.unload("common/ui/icons/badge_icon")
        BadgeIcon = require("common/ui/icons/badge_icon")
        assert.is_function(listener)

        local bb = white_bb(100, 100)
        assert.is_true(BadgeIcon.paint(bb, icon_path, 30, 40, 20, Blitbuffer.COLOR_BLACK))
        -- A pack installed over another: the icon at the same path is gone.
        os.remove(icon_path)
        assert.is_true(BadgeIcon.paint(bb, icon_path, 30, 40, 20, Blitbuffer.COLOR_BLACK))
        listener({ { id = "pack" } })
        assert.is_false(BadgeIcon.paint(bb, icon_path, 30, 40, 20, Blitbuffer.COLOR_BLACK))
        bb:free()
    end)
end)
