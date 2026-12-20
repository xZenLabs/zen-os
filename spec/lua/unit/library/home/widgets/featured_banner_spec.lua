-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

describe("home featured book banner", function()
    local Banner, created, bars, touched, book, paths, cover_calls, asked

    -- Text is 6 px a character and twice its font size tall; groups add their children up.
    local function class(kind)
        return { new = function(_self, o)
            o = o or {}
            o.kind = kind
            local w, h = o.width or 0, o.height or 0
            if kind == "text" then
                w, h = math.min(o.max_width or math.huge, #o.text * 6), o.face.size * 2
            elseif kind == "textbox" then
                h = o.height or o.face.size * 2
            elseif kind == "hspan" then
                h = 0
            elseif kind == "vspan" then
                w, h = 0, o.width
            elseif kind == "hgroup" or kind == "vgroup" then
                w, h = 0, 0
                for _i, child in ipairs(o) do
                    local size = child:getSize()
                    if kind == "hgroup" then w, h = w + size.w, math.max(h, size.h)
                    else w, h = math.max(w, size.w), h + size.h end
                end
            elseif kind == "center" then
                w, h = o.dimen.w, o.dimen.h
            elseif kind == "frame" and not o.height then
                h = o[1]:getSize().h
            end
            o.dimen = { w = w, h = h }
            o.getSize = function(self) return self.dimen end
            o.free = function(self) self.freed = true end
            created[#created + 1] = o
            return o
        end }
    end

    local function by_id(id)
        for _i, widget in ipairs(created) do
            if widget.zen_id == id and not widget.freed then return widget end
        end
    end

    local function shown(text)
        for _i, widget in ipairs(created) do
            if widget.text == text and not widget.freed then return widget end
        end
    end

    -- Dark unless a test says otherwise.
    local function build(width, height, mcfg)
        created, bars = {}, {}
        mcfg = mcfg or {}
        if mcfg.banner_dark == nil then mcfg.banner_dark = true end
        return Banner.build({
            width = width, height = height, module_cfg = mcfg,
            data = {
                getContinuePaths = function() return paths end,
                getFeaturedBook = function(_self, source, order, metadata_only)
                    asked = { source, order, metadata_only }
                    return book
                end,
            },
        })
    end

    before_each(function()
        created, bars, touched, cover_calls = {}, {}, nil, {}
        paths = { "/a.epub", "/b.epub", "/c.epub" }
        book = { path = "/a.epub", title = "Le lupe di Pompei", authors = "Elodie Harper", percent = 0.02,
            time_left_secs = 48480 }
        ZenSpec.replace("common/ui/background", { tile_bg = function() return "tile" end })
        ZenSpec.replace("ffi/blitbuffer", { COLOR_BLACK = "black", COLOR_WHITE = "white", COLOR_GRAY_5 = "gray5",
            COLOR_LIGHT_GRAY = "lightgray" })
        ZenSpec.replace("ui/geometry", { new = function(_self, o) return o end })
        for name, kind in pairs({
            ["ui/widget/textwidget"] = "text", ["ui/widget/textboxwidget"] = "textbox",
            ["ui/widget/horizontalgroup"] = "hgroup", ["ui/widget/horizontalspan"] = "hspan",
            ["ui/widget/verticalgroup"] = "vgroup", ["ui/widget/verticalspan"] = "vspan",
            ["ui/widget/container/centercontainer"] = "center", ["ui/widget/container/framecontainer"] = "frame",
            ["ui/widget/iconwidget"] = "icon", ["common/ui/zen_solid_circle"] = "circle",
        }) do
            ZenSpec.replace(name, class(kind))
        end
        ZenSpec.fake("device")
        ZenSpec.replace("ui/font", { getFace = function(_self, _name, size) return { size = size } end })
        ZenSpec.replace("ui/size", { border = { thick = 2 } })
        ZenSpec.replace("common/ui/scale", { font = function(n) return n end })
        ZenSpec.replace("common/ui/zen_card", { RADIUS = 10 })
        ZenSpec.replace("common/ui/chart_ink", { tint = function() return "accent" end })
        ZenSpec.replace("common/ui/widget_resources", { free = function(widget) if widget then widget:free() end end })
        ZenSpec.replace("common/core/date_format", { duration = function(secs) return (secs / 60) .. " min" end })
        ZenSpec.replace("common/ui/icons/icon_utils", {
            pluginDir = function() return "icons" end,
            resolveIcon = function(_dir, name) return name .. ".svg" end,
        })
        ZenSpec.replace("common/ui/book_progress", { bar = function(ratio, width, height, fill, track)
            local bar = class("bar"):new{ width = width, height = height, ratio = ratio, fill = fill, track = track }
            bars[#bars + 1] = bar
            return bar
        end })
        ZenSpec.replace("modules/library/cover_art/cover_common", {
            BORDER_SIZE = 2,
            target_dims = function(_book, w, h) return math.min(w, math.floor(h * 2 / 3)), h end,
            make_cover_widget = function(_book, w, h)
                local cover = class("cover"):new{ width = math.min(w, math.floor(h * 2 / 3)), height = h }
                cover_calls[#cover_calls + 1] = cover
                return cover, cover.width, h
            end,
        })
        ZenSpec.replace("modules/library/home/widgets/book_list_view", { touchable = function(_ctx, frame, spots, source)
            touched = { frame = frame, spots = spots, source = source }
            return frame
        end })
        ZenSpec.replace("modules/library/home/presets", { featuredSourceKey = function(source)
            return source and source.kind == "to_be_read" and "to_be_read" or "recently_read"
        end })
        ZenSpec.replace("modules/library/home/widgets/featured_common", {
            SIZE = { units = 3.5 }, HEADERS = { recently_read = "Currently reading", to_be_read = "To be read" },
            build = function() return "standard" end,
        })
        ZenSpec.unload("modules/library/home/widgets/featured_banner")
        ZenSpec.unload("modules/library/home/widgets/featured")
        Banner = require("modules/library/home/widgets/featured_banner")
    end)

    it("is what Featured book draws when set one or two steps high, in its own box when dark", function()
        local Featured = require("modules/library/home/widgets/featured")
        assert.equals(1, Featured.min_height)
        for _i, mcfg in ipairs({ {}, { height = 3 }, { height = "tall" } }) do
            assert.is_false(Banner.is_banner(mcfg))
            assert.is_false(Featured.no_box(mcfg))
            assert.equals("standard", Featured.build({ module_cfg = mcfg }))
        end
        assert.is_false(Banner.is_banner(nil))
        for height = 1, 2 do
            assert.is_true(Banner.is_banner({ height = height }))
            assert.is_false(Featured.no_box({ height = height }))
            assert.is_true(Featured.no_box({ height = height, banner_dark = true }))
        end
        created, bars = {}, {}
        local frame = Featured.build({ width = 600, height = 70, module_cfg = { height = 1 }, data = {
            getContinuePaths = function() return paths end,
            getFeaturedBook = function() return book end,
        } })
        assert.equals("featured_banner", frame.zen_id)
        assert.equals("tile", frame.background) -- black on the page's own background by default
    end)

    it("shows cover, label with the count, title, progress with time left and a play button, white on black", function()
        local frame = build(600, 70)
        assert.equals("black", frame.background)
        assert.equals(10, frame.radius)
        assert.equals(1, #cover_calls)
        assert.equals("white", shown("Currently reading \194\183 1 of 3").fgcolor)
        assert.equals("Le lupe di Pompei", by_id("featured_banner_title").text)
        assert.equals("white", by_id("featured_banner_title").fgcolor)
        assert.truthy(shown("2% \194\183 808 min left"))
        assert.is_nil(shown("Elodie Harper"))
        assert.same({ 0.02, "white", "gray5" }, { bars[1].ratio, bars[1].fill, bars[1].track })
        local play = by_id("featured_banner_play")
        assert.same({ 40, "white", 0 }, { play.width, play.background, play.bordersize })
        assert.is_true(play._zen_keep_background)
        assert.equals("settings_play.svg", play[1][1].file)
        assert.same({ frame, "/a.epub", "recently_read" }, { touched.frame, touched.spots[1].path, touched.source })
        assert.same({ "recently_read", "default" }, asked)
    end)

    it("shows the book of Featured's content under its title, without a count", function()
        build(600, 70, { default_source = { kind = "to_be_read" } })
        assert.equals("to_be_read", asked[1])
        assert.truthy(shown("To be read"))
        assert.equals("to_be_read", touched.source)
        -- Recently read counts only while its book is the latest in progress.
        paths = { "/b.epub", "/a.epub" }
        build(600, 70)
        assert.truthy(shown("Currently reading"))
        assert.is_nil(shown("Currently reading \194\183 1 of 2"))
    end)

    it("follows Featured's title, progress and interactive settings", function()
        build(600, 70, { show_title = false, show_progress = false, interactive = false })
        assert.is_nil(shown("Currently reading \194\183 1 of 3"))
        assert.is_nil(shown("Currently reading"))
        assert.equals(0, #bars)
        assert.is_nil(shown("2% \194\183 808 min left"))
        assert.truthy(by_id("featured_banner_title"))
        assert.truthy(by_id("featured_banner_play"))
        assert.is_nil(touched)
    end)

    it("adds the author and gives the bar its own line from two units", function()
        build(600, 150)
        assert.truthy(shown("Elodie Harper"))
        -- inner 580, cover 86 (2:3 of 130), button 48, two gaps of 12
        assert.equals(580 - 86 - 48 - 24, bars[1].width)
    end)

    it("gives a short tile's room to the title and progress before the label", function()
        build(600, 50)
        assert.is_nil(shown("Currently reading \194\183 1 of 3"))
        assert.truthy(by_id("featured_banner_title"))
        assert.truthy(shown("2% \194\183 808 min left"))
    end)

    it("wraps a long title over the lines the height leaves", function()
        book.title = string.rep("A long title ", 8)
        build(600, 70)
        assert.equals("text", by_id("featured_banner_title").kind) -- one line of room: truncated
        build(600, 150)
        local title = by_id("featured_banner_title")
        assert.equals("textbox", title.kind)
        assert.same({ "white", "black" }, { title.fgcolor, title.bgcolor })
    end)

    it("drops the count, then the time left, then the cover as it narrows", function()
        build(240, 70)
        assert.is_nil(shown("Currently reading \194\183 1 of 3"))
        assert.truthy(shown("Currently reading"))
        assert.truthy(shown("2%"))
        assert.is_nil(shown("2% \194\183 808 min left"))
        assert.is_false(cover_calls[#cover_calls].freed == true)
        build(140, 70)
        assert.is_true(cover_calls[#cover_calls].freed)
        assert.truthy(by_id("featured_banner_title"))
        assert.truthy(by_id("featured_banner_play"))
    end)

    it("leaves the count out with one book in progress and the time left when unknown", function()
        paths, book.time_left_secs = { "/a.epub" }, nil
        build(600, 70)
        assert.truthy(shown("Currently reading"))
        assert.truthy(shown("2%"))
    end)

    it("draws black on the tile background with an outlined button unless dark", function()
        local frame = build(600, 70, { banner_dark = false })
        assert.equals("tile", frame.background)
        assert.is_nil(frame.radius)
        assert.equals("black", by_id("featured_banner_title").fgcolor)
        assert.same({ "accent", nil }, { bars[1].fill, bars[1].track })
        assert.equals(2, by_id("featured_banner_play").bordersize)
    end)

    it("says so without a book", function()
        book, paths = nil, {}
        local frame = build(600, 70)
        assert.equals("No book in progress", frame[1][1].text)
        assert.is_nil(touched)
        assert.equals("No books to be read", build(600, 70, { default_source = { kind = "to_be_read" } })[1][1].text)
    end)
end)
