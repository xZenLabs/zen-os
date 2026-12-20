-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Stats page part: the day summary popup and the embedded calendar.
local Blitbuffer = require("ffi/blitbuffer")
local Scale = require("common/ui/scale")
local ButtonDialog = require("ui/widget/buttondialog")
local Device = require("device")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local ScrollableContainer = require("ui/widget/container/scrollablecontainer")
local TextBoxWidget = require("ui/widget/textboxwidget")
local TextWidget = require("ui/widget/textwidget")
local TitleBar = require("ui/widget/titlebar")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")
local StatsDB = require("common/data/db_stats")
local ZenModalClose = require("common/ui/zen_modal_close")
local datetime = require("datetime")
local Screen = Device.screen
local _ = require("gettext")
local Format = require("modules/library/stats/format")
local normalizeStatStyle, isCalendarMonth = Format.normalizeStatStyle, Format.isCalendarMonth
local Cards = require("modules/library/stats/cards")
local createDayBookCard = Cards.createDayBookCard

local function loadNativeCalendarView()
    local ok, CalendarView = pcall(require, "calendarview")
    if ok and CalendarView then return CalendarView end

    local old_path = package.path
    package.path = "plugins/statistics.koplugin/?.lua;" .. old_path
    ok, CalendarView = pcall(require, "calendarview")
    package.path = old_path
    if ok and CalendarView then return CalendarView end
end

--- Day popup: a total card and one card per book ({ title, duration, pages }).
local function showDaySummary(visible_day_ts, books, stat_style)
    stat_style = normalizeStatStyle(stat_style)
    local total_duration = 0
    local total_pages = 0
    for _i, book in ipairs(books) do
        total_duration = total_duration + (book.duration or 0)
        total_pages = total_pages + (book.pages or 0)
    end

    local dialog
    local dialog_w = math.floor(math.min(Screen:getWidth(), Screen:getHeight()) * 0.9)
    dialog = ButtonDialog:new{
        width = dialog_w,
        buttons = {},
        _onPageScrollToRow = false, -- Cards have no button rows to refocus after scrolling.
    }
    local width = math.max(Screen:scaleBySize(160), dialog_w - Screen:scaleBySize(28))
    local scroll_w = math.max(
        Screen:scaleBySize(120),
        width - ScrollableContainer:getScrollbarWidth() - Screen:scaleBySize(4)
    )
    local title_text = datetime.secondsToDate(visible_day_ts, true)
    local title_bar = TitleBar:new{
        width = width,
        align = "left",
        title = title_text,
        title_face = Font:getFace("smallinfofontbold", Scale.font(10)),
        show_parent = dialog,
    }
    local close_button = ZenModalClose.installTitleBar(
        title_bar, dialog, function() UIManager:close(dialog) end
    )
    dialog:addWidget(title_bar)
    dialog:addWidget(VerticalSpan:new{ width = Screen:scaleBySize(6) })
    local items = { align = "center" }
    items[#items + 1] = createDayBookCard(scroll_w, _("Total"), total_duration, total_pages, stat_style)
    if #books == 0 then
        items[#items + 1] = VerticalSpan:new{ width = Screen:scaleBySize(8) }
        items[#items + 1] = TextWidget:new{
            text = _("No reading data"),
            face = Font:getFace("smallinfofont", Scale.font(14)),
            fgcolor = Blitbuffer.COLOR_DARK_GRAY,
            max_width = scroll_w,
        }
    else
        for _i, book in ipairs(books) do
            items[#items + 1] = VerticalSpan:new{ width = Screen:scaleBySize(8) }
            items[#items + 1] = createDayBookCard(scroll_w, book.title, book.duration, book.pages, stat_style)
        end
    end

    local content = VerticalGroup:new(items)
    local content_h = math.min(content:getSize().h, math.floor(Screen:getHeight() * 0.58))
    local scroll_widget = ScrollableContainer:new{
        dimen = Geom:new{ w = width, h = content_h },
        show_parent = dialog,
        content,
    }
    dialog:addWidget(scroll_widget)
    dialog.cropping_widget = scroll_widget
    if dialog.movable then dialog.movable.ges_events = {} end
    dialog.ges_events.ZenDayPopupTouch = {
        GestureRange:new{ ges = "touch", range = Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight() } },
    }
    dialog.ges_events.ZenDayPopupSwipe = {
        GestureRange:new{ ges = "swipe", range = Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight() } },
    }
    dialog.ges_events.ZenDayPopupPan = {
        GestureRange:new{ ges = "pan", range = Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight() } },
    }
    dialog.ges_events.ZenDayPopupPanRelease = {
        GestureRange:new{ ges = "pan_release", range = Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight() } },
    }
    dialog.ges_events.ZenDayPopupHold = {
        GestureRange:new{ ges = "hold", range = Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight() } },
    }
    dialog.ges_events.ZenDayPopupHoldPan = {
        GestureRange:new{ ges = "hold_pan", range = Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight() } },
    }
    dialog.ges_events.ZenDayPopupHoldRelease = {
        GestureRange:new{ ges = "hold_release", range = Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight() } },
    }
    function dialog:onZenDayPopupTouch(_arg, ges)
        return scroll_widget:onScrollableTouch(nil, ges)
    end
    function dialog:onZenDayPopupSwipe(_arg, ges)
        return scroll_widget:onScrollableSwipe(nil, ges)
    end
    function dialog:onZenDayPopupPan(_arg, ges)
        return scroll_widget:onScrollablePan(nil, ges)
    end
    function dialog:onZenDayPopupPanRelease(_arg, ges)
        return scroll_widget:onScrollablePanRelease(nil, ges)
    end
    function dialog:onZenDayPopupHold(_arg, ges)
        return scroll_widget:onScrollableHold(nil, ges)
    end
    function dialog:onZenDayPopupHoldPan(_arg, ges)
        return scroll_widget:onScrollableHoldPan(nil, ges)
    end
    function dialog:onZenDayPopupHoldRelease(_arg, ges)
        return scroll_widget:onScrollableHoldRelease(nil, ges)
    end
    ZenModalClose.addToFocusLayout(dialog, close_button)
    UIManager:show(dialog)
