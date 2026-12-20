-- SPDX-License-Identifier: AGPL-3.0-only AND MIT
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Ported from zenos-heatmap v0.1.3 spec/heatmap_spec.lua (github.com/Pixxel123/zenos-heatmap):
--
-- MIT License
--
-- Copyright (c) 2026 Pixxel123
--
-- This patch ports code from the KOReader X-Ray plugin
-- (https://github.com/ultimatejimmy/xray.koplugin), MIT License,
-- Copyright (c) the xray.koplugin contributors.
--
-- Permission is hereby granted, free of charge, to any person obtaining a copy
-- of this software and associated documentation files (the "Software"), to deal
-- in the Software without restriction, including without limitation the rights
-- to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
-- copies of the Software, and to permit persons to whom the Software is
-- furnished to do so, subject to the following conditions:
--
-- The above copyright notice and this permission notice shall be included in all
-- copies or substantial portions of the Software.
--
-- THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
-- IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
-- FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
-- AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
-- LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
-- OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
-- SOFTWARE.
describe("home heatmap widget", function()
    local Heatmap, scale_factor, text_size

    -- Records what is painted: rects, borders, text and icon boxes.
    local function recorder()
        local bb = { calls = {} }
        function bb:paintRect(x, y, w, h, color) self.calls[#self.calls + 1] = { "rect", x, y, w, h, color } end
        function bb:paintBorder(x, y, w, h, thick, color)
            self.calls[#self.calls + 1] = { "border", x, y, w, h, thick, color }
        end
        return bb
    end

    local function only(bb, op)
        local out = {}
        for _i, c in ipairs(bb.calls) do if c[1] == op then out[#out + 1] = c end end
        return out
    end

    -- Text 6 x 12 px in every face unless a test sizes it by face; S(v) == v unless scaled.
    local function load(opts)
        opts = opts or {}
        scale_factor = opts.scale or 1
        text_size = opts.text_size or function(text) return #tostring(text) * 6, 12 end
        ZenSpec.replace("common/ui/background", { tile_bg = function(color) return color end })
        ZenSpec.replace("ffi/blitbuffer", {
            COLOR_WHITE = "white", COLOR_LIGHT_GRAY = "light_gray", COLOR_GRAY = "gray",
            COLOR_DARK_GRAY = "dark_gray", COLOR_GRAY_5 = "gray_5", COLOR_GRAY_3 = "gray_3", COLOR_BLACK = "black",
        })
        ZenSpec.fake("device", { screen = {
            scaleBySize = function(_self, v) return math.floor(v * scale_factor + 0.5) end,
            getWidth = function() return opts.screen_w or 600 end,
            getHeight = function() return opts.screen_h or 800 end,
        } })
        ZenSpec.replace("ui/font", { getFace = function(_self, name, size) return { name = name, size = size } end })
        ZenSpec.replace("ui/geometry", { new = function(_self, t) return t end })
        ZenSpec.replace("ui/widget/container/framecontainer", { new = function(_self, t) return t end })
        ZenSpec.replace("ui/widget/textwidget", { new = function(_self, t)
            local w, h = text_size(t.text, t.face)
            t.getSize = function() return { w = w, h = h } end
            t.paintTo = function(self, bb, x, y) bb.calls[#bb.calls + 1] = { "text", x, y, self.text, w, h } end
            t.free = function() end
            return t
        end })
        ZenSpec.replace("ui/widget/iconwidget", { new = function(_self, t)
            t.getSize = function() return { w = t.width, h = t.height } end
            t.paintTo = function(self, bb, x, y) bb.calls[#bb.calls + 1] = { "icon", x, y, nil, self.width, self.height } end
            t.free = function() end
            return t
        end })
        ZenSpec.replace("datetime", { shortDayOfWeekTranslation = {}, shortMonthTranslation = {} })
        ZenSpec.replace("common/ui/icons/icon_utils", { resolveIcon = function() return "flame.svg" end })
        ZenSpec.fake("gettext")
        ZenSpec.stub(require("common/ui/scale"), { REFERENCE = opts.reference or 1 })
        ZenSpec.unload("common/ui/widget_resources")
        ZenSpec.unload("common/core/date_format")
        ZenSpec.unload("modules/library/home/widgets/heatmap")
        Heatmap = require("modules/library/home/widgets/heatmap")
    end

    before_each(function() load() end)

    describe("core", function()
        it("returns 0 for no reading", function()
            assert.equals(0, Heatmap.classify(0, 40, "relative"))
            assert.equals(0, Heatmap.classify(nil, 40, "relative"))
            assert.equals(0, Heatmap.classify(-5, 0, "absolute"))
        end)
        it("shades relative to the baseline", function()
            assert.equals(1, Heatmap.classify(10, 40, "relative"))
            assert.equals(2, Heatmap.classify(20, 40, "relative"))
            assert.equals(2, Heatmap.classify(50, 40, "relative"))
            assert.equals(3, Heatmap.classify(51, 40, "relative"))
        end)
        it("uses fixed thresholds without a baseline and in absolute mode", function()
            assert.equals(1, Heatmap.classify(14, 0, "relative"))
            assert.equals(2, Heatmap.classify(15, 200, "absolute"))
            assert.equals(2, Heatmap.classify(60, 200, "absolute"))
            assert.equals(3, Heatmap.classify(61, 200, "absolute"))
        end)
        it("averages each weekday column over the window and normalises to the best", function()
            local days = {}
            for i = 1, 14 do days[i] = { minutes = (i % 7 == 0) and 60 or 30 } end
            local shares, raw = Heatmap.weekdayShares(days, 6, 2)
            assert.equals(1, shares[6])
            assert.equals(0.5, shares[0])
            assert.equals(60, raw[6])
            shares = Heatmap.weekdayShares({}, 3)
            for col = 0, 6 do assert.equals(0, shares[col]) end
        end)
        it("shapes a run of months from its first weekday and rolls months over", function()
            local q = Heatmap.spanShape(2026, 7, 9, 2)
            assert.equals(92, q.days)
            assert.equals(3, #q.months)
            assert.equals("Jul", q.months[1].label)
            assert.equals("2026-07-01", q.start_date)
            assert.equals(14, q.weeks)
            assert.equals("2025-11-01", Heatmap.spanFor("quarter", { year = 2026, month = 1, day = 5 }, 2).start_date)
            assert.equals(30, Heatmap.spanFor("month", { year = 2026, month = 9 }, 2).days)
        end)
        it("ends the year with this week and trims it to its last weeks", function()
            -- Monday Sep 14 2026, Monday week start: 53 weeks back to Monday Sep 15 2025.
            local year = Heatmap.spanFor("year", { year = 2026, month = 9, day = 14, wday = 2 }, 2)
            assert.equals(53, year.weeks)
            assert.equals(0, year.first_col)
            assert.equals("2025-09-15", year.start_date)
            assert.equals("Oct", year.months[1].label)
            assert.equals(12, #year.months) -- Oct 2025 to Sep 2026
            local q = Heatmap.trimSpan(year, 13)
            assert.equals(13, q.weeks)
            assert.equals(91, q.days)
            assert.equals("2026-06-22", q.start_date)
            assert.equals("Jul", q.months[1].label)
            assert.equals(year.last_ts, q.last_ts)
            assert.equals(year, Heatmap.trimSpan(year, 60))
        end)
        it("maps a weekday to its column from the week start", function()
            assert.equals(0, Heatmap.weekdayCol(2, 2))
            assert.equals(6, Heatmap.weekdayCol(1, 2))
            assert.equals(0, Heatmap.weekdayCol(1, 1))
        end)
    end)

    describe("layout", function()
        -- The 53 weeks to Monday Sep 14 2026, Monday week start.
        local YEAR = Heatmap.trailingSpan({ year = 2026, month = 9, day = 14, wday = 2 }, 2, 53)
        local MONTH = { first_col = 1, days = 30, weeks = 5, months = {}, start_ts = 0, start_date = "2026-09-01" }
        local Q = { first_col = 2, days = 92, weeks = 14, months = {}, start_ts = 0, start_date = "2026-07-01" }
        local function cfg(t)
            t.range = t.range or "year"
            if t.typical_week == nil then t.typical_week = true end
            if t.month_labels == nil then t.month_labels = true end
            return t
        end
        local TEXTS = { mid_value = "49m", mid_label = "read today", mid_icon = false,
            right_value = "34", right_label = "day streak", right_icon = true }

        it("spreads the year's latest weeks across the row beside the letters and the track", function()
            local m = Heatmap.layout(1000, nil, cfg{}, YEAR)
            -- one 6 px letter; block = 6 + 5 + 36 + 6 + 1 + 6
            assert.equals(6, m.letter_w)
            assert.equals(60, m.left_w)
            assert.equals(988 - 60, m.grid_w)
            assert.equals(36, m.track_w)
            assert.is_true(m.labels and m.fits)
            -- 32 px cells, 4 px gaps: 25 weeks, the last one flush right.
            assert.equals(32, m.cell)
            assert.equals(25, m.span.weeks)
            assert.equals(m.grid_w - m.cell, m.col_span)
            -- A shorter row takes smaller cells and more weeks, up to the whole span.
            local short = Heatmap.layout(1000, 120, cfg{}, YEAR)
            assert.is_true(short.cell < m.cell and short.span.weeks > m.span.weeks)
            assert.equals(53, Heatmap.layout(1000, 80, cfg{}, YEAR).span.weeks)
            local off = Heatmap.layout(1000, nil, cfg{ typical_week = false }, YEAR)
            assert.equals(11, off.left_w)
            assert.equals(0, off.track_w)
        end)
        it("fits a short row by shrinking cells and labels, dropping the labels only when nothing else fits", function()
            local tall = Heatmap.layout(1000, nil, cfg{}, YEAR)
            local short = Heatmap.layout(1000, 70, cfg{}, YEAR)
            assert.is_true(short.cell < tall.cell)
            assert.is_true(short.content_h <= 70)
            assert.is_true(short.labels)
            assert.equals(short.cell, short.cell_w)
            assert.equals(tall.cell, tall.cell_w)
            local tiny = Heatmap.layout(1000, 44, cfg{}, YEAR)
            assert.is_false(tiny.labels)
            assert.is_true(tiny.content_h <= 44)
        end)
        it("keeps quarter cells square and stacks the month header", function()
            local q = Heatmap.layout(1000, nil, cfg{ range = "quarter" }, Q)
            assert.equals(q.cell, q.cell_w)
            local mo = Heatmap.layout(1000, nil, cfg{ range = "month" }, MONTH)
            assert.equals(12 + 3 + math.floor(mo.cell * 1.5) + 13, mo.header_h)
            assert.equals(12 + 3, Heatmap.layout(1000, nil, cfg{ range = "month", typical_week = false }, MONTH).header_h)
            assert.equals(math.floor((988 - mo.grid_w) / 2), mo.block_x)
        end)
        it("closes the gaps around the month hairline in a row too short for open gaps", function()
            local short = Heatmap.layout(1000, 120, cfg{ range = "month" }, MONTH)
            assert.is_true(short.content_h <= 120)
            local tight = Heatmap.layout(1000, 63, cfg{ range = "month" }, MONTH)
            assert.is_true(tight.complete)
            assert.equals(1, tight.gap)
            assert.equals(tight.label_h + 3 + tight.track_h + 1 + 1 + 1, tight.header_h)
        end)
        it("sizes the row letters to the row pitch, never past the month labels", function()
            local tall, short = Heatmap.layout(1000, nil, cfg{}, YEAR), Heatmap.layout(1000, 60, cfg{}, YEAR)
            assert.equals(tall.month_face.size, tall.row_face.size)
            assert.is_true(short.row_face.size <= tall.row_face.size)
        end)
        it("puts two stats beside the quarter graph and sizes the type to fit", function()
            local m = Heatmap.fitLayout(1000, nil, cfg{ range = "quarter" }, Q, TEXTS)
            assert.is_true(m.stats and m.fits)
            assert.equals(18, m.value_size)
            assert.equals(988 - m.right_w, m.cell3_x)
            assert.is_true(m.grid_w < 988 / 2)
            assert.is_true(m.sep1_x - m.cell1_w >= 12 and m.mid_x - m.sep1_x >= 12)
            assert.is_true(m.cell3_x - m.sep2_x >= 12)
            -- A narrow row cannot keep the lines clear at any size.
            assert.is_false(Heatmap.fitLayout(380, nil, cfg{ range = "quarter" }, Q, TEXTS).fits_w)
            assert.is_false(Heatmap.fitLayout(1000, nil, cfg{}, YEAR, TEXTS).stats)
        end)
        it("keeps the month calendar at the left when stats sit beside it", function()
            local m = Heatmap.fitLayout(1000, nil, cfg{ range = "month" }, MONTH, { mid_value = "49m", mid_label = "read today" })
            assert.is_true(m.stats)
            assert.equals(0, m.block_x)
            assert.equals(m.grid_w, m.cell1_w)
            assert.equals(0, m.right_w)
            assert.equals(18, Heatmap.fitLayout(1000, 120, cfg{ range = "month" }, MONTH, TEXTS).value_size)
        end)
        it("falls back to less, then to a shorter range, until the cell holds it", function()
            local spans = { year = YEAR, quarter = Q, month = MONTH }
            local texts_for = function() return TEXTS end
            local wide = Heatmap.fitCell(1000, 150, cfg{ range = "quarter" }, spans, texts_for)
            assert.is_true(wide.fits and wide.stats and wide.typical)
            -- Too narrow for the year with its track: the track goes first.
            local four = Heatmap.fitCell(120, 70, cfg{}, spans, texts_for)
            assert.equals("year", four.range)
            assert.is_false(four.typical)
            local three = Heatmap.fitCell(80, 70, cfg{}, spans, texts_for)
            assert.is_true(three.fits)
            assert.are_not.equal("year", three.range)
            local narrow = Heatmap.fitCell(300, 150, cfg{ range = "quarter" }, spans, texts_for)
            assert.is_true(narrow.fits)
            assert.is_false(narrow.stats)
        end)
        it("centres a width-bound year graph in a tall row, not in a tight one", function()
            assert.is_true(Heatmap.layout(1000, 400, cfg{}, YEAR).block_y > 0)
            assert.equals(0, Heatmap.layout(1000, 44, cfg{}, YEAR).block_y)
            assert.equals(0, Heatmap.layout(1000, 70, cfg{ range = "quarter" }, Q).block_y)
        end)
    end)

    describe("paint", function()
        local NOW = { year = 2026, month = 9, day = 14, wday = 2 } -- a Monday
        local function activity(minutes)
            local out = { days = {}, avg_28 = 30, best_streak = 5 }
            local noon = os.time{ year = NOW.year, month = NOW.month, day = NOW.day, hour = 12 }
            for i = 1, 371 do out.days[i] = { date = os.date("%Y-%m-%d", noon - (371 - i) * 86400), minutes = minutes(i) } end
            return out
        end
        local function paint(cfg, act, height, stats, ctx)
            ctx = ctx or { width = 1000, height = height or 300 }
            local frame, m = Heatmap.paint(ctx, Heatmap.defaults(cfg), act, stats, NOW, 2)
            local bb = recorder()
            frame[1]:paintTo(bb, 0, 0)
            return bb, m, frame
        end
        local function letters(bb)
            local n = 0
            for _i, c in ipairs(bb.calls) do if c[1] == "text" and #c[4] == 1 then n = n + 1 end end
            return n
        end

        it("fills each track by the weekday's share in the shade its average earns", function()
            -- Weekdays average 30 against a 30 baseline (normal), weekends 60 (heavy).
            local bb = paint({ range = "year" }, activity(function(i) return (i % 7 == 0 or i % 7 == 6) and 60 or 30 end))
            local track_x = 6 + 6 + 5
            local shades = {}
            for _i, r in ipairs(only(bb, "rect")) do
                -- A rounded fill's middle band starts at the track's left edge.
                if r[2] == track_x and r[5] > 1 then shades[r[6]] = (shades[r[6]] or 0) + 1 end
            end
            assert.equals(5, shades.gray_5)
            assert.equals(2, shades.black)
        end)
        it("paints no track and no hairline with the typical week off", function()
            local bb = paint({ range = "year", typical_week = false }, activity(function() return 0 end))
            for _i, r in ipairs(only(bb, "rect")) do assert.is_true(r[6] ~= "gray") end
        end)
        it("marks today with one thick border at every size", function()
            local function borders(bb)
                local out = {}
                for _i, b in ipairs(only(bb, "border")) do if b[7] == "black" then out[#out + 1] = b end end
                return out
            end
            assert.equals(1, #borders(paint({ range = "year" }, activity(function() return 10 end), 70)))
            local month = borders(paint({ range = "month" }, activity(function() return 10 end)))
            assert.equals(1, #month)
            assert.equals(2, month[1][6]) -- half the S(4) gap
        end)
        it("paints all seven letters however short the rows are", function()
            assert.equals(7, letters(paint({ range = "year" }, activity(function() return 0 end), 70)))
            assert.equals(7, letters(paint({ range = "quarter", typical_week = false, stat_left = "none", stat_right = "none" },
                activity(function() return 0 end))))
        end)
        it("paints the stats beside the quarter graph with dividers and the flame", function()
            local bb = paint({ range = "quarter", stat_left = "today_duration", stat_right = "streak", header = false },
                activity(function() return 10 end), 300, { today_duration = 49 * 60, streak = 34 })
            local texts, dividers = {}, 0
            for _i, c in ipairs(bb.calls) do
                if c[1] == "text" then texts[c[4]] = true end
                if c[1] == "rect" and c[6] == "dark_gray" and c[4] == 2 then dividers = dividers + 1 end
            end
            assert.is_true(texts["49m"] and texts["read today"] and texts["34"] and texts["day streak"])
            assert.equals(2, dividers)
            assert.equals(1, #only(bb, "icon"))
        end)
        it("shows the best streak and the days read from the series", function()
            local act = activity(function(i) return i > 361 and 20 or 0 end)
            local bb = paint({ range = "month", stat_left = "period_days", stat_right = "best_streak", header = false },
                act, 300, {})
            local texts = {}
            for _i, c in ipairs(only(bb, "text")) do texts[c[4]] = true end
            assert.is_true(texts["10"] and texts["days read"] and texts["5"] and texts["best streak"])
        end)
        it("leaves the streaks out of the stats when the header shows them", function()
            local bb = paint({ range = "quarter", stat_left = "today_duration", stat_right = "streak" },
                activity(function() return 10 end), 300, { today_duration = 49 * 60, streak = 34 })
            local texts = {}
            for _i, c in ipairs(only(bb, "text")) do texts[c[4]] = true end
            assert.is_true(texts["49m"] and texts["Streak 34 · Best 5"])
            assert.is_nil(texts["day streak"])
        end)
        it("paints the year graph alone with its month labels, even when stats are handed in", function()
            local bb = paint({ range = "year", stat_left = "today_duration", stat_right = "streak" },
                activity(function() return 10 end), 200, { today_duration = 49 * 60, streak = 34 })
            local seen = {}
            for _i, c in ipairs(only(bb, "text")) do seen[c[4]] = true end
            assert.is_nil(seen["49m"])
            assert.is_true(seen["Jul"] and seen["Sep"])
            assert.equals(7, letters(bb))
        end)
        it("holds its row when the year graph centres itself and frees its text", function()
            local bounds
            local _bb, m, frame = paint({ range = "year" }, activity(function() return 0 end), nil, nil,
                { width = 1000, height = 400, setContentBounds = function(b) bounds = b end })
            assert.is_true(m.block_y > 0)
            assert.equals(0, bounds.top); assert.equals(400, bounds.bottom); assert.is_true(bounds.lock_shift)
            assert.has_no.errors(function() frame[1]:free() end)
        end)
    end)

    describe("settings and data", function()
        local StatsDB, DaySeries, queries

        before_each(function()
            queries = {}
            StatsDB = {
                SERIES_MAX_DAYS = 371,
                dayShift = function() return 0 end,
                weekStart = function() return 0, 2 end,
                longestStreak = function() return 4 end,
                queryDailySeries = function(days)
                    queries[#queries + 1] = days
                    local rows = {}
                    for i = 1, days do rows[i] = { date = "d" .. i, pages = 1, duration = 600, books = 1 } end
                    return rows
                end,
            }
            ZenSpec.replace("common/data/db_stats", StatsDB)
            DaySeries = require("modules/library/home/day_series")
            DaySeries.invalidate()
        end)

        it("normalises its settings and asks Home for the stats it shows", function()
            local cfg = Heatmap.defaults({ range = "decade", stat_left = "bogus", stat_right = "none", shading = "x" })
            assert.are.same({ range = "year", typical_week = false, month_labels = true, shading = "relative",
                stat_left = "today_duration", stat_right = "none", header = true }, cfg)
            assert.are.same({ "today_duration", "streak" },
                Heatmap.stats_fields({ stat_left = "best_streak", stat_right = "streak" }))
            assert.is_true(#Heatmap.settings({ cfg = cfg, save = function() end }) >= 5)
        end)

        it("reads the year once a day, re-reads only today when today's stats move", function()
            local ctx = { width = 600, height = 120, module_cfg = Heatmap.defaults({}), data = { stats = { today_duration = 60 } } }
            Heatmap.build(ctx)
            Heatmap.build(ctx)
            assert.are.same({ 371 }, queries)
            ctx.data.stats = { today_duration = 120 }
            Heatmap.build(ctx)
            assert.are.same({ 371, 1 }, queries)
            assert.equals(4, DaySeries.get(ctx.data.stats).best_streak)
            DaySeries.invalidate()
            Heatmap.build(ctx)
            assert.are.same({ 371, 1, 371 }, queries)
            StatsDB.dayShift = function() return 86400 end -- another reading day
            Heatmap.build(ctx)
            assert.are.same({ 371, 1, 371, 371 }, queries)
        end)
    end)

    describe("bounds", function()
        -- A plain day, a six-week month (Aug 2026 from Monday) and a year's end (2028 from Sunday).
        local DATES = {
            { { year = 2026, month = 12, day = 19, wday = 7 }, 2 },
            { { year = 2026, month = 8, day = 30, wday = 1 }, 2 },
            { { year = 2028, month = 12, day = 30, wday = 7 }, 1 },
        }
        local CONFIGS = {
            { range = "year" },
            { range = "year", typical_week = false, month_labels = false },
            { range = "quarter", stat_left = "today_duration", stat_right = "streak" },
            { range = "month", stat_left = "best_streak", stat_right = "streak" },
            { range = "month", typical_week = false, stat_left = "none", stat_right = "none" },
        }

        it("covers a six-week month and a 53-week year", function()
            assert.equals(6, Heatmap.spanFor("month", DATES[2][1], 2).weeks)
            assert.equals(53, Heatmap.spanFor("year", DATES[3][1], 1).weeks)
        end)

        -- Below the emulator's 64 / 134 px a unit, with a column gap off each width; at 0.7 units it
        -- may paint nothing, never outside.
        it("paints everything inside the cell at every width and height", function()
            for _s, screen in ipairs({ { 600, 800, 60 }, { 1264, 1680, 128 } }) do
                local factor = screen[1] / 600
                -- Faces render at their size times the screen's scale, as KOReader's getFace does.
                load({ scale = factor, reference = 1264 / 600, screen_w = screen[1], screen_h = screen[2],
                    text_size = function(text, f)
                        local px = f.size * factor
                        return math.floor(#tostring(text) * px * 0.6 + 0.5), math.floor(px * 1.35 + 0.5)
                    end })
                local act = { days = {}, avg_28 = 30, best_streak = 12 }
                for i = 1, 371 do act.days[i] = { date = "2026-01-01", minutes = (i * 7) % 90 } end
                for _w, sixths in ipairs({ 3, 4, 6 }) do
                    local width = math.floor((screen[1] - 2 * math.floor(14 * factor)) * sixths / 6) - math.floor(8 * factor)
                    for _u, units in ipairs({ 0.7, 1, 2, 3, 4 }) do
                        local height = math.floor(units * screen[3])
                        for _d, date in ipairs(DATES) do
                            for _c, base in ipairs(CONFIGS) do
                                local cfg = {}
                                for key, value in pairs(base) do cfg[key] = value end
                                Heatmap.defaults(cfg)
                                local label = string.format("%dx%d %d/6 %.1fu %s %d-%d", screen[1], screen[2], sixths,
                                    units, cfg.range, date[1].year, date[1].month)
                                local frame, m = Heatmap.paint({ width = width, height = height }, cfg, act,
                                    { today_duration = 3 * 3600 + 25 * 60, streak = 123 }, date[1], date[2])
                                assert.is_true(units < 1 or m.fits, label)
                                local bb = recorder()
                                local x0, y0 = 37, 53
                                frame[1]:paintTo(bb, x0, y0)
                                assert.is_true(not m.fits or #bb.calls > 0, label)
                                for _i, c in ipairs(bb.calls) do
                                    local box = (c[1] == "rect" or c[1] == "border") and 4 or 5
                                    local x, y, w, h = c[2], c[3], c[box], c[box + 1]
                                    assert.is_true(x >= x0 and y >= y0 and x + w <= x0 + width and y + h <= y0 + height,
                                        label .. " " .. c[1] .. " " .. tostring(c[4]) .. " at " .. x .. "," .. y
                                        .. " " .. w .. "x" .. h)
                                end
                            end
                        end
                    end
                end
            end
        end)
    end)
end)
