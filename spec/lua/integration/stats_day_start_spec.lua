-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Keep native SQLite definitions loaded across Busted's file isolation.
expose("statistics reading day cutoff", function()
    require("ffi/loadlib")
    local SQ3 = require("lua-ljsqlite3/init")
    local db, StatsDB, stats_plugin, originals, original_time, original_date, original_settings, now
    local sqls, store, week_settings

    local function timestamp(month, day, hour, minute)
        return original_time({
            year = month == 12 and 2025 or 2026, month = month, day = day,
            hour = hour, min = minute or 0, sec = 0,
        })
    end

    local function insert(book, page, ts, duration)
        db:exec(string.format("INSERT INTO page_stat_data VALUES (%d, %d, %d, %d, 100);",
            book, page, ts, duration))
    end

    before_each(function()
        originals = {}
        for _i, name in ipairs({ "common/data/db_stats", "common/data/db_connection", "common/core/zen_logger",
                "pluginloader", "config/preset_store", "luasettings", "datastorage" }) do
            originals[name] = { value = package.loaded[name] }
        end
        original_time, original_date, original_settings = os.time, os.date, _G.G_reader_settings
        now = timestamp(1, 1, 4, 29)
        rawset(os, "time", function(t) return t and original_time(t) or now end)
        rawset(os, "date", function(format, ts) return original_date(format, ts or now) end)
        _G.G_reader_settings = ZenSpec.memorySettings()
        stats_plugin = {
            settings = {
                is_enabled = true, calendar_use_day_time_shift = true,
                calendar_day_start_hour = 4, calendar_day_start_minute = 30,
            },
            id_curr_book = 1,
            insertDB = function() end,
        }
        db = SQ3.open(":memory:")
        db:exec(require("stats_db").SCHEMA)
        db:exec([[
            INSERT INTO book (id, title, pages, total_read_time, total_read_pages)
            VALUES (1, 'First book', 100, 100, 2), (2, 'Second book', 100, 50, 1);
        ]])
        insert(1, 1, timestamp(12, 30, 23), 10)
        insert(1, 1, timestamp(12, 31, 4, 29), 20)
        insert(1, 2, timestamp(12, 31, 4, 30), 30)
        insert(1, 2, timestamp(12, 31, 23), 40)
        insert(2, 3, timestamp(1, 1, 4, 29), 50)
        ZenSpec.replace("common/data/db_connection", {
            getStatsDbPath = function() return ":memory:" end,
            open = function()
                return {
                    exec = function(_self, sql)
                        sqls[#sqls + 1] = sql
                        return db:exec(sql)
                    end,
                    rowexec = function(_self, sql)
                        sqls[#sqls + 1] = sql
                        return db:rowexec(sql)
                    end,
                    prepare = function(_self, sql)
                        sqls[#sqls + 1] = sql
                        return db:prepare(sql)
                    end,
                    close = function() end,
                }
            end,
        })
        ZenSpec.fake("common/core/zen_logger")
        ZenSpec.replace("pluginloader", { getPluginInstance = function() return stats_plugin end })
        week_settings = {}
        ZenSpec.replace("config/preset_store", { getSettings = function() return week_settings end })
        sqls, store = {}, require("stats_db").dayStore()
        ZenSpec.unload("common/data/db_stats")
        StatsDB = require("common/data/db_stats")
    end)

    after_each(function()
        db:close()
        rawset(os, "time", original_time)
        rawset(os, "date", original_date)
        _G.G_reader_settings = original_settings
        for name, saved in pairs(originals) do package.loaded[name] = saved.value end
    end)

    it("groups after-midnight reading consistently across totals, streaks, charts, and records", function()
        local home = StatsDB.queryHomeStats({
            "today_pages", "today_duration", "week_pages", "week_duration",
            "month_pages", "month_duration", "year_pages", "year_duration", "streak",
        })
        assert.are.equal(2, home.today_pages)
        assert.are.equal(120, home.today_duration)
        assert.are.equal(150, home.week_duration)
        assert.are.equal(150, home.month_duration)
        assert.are.equal(150, home.year_duration)
        assert.are.equal(2, home.streak)
        local stats = StatsDB.queryStats()
        assert.are.equal(home.today_duration, stats.today_duration)
        assert.are.equal(home.streak, stats.streak)
        assert.are.equal(home.week_duration, stats.week_duration)
        assert.are.equal(120, stats.peak_day_duration)
        assert.are.equal("2025-12-31", os.date("%Y-%m-%d", stats.peak_day_ts))
        assert.are.equal(150, stats.peak_month_duration)
        assert.are.equal("2025-12", os.date("%Y-%m", stats.peak_month_ts))
        local series = StatsDB.queryDailySeries(7)
        assert.are.equal(7, #series)
        assert.are.same({ date = "2025-12-31", pages = 2, duration = 120, books = 2 }, series[7])
        assert.are.same({ pages_today = 2, time_today = 120 },
            StatsDB.queryBookDetails(stats_plugin, { pages_today = true, time_today = true }))

        now = timestamp(1, 1, 4, 30)
        insert(2, 4, now, 60)
        stats = StatsDB.queryStats()
        assert.are.equal(60, stats.today_duration)
        assert.are.equal(60, stats.month_duration)
        assert.are.equal(60, stats.year_duration)
        assert.are.equal(3, stats.streak)
        series = StatsDB.queryDailySeries(7)
        assert.are.same({ date = "2026-01-01", pages = 1, duration = 60, books = 1 }, series[7])
        assert.are.equal(1, stats.books_this_year)
    end)

    it("includes the exact cutoff in only the new day's popup", function()
        local begin = timestamp(12, 31, 4, 30)
        local ending = timestamp(1, 1, 4, 30)
        insert(2, 4, ending, 60)
        local books = StatsDB.queryBooksForPeriod(begin, ending)
        assert.are.equal(2, #books)
        assert.are.same({ title = "First book", pages = 1, duration = 70, book_id = 1 }, books[1])
        assert.are.same({ title = "Second book", pages = 1, duration = 50, book_id = 2 }, books[2])
        books = StatsDB.queryBooksForPeriod(ending, timestamp(1, 2, 4, 30))
        assert.are.same({ { title = "Second book", pages = 1, duration = 60, book_id = 2 } }, books)
    end)

    it("retains midnight days when the native shift switch is off", function()
        stats_plugin.settings.calendar_use_day_time_shift = false
        local stats = StatsDB.queryStats()
        assert.are.equal(50, stats.today_duration)
        assert.are.equal(50, stats.month_duration)
        assert.are.equal(50, stats.year_duration)
        assert.are.equal(3, stats.streak)
        assert.are.same({ date = "2026-01-01", pages = 1, duration = 50, books = 1 }, StatsDB.queryDailySeries(7)[7])
    end)

    -- The SQL the period queries sent, as SQLite plans it.
    local function plans(pattern)
        local out = {}
        for _i, sql in ipairs(sqls) do
            if sql:find(pattern) then
                out[#out + 1] = table.concat(db:exec("EXPLAIN QUERY PLAN " .. sql)[4], "\n")
            end
        end
        return out
    end

    it("reads periods through the start_time index instead of walking all history", function()
        db:exec("DELETE FROM page_stat_data;")
        insert(1, 1, timestamp(12, 31, 23), 40)
        assert.are.equal(40, StatsDB.queryStats({ today = true, year = true, books_year = true }).today_duration)
        assert.are.equal(40, StatsDB.queryHomeStats({ "today_duration" }).today_duration)
        assert.are.equal(40, StatsDB.queryDailySeries(7)[7].duration)
        assert.are.equal(40, StatsDB.queryBookDetails(stats_plugin, { time_today = true }).time_today)
        local found = plans("start_time >= %d+")
        assert.are.equal(5, #found)
        for _i, plan in ipairs(found) do
            assert.is_truthy(plan:find("SEARCH page_stat_data USING INDEX page_stat_data_start_time", 1, true), plan)
        end
    end)

    it("keeps the records' closed days on disk and reads only the rows since", function()
        local function records()
            sqls = {}
            local stats = StatsDB.queryStats({ peaks = true })
            return { stats.peak_day_duration, os.date("%Y-%m-%d", stats.peak_day_ts),
                stats.peak_week_duration, os.date("%Y-%m-%d", stats.peak_week_ts),
                stats.peak_month_duration, os.date("%Y-%m-%d", stats.peak_month_ts) }
        end
        local function since() return sqls[#sqls]:match("WHERE start_time >= (%d+)") end
        local dec31 = timestamp(12, 31, 4, 30)

        -- Everything is read once; the days before today are written out.
        assert.are.same({ 120, "2025-12-31", 150, "2025-12-30", 150, "2025-12-30" }, records())
        assert.is_nil(since())
        assert.are.same({ shift = 16200, upto = dec31, rows = 2, days = { ["2025-12-30"] = 30 } }, store.data.closed)
        assert.are.equal(1, store.flushes)
        records()
        assert.are.equal(tostring(dec31), since())
        assert.are.equal(1, store.flushes)

        -- A new day closes the last one.
        now = timestamp(1, 1, 4, 30)
        insert(2, 4, now, 60)
        assert.are.same({ 120, "2025-12-31", 210, "2025-12-30", 150, "2025-12-30" }, records())
        assert.are.equal(tostring(dec31), since())
        assert.are.same({ shift = 16200, upto = now, rows = 5, days = { ["2025-12-30"] = 30, ["2025-12-31"] = 120 } },
            store.data.closed)
        assert.are.equal(2, store.flushes)
        records()
        assert.are.same({ tostring(now), 2 }, { since(), store.flushes })

        -- Rows that changed behind the cache, or another day start, read everything again.
        db:exec("DELETE FROM page_stat_data WHERE start_time = " .. timestamp(12, 31, 23) .. ";")
        assert.are.same({ 80, "2025-12-31", 170, "2025-12-30", 110, "2025-12-30" }, records())
        assert.is_nil(since())
        assert.are.equal(4, store.data.closed.rows)
        stats_plugin.settings.calendar_use_day_time_shift = false
        assert.are.same({ 110, "2026-01-01", 170, "2025-12-30", 110, "2026-01-01" }, records())
        assert.is_nil(since())
        assert.are.equal(0, store.data.closed.shift)

        -- A week starting on Monday (the default is Sunday) does not split these days.
        week_settings.week_start_day = 2
        assert.are.equal(170, records()[3])
    end)

    it("finds the same records as grouping every row in SQL", function()
        db:exec("DELETE FROM page_stat_data;")
        local ts, seed = timestamp(12, 1, 0), 7
        for _i = 1, 900 do
            seed = (seed * 16807) % 2147483647
            ts = ts + 600 + seed % 50000
            insert(1 + seed % 2, 1 + seed % 30, ts, 5 + seed % 900)
        end
        now = ts
        for _i, week_start in ipairs({ 1, 2 }) do
            week_settings.week_start_day = week_start
            store.data = {}
            local expected = { db:rowexec(([[
                WITH daily AS (
                    SELECT strftime('%Y-%m-%d', start_time - 16200, 'unixepoch', 'localtime') AS day,
                           SUM(duration) AS total, MIN(start_time - 16200) AS ts
                    FROM page_stat_data GROUP BY day
                ), weekly AS (
                    SELECT SUM(total) AS total, MIN(ts) AS ts FROM daily
                    GROUP BY date(day, '-' || ((strftime('%w', day) - WEEK + 7) % 7) || ' days')
                ), monthly AS (
                    SELECT SUM(total) AS total, MIN(ts) AS ts FROM daily GROUP BY substr(day, 1, 7)
                )
                SELECT (SELECT total FROM daily ORDER BY total DESC LIMIT 1),
                       (SELECT date(ts, 'unixepoch', 'localtime') FROM daily ORDER BY total DESC LIMIT 1),
                       (SELECT total FROM weekly ORDER BY total DESC LIMIT 1),
                       (SELECT date(ts, 'unixepoch', 'localtime') FROM weekly ORDER BY total DESC LIMIT 1),
                       (SELECT total FROM monthly ORDER BY total DESC LIMIT 1),
                       (SELECT date(ts, 'unixepoch', 'localtime') FROM monthly ORDER BY total DESC LIMIT 1);
            ]]):gsub("WEEK", week_start - 1)) }
            for index = 1, 5, 2 do expected[index] = tonumber(expected[index]) end
            -- Once from every row, once from the cache.
            for _j = 1, 2 do
                local stats = StatsDB.queryStats({ peaks = true })
                assert.are.same(expected, { stats.peak_day_duration, os.date("%Y-%m-%d", stats.peak_day_ts),
                    stats.peak_week_duration, os.date("%Y-%m-%d", stats.peak_week_ts),
                    stats.peak_month_duration, os.date("%Y-%m-%d", stats.peak_month_ts) })
            end
            assert.is_true(store.data.closed.rows > 800)
        end
    end)
end)