end

local function showCalendarDaySummary(stats_plugin, visible_day_ts, stat_style)
    local shift = StatsDB.dayShift(stats_plugin)
    local next_day = os.date("*t", visible_day_ts)
    next_day.day = next_day.day + 1
    next_day.isdst = nil
    showDaySummary(visible_day_ts,
        StatsDB.queryBooksForPeriod(visible_day_ts + shift, os.time(next_day) + shift), stat_style)
end

local function installCalendarDaySummary(calendar, stats_plugin, stat_style)
    if not (calendar and type(calendar.layout) == "table") then return end
    local year, month = tostring(calendar.cur_month or ""):match("^(%d%d%d%d)%-(%d%d)$")
    year = tonumber(year)
    month = tonumber(month)
    if not year or not month then return end
    local today_s = os.date("%Y-%m-%d", os.time() - StatsDB.dayShift(stats_plugin))
    for _i, row in ipairs(calendar.layout) do
        for _j, day_widget in ipairs(row) do
            if day_widget and not day_widget.filler and day_widget.daynum then
                local day_ts = os.time({
                    year = year,
                    month = month,
                    day = day_widget.daynum,
                    hour = 0, min = 0, sec = 0,
                })
                local day_s = os.date("%Y-%m-%d", day_ts)
                local day_frame = day_widget[1]
                if day_s == today_s and day_frame and not day_frame._zen_today_outline then
                    day_frame._zen_today_outline = true
                    local orig_paint_to = day_frame.paintTo
                    day_frame.paintTo = function(self_frame, bb, x, y)
                        orig_paint_to(self_frame, bb, x, y)
                        local inset = math.max(1, calendar.day_border or 1)
                        local width = self_frame.width or self_frame.dimen.w
                        local height = self_frame.height or self_frame.dimen.h
                        if width > inset * 2 and height > inset * 2 then
                            bb:paintBorder(x + inset, y + inset, width - inset * 2, height - inset * 2,
                                inset, Blitbuffer.COLOR_BLACK)
                        end
                    end
                end
                if day_widget.nb_not_shown_w then
                    day_widget.nb_not_shown_w.fgcolor = Blitbuffer.COLOR_BLACK
                end
                if day_s <= today_s then
                    day_widget.callback = function()
                        showCalendarDaySummary(stats_plugin, day_ts, stat_style)
                    end
                    local orig_on_tap = day_widget.onTap
                    day_widget.onTap = function(self_day, arg, ges)
                        if not (ges and ges.pos and self_day.dimen
                                and self_day.dimen:contains(ges.pos)) then
                            return false
                        end
                        return orig_on_tap(self_day, arg, ges)
                    end
                    day_widget.onHold = function()
                        return false
                    end
                else
                    day_widget.callback = nil
                    day_widget.onHold = function()
                        return false
                    end
                end
            end
        end
    end
end

