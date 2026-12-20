-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Stats page part: block sizes and the dashboard content.
local Blitbuffer = require("ffi/blitbuffer")
local Scale = require("common/ui/scale")
local DateFormat = require("common/core/date_format")
local CenterContainer = require("ui/widget/container/centercontainer")
local Device = require("device")
local Font = require("ui/font")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local IconWidget = require("ui/widget/iconwidget")
local InputContainer = require("ui/widget/container/inputcontainer")
local LineWidget = require("ui/widget/linewidget")
local PluginLoader = require("pluginloader")
local TextWidget = require("ui/widget/textwidget")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")
local StatsDB = require("common/data/db_stats")
local LibraryDB = require("common/data/db_library")
local WidgetResources = require("common/ui/widget_resources")
local LineGraph = require("modules/library/stats/zen_line_graph")
local PresetStore = require("config/preset_store")
local HomeGoals = require("modules/library/home/widgets/reading_goals")
local icon_utils = require("common/ui/icons/icon_utils")
local Screen = Device.screen
local _ = require("gettext")
local _icons_dir = icon_utils.pluginDir()
local flame_icon_path = icon_utils.resolveIcon(_icons_dir, "flame")
local Format = require("modules/library/stats/format")
local normalizeStatStyle, formatLongTime = Format.normalizeStatStyle, Format.formatLongTime
local fmtPeakDay, fmtPeakWeek, fmtPeakMonth = Format.fmtPeakDay, Format.fmtPeakWeek, Format.fmtPeakMonth
local shortDate, graphDateLabels = Format.shortDate, Format.graphDateLabels
local loadCalendarMonthConfig, clearStatsBackgrounds = Format.loadCalendarMonthConfig, Format.clearStatsBackgrounds
local saveCalendarMonthConfig, displayBlockTitle = Format.saveCalendarMonthConfig, Format.displayBlockTitle
local Cards = require("modules/library/stats/cards")
local createCard, createCardRow = Cards.createCard, Cards.createCardRow
local createFallbackCalendarWidget, makeBlockPanel = Cards.createFallbackCalendarWidget, Cards.makeBlockPanel
local Calendar = require("modules/library/stats/calendar")
local showCalendarDaySummary = Calendar.showCalendarDaySummary
local loadNativeCalendarView = Calendar.loadNativeCalendarView
local embeddedCalendarBookSpans = Calendar.embeddedCalendarBookSpans
local tuneEmbeddedCalendar, hideCalendarPageInfo = Calendar.tuneEmbeddedCalendar, Calendar.hideCalendarPageInfo
local installCalendarDaySummary = Calendar.installCalendarDaySummary
local refreshEmbeddedCalendarLayout = Calendar.refreshEmbeddedCalendarLayout

local STATS_TRIPLET_SIZE = { preferred_pct = 0.08, min_pct = 0.06, max_pct = 0.10, grow_priority = 4 }
local GOALS_SIZE = { preferred_pct = 0.12, min_pct = 0.08, max_pct = 0.18, grow_priority = 4 }
local TREND_GRAPH_SIZE = { preferred_pct = 0.26, min_pct = 0.20, max_pct = 0.36, grow_priority = 2 }
local FEATURED_SIZE = { preferred_pct = 0.60, min_pct = 0.40, max_pct = 0.74, grow_priority = 1 }

local function blockSize(block)
    if block.id == "trend_graph" then return TREND_GRAPH_SIZE end
    if block.id == "calendar" then return FEATURED_SIZE end
    if block.id == "goal_progress" then return GOALS_SIZE end
    return STATS_TRIPLET_SIZE
end

