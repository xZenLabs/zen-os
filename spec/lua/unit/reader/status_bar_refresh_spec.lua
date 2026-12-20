-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

local Blitbuffer = require("ffi/blitbuffer")

describe("reader top status bar refresh", function()
    local ReaderUI
    local ReaderDogear
    local ReaderFooter
    local ReaderTypeset
    local ReaderView
    local CreDocument
    local UIManager
    local saved_modules
    local saved_plugin
    local saved_settings
    local scheduled
    local unscheduled
    local paint_rects
    local dirty_calls
    local paint_order
    local startup_reader
    local disabled_reader
    local NetworkMgr
    local bluetooth_enabled
    local clock_text
    local battery_capacity
    local color_kindle

    local dependencies = {
        "apps/reader/modules/readerview",
        "apps/reader/modules/readerdogear",
        "apps/reader/modules/readerfooter",
        "apps/reader/modules/readertypeset",
        "apps/reader/readerui",
        "modules/interface/bluetooth/bluetooth",
        "common/ui/icons/inline_icon_map",
        "common/ui/color_text_widget",
        "modules/reader/widgets/color_icon_widget",
        "common/ui/battery_icon",
        "common/core/plugin_root",
        "common/reader/status_bar",
        "common/reader/themes",
        "common/core/utils", "common/ui/icons/icon_utils", "common/ui/badges",
        "common/core/zen_logger",
        "datetime",
        "device",
        "document/credocument",
        "ffi/blitbuffer",
        "gettext",
        "ui/bidi",
        "ui/font",
        "ui/geometry",
        "ui/network/manager",
        "common/device/wifi_state",
        "ui/size",
        "ui/uimanager",
        "ui/widget/container/centercontainer",
        "ui/widget/container/leftcontainer",
        "ui/widget/container/rightcontainer",
        "ui/widget/horizontalgroup",
        "ui/widget/horizontalspan",
        "ui/widget/linewidget",
        "ui/widget/textwidget",
        "ui/widget/verticalgroup",
        "ui/widget/verticalspan",
        "modules/reader/status_bar",
        "modules/reader/references/api",
    }

    local function geometry_class()
        return {
            new = function(_self, values) return values end,
        }
    end

    local function replace(name, module)
        ZenSpec.replace(name, module)
    end

    -- Layout containers keep their values; every group is 10x18 and paints as "header".
    local function stub_layout_widgets()
        for _i, name in ipairs({
            "ui/widget/container/centercontainer",
            "ui/widget/container/leftcontainer",
            "ui/widget/container/rightcontainer",
            "ui/widget/horizontalspan",
            "ui/widget/verticalgroup",
            "ui/widget/verticalspan",
        }) do
            package.loaded[name].new = function(_self, values) return values or {} end
        end
        package.loaded["ui/widget/horizontalgroup"].new = function(_self, values)
            values = values or {}
            values.getSize = function() return { w = 10, h = 18 } end
            values.paintTo = function() paint_order[#paint_order + 1] = "header" end
            return values
        end
    end

    local function reset_paint_log()
        paint_rects = {}
        dirty_calls = {}
        paint_order = {}
    end

    before_each(function()
        ZenSpec.stub(_G, { G_reader_settings = ZenSpec.memorySettings() }) -- writes stay in this test
        saved_modules = {}
        for _i, name in ipairs(dependencies) do
            saved_modules[name] = package.loaded[name] or false
        end
        saved_plugin = rawget(_G, "ZEN_SPEC_PLUGIN")
        saved_settings = G_reader_settings
        scheduled = {}
        unscheduled = {}
        color_kindle = false
        clock_text = "12:34"
        battery_capacity = 73
        reset_paint_log()

        local screen_bb = {
            viewport = function(_self, x, y, w, h)
                assert.is_true(w > 0 and h > 0)
                return { free = function() end }
            end,
            paintRect = function(_self, x, y, w, h, color)
                paint_rects[#paint_rects + 1] = { x = x, y = y, w = w, h = h, color = color }
                paint_order[#paint_order + 1] = "clear"
            end,
        }
        screen_bb.paintRectRGB32 = function(self, ...)
            self:paintRect(...)
            paint_rects[#paint_rects].rgb = true
        end
        screen_bb.blitFrom = function(_self, source, x, y, sx, sy, w, h)
            paint_rects[#paint_rects + 1] = {
                source = source, x = x, y = y, sx = sx, sy = sy, w = w, h = h,
            }
            paint_order[#paint_order + 1] = "restore"
        end
        local screen = {
            bb = screen_bb,
            getWidth = function() return 600 end,
            scaleBySize = function(_self, value) return value end,
        }

        UIManager = {
            _window_stack = {},
            getTopmostVisibleWidget = function(self)
                for index = #self._window_stack, 1, -1 do
                    local widget = self._window_stack[index].widget
                    if not widget.invisible then return widget end
                end
            end,
            scheduleIn = function(_self, delay, callback)
                scheduled[#scheduled + 1] = { delay = delay, callback = callback }
            end,
            unschedule = function(_self, callback)
                unscheduled[callback] = true
            end,
            widgetRepaint = function()
                paint_order[#paint_order + 1] = "header"
            end,
            setDirty = function(_self, widget, mode, region, dither)
                dirty_calls[#dirty_calls + 1] = {
                    widget = widget, mode = mode, region = region, dither = dither,
                }
                paint_order[#paint_order + 1] = "dirty"
            end,
        }
        ReaderUI = {
            onSuspend = function() end,
            onResume = function() end,
            onCharging = function() end,
            onNotCharging = function() end,
            onNetworkConnected = function() end,
            onNetworkDisconnected = function() end,
            onClose = function() return "closed" end,
        }
        CreDocument = {
            setPageMargins = function(self, left, top, right, bottom)
                self.applied_margins = { left, top, right, bottom }
            end,
        }
        ReaderTypeset = {
            onSetPageMargins = function(self, margins)
                CreDocument.setPageMargins(self.ui.document,
                    margins[1], margins[2], margins[3], margins[4])
            end,
        }
        ReaderView = {
            paintTo = function() end,
            onSetViewMode = function(self, new_mode) self.view_mode = new_mode end,
        }
        ReaderDogear = {
            getRefreshRegion = function(self) return self.icon.dimen end,
        }

        replace("apps/reader/modules/readerview", ReaderView)
        replace("apps/reader/modules/readerdogear", ReaderDogear)
        ReaderFooter = {
            applyFooterMode = function(self, mode)
                if mode ~= nil then self.mode = mode end
                self.view.footer_visible = self.mode ~= self.mode_list.off
            end,
        }
        replace("apps/reader/modules/readerfooter", ReaderFooter)
        replace("apps/reader/modules/readertypeset", ReaderTypeset)
        replace("apps/reader/readerui", ReaderUI)
        bluetooth_enabled = false
        replace("modules/interface/bluetooth/bluetooth", {
            getState = function() error("status paint must not query Bluetooth") end,
            getCachedState = function() return bluetooth_enabled end,
        })
        replace("common/ui/icons/inline_icon_map", { bluetooth_on = "BT" })
        replace("common/core/plugin_root", ZenSpec.root)
        replace("modules/reader/references/api", {
            enabled = function(ui) return ui and ui.references_enabled end,
            isPinned = function(ui, page) return ui.pin == page end,
        })
        replace("common/reader/themes", {
            getBackgroundColor = function() end,
            getTextColor = function() end,
        })
        replace("common/ui/icons/icon_utils", { resolveLocalIcon = function(dir, name) return dir .. name .. ".svg" end,
        })
        replace("common/core/zen_logger", {
            new = function() return { dbg = function() end } end,
        })
        replace("datetime", { secondsToHour = function() return clock_text end })
        replace("device", {
            screen = screen,
            isKindle = function() return color_kindle end,
            hasColorScreen = function() return color_kindle end,
            hasBattery = function() return true end,
            getPowerDevice = function()
                return {
                    getCapacity = function() return battery_capacity end,
                    isCharged = function() return false end,
                    isCharging = function() return false end,
                }
            end,
        })
        replace("common/ui/battery_icon", {
            stateKey = function() return "B" end,
            new = function(_self, values)
                values.getSize = function(self) return { w = self.hidden and 0 or 12, h = 6 } end
                values.setMaxWidth = function(self, cap) self.hidden = cap < 12 end
                return values
            end,
        })
        replace("document/credocument", CreDocument)
        replace("ffi/blitbuffer", {
            ColorRGB32 = function(red, green, blue)
                return string.format("rgb:%d:%d:%d", red, green, blue)
            end,
            COLOR_BLACK = "black",
            COLOR_DARK_GRAY = "dark_gray",
            COLOR_GRAY_5 = "gray_5",
            COLOR_LIGHT_GRAY = "light_gray",
            COLOR_WHITE = "white",
        })
        replace("gettext", function(text) return text end)
        replace("ui/bidi", { wrap = function(value) return value end })
        replace("ui/font", { getFace = function() return {} end })
        replace("ui/geometry", geometry_class())
        NetworkMgr = {
            wifi_on = false,
            connected = false,
            isWifiOn = function(self) return self.wifi_on end,
            isConnected = function(self) return self.connected end,
        }
        replace("ui/network/manager", NetworkMgr)
        replace("common/device/wifi_state", ZenSpec.uncachedWifiState())
        replace("ui/size", {
            line = { thin = 1, medium = 1 }, padding = { small = 2 },
            span = { horizontal_default = 10 },
        })
        replace("ui/uimanager", UIManager)
        for _i, name in ipairs({
            "ui/widget/container/centercontainer",
            "ui/widget/container/leftcontainer",
            "ui/widget/container/rightcontainer",
            "ui/widget/horizontalgroup",
            "ui/widget/horizontalspan",
            "ui/widget/linewidget",
            "ui/widget/verticalgroup",
            "ui/widget/verticalspan",
        }) do
            replace(name, {})
        end
        replace("ui/widget/horizontalgroup", {})
        stub_layout_widgets()
        local function make_text_widget(values, is_color)
            values = values or {}
            values._is_color = is_color
            values.getSize = function(self)
                return { w = self.text == "" and 0 or math.min(10, self.max_width or 10), h = 18 }
            end
            values.setMaxWidth = function(self, width)
                assert.is_true(width > 0)
                self.max_width = width
            end
            values.setText = function(self, text) self.text = text end
            values.free = function() end
            return values
        end
        replace("ui/widget/textwidget", {
            new = function(_self, values) return make_text_widget(values, false) end,
        })
        replace("common/ui/color_text_widget", {
            new = function(_self, values) return make_text_widget(values, true) end,
        })
        replace("modules/reader/widgets/color_icon_widget", { new = function(_self, values)
            values._is_icon = true
            values.getSize = function(self) return { w = self.width, h = self.height } end
            values.free = function() end
            return values
        end })

        G_reader_settings = ZenSpec.memorySettings({ footer = {} })
        ZenSpec.unload("common/reader/status_bar")
        local reader_status_bar = require("common/reader/status_bar")
        replace("common/reader/status_bar", {
            getHeaderFace = reader_status_bar.getHeaderFace,
            getHeaderHeight = reader_status_bar.getHeaderHeight,
            getHorizontalMargins = reader_status_bar.getHorizontalMargins,
            isMarginAlignmentEnabled = reader_status_bar.isMarginAlignmentEnabled,
            getTapHide = reader_status_bar.getTapHide,
            isTopBarTapHidden = reader_status_bar.isTopBarTapHidden,
            disableKoreaderAltStatusBar = function(settings, reader)
                settings = settings or G_reader_settings
                settings:saveSetting("copt_status_line", 1)
                settings:saveSetting("alt_status_bar", false)
                disabled_reader = reader
                reader.document.configurable.status_line = 1
                reader.rolling:onSetStatusLine(1)
            end,
        })
        startup_reader = {
            document = { configurable = {} },
            rolling = {
                onSetStatusLine = function(_self, value)
                    startup_reader.status_line = value
                end,
            },
        }
        _G.ZEN_SPEC_PLUGIN = {
            ui = startup_reader,
            config = {
                features = { reader_top_status_bar = true },
                reader_top_status_bar = {
                    left_order = { "wifi" },
                    center_order = { "time" },
                    right_order = { "battery" },
                },
            },
        }

        ZenSpec.unload("modules/reader/status_bar")
        ZenSpec.applyFeature("modules/reader/status_bar")
    end)

    after_each(function()
        for _i, name in ipairs(dependencies) do
            package.loaded[name] = saved_modules[name] or nil
        end
        _G.ZEN_SPEC_PLUGIN = saved_plugin
        G_reader_settings = saved_settings
    end)

    local function make_view()
        local ui = { document = {}, dithered = true }
        local view = {
            ui = ui,
            document = {},
            view_mode = "page",
            dogear_visible = true,
            dogear = {
                paintTo = function()
                    paint_order[#paint_order + 1] = "dogear"
                end,
            },
        }
        ui.view = view
        ReaderUI.instance = ui
        UIManager._window_stack = { { widget = ui } }
        ReaderView.paintTo(view, require("device").screen.bb, 0, 0)
        reset_paint_log()
        return view
    end

    -- Painted slots of the default header: Wi-Fi left, time centered, battery right.
    local SLOTS = { left = { x = 0, w = 20 }, center = { x = 295, w = 10 }, right = { x = 580, w = 20 } }
    local SLOT_WIDTHS = { [0] = 20, [295] = 10, [580] = 20 }

    -- Paints the view's header, filling in what a live reader view has.
    local function paint(view)
        view.ui = view.ui or {}
        view.document = view.document or {}
        view.view_mode = view.view_mode or "page"
        UIManager._window_stack = { { widget = view.ui } }
        ReaderView.paintTo(view, require("device").screen.bb, 0, 0)
        return view._zen_header_cache
    end

    -- The painted widgets of a header showing only the given items, on its left.
    local function paint_items(order, view)
        local cfg = _G.ZEN_SPEC_PLUGIN.config.reader_top_status_bar
        cfg.left_order, cfg.center_order, cfg.right_order = order, {}, {}
        local cache = paint(view or {})
        return cache and cache.widgets or {}
    end

    -- A painted value's NUL-separated fields; raw NULs in a failure message would break the JUnit report.
    local function fields(value)
        local out = {}
        for part in (value .. "\0"):gmatch("(.-)%z") do out[#out + 1] = part end
        return out
    end

    local function item_text(key, view)
        local widget = paint_items({ key }, view)[1]
        return widget and widget.text
    end

    local function with_screen_width(width, fn)
        local screen = require("device").screen
        screen.getWidth = function() return width end
        fn()
        screen.getWidth = function() return 600 end
    end

    local function assert_single_slot(slot)
        local expected_x, expected_w = SLOTS[slot].x, SLOTS[slot].w
        assert.are.equal(1, #paint_rects)
        assert.same({ x = expected_x, y = 0, w = expected_w, h = 20, color = "white", rgb = true }, paint_rects[1])
        assert.are.equal(1, #dirty_calls)
        assert.is_nil(dirty_calls[1].widget)
        assert.are.equal("ui", dirty_calls[1].mode)
        assert.are.equal(expected_x, dirty_calls[1].region.x)
        assert.are.equal(expected_w, dirty_calls[1].region.w)
        assert.is_true(dirty_calls[1].dither)
        assert.same({ "clear", "header", "dogear", "dirty" }, paint_order)
    end

    it("does not repaint the bottom return tab during autonomous header refreshes", function()
        local view = make_view()
        view.ui._zen_return_button = { paintTo = function()
            paint_order[#paint_order + 1] = "return"
        end }
        NetworkMgr.wifi_on, NetworkMgr.connected = true, true
        ReaderUI.onNetworkConnected(view.ui)
        assert.same({ "clear", "header", "dogear", "dirty" }, paint_order)
    end)

    it("renders a pin in slot order only on a pinned page with references enabled", function()
        local view = { ui = { references_enabled = true, pin = 5, getCurrentPage = function() return 5 end } }
        local slot = paint_items({ "time", "pin", "battery" }, view)
        assert.are.equal("12:34", slot[1].text)
        assert.is_true(slot[3]._is_icon)
        assert.matches("/icons/pin.svg$", slot[3].icon)
        assert.is_true(slot[5].label_after)
        assert.are.equal("73%", slot[6].text)
        for _i, cap in ipairs({ 100, 20, 8 }) do
            local widgets
            with_screen_width(cap + 20, function() widgets = paint_items({ "time", "pin", "battery" }, view) end)
            local width, icons = 0, 0
            for _j, widget in ipairs(widgets) do
                width = width + widget:getSize().w
                if widget._is_icon then
                    icons = icons + 1
                    assert.matches("/icons/pin.svg$", widget.icon)
                    assert.are.equal(widget.width, widget.height)
                end
            end
            assert.are.equal(1, icons)
            assert.is_true(width <= cap)
        end
        view.ui.pin = 8
        assert.are.same({}, paint_items({ "pin" }, view))
        view.ui.pin, view.ui.references_enabled = 5, false
        assert.are.same({}, paint_items({ "pin" }, view))
    end)

    it("paints and refreshes the header below invisible overlays", function()
        local view = make_view()
        UIManager._window_stack[#UIManager._window_stack + 1] = {
            widget = { name = "BookendsFlippingHalo", invisible = true, toast = true },
        }
        view._zen_header_dimen = nil

        ReaderView.paintTo(view, require("device").screen.bb, 0, 0)
        assert.is_not_nil(view._zen_header_dimen)
        reset_paint_log()
        NetworkMgr.wifi_on, NetworkMgr.connected = true, true
        ReaderUI.onNetworkConnected(view.ui)
        assert_single_slot("left")

        reset_paint_log()
        clock_text = "12:35"
        scheduled[1].callback()
        assert_single_slot("center")
    end)

    it("keeps the header hidden under visible dialogs with invisible overlays above them", function()
        local view = make_view()
        UIManager._window_stack[#UIManager._window_stack + 1] = { widget = {} }
        UIManager._window_stack[#UIManager._window_stack + 1] = {
            widget = { invisible = true, toast = true },
        }
        view._zen_header_dimen = nil

        ReaderView.paintTo(view, require("device").screen.bb, 0, 0)
        assert.is_nil(view._zen_header_dimen)
        ReaderUI.onNetworkConnected(view.ui)
        assert.are.equal(0, #paint_rects)
        assert.are.equal(0, #dirty_calls)
    end)

    it("keeps the header visible behind a reference popup belonging to the reader", function()
        local view = make_view()
        UIManager._window_stack[#UIManager._window_stack + 1] = {
            widget = { name = "zen_reference_drawer", show_parent = view.ui },
        }
        view._zen_header_dimen = nil
        ReaderView.paintTo(view, require("device").screen.bb, 0, 0)
        assert.is_not_nil(view._zen_header_dimen)
    end)

    it("keeps the header behind highlight popups and their temporary scrolling", function()
        local view = make_view()
        local popup = {}
        view.ui.highlight = { highlight_dialog = popup, restore_page_mode_func = function() end }
        UIManager._window_stack[#UIManager._window_stack + 1] = { widget = popup }
        for _i, mode in ipairs({ "page", "scroll" }) do
            view.view_mode = mode
            view._zen_header_dimen = nil
            ReaderView.paintTo(view, require("device").screen.bb, 0, 0)
            assert.is_not_nil(view._zen_header_dimen)
        end
        view.ui.highlight.restore_page_mode_func = nil
        view._zen_header_dimen = nil
        ReaderView.paintTo(view, require("device").screen.bb, 0, 0)
        assert.is_nil(view._zen_header_dimen)
    end)

    it("uses the default header face when the selected or inherited font is unavailable", function()
        local get_header_face = require("common/reader/status_bar").getHeaderFace
        local Font = require("ui/font")
        local fallback = {}
        local calls = {}
        Font.getFace = function(_self, name, size)
            calls[#calls + 1] = { name, size }
            if name == "cfont" then return fallback end
        end
        local missing = "/missing/Hyperreadable-SemiBold.ttf"

        assert.are.equal(fallback, get_header_face({ font_face = missing, font_size = 14 }))
        local footer = _G.G_reader_settings:readSetting("footer")
        _G.G_reader_settings:saveSetting("footer", { text_font_face = missing })
        local inherited = get_header_face({ font_face = "default", font_size = 14 })
        _G.G_reader_settings:saveSetting("footer", footer)
        assert.are.equal(fallback, inherited)
        -- Failed loads are cached, so repeated paints don't retry the missing file.
        assert.same({ { missing, 14 }, { "cfont", 14 }, { "cfont", 14 } }, calls)
    end)

    it("loads a bundled header font saved on another device from this install", function()
        local Font = require("ui/font")
        local requested
        Font.getFace = function(_self, name)
            requested = requested or name
            return {}
        end
        local bundled = "fonts/hyperreadable/Hyperreadable-SemiBold.ttf"
        require("common/reader/status_bar").getHeaderFace({
            font_face = "/mnt/onboard/.adds/koreader/plugins/zenos.koplugin/" .. bundled,
            font_size = 15,
        })
        assert.are.equal(require("common/ui/fonts/library_font_path").resolve(bundled), requested)
    end)

    local function make_typeset(view_mode)
        local document = {}
        local typeset = setmetatable({
            ui = { document = document },
            view = {
                view_mode = view_mode,
                footer = {
                    reclaim_height = false,
                    getHeight = function() return 15 end,
                },
            },
            unscaled_margins = { 5, 10, 5, 12 },
        }, { __index = ReaderTypeset })
        return typeset, document
    end

    it("reserves the header's own height in effective paged CRE margins", function()
        local typeset, document = make_typeset("page")
        assert.are.equal(1, G_reader_settings:readSetting("copt_status_line"))
        assert.is_false(G_reader_settings:readSetting("alt_status_bar"))
        assert.are.equal(1, startup_reader.document.configurable.status_line)
        assert.are.equal(1, startup_reader.status_line)
        assert.are.equal(startup_reader, disabled_reader)

        typeset:onSetPageMargins(typeset.unscaled_margins)
        assert.same({ 5, 30, 5, 12 }, document.applied_margins)
        assert.are.equal(20, document._zen_top_status_bar_reserved_height)

        typeset:onSetPageMargins(typeset.unscaled_margins)
        assert.same({ 5, 30, 5, 12 }, document.applied_margins)

        _G.ZEN_SPEC_PLUGIN.config.reader_top_status_bar.show_bottom_border = true
        typeset:onSetPageMargins(typeset.unscaled_margins)
        assert.same({ 5, 31, 5, 12 }, document.applied_margins)
    end)

    it("reserves the header independently of footer overlap or visibility", function()
        local typeset, document = make_typeset("page")
        typeset.view.footer.reclaim_height = true
        typeset.unscaled_margins = { 5, 10, 5, 10 }

        typeset:onSetPageMargins(typeset.unscaled_margins)
        assert.same({ 5, 30, 5, 10 }, document.applied_margins)
        assert.are.equal(20, document._zen_top_status_bar_reserved_height)

        typeset.view.footer.getHeight = function() return 0 end
        typeset:onSetPageMargins(typeset.unscaled_margins)
        assert.same({ 5, 30, 5, 10 }, document.applied_margins)
    end)

    it("reserves taller pin icons and releases an empty header", function()
        local typeset, document = make_typeset("page")
        local cfg = _G.ZEN_SPEC_PLUGIN.config.reader_top_status_bar
        cfg.font_size, cfg.right_order = 30, { "pin" }
        typeset:onSetPageMargins(typeset.unscaled_margins)
        assert.same({ 5, 44, 5, 12 }, document.applied_margins)

        cfg.left_order, cfg.center_order, cfg.right_order = {}, {}, {}
        typeset:onSetPageMargins(typeset.unscaled_margins)
        assert.same({ 5, 10, 5, 12 }, document.applied_margins)
    end)

    it("removes reserved space outside enabled paged CRE documents", function()
        local typeset, document = make_typeset("scroll")
        typeset:onSetPageMargins(typeset.unscaled_margins)
        assert.same({ 5, 10, 5, 12 }, document.applied_margins)

        typeset.view.view_mode = "page"
        _G.ZEN_SPEC_PLUGIN.config.features.reader_top_status_bar = false
        typeset:onSetPageMargins(typeset.unscaled_margins)
        assert.same({ 5, 10, 5, 12 }, document.applied_margins)
    end)

    it("reapplies base margins when switching page and scroll modes", function()
        local typeset, document = make_typeset("page")
        local view = {
            view_mode = "page",
            footer = typeset.view.footer,
            ui = { typeset = typeset },
        }
        typeset.view = view
        typeset:onSetPageMargins(typeset.unscaled_margins)
        assert.are.equal(30, document.applied_margins[2])

        ReaderView.onSetViewMode(view, "scroll")
        assert.are.equal(10, document.applied_margins[2])
        ReaderView.onSetViewMode(view, "page")
        assert.are.equal(30, document.applied_margins[2])
    end)

    it("keeps margins unchanged during KOReader's temporary selection scrolling", function()
        local typeset, document = make_typeset("page")
        local view = typeset.view
        local highlight = {}
        view.ui = { typeset = typeset, highlight = highlight }
        typeset:onSetPageMargins(typeset.unscaled_margins)
        assert.are.equal(30, document.applied_margins[2])

        local margin_updates = 0
        typeset.onSetPageMargins = function() margin_updates = margin_updates + 1 end
        highlight.restore_page_mode_func = function()
            ReaderView.onSetViewMode(view, "page")
        end
        ReaderView.onSetViewMode(view, "scroll")
        assert.are.equal("scroll", view.view_mode)
        assert.are.equal(0, margin_updates) -- UpdatePos would reset the active hold gesture.
        assert.are.equal(30, document.applied_margins[2])

        highlight.restore_page_mode_func()
        highlight.restore_page_mode_func = nil
        assert.are.equal("page", view.view_mode)
        assert.are.equal(0, margin_updates)
        ReaderView.onSetViewMode(view, "scroll")
        assert.are.equal(1, margin_updates)
    end)

    it("hides the combined battery percentage when configured", function()
        local view = {}
        local widgets = paint_items({ "battery" }, view)
        assert.are.equal(2, #widgets)
        assert.is_true(widgets[1].label_after)
        assert.are.equal("73%", widgets[2].text)
        assert.are.same({ "B73%", "nil" }, fields(view._zen_header_values.battery))

        _G.ZEN_SPEC_PLUGIN.config.reader_top_status_bar.battery_hide_percent = true
        widgets = paint_items({ "battery" }, view)
        assert.are.equal(1, #widgets)
        assert.is_false(widgets[1].label_after)
        assert.are.same({ "B", "nil" }, fields(view._zen_header_values.battery))
    end)

    it("exposes the granular alt-status-bar items alongside combined items", function()
        local view = {}
        local widgets = paint_items({ "battery_icon" }, view)
        assert.are.equal(1, #widgets)
        assert.is_false(widgets[1].label_after)
        assert.are.same({ "B", "nil" }, fields(view._zen_header_values.battery_icon))
        assert.are.equal("73%", item_text("battery_percent"))

        local context = {
            ui = {
                document = {
                    getCurrentPage = function() return 7 end,
                    getPageCount = function() return 120 end,
                    hasHiddenFlows = function() return false end,
                },
            },
        }
        assert.are.equal("7", item_text("current_page", context))
        assert.are.equal("120", item_text("total_pages", context))
        assert.are.equal("7 / 120", item_text("page_progress", context))

        local cfg = _G.ZEN_SPEC_PLUGIN.config.reader_top_status_bar
        cfg.page_separator = "of"
        assert.are.equal("7 of 120", item_text("page_progress", context))

        cfg.page_count_scope = "chapter"
        context.ui.toc = {
            getChapterPagesDone = function() return 2 end,
            getChapterPageCount = function() return 8 end,
        }
        assert.are.equal("3", item_text("current_page", context))
        assert.are.equal("8", item_text("total_pages", context))
        assert.are.equal("3 of 8", item_text("page_progress", context))
        assert.are.equal("6%", item_text("progress_percent", context))

        context.ui.toc = nil
        assert.are.equal("7 of 120", item_text("page_progress", context))
    end)

    it("hides Wi-Fi only when it is off and the option is enabled", function()
        assert.are.equal("\u{ECA9}", item_text("wifi"))

        _G.ZEN_SPEC_PLUGIN.config.reader_top_status_bar.wifi_hide_when_off = true
        assert.is_nil(item_text("wifi"))

        NetworkMgr.wifi_on = true
        NetworkMgr.pending_connection = true
        assert.are.equal("\u{ECA8}", item_text("wifi"))
    end)

    it("keeps both radios gray while changing, including before startup and during shutdown", function()
        local changing = true
        NetworkMgr.isWifiChanging = function() return changing end
        package.loaded["modules/interface/bluetooth/bluetooth"].isChanging = function() return changing end
        _G.ZEN_SPEC_PLUGIN.config.reader_top_status_bar.wifi_hide_when_off = true
        -- Gray even uncolored: the glyph alone, in dark gray instead of the text color.
        local function assert_gray(key, glyph)
            local widgets = paint_items({ key })
            assert.are.equal(1, #widgets)
            assert.are.equal(glyph, widgets[1].text)
            assert.are.equal("dark_gray", widgets[1].fgcolor)
        end
        for _i, enabled in ipairs({ false, true }) do
            NetworkMgr.wifi_on, NetworkMgr.connected = enabled, enabled
            bluetooth_enabled = enabled
            assert_gray("wifi", "\u{ECA8}")
            assert_gray("bluetooth", "BT")
        end
        changing = false
        NetworkMgr.connected, bluetooth_enabled = false, false
        assert_gray("wifi", "\u{ECA8}")
        NetworkMgr.wifi_on = false
        assert.are.same({}, paint_items({ "wifi" }))
        assert.are.same({}, paint_items({ "bluetooth" }))
        assert.is_function(ReaderUI.onNetworkStateChanged)
    end)

    it("shows Bluetooth only while powered and refreshes its slot on state changes", function()
        assert.are.same({}, paint_items({ "bluetooth" }))
        bluetooth_enabled = true
        local widgets = paint_items({ "bluetooth" })
        assert.are.equal("BT", widgets[1].text)
        assert.are.equal("black", widgets[1].fgcolor)
        assert.is_function(ReaderUI.onBluetoothStateChanged)
    end)

    it("uses the bottom status bar's progress percentage format", function()
        local footer = {
            ui = {},
            percent_finished = 0.12345,
            settings = { progress_pct_format = "2" },
        }
        assert.are.equal("12.35%", item_text("progress_percent", { footer = footer, ui = footer.ui }))
    end)

    it("colors icon glyphs while keeping their labels in the reader text color", function()
        _G.ZEN_SPEC_PLUGIN.config.reader_top_status_bar.colored = true
        local view = {}
        local widgets = paint_items({ "battery" }, view)
        assert.are.equal(2, #widgets)
        assert.are.equal("rgb:51:170:85", widgets[1].fill_color)
        assert.is_true(widgets[2]._is_color)
        assert.is_false(widgets[2].invert_night_mode)
        assert.are.equal("73%", widgets[2].text)
        assert.are.equal("black", widgets[2].fgcolor)

        _G.ZEN_SPEC_PLUGIN.config.reader_top_status_bar.colored = false
        assert.is_nil(paint_items({ "battery" }, view)[1].fill_color)
    end)

    it("rebuilds text, labels and separators with the current theme color", function()
        local theme_color = "sepia"
        package.loaded["common/reader/themes"].getTextColor = function() return theme_color end
        local cfg = _G.ZEN_SPEC_PLUGIN.config.reader_top_status_bar
        cfg.custom_text, cfg.separator_key, cfg.left_show_separator = "Title", "bar", true
        clock_text = "12:00"
        local view = {}
        for _i, color in ipairs({ "sepia", "warm_gray" }) do
            theme_color = color
            local widgets = paint_items({ "time", "custom_text" }, view)
            assert.are.same({ "12:00", " | ", "Title" }, { widgets[1].text, widgets[2].text, widgets[3].text })
            assert.are.equal(3, #widgets)
            for _j, widget in ipairs(widgets) do
                assert.is_true(widget._is_color)
                assert.are.equal(color, widget.fgcolor)
                assert.is_false(widget.invert_night_mode)
            end
        end
        local widgets
        with_screen_width(21, function() widgets = paint_items({ "time", "custom_text" }, view) end)
        assert.are.equal(1, #widgets)
        assert.are.equal("12:00 | Title", widgets[1].text)
        assert.are.equal(1, widgets[1].max_width)
        assert.is_true(widgets[1]._is_color)
        assert.are.equal(theme_color, widgets[1].fgcolor)
        assert.is_false(widgets[1].invert_night_mode)
    end)

    it("uses KOReader footer padding with right bookmark clearance and optional reader margins", function()
        local cfg = _G.ZEN_SPEC_PLUGIN.config.reader_top_status_bar
        local function build_header(view)
            local cache = paint(view)
            return cache.header, nil, nil, nil, cache.slots
        end

        for _i, center_order in ipairs({ {}, { "wifi" } }) do
            cfg.center_order = center_order
            local view = {
                ui = { document = { configurable = { h_page_margins = { 30, 40 } } } },
                dogear_visible = true,
                dogear = { icon = { dimen = { x = 550, w = 50 } } },
            }
            _G.ZEN_SPEC_PLUGIN.config.features.reader_status_bar_margins = nil
            local original_header, _, _, _, original_slots = build_header(view)
            assert.are.equal(10, original_header[1][1][1].width)
            assert.are.equal(60, original_header[#original_header][1][2].width)
            assert.are.equal(20, original_slots.left.w)
            assert.are.equal(70, original_slots.right.w)
            if #center_order > 0 then assert.are.equal(295, original_slots.center.x) end

            view.dogear_visible = false
            local unbookmarked_header = build_header(view)
            assert.are.equal(10, unbookmarked_header[1][1][1].width)
            assert.are.equal(10, unbookmarked_header[#unbookmarked_header][1][2].width)

            _G.ZEN_SPEC_PLUGIN.config.features.reader_status_bar_margins = true
            local margin_header = build_header(view)
            assert.are.equal(30, margin_header[1][1][1].width)
            assert.are.equal(40, margin_header[#margin_header][1][2].width)

            view.dogear_visible = true
            local header, _, _, _, slots = build_header(view)
            assert.are.equal(30, header[1][1][1].width)
            assert.are.equal(60, header[#header][1][2].width)
            assert.are.equal(40, slots.left.w)
            assert.are.equal(70, slots.right.w)
            if #center_order > 0 then assert.are.equal(280, slots.center.x) end

            local rendered_header = build_header({
                ui = { document = {
                    configurable = { h_page_margins = { 100, 100 } },
                    getPageMargins = function() return { left = 20, right = 80 } end,
                } },
            })
            assert.are.equal(20, rendered_header[1][1][1].width)
            assert.are.equal(80, rendered_header[#rendered_header][1][2].width)

            local wider_margin_header = build_header({
                ui = { document = { configurable = { h_page_margins = { 30, 90 } } } },
                dogear_visible = true,
                dogear = { icon = { width = 50, dimen = { x = 530, w = 50 } } },
            })
            assert.are.equal(30, wider_margin_header[1][1][1].width)
            assert.are.equal(90, wider_margin_header[#wider_margin_header][1][2].width)

            _G.ZEN_SPEC_PLUGIN.config.features.reader_status_bar_margins = false
            local restored_header, _, _, _, restored_slots = build_header(view)
            assert.are.equal(10, restored_header[1][1][1].width)
            assert.are.equal(60, restored_header[#restored_header][1][2].width)
            assert.same(original_slots, restored_slots)
        end

        -- An item 1000 wide overflows every slot, so its one truncated widget is capped at the slot width.
        package.loaded["common/ui/color_text_widget"].new = function(_self, values)
            values.getSize = function(self) return { w = math.min(1000, self.max_width or 1000), h = 18 } end
            values.setMaxWidth = function(self, width) self.max_width = width end
            values.free = function() end
            return values
        end
        local function slot_cap(view)
            return paint(view).widgets[1].max_width
        end
        for _i, slot in ipairs({ "left", "center", "right" }) do
            cfg.left_order, cfg.center_order, cfg.right_order = {}, {}, {}
            cfg[slot .. "_order"] = { "wifi" }
            local view = {
                ui = { document = { configurable = { h_page_margins = { 30, 40 } } } },
                dogear_visible = true,
                dogear = { dogear_size = 50 },
            }
            _G.ZEN_SPEC_PLUGIN.config.features.reader_status_bar_margins = false
            assert.are.equal(slot == "center" and 480 or 530, slot_cap(view))
            if slot == "center" then
                local slots = view._zen_header_cache.slots
                assert.is_true(slots.center.x + slots.center.w <= 540)
            end
            _G.ZEN_SPEC_PLUGIN.config.features.reader_status_bar_margins = true
            assert.are.equal(510, slot_cap(view))

            view.dogear_visible = false
            assert.are.equal(530, slot_cap(view))
            _G.ZEN_SPEC_PLUGIN.config.features.reader_status_bar_margins = false
            assert.are.equal(580, slot_cap(view))
        end
    end)

    it("refreshes the header when a bookmark is toggled", function()
        local view = make_view()
        local dogear_region = { x = 550, y = 0, w = 50, h = 50 }
        local dogear = { view = view, icon = { dimen = dogear_region } }

        for _i, visible in ipairs({ false, true }) do
            view.dogear_visible = visible
            assert.same({ x = 0, y = 0, w = 600, h = 50 }, ReaderDogear.getRefreshRegion(dogear))
        end
        view.view_mode = "scroll"
        assert.are.equal(dogear_region, ReaderDogear.getRefreshRegion(dogear))
        view.view_mode = "page"
        _G.ZEN_SPEC_PLUGIN.config.features.reader_top_status_bar = false
        assert.are.equal(dogear_region, ReaderDogear.getRefreshRegion(dogear))
    end)

    it("hides reflowable headers in scroll mode and keeps the fixed-layout overlay optional", function()
        local view = make_view()
        view._zen_header_dimen = nil
        view.view_mode = "scroll"
        ReaderView.paintTo(view, require("device").screen.bb, 0, 0)
        assert.is_nil(view._zen_header_dimen)

        view.render_mode = 1
        _G.ZEN_SPEC_PLUGIN.config.reader_top_status_bar.hide_in_cbz = true
        ReaderView.paintTo(view, require("device").screen.bb, 0, 0)
        assert.is_nil(view._zen_header_dimen)

        _G.ZEN_SPEC_PLUGIN.config.reader_top_status_bar.hide_in_cbz = false
        ReaderView.paintTo(view, require("device").screen.bb, 0, 0)
        assert.is_not_nil(view._zen_header_dimen)
    end)

    it("hides with the bottom bar toggled off and refreshes its band", function()
        local view = make_view()
        view.dialog = view.ui
        local footer = { view = view, mode = 1, mode_list = { off = 0 }, settings = {} }
        view.footer = footer
        ReaderFooter.applyFooterMode(footer)
        assert.are.equal(0, #dirty_calls)

        -- KOReader's toggle sets the mode before applying it.
        footer.mode = 0
        ReaderFooter.applyFooterMode(footer)
        assert.are.equal(1, #dirty_calls)
        assert.are.equal(view.ui, dirty_calls[1].widget)
        assert.same({ x = 0, y = 0, w = 600, h = 20 }, dirty_calls[1].region)
        view._zen_header_dimen = nil
        ReaderView.paintTo(view, require("device").screen.bb, 0, 0)
        assert.is_nil(view._zen_header_dimen)

        -- A bar with nothing to show, or disabled in Zen, never hides the header.
        footer.has_no_mode, footer.settings.disable_progress_bar = true, true
        ReaderView.paintTo(view, require("device").screen.bb, 0, 0)
        assert.is_not_nil(view._zen_header_dimen)
        footer.has_no_mode = false
        _G.ZEN_SPEC_PLUGIN.config.reader_footer = { status_bar_enabled = false }
        view._zen_header_dimen = nil
        ReaderView.paintTo(view, require("device").screen.bb, 0, 0)
        assert.is_not_nil(view._zen_header_dimen)
        _G.ZEN_SPEC_PLUGIN.config.reader_footer = nil

        reset_paint_log()
        ReaderFooter.applyFooterMode(footer)
        assert.are.equal(0, #dirty_calls)
        footer.mode = 2
        ReaderFooter.applyFooterMode(footer)
        assert.are.equal(1, #dirty_calls)
    end)

    it("refreshes the header on the first toggle after opening with both bars hidden", function()
        for _i, all_at_once in ipairs({ true, false }) do
            local view = make_view()
            view.dialog = view.ui
            local footer = { view = view, mode = 0, mode_list = { off = 0 }, settings = {} }
            -- Stock init applies the mode before view.footer is set, or not at all with all_at_once.
            if not all_at_once then ReaderFooter.applyFooterMode(footer) end
            view.footer = footer
            ReaderView.paintTo(view, require("device").screen.bb, 0, 0)
            assert.are.equal(0, #dirty_calls)

            footer.mode = 1
            ReaderFooter.applyFooterMode(footer)
            assert.are.equal(1, #dirty_calls)
            assert.same({ x = 0, y = 0, w = 600, h = 20 }, dirty_calls[1].region)
        end
    end)

    it("refreshes autonomously without exposing a setting", function()
        _G.ZEN_SPEC_PLUGIN.config.reader_top_status_bar.auto_refresh = false
        make_view()
        assert.are.equal(1, #scheduled)
    end)

    it("does not arm a minute timer for a static header", function()
        local cfg = _G.ZEN_SPEC_PLUGIN.config.reader_top_status_bar
        cfg.left_order = { "book_title", "custom_text" }
        cfg.center_order = { "chapter" }
        cfg.right_order = { "percent_read" }

        local view = make_view()

        assert.is_not_nil(view._zen_header_dimen)
        assert.are.equal(0, #scheduled)
    end)

    it("keeps one hook set and releases old reader views", function()
        local handlers = {
            onSuspend = ReaderUI.onSuspend,
            onResume = ReaderUI.onResume,
            onCharging = ReaderUI.onCharging,
            onNotCharging = ReaderUI.onNotCharging,
            onNetworkConnected = ReaderUI.onNetworkConnected,
            onNetworkDisconnected = ReaderUI.onNetworkDisconnected,
            onClose = ReaderUI.onClose,
        }
        local weak_first
        do
            local first = make_view()
            weak_first = setmetatable({ first }, { __mode = "v" })
        end
        local second = make_view()

        assert.are.equal(1, #scheduled)
        assert.are.equal(handlers.onSuspend, ReaderUI.onSuspend)
        assert.are.equal(handlers.onResume, ReaderUI.onResume)
        assert.are.equal(handlers.onCharging, ReaderUI.onCharging)
        assert.are.equal(handlers.onNotCharging, ReaderUI.onNotCharging)
        assert.are.equal(handlers.onNetworkConnected, ReaderUI.onNetworkConnected)
        assert.are.equal(handlers.onNetworkDisconnected, ReaderUI.onNetworkDisconnected)
        assert.are.equal(handlers.onClose, ReaderUI.onClose)

        scheduled[1].callback()
        assert.are.equal(0, #paint_rects)
        collectgarbage("collect")
        collectgarbage("collect")
        assert.is_nil(weak_first[1])

        local scheduled_before_resume = #scheduled
        ReaderUI.onResume(second.ui)
        local resume_timer = scheduled[scheduled_before_resume + 1].callback
        ReaderUI.onCharging(second.ui)
        local charging_timer = scheduled[#scheduled].callback
        local auto_refresh = scheduled[1].callback

        unscheduled = {}
        assert.are.equal("closed", ReaderUI.onClose(second.ui, true))
        assert.is_true(unscheduled[auto_refresh])
        assert.is_true(unscheduled[resume_timer])
        assert.is_true(unscheduled[charging_timer])
    end)

    it("paints footer-style progress and chapter ticks on the shared border", function()
        local view = make_view()
        _G.ZEN_SPEC_PLUGIN.config.reader_top_status_bar.show_bottom_border = true
        _G.ZEN_SPEC_PLUGIN.config.reader_top_status_bar.bottom_border_progress = true
        _G.ZEN_SPEC_PLUGIN.config.reader_top_status_bar.show_chapter_marks = true
        view.footer = {
            ui = view.ui,
            pageno = 5,
            pages = 10,
            percent_finished = 0.5,
        }
        view.ui.document = {
            configurable = { h_page_margins = { 30, 50 } },
            getPageCount = function() return 10 end,
            hasHiddenFlows = function() return false end,
        }
        view.ui.toc = { getTocTicksFlattened = function() return { 2, 8 } end }

        ReaderView.paintTo(view, require("device").screen.bb, 0, 0)

        assert.same({ x = 10, y = 20, w = 290, h = 1, color = "gray_5" }, paint_rects[2])
        assert.same({ x = 126, y = 20, w = 2, h = 1, color = "black" }, paint_rects[3])
        assert.same({ x = 474, y = 20, w = 2, h = 1, color = "black" }, paint_rects[4])

        _G.ZEN_SPEC_PLUGIN.config.features.reader_status_bar_margins = true
        reset_paint_log()
        ReaderView.paintTo(view, require("device").screen.bb, 0, 0)

        assert.same({ x = 30, y = 20, w = 260, h = 1, color = "gray_5" }, paint_rects[2])
        assert.same({ x = 134, y = 20, w = 2, h = 1, color = "black" }, paint_rects[3])
        assert.same({ x = 446, y = 20, w = 2, h = 1, color = "black" }, paint_rects[4])
    end)

    it("skips unchanged minute values and refreshes only changed slots", function()
        make_view()

        scheduled[1].callback()
        assert.are.equal(0, #paint_rects)

        clock_text = "12:35"
        scheduled[2].callback()
        assert_single_slot("center")

        reset_paint_log()
        battery_capacity = 72
        scheduled[3].callback()
        assert_single_slot("right")

        reset_paint_log()
        ReaderUI.onNetworkConnected({}) -- Unchanged Wi-Fi state.
        assert.are.equal(0, #paint_rects)
        NetworkMgr.wifi_on, NetworkMgr.connected = true, true
        ReaderUI.onNetworkConnected({})
        assert_single_slot("left")

        reset_paint_log()
        ReaderUI.onCharging({})
        scheduled[#scheduled].callback()
        assert.are.equal(0, #paint_rects)
        battery_capacity = 71
        ReaderUI.onCharging({})
        assert.are.equal(0, #paint_rects)
        scheduled[#scheduled].callback()
        assert_single_slot("right")
    end)

    it("defers configured dynamic slot refreshes until after resume", function()
        _G.ZEN_SPEC_PLUGIN.config.reader_top_status_bar.left_order = { "book_title" }
        _G.ZEN_SPEC_PLUGIN.config.reader_top_status_bar.right_order = { "wifi", "battery" }
        make_view()

        ReaderUI.onResume({})
        assert.are.equal(1.8, scheduled[2].delay)
        scheduled[2].callback()
        assert.are.equal(0, #paint_rects) -- Nothing changed while asleep.

        ReaderUI.onResume({})
        clock_text, battery_capacity = "12:35", 72
        scheduled[#scheduled - 1].callback()
        assert.are.equal(2, #paint_rects)
        assert.same({ 295, 580 }, { paint_rects[1].x, paint_rects[2].x })
        assert.are.equal(2, #dirty_calls)
        for _i, call in ipairs(dirty_calls) do
            assert.is_nil(call.widget)
            assert.is_true(call.dither)
            assert.is_true(call.region.w < 600)
        end
        local dogear_paints = 0
        for _i, step in ipairs(paint_order) do
            if step == "dogear" then dogear_paints = dogear_paints + 1 end
        end
        assert.are.equal(1, dogear_paints)
    end)

    it("uses the active reader theme background for a direct slot refresh", function()
        package.loaded["common/reader/themes"].getBackgroundColor = function() return "sepia" end
        _G.ZEN_SPEC_PLUGIN.config.reader_top_status_bar.right_order = {}
        make_view()

        clock_text = "12:35"
        scheduled[1].callback()

        assert.are.equal("sepia", paint_rects[1].color)
        assert.is_true(paint_rects[1].rgb)
        assert.is_nil(dirty_calls[1].widget)
        assert.is_true(dirty_calls[1].dither)
        assert.same({ "clear", "header", "dogear", "dirty" }, paint_order)
    end)

    it("restores only changed slots from the rendered page on resume and minute updates", function()
        local view = make_view()
        view.state = { offset = { x = -10, y = -5 } }
        view._zen_header_dimen.x, view._zen_header_dimen.y = 30, 20
        for _i, slot in pairs(view._zen_header_slots) do
            slot.x, slot.y = slot.x + 30, slot.y + 20
        end
        for _i, background in ipairs({ "sepia", "dark_gray" }) do
            local buffer = { background = background }
            view.document.buffer = buffer
            package.loaded["common/reader/themes"].getBackgroundColor = function() return "different" end
            ReaderUI.onResume({})
            reset_paint_log()
            clock_text, battery_capacity = background, battery_capacity - 1
            NetworkMgr.wifi_on = not NetworkMgr.wifi_on
            scheduled[#scheduled - 1].callback()

            assert.are.equal(3, #paint_rects)
            assert.are.equal(3, #dirty_calls)
            for _j, rect in ipairs(paint_rects) do
                assert.are.equal(buffer, rect.source)
                assert.are.equal(SLOT_WIDTHS[rect.x - 30], rect.w)
                assert.are.equal(20, rect.h)
                assert.are.equal(rect.x - 20, rect.sx)
                assert.are.equal(20, rect.y)
                assert.are.equal(5, rect.sy)
                assert.is_nil(rect.color)
            end
            for _j, call in ipairs(dirty_calls) do
                assert.is_nil(call.widget)
                assert.are.equal("ui", call.mode)
                assert.are.equal(SLOT_WIDTHS[call.region.x - 30], call.region.w)
            end
        end

        reset_paint_log()
        clock_text = "12:35"
        scheduled[#scheduled].callback()
        assert.are.equal(1, #paint_rects)
        assert.are.equal(view.document.buffer, paint_rects[1].source)
        assert.same({ "restore", "header", "dogear", "dirty" }, paint_order)
        assert.are.equal("ui", dirty_calls[1].mode)
        assert.is_nil(dirty_calls[1].widget)
    end)

    it("repaints the whole themed Colorsoft reader once after wake without flashing", function()
        color_kindle = true
        local view = make_view()
        for _i, background in ipairs({
            Blitbuffer.ColorRGB32(0xFF, 0xC7, 0x01, 0xFF),
            Blitbuffer.ColorRGB32(0x2F, 0x2F, 0x2F, 0xFF),
        }) do
            package.loaded["common/reader/themes"].getBackgroundColor = function() return background end
            local scheduled_before = #scheduled
            ReaderUI.onResume(view.ui)

            assert.are.equal(scheduled_before + 2, #scheduled) -- Wake repaint and minute timer.
            assert.are.equal(1.8, scheduled[scheduled_before + 1].delay)
            assert.are.equal(0, #dirty_calls)
            clock_text = tostring(background)
            scheduled[scheduled_before + 1].callback()

            assert.are.equal(1, #dirty_calls)
            assert.are.equal(view.ui.show_parent or view.ui, dirty_calls[1].widget)
            assert.are.equal("ui", dirty_calls[1].mode)
            assert.is_nil(dirty_calls[1].region)
            assert.are.equal(0, #paint_rects)
            reset_paint_log()
            view.ui.show_parent = {}
            UIManager._window_stack = { { widget = view.ui.show_parent } }
        end

        local scheduled_before = #scheduled
        ReaderUI.onResume(view.ui)
        local wake_repaint = scheduled[scheduled_before + 1].callback
        ReaderUI.onSuspend(view.ui)
        assert.is_true(unscheduled[wake_repaint])
        UIManager._window_stack[#UIManager._window_stack + 1] = { widget = {} }
        wake_repaint()
        assert.are.equal(0, #dirty_calls)
    end)

    it("keeps non-flashing wake refreshes on other devices and without a theme", function()
        make_view()
        for _i, use_color_kindle in ipairs({ false, true }) do
            color_kindle = use_color_kindle
            package.loaded["common/reader/themes"].getBackgroundColor = function()
                return not use_color_kindle and "sepia" or nil
            end
            ReaderUI.onResume({})
            reset_paint_log()
            scheduled[#scheduled - 1].callback()
            assert.are.equal(0, #dirty_calls) -- Unchanged values keep the screen untouched.
            ReaderUI.onResume({})
            clock_text, battery_capacity = "wake" .. _i, battery_capacity - 1
            NetworkMgr.wifi_on = not NetworkMgr.wifi_on
            scheduled[#scheduled - 1].callback()
            assert.are.equal(3, #dirty_calls)
            for _j, call in ipairs(dirty_calls) do
                assert.are.equal("ui", call.mode)
                assert.are.equal(SLOT_WIDTHS[call.region.x], call.region.w)
            end
        end
    end)

    it("keeps solid slot backgrounds for fixed-layout documents", function()
        local view = make_view()
        view.render_mode = 1
        view.state = { offset = { x = 0, y = 0 } }
        view.document.buffer = {}
        package.loaded["common/reader/themes"].getBackgroundColor = function() return "sepia" end
        clock_text = "12:35"

        scheduled[1].callback()

        assert.are.equal("sepia", paint_rects[1].color)
        assert.is_nil(paint_rects[1].source)
    end)

    it("skips the wake repair while another screen covers the reader", function()
        make_view()
        package.loaded["common/reader/themes"].getBackgroundColor = function() return "sepia" end
        ReaderUI.onResume({})
        UIManager._window_stack[#UIManager._window_stack + 1] = { widget = {} }
        clock_text = "12:35"

        scheduled[#scheduled - 1].callback()

        assert.are.equal(0, #paint_rects)
        assert.are.equal(0, #dirty_calls)
    end)

    it("reuses the built header until an item, color or layout input changes", function()
        local created, freed = 0, 0
        local color_text = package.loaded["common/ui/color_text_widget"]
        local new = color_text.new
        color_text.new = function(self, values)
            local widget = new(self, values)
            created = created + 1
            widget.free = function(w)
                assert.is_nil(w.freed)
                w.freed, freed = true, freed + 1
            end
            return widget
        end
        local view = make_view()
        local cache = view._zen_header_cache
        assert.are.equal(3, created)
        ReaderView.paintTo(view, require("device").screen.bb, 0, 0)
        assert.are.equal(cache, view._zen_header_cache) -- Page turns repaint the cached widgets.
        assert.are.equal(3, created)
        assert.are.equal(0, freed)

        for _i, change in ipairs({
            function() clock_text = "12:35" end,
            function() package.loaded["common/reader/themes"].getTextColor = function() return "sepia" end end,
            function() view.dogear = { dogear_size = 50 } end,
            function() require("device").screen.night_mode = true end,
        }) do
            local freed_before = freed
            change()
            ReaderView.paintTo(view, require("device").screen.bb, 0, 0)
            assert.are_not.equal(cache, view._zen_header_cache)
            assert.are.equal(freed_before + 3, freed)
            cache = view._zen_header_cache
        end
        ReaderView.paintTo(view, require("device").screen.bb, 0, 0)
        assert.are.equal(cache, view._zen_header_cache)

        ReaderUI.onClose(view.ui)
        assert.are.equal(created, freed)
        assert.is_nil(view._zen_header_cache)
    end)

    it("refreshes only the header band when the top bar was hidden since opening", function()
        _G.G_reader_settings.flipNilOrFalse = function(self, key)
            self:saveSetting(key, not self:isTrue(key))
        end
        ZenSpec.unload("common/reader/status_bar")
        local StatusBar = require("common/reader/status_bar")
        local view = { dialog = {} }
        StatusBar.toggleTopBar(view)
        assert.are.equal(view.dialog, dirty_calls[1].widget)
        assert.same({ x = 0, y = 0, w = 600, h = 20 }, dirty_calls[1].region)
        view._zen_header_dimen = { x = 0, y = 0, w = 600, h = 25 }
        StatusBar.toggleTopBar(view)
        assert.are.equal(view._zen_header_dimen, dirty_calls[2].region)
        -- The band follows the configured header, not the default one.
        view._zen_header_dimen = nil
        local cfg = { font_size = 30, show_bottom_border = true }
        StatusBar.toggleTopBar(view, cfg)
        assert.are.equal(StatusBar.getHeaderHeight(cfg, true), dirty_calls[3].region.h)
        assert.is_true(dirty_calls[3].region.h > 20)
    end)

    it("filters hidden-flow chapter marks once per flow and ToC", function()
        local view = make_view()
        local cfg = _G.ZEN_SPEC_PLUGIN.config.reader_top_status_bar
        cfg.show_bottom_border, cfg.bottom_border_progress, cfg.show_chapter_marks = true, true, true
        local tick_lookups = 0
        view.footer = { ui = view.ui, pageno = 5, pages = 10, percent_finished = 0.5 }
        view.ui.document = {
            getPageCount = function() return 10 end,
            hasHiddenFlows = function() return true end,
            getPageFlow = function(_self, page)
                if page ~= 5 then tick_lookups = tick_lookups + 1 end
                return page == 8 and 1 or 0
            end,
            getPageNumberInFlow = function(_self, page) return page end,
            getTotalPagesInFlow = function() return 9 end,
        }
        local ticks = { 2, 8 }
        view.ui.toc = { getTocTicksFlattened = function() return ticks end }
        for _i = 1, 2 do ReaderView.paintTo(view, require("device").screen.bb, 0, 0) end
        assert.are.equal(2, tick_lookups)
        ticks = { 2, 3, 8 } -- ReaderToc replaces its ticks after a rerender.
        ReaderView.paintTo(view, require("device").screen.bb, 0, 0)
        assert.are.equal(5, tick_lookups)
    end)
end)
