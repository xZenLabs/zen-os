-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Reading activity: today's reading per hour and this week's per day as small bar charts, each
-- with its pages and time at the right.
local Background = require("common/ui/background")
local ChartInk = require("common/ui/chart_ink")
local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Font = require("ui/font")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local Scale = require("common/ui/scale")
local TextWidget = require("ui/widget/textwidget")
local WidgetResources = require("common/ui/widget_resources")
local datetime = require("datetime")
local T = require("ffi/util").template
local _ = require("gettext")

local M = {
    id = "activity",
    label = _("Reading activity"),
    size = { units = 2 },
    min_units = 1,
    widths = { 4, 6 },
    multiple = true,
    date_dependent = true,
}

local VALUE_MAX, VALUE_MIN = 14, 5
local BAR = Blitbuffer.COLOR_DARK_GRAY
local NOW_BAR = Blitbuffer.COLOR_BLACK
local EDGE = Blitbuffer.COLOR_LIGHT_GRAY
local WDAYS = { "Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat" }

local function S(v) return Device.screen:scaleBySize(v) end
local function face(n) return Font:getFace("smallinfofont", Scale.font(n)) end

local function weekday_letter(i) -- i = 1 is Sunday
    local name = datetime.shortDayOfWeekTranslation[WDAYS[i]] or WDAYS[i]
    return name:match("^[%z\1-\127\194-\244][\128-\191]*") or name
end

function M.formatPages(pages)
    return tostring(math.floor(tonumber(pages) or 0)) .. " " .. _("pages")
end

function M.formatTime(seconds)
    local minutes = math.floor((tonumber(seconds) or 0) / 60)
    if minutes < 60 then return T(_("%1 min"), minutes) end
    return T(_("%1 h %2 min"), math.floor(minutes / 60), minutes % 60)
end

-- Hours and this week's days, read once per change of Home's today stats (or per minute
-- without them) and dropped by invalidate().
local cache

function M.invalidate()
    cache = nil
end

function M.data(stats, want_hours, want_week)
    local StatsDB = require("common/data/db_stats")
    local shift = StatsDB.dayShift()
    local now_ts = os.time() - shift
    local moved = type(stats) == "table" and table.concat({ tostring(stats.today_duration), tostring(stats.today_pages),
        tostring(stats.week_duration), tostring(stats.week_pages) }, "/") or tostring(math.floor(os.time() / 60))
    local key = os.date("%Y-%m-%d", now_ts) .. "|" .. shift .. "|" .. moved
    if not (cache and cache.key == key) then
        local now = os.date("*t", now_ts)
        local start_day = select(2, StatsDB.weekStart(now))
        cache = { key = key, start_day = start_day,
            today_index = (now.wday - start_day) % 7 + 1 }
    end
    if want_hours and not cache.hours then cache.hours = StatsDB.queryHourlyToday() end
    if want_week and not cache.week then cache.week = StatsDB.queryDailySeries(cache.today_index) end
    return cache
end

-- Width and height of `str` in `f`, cached per face.
local function text_prober()
    local sizes = {}
    return function(str, f, bold)
        local key = tostring(f) .. (bold and "b" or "") .. str
        local hit = sizes[key]
        if not hit then
            local w = TextWidget:new{ text = str, face = f, bold = bold }
            local size = w:getSize()
            WidgetResources.free(w)
            hit = { size.w or 0, size.h or 1 }
            sizes[key] = hit
        end
        return hit[1], hit[2]
    end
end

-- The largest type whose values fit a row: two lines, else one. The label goes above the chart
-- and the axis under it while there is room. Nil when nothing fits.
function M.fitRow(rw, rh, values, min_chart_w, want_axis, probe)
    for _i, stacked in ipairs({ true, false }) do
        for vs = VALUE_MAX, VALUE_MIN, -1 do
            local vf = face(vs)
            local w1, vh = probe(values[1], vf, true)
            local w2 = probe(values[2], vf)
            local values_w = stacked and math.max(w1, w2) or w1 + S(8) + w2
            local chart_w = rw - values_w - S(10)
            if (stacked and 2 * vh or vh) <= rh and chart_w >= min_chart_w then
                local lf = face(math.max(VALUE_MIN, math.floor(vs * 0.7)))
                local lh = select(2, probe("A", lf))
                local r = { value_face = vf, label_face = lf, stacked = stacked, value_h = vh,
                    values_w = values_w, chart_w = chart_w, label_h = lh }
                r.label = lh + S(2) + S(8) <= rh
                local chart_top = r.label and lh + S(2) or 0
                r.axis = want_axis and rh - chart_top - lh - S(1) >= S(10)
                r.chart_y = chart_top
                r.chart_h = rh - chart_top - (r.axis and lh + S(1) or 0)
                return r
            end
        end
    end
end

