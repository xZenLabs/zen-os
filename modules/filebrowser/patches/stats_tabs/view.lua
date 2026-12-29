-- The four Stats tabs share one data snapshot. Paint the body on a design
-- grid, stacked in portrait and split into two columns in landscape.
local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local InputContainer = require("ui/widget/container/inputcontainer")
local TextWidget = require("ui/widget/textwidget")
local UIManager = require("ui/uimanager")
local Accent = require("common/ui/accent")
local Background = require("common/ui/background")
local ZenTabBar = require("common/ui/zen_tab_bar")
local ZenToggle = require("common/ui/zen_toggle")
local Data = require("modules/filebrowser/patches/stats_tabs/data")
local datetime = require("datetime")
local T = require("ffi/util").template
local _ = require("gettext")

local Screen = Device.screen

local TAB_Y, TAB_H = 14, 82
local TOP, X, GAP = 128, 44, 32
local PAGE_COUNT = 4

local MONTHS = { "January", "February", "March", "April", "May", "June", "July", "August",
    "September", "October", "November", "December" }
local MONTHS_SHORT = { "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec" }
local WDAYS = { "Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat" }

local function month(m)
    return datetime.longMonthTranslation[MONTHS[m]] or MONTHS[m]
end

local function monthShort(m)
    return datetime.shortMonthTranslation[MONTHS_SHORT[m]] or MONTHS_SHORT[m]
end

--- Short weekday name; i = 1 is Sunday.
local function wday(i)
    return datetime.shortDayOfWeekTranslation[WDAYS[i]] or WDAYS[i]
end

local function int(n) return tostring(math.floor((tonumber(n) or 0) + 0.5)) end

local function pageCount(n)
    local count = int(n)
    return count == "1" and _("1 page") or T(_("%1 pages"), count)
end

local function dec(x) return string.format("%.1f", x) end

local function hm(sec)
    local m = math.floor((tonumber(sec) or 0) / 60 + 0.5)
    if m >= 60 then return T(_("%1 h %2 min"), math.floor(m / 60), string.format("%02d", m % 60)) end
    return T(_("%1 min"), m)
end

-- luminance 0 (black) .. 255 (white); Blitbuffer.gray() expects blackness 0..1
local function G(lum) return Blitbuffer.gray((255 - lum) / 255) end

local SOFT = G(190)       -- separators between rows
local MID = G(50)         -- secondary text
local FUTURE = G(120)     -- day numbers of future days

-- string.upper() is byte based; this covers the common Latin-1 letters
local function upper(s)
    return (s:upper():gsub("\195([\160-\190])", function(c)
        local b = c:byte()
        if b == 0xB7 then return "\195" .. c end -- division sign
        return "\195" .. string.char(b - 32)
    end))
end

local StatsTabsView = InputContainer:extend{
    name = "zen_stats_tabs",
    width = nil,
    height = nil,
    S = nil,                -- statistics table from data.lua
    loading = false,        -- S is still being read: paint the skeleton until setData()
    page = 1,
    monday_first = true,
    calendar_covers = true,
    on_calendar_covers_changed = nil, -- persist a change without rebuilding the page
    on_day_tap = nil,       -- function(year, month, day): a calendar day with reading was tapped
}

local last_page, last_metric, last_date = 1, false, nil

function StatsTabsView:init()
    self.dimen = Geom:new{ x = 0, y = 0, w = self.width, h = self.height }
    self.wide = self.width > self.height * 1.18
    self.grid_w = self.wide and 2048 or 1264
    local min_h = self.wide and 1060 or 1512
    self.k = math.min(self.width / self.grid_w, self.height / min_h)
    self.bottom = math.min(self.wide and 1380 or 1700, math.floor(self.height / self.k))
    self.pw, self.ph = self:p(self.grid_w), self:p(self.bottom)
    self.ox = math.floor((self.width - self.pw) / 2)
    self.page, self.show_pages = last_page, last_metric
    self.faces = {}
    self.hits = {}
    self.covers = {}
    if self.S and not self.detail_only then self:restoreDate() end
    self.ges_events = {
        ZenStatsTabsTap = { GestureRange:new{ ges = "tap", range = function() return self.dimen end } },
        ZenStatsTabsSwipe = { GestureRange:new{ ges = "swipe", range = function() return self.dimen end } },
    }
    if Device:hasKeys() then
        self.key_events = { ZenStatsBookBack = { { Device.input.group.Back } } }
    end
end

-- design px -> device px
function StatsTabsView:p(n) return math.floor(n * self.k + 0.5) end

function StatsTabsView:face(px, serif)
    local key = serif and -px or px
    local f = self.faces[key]
    if not f then
        local size = math.max(8, math.floor(px * self.k / (Screen:scaleBySize(1000) / 1000) + 0.5))
        f = serif and Font:getFace("NotoSerif-Bold.ttf", size) or Font:getFace("cfont", size)
        self.faces[key] = f
    end
    return f
end

--- Draw text in design coordinates. opts: bold, align (left/center/right), fg, h
function StatsTabsView:text(bb, str, px, x, y, w, opts)
    opts = opts or {}
    str = tostring(str or "")
    if str == "" then return 0 end
    local tw = TextWidget:new{
        text = str, face = self:face(px, opts.serif), bold = opts.bold, padding = 0,
        fgcolor = opts.fg or Blitbuffer.COLOR_BLACK, max_width = self:p(w),
    }
    local sz = tw:getSize()
    local tx = self:p(x)
    if opts.align == "center" then tx = tx + math.floor((self:p(w) - sz.w) / 2)
    elseif opts.align == "right" then tx = tx + self:p(w) - sz.w end
    local ty = self:p(y)
    if opts.h then ty = ty + math.floor((self:p(opts.h) - sz.h) / 2) end
    tw:paintTo(bb, tx, ty)
    tw:free()
    return sz.w / self.k
end

function StatsTabsView:rrect(bb, x, y, w, h, color, radius)
    local pw, ph = math.max(1, self:p(w)), math.max(1, self:p(h))
    local r = math.min(self:p(radius or 6), math.floor(math.min(pw, ph) / 2))
    if not Blitbuffer.isColor8(color) and bb.paintRoundedRectRGB32 then
        bb:paintRoundedRectRGB32(self:p(x), self:p(y), pw, ph, color, r)
    else
        bb:paintRoundedRect(self:p(x), self:p(y), pw, ph, color, r)
    end
end

