-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

describe("home activity widget", function()
    local Activity

    local function recorder()
        local bb = { calls = {} }
        function bb:paintRect(x, y, w, h, color) self.calls[#self.calls + 1] = { "rect", x, y, w, h, color } end
        function bb:paintBorder(x, y, w, h, thick, color)
            self.calls[#self.calls + 1] = { "border", x, y, w, h, thick, color }
        end
        return bb
    end

    local function only(bb, op, color)
        local out = {}
        for _i, c in ipairs(bb.calls) do
            if c[1] == op and (color == nil or c[6] == color or (op == "border" and c[7] == color)) then
                out[#out + 1] = c
            end
        end
        return out
    end

    -- Faces render at their size times the screen's scale, as KOReader's getFace does.
    local function load(screen_w, screen_h)
        local factor = (screen_w or 600) / 600
        ZenSpec.replace("common/ui/background", { tile_bg = function(color) return color end })
        ZenSpec.replace("ffi/blitbuffer", {
            COLOR_WHITE = "white", COLOR_LIGHT_GRAY = "light_gray", COLOR_DARK_GRAY = "dark_gray",
            COLOR_GRAY_3 = "gray_3", COLOR_BLACK = "black",
        })
        ZenSpec.fake("device", { screen = {
            scaleBySize = function(_self, v) return math.floor(v * factor + 0.5) end,
            getWidth = function() return screen_w or 600 end,
            getHeight = function() return screen_h or 800 end,
        } })
        ZenSpec.replace("ui/font", { getFace = function(_self, name, size) return { name = name, size = size } end })
        ZenSpec.replace("ui/geometry", { new = function(_self, t) return t end })
        ZenSpec.replace("ui/widget/container/framecontainer", { new = function(_self, t) return t end })
        ZenSpec.replace("ui/widget/textwidget", { new = function(_self, t)
            local px = t.face.size * factor
            local w, h = math.floor(#tostring(t.text) * px * 0.6 + 0.5), math.floor(px * 1.35 + 0.5)
            if t.max_width then w = math.min(w, t.max_width) end
            t.getSize = function() return { w = w, h = h } end
            t.paintTo = function(self, bb, x, y) bb.calls[#bb.calls + 1] = { "text", x, y, self.text, w, h } end
            t.free = function() end
            return t
        end })
        ZenSpec.replace("datetime", { shortDayOfWeekTranslation = {} })
        ZenSpec.fake("gettext")
        ZenSpec.stub(require("common/ui/scale"), { REFERENCE = 1264 / 600 })
        ZenSpec.unload("common/ui/widget_resources")
        ZenSpec.unload("modules/library/home/widgets/activity")
        Activity = require("modules/library/home/widgets/activity")
    end

    -- Monday week start, today the third day; 10 pages and 20 minutes at 09:00 and 14:00.
    local function sample()
        local hours = {}
        for i = 1, 24 do hours[i] = { hour = i - 1, pages = 0, duration = 0 } end
        hours[10] = { hour = 9, pages = 10, duration = 1200 }
        hours[15] = { hour = 14, pages = 4, duration = 600 }
        return { start_day = 2, today_index = 3, hours = hours, week = {
            { date = "2026-12-14", pages = 30, duration = 3600 },
            { date = "2026-12-15", pages = 0, duration = 0 },
            { date = "2026-12-16", pages = 14, duration = 1800 },
        } }
    end
    local STATS = { today_pages = 14, today_duration = 1800, week_pages = 44, week_duration = 111 * 60 }

    before_each(function() load() end)

    it("formats pages and time and normalises its settings", function()
        assert.equals("42 pages", Activity.formatPages(42))
        assert.equals("49 min", Activity.formatTime(49 * 60 + 30))
        assert.equals("1 h 51 min", Activity.formatTime(111 * 60))
        assert.are.same({ show_today = true, show_week = false, measure = "pages" },
            Activity.defaults({ show_today = false, show_week = false, measure = "x" }))
        assert.are.same({ "week_pages", "week_duration" }, Activity.stats_fields({ show_today = false }))
        local cfg = Activity.defaults({})
        local saved = 0
        local items = Activity.settings({ cfg = cfg, save = function() saved = saved + 1 end })
        items[1].callback()
        items[2].callback()
        assert.is_true(cfg.show_today) -- one row always stays
        assert.equals(2, saved)
    end)

    it("reads hours and this week's days once per change of today's stats", function()
        local calls = {}
        ZenSpec.replace("common/data/db_stats", {
            dayShift = function() return 0 end,
            weekStart = function() return 0, 2 end,
            queryHourlyToday = function() calls[#calls + 1] = "hours"; return sample().hours end,
            queryDailySeries = function(days) calls[#calls + 1] = days; return {} end,
        })
        Activity.invalidate()
        local ctx = { width = 400, height = 140, module_cfg = Activity.defaults({}), data = { stats = STATS } }
        Activity.build(ctx)
        Activity.build(ctx)
        local wday = os.date("*t").wday
        assert.are.same({ "hours", (wday - 2) % 7 + 1 }, calls)
        ctx.data.stats = { today_pages = 15, today_duration = 1900, week_pages = 45, week_duration = 1 }
        Activity.build(ctx)
        assert.equals(4, #calls)
        Activity.invalidate()
        ctx.module_cfg.show_week = false
        Activity.build(ctx)
        assert.are.same("hours", calls[5])
        assert.equals(5, #calls)
        -- A week-only card follows the week's stats too.
        Activity.invalidate()
        ctx.module_cfg = Activity.defaults({ show_today = false })
        ctx.data.stats = { week_pages = 45, week_duration = 1 }
        Activity.build(ctx)
        ctx.data.stats = { week_pages = 46, week_duration = 2 }
        Activity.build(ctx)
        assert.equals(7, #calls)
        assert.are_not.equal("hours", calls[7])
    end)

    it("draws the hours, this week with today outlined and days to come dashed, and the totals", function()
        local frame, rows = Activity.paint({ width = 560, height = 200 }, Activity.defaults({}), sample(), STATS)
        local bb = recorder()
        frame[1]:paintTo(bb, 0, 0)
        local texts = {}
        for _i, c in ipairs(only(bb, "text")) do texts[c[4]] = true end
        assert.is_true(texts["14 pages"] and texts["30 min"] and texts["44 pages"] and texts["1 h 51 min"])
        assert.is_true(texts["TODAY"] and texts["THIS WEEK"])
        assert.is_true(texts["12"] and texts["M"])
        assert.is_true(rows[1].fit.axis and rows[1].fit.stacked)
        -- Two hour bars and Monday (Tuesday is empty), today's fill inside its black outline.
        assert.equals(3, #only(bb, "rect", "dark_gray") + (os.date("*t").hour == 9 and 1 or 0)
            + (os.date("*t").hour == 14 and 1 or 0))
        assert.equals(5, #only(bb, "rect", "black") - (os.date("*t").hour == 9 and 1 or 0)
            - (os.date("*t").hour == 14 and 1 or 0)) -- the fill and the outline's four sides
        assert.is_true(#only(bb, "rect", "light_gray") > 4 * 4) -- four dashed boxes and the baselines
    end)

    it("keeps every bar flat at the foot and gently rounded at the top, in the accent", function()
        local fills, borders = {}, {}
        ZenSpec.stub(require("common/ui/chart_ink"), {
            roundedBars = function() return true end,
            tint = function(share) return "accent " .. share end,
            fill = function(_bb, _x, y, w, h, color, r, top_only)
                fills[#fills + 1] = { foot = y + h, w = w, h = h, color = color, r = r, top_only = top_only }
            end,
            border = function(_bb, _x, y, w, h, _bw, color, r, top_only)
                borders[#borders + 1] = { foot = y + h, w = w, h = h, color = color, r = r, top_only = top_only }
            end,
        })
        for _i, height in ipairs({ 60, 130, 200, 500 }) do
            fills, borders = {}, {}
            local frame = Activity.paint({ width = 560, height = height }, Activity.defaults({}), sample(), STATS)
            frame[1]:paintTo(recorder(), 0, 0)
            assert.equals(4, #fills) -- two hours, Monday, today
            assert.equals(1, #borders)
            assert.equals("accent 1", borders[1].color)
            assert.equals("accent 1", fills[4].color)
            assert.equals("accent 0.55", fills[3].color)
            assert.equals(borders[1].foot, fills[4].foot)
            fills[5] = borders[1]
            for _k, bar in ipairs(fills) do
                assert.is_true(bar.top_only)
                assert.is_true(bar.r <= math.min(bar.w, bar.h) / 4)
            end
        end
    end)

    it("puts the values on one line and drops the axis in a short row", function()
        local _frame, rows = Activity.paint({ width = 380, height = 60 }, Activity.defaults({}), sample(), STATS)
        for _i, row in ipairs(rows) do
            assert.is_table(row.fit)
            assert.is_false(row.fit.axis)
        end
        assert.is_false(rows[1].fit.stacked)
    end)

    it("paints everything inside the cell at every width and height", function()
        local CONFIGS = { {}, { show_week = false }, { show_today = false, measure = "time" } }
        -- Below the emulator's 64 / 134 px a unit, with a column gap off each width; at 0.7 units a
        -- row may stay empty, never spill.
        for _s, screen in ipairs({ { 600, 800, 60 }, { 1264, 1680, 128 } }) do
            load(screen[1], screen[2])
            local factor = screen[1] / 600
            local unit = screen[3]
            for _w, sixths in ipairs({ 4, 6 }) do
                local width = math.floor((screen[1] - 2 * math.floor(14 * factor)) * sixths / 6) - math.floor(8 * factor)
                for _u, units in ipairs({ 0.7, 1, 2, 3, 4 }) do
                    for _c, base in ipairs(CONFIGS) do
                        local cfg = {}
                        for key, value in pairs(base) do cfg[key] = value end
                        Activity.defaults(cfg)
                        local label = string.format("%dx%d %d/6 %.1fu #%d", screen[1], screen[2], sixths, units, _c)
                        local height = math.floor(units * unit)
                        local frame, rows = Activity.paint({ width = width, height = height }, cfg, sample(), STATS)
                        for _i, row in ipairs(rows) do assert.is_true(units < 1 or row.fit ~= nil, label) end
                        local bb, x0, y0 = recorder(), 37, 53
                        frame[1]:paintTo(bb, x0, y0)
                        for _i, c in ipairs(bb.calls) do
                            local box = (c[1] == "rect" or c[1] == "border") and 4 or 5
                            local x, y, w, h = c[2], c[3], c[box], c[box + 1]
                            assert.is_true(x >= x0 and y >= y0 and x + w <= x0 + width and y + h <= y0 + height,
                                label .. " " .. c[1] .. " " .. tostring(c[4]) .. " at " .. x .. "," .. y .. " " .. w .. "x" .. h)
                        end
                    end
                end
            end
        end
    end)
end)
