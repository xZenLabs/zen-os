describe("home currently reading banner", function()
    local Banner, created, bars, touched, book, paths, cover_calls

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

    local function build(width, height, mcfg)
        created, bars = {}, {}
        return Banner.build({
            width = width, height = height, module_cfg = mcfg,
            data = {
                getContinuePaths = function() return paths end,
                getCurrentBook = function() return book end,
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
        ZenSpec.unload("modules/library/home/widgets/current_book")
        Banner = require("modules/library/home/widgets/current_book")
    end)

    it("is one unit high from half width up, keeps its height, and is its own box while dark", function()
        assert.same({ units = 1 }, Banner.size)
        assert.equals(1, Banner.min_units)
        assert.same({ 3, 4, 6 }, Banner.widths)
        assert.is_false(Banner.growth)
        assert.is_true(Banner.book_dependent)
        assert.is_true(Banner.no_box(nil))
        assert.is_true(Banner.no_box({}))
        assert.is_false(Banner.no_box({ dark = false }))
    end)

    it("shows cover, label with the count, title, progress with time left and a play button, white on black", function()
        local frame = build(600, 70)
        assert.equals("black", frame.background)
        assert.equals(10, frame.radius)
        assert.equals(1, #cover_calls)
        assert.equals("white", shown("Currently reading \194\183 1 of 3").fgcolor)
        assert.equals("Le lupe di Pompei", by_id("current_book_title").text)
        assert.equals("white", by_id("current_book_title").fgcolor)
        assert.truthy(shown("2% \194\183 808 min left"))
        assert.is_nil(shown("Elodie Harper"))
        assert.same({ 0.02, "white", "gray5" }, { bars[1].ratio, bars[1].fill, bars[1].track })
        local play = by_id("current_book_play")
        assert.same({ 40, "white", 0 }, { play.width, play.background, play.bordersize })
        assert.is_true(play._zen_keep_background)
        assert.equals("settings_play.svg", play[1][1].file)
        assert.same({ frame, "/a.epub", "currently_reading" }, { touched.frame, touched.spots[1].path, touched.source })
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
        assert.truthy(by_id("current_book_title"))
        assert.truthy(shown("2% \194\183 808 min left"))
    end)

    it("wraps a long title over the lines the height leaves", function()
        book.title = string.rep("A long title ", 8)
        build(600, 70)
        assert.equals("text", by_id("current_book_title").kind) -- one line of room: truncated
        build(600, 150)
        local title = by_id("current_book_title")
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
        assert.truthy(by_id("current_book_title"))
        assert.truthy(by_id("current_book_play"))
    end)

    it("leaves the count out with one book in progress and the time left when unknown", function()
        paths, book.time_left_secs = { "/a.epub" }, nil
        build(600, 70)
        assert.truthy(shown("Currently reading"))
        assert.truthy(shown("2%"))
    end)

    it("draws black on the tile background with an outlined button when dark is off", function()
        local frame = build(600, 70, { dark = false })
        assert.equals("tile", frame.background)
        assert.is_nil(frame.radius)
        assert.equals("black", by_id("current_book_title").fgcolor)
        assert.same({ "accent", nil }, { bars[1].fill, bars[1].track })
        assert.equals(2, by_id("current_book_play").bordersize)
    end)

    it("says so without a book in progress", function()
        book, paths = nil, {}
        local frame = build(600, 70)
        assert.equals("No book in progress", frame[1][1].text)
        assert.is_nil(touched)
    end)

    it("has a dark background setting that saves", function()
        local cfg, saves = {}, 0
        local items = Banner.settings({ cfg = cfg, save = function() saves = saves + 1 end })
        assert.is_true(items[1].checked_func())
        items[1].callback()
        assert.is_false(cfg.dark)
        assert.equals(1, saves)
    end)
end)