local function embeddedCalendarWeekCount(month, start_day_of_week)
    local year, month_num = tostring(month or ""):match("^(%d%d%d%d)%-(%d%d)$")
    year = tonumber(year)
    month_num = tonumber(month_num)
    if not year or not month_num then return 6 end
    local first_day = os.date("*t", os.time({ year = year, month = month_num, day = 1, hour = 12 }))
    local last_day = os.date("*t", os.time({ year = year, month = month_num + 1, day = 0, hour = 12 }))
    local start_day = tonumber(start_day_of_week) or 2
    if start_day < 1 or start_day > 7 then start_day = 2 end
    local leading_days = (first_day.wday - start_day + 7) % 7
    return math.ceil((leading_days + last_day.day) / 7)
end

local function refreshEmbeddedCalendarLayout(calendar)
    local layout = calendar and calendar[1] and calendar[1][1] and calendar[1][1][1]
    if layout and layout.resetLayout then layout:resetLayout() end
end

local function tuneEmbeddedCalendar(calendar, populate)
    if not calendar or not calendar.dimen then return end

    if calendar.title_bar then
        calendar.title_bar.close_callback = nil
        calendar.title_bar.right_icon = nil
        calendar.title_bar.has_right_icon = false
        calendar.title_bar.right_button = nil
        calendar.title_bar.title_face = Font:getFace("smallinfofontbold", Scale.font(10))
        calendar.title_bar.title_top_padding = 0
        calendar.title_bar.bottom_v_padding = 0
        calendar.title_bar:clear()
        calendar.title_bar:init()
    end

    if calendar.page_info then
        calendar.page_info:clear()
        calendar.page_info:resetLayout()
        calendar.page_info.dimen = Geom:new{ w = 0, h = 0 }
        calendar.page_info.getSize = function(self) return self.dimen end
    end
    if calendar.page_info_text then
        calendar.page_info_text.hold_input = nil
        calendar.page_info_text.call_hold_input_on_tap = false
    end

    if calendar.title_bar and calendar.day_names then
        local available_height = calendar.dimen.h - calendar.title_bar:getHeight()
            - calendar.day_names:getSize().h
        local week_count = embeddedCalendarWeekCount(calendar.cur_month, calendar.start_day_of_week)
        calendar.week_height = math.floor((available_height - week_count * calendar.inner_padding) / week_count)
        calendar.week_height = math.max(1, calendar.week_height)
        calendar.day_border = calendar.day_border or Screen:scaleBySize(1)
        if calendar.show_hourly_histogram then
            calendar.span_height = math.ceil((calendar.week_height - 2 * calendar.day_border)
                / (calendar.nb_book_spans + 2))
        else
            calendar.span_height = math.floor((calendar.week_height - 2 * calendar.day_border)
                / (calendar.nb_book_spans + 1))
        end
        local text_height = math.min(calendar.span_height, calendar.week_height / 3)
        calendar.span_font_size = TextBoxWidget:getFontSizeToFitHeight(text_height, 1, 0.55)
        local day_inner_width = calendar.day_width - 2 * calendar.day_border - 2 * calendar.inner_padding
        while true do
            local test_w = TextWidget:new{
                text = " 30 + 99 ",
                face = Font:getFace(calendar.font_face, calendar.span_font_size),
                bold = true,
            }
            local fits = test_w:getWidth() <= day_inner_width
            test_w:free()
            if fits then break end
            calendar.span_font_size = calendar.span_font_size - 1
        end
        if populate ~= false then
            calendar:_populateItems()
            refreshEmbeddedCalendarLayout(calendar)
        end
    end
end

local function embeddedCalendarBookSpans(stats_plugin, month)
    if type(stats_plugin.getReadBookByDay) ~= "function" then return 1 end
    if not isCalendarMonth(month) then month = os.date("%Y-%m", os.time()) end
    local ok, books_by_day = pcall(stats_plugin.getReadBookByDay, stats_plugin, month)
    if not ok or type(books_by_day) ~= "table" then return 1 end
    for _day, books in pairs(books_by_day) do
        if type(books) == "table" and #books >= 2 then return 2 end
    end
    return 1
end

local function hideCalendarPageInfo(calendar)
    if not (calendar and calendar.page_info) then return end
    calendar.page_info:clear()
    calendar.page_info:resetLayout()
    calendar.page_info.dimen = Geom:new{ w = 0, h = 0 }
    calendar.page_info.getSize = function(self) return self.dimen end
end

return {
    loadNativeCalendarView = loadNativeCalendarView,
    showDaySummary = showDaySummary,
    showCalendarDaySummary = showCalendarDaySummary,
    installCalendarDaySummary = installCalendarDaySummary,
    refreshEmbeddedCalendarLayout = refreshEmbeddedCalendarLayout,
    tuneEmbeddedCalendar = tuneEmbeddedCalendar,
    embeddedCalendarBookSpans = embeddedCalendarBookSpans,
    hideCalendarPageInfo = hideCalendarPageInfo,
}
