describe("stats tabs data", function()
    local Data

    before_each(function()
        -- the calendar maths needs the real clock functions; undo a stub
        -- another spec may have left behind
        for _i, name in ipairs({ "time", "date" }) do
            local fn = os[name]
            if type(fn) == "table" and type(fn.revert) == "function" then fn:revert() end
        end
        ZenSpec.unload("modules/filebrowser/patches/stats_tabs/data")
        Data = require("modules/filebrowser/patches/stats_tabs/data")
    end)

    -- page_stat_data rows: { id_book, start_time, duration, page, total_pages }
    local function make_fetch(books, stats)
        return function(sql, on_row)
            if sql:match("^select id, title") then return books end
            -- the reading rows are streamed, in time order
            if on_row then
                local sorted = {}
                for i, r in ipairs(stats) do sorted[i] = r end
                table.sort(sorted, function(a, b) return a[2] < b[2] end)
                for _i, r in ipairs(sorted) do on_row(r) end
                return
            end
            -- the pages of an omnibus volume: { total_pages, day, page }
            local id = assert(tonumber(sql:match("id_book = (%d+)")), sql)
            local shift = assert(tonumber(sql:match("start_time %- (%d+)")), sql)
            local seen, out = {}, {}
            for _i, r in ipairs(stats) do
                if r[3] > 0 and r[1] == id then
                    local day = os.date("%Y-%m-%d", r[2] - shift)
                    local key = table.concat({ r[5], day, r[4] }, "|")
                    if not seen[key] then
                        seen[key] = true
                        out[#out + 1] = { r[5], day, r[4] }
                    end
                end
            end
            return out
        end
    end

    it("invalidates the snapshot at the reading-day boundary or when the cutoff changes", function()
        local shift = 4 * 3600 + 30 * 60
        local cutoff = os.time{ year = 2027, month = 1, day = 1, hour = 4, min = 30 }
        local S = Data.compute(make_fetch({}, {}), {}, cutoff - 1, nil, shift)
        assert.are.same({ 2026, 12, 31 }, { S.year, S.month, S.day })
        assert.is_true(Data.isCurrentDay(S, cutoff - 1, shift))
        assert.is_false(Data.isCurrentDay(S, cutoff, shift))
        assert.is_false(Data.isCurrentDay(S, cutoff - 1, shift + 60))
    end)

    it("counts finished books, reading time and reading days", function()
        local now = os.time{ year = 2026, month = 10, day = 20, hour = 20 }
        local day1 = os.time{ year = 2026, month = 10, day = 13, hour = 20 }
        local day2 = os.time{ year = 2026, month = 10, day = 14, hour = 20 }
        local books = {
            { 1, "Finished Book", "Author A", 100, "aaa" },
            { 2, "Current Book", "Author B", 200, "bbb" },
        }
        local stats = {}
        for p = 1, 100 do
            stats[#stats + 1] = { 1, (p <= 50 and day1 or day2) + p * 60, 60, p, 100 }
        end
        for p = 1, 20 do stats[#stats + 1] = { 2, now - 3600 + p * 60, 60, p, 200 } end
        local meta = {
            { file = "/books/a.epub", md5 = "aaa", status = "complete", title = "Finished Book", pages = 100 },
            { file = "/books/b.epub", md5 = "bbb", status = "reading", title = "Current Book", pages = 200,
              percent = 0.1 },
        }
        local S = Data.compute(make_fetch(books, stats), meta, now)
        assert.are.equal(1, S.finished_total)
        assert.are.equal(120 * 60, S.total_sec)
        assert.are.equal(1, #S.reading)
        assert.are.equal("Current Book", S.reading[1].title)
        local current, done = S.reading[1], S.recent[1]
        assert.are.same({ 2, "/books/b.epub", "Author B", 1200, 1, 200, 20, 0.1 },
            { current.id, current.file, current.author, current.dur, current.read_days, current.pages, current.cur, current.pct })
        assert.are.same({ now - 3540, now - 2400 }, { current.first, current.last })
        assert.are.same({ 1, "/books/a.epub", "Author A", 6000, 2, 100, 100, 1 },
            { done.id, done.file, done.author, done.dur, done.read_days, done.pages, done.cur, done.pct })
        assert.are.same({ day1 + 60, day2 + 6000 }, { done.first, done.last })

        local C = Data.calendar(S, 2026, 10, true)
        assert.are.equal(31, C.days)
        assert.are.equal(3, C.days_read)
        -- 1 October 2026 is a Thursday
        assert.are.equal(3, C.lead)
        assert.are.equal(4, Data.calendar(S, 2026, 10, false).lead)
    end)

    it("counts a finished book without statistics in the month it was marked", function()
        local now = os.time{ year = 2026, month = 11, day = 19, hour = 20 }
        local meta = {
            { file = "/books/a.epub", status = "complete", title = "", modified = "2026-10-12" },
            { file = "/books/b.epub", status = "complete", title = "", modified = "2025-12-30" },
        }
        local S = Data.compute(make_fetch({}, {}), meta, now)
        assert.are.equal(2, S.finished_total)
        assert.are.equal(1, S.fin_this_year)
        assert.are.equal(1, S.finished_by_month["2026-10"])
        assert.are.equal(1, S.finished_by_month["2025-12"])
        assert.are.equal(0, S.fin_with_stats)
    end)

    it("times each book independently and only splits pauses longer than an hour", function()
        local t = os.time{ year = 2026, month = 3, day = 7, hour = 23 }
        local S = Data.compute(make_fetch({ { 1, "A" }, { 2, "B" }, { 3, "Unread" } }, {
            { 1, t, 120, 1, 100 },
            { 2, t + 600, 90, 1, 100 },
            { 1, t + 3720, 60, 2, 100 }, -- exactly one hour after A's first page
            { 2, t + 4200, 180, 2, 100 },
            { 1, t + 4800, 0, 3, 100 },
            { 1, t + 7381, 420, 4, 100 }, -- one second beyond the gap for A only
        }), {}, t + 9000)
        local a, b = S.by_id[1], S.by_id[2]
        assert.are.same({ 2, 420, 600 }, { a.session_count, a.longest_session_sec, a.dur })
        assert.are.same({ 1, 270 }, { b.session_count, b.longest_session_sec })
        assert.are.same({ 1, 870 }, { S.session_count, S.avg_session_sec })
        assert.are.same({ 0, 0, 0 }, { b.read_days, b.read_day_sec, b.read_day_pages })
        assert.are.equal(0, Data.bookActivity(S, 2).best_streak)
        assert.is_nil(Data.bookActivity(S, 3))
        assert.is_nil(Data.bookActivity(S, 99))
    end)

    it("uses only qualifying days for averages and exposes the standard page conversion", function()
        local t = os.time{ year = 2026, month = 10, day = 13, hour = 12 }
        local S = Data.compute(make_fetch({ { 1, "Known", "A", 200, "a" }, { 2, "Estimated", "B", 200 } }, {
            { 1, t, 600, 1, 200 }, -- 300 standard pages per 200 screen pages
            { 2, t + 600, 180, 1, 200 }, { 2, t + 780, 120, 1, 200 },
            { 2, t + 86400, 299, 2, 200 },
        }), { { md5 = "a", std_pages = 300 } }, t + 90000)
        local b = S.by_id[2]
        assert.are.equal(1.5, S.fallback_page_ratio)
        assert.are.same({ 599, 3 }, { b.dur, b.dpages })
        assert.are.same({ 1, 300, 1.5 }, { b.read_days, b.read_day_sec, b.read_day_pages })
    end)

    it("ends the activity week on the last shifted reading date and skips sparse gaps in streaks", function()
        local function at(day, hour)
            return os.time{ year = 2024, month = 3, day = day, hour = hour or 12 }
        end
        local S = Data.compute(make_fetch({ { 1, "A" }, { 2, "B" } }, {
            { 1, at(-200), 660, 1, 100 },
            { 1, at(-1), 300, 2, 100 }, -- February 28
            { 1, at(0), 660, 3, 100 }, -- February 29
            { 1, at(1), 300, 4, 100 },
            { 1, at(2), 299, 5, 100 },
            { 1, at(3), 300, 6, 100 },
            { 2, at(4), 900, 1, 100 },
            { 1, at(6, 2), 90, 7, 100 }, -- still March 5
        }), {}, at(29), nil, 4 * 3600 + 30 * 60)
        assert.are.same({
            week = { 300, 660, 300, 299, 300, 0, 90 }, best_sec = 660,
            best_ts = at(0), last_ts = at(5), best_streak = 3,
        }, Data.bookActivity(S, 1))
        assert.are.same({ 0, 0, 0, 0, 0, 0, 900 }, Data.bookActivity(S, 2).week)
    end)

    it("lists a day's books, longest first, with time and pages", function()
        local now = os.time{ year = 2026, month = 10, day = 20, hour = 20 }
        local day = os.time{ year = 2026, month = 10, day = 13, hour = 12 }
        local books = {
            { 1, "Short Read", "Author A", 100, "aaa" },
            { 2, "Long Read", "Author B", 200, "bbb" },
        }
        local stats = {}
        for p = 1, 10 do stats[#stats + 1] = { 1, day + p * 60, 60, p, 100 } end
        for p = 1, 30 do stats[#stats + 1] = { 2, day + 3600 + p * 60, 60, p, 200 } end
        local S = Data.compute(make_fetch(books, stats), {}, now)
        assert.are.same({
            { id = 2, title = "Long Read", author = "Author B", duration = 30 * 60, pages = 30 },
            { id = 1, title = "Short Read", author = "Author A", duration = 10 * 60, pages = 10 },
        }, Data.dayBooks(S, 2026, 10, 13))
        assert.are.same({}, Data.dayBooks(S, 2026, 10, 14))
    end)

    it("uses the first day-log book for the cover and counts even brief reads", function()
        local t = os.time{ year = 2026, month = 10, day = 13, hour = 12 }
        local S = Data.compute(make_fetch({
            { 1, "Zed" }, { 2, "Twins", "Author A", 100, "aaa" }, { 10, "Twins", "Author B" },
        }, {
            { 1, t, 20, 1, 100 }, { 10, t + 20, 20, 1, 100 },
            { 2, t + 40, 10, 1, 100 }, { 2, t + 50, 10, 2, 100 },
            { 2, t + 86400, 1, 3, 100 }, { 1, t + 86500, 25, 2, 100 },
            { 1, t + 172800, 30, 3, 100 }, -- incorrectly dated in the future
        }), { { md5 = "aaa", file = "/a.epub" } }, t + 87000)
        local cells = Data.calendar(S, 2026, 10, true).cells
        local list = Data.dayBooks(S, 2026, 10, 13)
        assert.are.same({ 2, 10, 1 }, { list[1].id, list[2].id, list[3].id })
        assert.are.same(list[1], cells[13].book)
        assert.are.same({ 3, "/a.epub", 20, 2 },
            { cells[13].book_count, cells[13].book.file, cells[13].book.duration, cells[13].book.pages })
        assert.are.same({ 2, 1, "Zed" }, { cells[14].book_count, cells[14].book.id, cells[14].book.title })
        assert.is_nil(cells[14].book.file)
        for _, d in ipairs({ 12, 15 }) do
            assert.is_nil(cells[d].book)
            assert.are.equal(0, cells[d].book_count)
        end
    end)

    it("counts every book ID on a busy day regardless of shared titles or duration", function()
        local t = os.time{ year = 2026, month = 10, day = 13, hour = 12 }
        local books, stats, seconds = {}, {}, { 1, 30, 59, 60, 299, 300, 599, 600, 780 }
        for i, sec in ipairs(seconds) do
            books[i] = { i, "Same title" }
            stats[i] = { i, t + i * 900, sec, 1, 100 }
        end
        local S = Data.compute(make_fetch(books, stats), {}, t + 9000)
        local cell = Data.calendar(S, 2026, 10, true).cells[13]
        assert.are.same({ 9, 9, 780 }, { cell.book_count, cell.book.id, cell.book.duration })
    end)

    it("breaks ties across tracked and legacy IDs and omits page-only estimates from cover counts", function()
        local now = os.time{ year = 2026, month = 10, day = 16, hour = 12 }
        local S = Data.compute(make_fetch({ { 1, "Same", "A" } }, { { 1, now - 90, 90, 1, 100 } }), {
            { file = "/other.epub", title = "Same", authors = "B", status = "complete" },
            { file = "/pages.epub", title = "Pages", status = "complete" },
        }, now, { books = {
            { path = "/other.epub", start = "2026-10-16", finish = "2026-10-16", sec = 90, pages = 1 },
            { path = "/pages.epub", start = "2026-10-15", finish = "2026-10-16", sec = 0, pages = 10 },
        } })
        local cells = Data.calendar(S, 2026, 10, false).cells
        assert.is_nil(cells[15].book)
        assert.are.equal(0, cells[15].book_count)
        assert.are.same({ 2, 1 }, { cells[16].book_count, cells[16].book.id })
        assert.are.same(Data.dayBooks(S, 2026, 10, 16)[1], cells[16].book)
    end)

    it("keeps same-titled books separate, including titles outside the short shelves", function()
        local now = os.time{ year = 2026, month = 10, day = 16, hour = 12 }
        local books = {
            { 1, "Twins", "R. West", 200, "aaa" },
            { 2, "Twins", "A. North", 120, "bbb" },
            { 3, "Unread", "Author", 90, "ccc" },
        }
        local S = Data.compute(make_fetch(books, {
            { 1, now - 86400, 660, 3, 200 }, { 2, now - 3600, 900, 1, 120 },
            { 1, now - 1800, 180, 4, 200 },
        }), { { title = "Twins", md5 = "aaa", percent = 0.25, file = "/a.epub" } }, now)
        local list = Data.allBooks(S)
        assert.are.same({ 2, 2, 1 }, { #list, list[1].id, list[2].id })
        local a, b = Data.bookInfo(S, 1), Data.bookInfo(S, 2)
        assert.are.same({ "R. West", 840, 2, 50, "/a.epub" }, { a.author, a.dur, a.dpages, a.cur, a.file })
        assert.are.same({ "A. North", 900, 1 }, { b.author, b.dur, b.dpages })
        assert.is_nil(b.pct)
        assert.is_nil(Data.bookInfo(S, 99))
        assert.are.equal(660, Data.bookForDay(S, 1, { y = 2026, m = 10, d = 15 }).duration)
        assert.are.equal(180, Data.bookForDay(S, 1).duration)
    end)

    it("counts reading before KOReader's day start for the previous day", function()
        -- day starts at 04:00, so 02:00 on 1 December is still 30 November
        local now = os.time{ year = 2026, month = 12, day = 1, hour = 2 }
        local day_start = os.time{ year = 2026, month = 11, day = 30, hour = 4 }
        local books = { { 1, "Night Book", "Author A", 100, "aaa" } }
        local stats = { { 1, day_start - 1, 60, 1, 100 }, { 1, day_start, 60, 2, 100 } }
        for p = 3, 12 do stats[#stats + 1] = { 1, now - 3600 + p * 60, 60, p, 100 } end
        local meta = { { file = "/books/a.epub", md5 = "aaa", status = "complete", title = "Night Book" } }
        local S = Data.compute(make_fetch(books, stats), meta, now, nil, 4 * 3600)
        assert.are.same({ 2026, 11, 30 }, { S.year, S.month, S.day })
        assert.are.same({ 60, 660 }, { S.days["2026-11-29"].sec, S.days["2026-11-30"].sec })
        assert.is_nil(S.days["2026-12-01"])
        assert.are.same({ 660, 11 }, { S.today_sec, S.today_pages })
        assert.are.same({ ["2026-11"] = 1 }, S.finished_by_month)
        local today = Data.calendar(S, 2026, 11, true).cells[30]
        assert.is_true(today.today)
        assert.are.same({ 1, 660, 11 }, { today.book_count, today.book.duration, today.book.pages })
        assert.are.same({ { id = 1, title = "Night Book", author = "Author A", file = "/books/a.epub",
            duration = 660, pages = 11 } }, Data.dayBooks(S, 2026, 11, 30))

        local monday = Data.week(S, true)
        assert.are.same({ 660, 11, 1 }, { monday.sec, monday.pages, monday.days_read })
        assert.is_true(monday.days[1].today)
        assert.are.same({ 12, 1, true }, { monday.days[2].m, monday.days[2].d, monday.days[2].future })
        local sunday = Data.week(S, false)
        assert.are.same({ 720, 12, 2 }, { sunday.sec, sunday.pages, sunday.days_read })
        assert.is_true(sunday.days[2].today)
    end)

    it("sums the current calendar week across New Year without rounding pages or counting future rows", function()
        local S = { year = 2026, month = 1, day = 1, days = {
            ["2025-12-28"] = { sec = 900, pages = 10 },
            ["2025-12-29"] = { sec = 59, pages = 0.5 },
            ["2025-12-31"] = { sec = 60, pages = 0.75 },
            ["2026-01-01"] = { sec = 120, pages = 1.5 },
            ["2026-01-02"] = { sec = 900, pages = 10 },
        } }
        local week = Data.week(S, true)
        assert.are.equal(7, #week.days)
        assert.are.same({ 239, 2.75, 2 }, { week.sec, week.pages, week.days_read })
        assert.are.same({ y = 2025, m = 12, d = 29, wday = 2, today = false, future = false,
            sec = 59, pages = 0.5 }, week.days[1])
        assert.are.same({ false, 0 }, { week.days[2].future, week.days[2].sec })
        assert.is_true(week.days[4].today)
        assert.are.same({ true, 0, 0 }, { week.days[5].future, week.days[5].sec, week.days[5].pages })
        assert.are.same({ 2026, 1, 4, 1 }, { week.days[7].y, week.days[7].m, week.days[7].d, week.days[7].wday })
    end)

    it("handles an empty Sunday week start and leap day in a Monday week", function()
        local S = { year = 2024, month = 3, day = 3, days = {} }
        local sunday = Data.week(S, false)
        assert.are.same({ 0, 0, 0 }, { sunday.sec, sunday.pages, sunday.days_read })
        assert.is_true(sunday.days[1].today)
        assert.is_true(sunday.days[7].future)
        local monday = Data.week(S, true)
        assert.are.same({ 2, 29, 5 }, { monday.days[4].m, monday.days[4].d, monday.days[4].wday })
        assert.is_true(monday.days[7].today)
    end)

    it("retains the omnibus cover for individual works and counts shared reading days once for the volume", function()
        local day1 = os.time{ year = 2026, month = 10, day = 15, hour = 12 }
        local day2 = os.time{ year = 2026, month = 10, day = 16, hour = 12 }
        local books = { { 1, "Duology", "Author A\nAuthor B", 200, "aaa" } }
        local fetch = make_fetch(books, {
            { 1, day1, 600, 10, 200 }, { 1, day1 + 600, 600, 110, 200 },
            { 1, day2, 180, 11, 200 }, { 1, day2 + 180, 180, 111, 200 },
        })
        local meta = { { file = "/books/pair.epub", md5 = "aaa", title = "Duology",
            status = "reading", percent = 0.75, std_pages = 300, omni = {
                { title = "Part A", ranges = { { 0, 0.5 } }, share = 0.5 },
                { title = "Part B", ranges = { { 0.5, 1 } }, share = 0.5 },
            } } }
        local S = Data.compute(fetch, meta, day2 + 3600)
        local first, second = S.recent[1], S.reading[1]
        local whole, part = S.by_id[1], S.by_id[first.id]
        assert.are.same({ 2, 1200 }, { whole.session_count, whole.longest_session_sec })
        assert.are.same({ 2, 600 }, { part.session_count, part.longest_session_sec })
        assert.are.same({ 2, 1560, 6 }, { whole.read_days, whole.read_day_sec, whole.read_day_pages })
        assert.are.same({ 1, 600, 1.5 }, { part.read_days, part.read_day_sec, part.read_day_pages })
        local day = Data.bookForDay(S, whole.id)
        assert.are.same({ 360, 3 }, { day.duration, day.pages })
        assert.are.same({ 1560, 6 }, { S.total_sec, S.total_pages })
        assert.are.same({
            week = { 0, 0, 0, 0, 0, 1200, 360 }, best_sec = 1200,
            best_ts = day1, last_ts = day2, best_streak = 2,
        }, Data.bookActivity(S, 1))
        assert.are.same({
            week = { 0, 0, 0, 0, 0, 600, 180 }, best_sec = 600,
            best_ts = day1, last_ts = day2, best_streak = 1,
        }, Data.bookActivity(S, first.id))
        local parts = Data.allBooks(S)
        assert.are.same({ 2, first.id, second.id }, { #parts, parts[1].id, parts[2].id })
        assert.are.equal(75, Data.bookInfo(S, second.id).cur)
        assert.are.same({ 150, 150, 1, 780, 1 }, { first.pages, first.cur, first.pct, first.dur, first.read_days })
        assert.are.same({ 150, 75, 0.5, 780, 1 }, { second.pages, second.cur, second.pct, second.dur, second.read_days })
        local row = Data.dayBooks(S, 2026, 10, 16)[1]
        assert.are.same({ first.id, "/books/pair.epub", "Author A", 1.5 }, { row.id, row.file, row.author, row.pages })
        local cell = Data.calendar(S, 2026, 10, false).cells[16]
        assert.are.equal(2, cell.book_count)
        assert.are.same(row, cell.book)

        meta[1].status = "complete"
        local complete = Data.compute(fetch, meta, day2 + 3600).recent[1]
        assert.are.equal(6, complete.dpages)
        assert.are.same({ 1, "Duology", 300, 300, 1 }, { complete.id, complete.title, complete.pages, complete.cur, complete.pct })
        assert.are.same({ day1, day2 + 180, 1560, 2 }, { complete.first, complete.last, complete.dur, complete.read_days })
    end)

    it("keeps a completed omnibus available by its original ID after it leaves the recent list", function()
        local t = os.time{ year = 2026, month = 10, day = 1, hour = 12 }
        local S = Data.compute(make_fetch({
            { 1, "Old title", "Author", 200, "aaa" }, { 2, "New", "B", 100, "bbb" },
            { 3, "Newer", "C", 100, "ccc" },
        }, {
            { 1, t, 600, 1, 200 }, { 1, t + 600, 600, 120, 200 },
            { 1, t + 1200, 60, 120, 200 }, -- repeated page
            { 2, t + 86400, 600, 1, 100 }, { 3, t + 172800, 600, 1, 100 },
        }), {
            { title = "Pair", file = "/pair.epub", md5 = "aaa", std_pages = 300, status = "complete", omni = {
                { title = "First", share = 0.5, ranges = { { 0, 0.5 } } },
                { title = "Second", share = 0.5, ranges = { { 0.5, 1 } } },
            } },
            { md5 = "bbb", status = "complete" }, { md5 = "ccc", status = "complete" },
        }, t + 20 * 86400)
        assert.are.same({ 2, 3, 2 }, { #S.recent, S.recent[1].id, S.recent[2].id })
        local volume = Data.bookInfo(S, 1)
        assert.are.same({ "Pair", "/pair.epub", "Author", true, 2, 1, 300, 300 },
            { volume.title, volume.file, volume.author, volume.finished, volume.omni_all, volume.pct, volume.cur, volume.total })
        assert.are.same({ 1260, 3, 1, t, t + 1200 },
            { volume.dur, volume.dpages, volume.read_days, volume.first, volume.last })
        assert.are.equal(4, #Data.allBooks(S))
        assert.are.equal(2, #Data.dayBooks(S, 2026, 10, 1))
    end)

    it("uses the original length when rounded omnibus parts do not add up", function()
        local t = os.time{ year = 2026, month = 12, day = 1, hour = 12 }
        local fetch = make_fetch({ { 1, "Trilogy", "Author", 300, "abc" } }, {
            { 1, t, 600, 1, 300 }, { 1, t + 600, 600, 101, 300 }, { 1, t + 1200, 600, 201, 300 },
        })
        local parts = {}
        for i = 1, 3 do
            parts[i] = { title = "Part " .. i, share = 1 / 3, ranges = { { (i - 1) / 3, i / 3 } } }
        end
        local meta = { { title = "Trilogy", md5 = "abc", std_pages = 100, status = "complete", omni = parts } }
        local volume = Data.compute(fetch, meta, t + 3600).recent[1]
        assert.are.same({ 100, 100, 100 }, { volume.pages, volume.cur, volume.total })
    end)

    it("includes legacy daily estimates and the matching file without adding them to recent tracked books", function()
        local now = os.time{ year = 2026, month = 10, day = 16, hour = 12 }
        local meta = { { file = "/old.epub", title = "Old", authors = "Author", status = "complete" } }
        local legacy = { books = { { path = "/old.epub", start = "2026-10-15", finish = "2026-10-16",
            sec = 600, pages = 15 } } }
        local S = Data.compute(make_fetch({}, {}), meta, now, legacy)
        local week = Data.week(S, true)
        assert.are.same({ 600, 15, 2 }, { week.sec, week.pages, week.days_read })
        assert.are.same({ { id = "L1", title = "Old", author = "Author", file = "/old.epub",
            duration = 300, pages = 7.5 } }, Data.dayBooks(S, 2026, 10, 16))
        local cell = Data.calendar(S, 2026, 10, true).cells[16]
        assert.are.equal(1, cell.book_count)
        assert.are.same(Data.dayBooks(S, 2026, 10, 16)[1], cell.book)
        assert.are.equal(0, #S.recent)
        local item = Data.bookInfo(S, Data.allBooks(S)[1].id)
        assert.are.same({ "L1", 600, 15, true }, { item.id, item.dur, item.dpages, item.finished })
        assert.is_nil(Data.bookActivity(S, item.id))
    end)

    it("steps back through months across the year", function()
        assert.are.same({ 2025, 12 }, { Data.monthsBack(2026, 1, 1) })
        assert.are.same({ 2026, 3 }, { Data.monthsBack(2026, 1, -2) })
    end)
end)
