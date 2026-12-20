-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Compares the combined period scan and probe-based streak against the previous queries.
expose("statistics period and streak equivalence", function()
    require("ffi/loadlib")
    local SQ3 = require("lua-ljsqlite3/init")
    local db, StatsDB, stats_settings, original_time, original_date, original_settings, now, seed

    local OLD_PERIOD_SQL = [[
        SELECT count(*), sum(sum_duration)
        FROM (
            SELECT sum(duration) AS sum_duration
            FROM page_stat
            WHERE start_time >= %d%s
            GROUP BY id_book, page
        );
    ]]

    local OLD_SERIES_SQL = [[
        SELECT dates, count(*), sum(sum_duration), count(DISTINCT id_book)
        FROM (
            SELECT id_book, page, strftime('%%Y-%%m-%%d', start_time - %d, 'unixepoch', 'localtime') AS dates,
                   sum(duration) AS sum_duration
            FROM page_stat WHERE start_time >= %d GROUP BY id_book, page, dates
        )
        GROUP BY dates;
    ]]

    local function rand(n)
        seed = (seed * 1103515245 + 12345) % 2147483648
        return seed % n
    end

    local function insert(book, page, ts, duration, total_pages)
        db:exec(string.format("INSERT OR IGNORE INTO page_stat_data VALUES (%d, %d, %d, %d, %d);",
            book, page, ts, duration, total_pages or 100))
    end

    local function day_ts(offset, hour)
        local t = original_date("*t", now)
        return original_time({ year = t.year, month = t.month, day = t.day - offset, hour = hour or 12 })
    end

    local function old_streak(shift)
        local result = db:exec(string.format([[
            SELECT DISTINCT strftime('%%Y-%%m-%%d', start_time - %d, 'unixepoch', 'localtime') AS day
            FROM page_stat_data WHERE duration > 0 ORDER BY day DESC;
        ]], shift))
        local days = result and result.day or {}
        local now_ts = now - shift
        local today_t = original_date("*t", now_ts)
        local today = original_date("%Y-%m-%d", now_ts)
        local yesterday = original_date("%Y-%m-%d", original_time({
            year = today_t.year, month = today_t.month, day = today_t.day - 1, hour = 12 }))
        if days[1] ~= today and days[1] ~= yesterday then return 0 end
        local streak, expected = 0, days[1]
        for i = 1, #days do
            if days[i] ~= expected then break end
            streak = streak + 1
            local y, mo, d = expected:match("(%d+)-(%d+)-(%d+)")
            expected = original_date("%Y-%m-%d", original_time({
                year = tonumber(y), month = tonumber(mo), day = tonumber(d), hour = 12 }) - 86400)
        end
        return streak
    end

    local STUBBED = { "common/data/db_connection", "common/core/zen_logger", "pluginloader", "config/preset_store",
        "luasettings", "datastorage", "readhistory", "docsettings" }
    local MD5 = { string.rep("a", 32), string.rep("b", 32), string.rep("c", 32) }
    local saved_modules

    before_each(function()
        seed = 42
        original_time, original_date, original_settings = os.time, os.date, _G.G_reader_settings
        now = original_time({ year = 2026, month = 3, day = 9, hour = 3, min = 15 })
        rawset(os, "time", function(t) return t and original_time(t) or now end)
        rawset(os, "date", function(format, ts) return original_date(format, ts or now) end)
        _G.G_reader_settings = ZenSpec.memorySettings()
        stats_settings = { is_enabled = true }
        db = SQ3.open(":memory:")
        db:exec(require("stats_db").SCHEMA)
        db:exec(string.format([[
            INSERT INTO book (id, title, md5, pages) VALUES (1, 'Up', '%s', 250), (2, 'Down', '%s', 40), (3, 'Same', '%s', 100);
        ]], MD5[1], MD5[2], MD5[3]))
        saved_modules = {}
        for _i, name in ipairs(STUBBED) do saved_modules[name] = package.loaded[name] end
        ZenSpec.replace("common/data/db_connection", {
            getStatsDbPath = function() return ":memory:" end,
            open = function()
                return {
                    exec = function(_self, sql) return db:exec(sql) end,
                    rowexec = function(_self, sql) return db:rowexec(sql) end,
                    prepare = function(_self, sql) return db:prepare(sql) end,
                    close = function() end,
                }
            end,
        })
        ZenSpec.fake("common/core/zen_logger")
        ZenSpec.replace("pluginloader", { getPluginInstance = function() return { settings = stats_settings } end })
        ZenSpec.replace("config/preset_store", { getSettings = function() return { week_start_day = 2 } end })
        require("stats_db").dayStore()
        ZenSpec.unload("common/data/db_stats")
        StatsDB = require("common/data/db_stats")
    end)

    after_each(function()
        db:close()
        rawset(os, "time", original_time)
        rawset(os, "date", original_date)
        _G.G_reader_settings = original_settings
        ZenSpec.unload("common/data/db_stats")
        -- Restore real modules so stubs don't leak into later specs.
        for _i, name in ipairs(STUBBED) do package.loaded[name] = saved_modules[name] end
    end)

    local function seed_history(days)
        for offset = 0, days do
            if rand(5) ~= 0 then
                for _j = 1, 1 + rand(6) do
                    local book = 1 + rand(3)
                    insert(book, 1 + rand(100), day_ts(offset, rand(24)) + rand(3600),
                        rand(4) == 0 and 0 or rand(300), 100)
                end
            end
        end
    end

    local function old_periods(filter)
        local starts = {}
        local shift = StatsDB.dayShift()
        local t = original_date("*t", now - shift)
        starts.today = original_time({ year = t.year, month = t.month, day = t.day, hour = 0 }) + shift
        starts.week = StatsDB.weekStart(t) + shift
        starts.month = original_time({ year = t.year, month = t.month, day = 1, hour = 0 }) + shift
        starts.year = original_time({ year = t.year, month = 1, day = 1, hour = 0 }) + shift
        local out = {}
        for name, start in pairs(starts) do
            local pages, duration = db:rowexec(string.format(OLD_PERIOD_SQL, start, filter or ""))
            out[name .. "_pages"] = tonumber(pages) or 0
            out[name .. "_duration"] = tonumber(duration) or 0
        end
        return out
    end

    local FIELDS = { "today_pages", "today_duration", "week_pages", "week_duration",
        "month_pages", "month_duration", "year_pages", "year_duration", "streak" }

    for _i, shift_on in ipairs({ false, true }) do
        it("matches separate rescaled period scans and the day walk (shift " .. tostring(shift_on) .. ")", function()
            stats_settings.calendar_use_day_time_shift = shift_on
            stats_settings.calendar_day_start_hour = 4
            seed_history(120)
            local home = StatsDB.queryHomeStats(FIELDS)
            local expected = old_periods()
            expected.streak = old_streak(StatsDB.dayShift())
            assert.is_true(expected.year_pages > expected.month_pages and expected.week_pages > 0)
            for _k, field in ipairs(FIELDS) do
                assert.are.equal(expected[field], home[field], field)
            end
            local stats = StatsDB.queryStats()
            for _k, field in ipairs(FIELDS) do
                assert.are.equal(expected[field], stats[field], field)
            end
        end)
    end

    it("matches the rescaled period scans without comic books", function()
        seed_history(120)
        ZenSpec.replace("readhistory", { hist = { { file = "/books/up.cbz", time = 1 } }, reload = function() end })
        ZenSpec.replace("docsettings", {
            findSidecarFile = function(_self, file) return file .. ".sdr" end,
            openSettingsFile = function() return { data = { partial_md5_checksum = MD5[1] } } end,
        })
        local home = StatsDB.queryHomeStats(FIELDS, true)
        local expected = old_periods(" AND id_book != 1")
        assert.is_true(expected.year_pages > 0 and expected.year_pages < old_periods().year_pages)
        for _k, field in ipairs(FIELDS) do
            if field ~= "streak" then assert.are.equal(expected[field], home[field], field) end
        end
    end)

    for _i, shift_on in ipairs({ false, true }) do
        it("matches the rescaled daily series (shift " .. tostring(shift_on) .. ")", function()
            stats_settings.calendar_use_day_time_shift = shift_on
            stats_settings.calendar_day_start_hour = 4
            seed_history(120)
            local series = StatsDB.queryDailySeries(90)
            local old = db:exec(string.format(OLD_SERIES_SQL, StatsDB.dayShift(), day_ts(100)))
            local expected, read = {}, 0
            for index = 1, #old[1] do
                expected[old[1][index]] = { pages = tonumber(old[2][index]), duration = tonumber(old[3][index]),
                    books = tonumber(old[4][index]) }
            end
            assert.are.equal(90, #series)
            for _k, row in ipairs(series) do
                local day = expected[row.date] or { pages = 0, duration = 0, books = 0 }
                assert.are.same({ date = row.date, pages = day.pages, duration = day.duration, books = day.books }, row)
                read = read + row.books
            end
            assert.is_true(read > 90)
        end)
    end

    it("takes any whole number of series days up to 371, else 14", function()
        for days, expected in pairs({ [1] = 1, [7] = 7, [90] = 90, [371] = 371, [0] = 14, [372] = 14, [2.5] = 14 }) do
            assert.are.equal(expected, #StatsDB.queryDailySeries(days), tostring(days))
        end
        assert.are.equal(14, #StatsDB.queryDailySeries("x"))
        assert.are.equal(14, #StatsDB.queryDailySeries())
        local one = StatsDB.queryDailySeries(1)
        assert.are.equal(original_date("%Y-%m-%d", now), one[1].date)
    end)

    it("leaves comic books out of the daily series on request", function()
        insert(1, 1, day_ts(2), 100)
        insert(2, 1, day_ts(2), 40)
        insert(1, 2, day_ts(0), 30)
        ZenSpec.replace("readhistory", { hist = { { file = "/books/up.cbz", time = 1 } }, reload = function() end })
        ZenSpec.replace("docsettings", {
            findSidecarFile = function(_self, file) return file .. ".sdr" end,
            openSettingsFile = function() return { data = { partial_md5_checksum = MD5[1] } } end,
        })
        local all, without = StatsDB.queryDailySeries(3), StatsDB.queryDailySeries(3, true)
        assert.are.same({ 140, 0, 30 }, { all[1].duration, all[2].duration, all[3].duration })
        assert.are.same({ 40, 0, 0 }, { without[1].duration, without[2].duration, without[3].duration })
    end)

    local OLD_HOURS_SQL = [[
        SELECT h, count(*), sum(d) FROM (
            SELECT CAST(strftime('%%H', start_time, 'unixepoch', 'localtime') AS INTEGER) AS h, sum(duration) AS d
            FROM page_stat WHERE start_time >= %d AND start_time < %d GROUP BY id_book, page, h
        ) GROUP BY h;
    ]]

    for _i, shift_on in ipairs({ false, true }) do
        it("matches the rescaled hourly view of the reading day (shift " .. tostring(shift_on) .. ")", function()
            stats_settings.calendar_use_day_time_shift = shift_on
            stats_settings.calendar_day_start_hour = 4
            local shift = StatsDB.dayShift()
            local t = original_date("*t", now - shift)
            local start = original_time({ year = t.year, month = t.month, day = t.day, hour = 0 }) + shift
            local stop = original_time({ year = t.year, month = t.month, day = t.day + 1, hour = 0 }) + shift
            insert(2, 1, day_ts(0, 1), 60)
            insert(2, 1, day_ts(0, 1) + 600, 60) -- the same page in the same hour counts once
            insert(3, 5, day_ts(0, 2) + 60, 90)
            insert(3, 6, day_ts(1, 23), 30) -- yesterday evening: today's only with the shift
            insert(3, 7, start - 60, 45) -- just before the reading day starts
            insert(3, 8, stop - 60, 15)
            insert(3, 9, stop + 60, 20) -- the next reading day
            local old = db:exec(string.format(OLD_HOURS_SQL, start, stop)) or { {}, {}, {} }
            local expected = {}
            for index = 1, #old[1] do
                expected[tonumber(old[1][index])] = { pages = tonumber(old[2][index]), duration = tonumber(old[3][index]) }
            end
            local buckets = StatsDB.queryHourlyToday()
            assert.are.equal(24, #buckets)
            -- 2026-03-08 is a DST change in some zones: the day starts at the shifted wall-clock hour.
            assert.are.equal(original_date("*t", start).hour, buckets[1].hour)
            local total = 0
            for index, bucket in ipairs(buckets) do
                assert.are.equal((buckets[1].hour + index - 1) % 24, bucket.hour)
                local hour = expected[bucket.hour] or { pages = 0, duration = 0 }
                assert.are.same({ hour = bucket.hour, pages = hour.pages, duration = hour.duration }, bucket)
                total = total + bucket.duration
                if bucket.hour == 1 then assert.are.same({ hour = 1, pages = 1, duration = 120 }, bucket) end
            end
            assert.are.equal(shift_on and 120 + 90 + 30 + 15 or 120 + 90 + 15, total)
        end)
    end

    it("finds the longest run of reading days, broken by an empty day", function()
        local function rows(spec)
            local out = {}
            for index = 1, #spec do
                out[index] = { date = string.format("2026-02-%02d", index), pages = 0,
                    duration = spec:sub(index, index) == "x" and 60 or 0 }
            end
            return out
        end
        assert.are.same({ 0 }, { StatsDB.longestStreak({}) })
        assert.are.same({ 3, "2026-02-05", "2026-02-07" }, { StatsDB.longestStreak(rows("xx..xxx.xx")) })
        assert.are.same({ 2, "2026-02-01", "2026-02-02" }, { StatsDB.longestStreak(rows("xx.xx")) })
        -- Gaps between the dates themselves break it too.
        assert.are.same({ 1, "2026-02-01", "2026-02-01" }, { StatsDB.longestStreak({
            { date = "2026-02-01", pages = 1 }, { date = "2026-02-03", pages = 1 } }) })
        assert.are.same({ 2, "2026-02-28", "2026-03-01" }, { StatsDB.longestStreak({
            { date = "2026-02-28", pages = 1 }, { date = "2026-03-01", pages = 1 } }) })
    end)

    it("matches streak edge cases", function()
        local function check(label)
            assert.are.equal(old_streak(0), StatsDB.queryHomeStats({ "streak" }).streak, label)
        end
        check("empty")
        for offset = 1, 30 do insert(1, offset, day_ts(offset), 60) end
        check("through yesterday")
        assert.are.equal(30, StatsDB.queryHomeStats({ "streak" }).streak)
        insert(1, 99, day_ts(0, 1), 60)
        check("today")
        insert(2, 1, day_ts(40), 0)
        insert(2, 2, day_ts(31), 0)
        check("zero-duration day")
        db:exec("DELETE FROM page_stat_data WHERE page = 15;")
        check("gap")
        insert(3, 1, day_ts(-2), 60)
        check("future row")
        assert.are.equal(0, StatsDB.queryHomeStats({ "streak" }).streak)
    end)

    it("queries only the requested parts", function()
        seed_history(20)
        local stats = StatsDB.queryStats({ today = true })
        assert.are.equal(old_periods().today_pages, stats.today_pages)
        assert.are.equal(0, stats.year_pages)
        assert.are.equal(0, stats.streak)
        assert.are.equal(0, stats.peak_day_duration)
    end)
end)
