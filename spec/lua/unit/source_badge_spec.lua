require("ffi/loadlib")

describe("book source badges", function()
    local Blitbuffer = require("ffi/blitbuffer")
    local BookSources, SourceBadge, warnings, icon_base, icon_path, plugin, original_device, original_icon_packs

    -- A black square on a transparent background, inset in a 24x24 box.
    local SQUARE_SVG = [[<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24">
<rect x="4" y="4" width="16" height="16" fill="#000000"/></svg>]]

    before_each(function()
        warnings = {}
        plugin = rawget(_G, "__ZEN_UI_PLUGIN")
        original_device = package.loaded["device"]
        original_icon_packs = package.loaded["common/icon_packs"]
        _G.__ZEN_UI_PLUGIN = nil
        ZenSpec.replace("common/zen_logger", {
            now = function() return 0 end,
            new = function()
                return {
                    warn = function(...) warnings[#warnings + 1] = { ... } end,
                    dbg = function() end,
                }
            end,
        })
        ZenSpec.replace("common/book_sources_kindle", { books = function() return {} end })
        ZenSpec.replace("device", { screen = { scaleBySize = function(_self, size) return size end } })
        ZenSpec.unload("common/book_sources")
        ZenSpec.unload("common/source_badge")
        BookSources = require("common/book_sources")
        SourceBadge = require("common/source_badge")
        icon_base = os.tmpname() -- os.tmpname() creates this file
        icon_path = icon_base .. ".svg"
        local f = assert(io.open(icon_path, "w"))
        f:write(SQUARE_SVG)
        f:close()
    end)

    after_each(function()
        SourceBadge.clear()
        os.remove(icon_path)
        os.remove(icon_base)
        _G.__ZEN_UI_PLUGIN = plugin
        package.loaded["device"] = original_device
        package.loaded["common/icon_packs"] = original_icon_packs
    end)

    it("names a badge for icon packs by its source", function()
        local name
        BookSources.register("cloud", {
            books = function() return {} end,
            badge = function() return { icon = "/i/cloud.svg", name = name } end,
        })
        name = "cloud"
        assert.are.same({ icon = "/i/cloud.svg", name = "cloud.badge.cloud" }, BookSources.badge("/books/a.epub"))
        name = "not-in_catalog2"
        assert.are.equal("cloud.badge.not-in_catalog2", BookSources.badge("/books/a.epub").name)
        -- Names that could reach another source's or ZenOS's icons are ignored.
        for _i, bad in ipairs({ "", "a.b", "../home", "-x", "a b", 3 }) do
            name = bad
            assert.are.same({ icon = "/i/cloud.svg" }, BookSources.badge("/books/a.epub"))
        end
    end)

    it("draws a named badge's icon from the icon pack when it has one", function()
        local custom = {}
        BookSources.register("cloud", {
            books = function() return {} end,
            badge = function(path)
                if path == "/books/plain.epub" then return { icon = "/i/cloud.svg" } end
                return { icon = "/i/cloud.svg", name = "cloud" }
            end,
        })
        local asked = {}
        ZenSpec.replace("common/icon_packs", {
            custom = function(n)
                asked[#asked + 1] = n
                return custom[n]
            end,
        })
        assert.are.equal("/i/cloud.svg", SourceBadge.get("/books/a.epub").icon)
        custom["cloud.badge.cloud"] = "/pack/cloud.badge.cloud.svg"
        assert.are.same({ icon = "/pack/cloud.badge.cloud.svg", name = "cloud.badge.cloud" },
            SourceBadge.get("/books/a.epub"))
        assert.are.equal("/i/cloud.svg", SourceBadge.get("/books/plain.epub").icon)
        assert.are.same({ "cloud.badge.cloud", "cloud.badge.cloud" }, asked)
        -- A PNG too.
        custom["cloud.badge.cloud"] = "/pack/cloud.badge.cloud.png"
        assert.are.equal("/pack/cloud.badge.cloud.png", SourceBadge.get("/books/a.epub").icon)
        -- Without icon packs, the source's own icon.
        package.loaded["common/icon_packs"] = nil
        assert.are.equal("/i/cloud.svg", SourceBadge.get("/books/a.epub").icon)
    end)

    it("takes the badge from the first source that gives one", function()
        BookSources.register("broken", {
            books = function() return {} end,
            badge = function() error("badge failed") end,
        })
        BookSources.register("odd", {
            books = function() return {} end,
            badge = function() return { icon = "" } end,
        })
        BookSources.register("cloud", {
            books = function() return {} end,
            badge = function(path) if path == "/books/a.epub" then return { icon = "/i/cloud.svg" } end end,
        })
        BookSources.register("later", {
            books = function() return {} end,
            badge = function() return { icon = "/i/other.svg" } end,
        })

        assert.are.same({ icon = "/i/cloud.svg" }, BookSources.badge("/books/a.epub"))
        assert.are.same({ icon = "/i/other.svg" }, BookSources.badge("/books/b.epub"))
        assert.is_nil(BookSources.badge(""))
        assert.is_nil(BookSources.badge(nil))
        assert.is_true(#warnings > 0)
        assert.are.same({ icon = "/i/cloud.svg" }, SourceBadge.get("/books/a.epub"))
    end)

    it("takes a source's badge for books it doesn't own", function()
        local owns_asked = false
        BookSources.register("catalog", {
            books = function() return {} end,
            owns = function()
                owns_asked = true
                return false
            end,
            badge = function(path)
                if path == "/library/local.epub" then return { icon = "/i/check.svg" } end
            end,
        })
        BookSources.register("later", {
            books = function() return {} end,
            badge = function() return { icon = "/i/other.svg" } end,
        })

        assert.are.same({ icon = "/i/check.svg" }, BookSources.badge("/library/local.epub"))
        assert.are.same({ icon = "/i/other.svg" }, BookSources.badge("/library/other.epub"))
        assert.is_false(owns_asked)
    end)

    it("logs a failing source's badge once and skips it until it reports a change", function()
        local calls, fail = 0, true
        BookSources.register("broken", {
            books = function() return {} end,
            badge = function()
                calls = calls + 1
                if fail then error("badge failed") end
                return { icon = "/i/fixed.svg" }
            end,
        })
        BookSources.register("cloud", {
            books = function() return {} end,
            badge = function() return { icon = "/i/cloud.svg" } end,
        })
        local before = #warnings
        for _i = 1, 5 do
            assert.are.same({ icon = "/i/cloud.svg" }, BookSources.badge("/books/a.epub"))
        end
        assert.are.equal(1, calls)
        assert.are.equal(before + 1, #warnings)

        fail = false
        BookSources.statusChanged()
        assert.are.same({ icon = "/i/fixed.svg" }, BookSources.badge("/books/a.epub"))
        assert.are.equal(2, calls)
    end)

    it("is asked again after a failing source is registered again", function()
        local source = {
            books = function() return {} end,
            badge = function() error("badge failed") end,
        }
        BookSources.register("cloud", source)
        assert.is_nil(BookSources.badge("/books/a.epub"))
        source.badge = function() return { icon = "/i/cloud.svg" } end
        assert.is_nil(BookSources.badge("/books/a.epub"))
        BookSources.register("cloud", source)
        assert.are.same({ icon = "/i/cloud.svg" }, BookSources.badge("/books/a.epub"))
    end)

    it("fits covers big enough for it at full size", function()
        -- Full size: max(20, 14% of the width) x 1.1 (the default badge
        -- size) = 22; room: 45% of the shorter side.
        assert.is_true(SourceBadge.fits(200, 300, {}))
        assert.is_true(SourceBadge.fits(49, 70, {}))
        assert.is_false(SourceBadge.fits(48, 70, {}))
        assert.is_false(SourceBadge.fits(0, 70, {}))
        assert.is_false(SourceBadge.fits(nil, 70, {}))
        -- Larger badges need larger covers.
        local large = { browser_cover_badges = { badge_size = "large" } }
        assert.is_false(SourceBadge.fits(49, 70, large))
    end)

            it("logs once and names no badge when the source id can't be an icon name", function()
        for _i, id in ipairs({ "My Library", "_calibre", string.rep("a", 120) }) do
            BookSources.register(id, {
                books = function() return {} end,
                badge = function() return { icon = "/i/cloud.svg", name = "cloud" } end,
            })
            assert.are.same({ icon = "/i/cloud.svg" }, BookSources.badge("/books/a.epub"))
            assert.are.same({ icon = "/i/cloud.svg" }, BookSources.badge("/books/a.epub"))
            BookSources.unregister(id)
        end
        assert.are.equal(3, #warnings)
    end)

    it("gives no badge without sources that have one", function()
        BookSources.register("plain", { books = function() return {} end })
        assert.is_nil(BookSources.badge("/books/a.epub"))
        assert.is_nil(SourceBadge.get("/books/a.epub"))
    end)

    it("paints the icon in the badge's foreground colour, in the bottom-right corner", function()
        local bb = Blitbuffer.new(200, 300, Blitbuffer.TYPE_BB8)
        bb:fill(Blitbuffer.COLOR_WHITE)
        SourceBadge.paint(bb, { icon = icon_path }, 0, 0, 200, 300, {})

        local r = SourceBadge.radius(200, 300, {})
        local inset = math.floor(r * 0.40)
        local cx, cy = 200 - r - inset, 300 - r - inset
        -- Default colours: a black circle with the icon in white.
        assert.are.equal(0xFF, bb:getPixel(cx, cy):getColor8().a)
        assert.are.equal(0x00, bb:getPixel(cx, cy - r + 2):getColor8().a)
        -- Nothing outside the corner.
        assert.are.equal(0xFF, bb:getPixel(20, 20):getColor8().a)
        assert.are.equal(0xFF, bb:getPixel(cx - 2 * r - 4, cy):getColor8().a)
        bb:free()
    end)

    it("draws an icon again after an icon pack scan replaced packs", function()
        local listener
        ZenSpec.replace("common/icon_packs", {
            onPacksActivated = function(key, fn)
                if key == "source_badge" then listener = fn end
            end,
        })
        ZenSpec.unload("common/source_badge")
        SourceBadge = require("common/source_badge")
        assert.is_function(listener)

        local r = SourceBadge.radius(200, 300, {})
        local inset = math.floor(r * 0.40)
        local cx, cy = 200 - r - inset, 300 - r - inset
        local function centre()
            local bb = Blitbuffer.new(200, 300, Blitbuffer.TYPE_BB8)
            bb:fill(Blitbuffer.COLOR_WHITE)
            SourceBadge.paint(bb, { icon = icon_path }, 0, 0, 200, 300, {})
            local value = bb:getPixel(cx, cy):getColor8().a
            bb:free()
            return value
        end
        assert.are.equal(0xFF, centre()) -- the square, in white
        -- A pack installed over another: a blank icon at the same path.
        local f = assert(io.open(icon_path, "w"))
        f:write([[<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24"/>]])
        f:close()
        assert.are.equal(0xFF, centre()) -- still the old icon, drawn before
        listener({ { id = "pack" } })
        assert.are.equal(0x00, centre()) -- the circle alone
    end)

    it("paints a PNG icon at its own proportions", function()
        -- A black bar 6 wide and 24 high on a transparent background.
        local png_base = os.tmpname()
        local png_path = png_base .. ".png"
        local f = assert(io.open(png_path, "wb"))
        f:write("\137\80\78\71\13\10\26\10\0\0\0\13\73\72\68\82\0\0\0\6\0\0\0\24\8\6\0\0\0\217\16\140\163\0\0\0\21\73\68\65\84\120\218\99\96\96\96\248\143\3\143\74\140\74\144\43\1\0\76\57\143\113\130\0\155\185\0\0\0\0\73\69\78\68\174\66\96\130")
        f:close()
        local bb = Blitbuffer.new(200, 300, Blitbuffer.TYPE_BB8)
        bb:fill(Blitbuffer.COLOR_WHITE)
        SourceBadge.paint(bb, { icon = png_path }, 0, 0, 200, 300, {})
        os.remove(png_path)
        os.remove(png_base)

        local r = SourceBadge.radius(200, 300, {})
        local inset = math.floor(r * 0.40)
        local cx, cy = 200 - r - inset, 300 - r - inset
        local half = math.floor(math.floor(r * 1.45) / 2)
        -- The bar in white, up the middle of the black circle ...
        assert.are.equal(0xFF, bb:getPixel(cx, cy - half + 2):getColor8().a)
        assert.are.equal(0xFF, bb:getPixel(cx, cy):getColor8().a)
        -- ... and not stretched to a square: black either side of it.
        assert.are.equal(0x00, bb:getPixel(cx - half + 1, cy):getColor8().a)
        assert.are.equal(0x00, bb:getPixel(cx + half - 1, cy):getColor8().a)
        bb:free()
    end)

    it("paints the circle without the icon when it can't be drawn", function()
        local bb = Blitbuffer.new(200, 300, Blitbuffer.TYPE_BB8)
        bb:fill(Blitbuffer.COLOR_WHITE)
        SourceBadge.paint(bb, { icon = "/nonexistent/icon.svg" }, 0, 0, 200, 300, {})
        local r = SourceBadge.radius(200, 300, {})
        local inset = math.floor(r * 0.40)
        assert.are.equal(0x00, bb:getPixel(200 - r - inset, 300 - r - inset):getColor8().a)
        bb:free()
    end)

    it("keeps the badge within small covers and moves it clear of the series badge", function()
        assert.is_true(SourceBadge.radius(40, 60, {}) * 2 <= math.floor(40 * 0.45))
        local r = SourceBadge.radius(200, 300, {})
        local series_r = 15
        local shift = SourceBadge.shift(200, 300, {}, series_r)
        -- Moved left past the series badge, which stays in the corner: their
        -- outlined circles don't touch.
        local series_cx = 200 - series_r - math.floor(series_r * 0.4)
        local cx = 200 - r - math.floor(r * 0.4) - shift
        assert.is_true(series_cx - cx >= r + series_r + 4)
        assert.is_true(cx - r - 2 >= 0)
        -- On a small cover too (small badges, the smallest gap), their
        -- outlines stay apart.
        local small_r = SourceBadge.radius(100, 40, {})
        local small_shift = SourceBadge.shift(100, 40, {}, 9)
        assert.is_number(small_shift)
        local small_series_cx = 100 - 9 - math.floor(9 * 0.4)
        local small_cx = 100 - small_r - math.floor(small_r * 0.4) - small_shift
        assert.is_true(small_series_cx - small_cx >= (small_r + 2) + (9 + 2) + 2)
        -- nil: no room for both (the source badge is left out).
        assert.is_nil(SourceBadge.shift(40, 60, {}, 11))
    end)

    it("stays clear of the page count on the left, or is left out", function()
        local r = SourceBadge.radius(200, 300, {})
        local inset = math.floor(r * 0.4)
        local gap = math.max(2, math.floor(r * 0.4))
        -- In the corner, with nothing else there.
        assert.are.equal(0, SourceBadge.shift(200, 300, {}))
        local left = 200 - r - inset - (r + 2) -- its outlined left edge, in the corner
        assert.are.equal(0, SourceBadge.shift(200, 300, {}, nil, left - gap))
        assert.is_nil(SourceBadge.shift(200, 300, {}, nil, left - gap + 1))
        -- Beside the series number, the page count must still be clear of it.
        local shift = SourceBadge.shift(200, 300, {}, 15)
        assert.are.equal(shift, SourceBadge.shift(200, 300, {}, 15, left - shift - gap))
        assert.is_nil(SourceBadge.shift(200, 300, {}, 15, left - shift - gap + 1))
    end)

    it("paints the badge moved left by shift", function()
        local bb = Blitbuffer.new(200, 300, Blitbuffer.TYPE_BB8)
        bb:fill(Blitbuffer.COLOR_WHITE)
        local shift = SourceBadge.shift(200, 300, {}, 15)
        SourceBadge.paint(bb, { icon = "/nonexistent/icon.svg" }, 0, 0, 200, 300, {}, shift)
        local r = SourceBadge.radius(200, 300, {})
        local inset = math.floor(r * 0.40)
        assert.are.equal(0x00, bb:getPixel(200 - r - inset - shift, 300 - r - inset):getColor8().a)
        -- The corner is left for the series badge.
        assert.are.equal(0xFF, bb:getPixel(200 - 15 - math.floor(15 * 0.4), 300 - r - inset):getColor8().a)
        bb:free()
    end)

    it("decorates a cover frame with the badge its source gives now", function()
        local badge = { icon = icon_path }
        BookSources.register("cloud", {
            books = function() return {} end,
            badge = function() return badge end,
        })
        local painted = 0
        local frame = {
            dimen = { w = 200, h = 300 },
            paintTo = function() painted = painted + 1 end,
        }
        SourceBadge.decorate(frame, "/books/a.epub")
        local bb = Blitbuffer.new(200, 300, Blitbuffer.TYPE_BB8)
        bb:fill(Blitbuffer.COLOR_WHITE)
        frame:paintTo(bb, 0, 0)
        assert.are.equal(1, painted)
        local r = SourceBadge.radius(200, 300, {})
        local inset = math.floor(r * 0.40)
        assert.are.equal(0x00, bb:getPixel(200 - r - inset, 300 - 2 * r - inset + 2):getColor8().a)

        badge = nil
        bb:fill(Blitbuffer.COLOR_WHITE)
        frame:paintTo(bb, 0, 0)
        assert.are.equal(2, painted)
        assert.are.equal(0xFF, bb:getPixel(200 - r - inset, 300 - 2 * r - inset + 2):getColor8().a)
        bb:free()
    end)
end)
