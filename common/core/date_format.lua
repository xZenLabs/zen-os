-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

local BaseUtil = require("ffi/util")
local _ = require("gettext")

---@class ZenDateFormat
local M = {}

local LOWERCASE_MONTH_LANGUAGES = {
    es = true, fr = true, it = true, nl = true, pt = true, ro = true,
}

local MONTH_FIRST_LOCALES = {
    c = true, en = true, en_us = true, posix = true,
}

local function current_locale()
    local settings = rawget(_G, "G_reader_settings")
    local language = settings and settings.readSetting
        and settings:readSetting("language") or "en"
    local locale = tostring(language):match("^[^%.@]+") or "en"
    return locale:gsub("-", "_"):lower()
end

local function current_language()
    return current_locale():match("^[a-z]+") or "en"
end

local function date_value(format, timestamp)
    if timestamp ~= nil then return os.date(format, timestamp) end
    return os.date(format)
end

local function localized_month(month)
    if not LOWERCASE_MONTH_LANGUAGES[current_language()] then return month end
    return (month:gsub("^%u", string.lower))
end

local function translated_parts(timestamp)
    local datetime = require("datetime")
    local date = date_value("*t", timestamp)
    local month_name = date_value("%B", timestamp) --[[@as string]] -- else the checker's guess between os.date's results varies by run
    return datetime, date, localized_month(datetime.longMonthTranslation[month_name] or month_name)
end

local function ordinal_day(day)
    local suffix = "th"
    local last_two = day % 100
    if last_two < 11 or last_two > 13 then
        local last = day % 10
        if last == 1 then
            suffix = "st"
        elseif last == 2 then
            suffix = "nd"
        elseif last == 3 then
            suffix = "rd"
        end
    end
    return tostring(day) .. suffix
end

local function without_weekday(month, day)
    -- Reuse the home widget's localized grammar, then remove its marked weekday.
    local marker = "\1"
    local text = BaseUtil.template(_("%1, %2 %3"), marker, month, day)
        :gsub("（" .. marker .. "）", "")
        :gsub(marker, "")
        :gsub("^%s+", "")
        :gsub("%s+$", "")
        :gsub("^[,;:]+%s*", "")
        :gsub("^，%s*", "")
        :gsub("%s*[,;:]+$", "")
        :gsub("%s*，$", "")
    return text
end

---@param format? string "short", "weekday", else the long date
---@param timestamp? number
---@return string
function M.format(format, timestamp)
    if format == "short" then
        local date = date_value("*t", timestamp)
        if MONTH_FIRST_LOCALES[current_locale()] then
            return string.format("%02d/%02d/%02d", date.month, date.day, date.year % 100)
        end
        return string.format("%02d/%02d/%02d", date.day, date.month, date.year % 100)
    end
    if format == "weekday" then
        local datetime = require("datetime")
        local date = date_value("*t", timestamp)
        local wday = datetime.weekDays[date.wday]
        -- Translators: short weekday and day of month, e.g. "Wed, 21".
        return BaseUtil.template(_("%1, %2"), datetime.shortDayOfWeekTranslation[wday] or wday, tostring(date.day))
    end

    local date, month = select(2, translated_parts(timestamp))
    local day = current_language() == "en" and ordinal_day(date.day) or tostring(date.day)
    return without_weekday(month, day)
end

---@param timestamp? number
---@return string
function M.formatLongWithWeekday(timestamp)
    local datetime, date, month = translated_parts(timestamp)
    local weekday = datetime.shortDayOfWeekToLongTranslation[datetime.weekDays[date.wday]]
        or date_value("%A", timestamp)
    return BaseUtil.template(_("%1, %2 %3"), weekday, month, tostring(date.day))
end

-- The same with short names, e.g. "Sun, Dec 20".
---@param timestamp? number
---@return string
function M.formatShortWithWeekday(timestamp)
    local datetime = require("datetime")
    local date = date_value("*t", timestamp)
    local weekday = datetime.weekDays[date.wday]
    local month_name = date_value("%b", timestamp) --[[@as string]]
    return BaseUtil.template(_("%1, %2 %3"), datetime.shortDayOfWeekTranslation[weekday] or weekday,
        localized_month(datetime.shortMonthTranslation[month_name] or month_name), tostring(date.day))
end

---@param value string
---@return string
function M.formatISODate(value)
    local year, month, day = value:match("^(%d%d%d%d)%-(%d%d)%-(%d%d)")
    year, month, day = tonumber(year), tonumber(month), tonumber(day)
    if not year or month < 1 or month > 12 or day < 1 or day > 31 then return value end
    local timestamp = os.time{ year = year, month = month, day = day, hour = 12 }
    local date, translated_month = select(2, translated_parts(timestamp))
    local month_name = date_value("%B", timestamp)
    local date_month = _.pgettext("Date month", month_name)
    if date_month ~= month_name then translated_month = date_month end
    -- Translators: month name, day, year; reorder and add local date separators.
    return BaseUtil.template(_("%1 %2 %3"), translated_month, tostring(date.day), tostring(date.year))
end

-- Short time unit ("d", "h", "m") in the "Time" context.
---@param unit string
---@return string
function M.timeUnit(unit)
    if type(_) == "table" and type(_.pgettext) == "function" then
        return _.pgettext("Time", unit)
    end
    return _(unit) -- lint: allow gettext-literal unit is data, looked up plainly when pgettext is missing
end

-- "2h 5m" or "5m"; under a minute reads "1m" when at_least_minute, nothing reads "0m".
---@param seconds? number
---@param at_least_minute? boolean
---@return string
function M.duration(seconds, at_least_minute)
    seconds = math.floor(tonumber(seconds) or 0)
    if seconds <= 0 then return "0" .. M.timeUnit("m") end
    local hours = math.floor(seconds / 3600)
    local minutes = math.floor((seconds % 3600) / 60)
    if hours > 0 then
        return hours .. M.timeUnit("h") .. " " .. minutes .. M.timeUnit("m")
    end
    return (at_least_minute and math.max(1, minutes) or minutes) .. M.timeUnit("m")
end

return M
