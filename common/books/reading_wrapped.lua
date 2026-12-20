-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Yearly Reading Wrapped: StatsDB.queryWrapped() as WrappedScreen slides, one stat and quip each. Auto-shows
-- once after its release and every December (also in Zen Settings > Extras); covers load a slide ahead.

local _ = require("gettext")
local T = require("ffi/util").template
local datetime = require("datetime")

---@class ZenReadingWrapped
local M = {}
M.MIN_DURATION = 600 -- seconds read this year below which auto-show is skipped
M.MAX_FLOW = 3       -- covers in a coverflow

local function icon(name)
    local icon_utils = require("common/ui/icons/icon_utils")
    return icon_utils.resolveIcon(icon_utils.pluginDir(), name)
end

local function fmt_time(secs)
    return datetime.secondsToClockDuration("letters", math.floor(secs or 0), true)
end

local function month_name(ts, long)
    local key = os.date(long and "%B" or "%b", ts)
    return (long and datetime.longMonthTranslation or datetime.shortMonthTranslation)[key] or key
end

local function date_parts(date)
    local year, month, day = tostring(date or ""):match("^(%d+)%-(%d+)%-(%d+)$")
    return tonumber(year), tonumber(month), tonumber(day)
end

local function date_ts(date)
    local year, month, day = date_parts(date)
    return year and os.time({ year = year, month = month, day = day, hour = 12 })
end

-- nil for empty or KOReader's "N/A" placeholder.
local function clean(text)
    text = tostring(text or ""):match("^%s*(.-)%s*$")
    if text == "" or text == "N/A" then return nil end
    return text
end

local function series_name(text)
    return clean((tostring(text or ""):gsub("%s+#%S+$", "")))
end

-- "A, B" from KOReader's newline-separated authors.
local function byline(authors)
    local text = clean(authors)
    return text and (text:gsub("%s*\n%s*", ", "))
end

