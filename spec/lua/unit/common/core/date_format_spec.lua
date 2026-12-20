-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

describe("date format", function()
    local date_stub
    local original_settings

    local function install_date(day, month, year, month_name, weekday)
        date_stub = stub(os, "date")
        date_stub.on_call_with("*t").returns({
            day = day, month = month, year = year, wday = 7,
        })
        date_stub.on_call_with("%B").returns(month_name)
        date_stub.on_call_with("%b").returns(month_name:sub(1, 3))
        date_stub.on_call_with("%A").returns(weekday or "Saturday")
    end

    local function load_formatter(language, template, translated_month, year_template, date_month, weekday_template)
        _G.G_reader_settings = ZenSpec.memorySettings({ language = language })
        ZenSpec.replace("gettext", setmetatable({ pgettext = function(_context, text)
            return date_month or text
        end }, { __call = function(_self, text)
            if text == "%1, %2 %3" then return template or text end
            if text == "%1, %2" then return weekday_template or text end
            if text == "%1 %2 %3" then return year_template or text end
            return text
        end }))
        ZenSpec.replace("datetime", {
            weekDays = { [7] = "Sat" },
            shortDayOfWeekTranslation = { Sat = language == "de" and "Sa" or "Sat" },
            shortDayOfWeekToLongTranslation = { Sat = "Saturday" },
            shortMonthTranslation = { Aug = translated_month and translated_month:sub(1, 3) or "Aug" },
            longMonthTranslation = { August = translated_month or "August", October = translated_month or "October" },
        })
        ZenSpec.unload("common/core/date_format")
        return require("common/core/date_format")
    end

    before_each(function()
        original_settings = rawget(_G, "G_reader_settings")
    end)

    after_each(function()
        if date_stub then date_stub:revert() end
        date_stub = nil
        ZenSpec.unload("common/core/date_format")
        _G.G_reader_settings = original_settings
    end)

    it("uses month-first short dates for KOReader English", function()
        install_date(23, 8, 2026, "August")
        local formatter = load_formatter("C")

        assert.are.equal("08/23/26", formatter.format("short"))
    end)

    it("uses day-first short dates for other locales", function()
        install_date(23, 8, 2026, "August")
        local formatter = load_formatter("en_GB")

        assert.are.equal("23/08/26", formatter.format("short"))
    end)

    it("adds English ordinal suffixes to the long format", function()
        install_date(8, 8, 2026, "August")
        local formatter = load_formatter("en_US")

        assert.are.equal("August 8th", formatter.format("long"))
        assert.are.equal("Saturday, August 8", formatter.formatLongWithWeekday())
        assert.are.equal("Sat, Aug 8", formatter.formatShortWithWeekday())
    end)

    it("formats short weekday with day of month", function()
        install_date(21, 8, 2026, "August")
        assert.are.equal("Sat, 21", load_formatter("en").format("weekday"))
        assert.are.equal("Sa., 21.", load_formatter("de", nil, nil, nil, nil, "%1., %2.").format("weekday"))
    end)

    it("uses the existing translated date grammar for Spanish", function()
        install_date(15, 8, 2026, "August")
        local formatter = load_formatter("es", "%1, %3 de %2", "Agosto")

        assert.are.equal("15 de agosto", formatter.format("long"))
        assert.are.equal("Sat, 15 de ago", formatter.formatShortWithWeekday())
    end)

    it("removes trailing weekday punctuation in Chinese", function()
        install_date(8, 8, 2026, "August")
        local formatter = load_formatter("zh_CN", "%2%3日，%1", "八月")

        assert.are.equal("八月8日", formatter.format("long"))
    end)

    it("removes the empty weekday parentheses in Japanese", function()
        install_date(8, 8, 2026, "August")
        local formatter = load_formatter("ja", "%2%3日（%1）", "8月")

        assert.are.equal("8月8日", formatter.format("long"))
    end)

    it("formats annotation dates with a year and no time or ordinal", function()
        local formatter = load_formatter("en")
        assert.are.equal("October 18 2026", formatter.formatISODate("2026-10-18 23:59:00"))
    end)

    it("uses Spanish grammar and lowercase month names for annotation dates", function()
        local formatter = load_formatter("es", nil, "Octubre", "%2 de %1 %3")
        assert.are.equal("18 de octubre 2026", formatter.formatISODate("2026-10-18 00:00:00"))
    end)

    it("puts the year first in Chinese annotation dates", function()
        local formatter = load_formatter("zh_CN", nil, "十月", "%3年%1%2日")
        assert.are.equal("2026年十月18日", formatter.formatISODate("2026-10-18 12:00:00"))
    end)

    it("uses inflected month translations where date grammar needs them", function()
        local formatter = load_formatter("ru", nil, "Октябрь", "%2 %1 %3", "октября")
        assert.are.equal("18 октября 2026", formatter.formatISODate("2026-10-18 12:00:00"))
    end)

    it("preserves missing or unrecognized dates", function()
        local formatter = load_formatter("en")
        for _i, value in ipairs({ "", "unknown", "2026-13-18", "2026-10-00" }) do
            assert.are.equal(value, formatter.formatISODate(value))
        end
    end)

    it("formats durations in hours and minutes", function()
        local formatter = load_formatter("en")
        assert.are.equal("0m", formatter.duration(nil))
        assert.are.equal("0m", formatter.duration(59))
        assert.are.equal("1m", formatter.duration(59, true))
        assert.are.equal("2h 5m", formatter.duration(7500))
    end)
end)
