-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Page browser: opening, gestures, focus, carousel and held-page actions.
describe("page browser entry", function()
    local ctx = require("fixtures/page_browser")()

    it("registers the bottom gesture and opens the patched browser only when enabled", function()
        local stock_listener_calls = 0
        local ReaderMenu = {
            initGesListener = function() stock_listener_calls = stock_listener_calls + 1 end,
        }
        local stock_swipes = 0
        local ReaderConfig = {
            onSwipeShowConfigMenu = function()
                stock_swipes = stock_swipes + 1
                return "stock"
            end,
        }
        local PageBrowserWidget = {
            new = function(_, spec) return { ui = spec.ui, zen_page_browser = true } end,
        }
        ctx.install_widget_dependencies(PageBrowserWidget)
        ZenSpec.replace("apps/reader/modules/readermenu", ReaderMenu)
        ZenSpec.replace("apps/reader/modules/readerconfig", ReaderConfig)
        local plugin = {
            config = { features = { page_browser = false } },
        }
        _G.ZEN_SPEC_PLUGIN = plugin
        ZenSpec.applyFeature("modules/reader/page_browser")

        local ui = {
            registerTouchZones = function(_, registered) ctx.zones = registered end,
            handleEvent = function(_, event) ctx.events[#ctx.events + 1] = event end,
        }
        ReaderMenu.initGesListener({ ui = ui })
        ctx.expect(stock_listener_calls == 1)
        ctx.expect(ctx.zones[1].id == "zen_page_browser_reader")
        local disabled_result = ctx.zones[1].handler({ direction = "north" })
        ctx.expect(disabled_result == nil)
        ctx.expect(ctx.shown == nil)
        ctx.expect(ReaderConfig.onSwipeShowConfigMenu({ ui = ui }, { direction = "north" }) == nil)
        ctx.expect(stock_swipes == 0)

        plugin.config.features.page_browser = true
        ctx.expect(ReaderConfig.onSwipeShowConfigMenu({ ui = ui }, { direction = "south" }) == "stock")
        ctx.expect(stock_swipes == 1)
        ctx.expect(ctx.zones[1].handler({ direction = "north" }) == true)
        ctx.expect(ctx.shown.zen_page_browser == true)
        ctx.expect(ctx.shown.ui == ui)
        ctx.expect(ctx.events[1].name == "HandledAsSwipe")
        ctx.expect(ReaderConfig.onSwipeShowConfigMenu({ ui = ui }, { direction = "north" }) == true)
        ctx.expect(ctx.events[2].name == "HandledAsSwipe")

        local activated = {}
        local function zone(name)
            return { contains = function() activated[#activated + 1] = name; return true end }
        end
        local page_down, page_up = 0, 0
        local browser = {
            _zen_slider = {
                handleTap = function() return false end,
                handleSwipe = function() return false end,
            },
            _zen_btn_skip_left_zone = zone("skip-left-zone"),
            _zen_skip_prev = function() activated[#activated + 1] = "skip-left" end,
            _zen_skip_next = function() activated[#activated + 1] = "skip-right" end,
            _zen_switch_single = function() activated[#activated + 1] = "single" end,
            _zen_switch_carousel = function() activated[#activated + 1] = "carousel" end,
            onScrollPageDown = function() page_down = page_down + 1 end,
            onScrollPageUp = function() page_up = page_up + 1 end,
            dimen = { x = 0, y = 0, h = 800 },
        }
        ctx.expect(PageBrowserWidget.onTap(browser, nil, { pos = { x = 10, y = 10 } }) == true)
        ctx.expect(activated[1] == "skip-left-zone")
        ctx.expect(page_up == 1)

        activated = {}
        ctx.expect(PageBrowserWidget.onHold(browser, nil, { pos = { x = 10, y = 10 } }) == true)
        ctx.expect(activated[1] == "skip-left-zone")
        ctx.expect(activated[2] == "skip-left")

        activated = {}
        browser._zen_btn_skip_left_zone = nil
        browser._zen_btn_skip_right_zone = zone("skip-right-zone")
        ctx.expect(PageBrowserWidget.onTap(browser, nil, { pos = { x = 30, y = 10 } }) == true)
        ctx.expect(activated[1] == "skip-right-zone")
        ctx.expect(page_down == 1)

        activated = {}
        ctx.expect(PageBrowserWidget.onHold(browser, nil, { pos = { x = 30, y = 10 } }) == true)
        ctx.expect(activated[1] == "skip-right-zone")
        ctx.expect(activated[2] == "skip-right")

        activated = {}
        browser._zen_btn_skip_right_zone = nil
        browser._zen_layout_zone = zone("layout-zone")
        browser._zen_layout_button = { callback = function() activated[#activated + 1] = "layout-menu" end }
        ctx.expect(PageBrowserWidget.onTap(browser, nil, { pos = { x = 20, y = 20 } }) == true)
        ctx.expect(activated[1] == "layout-zone")
        ctx.expect(activated[2] == "layout-menu")

        activated = {}
        browser._zen_layout_zone = nil
        browser._zen_search_zone = zone("search-zone")
        browser._zen_search_button = { callback = function() activated[#activated + 1] = "search" end }
        ctx.expect(PageBrowserWidget.onTap(browser, nil, { pos = { x = 25, y = 20 } }) == true)
        ctx.expect(activated[1] == "search-zone")
        ctx.expect(activated[2] == "search")

        ctx.expect(PageBrowserWidget.onSwipe(browser, nil, { direction = "west" }) == true)
        ctx.expect(PageBrowserWidget.onSwipe(browser, nil, { direction = "east" }) == true)
        ctx.expect(page_down == 2 and page_up == 2)
    end)

    it("starts the pending reader tour even when the page browser is disabled", function()
        local ReaderMenu = { initGesListener = function() end }
        local ReaderConfig = { onSwipeShowConfigMenu = function() end }
        local browser_closes = 0
        local PageBrowserWidget = {
            new = function(_, spec)
                return {
                    ui = spec.ui,
                    zen_page_browser = true,
                    onClose = function() browser_closes = browser_closes + 1 end,
                }
            end,
        }
        ctx.install_widget_dependencies(PageBrowserWidget)
        ZenSpec.replace("apps/reader/modules/readermenu", ReaderMenu)
        ZenSpec.replace("apps/reader/modules/readerconfig", ReaderConfig)

        local scheduled, tour_args
        ZenSpec.fake("ui/uimanager", {
            show = function(_, widget) ctx.shown = widget end,
            scheduleIn = function(_, delay, callback)
                scheduled = { delay = delay, callback = callback }
            end,
        })
        ZenSpec.replace("modules/onboarding/tours/reader_tour", {
            start = function(...) tour_args = { ... } end,
        })
        local plugin = {
            config = {
                _meta = { quickstart_reader_tour_pending = true },
                features = { page_browser = false },
            },
        }
        _G.ZEN_SPEC_PLUGIN = plugin
        ZenSpec.applyFeature("modules/reader/page_browser")

        local ui = { registerTouchZones = function() end, document = {} }
        ReaderMenu.onReaderReady({ ui = ui })
        ctx.expect(scheduled.delay == 0.5)
        scheduled.callback()
        ctx.expect(tour_args[1] == plugin and tour_args[2] == ui)

        local menu_closes = 0
        local reader_menu = {
            ui = ui,
            onCloseReaderMenu = function() menu_closes = menu_closes + 1 end,
        }
        setmetatable(reader_menu, { __index = ReaderMenu })
        reader_menu:_zen_start_reader_tour()
        ctx.expect(menu_closes == 1)
        ctx.expect(scheduled.delay == 0)
        scheduled.callback()
        ctx.expect(tour_args[1] == plugin and tour_args[2] == ui)

        ctx.reader_store.settings.page_browser_layout = "single"
        local browser, finish_tour = tour_args[3]("carousel")
        ctx.expect(browser == ctx.shown and browser.zen_page_browser == true)
        ctx.expect(ctx.reader_store.settings.page_browser_layout == "carousel")
        finish_tour()
        ctx.expect(ctx.reader_store.settings.page_browser_layout == "single")
        ctx.expect(browser_closes == 1)
    end)

    it("opens from a non-touch Menu hold and preserves the short Menu action", function()
        local scheduled_fn, scheduled_delay, short_menu_calls = nil, nil, 0
        local ReaderMenu = {
            initGesListener = function() end,
            onKeyPressShowMenu = function()
                short_menu_calls = short_menu_calls + 1
                return true
            end,
        }
        local ReaderConfig = { onSwipeShowConfigMenu = function() end }
        local PageBrowserWidget = {
            new = function(_, spec) return { ui = spec.ui, zen_page_browser = true } end,
        }
        ctx.install_widget_dependencies(PageBrowserWidget)
        ZenSpec.fake("device")
        ZenSpec.replace("apps/reader/modules/readermenu", ReaderMenu)
        ZenSpec.replace("apps/reader/modules/readerconfig", ReaderConfig)
        ZenSpec.fake("ui/uimanager", {
            show = function(_, widget) ctx.shown = widget end,
            scheduleIn = function(_, delay, callback)
                scheduled_delay, scheduled_fn = delay, callback
            end,
            unschedule = function(_, callback)
                if scheduled_fn == callback then scheduled_fn = nil end
            end,
        })
        _G.ZEN_SPEC_PLUGIN = { config = { features = { page_browser = true } } }
        ZenSpec.applyFeature("modules/reader/page_browser")

        local menu_key = {
            match = function(_, sequence)
                return sequence[1] == "Menu"
            end,
        }
        local menu = setmetatable({ ui = {} }, { __index = ReaderMenu })
        ctx.expect(ReaderMenu.onKeyPress(menu, menu_key) == true)
        ctx.expect(scheduled_delay == 0.5 and type(scheduled_fn) == "function")
        ctx.expect(ReaderMenu.onKeyRelease(menu, menu_key) == true)
        ctx.expect(short_menu_calls == 1 and ctx.shown == nil and scheduled_fn == nil)

        ctx.expect(ReaderMenu.onKeyPress(menu, menu_key) == true)
        local hold_callback = scheduled_fn
        hold_callback()
        ctx.expect(ctx.shown and ctx.shown.zen_page_browser == true)
        ctx.expect(ctx.shown._zen_ignore_opening_menu_key == true)
        ctx.expect(PageBrowserWidget.onKeyRepeat(ctx.shown, menu_key) == true)
        ctx.expect(PageBrowserWidget.onKeyRelease(ctx.shown, menu_key) == true)
        ctx.expect(ctx.shown._zen_ignore_opening_menu_key == nil)
        ctx.expect(short_menu_calls == 1)
    end)

    it("focuses the header, every page, and footer controls", function()
        local ReaderMenu = { initGesListener = function() end }
        local ReaderConfig = { onSwipeShowConfigMenu = function() end }
        local PageBrowserWidget = {
            registerKeyEvents = function(self)
                self.key_events = {
                    Close = { { "Back" }, event = "Close" },
                    ScrollRowUp = { { "Up" } },
                    ScrollRowDown = { { "Down" } },
                }
            end,
            onKeyPress = function(self)
                self.stock_key_called = true
            end,
            new = function(_, spec) return { ui = spec.ui } end,
        }
        ctx.install_widget_dependencies(PageBrowserWidget)
        ZenSpec.fake("device", {
            isTouchDevice = function() return true end,
            hasKeyboard = function() return true end,
        })
        ZenSpec.replace("apps/reader/modules/readermenu", ReaderMenu)
        ZenSpec.replace("apps/reader/modules/readerconfig", ReaderConfig)
        _G.ZEN_SPEC_PLUGIN = { config = { features = { page_browser = true } } }
        ZenSpec.applyFeature("modules/reader/page_browser")
        ReaderConfig.onSwipeShowConfigMenu({ ui = { handleEvent = function() end } }, { direction = "north" })
        local key_owner = {}
        PageBrowserWidget.registerKeyEvents(key_owner)
        ctx.expect(key_owner.key_events.Close.event == "Close")
        ctx.expect(key_owner.key_events.Close[1][1] == "Back")
        ctx.expect(key_owner.key_events.ScrollRowUp == nil)
        ctx.expect(key_owner.key_events.ScrollRowDown == nil)
        ctx.expect(key_owner.key_events.ZenPageBrowserUp.event == "FocusMove")
        ctx.expect(key_owner.key_events.ZenPageBrowserDown.args[2] == 1)
        ctx.expect(key_owner.key_events.ZenPageBrowserPress.event == "Press")
        ctx.expect(key_owner.key_events.ZenPageBrowserConfirm.event == "Press")
        ctx.expect(key_owner.key_events.ZenPageBrowserConfirm[1][1] == "Return")
        ctx.expect(key_owner.key_events.ZenPageBrowserConfirm[2][1] == "Enter")

        local function focus_widget(callback)
            return {
                callback = callback,
                handleEvent = function(self, event) self.last_focus_event = event.name end,
            }
        end
        local headers = {}
        for i = 1, 7 do
            headers[i] = focus_widget(function() end)
        end
        local grid = {}
        for idx = 1, 6 do grid[idx] = { page_idx = idx } end
        for idx = 1, 6 do grid[6 + idx] = focus_widget() end
        local footer = {
            focus_widget(), focus_widget(), focus_widget(), focus_widget(), focus_widget(),
        }
        local browser = {
            _zen_focus_enabled = true,
            nb_cols = 3,
            nb_grid_items = 6,
            grid = grid,
            _zen_header_buttons = headers,
            _zen_layout_button = footer[1],
            _zen_btn_skip_left = footer[2],
            _zen_btn_skip_right = footer[3],
            _zen_search_button = footer[4],
        }
        setmetatable(browser, { __index = PageBrowserWidget })
        PageBrowserWidget._zenRebuildFocusLayout(browser)
        ctx.expect(#browser.layout == 4)
        ctx.expect(#browser.layout[1] == 7 and #browser.layout[2] == 3)
        ctx.expect(#browser.layout[3] == 3 and #browser.layout[4] == 4)
        ctx.expect(browser.layout[1][7]._zen_focus_id == "header:7")
        ctx.expect(browser.layout[3][3]._zen_focus_id == "page:6")
        ctx.expect(browser.layout[4][1]._zen_focus_id == "footer:layout")
        ctx.expect(browser.layout[4][3]._zen_focus_id == "footer:next")
        ctx.expect(browser.layout[4][4]._zen_focus_id == "footer:search")
        ctx.expect(browser.layout[browser.selected.y][browser.selected.x]._zen_focus_id == "header:1")

        PageBrowserWidget.onKeyPress(browser, {
            match = function(_key, sequence) return sequence[1] == "Down" end,
        })
        ctx.expect(browser.layout[browser.selected.y][browser.selected.x]._zen_focus_id == "page:1")
        ctx.expect(browser.stock_key_called == nil)
        PageBrowserWidget.onFocusMove(browser, { 0, -1 })
        for _i = 1, 6 do PageBrowserWidget.onFocusMove(browser, { 1, 0 }) end
        ctx.expect(browser.layout[browser.selected.y][browser.selected.x]._zen_focus_id == "header:7")
        for _i = 1, 3 do PageBrowserWidget.onFocusMove(browser, { 0, 1 }) end
        ctx.expect(browser.layout[browser.selected.y][browser.selected.x]._zen_focus_id == "footer:search")

        require("ui/bidi").mirroredUILayout = function() return true end
        browser.selected = { x = 3, y = 1 }
        local physical_dx
        headers[3].onHorizontalKey = function(_self, dx) physical_dx = dx; return true end
        PageBrowserWidget.onFocusMove(browser, { 1, 0 })
        ctx.expect(physical_dx == 1)
        PageBrowserWidget.onFocusMove(browser, { -1, 0 })
        ctx.expect(physical_dx == -1)
        ctx.expect(browser.selected.x == 3)
        headers[3].onHorizontalKey = nil
        PageBrowserWidget.onFocusMove(browser, { 1, 0 })
        ctx.expect(browser.selected.x == 2)
        browser.selected = { x = 2, y = 4 }
        PageBrowserWidget.onFocusMove(browser, { 1, 0 })
        ctx.expect(browser.selected.x == 3)
        require("ui/bidi").mirroredUILayout = function() return false end

        local carousel_grid = {
            { page_idx = 4 }, { page_idx = 5 }, { page_idx = 6 },
            focus_widget(), focus_widget(), focus_widget(),
        }
        browser._zen_layout_mode = "carousel"
        browser.focus_page_shift = 1
        browser.nb_grid_items = 3
        browser.grid = carousel_grid
        PageBrowserWidget._zenRebuildFocusLayout(browser, "page:1")
        ctx.expect(browser.layout[browser.selected.y][browser.selected.x]._zen_focus_id == "page:2")
        PageBrowserWidget._zenRebuildFocusLayout(browser, "page:3")
        ctx.expect(browser.layout[browser.selected.y][browser.selected.x]._zen_focus_id == "page:2")
        PageBrowserWidget._zenRebuildFocusLayout(browser, "footer:next")
        ctx.expect(browser.layout[browser.selected.y][browser.selected.x]._zen_focus_id == "footer:next")

        browser._zen_active_tab = "aa"
        browser._zen_row_panel = { layout = { { focus_widget() } } }
        PageBrowserWidget._zenRebuildFocusLayout(browser, "page:2")
        ctx.expect(#browser.layout == 3)
        ctx.expect(browser.layout[2][2]._zen_focus_id == "page:2")
        ctx.expect(browser.layout[3][1]._zen_focus_id == "content:1:1")

        local info, scrolls = focus_widget(), 0
        info.layout = { { info } }
        info._description_widget = {}
        info._descriptionAtTop = function() return scrolls == 0 end
        info.onKeyPress = function() scrolls = scrolls + 1; return true end
        info.onKeyRepeat = info.onKeyPress
        info.handleEvent = function(self, event) self._zen_focus_enabled = event.name == "Focus" end
        browser._zen_active_tab, browser._zen_content_panel = "book_details", info
        PageBrowserWidget._zenRebuildFocusLayout(browser, "header:1")
        ctx.expect(#browser.layout == 2 and #browser.layout[2] == 1)
        local function key(name)
            return { match = function(_self, sequence) return sequence[1] == name end }
        end
        browser:onKeyPress(key("Down"))
        ctx.expect(info._zen_focus_enabled and browser.selected.y == 2)
        browser:onKeyPress(key("Down"))
        browser:onKeyRepeat(key("Down"))
        ctx.expect(scrolls == 2 and browser.selected.y == 2)
        scrolls = 0
        browser:onKeyPress(key("Up"))
        ctx.expect(not info._zen_focus_enabled and browser.selected.y == 1)
    end)

    it("centers clipped carousel pages and recenters side taps", function()
        local ReaderMenu = { initGesListener = function() end }
        local ReaderConfig = { onSwipeShowConfigMenu = function() end }
        local stock_taps = 0
        local painted_labels = {}
        local PageBrowserWidget = {
            init = function() error("init stop") end,
            update = function(self)
                self.stock_updates = (self.stock_updates or 0) + 1
            end,
            preloadThumbnail = function(self, page)
                self.preloaded = self.preloaded or {}
                self.preloaded[#self.preloaded + 1] = page
            end,
            showTile = function(self, grid_idx, page)
                self.stock_tile_focus = self.stock_tile_focus or {}
                self.stock_tile_focus[grid_idx] = page == self.cur_page
            end,
            onTap = function()
                stock_taps = stock_taps + 1
                return "stock"
            end,
            updateFocusPage = function(self, value, relative)
                self.focus_page = relative and self.focus_page + value or value
                return true
            end,
            new = function(_, spec) return spec end,
        }
        ctx.install_widget_dependencies(PageBrowserWidget)
        ZenSpec.replace("ui/widget/container/inputcontainer", { paintTo = function() end })
        ZenSpec.replace("ui/font", { getFace = function() return {} end })
        ZenSpec.replace("ui/size", { border = { thin = 1 } })
        ZenSpec.replace("ffi/blitbuffer", {
            COLOR_BLACK = 0,
            COLOR_WHITE = 255,
            gray = function(value) return value end,
        })
        ZenSpec.replace("ui/widget/textwidget", {
            new = function(_, spec)
                return {
                    getSize = function() return { w = 20, h = 10 } end,
                    paintTo = function(_, _bb, x, y)
                        painted_labels[spec.text] = { x = x, y = y }
                    end,
                    free = function() end,
                }
            end,
        })

        local Geom = {}
        function Geom:new(spec)
            spec = spec or {}
            function spec:copy()
                local copy = {}
                for key, value in pairs(self) do
                    if type(value) ~= "function" then copy[key] = value end
                end
                return Geom:new(copy)
            end
            return spec
        end
        ZenSpec.replace("ui/geometry", Geom)
        ZenSpec.replace("apps/reader/modules/readermenu", ReaderMenu)
        ZenSpec.replace("apps/reader/modules/readerconfig", ReaderConfig)
        _G.ZEN_SPEC_PLUGIN = { config = { features = { page_browser = true } } }
        ZenSpec.applyFeature("modules/reader/page_browser")
        ReaderConfig.onSwipeShowConfigMenu(
            { ui = { handleEvent = function() end } }, { direction = "north" })

        local initialized = {
            dimen = { x = 0, y = 0, w = 600, h = 800 },
        }
        local ok, init_err = pcall(PageBrowserWidget.init, initialized)
        ctx.expect(ok == false and tostring(init_err):find("init stop", 1, true) ~= nil)
        ctx.expect(initialized._zen_layout_mode == "carousel")
        ctx.expect(initialized._zen_nb_cols_override == 3)
        ctx.expect(initialized._zen_nb_rows_override == 1)

        local function page_frame()
            local frame = {
                { dimen = Geom:new{ w = 100, h = 100 } },
                dimen = Geom:new{ x = 1, y = 1, w = 100, h = 100 },
                overlap_offset = { 0, 0 },
            }
            function frame:getSize() return self[1].dimen end
            return frame
        end
        local function nav_frame()
            return {
                { dimen = Geom:new{ w = 100, h = 100 } },
                dimen = Geom:new{ x = 1, y = 1, w = 100, h = 100 },
                overlap_offset = { 0, 0 },
                initial_overlap_offset = { 0, 0 },
                is_nav_item = true,
            }
        end
        local grid = {
            page_frame(), page_frame(), page_frame(),
            nav_frame(), nav_frame(), nav_frame(),
        }
        local browser = {
            _zen_layout_mode = "carousel",
            dimen = { x = 0, y = 0, w = 600, h = 800 },
            title_bar_h = 0,
            grid_width = 600,
            grid_height = 500,
            nb_grid_items = 3,
            grid = grid,
            focus_page = 5,
            cur_page = 5,
            nb_pages = 10,
        }
        ctx.expect(PageBrowserWidget._zenConfigureCarouselGrid(browser) == true)
        ctx.expect(browser.grid_item_width == 400 and browser.grid_item_height == 488)
        ctx.expect(browser.focus_page_shift == 1)
        ctx.expect(grid[1].overlap_offset[1] == -312)
        ctx.expect(grid[2].overlap_offset[1] == 100)
        ctx.expect(grid[3].overlap_offset[1] == 512)
        ctx.expect(grid[1].overlap_offset[1] + browser.grid_item_width == 88)
        ctx.expect(600 - grid[3].overlap_offset[1] == 88)
        ctx.expect(grid[1].dimen == nil and grid[1][1].dimen.w == 400)
        ctx.expect(grid[4].dimen == nil and grid[4].initial_overlap_offset[1] == -312)

        browser._zen_tile_size = { w = 300, h = 450 }
        setmetatable(browser, { __index = PageBrowserWidget })
        PageBrowserWidget.paintTo(browser, {
            paintRect = function() end,
        }, 0, 0)
        ctx.expect(painted_labels["5"] == nil)

        grid[2][1][1] = {
            is_page_thumbnail = true,
            { getSize = function() return { w = 280, h = 420 } end },
        }
        PageBrowserWidget.paintTo(browser, {
            paintRect = function() end,
        }, 0, 0)
        ctx.expect(painted_labels["5"].x == 290 and painted_labels["5"].y == 451)
        ctx.expect(painted_labels["4"].y == 485 and painted_labels["6"].y == 485)

        PageBrowserWidget.update(browser)
        ctx.expect(browser.stock_updates == 1)
        ctx.expect(#browser.preloaded == 2)
        ctx.expect(browser.preloaded[1] == 3 and browser.preloaded[2] == 7)

        browser.cur_page = 4
        PageBrowserWidget.showTile(browser, 1, 4, nil, false)
        PageBrowserWidget.showTile(browser, 2, 5, nil, false)
        PageBrowserWidget.showTile(browser, 3, 6, nil, false)
        ctx.expect(browser.stock_tile_focus[1] == false)
        ctx.expect(browser.stock_tile_focus[2] == true)
        ctx.expect(browser.stock_tile_focus[3] == false)
        ctx.expect(browser.cur_page == 4)
        browser.cur_page = 5

        grid[1].page_idx, grid[2].page_idx, grid[3].page_idx = 4, 5, 6
        for idx = 1, 3 do
            grid[idx].dimen = { id = idx }
        end
        local updates, calls = 0, {}
        browser.updateFocusPage = function(self, value, relative)
            calls[#calls + 1] = { value, relative }
            self.focus_page = relative and self.focus_page + value or value
            return true
        end
        browser.update = function() updates = updates + 1 end
        local function tap_item(index)
            return {
                x = 10,
                y = 100,
                intersectWith = function(_, dimen) return dimen == grid[index].dimen end,
            }
        end

        ctx.expect(PageBrowserWidget.onTap(browser, nil, { pos = tap_item(1) }) == true)
        ctx.expect(browser.focus_page == 4 and calls[#calls][2] == false)
        ctx.expect(updates == 1 and stock_taps == 0)

        browser.focus_page = 5
        ctx.expect(PageBrowserWidget.onTap(browser, nil, { pos = tap_item(3) }) == true)
        ctx.expect(browser.focus_page == 6 and updates == 2 and stock_taps == 0)

        browser.focus_page = 5
        grid[1].page_idx = nil
        ctx.expect(PageBrowserWidget.onTap(browser, nil, { pos = tap_item(1) }) == true)
        ctx.expect(browser.focus_page == 5 and updates == 2 and stock_taps == 0)

        ctx.expect(PageBrowserWidget.onTap(browser, nil, { pos = tap_item(2) }) == "stock")
        ctx.expect(stock_taps == 1)

        PageBrowserWidget.onScrollPageDown(browser)
        ctx.expect(browser.focus_page == 6 and calls[#calls][1] == 1 and calls[#calls][2] == true)
        PageBrowserWidget.onScrollPageUp(browser)
        ctx.expect(browser.focus_page == 5 and calls[#calls][1] == -1 and calls[#calls][2] == true)

        browser._zen_active_tab = "aa"
        browser.title_bar_h, browser._zen_panel_h = 80, 210
        browser.updateFocusPage = nil
        browser.ui = { rolling = {}, document = { getPageXPointer = function(_self, page) return "xp:" .. page end } }
        grid[1].page_idx = 4
        ctx.expect(PageBrowserWidget.onTap(browser, nil, { pos = tap_item(1) }) == true)
        ctx.expect(browser.focus_page == 4 and browser._zen_preview_xpointer == "xp:4")
        ctx.expect(PageBrowserWidget.onTap(browser, nil, { pos = tap_item(3) }) == true)
        ctx.expect(browser.focus_page == 6 and browser._zen_preview_xpointer == "xp:6")
        ctx.expect(PageBrowserWidget.onSwipe(browser, nil, { pos = tap_item(2), direction = "west" }) == true)
        ctx.expect(browser.focus_page == 7 and browser._zen_preview_xpointer == "xp:7")
        ctx.expect(PageBrowserWidget.onSwipe(browser, nil, { pos = tap_item(2), direction = "east" }) == true)
        ctx.expect(browser.focus_page == 6 and browser._zen_preview_xpointer == "xp:6")
        ctx.expect(PageBrowserWidget.onTap(browser, nil, { pos = tap_item(2) }) == "stock")
        ctx.expect(stock_taps == 2)

        local opened, held, closed, stacked
        browser._zen_visible_pages = { 10, 20, 30, 40, 50, 60, 70 }
        browser.ui.link = { addCurrentLocationToStack = function() stacked = true end }
        browser.ui.handleEvent = function(_self, event) opened = event.args[1] end
        browser.onClose = function() closed = true end
        browser.onThumbnailHold = function(_self, page) held = page end
        PageBrowserWidget.onHold(browser, nil, { pos = tap_item(1) })
        ctx.expect(held == 40 and not closed)
        PageBrowserWidget.onTap(browser, nil, { pos = { x = 10, y = 750 } })
        PageBrowserWidget.onSwipe(browser, nil, { pos = { x = 10, y = 750 }, direction = "west" })
        ctx.expect(browser.focus_page == 6 and not closed)
        PageBrowserWidget.onTap(browser, nil, { pos = tap_item(2) })
        ctx.expect(closed and stacked and opened == 50)

        browser.grid_height, browser._zen_active_tab = 560, "browser"
        PageBrowserWidget._zenConfigureCarouselGrid(browser)
        ctx.expect(browser.grid_item_width == 411 and browser.grid_item_height == 548)
        browser._zen_active_tab = "aa"
        PageBrowserWidget._zenConfigureCarouselGrid(browser)
        ctx.expect(browser.grid_item_width == 400 and browser.grid_item_height == 548)
    end)

    it("opens the Zen page browser from its reader event while the bottom gesture is disabled", function()
        local PageBrowserWidget = { new = function(_self, spec) return spec end }
        ctx.install_widget_dependencies(PageBrowserWidget)
        ZenSpec.replace("apps/reader/modules/readermenu", { initGesListener = function() end })
        ZenSpec.replace("apps/reader/modules/readerconfig", { onSwipeShowConfigMenu = function() end })
        local config = { features = { page_browser = false }, reader_bottom_swipe = { mode = "none" } }
        _G.ZEN_SPEC_PLUGIN = { config = config }
        ZenSpec.applyFeature("modules/reader/page_browser")
        local ui = {}
        assert.is_true(require("apps/reader/modules/readerthumbnail").onShowPageBrowser{ ui = ui })
        assert.are.equal(ui, ctx.shown.ui)
        assert.is_function(PageBrowserWidget.init)
        assert.are.equal("none", require("common/reader/bottom_swipe").getMode(config))
        assert.is_false(config.features.page_browser)
    end)

    it("routes custom bottom swipes through both gesture entry points and respects lockdown", function()
        local stock_calls, activated = 0, 0
        local ReaderMenu = { initGesListener = function() end }
        local ReaderConfig = { onSwipeShowConfigMenu = function() stock_calls = stock_calls + 1 end }
        ctx.install_widget_dependencies({})
        ZenSpec.replace("apps/reader/modules/readermenu", ReaderMenu)
        ZenSpec.replace("apps/reader/modules/readerconfig", ReaderConfig)
        local entry = { type = "action", action = { show_menu = true } }
        local plugin = { config = {
            features = { page_browser = false }, reader_bottom_swipe = { mode = "custom", entries = { entry } },
        } }
        ZenSpec.replace("modules/interface/app_launcher/entry_action", function(actual, menu, owner, scope)
            ctx.expect(actual == entry and menu == nil and owner == plugin and scope == "reader")
            activated = activated + 1
        end)
        _G.ZEN_SPEC_PLUGIN = plugin
        ZenSpec.applyFeature("modules/reader/page_browser")
        local ui = {
            registerTouchZones = function(_self, registered) ctx.zones = registered end,
            handleEvent = function(_self, event) ctx.events[#ctx.events + 1] = event end,
        }
        ReaderMenu.initGesListener({ ui = ui })
        ctx.expect(ctx.zones[1].handler({ direction = "north" }) == true)
        ctx.expect(ReaderConfig.onSwipeShowConfigMenu({ ui = ui }, { direction = "north" }) == true)
        ctx.expect(activated == 2 and #ctx.events == 2 and stock_calls == 0)
        ctx.expect(ctx.zones[1].handler({ direction = "east" }) == nil)
        ctx.expect(activated == 2)
        plugin.config.features.lockdown_mode = true
        plugin.config.lockdown = { disable_bottom_menu_swipe = true }
        ctx.expect(ctx.zones[1].handler({ direction = "north" }) == nil)
        ctx.expect(ReaderConfig.onSwipeShowConfigMenu({ ui = ui }, { direction = "north" }) == nil)
        ctx.expect(activated == 2 and stock_calls == 0)
        plugin.config.reader_bottom_swipe.mode = "none"
        plugin.config.features.lockdown_mode = false
        ctx.expect(ctx.zones[1].handler({ direction = "north" }) == nil)
        ctx.expect(ReaderConfig.onSwipeShowConfigMenu({ ui = ui }, { direction = "north" }) == nil)
        ctx.expect(stock_calls == 0)
        plugin.config.reader_bottom_swipe.mode = "koreader"
        ReaderConfig.onSwipeShowConfigMenu({ ui = ui }, { direction = "north" })
        ctx.expect(stock_calls == 1)
        plugin.config.reader_bottom_swipe.mode = "reader_controls"
        ui.menu = { onShowReaderControls = function() activated = activated + 1 end }
        ctx.expect(ctx.zones[1].handler({ direction = "north" }) == true)
        ctx.expect(ReaderConfig.onSwipeShowConfigMenu({ ui = ui }, { direction = "north" }) == true)
        ctx.expect(activated == 4 and stock_calls == 1)
    end)

    it("honors lockdown by suppressing page-browser and native config gestures", function()
        local stock_calls = 0
        local ReaderMenu = { initGesListener = function() end }
        local ReaderConfig = {
            onSwipeShowConfigMenu = function()
                stock_calls = stock_calls + 1
                return "stock"
            end,
        }
        ctx.install_widget_dependencies({ new = function(_, spec) return spec end })
        ZenSpec.replace("apps/reader/modules/readermenu", ReaderMenu)
        ZenSpec.replace("apps/reader/modules/readerconfig", ReaderConfig)
        _G.ZEN_SPEC_PLUGIN = {
            config = {
                features = { page_browser = true, lockdown_mode = true },
                lockdown = { disable_bottom_menu_swipe = true },
            },
        }
        ZenSpec.applyFeature("modules/reader/page_browser")
        local ui = { handleEvent = function() end }
        local lockdown_result = ReaderConfig.onSwipeShowConfigMenu(
            { ui = ui }, { direction = "north" }
        )
        ctx.expect(lockdown_result == nil)
        ctx.expect(ReaderConfig.onSwipeShowConfigMenu({ ui = ui }, { direction = "south" }) == nil)
        ctx.expect(stock_calls == 0)
        ctx.expect(ctx.shown == nil)
    end)

    it("hides non-linear fragments from page-browser navigation", function()
        local ReaderMenu = { initGesListener = function() end }
        local ReaderConfig = { onSwipeShowConfigMenu = function() end }
        local PageBrowserWidget = {
            init = function(self)
                local left = { callback = function() end }
                local right = { callback = function() end }
                self.ges_events = {}
                self.nb_cols, self.nb_rows = 3, 2
                self.nb_pages, self.cur_page, self.focus_page = 5, 3, 3
                self.title_bar_h = 64
                self.title_bar = {
                    left,
                    right,
                    left_button = left,
                    right_button = right,
                    setTitle = function() end,
                    getHeight = function() return 64 end,
                }
            end,
            new = function(_, spec) return spec end,
            onTap = function() error("mapped thumbnail tap was not handled") end,
        }
        ctx.install_widget_dependencies(PageBrowserWidget)
        ZenSpec.replace("apps/reader/modules/readermenu", ReaderMenu)
        ZenSpec.replace("apps/reader/modules/readerconfig", ReaderConfig)
        local function button_class()
            return { new = function(_, spec) return spec end }
        end
        ZenSpec.replace("ui/widget/iconbutton", button_class())
        ZenSpec.replace("common/ui/zen_icon_button", button_class())
        ZenSpec.replace("ui/gesturerange", button_class())
        ZenSpec.replace("ui/geometry", button_class())
        ZenSpec.replace("common/ui/icons/icon_utils", {
            resolveIcon = function(_, name) return "/icons/" .. name .. ".svg" end,
            resolveLocalIcon = function(_, name) return "/local-icons/" .. name .. ".svg" end,
        })
        ctx.reader_store.settings.page_browser_layout = "grid"
        local plugin = { config = { features = { page_browser = true } } }
        _G.ZEN_SPEC_PLUGIN = plugin
        ZenSpec.applyFeature("modules/reader/page_browser")

        ReaderConfig.onSwipeShowConfigMenu({ ui = { handleEvent = function() end } }, { direction = "north" })
        local goto_page, closes, locations = nil, 0, 0
        local browser = {
            dimen = { x = 0, y = 0, w = 600, h = 800 },
            ui = {
                document = {
                    getPageCount = function() return 5 end,
                    hasHiddenFlows = function() return true end,
                    getPageFlow = function(_, page) return (page == 2 or page == 4) and 1 or 0 end,
                },
                link = { addCurrentLocationToStack = function() locations = locations + 1 end },
                handleEvent = function(_, event) goto_page = event.args[1] end,
            },
            onClose = function(_, all) if all then closes = closes + 1 end end,
            updateLayout = function() error("layout stop") end,
        }
        local initialized, init_err = pcall(PageBrowserWidget.init, browser)
        ctx.expect(initialized == false and tostring(init_err):find("layout stop", 1, true) ~= nil)
        ctx.expect(browser.nb_pages == 3)
        ctx.expect(browser.focus_page == 2 and browser.cur_page == 2)
        ctx.expect(browser._zen_visible_pages[1] == 1
            and browser._zen_visible_pages[2] == 3
            and browser._zen_visible_pages[3] == 5)

        browser.nb_grid_items = 1
        browser.grid = {{
            page_idx = 2,
            dimen = { x = 0, y = 0, w = 100, h = 100 },
        }}
        PageBrowserWidget.onTap(browser, nil, {
            pos = { intersectWith = function() return true end, x = 10, y = 10 },
        })
        ctx.expect(goto_page == 3 and closes == 1 and locations == 1)

        -- Progress text opens "Go to page", which moves the browser without closing it.
        local typed, dialog_opts, dialog_closes, updates = nil, nil, 0, 0
        ZenSpec.replace("common/ui/zen_dialog", function(opts)
            dialog_opts = opts
            return { onShowKeyboard = function() end, getInputText = function() return typed end }
        end)
        require("ui/uimanager").close = function() dialog_closes = dialog_closes + 1 end
        local on_slider = false
        browser._zen_slider = {
            handleTap = function() return false end, -- near the knob
            hitTest = function() return on_slider end,
        }
        browser._zen_panel_h = 200
        browser._zen_progress_zone = { x = 120, y = 690, w = 360, h = 20 }
        browser._zen_progress_label = { getSize = function() return { w = 100, h = 20 } end }
        browser.updateFocusPage = function(self, page)
            self.focus_page = page
            return true
        end
        browser.update = function() updates = updates + 1 end
        local function tap(x, y)
            dialog_opts = nil
            ctx.expect(PageBrowserWidget.onTap(browser, nil, { pos = { x = x, y = y } }) == true)
            return dialog_opts ~= nil
        end
        local function submit(text)
            ctx.expect(tap(300, 700))
            typed = text
            dialog_opts.button_callback(ctx.shown)
        end

        -- Only the text itself is a target: not the chapter title, the rest of its line, or the slider.
        ctx.expect(not tap(300, 689) and not tap(300, 710) and not tap(249, 700) and not tap(350, 700))
        on_slider = true
        ctx.expect(not tap(300, 700))
        on_slider = false
        for _i, state in ipairs({ { browser._zen_slider, "_dragging" }, { browser, "_zen_scrubbing" },
            { browser, "_zen_post_scrub" } }) do
            state[1][state[2]] = true
            ctx.expect(not tap(300, 700), state[2])
            state[1][state[2]] = nil
        end

        submit("9")
        ctx.expect(dialog_opts.title == "Go to page" and dialog_opts.input_hint == "1 - 5")
        ctx.expect(dialog_closes == 0 and updates == 0 and browser.focus_page == 2)
        submit("4") -- hidden fragment: the next linear page takes focus
        ctx.expect(browser.focus_page == 3 and dialog_closes == 1 and updates == 1)

        browser.ui.pagemap = {
            wantsPageLabels = function() return true end,
            cleanPageLabel = function(_, label) return (label:gsub("^Page ", "")) end,
        }
        browser.page_labels = {
            { page = 1, label = "Page i" }, { page = 3, label = "Page 1" }, { page = 5, label = "Page 2" },
        }
        submit("7")
        ctx.expect(dialog_opts.input_hint == "i - 2" and dialog_closes == 1 and browser.focus_page == 3)
        submit("i")
        ctx.expect(browser.focus_page == 1 and dialog_closes == 2 and updates == 2)
        ctx.expect(goto_page == 3 and closes == 1 and locations == 1)

        -- Editing custom hidden flows keeps their pages in the grid, so a flow can be ended there.
        local flows = { enabled = true, edit = true }
        local function init_editing()
            local editing = { dimen = browser.dimen, onClose = browser.onClose, updateLayout = browser.updateLayout,
                ui = { document = browser.ui.document, handmade = {
                    isHandmadeHiddenFlowsEnabled = function() return flows.enabled end,
                    isHandmadeHiddenFlowsEditEnabled = function() return flows.edit end,
                } } }
            local ok, err = pcall(PageBrowserWidget.init, editing)
            ctx.expect(not ok and tostring(err):find("layout stop", 1, true) ~= nil)
            return editing
        end
        ctx.expect(init_editing().nb_pages == 3) -- option off by default
        plugin.config.page_browser = { edit_hidden_flows = true }
        local editing = init_editing()
        ctx.expect(editing.nb_pages == 5 and editing._zen_visible_pages == nil and editing.focus_page == 3)
        flows.edit = false
        ctx.expect(init_editing().nb_pages == 3)
    end)

    it("refreshes only a visible changed status bar and unbinds its clock on close", function()
        local closed, unbound, dirty = 0, nil, nil
        local PageBrowserWidget = {
            new = function(_self, spec) return spec end,
            onClose = function() closed = closed + 1 end,
        }
        ctx.install_widget_dependencies(PageBrowserWidget)
        ZenSpec.replace("apps/reader/modules/readermenu", { initGesListener = function() end })
        ZenSpec.replace("apps/reader/modules/readerconfig", { onSwipeShowConfigMenu = function() end })
        ZenSpec.replace("common/core/clock_timer", { unbind = function(target) unbound = target end })
        _G.ZEN_SPEC_PLUGIN = { config = { features = { page_browser = true } } }
        ZenSpec.applyFeature("modules/reader/page_browser")
        require("apps/reader/modules/readerthumbnail"):onShowPageBrowser()
        local function status_row(value)
            return { value = value, dimen = { copy = function() return { y = 16, h = 20 } end },
                free = function(self) self.freed = true end }
        end
        local previous, current = status_row("12:00"), status_row("12:00")
        local browser = setmetatable({
            _zen_status_row = previous, _zen_header = { {}, previous }, _zen_status_clock_bound = true,
            _zen_build_status_row = function() return current end,
            _zen_status_regions = function(first, second)
                return first.value == second.value and {} or { {} }
            end,
        }, { __index = PageBrowserWidget })
        local manager = require("ui/uimanager")
        manager._window_stack = {{ widget = browser }}
        manager.setDirty = function(_self, target, mode, bounds) dirty = { target, mode, bounds } end
        browser:_zen_status_refresh()
        ctx.expect(current.freed and not previous.freed and not dirty)
        current = status_row("12:01")
        manager._window_stack = {{ widget = {} }}
        browser:onNetworkConnected()
        ctx.expect(not previous.freed and not dirty)
        manager._window_stack = {{ widget = browser }}
        browser:onResume()
        ctx.expect(previous.freed and browser._zen_status_row == current and browser._zen_header[2] == current)
        ctx.expect(dirty[1] == browser and dirty[2] == "ui" and dirty[3].y == 16 and dirty[3].h == 20)
        ctx.expect(current.dimen.y == 16 and current.dimen.h == 20)
        browser:onClose()
        ctx.expect(closed == 1 and unbound == browser and not browser._zen_status_clock_bound)
        dirty = nil
        browser:_zen_status_refresh()
        ctx.expect(not dirty)
    end)

    it("restores the recent controls page for six seconds and the last tab across restarts", function()
        local close_button_taps, closes, layouts = 0, 0, 0
        local now = 1000
        local time_stub = stub(os, "time", function() return now end)
        finally(function() time_stub:revert() end)
        local PageBrowserWidget = {
            onClose = function() closes = closes + 1 end,
            init = function(self)
                local left = { callback = function() end }
                local right = { callback = function() close_button_taps = close_button_taps + 1 end }
                self.ges_events = {}
                self.dimen = { w = 600, h = 800 }
                self.title_bar_h = 64
                self.nb_cols, self.nb_rows = 3, 2
                self.title_bar = {
                    left, right, width = 600, left_button = left, right_button = right,
                    button_padding = 11, setTitle = function(bar, title) bar.title = title end,
                    getHeight = function() return 64 end,
                }
            end,
            new = function(_self, spec) return { ui = spec.ui } end,
        }
        ctx.install_widget_dependencies(PageBrowserWidget)
        ZenSpec.replace("apps/reader/modules/readermenu", { initGesListener = function() end })
        ZenSpec.replace("apps/reader/modules/readerconfig", { onSwipeShowConfigMenu = function() end })
        local function widget_class()
            return { new = function(_self, spec) return spec end }
        end
        ZenSpec.replace("common/ui/zen_icon_button", widget_class())
        ZenSpec.replace("ui/gesturerange", widget_class())
        ZenSpec.replace("ui/geometry", widget_class())
        ZenSpec.replace("common/ui/zen_tab_bar", { new = function(_self, spec)
            spec.cells = {}
            for i, item in ipairs(spec.items) do spec.cells[i] = { callback = item.callback } end
            spec.getSize = function() return { w = spec.width, h = 44 } end
            spec.free = function() end
            return spec
        end })
        ZenSpec.replace("common/core/plugin_root", ZenSpec.root)
        ZenSpec.replace("common/ui/icons/icon_utils", {
            resolveIcon = function(_dir, name) return "/custom-icons/" .. name .. ".svg" end,
            resolveLocalIcon = function(dir, name)
                local path = dir .. name .. ".svg"
                local file = io.open(path, "rb")
                if not file then return nil end
                file:close()
                return path
            end,
        })
        local details
        ZenSpec.replace("modules/reader/book_details/book_details", { show = function(ui) details = ui end })
        local saves = 0
        _G.ZEN_SPEC_PLUGIN = { saveConfig = function() saves = saves + 1 end,
            config = { features = { page_browser = true }, page_browser = {
                tab_order = { "browser", "aa", "annotations", "toc" },
                tabs = { bookmarks = false, highlights = false, annotations = true } } } }
        ZenSpec.applyFeature("modules/reader/page_browser")
        require("apps/reader/modules/readerconfig").onSwipeShowConfigMenu(
            { ui = { handleEvent = function() end } }, { direction = "north" })
        local function shell(ui)
            return setmetatable({ ui = ui or {},
                updateLayout = function() layouts = layouts + 1 end,
            }, { __index = PageBrowserWidget })
        end
        local browser = shell()
        PageBrowserWidget.init(browser)
        ctx.expect(browser.title_bar.title == "" and browser.title_bar.left_button == nil)
        ctx.expect(#browser._zen_header_buttons == 6)
        for _i, button in ipairs(browser._zen_header_buttons) do
            ctx.expect(button.file:sub(1, 14) == "/custom-icons/")
        end
        local close = browser._zen_header_buttons[6]
        ctx.expect(browser._zen_header_buttons[1] == browser._zen_more_button)
        ctx.expect(browser._zen_more_button.overlap_align == "left" and browser._zen_more_button.overlap_offset[1] == 0)
        ctx.expect(browser._zen_header_buttons[2].file == "/custom-icons/view_carousel_outline.svg")
        ctx.expect(browser._zen_header_buttons[3].file == "/custom-icons/font.svg")
        ctx.expect(browser._zen_tab_bar.icon_size == 24)
        ctx.expect(browser._zen_tab_bar.items[2].icon_size == nil and browser._zen_tab_bar.items[4].icon_size == nil)
        ctx.expect(browser._zen_header_buttons[5].file == "/custom-icons/toc.svg")
        ctx.expect(browser._zen_more_button.file == "/custom-icons/more_vertical.svg")
        ctx.expect(close.file == "/custom-icons/close.svg" and close.overlap_align == "right")
        ctx.expect(close.width == 28 and close.height == 28)
        ctx.expect(close.width + close.padding + close.padding_right == 54)
        ctx.expect(close.height + close.padding + close.padding_bottom == 54)
        ctx.expect(browser._zen_tab_bar.selected == 1 and browser._zen_tab_bar.overlap_offset[1] == 108)
        for _i, dimensions in ipairs({ { 1200, 800 }, { 1000, 666 }, { 400, 184 }, { 600, 384 } }) do
            browser.dimen.w = dimensions[1]
            browser:_zenBuildHeaderTabs()
            local tabs = browser._zen_tab_bar
            ctx.expect(tabs.width == dimensions[2])
            ctx.expect(tabs.overlap_offset[1] == math.floor((dimensions[1] - dimensions[2]) / 2))
            ctx.expect(tabs.overlap_offset[1] + tabs.width <= dimensions[1] - 108)
        end
        ctx.expect(details == nil and closes == 0)
        browser._zen_post_scrub = true
        browser._zen_placeholders_painted = true
        for _i, tab in ipairs({ { 2, "aa", "carousel" }, { 3, "annotations", "carousel" },
                { 4, "toc", "carousel" }, { 1, "browser", "carousel" } }) do
            browser._zen_tab_bar.cells[tab[1]].callback()
            ctx.expect(browser._zen_active_tab == tab[2] and browser._zen_layout_mode == tab[3])
            ctx.expect(browser._zen_tab_bar.selected == tab[1] and closes == 0)
            ctx.expect(browser._zen_header_buttons[1] == browser._zen_more_button)
            ctx.expect(#browser._zen_header_buttons == 6)
            ctx.expect(not browser._zen_post_scrub and not browser._zen_placeholders_painted)
        end
        ctx.expect(layouts == 5)
        ctx.expect(browser._zen_header_top_padding == 16 and browser.title_bar_h == 80)
        local taps = 0
        browser._zen_tab_bar.dimen = { contains = function() return true end }
        browser._zen_tab_bar.cells[2].dimen = { contains = function() return true end }
        browser._zen_tab_bar.cells[2].callback = function() taps = taps + 1 end
        local gesture = { handler = "onGesture", args = { { ges = "tap", pos = {} } } }
        ctx.expect(browser:handleEvent(gesture) == true and taps == 1)
        gesture.args[1].ges = "swipe"
        ctx.expect(browser:handleEvent(gesture) == true and taps == 1)
        ctx.reader_store.settings.page_browser_layout = "grid"
        browser:_zenSelectTab("aa")
        ctx.expect(browser._zen_layout_mode == "single")
        close.callback()
        ctx.expect(close_button_taps == 1)

        local state = { section = "font", page = 2, advanced = { page = true }, section_pages = { page = 3 },
            themes_move = function() error("closed panel callback retained") end }
        browser._zen_controls_state = state
        browser:onClose()
        now = now + 6
        local reopened = shell(browser.ui)
        PageBrowserWidget.init(reopened)
        ctx.expect(reopened._zen_active_tab == "aa" and reopened._zen_layout_mode == "single")
        ctx.expect(reopened._zen_tab_bar.selected == 2)
        ctx.expect(reopened._zen_controls_state.section == "font" and reopened._zen_controls_state.page == 2)
        ctx.expect(reopened._zen_controls_state.advanced.page and reopened._zen_controls_state.section_pages.page == 3)
        ctx.expect(reopened._zen_controls_state.themes_move == nil)
        ctx.expect(reopened.ui._zen_page_browser_resume == nil)

        for _i, tab in ipairs({ "annotations", "toc", "browser" }) do
            reopened:_zenSelectTab(tab)
            reopened:onClose()
            now = now + 1
            reopened = shell(browser.ui)
            PageBrowserWidget.init(reopened)
            ctx.expect(reopened._zen_active_tab == tab)
        end
        reopened:_zenSelectTab("aa")
        local saved = saves
        reopened:onClose()
        local cfg = _G.ZEN_SPEC_PLUGIN.config.page_browser
        ctx.expect(cfg.last_tab == "aa" and saves == saved + 1)
        -- A fresh reader (restart) keeps the persisted tab but not the transient controls state.
        local other_book = shell()
        PageBrowserWidget.init(other_book)
        ctx.expect(other_book._zen_active_tab == "aa" and other_book._zen_controls_state == nil)
        other_book:_zenSelectTab("browser")
        other_book:onClose()
        local overview = shell(other_book.ui)
        PageBrowserWidget.init(overview)
        ctx.expect(overview._zen_active_tab == "browser" and overview._zen_controls_state == nil)
        saved = saves
        overview:onClose()
        ctx.expect(saves == saved)
        now = now + 7
        cfg.last_tab = nil
        local expired = shell(browser.ui)
        PageBrowserWidget.init(expired)
        ctx.expect(expired._zen_active_tab == "browser" and expired._zen_controls_state == nil)

        cfg.tab_order = { "highlights", "annotations", "aa", "browser", "toc", "bookmarks" }
        cfg.tabs.highlights = false
        local ordered = shell(browser.ui)
        PageBrowserWidget.init(ordered)
        ctx.expect(ordered._zen_active_tab == "annotations")
        ctx.expect(ordered._zen_tab_bar.cells[1].file == "/custom-icons/annotations.svg")
        ordered:_zenSelectTab("aa")
        ordered:onClose()
        ordered = shell(browser.ui)
        PageBrowserWidget.init(ordered)
        ctx.expect(ordered._zen_active_tab == "aa" and ordered._zen_tab_bar.selected == 2)
        ordered:_zenSelectTab("annotations")
        ordered:onClose()
        cfg.tabs.annotations = false
        ordered = shell(browser.ui)
        PageBrowserWidget.init(ordered)
        ctx.expect(ordered._zen_active_tab == "aa")
        ctx.expect(#ordered._zen_tab_bar.cells == 3)
        ctx.expect(#ordered._zen_header_buttons == 5)
        cfg.tabs.book_details = true
        ordered:_zenBuildHeaderTabs()
        ctx.expect(#ordered._zen_tab_bar.cells == 4)
        ctx.expect(ordered._zen_tab_bar.cells[4].file == "/custom-icons/info.svg")
        local previous_layouts = layouts
        ordered._zen_tab_bar.cells[4].callback()
        ctx.expect(details == nil and layouts == previous_layouts + 1)
        ctx.expect(ordered._zen_active_tab == "book_details" and ordered._zen_tab_bar.selected == 4)

        local targeted = shell(browser.ui)
        targeted._zen_initial_tab = "bookmarks"
        PageBrowserWidget.init(targeted)
        ctx.expect(targeted._zen_active_tab == "bookmarks")
        ctx.expect(targeted._zen_tab_bar.cells[targeted._zen_tab_bar.selected].file == "/custom-icons/bookmark_outline.svg")
        ctx.expect(cfg.tabs.bookmarks == false)

        cfg.tab_order = { "book_details" }
        for id in pairs(cfg.tabs) do cfg.tabs[id] = id == "book_details" end
        details = nil
        local details_first = shell()
        PageBrowserWidget.init(details_first)
        ctx.expect(#details_first._zen_tab_bar.cells == 1 and details == nil)
        ctx.expect(details_first._zen_active_tab == "book_details" and details_first._zen_tab_bar.selected == 1)

        require("common/ui/icons/icon_utils").resolveIcon = function(dir, name) return dir .. name .. ".svg" end
        cfg.tab_order = { "browser", "aa", "toc", "book_details" }
        cfg.tabs.browser, cfg.tabs.aa, cfg.tabs.toc = true, true, true
        local bundled = shell()
        PageBrowserWidget.init(bundled)
        ctx.expect(bundled._zen_tab_bar.cells[1].file == ZenSpec.root .. "/icons/view_carousel_outline.svg")
        for i, name in ipairs({ "font", "toc", "info" }) do
            ctx.expect(bundled._zen_tab_bar.cells[i + 1].file == ZenSpec.root .. "/icons/" .. name .. ".svg")
        end
        ctx.expect(bundled._zen_more_button.file == ZenSpec.root .. "/icons/more_vertical.svg")
        ctx.expect(bundled.title_bar.right_button.file == require("libs/libkoreader-lfs").currentdir()
            .. "/resources/icons/mdlight/close.svg")
    end)

    it("offers bookmarks, pins and optional custom layout actions for the held page without navigating", function()
        local PageBrowserWidget = { new = function(_self, spec) return spec end }
        ctx.install_widget_dependencies(PageBrowserWidget)
        ZenSpec.replace("apps/reader/modules/readermenu", {})
        ZenSpec.replace("apps/reader/modules/readerconfig", {})
        ZenSpec.replace("common/ui/icons/icon_utils", {
            resolveIcon = function(_dir, name) return "/custom-icons/" .. name .. ".svg" end,
        })
        local menu_size = { w = 120, h = 60 }
        ZenSpec.replace("ui/widget/buttondialog", { new = function(_self, spec)
            spec.getContentSize = function() return menu_size end
            return spec
        end })
        ZenSpec.replace("common/ui/button_labels", {
            prepare = function(buttons) return buttons end, apply = function() end,
        })
        local plugin = { config = { features = { page_browser = true, reader_references = false } } }
        _G.ZEN_SPEC_PLUGIN = plugin
        ZenSpec.applyFeature("modules/reader/page_browser")
        require("apps/reader/modules/readerthumbnail"):onShowPageBrowser()
        local closed, refreshed, invalidated, bookmarked = 0, 0, 0
        local bookmarks = {}
        require("ui/uimanager").close = function(_self, dialog)
            ctx.expect(dialog == ctx.shown)
            closed = closed + 1
        end
        local ui = {
            rolling = {}, doc_settings = ZenSpec.memorySettings(),
            document = { getPageCount = function() return 20 end,
                getPageXPointer = function(_self, page) return "xp:" .. page end,
                getPageFromXPointer = function(_self, xp) return tonumber(xp:match("%d+")) end },
            bookmark = {
                isPageBookmarked = function(_self, location)
                    local page = type(location) == "string" and tonumber(location:match("^xp:(%d+)$")) or location
                    return bookmarks[page] == true
                end,
                toggleBookmark = function(_self, page)
                    bookmarked, bookmarks[page] = page, not bookmarks[page]
                end,
            },
            getCurrentPage = function() return 2 end,
        }
        local browser = setmetatable({ ui = ui, _zen_plugin = plugin,
            nb_grid_items = 2, _zen_visible_pages = { 7, 9 },
            grid = {
                { page_idx = 1, dimen = { x = 20, y = 100, w = 240, h = 360 } },
                { page_idx = 2, dimen = { x = 300, y = 100, w = 240, h = 360 } },
            },
            updateEditableStuff = function(_self, redraw)
                ctx.expect(redraw == true)
                refreshed = refreshed + 1
            end,
        }, { __index = PageBrowserWidget })
        local gesture = { pos = { x = 200, y = 300 } }
        browser:onThumbnailHold(7, gesture)
        ctx.expect(bookmarked == nil and refreshed == 0 and invalidated == 0)
        ctx.expect(ctx.shown.name == "page_browser_page_actions" and #ctx.shown.buttons == 1 and #ctx.shown.buttons[1] == 2)
        local anchor, pop_down = ctx.shown.anchor()
        assert.same({ x = 80, y = 250, w = 120, h = 0 }, anchor)
        ctx.expect(pop_down == true and ctx.shown.shrink_unneeded_width == true)
        ctx.expect(ctx.shown.buttons[1][1].icon == "/custom-icons/bookmark.svg" and ctx.shown.buttons[1][1].text == nil)
        ctx.expect(ctx.shown.buttons[1][2].icon == "/custom-icons/pin.svg" and ctx.shown.buttons[1][2].text == nil)
        ctx.expect(ctx.shown.buttons[1][1].icon_height == 32 and ctx.shown.buttons[1][2].icon_height == 32)
        ctx.shown.buttons[1][1].callback()
        ctx.expect(bookmarked == 7 and refreshed == 1 and closed == 1)
        gesture.pos = { x = 30, y = 110 }
        browser:onThumbnailHold(7, gesture)
        assert.same(anchor, ctx.shown.anchor())
        ctx.expect(ctx.shown.buttons[1][1].icon == "/custom-icons/bookmark_remove.svg")
        ctx.shown.buttons[1][2].callback()
        assert.same({ "xp:7" }, ui.doc_settings:readSetting("zen_pinned_pages"))
        ctx.expect(ui.doc_settings:readSetting("pinned_page") == "xp:7")
        plugin.config.highlight_lookup = { show_labels = true }
        browser:onThumbnailHold(7, gesture)
        ctx.expect(ctx.shown.buttons[1][1].text == "Toggle page bookmark" and ctx.shown.buttons[1][2].text == "Remove pin")
        ctx.expect(ctx.shown.buttons[1][2].icon == "/custom-icons/pin_remove.svg" and ctx.shown.buttons[1][2].height == 28)
        ctx.shown.buttons[1][2].callback()
        assert.same({}, ui.doc_settings:readSetting("zen_pinned_pages"))
        ctx.expect(ui.doc_settings:readSetting("pinned_page") == nil)
        ui.rolling, ui.paging = nil, {}
        browser:onThumbnailHold(9, nil)
        assert.same({ x = 360, y = 250, w = 120, h = 0 }, ctx.shown.anchor())
        ctx.expect(ctx.shown.buttons[1][1].icon == "/custom-icons/bookmark.svg")
        ctx.expect(ctx.shown.buttons[1][2].text == "Pin")
        ctx.shown.buttons[1][2].callback()
        assert.same({ 9 }, ui.doc_settings:readSetting("zen_pinned_pages"))
        browser._zen_full_page_preview = { dimen = { x = 0, y = 0, w = 600, h = 800 },
            invalidate = function() invalidated = invalidated + 1 end }
        menu_size.w, menu_size.h = 200, 80
        browser:onThumbnailHold(9, gesture)
        assert.same({ x = 200, y = 360, w = 200, h = 0 }, ctx.shown.anchor())
        ctx.expect(ctx.shown.buttons[1][2].icon == "/custom-icons/pin_remove.svg")
        ctx.shown.buttons[1][2].callback()
        ctx.expect(ui:getCurrentPage() == 2 and refreshed == 5 and closed == 5 and invalidated == 1)
        browser:onThumbnailHold(7, gesture)
        ctx.expect(ctx.shown.buttons[1][1].icon == "/custom-icons/bookmark_remove.svg")
        ctx.shown.buttons[1][1].callback()
        ctx.expect(bookmarks[7] == false)
        browser:onThumbnailHold(7, gesture)
        ctx.expect(ctx.shown.buttons[1][1].icon == "/custom-icons/bookmark.svg")

        -- Hidden-flow button: opt-in, and only while KOReader's custom hidden flows are in edit mode.
        local flows = { enabled = true, edit = true, hidden = {} }
        ui.handmade = {
            isHandmadeHiddenFlowsEnabled = function() return flows.enabled end,
            isHandmadeHiddenFlowsEditEnabled = function() return flows.edit end,
            isInHiddenFlow = function(_self, page) return flows.hidden[page] == true end,
            toggleHiddenFlow = function(_self, page) flows.hidden[page] = not flows.hidden[page] end,
        }
        browser:onThumbnailHold(7, gesture)
        ctx.expect(#ctx.shown.buttons[1] == 2)
        plugin.config.page_browser = { edit_hidden_flows = true }
        browser:onThumbnailHold(7, gesture)
        local flow_button = ctx.shown.buttons[1][3]
        ctx.expect(flow_button.icon == "/custom-icons/settings_eye_off.svg"
            and flow_button.text == "Start hidden flow here")
        local refreshes, closes = refreshed, closed
        flow_button.callback()
        ctx.expect(flows.hidden[7] == true and refreshed == refreshes + 1 and closed == closes + 1)
        browser:onThumbnailHold(7, gesture)
        ctx.expect(ctx.shown.buttons[1][3].icon == "/custom-icons/settings_eye_outline.svg"
            and ctx.shown.buttons[1][3].text == "Restart regular flow here")
        for _i, key in ipairs({ "enabled", "edit" }) do
            flows[key] = false
            browser:onThumbnailHold(7, gesture)
            ctx.expect(#ctx.shown.buttons[1] == 2, key)
            flows[key] = true
        end

        local toc = { enabled = true, edit = true }
        ui.handmade.isHandmadeTocEnabled = function() return toc.enabled end
        ui.handmade.isHandmadeTocEditEnabled = function() return toc.edit end
        ui.handmade.hasPageTocItem = function(_self, page) return page == 7 end
        browser:onThumbnailHold(7, gesture)
        ctx.expect(#ctx.shown.buttons[1] == 3)
        plugin.config.page_browser.edit_custom_toc = true
        for _i, key in ipairs({ "enabled", "edit" }) do
            toc[key] = false
            browser:onThumbnailHold(7, gesture)
            ctx.expect(#ctx.shown.buttons[1] == 3, key)
            toc[key] = true
        end
        browser:onThumbnailHold(7, gesture)
        local chapter = ctx.shown.buttons[1][4]
        ctx.expect(chapter.icon == "/custom-icons/edit.svg" and chapter.text == "Edit or remove TOC chapter")
        plugin.config.page_browser.edit_hidden_flows = false
        browser:onThumbnailHold(9, gesture)
        chapter = ctx.shown.buttons[1][3]
        ctx.expect(chapter.icon == "/custom-icons/toc.svg" and chapter.text == "Start TOC chapter here")
    end)
end)
