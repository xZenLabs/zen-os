-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Stats page part: the statistics database queries behind the blocks.
local PluginLoader = require("pluginloader")
local StatsDB = require("common/data/db_stats")
local LibraryDB = require("common/data/db_library")
local BookInfoDB = require("common/data/db_bookinfo")
local _ = require("gettext")
local Format = require("modules/library/stats/format")
local BLOCK_STAT_PARTS = Format.BLOCK_STAT_PARTS

local function queryStats(blocks)
    local parts, ids = {}, {}
    for _i, block in ipairs(blocks) do
        ids[block.id] = true
        for _j, part in ipairs(BLOCK_STAT_PARTS[block.id] or {}) do parts[part] = true end
    end
    local stats = StatsDB.queryStats(parts)
    if ids.all_time or ids.library then
        local book_counts = LibraryDB.getBookCounts()
        stats.books_finished = book_counts.finished
        stats.books_reading = book_counts.reading
    end
    if ids.library then stats.total_books = BookInfoDB.getTotalBookCount() end
    return stats
end

local function queryCurrentBookStats()
    local out = {
        title = _("Current Book"),
        total_time = 0,
        pages_read = 0,
        avg_time_per_page = 0,
        session_time = 0,
        session_pages = 0,
        total_pages = 0,
    }
    local stats_plugin = PluginLoader:getPluginInstance("statistics")
    if type(stats_plugin) ~= "table" or not stats_plugin.id_curr_book then
        return out
    end
    if type(stats_plugin.insertDB) == "function" then
        pcall(stats_plugin.insertDB, stats_plugin)
    end
    if type(stats_plugin.data) == "table" and type(stats_plugin.data.title) == "string" then
        out.title = stats_plugin.data.title
    end
    if type(stats_plugin.getPageTimeTotalStats) == "function" then
        local ok, pages, duration = pcall(stats_plugin.getPageTimeTotalStats, stats_plugin, stats_plugin.id_curr_book)
        if ok then
            out.pages_read = tonumber(pages) or 0
            out.total_time = tonumber(duration) or 0
        end
    end
    if type(stats_plugin.getCurrentBookStats) == "function" then
        local ok, duration, pages = pcall(stats_plugin.getCurrentBookStats, stats_plugin)
        if ok then
            out.session_time = tonumber(duration) or 0
            out.session_pages = tonumber(pages) or 0
        end
    end
    if type(stats_plugin.document) == "table" and type(stats_plugin.document.getPageCount) == "function" then
        local ok, pages = pcall(stats_plugin.document.getPageCount, stats_plugin.document)
        if ok then out.total_pages = tonumber(pages) or 0 end
    end
    if out.pages_read > 0 and out.total_time > 0 then
        out.avg_time_per_page = math.floor(out.total_time / out.pages_read + 0.5)
    end
    return out
end

local function queryDashboardData(blocks)
    local data = {
        stats = queryStats(blocks),
        current_book = nil,
        series = {},
    }
    for _i, block in ipairs(blocks) do
        if block.id == "trend_graph" then
            local range = tonumber(block.range_days) or 14
            if not data.series[range] then
                data.series[range] = StatsDB.queryDailySeries(range)
            end
        elseif block.id == "current_book" then
            data.current_book = queryCurrentBookStats()
        end
    end
    return data
end

return {
    queryDashboardData = queryDashboardData,
}
