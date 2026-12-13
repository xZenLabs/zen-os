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
            { title = "Long Read", duration = 30 * 60, pages = 30 },
            { title = "Short Read", duration = 10 * 60, pages = 10 },
        }, Data.dayBooks(S, 2026, 10, 13))
        assert.are.same({}, Data.dayBooks(S, 2026, 10, 14))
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
        assert.is_true(Data.calendar(S, 2026, 11, true).cells[30].today)
        assert.are.same({ { title = "Night Book", duration = 660, pages = 11 } }, Data.dayBooks(S, 2026, 11, 30))
    end)

    it("steps back through months across the year", function()
        assert.are.same({ 2025, 12 }, { Data.monthsBack(2026, 1, 1) })
        assert.are.same({ 2026, 3 }, { Data.monthsBack(2026, 1, -2) })
    end)
end)
