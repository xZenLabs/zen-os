-- Reading heatmap: the year, three months or month as one shaded cell per day, from the
-- statistics day series. Ported from zenos-heatmap v0.1.3 (github.com/Pixxel123/zenos-heatmap):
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

local Background = require("common/ui/background")
local Blitbuffer = require("ffi/blitbuffer")
local DateFormat = require("common/core/date_format")
local Device = require("device")
local Font = require("ui/font")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local IconWidget = require("ui/widget/iconwidget")
local Scale = require("common/ui/scale")
local TextWidget = require("ui/widget/textwidget")
local WidgetResources = require("common/ui/widget_resources")
local datetime = require("datetime")
local icon_utils = require("common/ui/icons/icon_utils")
local T = require("ffi/util").template
local _ = require("gettext")

local M = {
    id = "heatmap",
    label = _("Reading heatmap"),
    size = { units = 2 },
    min_units = 1,
    widths = { 3, 4, 6 },
    multiple = true,
    date_dependent = true,
}

-- Three greys plus white: COLOR_GRAY and COLOR_LIGHT_GRAY are too close on e-ink at these sizes.
local FILL_EDGE = Blitbuffer.COLOR_LIGHT_GRAY
local FILL_LIGHT = Blitbuffer.COLOR_GRAY
local FILL_MID = Blitbuffer.COLOR_GRAY_5
local FILL_BIG = Blitbuffer.COLOR_BLACK
local TEXT_MUTED = Blitbuffer.COLOR_GRAY_3
local FILLS = { [1] = FILL_LIGHT, [2] = FILL_MID, [3] = FILL_BIG }
local FILL_EMPTY = Blitbuffer.COLOR_GRAY_E or FILL_EDGE

-- Colour screens: each level blends the colour over white by its share.
M.COLORS = {
    rose = { 0xB4, 0x5C, 0x68 }, green = { 0x3A, 0x8F, 0x55 }, blue = { 0x3F, 0x6F, 0xB8 },
    purple = { 0x7A, 0x5C, 0xB0 }, orange = { 0xD0, 0x7A, 0x30 },
}
local LEVEL_SHARE = { 0.3, 0.6, 1 }
local HEADER_FACE = 12

local AVERAGE_WEEKS = 12
local VALUE_SIZE = 18 -- Reading stats' automatic maximum
local MIN_VALUE_SIZE = 8
local MONTH_FACE = 7  -- month labels; the row letters never outgrow them
local LETTER_FACE = 11 -- the calendar's column letters, as the stat captions
local TRACK_MAX = 36
local SEP_CLEAR = 12

local WDAYS = { "Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat" }
local MONTHS_SHORT = { "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec" }
local RANGE_STEPS = { year = { "year", "quarter", "month" }, quarter = { "quarter", "month" }, month = { "month" } }
local HOME_STATS = { today_pages = true, today_duration = true, streak = true, week_pages = true, week_duration = true }
local STAT_ORDER = { "today_pages", "today_duration", "streak", "best_streak", "week_pages", "week_duration",
    "period_days", "none" }

local flame_icon = icon_utils.resolveIcon(icon_utils.pluginDir(), "flame")

local function S(v) return Device.screen:scaleBySize(v) end
local function face(n) return Font:getFace("smallinfofont", Scale.font(n)) end

-- First letter of the localized short weekday; i = 1 is Sunday.
local function weekday_letter(i)
    local name = datetime.shortDayOfWeekTranslation[WDAYS[i]] or WDAYS[i]
    return name:match("^[%z\1-\127\194-\244][\128-\191]*") or name
end

-- What a stat slot beside the graph shows, from Home stats `s` and the series extras `x`.
M.FIELDS = {
    streak = { icon = true, value = function(s) return tostring(s.streak or 0) end, caption = _("day streak") },
    best_streak = { value = function(_s, x) return tostring(x.best_streak or 0) end, caption = _("best streak") },
    period_days = { value = function(_s, x) return tostring(x.period_days or 0) end, caption = _("days read") },
    today_pages = { value = function(s) return tostring(s.today_pages or 0) end, caption = _("pages today") },
    today_duration = { value = function(s) return DateFormat.duration(s.today_duration) end, caption = _("read today") },
    week_pages = { value = function(s) return tostring(s.week_pages or 0) end, caption = _("pages this week") },
    week_duration = { value = function(s) return DateFormat.duration(s.week_duration) end, caption = _("this week") },
}

-- 0 none, 1 light, 2 normal, 3 big. Relative mode compares with the reader's own baseline;
-- absolute is also the fallback without history.
function M.classify(minutes, baseline, mode)
    minutes = tonumber(minutes) or 0
    if minutes <= 0 then return 0 end
    baseline = tonumber(baseline) or 0
    if mode == "relative" and baseline > 0 then
        if minutes < baseline * 0.5 then return 1 end
        if minutes <= baseline * 1.25 then return 2 end
        return 3
    end
    if minutes < 15 then return 1 end
    if minutes <= 60 then return 2 end
    return 3
end

