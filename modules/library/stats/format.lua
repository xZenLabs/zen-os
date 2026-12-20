-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Stats page part: block titles, styles, calendar month config, and time and date labels.
local Blitbuffer = require("ffi/blitbuffer")
local DateFormat = require("common/core/date_format")
local Background = require("common/ui/background")
local StatsDB = require("common/data/db_stats")
local StatsSettings = require("modules/library/stats/settings")
local datetime = require("datetime")
local _ = require("gettext")

local function blockTitle(block)
    local titles = {
        today            = _("Today"),
        this_week        = _("This Week"),
        this_month       = _("This Month"),
        this_year        = _("This Year"),
        all_time         = _("All Time"),
        personal_records = _("Personal Records"),
        library          = _("Library"),
        current_book     = _("Current Book"),
        trend_graph      = _("Reading Trend"),
        goal_progress    = _("Reading goals"),
        calendar         = _("Reading Calendar"),
    }
    return titles[block.id] or tostring(block.id)
end

local function metricLabel(metric)
    return metric == "time" and _("Minutes") or _("Pages")
end

local function normalizeStatStyle(style)
    if style == "outline" then return style end
    if style == "none" then return style end
    return "divider"
end

local function statsFrameBg()
    return Background.tile_bg(Blitbuffer.COLOR_WHITE)
end

local function clearStatsBackgrounds(widget)
    if Background.library_active() then
        Background.clearWhiteBackgrounds(widget, 40)
    end
end

local function displayBlockTitle(block)
    local title = blockTitle(block)
    if block.id == "trend_graph" then
        title = title .. " " .. metricLabel(block.metric) .. ", "
            .. tostring(block.range_days or 14) .. _(" days")
    elseif block.id == "calendar" then
        title = ""
    end
    return title
end

local function isCalendarMonth(month)
    local year, month_num = tostring(month or ""):match("^(%d%d%d%d)%-(%d%d)$")
    month_num = tonumber(month_num)
    return year ~= nil and month_num ~= nil and month_num >= 1 and month_num <= 12
end

local function saveCalendarMonthConfig(settings, month)
    month = tostring(month or "")
    if not isCalendarMonth(month) then return end
    settings.calendar_month = month
    StatsSettings.save(settings)
end

local function loadCalendarMonthConfig(settings)
    local month = tostring(settings.calendar_month or "")
    if isCalendarMonth(month) then return month end
end

local function formatLongTime(secs)
    secs = math.floor(secs or 0)
    if secs <= 0 then return "0" .. DateFormat.timeUnit("m") end
    local d = math.floor(secs / 86400)
    local h = math.floor((secs % 86400) / 3600)
    local m = math.floor((secs % 3600) / 60)
    if d > 0 then
        return h > 0 and (d .. DateFormat.timeUnit("d") .. " " .. h .. DateFormat.timeUnit("h"))
            or (d .. DateFormat.timeUnit("d"))
    elseif h > 0 then
        return h .. DateFormat.timeUnit("h") .. " " .. m .. DateFormat.timeUnit("m")
    end
    return m .. DateFormat.timeUnit("m")
end

local function minuteCount(secs)
    return tostring(math.floor((tonumber(secs) or 0) / 60 + 0.5))
end

local function fmtPeakDay(ts)
    if not ts then return "" end
    local month = datetime.shortMonthTranslation[os.date("%b", ts)] or os.date("%b", ts)
    return month .. " " .. tostring(os.date("*t", ts).day)
end

local function fmtPeakWeek(ts)
    if not ts then return "" end
    local start_ts = StatsDB.weekStart(os.date("*t", ts))
    local end_date = os.date("*t", start_ts)
    end_date.day = end_date.day + 6
    end_date.isdst = nil
    local end_ts = os.time(end_date)
    local start_month = datetime.shortMonthTranslation[os.date("%b", start_ts)] or os.date("%b", start_ts)
    local end_month = datetime.shortMonthTranslation[os.date("%b", end_ts)] or os.date("%b", end_ts)
    local start_str = start_month .. " " .. tostring(os.date("*t", start_ts).day)
    if os.date("%m", start_ts) == os.date("%m", end_ts) then
        return start_str .. "-" .. tostring(os.date("*t", end_ts).day)
    end
    return start_str .. "-" .. end_month .. " " .. tostring(os.date("*t", end_ts).day)
end

local function fmtPeakMonth(ts)
    if not ts then return "" end
    local month = datetime.shortMonthTranslation[os.date("%b", ts)] or os.date("%b", ts)
    return month .. " " .. os.date("%Y", ts)
end

local function shortDate(date)
    local m, d = tostring(date or ""):match("^%d+%-(%d+)%-(%d+)$")
    if not m or not d then return "" end
    return tostring(tonumber(m)) .. "/" .. tostring(tonumber(d))
end

local function monthShift(month_s, delta)
    local year, month = tostring(month_s or ""):match("^(%d%d%d%d)%-(%d%d)$")
    year = tonumber(year)
    month = tonumber(month)
    if not year or not month then return os.date("%Y-%m", os.time()) end
    return os.date("%Y-%m", os.time{
        year = year,
        month = month + (delta or 0),
        day = 15,
        hour = 12,
        min = 0,
        sec = 0,
    })
end

local function monthLabel(month_s)
    local year, month = tostring(month_s or ""):match("^(%d%d%d%d)%-(%d%d)$")
    year = tonumber(year)
    month = tonumber(month)
    if not year or not month then return tostring(month_s or "") end
    local ts = os.time{
        year = year,
        month = month,
        day = 15,
        hour = 12,
        min = 0,
        sec = 0,
    }
    local month_name = datetime.longMonthTranslation[os.date("%B", ts)] or os.date("%B", ts)
    return month_name .. " " .. tostring(year)
end

local function graphDateLabels(series, max_labels)
    local labels = {}
    local count = type(series) == "table" and #series or 0
    if count == 0 then return labels end
    local wanted = math.min(max_labels or 5, count)
    if wanted <= 1 then
        labels[#labels + 1] = { text = shortDate(series[count].date), ratio = 0.5 }
        return labels
    end
    local used = {}
    for i = 1, wanted do
        local idx = math.floor((i - 1) * (count - 1) / (wanted - 1) + 1.5)
        if not used[idx] then
            used[idx] = true
            labels[#labels + 1] = {
                text = shortDate(series[idx].date),
                ratio = count > 1 and ((idx - 1) / (count - 1)) or 0.5,
            }
        end
    end
    return labels
end

local BLOCK_STAT_PARTS = {
    today = { "today", "streak" },
    this_week = { "week" },
    this_month = { "month" },
    this_year = { "year", "books_year" },
    all_time = { "lifetime" },
    personal_records = { "peaks" },
    goal_progress = { "today", "week", "month", "year" },
}

return {
    normalizeStatStyle = normalizeStatStyle,
    statsFrameBg = statsFrameBg,
    clearStatsBackgrounds = clearStatsBackgrounds,
    displayBlockTitle = displayBlockTitle,
    isCalendarMonth = isCalendarMonth,
    saveCalendarMonthConfig = saveCalendarMonthConfig,
    loadCalendarMonthConfig = loadCalendarMonthConfig,
    formatLongTime = formatLongTime,
    minuteCount = minuteCount,
    fmtPeakDay = fmtPeakDay,
    fmtPeakWeek = fmtPeakWeek,
    fmtPeakMonth = fmtPeakMonth,
    shortDate = shortDate,
    monthShift = monthShift,
    monthLabel = monthLabel,
    graphDateLabels = graphDateLabels,
    BLOCK_STAT_PARTS = BLOCK_STAT_PARTS,
}
