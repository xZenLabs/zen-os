-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

describe("statistics database", function()
    local conn
    local row_values
    local sqls
    local flushes
    local week_settings
    local bound_values
    local scan_rows, scan_books, closed
    local original_time, original_date, original_settings, now, live_stats_plugin

    before_each(function()
        week_settings = {}
        original_time, original_date, original_settings = os.time, os.date, _G.G_reader_settings
        now = original_time({ year = 2026, month = 1, day = 1, hour = 4, min = 29, sec = 59 })
        rawset(os, "time", function(t) return t and original_time(t) or now end)
        rawset(os, "date", function(format, ts) return original_date(format, ts or now) end)
        _G.G_reader_settings = ZenSpec.memorySettings()
        live_stats_plugin = nil
        ZenSpec.replace("pluginloader", {
            getPluginInstance = function() return live_stats_plugin end,
        })
        ZenSpec.replace("config/preset_store", { getSettings = function() return week_settings end })
        row_values = { 0 }
        sqls = {}
        flushes = 0
        bound_values = nil
        -- Raw rows (id_book, page, start_time, duration, total_pages) and book rows (title,
        -- authors, series, annotations, pages) behind the single-pass readers.
        scan_rows, scan_books, closed = {}, {}, 0
        conn = {
            rowexec = function(_self, sql)
                sqls[#sqls + 1] = sql
                return unpack(row_values)
            end,
            prepare = function(_self, sql)
                sqls[#sqls + 1] = sql
                local stmt, index = {}, 0
                local since = tonumber(sql:match("FROM page_stat_data%s+WHERE start_time >= (%d+)"))
                function stmt:reset() return self end
                function stmt:bind(...)
                    bound_values = { ... }
                    return self
                end
                function stmt:step(row)
                    if sql:find("FROM book WHERE id", 1, true) then return scan_books[bound_values[1]] end
                    if not since then return row_values end
                    repeat index = index + 1 until not scan_rows[index] or scan_rows[index][3] >= since
                    for i, value in ipairs(scan_rows[index] or {}) do row[i] = value end
                    return scan_rows[index] and row
                end
                function stmt:close() closed = closed + 1 end
                return stmt
            end,
            close = function() end,
        }
        ZenSpec.replace("common/core/zen_logger", {
            new = function()
                return { warn = function() end, info = function() end, perf = function() end }
            end,
            now = os.clock,
        })
        ZenSpec.replace("common/data/db_connection", {
            getStatsDbPath = function() return "/stats.sqlite3" end,
            open = function() return conn end,
        })
        ZenSpec.unload("common/data/db_stats")
    end)

    after_each(function()
        rawset(os, "time", original_time)
        rawset(os, "date", original_date)
        _G.G_reader_settings = original_settings
        ZenSpec.unload("common/data/db_stats")
    end)

    -- The latest query for raw rows.
    local function scan_sql()
        for index = #sqls, 1, -1 do
            if sqls[index]:find("ORDER BY start_time", 1, true) then return sqls[index] end
        end
    end

    it("uses live Statistics settings, falls back to saved settings, and respects the switch", function()
        local StatsDB = require("common/data/db_stats")
        assert.are.equal(0, StatsDB.dayShift())
        G_reader_settings:saveSetting("statistics", {
            calendar_use_day_time_shift = true,
            calendar_day_start_hour = 4,
            calendar_day_start_minute = 30,
        })
        assert.are.equal(16200, StatsDB.dayShift())
        live_stats_plugin = { settings = { calendar_use_day_time_shift = false, calendar_day_start_hour = 6 } }
        assert.are.equal(0, StatsDB.dayShift())
        live_stats_plugin.settings.calendar_use_day_time_shift = true
        assert.are.equal(21600, StatsDB.dayShift())
        live_stats_plugin.settings.calendar_day_start_minute = 10
        assert.are.equal(22200, StatsDB.dayShift())
    end)

    it("keeps all goal periods in the previous reading day until the cutoff", function()
        G_reader_settings:saveSetting("statistics", {
            calendar_use_day_time_shift = true,
            calendar_day_start_hour = 4,
            calendar_day_start_minute = 30,
        })
        local StatsDB = require("common/data/db_stats")
        local function at(year, month, day)
            return original_time({ year = year, month = month, day = day, hour = 4, min = 30, sec = 0 })
        end
        -- A page read at the start of each period, and one at the coming cutoff.
        scan_books = { [1] = { "Dune", "Frank Herbert", "N/A", 0, 300 } }
        for page, ts in ipairs({ at(2025, 1, 1), at(2025, 12, 1), at(2025, 12, 28), at(2025, 12, 31), at(2026, 1, 1) }) do
            scan_rows[page] = { 1, page, ts, 60, 300 }
        end
        local fields = { "today_pages", "week_pages", "month_pages", "year_pages" }
        local function pages()
            local stats = StatsDB.queryHomeStats(fields)
            return { stats.today_pages, stats.week_pages, stats.month_pages, stats.year_pages }
        end
        assert.are.same({ 2, 3, 4, 5 }, pages())
        assert.is_truthy(scan_sql():find("start_time >= " .. at(2025, 1, 1), 1, true))
        now = now + 1
        assert.are.same({ 1, 3, 1, 1 }, pages())
        assert.is_truthy(scan_sql():find("start_time >= " .. at(2025, 12, 28), 1, true))
    end)

    it("uses the cutoff for both Sunday and Monday week starts", function()
        G_reader_settings:saveSetting("statistics", {
            calendar_use_day_time_shift = true, calendar_day_start_hour = 4,
        })
        local StatsDB = require("common/data/db_stats")
        for _i, case in ipairs({ { 1, 30, 23 }, { 2, 31, 24 } }) do
            week_settings.week_start_day = case[1]
            now = original_time({ year = 2026, month = 8, day = case[2], hour = 3 })
            sqls = {}
            StatsDB.queryHomeStats({ "week_pages" })
            local expected = original_time({ year = 2026, month = 8, day = case[3], hour = 4 })
            assert.is_truthy(scan_sql():find("start_time >= " .. expected, 1, true))
        end
    end)

    it("builds one query containing only the requested book details", function()
        local StatsDB = require("common/data/db_stats")
        local stats_plugin = {
            settings = { is_enabled = true },
            id_curr_book = 42,
            insertDB = function() flushes = flushes + 1 end,
        }

        row_values = { 7260, 12, 1800 }
        local all = StatsDB.queryBookDetails(stats_plugin, {
            read_time = true,
            time_remaining = true,
            pages_today = true,
            time_today = true,
        })

        assert.are.equal(1, flushes)
        assert.are.equal(1, #sqls)
        assert.is_truthy(sqls[1]:find("book_stats AS", 1, true))
        assert.is_truthy(sqls[1]:find("today_stats AS", 1, true))
        assert.are.same({ read_time = 7260, pages_today = 12, time_today = 1800 }, all)

        row_values = { 9 }
        local daily_pages = StatsDB.queryBookDetails(stats_plugin, {
            time_remaining = true,
            pages_today = true,
        })

        assert.are.equal(2, flushes)
        assert.are.equal(2, #sqls)
        assert.is_nil(sqls[2]:find("book_stats AS", 1, true))
        assert.is_nil(sqls[2]:find("sum(duration) AS duration", 1, true))
        assert.are.same({ pages_today = 9 }, daily_pages)
    end)

    it("loads path-based average and total reading times together", function()
        local StatsDB = require("common/data/db_stats")
        row_values = { 10, 600, 900, 200 }

        local average, pages, read_time = StatsDB.queryBookAveragePageTime(
            "/books/test.epub", "book-hash")

        assert.are.equal(60, average)
        assert.are.equal(200, pages)
        assert.are.equal(900, read_time)
        assert.are.equal("book-hash", bound_values[1])
        assert.are.equal("book-hash", bound_values[3])
    end)

    it("starts weeks on the selected day across month and year boundaries", function()
        local StatsDB = require("common/data/db_stats")
        for _i, case in ipairs({
            { 2026, 8, 31, 2, 2026, 8, 30, 2026, 8, 31 },
            { 2026, 8, 30, 1, 2026, 8, 30, 2026, 8, 24 },
            { 2026, 1, 1, 5, 2025, 12, 28, 2025, 12, 29 },
            { 2026, 3, 9, 2, 2026, 3, 8, 2026, 3, 9 },
        }) do
            for day = 1, 2 do
                week_settings.week_start_day = day == 2 and 2 or nil
                local offset = day == 1 and 4 or 7
                local expected = os.time({
                    year = case[offset + 1], month = case[offset + 2], day = case[offset + 3],
                    hour = 0, min = 0, sec = 0,
                })
                assert.are.equal(expected, StatsDB.weekStart({
                    year = case[1], month = case[2], day = case[3], wday = case[4],
                }))
            end
        end
    end)

    it("excludes CBZ and CBR book hashes from goal totals", function()
        local cbz_hash = string.rep("a", 32)
        local cbr_hash = string.rep("b", 32)
        ZenSpec.replace("readhistory", {
            hist = {
                { file = "/books/comic.CBZ", time = 1 },
                { file = "/books/archive.cbr", time = 2 },
                { file = "/books/novel.epub", time = 3 },
            },
            reload = function() end,
        })
        ZenSpec.replace("docsettings", {
            findSidecarFile = function(_self, file) return file .. ".sdr" end,
            openSettingsFile = function(file)
                return { data = { partial_md5_checksum =
                    file:find("comic", 1, true) and cbz_hash or cbr_hash } }
            end,
        })

        scan_books = { [1] = { "Dune", "Frank Herbert", "N/A", 0, 300 } }
        for page = 1, 4 do scan_rows[page] = { 1, page, now, 60, 300 } end
        local stats = require("common/data/db_stats").queryHomeStats({
            today_pages = true,
            today_duration = true,
        }, true)

        assert.are.equal(4, stats.today_pages)
        assert.are.equal(240, stats.today_duration)
        assert.is_truthy(scan_sql():find("lower(md5) IN", 1, true))
        assert.is_truthy(scan_sql():find("'" .. cbz_hash .. "'", 1, true))
        assert.is_truthy(scan_sql():find("'" .. cbr_hash .. "'", 1, true))
    end)
    it("sums the year's reading time from the raw table without flushing", function()
        local StatsDB = require("common/data/db_stats")
        live_stats_plugin = { insertDB = function() flushes = flushes + 1 end }
        row_values = { 5400 }
        assert.are.equal(5400, StatsDB.queryYearDuration())
        local jan1 = original_time({ year = 2026, month = 1, day = 1, hour = 0, min = 0, sec = 0 })
        assert.are.same({ "SELECT sum(duration) FROM page_stat_data WHERE start_time >= " .. jan1 .. ";" }, sqls)
        assert.are.equal(0, flushes)
        -- An empty year sums to NULL; a missing database reads as no time.
        row_values = {}
        assert.are.equal(0, StatsDB.queryYearDuration())
        package.loaded["common/data/db_connection"].open = function() return nil, "missing" end
        assert.are.equal(0, StatsDB.queryYearDuration())
    end)

    it("aggregates the calendar-year recap in one pass over the year's rows", function()
        local StatsDB = require("common/data/db_stats")
        local function at(month, day, hour)
            return original_time({ year = 2026, month = month, day = day, hour = hour, min = 0, sec = 0 })
        end
        -- id_book, page, start_time, duration, total_pages
        scan_rows = {
            { 1, 1, at(1, 3, 21), 600, 300 },
            { 1, 2, at(1, 3, 22), 600, 300 },
            { 1, 2, at(1, 4, 21), 1200, 300 }, -- a page read again counts once a day and once a year
            { 2, 5, at(1, 4, 22), 300, 90 },
            { 1, 3, at(1, 6, 21), 300, 300 },
            { 2, 6, at(2, 1, 22), 2400, 45 },  -- read at half today's page count: pages 11 and 12
            { 3, 1, at(2, 1, 22), 100, 10 },   -- no such book: only its hour sees it
            { 2, 7, at(2, 2, 5), 50, 0 },      -- no page count to rescale from: likewise
        }
        scan_books = {
            [1] = { "Dune", "Frank Herbert\nBrian Herbert", "Dune #1", 12, 300 },
            [2] = { "Emma", "Jane Austen", "N/A", 0, 90 },
        }
        ZenSpec.replace("common/data/db_bookinfo", { addCacheInfo = function(top_books)
            top_books[1].keywords, top_books[2].keywords = "Science Fiction\n Classics\nClassics ", "Classics"
        end })

        local data = StatsDB.queryWrapped()

        local jan1 = original_time({ year = 2026, month = 1, day = 1, hour = 0, min = 0, sec = 0 })
        assert.are.equal(2, #sqls)
        assert.is_truthy(sqls[2]:find("FROM page_stat_data%s+WHERE start_time >= " .. jan1 .. "%s+ORDER BY start_time"))
        assert.are.equal(2, closed)
        assert.are.equal(2026, data.year)
        assert.are.same({ 6, 5400, 2 }, { data.pages, data.duration, data.books })
        assert.are.same({
            { id = 1, title = "Dune", authors = "Frank Herbert\nBrian Herbert", series = "Dune #1", annotations = 12,
                duration = 2700, pages = 3, keywords = "Science Fiction\n Classics\nClassics " },
            { id = 2, title = "Emma", authors = "Jane Austen", series = "N/A", annotations = 0,
                duration = 2700, pages = 3, keywords = "Classics" },
        }, data.top_books)
        assert.are.equal(data.top_books[1], data.most_annotated)
        assert.are.same({ "Brian Herbert", "Frank Herbert", "Jane Austen" },
            { data.authors[1].name, data.authors[2].name, data.authors[3].name })
        assert.are.same({ 2700, 1 }, { data.authors[1].duration, data.authors[1].books })
        assert.are.same({ { name = "Dune", duration = 2700, books = 1 } }, data.series)
        assert.are.same({
            { name = "Classics", duration = 5400, books = 2 }, { name = "Science Fiction", duration = 2700, books = 1 },
        }, data.genres)
        assert.are.same({
            { date = "2026-01-03", pages = 2, duration = 1200, books = { [1] = 1200 } },
            { date = "2026-01-04", pages = 2, duration = 1500, books = { [1] = 1200, [2] = 300 } },
            { date = "2026-01-06", pages = 1, duration = 300, books = { [1] = 300 } },
            { date = "2026-02-01", pages = 2, duration = 2400, books = { [2] = 2400 } },
        }, data.days)
        assert.are.same({ 4, 2, "2026-01-03", "2026-01-04" },
            { data.reading_days, data.longest_streak, data.streak_start, data.streak_end })
        assert.are.equal("2026-02-01", data.best_day.date)
        assert.are.equal("2026-01-03", data.best_pages_day.date)
        assert.are.same({ month = "2026-01", pages = 5, duration = 3000 }, data.best_month)
        assert.are.same({ [5] = 50, [21] = 2100, [22] = 3400 }, data.hours)
        assert.are.same({ [21] = { [1] = 2100 }, [22] = { [1] = 600, [2] = 2700 } }, data.hour_books)
    end)
end)
