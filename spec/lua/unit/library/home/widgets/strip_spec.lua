-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Home strip: books, badges and cover layout.
describe("home strip widget", function()
    local fx = require("fixtures/home_strip")()

    it("loads recent books, renders strip titles, and exposes open actions", function()
        local book = { path = "/library/alpha.epub", title = "Alpha", authors = "Zen Author" }
        local requested
        local focus_target
        local opened
        local context_args
        local Strip = require("modules/library/home/widgets/strip")
        assert.are.same({ units = 2.5 }, Strip.size)
        local widget = Strip.build({
            width = 600,
            height = 160,
            face_label = { size = 12 },
            component_id = "strip",
            module_cfg = { count = 4, interactive = true, show_strip_titles = true },
            data = {
                getBooksForStrip = function(_, source, count, order, component_id)
                    requested = { source, count, order, component_id }
                    return { book }
                end,
            },
            registerHomeFocusTarget = function(target, child)
                focus_target = target
                return child
            end,
            openBook = function(path) opened = path end,
            showBookMenu = function(path, source)
                context_args = { path, source }
                return true
            end,
        })

        assert.is_table(widget)
        assert.are.equal("ui/widget/container/centercontainer", widget[1][1].kind)
        assert.are.equal("ui/widget/container/centercontainer", widget[1][1][1].kind)
        assert.are.same({ "recently_read", 4, "default", "strip" }, requested)
        assert.are.same({ book }, fx.cover_books)
        assert.is_true(fx.has_text("Alpha"))
        assert.are.same({ 16 }, fx.library_font_sizes)
        assert.are.equal("book:/library/alpha.epub", focus_target.key)
        assert.is_true(focus_target.activate())
        assert.are.equal(book.path, opened)
        assert.is_true(focus_target.context())
        assert.are.same({ book.path, "recently_read" }, context_args)
    end)

    it("opens cover images in Preview without opening books or showing a banner", function()
        fx.touch_device = true
        fx.State.set_opening_banner_cover = function() error("Preview showed an opening banner") end
        local opened, target
        local ctx = {
            width = 600, height = 300, component_id = "strip", module_cfg = { count = 4 },
            data = { getBooksForStrip = function() return { { path = "/library/book.epub" } } end },
            openBook = function() error("Preview opened a book") end,
            openCover = function(path) opened = path; return true end,
            registerHomeFocusTarget = function(focus, child) target = focus; return child end,
        }
        local Strip = require("modules/library/home/widgets/strip")
        Strip.build(ctx)
        for _i, widget in ipairs(fx.created) do
            if widget.onTapCover then
                widget.dimen.contains = function() return true end
                assert.is_true(widget:onTapCover(nil, { pos = { x = 1, y = 1 }, time = 1 }))
            end
        end
        assert.are.equal("/library/book.epub", opened)
        opened = nil
        assert.is_true(target.activate())
        assert.are.equal("/library/book.epub", opened)
        ctx.openCover = nil
        ctx.skipOpeningBanner = true
        ctx.openBook = function(path) opened = path end
        Strip.build(ctx)
        opened = nil
        assert.is_true(target.activate())
        assert.are.equal("/library/book.epub", opened)
        fx.State.set_opening_banner_cover = nil
    end)

    it("dims finished covers even when strip badges are hidden", function()
        rawset(_G, "ZEN_SPEC_PLUGIN", {
            config = {
                browser_cover_badges = { dim_finished_books = true },
            },
        })
        fx.cover_frame_border = 2
        local Strip = require("modules/library/home/widgets/strip")
        Strip.build({
            width = 600,
            height = 300,
            component_id = "strip",
            module_cfg = {
                count = 3,
                interactive = false,
                show_badges = false,
            },
            data = {
                getBooksForStrip = function()
                    return {{ path = "/library/finished.epub", status = "complete" }}
                end,
            },
        })

        local dimmed
        local expected
        for _i, widget in ipairs(fx.created) do
            if widget.kind == "cover" then
                expected = {
                    12, 22,
                    widget.dimen.w - 2 * widget.bordersize,
                    widget.dimen.h - 2 * widget.bordersize,
                    0.4,
                }
                widget:paintTo({
                    lightenRect = function(_bb, x, y, w, h, factor)
                        dimmed = { x, y, w, h, factor }
                    end,
                }, 10, 20)
                assert.are.equal("gray6", widget._zen_cover_border_color)
                break
            end
        end
        assert.are.same(expected, dimmed)
    end)

    it("shows enabled status badges on dimmed finished covers", function()
        rawset(_G, "ZEN_SPEC_PLUGIN", {
            config = {
                browser_cover_badges = {
                    dim_finished_books = true,
                    show_mosaic_progress = true,
                },
            },
        })
        local Strip = require("modules/library/home/widgets/strip")
        Strip.build({
            width = 600,
            height = 300,
            component_id = "strip",
            module_cfg = { count = 3, interactive = false, show_badges = true },
            data = {
                getBooksForStrip = function()
                    return {{ path = "/library/finished.epub", status = "complete" }}
                end,
            },
        })

        local badge_rects = 0
        for _i, widget in ipairs(fx.created) do
            if widget.kind == "cover" then
                widget:paintTo({
                    lightenRect = function() end,
                    paintRect = function() end,
                    paintRectRGB32 = function() badge_rects = badge_rects + 1 end,
                }, 0, 0)
                break
            end
        end
        assert.is_true(badge_rects > 0)
    end)

    it("leaves the rounded cover border to the shared painter after a new banner", function()
        rawset(_G, "ZEN_SPEC_PLUGIN", {
            config = {
                features = { browser_cover_rounded_corners = true },
                browser_cover_badges = { show_new_banner = true },
            },
        })
        fx.cover_frame_border = 2
        local banners = 0
        ZenSpec.replace("modules/library/cover_art/corner_banner", {
            paint = function() banners = banners + 1 end,
        })
        require("modules/library/home/widgets/strip").build{
            width = 600, height = 300, component_id = "strip",
            module_cfg = { count = 3, interactive = false, show_badges = true },
            data = { getBooksForStrip = function()
                return {{ path = "/book.epub", status = "new" }}
            end },
        }
        local rectangles = 0
        for _i, widget in ipairs(fx.created) do
            if widget.kind == "cover" then
                widget:paintTo({ paintRect = function() rectangles = rectangles + 1 end }, 10, 20)
            end
        end

        assert.are.equal(1, banners)
        assert.are.equal(0, rectangles)
    end)

    it("resizes cached badge fonts when the badge size changes", function()
        local config = {
            browser_cover_badges = { show_mosaic_progress = true },
            browser_page_count = { show_page_count = true },
            browser_series_badge = { show_series_badge = true },
        }
        rawset(_G, "ZEN_SPEC_PLUGIN", { config = config })
        require("modules/library/home/widgets/strip").build{
            width = 600, height = 300, component_id = "strip",
            module_cfg = { count = 3, interactive = false, show_badges = true },
            data = { getBooksForStrip = function()
                return {{ path = "/book.epub", status = "reading", percent = 0.45,
                    pages = 120, series_index = 2 }}
            end },
        }
        local cover
        for _i, widget in ipairs(fx.created) do
            if widget.kind == "cover" then cover = widget; break end
        end
        assert.is_table(cover)
        local bb = { paintRect = function() end, paintRectRGB32 = function() end }
        for _i, preset in ipairs({
            { "compact", 7 }, { "normal", 8 }, { "large", 9 }, { "extra_large", 11 },
        }) do
            config.browser_cover_badges.badge_size = preset[1]
            cover:paintTo(bb, 0, 0)
            local fonts = {}
            for _j, widget in ipairs(fx.created) do
                if widget.kind == "ui/widget/textwidget" and not widget.free_calls then
                    fonts[widget.text] = widget.face.size
                end
            end
            assert.are.equal(preset[2], fonts["45%"])
            assert.are.equal(preset[2], fonts["120"])
            assert.are.equal(preset[2], fonts["#2"])
        end
    end)

    it("refits the series badge when the badge size changes with an explicit font size", function()
        local config = {
            browser_cover_badges = { badge_font_size = 10 },
            browser_series_badge = { show_series_badge = true },
        }
        rawset(_G, "ZEN_SPEC_PLUGIN", { config = config })
        require("modules/library/home/widgets/strip").build{
            width = 600, height = 300, component_id = "strip",
            module_cfg = { count = 3, interactive = false, show_badges = true },
            data = { getBooksForStrip = function()
                return {{ path = "/book.epub", status = "reading", percent = 0.45,
                    pages = 120, series_index = 123 }}
            end },
        }
        local cover
        for _i, widget in ipairs(fx.created) do
            if widget.kind == "cover" then cover = widget; break end
        end
        assert.is_table(cover)
        local function painted_series_size()
            for _i, widget in ipairs(fx.created) do
                if widget.kind == "ui/widget/textwidget" and not widget.free_calls
                        and (widget.text == "123" or widget.text == "#123") then
                    return widget.face.size
                end
            end
        end
        local bb = { paintRect = function() end, paintRectRGB32 = function() end }

        -- The larger circle holds "123" without the "#" at the requested size.
        config.browser_cover_badges.badge_size = "extra_large"
        cover:paintTo(bb, 0, 0)
        assert.are.equal(10, painted_series_size())

        -- Shrinking the badge keeps the requested size, so only the fit width can
        -- tell the cached label that it no longer fits this circle.
        config.browser_cover_badges.badge_size = "compact"
        cover:paintTo(bb, 0, 0)
        assert.are.equal(7, painted_series_size())
    end)

    describe("icon pack badge icons", function()
        local pack_icons, icon_paints
        local bb = { paintRect = function() end, paintRectRGB32 = function() end }
        local function strip_cover(cover_badges, status)
            pack_icons, icon_paints = {}, {}
            ZenSpec.replace("common/ui/icons/badge_icon", {
                paintPack = function(_bb, name, cx, cy, size)
                    local icon = pack_icons[name]
                    if not icon then return false end
                    icon_paints[#icon_paints + 1] = { name = name, icon = icon, cx = cx, cy = cy, size = size }
                    return icon ~= "/broken.svg"
                end,
            })
            ZenSpec.unload("modules/library/home/widgets/strip_common")
            ZenSpec.unload("modules/library/home/widgets/strip_common/paint")
            ZenSpec.unload("modules/library/home/widgets/strip")
            rawset(_G, "ZEN_SPEC_PLUGIN", { config = { browser_cover_badges = cover_badges } })
            require("modules/library/home/widgets/strip").build{
                width = 600, height = 300, component_id = "strip",
                module_cfg = { count = 3, interactive = false, show_badges = true },
                data = { getBooksForStrip = function()
                    return {{ path = "/book.epub", status = status or "reading", percent = 0.45, is_fav = true }}
                end },
            }
            for _i, widget in ipairs(fx.created) do
                if widget.kind == "cover" then return widget end
            end
        end

        it("draw the favorite badge from the icon pack's favorite_badge when it has one", function()
            local cover = strip_cover({ show_favorite_badge = true })
            cover:paintTo(bb, 0, 0)
            assert.are.same({}, icon_paints)
            assert.is_true(fx.has_text("☆"))

            fx.created = {}
            cover = strip_cover({ show_favorite_badge = true })
            pack_icons.favorite_badge = "/pack/favorite_badge.svg"
            cover:paintTo(bb, 0, 0)
            assert.are.equal(1, #icon_paints)
            assert.are.equal("/pack/favorite_badge.svg", icon_paints[1].icon)
            assert.is_true(icon_paints[1].size > 0)
            assert.is_false(fx.has_text("☆"))

            -- An icon that can't be drawn: the star after all.
            pack_icons.favorite_badge = "/broken.svg"
            cover:paintTo(bb, 0, 0)
            assert.is_true(fx.has_text("☆"))
        end)

        it("draw the read status badge from the icon pack's status icons when it has them", function()
            local icons = require("common/ui/icons/inline_icon_map")
            for _i, case in ipairs({
                { status = "complete", name = "complete_badge" },
                { status = "tbr", name = "tbr_badge", glyph = icons.tbr },
                { status = "abandoned", name = "on_hold_badge", glyph = icons.on_hold },
            }) do
                fx.created = {}
                local cover = strip_cover({ show_mosaic_progress = true }, case.status)
                cover:paintTo(bb, 0, 0)
                assert.are.same({}, icon_paints)
                if case.glyph then assert.is_true(fx.has_text(case.glyph)) end

                fx.created = {}
                cover = strip_cover({ show_mosaic_progress = true }, case.status)
                pack_icons[case.name] = "/pack/" .. case.name .. ".svg"
                cover:paintTo(bb, 0, 0)
                assert.are.equal(1, #icon_paints)
                assert.are.equal(case.name, icon_paints[1].name)
                assert.is_true(icon_paints[1].size > 0)
                if case.glyph then assert.is_false(fx.has_text(case.glyph)) end
            end
        end)

        it("keep the percentage as text", function()
            local cover = strip_cover({ show_mosaic_progress = true }, "reading")
            pack_icons.complete_badge = "/pack/complete_badge.svg"
            cover:paintTo(bb, 0, 0)
            assert.are.same({}, icon_paints)
            assert.is_true(fx.has_text("45%"))
        end)
    end)

    it("reduces the page size when the strip is too narrow for readable covers", function()
        local requested = {}
        local Strip = require("modules/library/home/widgets/strip")
        local function build(width, count, two_rows)
            Strip.build({
                width = width,
                height = 300,
                component_id = "strip",
                module_cfg = {
                    count = count,
                    interactive = false,
                    two_rows = two_rows,
                },
                data = {
                    getBooksForStrip = function(_self, _source, page_size)
                        requested[#requested + 1] = page_size
                        return {}
                    end,
                },
            })
        end

        build(400, 5, false)
        build(600, 5, false)
        build(400, 10, true)
        build(600, 10, true)

        assert.are.same({ 3, 5, 6, 10 }, requested)
        local Common = require("modules/library/home/widgets/strip_common")
        assert.are.equal(3, Common.max_books_for_width(400, false))
        assert.are.equal(5, Common.max_books_for_width(600, false))
        assert.are.equal(6, Common.max_books_for_width(400, true))
        assert.are.equal(10, Common.max_books_for_width(600, true))
    end)

    it("adds extra vertical space between two book rows", function()
        local books = {}
        for i = 1, 8 do
            books[i] = { path = "/library/" .. tostring(i) .. ".epub" }
        end
        local Strip = require("modules/library/home/widgets/strip")
        Strip.build({
            width = 600,
            height = 600,
            component_id = "strip",
            module_cfg = {
                count = 8,
                interactive = false,
                show_strip_titles = false,
                two_rows = true,
            },
            data = { getBooksForStrip = function() return books end },
        })

        local row_gaps = 0
        for _i, widget in ipairs(fx.created) do
            if widget.kind == "ui/widget/verticalspan" and widget.width == 10 then
                row_gaps = row_gaps + 1
            end
        end
        assert.are.equal(1, row_gaps)
    end)

    it("aligns two-row covers with the controls inset", function()
        fx.cover_frame_border = 2
        local books = {}
        for i = 1, 8 do
            books[i] = { path = "/library/" .. tostring(i) .. ".epub" }
        end
        local Strip = require("modules/library/home/widgets/strip")
        Strip.build({
            width = 600,
            height = 600,
            component_id = "strip",
            module_cfg = {
                count = 8,
                interactive = false,
                two_rows = true,
                controls = { enabled = true, order = {}, show_buttons = {} },
            },
            data = { getBooksForStrip = function() return books end },
        })

        local book_gaps = {}
        local left_aligned_rows = 0
        local controls_width
        for _i, widget in ipairs(fx.created) do
            if widget.kind == "ui/widget/horizontalspan" then
                book_gaps[#book_gaps + 1] = widget.width
            elseif widget.kind == "ui/widget/container/leftcontainer"
                    and widget.dimen.w == 580 then
                left_aligned_rows = left_aligned_rows + 1
            elseif widget.kind == "ui/widget/container/framecontainer"
                    and widget.height == 30 and widget.bordersize == 2 then
                controls_width = widget.width
            end
        end
        assert.are.same({ 87, 87, 86, 87, 87, 86 }, book_gaps)
        assert.are.equal(2, left_aligned_rows)
        assert.are.equal(controls_width, 580 + fx.cover_frame_border * 2)
    end)

    it("uses two-row vertical edge slack to grow covers", function()
        local books = {}
        for i = 1, 8 do
            books[i] = { path = "/library/" .. tostring(i) .. ".epub" }
        end
        local Strip = require("modules/library/home/widgets/strip")
        Strip.build({
            width = 600,
            height = 400,
            component_id = "strip",
            module_cfg = {
                count = 8,
                interactive = false,
                two_rows = true,
                controls = { enabled = true, order = {}, show_buttons = {} },
            },
            data = { getBooksForStrip = function() return books end },
        })

        local cover_heights = {}
        for _i, widget in ipairs(fx.created) do
            if widget.kind == "cover" then
                cover_heights[#cover_heights + 1] = widget.height
            end
        end
        -- (400 - 48 controls - 18 controls gap - 22 page dots band - 14 row gaps) / 2
        assert.are.same({ 149, 149, 149, 149, 149, 149, 149, 149 },
            cover_heights)
    end)

    it("keeps two-row cover dimensions and slots stable on sparse groups", function()
        local Strip = require("modules/library/home/widgets/strip")
        local function layout(book_count)
            local books = {}
            for i = 1, book_count do
                books[i] = { path = "/library/" .. tostring(i) .. ".epub" }
            end
            local first_created = #fx.created + 1
            local content_bounds
            Strip.build({
                width = 600,
                height = 400,
                component_id = "strip",
                module_cfg = {
                    count = 8,
                    interactive = false,
                    two_rows = true,
                    controls = { enabled = true, order = {}, show_buttons = {} },
                },
                data = { getStripItemsForPage = function() return books end },
                setContentBounds = function(bounds) content_bounds = bounds end,
            })
            local covers = {}
            local gaps = {}
            for i = first_created, #fx.created do
                local widget = fx.created[i]
                if widget.kind == "cover" then
                    covers[#covers + 1] = { widget.width, widget.height }
                elseif widget.kind == "ui/widget/horizontalspan"
                        and widget.width >= 80 then
                    gaps[#gaps + 1] = widget.width
                end
            end
            return covers, gaps, content_bounds
        end

        local full_covers, full_gaps, full_bounds = layout(8)
        local partial_covers, partial_gaps, partial_bounds = layout(3)
        local single_covers, single_gaps, single_bounds = layout(1)

        assert.are.same({ 80, 149 }, full_covers[1])
        assert.are.same({ 80, 149 }, partial_covers[1])
        assert.are.same({ 80, 149 }, single_covers[1])
        assert.are.same({ full_gaps[1], full_gaps[2] }, partial_gaps)
        assert.are.same({}, single_gaps)
        assert.are.equal(full_bounds.top, partial_bounds.top)
        assert.are.equal(full_bounds.top, single_bounds.top)
        assert.are.equal(full_bounds.bottom, partial_bounds.bottom)
        assert.are.equal(full_bounds.bottom, single_bounds.bottom)
        assert.are.equal(full_bounds.min_shift, partial_bounds.min_shift)
        assert.are.equal(full_bounds.min_shift, single_bounds.min_shift)
        assert.are.equal(full_bounds.max_shift, partial_bounds.max_shift)
        assert.are.equal(full_bounds.max_shift, single_bounds.max_shift)
    end)

    it("runs control buttons through Home's executeControl", function()
        local StripControls = require("modules/library/home/widgets/strip_controls")
        local build, options = StripControls.build, nil
        ZenSpec.stub(StripControls, { build = function(opts)
            options = opts
            return build(opts)
        end })
        local executed = {}
        require("modules/library/home/widgets/strip").build({
            width = 600,
            height = 300,
            component_id = "strip",
            module_cfg = { count = 4, controls = { enabled = true, order = {}, show_buttons = {} } },
            data = { getBooksForStrip = function() return {} end },
            executeControl = function(entry)
                executed[#executed + 1] = entry
                return true
            end,
        })
        local entry = { id = "tag_1", type = "tag", tag = "Fantasy" }
        assert.is_true(options.on_action(entry))
        assert.are.same({ entry }, executed)
    end)

    it("extends strip-control hit targets past their outer edges", function()
        fx.touch_device = true
        local activated = {}
        local StripControls = require(
            "modules/library/home/widgets/strip_controls")
        StripControls.build({
            width = 200,
            height = 30,
            controls = {
                order = { "recent", "to_be_read" },
                show_buttons = { recent = true, to_be_read = true },
                labels = {}, custom_buttons = {},
            },
            on_source = function(entry)
                activated[#activated + 1] = entry.id
                return true
            end,
            on_action = function() return true end,
        })

        local inputs = {}
        for _i, widget in ipairs(fx.created) do
            if type(widget.onTapStripControl) == "function" then
                inputs[#inputs + 1] = widget
            end
        end
        local first, last = inputs[1], inputs[2]
        first.dimen.x, first.dimen.y = 20, 40
        last.dimen.x, last.dimen.y = 120, 40

        assert.is_true(first:onTapStripControl(nil, { pos = { x = 25, y = 37 } }))
        assert.is_false(first:onTapStripControl(nil, { pos = { x = 25, y = 36 } }))
        assert.is_true(first:onTapStripControl(nil, { pos = { x = 16, y = 45 } }))
        assert.is_false(first:onTapStripControl(nil, { pos = { x = 15, y = 45 } }))
        assert.is_true(last:onTapStripControl(nil, {
            pos = { x = last.dimen.x + last.dimen.w + 3, y = 45 },
        }))
        assert.is_false(last:onTapStripControl(nil, {
            pos = { x = last.dimen.x + last.dimen.w + 4, y = 45 },
        }))
        assert.are.same({ "recent", "recent", "to_be_read" }, activated)
        assert.are.same({}, fx.feedback_regions)
    end)

    it("left-aligns one-row covers with the shared content inset", function()
        fx.cover_frame_border = 2
        local books = {}
        for i = 1, 4 do
            books[i] = { path = "/library/" .. tostring(i) .. ".epub" }
        end
        local Strip = require("modules/library/home/widgets/strip")
        Strip.build({
            width = 600,
            height = 300,
            component_id = "strip",
            module_cfg = {
                count = 4,
                interactive = false,
                controls = { enabled = true, order = {}, show_buttons = {} },
            },
            data = { getBooksForStrip = function() return books end },
        })

        local book_gaps = {}
        local controls_width
        local row_width
        for _i, widget in ipairs(fx.created) do
            if widget.kind == "ui/widget/horizontalspan" then
                book_gaps[#book_gaps + 1] = widget.width
            elseif widget.kind == "ui/widget/container/framecontainer"
                    and widget.height == 30 and widget.bordersize == 2 then
                controls_width = widget.width
            elseif widget.kind == "ui/widget/container/leftcontainer"
                    -- 300 - 48 controls - 18 gap - 8 pads - 22 page dots band - 8 row pads
                    and widget.dimen.w == 580 and widget.dimen.h == 196 then
                row_width = widget.dimen.w
            end
        end
        assert.are.same({ 87, 87, 86 }, book_gaps)
        assert.are.equal(controls_width, row_width + fx.cover_frame_border * 2)
    end)

    it("left-aligns a partial one-row strip unless centering is enabled", function()
        local Strip = require("modules/library/home/widgets/strip")
        local books = { { path = "/library/one.epub" } }
        local function row_container_kind(center_books)
            local first_created = #fx.created + 1
            Strip.build({
                width = 600,
                height = 300,
                component_id = "strip",
                module_cfg = {
                    center_books = center_books,
                    count = 4,
                    interactive = false,
                    controls = { enabled = true, order = {}, show_buttons = {} },
                },
                data = { getStripItemsForPage = function() return books end },
            })
            for i = first_created, #fx.created do
                local widget = fx.created[i]
                if widget.dimen.w == 580 and widget.dimen.h == 196 then
                    return widget.kind
                end
            end
        end

        assert.are.equal("ui/widget/container/leftcontainer", row_container_kind(false))
        assert.are.equal("ui/widget/container/centercontainer", row_container_kind(true))
    end)

    it("keeps cover dimensions stable on a partial control category", function()
        local Strip = require("modules/library/home/widgets/strip")
        local function cover_heights(book_count)
            local books = {}
            for i = 1, book_count do
                books[i] = { path = "/library/" .. tostring(i) .. ".epub" }
            end
            local first_created = #fx.created + 1
            Strip.build({
                width = 600,
                height = 300,
                component_id = "strip",
                module_cfg = {
                    count = 4,
                    interactive = false,
                    controls = { enabled = true, order = {}, show_buttons = {} },
                },
                data = { getStripItemsForPage = function() return books end },
            })
            local heights = {}
            for i = first_created, #fx.created do
                if fx.created[i].kind == "cover" then
                    heights[#heights + 1] = fx.created[i].height
                end
            end
            return heights
        end

        -- Height-limited once the page dots band is reserved: 300 - 48 - 18 - 8 - 22 - 8.
        assert.are.same({ 196, 196, 196, 196 }, cover_heights(4))
        assert.are.same({ 196, 196 }, cover_heights(2))
        assert.are.same({ 196 }, cover_heights(1))
    end)

    it("keeps controls and covers in one fixed-gap visual group", function()
        local books = {}
        for i = 1, 4 do
            books[i] = { path = "/library/" .. tostring(i) .. ".epub" }
        end
        local content_bounds
        local Strip = require("modules/library/home/widgets/strip")
        Strip.build({
            width = 600,
            height = 400,
            component_id = "strip",
            module_cfg = {
                count = 4,
                interactive = false,
                controls = { enabled = true, order = {}, show_buttons = {} },
            },
            row_gap_above = 8,
            data = { getStripItemsForPage = function() return books end },
            setContentBounds = function(bounds) content_bounds = bounds end,
        })

        assert.is_table(content_bounds)
        assert.are.equal(18, content_bounds.top)
        assert.are.equal(8, content_bounds.bottom_anchor_offset)
        assert.are.equal(30 + 18 + 205 + 20,
            content_bounds.bottom - content_bounds.top)
        assert.are.equal(-content_bounds.top, content_bounds.min_shift)
        assert.are.equal(400 - content_bounds.bottom, content_bounds.max_shift)
    end)

    it("preserves a borrowed upward control offset across a two-row rebuild", function()
        local books = {
            { path = "/library/a.epub" },
            { path = "/library/b.epub" },
            { path = "/library/c.epub" },
            { path = "/library/d.epub" },
            { path = "/library/e.epub" },
        }
        local content_bounds
        local runtime = {
            active_id = "series",
            source = {
                kind = "series",
                drill = { label = "Short Series", files = {} },
            },
            _locked_visual_shift = -24,
        }
        local Strip = require("modules/library/home/widgets/strip")
        Strip.build({
            width = 600,
            height = 400,
            menu = { _zen_home_strip_runtime = runtime },
            component_id = "strip",
            module_cfg = {
                count = 8,
                interactive = false,
                two_rows = true,
                controls = {
                    enabled = true,
                    order = { "series" },
                    show_buttons = { series = true },
                    labels = { series = "Series" }, custom_buttons = {},
                },
            },
            data = { getStripItemsForPage = function() return books end },
            setContentBounds = function(bounds) content_bounds = bounds end,
        })

        assert.is_table(content_bounds)
        assert.is_true(content_bounds.lock_shift)
        assert.are.equal(-24, content_bounds.min_shift)
        assert.are.equal(-24, content_bounds.max_shift)
        assert.are.equal(18, content_bounds.top)
        content_bounds.set_shift(-24)
        assert.are.equal(-24, runtime._visual_shift)
        assert.is_nil(runtime._locked_visual_shift)
    end)

    it("clamps a carried two-row strip offset for a one-book group", function()
        local content_bounds
        local runtime = {
            active_id = "series",
            source = {
                kind = "series",
                drill = { label = "One Book", files = {} },
            },
            _locked_visual_shift = 400,
        }
        local Strip = require("modules/library/home/widgets/strip")
        Strip.build({
            width = 600,
            height = 400,
            menu = { _zen_home_strip_runtime = runtime },
            component_id = "strip",
            module_cfg = {
                count = 8,
                interactive = false,
                two_rows = true,
                controls = {
                    enabled = true,
                    order = { "series" },
                    show_buttons = { series = true },
                    labels = { series = "Series" }, custom_buttons = {},
                },
            },
            data = {
                getStripItemsForPage = function()
                    return {{ path = "/library/only.epub" }}
                end,
            },
            setContentBounds = function(bounds) content_bounds = bounds end,
        })

        local safe_bottom_shift = 400 - content_bounds.bottom
        assert.is_true(content_bounds.lock_shift)
        -- A sparse two-row page claims the cover area and reserved dots.
        assert.are.equal(400 - 2, content_bounds.bottom)
        assert.are.equal(safe_bottom_shift, content_bounds.min_shift)
        assert.are.equal(safe_bottom_shift, content_bounds.max_shift)
        assert.is_true(safe_bottom_shift < 400)

        content_bounds.set_shift(safe_bottom_shift)
        assert.are.equal(safe_bottom_shift, runtime._visual_shift)
        assert.is_nil(runtime._locked_visual_shift)
    end)

    it("caps book spacing on phone-shaped screens", function()
        fx.screen_width, fx.screen_height = 1080, 2340
        local books = {}
        for i = 1, 4 do
            books[i] = { path = "/library/" .. tostring(i) .. ".epub" }
        end
        local Strip = require("modules/library/home/widgets/strip")
        Strip.build({
            width = 600,
            height = 300,
            component_id = "strip",
            module_cfg = { count = 4, interactive = false },
            data = { getBooksForStrip = function() return books end },
        })

        local book_gaps = {}
        for _i, widget in ipairs(fx.created) do
            if widget.kind == "ui/widget/horizontalspan" then
                book_gaps[#book_gaps + 1] = widget.width
            end
        end
        assert.are.same({ 24, 24, 24 }, book_gaps)
    end)

    it("renders an empty recent-history state", function()
        local Strip = require("modules/library/home/widgets/strip")
        local widget = Strip.build({
            width = 500,
            height = 140,
            face_label = { size = 12 },
            component_id = "strip",
            module_cfg = {},
            data = { getBooksForStrip = function() return {} end },
        })

        assert.is_table(widget)
        assert.are.equal(0, #fx.cover_books)
        assert.are.same({ true }, fx.empty_sources)
        assert.is_true(fx.has_text("Start reading a book to fill this space."))
    end)

    it("keeps strip text and icons at their original sizes when font metrics exceed the row height", function()
        local TextWidget = fx.widget_class("ui/widget/textwidget")
        ZenSpec.replace("ui/widget/textwidget", { new = function(_self, values)
            local widget = TextWidget:new(values)
            widget.getSize = function(self)
                return { w = #self.text * self.face.size / 2, h = self.face.size * 3 }
            end
            return widget
        end })
        require("modules/library/home/widgets/strip_controls").build{
            width = 600, height = 30, active_id = "to_be_read", active_group = "Group",
            controls = {
                order = { "page_left", "recent", "search", "to_be_read", "page_right" },
                show_buttons = { page_left = true, recent = true, search = true,
                    to_be_read = true, page_right = true },
                labels = {}, custom_buttons = {},
            },
        }
        local sizes = {}
        local search_icon
        for _i, widget in ipairs(fx.created) do
            if widget.kind == "ui/widget/textwidget" and not widget.free_calls then
                sizes[widget.text] = widget.face.size
            elseif widget.kind == "ui/widget/iconwidget" then
                search_icon = widget
            end
        end
        local icons = require("common/ui/icons/inline_icon_map")
        assert.equals(10, sizes.Recent)
        assert.equals(10, sizes.Group)
        for _i, icon in ipairs({ icons.arrow_left, icons.arrow_right }) do
            assert.equals(14, sizes[icon])
        end
        assert.is_nil(sizes[icons.search])
        assert.matches("icons/quick_search.svg$", search_icon.file)
        assert.same({ 14, 14 }, { search_icon.width, search_icon.height })
    end)

    it("exposes vertical slack for Home gap balancing", function()
        local books = {
            { path = "/library/a.epub" },
            { path = "/library/b.epub" },
            { path = "/library/c.epub" },
            { path = "/library/d.epub" },
        }
        local content_bounds
        local Strip = require("modules/library/home/widgets/strip")
        Strip.build({
            width = 600,
            height = 400,
            component_id = "strip",
            module_cfg = { count = 4 },
            data = { getBooksForStrip = function() return books end },
            setContentBounds = function(bounds) content_bounds = bounds end,
        })

        assert.is_true(content_bounds.min_shift < 0)
        assert.is_true(content_bounds.max_shift > content_bounds.min_shift)
    end)

    it("reports its width-limited preferred height to Home", function()
        local Strip = require("modules/library/home/widgets/strip")

        -- Covers plus the 22 px page dots band (12 above, 8 tall, 2 below at scale 1).
        assert.are.equal(223 + 22, Strip.preferredHeight{
            width = 600,
            module_cfg = { count = 4 },
        })
        assert.are.equal(428 + 22, Strip.preferredHeight{
            width = 600,
            module_cfg = { count = 8, two_rows = true },
        })
        assert.are.equal(223, Strip.preferredHeight{
            width = 600,
            module_cfg = { count = 4, show_page_indicator = false },
        })
    end)
end)
