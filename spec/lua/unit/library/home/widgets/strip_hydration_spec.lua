-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Home strip: page dots, partial refreshes, cover hydration and prewarming.
describe("home strip widget", function()
    local fx = require("fixtures/home_strip")()

    it("reserves a page dots band and paints Library-style dots for a multi-page source", function()
        local books = {}
        for i = 1, 4 do
            books[i] = { path = "/library/" .. tostring(i) .. ".epub" }
        end
        local Strip = require("modules/library/home/widgets/strip")
        local function build(page_info)
            local content_bounds
            local first_created = #fx.created + 1
            Strip.build({
                width = 600,
                height = 400,
                component_id = "strip",
                module_cfg = { count = 4, interactive = false },
                data = {
                    getBooksForStrip = function() return books end,
                    getStripPageInfo = page_info and function() return page_info end or nil,
                },
                setContentBounds = function(bounds) content_bounds = bounds end,
            })
            local frame
            for i = first_created, #fx.created do
                local widget = fx.created[i]
                if widget.kind == "ui/widget/container/framecontainer"
                        and widget.width == 600 and widget.height == 400 then
                    frame = widget
                end
            end
            return content_bounds, frame
        end

        local plain_bounds, plain_frame = build(nil)
        local single_bounds = build({ total = 4, total_pages = 1, current_page = 1 })
        local paged_bounds, paged_frame = build({ total = 7, total_pages = 2, current_page = 2 })

        -- Reserve the same bounds even when the dots are hidden.
        assert.are.equal(plain_bounds.bottom, single_bounds.bottom)
        assert.are.equal(plain_bounds.bottom, paged_bounds.bottom)
        assert.are.equal(400 - paged_bounds.bottom, paged_bounds.max_shift)

        -- Dots are scanline pills like the Library pager's "dots" style: 8 px,
        -- 12 px apart, current page black, the others dark gray.
        local rows = {}
        local bb = {
            paintRect = function(_bb, x, y, w, h, color)
                rows[#rows + 1] = { x = x, y = y, w = w, h = h, color = color }
            end,
        }
        plain_frame:paintTo(bb, 0, 0)
        assert.are.same({}, rows)
        paged_frame:paintTo(bb, 0, 0)
        assert.are.equal(16, #rows)
        local dot_top = paged_bounds.bottom - 8
        -- two dots span 8 + 12 + 8 = 28 px centred in 600: x = 286 and 306
        local extents = { darkgray = { 286, 294 }, black = { 306, 314 } }
        local per_color = { darkgray = 0, black = 0 }
        for _i, row in ipairs(rows) do
            local span = extents[row.color]
            assert.is_table(span, "unexpected dot color " .. tostring(row.color))
            per_color[row.color] = per_color[row.color] + 1
            assert.are.equal(1, row.h)
            assert.is_true(row.y >= dot_top and row.y < dot_top + 8, "row outside the dot band")
            assert.is_true(row.x >= span[1] and row.x + row.w <= span[2], "row outside its dot")
        end
        assert.are.same({ darkgray = 8, black = 8 }, per_color)
    end)

    it("supplies the selected strip cover before opening its book", function()
        local captured_cover
        fx.State.set_opening_banner_cover = function(cover)
            captured_cover = cover
        end
        local book = { path = "/library/alpha.epub", title = "Alpha" }
        local focus_target
        local Strip = require("modules/library/home/widgets/strip")
        Strip.build({
            width = 600,
            height = 160,
            face_label = { size = 12 },
            component_id = "strip",
            module_cfg = { count = 4, interactive = true },
            data = { getBooksForStrip = function() return { book } end },
            registerHomeFocusTarget = function(target, child)
                focus_target = target
                return child
            end,
            openBook = function() end,
        })

        assert.is_true(focus_target.activate())
        assert.is_not_nil(captured_cover)
    end)

    it("replaces and refreshes only the visually shifted strip", function()
        fx.touch_device = true
        local first = { path = "/library/first.epub", title = "First" }
        local second = { path = "/library/second.epub", title = "Second" }
        local show_second = false
        local shifted = {}
        local refreshed = 0
        local content_bounds
        local dirty
        local Strip = require("modules/library/home/widgets/strip")
        local widget = Strip.build({
            width = 600,
            height = 160,
            component_id = "strip",
            module_cfg = { count = 4, interactive = true },
            data = {
                getBooksForStrip = function()
                    return { show_second and second or first }
                end,
            },
            shiftStrip = function(source, count, order, direction, component_id, two_rows, refresh)
                shifted = { source, count, order, direction, component_id, two_rows }
                show_second = direction == "next"
                refresh()
                return true
            end,
            setContentBounds = function(bounds) content_bounds = bounds end,
            refreshStrip = function(dimen)
                dirty = dimen
                refreshed = refreshed + 1
            end,
        })

        widget.dimen.x, widget.dimen.y = 10, 511
        content_bounds.set_shift(-11)
        local first_frame = widget[1]
        assert.is_true(widget:onSwipeStrip(nil, { pos = { x = 20, y = 520 }, direction = "west" }))
        assert.are.same({ { kind = "recent" }, 4, "default", "next", "strip", false }, shifted)
        assert.are.same({ first, second }, fx.cover_books)
        assert.are.equal(1, refreshed)
        assert.are.same({ 8, 498, 604, 175 }, {
            dirty.x, dirty.y, dirty.w, dirty.h,
        })

        assert.is_true(widget:onSwipeStrip(nil, { pos = { x = 20, y = 520 }, direction = "east" }))
        assert.are.equal(first_frame, widget[1])
        assert.are.equal(2, refreshed)
        assert.are.same({ first, second }, fx.cover_books)
    end)

    it("refreshes the painted top border of a two-row strip without controls", function()
        fx.touch_device = true
        ZenSpec.replace("ui/bidi", { mirroredUILayout = function() return false end })
        ZenSpec.replace("util", {})
        ZenSpec.replace("ui/size", {
            border = { window = 0 }, padding = { default = 0 },
            span = { horizontal_default = 0, vertical_default = 0 },
        })
        ZenSpec.replace("ui/widget/imagewidget", fx.widget_class("image"))
        require("device").hasKeys = function() return false end
        require("ffi/blitbuffer").isColor8 = function() return true end
        require("common/books/cover_utils").BORDER_SIZE = 2
        _G.ZEN_SPEC_PLUGIN = { config = { features = { browser_cover_rounded_corners = false } } }
        for _i, name in ipairs({
            "ui/geometry", "ui/widget/widget", "ui/widget/container/widgetcontainer",
            "ui/widget/container/inputcontainer", "ui/widget/container/framecontainer",
            "ui/widget/container/centercontainer", "ui/widget/container/leftcontainer",
            "ui/widget/container/topcontainer", "ui/widget/verticalgroup",
            "ui/widget/verticalspan", "ui/widget/horizontalgroup", "ui/widget/horizontalspan",
            "modules/library/cover_art/cover_common",
        }) do
            ZenSpec.unload(name)
        end
        local books = {}
        for i = 1, 8 do books[i] = { title = tostring(i) } end
        local dirty, bounds
        local widget = require("modules/library/home/widgets/strip").build{
            width = 600, height = 400,
            component_id = "strip",
            module_cfg = { count = 8, two_rows = true, controls = { enabled = false } },
            data = { getStripItemsForPage = function() return books, false end },
            setContentBounds = function(value) bounds = value end,
            shiftStrip = function(_source, _count, _order, _direction, _id, _two_rows, refresh)
                refresh()
                return true
            end,
            refreshStrip = function(dimen) dirty = dimen end,
        }
        local painted_top
        local function record(_bb, _x, y, _w, _h, color)
            if color ~= "white" then painted_top = math.min(painted_top or y, y) end
        end
        local bb = { paintRect = record, paintRoundedRect = record, paintBorder = record }
        local settings = G_reader_settings
        finally(function() _G.G_reader_settings = settings end)
        _G.G_reader_settings = { nilOrTrue = function() return false end }
        for _i, shift in ipairs({ -20, 0, 20 }) do
            bounds.set_shift(shift)
            for _j, direction in ipairs({ "west", "east" }) do
                widget:paintTo(bb, 10, 500)
                assert.is_true(widget:onSwipeStrip(nil, {
                    pos = { x = 20, y = 520, w = 0, h = 0 }, direction = direction,
                }))
                painted_top = nil
                widget:paintTo(bb, 10, 500)
                assert.is_true(dirty.y <= painted_top,
                    "refresh starts at " .. dirty.y .. " but covers start at " .. painted_top)
            end
        end
    end)

    it("hydrates cold visible covers after paint with a strip-only refresh", function()
        local book = {
            path = "/library/cold.epub",
            title = "Cold",
            is_cover_pending = true,
        }
        local warmed
        local refreshed = 0
        local Strip = require("modules/library/home/widgets/strip")
        local widget = Strip.build({
            width = 600,
            height = 160,
            component_id = "strip",
            module_cfg = { count = 4, interactive = true },
            data = {
                getBooksForStripPage = function()
                    return { book }, false
                end,
                warmStripCover = function(_self, requested, width, height)
                    warmed = { book = requested, width = width, height = height }
                    requested.is_cover_pending = false
                    return "warmed"
                end,
            },
            refreshStrip = function() refreshed = refreshed + 1 end,
        })

        assert.are.equal(1, #fx.cover_books)
        widget:paintTo({}, 0, 0)
        assert.are.same({ 0.05 }, fx.scheduled_delays)
        fx.run_scheduled()

        -- 160 - 8 pads - 22 page dots band - 8 row pads
        assert.are.same({ book = book, width = 80, height = 122 }, warmed)
        assert.are.equal(2, #fx.cover_books)
        assert.are.equal(1, refreshed)
        assert.are.equal(0, #fx.scheduled)
    end)

    it("uses the hydrated cover when a pending tap opens its original book", function()
        fx.touch_device = true
        local replay, opened, captured
        local gate = require("common/ui/book_open_tap")
        local original = gate.shouldOpen
        gate.shouldOpen = function(_path, _time, _menu, open) replay = open; return false end
        local book = { path = "/library/cold.epub", title = "Cold", is_cover_pending = true }
        local Strip = require("modules/library/home/widgets/strip")
        local widget = Strip.build({
            width = 600, height = 160, component_id = "strip",
            module_cfg = { count = 4, interactive = true },
            data = {
                getBooksForStripPage = function() return { book }, false end,
                warmStripCover = function() book.is_cover_pending = false; return "warmed" end,
            },
            openBook = function(path) opened = path end,
        })
        local tapped
        for _i, child in ipairs(fx.created) do
            if child.onTapCover then tapped = child; break end
        end
        tapped.dimen.contains = function() return true end
        tapped:onTapCover(nil, { pos = { x = 1, y = 1 }, time = 1 })
        gate.shouldOpen = original
        assert.is_function(replay)
        widget:paintTo({}, 0, 0)
        fx.run_scheduled()
        local live_cover
        for _i, child in ipairs(fx.created) do
            if child._zen_covers_by_path and not child.free_calls then
                live_cover = child._zen_covers_by_path[book.path]
            end
        end
        fx.State.set_opening_banner_cover = function(cover) captured = cover end
        replay()
        assert.are.equal(book.path, opened)
        assert.is_not_nil(live_cover)
        assert.are.equal(live_cover, captured)
    end)

    it("stops visible cover hydration while retained Home is suspended", function()
        local menu = {}
        local warm_requests = 0
        local Strip = require("modules/library/home/widgets/strip")
        local widget = Strip.build({
            width = 600,
            height = 160,
            menu = menu,
            component_id = "strip",
            module_cfg = { count = 4, interactive = true },
            data = {
                getBooksForStripPage = function()
                    return {{
                        path = "/library/pending.epub",
                        is_cover_pending = true,
                    }}, false
                end,
                warmStripCover = function()
                    warm_requests = warm_requests + 1
                    return "pending"
                end,
            },
        })

        widget:paintTo({}, 0, 0)
        menu._zen_home_suspended = true
        fx.run_scheduled()

        assert.are.equal(0, warm_requests)
        assert.are.equal(0, #fx.scheduled)
        assert.is_true(menu._zen_home_needs_rebuild)
    end)

    it("hydrates grouped folder previews after the first paint", function()
        fx.folder_needs_hydration = true
        local refreshed = 0
        local Strip = require("modules/library/home/widgets/strip")
        local widget = Strip.build({
            width = 600,
            height = 240,
            component_id = "strip",
            module_cfg = { count = 4, show_strip_titles = false },
            data = {
                getStripItemsForPage = function()
                    return {{
                        is_group = true,
                        group_kind = "tags",
                        group_label = "Fantasy",
                        group_count = 2,
                        group_files = { "/books/a.epub", "/books/b.epub" },
                    }}
                end,
            },
            refreshStrip = function() refreshed = refreshed + 1 end,
        })

        assert.is_true(fx.folder_calls.builds[1].options.cached_only)
        widget:paintTo({}, 0, 0)
        assert.are.same({ 0.05 }, fx.scheduled_delays)
        fx.run_scheduled()

        assert.is_false(fx.folder_calls.builds[2].options.cached_only)
        assert.is_false(fx.folder_calls.builds[2].options.decorate)
        assert.is_true(fx.folder_calls.builds[3].options.cached_only)
        assert.are.equal(1, refreshed)
        assert.are.equal(0, #fx.scheduled)
    end)

    it("waits for cover-ready notification instead of polling pending covers", function()
        fx.folder_needs_hydration = true
        local member_covers_pending = true
        local cover_listener
        local refreshed = 0
        local Strip = require("modules/library/home/widgets/strip")
        local widget = Strip.build({
            width = 600,
            height = 240,
            component_id = "strip",
            module_cfg = { count = 4, show_strip_titles = false },
            data = {
                getStripItemsForPage = function()
                    return {{
                        is_group = true,
                        group_kind = "tags",
                        group_label = "Fantasy",
                        group_count = 2,
                        group_files = { "/books/a.epub", "/books/b.epub" },
                    }}
                end,
                warmStripCover = function()
                    return member_covers_pending and "pending" or "warmed"
                end,
            },
            registerStripCoverListener = function(listener)
                cover_listener = listener
                return function() end
            end,
            refreshStrip = function() refreshed = refreshed + 1 end,
        })

        widget:paintTo({}, 0, 0)
        fx.run_scheduled()
        assert.are.equal(1, #fx.folder_calls.builds)
        assert.are.equal(0, #fx.scheduled)
        assert.are.equal(0, refreshed)

        member_covers_pending = false
        cover_listener("/books/a.epub")
        assert.are.same({ 0 }, fx.scheduled_delays)
        fx.run_scheduled()

        assert.is_false(fx.folder_calls.builds[2].options.cached_only)
        assert.is_true(fx.folder_calls.builds[3].options.cached_only)
        assert.are.equal(1, refreshed)
        assert.are.equal(0, #fx.scheduled)
    end)

    it("prewarms next-direction covers without building its frame", function()
        fx.touch_device = true
        local pages = {
            [-1] = { { path = "/library/previous.epub", title = "Previous" } },
            [0] = { { path = "/library/current.epub", title = "Current" } },
            [1] = { { path = "/library/next.epub", title = "Next" } },
        }
        local current_page = 0
        local page_requests = 0
        local requested_deltas = {}
        local Strip = require("modules/library/home/widgets/strip")
        local widget = Strip.build({
            width = 600,
            height = 160,
            component_id = "strip",
            module_cfg = { count = 4, interactive = true },
            data = {
                getBooksForStripPage = function(_, _source, _count, _order, _component_id, delta)
                    page_requests = page_requests + 1
                    requested_deltas[#requested_deltas + 1] = delta
                    return pages[current_page + delta], true
                end,
            },
            shiftStrip = function(_source, _count, _order, direction, _component_id, _two_rows, refresh)
                current_page = current_page + (direction == "next" and 1 or -1)
                refresh()
                return true
            end,
            refreshStrip = function() end,
        })

        widget:paintTo({}, 0, 0)
        assert.are.same({}, fx.scheduled_delays)
        assert.are.equal(1, page_requests)

        assert.is_true(widget:onSwipeStrip(nil, {
            pos = { x = 10, y = 10 }, direction = "west",
        }))
        assert.are.equal(2, page_requests)
        assert.are.equal(2, #fx.cover_books)
        assert.are.same({ 0.35 }, fx.scheduled_delays)
        fx.run_scheduled()
        assert.are.equal(3, page_requests)

        assert.is_true(widget:onSwipeStrip(nil, {
            pos = { x = 10, y = 10 }, direction = "east",
        }))
        assert.are.equal(3, page_requests)
        assert.are.equal(2, #fx.cover_books)

        fx.run_scheduled()
        assert.are.same({ 0, 0, 1, -1 }, requested_deltas)

        widget:free()
        while #fx.scheduled > 0 do fx.run_scheduled() end
        assert.are.equal(4, page_requests)
        assert.are.equal(2, #fx.cover_books)
    end)

    it("bounds directional cover prewarming to four jobs per callback", function()
        fx.touch_device = true
        local current = { { path = "/library/current.epub", title = "Current" } }
        local next_page = {}
        for i = 1, 5 do
            next_page[i] = {
                path = "/library/next-" .. i .. ".epub",
                title = "Next " .. i,
                is_cover_pending = true,
            }
        end
        local warmed = 0
        local Strip = require("modules/library/home/widgets/strip")
        local widget = Strip.build({
            width = 600,
            height = 160,
            component_id = "strip",
            module_cfg = { count = 5, interactive = true },
            data = {
                getBooksForStripPage = function(_, _source, _count, _order, _component, delta)
                    return delta == 0 and current or next_page, true
                end,
                warmStripCover = function(_self, book)
                    warmed = warmed + 1
                    book.is_cover_pending = false
                    return "warmed"
                end,
                isStripCoverWorkBusy = function() return false end,
            },
            shiftStrip = function(_source, _count, _order, _direction, _component_id, _two_rows, refresh)
                refresh()
                return true
            end,
        })

        widget:paintTo({}, 0, 0)
        assert.are.equal(0, #fx.scheduled)
        assert.is_true(widget:onSwipeStrip(nil, { pos = { x = 10, y = 10 }, direction = "west" }))
        fx.run_scheduled()
        assert.are.equal(4, warmed)
        assert.are.same({ 0.05 }, fx.scheduled_delays)

        fx.run_scheduled()
        assert.are.equal(5, warmed)
        assert.are.equal(0, #fx.scheduled)
    end)

    it("skips directional prewarming while cover extraction is active", function()
        fx.touch_device = true
        local page_requests = 0
        local Strip = require("modules/library/home/widgets/strip")
        local widget = Strip.build({
            width = 600,
            height = 160,
            component_id = "strip",
            module_cfg = { count = 4, interactive = true },
            data = {
                getBooksForStripPage = function()
                    page_requests = page_requests + 1
                    return { { path = "/library/current.epub", title = "Current" } }, true
                end,
                isStripCoverWorkBusy = function() return true end,
            },
            shiftStrip = function(_source, _count, _order, _direction, _component_id, _two_rows, refresh)
                refresh()
                return true
            end,
        })

        widget:paintTo({}, 0, 0)
        assert.is_true(widget:onSwipeStrip(nil, { pos = { x = 10, y = 10 }, direction = "west" }))
        fx.run_scheduled()
        assert.are.equal(2, page_requests)
        assert.are.equal(0, #fx.scheduled)
    end)

    it("skips directional prewarming under memory pressure", function()
        fx.touch_device = true
        local page_requests = 0
        require("common/data/memory_policy").canPreload = function() return false end
        local Strip = require("modules/library/home/widgets/strip")
        local widget = Strip.build({
            width = 600,
            height = 160,
            component_id = "strip",
            module_cfg = { count = 4, interactive = true },
            data = {
                getBooksForStripPage = function()
                    page_requests = page_requests + 1
                    return { { path = "/library/current.epub", title = "Current" } }, true
                end,
            },
            shiftStrip = function(_source, _count, _order, _direction, _component_id, _two_rows, refresh)
                refresh()
                return true
            end,
        })

        widget:paintTo({}, 0, 0)
        assert.is_true(widget:onSwipeStrip(nil, { pos = { x = 10, y = 10 }, direction = "west" }))
        fx.run_scheduled()
        assert.are.equal(2, page_requests)
        assert.are.equal(0, #fx.scheduled)
    end)

    it("does not poll prewarming while visible extraction is pending", function()
        fx.touch_device = true
        local warm_requests = 0
        local book = {
            path = "/library/pending.epub",
            title = "Pending",
            is_cover_pending = true,
        }
        local Strip = require("modules/library/home/widgets/strip")
        local widget = Strip.build({
            width = 600,
            height = 160,
            component_id = "strip",
            module_cfg = { count = 4, interactive = true },
            data = {
                getBooksForStripPage = function()
                    return { book }, true
                end,
                warmStripCover = function()
                    warm_requests = warm_requests + 1
                    return "pending"
                end,
                isStripCoverWorkBusy = function() return true end,
            },
        })

        widget:paintTo({}, 0, 0)
        fx.run_scheduled()
        assert.are.equal(1, warm_requests)
        assert.are.same({ 0.4 }, fx.scheduled_delays)
        widget:free()
        assert.are.equal(0, #fx.scheduled)
    end)
end)
