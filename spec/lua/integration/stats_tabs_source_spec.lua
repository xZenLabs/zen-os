-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Keep native SQLite definitions loaded across Busted's file isolation.
expose("stats tabs source", function()
    require("ffi/loadlib")
    local SQ3 = require("lua-ljsqlite3/init")
    local STUBBED = { "common/data/db_connection", "common/data/db_stats", "common/core/zen_logger", "datastorage",
        "modules/library/stats/tabs/books", "modules/library/stats/tabs/source" }
    local db, saved, shift, meta

    before_each(function()
        saved, shift, meta = {}, 0, {}
        for _i, name in ipairs(STUBBED) do saved[name] = package.loaded[name] or false end
        db = SQ3.open(":memory:")
        db:exec(require("stats_db").SCHEMA)
        ZenSpec.replace("common/data/db_connection", {
            getStatsDbPath = function() return ":memory:" end,
            open = function()
                return {
                    exec = function(_self, sql) return db:exec(sql) end,
                    prepare = function(_self, sql) return db:prepare(sql) end,
                    close = function() end,
                }
            end,
        })
        ZenSpec.replace("common/data/db_stats", { dayShift = function() return shift end })
        ZenSpec.fake("common/core/zen_logger")
        ZenSpec.replace("datastorage", { getSettingsDir = function() return "/nowhere" end })
        ZenSpec.replace("modules/library/stats/tabs/books", {
            scan = function() return meta end, estimatePages = function() end, detectOmnibus = function() end,
        })
        ZenSpec.unload("modules/library/stats/tabs/source")
    end)

    after_each(function()
        db:close()
        for _i, name in ipairs(STUBBED) do package.loaded[name] = saved[name] or nil end
    end)

    it("streams every reading row into days, months and per-day page groups", function()
        local function at(day, hour, min)
            return os.time({ year = 2026, month = 11, day = day, hour = hour, min = min or 0, sec = 0 })
        end
        db:exec("INSERT INTO book (id, title, authors, pages, md5) VALUES (1, 'Dune', 'Frank Herbert', 100, 'a'), (2, 'Emma', 'Jane Austen', 200, 'b');")
        -- id_book, page, start_time, duration, total_pages; inserted out of time order.
        for _i, row in ipairs({
            { 2, 7, at(3, 9), 300, 200 },
            { 1, 1, at(2, 21), 60, 100 }, { 1, 2, at(2, 21, 1), 120, 100 }, { 1, 2, at(2, 23, 59), 30, 100 },
            { 1, 3, at(3, 0, 0), 600, 100 }, { 1, 4, at(3, 8), 0, 100 },
        }) do
            db:exec(string.format("INSERT INTO page_stat_data VALUES (%d, %d, %d, %d, %d);", unpack(row)))
        end

        local S = assert(require("modules/library/stats/tabs/source").load({ omnibus = false }))

        assert.are.equal(1110, S.total_sec)
        assert.are.same({ sec = 210, books = { [1] = 210 } }, { sec = S.days["2026-11-02"].sec, books = S.days["2026-11-02"].books })
        assert.are.same({ [1] = 600, [2] = 300 }, S.days["2026-11-03"].books)
        -- Distinct pages a day: page 2 was read twice on the 2nd, and a row without time counts for nothing.
        assert.are.same({ 2, 2 }, { S.days["2026-11-02"].pages, S.days["2026-11-03"].pages })
        assert.are.same({ 810, 300 }, { S.by_id[1].dur, S.by_id[2].dur })
        assert.are.equal(2, S.months["2026-11"].days)
    end)

    it("counts reading before KOReader's day start for the previous day, as its calendar does", function()
        shift = 4 * 3600 + 30 * 60
        local function at(day, hour, min)
            return os.time({ year = 2026, month = 11, day = day, hour = hour, min = min or 0, sec = 0 })
        end
        db:exec("INSERT INTO book (id, title, authors, pages, md5) VALUES (1, 'Dune', 'Frank Herbert', 100, 'a'), (2, 'Omnibus', 'Various', 100, 'b');")
        for _i, row in ipairs({
            { 1, 1, at(2, 22), 600, 100 }, { 1, 2, at(3, 1), 300, 100 },
            { 1, 3, at(3, 4, 29), 30, 100 }, { 1, 4, at(3, 4, 30), 120, 100 },
            -- omnibus: page 10 is in its first work, page 70 in its second
            { 2, 10, at(3, 2), 200, 100 }, { 2, 70, at(3, 5), 400, 100 },
        }) do
            db:exec(string.format("INSERT INTO page_stat_data VALUES (%d, %d, %d, %d, %d);", unpack(row)))
        end
        meta = { { file = "/books/o.epub", md5 = "b", title = "Omnibus", status = "reading", percent = 0.8, omni = {
            { title = "Part A", share = 0.5, ranges = { { 0, 0.5 } } },
            { title = "Part B", share = 0.5, ranges = { { 0.5, 1 } } },
        } } }

        local S = assert(require("modules/library/stats/tabs/source").load())

        -- the statistics plugin's own day grouping (getReadBookByDay)
        local res = db:exec(string.format("SELECT strftime('%%Y-%%m-%%d', start_time - %d, 'unixepoch', 'localtime'), "
            .. "sum(duration) FROM page_stat GROUP BY 1", shift))
        local native, ours = {}, {}
        for i = 1, #res[1] do native[res[1][i]] = tonumber(res[2][i]) end
        for day, d in pairs(S.days) do ours[day] = d.sec end
        assert.are.same({ ["2026-11-02"] = 1130, ["2026-11-03"] = 520 }, native)
        assert.are.same(native, ours)
        -- omnibus pages follow the same day
        assert.are.same({ [1] = 3, ["2#1"] = 1 }, S.days["2026-11-02"].book_pages)
        assert.are.same({ [1] = 1, ["2#2"] = 1 }, S.days["2026-11-03"].book_pages)
    end)
end)
