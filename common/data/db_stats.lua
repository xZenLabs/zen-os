-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Queries KOReader's statistics.sqlite3 database.
-- Returns aggregated reading stats without touching library status,
-- which is handled by db_library.lua.

local logger = require("common/core/zen_logger").new("db_stats")
local now = require("common/core/zen_logger").now
local DBConn = require("common/data/db_connection")

---@class ZenDbStats
local StatsDB = {}

local FLUSH_MIN_INTERVAL_S = 10
local last_flush_at = 0
local STREAK_MAX_DAYS = 36600
local comic_md5_cache = {}

local function comic_hash(file, ok_docsettings, DocSettings, ok_util, util)
    local hash
    if ok_docsettings and DocSettings then
        local ok_hash, sidecar_hash = pcall(function()
            local sidecar = DocSettings:findSidecarFile(file)
            local settings = sidecar and DocSettings.openSettingsFile(sidecar)
            return settings and settings.data.partial_md5_checksum
        end)
        if ok_hash then hash = sidecar_hash end
    end
    if not hash and ok_util and util and type(util.partialMD5) == "function" then
        local ok_hash, computed = pcall(util.partialMD5, file)
        if ok_hash then hash = computed end
    end
    if type(hash) == "string" and #hash == 32 and hash:match("^%x+$") then
        return hash:lower()
    end
    return false
end

