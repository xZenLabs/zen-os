-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

describe("Reading Wrapped", function()
    local Wrapped
    local shown, saves_at_show, queries, month, cached_titles
    local gate_queries
    local book_infos, file_covers, file_reads, scaled, cached_authors
    local original_date, original_time
    local MONTHS = { "January", "February", "March", "April", "May", "June",
        "July", "August", "September", "October", "November", "December" }
    local names = {
        "gettext", "ffi/util", "datetime", "common/core/plugin_root", "common/core/utils", "common/ui/icons/icon_utils", "common/ui/badges", "common/data/db_stats",
        "common/data/db_library", "common/data/db_bookinfo", "common/ui/wrapped_screen", "common/ui/zen_screen", "ui/uimanager",
        "bookinfomanager", "config/manager", "common/books/reading_wrapped", "apps/reader/readerui",
        "apps/filemanager/filemanagerbookinfo", "ui/renderimage", "device",
    }
    local saved
    local data, finished

    local function rich_year()
        local best_day = { date = "2026-03-14", duration = 7200, pages = 120, books = { [1] = 5000, [2] = 2200, [99] = 10 } }
        return {
            year = 2026, pages = 4200, duration = 12000, books = 4,
            top_books = {
                { id = 1, title = "Dune", authors = "Frank Herbert", series = "Dune #1", annotations = 5, duration = 6000, pages = 900,
                    keywords = "Science Fiction\nClassics", path = "/books/dune.epub" },
                { id = 2, title = "Emma", authors = "Jane Austen", series = "N/A", annotations = 0, duration = 3000, pages = 1200,
                    keywords = "Classics\nRomance", path = "/books/emma.epub" },
                { id = 3, title = "Dune Messiah", authors = "Frank Herbert", series = "Dune #2", annotations = 0, duration = 1200, pages = 300,
                    keywords = "Science Fiction\n Classics", path = "/books/messiah.epub" },
                { id = 4, title = "Persuasion", authors = "Jane Austen", series = "N/A", annotations = 0, duration = 900, pages = 200, path = false },
            },
            authors = {
                { name = "Frank Herbert", duration = 7200, books = 2 },
                { name = "Jane Austen", duration = 3900, books = 3 },
            },
            series = { { name = "Dune", duration = 7200, books = 2 } },
            genres = {
                { name = "Classics", duration = 10200, books = 3 },
                { name = "Science Fiction", duration = 7200, books = 2 },
                { name = "Romance", duration = 3000, books = 1 },
            },
            most_annotated = { id = 1, title = "Dune", authors = "N/A", annotations = 5, path = "/books/dune.epub" },
            -- Each day's and hour's seconds per book id; 99 is not one of this year's books.
            days = {
                { date = "2026-03-09", books = { [4] = 9000 } },
                { date = "2026-03-10", books = { [1] = 600 } },
                { date = "2026-03-11", books = { [2] = 700 } },
                { date = "2026-03-12", books = { [1] = 100 } },
                { date = "2026-03-13", books = { [2] = 100 } },
                best_day,
                { date = "2026-04-01", books = { [3] = 9000 } },
            },
            longest_streak = 5, streak_start = "2026-03-10", streak_end = "2026-03-14", reading_days = 30,
            best_day = best_day, best_pages_day = best_day,
            best_month = { month = "2026-03", pages = 1500, duration = 40000 },
            hours = { [22] = 9000, [8] = 1000 },
            hour_books = { [21] = { [1] = 1000 }, [22] = { [2] = 5000, [1] = 3000 }, [8] = { [3] = 1000 } },
        }
    end

    before_each(function()
        saved = {}
        for _i, name in ipairs(names) do saved[name] = package.loaded[name] or false end
        shown, saves_at_show, queries, month = nil, nil, 0, "11"
        gate_queries = 0
        book_infos, file_covers, file_reads, scaled = {}, {}, {}, {}
        data = rich_year()
        finished = {
            { file = "/books/emma.epub", modified = "2026-10-02 10:00:00" },
            { file = "/books/dune.epub", modified = "2026-04-01 10:00:00" },
        }
        cached_titles = { ["/books/emma.epub"] = "Emma" }
        cached_authors = { ["/books/emma.epub"] = "Jane Austen\nA. Nother" }
        -- Deterministic clock: os.time encodes month/day, os.date decodes it.
        original_date, original_time = os.date, os.time
        rawset(os, "time", function(t) return t and t.month * 100 + t.day or 0 end)
        rawset(os, "date", function(fmt, ts)
            if fmt == "%m" then return month end
            if fmt == "%Y" then return "2026" end
            if fmt == "%B" then return MONTHS[math.floor(ts / 100)] end
            if fmt == "%b" then return MONTHS[math.floor(ts / 100)]:sub(1, 3) end
            if fmt == "*t" then return { day = ts % 100 } end
            return original_date(fmt, ts)
        end)
        ZenSpec.fake("gettext")
        ZenSpec.replace("ffi/util", { template = function(text, ...)
            local args = { ... }
            return (text:gsub("%%(%d)", function(n) return tostring(args[tonumber(n)]) end))
        end })
        ZenSpec.replace("datetime", {
            secondsToClockDuration = function(_fmt, secs) return math.floor(secs / 60) .. "m" end,
            shortMonthTranslation = {}, longMonthTranslation = { March = "März" },
        })
        ZenSpec.replace("common/core/plugin_root", "/plugin")
        ZenSpec.replace("common/ui/icons/icon_utils", { resolveIcon = function(_dir, name) return "/icons/" .. name .. ".svg" end,
        })
        ZenSpec.replace("common/data/db_stats", {
            queryWrapped = function() queries = queries + 1; return data end,
            queryYearDuration = function() gate_queries = gate_queries + 1; return data.duration end,
            readingYear = function() return 2026 end,
        })
        ZenSpec.replace("common/data/db_library", { finishedIn = function(year)
            assert.are.equal(2026, year)
            return finished
        end })
        -- Every book has a cached cover unless book_infos overrides its row (false: no row).
        ZenSpec.replace("bookinfomanager", { getBookInfo = function(_self, path)
            if book_infos[path] ~= nil then return book_infos[path] or nil end
            return { has_cover = true, cover_fetched = true, cover_w = 200, cover_h = 300,
                title = cached_titles[path], authors = cached_authors[path],
                cover_bb = { path = path, free = function() end } }
        end })
        ZenSpec.replace("apps/reader/readerui", { instance = { document = "open document" } })
        ZenSpec.replace("apps/filemanager/filemanagerbookinfo", { getCoverImage = function(_self, document, path)
            file_reads[#file_reads + 1] = { document, path }
            return file_covers[path]
        end })
        ZenSpec.replace("ui/renderimage", { scaleBlitBuffer = function(_self, bb, w, h, free_orig)
            scaled[#scaled + 1] = { bb.path, w, h, free_orig }
            return { path = bb.path, scaled = true }
        end })
        ZenSpec.fake("device")
        ZenSpec.replace("config/manager", { get = function() return { features = { browser_cover_rounded_corners = true } } end })
        ZenSpec.replace("common/ui/wrapped_screen", { new = function(_self, spec) return spec end })
        ZenSpec.replace("common/ui/zen_screen", { new = function(_self, spec)
            function spec:onClose() if self.on_close then self.on_close() end end
            return spec
        end })
        ZenSpec.unload("common/books/reading_wrapped")
        Wrapped = require("common/books/reading_wrapped")
    end)

    after_each(function()
        rawset(os, "date", original_date)
        rawset(os, "time", original_time)
        ZenSpec.unload("common/books/reading_wrapped")
        for _i, name in ipairs(names) do package.loaded[name] = saved[name] or nil end
    end)

    -- A new process: the notice is asked once per process.
    local function restart()
        ZenSpec.unload("common/books/reading_wrapped")
        Wrapped = require("common/books/reading_wrapped")
    end

    local function plugin(shown_for)
        local p = { config = { _meta = { wrapped_shown_for = shown_for } }, saves = 0 }
        function p:saveConfig() self.saves = self.saves + 1 end
        ZenSpec.fake("ui/uimanager", { show = function(_self, w) shown, saves_at_show = w, p.saves end })
        return p
    end

    local function column(pages, key, other)
        local out = {}
        for _i, page in ipairs(pages) do out[#out + 1] = page[key] or other and page[other] or false end
        return out
    end

    local function cover_paths_of(page)
        local out = {}
        for _i, cover in ipairs(page.covers or {}) do out[#out + 1] = cover.bb.path end
        return out
    end

    -- Visits every slide, as the screen does one at a time.
    local function visit(pages)
        for _i, page in ipairs(pages) do
            if page.load then page.load() end
        end
        return pages
    end

    local function file_bb(path, w, h)
        return { path = path, getWidth = function() return w end, getHeight = function() return h end }
    end

    it("builds every slide for a rich year and loads covers only when a slide is visited", function()
        local pages, owned = Wrapped.buildPages(data, finished)
        assert.are.equal(0, #owned)
        for _i, page in ipairs(pages) do assert.is_nil(page.covers) end
        visit(pages)
        -- A count is its own headline and has no heading.
        assert.are.same({
            "Reading Wrapped", false, "Recently finished", false, false, "Top book",
            "Favorite author", "Most books by one author", "Top series", "Top genre", "Most highlighted", false,
            "Biggest day", "Best month", "Reading rhythm", "That's a wrap",
        }, column(pages, "title"))
        assert.are.same({
            "2026", "4 books read", false, "200m spent reading", "4200 pages turned", false, "Frank Herbert",
            "Jane Austen", false, "Classics", false, "5-day streak", "120m", "März", "Bedtime reader", "2026",
        }, column(pages, "stat"))
        -- Books and series are named, a book with its authors; Recently finished names the
        -- newest finished book.
        assert.are.same({ false, false, "Emma", false, false, "Dune", false, false, "Dune", false, "Dune",
            false, false, false, false, false }, column(pages, "name"))
        assert.are.same({ false, false, "Jane Austen, A. Nother", false, false, "Frank Herbert", false, false, false,
            false, false, false, false, false, false, false }, column(pages, "byline"))
        -- Up to three books per slide, single covers where one book is the subject.
        assert.are.same({ "/books/dune.epub", "/books/emma.epub", "/books/messiah.epub" }, cover_paths_of(pages[2]))
        assert.are.same({ "/books/emma.epub", "/books/dune.epub" }, cover_paths_of(pages[3]))
        assert.are.same(cover_paths_of(pages[2]), cover_paths_of(pages[4]))
        assert.are.same({ "/books/emma.epub" }, cover_paths_of(pages[5]))
        assert.are.equal("Top: Emma", pages[5].stat_label)
        assert.are.same({ "/books/dune.epub" }, cover_paths_of(pages[6]))
        assert.are.same({ "/books/dune.epub", "/books/messiah.epub" }, cover_paths_of(pages[7]))
        assert.are.same({ "/books/emma.epub" }, cover_paths_of(pages[8]))
        assert.are.equal("3 books this year", pages[8].stat_label)
        assert.are.same({ "/books/dune.epub", "/books/messiah.epub" }, cover_paths_of(pages[9]))
        -- The genre's three most read books, as a coverflow.
        assert.are.equal("170m of reading time", pages[10].stat_label)
        assert.are.same(cover_paths_of(pages[2]), cover_paths_of(pages[10]))
        assert.is_nil(pages[10].layout)
        assert.are.equal("5 highlights and notes", pages[11].stat_label)
        assert.are.same({ "/books/dune.epub" }, cover_paths_of(pages[11]))
        assert.is_nil(pages[12].stat_label)
        assert.are.equal("Mar 14, 120 pages", pages[13].stat_label)
        assert.are.equal("1500 pages, 666m", pages[14].stat_label)
        assert.are.equal("21:00 – 23:59", pages[15].stat_label)
        assert.are.equal("See you in 2027", pages[16].stat_label)
        -- The streak, day, month and rhythm slides show this year's books read in that
        -- span, most time first: Mar 10-14, Mar 14, March, and the year's 21:00-23:59.
        assert.are.same({ "/books/dune.epub", "/books/emma.epub" }, cover_paths_of(pages[12]))
        assert.are.same({ "/books/dune.epub", "/books/emma.epub" }, cover_paths_of(pages[13]))
        -- Persuasion led March but has no cover.
        assert.are.same({ "/books/dune.epub", "/books/emma.epub" }, cover_paths_of(pages[14]))
        assert.are.same({ "/books/emma.epub", "/books/dune.epub" }, cover_paths_of(pages[15]))
        assert.is_nil(pages[1].covers)
        assert.is_nil(pages[16].covers)
        -- One blitbuffer per distinct path, shared across slides.
        assert.are.equal(3, #owned)
        for index, page in ipairs(pages) do
            assert.is_string(page.icon)
            assert.is_true(page.stat == nil or page.name == nil)
            -- Only the opening slide goes without a quip.
            if index > 1 then
                assert.is_true(#page.description > 0)
                assert.is_nil(page.description:find("%1", 1, true))
            end
        end
        assert.is_nil(pages[1].description)
        data.books, data.pages = 1, 1
        local single = Wrapped.buildPages(data, finished)
        assert.are.same({ "1 book read", "1 page turned" }, { single[2].stat, single[5].stat })
    end)

    it("skips empty slides, merges the author slides and drops icons-only pages gracefully", function()
        data.authors = { { name = "Jane Austen", duration = 9000, books = 3 } }
        data.series, data.genres, data.most_annotated, data.longest_streak, data.hours = {}, {}, nil, 1, {}
        for _i, book in ipairs(data.top_books) do book.path = false end
        local pages, owned = Wrapped.buildPages(data, nil)
        assert.are.same({
            "Reading Wrapped", "4 books read", "200m spent reading", "4200 pages turned", "Top book",
            "Favorite author", "Biggest day", "Best month", "That's a wrap",
        }, column(pages, "title", "stat"))
        visit(pages)
        assert.are.equal(0, #owned)
        for _i, page in ipairs(pages) do assert.is_nil(page.covers) end
    end)

    it("fills quips with the exact numbers behind them", function()
        local original_random = math.random
        finally(function() rawset(math, "random", original_random) end)
        local function descriptions(choose)
            rawset(math, "random", choose)
            return column(Wrapped.buildPages(data, finished), "description")
        end
        local first = descriptions(function() return 1 end)
        assert.are.equal("60% of your reading year. Should we tell Frank Herbert?", first[7])
        assert.are.equal("85% of your year was Classics. That's not a genre. That's a lifestyle.", first[10])
        assert.are.equal("5 days in a row. Your book started expecting you.", first[12])
        local last = descriptions(function(n) return n end)
        assert.are.equal("3 books in. You're committed now.", last[8])
        data.genres[1] = { name = "Science Fiction", duration = 4000, books = 2 }
        assert.are.equal("Science Fiction kept calling. You kept answering.", descriptions(function(n) return n end)[10])
        data.duration, data.books, data.pages = 151 * 3600, 30, 12345
        first = descriptions(function() return 1 end)
        assert.are.equal("30 books. Who needs weekends?", first[2])
        assert.are.equal("You could have watched every Lord of the Rings extended cut… 13 times. You chose books.", first[4])
        assert.are.equal("12345 pages. The paper industry sends its regards.", first[5])
        last = descriptions(function(n) return n end)
        assert.are.equal("That's a transatlantic flight. 9 of them. Round trip.", last[4])
    end)

    it("names a finished book after its file when the cover cache has no title", function()
        cached_titles = {}
        assert.are.equal("emma", Wrapped.buildPages(data, finished)[3].name)
    end)

    it("reads a cover from the book file when the cache has none, scaled to half the screen", function()
        book_infos["/books/dune.epub"] = { title = "Dune" }  -- metadata only, cover never fetched
        book_infos["/books/emma.epub"] = false
        file_covers["/books/dune.epub"] = file_bb("/books/dune.epub", 1200, 2000)
        file_covers["/books/emma.epub"] = file_bb("/books/emma.epub", 200, 300)
        local pages, owned = Wrapped.buildPages(data, finished)
        visit(pages)
        assert.are.same({
            { bb = { path = "/books/dune.epub", scaled = true }, w = 240, h = 400 },
            { bb = file_covers["/books/emma.epub"], w = 200, h = 300 },
        }, { pages[2].covers[1], pages[2].covers[2] })
        assert.are.same({ { "/books/dune.epub", 240, 400, true } }, scaled)
        -- Once per book, through the reader's open document when there is one.
        assert.are.same({ { "open document", "/books/dune.epub" }, { "open document", "/books/emma.epub" } }, file_reads)
        assert.are.equal(3, #owned)
    end)

    it("leaves a book without a cover alone and names the newest finished book that has one", function()
        local freed = 0
        -- Cover fetched but absent, and a cover the reader chose to ignore.
        book_infos["/books/emma.epub"] = { title = "Emma", authors = "Jane Austen", cover_fetched = true }
        book_infos["/books/messiah.epub"] = { has_cover = true, cover_fetched = true, ignore_cover = true,
            cover_bb = { free = function() freed = freed + 1 end } }
        local pages, owned = Wrapped.buildPages(data, finished)
        assert.are.same({ "Emma", "Jane Austen" }, { pages[3].name, pages[3].byline })
        visit(pages)
        assert.are.same({}, file_reads)
        assert.are.equal(1, freed)
        assert.are.same({ "/books/dune.epub" }, cover_paths_of(pages[2]))
        assert.are.same({ "/books/dune.epub" }, cover_paths_of(pages[3]))
        assert.are.same({ "dune" }, { pages[3].name, pages[3].byline })
        assert.are.equal(1, #owned)
    end)

    it("names the reading rhythm and falls back to all-day", function()
        assert.are.equal("Night owl", Wrapped.rhythm({ [1] = 100, [2] = 50 }).label)
        assert.are.equal("All-day reader", Wrapped.rhythm({ [1] = 10, [7] = 10, [10] = 10, [15] = 10, [19] = 10 }).label)
        assert.is_nil(Wrapped.rhythm({}))
    end)

    it("shows a single friendly page when the year is empty", function()
        data = { year = 2026, duration = 0, pages = 0, books = 0, top_books = {}, authors = {}, series = {}, days = {}, hours = {}, longest_streak = 0 }
        plugin(false)
        Wrapped.show()
        assert.is_true(shown.rounded_covers)
        -- The title slide opens without reading anything; the deck fills in behind it.
        assert.are.same({ "Reading Wrapped", "2026", "Your year in books" },
            { shown.pages[1].title, shown.pages[1].stat, shown.pages[1].stat_label })
        assert.are.same({ 1, 0, 0 }, { #shown.pages, queries, gate_queries })
        local pages, owned = shown.fill()
        assert.are.equal(1, #pages)
        assert.are.equal("2026", pages[1].stat)
        assert.are.equal("No reading data for 2026 yet. Come back after a few good books.", pages[1].description)
        assert.is_nil(owned)
    end)

    it("leaves cover corners square when the rounded corners setting is off", function()
        ZenSpec.replace("config/manager", { get = function() return { features = { browser_cover_rounded_corners = false } } end })
        plugin(false)
        Wrapped.show()
        assert.is_true(#shown.fill() > 1)
        assert.is_false(shown.rounded_covers)
    end)

    it("auto-shows once on the intro boot behind a notice, saves before showing and reads the year behind the title slide", function()
        local p = plugin(false)
        assert.is_true(Wrapped.maybeAutoShow(p))
        assert.are.same({ "View", "Later", 0 }, { shown.button, shown.later_button, p.saves })
        shown._on_button_action()
        assert.are.equal("2026", p.config._meta.wrapped_shown_for)
        assert.are.equal(1, saves_at_show)
        assert.are.same({ 1, 1, 0 }, { #shown.pages, gate_queries, queries })
        local pages, owned = shown.fill()
        assert.are.equal(16, #pages)
        visit(pages)
        assert.are.equal(3, #owned)
        shown = nil
        restart()
        assert.is_false(Wrapped.maybeAutoShow(p))
        assert.is_nil(shown)
        assert.are.same({ 1, 1 }, { gate_queries, queries })
    end)

    it("asks again next start after Later", function()
        local p = plugin(false)
        assert.is_true(Wrapped.maybeAutoShow(p))
        local notice = shown
        notice:onClose()
        assert.are.same({ notice, false, 0 }, { shown, p.config._meta.wrapped_shown_for, p.saves })
        assert.is_false(Wrapped.maybeAutoShow(p))
        restart()
        assert.is_true(Wrapped.maybeAutoShow(p))
        assert.are_not.equal(notice, shown)
    end)

    it("consumes the intro without showing when the year is too short", function()
        data.duration = 100
        local p = plugin(nil)
        assert.is_false(Wrapped.maybeAutoShow(p))
        assert.are.equal("", p.config._meta.wrapped_shown_for)
        assert.are.equal(1, p.saves)
        assert.is_nil(shown)
        assert.are.equal(0, queries)
    end)

    it("shows again only in December of a new year", function()
        local p = plugin("2025")
        assert.is_false(Wrapped.maybeAutoShow(p))
        assert.are.equal(0, gate_queries)
        month = "12"
        assert.is_true(Wrapped.maybeAutoShow(p))
        shown._on_button_action()
        assert.are.equal("2026", p.config._meta.wrapped_shown_for)
        assert.are.equal(1, #shown.pages)
        shown = nil
        restart()
        assert.is_false(Wrapped.maybeAutoShow(p))
        assert.is_nil(shown)
    end)
end)
