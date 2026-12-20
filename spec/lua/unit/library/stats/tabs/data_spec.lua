-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

describe("stats tabs data", function()
    local Data

    before_each(function()
        -- the calendar maths needs the real clock functions; undo a stub
        -- another spec may have left behind
        for _i, name in ipairs({ "time", "date" }) do
            local fn = os[name]
            if type(fn) == "table" and type(fn.revert) == "function" then fn:revert() end
        end
        ZenSpec.unload("modules/library/stats/tabs/data")
        Data = require("modules/library/stats/tabs/data")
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

    -- Omnibus works, legacy books, title-matched records and books without statistics in one library.
    -- variant 2: the omnibus is finished and nothing is currently being read.
    local function rich_case(variant)
        local function at(m, d, h) return os.time{ year = 2026, month = m, day = d, hour = h or 20 } end
        local books = {
            { 1, "Done Book", "Author A\nAuthor Z", 100, "aaa" },
            { 2, "Current Book", "Author B", 200, "bbb" },
            { 3, "Omnibus Sammelband II", "Author C", 400, "ccc" },
            { 4, "Title Match", "Auth T", 150, "" },
            { 5, "Old Finished", "Author E", 120, "eee" },
            { 6, "Abandoned", "Author F", 50, "fff" },
        }
        local stats = {}
        local function rows(id, total, from, to, start, step)
            for p = from, to do stats[#stats + 1] = { id, start + (p - from) * step, step, p, total } end
        end
        rows(1, 100, 1, 50, at(10, 1), 60)
        rows(1, 100, 51, 100, at(10, 3), 60)
        rows(2, 200, 1, 20, at(10, 18), 60)
        rows(2, 200, 21, 40, at(10, 20, 19), 60)
        rows(3, 400, 1, 150, at(9, 10, 8), 60)
        rows(3, 400, 151, 300, at(9, 20, 8), 60)
        rows(4, 150, 1, 150, at(8, 5, 6), 90)
        rows(5, 120, 1, 60, at(9, 1), 60)
        rows(5, 120, 61, 120, at(9, 2), 60)
        rows(6, 50, 1, 20, at(7, 3), 60)
        -- zero duration rows are ignored; a repeated page counts once
        stats[#stats + 1] = { 6, at(7, 3, 22), 0, 21, 50 }
        stats[#stats + 1] = { 6, at(7, 3, 23), 60, 20, 50 }
        if variant == 2 then
            for _i, r in ipairs(stats) do if r[1] == 2 then r[2] = r[2] - 30 * 86400 end end
            stats[#stats + 1] = { 99, at(10, 19), 120, 1, 10 }
        end
        local meta = {
            { file = "/b/a.epub", md5 = "aaa", status = "complete", title = "Done Book", authors = "Author A",
              pages = 100, std_pages = 120 },
            { file = "/b/a-copy.epub", md5 = "aaa", status = "reading", title = "Copy" },
            { file = "/b/b.epub", md5 = "bbb", status = "reading", title = "Current Book", pages = 200, est_std = 210 },
            { file = "/b/c.epub", md5 = "ccc", status = variant == 2 and "complete" or "reading",
              title = "Omnibus Sammelband II", pages = 400, std_pages = 420, percent = variant == 2 and 1 or 0.75,
              omni = {
                  { title = "Novel", share = 0.5, ranges = { { 0, 0.5 } } },
                  { kind = "shorts", share = 0.5, ranges = { { 0.5, 1 } } },
              } },
            { file = "/b/t.epub", title = "title  match", authors = "auth t", status = "complete", est_pages = 160 },
            { file = "/b/e.epub", md5 = "eee", status = "complete", title = "Old Finished", pages = 120 },
            { file = "/b/old.epub", status = "complete", title = "", authors = "Author L", pages = 300 },
            { file = "/b/old2.epub", status = "complete", title = "Old Omni", pages = 200, omni = {
                { title = "First", share = 0.25, ranges = { { 0, 0.25 } } },
                { title = "Second", share = 0.75, ranges = { { 0.25, 1 } } },
            } },
            { file = "/b/n1.epub", status = "complete", title = "No stats", modified = "2026-10-05", est_pages = 50 },
            { file = "/b/n2.epub", status = "complete", title = "No stats 2", modified = "2026-03-01" },
            { file = "/b/n3.epub", status = "complete", title = "No stats 3", modified = "2025-12-01", pages = 80 },
        }
        local legacy = { books = {
            { path = "/b/old.epub", start = "2026-06-01", finish = "2026-06-05", sec = 7200, pages = 300 },
            { path = "/b/old2.epub", start = "2026-05-01", finish = "2026-05-10", sec = 3600, pages = 200 },
            { path = "/b/missing.epub", start = "2026-01-01", finish = "2026-01-02", sec = 10, pages = 1 },
            { path = "/b/n2.epub", start = "bad", finish = "2026-01-02", sec = 10, pages = 1 },
        } }
        return Data.compute(make_fetch(books, stats), meta, at(10, 20, 21), legacy, variant == 2 and 0 or 2 * 3600)
    end

    local function round(v) return v and math.floor(v * 10000 + 0.5) / 10000 end

    local function summary(S)
        local out = { finished_by_month = S.finished_by_month, reading = {}, recent = {}, books = {}, months = {},
            weekday = {} }
        for _i, k in ipairs({ "meta_count", "finished_total", "legacy_books", "legacy_count", "legacy_pages",
                "legacy_missing", "legacy_estimated", "fin_with_stats", "fin_avg_days", "fin_avg_sec", "fin_this_month",
                "fin_this_year", "total_sec", "total_pages", "pages_all", "session_count", "avg_session_sec", "first_ym",
                "full_months", "monthly_pages", "monthly_sec", "today_pages", "today_sec", "daily_pages", "daily_sec",
                "speed_all", "cur_speed", "reading_count" }) do
            out[k] = type(S[k]) == "number" and round(S[k]) or S[k]
        end
        for _i, r in ipairs(S.reading) do
            out.reading[#out.reading + 1] = { r.id, r.title, r.author, round(r.pct), r.cur, r.total }
        end
        for _i, r in ipairs(S.recent) do
            out.recent[#out.recent + 1] = { r.id, r.title, r.author, r.pages, r.dur, r.omni_k or false,
                r.omni_n or false, r.omni_name or false, r.omni_all or false }
        end
        for _i, id in ipairs({ 1, 2, "3#1", "3#2", 4, 5, 6, "L1", "L2#1", "L2#2" }) do
            local b = S.by_id[id]
            out.books[#out.books + 1] = { b.title, b.dur, round(b.dpages), b.read_days or false, b.std or false }
        end
        for k, mo in pairs(S.months) do out.months[k] = { mo.sec, round(mo.pages), mo.sessions, mo.days } end
        for i = 1, 7 do out.weekday[i] = round(S.weekday[i]) end
        out.forecast = S.forecast and { S.forecast.title, round(S.forecast.sec), S.forecast.days } or false
        out.prev = { S.prev.y, S.prev.m, round(S.prev.speed), round(S.prev.pages), S.prev.sec, round(S.prev2.speed) }
        local d = S.days["2026-06-03"]
        out.legacy_day = { d.sec, d.pages, d.legacy_pages }
        return out
    end

    local function expected_books(dpages_3_2)
        return {
            { "Done Book", 6000, 120, 2, 120 },
            { "Current Book", 2400, 42, 2, 210 },
            { "Novel", 12000, 210, 2, 210 },
            { "Short stories · Sammelband II", 6000, dpages_3_2, 1, 210 },
            { "Title Match", 13500, 157.5, 1, false },
            { "Old Finished", 7200, 126, 2, false },
            { "Abandoned", 1260, 21, 1, false },
            { "old", 7200, 300, false, 300 },
            { "First", 900, 50, false, 50 },
            { "Second", 2700, 150, false, 150 },
        }
    end

    it("splits omnibus works, spreads legacy books and lists current and recent books", function()
        assert.are.same({
            meta_count = 10, finished_total = 10, legacy_books = 3, legacy_count = 3, legacy_pages = 130,
            legacy_missing = 1, legacy_estimated = 1, fin_with_stats = 4, fin_avg_days = 2, fin_avg_sec = 9675,
            fin_this_month = 2, fin_this_year = 9, total_sec = 59160, total_pages = 1281.5, pages_all = 1411.5,
            session_count = 11, avg_session_sec = 4396.3636, first_ym = "2026-05", full_months = 5,
            monthly_pages = 223.9, monthly_sec = 10152, today_pages = 21, today_sec = 1200, daily_pages = 8.1,
            daily_sec = 420, speed_all = 0.7694, cur_speed = 0.8642, reading_count = 1,
            finished_by_month = { ["2025-12"] = 1, ["2026-03"] = 1, ["2026-05"] = 2, ["2026-06"] = 1,
                ["2026-08"] = 1, ["2026-09"] = 2, ["2026-10"] = 2 },
            reading = { { 2, "Current Book", "Author B", 0.2, 42, 210 } },
            recent = {
                { 1, "Done Book", "Author A", 120, 6000, false, false, false, false },
                { "3#1", "Novel", "Author C", 210, 12000, 1, 2, "Sammelband II", false },
            },
            books = expected_books(105),
            months = {
                ["2026-05"] = { 3600, 200, 0, 10 }, ["2026-06"] = { 7200, 300, 0, 5 },
                ["2026-07"] = { 1260, 21, 2, 1 }, ["2026-08"] = { 13500, 157.5, 1, 1 },
                ["2026-09"] = { 25200, 441, 4, 4 }, ["2026-10"] = { 8400, 162, 4, 4 },
            },
            weekday = { 0, 5.7143, 21.9231, 15.3846, 0, 3.8462, 13.0769 },
            forecast = { "Current Book", 8711.1111, 21 },
            prev = { 2026, 9, 0.9524, 441, 25200, 1.4286 },
            legacy_day = { 1440, 60, 60 },
        }, summary(rich_case(1)))
    end)

    it("lists a finished omnibus once, as the whole volume", function()
        local S = summary(rich_case(2))
        assert.are.same({
            { 1, "Done Book", "Author A", 120, 6000, false, false, false, false },
            { 3, "Omnibus Sammelband II", "Author C", 420, 18000, false, false, false, 2 },
        }, S.recent)
        assert.are.same({}, S.reading)
        assert.is_false(S.forecast)
        assert.are.same({ 11, 5, 8940, 10, 59280, 1282.55, 12, 4040, 0.8426 }, { S.finished_total, S.fin_with_stats,
            S.fin_avg_sec, S.fin_this_year, S.total_sec, S.total_pages, S.session_count, S.avg_session_sec, S.cur_speed })
        assert.are.same({ 27600, 483, 6, 5 }, S.months["2026-09"])
        assert.are.same({ 6120, 121.05, 3, 3 }, S.months["2026-10"])
        assert.are.same({ 0.1429, 4.2857, 21.9231, 15.3846, 1.5385, 3.8462, 13.0769 }, S.weekday)
        assert.are.same(expected_books(105), S.books)
    end)

    it("steps back through months across the year", function()
        assert.are.same({ 2025, 12 }, { Data.monthsBack(2026, 1, 1) })
        assert.are.same({ 2026, 3 }, { Data.monthsBack(2026, 1, -2) })
    end)
end)
