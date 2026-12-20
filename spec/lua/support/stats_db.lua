-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- For specs that run common/data/db_stats against a real SQLite database.
local M = {}

-- KOReader's statistics schema, with the page_stat view the readers have to agree with.
M.SCHEMA = [[
    CREATE TABLE book (id integer PRIMARY KEY autoincrement, title text, authors text, notes integer,
        last_open integer, highlights integer, pages integer, series text, language text, md5 text,
        total_read_time integer, total_read_pages integer);
    CREATE TABLE page_stat_data (id_book integer, page integer NOT NULL DEFAULT 0,
        start_time integer NOT NULL DEFAULT 0, duration integer NOT NULL DEFAULT 0,
        total_pages integer NOT NULL DEFAULT 0, UNIQUE (id_book, page, start_time));
    CREATE INDEX page_stat_data_start_time ON page_stat_data(start_time);
    CREATE TABLE numbers (number INTEGER PRIMARY KEY);
    WITH RECURSIVE counter AS (SELECT 1 as N UNION ALL SELECT N + 1 FROM counter WHERE N < 1000)
        INSERT INTO numbers SELECT N AS number FROM counter;
    CREATE VIEW page_stat AS
        SELECT id_book, first_page + idx - 1 AS page, start_time, duration / (last_page - first_page + 1) AS duration
        FROM (
            SELECT id_book, page, total_pages, pages, start_time, duration,
                ((page - 1) * pages) / total_pages + 1 AS first_page,
                max(((page - 1) * pages) / total_pages + 1, (page * pages) / total_pages) AS last_page,
                idx
            FROM page_stat_data
            JOIN book ON book.id = id_book
            JOIN (SELECT number as idx FROM numbers) AS N ON idx <= (last_page - first_page + 1)
        );
]]

-- In-memory stand-in for the settings file behind the records' day cache.
function M.dayStore()
    local store = { data = {}, flushes = 0 }
    function store:readSetting(key) return self.data[key] end
    function store:saveSetting(key, value) self.data[key] = value end
    function store:flush() self.flushes = self.flushes + 1 end
    ZenSpec.replace("datastorage", { getDataDir = function() return "/data" end })
    ZenSpec.replace("luasettings", { open = function(_self, path)
        assert(path == "/data/cache/zen-stats-days.lua", path)
        return store
    end })
    return store
end

return M
