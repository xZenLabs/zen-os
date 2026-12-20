-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

local State = require("common/core/state")
describe("home featured widget", function()
    local created
    local cover_calls
    local description_split
    local empty_sources
    local cover_ratio
    local html_content

    local function widget_class(kind)
        return {
            new = function(_, values)
                values = values or {}
                values.kind = kind
                local width = values.width
                local height = values.height
                if not width or not height then
                    local child_w, child_h = 0, 0
                    for _i, child in ipairs(values) do
                        local size = child.getSize and child:getSize() or child.dimen or {}
                        child_w = child_w + (size.w or 0)
                        child_h = math.max(child_h, size.h or 0)
                    end
                    width = width or (values.text and #values.text * 6) or child_w
                    height = height or child_h
                end
                values.dimen = values.dimen or { x = 0, y = 0, w = width or 1, h = height or 12 }
                values.getSize = values.getSize or function(self) return self.dimen end
                values.free = values.free or function(self) self.freed = true end
                if kind == "ui/widget/textboxwidget" and description_split
                        and values.text == description_split.text
                        and values.width == description_split.width
                        and values.height
                        and values.height_overflow_show_ellipsis == nil then
                    description_split.used = true
                    description_split.probe_line_height = values.line_height
                    description_split.probe_height = values.height
                    description_split.probe_heights = description_split.probe_heights or {}
                    table.insert(description_split.probe_heights, values.height)
                    local upper_end = description_split.upper_end
                    local lower_start = description_split.lower_start
                    if description_split.min_height
                            and values.height < description_split.min_height then
                        upper_end = description_split.short_upper_end
                        lower_start = description_split.short_lower_start
                    end
                    values.lines_per_page = 1
                    values.vertical_string_list = {
                        { offset = 1, end_offset = upper_end },
                        { offset = lower_start, end_offset = #values.text },
                    }
                end
                -- Unbounded text boxes report their lines at 6 px a character, like text widths.
                if kind == "ui/widget/textboxwidget" and values.text and values.width
                        and not values.height and not values.vertical_string_list then
                    values.vertical_string_list = {}
                    for i = 1, math.max(1, math.ceil(#values.text * 6 / values.width)) do
                        values.vertical_string_list[i] = {}
                    end
                end
                created[#created + 1] = values
                return values
            end,
        }
    end

    before_each(function()
        created = {}
        cover_calls = {}
        description_split = nil
        empty_sources = {}
        cover_ratio = 2 / 3
        html_content = nil
        State.set_opening_banner_cover = nil
        ZenSpec.replace("common/ui/background", { tile_bg = function(color) return color end })
        ZenSpec.replace("ffi/blitbuffer", {
            COLOR_BLACK = "black", COLOR_GRAY_5 = "gray5",
            COLOR_LIGHT_GRAY = "lightgray", COLOR_WHITE = "white",
        })
        ZenSpec.replace("ui/geometry", {
            new = function(_, values)
                function values:contains(pos)
                    return pos.x >= (self.x or 0) and pos.x < (self.x or 0) + self.w
                        and pos.y >= (self.y or 0) and pos.y < (self.y or 0) + self.h
                end
                return values
            end,
        })
        for _i, name in ipairs({
            "ui/widget/horizontalgroup", "ui/widget/horizontalspan",
            "ui/widget/linewidget",
            "ui/widget/textboxwidget", "ui/widget/textwidget",
            "ui/widget/verticalgroup", "ui/widget/verticalspan",
            "ui/widget/container/centercontainer", "ui/widget/container/framecontainer",
            "ui/widget/container/inputcontainer", "ui/widget/container/topcontainer",
        }) do
            ZenSpec.replace(name, widget_class(name))
        end
        ZenSpec.replace("ui/widget/htmlboxwidget", {
            new = function(_self, values)
                local widget = widget_class("ui/widget/htmlboxwidget"):new(values)
                widget.setContent = function(_widget, body, css, font_size, _xhtml, _no_fixes, font_root)
                    html_content = { body = body, css = css, font_size = font_size, font_root = font_root }
                end
                return widget
            end,
        })
        ZenSpec.replace("ui/gesturerange", widget_class("gesture"))
        ZenSpec.fake("device", {
            screen = {
                getWidth = function() return 800 end,
                getHeight = function() return 600 end,
            },
        })
        ZenSpec.replace("ui/font", {
            getFace = function(_, name, size) return { name = name, size = size or 12 } end,
        })
        ZenSpec.replace("util", {
            htmlToPlainTextIfHtml = function(text) return text:gsub("<.->", "") end,
            splitToChars = function(text)
                local chars = {}
                for char in text:gmatch(".") do chars[#chars + 1] = char end
                return chars
            end,
        })
        ZenSpec.replace("common/core/utils", { formatPageCount = function(pages) return pages .. " pages" end,
            htmlFontRoot = function(path) return "root:" .. path, path end })
        local function style_font(face, default)
            return face == "default" and (default or "LibraryFont") or face
        end
        ZenSpec.replace("common/ui/fonts/library_font", {
            getFontName = function() return "LibraryFont" end,
            resolveStyleFont = style_font,
            getStyleFace = function(face, size, default)
                return require("ui/font"):getFace(style_font(face, default), size)
            end,
            getScale = function() error("home widget used library font size") end,
            scaleValue = function() error("home widget used library font size") end,
        })
        ZenSpec.replace("modules/library/cover_art/cover_common", {
            uniform_height_for_width = function(width)
                return math.floor(width / cover_ratio)
            end,
            target_dims = function(_book, max_w, max_h)
                if max_h * cover_ratio <= max_w then
                    return math.floor(max_h * cover_ratio), max_h
                end
                return max_w, math.floor(max_w / cover_ratio)
            end,
            make_cover_widget = function(book, max_w, max_h, opts)
                cover_calls[#cover_calls + 1] = { book = book, max_w = max_w, max_h = max_h, opts = opts }
                local width, height
                if max_h * cover_ratio <= max_w then
                    width, height = math.floor(max_h * cover_ratio), max_h
                else
                    width, height = max_w, math.floor(max_w / cover_ratio)
                end
                cover_calls[#cover_calls].width, cover_calls[#cover_calls].height = width, height
                local cover = widget_class("cover"):new{ width = width, height = height }
                return cover, width, height
            end,
            make_empty_cover_widget = function(source, max_w, max_h, opts)
                empty_sources[#empty_sources + 1] = source
                cover_calls[#cover_calls + 1] = {
                    book = { is_empty_placeholder = true },
                    max_w = max_w,
                    max_h = max_h,
                    opts = opts,
                }
                local cover = widget_class("cover"):new{ width = 90, height = 135 }
                return cover, 90, 135
            end,
        })
        ZenSpec.fake("gettext")
        ZenSpec.unload("common/ui/widget_resources")
        ZenSpec.unload("common/ui/book_progress")
        ZenSpec.unload("modules/library/home/widgets/featured")
        ZenSpec.unload("modules/library/home/widgets/featured_common")
    end)

    local function has_text(expected)
        for _i, widget in ipairs(created) do
            if widget.text == expected then return true end
        end
        return false
    end

    local function text_widget(expected)
        for _i, widget in ipairs(created) do
            if widget.kind == "ui/widget/textboxwidget" and widget.text == expected and not widget.freed then return widget end
        end
    end

    local function progress_bar_width(left_text, right_text)
        for _i, widget in ipairs(created) do
            if widget.kind == "ui/widget/horizontalgroup"
                    and widget[1] and widget[1].text == left_text
                    and widget[5] and widget[5].text == right_text then
                return widget[3] and widget[3].dimen and widget[3].dimen.w
            end
        end
    end

    local function progress_bar_height(left_text, right_text)
        for _i, widget in ipairs(created) do
            if widget.kind == "ui/widget/horizontalgroup"
                    and widget[1] and widget[1].text == left_text
                    and widget[5] and widget[5].text == right_text then
                return widget[3] and widget[3].dimen and widget[3].dimen.h
            end
        end
    end

    it("renders the recent book cover, title, author, and description", function()
        local opened
        local actions
        local featured_cover_dims
        local book = {
            path = "/library/alpha.epub",
            title = "Alpha",
            authors = "Zen Author",
            series = "Zen Chronicles",
            series_index = 3,
            description = "<p>A deterministic description.</p>",
            status = "reading",
            percent = 0.25,
            pages = 120,
        }
        local Featured = require("modules/library/home/widgets/featured_common")
        local FeaturedComponent = require("modules/library/home/widgets/featured")
        assert.are.same({ units = 3.5 }, Featured.SIZE)
        assert.are.equal(369, FeaturedComponent.preferredHeight{ width = 600, module_cfg = {} })
        cover_ratio = 3 / 4
        assert.are.equal(330, FeaturedComponent.preferredHeight{ width = 600, module_cfg = {} })
        cover_ratio = 2 / 3
        assert.is_nil(FeaturedComponent.preferredHeight{
            width = 600,
            module_cfg = { wrap_description_text = true },
        })
        assert.are.equal(369, FeaturedComponent.preferredHeight{
            width = 600,
            module_cfg = { wrap_description_text = true },
            data = { getFeaturedBook = function() return nil end },
        })
        assert.is_nil(FeaturedComponent.preferredHeight{
            width = 600,
            module_cfg = { wrap_description_text = true },
            data = { getFeaturedBook = function(_self, _source, _order, metadata_only)
                assert.is_true(metadata_only)
                return { description = "Description that may overflow." }
            end },
        })
        assert.are.equal(369, FeaturedComponent.preferredHeight{
            width = 600,
            module_cfg = {
                wrap_description_text = true,
                show_description = false,
            },
        })
        local widget = Featured.build({
            width = 600,
            height = 220,
            face_label = { size = 12 },
            module_cfg = { show_description = true, progress_meta = { left = "percent", right = "total_pages" } },
            data = { getFeaturedBook = function(_, source, _order, _metadata_only, cover_dims)
                assert.are.equal("recently_read", source)
                featured_cover_dims = cover_dims
                return book
            end },
            setWidgetActions = function(value) actions = value end,
            openBook = function(path) opened = path end,
        }, "recently_read")

        assert.is_table(widget)
        assert.are.equal("ui/widget/container/topcontainer", widget[1].kind)
        assert.are.equal(1, #cover_calls)
        assert.are.equal(book, cover_calls[1].book)
        -- The provider gets the exact size make_cover_widget renders, to probe RenderCache.
        local rendered = cover_calls[1]
        assert.are.same({ w = rendered.width, h = rendered.height }, featured_cover_dims)
        assert.is_true(has_text("Alpha"))
        assert.equals("LibraryFont", text_widget("Alpha").face.name)
        assert.is_true(has_text("Zen Author"))
        assert.is_true(has_text("Zen Chronicles #3"))
        assert.is_true(text_widget("Zen Chronicles #3").face.size < text_widget("Zen Author").face.size)
        assert.is_true(has_text("A deterministic description."))
        assert.equals(16, text_widget("A deterministic description.").face.size)
        assert.is_true(text_widget("A deterministic description.").width < 600 - 8 * 2)
        for _i, text in ipairs({ "Alpha", "Zen Author", "Zen Chronicles #3", "A deterministic description." }) do
            local text_box = text_widget(text)
            assert.equals("left", text_box.alignment)
            assert.is_true(text_box.alignment_strict)
        end
        assert.is_true(has_text("25%"))
        assert.is_true(has_text("120 pages"))
        assert.is_true(actions.activate())
        assert.are.equal(book.path, opened)
    end)

    it("registers only its embedded status row for minute repaint", function()
        local refresh
        local repaint_widget
        local status_builds = 0
        local expected_regions = {{ x = 4, y = 0, w = 20, h = 14 }}
        local Featured = require("modules/library/home/widgets/featured_common")
        Featured.build({
            width = 600,
            height = 220,
            module_cfg = { show_status_bar = true },
            data = {
                getFeaturedBook = function()
                    return { path = "/library/alpha.epub", title = "Alpha", status = "new" }
                end,
            },
            buildStatusRow = function(width)
                status_builds = status_builds + 1
                return widget_class("status"):new{ width = width, height = 14 }
            end,
            statusRowRefreshRegions = function(previous, current)
                assert.is_table(previous)
                assert.is_table(current)
                return expected_regions
            end,
            registerClockRefresh = function(callback, target)
                refresh = callback
                repaint_widget = target
            end,
        }, "recently_read")

        assert.is_function(refresh)
        assert.are.equal("ui/widget/container/framecontainer", repaint_widget.kind)
        assert.are.equal(14, repaint_widget.height)
        local did_refresh, regions = refresh({ "time", "battery" })
        assert.is_true(did_refresh)
        assert.are.equal(expected_regions, regions)
        assert.are.equal(2, status_builds)
    end)

    it("caps the cover width and keeps the default layout at cover height", function()
        local Featured = require("modules/library/home/widgets/featured_common")
        local content_bounds
        Featured.build({
            width = 600,
            height = 600,
            module_cfg = {},
            data = {
                getFeaturedBook = function()
                    return { path = "/library/alpha.epub", title = "Alpha", status = "new" }
                end,
            },
            setContentBounds = function(bounds) content_bounds = bounds end,
        }, "recently_read")

        local content_w = 600 - 8 * 2
        local gap = math.max(4, math.floor(content_w * 0.025))
        assert.are.equal(math.floor((content_w - gap) * 0.40), cover_calls[1].max_w)

        local cover_w = math.floor((content_w - gap) * 0.40)
        local detail_w = content_w - cover_w - gap
        local detail_h = math.floor(cover_w * 3 / 2)
        local detail
        for _i, widget in ipairs(created) do
            if widget.kind == "ui/widget/container/framecontainer"
                    and widget.width == detail_w then
                detail = widget
            end
        end
        assert.is_table(detail)
        assert.are.equal(detail_h, detail.height)
        assert.is_true(content_bounds.bottom < 600)
    end)

    it("keeps the same top inset across featured row heights, a title nearer the top", function()
        local Featured = require("modules/library/home/widgets/featured_common")
        local tops = {}
        for _i, case in ipairs({ { 220, false }, { 600, false }, { 600, true } }) do
            local height, titled = case[1], case[2]
            Featured.build({
                width = 600,
                height = height,
                module_cfg = { show_title = titled },
                data = {
                    getFeaturedBook = function()
                        return { path = "/library/alpha.epub", title = "Alpha", status = "new" }
                    end,
                },
                setContentBounds = function(bounds)
                    tops[#tops + 1] = bounds.top
                end,
            }, "recently_read")
        end

        assert.are.same({ 12, 12, 0 }, tops)
    end)

    it("titles the book by its source where the cover leaves room, and not when turned off", function()
        local Featured = require("modules/library/home/widgets/featured_common")
        local function build(height, source, module_cfg)
            created = {}
            Featured.build({
                width = 600, height = height, module_cfg = module_cfg or {},
                data = { getFeaturedBook = function()
                    return { path = "/library/alpha.epub", title = "Alpha", status = "reading", percent = 0.25 }
                end },
            }, source)
        end
        local function shown(text)
            for _i, widget in ipairs(created) do
                if widget.text == text and not widget.freed then return true end
            end
            return false
        end
        build(600, "recently_read")
        assert.is_true(shown("Currently reading"))
        build(600, "to_be_read")
        assert.is_true(shown("To be read"))
        build(600, "recently_read", { show_title = false })
        assert.is_false(shown("Currently reading"))
        build(200, "recently_read") -- the cover fills the height
        assert.is_false(shown("Currently reading"))
    end)

    it("wraps actual description overflow below the cover when enabled", function()
        local description = "Upper text fascinating science.\nLower continuation fills the remaining width."
        description_split = {
            text = description,
            width = 342,
            min_height = 317,
            short_upper_end = 10,
            short_lower_start = 12,
            upper_end = 31,
            lower_start = 32,
        }
        local Featured = require("modules/library/home/widgets/featured_common")
        Featured.build({
            width = 600,
            height = 600,
            module_cfg = {
                wrap_description_text = true,
                show_title = false,
                progress_meta = { left = "percent", right = "total_pages" },
            },
            data = {
                getFeaturedBook = function()
                    return {
                        path = "/library/alpha.epub",
                        title = "Alpha",
                        description = description,
                        status = "reading",
                        percent = 0.25,
                        pages = 120,
                    }
                end,
            },
        }, "recently_read")

        local top_row
        for _i, widget in ipairs(created) do
            if widget.kind == "ui/widget/horizontalgroup"
                    and widget[1] and widget[1].kind == "cover" then
                top_row = widget
            end
        end
        assert.is_table(top_row)
        assert.is_true(description_split.used)
        assert.is_nil(description_split.probe_line_height)
        assert.are.same({ 296, 317 }, description_split.probe_heights)
        assert.are.equal(342, text_widget("Upper text fascinating science.").width)
        assert.are.equal(584, text_widget("Lower continuation fills the remaining width.").width)
        assert.are.equal(201, text_widget("Lower continuation fills the remaining width.").height)
        assert.are.equal(490, progress_bar_width("25%", "120 pages"))
        assert.are.equal(10, progress_bar_height("25%", "120 pages"))
    end)

    it("keeps the description and progress beside the cover by default", function()
        local description = "Upper text fascinating science. Lower continuation fills the remaining width."
        description_split = {
            text = description,
            width = 342,
            upper_end = 31,
            lower_start = 32,
        }
        local Featured = require("modules/library/home/widgets/featured_common")
        local ctx = {
            width = 600,
            height = 600,
            setContentBounds = function() end, -- a row Home shifts
            module_cfg = {
                progress_meta = { left = "percent", right = "total_pages" },
            },
            data = {
                getFeaturedBook = function()
                    return {
                        path = "/library/alpha.epub",
                        title = "Alpha",
                        description = description,
                        status = "reading",
                        percent = 0.25,
                        pages = 120,
                    }
                end,
            },
        }
        Featured.build(ctx, "recently_read")

        assert.is_nil(description_split.used)
        assert.are.equal(342, text_widget(description).width)
        assert.are.equal(258, progress_bar_width("25%", "120 pages"))

        -- In a tile of its own height the rest goes under the cover.
        ctx.setContentBounds = nil
        Featured.build(ctx, "recently_read")
        assert.is_true(description_split.used)
    end)

    it("keeps an enabled fitting description and progress beside the cover", function()
        local Featured = require("modules/library/home/widgets/featured_common")
        Featured.build({
            width = 600,
            height = 600,
            module_cfg = {
                wrap_description_text = true,
                progress_meta = { left = "percent", right = "total_pages" },
            },
            data = {
                getFeaturedBook = function()
                    return {
                        path = "/library/alpha.epub",
                        title = "Alpha",
                        description = "Short description.",
                        status = "reading",
                        percent = 0.25,
                        pages = 120,
                    }
                end,
            },
        }, "recently_read")

        assert.are.equal(342, text_widget("Short description.").width)
        assert.are.equal(258, progress_bar_width("25%", "120 pages"))
    end)

    it("applies the configured series text style independently", function()
        local Featured = require("modules/library/home/widgets/featured_common")
        Featured.build({
            width = 600,
            height = 220,
            face_label = { size = 12 },
            module_cfg = {
                text_styles = {
                    series = { font_face = "SeriesFont", font_size = 14, bold = true },
                },
            },
            data = {
                getFeaturedBook = function()
                    return {
                        path = "/library/alpha.epub",
                        title = "Alpha",
                        authors = "Zen Author",
                        series = "Zen Chronicles",
                        series_index = 3,
                        status = "new",
                    }
                end,
            },
        }, "recently_read")

        local series = text_widget("Zen Chronicles #3")
        assert.is_table(series)
        assert.equals("SeriesFont", series.face.name)
        assert.is_true(series.bold)
    end)

    it("shows Rakuyomi's chapter label below the series title", function()
        local Featured = require("modules/library/home/widgets/featured_common")
        Featured.build({
            width = 600, height = 220, face_label = { size = 12 }, module_cfg = {},
            data = { getFeaturedBook = function()
                return { path = "/data/rakuyomi/tmpfs/chapter.cbz", title = "Series title",
                    authors = "", chapter_label = "Ch. 12.5", series_index = 12.5, status = "reading" }
            end },
        }, "recently_read")
        assert.is_table(text_widget("Series title"))
        assert.is_table(text_widget("Ch. 12.5"))
    end)

    it("hides author and series independently", function()
        local Featured = require("modules/library/home/widgets/featured_common")
        Featured.build({
            width = 600,
            height = 220,
            module_cfg = { show_author = false, show_series = false },
            data = {
                getFeaturedBook = function()
                    return {
                        path = "/library/alpha.epub",
                        title = "Alpha",
                        authors = "Zen Author",
                        series = "Zen Chronicles",
                        series_index = 3,
                        status = "new",
                    }
                end,
            },
        }, "recently_read")

        assert.is_false(has_text("Zen Author"))
        assert.is_false(has_text("Zen Chronicles #3"))
    end)

    it("justifies plain descriptions", function()
        local Featured = require("modules/library/home/widgets/featured_common")
        Featured.build({
            width = 600,
            height = 220,
            module_cfg = { justify_description_text = true },
            data = {
                getFeaturedBook = function()
                    return {
                        path = "/library/alpha.epub",
                        title = "Alpha",
                        description = "A justified description.",
                        status = "new",
                    }
                end,
            },
        }, "recently_read")

        assert.is_true(text_widget("A justified description.").justified)
    end)

    it("renders wrapped description HTML intact when enabled", function()
        description_split = {
            text = "A formatted description.",
            width = 342,
            upper_end = 5,
            lower_start = 7,
        }
        local Featured = require("modules/library/home/widgets/featured_common")
        Featured.build({
            width = 600,
            height = 600,
            module_cfg = {
                format_description_html = true,
                justify_description_text = true,
                wrap_description_text = true,
                text_styles = {
                    description = { font_face = "/fonts/Description.ttf", font_size = 16 },
                },
            },
            data = {
                getFeaturedBook = function()
                    return {
                        path = "/library/alpha.epub",
                        title = "Alpha",
                        description = "<p>A <strong>formatted</strong> description.</p>",
                        status = "new",
                    }
                end,
            },
        }, "recently_read")

        assert.is_true(description_split.used)
        assert.are.equal("<p>A <strong>formatted</strong> description.</p>", html_content.body)
        assert.matches("/fonts/Description%.ttf", html_content.css)
        assert.are.equal("root:/fonts/Description.ttf", html_content.font_root)
        assert.matches("text%-align: justify", html_content.css)
        assert.are.equal(16, html_content.font_size)
    end)

    it("uses the configured unified source", function()
        local requested_source
        local Featured = require("modules/library/home/widgets/featured_common")
        Featured.build({
            width = 600,
            height = 220,
            module_cfg = { default_source = { kind = "to_be_read" } },
            data = {
                getFeaturedBook = function(_, source)
                    requested_source = source
                    return nil
                end,
            },
        })

        assert.are.equal("to_be_read", requested_source)
        assert.are.same({ "to_be_read" }, empty_sources)
    end)

    it("applies the configured progress-label text style", function()
        local Featured = require("modules/library/home/widgets/featured_common")
        Featured.build({
            width = 600,
            height = 220,
            module_cfg = {
                progress_meta = { left = "percent", right = "total_pages" },
                text_styles = {
                    progress = { font_face = "ProgressFont", font_size = 12, bold = true },
                },
            },
            data = {
                getFeaturedBook = function()
                    return {
                        path = "/library/alpha.epub",
                        title = "Alpha",
                        status = "reading",
                        percent = 0.25,
                        pages = 120,
                    }
                end,
            },
        }, "recently_read")

        local labels = 0
        for _i, widget in ipairs(created) do
            if widget.text == "25%" or widget.text == "120 pages" then
                labels = labels + 1
                assert.equals("ProgressFont", widget.face.name)
                assert.equals(8, widget.face.size)
                assert.is_true(widget.bold)
            end
        end
        assert.equals(2, labels)
    end)

    it("places end-of-book pages below status without percent read, with navigation below both", function()
        local navigation
        local progress_bar = spy.on(require("common/ui/book_progress"), "bar")
        require("modules/library/home/widgets/featured_common").build{
            width = 600, height = 220,
            module_cfg = { show_description = false, progress_meta = { left = "percent", right = "current_total" },
                text_styles = require("modules/reader/end_book/data").FEATURED_TEXT_STYLES },
            showBookStatus = true,
            data = { getFeaturedBook = function()
                return { path = "book", title = "Book", status = "complete", percent = 1,
                    pages = 120, current_page = 120, description = "Finished reading" }
            end },
            buildNavigationRow = function(width)
                navigation = widget_class("navigation"):new{ width = width, height = 40 }
                return navigation
            end,
        }
        assert.is_true(has_text("120 pages"))
        assert.is_false(has_text("100% read"))
        assert.is_false(has_text("120 / 120"))
        assert.spy(progress_bar).was_not_called()
        assert.is_true(has_text("Finished"))
        assert.is_false(has_text("Finished reading"))
        local status_widget
        for _i, widget in ipairs(created) do
            if widget.text == "Finished" then status_widget = widget end
        end
        assert.equals(text_widget("120 pages").face.size, status_widget.face.size)
        local cover_width = math.min(cover_calls[1].max_w, math.floor(cover_calls[1].max_h * cover_ratio))
        assert.is_true(navigation:getSize().w < 584 - cover_width)
        local found = false
        for _i, widget in ipairs(created) do
            if widget.kind == "ui/widget/verticalgroup" and widget[#widget] == navigation then
                found = true
                assert.equals("Book", widget[1].text)
                assert.equals(widget[1].width, navigation:getSize().w)
                local progress_index
                for index, child in ipairs(widget) do
                    if child.text == "120 pages" then progress_index = index end
                end
                assert.is_truthy(progress_index)
                assert.equals("Finished", widget[progress_index - 1][1].text)
                assert.equals("ui/widget/textboxwidget", widget[progress_index].kind)
                assert.equals(navigation:getSize().w, widget[progress_index].width)
                assert.equals("ui/widget/linewidget", widget[progress_index + 2].kind)
                assert.equals(navigation:getSize().w, widget[progress_index + 2]:getSize().w)
                assert.is_true(math.abs(widget[progress_index - 2].width - widget[progress_index + 1].width) <= 1)
                assert.equals(navigation, widget[progress_index + 3])
                assert.is_true(progress_index < #widget)
                assert.is_true(navigation:getSize().h + widget[progress_index]:getSize().h <= cover_calls[1].max_h)
            end
        end
        assert.is_true(found)
    end)

    it("styles end-screen status independently and uses Progress size for completion and pages", function()
        require("modules/library/home/widgets/featured_common").build{
            width = 600, height = 400, showBookStatus = true,
            module_cfg = { show_description = false, text_styles = {
                author = { font_size = 9 },
                status = { font_face = "StatusFont", font_size = 15, bold = false },
                progress = { font_face = "ProgressFont", font_size = 14, bold = true },
            } },
            data = { getFeaturedBook = function()
                return { path = "book", title = "Book", authors = "Author", status = "complete", percent = 1, pages = 120 }
            end },
        }
        local status_widget, progress
        for _i, widget in ipairs(created) do
            if widget.text == "Finished" then status_widget = widget end
            if widget.text == "120 pages" then progress = widget end
        end
        assert.equals("StatusFont", status_widget.face.name)
        assert.is_false(status_widget.bold)
        assert.equals(34, status_widget.face.size)
        assert.equals("ProgressFont", progress.face.name)
        assert.equals(32, progress.face.size)
        assert.is_true(progress.bold)
    end)

    it("uses saved progress and stable page totals for the end-screen text, including Preview", function()
        local progress_bar = spy.on(require("common/ui/book_progress"), "bar")
        require("modules/library/home/widgets/featured_common").build{
            width = 600, height = 220, showBookStatus = true,
            module_cfg = { progress_meta = { left = "time_left", right = "current_total" } },
            data = { getFeaturedBook = function()
                return { path = "book", title = "Book", status = "reading", percent = 0.254,
                    pages = 200, stable_pages = 120, stable_current_page = 30 }
            end },
        }
        assert.is_true(has_text("120 pages"))
        assert.spy(progress_bar).was_not_called()
    end)

    it("uses context-menu status icons and larger end-screen text without changing Home", function()
        local Featured = require("modules/library/home/widgets/featured_common")
        local icons = require("common/ui/icons/inline_icon_map")
        local ctx = { width = 600, height = 400, fitToBounds = true,
            module_cfg = { show_description = false, show_progress = false },
            data = { getFeaturedBook = function()
                return { path = "book", title = "Book", authors = "Author", status = "complete" }
            end },
        }
        Featured.build(ctx)
        local home_title_size = text_widget("Book").face.size
        assert.is_false(has_text(icons.finished))
        for _i, status in ipairs({
            { "new", "Unread", "status" }, { "reading", "Reading", "reading" },
            { "tbr", "To Be Read", "tbr" }, { "abandoned", "On hold", "on_hold" },
            { "complete", "Finished", "finished" },
        }) do
            created = {}
            ctx.showBookStatus = true
            ctx.data.getFeaturedBook = function()
                return { path = "book", title = "Book", authors = "Author", status = status[1] }
            end
            Featured.build(ctx)
            assert.is_true(has_text(icons[status[3]]))
            assert.is_true(has_text(status[2]))
            local status_row
            for _j, widget in ipairs(created) do
                if widget.kind == "ui/widget/horizontalgroup" and widget[1] and widget[1].text == status[2] then
                    status_row = widget
                end
            end
            assert.is_truthy(status_row)
            assert.equals(icons[status[3]], status_row[3].text)
            assert.is_true(text_widget("Book").face.size > home_title_size)
            local separator
            for _j, widget in ipairs(created) do
                if widget.kind == "ui/widget/linewidget" then separator = widget end
            end
            assert.is_truthy(separator)
            assert.are.equal(1, separator:getSize().h)
        end
    end)

    it("uses saved progress with stable page labels", function()
        local BookProgress = require("common/ui/book_progress")
        local progress_bar = spy.on(BookProgress, "bar")
        local Featured = require("modules/library/home/widgets/featured_common")
        Featured.build({
            width = 600,
            height = 220,
            module_cfg = { progress_meta = { left = "percent", right = "current_total" } },
            data = {
                getFeaturedBook = function()
                    return {
                        path = "/library/alpha.epub",
                        title = "Alpha",
                        status = "reading",
                        percent = 0.25,
                        stable_current_page = 45,
                        stable_pages = 120,
                        stable_current_label = "45",
                        stable_last_label = "120",
                    }
                end,
            },
        }, "recently_read")

        assert.is_true(has_text("25%"))
        assert.is_true(has_text("45 / 120"))
        assert.spy(progress_bar).was_called_with(0.25,
            progress_bar_width("25%", "45 / 120"),
            progress_bar_height("25%", "45 / 120"), nil) -- no accent: the gray fill
    end)

    it("hides the complete progress row when disabled", function()
        local Featured = require("modules/library/home/widgets/featured_common")
        Featured.build({
            width = 600,
            height = 220,
            module_cfg = {
                show_progress = false,
                progress_meta = { left = "percent", right = "total_pages" },
            },
            data = {
                getFeaturedBook = function()
                    return {
                        path = "/library/alpha.epub",
                        title = "Alpha",
                        status = "reading",
                        percent = 0.25,
                        pages = 120,
                    }
                end,
            },
        }, "recently_read")

        assert.is_false(has_text("25%"))
        assert.is_false(has_text("120 pages"))
        assert.is_nil(progress_bar_width("25%", "120 pages"))
    end)

    it("hides the progress row when progress is unknown, but not at 0%", function()
        local Featured = require("modules/library/home/widgets/featured_common")
        local progress_bar = spy.on(require("common/ui/book_progress"), "bar")
        local function build(percent, progress_meta)
            created = {}
            Featured.build({
                width = 600,
                height = 220,
                module_cfg = { progress_meta = progress_meta
                    or { left = "percent", right = "total_pages" } },
                data = { getFeaturedBook = function()
                    return { path = "/library/alpha.epub", title = "Alpha",
                        status = "complete", percent = percent, pages = 120 }
                end },
            }, "recently_read")
        end

        build(nil)
        assert.is_false(has_text("0%"))
        assert.is_false(has_text("120 pages"))
        build(nil, { left = "off", right = "off" })
        assert.spy(progress_bar).was_not_called()
        build(0)
        assert.is_truthy(progress_bar_width("0%", "120 pages"))
        build(0.4)
        assert.is_truthy(progress_bar_width("40%", "120 pages"))
    end)

    it("supplies the featured cover before opening its book", function()
        local captured_cover
        State.set_opening_banner_cover = function(cover)
            captured_cover = cover
        end
        local book = { path = "/library/alpha.epub", title = "Alpha" }
        local actions
        local Featured = require("modules/library/home/widgets/featured_common")
        Featured.build({
            width = 600,
            height = 220,
            face_label = { size = 12 },
            module_cfg = {},
            data = { getFeaturedBook = function() return book end },
            setWidgetActions = function(value) actions = value end,
            openBook = function() end,
        }, "recently_read")

        assert.is_true(actions.activate())
        assert.are.equal(cover_calls[1].book, book)
        assert.is_not_nil(captured_cover)
    end)

    it("opens only the cover image when the end-of-book handler is supplied", function()
        require("device").isTouchDevice = function() return true end
        local opened = 0
        local widget = require("modules/library/home/widgets/featured_common").build{
            width = 600, height = 220, module_cfg = { interactive = false },
            data = { getFeaturedBook = function() return { path = "book", title = "Book" } end },
            openBook = function() error("end-of-book cover opened the book") end,
            openCover = function() opened = opened + 1; return true end,
        }
        assert.is_function(widget.onTapFeatured)
        for _i, child in ipairs(created) do
            if child.kind == "cover" then child.dimen = require("ui/geometry"):new(child.dimen) end
        end
        assert.is_true(widget:onTapFeatured(nil, { pos = { x = 1, y = 1 }, time = 0 }))
        assert.are.equal(1, opened)
        assert.is_true(widget:onTapFeatured(nil, { pos = { x = 500, y = 1 }, time = 0 }))
        assert.are.equal(1, opened)
    end)

    it("renders an empty recent-history state", function()
        local Featured = require("modules/library/home/widgets/featured_common")
        local widget = Featured.build({
            width = 500,
            height = 180,
            face_label = { size = 12 },
            module_cfg = {},
            data = { getFeaturedBook = function() return nil end },
        }, "recently_read")

        assert.is_table(widget)
        assert.are.same({ "recently_read" }, empty_sources)
        assert.are.equal(1, #cover_calls)
    end)
end)
