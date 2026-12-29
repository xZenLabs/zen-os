require("ffi/loadlib")

describe("reading statistics tabs", function()
    local BB = require("ffi/blitbuffer")
    local Data = require("modules/filebrowser/patches/stats_tabs/data")
    local saved, view, buffer, opened, labels

    -- A full Books page, readings on Friday and Saturday, and a six-row
    -- previous month. Use the real statistics computation and calendar.
    local function snapshot(today)
        local function at(month, day)
            return os.time{ year = 2026, month = month, day = day, hour = 12 }
        end
        local books, meta = {}, {}
        for id = 1, 5 do
            local title = "Book " .. id
            books[id] = { id, title, "Author", 100, title }
            meta[id] = { title = title, md5 = title, status = id <= 3 and "reading" or "complete", percent = 0.5 }
        end
        return Data.compute(function(_sql, emit)
            if not emit then return books end
            emit({ 5, at(11, 30), 600, 100, 100 })
            emit({ 4, at(12, 18), 900, 100, 100 })
            for id = 1, 3 do emit({ id, at(12, 19) + id * 1200, 600, 50, 100 }) end
        end, meta, at(12, today or 19) + 7200)
    end

    before_each(function()
        saved = {}
        for name, value in pairs(package.loaded) do saved[name] = value end
        ZenSpec.replace("device", {
            screen = {
                scaleBySize = function(_self, n) return math.floor(n + 0.5) end,
                getDPI = function() return 212 end,
            },
            hasKeys = function() return false end,
        })
        ZenSpec.replace("ui/uimanager", { setDirty = function() end })
        ZenSpec.replace("ui/bidi", { mirroredUILayout = function() return false end })
        ZenSpec.replace("ui/widget/iconwidget", {})
        ZenSpec.replace("common/cover_utils", {})
        ZenSpec.replace("common/ui/background", { library_path = function() return "" end })
        ZenSpec.replace("common/ui/accent", {
            color = function() return BB.COLOR_BLACK end,
            foreground = function() return BB.COLOR_WHITE end,
        })
        -- A failed page paint normally logs a warning and returns a partial screen.
        ZenSpec.replace("common/zen_logger", {
            new = function() return { warn = function(msg, err) error(msg .. tostring(err)) end } end,
        })
        -- Keep the native buffer, tab bar and containers. Measure text without
        -- a device font cache, checking the final layout before clipping.
        ZenSpec.replace("ui/font", { getFace = function(_self, _name, px) return px end })
        local Text = require("ui/widget/widget"):extend{}
        function Text:setMaxWidth(w) self.max_width = w end
        function Text:getLineHeight() return self.face end
        function Text:getAllLineCount() return 1 end
        function Text:getSize()
            return { w = math.min(self.max_width or self.width or math.huge, math.ceil(#self.text * self.face / 2)), h = self.face }
        end
        function Text:paintTo(bb, x, y)
            local size = self:getSize()
            assert(x >= 0 and y >= 0 and x + size.w <= bb:getWidth() and y + size.h <= bb:getHeight(), self.text)
            labels[self.text] = true
        end
        function Text:free() end
        ZenSpec.replace("ui/widget/textwidget", Text)
        ZenSpec.replace("ui/widget/textboxwidget", Text)
        ZenSpec.unload("common/ui/zen_tab_bar")
        ZenSpec.unload("common/ui/zen_toggle")
        ZenSpec.unload("modules/filebrowser/patches/stats_tabs/view")
        opened = nil
    end)

    after_each(function()
        if view then view:free(); view = nil end
        if buffer then buffer:free(); buffer = nil end
        for name in pairs(package.loaded) do if saved[name] == nil then package.loaded[name] = nil end end
        for name, value in pairs(saved) do package.loaded[name] = value end
    end)

    local function paint()
        labels = {}
        view:paintTo(buffer, 7, 11)
        assert.is_true(view.ox >= 0 and view.ox + view.pw <= view.width and view.ph <= view.height)
        for _, h in ipairs(view.hits) do
            assert(h.x >= 0 and h.y >= 0 and h.w > 0 and h.h > 0
                and h.x + h.w <= view.pw and h.y + h.h <= view.ph, h.id)
        end
    end

    local function tap(id, value)
        for _, h in ipairs(view.hits) do
            if h.id == id and (value == nil or h.data == value) then
                local x = 7 + view.ox + h.x + math.floor(h.w / 2)
                local y = 11 + h.y + math.floor(h.h / 2)
                assert.is_true(view:onZenStatsTabsTap(nil, { pos = { x = x, y = y } }))
                paint()
                return h.data
            end
        end
        error("Missing tap target: " .. id .. " " .. tostring(value))
    end

    for _, size in ipairs({ { 600, 710 }, { 800, 465 } }) do
        local w, h = unpack(size)
        it("paints one daily cover inside its date target at " .. w .. "x" .. h, function()
            local View = require("modules/filebrowser/patches/stats_tabs/view")
            local reads = {}
            ZenSpec.replace("common/cover_utils", {
                makeCover = function(path, _chooser, opts)
                    reads[#reads + 1] = { path, opts.real_only }
                    if path == "/missing.epub" then return nil end
                    local art = BB.new(opts.width, opts.height, BB.TYPE_BB8)
                    art:fill(BB.Color8(86))
                    return art
                end,
            })
            local S = snapshot()
            S.by_id[1].meta.file = "/shared.epub"
            S.by_id[4].meta.file = "/shared.epub"
            S.by_id[5].meta.file = "/missing.epub"
            view = View:new{ width = w, height = h, S = S }
            buffer = BB.new(w + 14, h + 22, BB.TYPE_BB8)
            view:setPage(3)
            view:selectDate(2026, 12, 17)
            paint()
            assert.is_true(labels["No reading logged."])
            assert.is_true(labels["30m"] and labels["15m"] and labels["+2"])
            assert.are.same({ { "/shared.epub", true } }, reads)
            local seen = {}
            for _, target in ipairs(view.hits) do
                if target.id == "pick" then
                    local x = 7 + view.ox + target.x + math.floor(target.w * 0.75)
                    local y = 11 + target.y + math.floor(target.h / 2)
                    local pixel = buffer:getPixel(x, y):getColor8().a
                    if pixel == 86 then seen[#seen + 1] = target.data end
                    assert.is_true(target.data <= 19)
                end
            end
            assert.are.same({ 18, 19 }, seen)
            tap("pick", 19)
            assert.is_true(labels[w > h and "Sat, 19 Dec" or "Sat, 19 December"])
            assert.is_true(labels[w > h and "Day details ›" or "All 3 books ›"])
            assert.are.equal(2, #reads) -- one more size for the list
            paint()
            assert.are.equal(2, #reads)
            tap("prev") -- November spans six Monday-first rows.
            assert.is_true(labels["B"] and labels["10m"])
            for _, cover in pairs(view.covers) do assert.is_false(cover) end
            local misses = #reads
            paint()
            assert.are.equal(misses, #reads)
            view:setData(snapshot())
            assert.is_nil(next(view.covers))
            paint()
            assert.are.equal(misses, #reads)
        end)

        it("switches between covers and shaded minutes without changing dates at " .. w .. "x" .. h, function()
            local View = require("modules/filebrowser/patches/stats_tabs/view")
            local changes, S = {}, snapshot()
            view = View:new{
                width = w, height = h, S = S,
                on_calendar_covers_changed = function(enabled) changes[#changes + 1] = enabled end,
            }
            buffer = BB.new(w + 14, h + 22, BB.TYPE_BB8)
            view:setPage(3)
            view:selectDate(2026, 12, 19)
            paint()
            assert.is_true(labels["Covers"] and labels["30m"] and labels["+2"])
            tap("calendar_covers")
            assert.are.same({ false }, changes)
            assert.are.equal(S, view.S)
            assert.are.equal(19, view.cal_d)
            assert.is_true(labels["Covers"] and labels["30 min"] and labels["Book 1"])
            assert.is_nil(labels["30m"])
            assert.is_nil(labels["+2"])
            assert.is_nil(next(view.covers)) -- no images or fallback bookplates, even in the list
            tap("prev")
            assert.are.equal(11, view.cal_m)
            assert.is_nil(next(view.covers))
            tap("pick", 12)
            assert.is_true(labels["No reading logged."])
            tap("calendar_covers")
            assert.are.same({ false, true }, changes)
            assert.are.same({ 11, 12 }, { view.cal_m, view.cal_d })
            assert.is_true(labels["10m"] and labels["No reading logged."])
        end)

        it("switches between a book's pace and activity at " .. w .. "x" .. h, function()
            local View = require("modules/filebrowser/patches/stats_tabs/view")
            buffer = BB.new(w + 14, h + 22, BB.TYPE_BB8)
            local t = os.time{ year = 2026, month = 12, day = 19, hour = 12 }
            local function history(percent, extra)
                return Data.compute(function(_sql, emit)
                    if not emit then return { { 1, "Book", "Author", 100, "abc" }, { 2, "Other", "", 100, "def" } } end
                    emit({ 1, t - 86400, 20, 5, 100 })
                    emit({ 1, t, 90, 6, 100 })
                    emit({ 1, t + 90, 510, 7, 100 })
                    emit({ 2, t + 650, 1200, 9, 100 })
                    if extra then emit({ 1, t + 86400, 420, 8, 100 }) end
                end, {
                    { md5 = "abc", status = "reading", percent = percent },
                    { md5 = "def", std_pages = 150 },
                }, t + (extra and 90000 or 3600))
            end
            view = View:new{ width = w, height = h, S = history(0.5) }
            view:setPage(2)
            paint()
            tap("book")
            assert.is_true(labels["2 h 52 min · 50 pages"]) -- pace and pages left use the same conversion
            assert.is_true(labels["2 min 18 sec"])
            assert.is_true(labels["10 min · 3 pages"]) -- excludes the short day
            tap("book_activity")
            assert.is_true(labels["Activity"])
            assert.is_true(labels["<1"])
            assert.is_true(labels["Average session"] and labels["Longest session"])
            assert.is_true(labels["5 min"] and labels["10 min"])
            assert.is_true(labels["Best day"] and labels["Longest streak"] and labels["1 day"])
            assert.are.same({ 0, 0, 0, 0, 0, 20, 600 }, view.activity.week)
            view:setData(history(nil, true))
            paint()
            assert.is_true(labels["2 days"])
            assert.are.same({ 0, 0, 0, 0, 20, 600, 420 }, view.activity.week)
            tap("book_summary")
            assert.is_true(labels["Book details"])
            assert.is_nil(labels["Estimated time left"]) -- no saved position
            tap("book_activity")
            tap("back")
            assert.is_nil(view.activity)
            tap("book")
            assert.is_true(labels["Book details"])
        end)

        it("returns to the selected book in All books from Books and Data at " .. w .. "x" .. h, function()
            local View = require("modules/filebrowser/patches/stats_tabs/view")
            local ui, picker = require("ui/uimanager")
            ZenSpec.replace("ui/widget/menu", { new = function(_self, opts) return opts end })
            ui.show = function(_self, menu) picker = menu end
            ui.close = function() picker = nil end
            buffer = BB.new(w + 14, h + 22, BB.TYPE_BB8)
            view = View:new{ width = w, height = h, S = snapshot() }
            paint()
            for _, tab in ipairs({ 2, 4 }) do
                tap("tab", tab)
                tap("all_books")
                assert.are.equal(5, #picker.item_table)
                picker:onMenuSelect(picker.item_table[4])
                paint()
                assert.is_nil(picker)
                assert.is_true(labels["Book 4"])
                assert.is_true(labels["Pages read"])
                assert.is_true(labels["Finished"])
                assert.is_nil(labels["Estimated time left"])
                assert.is_nil(labels["Today"])
                tap("book_activity")
                assert.is_true(labels["Sessions"])
                tap("back")
                assert.are.equal(4, picker.item_table.current)
                picker.close_callback()
                assert.are.equal(tab, view.page)
            end
        end)

        it("keeps the open detail and chart selection across a day change at " .. w .. "x" .. h, function()
            local View = require("modules/filebrowser/patches/stats_tabs/view")
            buffer = BB.new(w + 14, h + 22, BB.TYPE_BB8)
            view = View:new{ width = w, height = h, loading = true }
            view:setData(snapshot())
            paint()
            tap("metric", true)
            local log = tap("book")
            assert.are.equal(600, log.duration)
            view:setData(snapshot(20))
            paint()
            assert.are.same({ log.id, 0, 0 }, { view.book.id, view.book.duration, view.book.pages })
            assert.is_true(labels["Book details"])
            assert.is_true(labels["Today"])
            assert.is_true(view.show_pages)
            assert.are.equal(20, view.cal_d)
            tap("back")
            tap("tab", 3)
            tap("pick", 18)
            tap("tab", 2)
            local book = tap("book")
            local next_day = snapshot(21)
            view:setData(next_day)
            paint()
            assert.are.equal(book.id, view.book.id)
            assert.are_not.equal(book, view.book)
            assert.are.same({ 2, 12, 18 }, { view.page, view.cal_m, view.cal_d })
            assert.is_true(labels["Book details"])
            view:setData(Data.compute(function() return {} end, {}, next_day.now))
            assert.is_nil(view.book)
        end)

        it("paints all four tabs and handles their touch targets at " .. w .. "x" .. h, function()
            local View = require("modules/filebrowser/patches/stats_tabs/view")
            buffer = BB.new(w + 14, h + 22, BB.TYPE_BB8)
            view = View:new{
                width = w, height = h, loading = true, goal = { current = 30, target = 60, time = true },
                on_day_tap = function(y, m, d) opened = { y, m, d } end,
            }
            paint()
            view:setData(nil, "Unavailable")
            paint()
            assert.is_true(labels["Unavailable"])
            view:setData(Data.compute(function() return {} end, {}, os.time()))
            paint()
            assert.is_true(labels["No reading history yet"])
            local legacy = Data.compute(function() return {} end,
                { { file = "/old.epub", title = "Old", status = "complete" } },
                os.time{ year = 2026, month = 12, day = 19, hour = 12 },
                { books = { { path = "/old.epub", start = "2026-12-18", finish = "2026-12-19",
                    sec = 1200, pages = 10 } } })
            view:setData(legacy)
            paint()
            tap("book")
            assert.is_true(labels["–"])
            assert.is_nil(labels["0"])
            assert.is_nil(labels["Activity ›"])
            assert.is_nil(labels["Per reading day"])
            tap("back")
            view:setData(snapshot())
            paint()
            assert.are.equal(w > h, view.wide)
            assert.is_true(labels["This week"])
            assert.is_true(labels["15"]) -- Friday's minutes
            tap("metric", true)
            assert.is_true(view.show_pages)
            assert.is_true(labels["1"]) -- Friday's pages
            assert.is_nil(labels["15"])
            tap("metric", false)
            assert.is_false(view.show_pages)
            tap("details")
            assert.are.same({ 2026, 12, 19 }, opened)
            tap("book")
            assert.is_true(labels["Book details"])
            assert.is_true(labels["50 / 100 pages · 50%"])
            assert.is_true(labels["Today"])
            tap("back")
            tap("metric", true)
            tap("tab", 2)
            assert.are.equal(2, view.page)
            local book = tap("book")
            assert.are.equal(book, view.book)
            assert.is_true(labels["Book details"])
            tap("back")
            assert.is_nil(view.book)
            tap("tab", 3)
            assert.are.equal(3, view.page)
            tap("pick", 18)
            assert.are.equal(18, view.cal_d)
            tap("book")
            assert.is_true(labels["Book 4"])
            assert.is_true(labels["15 min · 1 page"])
            assert.is_nil(labels["Today"])
            tap("back")
            assert.is_nil(view.book_date)
            tap("details")
            assert.are.same({ 2026, 12, 18 }, opened)
            tap("prev")
            assert.are.same({ 11, 30 }, { view.cal_m, view.cal_d })
            tap("next")
            assert.are.same({ 12, 19 }, { view.cal_m, view.cal_d })
            tap("tab", 4)
            assert.are.equal(4, view.page)
            assert.is_true(labels["Reading totals"])
            assert.is_true(labels["Books finished"])
            view:onZenStatsTabsSwipe(nil, { direction = "east" })
            paint()
            assert.are.equal(3, view.page)
            tap("pick", 18)
            view:free()
            buffer:free()
            buffer = BB.new(h + 14, w + 22, BB.TYPE_BB8)
            view = View:new{ width = h, height = w, loading = true }
            view:setData(snapshot())
            paint()
            assert.are.same({ 3, 12, 18 }, { view.page, view.cal_m, view.cal_d })
            tap("tab", 1)
            assert.are.equal(1, view.page)
            assert.is_true(view.show_pages)
            tap("metric", false)
        end)
    end
end)
