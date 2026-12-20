describe("home strip widget", function()
    local created
    local cover_books
    local empty_sources
    local folder_calls
    local folder_needs_hydration
    local library_font_sizes
    local touch_device
    local scheduled
    local scheduled_delays
    local screen_width
    local screen_height
    local cover_frame_border
    local saved_feedback
    local feedback_regions

    local function widget_class(kind)
        return {
            new = function(_, values)
                values = values or {}
                values.kind = kind
                local width = values.width
                local height = values.height
                if not width or not height then
                    local total_w, max_h = 0, 0
                    for _i, child in ipairs(values) do
                        local size = child.getSize and child:getSize() or child.dimen or {}
                        total_w = total_w + (size.w or 0)
                        max_h = math.max(max_h, size.h or 0)
                    end
                    width = width or (values.text and #values.text * 6) or total_w
                    height = height or max_h
                end
                values.dimen = values.dimen or { x = 0, y = 0, w = width or 1, h = height or 12 }
                values.getSize = values.getSize or function(self) return self.dimen end
                values.paintTo = values.paintTo or function() end
                values.free = values.free or function(self)
                    self.free_calls = (self.free_calls or 0) + 1
                end
                created[#created + 1] = values
                return values
            end,
        }
    end

    before_each(function()
        saved_feedback = package.loaded["common/ui/button_feedback"]
        feedback_regions = {}
        ZenSpec.replace("common/ui/button_feedback", { flashButton = function(region)
            feedback_regions[#feedback_regions + 1] = region
        end })
        created, cover_books, empty_sources, folder_calls = {}, {}, {}, {}
        folder_calls.builds = {}
        folder_needs_hydration = false
        library_font_sizes, scheduled = {}, {}
        scheduled_delays = {}
        screen_width, screen_height = 800, 600
        cover_frame_border = 0
        touch_device = false
        rawset(_G, "__ZEN_UI_NAVBAR_OPEN_TAB", nil)
        rawset(_G, "__ZEN_UI_PLUGIN", nil)
        rawset(_G, "__ZEN_UI_SET_OPENING_BANNER_COVER", nil)
        ZenSpec.replace("common/ui/background", { tile_bg = function(color) return color end })
        ZenSpec.replace("ffi/blitbuffer", {
            COLOR_BLACK = "black", COLOR_WHITE = "white", COLOR_LIGHT_GRAY = "lightgray",
            COLOR_GRAY_6 = "gray6", COLOR_DARK_GRAY = "darkgray",
        })
        ZenSpec.replace("common/ui/corner_banner", { paint = function() end })
        ZenSpec.replace("ui/geometry", {
            new = function(_, values)
                values.x, values.y = values.x or 0, values.y or 0
                function values:contains(pos)
                    return pos.x >= (self.x or 0) and pos.x < (self.x or 0) + self.w
                        and pos.y >= (self.y or 0) and pos.y < (self.y or 0) + self.h
                end
                return values
            end,
        })
        for _i, name in ipairs({
            "ui/widget/horizontalgroup", "ui/widget/horizontalspan",
            "ui/widget/container/framecontainer", "ui/widget/container/centercontainer",
            "ui/widget/container/leftcontainer", "ui/widget/container/topcontainer",
            "ui/widget/overlapgroup",
            "ui/widget/textwidget", "ui/widget/textboxwidget",
            "ui/widget/linewidget",
            "ui/widget/container/inputcontainer", "ui/widget/verticalgroup",
            "ui/widget/verticalspan", "ui/widget/iconwidget",
        }) do
            ZenSpec.replace(name, widget_class(name))
        end
        ZenSpec.replace("ui/gesturerange", widget_class("gesture"))
        ZenSpec.replace("device", {
            screen = {
                scaleBySize = function(_, value) return value end,
                getWidth = function() return screen_width end,
                getHeight = function() return screen_height end,
            },
            isTouchDevice = function() return touch_device end,
        })
        ZenSpec.replace("ui/font", { getFace = function(_, name, size) return { name = name, size = size } end })
        ZenSpec.replace("common/utils", setmetatable({
            deepcopy = function(value)
                if type(value) ~= "table" then return value end
                local out = {}
                for key, item in pairs(value) do out[key] = item end
                return out
            end,
            getBadgeColor = function() return "badge" end,
            getBadgeTextColor = function() return "text" end,
            isBadgeDark = function() return false end,
            getBadgeInset = function() return 1 end,
            formatPageCount = function(pages) return tostring(pages) end,
        }, { __index = dofile(ZenSpec.root .. "/common/utils.lua") }))
        local function library_face(size)
            library_font_sizes[#library_font_sizes + 1] = size
            return { name = "LibraryFont", size = size }
        end
        ZenSpec.replace("modules/filebrowser/patches/library_font", {
            getFace = library_face,
            getStyleFace = function(face, size)
                if face == "default" then return library_face(size) end
                return require("ui/font"):getFace(face, size)
            end,
            scaleValue = function() error("home strip used library font size") end,
        })
        ZenSpec.replace("modules/filebrowser/patches/home/widgets/cover_common", {
            BORDER_SIZE = 2,
            make_cover_widget = function(book, _max_w, max_h, options)
                cover_books[#cover_books + 1] = book
                local cover = widget_class("cover"):new{
                    width = 80 + cover_frame_border * 2,
                    height = max_h,
                    bordersize = options and options.border or 0,
                }
                if options and options.decorate then options.decorate(cover) end
                return cover, 80, max_h, book.is_cover_pending == true
            end,
            set_dimmed_border = function(frame, dimmed)
                frame._zen_cover_border_color = dimmed and "gray6" or nil
            end,
            make_empty_placeholder_cover = function(_max_w, max_h)
                empty_sources[#empty_sources + 1] = true
                local cover = widget_class("cover"):new{ width = 80, height = max_h }
                return cover, 80, max_h
            end,
            get_empty_message = function(source)
                if source == "recently_read" then return "Start reading a book to fill this space." end
                return "No books found"
            end,
        })
        ZenSpec.replace("common/cover_utils", {
            getRatio = function() return 2 / 3 end,
            calcDims = function(_width, height)
                return 80, height
            end,
            getFolderPreviewBounds = function(_mode, width, height)
                return width, height
            end,
        })
        ZenSpec.replace("modules/filebrowser/folder_cover", {
            build = function(menu, entry, title, width, height, options)
                local build = {
                    menu = menu,
                    entry = entry,
                    title = title,
                    width = width,
                    height = height,
                    options = options,
                }
                folder_calls.build = build
                folder_calls.builds[#folder_calls.builds + 1] = build
                local pending = folder_needs_hydration and options.cached_only == true
                if options.cached_only == false then folder_needs_hydration = false end
                local paths = entry._zen_files or {}
                local entries = {}
                for _i, path in ipairs(paths) do
                    entries[#entries + 1] = { is_file = true, path = path }
                end
                return {
                    frame = widget_class("folder-cover"):new{
                        width = width + 4,
                        height = height + 4,
                    },
                    title = title,
                    count = #paths,
                    cover_count = pending and 0 or 1,
                    entries = entries,
                    mode = "normal",
                    needs_hydration = pending,
                }
            end,
            overlayName = function(cover, options)
                folder_calls.overlay = { cover = cover, options = options }
                return widget_class("folder-overlay"):new{
                    width = options.width,
                    height = options.height,
                    cover,
                }
            end,
            decorateWidget = function(widget, frame, count, config)
                folder_calls.decorate = {
                    widget = widget,
                    frame = frame,
                    count = count,
                    config = config,
                }
                return widget
            end,
        })
        ZenSpec.replace("common/memory_policy", {
            getProfile = function() return { pressure = "normal" } end,
            canPreload = function() return true end,
        })
        ZenSpec.replace("gettext", function(text) return text end)
        ZenSpec.replace("ui/uimanager", {
            scheduleIn = function(_, delay, callback)
                scheduled[#scheduled + 1] = callback
                scheduled_delays[#scheduled_delays + 1] = delay
            end,
            unschedule = function(_, callback)
                for i = #scheduled, 1, -1 do
                    if scheduled[i] == callback then
                        table.remove(scheduled, i)
                        table.remove(scheduled_delays, i)
                    end
                end
            end,
            setDirty = function() end,
        })
        ZenSpec.unload("common/widget_resources")
        ZenSpec.unload("modules/filebrowser/patches/home/widgets/strip_controls")
        ZenSpec.unload("modules/filebrowser/patches/home/widgets/strip_common")
        ZenSpec.unload("modules/filebrowser/patches/home/widgets/strip")
    end)

    after_each(function()
        package.loaded["common/ui/button_feedback"] = saved_feedback
    end)

    local function has_text(expected)
        for _i, widget in ipairs(created) do
            if widget.text == expected then return true end
        end
        return false
    end

    local function run_scheduled()
        local callback = table.remove(scheduled, 1)
        table.remove(scheduled_delays, 1)
        if callback then callback() end
    end

    it("loads recent books, renders strip titles, and exposes open actions", function()
        local book = { path = "/library/alpha.epub", title = "Alpha", authors = "Zen Author" }
        local requested
        local focus_target
        local opened
        local context_args
        local Strip = require("modules/filebrowser/patches/home/widgets/strip")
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
        assert.are.same({ book }, cover_books)
        assert.is_true(has_text("Alpha"))
        assert.are.same({ 16 }, library_font_sizes)
        assert.are.equal("book:/library/alpha.epub", focus_target.key)
        assert.is_true(focus_target.activate())
        assert.are.equal(book.path, opened)
        assert.is_true(focus_target.context())
        assert.are.same({ book.path, "recently_read" }, context_args)
    end)

    it("opens cover images in Preview without opening books or showing a banner", function()
        touch_device = true
        rawset(_G, "__ZEN_UI_SET_OPENING_BANNER_COVER", function() error("Preview showed an opening banner") end)
        local opened, target
        local ctx = {
            width = 600, height = 300, component_id = "strip", module_cfg = { count = 4 },
            data = { getBooksForStrip = function() return { { path = "/library/book.epub" } } end },
            openBook = function() error("Preview opened a book") end,
            openCover = function(path) opened = path; return true end,
            registerHomeFocusTarget = function(focus, child) target = focus; return child end,
        }
        local Strip = require("modules/filebrowser/patches/home/widgets/strip")
        Strip.build(ctx)
        for _i, widget in ipairs(created) do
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
        rawset(_G, "__ZEN_UI_SET_OPENING_BANNER_COVER", nil)
    end)

    it("dims finished covers even when strip badges are hidden", function()
        rawset(_G, "__ZEN_UI_PLUGIN", {
            config = {
                browser_cover_badges = { dim_finished_books = true },
            },
        })
        cover_frame_border = 2
        local Strip = require("modules/filebrowser/patches/home/widgets/strip")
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
        for _i, widget in ipairs(created) do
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
        rawset(_G, "__ZEN_UI_PLUGIN", {
            config = {
                browser_cover_badges = {
                    dim_finished_books = true,
                    show_mosaic_progress = true,
                },
            },
        })
        local Strip = require("modules/filebrowser/patches/home/widgets/strip")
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
        for _i, widget in ipairs(created) do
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
        rawset(_G, "__ZEN_UI_PLUGIN", {
            config = {
                features = { browser_cover_rounded_corners = true },
                browser_cover_badges = { show_new_banner = true },
            },
        })
        cover_frame_border = 2
        local banners = 0
        ZenSpec.replace("common/ui/corner_banner", {
            paint = function() banners = banners + 1 end,
        })
        require("modules/filebrowser/patches/home/widgets/strip").build{
            width = 600, height = 300, component_id = "strip",
            module_cfg = { count = 3, interactive = false, show_badges = true },
            data = { getBooksForStrip = function()
                return {{ path = "/book.epub", status = "new" }}
            end },
        }
        local rectangles = 0
        for _i, widget in ipairs(created) do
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
        rawset(_G, "__ZEN_UI_PLUGIN", { config = config })
        require("modules/filebrowser/patches/home/widgets/strip").build{
            width = 600, height = 300, component_id = "strip",
            module_cfg = { count = 3, interactive = false, show_badges = true },
            data = { getBooksForStrip = function()
                return {{ path = "/book.epub", status = "reading", percent = 0.45,
                    pages = 120, series_index = 2 }}
            end },
        }
        local cover
        for _i, widget in ipairs(created) do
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
            for _j, widget in ipairs(created) do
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
        rawset(_G, "__ZEN_UI_PLUGIN", { config = config })
        require("modules/filebrowser/patches/home/widgets/strip").build{
            width = 600, height = 300, component_id = "strip",
            module_cfg = { count = 3, interactive = false, show_badges = true },
            data = { getBooksForStrip = function()
                return {{ path = "/book.epub", status = "reading", percent = 0.45,
                    pages = 120, series_index = 123 }}
            end },
        }
        local cover
        for _i, widget in ipairs(created) do
            if widget.kind == "cover" then cover = widget; break end
        end
        assert.is_table(cover)
        local function painted_series_size()
            for _i, widget in ipairs(created) do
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
            local real = package.loaded["common/badge_icon"]
            finally(function() package.loaded["common/badge_icon"] = real end)
            pack_icons, icon_paints = {}, {}
            ZenSpec.replace("common/badge_icon", {
                paintPack = function(_bb, name, cx, cy, size)
                    local icon = pack_icons[name]
                    if not icon then return false end
                    icon_paints[#icon_paints + 1] = { name = name, icon = icon, cx = cx, cy = cy, size = size }
                    return icon ~= "/broken.svg"
                end,
            })
            ZenSpec.unload("modules/filebrowser/patches/home/widgets/strip_common")
            ZenSpec.unload("modules/filebrowser/patches/home/widgets/strip")
            rawset(_G, "__ZEN_UI_PLUGIN", { config = { browser_cover_badges = cover_badges } })
            require("modules/filebrowser/patches/home/widgets/strip").build{
                width = 600, height = 300, component_id = "strip",
                module_cfg = { count = 3, interactive = false, show_badges = true },
                data = { getBooksForStrip = function()
                    return {{ path = "/book.epub", status = status or "reading", percent = 0.45, is_fav = true }}
                end },
            }
            for _i, widget in ipairs(created) do
                if widget.kind == "cover" then return widget end
            end
        end

        it("draw the favorite badge from the icon pack's favorite_badge when it has one", function()
            local cover = strip_cover({ show_favorite_badge = true })
            cover:paintTo(bb, 0, 0)
            assert.are.same({}, icon_paints)
            assert.is_true(has_text("☆"))

            created = {}
            cover = strip_cover({ show_favorite_badge = true })
            pack_icons.favorite_badge = "/pack/favorite_badge.svg"
            cover:paintTo(bb, 0, 0)
            assert.are.equal(1, #icon_paints)
            assert.are.equal("/pack/favorite_badge.svg", icon_paints[1].icon)
            assert.is_true(icon_paints[1].size > 0)
            assert.is_false(has_text("☆"))

            -- An icon that can't be drawn: the star after all.
            pack_icons.favorite_badge = "/broken.svg"
            cover:paintTo(bb, 0, 0)
            assert.is_true(has_text("☆"))
        end)

        it("draw the read status badge from the icon pack's status icons when it has them", function()
            local icons = require("common/inline_icon_map")
            for _i, case in ipairs({
                { status = "complete", name = "complete_badge" },
                { status = "tbr", name = "tbr_badge", glyph = icons.tbr },
                { status = "abandoned", name = "on_hold_badge", glyph = icons.on_hold },
            }) do
                created = {}
                local cover = strip_cover({ show_mosaic_progress = true }, case.status)
                cover:paintTo(bb, 0, 0)
                assert.are.same({}, icon_paints)
                if case.glyph then assert.is_true(has_text(case.glyph)) end

                created = {}
                cover = strip_cover({ show_mosaic_progress = true }, case.status)
                pack_icons[case.name] = "/pack/" .. case.name .. ".svg"
                cover:paintTo(bb, 0, 0)
                assert.are.equal(1, #icon_paints)
                assert.are.equal(case.name, icon_paints[1].name)
                assert.is_true(icon_paints[1].size > 0)
                if case.glyph then assert.is_false(has_text(case.glyph)) end
            end
        end)

        it("keep the percentage as text", function()
            local cover = strip_cover({ show_mosaic_progress = true }, "reading")
            pack_icons.complete_badge = "/pack/complete_badge.svg"
            cover:paintTo(bb, 0, 0)
            assert.are.same({}, icon_paints)
            assert.is_true(has_text("45%"))
        end)
    end)

    describe("book source badges", function()
        local painted, room, shifts, asked
        local function strip_cover(show_badges)
            local real = package.loaded["common/source_badge"]
            finally(function() package.loaded["common/source_badge"] = real end)
            painted, room, shifts, asked = 0, 10, {}, nil
            ZenSpec.replace("common/source_badge", {
                get = function(path) if path == "/cloud.epub" then return { icon = "/cloud.svg" } end end,
                shift = function(_w, _h, _config, series_radius, left_limit)
                    asked = { series = series_radius, pages = left_limit }
                    return room
                end,
                paint = function(_bb, _badge, _x, _y, _w, _h, _config, shift)
                    painted = painted + 1
                    shifts[#shifts + 1] = shift
                end,
            })
            rawset(_G, "__ZEN_UI_PLUGIN", { config = {
                browser_series_badge = { show_series_badge = true },
                browser_page_count = { show_page_count = true },
            } })
            require("modules/filebrowser/patches/home/widgets/strip").build{
                width = 600, height = 300, component_id = "strip",
                module_cfg = { count = 3, interactive = false, show_badges = show_badges },
                data = { getBooksForStrip = function()
                    return {{ path = "/cloud.epub", status = "reading", series_index = 2, pages = 120 }}
                end },
            }
            for _i, widget in ipairs(created) do
                if widget.kind == "cover" then return widget end
            end
        end
        local bb = { paintRect = function() end, paintRectRGB32 = function() end }

        it("are left out with the strip's badges turned off", function()
            local cover = strip_cover(false)
            assert.is_table(cover)
            cover:paintTo(bb, 0, 0)
            assert.are.equal(0, painted)
        end)

        it("move left of the series number when there's room for both", function()
            local cover = strip_cover(true)
            cover:paintTo(bb, 0, 0)
            assert.are.equal(1, painted)
            assert.are.same({ 10 }, shifts)
            assert.is_true(has_text("#2"))
            -- Told about both of ZenOS's badges along the bottom.
            assert.is_number(asked.series)
            assert.is_true(asked.pages > 0)
        end)

        it("give way to the series number on a cover too small for both", function()
            local cover = strip_cover(true)
            room = nil
            cover:paintTo(bb, 0, 0)
            assert.are.equal(0, painted)
            assert.is_true(has_text("#2"))
        end)
    end)

    it("reduces the page size when the strip is too narrow for readable covers", function()
        local requested = {}
        local Strip = require("modules/filebrowser/patches/home/widgets/strip")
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
        local Common = require("modules/filebrowser/patches/home/widgets/strip_common")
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
        local Strip = require("modules/filebrowser/patches/home/widgets/strip")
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
        for _i, widget in ipairs(created) do
            if widget.kind == "ui/widget/verticalspan" and widget.width == 10 then
                row_gaps = row_gaps + 1
            end
        end
        assert.are.equal(1, row_gaps)
    end)

    it("aligns two-row covers with the controls inset", function()
        cover_frame_border = 2
        local books = {}
        for i = 1, 8 do
            books[i] = { path = "/library/" .. tostring(i) .. ".epub" }
        end
        local Strip = require("modules/filebrowser/patches/home/widgets/strip")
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
        for _i, widget in ipairs(created) do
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
        assert.are.equal(controls_width, 580 + cover_frame_border * 2)
    end)

    it("uses two-row vertical edge slack to grow covers", function()
        local books = {}
        for i = 1, 8 do
            books[i] = { path = "/library/" .. tostring(i) .. ".epub" }
        end
        local Strip = require("modules/filebrowser/patches/home/widgets/strip")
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
        for _i, widget in ipairs(created) do
            if widget.kind == "cover" then
                cover_heights[#cover_heights + 1] = widget.height
            end
        end
        -- (400 - 48 controls - 18 controls gap - 22 page dots band - 14 row gaps) / 2
        assert.are.same({ 149, 149, 149, 149, 149, 149, 149, 149 },
            cover_heights)
    end)

    it("keeps two-row cover dimensions and slots stable on sparse groups", function()
        local Strip = require("modules/filebrowser/patches/home/widgets/strip")
        local function layout(book_count)
            local books = {}
            for i = 1, book_count do
                books[i] = { path = "/library/" .. tostring(i) .. ".epub" }
            end
            local first_created = #created + 1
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
            for i = first_created, #created do
                local widget = created[i]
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

    it("extends strip-control hit targets past their outer edges", function()
        touch_device = true
        local activated = {}
        local StripControls = require(
            "modules/filebrowser/patches/home/widgets/strip_controls")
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
        for _i, widget in ipairs(created) do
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
        assert.are.same({}, feedback_regions)
    end)

    it("left-aligns one-row covers with the shared content inset", function()
        cover_frame_border = 2
        local books = {}
        for i = 1, 4 do
            books[i] = { path = "/library/" .. tostring(i) .. ".epub" }
        end
        local Strip = require("modules/filebrowser/patches/home/widgets/strip")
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
        for _i, widget in ipairs(created) do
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
        assert.are.equal(controls_width, row_width + cover_frame_border * 2)
    end)

    it("left-aligns a partial one-row strip unless centering is enabled", function()
        local Strip = require("modules/filebrowser/patches/home/widgets/strip")
        local books = { { path = "/library/one.epub" } }
        local function row_container_kind(center_books)
            local first_created = #created + 1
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
            for i = first_created, #created do
                local widget = created[i]
                if widget.dimen.w == 580 and widget.dimen.h == 196 then
                    return widget.kind
                end
            end
        end

        assert.are.equal("ui/widget/container/leftcontainer", row_container_kind(false))
        assert.are.equal("ui/widget/container/centercontainer", row_container_kind(true))
    end)

    it("keeps cover dimensions stable on a partial control category", function()
        local Strip = require("modules/filebrowser/patches/home/widgets/strip")
        local function cover_heights(book_count)
            local books = {}
            for i = 1, book_count do
                books[i] = { path = "/library/" .. tostring(i) .. ".epub" }
            end
            local first_created = #created + 1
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
            for i = first_created, #created do
                if created[i].kind == "cover" then
                    heights[#heights + 1] = created[i].height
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
        local Strip = require("modules/filebrowser/patches/home/widgets/strip")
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
        local Strip = require("modules/filebrowser/patches/home/widgets/strip")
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
        local Strip = require("modules/filebrowser/patches/home/widgets/strip")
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
        screen_width, screen_height = 1080, 2340
        local books = {}
        for i = 1, 4 do
            books[i] = { path = "/library/" .. tostring(i) .. ".epub" }
        end
        local Strip = require("modules/filebrowser/patches/home/widgets/strip")
        Strip.build({
            width = 600,
            height = 300,
            component_id = "strip",
            module_cfg = { count = 4, interactive = false },
            data = { getBooksForStrip = function() return books end },
        })

        local book_gaps = {}
        for _i, widget in ipairs(created) do
            if widget.kind == "ui/widget/horizontalspan" then
                book_gaps[#book_gaps + 1] = widget.width
            end
        end
        assert.are.same({ 24, 24, 24 }, book_gaps)
    end)

    it("renders an empty recent-history state", function()
        local Strip = require("modules/filebrowser/patches/home/widgets/strip")
        local widget = Strip.build({
            width = 500,
            height = 140,
            face_label = { size = 12 },
            component_id = "strip",
            module_cfg = {},
            data = { getBooksForStrip = function() return {} end },
        })

        assert.is_table(widget)
        assert.are.equal(0, #cover_books)
        assert.are.same({ true }, empty_sources)
        assert.is_true(has_text("Start reading a book to fill this space."))
    end)

    it("keeps strip text and icons at their original sizes when font metrics exceed the row height", function()
        local TextWidget = widget_class("ui/widget/textwidget")
        ZenSpec.replace("ui/widget/textwidget", { new = function(_self, values)
            local widget = TextWidget:new(values)
            widget.getSize = function(self)
                return { w = #self.text * self.face.size / 2, h = self.face.size * 3 }
            end
            return widget
        end })
        require("modules/filebrowser/patches/home/widgets/strip_controls").build{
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
        for _i, widget in ipairs(created) do
            if widget.kind == "ui/widget/textwidget" and not widget.free_calls then
                sizes[widget.text] = widget.face.size
            elseif widget.kind == "ui/widget/iconwidget" then
                search_icon = widget
            end
        end
        local icons = require("common/inline_icon_map")
        assert.equals(10, sizes.Recent)
        assert.equals(10, sizes.Group)
        for _i, icon in ipairs({ icons.arrow_left, icons.arrow_right }) do
            assert.equals(14, sizes[icon])
        end
        assert.is_nil(sizes[icons.search])
        assert.matches("icons/quick_search.svg$", search_icon.file)
        assert.same({ 14, 14 }, { search_icon.width, search_icon.height })
    end)

    it("centres the page chevrons on their ink and leaves the search icon to its cell", function()
        local painted = {}
        package.loaded["common/utils"].paintBadgeText = function(bb, widget, cx, cy)
            painted[#painted + 1] = { bb, widget.text, cx, cy }
        end
        require("modules/filebrowser/patches/home/widgets/strip_controls").build{
            width = 600, height = 30,
            controls = {
                order = { "page_left", "recent", "search", "page_right" },
                show_buttons = { page_left = true, recent = true, search = true, page_right = true },
                labels = {}, custom_buttons = {},
            },
        }
        local icons = require("common/inline_icon_map")
        local cells = {}
        for _i, widget in ipairs(created) do
            local child = widget.kind == "ui/widget/container/centercontainer" and widget[1]
            if child and (child.kind == "ui/widget/iconwidget" or child.text == icons.arrow_left
                    or child.text == icons.arrow_right) then
                cells[#cells + 1] = widget
                widget:paintTo("bb", 100, 40)
            end
        end

        assert.equals(3, #cells)
        local left, right = cells[1].dimen, cells[3].dimen
        assert.same({
            { "bb", icons.arrow_left, 100 + left.w / 2, 40 + left.h / 2 },
            { "bb", icons.arrow_right, 100 + right.w / 2, 40 + right.h / 2 },
        }, painted)
    end)

    it("sizes dynamic tabs evenly between compact page controls", function()
        rawset(_G, "__ZEN_UI_PLUGIN", {
            config = { features = { browser_cover_rounded_corners = true } },
        })
        local controls = {
            enabled = true,
            order = { "page_left", "recent", "search", "to_be_read", "page_right" },
            show_buttons = {
                page_left = true, recent = true, search = true,
                to_be_read = true, page_right = true,
            },
            labels = {},
            custom_buttons = {},
        }
        local Strip = require("modules/filebrowser/patches/home/widgets/strip")
        Strip.build({
            width = 600,
            height = 300,
            component_id = "strip",
            module_cfg = {
                count = 4,
                controls = controls,
            },
            data = { getStripItemsForPage = function() return {} end },
        })

        local outer_frames = {}
        local tab_frames = {}
        local dividers = {}
        local icon_cells = {}
        local icon_map = require("common/inline_icon_map")
        for _i, widget in ipairs(created) do
            if widget.kind == "ui/widget/container/framecontainer"
                    and widget.height == 30 and widget.bordersize == 2 then
                outer_frames[#outer_frames + 1] = widget
            elseif widget.kind == "ui/widget/container/framecontainer"
                    and widget.height == 26 then
                tab_frames[#tab_frames + 1] = widget
            elseif widget.kind == "ui/widget/linewidget"
                    and widget.dimen.h == 26 then
                dividers[#dividers + 1] = widget
            elseif widget.kind == "ui/widget/container/centercontainer"
                    and widget[1] and (widget[1].text == icon_map.arrow_left
                        or widget[1].text == icon_map.arrow_right) then
                icon_cells[widget[1].text] = widget
            elseif widget.kind == "ui/widget/container/centercontainer"
                    and widget[1] and widget[1].kind == "ui/widget/iconwidget" then
                icon_cells.search = widget
            end
        end
        assert.are.equal(1, #outer_frames)
        assert.are.equal(584, outer_frames[1].width)
        assert.are.equal(4, outer_frames[1].radius)
        assert.are.equal(2, #tab_frames)
        assert.are.same({ 159, 158 }, {
            tab_frames[1].width,
            tab_frames[2].width,
        })
        assert.are.same({ 0, 0 }, {
            tab_frames[1].bordersize,
            tab_frames[2].bordersize,
        })
        assert.are.equal("\u{E840}", icon_map.arrow_left)
        assert.are.equal("\u{E841}", icon_map.arrow_right)
        assert.are.equal(50, icon_cells[icon_map.arrow_left].dimen.w)
        assert.are.equal(159, icon_cells.search.dimen.w)
        assert.are.equal(26, icon_cells.search.dimen.h)
        assert.are.equal(50, icon_cells[icon_map.arrow_right].dimen.w)
        assert.is_true(math.abs(tab_frames[1].width - tab_frames[2].width) <= 1)
        for _i, icon in ipairs({ icon_map.arrow_left, icon_map.arrow_right }) do
            assert.are.equal(26, icon_cells[icon].dimen.h)
            assert.are.equal(0, icon_cells[icon][1].padding)
        end
        assert.are.equal(4, #dividers)
        for _i, divider in ipairs(dividers) do
            assert.are.equal(1, divider.dimen.w)
            assert.are.equal("black", divider.background)
        end
        assert.is_true(has_text("Recent"))
        assert.is_true(has_text("To Be Read"))
        assert.is_true(has_text(icon_map.arrow_left))
        assert.is_false(has_text(icon_map.search))
        assert.is_true(has_text(icon_map.arrow_right))

        local first_wide_widget = #created + 1
        require("modules/filebrowser/patches/home/widgets/strip_controls").build({
            width = 785,
            height = 30,
            controls = controls,
            on_source = function() return true end,
            on_action = function() return true end,
        })
        local wide_search_width
        local wide_label_widths = {}
        for i = first_wide_widget, #created do
            local widget = created[i]
            if widget.kind == "ui/widget/container/centercontainer"
                    and widget[1] and widget[1].kind == "ui/widget/iconwidget" then
                wide_search_width = widget.dimen.w
            elseif widget.kind == "ui/widget/container/framecontainer"
                    and widget.height == 26 then
                wide_label_widths[#wide_label_widths + 1] = widget.width
            end
        end
        assert.are.equal(226, wide_search_width)
        assert.are.same({ 226, 225 }, wide_label_widths)
    end)

    it("preserves the strip accent and contrast across dark mode round trips", function()
        require("ffi/loadlib")
        ZenSpec.unload("ffi/blitbuffer")
        local Blitbuffer = require("ffi/blitbuffer")
        local screen = require("device").screen
        screen.isColorScreen = function() return true end
        rawset(_G, "__ZEN_UI_PLUGIN", { config = { accent_color = "#204080" } })
        local FrameContainer = widget_class("ui/widget/container/framecontainer")
        ZenSpec.replace("ui/widget/container/framecontainer", { new = function(_self, values)
            values.paintTo = function(self, bb, x, y)
                bb:paintRectRGB32(x, y, self.width, self.height, self.background)
            end
            return FrameContainer:new(values)
        end })
        local StripControls = require("modules/filebrowser/patches/home/widgets/strip_controls")
        local accent = Blitbuffer.ColorRGB32(32, 64, 128, 255)
        for _i, initially_dark in ipairs({ false, true }) do
            screen.night_mode = initially_dark
            local frame, targets = StripControls.build{
                width = 600, height = 30, active_id = "recent",
                controls = {
                    order = { "recent", "to_be_read" },
                    show_buttons = { recent = true, to_be_read = true },
                    labels = {}, custom_buttons = {},
                },
                prepare_focus = function(_target, widget) return widget end,
            }
            local cell = frame[1][1]
            local bb = Blitbuffer.new(cell.width, cell.height, Blitbuffer.TYPE_BBRGB32)
            for _j, night_mode in ipairs({ initially_dark, not initially_dark, initially_dark }) do
                screen.night_mode = night_mode
                cell:paintTo(bb, 0, 0)
                local color = bb:getPixel(0, 0):getColorRGB32()
                if night_mode then color = color:invert() end
                assert.are.equal(tostring(accent), tostring(color))
                local foreground = night_mode and Blitbuffer.COLOR_BLACK or Blitbuffer.COLOR_WHITE
                assert.are.equal(foreground, cell[1][1].fgcolor)
                assert.are.equal(foreground, targets[1].focus_color)
            end
            bb:free()
        end
    end)

    it("outlines a lone source tab, including when page arrows are visible", function()
        local StripControls = require("modules/filebrowser/patches/home/widgets/strip_controls")
        for _i, arrows in ipairs({ false, true }) do
            local frame, targets = StripControls.build{
                width = 600, height = 30, active_id = "other_series", active_group = "A Series",
                controls = {
                    order = { "page_left", "next_series", "other_series", "page_right" },
                    show_buttons = { page_left = arrows, page_right = arrows,
                        next_series = false, other_series = true },
                    labels = {}, custom_buttons = {
                        { id = "next_series", type = "custom_source", label = "Next in series", paths = {} },
                        { id = "other_series", type = "custom_source", label = "Other series", paths = { "book" } },
                    },
                },
                prepare_focus = function(_target, widget) return widget end,
                on_source = function(entry)
                    assert.are.equal("other_series", entry.id)
                    return true
                end,
            }
            local cell = frame[1][arrows and 3 or 1]
            assert.are.equal(2, frame.bordersize)
            assert.are.equal("black", frame.color)
            assert.are.equal("white", cell.background)
            assert.are.equal("black", cell[1][1].fgcolor)
            assert.are.equal("A Series", cell[1][1].text)
            local target = targets[arrows and 2 or 1]
            assert.are.equal("black", target.focus_color)
            assert.is_true(target.activate())
        end
    end)

    it("squares strip controls when rounded library covers are disabled", function()
        rawset(_G, "__ZEN_UI_PLUGIN", {
            config = { features = { browser_cover_rounded_corners = false } },
        })
        local Strip = require("modules/filebrowser/patches/home/widgets/strip")
        Strip.build({
            width = 600,
            height = 300,
            component_id = "strip",
            module_cfg = {
                count = 4,
                controls = {
                    enabled = true,
                    order = { "recent" },
                    show_buttons = { recent = true },
                    labels = {},
                    custom_buttons = {},
                },
            },
            data = { getStripItemsForPage = function() return {} end },
        })

        for _i, widget in ipairs(created) do
            if widget.kind == "ui/widget/container/framecontainer"
                    and widget.height == 30 and widget.bordersize == 2 then
                assert.are.equal(0, widget.radius)
                return
            end
        end
        error("strip controls frame not found")
    end)

    it("keeps normal tab text stable while fitting a long active group label", function()
        local StripControls = require(
            "modules/filebrowser/patches/home/widgets/strip_controls")
        StripControls.build({
            width = 600,
            height = 20,
            active_id = "tags",
            active_group = "A very long tag name that needs truncation",
            controls = {
                order = { "recent", "to_be_read", "tags", "search" },
                show_buttons = {
                    recent = true, to_be_read = true, tags = true, search = true,
                },
                labels = { tags = "Tags" },
                custom_buttons = {},
            },
            on_source = function() return true end,
            on_action = function() return true end,
        })

        local text_widgets = {}
        local search_icon
        for _i, widget in ipairs(created) do
            if widget.kind == "ui/widget/textwidget" and widget.text then
                text_widgets[widget.text] = widget
            elseif widget.kind == "ui/widget/iconwidget" then
                search_icon = widget
            end
        end
        assert.are.equal(10, text_widgets.Recent.face.size)
        assert.are.equal(10, text_widgets["To Be Read"].face.size)
        assert.are.equal(9,
            text_widgets["A very long tag name that needs truncation"].face.size)
        assert.is_true(
            text_widgets["A very long tag name that needs truncation"].truncate_with_ellipsis)
        assert.is_nil(text_widgets[require("common/inline_icon_map").search])
        assert.are.equal(14, search_icon.width)
    end)

    it("applies the configured control font style", function()
        local StripControls = require(
            "modules/filebrowser/patches/home/widgets/strip_controls")
        StripControls.build({
            width = 600,
            height = 30,
            controls = {
                order = { "recent", "search" },
                show_buttons = { recent = true, search = true },
                labels = {},
                custom_buttons = {},
                text_style = {
                    font_face = "ControlFont",
                    font_size = 13,
                    bold = true,
                },
            },
            on_source = function() return true end,
            on_action = function() return true end,
        })

        local recent
        for _i, widget in ipairs(created) do
            if widget.kind == "ui/widget/textwidget" and widget.text == "Recent" then
                recent = widget
                break
            end
        end
        assert.are.equal("ControlFont", recent.face.name)
        assert.are.equal(13, recent.face.size)
        assert.is_true(recent.bold)
    end)

    it("prepares every visible control for non-touch focus and activation", function()
        local prepared = {}
        local activated = {}
        local StripControls = require(
            "modules/filebrowser/patches/home/widgets/strip_controls")
        local targets = select(2, StripControls.build({
            width = 600,
            height = 20,
            active_id = "recent",
            controls = {
                order = { "recent", "to_be_read", "books", "search" },
                show_buttons = {
                    recent = true, to_be_read = true, books = true, search = true,
                },
                labels = {}, custom_buttons = {},
            },
            prepare_focus = function(target, widget)
                prepared[#prepared + 1] = target
                return widget
            end,
            on_source = function(entry)
                activated[#activated + 1] = entry.id
                return true
            end,
            on_action = function(entry)
                activated[#activated + 1] = entry.id
                return true
            end,
        }))

        assert.are.equal(4, #prepared)
        assert.are.same({
            "strip-control:recent",
            "strip-control:to_be_read",
            "strip-control:books",
            "strip-control:search",
        }, {
            targets[1].key, targets[2].key, targets[3].key, targets[4].key,
        })
        assert.are.equal("white", targets[1].focus_color)
        assert.are.equal("black", targets[2].focus_color)
        for _i, target in ipairs(targets) do
            assert.is_true(target.activate())
        end
        assert.are.same({ "recent", "to_be_read", "books", "search" }, activated)
    end)

    it("renders a restored group as the active strip tab", function()
        local requested_source
        local menu = {
            _zen_home_strip_runtime = {
                active_id = "tags",
                source = {
                    kind = "tags",
                    drill = {
                        label = "Adventure",
                    },
                },
            },
        }
        local Strip = require("modules/filebrowser/patches/home/widgets/strip")
        Strip.build({
            width = 600,
            height = 300,
            menu = menu,
            component_id = "strip",
            module_cfg = {
                controls = {
                    enabled = true,
                    order = { "recent", "tags" },
                    show_buttons = { recent = true, tags = true },
                    labels = { tags = "Tags" }, custom_buttons = {},
                },
            },
            data = {
                getStripItemsForPage = function(_self, source)
                    requested_source = source
                    return {}
                end,
            },
        })

        local active_frames = 0
        for _i, widget in ipairs(created) do
            if widget.kind == "ui/widget/container/framecontainer"
                    and widget.height == 26 and widget.background == "black" then
                active_frames = active_frames + 1
            end
        end
        assert.are.equal("Adventure", requested_source.drill.label)
        assert.is_true(has_text("Adventure"))
        assert.are.equal(1, active_frames)
    end)

    it("maps a restored tag source to the active Tags tab", function()
        local menu = {
            _zen_home_strip_runtime = {
                source = { kind = "tag", value = "Adventure" },
            },
        }
        local Strip = require("modules/filebrowser/patches/home/widgets/strip")
        Strip.build({
            width = 600,
            height = 300,
            menu = menu,
            component_id = "strip",
            module_cfg = {
                controls = {
                    enabled = true,
                    order = { "recent", "tags" },
                    show_buttons = { recent = true, tags = true },
                    labels = { tags = "Tags" }, custom_buttons = {},
                },
            },
            data = { getStripItemsForPage = function() return {} end },
        })

        local active_frames = 0
        for _i, widget in ipairs(created) do
            if widget.kind == "ui/widget/container/framecontainer"
                    and widget.height == 26 and widget.background == "black" then
                active_frames = active_frames + 1
            end
        end
        assert.are.equal("tags", menu._zen_home_strip_runtime.active_id)
        assert.is_true(has_text("Adventure"))
        assert.are.equal(1, active_frames)
    end)

    it("repairs a restored source whose control was removed", function()
        local remembered
        local menu = {
            _zen_home_strip_runtime = {
                source = { kind = "authors" },
                active_id = "authors",
            },
        }
        local Strip = require("modules/filebrowser/patches/home/widgets/strip")
        Strip.build({
            width = 600,
            height = 300,
            menu = menu,
            component_id = "strip",
            module_cfg = {
                default_source = { kind = "recent" },
                controls = {
                    enabled = true,
                    order = { "recent", "favorites" },
                    show_buttons = { recent = true, favorites = true },
                    labels = {}, custom_buttons = {},
                },
            },
            data = { getStripItemsForPage = function() return {} end },
            rememberStripState = function(runtime)
                remembered = {
                    source = runtime.source.kind,
                    active_id = runtime.active_id,
                }
            end,
        })

        assert.are.same({ kind = "recent" }, menu._zen_home_strip_runtime.source)
        assert.are.equal("recent", menu._zen_home_strip_runtime.active_id)
        assert.are.same({ source = "recent", active_id = "recent" }, remembered)
    end)

    it("starts on the first visible source tab when controls are enabled", function()
        local requested_source
        local menu = {}
        local Strip = require("modules/filebrowser/patches/home/widgets/strip")
        Strip.build({
            width = 600,
            height = 300,
            menu = menu,
            component_id = "strip",
            module_cfg = {
                default_source = { kind = "recent" },
                controls = {
                    enabled = true,
                    order = { "page_left", "to_be_read", "favorites", "recent" },
                    show_buttons = {
                        page_left = true, to_be_read = false,
                        favorites = true, recent = true,
                    },
                    labels = {}, custom_buttons = {},
                },
            },
            data = {
                getStripItemsForPage = function(_self, source)
                    requested_source = source
                    return {}
                end,
            },
        })

        assert.are.same({ kind = "favorites" }, requested_source)
        assert.are.equal("favorites", menu._zen_home_strip_runtime.active_id)
    end)

    it("switches source tabs in place and delegates normal actions and Search", function()
        local menu = {}
        local rebuilt = 0
        local resets = 0
        local opened = {}
        local remembered = {}
        local targets
        menu._home_rebuild = function() rebuilt = rebuilt + 1; return true end
        rawset(_G, "__ZEN_UI_NAVBAR_OPEN_TAB", function(id)
            opened[#opened + 1] = id
            return true
        end)
        local Strip = require("modules/filebrowser/patches/home/widgets/strip")
        Strip.build({
            width = 600,
            height = 300,
            menu = menu,
            component_id = "strip",
            module_cfg = {
                count = 4,
                default_source = { kind = "recent" },
                controls = {
                    enabled = true,
                    order = { "recent", "to_be_read", "tags", "books", "search" },
                    show_buttons = {
                        recent = true, to_be_read = true, tags = true,
                        books = true, search = true,
                    },
                    labels = {}, custom_buttons = {},
                },
            },
            data = {
                getStripItemsForPage = function() return {} end,
                resetStripPages = function() resets = resets + 1 end,
            },
            registerHomeFocusTarget = function(_target, widget) return widget end,
            prepareHomeFocusTarget = function(_target, widget) return widget end,
            activateStripFocusTargets = function(value) targets = value end,
            rememberStripState = function(runtime)
                remembered[#remembered + 1] = {
                    active_id = runtime.active_id,
                    kind = runtime.source.kind,
                }
            end,
        })

        local by_key = {}
        for _i, target in ipairs(targets) do by_key[target.key] = target end
        assert.are.same({ kind = "recent" }, menu._zen_home_strip_runtime.source)
        assert.is_true(by_key["strip-control:to_be_read"].activate())
        assert.are.same({ kind = "to_be_read" }, menu._zen_home_strip_runtime.source)
        assert.are.equal("to_be_read", menu._zen_home_strip_runtime.active_id)
        assert.are.equal(1, rebuilt)
        assert.are.equal(1, resets)

        assert.is_true(by_key["strip-control:books"].activate())
        assert.is_true(by_key["strip-control:tags"].activate())
        assert.are.same({ kind = "tags" }, menu._zen_home_strip_runtime.source)
        assert.are.equal("tags", menu._zen_home_strip_runtime.active_id)
        assert.is_true(by_key["strip-control:search"].activate())
        assert.are.same({ "books", "search" }, opened)
        assert.are.equal(2, rebuilt)
        assert.are.equal(2, resets)
        assert.are.same({
            { active_id = "recent", kind = "recent" },
            { active_id = "to_be_read", kind = "to_be_read" },
            { active_id = "tags", kind = "tags" },
        }, remembered)
    end)

    it("keeps a borrowed Home offset when switching between books and paged tags", function()
        local Strip = require("modules/filebrowser/patches/home/widgets/strip")
        local menu, bounds, targets = {}, nil, nil
        local books, groups = {}, {}
        for i = 1, 4 do
            books[i] = { path = "/library/" .. i .. ".epub" }
            groups[i] = {
                is_group = true, group_kind = "tags", group_label = "Tag " .. i,
                group_files = { books[i].path }, group_count = 1,
            }
        end
        local ctx = {
            width = 600,
            height = 300,
            menu = menu,
            component_id = "strip",
            row_space_below = 64,
            module_cfg = {
                count = 4,
                controls = {
                    enabled = true, order = { "recent", "tags" },
                    show_buttons = { recent = true, tags = true },
                    labels = {}, custom_buttons = {},
                },
            },
            data = {
                getStripItemsForPage = function(_self, source)
                    return source.kind == "tags" and groups or books
                end,
                getStripPageInfo = function(_self, source)
                    return { total_pages = source.kind == "tags" and 2 or 1 }
                end,
            },
            prepareHomeFocusTarget = function(_target, child) return child end,
            activateStripFocusTargets = function(value) targets = value end,
            setContentBounds = function(value) bounds = value end,
        }
        menu._home_rebuild = function()
            Strip.build(ctx)
            bounds.set_shift(bounds.max_shift)
        end
        Strip.build(ctx)
        local original = {
            top = bounds.top, bottom = bounds.bottom,
            shift = bounds.max_shift + ctx.row_space_below,
        }
        bounds.set_shift(original.shift)
        for _i, key in ipairs({ "strip-control:tags", "strip-control:recent" }) do
            local control
            for _j, target in ipairs(targets) do
                if target.key == key then control = target end
            end
            assert.is_true(control.activate())
            assert.are.equal(original.top, bounds.top)
            assert.are.equal(original.bottom, bounds.bottom)
            assert.are.equal(original.shift, menu._zen_home_strip_runtime._visual_shift)
        end
        assert.are.equal(4, #folder_calls.builds)
    end)

    it("uses the previous and next controls to page the strip", function()
        local current_page = 0
        local shifted = {}
        local refreshed = 0
        local targets
        local opened = {}
        rawset(_G, "__ZEN_UI_NAVBAR_OPEN_TAB", function(id)
            opened[#opened + 1] = id
            return true
        end)
        local Strip = require("modules/filebrowser/patches/home/widgets/strip")
        Strip.build({
            width = 600,
            height = 300,
            component_id = "strip",
            module_cfg = {
                count = 4,
                controls = {
                    enabled = true,
                    order = { "page_left", "to_be_read", "search", "tags", "page_right" },
                    show_buttons = {
                        page_left = true, to_be_read = true, search = true,
                        tags = true, page_right = true,
                    },
                    labels = {}, custom_buttons = {},
                },
            },
            data = {
                getStripItemsForPage = function(_self, _source, _count, _order,
                        _component_id, delta)
                    return {{
                        path = "/library/page-" .. tostring(current_page + delta) .. ".epub",
                    }}, true
                end,
            },
            shiftStrip = function(_source, _count, _order, direction,
                    _component_id, _two_rows, refresh)
                shifted[#shifted + 1] = direction
                current_page = current_page + (direction == "next" and 1 or -1)
                refresh()
                return true
            end,
            refreshStrip = function() refreshed = refreshed + 1 end,
            prepareHomeFocusTarget = function(_target, widget) return widget end,
            activateStripFocusTargets = function(value) targets = value end,
        })

        local by_key = {}
        for _i, target in ipairs(targets) do by_key[target.key] = target end
        assert.is_true(by_key["strip-control:page_right"].activate())
        assert.are.equal(1, current_page)
        assert.is_true(by_key["strip-control:page_left"].activate())
        assert.are.equal(0, current_page)
        assert.are.same({ "next", "previous" }, shifted)
        assert.are.equal(2, refreshed)
        assert.are.same({}, opened)
    end)

    it("registers the strip page handler for physical page turns", function()
        local current_page = 0
        local shifted = {}
        local handler
        local unregistered = 0
        local Strip = require("modules/filebrowser/patches/home/widgets/strip")
        local widget = Strip.build({
            width = 600,
            height = 160,
            component_id = "strip",
            module_cfg = { count = 1, interactive = true },
            data = {
                getStripItemsForPage = function(_self, _source, _count, _order,
                        _component_id, delta)
                    return {{
                        path = "/library/page-" .. tostring(current_page + delta) .. ".epub",
                    }}, true
                end,
            },
            shiftStrip = function(_source, _count, _order, direction,
                    _component_id, _two_rows, refresh)
                shifted[#shifted + 1] = direction
                current_page = current_page + (direction == "next" and 1 or -1)
                refresh()
                return true
            end,
            registerStripPageHandler = function(value)
                handler = value
                return function() unregistered = unregistered + 1 end
            end,
            refreshStrip = function() end,
        })

        assert.is_function(handler)
        assert.is_true(handler("next"))
        assert.is_true(handler("previous"))
        assert.are.same({ "next", "previous" }, shifted)
        widget:free()
        assert.are.equal(1, unregistered)
    end)

    it("does nothing on control hold outside edit mode", function()
        touch_device = true
        local targets
        local Strip = require("modules/filebrowser/patches/home/widgets/strip")
        Strip.build({
            width = 600,
            height = 300,
            component_id = "strip",
            module_cfg = {
                default_source = { kind = "recent" },
                controls = {
                    enabled = true,
                    order = { "recent", "to_be_read", "books" },
                    show_buttons = { recent = true, to_be_read = true, books = true },
                    labels = {}, custom_buttons = {},
                },
            },
            data = { getStripItemsForPage = function() return {} end },
            prepareHomeFocusTarget = function(_target, widget) return widget end,
            activateStripFocusTargets = function(value) targets = value end,
        })

        for _i, widget in ipairs(created) do
            assert.is_nil(widget.onHoldStripControl)
        end

        local by_key = {}
        for _i, target in ipairs(targets) do by_key[target.key] = target end
        assert.is_nil(by_key["strip-control:recent"].context)
        assert.is_nil(by_key["strip-control:to_be_read"].context)
        assert.is_nil(by_key["strip-control:books"].context)
    end)

    it("opens Strip settings from every control hold in edit mode", function()
        touch_device = true
        local settings_opened = 0
        local targets
        local Strip = require("modules/filebrowser/patches/home/widgets/strip")
        Strip.build({
            width = 600,
            height = 300,
            component_id = "strip",
            editMode = true,
            module_cfg = {
                default_source = { kind = "recent" },
                controls = {
                    enabled = true,
                    order = { "recent", "search" },
                    show_buttons = { recent = true, search = true },
                    labels = {}, custom_buttons = {},
                },
            },
            data = { getStripItemsForPage = function() return {} end },
            prepareHomeFocusTarget = function(_target, widget) return widget end,
            activateStripFocusTargets = function(value) targets = value end,
            openWidgetSettings = function()
                settings_opened = settings_opened + 1
                return true
            end,
        })

        local control_inputs = {}
        for _i, widget in ipairs(created) do
            if type(widget.onHoldStripControl) == "function" then
                control_inputs[#control_inputs + 1] = widget
            end
        end
        assert.are.equal(2, #control_inputs)
        assert.is_true(control_inputs[1]:onHoldStripControl(
            nil, { pos = { x = 1, y = 1 } }))

        local by_key = {}
        for _i, target in ipairs(targets) do by_key[target.key] = target end
        assert.is_true(by_key["strip-control:recent"].context())
        assert.is_true(by_key["strip-control:search"].context())
        assert.are.equal(3, settings_opened)
    end)

    it("keeps a group cover at book size, drills into it, and returns to its source", function()
        rawset(_G, "__ZEN_UI_PLUGIN", {
            config = {
                browser_folder_cover = {
                    name_centered = true,
                    name_opaque = true,
                    show_folder_name = true,
                    show_item_count = true,
                    show_spine_lines = true,
                },
                features = {
                    browser_cover_mosaic_uniform = true,
                    browser_cover_rounded_corners = true,
                },
            },
        })
        local menu = {}
        local rebuilt = 0
        local resets = 0
        local targets
        local held_group
        local remembered = {}
        menu._home_rebuild = function() rebuilt = rebuilt + 1; return true end
        local Strip = require("modules/filebrowser/patches/home/widgets/strip")
        Strip.build({
            width = 600,
            height = 300,
            menu = menu,
            component_id = "strip",
            module_cfg = {
                count = 4,
                show_strip_titles = false,
                default_source = { kind = "tags" },
                controls = {
                    enabled = true,
                    order = { "tags" },
                    show_buttons = { tags = true },
                    labels = { tags = "Tags" }, custom_buttons = {},
                },
            },
            data = {
                getStripItemsForPage = function()
                    return {{
                        is_group = true,
                        group_label = "Fantasy",
                        group_count = 2,
                        group_files = { "/books/a.epub", "/books/b.epub" },
                    }}
                end,
                resetStripPages = function() resets = resets + 1 end,
            },
            registerHomeFocusTarget = function(_target, widget) return widget end,
            prepareHomeFocusTarget = function(_target, widget) return widget end,
            activateStripFocusTargets = function(value) targets = value end,
            showStripGroupMenu = function(book)
                held_group = book
                return true
            end,
            rememberStripState = function(runtime)
                remembered[#remembered + 1] = {
                    active_id = runtime.active_id,
                    label = runtime.source.drill and runtime.source.drill.label,
                }
            end,
        })

        local group_stack_found = false
        for _i, widget in ipairs(created) do
            if widget.kind == "ui/widget/overlapgroup"
                    and not (widget.dimen.w == 600 and widget.dimen.h == 300) then
                group_stack_found = true
                break
            end
        end
        assert.is_false(group_stack_found)
        assert.is_false(has_text("Fantasy (2)"))
        assert.are.equal(0, #cover_books)
        assert.are.same({ "/books/a.epub", "/books/b.epub" },
            folder_calls.build.entry._zen_files)
        assert.are.equal("Fantasy", folder_calls.build.title)
        assert.are.equal(80, folder_calls.build.width)
        assert.is_true(folder_calls.build.options.uniform)
        assert.are.equal(80, folder_calls.overlay.options.width)
        assert.are.equal(folder_calls.build.height,
            folder_calls.overlay.options.height)
        assert.are.equal(0, folder_calls.overlay.options.strip_height)
        assert.is_true(folder_calls.overlay.options.config.browser_folder_cover.name_centered)
        assert.is_true(folder_calls.overlay.options.config.browser_folder_cover.name_opaque)
        assert.is_true(folder_calls.overlay.options.config.features.browser_cover_rounded_corners)
        assert.are.equal(2, folder_calls.decorate.count)
        assert.are.equal(folder_calls.overlay.options.config, folder_calls.decorate.config)

        local by_key = {}
        for _i, target in ipairs(targets) do by_key[target.key] = target end
        assert.are.equal(80, by_key["group:Fantasy"].width)
        assert.is_true(by_key["group:Fantasy"].context())
        assert.are.equal("Fantasy", held_group.group_label)
        assert.is_true(by_key["group:Fantasy"].activate())
        assert.are.equal("Fantasy", menu._zen_home_strip_runtime.source.drill.label)
        assert.are.same({ "/books/a.epub", "/books/b.epub" },
            menu._zen_home_strip_runtime.source.drill.files)
        assert.is_true(by_key["strip-control:tags"].activate())
        assert.is_nil(menu._zen_home_strip_runtime.source.drill)
        assert.are.same({
            { active_id = "tags" },
            { active_id = "tags", label = "Fantasy" },
            { active_id = "tags" },
        }, remembered)
        assert.are.equal(2, rebuilt)
        assert.are.equal(0, resets)
    end)

    it("restores the parent strip page when tapping a group name to go back", function()
        local Strip = require("modules/filebrowser/patches/home/widgets/strip")
        for _i, case in ipairs({
            { id = "tags", source = { kind = "tags" },
                group = { group_label = "Science" } },
            { id = "folder", source = { kind = "folder", value = "/library" },
                group = { group_label = "Subfolder", is_folder = true,
                    folder_path = "/library/Subfolder" } },
            { id = "tags", source = { kind = "tags", drill = { label = "Science" } },
                group = { group_label = "Saga", group_kind = "series" } },
            { id = "tag", source = { kind = "tag", value = "Science" },
                group = { group_label = "Saga", group_kind = "series" } },
        }) do
            local function page_key(source)
                return source.drill and (source.drill.path or source.drill.label)
                    or source.value or source.kind
            end
            local parent_key = page_key(case.source)
            local pages = { [parent_key] = 3 }
            local targets
            local menu = {
                _zen_home_strip_runtime = { source = case.source, active_id = case.id },
            }
            local ctx = {
                width = 600,
                height = 300,
                menu = menu,
                component_id = "strip",
                module_cfg = {
                    controls = {
                        enabled = true,
                        order = { case.id, "page_right" },
                        show_buttons = { [case.id] = true, page_right = true },
                        labels = {},
                        custom_buttons = {
                            { id = "folder", type = "folder", folder = "/library" },
                            { id = "tag", type = "tag", tag = "Science" },
                        },
                    },
                },
                data = {
                    getStripItemsForPage = function(_self, source)
                        local key = page_key(source)
                        return {{ path = key .. "-page-" .. (pages[key] or 1) .. ".epub" }}
                    end,
                    resetStripPages = function() pages = {} end,
                },
                shiftStrip = function(source, _count, _order, _direction,
                        _component_id, _two_rows, refresh)
                    local key = page_key(source)
                    pages[key] = (pages[key] or 1) + 1
                    refresh()
                    return true
                end,
                prepareHomeFocusTarget = function(_target, widget) return widget end,
                activateStripFocusTargets = function(value)
                    targets = {}
                    for _j, target in ipairs(value) do targets[target.key] = target end
                end,
            }
            menu._home_rebuild = function() Strip.build(ctx); return true end
            Strip.build(ctx)
            assert.are.equal(parent_key .. "-page-3.epub", cover_books[#cover_books].path)

            case.group.is_group = true
            assert.is_true(ctx.openStripGroup(case.group))
            local child_key = page_key(menu._zen_home_strip_runtime.source)
            assert.are.equal(child_key .. "-page-1.epub", cover_books[#cover_books].path)
            assert.is_true(targets["strip-control:page_right"].activate())
            assert.are.equal(child_key .. "-page-2.epub", cover_books[#cover_books].path)
            assert.is_true(has_text(case.group.group_label))

            assert.is_true(targets["strip-control:" .. case.id].activate())
            assert.are.equal(parent_key .. "-page-3.epub", cover_books[#cover_books].path)
        end
    end)

    it("returns from a Home tag series to its tag", function()
        local menu = {
            _zen_home_strip_runtime = {
                source = { kind = "tags", drill = { label = "Science" } },
                active_id = "tags",
            },
            _home_rebuild = function() return true end,
        }
        local targets
        local ctx = {
            width = 600,
            height = 300,
            menu = menu,
            component_id = "strip",
            module_cfg = {
                default_source = { kind = "tags" },
                controls = {
                    enabled = true,
                    order = { "tags" },
                    show_buttons = { tags = true },
                    labels = { tags = "Tags" }, custom_buttons = {},
                },
            },
            data = { getStripItemsForPage = function() return {} end },
            prepareHomeFocusTarget = function(_target, widget) return widget end,
            activateStripFocusTargets = function(value) targets = value end,
        }
        require("modules/filebrowser/patches/home/widgets/strip").build(ctx)

        assert.is_true(ctx.openStripGroup({
            is_group = true,
            group_kind = "series",
            group_label = "Saga",
            group_files = { "/books/first.epub", "/books/second.epub" },
        }))
        assert.are.equal("Saga", menu._zen_home_strip_runtime.source.drill.label)
        assert.are.equal("Science", menu._zen_home_strip_runtime.source.drill.parent.label)
        local tag_control
        for _i, target in ipairs(targets) do
            if target.key == "strip-control:tags" then tag_control = target end
        end
        assert(tag_control).activate()
        assert.are.equal("Science", menu._zen_home_strip_runtime.source.drill.label)
    end)

    it("uses Home's active config for group-label corner styling", function()
        rawset(_G, "__ZEN_UI_PLUGIN", {
            config = {
                features = { browser_cover_rounded_corners = true },
            },
        })
        local active_config = {
            browser_folder_cover = { show_folder_name = true },
            features = {
                browser_cover_mosaic_uniform = false,
                browser_cover_rounded_corners = false,
            },
        }
        local Strip = require("modules/filebrowser/patches/home/widgets/strip")
        Strip.build({
            width = 600,
            height = 300,
            zen_config = active_config,
            component_id = "strip",
            module_cfg = {
                count = 1,
                show_strip_titles = false,
                default_source = { kind = "tags" },
                controls = { enabled = false },
            },
            data = {
                getStripItemsForPage = function()
                    return {{
                        is_group = true,
                        group_label = "Fantasy",
                        group_count = 1,
                        group_files = { "/books/a.epub" },
                    }}
                end,
            },
        })

        assert.are.same(active_config, folder_calls.overlay.options.config)
        assert.is_false(folder_calls.overlay.options.config.features
            .browser_cover_rounded_corners)
        assert.is_false(folder_calls.build.options.uniform)
    end)

    it("renders and opens physical subfolders", function()
        local menu = { _home_rebuild = function() return true end }
        local targets
        local remembered_path
        local Strip = require("modules/filebrowser/patches/home/widgets/strip")
        Strip.build({
            width = 600,
            height = 240,
            menu = menu,
            component_id = "strip",
            module_cfg = {
                count = 4,
                show_strip_titles = true,
                default_source = { kind = "folder", value = "/library" },
                controls = { enabled = false },
            },
            data = {
                getStripItemsForPage = function()
                    return {{
                        is_group = true,
                        is_folder = true,
                        group_kind = "folder",
                        group_label = "Subfolder",
                        folder_path = "/library/Subfolder",
                    }}
                end,
                resetStripPages = function() end,
            },
            registerHomeFocusTarget = function(_target, widget) return widget end,
            prepareHomeFocusTarget = function(_target, widget) return widget end,
            activateStripFocusTargets = function(value) targets = value end,
            rememberStripState = function(runtime)
                remembered_path = runtime.source.drill and runtime.source.drill.path
            end,
        })

        assert.are.equal("/library/Subfolder", folder_calls.build.entry.path)
        assert.is_true(folder_calls.build.entry.is_directory)
        assert.is_true(has_text("Subfolder"))

        assert.is_true(targets[1].activate())
        assert.are.equal("/library/Subfolder", remembered_path)
        assert.are.equal("/library/Subfolder",
            menu._zen_home_strip_runtime.source.drill.path)
        assert.is_nil(menu._zen_home_strip_runtime.source.drill.files)
    end)

    it("returns to the groups when the remembered group no longer exists", function()
        local requested, remembered
        local menu = { _zen_home_strip_runtime = {
            source = { kind = "authors", drill = { label = "Robert Jordan\nBrandon Sanderson" } },
            active_id = "authors",
        } }
        require("modules/filebrowser/patches/home/widgets/strip").build({
            width = 600,
            height = 300,
            menu = menu,
            component_id = "strip",
            module_cfg = { controls = {
                enabled = true,
                order = { "authors" },
                show_buttons = { authors = true },
                labels = {},
            } },
            data = {
                isStripGroupMissing = function(_self, source) return source.drill ~= nil end,
                getStripItemsForPage = function(_self, source)
                    requested = { kind = source.kind, drill = source.drill }
                    return {{ path = "/library/a.epub", is_group = true,
                        group_kind = "authors", group_label = "Robert Jordan", group_count = 1 }}
                end,
            },
            registerHomeFocusTarget = function(_target, widget) return widget end,
            prepareHomeFocusTarget = function(_target, widget) return widget end,
            activateStripFocusTargets = function() end,
            rememberStripState = function(runtime)
                remembered = { kind = runtime.source.kind, drill = runtime.source.drill }
            end,
        })

        assert.are.same({ kind = "authors" }, requested)
        assert.are.same({ kind = "authors" }, remembered)
        assert.is_false(has_text("Robert Jordan\nBrandon Sanderson"))
    end)

    it("exposes vertical slack for Home gap balancing", function()
        local books = {
            { path = "/library/a.epub" },
            { path = "/library/b.epub" },
            { path = "/library/c.epub" },
            { path = "/library/d.epub" },
        }
        local content_bounds
        local Strip = require("modules/filebrowser/patches/home/widgets/strip")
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
        local Strip = require("modules/filebrowser/patches/home/widgets/strip")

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

    it("reserves a page dots band and paints Library-style dots for a multi-page source", function()
        local books = {}
        for i = 1, 4 do
            books[i] = { path = "/library/" .. tostring(i) .. ".epub" }
        end
        local Strip = require("modules/filebrowser/patches/home/widgets/strip")
        local function build(page_info)
            local content_bounds
            local first_created = #created + 1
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
            for i = first_created, #created do
                local widget = created[i]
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
        rawset(_G, "__ZEN_UI_SET_OPENING_BANNER_COVER", function(cover)
            captured_cover = cover
        end)
        local book = { path = "/library/alpha.epub", title = "Alpha" }
        local focus_target
        local Strip = require("modules/filebrowser/patches/home/widgets/strip")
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
        touch_device = true
        local first = { path = "/library/first.epub", title = "First" }
        local second = { path = "/library/second.epub", title = "Second" }
        local show_second = false
        local shifted = {}
        local refreshed = 0
        local content_bounds
        local dirty
        local Strip = require("modules/filebrowser/patches/home/widgets/strip")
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
        assert.are.same({ first, second }, cover_books)
        assert.are.equal(1, refreshed)
        assert.are.same({ 8, 498, 604, 175 }, {
            dirty.x, dirty.y, dirty.w, dirty.h,
        })

        assert.is_true(widget:onSwipeStrip(nil, { pos = { x = 20, y = 520 }, direction = "east" }))
        assert.are.equal(first_frame, widget[1])
        assert.are.equal(2, refreshed)
        assert.are.same({ first, second }, cover_books)
    end)

    it("refreshes the painted top border of a two-row strip without controls", function()
        touch_device = true
        ZenSpec.replace("ui/bidi", { mirroredUILayout = function() return false end })
        ZenSpec.replace("util", {})
        ZenSpec.replace("ui/size", {
            border = { window = 0 }, padding = { default = 0 },
            span = { horizontal_default = 0, vertical_default = 0 },
        })
        ZenSpec.replace("ui/widget/imagewidget", widget_class("image"))
        require("device").hasKeys = function() return false end
        require("ffi/blitbuffer").isColor8 = function() return true end
        require("common/cover_utils").BORDER_SIZE = 2
        _G.__ZEN_UI_PLUGIN = { config = { features = { browser_cover_rounded_corners = false } } }
        for _i, name in ipairs({
            "ui/geometry", "ui/widget/widget", "ui/widget/container/widgetcontainer",
            "ui/widget/container/inputcontainer", "ui/widget/container/framecontainer",
            "ui/widget/container/centercontainer", "ui/widget/container/leftcontainer",
            "ui/widget/container/topcontainer", "ui/widget/verticalgroup",
            "ui/widget/verticalspan", "ui/widget/horizontalgroup", "ui/widget/horizontalspan",
            "modules/filebrowser/patches/home/widgets/cover_common",
        }) do
            ZenSpec.unload(name)
        end
        local books = {}
        for i = 1, 8 do books[i] = { title = tostring(i) } end
        local dirty, bounds
        local widget = require("modules/filebrowser/patches/home/widgets/strip").build{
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
        local Strip = require("modules/filebrowser/patches/home/widgets/strip")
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

        assert.are.equal(1, #cover_books)
        widget:paintTo({}, 0, 0)
        assert.are.same({ 0.05 }, scheduled_delays)
        run_scheduled()

        -- 160 - 8 pads - 22 page dots band - 8 row pads
        assert.are.same({ book = book, width = 80, height = 122 }, warmed)
        assert.are.equal(2, #cover_books)
        assert.are.equal(1, refreshed)
        assert.are.equal(0, #scheduled)
    end)

    it("uses the hydrated cover when a pending tap opens its original book", function()
        touch_device = true
        local replay, opened, captured
        local gate = require("common/book_open_tap")
        local original = gate.shouldOpen
        gate.shouldOpen = function(_path, _time, _menu, open) replay = open; return false end
        local book = { path = "/library/cold.epub", title = "Cold", is_cover_pending = true }
        local Strip = require("modules/filebrowser/patches/home/widgets/strip")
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
        for _i, child in ipairs(created) do
            if child.onTapCover then tapped = child; break end
        end
        tapped.dimen.contains = function() return true end
        tapped:onTapCover(nil, { pos = { x = 1, y = 1 }, time = 1 })
        gate.shouldOpen = original
        assert.is_function(replay)
        widget:paintTo({}, 0, 0)
        run_scheduled()
        local live_cover
        for _i, child in ipairs(created) do
            if child._zen_covers_by_path and not child.free_calls then
                live_cover = child._zen_covers_by_path[book.path]
            end
        end
        rawset(_G, "__ZEN_UI_SET_OPENING_BANNER_COVER", function(cover) captured = cover end)
        replay()
        assert.are.equal(book.path, opened)
        assert.is_not_nil(live_cover)
        assert.are.equal(live_cover, captured)
    end)

    it("stops visible cover hydration while retained Home is suspended", function()
        local menu = {}
        local warm_requests = 0
        local Strip = require("modules/filebrowser/patches/home/widgets/strip")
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
        run_scheduled()

        assert.are.equal(0, warm_requests)
        assert.are.equal(0, #scheduled)
        assert.is_true(menu._zen_home_needs_rebuild)
    end)

    it("hydrates grouped folder previews after the first paint", function()
        folder_needs_hydration = true
        local refreshed = 0
        local Strip = require("modules/filebrowser/patches/home/widgets/strip")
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

        assert.is_true(folder_calls.builds[1].options.cached_only)
        widget:paintTo({}, 0, 0)
        assert.are.same({ 0.05 }, scheduled_delays)
        run_scheduled()

        assert.is_false(folder_calls.builds[2].options.cached_only)
        assert.is_false(folder_calls.builds[2].options.decorate)
        assert.is_true(folder_calls.builds[3].options.cached_only)
        assert.are.equal(1, refreshed)
        assert.are.equal(0, #scheduled)
    end)

    it("waits for cover-ready notification instead of polling pending covers", function()
        folder_needs_hydration = true
        local member_covers_pending = true
        local cover_listener
        local refreshed = 0
        local Strip = require("modules/filebrowser/patches/home/widgets/strip")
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
        run_scheduled()
        assert.are.equal(1, #folder_calls.builds)
        assert.are.equal(0, #scheduled)
        assert.are.equal(0, refreshed)

        member_covers_pending = false
        cover_listener("/books/a.epub")
        assert.are.same({ 0 }, scheduled_delays)
        run_scheduled()

        assert.is_false(folder_calls.builds[2].options.cached_only)
        assert.is_true(folder_calls.builds[3].options.cached_only)
        assert.are.equal(1, refreshed)
        assert.are.equal(0, #scheduled)
    end)

    it("prewarms next-direction covers without building its frame", function()
        touch_device = true
        local pages = {
            [-1] = { { path = "/library/previous.epub", title = "Previous" } },
            [0] = { { path = "/library/current.epub", title = "Current" } },
            [1] = { { path = "/library/next.epub", title = "Next" } },
        }
        local current_page = 0
        local page_requests = 0
        local requested_deltas = {}
        local Strip = require("modules/filebrowser/patches/home/widgets/strip")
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
        assert.are.same({}, scheduled_delays)
        assert.are.equal(1, page_requests)

        assert.is_true(widget:onSwipeStrip(nil, {
            pos = { x = 10, y = 10 }, direction = "west",
        }))
        assert.are.equal(2, page_requests)
        assert.are.equal(2, #cover_books)
        assert.are.same({ 0.35 }, scheduled_delays)
        run_scheduled()
        assert.are.equal(3, page_requests)

        assert.is_true(widget:onSwipeStrip(nil, {
            pos = { x = 10, y = 10 }, direction = "east",
        }))
        assert.are.equal(3, page_requests)
        assert.are.equal(2, #cover_books)

        run_scheduled()
        assert.are.same({ 0, 0, 1, -1 }, requested_deltas)

        widget:free()
        while #scheduled > 0 do run_scheduled() end
        assert.are.equal(4, page_requests)
        assert.are.equal(2, #cover_books)
    end)

    it("bounds directional cover prewarming to four jobs per callback", function()
        touch_device = true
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
        local Strip = require("modules/filebrowser/patches/home/widgets/strip")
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
        assert.are.equal(0, #scheduled)
        assert.is_true(widget:onSwipeStrip(nil, { pos = { x = 10, y = 10 }, direction = "west" }))
        run_scheduled()
        assert.are.equal(4, warmed)
        assert.are.same({ 0.05 }, scheduled_delays)

        run_scheduled()
        assert.are.equal(5, warmed)
        assert.are.equal(0, #scheduled)
    end)

    it("skips directional prewarming while cover extraction is active", function()
        touch_device = true
        local page_requests = 0
        local Strip = require("modules/filebrowser/patches/home/widgets/strip")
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
        run_scheduled()
        assert.are.equal(2, page_requests)
        assert.are.equal(0, #scheduled)
    end)

    it("skips directional prewarming under memory pressure", function()
        touch_device = true
        local page_requests = 0
        require("common/memory_policy").canPreload = function() return false end
        local Strip = require("modules/filebrowser/patches/home/widgets/strip")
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
        run_scheduled()
        assert.are.equal(2, page_requests)
        assert.are.equal(0, #scheduled)
    end)

    it("does not poll prewarming while visible extraction is pending", function()
        touch_device = true
        local warm_requests = 0
        local book = {
            path = "/library/pending.epub",
            title = "Pending",
            is_cover_pending = true,
        }
        local Strip = require("modules/filebrowser/patches/home/widgets/strip")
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
        run_scheduled()
        assert.are.equal(1, warm_requests)
        assert.are.same({ 0.4 }, scheduled_delays)
        widget:free()
        assert.are.equal(0, #scheduled)
    end)
end)