-- Mean minutes per weekday column over the last `weeks` weeks (zero days count), as a share of
-- the busiest. `days` runs oldest to today; columns are 0..6 from the week start.
function M.weekdayShares(days, today_col, weeks)
    weeks = weeks or AVERAGE_WEEKS
    local sum, count = {}, {}
    for col = 0, 6 do sum[col], count[col] = 0, 0 end
    local n = #days
    for back = 0, math.min(n - 1, weeks * 7 - 1) do
        local col = (today_col - back) % 7
        sum[col] = sum[col] + (tonumber(days[n - back].minutes) or 0)
        count[col] = count[col] + 1
    end
    local raw, max = {}, 0
    for col = 0, 6 do
        raw[col] = count[col] > 0 and sum[col] / count[col] or 0
        if raw[col] > max then max = raw[col] end
    end
    local shares = {}
    for col = 0, 6 do shares[col] = max > 0 and raw[col] / max or 0 end
    return shares, raw
end

-- Column of a weekday from the week start (both 1 = Sunday .. 7 = Saturday).
function M.weekdayCol(wday, start)
    return (wday - start) % 7
end

-- Calendar shape of whole months: the first day's column, length, weeks spanned and where each
-- month starts. Month numbers outside 1..12 roll over.
function M.spanShape(year, month_from, month_to, start)
    local first_ts = os.time{ year = year, month = month_from, day = 1, hour = 12 }
    local last_ts = os.time{ year = year, month = month_to + 1, day = 0, hour = 12 }
    local first = os.date("*t", first_ts)
    local days = math.floor((last_ts - first_ts) / 86400 + 0.5) + 1
    local first_col = M.weekdayCol(first.wday, start)
    local months = {}
    for month = month_from, month_to do
        local ts = os.time{ year = year, month = month, day = 1, hour = 12 }
        local short = MONTHS_SHORT[os.date("*t", ts).month]
        months[#months + 1] = {
            day = math.floor((ts - first_ts) / 86400 + 0.5) + 1,
            label = datetime.shortMonthTranslation[short] or short,
        }
    end
    return { first_col = first_col, days = days, weeks = math.ceil((first_col + days) / 7),
        start_ts = first_ts, start_date = os.date("%Y-%m-%d", first_ts), months = months }
end

function M.spanFor(range, now, start)
    if range == "quarter" then return M.spanShape(now.year, now.month - 2, now.month, start) end
    if range == "month" then return M.spanShape(now.year, now.month, now.month, start) end
    return M.spanShape(now.year, 1, 12, start)
end

-- Level fills and the empty-day fill: grays, or the chosen colour on a colour screen.
local function level_fills(cfg)
    local rgb = require("common/ui/accent").isSupported() and M.COLORS[cfg.color]
    if not rgb then return FILLS, FILL_EMPTY end
    local fills = {}
    for level, share in ipairs(LEVEL_SHARE) do
        local function mix(c) return math.floor(255 - (255 - c) * share + 0.5) end
        fills[level] = Blitbuffer.ColorRGB32(mix(rgb[1]), mix(rgb[2]), mix(rgb[3]), 0xFF)
    end
    return fills, Blitbuffer.ColorRGB32(0xE6, 0xE6, 0xE6, 0xFF)
end

-- A filled rect, rounded by r, in a gray or an RGB colour.
local function fill_rect(bb, x, y, w, h, color, r)
    local rgb = Blitbuffer.isColor8 and not Blitbuffer.isColor8(color)
    if r > 0 and bb.paintRoundedRect then
        if rgb then bb:paintRoundedRectRGB32(x, y, w, h, color, r) else bb:paintRoundedRect(x, y, w, h, color, r) end
    elseif rgb then
        bb:paintRectRGB32(x, y, w, h, color)
    else
        bb:paintRect(x, y, w, h, color)
    end
end

local function cell_radius(w, h)
    return math.floor(math.min(w, h) / 4)
end

-- Width and height of `str` in `f`, cached per face.
local function text_prober()
    local cache = {}
    return function(str, f, bold)
        local for_face = cache[f]
        if not for_face then for_face = {}; cache[f] = for_face end
        local key = (bold and "b" or "") .. tostring(str)
        local hit = for_face[key]
        if hit then return hit[1], hit[2] end
        local w = TextWidget:new{ text = str, face = f, bold = bold }
        local size = w:getSize()
        WidgetResources.free(w)
        for_face[key] = { size.w or 0, size.h or 1 }
        return size.w or 0, size.h or 1
    end
end

