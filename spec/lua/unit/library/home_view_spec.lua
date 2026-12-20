-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Home view: daily refresh, row painting, focus and quotes.
describe("home data and book caches", function()
    local fx = require("fixtures/home_cache")()

    it("refreshes date-dependent Home once per day but allows explicit refreshes", function()
        local function no_op() end
        ZenSpec.replace("config/manager", { get = function() return {} end, load = function() return {} end })
        ZenSpec.replace("config/preset_store", { getSettings = function()
            return { rows = { order = { "quotes" }, enabled = { quotes = true } } }
        end })
        local presets = require("modules/library/home/presets")
        presets.ensurePresetState, presets.normalizeFeaturedConfig, presets.normalizeStripConfig = no_op, no_op, no_op
        local Registry = require("modules/library/home/components/registry")
        Registry.normalizeRows = function(rows) return rows end
        Registry.get = function(id) return { id = id, date_dependent = true } end
        require("common/books/reading_goals").normalize = function(goals) return goals end
        local Home, internals = fx.load_home()
        local rebuilds = 0
        local menu = {
            _zen_home_built_day = os.date("%Y-%j"),
            _home_rebuild = function(self)
                rebuilds = rebuilds + 1
                self._zen_home_built_day = os.date("%Y-%j")
            end,
        }
        internals.set_home_menu(menu)
        require("ui/uimanager")._window_stack = { { widget = menu } }

        assert.is_false(Home.refreshDateDependentActive())
        menu._zen_home_built_day = "1900-001"
        assert.is_true(Home.refreshDateDependentActive())
        assert.is_false(Home.refreshDateDependentActive())
        assert.is_true(Home.refreshDateDependentActive(true))
        assert.are.equal(2, rebuilds)
    end)

    it("keeps shifted goal rows inside the focus border", function()
        local wrap_home_focus_target = select(2, fx.load_home()).wrap_home_focus_target
        assert.is_function(wrap_home_focus_target)
        ZenSpec.replace("ui/widget/container/framecontainer", {
            new = function(_self, frame)
                function frame:getSize() return { w = self.width, h = self.height } end
                function frame:paintTo() end
                return frame
            end,
        })

        for goal_count = 1, 4 do
            for _i, shift in ipairs({ -24, 0, 24 }) do
                local bounds = { top = 8, bottom = goal_count * 40 - 8, shift = shift }
                local target = { width = 600, height = 160, content_bounds = bounds }
                local menu = {}
                local frame = wrap_home_focus_target(menu, target, {})
                menu._zen_home_focus_id = target.id
                local rects = {}
                frame:paintTo({ paintRect = function(_bb, x, y, w, h)
                    rects[#rects + 1] = { x = x, y = y, w = w, h = h }
                end }, 10, 100)

                assert.is_true(rects[1].y <= 100 + bounds.top + shift - 2)
                assert.is_true(rects[2].y >= 100 + bounds.bottom + shift)
                assert.are.equal(600, rects[1].w)
                if shift == 0 then
                    assert.are.equal(100, rects[1].y)
                    assert.are.equal(259, rects[2].y)
                end
            end
        end
    end)

    it("does not erase shifted book content when painting the goals row", function()
        ZenSpec.unload("common/ui/background")
        ZenSpec.replace("ui/widget/imagewidget", {})
        ZenSpec.replace("libs/libkoreader-lfs", {})
        ZenSpec.replace("apps/filemanager/filemanagerutil", {})
        local screen = require("device").screen
        function screen:scaleBySize(value) return value end
        local function widget_class(kind)
            return { new = function(_self, widget)
                function widget:getSize()
                    if self.dimen then return self.dimen end
                    if kind == "span" then return { w = 0, h = self.width } end
                    local w, h = 0, 0
                    for _i, child in ipairs(self) do
                        local size = child:getSize()
                        w = math.max(w, size.w)
                        h = kind == "vertical" and h + size.h or math.max(h, size.h)
                    end
                    return { w = self.width or w, h = self.height or h }
                end
                function widget:paintTo(bb, x, y)
                    local size = self:getSize()
                    if self.background then bb:paintRect(x, y, size.w, size.h, self.background) end
                    for _i, child in ipairs(self) do
                        if child.paintTo then child:paintTo(bb, x, y) end
                        if kind == "vertical" then y = y + child:getSize().h end
                    end
                end
                return widget
            end }
        end
        ZenSpec.replace("ui/widget/container/framecontainer", widget_class("frame"))
        ZenSpec.replace("ui/widget/horizontalgroup", widget_class("horizontal"))
        ZenSpec.replace("ui/widget/horizontalspan", widget_class("span"))
        ZenSpec.replace("ui/widget/verticalgroup", widget_class("vertical"))
        ZenSpec.replace("ui/widget/verticalspan", widget_class("span"))
        ZenSpec.replace("ui/font", { getFace = function() return {} end })
        ZenSpec.replace("modules/library/home/components/registry", {
            layoutUnits = function() return { 4, 6 } end,
            gridHeights = function() return { 400, 484 } end,
            baseSizeUnits = function() return 2 end,
            minUnits = function() return 1 end,
            itemWidth = function() return 6 end,
            equalSpacingShifts = function() return { 60, 0 } end,
            setRefreshCallback = function() end,
        })
        ZenSpec.unload("modules/library/home")
        local internals = select(2, fx.load_home())
        local build_home_content = internals.build_home_content
        local rows = {}
        for i, id in ipairs({ "featured", "reading_goals" }) do
            rows[i] = { id = id, build = function(ctx)
                local shift = 0
                local top = id == "featured" and 350 or 200
                ctx.setContentBounds{
                    top = top, bottom = top + 40,
                    set_shift = function(value) shift = value end,
                }
                return require("ui/widget/container/framecontainer"):new{
                    width = ctx.width, height = ctx.height, background = "white",
                    {
                        getSize = function() return { w = ctx.width, h = ctx.height } end,
                        paintTo = function(_self, bb, x, y)
                            bb:paintRect(x, y + top + shift, ctx.width, 40, "black")
                        end,
                    },
                }
            end }
        end
        local content = build_home_content({ height = 900, dimen = { h = 900 } }, {},
            { show_status_bar = false, modules = {} }, rows, {})
        local pixel
        content:paintTo({ paintRect = function(_bb, _x, y, _w, h, color)
            if y <= 424 and y + h > 424 then pixel = color end
        end }, 0, 0)

        assert.are.equal("black", pixel)
    end)

    it("builds side-by-side items into their own columns of one row", function()
        ZenSpec.replace("ui/widget/imagewidget", {})
        ZenSpec.replace("libs/libkoreader-lfs", {})
        ZenSpec.replace("apps/filemanager/filemanagerutil", {})
        require("device").screen.scaleBySize = function(_self, value) return value end
        local function widget_class(kind)
            return { new = function(_self, widget)
                function widget:getSize()
                    if kind == "span" then
                        return { w = self.width, h = self.width }
                    end
                    local w, h = 0, 0
                    for _i, child in ipairs(self) do
                        local size = child:getSize()
                        w = kind == "horizontal" and w + size.w or math.max(w, size.w)
                        h = kind == "vertical" and h + size.h or math.max(h, size.h)
                    end
                    return { w = self.width or w, h = self.height or h }
                end
                function widget:paintTo(bb, x, y)
                    for _i, child in ipairs(self) do
                        if child.paintTo then child:paintTo(bb, x, y) end
                        if kind == "vertical" then y = y + child:getSize().h end
                        if kind == "horizontal" then x = x + child:getSize().w end
                    end
                end
                return widget
            end }
        end
        ZenSpec.replace("ui/widget/container/framecontainer", widget_class("frame"))
        ZenSpec.replace("ui/widget/horizontalgroup", widget_class("horizontal"))
        ZenSpec.replace("ui/widget/verticalgroup", widget_class("vertical"))
        ZenSpec.replace("ui/widget/horizontalspan", widget_class("span"))
        ZenSpec.replace("ui/widget/verticalspan", widget_class("span"))
        ZenSpec.replace("ui/font", { getFace = function() return {} end })
        require("common/ui/background").clearWhiteBackgrounds = function() end
        local Registry = require("modules/library/home/components/registry")
        Registry.layoutUnits = function() return { 4 } end
        Registry.gridHeights = function() return { 400 } end
        local internals = select(2, fx.load_home())
        local painted = {}
        local rows = {}
        for i, id in ipairs({ "left", "right" }) do
            rows[i] = { id = id, _home_w = 3, build = function(ctx)
                return { getSize = function() return { w = ctx.width, h = ctx.height } end,
                    paintTo = function(_self, _bb, x, y)
                        painted[id] = { x = x, y = y, w = ctx.width, h = ctx.height }
                    end }
            end }
        end
        internals.build_home_content({ height = 900, dimen = { h = 900 }, inner_dimen = { w = 600 } }, {},
            { show_status_bar = false, modules = {} }, rows, {}):paintTo({}, 0, 0)

        local left, right = painted.left, painted.right
        assert.are.equal(left.y, right.y)
        assert.are.equal(400, left.h)
        assert.is_true(left.x + left.w < right.x)
        assert.is_true(right.x + right.w <= 600)
        assert.is_true(math.abs(left.w - right.w) <= 1)
    end)

    it("opens the file context menu when holding a recent Rakuyomi manga from Home", function()
        local file, held, loaded = "/data/rakuyomi/tmpfs/chapter.cbz", {}, {}
        local fm = require("apps/filemanager/filemanager").instance
        fm.file_chooser = { showFileDialog = function(_self, item) held[#held + 1] = item end }
        require("modules/library/integrations/rakuyomi").loadRecentDetails = function(path)
            loaded[#loaded + 1] = path
            return path == file
        end
        local Widget = { new = function(_self, values) return values end }
        for _i, name in ipairs({ "ui/widget/horizontalgroup", "ui/widget/horizontalspan",
                "ui/widget/verticalgroup", "ui/widget/verticalspan", "ui/widget/container/framecontainer",
                "ui/widget/container/inputcontainer", "ui/gesturerange" }) do
            ZenSpec.replace(name, Widget)
        end
        ZenSpec.replace("ui/font", { getFace = function() return {} end })
        ZenSpec.replace("apps/filemanager/filemanagerutil", {})
        require("device").screen.scaleBySize = function(_self, value) return value end
        require("common/ui/background").clearWhiteBackgrounds = function() end
        require("modules/library/home/components/registry").gridHeights = function() return { 900 } end
        local internals = select(2, fx.load_home())
        local build_home_content = internals.build_home_content
        local rows = {{ id = "featured", build = function(ctx)
            assert.is_true(ctx.showBookMenu(file, "recently_read"))
            assert.is_true(ctx.showBookMenu("/library/alpha.epub", "recently_read"))
            return { paintTo = function() end }
        end }}
        build_home_content({ height = 900, dimen = { h = 900 } },
            { rakuyomi = { recent_series = {{ file = file }} } },
            { show_status_bar = false, modules = {} }, rows, {})
        assert.same({ file, "/library/alpha.epub" }, loaded)
        assert.equals(file, held[1].path)
        assert.is_true(held[1]._zen_rakuyomi_book)
        assert.is_true(held[1]._zen_hide_edit)
        assert.is_false(held[1]._zen_is_history)
        assert.is_true(held[2]._zen_is_history)
        assert.is_false(held[2]._zen_hide_edit)
    end)

    it("passes history context to a book source's menu when holding a recent book on Home", function()
        local file, passed = "/mnt/us/documents/kindle-book.azw3", {}
        local BookSources = require("common/books/book_sources")
        local orig_show = BookSources.showContextMenu
        finally(function() BookSources.showContextMenu = orig_show end)
        BookSources.showContextMenu = function(_menu, item)
            passed[#passed + 1] = item
            return item.path == file
        end
        local fm = require("apps/filemanager/filemanager").instance
        fm.file_chooser = { showFileDialog = function() error("source should handle its book") end }
        local Widget = { new = function(_self, values) return values end }
        for _i, name in ipairs({ "ui/widget/horizontalgroup", "ui/widget/horizontalspan",
                "ui/widget/verticalgroup", "ui/widget/verticalspan", "ui/widget/container/framecontainer",
                "ui/widget/container/inputcontainer", "ui/gesturerange" }) do
            ZenSpec.replace(name, Widget)
        end
        ZenSpec.replace("ui/font", { getFace = function() return {} end })
        ZenSpec.replace("apps/filemanager/filemanagerutil", {})
        require("device").screen.scaleBySize = function(_self, value) return value end
        require("common/ui/background").clearWhiteBackgrounds = function() end
        require("modules/library/home/components/registry").gridHeights = function() return { 900 } end
        local internals = select(2, fx.load_home())
        local build_home_content = internals.build_home_content
        local rows = {{ id = "featured", build = function(ctx)
            assert.is_true(ctx.showBookMenu(file, "recently_read"))
            assert.is_true(ctx.showBookMenu(file, "kindle"))
            return { paintTo = function() end }
        end }}
        build_home_content({ height = 900, dimen = { h = 900 } }, {},
            { show_status_bar = false, modules = {} }, rows, {})
        assert.equals(2, #passed)
        assert.is_true(passed[1]._zen_is_history)
        assert.equals(file, passed[1]._zen_history_path)
        assert.is_false(passed[2]._zen_is_history)
        assert.is_nil(passed[2]._zen_history_path)
    end)

    it("keeps preset row heights on their original grids", function()
        ZenSpec.replace("modules/library/home/components/registry", {
            layoutUnits = function(rows)
                return #rows == 2 and { 4, 6 } or { 3.5, 1, 4, 1.5 }
            end,
            gridHeights = function(units)
                if #units == 2 then
                    assert.are.same({ 4, 6 }, units)
                    return { 394, 596 }
                end
                assert.are.same({ 3.5, 1, 4, 1.5 }, units)
                return { 344, 91, 394, 141 }
            end,
            get = function(id) return { id = id } end,
            list = function() return {} end,
            setRefreshCallback = function() end,
        })
        ZenSpec.unload("modules/library/home")
        local Home = fx.load_home()
        local compute_row_heights = Home.computeRowHeights
        local rows = {
            { id = "featured", preferredHeight = function() return 600 end },
            { id = "strip", preferredHeight = function() return 600 end },
        }
        local bookshelf = compute_row_heights(rows, 1000, 10, 10, 600, {}, {}, {})
        local default = compute_row_heights({
            { id = "featured" },
            { id = "stats_triplet" },
            { id = "strip" },
            { id = "quotes" },
        }, 1000, 10, 10, 600, {}, {}, {})

        assert.are.same({ 394, 596 }, { bookshelf[1].h, bookshelf[2].h })
        assert.are.same({ 344, 91, 394, 141 },
            { default[1].h, default[2].h, default[3].h, default[4].h })
    end)

    it("repaints only the requested regions of a Home clock widget", function()
        local repaints = {}
        local dirty = {}
        local cleared = {}
        local UIManager = {
            _window_stack = {},
            nextTick = function(_self, callback) callback() end,
            scheduleIn = function() end,
            widgetRepaint = function(_self, widget, x, y)
                repaints[#repaints + 1] = { widget = widget, x = x, y = y }
            end,
            setDirty = function(_self, widget, mode, region, dither)
                dirty[#dirty + 1] = {
                    widget = widget, mode = mode, region = region, dither = dither,
                }
            end,
        }
        ZenSpec.replace("ui/uimanager", UIManager)
        ZenSpec.replace("ui/geometry", {
            new = function(_self, values) return values end,
        })
        ZenSpec.fake("device", {
            screen = {
                getHeight = function() return 900 end,
                bb = {
                    paintRect = function(_self, x, y, w, h, color)
                        cleared[#cleared + 1] = { x, y, w, h, color }
                    end,
                },
            },
        })
        ZenSpec.replace("common/ui/background", {
            tile_bg = function(color) return color end,
            library_path = function() return "" end,
        })
        ZenSpec.unload("modules/library/home")

        local internals = select(2, fx.load_home())
        local refresh_home_clock_widgets = internals.refresh_home_clock_widgets
        local widget = { dimen = { x = 10, y = 20, w = 30, h = 40 } }
        local home = {
            dithered = true,
            _zen_home_clock_refreshers = {{
                refresh = function()
                    return true, {
                        { x = 1, y = 2, w = 3, h = 4 },
                        { x = 20, y = 5, w = 6, h = 7 },
                    }
                end,
                widget = widget,
            }},
        }
        internals.set_home_menu(home)
        UIManager._window_stack = {{ widget = home }}

        refresh_home_clock_widgets(home)

        assert.are.same({{ widget = widget, x = 10, y = 20 }}, repaints)
        assert.are.same({
            { 11, 22, 3, 4, "white" },
            { 30, 25, 6, 7, "white" },
        }, cleared)
        assert.are.equal(2, #dirty)
        assert.are.same({ x = 11, y = 22, w = 3, h = 4 }, dirty[1].region)
        assert.are.same({ x = 30, y = 25, w = 6, h = 7 }, dirty[2].region)
        for _i, entry in ipairs(dirty) do
            assert.is_nil(entry.widget)
            assert.are.equal("ui", entry.mode)
            assert.is_true(entry.dither)
        end
    end)

    it("focuses every strip control and activates it with OK or Enter", function()
        local internals = select(2, fx.load_home())
        local install_home_key_handlers = internals.install_home_key_handlers
        local activated = {}
        local contexted = {}
        local targets = {}
        for index, name in ipairs({ "recent", "to_be_read", "books", "search" }) do
            targets[index] = {
                id = index,
                index = index,
                key = "strip-control:" .. name,
                row_order = 10,
                col = index,
                activate = function()
                    activated[#activated + 1] = name
                    return true
                end,
                context = function()
                    contexted[#contexted + 1] = name
                    return true
                end,
            }
        end
        local pending
        local UIManager = require("ui/uimanager")
        UIManager.setDirty = function() end
        UIManager.scheduleIn = function(_self, _delay, callback)
            pending = callback
        end
        UIManager.unschedule = function(_self, callback)
            if pending == callback then pending = nil end
        end
        local menu = { _zen_home_focus_targets = targets }
        install_home_key_handlers(menu)

        assert.are.same({ "Menu" }, menu.key_events.ZenHomeContext[1])
        assert.is_true(menu:onZenHomeContext())
        assert.are.equal(1, fx.top_menu_count)
        assert.are.same({ "Enter" }, menu.key_events.ZenNavbarConfirm[3])
        assert.is_true(menu:onZenNavbarFocusRight())
        assert.are.equal("strip-control:recent", menu._zen_home_focus_key)
        assert.is_true(menu:onZenNavbarConfirm())

        local function key(name)
            return {
                match = function(_self, sequence) return sequence[1] == name end,
            }
        end
        assert.is_true(menu:onKeyRelease(key("Press")))
        assert.is_true(menu:onKeyPress(key("Right")))
        assert.are.equal("strip-control:to_be_read", menu._zen_home_focus_key)
        assert.is_true(menu:onKeyPress(key("Enter")))
        assert.is_true(menu:onKeyRelease(key("Enter")))

        assert.is_true(menu:onFocusMove({ 1, 0 }))
        assert.are.equal("strip-control:books", menu._zen_home_focus_key)
        assert.is_true(menu:onZenNavbarConfirm())
        assert.is_function(pending)
        pending()
        assert.are.same({ "books" }, contexted)
        assert.is_true(menu:onKeyRelease(key("Enter")))
        assert.is_true(menu:onKeyPress("Right"))
        assert.are.equal("strip-control:search", menu._zen_home_focus_key)
        assert.is_true(menu:onKeyPress("Press"))
        assert.is_true(menu:onKeyRelease("Press"))
        assert.are.same({ "recent", "to_be_read", "search" }, activated)
    end)

    it("routes physical page turns to the active book strip", function()
        local internals = select(2, fx.load_home())
        local install_home_key_handlers = internals.install_home_key_handlers
        local fallback = {}
        local menu = {
            onNextPage = function()
                fallback[#fallback + 1] = "next"
                return "next fallback"
            end,
            onPrevPage = function()
                fallback[#fallback + 1] = "previous"
                return "previous fallback"
            end,
        }
        install_home_key_handlers(menu)

        assert.are.equal("next fallback", menu:onNextPage())
        assert.are.equal("previous fallback", menu:onPrevPage())
        assert.are.same({ "next", "previous" }, fallback)

        local shifted = {}
        menu._zen_home_strip_page_handler = function(direction)
            shifted[#shifted + 1] = direction
            return false
        end
        assert.is_true(menu:onNextPage())
        assert.is_true(menu:onPrevPage())
        assert.are.same({ "next", "previous" }, shifted)
        assert.are.same({ "next", "previous" }, fallback)
    end)

    it("turns Home pages with the page keys unless a book strip takes them", function()
        local internals = select(2, fx.load_home())
        local shown, count = 1, 3
        local menu = {
            key_events = { NextPage = { { "PgFwd" } }, PrevPage = { { "PgBack" } } },
            onNextPage = function() return "next fallback" end,
            onPrevPage = function() return "previous fallback" end,
            _zen_home_pages = function() return shown, count end,
            _zen_home_show_page = function(_self, i) shown = (i - 1) % count + 1 end,
        }
        internals.install_home_key_handlers(menu)
        assert.are.same({ { "PgFwd" }, event = "ZenHomePageKey", args = 1 }, menu.key_events.NextPage)

        assert.is_true(menu:onZenHomePageKey(1))
        assert.are.equal(2, shown)
        assert.is_true(menu:onZenHomePageKey(-1))
        assert.is_true(menu:onZenHomePageKey(-1))
        assert.are.equal(3, shown)

        local shifted = {}
        menu._zen_home_strip_page_handler = function(direction) shifted[#shifted + 1] = direction end
        assert.is_true(menu:onZenHomePageKey(1))
        assert.are.same({ "next" }, shifted)
        assert.are.equal(3, shown)

        -- A strip-less page after a strip page: its handler is gone and the keys turn pages again.
        menu._zen_home_strip_page_handler = nil
        count = 1
        assert.are.equal("next fallback", menu:onZenHomePageKey(1))
    end)

    it("reports quote selection and layout work separately", function()
        ZenSpec.replace("modules/library/home/quotes", {
            selectQuote = function()
                return { text = "Measured quote" }, {
                    annotation_ms = 12.3,
                    annotation_books = 23,
                    annotation_cache_hits = 0,
                    annotation_cache_misses = 1,
                    sidecar_cache_hits = 4,
                    sidecar_cache_misses = 2,
                    state_writes = 1,
                }
            end,
        })
        ZenSpec.unload("modules/library/home")
        local Home = fx.load_home()
        local provider = Home.newDataProvider({}, { quotes = {} })
        provider:resetPerformanceStats()

        assert.are.equal("Measured quote", provider:getCurrentQuote().text)
        provider:recordQuoteLayout(45.6, false, 9)
        local perf = provider:getPerformanceStats()

        assert.is_number(perf.quote_select_ms)
        assert.are.equal(12.3, perf.quote_annotation_ms)
        assert.are.equal(23, perf.quote_annotation_books)
        assert.are.equal(0, perf.quote_annotation_cache_hits)
        assert.are.equal(1, perf.quote_annotation_cache_misses)
        assert.are.equal(4, perf.quote_sidecar_cache_hits)
        assert.are.equal(2, perf.quote_sidecar_cache_misses)
        assert.are.equal(1, perf.quote_state_writes)
        assert.are.equal(45.6, perf.quote_layout_ms)
        assert.are.equal(0, perf.quote_layout_cache_hits)
        assert.are.equal(1, perf.quote_layout_cache_misses)
        assert.are.equal(9, perf.quote_layout_probes)
    end)

    it("refreshes only the quotes row when stepping quotes", function()
        ZenSpec.replace("modules/library/home/quotes", {
            stepQuote = function(_cfg, delta) return { text = "Quote " .. delta } end,
        })
        ZenSpec.unload("modules/library/home")
        local Home, internals = fx.load_home()
        local rebuilds, refreshes = 0, 0
        internals.set_home_menu({ _home_rebuild = function() rebuilds = rebuilds + 1 end })
        local provider = Home.newDataProvider({}, { quotes = {} })

        provider:nextQuote(function() refreshes = refreshes + 1 end)
        assert.are.equal("Quote 1", provider:getCurrentQuote().text)
        assert.are.same({ 1, 0 }, { refreshes, rebuilds })

        provider:prevQuote()
        assert.are.equal("Quote -1", provider:getCurrentQuote().text)
        assert.are.same({ 1, 1 }, { refreshes, rebuilds })
    end)
end)
