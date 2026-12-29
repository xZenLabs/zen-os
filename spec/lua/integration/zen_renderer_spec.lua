describe("Zen renderer", function()
    local MosaicMenu
    local stock_created
    local cover_requests
    local cover_books
    local book_info_requests
    local fresh_metadata
    local render_exact
    local render_reusable
    local folder_requests
    local painted_text
    local text_at -- text -> { x, y } where it was last painted
    local native_progress_paints
    local native_progress_y
    local native_progress
    local banner_labels
    local banner_sizes
    local cover_paint_order
    local background_menus
    local calc_dimensions
    local folder_name_labels
    local textbox_line_height
    local resolved_status

    local function class(base)
        local out = {}
        out.__index = out
        setmetatable(out, { __index = base })
        function out:extend(values)
            local child = class(self)
            for key, value in pairs(values or {}) do child[key] = value end
            return child
        end
        function out:new(values)
            values = values or {}
            setmetatable(values, self)
            if values.init then values:init() end
            return values
        end
        function out:paintTo() end
        function out:free() end
        return out
    end

    before_each(function()
        stock_created = 0
        cover_requests = {}
        cover_books = {}
        book_info_requests = {}
        fresh_metadata = nil
        render_exact = false
        render_reusable = false
        folder_requests = {}
        painted_text = {}
        text_at = {}
        native_progress_paints = 0
        native_progress_y = nil
        native_progress = nil
        banner_labels = {}
        banner_sizes = {}
        cover_paint_order = {}
        background_menus = {}
        folder_name_labels = {}
        textbox_line_height = 8
        resolved_status = "new"
        calc_dimensions = function(width, height) return width, height end
        local MosaicMenuItem = class()
        function MosaicMenuItem:new(values)
            stock_created = stock_created + 1
            values.bookinfo_found = true
            values.is_directory = true
            return values
        end
        local function stock_builder()
            return MosaicMenuItem
        end
        MosaicMenu = { _updateItemsBuildUI = stock_builder }
        ZenSpec.replace("mosaicmenu", MosaicMenu)
        ZenSpec.replace("bookinfomanager", {
            getBookInfo = function(_self, path, get_cover)
                book_info_requests[#book_info_requests + 1] = {
                    path = path, get_cover = get_cover,
                }
            end,
            isCachedCoverInvalid = function() return false end,
        })
        ZenSpec.replace("device", {
            screen = {
                scaleBySize = function(_self, value) return value end,
            },
        })
        ZenSpec.replace("ui/font", { getFace = function() return {} end })
        ZenSpec.replace("ui/bidi", {
            mirroredUILayout = function() return false end,
            directory = function(text) return text end,
        })
        ZenSpec.replace("ui/geometry", { new = function(_self, values) return values end })
        ZenSpec.replace("ui/gesturerange", { new = function(_self, values) return values end })
        ZenSpec.replace("ui/widget/imagewidget", class())
        local InputContainer = class()
        function InputContainer:paintTo(bb, x, y)
            local frame = self._zen_cover_frame
            if frame and frame.paintTo then frame:paintTo(bb, x, y) end
        end
        ZenSpec.replace("ui/widget/container/inputcontainer", InputContainer)
        local function widget_class(kind)
            local Widget = class()
            function Widget:new(values)
                values.kind = kind
                return values
            end
            return Widget
        end
        ZenSpec.replace("ui/widget/container/centercontainer", widget_class("center"))
        ZenSpec.replace("ui/widget/container/alphacontainer", widget_class())
        ZenSpec.replace("ui/widget/container/bottomcontainer", widget_class("bottom"))
        ZenSpec.replace("ui/widget/container/framecontainer", widget_class())
        ZenSpec.replace("ui/widget/iconwidget", widget_class())
        local WidgetContainer = class()
        function WidgetContainer:getSize() return self.dimen end
        ZenSpec.replace("ui/widget/container/widgetcontainer", WidgetContainer)
        ZenSpec.replace("ui/widget/horizontalgroup", widget_class())
        ZenSpec.replace("ui/widget/horizontalspan", widget_class())
        ZenSpec.replace("ui/widget/container/leftcontainer", widget_class())
        ZenSpec.replace("ui/widget/overlapgroup", widget_class())
        ZenSpec.replace("ui/widget/textwidget", {
            new = function(_self, values)
                values.getSize = function(self)
                    return { w = #tostring(self.text or "") * 5, h = 8 }
                end
                values.paintTo = function(self, _bb, x, y)
                    painted_text[#painted_text + 1] = self.text
                    text_at[self.text] = { x = x, y = y }
                end
                values.free = function() end
                return values
            end,
        })
        ZenSpec.replace("ui/widget/textboxwidget", {
            new = function(_self, values)
                if values.height then
                    folder_name_labels[#folder_name_labels + 1] = values
                end
                values.dimen = {}
                local text_length = #(values.text or "")
                local line_count = text_length > 100 and 3 or (text_length > 18 and 2 or 1)
                values.vertical_string_list = {}
                for line = 1, line_count do
                    values.vertical_string_list[line] = {}
                end
                values.getLineHeight = function() return textbox_line_height end
                if values.height then
                    if values.height < textbox_line_height then
                        values.height = textbox_line_height
                    end
                    values.lines_per_page = math.floor(values.height / textbox_line_height)
                    if values.height_adjust then
                        values.height = values.lines_per_page * textbox_line_height
                        if line_count < values.lines_per_page then
                            values.height = line_count * textbox_line_height
                        end
                    end
                end
                values._updateLayout = function(self)
                    self._bb = { getHeight = function() return 8 end }
                end
                values.free = function() end
                return values
            end,
        })
        ZenSpec.replace("ui/widget/container/underlinecontainer", widget_class())
        ZenSpec.replace("ui/widget/verticalgroup", widget_class())
        ZenSpec.replace("ui/widget/verticalspan", widget_class())
        ZenSpec.replace("ui/size", { border = { thin = 1, default = 1 }, padding = { tiny = 1 }, line = { focus_indicator = 1 } })
        ZenSpec.replace("ui/widget/menu", { getMenuText = function(entry) return entry.title end })
        ZenSpec.replace("ffi/blitbuffer", {
            COLOR_BLACK = 0,
            COLOR_WHITE = 1,
            TYPE_BB8 = 1,
            Color8A = function(value, alpha) return { value = value, alpha = alpha } end,
            Color8 = function(value) return { value = value } end,
            new = function(width, height, buffer_type)
                local buffer = { width = width, height = height, buffer_type = buffer_type, rects = {} }
                function buffer:paintRect(x, y, rect_w, rect_h, color)
                    table.insert(self.rects, {
                        x = x, y = y, width = rect_w, height = rect_h, color = color,
                    })
                end
                function buffer:fill() end
                function buffer:blitFrom() end
                function buffer:invertRect() end
                function buffer:getWidth() return self.width end
                function buffer:getHeight() return self.height end
                function buffer:free() end
                return buffer
            end,
        })
        ZenSpec.replace("common/cover_render_cache", {
            hasExact = function() return render_exact end,
            hasReusable = function() return render_reusable or render_exact end,
            render = function() return nil end,
            drop = function() end,
            releaseOnFree = ZenSpec.releaseOnFree,
        })
        ZenSpec.replace("common/cover_decode_cache", {
            getFreshMetadata = function() return fresh_metadata end,
        })
        ZenSpec.replace("ui/widget/progresswidget", {
            new = function(_self, values)
                native_progress = values
                values.setPercentage = function(self, percentage) self.percentage = percentage end
                values.paintTo = function(_widget, _bb, _x, y)
                    native_progress_paints = native_progress_paints + 1
                    native_progress_y = y
                end
                return values
            end,
        })
        ZenSpec.replace("common/ui/corner_banner", {
            paint = function(_bb, _left, _right, _top, _height, span, thick, label)
                banner_labels[#banner_labels + 1] = label
                banner_sizes[#banner_sizes + 1] = { span = span, thick = thick }
                cover_paint_order[#cover_paint_order + 1] = label
            end,
        })
        ZenSpec.replace("gettext", function(text) return text end)
        ZenSpec.replace("common/book_status", {
            getFileStatusData = function()
                return { effective_status = resolved_status, sidecar_checked = true }
            end,
            getEffectiveStatus = function(status) return status end,
        })
        ZenSpec.replace("common/cover_utils", {
            BORDER_SIZE = 2,
            getRatio = function() return 2 / 3 end,
            calcDims = function(width, height) return calc_dimensions(width, height) end,
            getUpvalue = function(fn, target)
                for index = 1, 64 do
                    local name, value = debug.getupvalue(fn, index)
                    if not name then return end
                    if name == target then return value end
                end
            end,
        })
        ZenSpec.replace("modules/filebrowser/patches/home/widgets/cover_common", {
            BORDER_SIZE = 2,
            make_cover_widget = function(book, width, height, options)
                cover_books[#cover_books + 1] = book
                cover_requests[#cover_requests + 1] = {
                    width = width,
                    height = height,
                    options = options,
                }
                local frame = {
                    dimen = { w = 66, h = 99 },
                    bordersize = options.border,
                    paintTo = function(self, _bb, x, y)
                        self.dimen.x, self.dimen.y = x, y
                        cover_paint_order[#cover_paint_order + 1] = "cover"
                    end,
                }
                if options.decorate then options.decorate(frame) end
                local paint = frame.paintTo
                frame.paintTo = function(self, ...)
                    paint(self, ...)
                    cover_paint_order[#cover_paint_order + 1] = "border"
                end
                return frame
            end,
            set_dimmed_border = function(frame, dimmed)
                frame._zen_cover_border_color = dimmed and 6 or nil
            end,
            rounded_enabled = function()
                return _G.__ZEN_UI_PLUGIN.config.features.browser_cover_rounded_corners == true
            end,
        })
        ZenSpec.unload("modules/filebrowser/folder_cover")
        local shared_folder_overlay =
            require("modules/filebrowser/folder_cover").overlayName
        local shared_queue_hydration =
            require("modules/filebrowser/folder_cover").queueHydration
        ZenSpec.replace("modules/filebrowser/folder_cover", {
            isBook = function(entry)
                return entry.is_file == true or type(entry.file) == "string"
                    or (entry.attr and entry.attr.mode == "file")
            end,
            isSupported = function(entry, menu)
                return entry.is_file == true or type(entry.file) == "string"
                    or (entry.attr and entry.attr.mode == "file")
                    or entry.is_go_up or entry.is_series_group or entry.series_items
                    or entry._zen_files or entry._zen_empty_placeholder
                    or (menu._zen_coll_list and entry.name)
                    or ((menu.name == "filemanager" or menu._zen_renderer)
                        and (entry.is_directory or (entry.attr and entry.attr.mode == "directory")))
            end,
            build = function(menu, entry, text, width, height, options)
                folder_requests[#folder_requests + 1] = {
                    menu = menu, entry = entry, text = text, options = options,
                }
                local pending = entry.cold_folder == true and options.cached_only == true
                return {
                    frame = {
                        dimen = { w = width, h = height },
                        getSize = function()
                            return { w = width - 20, h = height - 20 }
                        end,
                    },
                    count = entry.count or 2,
                    title = text,
                    cover_count = options.load_covers and not pending and 1 or 0,
                    needs_hydration = pending,
                    mode = "gallery",
                }
            end,
            overlayName = shared_folder_overlay,
            queueHydration = shared_queue_hydration,
            paintDecorations = function() end,
            allBooksFinished = function(_menu, entry)
                return entry.all_finished == true
            end,
        })
        ZenSpec.replace("common/ui/background", {
            library_path = function() return "" end,
            paintScreenRegion = function() return false end,
            applyToMenu = function(menu)
                background_menus[#background_menus + 1] = menu
            end,
        })
        ZenSpec.replace("common/utils", setmetatable({
            formatPageCount = function(pages) return pages .. " p." end,
            getStablePageCount = function(_path, pages) return pages end,
            getBadgeColor = function() return 2 end,
            getBadgeInset = function(radius) return math.floor(radius * 0.4) end,
            getBadgeScale = function(config)
                return config.browser_cover_badges.badge_size == "extra_large" and 1.5 or 1
            end,
        }, { __index = dofile(ZenSpec.root .. "/common/utils.lua") }))
        ZenSpec.replace("modules/filebrowser/patches/library_font", {
            getFontName = function() return "cfont" end,
            getBaseSize = function() return 18 end,
            getFace = function(size) return { size = size } end,
            scaleValue = function(value) return value end,
        })
        ZenSpec.replace("ui/widget/filechooser", { _updateItemsBuildUI = stock_builder })
        _G.G_reader_settings = {
            readSetting = function() return "2:3" end,
        }
        _G.__ZEN_UI_PLUGIN = {
            config = { features = { browser_cover_mosaic_uniform = true } },
        }
        ZenSpec.unload("modules/filebrowser/patches/zen_renderer")
    end)

    it("uses Zen tiles for books, folders, and virtual groups", function()
        require("modules/filebrowser/patches/zen_renderer")()
        local menu = {
            name = "filemanager",
            _zen_coll_list = true,
            item_table = {
                { title = "Book", is_file = true, path = "/book.epub" },
                { title = "Folder/", path = "/folder", attr = { mode = "directory" } },
                { title = "Series", is_series_group = true, series_items = {} },
                { title = "Author", _zen_files = { "/book.epub" } },
                { title = "Favorites", name = "favorites" },
                { title = "Unknown" },
            },
            item_group = {}, layout = {}, items_to_update = {}, page = 1,
            perpage = 6, nb_cols = 6, item_margin = 1, item_width = 100,
            item_height = 150, item_dimen = { copy = function() return {} end },
            inner_dimen = { w = 620 }, _do_cover_images = true,
        }

        MosaicMenu._updateItemsBuildUI(menu)

        assert.is_not_nil(MosaicMenu._zen_mosaic_item_class)
        assert.are.equal(1, stock_created)
        assert.are.equal(1, #menu.items_to_update)
        assert.are.equal(4, #folder_requests)
        assert.is_true(folder_requests[1].options.uniform)
        assert.is_true(folder_requests[1].options.cover_specs.uniform)
        assert.are.same({ width = 96, height = 144, options = {
            border = 2, uniform = true,
            decorate = cover_requests[1].options.decorate,
        } }, cover_requests[1])
        assert.is_function(cover_requests[1].options.decorate)
        local found_stock_item = false
        for index = 1, 128 do
            local name = debug.getupvalue(MosaicMenu._updateItemsBuildUI, index)
            if name == "MosaicMenuItem" then
                found_stock_item = true
                break
            end
        end
        assert.is_true(found_stock_item)
    end)

    it("dims only folders whose books are all finished", function()
        _G.__ZEN_UI_PLUGIN.config.browser_cover_badges = { dim_finished_books = true }
        require("modules/filebrowser/patches/zen_renderer")()
        local menu = {
            name = "filemanager",
            item_table = {
                {
                    title = "Finished/", path = "/finished", all_finished = true,
                    attr = { mode = "directory" },
                },
                {
                    title = "Mixed/", path = "/mixed",
                    attr = { mode = "directory" },
                },
            },
            item_group = {}, layout = {}, items_to_update = {}, page = 1,
            perpage = 2, nb_cols = 2, item_margin = 1, item_width = 100,
            item_height = 150, item_dimen = { copy = function() return {} end },
            inner_dimen = { w = 220 }, _do_cover_images = true,
        }

        MosaicMenu._updateItemsBuildUI(menu)
        local finished = menu.layout[1][1]
        local mixed = menu.layout[1][2]
        finished._zen_cover_frame.dimen.x = 0
        finished._zen_cover_frame.dimen.y = 0
        mixed._zen_cover_frame.dimen.x = 0
        mixed._zen_cover_frame.dimen.y = 0
        local dimmed = 0
        local bb = {
            paintRect = function() end,
            lightenRect = function() dimmed = dimmed + 1 end,
        }
        finished:paintTo(bb, 0, 0)
        mixed:paintTo(bb, 0, 0)

        assert.are.equal("complete", finished._zen_effective_status)
        assert.are.equal(6, finished._zen_cover_frame._zen_cover_border_color)
        assert.is_nil(mixed._zen_cover_frame._zen_cover_border_color)
        assert.are.equal(1, dimmed)
    end)

    it("puts the finished badge on series whose books are all finished", function()
        local config = _G.__ZEN_UI_PLUGIN.config
        config.browser_cover_badges = { show_mosaic_progress = true }
        config.browser_folder_cover = { show_item_count = true }
        local utils = require("common/utils")
        local real_check = utils.paintBadgeCheck
        finally(function() utils.paintBadgeCheck = real_check end)
        local checks = {}
        utils.paintBadgeCheck = function(_bb, x) checks[#checks + 1] = x end
        require("modules/filebrowser/patches/zen_renderer")()
        local function entry(title, finished, is_series)
            return {
                title = title, path = "/" .. title, all_finished = finished,
                is_series_group = is_series, attr = { mode = "directory" },
            }
        end
        local menu = {
            name = "filemanager",
            item_table = {
                entry("Finished", true, true), entry("Reading", false, true), entry("Folder", true),
            },
            item_group = {}, layout = {}, items_to_update = {}, page = 1,
            perpage = 3, nb_cols = 3, item_margin = 1, item_width = 100,
            item_height = 150, item_dimen = { copy = function() return {} end },
            inner_dimen = { w = 330 }, _do_cover_images = true,
        }
        MosaicMenu._updateItemsBuildUI(menu)
        local bb = {
            paintRectRGB32 = function() end,
            paintRect = function() end,
            paintRoundedRect = function() end,
        }
        local function paint(item)
            checks = {}
            item._zen_folder_count = 2
            item._zen_cover_frame.dimen = { x = 0, y = 0, w = 100, h = 150 }
            item:paintTo(bb, 0, 0)
            return checks
        end
        local finished, reading, folder = unpack(menu.layout[1])

        -- Left of the book count, or in the usual corner without it.
        assert.are.equal(1, #paint(finished))
        assert.is_true(checks[1] < 50)
        config.browser_folder_cover.show_item_count = false
        assert.are.equal(1, #paint(finished))
        assert.is_true(checks[1] > 50)

        assert.are.equal(0, #paint(reading))
        assert.are.equal(0, #paint(folder))
        config.browser_cover_badges.show_mosaic_progress = false
        assert.are.equal(0, #paint(finished))
    end)

    it("dims a finished book without cached cover metadata", function()
        resolved_status = "complete"
        _G.__ZEN_UI_PLUGIN.config.browser_cover_badges = { dim_finished_books = true }
        require("modules/filebrowser/patches/zen_renderer")()
        local menu = {
            name = "filemanager",
            item_table = { { title = "Finished", is_file = true, path = "/finished.epub" } },
            item_group = {}, layout = {}, items_to_update = {}, page = 1,
            perpage = 1, nb_cols = 2, item_margin = 1, item_width = 100,
            item_height = 150, item_dimen = { copy = function() return {} end },
            inner_dimen = { w = 110 }, _do_cover_images = true,
        }

        MosaicMenu._updateItemsBuildUI(menu)
        local item = menu.layout[1][1]
        item._zen_cover_frame.dimen.x = 0
        item._zen_cover_frame.dimen.y = 0
        local dimmed = 0
        item:paintTo({
            paintRect = function() end,
            lightenRect = function() dimmed = dimmed + 1 end,
        }, 0, 0)

        assert.are.equal("complete", item._zen_effective_status)
        assert.are.equal(1, dimmed)
    end)

    it("dims only the cover in list views", function()
        local ListMenuItem = {
            update = function(self) self.updated_dim = self.entry.dim end,
            paintTo = function() end,
        }
        local function stock_builder() return ListMenuItem end
        ZenSpec.replace("listmenu", { _updateItemsBuildUI = stock_builder })
        ZenSpec.replace("covermenu", { updateItems = function() end })
        ZenSpec.replace("readcollection", {})
        ZenSpec.replace("util", {})
        ZenSpec.replace("apps/filemanager/filemanagerutil", {})
        ZenSpec.replace("apps/filemanager/filemanager", { setupLayout = function() end })
        ZenSpec.replace("ui/widget/container/rightcontainer", class())
        _G.__ZEN_UI_PLUGIN.config.browser_cover_badges = { dim_finished_books = true }
        ZenSpec.unload("modules/filebrowser/patches/browser_list_item_layout")
        require("modules/filebrowser/patches/browser_list_item_layout")()

        local dimmed
        ListMenuItem.paintTo({
            entry = {},
            _zen_effective_status = "complete",
            _cover_frame = {
                dimen = { x = 11, y = 22, w = 30, h = 40 },
                bordersize = 2,
            },
        }, {
            lightenRect = function(_bb, ...) dimmed = { ... } end,
        }, 100, 200)

        assert.are.same({ 13, 24, 26, 36, 0.4 }, dimmed)

        require("apps/filemanager/filemanager").instance = {
            selected_files = { ["/book.epub"] = true },
        }
        local entry = { path = "/book.epub", is_file = true, dim = true }
        local row = setmetatable({
            entry = entry, do_cover_image = false, width = 320, height = 64,
            _cover_frame = {},
        }, { __index = ListMenuItem })
        row:update()
        assert.is_nil(row.updated_dim)
        assert.is_true(entry.dim)
        _G.__ZEN_UI_PLUGIN.config.features.browser_cover_rounded_corners = true
        local outline
        row:paintTo({
            paintBorder = function(_bb, ...) outline = { ... } end,
        }, 5, 7)
        assert.are.same({ 9, 11, 312, 56, 3, 0, 8 }, outline)
        _G.__ZEN_UI_PLUGIN.config.features.browser_cover_rounded_corners = false
        row:paintTo({ paintBorder = function(_bb, ...) outline = { ... } end }, 5, 7)
        assert.are.same({ 9, 11, 312, 56, 3, 0, 0 }, outline)
        require("apps/filemanager/filemanager").instance = nil
    end)

    -- Loads browser_list_item_layout against the widget stubs used here.
    local function load_list_layout()
        local ListMenuItem = { update = function() end, paintTo = function() end }
        local function stock_builder() return ListMenuItem end
        ZenSpec.replace("listmenu", { _updateItemsBuildUI = stock_builder })
        ZenSpec.replace("covermenu", { updateItems = function() end })
        ZenSpec.replace("readcollection", { isFileInCollection = function() return false end })
        local identity = function(text) return text end
        ZenSpec.replace("ui/bidi", {
            mirroredUILayout = function() return false end,
            directory = identity, auto = identity, filename = identity, ltr = identity,
        })
        ZenSpec.replace("util", {
            splitFilePathName = function(path) return path:match("^(.*/)([^/]*)$") end,
            getFriendlySize = function() return "" end,
        })
        ZenSpec.replace("apps/filemanager/filemanagerutil", {
            splitFileNameType = function(name) return name:match("^(.-)%.?([^%.]*)$") end,
        })
        ZenSpec.replace("apps/filemanager/filemanager", { setupLayout = function() end })
        ZenSpec.replace("ui/widget/container/rightcontainer", class())
        local ImageWidget = class()
        function ImageWidget:_render() end
        ZenSpec.replace("ui/widget/imagewidget", ImageWidget)
        local textwidget = require("ui/widget/textwidget")
        local text_new = textwidget.new
        textwidget.new = function(self, values)
            values = text_new(self, values)
            values.getWidth = function(widget) return widget:getSize().w end
            values.setMaxWidth = function() end
            return values
        end
        require("modules/filebrowser/patches/home/widgets/cover_common").decorate_cover_frame =
            function(frame) return frame end
        require("modules/filebrowser/patches/library_font").getScale = function() return 1 end
        local textbox = require("ui/widget/textboxwidget")
        local textbox_new = textbox.new
        textbox.new = function(self, values)
            values = textbox_new(self, values)
            values.getSize = function(widget) return { w = widget.width, h = 8 } end
            values.init = function() end
            return values
        end
        ZenSpec.replace("device", { screen = {
            scaleBySize = function(_self, value) return value end,
        } })
        ZenSpec.unload("modules/filebrowser/patches/browser_list_item_layout")
        require("modules/filebrowser/patches/browser_list_item_layout")()
        return ListMenuItem
    end

    it("leases cached list-row covers without reading the cover blob", function()
        local leased, released = {}, {}
        local shared_bb = { getWidth = function() return 30 end }
        local RenderCache = require("common/cover_render_cache")
        RenderCache.getShared = function(_self, path, width, height)
            leased[#leased + 1] = { path, width, height }
            return shared_bb
        end
        RenderCache.releaseShared = function(_self, path, bb)
            released[#released + 1] = { path, bb }
        end
        fresh_metadata = {
            title = "Cached", cover_fetched = "Y", has_cover = "Y",
            cover_w = 600, cover_h = 900, cover_sizetag = "600x900",
        }
        local ListMenuItem = load_list_layout()

        local row = setmetatable({
            entry = { path = "/books/cached.epub", is_file = true },
            filepath = "/books/cached.epub",
            do_cover_image = true, width = 320, height = 64,
            menu = { getBookInfo = function() return {} end },
            _underline_container = {},
        }, { __index = ListMenuItem })
        row:update()

        assert.are.same({}, book_info_requests)
        assert.are.equal(1, #leased)
        assert.are.equal("/books/cached.epub", leased[1][1])
        local image = row._cover_frame[1][1]
        assert.are.equal(shared_bb, image.image)
        assert.is_false(image.image_disposable)
        image:free()
        image:free()
        assert.are.same({ { "/books/cached.epub", shared_bb } }, released)
    end)

    it("shows a progress bar in place of the read percentage unless disabled", function()
        local bars = {}
        ZenSpec.replace("common/ui/book_progress", {
            bar = function(ratio, width, height)
                bars[#bars + 1] = { ratio = ratio, width = width, height = height }
                return { getSize = function() return { w = width, h = height } end }
            end,
        })
        local HorizontalGroup = class()
        function HorizontalGroup:new(values)
            values.getSize = function(group)
                local w = 0
                for _i, child in ipairs(group) do w = w + (child.width or child:getSize().w) end
                return { w = w, h = 8 }
            end
            return values
        end
        ZenSpec.replace("ui/widget/horizontalgroup", HorizontalGroup)
        require("common/book_status").getFileStatusData = function()
            return { effective_status = "reading", percent_finished = 0.22, sidecar_checked = true }
        end
        fresh_metadata = { title = "Reading" }
        local ListMenuItem = load_list_layout()
        local function render()
            painted_text = {}
            local row = setmetatable({
                entry = { path = "/books/reading.epub", is_file = true },
                filepath = "/books/reading.epub",
                do_cover_image = false, width = 480, height = 64,
                menu = { getBookInfo = function() return {} end },
                _underline_container = {},
            }, { __index = ListMenuItem })
            row:update()
            local texts = {}
            local function walk(node)
                if type(node) ~= "table" then return end
                if node.text and node.getSize then texts[node.text] = true end
                for _i, child in ipairs(node) do walk(child) end
            end
            walk(row._underline_container)
            return texts
        end

        local texts = render()
        assert.are.equal(1, #bars)
        assert.are.equal(0.22, bars[1].ratio)
        assert.is_true(texts["22%"])
        assert.is_nil(texts["22% Read"])

        _G.__ZEN_UI_PLUGIN.config.browser_list_item_layout = { show_progress_bar = false }
        texts = render()
        assert.are.equal(1, #bars)
        assert.is_true(texts["22% Read"])
    end)

    it("defers cold list folder previews to the shared hydration queue", function()
        local ListMenuItem = load_list_layout()
        require("modules/filebrowser/folder_cover").title = function(_entry, text) return text end
        local requests = 0
        local menu = {
            _zen_request_cover_hydration = function() requests = requests + 1 end,
        }
        local row = setmetatable({
            entry = { path = "/folder", text = "Folder", cold_folder = true },
            text = "Folder", do_cover_image = true, width = 320, height = 64,
            menu = menu, _underline_container = {},
        }, { __index = ListMenuItem })

        row:update()

        assert.is_true(folder_requests[1].options.cached_only)
        assert.are.same({ row }, menu._zen_cover_hydration_items)
        assert.are.equal("folder", row._zen_cover_hydration_kind)
        assert.are.equal(1, requests)

        menu._zen_cover_hydration_items = {}
        row._zen_cover_hydration_queued = nil
        row._zen_folder_hydrating = true
        row._underline_container = {}
        row:update()
        assert.is_false(folder_requests[2].options.cached_only)
        assert.is_true(folder_requests[2].options.allow_expensive)
        assert.are.same({}, menu._zen_cover_hydration_items)
    end)

    it("uses an exact shared real cover without requesting the decoded blob", function()
        render_exact = true
        fresh_metadata = {
            title = "Cached",
            cover_fetched = "Y",
            has_cover = "Y",
            cover_w = 600,
            cover_h = 900,
        }
        require("modules/filebrowser/patches/zen_renderer")()
        local menu = {
            name = "filemanager",
            item_table = { { title = "Cached", is_file = true, path = "/cached.epub" } },
            item_group = {}, layout = {}, items_to_update = {}, page = 1,
            perpage = 1, nb_cols = 2, item_margin = 1, item_width = 100,
            item_height = 150, item_dimen = { copy = function() return {} end },
            inner_dimen = { w = 110 }, _do_cover_images = true,
        }

        MosaicMenu._updateItemsBuildUI(menu)

        assert.are.same({}, book_info_requests)
        assert.is_true(cover_books[1].has_real_cover)
        assert.is_nil(cover_books[1].cover_bb)
    end)

    it("uses a larger Home render without deferring Library hydration", function()
        render_reusable = true
        fresh_metadata = {
            title = "Cached",
            cover_fetched = "Y",
            has_cover = "Y",
            cover_w = 600,
            cover_h = 900,
        }
        require("modules/filebrowser/patches/zen_renderer")()
        local menu = {
            name = "filemanager",
            item_table = { { title = "Cached", is_file = true, path = "/cached.epub" } },
            item_group = {}, layout = {}, items_to_update = {}, page = 1,
            perpage = 1, nb_cols = 2, item_margin = 1, item_width = 100,
            item_height = 150, item_dimen = { copy = function() return {} end },
            inner_dimen = { w = 110 }, _do_cover_images = true,
        }

        MosaicMenu._updateItemsBuildUI(menu)

        assert.are.same({}, book_info_requests)
        assert.is_true(cover_books[1].has_real_cover)
        assert.is_false(cover_books[1].is_cover_pending)
        assert.are.equal(0, #(menu._zen_cover_hydration_items or {}))
    end)

    it("uses fresh no-cover metadata without repeating a full book-info read", function()
        fresh_metadata = {
            title = "Placeholder",
            authors = "Author",
            cover_fetched = "Y",
            has_cover = false,
        }
        require("modules/filebrowser/patches/zen_renderer")()
        local menu = {
            name = "filemanager",
            item_table = {
                { title = "Placeholder", is_file = true, path = "/placeholder.epub" },
            },
            item_group = {}, layout = {}, items_to_update = {}, page = 1,
            perpage = 1, nb_cols = 2, item_margin = 1, item_width = 100,
            item_height = 150, item_dimen = { copy = function() return {} end },
            inner_dimen = { w = 110 }, _do_cover_images = true,
        }

        MosaicMenu._updateItemsBuildUI(menu)

        assert.are.same({}, book_info_requests)
        assert.are.equal(fresh_metadata, cover_books[1].bookinfo)
        assert.is_false(cover_books[1].has_real_cover)
    end)

    it("defers cold cover blobs and reuses metadata state during hydration", function()
        local cover_reads = {}
        local status_reads = 0
        local metadata = {
            title = "Deferred",
            cover_fetched = "Y",
            has_cover = "Y",
            cover_w = 600,
            cover_h = 900,
        }
        ZenSpec.replace("bookinfomanager", {
            getBookInfo = function(_self, _path, get_cover)
                cover_reads[#cover_reads + 1] = get_cover == true
                if not get_cover then return metadata end
                return {
                    title = metadata.title,
                    cover_fetched = "Y",
                    has_cover = "Y",
                    cover_w = 600,
                    cover_h = 900,
                    cover_bb = { free = function() end },
                }
            end,
            isCachedCoverInvalid = function() return false end,
        })
        ZenSpec.replace("common/book_status", {
            getFileStatusData = function()
                status_reads = status_reads + 1
                return { effective_status = "new", sidecar_checked = true }
            end,
        })
        ZenSpec.unload("modules/filebrowser/patches/zen_renderer")
        require("modules/filebrowser/patches/zen_renderer")()
        local menu = {
            name = "filemanager",
            item_table = { { title = "Deferred", is_file = true, path = "/deferred.epub" } },
            item_group = {}, layout = {}, items_to_update = {}, page = 1,
            perpage = 1, nb_cols = 2, item_margin = 1, item_width = 100,
            item_height = 150, item_dimen = { copy = function() return {} end },
            inner_dimen = { w = 110 }, _do_cover_images = true,
        }

        MosaicMenu._updateItemsBuildUI(menu)
        local item = menu.layout[1][1]

        assert.are.same({ false }, cover_reads)
        assert.are.equal(0, #menu.items_to_update)
        assert.are.equal(1, #menu._zen_cover_hydration_items)
        assert.is_true(cover_books[1].is_cover_pending)
        assert.are.equal(1, status_reads)

        fresh_metadata = metadata
        item._zen_cover_hydration_queued = nil
        item._zen_cover_hydrating = true
        item._underline_container[1].free = function() end
        item:update()
        item._zen_cover_hydrating = nil

        assert.are.same({ false, true }, cover_reads)
        assert.is_true(item._has_cover_image)
        assert.is_false(cover_books[#cover_books].is_cover_pending)
        assert.are.equal(1, status_reads)
    end)

    it("uses cached-only folder previews during the initial page pass", function()
        require("modules/filebrowser/patches/zen_renderer")()
        local menu = {
            name = "filemanager",
            item_table = {
                { title = "Folder/", path = "/folder", attr = { mode = "directory" } },
            },
            item_group = {}, layout = {}, items_to_update = {}, page = 1,
            perpage = 1, nb_cols = 2, item_margin = 1, item_width = 100,
            item_height = 150, item_dimen = { copy = function() return {} end },
            inner_dimen = { w = 110 }, _do_cover_images = true,
        }

        MosaicMenu._updateItemsBuildUI(menu)
        local item = menu.layout[1][1]

        assert.is_true(folder_requests[1].options.load_covers)
        assert.is_true(folder_requests[1].options.cached_only)
        assert.is_nil(folder_requests[1].options.load_descriptor)
        assert.is_true(item._has_cover_image)
        assert.are.equal(0, #(menu._zen_cover_hydration_items or {}))
    end)

    it("queues a cold folder and loads it only during folder hydration", function()
        require("modules/filebrowser/patches/zen_renderer")()
        local menu = {
            name = "filemanager",
            item_table = {
                {
                    title = "Folder/", path = "/folder", cold_folder = true,
                    attr = { mode = "directory" },
                },
            },
            item_group = {}, layout = {}, items_to_update = {}, page = 1,
            perpage = 1, nb_cols = 2, item_margin = 1, item_width = 100,
            item_height = 150, item_dimen = { copy = function() return {} end },
            inner_dimen = { w = 110 }, _do_cover_images = true,
        }

        MosaicMenu._updateItemsBuildUI(menu)
        local item = menu.layout[1][1]

        assert.is_false(item._has_cover_image)
        assert.are.equal(1, #menu._zen_cover_hydration_items)
        assert.are.equal("folder", item._zen_cover_hydration_kind)
        assert.is_true(folder_requests[1].options.cached_only)

        item._zen_cover_hydration_queued = nil
        item._zen_cover_hydration_kind = nil
        item._zen_folder_hydrating = true
        item._underline_container[1].free = function() end
        item:update()
        item._zen_folder_hydrating = nil

        assert.is_false(folder_requests[2].options.cached_only)
        assert.is_true(item._has_cover_image)
    end)

    it("keeps folder previews in the initial pass after preloading", function()
        require("modules/filebrowser/patches/zen_renderer")()
        local menu = {
            name = "filemanager",
            item_table = {
                { title = "Folder/", path = "/folder", attr = { mode = "directory" } },
            },
            item_group = {}, layout = {}, items_to_update = {}, page = 1,
            perpage = 1, nb_cols = 2, item_margin = 1, item_width = 100,
            item_height = 150, item_dimen = { copy = function() return {} end },
            inner_dimen = { w = 110 }, _do_cover_images = true,
        }

        MosaicMenu._updateItemsBuildUI(menu)
        local item = menu.layout[1][1]

        assert.is_true(folder_requests[1].options.load_covers)
        assert.is_true(item._has_cover_image)
        assert.are.equal(0, #(menu._zen_cover_hydration_items or {}))
    end)

    it("uses non-uniform sizing for group previews when configured", function()
        _G.__ZEN_UI_PLUGIN.config.features.browser_cover_mosaic_uniform = false
        calc_dimensions = function() return 64, 96 end
        require("modules/filebrowser/patches/zen_renderer")()
        local menu = {
            name = "authors",
            item_table = { { title = "Author", _zen_files = { "/book.epub" } } },
            item_group = {}, layout = {}, items_to_update = {}, page = 1,
            perpage = 1, nb_cols = 2, item_margin = 1, item_width = 100,
            item_height = 150, item_dimen = { copy = function() return {} end },
            inner_dimen = { w = 110 }, _do_cover_images = true,
        }

        MosaicMenu._updateItemsBuildUI(menu)

        assert.is_false(folder_requests[1].options.uniform)
        assert.is_false(folder_requests[1].options.cover_specs.uniform)
        assert.are.equal(96, folder_requests[1].options.cover_specs.max_cover_w)
        assert.are.equal(146, folder_requests[1].options.cover_specs.max_cover_h)
    end)

    it("uses Zen folder tiles and the library background for opted-in choosers", function()
        require("modules/filebrowser/patches/zen_renderer")()
        local menu = {
            _zen_renderer = true,
            item_table = {
                { title = "Destination", path = "/destination", is_directory = true },
            },
            item_group = {}, layout = {}, items_to_update = {}, page = 1,
            perpage = 1, nb_cols = 2, item_margin = 1, item_width = 100,
            item_height = 150, item_dimen = { copy = function() return {} end },
            inner_dimen = { w = 110 }, _do_cover_images = false,
        }

        MosaicMenu._updateItemsBuildUI(menu)

        assert.are.equal(0, stock_created)
        assert.are.equal(1, #folder_requests)
        assert.is_false(folder_requests[1].options.load_covers)
        assert.are.same({ menu }, background_menus)
    end)

    it("checks a mosaic background once per second and after its setting changes", function()
        require("modules/filebrowser/patches/zen_renderer")()
        local Background = require("common/ui/background")
        local checks = 0
        Background.library_path = function()
            checks = checks + 1
            return "/library/background.jpg"
        end
        Background.paintScreenRegion = function() return true end
        local config = _G.__ZEN_UI_PLUGIN.config
        config.library_background = { enabled = true, path = "/library/background.jpg" }
        local item = setmetatable({
            menu = { name = "filemanager" }, width = 100, height = 150,
            _zen_cover_frame = {},
        }, { __index = MosaicMenu._zen_mosaic_item_class })
        local tick = 100
        local original_time = os.time
        rawset(os, "time", function() return tick end)
        local ok, err = pcall(function()
            item:paintTo({}, 0, 0)
            item:paintTo({}, 0, 0)
            assert.are.equal(1, checks)
            config.library_background.path = "/library/other.jpg"
            item:paintTo({}, 0, 0)
            assert.are.equal(2, checks)
            tick = 101
            item:paintTo({}, 0, 0)
        end)
        rawset(os, "time", original_time)
        assert.is_true(ok, tostring(err))
        assert.are.equal(3, checks)
    end)

    it("bounds two-line folder name labels to their cover when title strips are off", function()
        _G.__ZEN_UI_PLUGIN.config.browser_folder_cover = { name_opaque = true }
        _G.__ZEN_UI_PLUGIN.config.features.browser_cover_rounded_corners = true
        require("modules/filebrowser/patches/zen_renderer")()
        local function folder_menu(title)
            return {
                name = "filemanager",
                item_table = {
                    {
                        title = title or string.rep("Long folder name ", 12),
                        path = "/folder",
                        attr = { mode = "directory" },
                    },
                },
                item_group = {}, layout = {}, items_to_update = {}, page = 1,
                perpage = 1, nb_cols = 2, item_margin = 1, item_width = 100,
                item_height = 150, item_dimen = { copy = function() return {} end },
                inner_dimen = { w = 110 }, _do_cover_images = true,
            }
        end
        local menu = folder_menu()

        MosaicMenu._updateItemsBuildUI(menu)

        assert.are.equal(1, #folder_name_labels)
        local item = menu.layout[1][1]
        local overlay = item._underline_container[1][1]
        local label_container = overlay[2][1]
        local label_widget = label_container[1]
        local label_strip = label_widget[1]
        local cover_size = item._zen_cover_frame:getSize()
        assert.are.equal(cover_size.w - 14, folder_name_labels[1].width)
        assert.are.equal(cover_size.w, label_container.dimen.w)
        assert.are.equal(cover_size.h, label_container.dimen.h)
        assert.are.equal("bottom", label_container.kind)
        assert.are.equal(cover_size.w, label_strip.dimen.w)
        assert.are.equal(20, label_strip.dimen.h)
        assert.are.equal(8, label_strip.radius)
        assert.are.equal(0xFF, label_strip.alpha)
        assert.are.same({ value = 0xFF }, label_strip.strip.background_mask.rects[1].color)
        local strip_paints = {}
        label_strip:paintTo({
            colorblitFromRGB32 = function(_self, mask, _x, _y, _offset_x, _offset_y,
                    _width, _height, color)
                strip_paints[#strip_paints + 1] = { mask = mask, color = color }
            end,
        }, 0, 0)
        assert.are.same({
            { mask = label_strip.strip.background_mask, color = 1 },
            { mask = label_strip.strip.border_mask, color = 0 },
        }, strip_paints)
        assert.are.equal(folder_name_labels[1], label_widget[2][1])
        assert.are.equal("center", folder_name_labels[1].alignment)
        assert.is_true(folder_name_labels[1].height_adjust)
        assert.is_true(folder_name_labels[1].height_overflow_show_ellipsis)
        assert.are.equal(16, folder_name_labels[1].height)
        assert.are.equal(0, folder_name_labels[1].fgcolor)
        local text_target = {}
        function text_target:colorblitFromRGB32(mask, x, y, _offset_x, _offset_y, width, height, color)
            self.mask, self.x, self.y = mask, x, y
            self.width, self.height, self.color = width, height, color
        end
        folder_name_labels[1]:paintTo(text_target, 3, 4)
        assert.are.equal(3, text_target.x)
        assert.are.equal(4, text_target.y)
        assert.are.equal(0, text_target.color)

        textbox_line_height = 12
        local two_line_menu = folder_menu("folder1234567891011")
        MosaicMenu._updateItemsBuildUI(two_line_menu)
        local two_line_label = folder_name_labels[#folder_name_labels]
        assert.are.equal(19, two_line_label.face.size)
        assert.are.equal(2, #two_line_label.vertical_string_list)
        assert.are.equal(2, two_line_label.lines_per_page)
        assert.are.equal(24, two_line_label.height)

        _G.__ZEN_UI_PLUGIN.config.browser_folder_cover.name_opaque = false
        local translucent_menu = folder_menu(string.rep("Translucent folder name ", 10))
        MosaicMenu._updateItemsBuildUI(translucent_menu)
        local translucent_overlay = translucent_menu.layout[1][1]._underline_container[1][1]
        local translucent_strip = translucent_overlay[2][1][1][1]

        assert.are.equal(math.floor(0.75 * 0xFF + 0.5), translucent_strip.alpha)
        assert.are.same({ value = math.floor(0.75 * 0xFF + 0.5) },
            translucent_strip.strip.background_mask.rects[1].color)

        local short_menu = folder_menu("Short")
        MosaicMenu._updateItemsBuildUI(short_menu)
        local short_overlay = short_menu.layout[1][1]._underline_container[1][1]
        local short_strip = short_overlay[2][1][1][1]
        assert.are.equal(translucent_strip.dimen.h, short_strip.dimen.h)
        assert.are.equal(translucent_strip.strip, short_strip.strip)

        _G.__ZEN_UI_PLUGIN.config.browser_folder_cover.name_centered = true
        local centered_menu = folder_menu("Centered")
        MosaicMenu._updateItemsBuildUI(centered_menu)
        local centered_overlay = centered_menu.layout[1][1]._underline_container[1][1]
        assert.are.equal("center", centered_overlay[2][1].kind)
        assert.are.equal(0, centered_overlay[2][1][1][1].radius)
    end)

    it("supplies the rendered book cover before opening a Zen mosaic tile", function()
        require("modules/filebrowser/patches/zen_renderer")()
        local captured_cover
        local selected_entry
        rawset(_G, "__ZEN_UI_SET_OPENING_BANNER_COVER", function(cover)
            captured_cover = cover
        end)
        local cover = { dimen = { x = 20, y = 30, w = 80, h = 120 } }
        local entry = { path = "/book.epub" }
        local item = setmetatable({
            _zen_cover_frame = cover,
            _zen_is_book = true,
            entry = entry,
            menu = { onMenuSelect = function(_, selected) selected_entry = selected end },
        }, { __index = MosaicMenu._zen_mosaic_item_class })

        assert.is_true(item:onTapSelect())
        assert.are.equal(cover, captured_cover)
        assert.are.equal(entry, selected_entry)

        captured_cover = nil
        item.menu.select_file = true
        item.menu.select_directory = false
        assert.is_true(item:onTapSelect())
        assert.is_nil(captured_cover)

        captured_cover = nil
        item._zen_is_book = false
        assert.is_true(item:onTapSelect())
        assert.is_nil(captured_cover)
    end)

    it("does not prepare an opening banner while selection mode is active", function()
        ZenSpec.replace("apps/filemanager/filemanager", {
            instance = { selected_files = {} },
        })
        require("modules/filebrowser/patches/zen_renderer")()
        local captured_cover
        rawset(_G, "__ZEN_UI_SET_OPENING_BANNER_COVER", function(cover)
            captured_cover = cover
        end)
        local cover = { dimen = { x = 20, y = 30, w = 80, h = 120 } }
        local entry = { path = "/book.epub" }
        local item = setmetatable({
            _zen_cover_frame = cover,
            _zen_is_book = true,
            entry = entry,
            menu = { onMenuSelect = function() end },
        }, { __index = MosaicMenu._zen_mosaic_item_class })

        assert.is_true(item:onTapSelect())
        assert.is_nil(captured_cover)
    end)

    it("queues cover extraction for metadata-only and undersized cached covers", function()
        local mode = "metadata_only"
        local freed = 0
        ZenSpec.replace("bookinfomanager", {
            getBookInfo = function()
                if mode == "metadata_only" then
                    return { pages = 120, cover_fetched = false, has_cover = false }
                end
                return {
                    pages = 120,
                    cover_fetched = true,
                    has_cover = true,
                    cover_bb = { free = function() freed = freed + 1 end },
                }
            end,
            isCachedCoverInvalid = function() return mode == "undersized" end,
        })
        _G.__ZEN_UI_PLUGIN.config.browser_page_count = { show_page_count = true }
        ZenSpec.unload("modules/filebrowser/patches/zen_renderer")
        require("modules/filebrowser/patches/zen_renderer")()

        local function build()
            local menu = {
                item_table = { { title = "Book", is_file = true, path = "/book.epub" } },
                item_group = {}, layout = {}, items_to_update = {}, page = 1,
                perpage = 1, nb_cols = 2, item_margin = 1, item_width = 100,
                item_height = 150, item_dimen = { copy = function() return {} end },
                inner_dimen = { w = 110 }, _do_cover_images = true,
            }
            MosaicMenu._updateItemsBuildUI(menu)
            return menu
        end

        local metadata_menu = build()
        assert.are.equal(1, #metadata_menu.items_to_update)
        assert.is_false(metadata_menu.layout[1][1].bookinfo_found)
        assert.are.equal("120 p.", metadata_menu.layout[1][1]._zen_page_label)

        mode = "undersized"
        local undersized_menu = build()
        assert.are.equal(1, #undersized_menu.items_to_update)
        assert.is_false(undersized_menu.layout[1][1].bookinfo_found)
        assert.are.equal("120 p.", undersized_menu.layout[1][1]._zen_page_label)
        assert.are.equal(1, freed)
    end)

    it("keeps selected mosaic book covers visible", function()
        render_reusable = true
        fresh_metadata = {
            title = "Book", cover_fetched = "Y", has_cover = "Y",
            cover_w = 600, cover_h = 900,
        }
        require("apps/filemanager/filemanager").instance = {
            selected_files = { ["/book.epub"] = true },
        }
        require("modules/filebrowser/patches/zen_renderer")()
        local menu = {
            name = "filemanager",
            item_table = { { title = "Book", is_file = true, path = "/book.epub", dim = true } },
            item_group = {}, layout = {}, items_to_update = {}, page = 1,
            perpage = 1, nb_cols = 2, item_margin = 1, item_width = 100,
            item_height = 150, item_dimen = { copy = function() return {} end },
            inner_dimen = { w = 110 }, _do_cover_images = true,
        }

        MosaicMenu._updateItemsBuildUI(menu)

        local item = menu.layout[1][1]
        assert.is_nil(item._zen_cover_frame.dim)
        assert.is_false(item.file_deleted)
        assert.is_true(cover_books[1].has_real_cover)
        _G.__ZEN_UI_PLUGIN.config.features.browser_cover_rounded_corners = true
        local outline
        item:paintTo({
            paintRect = function() end,
            paintBorder = function(_bb, ...) outline = { ... } end,
        }, 0, 0)
        assert.are.same({ 0, 0, 100, 150, 3, 0, 8 }, outline)
        _G.__ZEN_UI_PLUGIN.config.features.browser_cover_rounded_corners = false
        item:paintTo({
            paintRect = function() end,
            paintBorder = function(_bb, ...) outline = { ... } end,
        }, 0, 0)
        assert.are.same({ 0, 0, 100, 150, 3, 0, 0 }, outline)
        require("apps/filemanager/filemanager").instance = nil
    end)

    it("paints status, page, and series badges at the configured scale", function()
        require("modules/filebrowser/patches/zen_renderer")()
        _G.__ZEN_UI_PLUGIN.config.browser_cover_badges = {
            show_mosaic_progress = true,
            show_native_progress_bar = true,
            show_favorite_badge = true,
            badge_size = "compact",
        }
        _G.__ZEN_UI_PLUGIN.config.browser_page_count = { show_page_count = true }
        _G.__ZEN_UI_PLUGIN.config.browser_series_badge = { show_series_badge = true }
        local item_class = MosaicMenu._zen_mosaic_item_class
        local item = setmetatable({
            _zen_cover_frame = { dimen = { x = 0, y = 0, w = 100, h = 150 }, bordersize = 1 },
            _zen_effective_status = "reading",
            percent_finished = 0.456,
            _zen_is_fav = true,
            _zen_page_label = "120 p.",
            _zen_series_label = "#2",
            _zen_is_book = true,
            filepath = "/book.epub",
        }, { __index = item_class })
        local compact = {}
        local rounded_progress
        local bb = {
            paintRectRGB32 = function(_self, x, y, width, height)
                compact[#compact + 1] = { x = x, y = y, width = width, height = height }
            end,
            paintRect = function() end,
            paintRoundedRect = function(_self, _x, _y, width, height, _color, radius)
                rounded_progress = { width = width, height = height, radius = radius }
            end,
        }

        item:paintTo(bb, 0, 0)

        assert.is_true(#compact > 0)
        assert.is_true(table.concat(painted_text, " "):find("46%%") ~= nil)
        assert.is_true(table.concat(painted_text, " "):find("120 p%.") ~= nil)
        assert.is_true(table.concat(painted_text, " "):find("#2") ~= nil)
        assert.is_true(table.concat(painted_text, " "):find("☆") ~= nil)
        assert.are.equal(1, native_progress_paints)
        assert.are.equal(4, native_progress.radius)
        assert.are.same({ width = 39, height = 4, radius = 2 }, rounded_progress)
        assert.are.equal(7, item._zen_progress_badge.size)
        assert.are.equal(7, item._zen_pages_badge.size)
        assert.are.equal(7, item._zen_series_badge.size)
        assert.are.equal(8, item._zen_favorite_badge.size)

        _G.__ZEN_UI_PLUGIN.config.browser_cover_badges.show_native_progress_bar = false
        item:paintTo(bb, 0, 0)
        assert.are.equal(1, native_progress_paints)

        _G.__ZEN_UI_PLUGIN.config.browser_cover_badges.show_native_progress_bar = true
        _G.__ZEN_UI_PLUGIN.config.browser_cover_badges.badge_size = "extra_large"
        local large = {}
        bb.paintRectRGB32 = function(_self, x, y, width, height)
            large[#large + 1] = { x = x, y = y, width = width, height = height }
        end
        item:paintTo(bb, 0, 0)

        local function widest(calls)
            local width = 0
            for _i, call in ipairs(calls) do width = math.max(width, call.width) end
            return width
        end
        assert.is_true(widest(large) > widest(compact))
        assert.are.equal(11, item._zen_progress_badge.size)
        assert.are.equal(11, item._zen_pages_badge.size)
        assert.are.equal(11, item._zen_series_badge.size)
        assert.is_true(item._zen_favorite_badge.size > 8)

        local utils = require("common/utils")
        utils.getBadgeColor = function() return "accent" end
        utils.getBadgeTextColor = function() return 0 end
        local accent_fill = false
        bb.paintRectRGB32 = function(_self, _x, _y, _width, _height, color)
            if color == "accent" then accent_fill = true end
        end
        item:paintTo(bb, 0, 0)
        assert.is_true(accent_fill)
        for _i, key in ipairs({ "_zen_progress_badge", "_zen_pages_badge", "_zen_series_badge", "_zen_favorite_badge" }) do
            assert.are.equal(0, item[key].color)
        end
    end)

    -- Replaces common/badge_icon with one whose pack has pack_icons (name ->
    -- path; "/broken.svg" can't be drawn) and that records what it paints.
    local function fake_badge_icon(pack_icons, icon_paints)
        local real = package.loaded["common/badge_icon"]
        finally(function() package.loaded["common/badge_icon"] = real end)
        ZenSpec.replace("common/badge_icon", {
            paintPack = function(_bb, name, cx, cy, size)
                local icon = pack_icons[name]
                if not icon then return false end
                icon_paints[#icon_paints + 1] = { name = name, icon = icon, cx = cx, cy = cy, size = size }
                return icon ~= "/broken.svg"
            end,
        })
    end

    it("draws the favorite badge from the icon pack's favorite_badge when it has one", function()
        _G.__ZEN_UI_PLUGIN.config.browser_cover_badges = { show_favorite_badge = true }
        local pack_icons, icon_paints = {}, {}
        fake_badge_icon(pack_icons, icon_paints)
        require("modules/filebrowser/patches/zen_renderer")()
        local item = setmetatable({
            _zen_cover_frame = { dimen = { x = 0, y = 0, w = 100, h = 150 }, bordersize = 1 },
            _zen_effective_status = "new",
            _zen_is_fav = true,
            _zen_is_book = true,
            filepath = "/book.epub",
        }, { __index = MosaicMenu._zen_mosaic_item_class })
        local bb = {
            paintRectRGB32 = function() end,
            paintRect = function() end,
            paintRoundedRect = function() end,
        }
        local function star_painted()
            return table.concat(painted_text, " "):find("☆") ~= nil
        end

        -- No pack icon: the star.
        item:paintTo(bb, 0, 0)
        assert.is_true(star_painted())
        assert.are.same({}, icon_paints)

        -- The pack's icon, in the star's place, top-left.
        pack_icons.favorite_badge = "/pack/favorite_badge.svg"
        painted_text = {}
        item:paintTo(bb, 0, 0)
        assert.is_false(star_painted())
        assert.are.equal(1, #icon_paints)
        assert.are.equal("/pack/favorite_badge.svg", icon_paints[1].icon)
        assert.is_true(icon_paints[1].cx < 50 and icon_paints[1].cy < 75)
        assert.is_true(icon_paints[1].size > 0)

        -- An icon that can't be drawn: the star after all.
        pack_icons.favorite_badge = "/broken.svg"
        painted_text = {}
        item:paintTo(bb, 0, 0)
        assert.is_true(star_painted())
    end)

    it("draws the read status badge from the icon pack's status icons when it has them", function()
        _G.__ZEN_UI_PLUGIN.config.browser_cover_badges = { show_mosaic_progress = true }
        local pack_icons, icon_paints, checks = {}, {}, 0
        local utils = require("common/utils")
        local real_check = utils.paintBadgeCheck
        finally(function() utils.paintBadgeCheck = real_check end)
        utils.paintBadgeCheck = function() checks = checks + 1 end
        fake_badge_icon(pack_icons, icon_paints)
        require("modules/filebrowser/patches/zen_renderer")()
        local item = setmetatable({
            _zen_cover_frame = { dimen = { x = 0, y = 0, w = 100, h = 150 }, bordersize = 1 },
            _zen_is_book = true,
            filepath = "/book.epub",
        }, { __index = MosaicMenu._zen_mosaic_item_class })
        local bb = {
            paintRectRGB32 = function() end,
            paintRect = function() end,
            paintRoundedRect = function() end,
        }
        local icons = require("common/inline_icon_map")
        local function paint(status, percent)
            item._zen_effective_status, item.percent_finished = status, percent
            painted_text = {}
            for k in pairs(icon_paints) do icon_paints[k] = nil end
            item:paintTo(bb, 0, 0)
            return table.concat(painted_text, " ")
        end

        -- Without pack icons: ZenOS's own.
        paint("complete")
        assert.are.equal(1, checks)
        assert.is_truthy(paint("tbr"):find(icons.tbr, 1, true))
        assert.is_truthy(paint("abandoned"):find(icons.on_hold, 1, true))

        pack_icons.complete_badge = "/pack/complete_badge.svg"
        pack_icons.tbr_badge = "/pack/tbr_badge.svg"
        pack_icons.on_hold_badge = "/pack/on_hold_badge.png"
        paint("complete")
        assert.are.equal(1, checks)
        assert.are.equal("complete_badge", icon_paints[1].name)
        -- In the top-right badge.
        assert.is_true(icon_paints[1].cx > 50 and icon_paints[1].cy < 40 and icon_paints[1].size > 0)
        assert.is_nil(paint("tbr"):find(icons.tbr, 1, true))
        assert.are.equal("tbr_badge", icon_paints[1].name)
        assert.is_nil(paint("abandoned"):find(icons.on_hold, 1, true))
        assert.are.equal("on_hold_badge", icon_paints[1].name)
        -- The percentage stays text.
        assert.is_truthy(paint("reading", 0.5):find("50%", 1, true))
        assert.are.same({}, icon_paints)

        -- An icon that can't be drawn: ZenOS's own after all.
        pack_icons.complete_badge = "/broken.svg"
        paint("complete")
        assert.are.equal(2, checks)
    end)

    it("fits a 100% progress label inside the badge at every badge and font size", function()
        require("modules/filebrowser/patches/zen_renderer")()
        package.loaded["ui/font"].getFace = function(_self, _name, size) return { size = size } end
        local textwidget = package.loaded["ui/widget/textwidget"]
        local text_new = textwidget.new
        -- Widths in the measured cfont ratio to the badge: "100%" ~1.14x its width, "46%" ~0.9x.
        textwidget.new = function(self, values)
            values = text_new(self, values)
            values.getSize = function(widget)
                return { w = math.floor(#widget.text * widget.face.size * 1.4), h = 8 }
            end
            return values
        end
        local utils = require("common/utils")
        local saved_color = utils.getBadgeColor
        utils.getBadgeColor = function() return "fill" end
        local item_class = MosaicMenu._zen_mosaic_item_class
        for _i, badges in ipairs({
            { badge_size = "compact" },
            { badge_size = "extra_large" },
            { badge_size = "compact", badge_font_size = 30 },
        }) do
            badges.show_mosaic_progress = true
            _G.__ZEN_UI_PLUGIN.config.browser_cover_badges = badges
            for _j, case in ipairs({ { 1, "100%" }, { 0.46, "46%" } }) do
                local item = setmetatable({
                    _zen_cover_frame = { dimen = { x = 0, y = 0, w = 300, h = 450 }, bordersize = 1 },
                    _zen_effective_status = "reading",
                    percent_finished = case[1],
                    _zen_is_book = true,
                    filepath = "/book.epub",
                }, { __index = item_class })
                local badge_w = 0
                item:paintTo({
                    paintRectRGB32 = function(_self, _x, _y, width, _height, color)
                        if color == "fill" then badge_w = math.max(badge_w, width) end
                    end,
                    paintRect = function() end,
                }, 0, 0)
                local label = item._zen_progress_badge
                assert.are.equal(case[2], label.widget.text)
                assert.is_true(label.widget:getSize().w < badge_w)
                if case[2] == "100%" then
                    assert.is_true(label.widget.face.size < label.size)
                elseif not badges.badge_font_size then
                    assert.are.equal(label.size, label.widget.face.size)
                end
            end
        end
        utils.getBadgeColor = saved_color
    end)

    it("moves the page count, series number and source badge above the progress bar", function()
        _G.__ZEN_UI_PLUGIN.config.browser_cover_badges = {
            show_native_progress_bar = true,
            badge_size = "compact",
        }
        _G.__ZEN_UI_PLUGIN.config.browser_page_count = { show_page_count = true }
        _G.__ZEN_UI_PLUGIN.config.browser_series_badge = { show_series_badge = true }
        local source_lifts = {}
        local real_source_badge = package.loaded["common/source_badge"]
        finally(function() package.loaded["common/source_badge"] = real_source_badge end)
        ZenSpec.replace("common/source_badge", {
            get = function(path)
                return path == "/cloud.epub" and { icon = "/cloud.svg" } or nil
            end,
            shift = function() return 0 end,
            paint = function(_bb, _badge, _x, _y, _w, _h, _config, _shift, lift)
                source_lifts[#source_lifts + 1] = lift
            end,
        })
        require("modules/filebrowser/patches/zen_renderer")()
        local item = setmetatable({
            _zen_cover_frame = { dimen = { x = 0, y = 0, w = 100, h = 150 }, bordersize = 1 },
            _zen_effective_status = "reading",
            percent_finished = 0.5,
            _zen_page_label = "120 p.",
            _zen_series_label = "#2",
            _zen_is_book = true,
            entry = { file = "/cloud.epub" }, -- no path, as some lists give
            filepath = "/cloud.epub",
        }, { __index = MosaicMenu._zen_mosaic_item_class })
        local bb = {
            paintRectRGB32 = function() end,
            paintRect = function() end,
            paintRoundedRect = function() end,
        }

        -- Without the bar: in their usual place, at the cover's bottom edge.
        _G.__ZEN_UI_PLUGIN.config.browser_cover_badges.show_native_progress_bar = false
        item:paintTo(bb, 0, 0)
        assert.are.equal(0, native_progress_paints)
        local pages_low, series_low = text_at["120 p."].y, text_at["#2"].y
        assert.are.same({ 0 }, source_lifts)

        -- With it: the whole row moves up by the same amount, clear of the
        -- bar's top (text is 8px tall in these specs).
        _G.__ZEN_UI_PLUGIN.config.browser_cover_badges.show_native_progress_bar = true
        item:paintTo(bb, 0, 0)
        assert.are.equal(1, native_progress_paints)
        local lift = pages_low - text_at["120 p."].y
        assert.is_true(lift > 0)
        assert.are.equal(lift, series_low - text_at["#2"].y)
        assert.are.equal(lift, source_lifts[2])
        assert.is_true(text_at["120 p."].y + 8 < native_progress_y)
        assert.is_true(text_at["#2"].y + 8 < native_progress_y)

        -- No bar for a finished book: back in place.
        item._zen_effective_status = "complete"
        item:paintTo(bb, 0, 0)
        assert.are.equal(pages_low, text_at["120 p."].y)
        assert.are.equal(0, source_lifts[3])

        -- A cover too short for the row above the bar: the bar alone, no
        -- badges past the cover's top edge.
        item._zen_effective_status = "reading"
        item._zen_cover_frame.dimen.h = 30
        text_at = {}
        item:paintTo(bb, 0, 0)
        assert.are.equal(2, native_progress_paints)
        assert.is_nil(text_at["120 p."])
        assert.is_nil(text_at["#2"])
        assert.are.equal(3, #source_lifts)

        -- Without the bar the row isn't moved, so it still shows.
        _G.__ZEN_UI_PLUGIN.config.browser_cover_badges.show_native_progress_bar = false
        item:paintTo(bb, 0, 0)
        assert.is_not_nil(text_at["120 p."])
        assert.is_not_nil(text_at["#2"])
        assert.are.equal(0, source_lifts[4])
    end)

    it("leaves out the raised badge row when it would cover the top badges", function()
        local badges = { show_native_progress_bar = true, badge_size = "compact" }
        _G.__ZEN_UI_PLUGIN.config.browser_cover_badges = badges
        _G.__ZEN_UI_PLUGIN.config.browser_page_count = { show_page_count = true }
        _G.__ZEN_UI_PLUGIN.config.browser_series_badge = { show_series_badge = true }
        local source_paints = 0
        local real_source_badge = package.loaded["common/source_badge"]
        finally(function() package.loaded["common/source_badge"] = real_source_badge end)
        ZenSpec.replace("common/source_badge", {
            get = function() return { icon = "/cloud.svg" } end,
            shift = function() return 0 end,
            paint = function() source_paints = source_paints + 1 end,
        })
        require("modules/filebrowser/patches/zen_renderer")()
        local item = setmetatable({
            _zen_cover_frame = { dimen = { x = 0, y = 0, w = 100, h = 150 }, bordersize = 1 },
            _zen_effective_status = "reading",
            percent_finished = 0.5,
            _zen_page_label = "120 p.",
            _zen_series_label = "#2",
            _zen_is_fav = true,
            _zen_is_book = true,
            entry = { file = "/cloud.epub" },
            filepath = "/cloud.epub",
        }, { __index = MosaicMenu._zen_mosaic_item_class })
        local bb = {
            paintRectRGB32 = function() end,
            paintRect = function() end,
            paintRoundedRect = function() end,
        }
        local function row_shows(height)
            item._zen_cover_frame.dimen.h = height
            text_at = {}
            source_paints = 0
            item:paintTo(bb, 0, 0)
            local shows = text_at["#2"] ~= nil
            assert.are.equal(shows, text_at["120 p."] ~= nil)
            assert.are.equal(shows and 1 or 0, source_paints)
            return shows
        end
        -- The shortest cover that still shows the row.
        local function shortest()
            for height = 1, 150 do
                if row_shows(height) then return height end
            end
        end

        -- The row needs as much more height as the top badges take up: 20px
        -- badges here, so 26px for the read status and 23px for the favorite.
        local bare = shortest()
        badges.show_mosaic_progress = true
        assert.are.equal(bare + 26, shortest())
        badges.show_favorite_badge = true
        assert.are.equal(bare + 26, shortest())
        badges.show_mosaic_progress = false
        assert.are.equal(bare + 23, shortest())

        -- Without the bar the row isn't moved, so ZenOS's badges still show,
        -- but the source badge only where it's clear of the top badges.
        badges.show_native_progress_bar = false
        local function shortest_with_source()
            for height = 1, 150 do
                item._zen_cover_frame.dimen.h = height
                text_at = {}
                source_paints = 0
                item:paintTo(bb, 0, 0)
                assert.is_not_nil(text_at["#2"])
                assert.is_not_nil(text_at["120 p."])
                if source_paints > 0 then return height end
            end
        end
        -- The 20px series circle, its 4px inset and 2px outline.
        assert.are.equal(26 + 23, shortest_with_source())
        badges.show_mosaic_progress = true
        assert.are.equal(26 + 26, shortest_with_source())
        badges.show_favorite_badge = false
        assert.are.equal(26 + 26, shortest_with_source())
        badges.show_mosaic_progress = false
        assert.are.equal(1, shortest_with_source())
    end)

    it("resolves metadata during update and performs no metadata reads during paint", function()
        local metadata_allowed = true
        local calls = {
            bookinfo = 0, sidecar_check = 0, sidecar_open = 0,
            sidecar_read = 0, booklist = 0, favorite = 0, stat = 0,
        }
        local function metadata_call(key)
            assert.is_true(metadata_allowed, key .. " metadata read during paint")
            calls[key] = calls[key] + 1
        end
        ZenSpec.replace("bookinfomanager", {
            getBookInfo = function()
                metadata_call("bookinfo")
                return {
                    series_index = 4,
                    cover_fetched = true,
                    has_cover = false,
                }
            end,
            isCachedCoverInvalid = function() return false end,
        })
        local doc_values = {
            summary = { status = "reading" },
            percent_finished = 0.25,
            zen_new_mtime = 200,
            pagemap_use_page_labels = false,
            doc_pages = 999,
        }
        local doc = {
            readSetting = function(_self, key)
                metadata_call("sidecar_read")
                return doc_values[key]
            end,
        }
        ZenSpec.replace("docsettings", {
            hasSidecarFile = function()
                metadata_call("sidecar_check")
                return true
            end,
            open = function()
                metadata_call("sidecar_open")
                return doc
            end,
            findSidecarFile = function() return "/book.sdr/metadata.lua" end,
        })
        ZenSpec.replace("libs/libkoreader-lfs", {
            attributes = function(path, attribute)
                metadata_call("stat")
                local values = path == "/book.epub"
                    and { mode = "file", modification = 200 }
                    or { mode = "file", modification = 150 }
                return attribute and values[attribute] or values
            end,
        })
        ZenSpec.replace("ui/widget/booklist", {
            getBookInfo = function()
                metadata_call("booklist")
                return { pages = 999 }
            end,
        })
        ZenSpec.replace("gettext", setmetatable({
            pgettext = function(_context, text) return text end,
        }, {
            __call = function(_self, text) return text end,
        }))
        ZenSpec.replace("readcollection", {
            isFileInCollection = function(_self, _path, collection)
                metadata_call("favorite")
                return collection == "favorites"
            end,
        })
        _G.__ZEN_UI_PLUGIN.config.browser_cover_badges = {
            show_mosaic_progress = true,
            show_favorite_badge = true,
        }
        _G.__ZEN_UI_PLUGIN.config.browser_page_count = { show_page_count = true }
        _G.__ZEN_UI_PLUGIN.config.browser_series_badge = { show_series_badge = true }
        ZenSpec.unload("common/book_status")
        ZenSpec.unload("common/utils")
        ZenSpec.unload("modules/filebrowser/patches/zen_renderer")
        require("modules/filebrowser/patches/zen_renderer")()
        local menu = {
            item_table = { { title = "Book", is_file = true, path = "/book.epub" } },
            item_group = {}, layout = {}, items_to_update = {}, page = 1,
            perpage = 1, nb_cols = 2, item_margin = 1, item_width = 100,
            item_height = 150, item_dimen = { copy = function() return {} end },
            inner_dimen = { w = 110 }, _do_cover_images = true,
        }
        MosaicMenu._updateItemsBuildUI(menu)
        local item = menu.layout[1][1]
        local before_paint = {}
        for key, value in pairs(calls) do before_paint[key] = value end
        metadata_allowed = false
        item._zen_cover_frame.dimen.x = 0
        item._zen_cover_frame.dimen.y = 0
        item:paintTo({
            paintRectRGB32 = function() end,
            paintRect = function() end,
        }, 0, 0)

        assert.are.same(before_paint, calls)
        assert.matches("999", item._zen_page_label)
        assert.are.equal("#4", item._zen_series_label)
        assert.is_true(item._zen_is_fav)
        assert.are.equal(1, calls.favorite)
        assert.are.equal(1, calls.sidecar_open)
        assert.are.equal(0, calls.booklist)
    end)

    it("honors finished dimming and the new-banner setting", function()
        require("modules/filebrowser/patches/zen_renderer")()
        _G.__ZEN_UI_PLUGIN.config.browser_cover_badges = {
            dim_finished_books = true,
            show_mosaic_progress = true,
        }
        resolved_status = "complete"
        local menu = {
            item_table = { { title = "Book", is_file = true, path = "/book.epub" } },
            item_group = {}, layout = {}, items_to_update = {}, page = 1,
            perpage = 1, nb_cols = 2, item_margin = 1, item_width = 320,
            item_height = 400, item_dimen = { copy = function() return {} end },
            inner_dimen = { w = 330 }, _do_cover_images = true,
        }
        MosaicMenu._updateItemsBuildUI(menu)
        local item = menu.layout[1][1]
        local dimmed = 0
        local badge_rects = 0
        local bb = {
            paintRectRGB32 = function() badge_rects = badge_rects + 1 end,
            paintRect = function() end,
            lightenRect = function() dimmed = dimmed + 1 end,
        }

        item:paintTo(bb, 0, 0)
        assert.are.equal(1, dimmed)
        assert.is_true(badge_rects > 0)
        assert.are.equal(6, item._zen_cover_frame._zen_cover_border_color)

        _G.__ZEN_UI_PLUGIN.config.browser_cover_badges = { show_new_banner = true }
        item._zen_effective_status = "new"
        item:paintTo(bb, 0, 0)
        assert.is_nil(item._zen_cover_frame._zen_cover_border_color)
        assert.are.same({ "New" }, banner_labels)
        assert.are.same({ { span = 100, thick = 35 } }, banner_sizes)
        assert.are.same({ "cover", "border", "cover", "New", "border" }, cover_paint_order)
    end)

    it("shows keyboard focus while idle underlines are hidden", function()
        require("modules/filebrowser/patches/zen_renderer")()
        local item = setmetatable({ _underline_container = {} }, {
            __index = MosaicMenu._zen_mosaic_item_class,
        })

        item:onFocus()
        assert.are.equal(0, item._underline_container.color)

        _G.__ZEN_UI_PLUGIN.config.features.browser_hide_underline = true
        item:onFocus()
        assert.are.equal(0, item._underline_container.color)
        item:onUnfocus()
        assert.are.equal(1, item._underline_container.color)
    end)
end)