-- A dashed outline, for days still to come.
local function dashed_box(bb, x, y, w, h, color)
    local dash = math.max(1, S(3))
    for dx = 0, w - 1, 2 * dash do
        local dw = math.min(dash, w - dx)
        bb:paintRect(x + dx, y, dw, 1, color)
        bb:paintRect(x + dx, y + h - 1, dw, 1, color)
    end
    for dy = 0, h - 1, 2 * dash do
        local dh = math.min(dash, h - dy)
        bb:paintRect(x, y + dy, 1, dh, color)
        bb:paintRect(x + w - 1, y + dy, 1, dh, color)
    end
end

local function row_specs(cfg, data, stats)
    local key = cfg.measure == "time" and "duration" or "pages"
    local rows = {}
    if cfg.show_today then
        local bars, pages, seconds, now_index = {}, 0, 0, nil
        local now_hour = os.date("*t").hour
        for i, bucket in ipairs(data.hours) do
            bars[i] = bucket[key] or 0
            pages, seconds = pages + bucket.pages, seconds + bucket.duration
            if bucket.hour == now_hour then now_index = i end
        end
        local ticks = {}
        for i, bucket in ipairs(data.hours) do
            if bucket.hour % 6 == 0 then ticks[#ticks + 1] = { i, string.format("%02d", bucket.hour) } end
        end
        rows[#rows + 1] = {
            label = _("TODAY"), bars = bars, now_index = now_index, ticks = ticks, min_chart_w = S(48),
            values = { M.formatPages(stats and stats.today_pages or pages),
                M.formatTime(stats and stats.today_duration or seconds) },
        }
    end
    if cfg.show_week then
        local bars, pages, seconds, ticks = {}, 0, 0, {}
        for i = 1, 7 do
            local day = data.week[i]
            bars[i] = day and (day[key] or 0) or -1
            if day then pages, seconds = pages + day.pages, seconds + day.duration end
            ticks[i] = { i, weekday_letter((data.start_day + i - 2) % 7 + 1) }
        end
        rows[#rows + 1] = {
            label = _("THIS WEEK"), bars = bars, today_index = data.today_index, ticks = ticks, week = true,
            min_chart_w = S(28),
            values = { M.formatPages(stats and stats.week_pages or pages),
                M.formatTime(stats and stats.week_duration or seconds) },
        }
    end
    return rows
end

function M.paint(ctx, cfg, data, stats)
    local width, height = ctx.width, ctx.height
    local probe = text_prober()
    local rows = row_specs(cfg, data, stats)
    local pad_x, pad_y = S(8), S(4)
    local gap = math.min(S(8), math.floor(height * 0.06))
    local rw = width - 2 * pad_x
    local rh = math.floor((height - 2 * pad_y - gap * (#rows - 1)) / #rows)
    local resources = {}
    local function text(str, f, bold, max_w)
        local w = TextWidget:new{ text = str, face = f, bold = bold,
            max_width = max_w, truncate_with_ellipsis = max_w and true or nil }
        resources[#resources + 1] = w
        local size = w:getSize()
        return { widget = w, w = math.min(size.w or 0, max_w or math.huge), h = size.h or 0 }
    end
    for i, row in ipairs(rows) do
        row.y = pad_y + (i - 1) * (rh + gap)
        row.fit = rh > 0 and M.fitRow(rw, rh, row.values, row.min_chart_w, true, probe) or nil
        local fit = row.fit
        if fit then
            row.v1 = text(row.values[1], fit.value_face, true)
            row.v2 = text(row.values[2], fit.value_face)
            row.title = fit.label and text(row.label, fit.label_face, false, fit.chart_w) or nil
            if fit.axis then
                row.tick_labels = {}
                for _k, tick in ipairs(row.ticks) do
                    row.tick_labels[#row.tick_labels + 1] = { tick[1], text(tick[2], fit.label_face) }
                end
            end
        end
    end

    local function paint_values(bb, x, y, row)
        local fit = row.fit
        local right = x + rw
        if fit.stacked then
            local top = y + math.floor((rh - 2 * fit.value_h) / 2)
            row.v1.widget:paintTo(bb, right - row.v1.w, top)
            row.v2.widget:paintTo(bb, right - row.v2.w, top + fit.value_h)
        else
            local top = y + math.floor((rh - fit.value_h) / 2)
            row.v2.widget:paintTo(bb, right - row.v2.w, top)
            row.v1.widget:paintTo(bb, right - row.v2.w - S(8) - row.v1.w, top)
        end
    end

    -- Accent bars with the current one in full and the rest lighter, else grays.
    local bar_ink, now_ink = ChartInk.tint(0.55) or BAR, ChartInk.tint(1) or NOW_BAR
    local rounded = ChartInk.roundedBars()

    local function paint_chart(bb, x, y, row)
        local fit = row.fit
        local cx, cy, cw, ch = x, y + fit.chart_y, fit.chart_w, fit.chart_h
        local n = #row.bars
        local pitch = cw / n
        local max = 0
        for _k, v in ipairs(row.bars) do max = math.max(max, v) end
        bb:paintRect(cx, cy + ch - 1, cw, 1, EDGE)
        for k, v in ipairs(row.bars) do
            local x0 = cx + math.floor((k - 1) * pitch)
            local slot = math.floor(k * pitch) - math.floor((k - 1) * pitch)
            local bw = row.week and math.max(1, math.floor(slot * 0.6)) or math.max(1, slot - math.max(1, S(1)))
            local bx = x0 + math.floor((slot - bw) / 2)
            local bh = v > 0 and max > 0 and math.max(S(2), math.floor((ch - 1) * v / max)) or 0
            -- Only tops round, and gently: never a dome on a narrow or short bar.
            local function corner(h) return rounded and math.min(math.floor(math.min(bw, h) / 4), S(6)) or 0 end
            if v < 0 then
                dashed_box(bb, bx, cy, bw, ch, EDGE)
            elseif row.week and k == row.today_index then
                ChartInk.fill(bb, bx, cy + ch - bh, bw, bh, now_ink, corner(bh), true)
                ChartInk.border(bb, bx, cy, bw, ch, math.max(1, S(1)), now_ink, corner(ch), true)
            elseif bh > 0 then
                ChartInk.fill(bb, bx, cy + ch - bh, bw, bh, k == row.now_index and now_ink or bar_ink, corner(bh), true)
            end
        end
        if row.tick_labels then
            local ly, last_right = cy + ch + S(1), -math.huge
            for _k, tick in ipairs(row.tick_labels) do
                local lbl = tick[2]
                local center = cx + math.floor((tick[1] - 0.5) * pitch)
                local lx = math.max(cx, math.min(center - math.floor(lbl.w / 2), cx + cw - lbl.w))
                if lx >= last_right + S(4) then
                    lbl.widget:paintTo(bb, lx, ly)
                    last_right = lx + lbl.w
                end
            end
        end
    end

    local content = WidgetResources.managedPaintWidget{
        dimen = Geom:new{ w = width, h = height },
        resources = resources,
        paintTo = function(_self, bb, x, y)
            for _i, row in ipairs(rows) do
                if row.fit then
                    local ry = y + row.y
                    if row.title then row.title.widget:paintTo(bb, x + pad_x, ry) end
                    paint_chart(bb, x + pad_x, ry, row)
                    paint_values(bb, x + pad_x, ry, row)
                end
            end
        end,
    }
    return FrameContainer:new{
        width = width, height = height, padding = 0, bordersize = 0,
        background = Background.tile_bg(Blitbuffer.COLOR_WHITE),
        content,
    }, rows
end

function M.defaults(mcfg)
    mcfg.show_today = mcfg.show_today ~= false
    mcfg.show_week = mcfg.show_week ~= false
    if not (mcfg.show_today or mcfg.show_week) then mcfg.show_today = true end
    mcfg.measure = mcfg.measure == "time" and "time" or "pages"
    return mcfg
end

function M.stats_fields(mcfg)
    local fields = {}
    if mcfg.show_today ~= false then fields[#fields + 1] = "today_pages"; fields[#fields + 1] = "today_duration" end
    if mcfg.show_week ~= false then fields[#fields + 1] = "week_pages"; fields[#fields + 1] = "week_duration" end
    return fields
end

function M.build(ctx)
    local cfg = type(ctx.module_cfg) == "table" and ctx.module_cfg or M.defaults({})
    local stats = type(ctx.data) == "table" and ctx.data.stats or nil
    return (M.paint(ctx, cfg, M.data(stats, cfg.show_today, cfg.show_week), stats))
end

function M.settings(item)
    local Items = require("modules/settings/items")
    local cfg = item.cfg
    local function save(touchmenu_instance)
        M.defaults(cfg)
        item.save(true)
        if touchmenu_instance and touchmenu_instance.updateItems then touchmenu_instance:updateItems() end
    end
    return {
        Items.toggle{ text = _("Today"), cfg = cfg, key = "show_today", default_on = true,
            keep_menu_open = true, on_change = save },
        Items.toggle{ text = _("This week"), cfg = cfg, key = "show_week", default_on = true,
            keep_menu_open = true, on_change = save },
        {
            text_func = function()
                return string.format("%s %s", _("Bars:"), cfg.measure == "time" and _("Time") or _("Pages"))
            end,
            sub_item_table = Items.radios{ cfg = cfg, key = "measure", on_change = save,
                options = { { "pages", _("Pages") }, { "time", _("Time") } } },
        },
    }
end

return M
