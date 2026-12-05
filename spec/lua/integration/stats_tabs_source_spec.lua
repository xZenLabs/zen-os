-- Keep native SQLite definitions loaded across Busted's file isolation.
expose("stats tabs source", function()
    require("ffi/loadlib")
    local SQ3 = require("lua-ljsqlite3/init")
    local STUBBED = { "common/db_connection", "common/db_stats", "common/zen_logger", "datastorage",
        "modules/filebrowser/patches/stats_tabs/books", "modules/filebrowser/patches/stats_tabs/source" }
    local db, saved

    before_each(function()
        saved = {}
        for _i, name in ipairs(STUBBED) do saved[name] = package.loaded[name] or false end
        db = SQ3.open(":memory:")
        db:exec(require("stats_db").SCHEMA)
        ZenSpec.replace("common/db_connection", {
            getStatsDbPath = function() return ":memory:" end,
            open = function()
                return {
                    exec = function(_self, sql) return db:exec(sql) end,
                    prepare = function(_self, sql) return db:prepare(sql) end,
                    close = function() end,
                }
            end,
        })
        ZenSpec.replace("common/db_stats", {})
        ZenSpec.replace("common/zen_logger", { new = function() return { warn = function() end } end })
        ZenSpec.replace("datastorage", { getSettingsDir = function() return "/nowhere" end })
        ZenSpec.replace("modules/filebrowser/patches/stats_tabs/books", {
            scan = function() return {} end, estimatePages = function() end, detectOmnibus = function() end,
        })
        ZenSpec.unload("modules/filebrowser/patches/stats_tabs/source")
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

        local S = assert(require("modules/filebrowser/patches/stats_tabs/source").load({ omnibus = false }))

        assert.are.equal(1110, S.total_sec)
        assert.are.same({ sec = 210, books = { [1] = 210 } }, { sec = S.days["2026-11-02"].sec, books = S.days["2026-11-02"].books })
        assert.are.same({ [1] = 600, [2] = 300 }, S.days["2026-11-03"].books)
        -- Distinct pages a day: page 2 was read twice on the 2nd, and a row without time counts for nothing.
        assert.are.same({ 2, 2 }, { S.days["2026-11-02"].pages, S.days["2026-11-03"].pages })
        assert.are.same({ 810, 300 }, { S.by_id[1].dur, S.by_id[2].dur })
        assert.are.equal(2, S.months["2026-11"].days)
    end)
end)
