-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Keep native SQLite definitions loaded across Busted's file isolation.
expose("Reading Wrapped statistics", function()
    require("ffi/loadlib")
    local SQ3 = require("lua-ljsqlite3/init")
    local db, StatsDB, originals, original_time, original_date, original_settings
    local SHIFT = 4 * 3600 + 30 * 60

    -- { current pages, pages when read }: unchanged, grown, shrunk, unknown, emptied, and
    -- grown past the 1000 rows the view can spread one page over. Book 5 has no row.
    local BOOKS = {
        [1] = { 300, 300 }, [2] = { 520, 400 }, [3] = { 250, 400 }, [4] = { "NULL", 300 },
        [6] = { 0, 300 }, [7] = { 400, 400 }, [8] = { 90000, 40 },
    }

    before_each(function()
        originals = {}
        for _i, name in ipairs({ "common/data/db_stats", "common/data/db_connection", "common/core/zen_logger",
                "common/data/db_bookinfo", "pluginloader", "config/preset_store" }) do
            originals[name] = { value = package.loaded[name] }
        end
        original_time, original_date, original_settings = os.time, os.date, _G.G_reader_settings
        local now = original_time({ year = 2026, month = 12, day = 4, hour = 12, min = 0, sec = 0 })
        rawset(os, "time", function(t) return t and original_time(t) or now end)
        rawset(os, "date", function(format, ts) return original_date(format, ts or now) end)
        _G.G_reader_settings = ZenSpec.memorySettings()
        db = SQ3.open(":memory:")
        db:exec(require("stats_db").SCHEMA)
        for id, pages in pairs(BOOKS) do
            db:exec(string.format("INSERT INTO book (id, title, authors, series, highlights, notes, pages) "
                .. "VALUES (%d, 'Book %d', 'Author', 'N/A', %d, 1, %s);", id, id, id, pages[1]))
        end
        -- A row every 37 minutes from late last year, so every hour of every night is
        -- hit, daylight saving changes included; pages repeat within and across days.
        local ts = original_time({ year = 2025, month = 12, day = 20, hour = 0, min = 0, sec = 0 })
        local seed, values = 1, {}
        while ts < now do
            seed = (seed * 16807) % 2147483647
            local id = 1 + seed % 8
            local total = (BOOKS[id] or { 0, 300 })[2]
            if id == 7 and seed % 5 == 0 then total = 0 end
            values[#values + 1] = string.format("(%d, %d, %d, %d, %d)", id, 1 + seed % 40, ts, 5 + seed % 300, total)
            if #values == 400 then
                db:exec("INSERT INTO page_stat_data VALUES " .. table.concat(values, ",") .. ";")
                values = {}
            end
            ts = ts + 37 * 60
        end
        db:exec("INSERT INTO page_stat_data VALUES " .. table.concat(values, ",") .. ";")
        ZenSpec.replace("common/data/db_connection", {
            getStatsDbPath = function() return ":memory:" end,
            -- No exec: the recap must not fall back to querying the view.
            open = function()
                return { prepare = function(_self, sql) return db:prepare(sql) end, close = function() end }
            end,
        })
        ZenSpec.replace("common/core/zen_logger", {
            new = function() return { warn = function(...) error(table.concat({ ... }, " ")) end, perf = function() end } end,
            now = os.clock,
        })
        ZenSpec.replace("common/data/db_bookinfo", { addCacheInfo = function() end })
        ZenSpec.replace("pluginloader", { getPluginInstance = function()
            return { settings = { calendar_use_day_time_shift = true, calendar_day_start_hour = 4, calendar_day_start_minute = 30 } }
        end })
        ZenSpec.replace("config/preset_store", { getSettings = function() return {} end })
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

    -- Rows of a query as arrays of numbers and strings.
    local function rows(sql, ...)
        local result, out = db:exec(string.format(sql, ...)), {}
        for index = 1, result and #result[1] or 0 do
            local row = {}
            for column = 1, #result do
                local value = result[column][index]
                row[column] = type(value) == "cdata" and tonumber(value) or value
            end
            out[index] = row
        end
        return out
    end

    -- { [key] = { [book id] = seconds } } from (key, id_book, seconds) rows.
    local function by_book(list)
        local out = {}
        for _i, row in ipairs(list) do
            out[row[1]] = out[row[1]] or {}
            out[row[1]][row[2]] = row[3]
        end
        return out
    end

    it("matches the page_stat view for every total, book, day and hour", function()
        local year_start = original_time({ year = 2026, month = 1, day = 1, hour = 0, min = 0, sec = 0 }) + SHIFT
        local data = StatsDB.queryWrapped()

        local books = rows([[
            SELECT b.id, sum(p.duration) AS duration, count(DISTINCT p.page)
            FROM page_stat AS p JOIN book AS b ON b.id = p.id_book
            WHERE p.start_time >= %d GROUP BY b.id ORDER BY duration DESC, b.title;]], year_start)
        local pages, duration, read = 0, 0, {}
        for index, row in ipairs(books) do
            pages, duration = pages + row[3], duration + row[2]
            read[index] = { data.top_books[index].id, data.top_books[index].duration, data.top_books[index].pages }
        end
        assert.are.same(books, read)
        -- Books 4 and 5 never reach the view; the spread-out book 8 is capped by it.
        assert.are.equal(6, #books)
        assert.are.same({ #books, pages, duration, 2026 }, { data.books, data.pages, data.duration, data.year })
        assert.are.same({ 9, "Book 8" }, { data.most_annotated.annotations, data.most_annotated.title })

        local days = rows([[
            SELECT dates, count(*), sum(sum_duration) FROM (
                SELECT id_book, page, strftime('%%Y-%%m-%%d', start_time - %d, 'unixepoch', 'localtime') AS dates,
                       sum(duration) AS sum_duration
                FROM page_stat WHERE start_time >= %d GROUP BY id_book, page, dates
            ) GROUP BY dates ORDER BY dates;]], SHIFT, year_start)
        local day_books = by_book(rows([[
            SELECT strftime('%%Y-%%m-%%d', start_time - %d, 'unixepoch', 'localtime') AS dates, id_book, sum(duration)
            FROM page_stat WHERE start_time >= %d GROUP BY dates, id_book;]], SHIFT, year_start))
        assert.is_true(#days > 300)
        assert.are.equal(#days, #data.days)
        for index, row in ipairs(days) do
            assert.are.same({ date = row[1], pages = row[2], duration = row[3], books = day_books[row[1]] }, data.days[index])
        end
        assert.are.same({ "2026-01-01", data.days[#data.days].date, #days },
            { data.streak_start, data.streak_end, data.longest_streak })

        local hours = {}
        for _i, row in ipairs(rows([[
            SELECT CAST(strftime('%%H', start_time, 'unixepoch', 'localtime') AS INTEGER) AS hour, sum(duration)
            FROM page_stat_data WHERE start_time >= %d GROUP BY hour;]], year_start)) do
            hours[row[1]] = row[2]
        end
        assert.are.same(hours, data.hours)
        assert.are.same(by_book(rows([[
            SELECT CAST(strftime('%%H', start_time, 'unixepoch', 'localtime') AS INTEGER) AS hour, id_book, sum(duration)
            FROM page_stat WHERE start_time >= %d GROUP BY hour, id_book;]], year_start)), data.hour_books)
    end)
end)
