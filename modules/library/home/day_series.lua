-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Per-day reading minutes for SERIES_MAX_DAYS days, shared by Home's heatmap and streak widgets and
-- cached for the reading day. Today's row is re-read (one day of rows) when Home's today stats move.

---@class ZenHomeDaySeries
---@field days { date: string, minutes: number }[] oldest first, ending today
---@field avg_28 number mean minutes over the last 28 days with any reading
---@field best_streak integer

local M = {}

local cache

function M.invalidate()
    cache = nil
end

---@param stats? table Home's stats; a change of today_duration re-reads today
---@return ZenHomeDaySeries
function M.get(stats)
    local StatsDB = require("common/data/db_stats")
    local shift = StatsDB.dayShift()
    local key = os.date("%Y-%m-%d", os.time() - shift) .. "|" .. shift
    local today_key = type(stats) == "table" and tostring(stats.today_duration) or nil
    if cache and cache.key == key and cache.today_key == today_key then return cache end
    local rows
    if cache and cache.key == key then
        rows = cache.rows
        rows[#rows] = StatsDB.queryDailySeries(1)[1] or rows[#rows]
    else
        rows = StatsDB.queryDailySeries(StatsDB.SERIES_MAX_DAYS)
    end
    local days, sum, n = {}, 0, 0
    for i, row in ipairs(rows) do
        days[i] = { date = row.date, minutes = (tonumber(row.duration) or 0) / 60 }
    end
    for i = math.max(1, #days - 27), #days do
        if days[i].minutes > 0 then sum, n = sum + days[i].minutes, n + 1 end
    end
    cache = { key = key, today_key = today_key, rows = rows, days = days,
        avg_28 = n > 0 and sum / n or 0, best_streak = (StatsDB.longestStreak(rows)) }
    return cache
end

return M
