local State = require("common/core/state")
describe("Wrapped screen", function()
    local WrappedScreen
    local saved_modules
    local closed, freed, text_widgets, box_widgets, backdrops, cards, frames, refreshes, corner_buffers
    local icons, reader, zone_views, original_settings, flashes, scheduled, input_drops, slow

    local module_names = {
        "gettext", "ffi/blitbuffer", "device", "device/input", "ui/font", "ui/geometry", "ui/uimanager",
        "ui/widget/container/inputcontainer", "ui/widget/imagewidget", "ui/widget/iconwidget",
        "ui/widget/scrolltextwidget", "ui/widget/textboxwidget", "ui/widget/textwidget",
        "common/core/plugin_root", "common/ui/zen_button", "common/ui/zen_title_style", "common/ui/button_feedback",
        "common/ui/zen_screen", "common/ui/wrapped_backdrops", "common/ui/wrapped_screen", "common/core/zen_logger",
        "common/ui/refresh", "common/books/cover_utils", "apps/reader/readerui", "apps/reader/modules/readerview",
    }

    local InputContainer = {}
    function InputContainer:extend(definition)
        definition = definition or {}
        setmetatable(definition, { __index = self })
        definition.__index = definition
        return definition
    end
    function InputContainer:new(values)
        values = values or {}
        setmetatable(values, { __index = self })
        values:init()
        return values
    end
    function InputContainer:registerTouchZones() end

    local function widget(values, w, h)
        values = values or {}
        values.getSize = function() return { w = w or 100, h = h or 24 } end
        values.paintTo = function(_self, _bb, x, y) values.painted = { x = x, y = y } end
        values.free = function() end
        return values
    end

    local bb = {
        paintRect = function() end, invertRect = function() end, blitFrom = function() end,
        lightenRect = function() end, getType = function() return "bb8" end,
        -- Text cards have the widest radius; anything else is a cover's border.
        paintBorder = function(_self, x, y, w, h, border, _color, r)
            local list = r == 14 and cards or frames
            list[#list + 1] = { x = x, y = y, w = w, h = h, border = border, r = r }
        end,
    }

    before_each(function()
        saved_modules = {}
        for _i, name in ipairs(module_names) do saved_modules[name] = package.loaded[name] or false end
        closed, freed, text_widgets, box_widgets, backdrops, cards, frames, refreshes, corner_buffers = 0, 0, {}, {}, {}, {}, {}, {}, 0
        icons, reader, zone_views, scheduled, input_drops, slow = {}, { instance = nil }, {}, {}, 0, {}
        original_settings = rawget(_G, "G_reader_settings")
        _G.G_reader_settings = { isTrue = function(_self, key) return key == "inverse_reading_order" end }
        -- Page-turn zones as the reader hands them over: back on the left quarter, none along the top.
        ZenSpec.replace("apps/reader/readerui", reader)
        ZenSpec.replace("apps/reader/modules/readerview", { getTapZones = function(view)
            zone_views[#zone_views + 1] = view
            return { ratio_x = 0.25, ratio_y = 0.125, ratio_w = 0.75, ratio_h = 0.875 },
                { ratio_x = 0, ratio_y = 0.125, ratio_w = 0.25, ratio_h = 0.875 }
        end })
        ZenSpec.replace("gettext", function(text) return text end)
        ZenSpec.replace("ffi/blitbuffer", {
            COLOR_WHITE = "white", COLOR_BLACK = "black", COLOR_LIGHT_GRAY = "light_gray", COLOR_DARK_GRAY = "dark_gray",
            new = function()
                corner_buffers = corner_buffers + 1
                return { blitFrom = function() end, free = function() end }
            end,
        })
        ZenSpec.replace("device", {
            screen = {
                getWidth = function() return 600 end,
                getHeight = function() return 800 end,
                scaleBySize = function(_self, size) return size end,
                night_mode = false,
            },
            hasKeys = function() return true end,
            hasDPad = function() return true end,
            isTouchDevice = function() return true end,
            hasColorScreen = function() return false end,
            input = { inhibitInputUntil = function(_self, value)
                assert.is_true(value)
                input_drops = input_drops + 1
            end },
        })
        ZenSpec.replace("device/input", { group = { PgFwd = "PgFwd", PgBack = "PgBack", Back = "Back" } })
        ZenSpec.replace("ui/font", { getFace = function(_self, name, size) return { name = name, size = size } end })
        ZenSpec.replace("ui/geometry", { new = function(_self, values) return values end })
        ZenSpec.replace("ui/uimanager", {
            close = function() closed = closed + 1 end,
            -- The close screen's own timers aside, keeps what is pending and after how long.
            scheduleIn = function(_self, delay, action) scheduled[action] = delay end,
            unschedule = function(_self, action) scheduled[action] = nil end,
            setDirty = function(_self, _widget, refresh)
                if type(refresh) == "function" then refreshes[#refreshes + 1] = (refresh()) end
            end,
        })
        ZenSpec.replace("common/ui/refresh", function() return "full" end)
        ZenSpec.replace("common/books/cover_utils", { BORDER_SIZE = 2 })
        ZenSpec.replace("ui/widget/container/inputcontainer", InputContainer)
        ZenSpec.replace("ui/widget/imagewidget", { new = function(_self, values) return widget(values, 200, 300) end })
        ZenSpec.replace("ui/widget/iconwidget", { new = function(_self, values)
            icons[#icons + 1] = values.icon
            return widget(values, values.width, values.height)
        end })
        ZenSpec.replace("ui/widget/scrolltextwidget", { new = function(_self, values) return widget(values) end })
        ZenSpec.replace("ui/widget/textboxwidget", { new = function(_self, values)
            box_widgets[#box_widgets + 1] = values
            return widget(values, values.width, 40)
        end })
        ZenSpec.replace("ui/widget/textwidget", { new = function(_self, values)
            text_widgets[#text_widgets + 1] = values
            -- Width grows with the font size so the stat fitter has something to shrink.
            local size = values.face and values.face.size or 20
            return widget(values, math.floor(#(values.text or "") * size * 0.6), size)
        end })
        ZenSpec.replace("common/core/plugin_root", "/plugin")
        ZenSpec.replace("common/ui/zen_button", {
            paintFilled = function(_bb, x, y, w, h) return { x = x, y = y, w = w, h = h } end,
            paintOutlined = function(_bb, x, y, w, h) return { x = x, y = y, w = w, h = h } end,
        })
        ZenSpec.replace("common/ui/zen_title_style", {
            ICON_SIZE = 28, TITLE_LEADING_PADDING = 6, VERTICAL_PADDING = 6, ROW_HEIGHT = 44,
            DIVIDER_HEIGHT = 2, DIVIDER_COLOR = "light_gray", HEADER_CONTENT_HEIGHT = 56, HEADER_HEIGHT = 58,
            getTitleFace = function() return { name = "settings_title" } end,
        })
        flashes = {}
        ZenSpec.replace("common/ui/button_feedback", {
            flashButton = function() end,
            flash = function(region) flashes[#flashes + 1] = region end,
            paddedRegion = function(region) return region end,
        })
        ZenSpec.replace("common/core/zen_logger", {
            new = function()
                return { info = function() end, warn = function() end,
                    perf = function(message, _ms, ...) slow[#slow + 1] = { message, ... } end }
            end,
            now = os.clock,
        })
        ZenSpec.replace("common/ui/wrapped_backdrops", { paint = function(_bb, index, count, x, y, w, h, clear)
            backdrops[#backdrops + 1] = { index = index, count = count, x = x, y = y, w = w, h = h, clear = clear }
        end })
        ZenSpec.unload("common/ui/zen_screen")
        ZenSpec.unload("common/ui/wrapped_screen")
        WrappedScreen = require("common/ui/wrapped_screen")
    end)

    after_each(function()
        _G.G_reader_settings = original_settings
        State.quickstart_just_closed = nil
        ZenSpec.unload("common/ui/wrapped_screen")
        ZenSpec.unload("common/ui/zen_screen")
        for _i, name in ipairs(module_names) do package.loaded[name] = saved_modules[name] or nil end
    end)

    local function screen(pages, extra)
        local spec = { pages = pages or {
            { title = "Reading Wrapped", icon = "/icons/zen_ui.svg", stat = "2026", stat_label = "Your year in books", description = "Swipe" },
            { title = "Time spent reading", icon = "/icons/timer.svg", stat = "12h 30m", description = "Quip" },
            { icon = "/icons/zen_ui.svg", stat = "That's a wrap", stat_label = "2026", description = "Bye" },
        } }
        for key, value in pairs(extra or {}) do spec[key] = value end
        return WrappedScreen:new(spec)
    end

    local function heading()
        for _i, w in ipairs(text_widgets) do
            if w.bold and w.face.size == 28 then return w.text end
        end
    end

    -- The widget that was actually painted for a text (fitting creates and drops others).
    local function painted(text)
        for _i, list in ipairs({ text_widgets, box_widgets }) do
            for _j, w in ipairs(list) do
                if w.text == text and w.painted then return w end
            end
        end
    end

    it("shows one Next button, Done on the last slide, and draws each heading in the content", function()
        local s = screen()
        assert.is_nil(s.title)
        assert.are.equal(0, s._L.title_h)
        s.pages[3].title = nil
        assert.are.equal("Next", s.button)
        s:paintTo(bb, 0, 0)
        assert.are.equal("Reading Wrapped", heading())
        s:setPage(2)
        text_widgets = {}
        s:paintTo(bb, 0, 0)
        assert.are.equal("Time spent reading", heading())
        assert.are.equal("Next", s.button)
        s:setPage(3)
        text_widgets = {}
        s:paintTo(bb, 0, 0)
        assert.is_nil(heading())
        assert.are.equal("Done", s.button)
        assert.is_nil(s.later_button)
        assert.is_nil(s._later_btn_rect)
    end)

    it("swipes between pages without ever closing", function()
        local s = screen()
        s:_onSwipe({ direction = "west" })
        s:_onSwipe({ direction = "west" })
        s:_onSwipe({ direction = "west" })
        assert.are.equal(3, s._page_idx)
        s:_onSwipe({ direction = "east" })
        assert.are.equal(2, s._page_idx)
        assert.are.equal(0, closed)
    end)

    it("navigates with the button, the chevrons beside the dots and the dots", function()
        local s = screen()
        s:paintTo(bb, 0, 0)
        -- No way back from the first slide, none forward from the last.
        assert.are.same({ "/icons/zen_ui.svg", "chevron.right" }, icons)
        assert.is_nil(s._prev_rect)
        local btn = s._btn_rect
        s:_onTap({ pos = { x = btn.x + 1, y = btn.y + 1 } })
        assert.are.equal(2, s._page_idx)
        icons = {}
        s:paintTo(bb, 0, 0)
        assert.are.same({ "/icons/timer.svg", "chevron.left", "chevron.right" }, icons)
        local dots, prev, next_ = s._dot_rect, s._prev_rect, s._next_rect
        assert.is_true(prev.x + prev.w <= dots.x and next_.x >= dots.x + dots.w)
        s:_onTap({ pos = { x = next_.x + 1, y = next_.y + 1 } })
        assert.are.equal(3, s._page_idx)
        assert.are.equal(next_.icon, flashes[1])
        icons = {}
        s:paintTo(bb, 0, 0)
        assert.are.same({ "/icons/zen_ui.svg", "chevron.left" }, icons)
        assert.is_nil(s._next_rect)
        prev = s._prev_rect
        s:_onTap({ pos = { x = prev.x + 1, y = prev.y + 1 } })
        assert.are.equal(2, s._page_idx)
        -- The wide tap rect flashes only the chevron itself.
        assert.are.same({ x = prev.x + prev.h, y = prev.y, w = prev.h, h = prev.h }, flashes[2])
        s:paintTo(bb, 0, 0)
        s:_onTap({ pos = { x = dots.x + 1, y = dots.y + 1 } })
        assert.are.equal(1, s._page_idx)
        s:_onTap({ pos = { x = dots.x + dots.w - 1, y = dots.y + 1 } })
        assert.are.equal(3, s._page_idx)
        s:paintTo(bb, 0, 0)
        assert.are.equal(0, closed)
        s:_onTap({ pos = { x = s._btn_rect.x + 1, y = s._btn_rect.y + 1 } })
        assert.are.equal(1, closed)
    end)

    it("turns slides on a tap in the reader's page-turn zones and never closes", function()
        local s = screen()
        s:paintTo(bb, 0, 0)
        s:_onTap({ pos = { x = 300, y = 50 } })
        assert.are.equal(1, s._page_idx)
        s:_onTap({ pos = { x = 300, y = 400 } })
        assert.are.equal(2, s._page_idx)
        s:_onTap({ pos = { x = 590, y = 790 } })
        assert.are.equal(3, s._page_idx)
        s:_onTap({ pos = { x = 590, y = 790 } })
        assert.are.equal(3, s._page_idx)
        s:_onTap({ pos = { x = 100, y = 400 } })
        assert.are.equal(2, s._page_idx)
        assert.are.equal(0, closed)
        -- Asked once, with the reading order setting when no book is open.
        assert.are.same({ { inverse_reading_order = true } }, zone_views)
    end)

    it("takes the tap zones from the open book, and only buttons work without them", function()
        reader.instance = { view = { open_book = true } }
        local s = screen()
        s:_onTap({ pos = { x = 100, y = 400 } })
        s:_onTap({ pos = { x = 300, y = 400 } })
        assert.are.equal(2, s._page_idx)
        assert.are.same({ reader.instance.view }, zone_views)
        ZenSpec.replace("apps/reader/modules/readerview", {})
        s = screen()
        s:paintTo(bb, 0, 0)
        s:_onTap({ pos = { x = 300, y = 400 } })
        assert.are.equal(1, s._page_idx)
        s:_onTap({ pos = { x = s._next_rect.x + 1, y = s._next_rect.y + 1 } })
        assert.are.equal(2, s._page_idx)
    end)

    it("steps back on page-back and closes on Back or Home", function()
        local s = screen()
        s:setPage(2)
        assert.is_true(s:onZsDismiss())
        assert.are.equal(1, s._page_idx)
        assert.is_true(s:onZsDismiss())
        assert.are.equal(1, s._page_idx)
        assert.are.equal(0, closed)
        assert.is_true(s:onZsCancelOrClose())
        assert.are.equal(1, closed)
    end)

    it("paints single, grid and coverflow layouts and frees the shared covers on close", function()
        local images = {}
        ZenSpec.replace("ui/widget/imagewidget", { new = function(_self, values)
            images[#images + 1] = { w = values.width, h = values.height }
            return widget(values, values.width, values.height)
        end })
        ZenSpec.unload("common/ui/wrapped_screen")
        WrappedScreen = require("common/ui/wrapped_screen")
        local bb_a = { free = function() freed = freed + 1 end }
        local bb_b = { free = function() freed = freed + 1 end }
        local cover_a, cover_b = { bb = bb_a, w = 200, h = 300 }, { bb = bb_b, w = 200, h = 300 }
        local pages = {
            { covers = { cover_a }, layout = "grid", stat = "Dune", stat_label = "7h", description = "Quip" },
            { covers = { cover_a, cover_b, cover_a, cover_b }, layout = "grid", stat = "4", stat_label = "books" },
            { covers = { cover_a, cover_b, cover_a }, stat = "9h", stat_label = "time" },
            { covers = { cover_b }, stat = "9" },
            { covers = { cover_a, cover_b }, stat = "2" },
        }
        local s = screen(pages, { covers_owned = { bb_a, bb_b }, rounded_covers = true })
        s:paintTo(bb, 0, 0)
        assert.are.equal(1, #images)
        assert.is_true(images[1].h > images[1].w)
        s:setPage(2)
        images = {}
        s:paintTo(bb, 0, 0)
        assert.are.equal(4, #images)
        assert.is_true(images[1].w < 200)
        s:setPage(3)
        images = {}
        s:paintTo(bb, 0, 0)
        assert.are.equal(3, #images)
        assert.is_true(images[3].h > images[1].h)
        -- A slide with less text gives its cover the room.
        s:setPage(1)
        images = {}
        s:paintTo(bb, 0, 0)
        local single = images[1]
        s:setPage(4)
        images = {}
        s:paintTo(bb, 0, 0)
        assert.is_true(images[1].h > single.h)
        -- Two covers sit side by side at one size.
        s:setPage(5)
        images = {}
        s:paintTo(bb, 0, 0)
        assert.are.equal(2, #images)
        assert.are.same(images[1], images[2])
        s:onClose()
        assert.are.equal(2, freed)
        assert.is_nil(s.covers_owned)
        assert.is_nil(pages[1].covers)
        assert.are.equal(1, closed)
    end)

    it("rounds cover corners only when asked to", function()
        local cover = { bb = {}, w = 200, h = 300 }
        local function flow() return { { covers = { cover, cover, cover }, stat = "9h" } } end
        screen(flow()):paintTo(bb, 0, 0)
        assert.are.equal(0, corner_buffers)
        screen(flow(), { rounded_covers = true }):paintTo(bb, 0, 0)
        -- Three covers plus the outline around the centre one.
        assert.are.equal(4, corner_buffers)
    end)

    it("frames every cover with the library's cover border, along its corners", function()
        local cover = { bb = {}, w = 200, h = 300 }
        local function flow() return { { covers = { cover, cover, cover }, stat = "9h" } } end
        screen(flow()):paintTo(bb, 0, 0)
        assert.are.equal(3, #frames)
        for _i, frame in ipairs(frames) do assert.are.same({ 2, 0 }, { frame.border, frame.r }) end
        frames = {}
        screen(flow(), { rounded_covers = true }):paintTo(bb, 0, 0)
        assert.are.equal(3, #frames)
        for _i, frame in ipairs(frames) do assert.are.same({ 2, 8 }, { frame.border, frame.r }) end
        -- The centre cover is the largest and is framed last, on top of the side ones.
        assert.is_true(frames[3].h > frames[1].h)
    end)

    it("clears the screen with a full refresh when a slide with covers comes or goes", function()
        local s = screen({ { stat = "1" }, { stat = "2", covers = { { bb = {}, w = 200, h = 300 } } }, { stat = "3" }, { stat = "4" } })
        refreshes = {}
        s:setPage(2)
        s:setPage(3)
        s:setPage(4)
        assert.are.same({ "full", "full", "ui" }, refreshes)
    end)

    it("loads a slide once on its first visit, before deciding how to refresh", function()
        local loads = 0
        local pages = { { stat = "1" }, { stat = "2" }, { stat = "3" } }
        pages[1].load = function() loads = loads + 1 end
        pages[2].load = function()
            loads = loads + 1
            pages[2].covers = { { bb = {}, w = 200, h = 300 } }
        end
        pages[3].load = function() error("unreadable book") end
        local s = screen(pages)
        assert.are.equal(0, loads)
        s:paintTo(bb, 0, 0)
        s:paintTo(bb, 0, 0)
        assert.are.equal(1, loads)
        refreshes = {}
        s:setPage(2)
        s:setPage(1)
        s:setPage(2)
        s:setPage(3)
        assert.are.equal(2, loads)
        assert.are.same({ "full", "full", "full", "full" }, refreshes)
        s:paintTo(bb, 0, 0)
        assert.is_table(painted("3").painted)
    end)

    -- Runs the screen's pending prewarm, as the UI loop would once the slide is up.
    local function prewarm(s)
        local delay = scheduled[s._prewarm]
        scheduled[s._prewarm] = nil
        if delay then s._prewarm() end
        return delay
    end

    it("prepares the next slide while the current one is read, and stops on close", function()
        local loads = {}
        local pages = { { stat = "1" }, { stat = "2" }, { stat = "3" } }
        for index, page in ipairs(pages) do page.load = function() loads[#loads + 1] = index end end
        local s = screen(pages)
        assert.is_nil(scheduled[s._prewarm])
        s:onShow()
        -- Input from before the slide was up is dropped; a short delay lets it paint first.
        assert.are.equal(1, input_drops)
        assert.are.equal(0.3, prewarm(s))
        assert.are.same({ 2 }, loads)
        assert.is_nil(prewarm(s))
        s:setPage(2)
        assert.are.equal(0.3, prewarm(s))
        assert.are.same({ 2, 3 }, loads)
        s:setPage(3)
        prewarm(s)
        assert.are.same({ 2, 3 }, loads)
        assert.are.equal(1, input_drops)
        s:setPage(2)
        s:onClose()
        assert.is_nil(scheduled[s._prewarm])
    end)

    it("opens on one slide and swaps in the whole deck once it is up", function()
        local owned = { { free = function() freed = freed + 1 end } }
        local fills, loads = 0, 0
        local s = screen({ { title = "Reading Wrapped", stat = "2026" } }, { fill = function()
            fills = fills + 1
            return {
                { title = "Reading Wrapped", stat = "2026" },
                { stat = "9 books read", load = function() loads = loads + 1 end },
                { stat = "That's a wrap" },
            }, owned
        end })
        s:onShow()
        s:paintTo(bb, 0, 0)
        -- The pager and button lead on to the deck before it is read.
        assert.are.same({ 0, 1, "Next" }, { fills, input_drops, s.button })
        assert.is_table(s._btn_rect)
        assert.is_table(s._next_rect)
        assert.are.equal(10, s._dot_w)
        assert.is_table(painted("2026").painted)
        refreshes = {}
        prewarm(s)
        -- The year is read once; input made meanwhile is dropped, and the pager repaints.
        assert.are.same({ 1, 2, 3, 1 }, { fills, input_drops, #s.pages, loads })
        assert.are.same({ "ui" }, refreshes)
        assert.are.same({ "Deck filled", "pages=", 3 }, slow[1])
        s:paintTo(bb, 0, 0)
        assert.are.equal("Next", s.button)
        assert.is_table(s._btn_rect)
        assert.is_table(s._next_rect)
        assert.are.equal(3 * 10 + 2 * 14, s._dot_w)
        s:setPage(2)
        prewarm(s)
        assert.are.equal(1, fills)
        s:onClose()
        assert.are.equal(1, freed)
    end)

    it("fills the deck at once when input arrives first, and keeps the opening slide if that fails", function()
        local s = screen({ { stat = "2026" } }, { fill = function()
            return { { stat = "2026" }, { stat = "9 books read" } }
        end })
        s:onShow()
        s:_activateButton()
        assert.are.same({ 2, 2 }, { #s.pages, s._page_idx })
        assert.are.equal(0, closed)

        s = screen({ { stat = "2026" } }, { fill = function() error("locked") end })
        s:onShow()
        prewarm(s)
        s:paintTo(bb, 0, 0)
        assert.are.same({ 1, "Done" }, { #s.pages, s.button })
        s:_activateButton()
        assert.are.equal(1, closed)
    end)

    it("hugs the text with one gap between rows, above the dots, and clears the backdrop behind the icon", function()
        local cover = { bb = {}, w = 200, h = 300 }
        local s = screen({
            { title = "Reading Wrapped", icon = "/icons/zen_ui.svg", stat = "2026", stat_label = "Your year" },
            { title = "Top book", covers = { cover }, name = "Dune", byline = "Frank Herbert", stat_label = "7h",
                description = string.rep("quip ", 40) },
            { icon = "/icons/zen_ui.svg", stat = "4 books read" },
        })
        local function rows(texts)
            local out = {}
            for i, text in ipairs(texts) do
                local w = painted(text)
                out[i] = { w.painted.y, w.getSize().h }
            end
            return out
        end
        s:paintTo(bb, 0, 0)
        -- Backdrop spans everything above the dots and buttons.
        local drop = backdrops[1]
        assert.are.same({ 1, 3, 0, 0, 600 }, { drop.index, drop.count, drop.x, drop.y, drop.w })
        assert.are.equal(800 - 80 - 36, drop.h)
        assert.are.equal(drop.clear.w, drop.clear.h)
        assert.are.equal(300, drop.clear.x + drop.clear.w / 2)
        local card = cards[1]
        assert.are.equal(560, card.w)
        assert.are.equal(28 + 48 + 22 + 2 * 10 + 2 * 18, card.h)
        assert.is_true(card.y >= drop.clear.y + drop.clear.h)
        local bottom = card.y + card.h
        assert.are.equal(800 - 80 - 36 - 20, bottom)
        local first = rows({ "Reading Wrapped", "2026", "Your year" })
        assert.are.equal(card.y + 18, first[1][1])
        for i = 2, #first do assert.are.equal(first[i - 1][1] + first[i - 1][2] + 10, first[i][1]) end
        s:setPage(2)
        s:paintTo(bb, 0, 0)
        -- Covers need no clear box; more text makes a taller card with the same gaps.
        assert.is_nil(backdrops[2].clear)
        assert.are.equal(28 + 36 + 22 + 22 + 40 + 4 * 10 + 2 * 18, cards[2].h)
        assert.are.equal(bottom, cards[2].y + cards[2].h)
        local second = rows({ "Top book", "Dune", "Frank Herbert", "7h", string.rep("quip ", 40) })
        for i = 2, #second do assert.are.equal(second[i - 1][1] + second[i - 1][2] + 10, second[i][1]) end
        s:setPage(3)
        s:paintTo(bb, 0, 0)
        assert.are.equal(48 + 2 * 18, cards[3].h)
        assert.are.equal(bottom, cards[3].y + cards[3].h)
        assert.is_true(backdrops[3].clear.h >= drop.clear.h)
    end)

    it("draws every stat at one size and ends a long one in an ellipsis after two lines", function()
        local long = string.rep("A", 40)
        ZenSpec.replace("ui/widget/textboxwidget", { new = function(_self, values)
            box_widgets[#box_widgets + 1] = values
            values.getLineHeight = function() return 50 end
            return widget(values, values.width, values.height or 150)
        end })
        ZenSpec.unload("common/ui/wrapped_screen")
        WrappedScreen = require("common/ui/wrapped_screen")
        local s = screen({ { stat = long, stat_label = "x", description = string.rep("quip ", 40) }, { stat = "2026" },
            { name = long, byline = "Frank Herbert" } })
        s:paintTo(bb, 0, 0)
        local stat, quip = painted(long), painted(string.rep("quip ", 40))
        assert.is_true(stat.bold)
        assert.are.equal(48, stat.face.size)
        assert.are.equal(100, stat.height)
        assert.is_true(stat.height_overflow_show_ellipsis)
        -- Only the stat is cut short.
        assert.is_nil(quip.height)
        s:setPage(2)
        s:paintTo(bb, 0, 0)
        assert.are.equal(48, painted("2026").face.size)
        -- A book or series title is smaller, cut the same way, with its author below.
        box_widgets = {}
        s:setPage(3)
        s:paintTo(bb, 0, 0)
        local name, author = painted(long), painted("Frank Herbert")
        assert.are.same({ 36, true, 100 }, { name.face.size, name.bold, name.height })
        assert.are.same({ 22, nil }, { author.face.size, author.bold })
        assert.is_true(author.painted.y > name.painted.y)
    end)
end)