local function computeBlockHeights(blocks, height, required_heights)
    local specs, total_min = {}, 0
    required_heights = required_heights or {}
    for i, block in ipairs(blocks) do
        local size = blockSize(block)
        local min_h = math.max(1, math.floor(height * size.min_pct + 0.5))
        min_h = math.max(min_h, required_heights[i] or 0)
        local max_h = math.max(min_h, math.floor(height * size.max_pct + 0.5))
        local pref_h = math.max(min_h, math.min(max_h, math.floor(height * size.preferred_pct + 0.5)))
        specs[#specs + 1] = { min = min_h, max = max_h, h = pref_h, priority = size.grow_priority }
        total_min = total_min + min_h
    end
    if total_min > height then
        for _i, spec in ipairs(specs) do
            spec.h = spec.min
        end
        return specs
    end

    local total = 0
    for _i, spec in ipairs(specs) do total = total + spec.h end
    while total > height do
        local candidate, room, priority = nil, 0, nil
        for i, spec in ipairs(specs) do
            local available = spec.h - spec.min
            if available > 0 and (not priority or spec.priority > priority
                    or (spec.priority == priority and available > room)) then
                candidate, room, priority = i, available, spec.priority
            end
        end
        if not candidate then break end
        specs[candidate].h = specs[candidate].h - 1
        total = total - 1
    end
    while total < height do
        local grew = false
        for priority = 1, 4 do
            for _i, spec in ipairs(specs) do
                if total >= height then break end
                if spec.priority == priority and spec.h < spec.max then
                    spec.h = spec.h + 1
                    total = total + 1
                    grew = true
                end
            end
            if grew or total >= height then break end
        end
        if not grew then break end
    end
    return specs
end

local function buildContent(blocks_config, data, page_w, h_padding, top_padding, calendar_widgets, stat_style, stats_settings, block_heights)
    local function sz(x) return Screen:scaleBySize(x) end
    stat_style = normalizeStatStyle(stat_style)
    local content_w = math.max(1, page_w - h_padding * 2)
    local body_w = content_w - sz(16)
    local card_gap = stat_style == "divider" and sz(8) or stat_style == "outline" and sz(9) or sz(6)
    local c3_w = math.floor((body_w - card_gap * 2) / 3)
    local c4_w = math.floor((body_w - card_gap * 3) / 4)
    local stats = data.stats or {}
    local now_t = os.date("*t", os.time() - StatsDB.dayShift())
    local days_this_month = math.max(1, now_t.day)
    local days_this_year = math.max(1, now_t.yday)
    local block_hits = {}

    local function card(opts)
        local height = opts.height or Screen:scaleBySize(74)
        local font_size = tonumber(opts.font_size)
        local ref_height = height * 100 / Scale.px(100) -- clamps below are reference-screen pixels
        opts.value_size = Scale.font(font_size
            or math.max(10, math.min(15, math.floor(ref_height * 0.14))))
        opts.label_size = Scale.font(font_size and math.max(6, math.floor(font_size * 0.6))
            or math.max(6, math.min(9, math.floor(ref_height * 0.08))))
        opts.header_size = opts.header and opts.label_size or opts.header_size
        if data.loading then
            -- A bar where the value will be, as tall as its text so nothing moves.
            local probe = TextWidget:new{ text = "0", face = Font:getFace("infofont", opts.value_size) }
            local text_h = probe:getSize().h
            probe:free()
            opts.value_widget = CenterContainer:new{
                dimen = Geom:new{ w = math.floor(opts.width * 0.4), h = text_h },
                LineWidget:new{
                    background = Blitbuffer.COLOR_LIGHT_GRAY,
                    dimen = Geom:new{ w = math.floor(opts.width * 0.4), h = math.floor(text_h * 0.5) },
                },
            }
        elseif opts.streak and flame_icon_path then
            local value_widget = TextWidget:new{
                text = opts.value or "",
                face = Font:getFace("infofont", opts.value_size),
            }
            local value_size = value_widget:getSize()
            local icon_size = math.max(8, math.floor((value_size.h or 12) * 0.62))
            opts.value_widget = HorizontalGroup:new{
                align = "center",
                IconWidget:new{
                    file = flame_icon_path,
                    width = icon_size,
                    height = icon_size,
                    alpha = true,
                },
                HorizontalSpan:new{ width = Screen:scaleBySize(3) },
                value_widget,
            }
        end
        opts.stat_style = stat_style
        return createCard(opts)
    end

    local function periodCards(block, body_h)
        local card_h = math.max(Screen:scaleBySize(36), body_h)
        local function blockCard(opts)
            opts.font_size = block.font_size
            return card(opts)
        end
        if block.id == "today" then
            return createCardRow(body_w, {
                blockCard{ width = c3_w, height = card_h, value = tostring(stats.today_pages or 0), label = _("Pages today") },
                blockCard{ width = c3_w, height = card_h, value = DateFormat.duration(stats.today_duration), label = _("Read today") },
                blockCard{ width = c3_w, height = card_h, value = tostring(stats.streak or 0), label = _("Day streak"), streak = true },
            }, stat_style, card_gap)
        elseif block.id == "this_week" then
            local avg_p = (stats.week_pages or 0) > 0 and math.floor((stats.week_pages or 0) / 7) or 0
            local avg_t = (stats.week_duration or 0) > 0 and math.floor((stats.week_duration or 0) / 7) or 0
            return createCardRow(body_w, {
                blockCard{ width = c4_w, height = card_h, value = tostring(stats.week_pages or 0), label = _("Pages") },
                blockCard{ width = c4_w, height = card_h, value = tostring(avg_p), label = _("Pages/day") },
                blockCard{ width = c4_w, height = card_h, value = DateFormat.duration(avg_t), label = _("Time/day") },
                blockCard{ width = c4_w, height = card_h, value = DateFormat.duration(stats.week_duration), label = _("Total time") },
            }, stat_style, card_gap)
        elseif block.id == "this_month" then
            local avg_p = math.floor((stats.month_pages or 0) / days_this_month)
            local avg_t = math.floor((stats.month_duration or 0) / days_this_month)
            return createCardRow(body_w, {
                blockCard{ width = c4_w, height = card_h, value = tostring(stats.month_pages or 0), label = _("Pages") },
                blockCard{ width = c4_w, height = card_h, value = tostring(avg_p), label = _("Pages/day") },
                blockCard{ width = c4_w, height = card_h, value = DateFormat.duration(avg_t), label = _("Time/day") },
                blockCard{ width = c4_w, height = card_h, value = DateFormat.duration(stats.month_duration), label = _("Total time") },
            }, stat_style, card_gap)
        elseif block.id == "this_year" then
            local avg_t = math.floor((stats.year_duration or 0) / days_this_year)
            return createCardRow(body_w, {
                blockCard{ width = c4_w, height = card_h, value = tostring(stats.year_pages or 0), label = _("Pages") },
                blockCard{ width = c4_w, height = card_h, value = DateFormat.duration(avg_t), label = _("Time/day") },
                blockCard{ width = c4_w, height = card_h, value = DateFormat.duration(stats.year_duration), label = _("Total time") },
                blockCard{ width = c4_w, height = card_h, value = tostring(stats.books_this_year or 0), label = _("Books read") },
            }, stat_style, card_gap)
        elseif block.id == "all_time" then
            return createCardRow(body_w, {
                blockCard{ width = c4_w, height = card_h, value = tostring(stats.lifetime_pages or 0), label = _("Total pages") },
                blockCard{ width = c4_w, height = card_h, value = DateFormat.duration(stats.avg_time_per_book), label = _("Time/book") },
                blockCard{ width = c4_w, height = card_h, value = formatLongTime(stats.lifetime_read_time), label = _("Read time") },
                blockCard{ width = c4_w, height = card_h, value = tostring(stats.books_finished or 0), label = _("Finished") },
            }, stat_style, card_gap)
        elseif block.id == "personal_records" then
            return createCardRow(body_w, {
                blockCard{ width = c3_w, height = card_h, header = _("Best day"), value = DateFormat.duration(stats.peak_day_duration), label = fmtPeakDay(stats.peak_day_ts) },
                blockCard{ width = c3_w, height = card_h, header = _("Best week"), value = DateFormat.duration(stats.peak_week_duration), label = fmtPeakWeek(stats.peak_week_ts) },
                blockCard{ width = c3_w, height = card_h, header = _("Best month"), value = formatLongTime(stats.peak_month_duration), label = fmtPeakMonth(stats.peak_month_ts) },
            }, stat_style, card_gap)
        elseif block.id == "library" then
            return createCardRow(body_w, {
                blockCard{ width = c3_w, height = card_h, value = tostring(stats.total_books or 0), label = _("Total books") },
                blockCard{ width = c3_w, height = card_h, value = tostring(stats.books_reading or 0), label = _("Reading") },
                blockCard{ width = c3_w, height = card_h, value = tostring(stats.books_finished or 0), label = _("Finished") },
            }, stat_style, card_gap)
        elseif block.id == "current_book" then
            local book = data.current_book or {}
            local avg = book.avg_time_per_page or 0
            return createCardRow(body_w, {
                blockCard{ width = c4_w, height = card_h, value = formatLongTime(book.total_time), label = _("Total time") },
                blockCard{ width = c4_w, height = card_h, value = tostring(book.pages_read or 0), label = _("Pages read") },
                blockCard{ width = c4_w, height = card_h, value = DateFormat.duration(avg), label = _("Time/page") },
                blockCard{ width = c4_w, height = card_h, value = tostring(book.session_pages or 0), label = _("Session pages") },
            }, stat_style, card_gap)
        end
    end

    local function graphBlock(block, body_h)
        local series = data.series[block.range_days or 14] or {}
        local graph = LineGraph:new{
            width = body_w,
            height = math.max(Screen:scaleBySize(42), body_h),
            series = series,
            metric = block.metric,
            empty_text = _("No reading data"),
            label_left = shortDate(series[1] and series[1].date),
            label_right = shortDate(series[#series] and series[#series].date),
            x_labels = graphDateLabels(series, 5),
            axis_color = Blitbuffer.COLOR_BLACK,
            dot_radius = block.range_days == 90 and math.max(1, sz(1)) or math.max(1, sz(3)),
        }
        local graph_container = CenterContainer:new{
            dimen = Geom:new{ w = body_w, h = graph:getSize().h },
            graph,
        }
        if not Device:isTouchDevice() or #series == 0 then
            return VerticalGroup:new{ graph_container }
        end
        local tap = InputContainer:new{
            dimen = Geom:new{ w = body_w, h = graph:getSize().h },
            ges_events = {
                TapStatsGraph = {
                    GestureRange:new{ ges = "tap", range = Geom:new{
                        x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight(),
                    } },
                },
            },
        }
        tap.onTapStatsGraph = function(tap_self, _arg, ges)
            if not (tap_self.dimen and ges and ges.pos and tap_self.dimen:contains(ges.pos)) then
                return false
            end
            local point = series[graph:getPointIndexAt(ges.pos.x - tap_self.dimen.x)]
            local year, month, day = tostring(point and point.date or ""):match("^(%d%d%d%d)%-(%d%d)%-(%d%d)$")
            if not (year and month and day) then return false end
            local day_ts = os.time({
                year = tonumber(year), month = tonumber(month), day = tonumber(day),
                hour = 0, min = 0, sec = 0,
            })
            if os.date("%Y-%m-%d", day_ts) > os.date("%Y-%m-%d", os.time() - StatsDB.dayShift()) then return false end
            showCalendarDaySummary(PluginLoader:getPluginInstance("statistics"), day_ts, stat_style)
            return true
        end
        tap[1] = graph_container
        return VerticalGroup:new{
            tap,
        }
    end

    local function goalBlock(height, block)
        local config = PresetStore.getSettings("home")
        if type(config) ~= "table" then config = {} end
        local goals = type(config.goals) == "table" and config.goals or {}
        local metrics = type(goals.metrics) == "table" and goals.metrics or {}
        local goal_stats = stats
        if goals.exclude_cbz_cbr == true then
            if not data.goal_stats then
                data.goal_stats = StatsDB.queryHomeStats({
                    "today_pages", "today_duration", "week_pages", "week_duration",
                    "month_pages", "month_duration", "year_pages", "year_duration",
                }, true)
            end
            goal_stats = data.goal_stats
        end
        if metrics.monthly == "books" or metrics.yearly == "books" then
            local counts = LibraryDB.getBookCounts(goals.exclude_cbz_cbr)
            goal_stats.finished_this_month = counts.finished_this_month or 0
            goal_stats.finished_this_year = counts.finished_this_year or 0
        end
        return HomeGoals.build{
            width = content_w,
            height = height,
            font_size = block.font_size or 11,
            data = { stats = goal_stats },
            config = config,
        }
    end

    local function calendarBlock(body_h)
        local stats_plugin = PluginLoader:getPluginInstance("statistics")
        if type(stats_plugin) ~= "table" then
            return createFallbackCalendarWidget(body_w, body_h)
        end
        if type(stats_plugin.insertDB) == "function" then
            pcall(stats_plugin.insertDB, stats_plugin)
        end
        local CalendarView = loadNativeCalendarView()
        if not CalendarView then
            return createFallbackCalendarWidget(body_w, body_h)
        end
        local settings = stats_plugin.settings or {}
        local calendar_h = body_h
        local calendar_month = loadCalendarMonthConfig(stats_settings)
        local calendar = CalendarView:new{
            reader_statistics = stats_plugin,
            width = body_w,
            height = calendar_h,
            cur_month = calendar_month,
            start_day_of_week = settings.calendar_start_day_of_week,
            nb_book_spans = embeddedCalendarBookSpans(stats_plugin, calendar_month),
            show_hourly_histogram = false,
            browse_future_months = settings.calendar_browse_future_months,
        }
        tuneEmbeddedCalendar(calendar)
        clearStatsBackgrounds(calendar)
        local orig_go_to_month = calendar.goToMonth
        calendar.goToMonth = function(self_cal, month, ...)
            local result = orig_go_to_month(self_cal, month, ...)
            saveCalendarMonthConfig(stats_settings, self_cal.cur_month)
            return result
        end
        local orig_next_month = calendar.nextMonth
        calendar.nextMonth = function(self_cal, ...)
            local result = orig_next_month(self_cal, ...)
            saveCalendarMonthConfig(stats_settings, self_cal.cur_month)
            return result
        end
        local orig_prev_month = calendar.prevMonth
        calendar.prevMonth = function(self_cal, ...)
            local result = orig_prev_month(self_cal, ...)
            saveCalendarMonthConfig(stats_settings, self_cal.cur_month)
            return result
        end
        local orig_populate_items = calendar._populateItems
        calendar._populateItems = function(self_cal, ...)
            self_cal.nb_book_spans = embeddedCalendarBookSpans(stats_plugin, self_cal.cur_month)
            tuneEmbeddedCalendar(self_cal, false)
            local result = orig_populate_items(self_cal, ...)
            hideCalendarPageInfo(self_cal)
            installCalendarDaySummary(self_cal, stats_plugin, stat_style)
            clearStatsBackgrounds(self_cal)
            refreshEmbeddedCalendarLayout(self_cal)
            -- The embedded calendar is not a window, so a dirty mark on it is never
            -- painted (UIManager only checks top-level widgets). Refresh the windows
            -- over the calendar's own rectangle instead: this is what makes a month
            -- swipe show up without reopening the page.
            UIManager:setDirty("all", function() return "ui", self_cal.dimen end)
            return result
        end
        installCalendarDaySummary(calendar, stats_plugin, stat_style)
        calendar.show_parent = nil
        calendar.covers_fullscreen = false
        calendar.close_callback = nil
        calendar.onClose = function() return true end
        calendar.onMultiSwipe = function() return false end
        local orig_calendar_paintTo = calendar.paintTo
        calendar.paintTo = function(self_cal, bb, x, y)
            clearStatsBackgrounds(self_cal)
            return orig_calendar_paintTo(self_cal, bb, x, y)
        end
        calendar.onSwipe = function(_self, _arg, ges_ev)
            if not ges_ev then return false end
            local direction = ges_ev.direction
            if direction == "west" then
                calendar:nextMonth()
                return true
            elseif direction == "east" then
                calendar:prevMonth()
                return true
            end
            return false
        end
        return CenterContainer:new{
            dimen = Geom:new{ w = content_w, h = calendar:getSize().h },
            calendar,
        }, calendar
    end

    local items = { align = "center" }
    local y_acc = top_padding
    local has_overflow = false
    local required_heights = {}
    items[#items + 1] = VerticalSpan:new{ width = top_padding }

    for i, block in ipairs(blocks_config) do
        local block_h = block_heights[i] and block_heights[i].h or Screen:scaleBySize(80)
        local title = displayBlockTitle(block)
        local panel_padding = Screen:scaleBySize(8)
        local title_h = title ~= "" and Screen:scaleBySize(15) or 0
        local title_gap = title ~= "" and Screen:scaleBySize(5) or 0
        local panel_body_h = math.max(1, block_h - title_h - title_gap - panel_padding * 2)
        local body
        if data.loading and (block.id == "trend_graph" or block.id == "goal_progress" or block.id == "calendar") then
            -- These are built from the data (or query on their own): an outline holds their place.
            local border = Screen:scaleBySize(1)
            local hold_h = block.id == "trend_graph" and panel_body_h or math.max(1, block_h - panel_padding * 2)
            body = FrameContainer:new{
                padding = 0,
                bordersize = border,
                radius = Screen:scaleBySize(6),
                color = Blitbuffer.COLOR_LIGHT_GRAY,
                CenterContainer:new{
                    dimen = Geom:new{ w = body_w - border * 2, h = math.max(1, hold_h - border * 2) },
                    HorizontalSpan:new{ width = 0 },
                },
            }
        elseif block.id == "trend_graph" then
            body = graphBlock(block, panel_body_h)
        elseif block.id == "goal_progress" then
            body = goalBlock(block_h, block)
        elseif block.id == "calendar" then
            local calendar
            body, calendar = calendarBlock(block_h)
            if calendar_widgets then
                calendar_widgets[i] = calendar or body
            end
        else
            body = periodCards(block, panel_body_h)
        end

        if body then
            local panel
            local min_h
            if block.id == "goal_progress" or block.id == "calendar" then
                panel = CenterContainer:new{
                    dimen = Geom:new{ w = page_w, h = block_h },
                    body,
                }
                min_h = body:getSize().h
            else
                panel, min_h = makeBlockPanel(page_w, content_w, title, body, block_h)
            end
            if min_h <= block_h then
                if #block_hits > 0 then
                    local gap = sz(8)
                    items[#items + 1] = VerticalSpan:new{ width = gap }
                    y_acc = y_acc + gap
                end
                items[#items + 1] = panel
                block_hits[#block_hits + 1] = {
                    block_idx = i,
                    y_start = y_acc,
                    y_end = y_acc + block_h,
                }
                y_acc = y_acc + block_h
            else
                has_overflow = true
                required_heights[i] = min_h
                WidgetResources.free(panel)
                if calendar_widgets then calendar_widgets[i] = nil end
            end
        end
    end

    return VerticalGroup:new(items), block_hits, has_overflow, required_heights
end

--- A tap at the very top opens the KOReader / ZenOS menu, as on the other pages.

return {
    computeBlockHeights = computeBlockHeights,
    buildContent = buildContent,
}
