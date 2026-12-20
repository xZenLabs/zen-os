-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

describe("home streak widget", function()
    local Streak, created, series, queried, dots

    -- Text is 6 px a character and twice its font size tall.
    local function class(kind)
        return { new = function(_self, o)
            o.kind = kind
            if kind == "text" then o.width, o.height = #o.text * 6, o.face.size * 2 end
            o.getSize = function(self) return { w = self.width, h = self.height } end
            o.paintTo = function(self, _bb, x, y) self.at = { x = x, y = y } end
            o.free = function(self) self.freed = true end
            created[#created + 1] = o
            return o
        end }
    end

    local function shown(text)
        for _i, widget in ipairs(created) do
            if widget.text == text and not widget.freed then return widget end
        end
    end

    local function icon()
        for _i, widget in ipairs(created) do
            if widget.kind == "icon" and not widget.freed then return widget end
        end
    end

    -- The tile and what it paints at 0,0: filled and outlined dots by x.
    local function build(width, height, streak)
        created = {}
        local stats = { streak = streak, today_duration = 60 }
        local frame = Streak.build({ width = width, height = height, data = { stats = stats } })
        dots = { filled = {}, empty = {} }
        frame[1]:paintTo({}, 0, 0)
        assert.equals(stats, queried)
        return frame
    end

    before_each(function()
        created = {}
        -- Read on the last three days and one a week ago, which is outside the seven shown.
        series = { days = {} }
        for i = 1, 10 do series.days[i] = { date = "d" .. i, minutes = (i >= 8 or i == 3) and 20 or 0 } end
        ZenSpec.replace("modules/library/home/day_series", { get = function(stats)
            queried = stats
            return series
        end })
        ZenSpec.replace("common/ui/background", { tile_bg = function() return "tile" end })
        ZenSpec.replace("ffi/blitbuffer", { COLOR_BLACK = "black", COLOR_WHITE = "white" })
        ZenSpec.replace("ui/geometry", { new = function(_self, o) return o end })
        ZenSpec.replace("ui/widget/textwidget", class("text"))
        ZenSpec.replace("ui/widget/iconwidget", class("icon"))
        ZenSpec.replace("ui/widget/container/framecontainer", class("frame"))
        ZenSpec.fake("device")
        ZenSpec.fake("gettext")
        ZenSpec.replace("ui/font", { getFace = function(_self, _name, size) return { size = size } end })
        ZenSpec.replace("common/ui/scale", { font = function(n) return n end })
        ZenSpec.replace("common/ui/chart_ink", {
            tint = function() return nil end,
            fill = function(_bb, x, y, w, _h, color, r) dots.filled[#dots.filled + 1] = { x = x, y = y, w = w, color = color, r = r } end,
            border = function(_bb, x, y, w) dots.empty[#dots.empty + 1] = { x = x, y = y, w = w } end,
        })
        ZenSpec.replace("common/ui/icons/icon_utils", {
            pluginDir = function() return "icons" end,
            resolveIcon = function(_dir, name) return name .. ".svg" end,
        })
        ZenSpec.unload("common/ui/widget_resources")
        ZenSpec.unload("modules/library/home/widgets/streak")
        Streak = require("modules/library/home/widgets/streak")
    end)

    it("is a small tile down to a third of the page, fed by the streak and today's reading", function()
        assert.equals("streak", Streak.id)
        assert.equals("xs", Streak.size)
        assert.are.same({ 2, 3, 6 }, Streak.widths)
        assert.is_true(Streak.date_dependent)
        assert.are.same({ "streak", "today_duration" }, Streak.stats_fields())
    end)

    it("shows a label, the count and the last seven days as dots when tall", function()
        local frame = build(300, 120, 3)
        assert.equals("streak", frame.zen_id)
        local label, count = shown("Streak"), shown("3 days")
        assert.equals(8, label.at.y)
        assert.equals(20, count.face.size)
        assert.is_true(count.bold)
        assert.equals(8, count.at.x) -- from the left under the label
        assert.is_true(count.at.y >= label.at.y + label.height)
        assert.equals(3, #dots.filled)
        assert.equals(4, #dots.empty)
        assert.equals("black", dots.filled[1].color)
        assert.equals(math.floor(dots.filled[1].w / 2), dots.filled[1].r)
        -- Oldest first: the days read are the last three, along the bottom.
        assert.is_true(dots.empty[4].x < dots.filled[1].x)
        assert.equals(120 - 8, dots.filled[1].y + dots.filled[1].w)
        assert.equals(icon().height, icon().width)
        assert.is_true(icon().at.x < label.at.x)
    end)

    it("puts the count with its flame beside the dots when short", function()
        build(300, 50, 3)
        assert.is_nil(shown("Streak"))
        local count = shown("3 days")
        assert.is_true(count.face.size >= 12 and count.face.size < 20)
        assert.equals(8, icon().at.x)
        assert.equals(icon().at.x + icon().width + 4, count.at.x)
        assert.equals(300 - 8, dots.filled[3].x + dots.filled[3].w)
        assert.is_true(dots.empty[1].x > count.at.x + count.width)
        -- Level with the middle of the count.
        assert.is_true(math.abs(count.at.y * 2 + count.height - dots.filled[1].y * 2 - dots.filled[1].w) <= 1)
    end)

    it("centres the count over the dots when narrow", function()
        build(100, 50, 3)
        assert.is_nil(shown("Streak"))
        local count, first, last = shown("3 days"), dots.empty[1], dots.filled[3]
        assert.is_true(math.abs(100 - (icon().at.x + count.at.x + count.width)) <= 1)
        assert.is_true(math.abs(100 - (first.x + last.x + last.w)) <= 1)
        assert.is_true(first.x >= 8)
        assert.is_true(first.y >= count.at.y + count.height)
        assert.is_true(last.y + last.w <= 50 - 8)
    end)

    it("counts one day in the singular and none as zero days", function()
        build(300, 120, 1)
        assert.is_table(shown("1 day"))
        build(300, 120, nil)
        assert.is_table(shown("0 days"))
        assert.equals(3, #dots.filled)
    end)

    it("frees what it built", function()
        local frame = build(300, 50, 3)
        frame[1]:free()
        for _i, widget in ipairs(created) do
            if widget.kind ~= "frame" then assert.is_true(widget.freed) end
        end
    end)
end)