local function any(quips)
    return quips[math.random(#quips)]
end

-- tiers = { { upper_bound, { quips } }, ... }: the first tier whose bound exceeds value wins.
local function pick(tiers, value)
    for _i, tier in ipairs(tiers) do
        if value < tier[1] then return any(tier[2]) end
    end
end

-- Numbers in quips are template arguments, never literals, so they always match the data.
local LOTR_HOURS = 11.4  -- extended trilogy
local FLIGHT_HOURS = 16  -- transatlantic round trip

local TIME_QUIPS = { -- hours; %1 hours, %2 full days, %3 trilogy runs, %4 round trips
    { 5, { _("A quiet year. The books are patient."), _("Short and sweet. Every page still counts."), _("Warm-up lap. Next year we sprint.") } },
    { 20, { _("A long weekend's worth of reading. Not bad at all."), _("That's a full binge-watch session, but with better dialogue.") } },
    { 50, { _("%1 hours lost in other worlds. Worth every one."), _("That's a lot of pages turned instead of doom-scrolled.") } },
    { 100, { _("%2 full days of your life, spent entirely on purpose."), _("Your screen time report would be jealous.") } },
    { 250, { _("You could have watched every Lord of the Rings extended cut… %3 times. You chose books."), _("That's a transatlantic flight. %4 of them. Round trip.") } },
    { 500, { _("%2 solid days of reading. Sleep is for people with fewer books."), _("At this point the library owes you a key.") } },
    { math.huge, { _("%2 days, non-stop, nose in a book. Legendary."), _("You didn't read this year. You lived there.") } },
}

local PAGE_QUIPS = { -- %1 pages
    { 500, { _("A solid start. Every page is a small win."), _("Pages add up. So does the habit.") } },
    { 2000, { _("That's a doorstopper and then some."), _("Enough pages to prop open every door in the house.") } },
    { 5000, { _("Thousands of pages. Your thumb deserves a medal."), _("A small library's worth of page turns.") } },
    { 10000, { _("Five figures are in sight. Keep turning."), _("That's a bookshelf you read, not just owned.") } },
    { math.huge, { _("%1 pages. The paper industry sends its regards."), _("%1 pages. Some people run marathons. You read them.") } },
}

local BOOK_QUIPS = { -- %1 books
    { 2, { _("One book. Chosen carefully, loved completely."), _("Quality over quantity. Very dignified.") } },
    { 6, { _("A handful of good ones. Your to-be-read pile trembles a little."), _("A small stack. A strong stack.") } },
    { 13, { _("%1 books this year. Textbook consistency."), _("%1 books a year keeps the algorithm away.") } },
    { 26, { _("Your to-be-read pile has started negotiating."), _("%1 and counting. Your ereader is well used.") } },
    { 51, { _("%1 books. Who needs weekends?"), _("Your ereader called. It wants a raise.") } },
    { 101, { _("%1 books in one year. Do you… sleep?"), _("At this pace, publishers should be scared of you.") } },
    { math.huge, { _("%1 books. We checked twice."), _("You are no longer reading books. You are consuming them.") } },
}

local FINISHED_QUIPS = {
    _("Fresh off the last page. The book hangover is real."),
    _("The end. Now what are you supposed to do with your evenings?"),
    _("Finished. Did you read the acknowledgments, though? Be honest."),
}
local TOP_BOOK_QUIPS = { -- %1 percent of the year's reading time
    _("You two were inseparable. People talked."),
    _("The other books know. They've made their peace."),
    _("It wasn't a phase. It was %1% of your reading year."),
    _("Somewhere in here is a chapter you stayed up for. You know the one."),
}

local AUTHOR_QUIPS = { -- percent of the year's reading time; %1 author, %2 percent
    { 15, { _("You two had a nice thing going."), _("%1 made the shortlist. Fancy.") } },
    { 30, { _("Wow, you really must like their writing."), _("%1 took a solid slice of your year.") } },
    { 50, { _("%2% of your reading year belonged to %1. Flattering, honestly."), _("You and %1: it's practically a book club of two.") } },
    { 75, { _("%2% of your reading year. Should we tell %1?"), _("At this point you're less a reader, more a devoted fan.") } },
    { math.huge, { _("%2% of your year had one author. Their name is %1."), _("You didn't read %1. You moved in.") } },
}

local PROLIFIC_QUIPS = { -- books by one author; %1 author, %2 books
    { 3, { _("Two by %1. Once is curiosity. Twice is a pattern."), _("Came back for seconds. Fair.") } },
    { 5, { _("Starting a collection, are we?"), _("%2 books in. You're committed now.") } },
    { 10, { _("You're working through %1's backlist like it's a quest."), _("Their publisher should send you a card.") } },
    { math.huge, { _("%2 books. You're not a reader of %1. You're an archive."), _("At this point %1 should name a character after you.") } },
}

local GENRE_QUIPS = { -- percent of the year's reading time; %1 genre, %2 percent
    { 25, { _("A bit of everything, but %1 edged ahead."), _("You shop around. %1 still won.") } },
    { 50, { _("You have a type. It's %1."), _("%1 kept calling. You kept answering.") } },
    { 75, { _("%2% of your reading year was %1. The other shelves are sulking."), _("Your comfort zone has a name. It's %1.") } },
    { math.huge, { _("%2% of your year was %1. That's not a genre. That's a lifestyle."), _("Other genres exist. You remain unconvinced.") } },
}

local SERIES_QUIPS = { -- books from the series this year; %1 series
    { 2, { _("One book in. The rest of the series is already watching you."), _("Just the one. That's what everyone says before book five."), _("One down. Your free time has been warned.") } },
    { 4, { _("You said you'd read something else in between. You did not."), _("Your other books waited politely. You didn't notice.") } },
    { 7, { _("You now have strong opinions about side characters."), _("You know these characters better than some of your relatives."), _("Your other books filed a missing person report.") } },
    { math.huge, { _("You don't visit %1. You pay rent there."), _("Somewhere, an author is nervously typing faster."), _("The real world called. It went to voicemail."), _("That's not a series anymore. That's a second address.") } },
}

local ANNOTATION_QUIPS = { -- highlights and notes in the book
    { 5, { _("Picky. Only the good stuff made the cut."), _("Something in here stopped you cold. Good lines do that.") } },
    { 25, { _("You came for the story and left with receipts."), _("Enough quotes to win any argument about this book.") } },
    { 100, { _("You didn't read this book. You interviewed it."), _("This book left a mark. You returned the favor.") } },
    { math.huge, { _("Quicker to highlight the parts you didn't like."), _("That's not highlighting. That's redecorating."), _("At this point you're a co-author.") } },
}

local STREAK_QUIPS = { -- days; %1 days
    { 7, { _("%1 days in a row. Your book started expecting you.") } },
    { 21, { _("%1 days straight. Your gym membership is jealous.") } },
    { 60, { _("%1 days without a miss. A certain green owl would be proud.") } },
    { math.huge, { _("It's no longer a streak. It's a personality trait."), _("Even your charger took more days off than you.") } },
}

local BEST_DAY_QUIPS = { -- %1 pages that day
    _("Whatever you had planned that day, the book won."),
    _("Someone texted you that day. They're still waiting."),
    _("You said \"one more page\" exactly %1 times."),
    _("That's not a reading session. That's a disappearance."),
}
local MONTH_QUIPS = {
    _("Nobody saw you in %1. The books did."),
    _("%1 understood the assignment."),
    _("Whatever else happened in %1, you read through it."),
}
local FINALE_QUIPS = {
    _("Thank you for reading with ZenOS. Here's to another year of good books."),
    _("Stories end, readers don't. Charge up, pick the next one, and we'll see you here next year."),
    _("Every page you turned this year was time well spent. Same time next year?"),
}

-- { first_hour, last_hour, label, icon, quips }; the band with the most time wins
-- unless no band holds more than ALL_DAY_SHARE of it.
local BANDS = {
    { 0, 4, _("Night owl"), "moon_outline", { _("Sleep is a suggestion. Pages are a priority."), _("Your best reading happens when the world is off.") } },
    { 5, 8, _("Early bird"), "sun", { _("Chapters before coffee. Respect."), _("You beat the sunrise to the good part.") } },
    { 9, 11, _("Morning reader"), "sun", { _("A fresh mind and a fresh chapter. Nice combo."), _("The day can wait. The book cannot.") } },
    { 12, 13, _("Lunch-break reader"), "sun", { _("Sandwich in one hand, plot twist in the other."), _("Lunch is a reading hour wearing a disguise.") } },
    { 14, 17, _("Afternoon reader"), "sun", { _("Golden light, golden hours."), _("The afternoon slump never stood a chance.") } },
    { 18, 20, _("Evening reader"), "moon_outline", { _("Dinner, then a chapter. Or three."), _("Your evenings have excellent taste.") } },
    { 21, 23, _("Bedtime reader"), "moon_outline", { _("One more chapter turns into midnight. Every time."), _("Your nightlight has seen things.") } },
}
local ALL_DAY = { label = _("All-day reader"), icon = "timer", range = _("spread across the day"),
    quips = { _("Any time is reading time. Any place is a library."), _("No schedule. Just books, whenever.") } }
local ALL_DAY_SHARE = 0.30

-- hours = { [0..23] = seconds }; nil without data.
---@param hours table<integer, number>
---@return table?
function M.rhythm(hours)
    local total, best, best_sum = 0, nil, 0
    for _h, secs in pairs(hours or {}) do total = total + secs end
    if total <= 0 then return nil end
    for _i, band in ipairs(BANDS) do
        local sum = 0
        for hour = band[1], band[2] do sum = sum + (hours[hour] or 0) end
        if sum > best_sum then best, best_sum = band, sum end
    end
    if not best or best_sum / total <= ALL_DAY_SHARE then return ALL_DAY end
    return {
        label = best[3], icon = best[4], quips = best[5], first_hour = best[1], last_hour = best[2],
        range = string.format("%02d:00 – %02d:59", best[1], best[2]),
    }
end

-- Read from the book file and scaled to at most half the screen, for a book the
-- CoverBrowser cache holds no cover of (never shown in a cover view, or a reset cache).
local function file_cover(path)
    local ReaderUI = require("apps/reader/readerui")
    local bb = require("apps/filemanager/filemanagerbookinfo"):getCoverImage(
        ReaderUI.instance and ReaderUI.instance.document, path)
    if not bb then return nil end
    local Screen = require("device").screen
    local w, h = bb:getWidth(), bb:getHeight()
    local scale = math.min(Screen:getWidth() / 2 / w, Screen:getHeight() / 2 / h)
    if scale < 1 then
        w, h = math.max(1, math.floor(w * scale)), math.max(1, math.floor(h * scale))
        bb = require("ui/renderimage"):scaleBlitBuffer(bb, w, h, true)
    end
    return { bb = bb, w = w, h = h }
end

-- Covers come from the CoverBrowser cache, else the book file; one blitbuffer per path,
-- all freed on close.
local function cover_loader()
    local cache, owned = {}, {}
    local loader = { owned = owned }
    function loader.from_path(path)
        if not path then return nil end
        if cache[path] == nil then
            local ok, cover = pcall(function()
                local info = require("bookinfomanager"):getBookInfo(path, true)
                if info and info.cover_bb then
                    if not info.ignore_cover then return { bb = info.cover_bb, w = info.cover_w, h = info.cover_h } end
                    info.cover_bb:free()
                elseif not (info and (info.cover_fetched or info.ignore_cover)) then
                    return file_cover(path)
                end
            end)
            cache[path] = ok and cover or false
            if cache[path] then owned[#owned + 1] = cache[path].bb end
        end
        return cache[path] or nil
    end
    -- Title and authors from the CoverBrowser cache; the file name without a title.
    function loader.named(path)
        local ok, info = pcall(function() return require("bookinfomanager"):getBookInfo(path, false) end)
        info = ok and info or {}
        return clean(info.title) or clean(path:match("([^/]+)%.[^./]+$") or path), byline(info.authors)
    end
    -- Also returns the book behind the first cover.
    function loader.covers(books, limit)
        local covers, lead = {}, nil
        for _i, book in ipairs(books) do
            if #covers >= limit then break end
            local cover = loader.from_path(book.path)
            if cover then
                covers[#covers + 1] = cover
                lead = lead or book
            end
        end
        return covers, lead
    end
    return loader
end

local function books_by(data, match)
    local books = {}
    for _i, book in ipairs(data.top_books) do
        if match(book) then books[#books + 1] = book end
    end
    return books
end

-- Books whose newline-separated field ("authors", "keywords") lists the name.
local function books_listing(data, field, name)
    return books_by(data, function(book)
        for entry in (book[field] or ""):gmatch("[^\n]+") do
            if entry:match("^%s*(.-)%s*$") == name then return true end
        end
    end)
end

-- This year's books with time in the given { [book id] = seconds } maps, most time first.
local function books_read(data, maps)
    local by_id, seconds, books = {}, {}, {}
    for _i, book in ipairs(data.top_books) do by_id[book.id] = book end
    for _i, map in ipairs(maps) do
        for id, secs in pairs(map) do
            if by_id[id] and not seconds[id] then books[#books + 1] = by_id[id] end
            seconds[id] = (seconds[id] or 0) + secs
        end
    end
    table.sort(books, function(a, b)
        if seconds[a.id] ~= seconds[b.id] then return seconds[a.id] > seconds[b.id] end
        return a.title < b.title
    end)
    return books
end

-- Books of the reading days from `first` to `last` ("YYYY-MM-DD", inclusive).
local function span_books(data, first, last)
    local maps = {}
    for _i, day in ipairs(data.days) do
        if day.date >= first and day.date <= last then maps[#maps + 1] = day.books end
    end
    return books_read(data, maps)
end

local function title_page(year)
    return { title = _("Reading Wrapped"), icon = icon("zen_ui"), stat = tostring(year), stat_label = _("Your year in books") }
end

-- Returns pages and the cover blitbuffers they borrow (owned by the caller); the list
-- fills as each page's load() runs. finished: this year's finished books, newest first.
---@param data table
---@param finished? table[]
---@return table[]
---@return ZenBlitbuffer[]
function M.buildPages(data, finished)
    local loader = cover_loader()
    local pages = {}
    local year = tostring(data.year)
    local function add(page) pages[#pages + 1] = page end
    local function percent(secs)
        return data.duration > 0 and math.floor(secs / data.duration * 100 + 0.5) or 0
    end
    -- books: a list, or a function returning one for slides that need a query. name_lead
    -- names the book behind the first cover on the slide.
    local function with_covers(page, books, limit, name_lead)
        page.load = function()
            local covers, lead = loader.covers(type(books) == "function" and books() or books, limit or M.MAX_FLOW)
            if #covers > 0 then page.covers = covers end
            if lead and name_lead then page.name, page.byline = loader.named(lead.path) end
        end
        return page
    end

    add(title_page(year))

    add(with_covers({ icon = icon("bookshelf"),
        stat = data.books == 1 and _("1 book read") or T(_("%1 books read"), data.books),
        description = T(pick(BOOK_QUIPS, data.books), data.books) }, data.top_books))

    if finished and finished[1] then
        local recent = {}
        for index = 1, math.min(M.MAX_FLOW, #finished) do recent[index] = { path = finished[index].file } end
        -- Names the newest one; once loaded, the newest one that has a cover.
        local page = { title = _("Recently finished"), icon = icon("settings_book_check"), description = any(FINISHED_QUIPS) }
        if recent[1] then page.name, page.byline = loader.named(recent[1].path) end
        add(with_covers(page, recent, nil, true))
    end

    local hours = data.duration / 3600
    add(with_covers({ icon = icon("timer"), stat = T(_("%1 spent reading"), fmt_time(data.duration)),
        description = T(pick(TIME_QUIPS, hours), math.floor(hours), math.floor(hours / 24),
            math.floor(hours / LOTR_HOURS), math.floor(hours / FLIGHT_HOURS)) }, data.top_books))

    local most_pages
    for _i, book in ipairs(data.top_books) do
        if book.pages > 0 and (not most_pages or book.pages > most_pages.pages) then most_pages = book end
    end
    add(with_covers({ icon = icon("book_open"),
        stat = data.pages == 1 and _("1 page turned") or T(_("%1 pages turned"), data.pages),
        stat_label = most_pages and clean(most_pages.title) and T(_("Top: %1"), clean(most_pages.title)) or nil,
        description = T(pick(PAGE_QUIPS, data.pages), data.pages) }, { most_pages }, 1))

    local top = data.top_books[1]
    if top and clean(top.title) then
        add(with_covers({ title = _("Top book"), icon = icon("settings_star"), name = clean(top.title), byline = byline(top.authors),
            stat_label = T(_("%1 of reading time"), fmt_time(top.duration)),
            description = T(any(TOP_BOOK_QUIPS), percent(top.duration)) }, { top }, 1))
    end

    local author = data.authors[1]
    if author then
        local share = percent(author.duration)
        add(with_covers({ title = _("Favorite author"), icon = icon("tab_authors"), stat = author.name,
            stat_label = T(_("%1 of reading time"), fmt_time(author.duration)),
            description = T(pick(AUTHOR_QUIPS, share), author.name, share) }, books_listing(data, "authors", author.name)))
    end
    local prolific
    for _i, group in ipairs(data.authors) do
        if group.books >= 2 and (not prolific or group.books > prolific.books) then prolific = group end
    end
    if prolific and prolific ~= author then
        add(with_covers({ title = _("Most books by one author"), icon = icon("library_shelves"), stat = prolific.name,
            stat_label = T(_("%1 books this year"), prolific.books),
            description = T(pick(PROLIFIC_QUIPS, prolific.books), prolific.name, prolific.books) }, books_listing(data, "authors", prolific.name)))
    end

    local series = data.series[1]
    if series then
        add(with_covers({ title = _("Top series"), icon = icon("tab_series"), name = series.name,
            stat_label = T(_("%1 of reading time"), fmt_time(series.duration)),
            description = T(pick(SERIES_QUIPS, series.books), series.name) },
            books_by(data, function(book) return series_name(book.series) == series.name end)))
    end

    local genre = data.genres[1]
    if genre then
        local share = percent(genre.duration)
        add(with_covers({ title = _("Top genre"), icon = icon("tab_tags"), stat = genre.name,
            stat_label = T(_("%1 of reading time"), fmt_time(genre.duration)),
            description = T(pick(GENRE_QUIPS, share), genre.name, share) }, books_listing(data, "keywords", genre.name)))
    end

    local noted = data.most_annotated
    if noted and clean(noted.title) then
        add(with_covers({ title = _("Most highlighted"), icon = icon("annotations"), name = clean(noted.title), byline = byline(noted.authors),
            stat_label = noted.annotations == 1 and _("1 highlight or note")
                or T(_("%1 highlights and notes"), noted.annotations),
            description = pick(ANNOTATION_QUIPS, noted.annotations) }, { noted }, 1))
    end

    if data.longest_streak >= 2 then
        add(with_covers({ icon = icon("flame"), stat = T(_("%1-day streak"), data.longest_streak),
            description = T(pick(STREAK_QUIPS, data.longest_streak), data.longest_streak) }, function()
                return span_books(data, data.streak_start, data.streak_end)
            end))
    end

    local best = data.best_day
    if best and best.duration > 0 then
        local ts = date_ts(best.date)
        add(with_covers({ title = _("Biggest day"), icon = icon("lightning"), stat = fmt_time(best.duration),
            stat_label = ts and T(_("%1 %2, %3 pages"), month_name(ts), os.date("*t", ts).day, best.pages)
                or T(_("%1 pages"), best.pages),
            description = T(any(BEST_DAY_QUIPS), best.pages) }, function()
                return books_read(data, { best.books })
            end))
    end

    local month = data.best_month
    if month and month.pages > 0 then
        local ts = date_ts(month.month .. "-15")
        local name = ts and month_name(ts, true) or month.month
        add(with_covers({ title = _("Best month"), icon = icon("calendar"), stat = name,
            stat_label = T(_("%1 pages, %2"), month.pages, fmt_time(month.duration)),
            description = T(any(MONTH_QUIPS), name) }, function()
                return span_books(data, month.month .. "-01", month.month .. "-31")
            end))
    end

    local band = M.rhythm(data.hours)
    if band then
        -- The books read in the winning hours; an all-day reader gets the year's top books.
        add(with_covers({ title = _("Reading rhythm"), icon = icon(band.icon), stat = band.label,
            stat_label = band.range, description = any(band.quips) }, band.first_hour and function()
                local maps = {}
                for hour = band.first_hour, band.last_hour do maps[#maps + 1] = data.hour_books[hour] end
                return books_read(data, maps)
            end or data.top_books))
    end

    add{ title = _("That's a wrap"), icon = icon("zen_ui"), stat = year,
        stat_label = T(_("See you in %1"), data.year + 1), description = any(FINALE_QUIPS) }
    return pages, loader.owned
end

---@param year number|string
---@return table[]
function M.emptyPages(year)
    local page = title_page(year)
    page.description = T(_("No reading data for %1 yet. Come back after a few good books."), year)
    return { page }
end

local function rounded_covers()
    local config = require("config/manager").get()
    return type(config) == "table" and type(config.features) == "table"
        and config.features.browser_cover_rounded_corners == true
end

-- The whole deck and the covers it borrows: the year's statistics and finished books.
---@return table[]
---@return ZenBlitbuffer[]?
function M.loadPages()
    local data = require("common/data/db_stats").queryWrapped()
    if data.duration <= 0 then return M.emptyPages(data.year) end
    local ok, finished = pcall(function() return require("common/data/db_library").finishedIn(data.year) end)
    return M.buildPages(data, ok and finished or nil)
end

-- Opens on the title slide, which needs no statistics; the screen swaps in the rest of
-- the deck while that slide is up.
---@param on_close? function
function M.show(on_close)
    require("ui/uimanager"):show(require("common/ui/wrapped_screen"):new{
        pages = { title_page(require("common/data/db_stats").readingYear()) }, fill = M.loadPages,
        rounded_covers = rounded_covers(), on_close = on_close,
    })
end

-- Once after the release that added Wrapped (shown_for still false), then once per December,
-- behind a notice: View marks it seen, Later asks again next start.
local asked -- per process: each plugin instance runs the check
---@param plugin ZenPlugin
---@return boolean
function M.maybeAutoShow(plugin)
    local meta = plugin.config._meta
    local year = os.date("%Y")
    local shown = meta.wrapped_shown_for
    local intro = not shown
    if asked or not intro and not (os.date("%m") == "12" and shown ~= year) then return false end
    if require("common/data/db_stats").queryYearDuration() < M.MIN_DURATION then
        meta.wrapped_shown_for = intro and "" or year -- "" consumes the intro, leaves December armed
        plugin:saveConfig()
        return false
    end
    asked = true
    local view
    local screen = require("common/ui/zen_screen"):new{
        title = _("Reading Wrapped"), title_icon = true,
        subtitle = T(_("Your %1 in reading is ready."), year),
        button = _("View"), later_button = _("Later"),
        on_close = function()
            if not view then return end
            -- Persist before showing so a force-quit does not replay it.
            meta.wrapped_shown_for = year
            plugin:saveConfig()
            M.show()
        end,
    }
    screen._on_button_action = function() view = true; screen:onClose() end
    require("ui/uimanager"):show(screen)
    return true
end

return M