-- A face whose capitals fit between rows (a capital is ~3/4 of the face's pixel size), capped
-- at face size `cap` (the month labels').
local function row_face_for(pitch, cap)
    local f = Scale.factor()
    local px = math.max(6 * f, math.min(Scale.font(cap or MONTH_FACE) * f, (pitch - S(2)) / 0.75))
    return Font:getFace("smallinfofont", Scale.fontFromPx(px))
end

-- The typical week's track beside a graph: three cells wide, within limits.
local function track_width(m, cell, gap)
    return m.typical and math.max(S(18), math.min(S(TRACK_MAX), 3 * cell + 2 * gap)) or 0
end

-- Left of a graph: the weekday letters, then with the typical week its track, a gap, a hairline and a gap.
local function left_block_w(m)
    return m.letter_w + S(5) + (m.typical and (S(TRACK_MAX) + S(6) + S(1) + S(6)) or 0)
end

-- Two stat cells beside a graph: slot 2 centred between graph and slot 3 (flush right), dividers
-- midway. Wide enough once each divider keeps SEP_CLEAR from its neighbours.
local function place_row_a(m, row_w)
    m.row_w = row_w
    m.cell3_x = row_w - m.right_w
    m.cell2_x = m.cell1_w + m.cell_gap
    m.cell2_w = m.cell3_x - m.cell_gap - m.cell2_x
    m.mid_x = m.cell2_x + math.floor((m.cell2_w - m.mid_w) / 2)
    m.sep1_x = math.floor((m.cell1_w + m.mid_x) / 2)
    m.sep2_x = math.floor((m.mid_x + m.mid_w + m.cell3_x) / 2)
    if m.mid_w == 0 then m.sep1_x = math.floor((m.cell1_w + m.cell3_x) / 2) end
    m.fits_w = m.cell2_w - m.mid_w >= 2 * math.max(0, 2 * S(SEP_CLEAR) - m.cell_gap)
end

-- A face that shrinks with the cells: `face_for(pitch)`, `by_h(text_h)` the cell the row allows
-- beside text that tall. Two passes settle it.
local function fit_face(m, gap, face_for, by_h)
    local cell = by_h(0)
    local f, h
    for _pass = 1, 2 do
        f = face_for(math.max(S(4), cell) + gap)
        h = select(2, m.probe("W", f))
        cell = by_h(h)
    end
    return f, h
end

-- Month labels under a row graph: in their own face while that costs the cells nothing, else in
-- one following the row pitch. 0 with them off.
local function month_labels_h(m, cfg, cell_max, gap, by_h)
    m.labels = cfg.month_labels ~= false
    if not m.labels then return 0 end
    local labels_h = S(3) + m.month_label_h
    if by_h(labels_h) < cell_max then
        local f, h = fit_face(m, gap, row_face_for, function(lh) return by_h(S(3) + lh) end)
        m.month_face, labels_h = f, S(3) + h
    end
    return labels_h
end

-- Year: week columns with letters and track at the left. A short row shrinks the cells under the
-- labels to S(3), drops the labels only below that, then shrinks to S(4) and closes the gaps.
local function layout_year(m, cfg, avail_h)
    local cols = m.span.weeks
    local labels_wanted = cfg.month_labels ~= false
    m.gap = S(2)
    m.left_w = left_block_w(m)
    local graph_w = m.inner_w - m.left_w
    local by_w = math.floor((graph_w - (cols - 1) * m.gap) / cols)
    local cell_max = math.max(S(4), math.min(S(8), by_w))
    local function by_h(labels_h)
        return math.floor((avail_h - labels_h - 6 * m.gap) / 7)
    end
    local labels_h = month_labels_h(m, cfg, cell_max, m.gap, by_h)
    local function solve(lh, floor)
        m.gap = S(2)
        local room = by_h(lh)
        if room >= cell_max then
            return math.max(cell_max, math.min(S(14), by_w, room))
        end
        if room < floor then
            m.gap = S(1)
            room = by_h(lh)
        end
        return math.max(floor, math.min(cell_max, room))
    end
    m.cell = solve(labels_h, m.labels and S(3) or S(4))
    if m.labels and m.cell * 7 + m.gap * 6 + labels_h > avail_h then
        m.labels, labels_h = false, 0
        m.cell = solve(0, S(4))
    end
    m.cell_w = m.cell
    m.grid_w = m.cell_w * cols + m.gap * (cols - 1)
    m.grid_h = m.cell * 7 + m.gap * 6
    -- Integer cells leave up to a column of slack: spread the columns across instead.
    if m.cell_w >= S(6) and m.grid_w < graph_w and graph_w - m.grid_w <= cols * S(2) then
        m.col_span = graph_w - m.cell_w
        m.grid_w = graph_w
    end
    m.track_w = track_width(m, m.cell, m.gap)
    m.row_face = row_face_for(m.cell + m.gap)
    m.used_w = m.left_w + m.grid_w
    m.block_x = math.max(0, math.floor((m.inner_w - m.used_w) / 2))
    local block_h = m.grid_h + labels_h
    m.content_h = m.pad_y + block_h + m.pad_b
    m.complete = m.cell >= cell_max and (m.labels or not labels_wanted)
    if m.complete and avail_h < math.huge then
        m.block_y = math.max(0, math.floor((avail_h - block_h) / 2))
    end
end

-- Quarter and month: cells shrink from cell_max to cell_min until the block fits; the gaps close
-- to S(2), then S(1), as a last resort.
local function fit_block(m, avail_h, cell_max, cell_min, left_h)
    local function block_h(cell, gap)
        return math.max(left_h(cell, gap), m.stats and m.stat_h or 0)
    end
    local cell, gap = cell_max, S(4)
    while cell > cell_min and block_h(cell, gap) > avail_h do cell = cell - 1 end
    for _i, closed in ipairs({ S(2), S(1) }) do
        if block_h(cell, gap) > avail_h then gap = closed end
    end
    m.cell, m.gap = cell, gap
    m.row_a_h = block_h(cell, gap)
    m.content_h = m.pad_y + m.row_a_h + m.pad_b
    m.complete = m.row_a_h <= avail_h
end

-- Three months: week columns with letters and track beside them; labels shrink with the cells.
local function layout_quarter(m, cfg, avail_h)
    local cols = m.span.weeks
    m.left_w = left_block_w(m)
    local room_w = (m.stats and m.inner_w * 0.5 or m.inner_w) - m.left_w
    local by_w = math.floor((room_w - (cols - 1) * S(4)) / cols)
    local cell_max = math.max(S(8), math.min(S(32), by_w))
    local labels_h = month_labels_h(m, cfg, cell_max, S(4), function(lh)
        return math.floor((avail_h - lh - 6 * S(4)) / 7)
    end)
    local function graph_h(cell, gap) return cell * 7 + gap * 6 + labels_h end
    fit_block(m, avail_h, cell_max, S(4), graph_h)
    if m.labels and graph_h(m.cell, m.gap) > avail_h then
        m.labels, labels_h = false, 0
        fit_block(m, avail_h, cell_max, S(4), graph_h)
    end
    m.cell_w = m.cell
    m.grid_w = m.cell_w * cols + m.gap * (cols - 1)
    m.grid_h = m.cell * 7 + m.gap * 6
    m.track_w = track_width(m, m.cell_w, m.gap)
    m.row_face = row_face_for(m.cell + m.gap)
    m.cell1_w = m.left_w + m.grid_w
    m.used_w = m.cell1_w
    if m.stats then
        m.block_x = 0
        place_row_a(m, m.inner_w)
    else
        m.block_x = math.floor((m.inner_w - m.cell1_w) / 2)
    end
end

-- Month: weekday letters over the calendar and, with the typical week, an upright track under
-- each and a hairline under the tracks. Letters keep the caption face while it costs nothing.
local function layout_month(m, _cfg, avail_h)
    local rows = m.span.weeks
    local by_w = math.floor((m.inner_w / 3 - 6 * S(4)) / 7)
    local cell_max = math.max(S(14), math.min(S(32), by_w))
    local track_rows = m.typical and 1.5 or 0
    local function track_h(cell) return math.floor(cell * track_rows) end
    local function line_gap(gap) return gap >= S(4) and S(6) or gap end
    local function track_tail(gap) return m.typical and (2 * line_gap(gap) + S(1)) or 0 end
    local function header_h(cell, gap)
        return m.label_h + S(3) + track_h(cell) + track_tail(gap)
    end
    local function calendar_h(cell, gap)
        return header_h(cell, gap) + S(3) + cell * rows + gap * (rows - 1)
    end
    if calendar_h(cell_max, S(4)) > avail_h then
        local fixed = 2 * S(3) + track_tail(S(4)) + S(4) * (rows - 1)
        m.letter_face, m.label_h = fit_face(m, S(4), function(pitch) return row_face_for(pitch, LETTER_FACE) end,
            function(lh) return math.floor((avail_h - lh - fixed) / (rows + track_rows)) end)
    end
    fit_block(m, avail_h, cell_max, S(4), calendar_h)
    m.header_h = header_h(m.cell, m.gap)
    m.track_h = track_h(m.cell)
    m.line_gap = line_gap(m.gap)
    m.grid_w = m.cell * 7 + m.gap * 6
    m.grid_h = m.cell * rows + m.gap * (rows - 1)
    m.left_w, m.track_w = 0, 0
    m.cell1_w = m.grid_w
    m.used_w = m.grid_w
    if m.stats then
        m.block_x = 0
        place_row_a(m, m.inner_w)
    else
        m.block_x = math.floor((m.inner_w - m.grid_w) / 2)
    end
end

-- Geometry of one layout at one type size. `height` nil is the natural size; `texts` holds the
-- stat strings when two stats sit beside the graph (never beside the year).
local function layout(width, height, cfg, span, value_size, texts, probe)
    local m = { range = cfg.range or "year", typical = cfg.typical_week ~= false, span = span, probe = probe }
    m.stats = m.range ~= "year" and texts ~= nil and (texts.mid_value ~= nil or texts.right_value ~= nil)
    m.cell_gap = S(14)
    m.value_size, m.value_face = value_size, face(value_size)
    m.label_face = face(math.max(4, math.floor(value_size * 0.6)))
    local value_h = select(2, probe("8", m.value_face, true))
    m.stat_h = value_h - math.floor(value_h * 0.18) + 1 + select(2, probe("A", m.label_face))
    local icon_w = math.max(8, math.floor(value_h * 0.62)) + S(3)
    local function stat_w(value, caption, icon)
        if not (texts and value) then return 0 end
        return math.max((probe(value, m.value_face, true)) + (icon and icon_w or 0), (probe(caption, m.label_face)))
    end
    m.mid_w = m.stats and stat_w(texts.mid_value, texts.mid_label, texts.mid_icon) or 0
    m.right_w = m.stats and stat_w(texts.right_value, texts.right_label, texts.right_icon) or 0
    m.fits_w = true
    m.block_y = 0
    m.pad_x, m.pad_y = S(6), S(6)
    m.pad_b = S(3) -- room for today's ring under the last row
    m.inner_w = math.max(1, width - m.pad_x * 2)
    m.month_face = face(MONTH_FACE)
    m.letter_face = face(LETTER_FACE)
    m.month_label_h = select(2, probe("W", m.month_face))
    m.label_h = select(2, probe("A", m.letter_face))
    m.letter_w = 0
    for i = 1, 7 do m.letter_w = math.max(m.letter_w, (probe(weekday_letter(i), m.month_face))) end
    local avail_h = height and (height - m.pad_y - m.pad_b) or math.huge
    if m.range == "quarter" then
        layout_quarter(m, cfg, avail_h)
    elseif m.range == "month" then
        layout_month(m, cfg, avail_h)
    else
        layout_year(m, cfg, avail_h)
    end
    m.fits_h = not height or m.content_h <= height
    m.fits = m.fits_h and m.fits_w and m.used_w <= m.inner_w
    return m
end

-- Geometry without stats (for tests and tools).
function M.layout(width, height, cfg, span, probe)
    return layout(width, height, cfg, span, VALUE_SIZE, nil, probe or text_prober())
end

-- With stats beside the graph, the largest type whose row fits; without them the one layout.
function M.fitLayout(width, height, cfg, span, texts, probe)
    probe = probe or text_prober()
    local best, last
    for size = VALUE_SIZE, MIN_VALUE_SIZE, -1 do
        local m = layout(width, height, cfg, span, size, texts, probe)
        last = m
        if not m.stats then return m end
        if m.fits_h and m.fits_w then
            if m.complete then return m end
            -- Labels outrank cell size; then the larger cell wins.
            if not best or (m.labels and not best.labels)
                    or (m.labels == best.labels and (m.cell or 0) > (best.cell or 0)) then
                best = m
            end
        end
    end
    return best or last
end

-- The richest layout that fits the cell: the configured one, then without the stats, without
-- the typical week, then a shorter range. `texts_for(span)` gives the stat strings.
function M.fitCell(width, height, cfg, spans, texts_for, probe)
    probe = probe or text_prober()
    local last
    local typical = cfg.typical_week ~= false
    for _i, range in ipairs(RANGE_STEPS[cfg.range] or RANGE_STEPS.year) do
        local texts = range ~= "year" and texts_for and texts_for(spans[range]) or nil
        local tries = {}
        if texts then tries[1] = { texts, typical } end
        tries[#tries + 1] = { false, typical }
        if typical then tries[#tries + 1] = { false, false } end
        for _j, try in ipairs(tries) do
            local m = M.fitLayout(width, height, { range = range, typical_week = try[2], month_labels = cfg.month_labels },
                spans[range], try[1] or nil, probe)
            last = m
            if m.fits then return m end
        end
    end
    return last
end

-- Per-day minutes for SERIES_MAX_DAYS days, cached for the reading day. Today's row is re-read
-- (one day of rows) when Home's today stats move; invalidate() drops it all.
local cache

function M.invalidate()
    cache = nil
end

function M.series(stats)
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
    -- Baseline: the mean over the last 28 days with any reading.
    for i = math.max(1, #days - 27), #days do
        if days[i].minutes > 0 then sum, n = sum + days[i].minutes, n + 1 end
    end
    cache = { key = key, today_key = today_key, rows = rows, days = days,
        avg_28 = n > 0 and sum / n or 0, best_streak = (StatsDB.longestStreak(rows)) }
    return cache
end

-- Stat strings for the slots, `extra` from the series and the shown span; with `header` the
-- streaks it already shows are left out.
local HEADER_STATS = { streak = true, best_streak = true }
local function stat_texts(cfg, stats, activity, span, header)
    local period_days = 0
    for _i, d in ipairs(activity.days) do
        if d.minutes > 0 and d.date >= span.start_date then period_days = period_days + 1 end
    end
    local extra = { period_days = period_days, best_streak = activity.best_streak }
    local texts
    for role, id in pairs({ mid = cfg.stat_left, right = cfg.stat_right }) do
        local field = M.FIELDS[id]
        if field and not (header and HEADER_STATS[id]) then
            texts = texts or {}
            texts[role .. "_value"] = field.value(stats, extra)
            texts[role .. "_label"] = field.caption
            texts[role .. "_icon"] = flame_icon ~= nil and field.icon == true
        end
    end
    return texts
end

-- `activity` = { days = { { date, minutes } } (oldest first, ending today), avg_28, best_streak };
-- `now` the reading day's date table, `start` the week start (1 = Sunday).
function M.paint(ctx, cfg, activity, stats, now, start)
    local width, height = ctx.width, ctx.height
    local shading = cfg.shading == "absolute" and "absolute" or "relative"
    local fills, empty_fill = level_fills(cfg)
    local days = activity.days
    local today_col = M.weekdayCol(now.wday, start)
    local shares, weekday_minutes = M.weekdayShares(days, today_col)
    -- A track takes the shade its weekday's average earns in the grid.
    local track_fill = {}
    for col = 0, 6 do
        track_fill[col] = fills[math.max(1, M.classify(weekday_minutes[col], activity.avg_28, shading))]
    end
    local spans = {}
    for range in pairs(RANGE_STEPS) do spans[range] = M.spanFor(range, now, start) end
    local resources = {}
    local function text(str, f, bold, color)
        local w = TextWidget:new{ text = str, face = f, bold = bold, fgcolor = color or TEXT_MUTED }
        resources[#resources + 1] = w
        local size = w:getSize()
        return { widget = w, w = size.w or 0, h = size.h or 0 }
    end
    local header
    local function texts_for(span) return stat_texts(cfg, stats or {}, activity, span, header) end
    -- Title left, streak and best right; dropped when the graph would not fit under it.
    if cfg.header ~= false then
        local right = text(T(_("Streak %1 · Best %2"), (stats or {}).streak or 0, activity.best_streak or 0),
            face(HEADER_FACE), true, Blitbuffer.COLOR_BLACK)
        local left = text(_("Reading heatmap"), face(HEADER_FACE), true)
        local inner_w = width - S(6) * 2
        if right.w <= inner_w then
            header = { right = right, left = left.w + S(12) + right.w <= inner_w and left or nil,
                h = math.max(left.h, right.h) + S(4) }
        end
    end
    local m = M.fitCell(width, height - (header and header.h or 0), cfg, spans, texts_for)
    if header and not m.fits then
        header = nil
        m = M.fitCell(width, height, cfg, spans, texts_for)
    end
    local head_h = header and header.h or 0
    local span = m.span
    local texts = m.stats and texts_for(span) or {}
    local today_noon = os.time{ year = now.year, month = now.month, day = now.day, hour = 12 }
    local today_offset = math.floor((today_noon - span.start_ts) / 86400 + 0.5)

    -- Shade of each day of the window, -1 for days to come.
    local levels, n = {}, #days
    for k = 0, span.days - 1 do
        local back = today_offset - k
        local entry = back >= 0 and days[n - back]
        levels[k] = back < 0 and -1 or M.classify(entry and entry.minutes or 0, activity.avg_28, shading)
    end

    -- A value with its caption beneath, spaced as stat_h counts them.
    local function stat(role)
        local value = text(texts[role .. "_value"], m.value_face, true, Blitbuffer.COLOR_BLACK)
        local s = { value = value, caption = text(texts[role .. "_label"], m.label_face),
            caption_dy = value.h - math.floor(value.h * 0.18) + 1 }
        if texts[role .. "_icon"] then
            local icon_size = math.max(8, math.floor(value.h * 0.62))
            local flame = IconWidget:new{ file = flame_icon, width = icon_size, height = icon_size, alpha = true }
            resources[#resources + 1] = flame
            local size = flame:getSize()
            s.icon = { widget = flame, w = size.w or 0, h = size.h or 0 }
        end
        return s
    end
    local mid = m.fits and texts.mid_value and stat("mid") or nil
    local right = m.fits and texts.right_value and stat("right") or nil
    local row_labels, day_labels = {}, {}
    if m.fits then
        for col = 0, 6 do
            local letter = weekday_letter((start - 1 + col) % 7 + 1)
            row_labels[col] = text(letter, m.row_face or m.month_face)
            day_labels[col] = text(letter, m.letter_face)
        end
    end
    local month_labels
    if m.fits and m.range ~= "month" and m.labels then
        month_labels = {}
        for _i, month in ipairs(span.months) do
            local lbl = text(month.label, m.month_face)
            lbl.col = math.floor((span.first_col + month.day - 1) / 7)
            month_labels[#month_labels + 1] = lbl
        end
    end

    -- A block that centred itself (block_y) holds its row; other slack is Home's to slide.
    local held = m.block_y > 0
    local top = held and 0 or math.max(0, math.floor((height - head_h - m.content_h) / 2))
    local shift = { value = 0 }
    local cell_w = m.cell_w or m.cell
    local function col_x(col)
        if m.col_span and span.weeks > 1 then return math.floor(col * m.col_span / (span.weeks - 1)) end
        return col * (cell_w + m.gap)
    end

    -- One square per day, future days outlined. Today wears a thick border in the gap around it
    -- (on its edge when the gaps are closed or it would leave the cell).
    local function paint_days(bb, gx, gy, weeks_down, box)
        local step = m.cell + m.gap
        local ring = math.max(1, math.floor(m.gap / 2))
        local o = ring + math.max(0, math.floor((m.gap - ring) / 2))
        for k = 0, span.days - 1 do
            local slot = span.first_col + k
            local week, day = math.floor(slot / 7), slot % 7
            local x, y, w = gx + col_x(week), gy + day * step, cell_w
            if weeks_down then x, y, w = gx + day * step, gy + week * step, m.cell end
            local level = levels[k]
            local r = cell_radius(w, m.cell)
            if level < 0 then
                bb:paintBorder(x, y, w, m.cell, 1, FILL_EDGE, r)
            else
                fill_rect(bb, x, y, w, m.cell, level == 0 and empty_fill or fills[level], r)
                if k == today_offset then
                    if m.gap >= 3 and x - o >= box.x and y - o >= box.y
                            and x + w + o <= box.x + box.w and y + m.cell + o <= box.y + box.h then
                        bb:paintBorder(x - o, y - o, w + 2 * o, m.cell + 2 * o, ring, Blitbuffer.COLOR_BLACK, r + o)
                    else
                        bb:paintBorder(x, y, w, m.cell, 1, Blitbuffer.COLOR_BLACK, r)
                    end
                end
            end
        end
    end

    -- Text kept inside the cell even when its line is taller than the row it labels.
    local function paint_text(bb, lbl, tx, ty, box)
        lbl.widget:paintTo(bb, tx, math.max(box.y, math.min(ty, box.y + box.h - lbl.h)))
    end

    -- Letters down the rows, the typical week's track filled in its weekday's shade, a hairline.
    local function paint_left(bb, ox, gy, box)
        local step = m.cell + m.gap
        local tx = ox + m.letter_w + S(5)
        for col = 0, 6 do
            local y = gy + col * step
            local lbl = row_labels[col]
            paint_text(bb, lbl, ox + m.letter_w - lbl.w, y + math.floor((m.cell - lbl.h) / 2), box)
            if m.typical then
                bb:paintBorder(tx, y, m.track_w, m.cell, 1, FILL_EDGE, 0)
                local fill = math.floor(m.track_w * shares[col] + 0.5)
                if fill > 0 then fill_rect(bb, tx, y, fill, m.cell, track_fill[col], 0) end
            end
        end
        if m.typical then
            bb:paintRect(ox + m.left_w - S(7), gy, S(1), 7 * step - m.gap, FILL_LIGHT)
        end
    end

    -- Month header: a letter per column, with the typical week an upright track under each,
    -- filled from the bottom, then a hairline across the calendar.
    local function paint_header(bb, ox, y)
        local step = m.cell + m.gap
        local ty = y + m.label_h + S(3)
        for col = 0, 6 do
            local x = ox + col * step
            local lbl = day_labels[col]
            lbl.widget:paintTo(bb, x + math.floor((m.cell - lbl.w) / 2), y)
            if m.typical then
                bb:paintBorder(x, ty, m.cell, m.track_h, 1, FILL_EDGE, 0)
                local fill = math.floor(m.track_h * shares[col] + 0.5)
                if fill > 0 then fill_rect(bb, x, ty + m.track_h - fill, m.cell, fill, track_fill[col], 0) end
            end
        end
        if m.typical then
            bb:paintRect(ox, ty + m.track_h + m.line_gap, m.grid_w, math.max(1, S(1) - 1), FILL_LIGHT)
        end
    end

    -- Value with its icon, caption beneath; `align` says which edge anchor_x is.
    local function paint_stat(bb, anchor_x, y, align, st)
        local icon_w = st.icon and (st.icon.w + S(3)) or 0
        local left = align == "right" and anchor_x - st.value.w - icon_w or anchor_x
        if st.icon then
            st.icon.widget:paintTo(bb, left, y + math.floor((st.value.h - st.icon.h) / 2))
        end
        st.value.widget:paintTo(bb, left + icon_w, y)
        st.caption.widget:paintTo(bb, align == "right" and anchor_x - st.caption.w or left, y + st.caption_dy)
    end

    local function paint_graph(bb, gx, gy, box)
        paint_days(bb, gx, gy, false, box)
        if not month_labels then return end
        local ly = gy + m.grid_h + S(3)
        local last_right = -math.huge
        for _i, lbl in ipairs(month_labels) do
            local x = gx + col_x(lbl.col)
            if x >= last_right + S(6) and x + lbl.w <= gx + m.grid_w then
                lbl.widget:paintTo(bb, x, ly)
                last_right = x + lbl.w
            end
        end
    end

    local content = WidgetResources.managedPaintWidget{
        dimen = Geom:new{ w = width, h = height },
        resources = resources,
        paintTo = function(_self, bb, x, y)
            if not m.fits then return end
            local box = { x = x, y = y, w = width, h = height }
            if header then
                local hy = y + top + m.block_y + shift.value + S(2) -- stays on top of a centred block
                if header.left then header.left.widget:paintTo(bb, x + m.pad_x, hy) end
                header.right.widget:paintTo(bb, x + width - m.pad_x - header.right.w, hy)
            end
            local ox = x + m.pad_x + m.block_x
            local oy = y + top + head_h + m.pad_y + m.block_y + shift.value
            if m.range == "month" then
                paint_header(bb, ox, oy)
                paint_days(bb, ox, oy + m.header_h + S(3), true, box)
            else
                paint_left(bb, ox, oy, box)
                paint_graph(bb, ox + m.left_w, oy, box)
            end
            if m.stats then
                -- Centred on the block's height, dividers midway between neighbours.
                local stat_y = oy + math.floor((m.row_a_h - m.stat_h) / 2)
                if mid then paint_stat(bb, ox + m.mid_x, stat_y, "left", mid) end
                if right then paint_stat(bb, ox + m.row_w, stat_y, "right", right) end
                local trim = S(4)
                if mid then
                    bb:paintRect(ox + m.sep1_x - 1, oy + trim, 2, m.row_a_h - trim * 2, Blitbuffer.COLOR_DARK_GRAY)
                end
                if right then
                    bb:paintRect(ox + (mid and m.sep2_x or m.sep1_x) - 1, oy + trim, 2, m.row_a_h - trim * 2,
                        Blitbuffer.COLOR_DARK_GRAY)
                end
            end
        end,
    }

    if type(ctx.setContentBounds) == "function" and m.fits then
        ctx.setContentBounds{
            top = top, bottom = held and height or top + head_h + m.content_h,
            min_shift = held and 0 or -top,
            max_shift = held and 0 or math.max(0, height - (top + head_h + m.content_h)),
            lock_shift = held or nil,
            set_shift = function(v) shift.value = held and 0 or v end,
        }
    end

    return FrameContainer:new{
        width = width, height = height, padding = 0, bordersize = 0,
        background = Background.tile_bg(Blitbuffer.COLOR_WHITE),
        content,
    }, m
end

local RANGES = { year = true, quarter = true, month = true }

function M.defaults(mcfg)
    mcfg.range = RANGES[mcfg.range] and mcfg.range or "year"
    mcfg.typical_week = mcfg.typical_week ~= false
    mcfg.month_labels = mcfg.month_labels ~= false
    mcfg.shading = mcfg.shading == "absolute" and "absolute" or "relative"
    mcfg.header = mcfg.header ~= false
    mcfg.color = (M.COLORS[mcfg.color] or mcfg.color == "gray") and mcfg.color or "rose"
    for key, default in pairs({ stat_left = "today_duration", stat_right = "streak" }) do
        if not (M.FIELDS[mcfg[key]] or mcfg[key] == "none") then mcfg[key] = default end
    end
    return mcfg
end

-- today_duration keys today's cached row; the rest feed the slots.
function M.stats_fields(mcfg)
    local fields, seen = {}, {}
    local function add(id)
        if not seen[id] then seen[id], fields[#fields + 1] = true, id end
    end
    add("today_duration")
    if mcfg.header ~= false then add("streak") end
    for _i, id in ipairs({ mcfg.stat_left, mcfg.stat_right }) do
        if HOME_STATS[id] then add(id) end
    end
    return fields
end

function M.build(ctx)
    local cfg = type(ctx.module_cfg) == "table" and ctx.module_cfg or M.defaults({})
    local stats = type(ctx.data) == "table" and ctx.data.stats or nil
    local StatsDB = require("common/data/db_stats")
    local now = os.date("*t", os.time() - StatsDB.dayShift())
    local start = select(2, StatsDB.weekStart(now))
    return (M.paint(ctx, cfg, M.series(stats), stats, now, start))
end

function M.settings(item)
    local Items = require("modules/settings/items")
    local cfg = item.cfg
    local function save(touchmenu_instance)
        item.save(true)
        if touchmenu_instance and touchmenu_instance.updateItems then touchmenu_instance:updateItems() end
    end
    local function choice(label, key, options)
        local names = {}
        for _i, option in ipairs(options) do names[option[1]] = option[2] end
        return {
            text_func = function() return string.format("%s %s", label, names[cfg[key]] or "") end,
            sub_item_table = Items.radios{ cfg = cfg, key = key, options = options, on_change = save },
        }
    end
    local stat_names = {
        today_pages = _("Pages today"), today_duration = _("Time today"), streak = _("Day streak"),
        best_streak = _("Best streak"), week_pages = _("Pages this week"), week_duration = _("Time this week"),
        period_days = _("Days read"), none = _("None"),
    }
    local stat_options = {}
    for _i, id in ipairs(STAT_ORDER) do stat_options[#stat_options + 1] = { id, stat_names[id] } end
    local color_options = { { "gray", _("Gray") }, { "rose", _("Rose") }, { "green", _("Green") },
        { "blue", _("Blue") }, { "purple", _("Purple") }, { "orange", _("Orange") } }
    local color_item = choice(_("Color:"), "color", color_options)
    color_item.enabled_func = function() return require("common/ui/accent").isSupported() end
    color_item.help_text = _("Colors show on color screens; other screens use grays.")
    return {
        Items.toggle{
            text = _("Header with streak and best"), cfg = cfg, key = "header", default_on = true,
            keep_menu_open = true, on_change = save,
        },
        color_item,
        choice(_("Range:"), "range", { { "year", _("Year") }, { "quarter", _("3 months") }, { "month", _("Month") } }),
        Items.toggle{
            text = _("Typical week"), cfg = cfg, key = "typical_week", default_on = true,
            keep_menu_open = true, on_change = save,
            help_text = _("Your average reading time on each weekday over the last 12 weeks, as a bar beside each row of the graph or under each column in Month range. The bar fills to your best weekday."),
        },
        Items.toggle{
            text = _("Month labels"), cfg = cfg, key = "month_labels", default_on = true,
            keep_menu_open = true, on_change = save,
        },
        choice(_("Shading:"), "shading", {
            { "relative", _("Relative to my average") }, { "absolute", _("Fixed thresholds") } }),
        {
            text = _("Stats beside the graph"),
            help_text = _("In the 3-month and Month ranges two reading stats sit beside the graph when there is room. Best streak counts the last 53 weeks."),
            enabled_func = function() return cfg.range ~= "year" end,
            sub_item_table = {
                choice(_("Left stat:"), "stat_left", stat_options),
                choice(_("Right stat:"), "stat_right", stat_options),
            },
        },
    }
end

return M