function StatsTabsView:rect(bb, x, y, w, h, color)
    local paint = Blitbuffer.isColor8(color) and bb.paintRect or bb.paintRectRGB32
    paint(bb, self:p(x), self:p(y), math.max(1, self:p(w)), math.max(1, self:p(h)), color)
end

function StatsTabsView:outline(bb, x, y, w, h, color, thick)
    local px, py, pw, ph = self:p(x), self:p(y), self:p(w), self:p(h)
    local th = math.max(1, self:p(thick or 2))
    bb:paintRect(px, py, pw, th, color)
    bb:paintRect(px, py + ph - th, pw, th, color)
    bb:paintRect(px, py, th, ph, color)
    bb:paintRect(px + pw - th, py, th, ph, color)
end

function StatsTabsView:hit(id, x, y, w, h, data)
    self.hits[#self.hits + 1] = { id = id, x = self:p(x), y = self:p(y), w = self:p(w), h = self:p(h), data = data }
end

--- Rounded box (home "rows" style).
function StatsTabsView:rbox(bb, x, y, w, h, thick, radius, color)
    color = color or Blitbuffer.COLOR_BLACK
    if not Blitbuffer.isColor8(color) then
        -- accent: rounded corners need a Color8 border; draw a plain outline
        self:outline(bb, x, y, w, h, color, thick or 3)
        return
    end
    bb:paintBorder(self:p(x), self:p(y), self:p(w), self:p(h), math.max(1, self:p(thick or 3)),
        color, self:p(radius or 20))
end

function StatsTabsView:vdiv(bb, x, y, h)
    self:rect(bb, x, y, 2, h, SOFT)
end

function StatsTabsView:tabs(bb)
    local bar = ZenTabBar:new{
        items = { { text = _("Overview") }, { text = _("Books") }, { text = _("Calendar") }, { text = _("Data") } },
        selected = self.page,
        width = self:p(self.grid_w - 64),
        cell_height = self:p(TAB_H),
        font_size = math.max(12, math.floor(36 * self.k / (Screen:scaleBySize(1000) / 1000) + 0.5)),
    }
    if self.wallpaper then Background.clearWhiteBackgrounds(bar) end
    bar:paintTo(bb, self:p(32), self:p(TAB_Y))
    for i, cell in ipairs(bar.cells or {}) do
        local d = cell.dimen
        if d then
            self.hits[#self.hits + 1] = { id = "tab", x = d.x, y = d.y - self:p(6), w = d.w,
                h = d.h + self:p(12), data = i }
        end
    end
    bar:free()
end

-- Keep scaled covers (including misses) only while visible. A month may
-- repeat the same book on many dates, or multiple parts of one omnibus.
local function releaseCovers(covers, keep)
    for key, c in pairs(covers) do
        if not (keep and keep[key]) then
            if c and c.free then pcall(c.free, c) end
            covers[key] = nil
        end
    end
end

function StatsTabsView:cover(bb, item, x, y, w, h, border)
    local pw, ph = self:p(w), self:p(h)
    local key = (item.file or "") .. ":" .. pw .. "x" .. ph
    self.visible_covers[key] = true
    local entry = self.covers[key]
    if entry == nil then
        entry = false
        local ok, Cover = pcall(require, "common/cover_utils")
        if ok and Cover and Cover.makeCover and item.file and item.file ~= "" then
            local ok2, cbb = pcall(Cover.makeCover, item.file, nil, {
                is_folder = false, width = pw, height = ph, real_only = true,
            })
            if ok2 and cbb and cbb.getWidth then entry = cbb end
        end
        self.covers[key] = entry
    end
    if entry then
        local bw, bh = math.min(entry:getWidth(), pw), math.min(entry:getHeight(), ph)
        bb:blitFrom(entry, self:p(x) + math.floor((pw - bw) / 2),
            self:p(y) + math.floor((ph - bh) / 2), 0, 0, bw, bh)
    else
        -- A small bookplate scales from the shelf thumbnails to the full detail.
        self:rect(bb, x, y, w, h, G(240))
        self:rect(bb, x, y, w * 0.08, h, MID)
        self:outline(bb, x + w * 0.14, y + w * 0.08, w * 0.78, h - w * 0.16, MID)
        local initial = (item.title or ""):match("[%z\1-\127\194-\244][\128-\191]*") or "?"
        self:text(bb, upper(initial), math.floor(w * 0.49), x + w * 0.16, y, w * 0.74,
            { align = "center", h = h, serif = true })
        for _i, f in ipairs({ 0.26, 0.74 }) do
            self:rect(bb, x + w * 0.36, y + h * f, w * 0.34, 2, MID)
        end
    end
    self:outline(bb, x, y, w, h, border or Blitbuffer.COLOR_BLACK, 2)
end

-- Portrait sections are stacked, while landscape uses the same sections
-- side by side. Hits and drawing share these coordinates.
function StatsTabsView:panels(bb, fraction, wide_fraction)
    local top = self.detail_only and 24 or TOP
    local w, h = self.grid_w - X * 2, self.bottom - top - 24
    if self.wide then
        local col = math.floor((w - 2 * GAP) * (wide_fraction or 0.5))
        self:rect(bb, X + col + GAP, top, 2, h, SOFT)
        return { x = X, y = top, w = col, h = h },
            { x = X + col + 2 * GAP, y = top, w = w - 2 * GAP - col, h = h }
    end
    local first = math.floor(h * fraction)
    self:rect(bb, X, top + first, w, 3, Blitbuffer.COLOR_BLACK)
    return { x = X, y = top, w = w, h = first - 18 },
        { x = X, y = top + first + 18, w = w, h = h - first - 18 }
end

function StatsTabsView:heading(bb, p, title, note, action, data)
    local right = note and p.w * 0.47 or 0
    self:text(bb, title, 48, p.x, p.y, p.w - right, { serif = true, h = 76 })
    if note then
        local x = p.x + p.w - right
        self:text(bb, note, 34, x, p.y, right, { align = "right", bold = action ~= nil, fg = MID, h = 76 })
        if action then self:hit(action, x, p.y, right, 76, data) end
    end
end

function StatsTabsView:progress(bb, x, y, w, pct)
    self:rrect(bb, x, y, w, 16, G(201), 6)
    if pct > 0 then self:rrect(bb, x, y, math.min(w, math.max(12, w * pct)), 16, Accent.color(), 6) end
end

-- Keep a full column tappable, even on a day with no reading.
function StatsTabsView:chart(bb, p, values, labels, days)
    local peak, slot = 1, p.w / #values
    for _i, value in ipairs(values) do peak = math.max(peak, value) end
    local base = p.y + p.h - 60
    for i, v in ipairs(values) do
        local x = p.x + (i - 1) * slot
        local day = days and days[i]
        local today = day and day.today
        if not day or not day.future then
            local bh = v > 0 and math.max(6, (p.h - 120) * v / peak) or 0
            if bh > 0 then
                local color = days and not today and G(86) or Accent.color()
                self:rrect(bb, x + slot / 4, base - bh, slot / 2, bh, color, 7)
                self:rect(bb, x + slot / 4, base - bh / 2, slot / 2, bh / 2, color)
            end
            local value = v > 0 and v < 0.5 and "<1" or int(v)
            self:text(bb, value, 34, x, base - bh - 55, slot, { align = "center", h = 48, bold = today })
            if day then self:hit("details", x, p.y, slot, p.h, day) end
        end
        self:text(bb, labels[i], #values > 7 and 28 or 33, x, base + 6, slot,
            { align = "center", h = 48, bold = today, fg = day and day.future and FUTURE or MID })
    end
    self:rect(bb, p.x, base, p.w, 2, MID)
end

local function dayMonth(ts)
    local d = os.date("*t", ts)
    return T(_("%1 %2"), d.day, monthShort(d.month))
end

local function bookLabel(b)
    if b.omni_all then return T(_("%1 books"), b.omni_all) end
    if b.omni_k then return T(_("Book %1 of %2"), b.omni_k, b.omni_n) .. " · " .. b.omni_name end
    return b.author or ""
end

local function bookDuration(sec)
    if sec > 0 and sec < 59.5 then return T(_("%1 sec"), int(sec)) end
    return hm(sec)
end

-- All book lists use the same tap target and a fixed thumbnail size per row.
function StatsTabsView:bookRow(bb, x, y, w, h, b, kind, hide_cover)
    local reading, log = kind == "reading", kind == "log"
    local inset = 0
    if not hide_cover then
        local ch = math.min(h - 24, 152)
        local cw = math.floor(ch * 2 / 3)
        self:cover(bb, b, x, y + (h - ch) / 2, cw, ch)
        inset = cw + 24
    end
    local tx, tw = x + inset, w - inset - 312
    local by = y + (h - (reading and 130 or 104)) / 2
    self:text(bb, b.title, 39, tx, by, tw, { serif = true, h = 56 })
    self:text(bb, bookLabel(b), 31, tx, by + 57, tw, { fg = MID, h = 44 })
    local figure, info
    if reading then
        self:progress(bb, tx, by + 114, tw, b.pct)
        figure = int(100 * b.pct) .. "%"
        info = T(_("%1 / %2 pages"), b.cur, b.total)
    elseif log then
        figure, info = bookDuration(b.duration), pageCount(b.pages)
    else
        figure, info = dayMonth(b.last - self.S.shift), hm(b.dur)
    end
    self:text(bb, figure, 38, x + w - 284, y + h / 2 - 54, 242, { align = "right", bold = true, h = 54 })
    self:text(bb, info, 30, x + w - 284, y + h / 2 + 2, 242, { align = "right", fg = MID, h = 46 })
    self:text(bb, "›", 46, x + w - 32, y, 32, { align = "right", h = h })
    self:hit("book", x, y, w, h, b)
end

-- A date belongs to the link that opened the book, independent of which
-- day is highlighted in the Calendar tab.
function StatsTabsView:openBook(book, date, on_back)
    self.book, self.book_date, self.book_back = book, date, on_back
    self.activity = nil
    self:refresh()
    return true
end

function StatsTabsView:onZenStatsBookBack()
    if not self.book then return false end
    local on_back = self.book_back
    self.activity = nil
    self.book, self.book_date, self.book_back = nil, nil, nil
    if not self.detail_only then self:refresh() end
    if on_back then on_back() end
    return true
end

-- KOReader's native list provides pagination and title search. Remember the
-- selected ID so Back returns to the right page even if the list has changed.
function StatsTabsView:allBooks(selected)
    local items = {}
    for i, book in ipairs(Data.allBooks(self.S)) do
        items[i] = {
            text = book.title .. (book.author ~= "" and "  ·  " .. book.author or ""),
            mandatory = hm(book.dur), id = book.id,
        }
        if book.id == selected then items.current = i end
    end
    if #items == 0 then return true end
    local picker
    picker = require("ui/widget/menu"):new{
        title = _("All books"), item_table = items,
        is_borderless = true, is_popout = false, items_max_lines = 2,
        onMenuSelect = function(_menu, item)
            UIManager:close(picker)
            local book = Data.bookInfo(self.S, item.id)
            if book then self:openBook(book, nil, function() self:allBooks(item.id) end) end
            return true
        end,
        close_callback = function() UIManager:close(picker) end,
    }
    UIManager:show(picker)
    return true
end

-- The header and lifetime totals stay in place when switching to Activity.
function StatsTabsView:bookHeader(bb, a, b, log, raw)
    self:text(bb, "‹ " .. _("Back"), 40, a.x, a.y, a.w / 4, { bold = true, h = 86 })
    self:hit("back", a.x, a.y, a.w / 4, 86)
    if log then
        local date = self.book_date
        local label = date and dayMonth(os.time{
            year = date.y, month = date.m, day = date.d, hour = 12,
        }) .. " " .. date.y or _("Today")
        local fig = bookDuration(log.duration) .. " · " .. pageCount(log.pages)
        local n = self:text(bb, fig, 34, a.x + a.w / 2, a.y, a.w / 2, { bold = true, h = 86, align = "right" })
        self:text(bb, label, 33, a.x + a.w / 4, a.y, a.w * 0.75 - n - 26, { h = 86, fg = MID, align = "right" })
    else
        local status = b.finished and _("Finished") or raw.meta and raw.meta.status == "reading" and _("Reading")
        if status then self:text(bb, status, 34, a.x + a.w / 2, a.y, a.w / 2, { h = 86, align = "right" }) end
    end

    local foot = a.y + a.h - (self.wide and 206 or 168)
    local room = foot - a.y - 86
    local ch = math.min(self.wide and 446 or 408, room - 28)
    local cw = math.floor(ch * 2 / 3)
    local y = a.y + 86 + (room - ch) / 2
    self:cover(bb, b, a.x, y, cw, ch)
    local x, w = a.x + cw + 36, a.w - cw - 36
    local progress = b.pct and b.total > 0
    local title = require("ui/widget/textboxwidget"):new{
        text = b.title, face = self:face(48, true), width = self:p(w),
        height = self:p(math.min(210, ch - (progress and 170 or 68))),
        height_adjust = true, height_overflow_show_ellipsis = true, line_height = 0.2,
    }
    local th = math.min(title:getAllLineCount() * title:getLineHeight(), title:getSize().h) / self.k
    local ty = y + math.max(0, (ch - th - (progress and 170 or 68)) / 2)
    title:paintTo(bb, self:p(x), self:p(ty))
    title:free()
    local by = ty + th + 8
    self:text(bb, bookLabel(b), 36, x, by, w, { fg = MID, h = 56 })
    if progress then
        self:progress(bb, x, by + 82, w, b.pct)
        self:text(bb, T(_("%1 / %2 pages"), b.cur, b.total) .. " · " .. int(100 * b.pct) .. "%",
            35, x, by + 110, w, { bold = true, h = 60 })
    end
    self:rect(bb, a.x, foot, a.w, 2, SOFT)
    return foot + (a.y + a.h - foot - 142) / 2
end

function StatsTabsView:bookFigures(bb, p, y, stats)
    local col = p.w / #stats
    for i, stat in ipairs(stats) do
        local x = p.x + (i - 1) * col
        if i > 1 then self:vdiv(bb, x, y + 20, 106) end
        self:text(bb, stat[2], self.wide and 47 or 52, x + 4, y, col - 8,
            { bold = true, h = 84, align = "center" })
        self:text(bb, stat[1], 32, x + 4, y + 82, col - 8, { fg = MID, h = 56, align = "center" })
    end
end

-- Show a precise pace even when a page takes less than a minute.
local function timePerPage(seconds)
    local s = math.floor(seconds + 0.5)
    if s < 60 or s % 60 == 0 then return bookDuration(s) end
    return T(_("%1 min %2 sec"), math.floor(s / 60), s % 60)
end

function StatsTabsView:bookActivity(bb, p, duration, raw)
    local activity = self.activity
    local last = os.date("*t", activity.last_ts)
    local values, labels = {}, {}
    for i, seconds in ipairs(activity.week) do
        values[i] = seconds / 60
        labels[i] = wday((last.wday - 1 + i - 7) % 7 + 1)
    end
    local first = os.time{ year = last.year, month = last.month, day = last.day - 6, hour = 12 }
    local range = dayMonth(first) .. " – " .. dayMonth(activity.last_ts) .. " " .. last.year
    self:bookFigures(bb, p, p.y + 110, {
        { _("Sessions"), int(raw.session_count) },
        { _("Average session"), bookDuration(duration / raw.session_count) },
        { _("Longest session"), bookDuration(raw.longest_session_sec) },
    })
    local row_h = math.min(128, math.floor(p.h * 0.115))
    local top = p.y + 264
    local chart_y = top + row_h * 2
    self:rect(bb, p.x, chart_y, p.w, 2, SOFT)
    self:text(bb, _("Minutes"), 36, p.x, chart_y + 10, p.w * 0.4, { h = 58, bold = true })
    self:text(bb, range, 33, p.x + p.w * 0.4, chart_y + 10, p.w * 0.6, { h = 58, align = "right", fg = MID })
    self:chart(bb, { x = p.x, y = chart_y + 76, w = p.w, h = p.y + p.h - chart_y - 76 }, values, labels)
    local streak = activity.best_streak
    local best = datetime.secondsToDate(activity.best_ts, true)
    return {
        { _("Best day"), best .. " · " .. bookDuration(activity.best_sec) },
        { _("Longest streak"), streak == 1 and _("1 day") or T(_("%1 days"), streak) },
    }, top, row_h
end

function StatsTabsView:bookSummary(p, b, raw, duration, pages, days)
    local rows = {}
    local pace = duration and pages and pages > 0 and duration / pages
    -- The shelf can infer progress from pages logged, which can include rereads.
    -- Only estimate a finish time from a saved position.
    if pace and raw.meta and raw.meta.percent and not b.finished and b.cur and b.cur > 0 and b.total > b.cur then
        -- If the book has no standard page count, convert the remaining
        -- screen pages to the same units that were used to calculate pace.
        local left = b.total - b.cur
        local estimate = left * pace * (raw.std and 1 or self.S.fallback_page_ratio)
        rows[#rows + 1] = { _("Estimated time left"), bookDuration(estimate) .. " · " .. pageCount(left) }
    end
    rows[#rows + 1] = { _("Time per page"), pace and timePerPage(pace) or "–" }
    if days > 0 then
        rows[#rows + 1] = { _("Per reading day"), hm(raw.read_day_sec / days) .. " · " .. pageCount(raw.read_day_pages / days) }
    end
    local shift = raw.legacy and 0 or self.S.shift
    if b.first then
        rows[#rows + 1] = { _("Started"), datetime.secondsToDate(b.first - shift, true) }
    end
    if b.last then
        rows[#rows + 1] = { b.finished and _("Finished") or _("Last read"), datetime.secondsToDate(b.last - shift, true) }
    end
    return rows, p.y + 118, math.min(184, (p.h - 118) / #rows)
end

function StatsTabsView:bookDetails(bb, b)
    local log = b.duration and b
    if log then b = Data.bookInfo(self.S, log.id) or log end
    local raw = self.S.by_id[b.id] or {}
    local duration = b.dur or raw.dur
    local pages = b.dpages or raw.dpages
    local days = b.read_days or raw.read_days or 0
    local a, p = self:panels(bb, 0.47)
    local y = self:bookHeader(bb, a, b, log, raw)
    self:bookFigures(bb, a, y, {
        { _("Reading time"), duration and bookDuration(duration) or "–" },
        { _("Pages read"), pages and int(pages) or "–" },
        { _("Reading days"), (raw.legacy or not duration) and "–" or int(days) },
    })

    local active = self.activity ~= nil
    self:text(bb, active and _("Activity") or _("Book details"), 48, p.x, p.y, p.w * 0.6, { serif = true, h = 92 })
    if raw.session_count and raw.session_count > 0 then
        local w = math.floor(p.w * 0.38)
        local x = p.x + p.w - w
        self:rbox(bb, x, p.y + 6, w, 80, 3, 12)
        self:text(bb, active and "‹ " .. _("Book details") or _("Activity") .. " ›",
            36, x, p.y, w, { align = "center", h = 92, bold = true })
        self:hit(active and "book_summary" or "book_activity", x, p.y, w, 94)
    end
    local rows, top, h
    if active then
        rows, top, h = self:bookActivity(bb, p, duration, raw)
    else
        rows, top, h = self:bookSummary(p, b, raw, duration, pages, days)
    end
    for i, row in ipairs(rows) do
        local ry = top + (i - 1) * h
        self:rect(bb, p.x, ry, p.w, 2, SOFT)
        local split = p.w * (active and 0.37 or 0.43)
        self:text(bb, row[1], 36, p.x, ry, split, { h = h })
        self:text(bb, row[2], 36, p.x + split, ry, p.w - split, { h = h, bold = true, align = "right" })
    end
end

function StatsTabsView:overview(bb)
    local S = self.S
    local a, b = self:panels(bb, 0.635)
    local today = { y = S.year, m = S.month, d = S.day }
    local list = Data.dayBooks(S, S.year, S.month, S.day)
    self:heading(bb, a, _("Today"), _("Day details") .. " ›", "details", today)
    local figs = { { hm(S.today_sec), _("Reading time") }, { int(S.today_pages), _("Pages") }, { #list, _("Books") } }
    local cw = a.w / 3
    for i, pair in ipairs(figs) do
        local x = a.x + (i - 1) * cw
        if i > 1 then self:vdiv(bb, x, a.y + 94, 122) end
        self:text(bb, pair[1], i == 1 and 53 or 62, x + 6, a.y + 76, cw - 12, { bold = true, align = "center", h = 92 })
        self:text(bb, pair[2], 32, x, a.y + 166, cw, { align = "center", fg = MID, h = 60 })
    end
    local sy = a.y + 254
    if self.goal then
        local g = self.goal
        self:progress(bb, a.x, sy + 16, a.w * 0.44, g.current / g.target)
        local unit = g.time and _("min") or _("pages")
        self:text(bb, T(_("Home goal: %1 / %2 %3"), g.current, g.target, unit),
            32, a.x + a.w * 0.45, sy, a.w * 0.55, { align = "right", h = 48 })
        sy = sy + 80
    end
    self:rect(bb, a.x, sy, a.w, 3, Blitbuffer.COLOR_BLACK)
    sy = sy + 19
    self:text(bb, _("This week"), 46, a.x, sy, a.w - 394, { serif = true, h = 80 })
    local toggle = a.x + a.w - 380
    for i, label in ipairs({ _("Minutes"), _("Pages") }) do
        local selected = (i == 2) == (self.show_pages == true)
        local x = toggle + (i - 1) * 190
        if selected then self:rect(bb, x, sy, 190, 80, Accent.color()) end
        self:text(bb, label, 33, x, sy, 190, { align = "center", h = 80,
            bold = selected, fg = selected and Accent.foreground() or MID })
        self:hit("metric", x, sy, 190, 80, i == 2)
    end
    self:outline(bb, toggle, sy, 380, 80, Blitbuffer.COLOR_BLACK, 3)
    local week = Data.week(S, self.monday_first)
    local summary = hm(week.sec) .. "   ·   " .. pageCount(week.pages)
        .. "   ·   " .. (week.days_read == 1 and _("1 reading day") or T(_("%1 reading days"), week.days_read))
    self:text(bb, summary, 35, a.x, sy + 94, a.w, { bold = true, h = 62 })
    local vals, labels = {}, {}
    for i, d in ipairs(week.days) do
        vals[i] = self.show_pages and math.floor(d.pages + 0.5) or math.floor(d.sec / 60 + 0.5)
        labels[i] = d.today and _("Today") or wday(d.wday)
    end
    local cy = sy + 179
    self:chart(bb, { x = a.x, y = cy, w = a.w, h = a.y + a.h - cy }, vals, labels, week.days)

    self:heading(bb, b, _("Read today"), _("Books") .. " ›", "tab", 2)
    if #list == 0 then
        self:text(bb, _("No reading logged today."), 36, b.x, b.y + 120, b.w, { fg = MID })
    else
        local n = math.min(#list, self.wide and 4 or 2)
        local h = math.min(196, (b.h - 90) / n)
        for i = 1, n do
            local y = b.y + 86 + (i - 1) * h
            if i > 1 then self:rect(bb, b.x, y, b.w, 2, SOFT) end
            self:bookRow(bb, b.x, y, b.w, h, list[i], "log")
        end
    end
end

function StatsTabsView:books(bb)
    local S = self.S
    local a, b = self:panels(bb, 0.69)
    local count = math.max(1, #S.reading) + math.max(1, #S.recent)
    local row = math.min(212, (a.h - 196) / count)
    local y = a.y
    for i, group in ipairs({
        { _("Currently reading"), S.reading, "reading" },
        { _("Recently finished"), S.recent, "finished" },
    }) do
        if i == 2 then
            y = y + 16
            self:rect(bb, a.x, y, a.w, 3, Blitbuffer.COLOR_BLACK)
            y = y + 16
        end
        if i == 1 and S.total_sec > 0 then
            self:text(bb, group[1], 46, a.x, y, a.w * 0.68, { serif = true, h = 80 })
            self:text(bb, _("All books") .. " ›", 34, a.x + a.w * 0.68, y, a.w * 0.32,
                { align = "right", bold = true, fg = MID, h = 80 })
            self:hit("all_books", a.x + a.w * 0.68, y, a.w * 0.32, 80)
        else
            self:text(bb, group[1], 46, a.x, y, a.w, { serif = true, h = 80 })
        end
        y = y + 80
        if #group[2] == 0 then
            local empty = i == 1 and _("No books in progress.") or _("No recently finished books.")
            self:text(bb, empty, 34, a.x, y, a.w, { fg = MID, h = row })
            y = y + row
        end
        for j, book in ipairs(group[2]) do
            if j > 1 then self:rect(bb, a.x, y, a.w, 2, SOFT) end
            self:bookRow(bb, a.x, y, a.w, row, book, group[3])
            y = y + row
        end
    end
    self:heading(bb, b, _("Time by weekday"))
    self:text(bb, _("Avg. minutes, last 3 months"), 32, b.x, b.y + 78, b.w, { fg = MID, h = 52 })
    local vals, labels = {}, {}
    for i = 1, 7 do
        local k = self.monday_first and i or ((i + 5) % 7 + 1)
        vals[i], labels[i] = math.floor(S.weekday[k] + 0.5), wday(k % 7 + 1)
    end
    self:chart(bb, { x = b.x, y = b.y + 140, w = b.w, h = b.h - 140 }, vals, labels)
end


-- Keep the same selection and tap bounds in both calendar modes.
local function minuteShade(sec)
    if sec < 60 then return end
    if sec < 30 * 60 then return G(239) end
    if sec < 60 * 60 then return G(221) end
    if sec < 100 * 60 then return G(187) end
    return G(153)
end

function StatsTabsView:calendarDay(bb, cell, x, y, w, h)
    local selected = cell.d == self.cal_d and not cell.future
    local fg = cell.future and FUTURE or Blitbuffer.COLOR_BLACK
    if not cell.future then self:hit("pick", x, y, w, h, cell.d) end
    if selected then
        self:rrect(bb, x + 4, y + 4, w - 8, h - 8, Accent.color(), 8)
        fg = Accent.foreground()
    end
    local mins = cell.sec < 60 and "<1" or int(cell.sec / 60)
    if not self.calendar_covers then
        if not selected and not cell.future then
            local shade = minuteShade(cell.sec)
            if shade then self:rrect(bb, x + 4, y + 4, w - 8, h - 8, shade, 8) end
            self:rbox(bb, x + 4, y + 4, w - 8, h - 8, cell.today and 6 or 2, 8,
                cell.today and Accent.color() or G(150))
        end
        self:text(bb, cell.d, 35, x, y + 4, w, { bold = true, align = "center", fg = fg, h = h / 2 - 4 })
        if not cell.future then
            local duration = cell.sec > 0 and T(_("%1 min"), mins) or "–"
            self:text(bb, duration, 29, x, y + h / 2, w, { align = "center", fg = fg, h = h / 2 - 4 })
        end
        return
    end
    -- The cover represents the longest read, the minutes include every title.
    local cw = math.floor(math.min(w * 0.47, h * 0.54))
    local ch = math.floor(cw * 1.5)
    local th = math.min(h - 16, 116)
    local tx, ty, tw = x + 4, y + (h - th) / 2, w - cw - 16
    self:text(bb, cell.d, 34, tx, ty, tw, { bold = cell.book ~= nil or selected, align = "center", fg = fg, h = 40 })
    if cell.today then self:rect(bb, tx + tw / 2 - 21, ty + 40, 42, 4, fg) end
    if cell.book then
        self:cover(bb, cell.book, x + w - cw - 9, y + (h - ch) / 2, cw, ch, selected and fg or nil)
        if cell.book_count > 1 then
            self:text(bb, "+" .. (cell.book_count - 1), 24, tx, ty + 44, tw,
                { align = "center", bold = true, fg = fg, h = th - 76 })
        end
    end
    if cell.sec > 0 and not cell.future then
        self:text(bb, T(_("%1m"), mins), #mins > 2 and 21 or 25, tx, ty + th - 32, tw,
            { align = "center", fg = fg, h = 32 })
    end
end

function StatsTabsView:calendarBooks(bb, p, date, weekday)
    local list = Data.dayBooks(self.S, date.y, date.m, date.d)
    local limit = math.min(#list, self.wide and 6 or 2)
    local label = T(_("%1, %2"), wday(weekday), T(_("%1 %2"), date.d,
        self.wide and monthShort(date.m) or month(date.m)))
    local action = #list > limit and T(_("All %1 books"), #list) or _("Day details")
    self:heading(bb, p, label, #list > 0 and action .. " ›" or nil, "details", date)
    if limit == 0 then
        self:text(bb, _("No reading logged."), 34, p.x, p.y + 100, p.w, { fg = MID })
        return
    end
    local row = math.min(self.wide and 236 or 142, (p.h - 82) / limit)
    for i = 1, limit do
        local book, x, w = list[i], p.x, p.w
        local y = p.y + 82 + (i - 1) * row
        if i > 1 then self:rect(bb, x, y, w, 2, SOFT) end
        if self.wide then
            self:bookRow(bb, x, y, w, row, book, "log", not self.calendar_covers)
        else
            local inset = 0
            if self.calendar_covers then
                local ch = row - 16
                local cw = math.floor(ch * 2 / 3)
                self:cover(bb, book, x, y + 8, cw, ch)
                inset = cw + 20
            end
            self:text(bb, book.title, 36, x + inset, y, w - inset - 500, { h = row, bold = true })
            self:text(bb, pageCount(book.pages), 32, x + w - 480, y, 200, { align = "right", h = row })
            self:text(bb, bookDuration(book.duration), 34, x + w - 270, y, 230,
                { align = "right", h = row, bold = true })
            self:text(bb, "›", 46, x + w - 32, y, 32, { align = "right", h = row })
            self:hit("book", x, y, w, row, book)
        end
    end
end

function StatsTabsView:calendar(bb)
    local S = self.S
    local C = Data.calendar(S, self.cal_y, self.cal_m, self.monday_first)
    local a, b = self:panels(bb, 0.77, 0.57)
    local summary = self.wide and b or a
    local title = month(C.m) .. " " .. C.y
    local nav_w = a.w - 360
    self:text(bb, title, 48, a.x + 100, a.y, nav_w - 200, { serif = true, align = "center", h = 86 })
    for i, action in ipairs({ "prev", "next" }) do
        local x = i == 1 and a.x or a.x + nav_w - 96
        local key = string.format("%04d-%02d", C.y, C.m)
        local disabled = (i == 1 and (not S.first_ym or key <= S.first_ym))
            or (i == 2 and C.y == S.year and C.m == S.month)
        local fg = disabled and SOFT or Blitbuffer.COLOR_BLACK
        self:rbox(bb, x, a.y, 96, 86, 3, 12, fg)
        self:text(bb, i == 1 and "‹" or "›", 56, x, a.y, 96, { align = "center", h = 86, fg = fg })
        if not disabled then self:hit(action, x, a.y, 96, 86) end
    end

    -- The label and switch are one target, separate from month navigation.
    local right = a.x + a.w
    self:text(bb, _("Covers"), 36, right - 332, a.y, 202, { align = "right", bold = true, h = 86 })
    local toggle = ZenToggle:new{ width = self:p(110), height = self:p(56), value = self.calendar_covers }
    toggle:paintTo(bb, self:p(right - 110), self:p(a.y + 15))
    self:hit("calendar_covers", right - 332, a.y, 332, 86)

    local stats = {
        { _("Reading days"), C.days_read .. " / " .. C.days_total },
        { _("Reading time"), hm(C.sec) },
        { _("Sessions"), C.sessions },
    }
    local sy = summary.y + (self.wide and 0 or 102)
    local sw = summary.w / 3
    for i, pair in ipairs(stats) do
        local x = summary.x + (i - 1) * sw
        if i > 1 then self:vdiv(bb, x, sy + 12, 90) end
        self:text(bb, pair[2], 40, x, sy, sw, { align = "center", bold = true, h = 62 })
        self:text(bb, pair[1], 30, x, sy + 62, sw, { align = "center", fg = MID, h = 46 })
    end

    local rows = math.ceil((C.lead + C.days) / 7)
    local gy = a.y + (self.wide and 172 or 290)
    local cw, ch = a.w / 7, (a.y + a.h - gy) / rows
    for i = 1, 7 do
        local x = a.x + (i - 1) * cw
        self:text(bb, wday(self.monday_first and i % 7 + 1 or i), 32, x, gy - 60,
            cw, { align = "center", h = 50, bold = true })
        if self.calendar_covers and i > 1 then self:vdiv(bb, x, gy, rows * ch) end
    end
    if self.calendar_covers then
        for r = 0, rows - 1 do self:rect(bb, a.x, gy + r * ch, a.w, 2, SOFT) end
    end
    for d, cell in ipairs(C.cells) do
        local idx = C.lead + d - 1
        self:calendarDay(bb, cell, a.x + idx % 7 * cw, gy + math.floor(idx / 7) * ch, cw, ch)
    end

    if self.wide then
        self:rect(bb, b.x, b.y + 132, b.w, 3, MID)
        b.y, b.h = b.y + 150, b.h - 150
    end
    local weekday = (C.lead + self.cal_d - 1 + (self.monday_first and 1 or 0)) % 7 + 1
    self:calendarBooks(bb, b, { y = C.y, m = C.m, d = self.cal_d }, weekday)
end

function StatsTabsView:totals(bb)
    local S = self.S
    local a, b = self:panels(bb, 0.47)
    self:heading(bb, a, _("Reading totals"), S.total_sec > 0 and _("All books") .. " ›" or nil, "all_books")
    local function speed(n) return n and dec(n) or "–" end
    local rows = {
        { _("Period"), _("Pages"), _("Time"), _("min / page") },
        { T(_("%1 so far"), month(S.month)), int(S.cur_month.pages), hm(S.cur_month.sec), speed(S.cur_speed) },
        { _("Daily average"), int(S.daily_pages), hm(S.daily_sec), speed(S.cur_speed) },
        { month(S.prev.m), int(S.prev.pages), hm(S.prev.sec), speed(S.prev.speed) },
        { _("Monthly average"), S.monthly_pages and int(S.monthly_pages) or "–",
            S.monthly_sec and hm(S.monthly_sec) or "–",
            speed(S.monthly_pages and S.monthly_pages > 0 and S.monthly_sec / 60 / S.monthly_pages) },
        { _("All time"), int(S.total_pages), hm(S.total_sec), speed(S.speed_all) },
    }
    local columns = { 0, 0.38, 0.54, 0.81, 1 }
    local h = (a.h - 158) / #rows
    for i, row in ipairs(rows) do
        local y = a.y + 80 + (i - 1) * h
        if i > 1 then self:rect(bb, a.x, y, a.w, 2, (i == 2 or i == #rows) and MID or SOFT) end
        for j, value in ipairs(row) do
            local x = a.x + a.w * columns[j]
            local w = a.w * (columns[j + 1] - columns[j])
            self:text(bb, value, i == 1 and 30 or 35, x, y, w - 8,
                { align = j == 1 and "left" or "right", bold = i == #rows, h = h })
        end
    end
    if S.full_months > 0 then
        self:text(bb, T(_("Completed months with reading: %1"), S.full_months),
            30, a.x, a.y + a.h - 64, a.w, { fg = MID, h = 58 })
    end

    local vals, labels, finished = {}, {}, 0
    for i = 1, 12 do
        local y, m = Data.monthsBack(S.year, S.month, 12 - i)
        vals[i] = S.finished_by_month[string.format("%04d-%02d", y, m)] or 0
        finished = finished + vals[i]
        labels[i] = monthShort(m)
    end
    self:heading(bb, b, _("Books finished"), T(_("%1 in %2 · %3 all time"), S.fin_this_year, S.year, S.finished_total))
    self:text(bb, T(_("Finished in the last 12 months: %1"), finished), 31, b.x, b.y + 80, b.w, { fg = MID, h = 52 })
    local divider = b.y + b.h - 226
    self:chart(bb, { x = b.x, y = b.y + 152, w = b.w, h = divider - b.y - 174 }, vals, labels)
    self:rect(bb, b.x, divider, b.w, 3, Blitbuffer.COLOR_BLACK)
    self:text(bb, _("Average per finished book"), 43, b.x, divider + 18, b.w, { serif = true, h = 70 })
    local cw = b.w / 2
    self:vdiv(bb, b.x + cw, divider + 102, 106)
    for i, pair in ipairs({
        { _("Reading days"), S.fin_avg_days or "–" },
        { _("Reading time"), S.fin_avg_sec and hm(S.fin_avg_sec) or "–" },
    }) do
        local x = b.x + (i - 1) * cw
        self:text(bb, pair[2], 46, x, divider + 95, cw, { bold = true, align = "center", h = 70 })
        self:text(bb, pair[1], 32, x, divider + 165, cw, { fg = MID, align = "center", h = 52 })
    end
end

function StatsTabsView:skeleton(bb)
    local a, b = self:panels(bb, 0.54)
    self:text(bb, _("Calculating statistics…"), 36, a.x, a.y, a.w, { h = 80 })
    for _i, p in ipairs({ a, b }) do
        for y = p.y + 104, p.y + p.h - 70, 136 do
            self:rrect(bb, p.x, y, p.w, 24, SOFT, 10)
            self:rrect(bb, p.x, y + 40, p.w * 0.58, 24, SOFT, 10)
        end
    end
end


-- ---- painting / events -------------------------------------------------------

function StatsTabsView:getSize()
    return self.dimen
end

function StatsTabsView:paintTo(bb, x, y)
    self.dimen.x, self.dimen.y = x, y
    self.hits = {}
    self.visible_covers = {}
    local path = Background.library_path()
    self.wallpaper = path ~= ""
        and Background.paintScreenRegion(bb, x, y, x, y, self.dimen.w, self.dimen.h, path)
    if not self.wallpaper then
        bb:paintRect(x, y, self.dimen.w, self.dimen.h, Blitbuffer.COLOR_WHITE)
    end
    -- paint in grid coordinates (0, 0) into a buffer of the page's own size
    local buf = Blitbuffer.new(self.pw, self.ph, bb:getType())
    buf:blitFrom(bb, 0, 0, x + self.ox, y, self.pw, self.ph) -- wallpaper or white
    local ok, err = pcall(function()
        if not self.detail_only then self:tabs(buf) end
        if self.loading then self:skeleton(buf)
        elseif not self.S then
            self:text(buf, self.error_text or _("No reading statistics yet."), 32, X, TOP + 40, self.grid_w - 2 * X,
                { align = "center", fg = MID })
        elseif self.book then self:bookDetails(buf, self.book)
        elseif self.S.total_sec == 0 and self.S.finished_total == 0 then
            local y0 = self.bottom / 2 - 70
            self:text(buf, _("No reading history yet"), 50, X, y0, self.grid_w - 2 * X,
                { align = "center", serif = true, h = 80 })
            self:text(buf, _("Read a few pages with KOReader statistics enabled."), 34,
                X, y0 + 94, self.grid_w - 2 * X, { align = "center", fg = MID, h = 60 })
        elseif self.page == 1 then self:overview(buf)
        elseif self.page == 2 then self:books(buf)
        elseif self.page == 3 then self:calendar(buf)
        else self:totals(buf) end
    end)
    releaseCovers(self.covers, self.visible_covers)
    if not ok then
        require("common/zen_logger").new("stats_tabs").warn("paint failed:", err)
    end
    bb:blitFrom(buf, x + self.ox, y, 0, 0, self.pw, self.ph)
    buf:free()
end

--- Replace the snapshot in place so rollover keeps the current tab and detail.
function StatsTabsView:setData(S, error_text)
    releaseCovers(self.covers)
    local previous, book = self.S, self.book
    self.S, self.error_text, self.loading = S, error_text, false
    self.book = nil
    self.activity = self.activity and S and book and Data.bookActivity(S, book.id)
    if S and book and S.by_id[book.id] then
        if book.duration then
            self.book = Data.bookForDay(S, book.id, self.book_date)
        else
            self.book = Data.bookInfo(S, book.id)
        end
    end
    if not self.book then self.book_date, self.book_back = nil, nil end
    -- Follow Today across the cutoff, but keep an explicit historical selection.
    if S and previous and last_date and ((self.page == 3 and self.book_date) or self.cal_y ~= previous.year
            or self.cal_m ~= previous.month or self.cal_d ~= previous.day) then
        local ym = string.format("%04d-%02d", self.cal_y, self.cal_m)
        if ym < S.ym or (ym == S.ym and self.cal_d <= S.day) then
            last_date.today, last_date.day = S.ym, S.day
        end
    end
    if S then self:restoreDate() end
    self:refresh()
end

-- Rotation recreates the standalone page. Keep an explicitly selected
-- date for this reading day, without retaining the previous snapshot.
function StatsTabsView:restoreDate()
    local S = self.S
    self.cal_y, self.cal_m, self.cal_d = S.year, S.month, S.day
    if last_date and last_date.today == S.ym and last_date.day == S.day and S.first_ym
            and string.format("%04d-%02d", last_date.y, last_date.m) >= S.first_ym then
        self.cal_y, self.cal_m, self.cal_d = last_date.y, last_date.m, last_date.d
    else
        last_date = nil
    end
end

function StatsTabsView:selectDate(y, m, d)
    self.cal_y, self.cal_m, self.cal_d = y, m, d
    last_date = { y = y, m = m, d = d, today = self.S.ym, day = self.S.day }
    self:refresh()
end

function StatsTabsView:refresh()
    UIManager:setDirty(self.show_parent or self, function() return "ui", self.dimen end)
end

function StatsTabsView:setPage(n)
    n = math.max(1, math.min(PAGE_COUNT, n))
    if n == self.page and not self.book then return true end
    self.activity = nil
    self.book, self.book_date, self.book_back = nil, nil, nil
    self.page = n
    last_page = n
    self:refresh()
    return true
end

function StatsTabsView:shiftMonth(delta)
    local S = self.S
    local y, m = Data.monthsBack(self.cal_y, self.cal_m, -delta)
    local key = string.format("%04d-%02d", y, m)
    if key > string.format("%04d-%02d", S.year, S.month) then return end
    if S.first_ym and key < S.first_ym then return end
    self:selectDate(y, m, y == S.year and m == S.month and S.day or Data.daysInMonth(y, m))
end

function StatsTabsView:onZenStatsTabsTap(_arg, ges)
    local px = ges.pos.x - self.dimen.x - self.ox
    local py = ges.pos.y - self.dimen.y
    for _i, h in ipairs(self.hits) do
        if px >= h.x and px < h.x + h.w and py >= h.y and py < h.y + h.h then
            if h.id == "tab" then return self:setPage(h.data)
            elseif h.id == "prev" then self:shiftMonth(-1) return true
            elseif h.id == "next" then self:shiftMonth(1) return true
            elseif h.id == "calendar_covers" then
                self.calendar_covers = not self.calendar_covers
                if self.on_calendar_covers_changed then self.on_calendar_covers_changed(self.calendar_covers) end
            elseif h.id == "details" then
                if self.on_day_tap then self.on_day_tap(h.data.y, h.data.m, h.data.d) end
                return true
            elseif h.id == "pick" then
                self:selectDate(self.cal_y, self.cal_m, h.data)
                return true
            elseif h.id == "metric" then self.show_pages, last_metric = h.data, h.data
            elseif h.id == "all_books" then return self:allBooks()
            elseif h.id == "book_activity" and self.book then self.activity = Data.bookActivity(self.S, self.book.id)
            elseif h.id == "book_summary" then self.activity = nil
            elseif h.id == "book" then
                local date = self.page == 3 and { y = self.cal_y, m = self.cal_m, d = self.cal_d } or nil
                return self:openBook(h.data, date)
            elseif h.id == "back" then return self:onZenStatsBookBack()
            end
            self:refresh()
            return true
        end
    end
    return false
end

function StatsTabsView:onZenStatsTabsSwipe(_arg, ges)
    if self.book and ges.direction == "east" then return self:onZenStatsBookBack() end
    if self.detail_only then return true end
    if ges.direction == "west" then return self:setPage(self.page + 1) end
    if ges.direction == "east" then return self:setPage(self.page - 1) end
    return false
end

function StatsTabsView:free()
    releaseCovers(self.covers)
end

function StatsTabsView:onCloseWidget()
    self:free()
end

return StatsTabsView
