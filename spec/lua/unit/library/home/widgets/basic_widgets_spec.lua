-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

describe("home basic widgets", function()
    local created
    local date_stub

    local function geom_new(_, values)
        values = values or {}
        function values:contains(pos)
            return pos.x >= (self.x or 0) and pos.x < (self.x or 0) + (self.w or 0)
                and pos.y >= (self.y or 0) and pos.y < (self.y or 0) + (self.h or 0)
        end
        return values
    end

    local function widget_class(kind)
        return {
            new = function(_, values)
                values = values or {}
                values.kind = kind
                values.dimen = values.dimen or {
                    x = 0,
                    y = 0,
                    w = values.width or (type(values.text) == "string" and #values.text * 6 or 20),
                    h = values.height or (kind == "ui/widget/textboxwidget"
                        and type(values.text) == "string"
                        and (select(2, values.text:gsub("\n", "")) + 1) * 12 or 12),
                }
                values.getSize = values.getSize or function(self) return self.dimen end
                values.getBaseline = values.getBaseline or function() return 9 end
                if kind == "ui/widget/textboxwidget" then
                    values.getLineHeight = values.getLineHeight or function() return 12 end
                end
                values.paintTo = values.paintTo or function(self, _bb, x, y)
                    self.painted = (self.painted or 0) + 1
                    self.paint_x, self.paint_y = x, y
                end
                values.free = values.free or function(self) self.freed = true end
                created[#created + 1] = values
                return values
            end,
        }
    end

    local function setup_widget_dependencies()
        created = {}
        ZenSpec.replace("common/ui/background", { tile_bg = function(color) return color end })
        ZenSpec.replace("ffi/blitbuffer", {
            COLOR_BLACK = "black",
            COLOR_DARK_GRAY = "darkgray",
            COLOR_GRAY_3 = "gray",
            COLOR_WHITE = "white",
        })
        ZenSpec.fake("device", {
            screen = {
                getWidth = function() return 800 end,
                getHeight = function() return 600 end,
            },
        })
        ZenSpec.replace("ui/font", {
            getFace = function(_, name, size) return { name = name, size = size } end,
        })
        ZenSpec.replace("ui/rendertext", {
            sizeUtf8Text = function()
                return { y_top = 8, y_bottom = 2 }
            end,
        })
        ZenSpec.replace("ui/geometry", { new = geom_new })
        for _i, name in ipairs({
            "ui/widget/container/framecontainer",
            "ui/widget/container/inputcontainer",
            "ui/widget/container/centercontainer",
            "ui/widget/horizontalgroup",
            "ui/widget/horizontalspan",
            "ui/widget/iconwidget",
            "ui/widget/linewidget",
            "ui/widget/textboxwidget",
            "ui/widget/textwidget",
        }) do
            ZenSpec.replace(name, widget_class(name))
        end
        ZenSpec.replace("common/ui/icons/icon_utils", {
            resolveLocalIcon = function() return nil end,
            resolveIcon = function() return nil end,
        })
        ZenSpec.replace("common/ui/fonts/library_font", {
            getFontName = function() return "smallinfofont" end,
            getStyleFace = function(face, size)
                return require("ui/font"):getFace(face == "default" and "smallinfofont" or face, size)
            end,
        })
        ZenSpec.fake("gettext")
        ZenSpec.replace("ui/gesturerange", widget_class("gesture"))
        ZenSpec.unload("common/ui/widget_resources")
        ZenSpec.unload("common/core/date_format")
    end

    local function texts()
        local result = {}
        for _i, widget in ipairs(created) do
            if type(widget.text) == "string" then result[#result + 1] = widget.text end
        end
        return result
    end

    local function has_text(expected)
        for _i, value in ipairs(texts()) do
            if value == expected then return true end
        end
        return false
    end

    before_each(function()
        setup_widget_dependencies()
        ZenSpec.stub(_G, { G_reader_settings = ZenSpec.memorySettings() })
    end)

    after_each(function()
        if date_stub then date_stub:revert() end
        date_stub = nil
    end)

    it("renders a 24-hour clock and English long date and registers refresh", function()
        ZenSpec.stub(_G, { G_reader_settings = ZenSpec.memorySettings({ language = "en_US" }) })
        date_stub = stub(os, "date")
        date_stub.on_call_with("%H:%M").returns("21:07")
        date_stub.on_call_with("*t").returns({ wday = 2, year = 2026, month = 1, day = 8 })
        date_stub.on_call_with("%B").returns("January")
        date_stub.on_call_with("%A").returns("Monday")
        ZenSpec.replace("datetime", {
            weekDays = { [2] = "Mon" },
            shortDayOfWeekToLongTranslation = { Mon = "Monday" },
            longMonthTranslation = { January = "January" },
        })
        ZenSpec.unload("modules/library/home/widgets/datetime")
        local refresh
        local repaint_widget
        local refresh_keys
        local component = require("modules/library/home/widgets/datetime")
        local widget = component.build({
            width = 500,
            height = 120,
            is_first_row = true,
            registerClockRefresh = function(callback, target, keys)
                refresh = callback
                repaint_widget = target
                refresh_keys = keys
            end,
        })

        assert.are.equal("datetime", component.id)
        assert.are.equal("sm", component.size)
        assert.are.equal(27, component.preferredHeight({ width = 500 }))
        assert.is_table(widget)
        assert.is_function(refresh)
        assert.are.equal(widget, repaint_widget)
        assert.are.same({ "time", "date" }, refresh_keys)
        assert.is_true(refresh())
        assert.is_true(has_text("21:07"))
        assert.is_true(has_text("Monday, January 8"))
        local clock_size, date_size
        for _i, child in ipairs(created) do
            if child.text == "21:07" then
                clock_size = child.face.size
            elseif child.text == "Monday, January 8" then
                date_size = child.face.size
            end
        end
        assert.are.equal(36, clock_size)
        assert.are.equal(12, date_size)
    end)

    it("honors the twelve-hour clock setting and removes its leading zero", function()
        ZenSpec.stub(_G, { G_reader_settings = ZenSpec.memorySettings({ twelve_hour_clock = true }) })
        date_stub = stub(os, "date")
        date_stub.on_call_with("%I:%M").returns("09:05")
        date_stub.on_call_with("*t").returns({ wday = 2, year = 2026, month = 1, day = 8 })
        date_stub.on_call_with("%B").returns("January")
        date_stub.on_call_with("%A").returns("Monday")
        ZenSpec.replace("datetime", {
            weekDays = { [2] = "Mon" },
            shortDayOfWeekToLongTranslation = { Mon = "Monday" },
            longMonthTranslation = { January = "January" },
        })
        ZenSpec.unload("modules/library/home/widgets/datetime")
        require("modules/library/home/widgets/datetime").build({
            width = 300, height = 60, is_first_row = false,
            module_cfg = { max_font_size = 52 },
        })

        assert.is_true(has_text("9:05"))
        local clock_size
        for _i, child in ipairs(created) do
            if child.text == "9:05" then
                clock_size = child.face.size
            end
        end
        assert.are.equal(52, clock_size)
    end)

    it("uses translated day-first grammar for Spanish dates", function()
        ZenSpec.stub(_G, { G_reader_settings = ZenSpec.memorySettings({ language = "es" }) })
        ZenSpec.replace("gettext", function(text)
            if text == "%1, %2 %3" then return "%1, %3 de %2" end
            return text
        end)
        date_stub = stub(os, "date")
        date_stub.on_call_with("%H:%M").returns("21:07")
        date_stub.on_call_with("*t").returns({ wday = 6, year = 2026, month = 8, day = 15 })
        date_stub.on_call_with("%B").returns("August")
        date_stub.on_call_with("%A").returns("Friday")
        ZenSpec.replace("datetime", {
            weekDays = { [6] = "Fri" },
            shortDayOfWeekToLongTranslation = { Fri = "Viernes" },
            longMonthTranslation = { August = "Agosto" },
        })

        ZenSpec.unload("modules/library/home/widgets/datetime")
        require("modules/library/home/widgets/datetime").build({
            width = 300, height = 60,
        })
        assert.is_true(has_text("Viernes, 15 de agosto"))
    end)

    it("centers the clock in a narrow tile, with short names where the long date would be tiny", function()
        date_stub = stub(os, "date")
        date_stub.on_call_with("%H:%M").returns("21:07")
        date_stub.on_call_with("*t").returns({ wday = 2, year = 2026, month = 9, day = 28 })
        date_stub.on_call_with("%B").returns("September")
        date_stub.on_call_with("%b").returns("Sep")
        ZenSpec.replace("datetime", {
            weekDays = { [2] = "Mon" },
            shortDayOfWeekTranslation = { Mon = "Mon" },
            shortDayOfWeekToLongTranslation = { Mon = "Monday" },
            shortMonthTranslation = { Sep = "Sep" },
            longMonthTranslation = { September = "September" },
        })
        local text_class = widget_class("ui/widget/textwidget")
        ZenSpec.replace("ui/widget/textwidget", {
            new = function(_self, values)
                local size = values.face.size
                values.dimen = { w = #values.text * size * 0.5, h = size }
                values.getBaseline = function() return size * 0.8 end
                return text_class:new(values)
            end,
        })
        ZenSpec.replace("ui/rendertext", {
            sizeUtf8Text = function(_self, _x, _width, face)
                return { y_top = face.size * 0.7, y_bottom = face.size * 0.1 }
            end,
        })
        ZenSpec.unload("modules/library/home/widgets/datetime")
        local function painted(width, height)
            created = {}
            require("modules/library/home/widgets/datetime").build({ width = width, height = height })[1]
                :paintTo(nil, 0, 0)
            local found = {}
            for _i, child in ipairs(created) do
                if child.paint_y then found[#found + 1] = child end
            end
            return found[1], found[2]
        end

        local time, date = painted(100, 120)
        assert.are.equal("Mon, Sep 28", date.text)
        -- The time leaves room at the sides; the date is close to half its size.
        assert.is_true(time.dimen.w <= 88 * 0.88 and date.face.size / time.face.size > 0.4)
        local above = time.paint_y + time.face.size * 0.1
        local below = 120 - date.paint_y - date.face.size * 0.9
        assert.is_true(math.abs(above - below) <= 1)

        time, date = painted(400, 120)
        assert.are.equal("Monday, September 28", date.text)
        assert.are.equal(17, date.face.size)
        assert.are.equal(36, time.face.size)
    end)

    it("applies separate Date/time font faces and sizes", function()
        date_stub = stub(os, "date")
        date_stub.on_call_with("%H:%M").returns("21:07")
        date_stub.on_call_with("*t").returns({ wday = 2, year = 2026, month = 1, day = 8 })
        date_stub.on_call_with("%B").returns("January")
        ZenSpec.replace("datetime", {
            weekDays = { [2] = "Mon" },
            shortDayOfWeekToLongTranslation = { Mon = "Monday" },
            longMonthTranslation = { January = "January" },
        })
        ZenSpec.unload("modules/library/home/widgets/datetime")
        require("modules/library/home/widgets/datetime").build({
            width = 500,
            height = 120,
            module_cfg = {
                automatic_font_size = false,
                text_styles = {
                    time = { font_face = "TimeFace.ttf", font_size = 52 },
                    date = { font_face = "DateFace.ttf", font_size = 17 },
                },
            },
        })

        local time_face, date_face, rendered_date
        for _i, child in ipairs(created) do
            if child.text == "21:07" then time_face = child.face end
            if child.face and child.face.name == "DateFace.ttf" then
                date_face = child.face
                rendered_date = child.text
            end
        end
        assert.are.same({ name = "TimeFace.ttf", size = 52 }, time_face)
        assert.are.same({ name = "DateFace.ttf", size = 17 }, date_face)
        assert.are.equal("Monday, January 8", rendered_date)
    end)

    it("reports movable stats content bounds while aligning dividers to the text", function()
        ZenSpec.unload("modules/library/home/widgets/stats_triplet")
        local component = require("modules/library/home/widgets/stats_triplet")
        local content_bounds
        local ctx = {
            width = 600,
            height = 120,
            config = {
                font_size = 18,
                middle_stats_triplet = { "today_pages", "today_duration", "streak" },
            },
            module_cfg = { stat_style = "divider" },
            data = { stats = {} },
            setContentBounds = function(bounds) content_bounds = bounds end,
        }
        assert.are.equal(35, component.preferredHeight(ctx))
        local widget = component.build(ctx)

        local divider_heights = {}
        for _i, child in ipairs(created) do
            if child.kind == "ui/widget/linewidget" then
                divider_heights[#divider_heights + 1] = child.dimen.h
            end
        end
        assert.are.same({ 19, 19 }, divider_heights)
        assert.are.same({ 52, 71, -52, 49 }, {
            content_bounds.top,
            content_bounds.bottom,
            content_bounds.min_shift,
            content_bounds.max_shift,
        })
        local metric = widget[1][1][1][1][1]
        metric:paintTo(nil, 0, 0)
        local initial_y
        for i = #created, 1, -1 do
            if created[i].text == "Pages today" and created[i].paint_y then
                initial_y = created[i].paint_y
                break
            end
        end
        content_bounds.set_shift(7)
        metric:paintTo(nil, 0, 0)
        for i = #created, 1, -1 do
            if created[i].text == "Pages today" and created[i].paint_y then
                assert.are.equal(initial_y + 7, created[i].paint_y)
                break
            end
        end

        content_bounds = nil
        ctx.data.stats = {
            today_pages = 12345,
            today_duration = 360000,
            streak = 999,
        }
        component.build(ctx)
        assert.are.same({ 52, 71, -52, 49 }, {
            content_bounds.top,
            content_bounds.bottom,
            content_bounds.min_shift,
            content_bounds.max_shift,
        })
    end)

    it("puts existing icons before end-book stats and includes them in auto-sizing", function()
        ZenSpec.unload("common/core/utils")
        ZenSpec.unload("common/ui/icons/icon_utils")
        ZenSpec.unload("common/ui/badges")
        local icon_utils = require("common/ui/icons/icon_utils")
        local text_class = widget_class("ui/widget/textwidget")
        ZenSpec.replace("ui/widget/textwidget", {
            new = function(_self, values)
                values.dimen = { w = #values.text * values.face.size * 0.5, h = values.face.size }
                return text_class:new(values)
            end,
        })
        ZenSpec.unload("modules/library/home/widgets/stats_triplet")
        local component = require("modules/library/home/widgets/stats_triplet")
        local ctx = {
            width = 300, height = 120,
            config = { middle_stats_triplet = { "book_days", "book_duration", "book_page_minutes" } },
            data = { stats = { book_days = "3", book_duration = "12345h 45m", book_page_minutes = "1.5" } },
        }
        component.build(ctx)

        local icons, values, sizes, icon_width = {}, {}, {}, nil
        for _i, child in ipairs(created) do
            if child.kind == "ui/widget/horizontalgroup"
                    and child[1] and child[1].kind == "ui/widget/iconwidget" then
                icons[#icons + 1] = child[1].file
                values[#values + 1] = child[3].text
                sizes[#sizes + 1] = child[3].face.size
                icon_width = icon_width or child[1].width
                assert.are.equal(icon_width, child[1].width)
                assert.are.equal(5, child[2].width)
                assert.is_true(child[1].width + child[2].width + child[3]:getSize().w <= 88) -- clear of the dividers
            end
        end
        assert.are.same({ "3", "12345h 45m", "1.5" }, values)
        -- One icon size; only the long value shrinks.
        assert.are.equal(sizes[1], sizes[3])
        assert.is_true(sizes[2] < sizes[1])
        assert.are.same({
            icon_utils.resolveIcon(ZenSpec.root .. "/icons/", "calendar"),
            icon_utils.resolveIcon(ZenSpec.root .. "/icons/", "tab_to_be_read"),
            icon_utils.resolveIcon(ZenSpec.root .. "/icons/", "book.opened"),
        }, icons)

        created = {}
        ctx.module_cfg = { show_icons = false }
        component.build(ctx)
        local value_size
        for _i, child in ipairs(created) do
            assert.are_not.equal("ui/widget/iconwidget", child.kind)
            if child.text == "12345h 45m" then value_size = child.face.size end
        end
        assert.are.equal(16, value_size)
    end)

    it("uses pack icons for all metrics", function()
        require("common/ui/icons/icon_utils").resolveIcon = function(_dir, name)
            return "/icons/zen/selected/" .. name .. ".svg"
        end
        ZenSpec.unload("modules/library/home/widgets/stats_triplet")
        require("modules/library/home/widgets/stats_triplet").build({
            width = 300, height = 120,
            config = { middle_stats_triplet = { "book_days", "book_page_minutes", "streak" } },
            data = { stats = { book_days = "3", book_page_minutes = "1.5", streak = 2 } },
        })
        local paths = {}
        for _i, child in ipairs(created) do
            if child.kind == "ui/widget/iconwidget" then paths[#paths + 1] = child.file end
        end
        assert.are.same({
            "/icons/zen/selected/calendar.svg", "/icons/zen/selected/book.opened.svg",
            "/icons/zen/selected/flame.svg",
        }, paths)
    end)

    it("auto-sizes stats text while preserving an exact manual size", function()
        ZenSpec.replace("ui/widget/textwidget", {
            new = function(_self, values)
                values.kind = "ui/widget/textwidget"
                values.dimen = {
                    w = #values.text * math.max(1, math.floor(values.face.size * 0.6)),
                    h = values.face.size,
                }
                values.getSize = function(self) return self.dimen end
                values.paintTo = function() end
                values.free = function() end
                created[#created + 1] = values
                return values
            end,
        })
        ZenSpec.unload("modules/library/home/widgets/stats_triplet")
        local component = require("modules/library/home/widgets/stats_triplet")
        local function rendered_label_size()
            for i = #created, 1, -1 do
                if created[i].text == "Pages today" then
                    return created[i].face.size
                end
            end
        end
        local ctx = {
            width = 600,
            height = 30,
            config = {
                font_size = 18,
                middle_stats_triplet = { "today_pages", "today_duration", "streak" },
            },
            module_cfg = {
                automatic_font_size = true,
                stat_style = "divider",
            },
            data = { stats = {} },
        }

        assert.are.equal(38, component.preferredHeight(ctx))
        ctx.height = 80
        component.build(ctx)
        assert.are.equal(10, rendered_label_size())

        created = {}
        ctx.height = 30
        component.build(ctx)
        assert.are.equal(10, rendered_label_size())

        created = {}
        ctx.module_cfg.automatic_font_size = false
        ctx.module_cfg.font_size = 18
        component.build(ctx)
        assert.are.equal(10, rendered_label_size())

        -- A manual size too big for the row steps down instead of spilling over its neighbours.
        created = {}
        ctx.module_cfg.font_size = 40
        component.build(ctx)
        -- 20 is the largest value size whose value and label fit 30 px; its label is 12.
        assert.are.equal(12, rendered_label_size())

        created = {}
        ctx.module_cfg.font_size = 18
        -- Requested sizes are pre-scale units: the screen scale must not leak into them.
        require("device").screen.scaleBySize = function(_self, value) return value * 4 end
        ctx.module_cfg.automatic_font_size = true
        component.build(ctx)
        assert.are.equal(10, rendered_label_size())
    end)

    it("grows the label of a stat alone in its box, and shortens it only when the small size is too wide", function()
        local text_class = widget_class("ui/widget/textwidget")
        ZenSpec.replace("ui/widget/textwidget", {
            new = function(_self, values)
                local size = values.face.size
                values.dimen = { w = #values.text * size * 0.5, h = size }
                values.getBaseline = function() return size * 0.8 end
                return text_class:new(values)
            end,
        })
        ZenSpec.unload("modules/library/home/widgets/stats_triplet")
        local Triplet = require("modules/library/home/widgets/stats_triplet")
        local function label(width, height, text, tight)
            created = {}
            Triplet.buildStats({ width = width, height = height, data = { stats = {} },
                module_cfg = { max_font_size = 20, show_icons = false, stat_style = "none" } },
                { { id = "x", label = text, short = "Short", get = function() return "1" end } }, tight)
            for i = #created, 1, -1 do
                local w = created[i]
                if w.text == text or w.text == "Short" then return { w.text, w.face.size } end
            end
        end
        assert.are.same({ "Label", 12 }, label(100, 60, "Label", false))
        assert.are.same({ "Label", 14 }, label(100, 60, "Label", true))
        -- Narrow: no larger than "Read today" fits at, so labels match across boxes.
        assert.are.same({ "Label", 13 }, label(67, 60, "Label", true))
        -- No spare height: the number keeps its size and the label its own.
        assert.are.same({ "Label", 12 }, label(100, 28, "Label", true))
        -- 16 letters fit 98 px at 12, 17 don't.
        assert.are.same({ "Sixteen letters.", 12 }, label(100, 60, "Sixteen letters.", true))
        assert.are.same({ "Short", 14 }, label(100, 60, "Seventeen letters", true))
    end)

    it("insets outlined stats cards to the shared home content width", function()
        ZenSpec.unload("modules/library/home/widgets/stats_triplet")
        local component = require("modules/library/home/widgets/stats_triplet")
        local ctx = {
            width = 600,
            height = 120,
            config = {
                font_size = 18,
                middle_stats_triplet = { "today_pages", "today_duration", "streak" },
            },
            module_cfg = { stat_style = "outline" },
            data = { stats = {} },
        }
        local widget = component.build(ctx)

        assert.are.equal(39, component.preferredHeight(ctx))

        local card_widths, inner_widths = {}, {}
        for _i, child in ipairs(created) do
            if child.kind == "ui/widget/container/framecontainer"
                    and child.bordersize == 2 then
                card_widths[#card_widths + 1] = child.width
                inner_widths[#inner_widths + 1] = child[1].dimen.w
                assert.are.equal(child.width,
                    child[1].dimen.w + child.padding * 2 + child.bordersize * 2)
            end
        end
        assert.are.same({ 177, 177, 177 }, card_widths)
        assert.are.same({ 173, 173, 173 }, inner_widths)
        assert.are.equal(600, widget.width)
    end)

    it("renders quote attribution and navigates with horizontal swipes", function()
        ZenSpec.unload("modules/library/home/widgets/quotes")
        local previous, next_quote, opened_settings = 0, 0, 0
        local content_bounds
        local component = require("modules/library/home/widgets/quotes")
        local widget = component.build({
            width = 400,
            height = 120,
            config = {
                font_size = 18,
                quotes = { show_author = true, show_title = true },
            },
            is_last_row = true,
            data = {
                getCurrentQuote = function()
                    return {
                        text = "Read deeply.",
                        author = "Zen Tester",
                        title = "The Test Book",
                    }
                end,
                prevQuote = function() previous = previous + 1 end,
                nextQuote = function() next_quote = next_quote + 1 end,
            },
            editMode = true,
            openWidgetSettings = function()
                opened_settings = opened_settings + 1
                return true
            end,
            setContentBounds = function(bounds) content_bounds = bounds end,
        })
        widget.dimen.x, widget.dimen.y = 10, 20

        assert.are.equal("quotes", component.id)
        assert.are.same({ units = 1.5 }, component.size)
        assert.is_true(widget:onTapQuote(nil, { pos = { x = 40, y = 40 } }))
        assert.is_true(widget:onSwipeQuote(nil, {
            pos = { x = 40, y = 40 },
            direction = "east",
        }))
        assert.is_true(widget:onSwipeQuote(nil, {
            pos = { x = 300, y = 40 },
            direction = "west",
        }))
        assert.are.same({ 1, 1 }, { previous, next_quote })
        assert.is_false(widget:onTapQuote(nil, { pos = { x = 700, y = 40 } }))
        assert.is_nil(widget.onHoldQuote) -- a hold falls through to Home, which opens the settings
        assert.are.equal(0, opened_settings)
        assert.is_true(has_text('"Read deeply."'))
        assert.is_true(has_text("\226\128\148 Zen Tester,  The Test Book"))
        for _i, child in ipairs(created) do
            if child.text == '"Read deeply."' then
                assert.are.equal(0.55, child.line_height)
                assert.are.equal(12, child.face.size)
            end
        end
        widget[1][1]:paintTo(nil, 0, 0)
        local quote_widget, author_widget
        for _i, child in ipairs(created) do
            if child.text == '"Read deeply."' then
                quote_widget = child
            elseif child.text == "\226\128\148 Zen Tester,  The Test Book" then
                author_widget = child
            end
        end
        assert.are.equal(48, quote_widget.paint_y)
        assert.are.equal(60, author_widget.paint_y)
        assert.are.same({ 37, 83, -37, 37, nil }, {
            content_bounds.top,
            content_bounds.bottom,
            content_bounds.min_shift,
            content_bounds.max_shift,
            content_bounds.lock_shift,
        })
        content_bounds.set_shift(-7)
        widget[1][1]:paintTo(nil, 0, 0)
        assert.are.equal(41, quote_widget.paint_y)
        assert.are.equal(53, author_widget.paint_y)
    end)

    it("draws the card style from the left under a label, with the book and author at the bottom", function()
        ZenSpec.unload("modules/library/home/widgets/quotes")
        local component = require("modules/library/home/widgets/quotes")
        local bounds_set = false
        local function build(height, quotes)
            created = {}
            return component.build({
                width = 300, height = height, config = { quotes = quotes },
                data = { getCurrentQuote = function()
                    return { text = "Read deeply.", author = "Zen Tester", title = "The Test Book",
                        is_annotation = true, page_label = "12" }
                end },
                setContentBounds = function() bounds_set = true end,
            })
        end
        local function painted_y(text)
            for _i, child in ipairs(created) do
                if child.text == text and child.painted then return child.paint_y end
            end
        end

        local widget = build(160, { style = "card" })
        widget[1][1]:paintTo(nil, 0, 0)
        assert.is_false(bounds_set) -- a card fills its tile
        assert.is_false(has_text('"Read deeply."'))
        -- 8 of padding, 12 a line, 4 between the label, the quote and the lines under it
        assert.are.same({ 8, 24, 128, 140 }, { painted_y("Highlight of the day"), painted_y("Read deeply."),
            painted_y("The Test Book"), painted_y("Zen Tester,  Page 12") })

        -- A short tile keeps the quote and its book.
        widget = build(60, { style = "card" })
        widget[1][1]:paintTo(nil, 0, 0)
        assert.are.same({ 8, 40 }, { painted_y("Read deeply."), painted_y("The Test Book") })
        assert.is_nil(painted_y("Highlight of the day"))
        assert.is_nil(painted_y("Zen Tester,  Page 12"))

        widget = build(160, { style = "card", rotation = "refresh", show_title = false })
        widget[1][1]:paintTo(nil, 0, 0)
        assert.are.same({ 8, 140 }, { painted_y("Highlight"), painted_y("Zen Tester,  Page 12") })
        assert.is_nil(painted_y("The Test Book"))
    end)

    it("swaps the next quote into its own row without a Home rebuild", function()
        ZenSpec.unload("modules/library/home/widgets/quotes")
        local quotes_list = { { text = "First.", author = "A" }, { text = "Second.", author = "B" } }
        local index, refreshed, content_bounds = 1, {}, nil
        local step = function(_self, delta, refresh)
            index = index + delta
            if refresh then refresh() end
        end
        local widget = require("modules/library/home/widgets/quotes").build({
            width = 400,
            height = 120,
            config = { quotes = { show_author = true } },
            data = {
                getCurrentQuote = function() return quotes_list[index] end,
                nextQuote = function(self, refresh) step(self, 1, refresh) end,
                prevQuote = function(self, refresh) step(self, -1, refresh) end,
            },
            setContentBounds = function(bounds) content_bounds = bounds end,
            refreshRow = function(dimen) refreshed[#refreshed + 1] = dimen end,
        })
        local body = widget[1]
        local first_content = body[1]
        body.dimen = { x = 10, y = 20, w = 400, h = 120 }
        content_bounds.set_shift(-7)

        assert.is_true(widget:onSwipeQuote(nil, { pos = { x = 40, y = 40 }, direction = "west" }))

        assert.are.equal(2, index)
        assert.are.equal(body, widget[1])
        assert.are_not.equal(first_content, body[1])
        assert.is_true(has_text('"Second."'))
        assert.are.equal(1, #refreshed)
        assert.are.same({ 10, 13, 400, 127 },
            { refreshed[1].x, refreshed[1].y, refreshed[1].w, refreshed[1].h })
    end)

    it("reports quote bounds independent of quote length", function()
        ZenSpec.unload("modules/library/home/widgets/quotes")
        local component = require("modules/library/home/widgets/quotes")
        local function bounds_for(text)
            local bounds
            component.build({
                width = 400,
                height = 120,
                config = { quotes = { show_author = true } },
                data = {
                    getCurrentQuote = function()
                        return { text = text, author = "Zen Tester" }
                    end,
                },
                setContentBounds = function(value) bounds = value end,
            })
            return {
                bounds.top,
                bounds.bottom,
                bounds.min_shift,
                bounds.max_shift,
            }
        end

        assert.are.same({ 37, 83, -37, 37 }, bounds_for("Short."))
        assert.are.same({ 37, 83, -37, 37 }, bounds_for("First\nSecond\nThird"))
        assert.are.same({ 37, 83, -37, 37 }, bounds_for("One\nTwo\nThree\nFour\nFive"))
    end)

    it("gives the bottom quote row a content-independent fixed height", function()
        ZenSpec.unload("modules/library/home/widgets/quotes")
        local component = require("modules/library/home/widgets/quotes")
        local quote_text = "Short."
        local ctx = {
            width = 400,
            config = {
                quotes = {
                    automatic_font_size = true,
                    max_font_size = 14,
                    show_author = true,
                },
            },
            data = {
                getCurrentQuote = function()
                    return { text = quote_text, author = "Zen Tester" }
                end,
            },
        }

        assert.is_function(component.preferredHeight)
        assert.is_nil(component.preferredHeight(ctx))
        ctx.is_last_row = true
        ctx.row_count = 2
        assert.is_nil(component.preferredHeight(ctx))
        ctx.row_count = 3
        local short_height = component.preferredHeight(ctx)
        quote_text = "A much longer quote\nthat spans\nseveral lines\nand used to resize the row."
        assert.are.equal(short_height, component.preferredHeight(ctx))
        assert.are.equal(36, short_height)
    end)

    it("seeds automatic quote sizing in the default home preset", function()
        ZenSpec.unload("modules/library/home/presets")
        local preset = require("modules/library/home/presets").defaultHomePage()
        assert.are.equal(10, preset.rows.capacity_units)
        assert.are.equal(2, preset.rows.layout_schema_version)
        assert.is_true(preset.modules.datetime.automatic_font_size)
        assert.are.equal(36, preset.modules.datetime.max_font_size)
        assert.are.equal(36, preset.modules.datetime.text_styles.time.font_size)
        assert.are.equal(12, preset.modules.datetime.text_styles.date.font_size)
        assert.is_nil(preset.font_size)
        assert.are.equal(16, preset.modules.stats_triplet.font_size)
        assert.is_nil(preset.modules.stats_triplet.font_size_override)
        assert.is_true(preset.modules.stats_triplet.automatic_font_size)
        assert.are.equal(18, preset.modules.stats_triplet.max_font_size)
        assert.is_true(preset.quotes.automatic_font_size)
        assert.are.equal(14, preset.quotes.max_font_size)
        assert.are.equal(12, preset.quotes.font_size)
        assert.are.equal("daily", preset.quotes.rotation)
        assert.are.same({ default = true }, preset.quotes.sources)
        assert.is_true(preset.quotes.show_author)
        assert.is_true(preset.quotes.show_title)
    end)

    it("uses the full quote widget height before reducing automatic font size", function()
        local textbox_creations = 0
        local layout_perf
        ZenSpec.replace("ui/widget/textboxwidget", {
            new = function(_self, values)
                textbox_creations = textbox_creations + 1
                local line_count = values.text:sub(1, 3) == "\226\128\148" and 1 or 2
                if values.text == '"A mostly full first line with one word below"'
                        and values.face.size >= 13 then
                    line_count = 3
                end
                if values.text == "A" then line_count = 1 end
                if values.text == "A\nA\nA" then line_count = 3 end
                local line_height = values.line_height or 0.3
                local line_height_px = math.floor(
                    values.face.size * (1 + line_height) + 0.5
                )
                local natural_h = line_count * line_height_px
                values.dimen = {
                    w = values.width,
                    h = values.height or natural_h,
                }
                values.getSize = function(self) return self.dimen end
                values.getBaseline = function() return math.floor(values.face.size * 0.8) end
                values.getLineHeight = function() return line_height_px end
                values.paintTo = function() end
                values.free = function() end
                created[#created + 1] = values
                return values
            end,
        })
        ZenSpec.unload("modules/library/home/widgets/quotes")
        local component = require("modules/library/home/widgets/quotes")
        local ctx = {
            width = 400,
            height = 66,
            config = {
                quotes = {
                    automatic_font_size = true,
                    max_font_size = 16,
                    show_author = true,
                },
            },
            data = {
                getCurrentQuote = function()
                    return {
                        text = "A mostly full first line with one word below",
                        author = "Author",
                    }
                end,
                recordQuoteLayout = function(_, elapsed_ms, cache_hit, probes)
                    layout_perf = {
                        elapsed_ms = elapsed_ms,
                        cache_hit = cache_hit,
                        probes = probes,
                    }
                end,
            },
        }
        component.build(ctx)

        local found = false
        for _i, child in ipairs(created) do
            if child.text == '"A mostly full first line with one word below"'
                    and child.height then
                assert.are.equal(14, child.face.size)
                assert.are.equal(0.15, child.line_height)
                assert.are.equal(48, child.height)
                found = true
                break
            end
        end
        assert.is_true(found)
        assert.is_number(layout_perf.elapsed_ms)
        assert.is_false(layout_perf.cache_hit)
        assert.is_true(layout_perf.probes < 20)

        local first_build_creations = textbox_creations
        component.build(ctx)
        assert.are.equal(2, textbox_creations - first_build_creations)
        assert.is_true(layout_perf.cache_hit)
        assert.are.equal(0, layout_perf.probes)
    end)

    it("controls quote authors and titles independently", function()
        local function render_attribution(show_author, show_title)
            created = {}
            ZenSpec.unload("modules/library/home/widgets/quotes")
            require("modules/library/home/widgets/quotes").build({
                width = 400,
                height = 100,
                config = {
                    quotes = {
                        show_author = show_author,
                        show_title = show_title,
                    },
                },
                data = {
                    getCurrentQuote = function()
                        return {
                            text = "Read deeply.",
                            author = "Zen Tester",
                            title = "The Test Book",
                        }
                    end,
                },
            })
        end

        render_attribution(true, false)
        assert.is_true(has_text("\226\128\148 Zen Tester"))
        assert.is_false(has_text("\226\128\148 Zen Tester,  The Test Book"))

        render_attribution(false, true)
        assert.is_true(has_text("\226\128\148 The Test Book"))
        assert.is_false(has_text("\226\128\148 Zen Tester"))
    end)

    it("renders the empty-history quote fallback without an author", function()
        ZenSpec.unload("modules/library/home/widgets/quotes")
        local component = require("modules/library/home/widgets/quotes")
        component.build({
            width = 400,
            height = 100,
            config = { quotes = { show_author = true } },
            data = { getCurrentQuote = function() return nil end },
        })

        assert.is_true(has_text('"No quote available."'))
        assert.is_false(has_text("\226\128\148 "))
    end)

    it("opens annotation quotes when tapped", function()
        ZenSpec.unload("modules/library/home/widgets/quotes")
        local opened
        local quote = {
            text = "Saved highlight",
            is_annotation = true,
            filepath = "/books/test.epub",
        }
        local component = require("modules/library/home/widgets/quotes")
        local widget = component.build({
            width = 400,
            height = 100,
            config = { quotes = { show_author = true } },
            data = {
                getCurrentQuote = function() return quote end,
                openQuote = function(_, selected)
                    opened = selected
                    return true
                end,
            },
        })

        assert.is_true(widget:onTapQuote(nil, { pos = { x = 40, y = 40 } }))
        assert.are.equal(quote, opened)
    end)

    it("shows up to three quote lines when the widget has room", function()
        ZenSpec.unload("modules/library/home/widgets/quotes")
        local component = require("modules/library/home/widgets/quotes")
        local content_bounds
        local widget = component.build({
            width = 400,
            height = 120,
            config = { quotes = { show_author = false, show_title = false } },
            data = {
                getCurrentQuote = function()
                    return { text = "First\nSecond\nThird\nFourth", author = "" }
                end,
            },
            setContentBounds = function(bounds) content_bounds = bounds end,
        })
        widget[1][1]:paintTo(nil, 0, 0)

        for _i, child in ipairs(created) do
            if child.text == '"First\nSecond\nThird\nFourth"' and child.height then
                assert.are.equal(36, child.height)
                assert.are.equal(42, child.paint_y)
                assert.are.same({ 43, 77 }, {
                    content_bounds.top,
                    content_bounds.bottom,
                })
                return
            end
        end
        assert.fail("quote widget was not created")
    end)

    it("shows a whole quote in a tile of its own height, smaller when it must", function()
        ZenSpec.unload("modules/library/home/widgets/quotes")
        local component = require("modules/library/home/widgets/quotes")
        local text = "First\nSecond\nThird\nFourth"
        local function shown(height)
            created = {}
            component.build({
                width = 400, height = height,
                config = { quotes = { show_author = false, show_title = false } },
                data = { getCurrentQuote = function() return { text = text, author = "" } end },
            })
            for _i, child in ipairs(created) do
                if child.text == '"' .. text .. '"' and child.height then return child end
            end
        end
        local tall, short = shown(160), shown(50)
        assert.are.equal(48, tall.height) -- four lines
        assert.are.equal(12, tall.face.size)
        assert.is_true(short.face.size < 12)
    end)

    it("stacks the stats in a tile about as tall as it is wide", function()
        ZenSpec.unload("modules/library/home/widgets/stats_triplet")
        local component = require("modules/library/home/widgets/stats_triplet")
        -- Dividers lie flat between stacked stats and stand between those side by side.
        local function flat_dividers(width, height, bounds)
            created = {}
            component.build({ width = width, height = height,
                config = { middle_stats_triplet = { "today_pages", "today_duration", "streak" } },
                data = { stats = {} }, setContentBounds = bounds })
            local n = 0
            for _i, child in ipairs(created) do
                if child.kind == "ui/widget/linewidget" and child.dimen.w > child.dimen.h then n = n + 1 end
            end
            return n
        end
        assert.are.equal(2, flat_dividers(300, 400))
        assert.are.equal(0, flat_dividers(600, 120))
        assert.are.equal(0, flat_dividers(300, 400, function() end)) -- a row Home shifts
    end)
end)