local function comic_filter_sql()
    -- ponytail: stats has no paths; persist a format index if cleared history must stay filterable.
    local ok_history, ReadHistory = pcall(require, "readhistory")
    local ok_docsettings, DocSettings = pcall(require, "docsettings")
    local ok_util, util = pcall(require, "util")
    if not ok_history or not ReadHistory then return "" end

    if type(ReadHistory.reload) == "function" then
        pcall(ReadHistory.reload, ReadHistory, false)
    end
    local hashes, live = {}, {}
    for _i, entry in ipairs(ReadHistory.hist or {}) do
        local file = entry and entry.file
        if type(file) == "string" and file:lower():match("%.cb[rz]$") then
            live[file] = true
            -- History time changes on every open; misses are cached too (false).
            local cached = comic_md5_cache[file]
            if not cached or cached.time ~= entry.time then
                cached = { time = entry.time,
                    hash = comic_hash(file, ok_docsettings, DocSettings, ok_util, util) }
                comic_md5_cache[file] = cached
            end
            if cached.hash then hashes[cached.hash] = true end
        end
    end
    for file in pairs(comic_md5_cache) do
        if not live[file] then comic_md5_cache[file] = nil end
    end

    local quoted = {}
    for hash in pairs(hashes) do quoted[#quoted + 1] = "'" .. hash .. "'" end
    if #quoted == 0 then return "" end
    table.sort(quoted)
    return " AND id_book NOT IN (SELECT id FROM book WHERE lower(md5) IN ("
        .. table.concat(quoted, ",") .. "))"
end

local function get_stats_plugin()
    local ok_loader, PluginLoader = pcall(require, "pluginloader")
    if not ok_loader or not PluginLoader or type(PluginLoader.getPluginInstance) ~= "function" then
        return nil
    end
    local stats_plugin = PluginLoader:getPluginInstance("statistics")
    if type(stats_plugin) ~= "table" then return nil end
    return stats_plugin
end

---@param stats_plugin? table
---@return number
function StatsDB.dayShift(stats_plugin)
    stats_plugin = stats_plugin or get_stats_plugin()
    local settings = stats_plugin and stats_plugin.settings
        or G_reader_settings:readSetting("statistics") or {}
    if not settings.calendar_use_day_time_shift then return 0 end
    return (tonumber(settings.calendar_day_start_hour) or 0) * 3600
        + (tonumber(settings.calendar_day_start_minute) or 0) * 60
end

local function flush_pending_stats()
    local now_ts = os.time()
    if now_ts - last_flush_at < FLUSH_MIN_INTERVAL_S then return end
    last_flush_at = now_ts
    local stats_plugin = get_stats_plugin()
    if not stats_plugin or type(stats_plugin.insertDB) ~= "function" then return end
    if type(stats_plugin.isEnabled) == "function" and not stats_plugin:isEnabled() then return end
    pcall(stats_plugin.insertDB, stats_plugin)
end
-- The statistics plugin buffers the running session; views that read the
-- database directly call this first (rate limited).
StatsDB.flushPendingStats = flush_pending_stats

---@param now_t? string|osdate
---@return integer
---@return integer
function StatsDB.weekStart(now_t)
    now_t = now_t or os.date("*t")
    local settings = require("config/preset_store").getSettings("stats")
    local start_day = settings.week_start_day == 2 and 2 or 1
    return os.time({
        year = now_t.year, month = now_t.month,
        day = now_t.day - (now_t.wday - start_day) % 7,
        hour = 0, min = 0, sec = 0,
    }), start_day
end

local function period_starts(stats_plugin)
    local shift = StatsDB.dayShift(stats_plugin)
    local now_t = os.date("*t", os.time() - shift)
    local week_start, week_start_day = StatsDB.weekStart(now_t)
    local start_today = os.time({
        year = now_t.year, month = now_t.month, day = now_t.day,
        hour = 0, min = 0, sec = 0,
    })
    return {
        shift = shift,
        start_today = start_today + shift,
        period_begin = week_start + shift,
        week_start_day = week_start_day,
        start_month = os.time({
            year = now_t.year, month = now_t.month, day = 1,
            hour = 0, min = 0, sec = 0,
        }) + shift,
        start_year = os.time({
            year = now_t.year, month = 1, day = 1,
            hour = 0, min = 0, sec = 0,
        }) + shift,
    }
end

local PERIODS = {
    { name = "today", start = "start_today" },
    { name = "week", start = "period_begin" },
    { name = "month", start = "start_month" },
    { name = "year", start = "start_year" },
}

-- Raw rows since a time, in time order, straight off the start_time index. REAL casts
-- hand LuaJIT plain numbers instead of a boxed int64 per value.
local SQL_ROWS = [[
    SELECT CAST(id_book AS REAL), CAST(page AS REAL), CAST(start_time AS REAL),
           CAST(duration AS REAL), CAST(total_pages AS REAL)
    FROM page_stat_data
    WHERE start_time >= %d%s
    ORDER BY start_time;
]]

local SQL_BOOK = [[
    SELECT title, authors, series, COALESCE(highlights, 0) + COALESCE(notes, 0), pages
    FROM book WHERE id = ?;
]]

local VIEW_MAX_SPREAD = 1000 -- rows in the statistics `numbers` table
local BOOK_KEY = 2 ^ 22      -- above any page number: (book, page) as one table key

-- SQLite integer division truncates toward zero.
local function idiv(a, b)
    local q = a / b
    return q < 0 and math.ceil(q) or math.floor(q)
end

-- Steps the raw rows since a time, rescaling each to its book's current page count as the
-- page_stat view does, without the view's cost: a row covers `spread` pages from `first`
-- and gives each an equal share of its time. on_page(book, first, spread, seconds, ts)
-- gets the rows the view keeps, on_row(ts, duration) every row first. filter is extra
-- SQL for the WHERE clause. Returns the row count.
local function scan_pages(conn, since, filter, on_page, on_row)
    local books, rows = {}, 0
    local book_stmt = conn:prepare(SQL_BOOK)
    local stmt = conn:prepare(string.format(SQL_ROWS, since, filter or ""))
    local row = {}
    while stmt:step(row) do
        rows = rows + 1
        local id, page, ts, duration, total = row[1], row[2], row[3], row[4], row[5]
        if on_row then on_row(ts, duration) end
        local book = books[id]
        if book == nil then
            local found = book_stmt:reset():bind(id):step()
            book = found and found[5] ~= nil and {
                id = id, title = tostring(found[1] or ""), authors = tostring(found[2] or ""),
                series = tostring(found[3] or ""), annotations = tonumber(found[4]) or 0,
                doc_pages = tonumber(found[5]),
            } or false
            books[id] = book
        end
        if book and total ~= 0 then
            local first = idiv((page - 1) * book.doc_pages, total) + 1
            local span = math.max(first, idiv(page * book.doc_pages, total)) - first + 1
            on_page(book, first, math.min(span, VIEW_MAX_SPREAD),
                idiv(duration, span) * math.min(span, VIEW_MAX_SPREAD), ts)
        end
    end
    stmt:close()
    book_stmt:close()
    return rows
end

-- Reading days from rows in time order: a day is followed by its end time instead of
-- formatting a date per row. Returns the days, ascending, each { date, pages, duration,
-- books = { [book id] = seconds } }, and the on_page callback that fills them.
local function day_tracker(shift)
    local days, day, seen, day_end = {}, nil, nil, -math.huge
    return days, function(book, first, spread, seconds, ts)
        if ts >= day_end then
            local t = os.date("*t", ts - shift)
            day = { date = string.format("%04d-%02d-%02d", t.year, t.month, t.day), pages = 0, duration = 0, books = {} }
            day_end = os.time({ year = t.year, month = t.month, day = t.day + 1, hour = 0 }) + shift
            seen = {}
            days[#days + 1] = day
        end
        local base = book.id * BOOK_KEY
        for p = base + first, base + first + spread - 1 do
            if not seen[p] then seen[p], day.pages = true, day.pages + 1 end
        end
        day.duration = day.duration + seconds
        day.books[book.id] = (day.books[book.id] or 0) + seconds
    end
end

-- Nested periods share one pass over the rows since the earliest start: a page counts
-- for each period its latest reading falls in.
local function query_period_stats(conn, starts, fields, book_filter, stats)
    local periods, min_start = {}, nil
    for _i, period in ipairs(PERIODS) do
        local name = period.name
        if fields[name .. "_pages"] or fields[name .. "_duration"] then
            local start = starts[period.start]
            min_start = math.min(min_start or start, start)
            periods[#periods + 1] = { name = name, start = start, pages = 0, duration = 0 }
        end
    end
    if not min_start then return end
    local latest = {}
    scan_pages(conn, min_start, book_filter, function(book, first, spread, seconds, ts)
        local base = book.id * BOOK_KEY
        for p = base + first, base + first + spread - 1 do latest[p] = ts end
        for i = 1, #periods do
            if ts >= periods[i].start then periods[i].duration = periods[i].duration + seconds end
        end
    end)
    for _key, ts in pairs(latest) do
        for i = 1, #periods do
            if ts >= periods[i].start then periods[i].pages = periods[i].pages + 1 end
        end
    end
    for _i, period in ipairs(periods) do
        if fields[period.name .. "_pages"] then stats[period.name .. "_pages"] = period.pages end
        if fields[period.name .. "_duration"] then stats[period.name .. "_duration"] = period.duration end
    end
end

-- Walks back one reading day at a time with indexed probes on page_stat_data(start_time).
-- (page_stat rescaling cannot zero a row with duration > 0, so the raw table suffices.)
local function query_streak(conn, starts)
    local t = os.date("*t", os.time() - starts.shift)
    local function day_start(offset)
        return os.time({
            year = t.year, month = t.month, day = t.day - offset,
            hour = 0, min = 0, sec = 0,
        }) + starts.shift
    end
    local function has_reading(from, to)
        local sql = "SELECT 1 FROM page_stat_data WHERE start_time >= " .. string.format("%d", from)
            .. (to and string.format(" AND start_time < %d", to) or "")
            .. " AND duration > 0 LIMIT 1;"
        return conn:rowexec(sql) ~= nil
    end
    local ok, streak = pcall(function()
        -- Future-dated rows (clock skew) make the latest day neither today nor yesterday.
        if has_reading(day_start(-1)) then return 0 end
        local offset = has_reading(day_start(0)) and 0
            or has_reading(day_start(1), day_start(0)) and 1
        if not offset then return 0 end
        local count = 0
        local upper = day_start(offset - 1)
        while count < STREAK_MAX_DAYS do
            local lower = day_start(offset + count)
            if not has_reading(lower, upper) then break end
            count = count + 1
            upper = lower
        end
        return count
    end)
    if not ok then
        logger.warn("streak query error:", streak)
        return 0
    end
    return streak
end

local function field_set(fields)
    local set = {}
    if type(fields) == "table" then
        for key, value in pairs(fields) do
            if type(key) == "string" and value == true then
                set[key] = true
            elseif type(value) == "string" then
                set[value] = true
            end
        end
    end
    if next(set) == nil then
        set.today_pages = true
        set.today_duration = true
        set.week_pages = true
        set.week_duration = true
        set.streak = true
    end
    return set
end

---@param path string
---@param md5? string
---@return number?
---@return number?
---@return number?
function StatsDB.queryBookAveragePageTime(path, md5)
    if type(md5) ~= "string" or md5 == "" then
        local ok_util, util = pcall(require, "util")
        if not ok_util or not util or type(util.partialMD5) ~= "function" then return nil end
        local ok_md5, computed_md5 = pcall(util.partialMD5, path)
        if not ok_md5 then return nil end
        md5 = computed_md5
    end
    if type(md5) ~= "string" or md5 == "" then return nil end

    flush_pending_stats()

    local db_path = DBConn.getStatsDbPath()
    local conn, err = DBConn.open(db_path)
    if not conn then
        logger.warn("cannot open DB:", err)
        return nil
    end

    local settings = G_reader_settings:readSetting("statistics")
    local max_sec = type(settings) == "table" and tonumber(settings.max_sec) or 120
    local stmt
    local ok, result = pcall(function()
        stmt = conn:prepare([[
            SELECT count(*), sum(page_duration), sum(read_duration), (
                SELECT pages FROM book
                WHERE md5 = ?
                ORDER BY last_open DESC
                LIMIT 1
            )
            FROM (
                SELECT min(sum(duration), ?) AS page_duration,
                       sum(duration) AS read_duration
                FROM page_stat
                WHERE id_book = (
                    SELECT id FROM book
                    WHERE md5 = ?
                    ORDER BY last_open DESC
                    LIMIT 1
                )
                GROUP BY page
            );
        ]])
        return stmt:reset():bind(md5, max_sec, md5):step()
    end)
    if stmt then stmt:close() end
    conn:close()

    if not ok then
        logger.warn("book timing query failed:", result)
        return nil
    end
    local pages = result and tonumber(result[1]) or 0
    local duration = result and tonumber(result[2]) or 0
    local read_time = result and tonumber(result[3]) or nil
    local total_pages = result and tonumber(result[4]) or nil
    if pages <= 0 or duration <= 0 then return nil, total_pages, read_time end
    return duration / pages, total_pages, read_time
end

---@param stats_plugin table?
---@param fields table<string, boolean>?
---@return table<string, number>?
function StatsDB.queryBookDetails(stats_plugin, fields)
    fields = type(fields) == "table" and fields or {}
    local needs_stats = fields.read_time == true or fields.time_remaining == true
        or fields.pages_today == true or fields.time_today == true
    if not needs_stats then return {} end
    if type(stats_plugin) ~= "table" or type(stats_plugin.insertDB) ~= "function"
            or not (stats_plugin.settings and stats_plugin.settings.is_enabled) then
        return nil
    end
    local book_id = tonumber(stats_plugin.id_curr_book)
    if not book_id or book_id < 1 or book_id >= math.huge
            or book_id ~= math.floor(book_id) then
        return nil
    end
    local ok_flush, flush_err = pcall(stats_plugin.insertDB, stats_plugin)
    if not ok_flush then
        logger.warn("book stats flush failed:", flush_err)
        return nil
    end

    local ctes, columns, keys = {}, {}, {}
    if fields.read_time == true then
        ctes[#ctes + 1] = string.format([[
            book_stats AS (
                SELECT sum(duration) AS read_time
                FROM page_stat
                WHERE id_book = %d
            )
        ]], book_id)
        columns[#columns + 1] = "COALESCE((SELECT read_time FROM book_stats), 0)"
        keys[#keys + 1] = "read_time"
    end
    if fields.pages_today == true or fields.time_today == true then
        local value_sql = fields.time_today == true
            and "sum(duration) AS duration" or "1 AS duration"
        -- "+" keeps the planner on the start_time index instead of grouping all history.
        ctes[#ctes + 1] = string.format([[
            today_stats AS (
                SELECT %s
                FROM page_stat
                WHERE start_time >= %d
                GROUP BY +id_book, page
            )
        ]], value_sql, period_starts(stats_plugin).start_today)
        if fields.pages_today == true then
            columns[#columns + 1] = "(SELECT count(*) FROM today_stats)"
            keys[#keys + 1] = "pages_today"
        end
        if fields.time_today == true then
            columns[#columns + 1] = "COALESCE((SELECT sum(duration) FROM today_stats), 0)"
            keys[#keys + 1] = "time_today"
        end
    end
    if #columns == 0 then return {} end

    local conn, err = DBConn.open(DBConn.getStatsDbPath())
    if not conn then
        logger.warn("cannot open DB:", err)
        return nil
    end
    local values
    local ok_query, query_err = pcall(function()
        values = { conn:rowexec("WITH " .. table.concat(ctes, ",\n")
            .. "\nSELECT " .. table.concat(columns, ",\n") .. ";") }
    end)
    conn:close()
    if not ok_query then
        logger.warn("book details query failed:", query_err)
        return nil
    end

    local result = {}
    for i, key in ipairs(keys) do
        result[key] = tonumber(values[i]) or 0
    end
    return result
end

-- Total time, total pages, book count, average time over books with recorded time.
local SQL_LIFETIME = [[
    SELECT
        COALESCE(SUM(total_read_time), 0),
        COALESCE(SUM(total_read_pages), 0),
        COUNT(*),
        COALESCE(AVG(CASE WHEN total_read_time > 0
                         THEN total_read_time END), 0)
    FROM book;
]]

---@param fields? table
---@param exclude_cbz_cbr? boolean
---@return table<string, number>
function StatsDB.queryHomeStats(fields, exclude_cbz_cbr)
    local stats = {
        today_pages = 0,
        today_duration = 0,
        week_pages = 0,
        week_duration = 0,
        month_pages = 0,
        month_duration = 0,
        year_pages = 0,
        year_duration = 0,
        streak = 0,
    }
    local requested = field_set(fields)

    flush_pending_stats()

    local db_path = DBConn.getStatsDbPath()
    local conn, err = DBConn.open(db_path)
    if not conn then
        logger.warn("cannot open DB:", err)
        return stats
    end

    local starts = period_starts()
    local book_filter = exclude_cbz_cbr == true and comic_filter_sql() or ""
    local ok, query_err = pcall(function()
        query_period_stats(conn, starts, requested, book_filter, stats)
        if requested.streak then
            stats.streak = query_streak(conn, starts)
        end
        if requested.lifetime_pages or requested.lifetime_duration then
            local seconds, pages = conn:rowexec(SQL_LIFETIME)
            stats.lifetime_duration, stats.lifetime_pages = tonumber(seconds) or 0, tonumber(pages) or 0
        end
    end)
    if not ok then
        logger.warn("home query failed:", query_err)
    end

    conn:close()
    return stats
end

-- Seconds and rows per reading day; durations only, so no view.
local SQL_DAYS = [[
    SELECT strftime('%%Y-%%m-%%d', start_time - %d, 'unixepoch', 'localtime') AS day,
           sum(duration), count(*)
    FROM page_stat_data %s GROUP BY day;
]]

local days_store -- LuaSettings; false when it cannot be opened

-- Seconds per reading day ("YYYY-MM-DD") over all history, as two maps: days before
-- today and the rest. The first is kept on disk with the number of rows behind it, so
-- only rows since it was written are read; a row count that no longer adds up (sync,
-- deleted statistics) or another day start rebuilds it from every row.
local function daily_totals(conn, starts)
    if days_store == nil then
        local ok, store = pcall(function()
            return require("luasettings"):open(require("datastorage"):getDataDir() .. "/cache/zen-stats-days.lua")
        end)
        days_store = ok and store or false
    end
    local closed = days_store and days_store:readSetting("closed")
    if type(closed) ~= "table" or type(closed.days) ~= "table" or closed.shift ~= starts.shift
            or not (tonumber(closed.rows) and tonumber(closed.upto) and closed.upto <= starts.start_today) then
        closed = nil
    end
    local total = tonumber((conn:rowexec("SELECT count(*) FROM page_stat_data;"))) or 0
    local result, rows
    local function read(since)
        result = conn:exec(string.format(SQL_DAYS, starts.shift,
            since and string.format("WHERE start_time >= %d", since) or "")) or { {}, {}, {} }
        rows = closed and closed.rows or 0
        for index = 1, #result[2] do rows = rows + tonumber(result[3][index]) end
    end
    if closed then read(closed.upto) end
    if rows ~= total then
        closed = nil
        read()
    end
    closed = closed or { rows = 0, days = {} }
    local today = os.date("%Y-%m-%d", starts.start_today - starts.shift)
    local open, moved = {}, false
    for index = 1, #result[2] do
        local date, seconds = result[1][index] or "", tonumber(result[2][index])
        if date < today then
            closed.days[date] = (closed.days[date] or 0) + seconds
            closed.rows, moved = closed.rows + tonumber(result[3][index]), true
        else
            open[date] = seconds
        end
    end
    -- At most one write a day.
    if moved and days_store then
        closed.shift, closed.upto = starts.shift, starts.start_today
        days_store:saveSetting("closed", closed)
        pcall(days_store.flush, days_store)
    end
    return closed.days, open
end

-- Days since 1970-01-01, a Thursday.
local function day_number(y, m, d)
    if m <= 2 then y, m = y - 1, m + 12 end
    return 365 * y + math.floor(y / 4) - math.floor(y / 100) + math.floor(y / 400)
        + math.floor((153 * (m - 3) + 2) / 5) + d - 719469
end

-- Personal records: the best day, week and month, each with a timestamp on its first
-- reading day for the date label. Ties go to the earliest.
local function query_peaks(conn, starts, stats)
    local by_day, by_week, by_month = {}, {}, {}
    local function add(groups, key, date, parts, seconds)
        local group = groups[key]
        if not group then
            group = { date = date, parts = parts, seconds = 0 }
            groups[key] = group
        elseif date < group.date then
            group.date, group.parts = date, parts
        end
        group.seconds = group.seconds + seconds
    end
    for _i, days in ipairs({ daily_totals(conn, starts) }) do
        for date, seconds in pairs(days) do
            local y, m, d = date:match("^(%d+)-(%d+)-(%d+)$")
            if y then
                local parts = { year = tonumber(y), month = tonumber(m), day = tonumber(d), hour = 12 }
                local n = day_number(parts.year, parts.month, parts.day)
                add(by_day, date, date, parts, seconds)
                add(by_week, n - (n + 5 - starts.week_start_day) % 7, date, parts, seconds)
                add(by_month, date:sub(1, 7), date, parts, seconds)
            end
        end
    end
    for name, groups in pairs({ day = by_day, week = by_week, month = by_month }) do
        local best
        for _k, group in pairs(groups) do
            if not best or group.seconds > best.seconds
                    or (group.seconds == best.seconds and group.date < best.date) then
                best = group
            end
        end
        if best then
            stats["peak_" .. name .. "_duration"] = best.seconds
            stats["peak_" .. name .. "_ts"] = os.time(best.parts)
        end
    end
end

local ALL_PARTS = {
    today = true, week = true, month = true, year = true,
    streak = true, lifetime = true, peaks = true, books_year = true,
}

-- parts: set of today/week/month/year/streak/lifetime/peaks/books_year; nil = all.
---@param parts? table<string, boolean>
---@return table<string, number>
function StatsDB.queryStats(parts)
    parts = type(parts) == "table" and parts or ALL_PARTS
    local stats = {
        today_pages         = 0,
        today_duration      = 0,
        week_pages          = 0,
        week_duration       = 0,
        month_pages         = 0,
        month_duration      = 0,
        year_pages          = 0,
        year_duration       = 0,
        streak              = 0,
        -- lifetime aggregates (from book table)
        lifetime_read_time  = 0,
        lifetime_pages      = 0,
        books_read          = 0,
        avg_time_per_book   = 0,
        -- personal records (peak durations + representative timestamps for date labels)
        peak_day_duration   = 0,
        peak_day_ts         = nil,
        peak_week_duration  = 0,
        peak_week_ts        = nil,
        peak_month_duration = 0,
        peak_month_ts       = nil,
        -- distinct books with any session this year
        books_this_year     = 0,
    }

    flush_pending_stats()

    local db_path = DBConn.getStatsDbPath()
    local conn, err = DBConn.open(db_path)
    if not conn then
        logger.warn("cannot open DB:", err)
        return stats
    end

    local ok, query_err = pcall(function()
        local starts = period_starts()

        local fields = {}
        for _i, period in ipairs(PERIODS) do
            if parts[period.name] then
                fields[period.name .. "_pages"] = true
                fields[period.name .. "_duration"] = true
            end
        end
        local ok_periods, period_err = pcall(query_period_stats, conn, starts, fields, "", stats)
        if not ok_periods then logger.warn("period query error:", period_err) end

        if parts.streak then stats.streak = query_streak(conn, starts) end

        if parts.lifetime then
            local ok_lt, lt1, lt2, lt3, lt4 = pcall(conn.rowexec, conn, SQL_LIFETIME)
            if ok_lt then
                stats.lifetime_read_time = tonumber(lt1) or 0
                stats.lifetime_pages     = tonumber(lt2) or 0
                stats.books_read         = tonumber(lt3) or 0
                stats.avg_time_per_book  = math.floor(tonumber(lt4) or 0)
            else
                logger.warn("lifetime query error:", lt1)
            end
        end

        if parts.peaks then
            local ok_pk, peak_err = pcall(query_peaks, conn, starts, stats)
            if not ok_pk then logger.warn("peaks query error:", peak_err) end
        end

        if parts.books_year then
            -- "+" keeps the planner on the start_time index instead of all history.
            local ok_by, by_v = pcall(conn.rowexec, conn, string.format(
                "SELECT count(DISTINCT +id_book) FROM page_stat_data WHERE start_time >= %d;",
                starts.start_year))
            stats.books_this_year = ok_by and (tonumber(by_v) or 0) or 0
        end

        logger.info("today=", stats.today_pages, "week=", stats.week_pages,
            "month=", stats.month_pages, "year=", stats.year_pages, "streak=", stats.streak)
    end)

    if not ok then
        logger.warn("query failed:", query_err)
    end

    conn:close()
    return stats
end

StatsDB.SERIES_MAX_DAYS = 371 -- 53 weeks: a year graph's columns

-- A whole number of days, 1..SERIES_MAX_DAYS, else 14.
local function valid_series_days(days)
    days = tonumber(days)
    if days and days >= 1 and days <= StatsDB.SERIES_MAX_DAYS and days == math.floor(days) then
        return days
    end
    return 14
end

---@param days? number
---@param exclude_cbz_cbr? boolean
---@return { date: string, pages: number, duration: number, books: integer }[]
function StatsDB.queryDailySeries(days, exclude_cbz_cbr)
    days = valid_series_days(days)
    local shift = StatsDB.dayShift()
    local today_t = os.date("*t", os.time() - shift)
    local start_time
    local series = {}
    local by_date = {}

    for offset = days - 1, 0, -1 do
        local day_ts = os.time({
            year = today_t.year, month = today_t.month, day = today_t.day - offset,
            hour = 0, min = 0, sec = 0,
        })
        start_time = start_time or day_ts + shift
        local date = os.date("%Y-%m-%d", day_ts)
        local row = { date = date, pages = 0, duration = 0, books = 0 }
        series[#series + 1] = row
        by_date[date] = row
    end

    flush_pending_stats()

    local db_path = DBConn.getStatsDbPath()
    local conn, err = DBConn.open(db_path)
    if not conn then
        logger.warn("cannot open DB:", err)
        return series
    end

    local ok, query_err = pcall(function()
        local read, add_day = day_tracker(shift)
        scan_pages(conn, start_time, exclude_cbz_cbr == true and comic_filter_sql() or nil, add_day)
        for _i, day in ipairs(read) do
            local row = by_date[day.date]
            if row then
                row.pages, row.duration = day.pages, day.duration
                for _id in pairs(day.books) do row.books = row.books + 1 end
            end
        end
    end)
    if not ok then
        logger.warn("daily series query failed:", query_err)
    end

    conn:close()
    return series
end

-- The current reading day per clock hour: 24 buckets in time order, the first at the hour the
-- day starts (0 without a day shift). A page counts once per hour it was read in.
---@param exclude_cbz_cbr? boolean
---@return { hour: integer, pages: integer, duration: number }[]
function StatsDB.queryHourlyToday(exclude_cbz_cbr)
    local starts = period_starts()
    local first_hour = os.date("*t", starts.start_today).hour
    local now_t = os.date("*t", os.time() - starts.shift)
    local day_end = os.time({ year = now_t.year, month = now_t.month, day = now_t.day + 1, hour = 0 }) + starts.shift
    local buckets = {}
    for i = 1, 24 do buckets[i] = { hour = (first_hour + i - 1) % 24, pages = 0, duration = 0 } end

    flush_pending_stats()

    local conn, err = DBConn.open(DBConn.getStatsDbPath())
    if not conn then
        logger.warn("cannot open DB:", err)
        return buckets
    end

    local ok, query_err = pcall(function()
        -- Rows come in time order: an hour is followed by its end instead of a date per row.
        local bucket, seen, hour_end = buckets[1], {}, -math.huge
        scan_pages(conn, starts.start_today, exclude_cbz_cbr == true and comic_filter_sql() or nil,
            function(book, first, spread, seconds, ts)
                if ts >= day_end then return end
                if ts >= hour_end then
                    local t = os.date("*t", ts)
                    bucket, seen = buckets[(t.hour - first_hour) % 24 + 1], {}
                    hour_end = ts - t.min * 60 - t.sec + 3600
                end
                local base = book.id * BOOK_KEY
                for p = base + first, base + first + spread - 1 do
                    if not seen[p] then seen[p], bucket.pages = true, bucket.pages + 1 end
                end
                bucket.duration = bucket.duration + seconds
            end)
    end)
    if not ok then
        logger.warn("hourly query failed:", query_err)
    end

    conn:close()
    return buckets
end

---@param period_begin number
---@param period_end? number
---@return { title: string, pages: number, duration: number, book_id: number? }[]
function StatsDB.queryBooksForPeriod(period_begin, period_end)
    period_begin = tonumber(period_begin) or 0
    period_end = tonumber(period_end) or period_begin

    flush_pending_stats()

    local db_path = DBConn.getStatsDbPath()
    local conn, err = DBConn.open(db_path)
    if not conn then
        logger.warn("cannot open DB:", err)
        return {}
    end

    local books = {}
    local ok, query_err = pcall(function()
        local sql = [[
            SELECT book_tbl.title AS title,
                   count(DISTINCT page_stat_tbl.page) AS pages,
                   sum(page_stat_tbl.duration) AS duration,
                   book_tbl.id AS book_id
            FROM page_stat AS page_stat_tbl, book AS book_tbl
            WHERE page_stat_tbl.id_book = book_tbl.id
              AND page_stat_tbl.start_time >= %d AND page_stat_tbl.start_time < %d
            GROUP BY book_tbl.id
            ORDER BY duration DESC, title;
        ]]
        local result = conn:exec(string.format(sql, period_begin, period_end))
        if not (result and result.title) then return end
        for i = 1, #result.title do
            books[#books + 1] = {
                title = tostring(result.title[i] or ""),
                pages = tonumber(result.pages and result.pages[i] or result[2] and result[2][i]) or 0,
                duration = tonumber(result.duration and result.duration[i] or result[3] and result[3][i]) or 0,
                book_id = tonumber(result.book_id and result.book_id[i] or result[4] and result[4][i]) or nil,
            }
        end
    end)
    if not ok then
        logger.warn("books for period query failed:", query_err)
    end

    conn:close()
    return books
end

local trim = require("common/core/utils").trim

-- { name, duration, books } groups sorted by time. book.authors and book.keywords are
-- newline-separated; book.series is stored as "Name #index"; "N/A" when unknown.
local function wrapped_groups(books)
    local authors, series, genres, by_author, by_series, by_genre = {}, {}, {}, {}, {}, {}
    local function add(list, map, name, book)
        if name == "" or name == "N/A" then return end
        local group = map[name]
        if not group then
            group = { name = name, duration = 0, books = 0 }
            map[name], list[#list + 1] = group, group
        end
        group.duration, group.books = group.duration + book.duration, group.books + 1
    end
    -- A name repeated on one book counts once.
    local function add_each(list, map, names, book)
        local seen = {}
        for name in (names or ""):gmatch("[^\n]+") do
            name = trim(name)
            if not seen[name] then
                seen[name] = true
                add(list, map, name, book)
            end
        end
    end
    for _i, book in ipairs(books) do
        add_each(authors, by_author, book.authors, book)
        add(series, by_series, trim((book.series or ""):gsub("%s+#%S+$", "")), book)
        add_each(genres, by_genre, book.keywords, book)
    end
    local function by_time(a, b)
        if a.duration ~= b.duration then return a.duration > b.duration end
        return a.name < b.name
    end
    table.sort(authors, by_time)
    table.sort(series, by_time)
    table.sort(genres, by_time)
    return authors, series, genres
end

-- The longest run of consecutive dates in rows of ascending dates, with its first and last
-- date; a row with neither pages nor time breaks the run. Ties go to the earliest.
---@param days { date: string, pages?: number, duration?: number }[]
---@return integer
---@return string?
---@return string?
function StatsDB.longestStreak(days)
    local best, first, last, run, run_start, prev_ts = 0, nil, nil, 0, nil, nil
    for _i, row in ipairs(days) do
        local date = row.date
        local year, mon, day = date:match("^(%d+)%-(%d+)%-(%d+)$")
        local ts = year and os.time({ year = tonumber(year), month = tonumber(mon), day = tonumber(day), hour = 12 })
        if (row.pages or 0) > 0 or (row.duration or 0) > 0 then
            run = (ts and prev_ts and math.floor((ts - prev_ts) / 86400 + 0.5) == 1) and run + 1 or 1
            if run == 1 then run_start = date end
            if run > best then best, first, last = run, run_start, date end
            prev_ts = ts
        else
            prev_ts = nil
        end
    end
    return best, first, last
end

-- Fills best day/month, the longest streak and its first and last dates from data.days
-- (ascending dates).
local function wrapped_days(data)
    local months = {}
    for _i, row in ipairs(data.days) do
        if not data.best_day or row.duration > data.best_day.duration then data.best_day = row end
        if not data.best_pages_day or row.pages > data.best_pages_day.pages then data.best_pages_day = row end
        local key = row.date:sub(1, 7)
        local month = months[key]
        if not month then
            month = { month = key, pages = 0, duration = 0 }
            months[key] = month
        end
        month.pages, month.duration = month.pages + row.pages, month.duration + row.duration
    end
    -- Every tracked day has pages, so each counts toward the run.
    data.longest_streak, data.streak_start, data.streak_end = StatsDB.longestStreak(data.days)
    data.reading_days = #data.days
    for _k, month in pairs(months) do
        local best = data.best_month
        if not best or month.pages > best.pages or (month.pages == best.pages and month.month < best.month) then
            data.best_month = month
        end
    end
end

-- Reads the year in one pass. Fills data.top_books (unsorted), days, hours and hour_books;
-- each hour keeps { [book id] = seconds } like a day does.
local function wrapped_scan(conn, starts, data)
    local days, add_day = day_tracker(starts.shift)
    data.days = days
    local hour, hour_end = nil, -math.huge
    return scan_pages(conn, starts.start_year, nil, function(book, first, spread, seconds, ts)
        add_day(book, first, spread, seconds, ts)
        local seen = book.seen
        if not seen then
            seen = {}
            book.seen, book.pages, book.duration = seen, 0, 0
            data.top_books[#data.top_books + 1] = book
        end
        for p = first, first + spread - 1 do
            if not seen[p] then seen[p], book.pages = true, book.pages + 1 end
        end
        book.duration = book.duration + seconds
        local hour_books = data.hour_books[hour]
        if not hour_books then
            hour_books = {}
            data.hour_books[hour] = hour_books
        end
        hour_books[book.id] = (hour_books[book.id] or 0) + seconds
    end, function(ts, duration)
        if ts >= hour_end then
            local t = os.date("*t", ts)
            hour, hour_end = t.hour, ts - t.min * 60 - t.sec + 3600
        end
        data.hours[hour] = (data.hours[hour] or 0) + duration
    end)
end

-- The calendar year the current reading day falls in.
---@param shift? number
---@return number?
function StatsDB.readingYear(shift)
    return tonumber(os.date("%Y", os.time() - (shift or StatsDB.dayShift())))
end

-- Seconds read this calendar year, and that year: one indexed scan of the raw table,
-- cheap enough for startup (no page_stat view, no flush).
---@return number
function StatsDB.queryYearDuration()
    local conn = DBConn.open(DBConn.getStatsDbPath())
    if not conn then return 0 end
    local ok, duration = pcall(conn.rowexec, conn, string.format(
        "SELECT sum(duration) FROM page_stat_data WHERE start_time >= %d;", period_starts().start_year))
    conn:close()
    return ok and tonumber(duration) or 0
end

-- Calendar-year recap for Reading Wrapped. Durations are seconds, lists are sorted by
-- reading time, and records (best_day, best_month, most_annotated) stay nil without data.
---@return table
function StatsDB.queryWrapped()
    flush_pending_stats()
    local started_at = now()
    local starts = period_starts()
    local data = {
        year = StatsDB.readingYear(starts.shift),
        pages = 0, duration = 0, books = 0,
        top_books = {}, authors = {}, series = {}, genres = {}, days = {}, hours = {}, hour_books = {},
        longest_streak = 0, reading_days = 0,
    }
    local conn, err = DBConn.open(DBConn.getStatsDbPath())
    if not conn then
        logger.warn("cannot open DB:", err)
        return data
    end
    local ok, rows = pcall(wrapped_scan, conn, starts, data)
    conn:close()
    if not ok then
        logger.warn("wrapped query failed:", rows)
    end
    table.sort(data.top_books, function(a, b)
        if a.duration ~= b.duration then return a.duration > b.duration end
        return a.title < b.title
    end)
    for _i, book in ipairs(data.top_books) do
        book.seen, book.doc_pages = nil, nil
        data.pages, data.duration = data.pages + book.pages, data.duration + book.duration
        if book.annotations > 0 and (not data.most_annotated
                or book.annotations > data.most_annotated.annotations) then
            data.most_annotated = book
        end
    end
    data.books = #data.top_books
    -- Statistics has no genres or paths: both come from one CoverBrowser cache scan.
    pcall(function() require("common/data/db_bookinfo").addCacheInfo(data.top_books) end)
    data.authors, data.series, data.genres = wrapped_groups(data.top_books)
    wrapped_days(data)
    logger.perf("Wrapped year read", (now() - started_at) * 1000, "rows=", ok and rows or 0)
    return data
end

return StatsDB
