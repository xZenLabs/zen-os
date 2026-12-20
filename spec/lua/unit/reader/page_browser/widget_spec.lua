-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Characterises the PageBrowserWidget patches against a fake native widget: construction,
-- updateLayout per tab and layout mode, the scrub path, focus, gestures, mirror and close.
describe("page browser widget", function()
    local Geom, env, plugin, Native, PBW

    local function count(list, pred)
        local n = 0
        for _i, item in ipairs(list) do if pred(item) then n = n + 1 end end
        return n
    end

    local function point(x, y) return Geom:new{ x = x, y = y, w = 0, h = 0 } end

    local function widget_class(kind, size)
        return { new = function(_self, spec)
            spec = spec or {}
            spec.kind = kind
            spec.getSize = spec.getSize or function() return size or { w = 0, h = 0 } end
            spec.free = function(self) self.freed = true end
            return spec
        end }
    end

    local function text_widget()
        return { new = function(_self, spec)
            spec.kind = "text"
            spec.getSize = function(self) return { w = 8 * #tostring(self.text), h = 20 } end
            spec.setText = function(self, text) self.text = text end
            spec.paintTo = function(self, _bb, x, y)
                env.painted[#env.painted + 1] = { text = self.text, x = x, y = y }
            end
            spec.free = function(self) self.freed = true end
            return spec
        end }
    end

    local function recording_bb()
        local bb = { rects = {}, borders = {} }
        function bb.paintRect(self, x, y, w, h, color) self.rects[#self.rects + 1] = { x, y, w, h, color } end
        function bb.paintBorder(self, x, y, w, h) self.borders[#self.borders + 1] = { x, y, w, h } end
        return bb
    end

    local function install_fakes()
        ZenSpec.fake("gettext")
        ZenSpec.replace("common/core/zen_logger", { new = function()
            local noop = function() end
            return { dbg = noop, warn = noop, err = noop, info = noop, perf = noop }
        end })
        ZenSpec.replace("ui/event", { new = function(_self, name, ...) return { name = name, args = { ... } } end })
        ZenSpec.replace("ui/time", {
            ms = function(n) return n * 1000 end,
            now = function() return env.clock end,
            to_s = function(t) return t / 1000000 end,
        })
        env.screen_bb = recording_bb()
        ZenSpec.fake("device", { screen = {
            bb = env.screen_bb,
        } })
        ZenSpec.fake("ui/uimanager", {
            _window_stack = {},
            show = function(self, widget)
                env.shown[#env.shown + 1] = widget
                self._window_stack[#self._window_stack + 1] = { widget = widget }
            end,
            close = function(_self, widget) env.closed[#env.closed + 1] = widget end,
            scheduleIn = function(_self, delay, fn) env.scheduled[#env.scheduled + 1] = { delay = delay, fn = fn } end,
            unschedule = function(_self, fn) env.unscheduled[#env.unscheduled + 1] = fn end,
            setDirty = function(_self, widget, mode, region)
                env.dirty[#env.dirty + 1] = { widget = widget, mode = mode, region = region }
            end,
            nextTick = function(_self, fn) env.ticks[#env.ticks + 1] = fn end,
        })
        ZenSpec.replace("ui/bidi", {
            mirroredUILayout = function() return env.mirrored end,
            invert = function() env.mirrored = true; env.bidi[#env.bidi + 1] = "invert" end,
            resetInvert = function() env.mirrored = false; env.bidi[#env.bidi + 1] = "reset" end,
        })
        ZenSpec.replace("ui/widget/touchmenu", { init = function() env.touchmenu_inits = env.touchmenu_inits + 1 end })
        ZenSpec.replace("ui/font", { getFace = function(_self, name, size) return { name = name, size = size } end })
        ZenSpec.replace("ffi/blitbuffer", {
            COLOR_WHITE = "white", COLOR_BLACK = "black", COLOR_LIGHT_GRAY = "light",
            gray = function(value) return value end,
        })
        ZenSpec.replace("ui/size", { border = { thin = 1, window = 2 }, padding = { large = 10, button = 2 } })
        ZenSpec.replace("ui/gesturerange", widget_class("range"))
        ZenSpec.replace("ui/widget/verticalgroup", widget_class("vgroup"))
        ZenSpec.replace("ui/widget/verticalspan", widget_class("vspan"))
        ZenSpec.replace("ui/widget/container/framecontainer", widget_class("frame"))
        ZenSpec.replace("ui/widget/container/centercontainer", widget_class("center"))
        ZenSpec.replace("ui/widget/overlapgroup", widget_class("overlap"))
        ZenSpec.replace("ui/widget/linewidget", widget_class("line"))
        ZenSpec.replace("ui/widget/textwidget", text_widget())
        ZenSpec.replace("ui/widget/container/inputcontainer", { paintTo = function(self)
            env.input_paints[#env.input_paints + 1] = self
        end })
        ZenSpec.replace("ui/widget/bookmapwidget", { BookMapRow = { pages_frame_border = 1 } })
        ZenSpec.replace("common/ui/zen_icon_button", { new = function(_self, spec)
            spec.kind = "icon_button"
            spec.getSize = function() return { w = 54, h = 54 } end
            spec.paintTo = function() end
            return spec
        end })
        ZenSpec.replace("common/ui/zen_slider", {
            new = function(_self, spec)
                spec.kind = "slider"
                spec.setValue = function(self, value) self.value = value end
                spec.handleTap = function() return env.slider_claims end
                spec.handlePan = function() return env.slider_claims end
                spec.hitTest = function() return false end
                spec.handlePanRelease = function() return env.slider_claims end
                spec.handleSwipe = function() return env.slider_claims end
                spec.handleMultiSwipe = function(self) self.multi = true end
                return spec
            end,
            refreshDrag = function() env.drag_refreshes = env.drag_refreshes + 1 end,
        })
        ZenSpec.replace("common/ui/zen_tab_bar", { new = function(_self, spec)
            spec.cells = {}
            for i, item in ipairs(spec.items) do
                spec.cells[i] = { callback = item.callback, handleEvent = function() end }
            end
            spec.getSize = function() return { w = spec.width, h = 44 } end
            spec.free = function(self) self.freed = true end
            return spec
        end })
        ZenSpec.replace("common/ui/zen_title_style", { ICON_SIZE = 28 })
        ZenSpec.replace("common/ui/zen_anchored_menu", { new = function(spec)
            spec.kind = "anchored_menu"
            return spec
        end })
        ZenSpec.replace("common/ui/refresh", function() return "flashui" end)
        ZenSpec.replace("common/ui/accent", { isEnabled = function() return env.accent end })
        ZenSpec.replace("common/ui/glyph_icons", { SVG = { settings = "gear" }, iconPath = function(name)
            return "/glyph/" .. name
        end })
        ZenSpec.replace("common/ui/icons/icon_utils", {
            resolveIcon = function(dir, name) return dir .. name end,
            resolveLocalIcon = function(dir, name) return dir .. "local/" .. name end,
        })
        ZenSpec.replace("common/core/clock_timer", {
            bind = function(target) env.clock_bound = target end,
            unbind = function(target) env.clock_unbound = target end,
        })
        ZenSpec.replace("modules/reader/references/api", {
            actions = function() return env.actions end,
            paintPin = function(_ui, page) env.pins_painted[#env.pins_painted + 1] = page end,
            isPinned = function() return false end,
            setPin = function() end,
        })
        ZenSpec.replace("modules/reader/page_browser/page_actions", { new = function(actions, width)
            local buttons = {}
            for i, action in ipairs(actions) do
                buttons[i] = { callback = action.callback, dimen = Geom:new{ x = 0, y = 640, w = 100, h = 40 } }
            end
            return { kind = "page_actions", actions = actions, width = width, buttons = buttons,
                getSize = function() return { w = width, h = 40 } end }
        end })
        ZenSpec.replace("modules/reader/page_browser/panels", { build = function(pbw, tab, w, h, on_pick)
            env.panel_builds[#env.panel_builds + 1] = { pbw = pbw, tab = tab, w = w, h = h, on_pick = on_pick }
            return { kind = "content_panel", tab = tab, layout = { { { id = "row1" } } },
                free = function(self) self.freed = true end }
        end })
        ZenSpec.replace("modules/reader/widgets/page_browser_preview", { new = function(_self, spec)
            spec.kind = "preview"
            spec.free = function(self) self.freed = true end
            spec.setPage = function(self, page) self.page = page end
            spec.invalidate = function(self) self.invalidated = (self.invalidated or 0) + 1 end
            return spec
        end })
        ZenSpec.replace("common/ui/zen_dialog", function(opts)
            env.dialog = opts
            return { onShowKeyboard = function() end, getInputText = function() return env.typed end }
        end)
    end

    local function make_native()
        local N = {}
        function N:new(o)
            o = setmetatable(o or {}, { __index = self })
            o:init()
            return o
        end
        function N:init()
            env.native_inits = env.native_inits + 1
            if self.ui.document.rtl then require("ui/bidi").invert() end
            self.dimen = Geom:new{ x = 0, y = 0, w = 600, h = 800 }
            self.ges_events = {}
            self.title_bar_h = 64
            self.span_height = 30
            self.max_toc_depth = 0
            self.requests_batch_id = "batch"
            local left = { callback = function() end }
            local right = { callback = function() env.close_taps = env.close_taps + 1 end }
            self.title_bar = { left, right, left_button = left, right_button = right, button_padding = 11,
                setTitle = function(bar, title) bar.title = title end }
            self.nb_pages = self.ui.document:getPageCount()
            self.cur_page = self.ui:getCurrentPage()
            self:updateLayout()
        end
        function N:updateLayout()
            local ds = self.ui.doc_settings
            local cols = ds:readSetting("page_browser_nb_cols") or 3
            local rows = ds:readSetting("page_browser_nb_rows") or 3
            env.native_layouts[#env.native_layouts + 1] = {
                span = self.span_height, cols = ds:readSetting("page_browser_nb_cols"),
                rows = ds:readSetting("page_browser_nb_rows"), rebuilding = self._zen_rebuilding_focus_layout,
                mirrored = env.mirrored,
            }
            self.nb_cols, self.nb_rows = cols, rows
            self.nb_grid_items = cols * rows
            self.grid_width, self.grid_height = 600, 500
            self.grid_item_width, self.grid_item_height = math.floor(600 / cols), math.floor(500 / rows)
            self.focus_page_shift = 0
            self.grid = {}
            for idx = 1, self.nb_grid_items do
                local x = ((idx - 1) % cols) * self.grid_item_width
                local y = math.floor((idx - 1) / cols) * self.grid_item_height
                local size = { w = self.grid_item_width, h = self.grid_item_height }
                self.grid[idx] = {
                    show_pagenum = true, overlap_offset = { x, y },
                    dimen = Geom:new{ x = x, y = 92 + y, w = size.w, h = size.h },
                    getSize = function() return size end,
                    { { is_page_thumbnail = true, { dimen = Geom:new{ x = x, y = 92 + y, w = 50, h = 70 },
                        getSize = function() return { w = 50, h = 70 } end } } },
                }
            end
            for idx = 1, self.nb_grid_items do
                self.grid[self.nb_grid_items + idx] = {
                    is_nav_item = true, overlap_offset = { 0, 0 }, initial_overlap_offset = { 0, 0 },
                    { dimen = Geom:new{ w = 1, h = 1 } },
                    handleEvent = function(frame, event) frame.focus_event = event.name end,
                }
            end
            self.grid[#self.grid + 1] = { is_page_num_widget = true, free = function(w) w.freed = true end }
            self:update()
        end
        function N:update()
            env.native_updates[#env.native_updates + 1] = {
                build_focus_layout = self.build_focus_layout, mirrored = env.mirrored,
                has_hidden_flows = self.has_hidden_flows,
            }
            self.focus_page = self.focus_page or self.cur_page
            local shift = self.focus_page_shift or 0
            for idx = 1, self.nb_grid_items or 0 do
                local page = self.focus_page - shift + idx - 1
                self.grid[idx].page_idx = page >= 1 and page <= self.nb_pages and page or nil
            end
            if self.ui.thumbnail and self.ui.thumbnail.getPageThumbnail and self.nb_grid_items then
                self.ui.thumbnail:getPageThumbnail(self.focus_page)
            end
        end
        function N:updateFocusPage(value, relative)
            local page = relative and (self.focus_page + value) or value
            page = math.max(1, math.min(self.nb_pages, page))
            if page == self.focus_page then return false end
            self.focus_page = page
            return true
        end
        function N:onScrollPageUp() env.native_scrolls[#env.native_scrolls + 1] = "up"; return true end
        function N:onScrollPageDown() env.native_scrolls[#env.native_scrolls + 1] = "down"; return true end
        function N:onClose(...) env.native_closes[#env.native_closes + 1] = { ... }; return "closed" end
        function N:onTap() env.native_taps = env.native_taps + 1; return "native tap" end
        function N:onHold() env.native_holds = env.native_holds + 1; return "native hold" end
        function N:showTile(grid_idx, page, tile, do_refresh)
            env.tiles[#env.tiles + 1] = { idx = grid_idx, page = page, refresh = do_refresh,
                cur_page = self.cur_page, has_hidden_flows = self.has_hidden_flows }
        end
        function N:preloadThumbnail(page, msg) env.preloads[#env.preloads + 1] = { page = page, msg = msg } end
        function N:registerKeyEvents() self.key_events = { Close = { { "Back" } }, ScrollRowUp = {} } end
        function N:handleEvent(event) env.native_events[#env.native_events + 1] = event.handler; return "native" end
        function N:paintTo() error("native paintTo must not run") end
        function N:updateEditableStuff() env.editable = env.editable + 1 end
        return N
    end

    local function add_chapter_rows(group, x, y, w, row_h, chapter, progress)
        local CenterContainer = require("ui/widget/container/centercontainer")
        local ch, ph = chapter:getSize().h, progress:getSize().h
        local top = y + math.floor((row_h - ch - ph) / 2)
        group[#group + 1] = CenterContainer:new{ dimen = Geom:new{ w = w, h = ch }, chapter, overlap_offset = { x, top } }
        group[#group + 1] = CenterContainer:new{ dimen = Geom:new{ w = w, h = ph }, progress,
            overlap_offset = { x, top + ch } }
        return top + ch, ph
    end

    local function build()
        Native = make_native()
        ZenSpec.replace("ui/widget/pagebrowserwidget", Native)
        require("modules/reader/page_browser/widget"){
            plugin = plugin, icons_dir = "/icons/", stock_icons_dir = "/stock/",
            panel_height = 124, preview_padding = 12, chapter_padding = 8, slider_gap = 0,
            format_progress = function(page_text, total_text, percent)
                return page_text .. "/" .. total_text .. " " .. percent .. "%"
            end,
            make_progress_label = function(text, max_width)
                return require("ui/widget/textwidget"):new{ text = text, max_width = max_width, progress = true }
            end,
            add_chapter_rows = add_chapter_rows,
            reset_thumbnail_cache = function(thumbnail) env.cache_resets[#env.cache_resets + 1] = thumbnail end,
            key_matches_menu = function(key) return key.menu == true end,
            supports_page_browser_focus = function() return env.focus end,
            get_page_browser_layout = function() return env.layout end,
            set_page_browser_layout = function(layout) env.layout = layout end,
        }
        PBW = Native
    end

    local function make_ui(opts)
        opts = opts or {}
        local ui = {
            doc_settings = ZenSpec.memorySettings(opts.doc_settings),
            document = {
                rtl = opts.rtl,
                getPageCount = function() return opts.pages or 20 end,
                getPageXPointer = function(_self, page) return "xp:" .. page end,
                getPageFromXPointer = function(_self, xp) return tonumber(xp:match("%d+")) end,
            },
            getCurrentPage = function() return opts.current or 5 end,
            toc = {
                toc = { { page = 1 }, { page = 4 }, { page = 8 }, { page = 15 } },
                getTocTitleByPage = function(_self, page) return "Chapter@" .. page end,
            },
            link = { addCurrentLocationToStack = function() env.stacked = env.stacked + 1 end },
            bookmark = { gotoBookmark = function(_self, page, pos0) env.bookmark_goto = { page, pos0 } end },
            search = {},
            thumbnail = {
                cancelPageThumbnailRequests = function(_self, batch) env.cancels[#env.cancels + 1] = batch or "all" end,
            },
            menu = {
                createZenReaderControlsPanel = function(_self, spec)
                    env.controls_panels[#env.controls_panels + 1] = spec
                    return { kind = "controls", spec = spec, _reader_controls_state = spec.state or { section = "font" },
                        layout = { { { id = "control1", handleEvent = function() end } } },
                        free = function(self) self.freed = true end }
                end,
            },
            handleEvent = function(_self, event) env.events[#env.events + 1] = event end,
        }
        if opts.paging then ui.paging = {} else ui.rolling = {} end
        return ui
    end

    local function open(opts)
        local ui = make_ui(opts)
        return PBW:new{ ui = ui, _zen_initial_tab = opts and opts.tab }, ui
    end

    before_each(function()
        Geom = require("ui/geometry")
        env = {
            shown = {}, closed = {}, scheduled = {}, unscheduled = {}, dirty = {}, ticks = {}, bidi = {},
            painted = {}, input_paints = {}, panel_builds = {}, controls_panels = {}, cancels = {}, events = {},
            native_layouts = {}, native_updates = {}, native_scrolls = {}, native_closes = {}, native_events = {},
            tiles = {}, preloads = {}, cache_resets = {}, pins_painted = {}, actions = {},
            native_inits = 0, native_taps = 0, native_holds = 0, close_taps = 0, editable = 0, stacked = 0,
            touchmenu_inits = 0, drag_refreshes = 0, clock = 1000000,
            mirrored = false, focus = false, layout = "grid", accent = false, slider_claims = false,
        }
        plugin = { saves = 0, config = { features = {}, page_browser = {} } }
        function plugin:saveConfig() self.saves = self.saves + 1 end
        ZenSpec.stub(_G, { G_reader_settings = ZenSpec.memorySettings() })
        install_fakes()
        build()
    end)

    after_each(function()
        ZenSpec.unload("modules/reader/page_browser/widget")
    end)

    describe("construction", function()
        it("runs the native init with the forced grid and blanks the header", function()
            local pbw, ui = open()
            assert.are.equal(1, env.native_inits)
            -- Browser tab, focus off: native layout once, then a panel-only rebuild.
            assert.are.equal(1, #env.native_layouts)
            assert.same({ 3, 3 }, { env.native_layouts[1].cols, env.native_layouts[1].rows })
            assert.is_nil(ui.doc_settings:readSetting("page_browser_nb_cols"))
            assert.is_nil(ui.doc_settings:readSetting("page_browser_nb_rows"))
            assert.is_nil(pbw._zen_nb_cols_override)
            assert.is_nil(pbw._zen_panel_only_rebuild)
            assert.are.equal("browser", pbw._zen_active_tab)
            assert.are.equal("grid", pbw._zen_layout_mode)
            assert.are.equal("", pbw.title_bar.title)
            assert.is_nil(pbw.title_bar.left_button)
            assert.is_false(pbw.title_bar.has_left_icon)
            assert.are.equal(16, pbw._zen_header_top_padding)
            assert.are.equal(80, pbw.title_bar_h)
            assert.are.equal(3, pbw._zen_orig_nb_cols)
            assert.is_nil(env.clock_bound)
            assert.is_true(pbw._zen_slider_locked)
            assert.are.equal(0.35, env.scheduled[1].delay)
            env.scheduled[1].fn()
            assert.is_false(pbw._zen_slider_locked)
            assert.are.equal("pan_release", pbw.ges_events.PanRelease[1].ges)
            assert.are.equal(0, env.touchmenu_inits)
            -- Header: more, five default tabs, close.
            assert.are.equal(7, #pbw._zen_header_buttons)
            assert.are.equal(pbw._zen_more_button, pbw._zen_header_buttons[1])
            assert.are.equal("/icons/more_vertical", pbw._zen_more_button.file)
            local close = pbw._zen_header_buttons[7]
            assert.are.equal(pbw.title_bar.right_button, close)
            assert.are.equal("/stock/close", close.file)
            assert.same({ 28, "right" }, { close.width, close.overlap_align })
            close.callback()
            assert.are.equal(1, env.close_taps)
            assert.same({ "/icons/view_carousel_outline", "/icons/font", "/icons/bookmark_outline" },
                { pbw._zen_header_buttons[2].file, pbw._zen_header_buttons[3].file, pbw._zen_header_buttons[4].file })
            assert.are.equal(384, pbw._zen_tab_bar.width)
            assert.same({ 108, 10 }, pbw._zen_tab_bar.overlap_offset)
            assert.are.equal(1, pbw._zen_tab_bar.selected)
        end)

        it("maps each layout mode to its forced grid size", function()
            for _i, case in ipairs({ { "single", 1, 1 }, { "carousel", 3, 1 }, { "grid", 3, 3 } }) do
                env.layout = case[1]
                env.native_layouts = {}
                local pbw = open()
                assert.are.equal(case[1], pbw._zen_layout_mode)
                assert.same({ case[2], case[3] }, { env.native_layouts[1].cols, env.native_layouts[1].rows })
                assert.are.equal(case[2] * case[3], pbw.nb_grid_items)
            end
        end)

        it("runs the native layout twice with key focus and opens a resumed tab", function()
            env.focus = true
            local pbw = open()
            assert.are.equal(2, #env.native_layouts)
            assert.is_true(pbw._zen_focus_enabled)
            assert.is_true(pbw.build_focus_layout)
            assert.is_true(pbw._zen_focus_layout_ready)
            local selected = pbw.layout[pbw.selected.y][pbw.selected.x]
            assert.are.equal("header:1", selected._zen_focus_id)

            env.focus = false
            env.native_layouts = {}
            plugin.config.page_browser.last_tab = "toc"
            local resumed = open()
            assert.are.equal("toc", resumed._zen_active_tab)
            assert.are.equal(1, #env.native_layouts)
            assert.are.equal("toc", env.panel_builds[#env.panel_builds].tab)
            assert.are.equal(5, resumed._zen_tab_bar.selected)

            local targeted = open{ tab = "bookmarks" }
            assert.are.equal("bookmarks", targeted._zen_active_tab)
        end)

        it("builds the status row header when the status bar feature has items", function()
            plugin.config.features.status_bar = true
            plugin.config.status_bar = { show_bottom_border = true }
            ZenSpec.replace("common/ui/status_bar_registry", { hasItems = function() return true end })
            local built
            ZenSpec.replace("common/core/shared_state", { get = function(_plugin, key)
                if key == "buildStatusRow" then
                    return function(width, opts)
                        built = { width = width, opts = opts }
                        return { kind = "status", getSize = function() return { w = width, h = 18 } end }
                    end
                end
                return function() return {} end
            end })
            local pbw = open()
            assert.same({ 600, 18, true }, { built.width, built.opts.row_height, built.opts.show_bottom_border })
            assert.are.equal(6, pbw._zen_header_top_inset)
            assert.are.equal(28, pbw._zen_header_offset)
            assert.are.equal(92, pbw.title_bar_h)
            assert.are.equal(pbw, env.clock_bound)
            assert.is_true(pbw._zen_status_clock_bound)
            assert.are.equal(pbw._zen_status_row, pbw._zen_header[2])
        end)
    end)

    describe("updateLayout on the browser tab", function()
        it("sizes the native layout around the panel and restores the borrowed settings", function()
            local pbw, ui = open{ doc_settings = { page_browser_nb_cols = 4 } }
            local first = env.native_layouts[1]
            assert.same({ 67, 3, 3 }, { first.span, first.cols, first.rows })
            assert.are.equal(4, ui.doc_settings:readSetting("page_browser_nb_cols"))
            assert.is_nil(ui.doc_settings:readSetting("page_browser_nb_rows"))
            assert.are.equal(30, pbw.span_height)

            -- Every full layout forces the mode's grid again.
            env.native_layouts = {}
            pbw:updateLayout()
            assert.same({ 67, 3 }, { env.native_layouts[1].span, env.native_layouts[1].cols })
            assert.are.equal(4, ui.doc_settings:readSetting("page_browser_nb_cols"))

            -- A deeper TOC grows the factor; statistics drop the page-strip ratio to 1.
            ui.doc_settings:saveSetting("page_browser_toc_depth", 2)
            env.native_layouts = {}
            pbw:updateLayout()
            assert.are.equal(41, env.native_layouts[1].span)
            ui.statistics = { isEnabled = function() return true end }
            pbw:updateLayout()
            assert.are.equal(33, env.native_layouts[2].span)
            ui.handmade = { isHandmadeTocEnabled = function() return true end }
            ui.doc_settings:saveSetting("page_browser_toc_depth_handmade_toc", 0)
            pbw:updateLayout()
            assert.are.equal(67, env.native_layouts[3].span)
        end)

        it("drops native page numbers and caches the scrub regions", function()
            local pbw = open()
            for idx = 1, pbw.nb_grid_items do assert.is_false(pbw.grid[idx].show_pagenum) end
            assert.are.equal(0, count(pbw.grid, function(item) return item.is_page_num_widget end))
            assert.are.equal(18, #pbw.grid)
            assert.same({ 0, 91, 600, 501 }, { pbw._zen_grid_dimen.x, pbw._zen_grid_dimen.y,
                pbw._zen_grid_dimen.w, pbw._zen_grid_dimen.h })
            assert.same({ 0, 91, 600, 709 }, { pbw._zen_scrub_dimen.x, pbw._zen_scrub_dimen.y,
                pbw._zen_scrub_dimen.w, pbw._zen_scrub_dimen.h })
        end)

        it("builds the slider, labels, buttons and their tap zones", function()
            local pbw = open()
            local slider = pbw._zen_slider
            assert.same({ 386, 5, 1, 20, false }, { slider.width, slider.value, slider.value_min,
                slider.value_max, slider.is_rtl })
            assert.are.equal("Chapter@5", pbw._zen_chap_label.text)
            assert.are.equal(360, pbw._zen_chap_label.max_width)
            assert.are.equal("5/20 25%", pbw._zen_progress_label.text)
            assert.are.equal(124, pbw._zen_panel_h)
            local function rect(g) return { g.x, g.y, g.w, g.h } end
            assert.same({ 45, 684, 54, 54 }, rect(pbw._zen_layout_zone))
            assert.same({ 45, 738, 54, 54 }, rect(pbw._zen_btn_skip_left_zone))
            assert.same({ 501, 738, 54, 54 }, rect(pbw._zen_btn_skip_right_zone))
            assert.same({ 501, 684, 54, 54 }, rect(pbw._zen_search_zone))
            assert.same({ 120, 684, 360, 54 }, rect(pbw._zen_chapter_zone))
            assert.same({ 120, 711, 360, 20 }, rect(pbw._zen_progress_zone))
            assert.same({ "/icons/grid", "/stock/chevron.left", "/stock/chevron.right", "/icons/quick_search" }, {
                pbw._zen_layout_button.file, pbw._zen_btn_skip_left.file, pbw._zen_btn_skip_right.file,
                pbw._zen_search_button.file })
            assert.same({ 45, 8 }, pbw._zen_layout_button.overlap_offset)
            assert.same({ 501, 62 }, pbw._zen_btn_skip_right.overlap_offset)

            local panel = pbw._zen_row_panel
            assert.same({ "frame", 600, 124 }, { panel.kind, panel.width, panel.height })
            assert.same({ 0, 676 }, panel.overlap_offset)
            local contents = panel[1]
            assert.are.equal(false, contents.allow_mirroring)
            assert.are.equal(pbw._zen_preview_divider, contents[1])
            assert.same({ 0, 0 }, contents[1].overlap_offset)
            assert.are.equal(pbw._zen_chap_label, contents[2][1])
            assert.are.equal(pbw._zen_progress_label, contents[3][1])
            assert.are.equal(pbw._zen_layout_button, contents[4])
            assert.are.equal(pbw._zen_search_button, contents[7])
            assert.same({ "center", 62 }, { contents[8].kind, contents[8].overlap_offset[2] })
            assert.are.equal(slider, contents[8][1])
            assert.are.equal(8, #contents)

            local root = pbw[1]
            assert.same({ "frame", 600, 800 }, { root.kind, root.width, root.height })
            local overlap = root[1]
            assert.are.equal("overlap", overlap.kind)
            assert.are.equal(pbw._zen_header, overlap[1][1])
            assert.same({ "vspan", 12 }, { overlap[1][2].kind, overlap[1][2].width })
            assert.are.equal(pbw.grid, overlap[1][3])
            assert.are.equal(panel, overlap[2])
            assert.are.equal(pbw._zen_header_divider, overlap[3])
            assert.are.equal(76, pbw._zen_header_divider.overlap_offset[2])
            -- No tab bar during the native init pass, so its divider is omitted then.
            assert.are.equal(pbw.title_bar, pbw._zen_header[#pbw._zen_header - 1])
        end)

        it("omits the slider for a one-page book and reserves room for page actions", function()
            local single = open{ pages = 1, current = 1 }
            assert.is_nil(single._zen_slider)
            assert.are.equal(7, #single._zen_row_panel[1])

            local acted = 0
            env.actions = { { callback = function() acted = acted + 1 end } }
            env.native_layouts = {}
            local pbw = open()
            assert.are.equal(164, pbw._zen_panel_h)
            assert.are.equal(87, env.native_layouts[1].span)
            assert.are.equal("page_actions", pbw._zen_page_actions.kind)
            assert.same({ 0, 0 }, pbw._zen_page_actions.overlap_offset)
            assert.are.equal(pbw._zen_page_actions, pbw._zen_row_panel[1][2])
            assert.same({ 0, 40 }, pbw._zen_row_panel[1][1].overlap_offset)
            assert.are.equal(684, pbw._zen_layout_zone.y)
            assert.are.equal(48, pbw._zen_layout_button.overlap_offset[2])
            assert.are.equal(PBW.onTap(pbw, nil, { pos = point(10, 650) }), true)
            assert.are.equal(1, acted)
        end)

        it("switches layouts from the layout menu and persists the choice", function()
            local pbw = open()
            pbw._zen_layout_button.callback()
            local menu = env.shown[#env.shown]
            assert.are.equal("anchored_menu", menu.kind)
            assert.are.equal(pbw._zen_layout_button.dimen, menu.anchor)
            assert.same({ "Single page", "Carousel", "Grid ✓" },
                { menu.buttons[1][1].text, menu.buttons[2][1].text, menu.buttons[3][1].text })
            assert.same({ "/icons/grid_slide", "/icons/coverflow", "/icons/grid" },
                { menu.buttons[1][1].icon, menu.buttons[2][1].icon, menu.buttons[3][1].icon })
            assert.are.equal("left", menu.buttons[1][1].align)
            env.native_layouts = {}
            menu.buttons[2][1].callback()
            assert.are.equal(menu, env.closed[#env.closed])
            assert.are.equal("carousel", env.layout)
            assert.are.equal("carousel", pbw._zen_layout_mode)
            assert.are.equal(1, #env.native_layouts)
            assert.same({ pbw, "ui" }, { env.dirty[#env.dirty].widget, env.dirty[#env.dirty].mode })
            -- Carousel slider spans the centred item.
            assert.are.equal(380, pbw._zen_slider.width)
            pbw._zen_switch_single()
            assert.are.equal("single", env.layout)
        end)

        it("wires search, chevrons and chapter skips", function()
            local pbw, ui = open()
            pbw._zen_search_button.callback()
            assert.are.equal(pbw, ui.search._zen_page_browser)
            assert.are.equal("ShowFulltextSearchInput", env.events[#env.events].name)
            pbw._zen_btn_skip_left.callback()
            pbw._zen_btn_skip_right.callback()
            assert.same({ "up", "down" }, env.native_scrolls)
            local updates = #env.native_updates
            pbw._zen_btn_skip_left.hold_callback()
            assert.are.equal(4, pbw.focus_page)
            pbw._zen_btn_skip_right.hold_callback()
            assert.are.equal(8, pbw.focus_page)
            pbw._zen_skip_next()
            assert.are.equal(15, pbw.focus_page)
            pbw._zen_skip_next()
            assert.are.equal(15, pbw.focus_page)
            pbw._zen_skip_prev()
            assert.are.equal(8, pbw.focus_page)
            assert.are.equal(updates + 4, #env.native_updates)

            env.mirrored = true
            pbw.content_mirrored = true
            pbw._zen_btn_skip_left.callback()
            pbw._zen_btn_skip_right.callback()
            assert.same({ "up", "down", "down", "up" }, env.native_scrolls)
            pbw._zen_btn_skip_left.hold_callback()
            assert.are.equal(15, pbw.focus_page)
        end)

        it("scrubs with direct paints while dragging and settles after release", function()
            local pbw = open()
            local slider = pbw._zen_slider
            local deferred, clear, trailing = pbw._zen_deferred_update, pbw._zen_post_scrub_clear,
                pbw._zen_scrub_dirty_func
            env.scheduled, env.unscheduled, env.dirty, env.painted = {}, {}, {}, {}
            slider._dragging = true
            slider.on_change(7)
            assert.are.equal(7, pbw.focus_page)
            assert.is_true(pbw._zen_scrubbing)
            assert.is_true(pbw._zen_placeholders_painted)
            assert.same({ 0.25, deferred }, { env.scheduled[1].delay, env.scheduled[1].fn })
            assert.same({ clear, deferred, trailing }, env.unscheduled)
            -- First frame erases every cell and draws its border, then a badge per page.
            assert.are.equal(9, #env.screen_bb.borders)
            assert.are.equal(9 * 26, #env.screen_bb.rects)
            assert.are.equal("7", env.painted[1].text)
            assert.are.equal("15", env.painted[9].text)
            assert.same({ "fast", 91 }, { env.dirty[1].mode, env.dirty[1].region.y })
            assert.is_nil(env.dirty[1].widget)

            -- Within the paint interval the next frame is deferred to the trailing paint.
            env.clock = env.clock + 50000
            slider.on_change(8)
            assert.same({ 0.1, trailing }, { env.scheduled[3].delay, env.scheduled[3].fn })
            assert.are.equal(9, #env.screen_bb.borders)
            trailing()
            assert.are.equal(9, #env.screen_bb.borders)
            assert.are.equal("8", env.painted[10].text)

            -- Releasing re-renders and holds tile refreshes until the clear.
            local updates = #env.native_updates
            slider._dragging = false
            slider.on_change(9)
            assert.is_false(pbw._zen_scrubbing)
            assert.is_true(pbw._zen_post_scrub)
            assert.are.equal(updates + 1, #env.native_updates)
            assert.same({ 0.4, clear }, { env.scheduled[#env.scheduled].delay, env.scheduled[#env.scheduled].fn })
            clear()
            assert.is_false(pbw._zen_post_scrub)
            assert.same({ pbw, "ui", pbw._zen_scrub_dimen }, { env.dirty[#env.dirty].widget,
                env.dirty[#env.dirty].mode, env.dirty[#env.dirty].region })
            pbw._zen_scrubbing = true
            deferred()
            assert.is_false(pbw._zen_scrubbing)
            assert.is_true(pbw._zen_post_scrub)
            -- No change, no work.
            local scheduled = #env.scheduled
            slider.on_change(9)
            assert.are.equal(scheduled, #env.scheduled)
        end)

        it("gives a coloured slider its own drag refresh", function()
            local pbw = open()
            env.accent = true
            env.dirty = {}
            pbw._zen_slider.dimen = Geom:new{ x = 107, y = 738, w = 386, h = 54 }
            pbw._zen_slider.paintTo = function() end
            pbw._zen_slider._dragging = true
            pbw._zen_slider.on_change(6)
            assert.are.equal(1, env.drag_refreshes)
            assert.same({ "fast", 91, 646 }, { env.dirty[1].mode, env.dirty[1].region.y, env.dirty[1].region.h })
            -- The direct paint also redraws the chapter zone.
            assert.are.equal("Chapter@6", env.painted[#env.painted - 1].text)
            assert.are.equal("6/20 30%", env.painted[#env.painted].text)
        end)
    end)

    describe("updateLayout on other tabs", function()
        it("builds a content panel without a native layout and jumps on pick", function()
            local pbw = open()
            env.native_layouts, env.cancels = {}, {}
            pbw:_zenSelectTab("toc")
            assert.are.equal(0, #env.native_layouts)
            assert.same({ "batch" }, env.cancels)
            local picked = env.panel_builds[#env.panel_builds]
            assert.same({ pbw, "toc", 600, 704 }, { picked.pbw, picked.tab, picked.w, picked.h })
            assert.are.equal("content_panel", pbw._zen_content_panel.kind)
            assert.is_nil(pbw._zen_row_panel)
            assert.is_nil(pbw._zen_slider)
            local root = pbw[1]
            assert.same({ "frame", "vgroup" }, { root.kind, root[1].kind })
            assert.are.equal(pbw._zen_header, root[1][1])
            assert.are.equal(pbw._zen_content_panel, root[1][2])
            assert.are.equal(16, root[1][3].width)
            assert.are.equal("ui", env.dirty[#env.dirty].mode)

            picked.on_pick(12)
            assert.same({ true }, env.native_closes[1])
            assert.are.equal(1, env.stacked)
            assert.same({ "GotoPage", 12 }, { env.events[1].name, env.events[1].args[1] })
            picked.on_pick(3, { _zen_bookmark = true, page = 3, pos0 = "p0" })
            assert.same({ 3, "p0" }, env.bookmark_goto)

            local panel = pbw._zen_content_panel
            pbw:_zenSelectTab("highlights")
            assert.is_true(panel.freed)
            pbw:_zenSelectTab("browser")
            assert.are.equal("flashui", env.dirty[#env.dirty].mode)
            assert.is_nil(pbw._zen_content_panel)
            assert.are.equal(1, #env.native_layouts)
            assert.is_not_nil(pbw._zen_slider)
        end)

        it("builds the reader controls panel for the Aa tab", function()
            local pbw = open()
            env.native_layouts = {}
            pbw:_zenSelectTab("aa")
            assert.are.equal("single", pbw._zen_layout_mode)
            assert.same({ 1, 1, 118 }, { env.native_layouts[1].cols, env.native_layouts[1].rows,
                env.native_layouts[1].span })
            assert.are.equal("xp:5", pbw._zen_preview_xpointer)
            local spec = env.controls_panels[#env.controls_panels]
            assert.same({ 600, 226, 16 }, { spec.width, spec.height, spec.padding_bottom })
            assert.are.equal(pbw, spec.show_parent)
            local panel = pbw._zen_row_panel
            assert.same({ 0, 574 }, panel.overlap_offset)
            assert.are.equal(226, pbw._zen_panel_h)
            assert.is_nil(pbw._zen_slider)
            assert.same({ section = "font" }, pbw._zen_controls_state)
            local overlap = pbw[1][1]
            assert.are.equal(pbw.grid, overlap[1][3])
            assert.are.equal(panel, overlap[2])
            assert.are.equal(pbw._zen_preview_divider, overlap[3])
            assert.are.equal(574, overlap[3].overlap_offset[2])
            assert.are.equal(pbw._zen_header_divider, overlap[4])
            -- The panel's state is carried into the next layout.
            pbw:updateLayout()
            assert.are.equal(panel._reader_controls_state, env.controls_panels[#env.controls_panels].state)
            assert.is_true(panel.freed)
            spec = env.controls_panels[#env.controls_panels]
            spec.close_callback()
            assert.are.equal(1, #env.native_closes)
        end)

        it("shows a full-page preview on the Aa tab when enabled", function()
            plugin.config.page_browser.font_full_page = true
            local pbw = open()
            env.cancels = {}
            pbw:_zenSelectTab("aa")
            assert.is_true(PBW._zenIsFullPage(pbw))
            local preview = pbw._zen_full_page_preview
            assert.same({ "preview", 600, 800, 92, 226, 5 }, { preview.kind, preview.width, preview.height,
                preview.top, preview.bottom, preview.page })
            assert.same({ "batch" }, env.cancels)
            local overlap = pbw[1][1]
            assert.are.equal(preview, overlap[1])
            assert.same({ "frame", 92 }, { overlap[2].kind, overlap[2].height })
            assert.are.equal(pbw._zen_header, overlap[2][1][1])
            assert.same({ "frame", 226, 574 }, { overlap[3].kind, overlap[3].height, overlap[3].overlap_offset[2] })
            assert.are.equal(pbw._zen_row_panel, overlap[3][1])
            assert.are.equal(pbw._zen_preview_divider, overlap[4])
            assert.are.equal(pbw._zen_header_divider, overlap[5])
            -- Rebuilding frees the old preview; tapping it opens the page.
            pbw:updateLayout()
            assert.is_true(preview.freed)
            env.native_closes = {}
            pbw._zen_full_page_preview.callback()
            assert.same({ true }, env.native_closes[1])
            assert.same({ "GotoPage", 5 }, { env.events[#env.events].name, env.events[#env.events].args[1] })
            -- update() only moves the preview.
            local updates = #env.native_updates
            pbw.focus_page = 9
            pbw:update()
            assert.are.equal(9, pbw._zen_full_page_preview.page)
            assert.are.equal(updates, #env.native_updates)
        end)

        it("toggles full page from the more menu on the Aa tab", function()
            local pbw = open()
            pbw:_zenSelectTab("aa")
            pbw._zen_more_button.callback()
            local menu = env.shown[#env.shown]
            assert.are.equal("Show full page", menu.buttons[1][1].text)
            assert.are.equal("Reader controls", menu.buttons[2][1].text)
            menu.buttons[1][1].callback()
            assert.is_true(plugin.config.page_browser.font_full_page)
            assert.are.equal(1, plugin.saves)
            assert.is_not_nil(pbw._zen_full_page_preview)

            pbw:_zenSelectTab("browser")
            pbw._zen_more_button.callback()
            menu = env.shown[#env.shown]
            assert.same({ "Reader controls", "Settings" }, { menu.buttons[1][1].text, menu.buttons[2][1].text })
            assert.are.equal("/glyph/gear", menu.buttons[2][1].icon)
            local opened
            ZenSpec.replace("modules/settings/page", { show = function(owner, opts) opened = { owner, opts } end })
            env.ticks = {}
            menu.buttons[2][1].callback()
            assert.are.equal(menu, env.closed[#env.closed])
            assert.same({}, env.native_closes[#env.native_closes])
            assert.is_nil(opened)
            env.ticks[1]()
            assert.are.equal(plugin, opened[1])
            assert.are.same({ "Reader", "Navigation", "Page Browser" },
                { opened[2].path[1].value, opened[2].path[2].value, opened[2].path[3].value })
        end)
    end)

    describe("update and paint", function()
        it("seeds and clamps the focus page and refreshes labels", function()
            local pbw = open{ current = 19 }
            assert.are.equal(19, pbw.focus_page)
            pbw.focus_page = nil
            pbw.focus_page_shift = 0
            pbw:update()
            assert.are.equal(12, pbw.focus_page)
            assert.are.equal(12, pbw._zen_slider.value)
            assert.are.equal("Chapter@12", pbw._zen_chap_label.text)
            assert.are.equal("12/20 60%", pbw._zen_progress_label.text)
            for idx = 1, pbw.nb_grid_items do assert.is_false(pbw.grid[idx].show_pagenum) end
        end)

        it("maps thumbnails to linear pages while fragments are hidden", function()
            local requested = {}
            local ui = make_ui()
            ui.document.hasHiddenFlows = function() return true end
            ui.document.getPageFlow = function(_self, page) return page % 2 == 0 and 1 or 0 end
            local function get_thumbnail(_self, page) requested[#requested + 1] = page end
            ui.thumbnail.getPageThumbnail = get_thumbnail
            local pbw = PBW:new{ ui = ui }
            assert.are.equal(10, pbw.nb_pages)
            assert.are.equal(3, pbw.cur_page)
            assert.are.equal(20, pbw._zen_raw_nb_pages)
            assert.are.equal(5, requested[#requested])
            assert.is_false(env.native_updates[#env.native_updates].has_hidden_flows)
            assert.is_nil(pbw.has_hidden_flows)
            assert.are.equal(get_thumbnail, ui.thumbnail.getPageThumbnail)
            assert.are.equal("Chapter@5", pbw._zen_chap_label.text)
            assert.are.equal("5/19 30%", pbw._zen_progress_label.text)
            pbw:preloadThumbnail(4)
            assert.are.equal(7, requested[#requested])
            assert.are.equal(0, #env.preloads)
            assert.are.equal(5, PBW._zenFocusedDocumentPage(pbw))
        end)

        it("preloads carousel neighbours and centres the carousel grid", function()
            env.layout = "carousel"
            local pbw = open()
            assert.are.equal(1, pbw.focus_page_shift)
            assert.are.equal(400, pbw.grid_item_width)
            assert.are.equal(488, pbw.grid_item_height)
            assert.same({ -312, 100, 512 }, { pbw.grid[1].overlap_offset[1], pbw.grid[2].overlap_offset[1],
                pbw.grid[3].overlap_offset[1] })
            assert.same({ 3, 7 }, { env.preloads[#env.preloads - 1].page, env.preloads[#env.preloads].page })
            _G.G_reader_settings:saveSetting("page_browser_preload_thumbnails", true)
            env.preloads = {}
            pbw:update()
            assert.are.equal(0, #env.preloads)
            assert.are.equal(380, pbw._zen_slider.width)
        end)

        it("paints page badges and pins over the grid only", function()
            local pbw = open()
            local bb = recording_bb()
            env.painted = {}
            pbw:paintTo(bb, 0, 0)
            assert.are.equal(pbw, env.input_paints[#env.input_paints])
            assert.are.equal(9, #env.painted)
            assert.same({ "5", "6", "13" }, { env.painted[1].text, env.painted[2].text, env.painted[9].text })
            assert.same({ 5, 6 }, { env.pins_painted[1], env.pins_painted[2] })
            assert.are.equal(9, #env.pins_painted)
            assert.are.equal(9 * 24, #bb.rects)
            pbw._zen_scrubbing = true
            env.pins_painted = {}
            pbw:paintTo(recording_bb(), 0, 0)
            assert.are.equal(0, #env.pins_painted)
            env.painted = {}
            pbw:_zenSelectTab("toc")
            pbw:paintTo(recording_bb(), 0, 0)
            assert.are.equal(0, #env.painted)
        end)

        it("suppresses tile refreshes while scrubbing", function()
            local pbw = open()
            env.tiles = {}
            pbw:showTile(1, 5, { bb = { getWidth = function() return 50 end, getHeight = function() return 70 end } }, true)
            assert.same({ w = 50, h = 70 }, pbw._zen_tile_size)
            assert.is_true(env.tiles[1].refresh)
            pbw._zen_post_scrub = true
            pbw:showTile(2, 6, nil, true)
            assert.is_false(env.tiles[2].refresh)
        end)
    end)

    describe("gestures", function()
        it("routes taps to slider, zones, progress text and the native grid", function()
            local pbw = open()
            env.slider_claims = true
            assert.is_true(pbw:onTap(nil, { pos = point(300, 300) }))
            assert.are.equal(0, env.native_taps)
            env.slider_claims = false
            assert.is_true(pbw:onTap(nil, { pos = point(60, 750) }))
            assert.is_true(pbw:onTap(nil, { pos = point(510, 750) }))
            assert.same({ "up", "down" }, env.native_scrolls)
            assert.is_true(pbw:onTap(nil, { pos = point(510, 700) }))
            assert.are.equal("ShowFulltextSearchInput", env.events[#env.events].name)
            assert.is_true(pbw:onTap(nil, { pos = point(300, 720) }))
            assert.are.equal("Go to page", env.dialog.title)
            assert.are.equal("1 - 20", env.dialog.input_hint)
            env.typed = "11"
            env.dialog.button_callback(env.shown[#env.shown])
            assert.are.equal(11, pbw.focus_page)
            assert.is_true(pbw:onTap(nil, { pos = point(300, 790) }))
            assert.are.equal("native tap", pbw:onTap(nil, { pos = point(300, 300) }))
            assert.are.equal(1, env.native_taps)
            -- Tab bar cells take taps first.
            local tapped
            pbw._zen_tab_bar.cells[3].dimen = Geom:new{ x = 0, y = 0, w = 50, h = 50 }
            pbw._zen_tab_bar.cells[3].callback = function() tapped = true end
            assert.is_true(pbw:onTap(nil, { pos = point(10, 10) }))
            assert.is_true(tapped)
        end)

        it("pans, releases and swipes through the slider or pages", function()
            local pbw = open()
            env.slider_claims = true
            pbw._zen_slider_locked = false
            assert.is_true(pbw:onPan(nil, {}))
            pbw._zen_scrubbing = true
            local updates = #env.native_updates
            assert.is_true(pbw:onPanRelease(nil, { pos = point(300, 760) }))
            assert.is_false(pbw._zen_scrubbing)
            assert.is_true(pbw._zen_post_scrub)
            assert.are.equal(updates + 1, #env.native_updates)
            assert.is_true(pbw:onSwipe(nil, { direction = "west", pos = point(300, 760) }))
            assert.is_false(pbw._zen_scrubbing)
            assert.are.equal(updates + 2, #env.native_updates)

            env.slider_claims = false
            assert.is_true(pbw:onSwipe(nil, { direction = "west", pos = point(300, 300) }))
            assert.is_true(pbw:onSwipe(nil, { direction = "east", pos = point(300, 300) }))
            assert.same({ "down", "up" }, env.native_scrolls)
            pbw.content_mirrored = true
            pbw:onSwipe(nil, { direction = "west", pos = point(300, 300) })
            assert.are.equal("up", env.native_scrolls[3])
            assert.is_true(pbw:onSwipe(nil, { direction = "north", pos = point(300, 300) }))
            assert.are.equal(3, #env.native_scrolls)

            pbw._zen_scrubbing = true
            assert.is_true(pbw:onMultiSwipe(nil, {}))
            assert.is_true(pbw._zen_slider.multi)
            assert.is_false(pbw._zen_scrubbing)
            assert.is_true(pbw:onPinch())
            assert.is_true(pbw:onSpread())
        end)

        it("skips chapters on chevron holds and suppresses other panel holds", function()
            local pbw = open()
            assert.is_true(pbw:onHold(nil, { pos = point(60, 750) }))
            assert.are.equal(4, pbw.focus_page)
            assert.is_true(pbw:onHold(nil, { pos = point(510, 750) }))
            assert.are.equal(8, pbw.focus_page)
            assert.is_true(pbw:onHold(nil, { pos = point(300, 700) }))
            assert.are.equal(0, env.native_holds)
            assert.are.equal("native hold", pbw:onHold(nil, { pos = point(300, 300) }))
            pbw:_zenSelectTab("toc")
            assert.is_true(pbw:onHold(nil, { pos = point(300, 300) }))
            assert.are.equal(1, env.native_holds)
        end)

        it("moves key focus through header, pages and footer and opens the page", function()
            env.focus = true
            local pbw = open()
            local function focused() return pbw.layout[pbw.selected.y][pbw.selected.x]._zen_focus_id end
            assert.are.equal(5, #pbw.layout)
            assert.same({ 7, 3, 3, 3, 4 }, { #pbw.layout[1], #pbw.layout[2], #pbw.layout[3], #pbw.layout[4],
                #pbw.layout[5] })
            local function key(name) return { match = function(_self, seq) return seq[1] == name end } end
            assert.is_true(pbw:onKeyPress(key("Down")))
            assert.are.equal("page:1", focused())
            assert.are.equal("Focus", pbw.grid[pbw.nb_grid_items + 1].focus_event)
            pbw:onFocusMove({ 1, 0 })
            assert.are.equal("page:2", focused())
            -- A layout rebuild keeps the focused id.
            pbw:updateLayout()
            assert.are.equal("page:2", focused())
            for _i = 1, 3 do pbw:onFocusMove({ 0, 1 }) end
            assert.are.equal("footer:next", focused())
            pbw:onFocusMove({ 0, -1 })
            pbw:onFocusMove({ 0, -1 })
            assert.are.equal("page:5", focused())
            assert.is_true(pbw:onKeyPress(key("Press")))
            assert.same({ true }, env.native_closes[1])
            assert.same({ "GotoPage", 9 }, { env.events[#env.events].name, env.events[#env.events].args[1] })
            assert.are.equal("native", pbw:handleEvent({ handler = "onShow", args = {} }))
            -- Holds and swipes go straight to the widget's own handler.
            local scrolls = #env.native_scrolls
            pbw:handleEvent({ handler = "onSwipe", args = { n = 2, nil, { direction = "west", pos = point(300, 300) } } })
            assert.are.equal(scrolls + 1, #env.native_scrolls)
            assert.same({ "onShow" }, env.native_events)
        end)

        it("swallows the opening Menu key until it is released", function()
            local pbw = open()
            pbw._zen_ignore_opening_menu_key = true
            assert.is_true(pbw:onKeyRepeat({ menu = true, match = function() return false end }))
            assert.is_true(pbw:onKeyRelease({ menu = true }))
            assert.is_nil(pbw._zen_ignore_opening_menu_key)
        end)
    end)

    describe("mirror and close", function()
        it("lays out under the owned mirror while an overlay suspends it", function()
            local pbw = open{ rtl = true }
            assert.is_true(pbw._zen_ui_mirror_owned)
            assert.is_true(env.native_layouts[1].mirrored)
            local manager = require("ui/uimanager")
            manager:show({ name = "overlay" })
            assert.is_false(env.mirrored)
            env.native_layouts, env.native_updates, env.bidi = {}, {}, {}
            pbw:updateLayout()
            assert.is_true(env.native_layouts[1].mirrored)
            assert.is_true(env.native_updates[1].mirrored)
            assert.is_false(env.mirrored)
            -- update() nests inside the native updateLayout, so the swap nests too.
            assert.same({ "invert", "invert", "reset", "reset" }, env.bidi)
            -- The badge paintTo replaced the mirror-restoring one.
            manager._window_stack = { { widget = pbw } }
            pbw:paintTo(recording_bb(), 0, 0)
            assert.is_false(env.mirrored)
            -- Closing the overlay restores the mirror on the next tick.
            manager:close({ name = "overlay" })
            assert.are.equal(1, #env.ticks)
            env.ticks[1]()
            assert.is_true(env.mirrored)
            assert.same({ pbw, "ui" }, { env.dirty[#env.dirty].widget, env.dirty[#env.dirty].mode })
            -- The touch menu drops the mirror before it builds.
            require("ui/widget/touchmenu").init({})
            assert.is_false(env.mirrored)
            assert.are.equal(1, env.touchmenu_inits)
        end)

        it("saves resume state and last tab, cancels work and resets an owned mirror", function()
            local pbw, ui = open{ rtl = true }
            pbw:_zenSelectTab("aa")
            local cancelled = 0
            pbw._zen_row_panel._zen_panel_refs = { sliders = { { cancel = function() cancelled = cancelled + 1 end } } }
            pbw._zen_controls_state = { section = "font", page = 2, callback = function() end }
            ui.search._zen_page_browser = pbw
            env.unscheduled, env.bidi = {}, {}
            assert.are.equal("closed", pbw:onClose(true))
            assert.same({ section = "font", page = 2 }, ui._zen_page_browser_resume.controls_state)
            assert.are.equal("aa", ui._zen_page_browser_resume.active_tab)
            assert.are.equal("aa", plugin.config.page_browser.last_tab)
            assert.are.equal(1, plugin.saves)
            assert.is_true(pbw._zen_closed)
            assert.is_nil(ui.search._zen_page_browser)
            assert.are.equal(1, cancelled)
            assert.are.equal(3, #env.unscheduled)
            assert.same({ "reset" }, env.bidi)
            assert.are.equal(1, #env.native_closes)
            -- A reopen within the TTL resumes the tab and controls state.
            local reopened = PBW:new{ ui = ui }
            assert.are.equal("aa", reopened._zen_active_tab)
            assert.are.equal(2, reopened._zen_controls_state.page)
            assert.is_nil(ui._zen_page_browser_resume)
            -- A second close of the same browser saves nothing.
            pbw:onClose()
            assert.are.equal(1, plugin.saves)
        end)

        it("refreshes the preview after a settings change", function()
            local pbw, ui = open()
            pbw:_zenSelectTab("aa")
            env.cache_resets = {}
            local updates = #env.native_updates
            pbw:_zenRefreshPreview()
            assert.same({ ui.thumbnail }, env.cache_resets)
            assert.are.equal(1, env.editable)
            assert.are.equal(updates + 1, #env.native_updates)
            assert.are.equal(5, pbw.focus_page)
            pbw:onClose()
            pbw:_zenRefreshPreview()
            assert.are.equal(1, env.editable)
        end)
    end)
end)
