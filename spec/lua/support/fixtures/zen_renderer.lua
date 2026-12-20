-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Shared setup for the Zen renderer specs; each part file calls it inside its describe.
return function()
    setfenv(1, getfenv(2)) -- the calling spec's busted globals: before_each, assert, spy
    local ctx = {}
    ctx.State = require("common/core/state")

    ctx.class = function(base)
        local out = {}
        out.__index = out
        setmetatable(out, { __index = base })
        function out:extend(values)
            local child = ctx.class(self)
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
        ctx.stock_created = 0
        ctx.cover_requests = {}
        ctx.cover_books = {}
        ctx.book_info_requests = {}
        ctx.fresh_metadata = nil
        ctx.render_exact = false
        ctx.render_reusable = false
        ctx.folder_requests = {}
        ctx.painted_text = {}
        ctx.native_progress_paints = 0
        ctx.native_progress = nil
        ctx.banner_labels = {}
        ctx.banner_sizes = {}
        ctx.cover_paint_order = {}
        ctx.background_menus = {}
        ctx.folder_name_labels = {}
        ctx.textbox_line_height = 8
        ctx.resolved_status = "new"
        ctx.calc_dimensions = function(width, height) return width, height end
        local MosaicMenuItem = ctx.class()
        function MosaicMenuItem:new(values)
            ctx.stock_created = ctx.stock_created + 1
            values.bookinfo_found = true
            values.is_directory = true
            return values
        end
        local function stock_builder()
            return MosaicMenuItem
        end
        ctx.MosaicMenu = { _updateItemsBuildUI = stock_builder }
        ZenSpec.replace("mosaicmenu", ctx.MosaicMenu)
        ZenSpec.replace("bookinfomanager", {
            getBookInfo = function(_self, path, get_cover)
                ctx.book_info_requests[#ctx.book_info_requests + 1] = {
                    path = path, get_cover = get_cover,
                }
            end,
            isCachedCoverInvalid = function() return false end,
        })
        ZenSpec.fake("device")
        ZenSpec.replace("ui/font", { getFace = function() return {} end })
        ZenSpec.replace("ui/bidi", {
            mirroredUILayout = function() return false end,
            directory = function(text) return text end,
        })
        ZenSpec.replace("ui/geometry", { new = function(_self, values) return values end })
        ZenSpec.replace("ui/gesturerange", { new = function(_self, values) return values end })
        ZenSpec.replace("ui/widget/imagewidget", ctx.class())
        local InputContainer = ctx.class()
        function InputContainer:paintTo(bb, x, y)
            local frame = self._zen_cover_frame
            if frame and frame.paintTo then frame:paintTo(bb, x, y) end
        end
        ZenSpec.replace("ui/widget/container/inputcontainer", InputContainer)
        local function widget_class(kind)
            local Widget = ctx.class()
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
        local WidgetContainer = ctx.class()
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
                values.paintTo = function(self)
                    ctx.painted_text[#ctx.painted_text + 1] = self.text
                end
                values.free = function() end
                return values
            end,
        })
        ZenSpec.replace("ui/widget/textboxwidget", {
            new = function(_self, values)
                if values.height then
                    ctx.folder_name_labels[#ctx.folder_name_labels + 1] = values
                end
                values.dimen = {}
                local text_length = #(values.text or "")
                local line_count = text_length > 100 and 3 or (text_length > 18 and 2 or 1)
                values.vertical_string_list = {}
                for line = 1, line_count do
                    values.vertical_string_list[line] = {}
                end
                values.getLineHeight = function() return ctx.textbox_line_height end
                if values.height then
                    if values.height < ctx.textbox_line_height then
                        values.height = ctx.textbox_line_height
                    end
                    values.lines_per_page = math.floor(values.height / ctx.textbox_line_height)
                    if values.height_adjust then
                        values.height = values.lines_per_page * ctx.textbox_line_height
                        if line_count < values.lines_per_page then
                            values.height = line_count * ctx.textbox_line_height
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
        ZenSpec.replace("common/data/cover_render_cache", {
            hasExact = function() return ctx.render_exact end,
            hasReusable = function() return ctx.render_reusable or ctx.render_exact end,
            render = function() return nil end,
            drop = function() end,
            releaseOnFree = ZenSpec.releaseOnFree,
        })
        ZenSpec.replace("common/data/cover_decode_cache", {
            getFreshMetadata = function() return ctx.fresh_metadata end,
        })
        ZenSpec.replace("ui/widget/progresswidget", {
            new = function(_self, values)
                ctx.native_progress = values
                values.setPercentage = function(self, percentage) self.percentage = percentage end
                values.paintTo = function() ctx.native_progress_paints = ctx.native_progress_paints + 1 end
                return values
            end,
        })
        ZenSpec.replace("modules/library/cover_art/corner_banner", {
            paint = function(_bb, _left, _right, _top, _height, span, thick, label)
                ctx.banner_labels[#ctx.banner_labels + 1] = label
                ctx.banner_sizes[#ctx.banner_sizes + 1] = { span = span, thick = thick }
                ctx.cover_paint_order[#ctx.cover_paint_order + 1] = label
            end,
        })
        ZenSpec.fake("gettext")
        ZenSpec.replace("common/books/book_status", {
            getFileStatusData = function()
                return { effective_status = ctx.resolved_status, sidecar_checked = true }
            end,
            getEffectiveStatus = function(status) return status end,
        })
        ZenSpec.replace("common/books/cover_utils", {
            BORDER_SIZE = 2,
            getRatio = function() return 2 / 3 end,
            calcDims = function(width, height) return ctx.calc_dimensions(width, height) end,
            getUpvalue = function(fn, target)
                for index = 1, 64 do
                    local name, value = debug.getupvalue(fn, index)
                    if not name then return end
                    if name == target then return value end
                end
            end,
        })
        ZenSpec.replace("modules/library/cover_art/cover_common", {
            BORDER_SIZE = 2,
            make_cover_widget = function(book, width, height, options)
                ctx.cover_books[#ctx.cover_books + 1] = book
                ctx.cover_requests[#ctx.cover_requests + 1] = {
                    width = width,
                    height = height,
                    options = options,
                }
                local frame = {
                    dimen = { w = 66, h = 99 },
                    bordersize = options.border,
                    paintTo = function(self, _bb, x, y)
                        self.dimen.x, self.dimen.y = x, y
                        ctx.cover_paint_order[#ctx.cover_paint_order + 1] = "cover"
                    end,
                }
                if options.decorate then options.decorate(frame) end
                local paint = frame.paintTo
                frame.paintTo = function(self, ...)
                    paint(self, ...)
                    ctx.cover_paint_order[#ctx.cover_paint_order + 1] = "border"
                end
                return frame
            end,
            set_dimmed_border = function(frame, dimmed)
                frame._zen_cover_border_color = dimmed and 6 or nil
            end,
            rounded_enabled = function()
                return _G.ZEN_SPEC_PLUGIN.config.features.browser_cover_rounded_corners == true
            end,
        })
        ZenSpec.unload("modules/library/cover_art/folder_cover")
        local shared_folder_overlay =
            require("modules/library/cover_art/folder_cover").overlayName
        local shared_queue_hydration =
            require("modules/library/cover_art/folder_cover").queueHydration
        ZenSpec.replace("modules/library/cover_art/folder_cover", {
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
                ctx.folder_requests[#ctx.folder_requests + 1] = {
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
                ctx.background_menus[#ctx.background_menus + 1] = menu
            end,
        })
        ZenSpec.replace("common/core/utils", setmetatable({
            formatPageCount = function(pages) return pages .. " p." end,
            getStablePageCount = function(_path, pages) return pages end,
        }, { __index = dofile(ZenSpec.root .. "/common/core/utils.lua") }))
        ZenSpec.replace("common/ui/badges", setmetatable({
            getBadgeColor = function() return 2 end,
            getBadgeInset = function(radius) return math.floor(radius * 0.4) end,
            getBadgeScale = function(config)
                return config.browser_cover_badges.badge_size == "extra_large" and 1.5 or 1
            end,
        }, { __index = dofile(ZenSpec.root .. "/common/ui/badges.lua") }))
        ZenSpec.replace("common/ui/fonts/library_font", {
            getFontName = function() return "cfont" end,
            getBaseSize = function() return 18 end,
            getFace = function(size) return { size = size } end,
            scaleValue = function(value) return value end,
        })
        ZenSpec.replace("ui/widget/filechooser", { _updateItemsBuildUI = stock_builder })
        ZenSpec.stub(_G, { G_reader_settings = {
            readSetting = function() return "2:3" end,
        } })
        ZenSpec.stub(_G, { ZEN_SPEC_PLUGIN = {
            config = { features = { browser_cover_mosaic_uniform = true } },
        } })
        ZenSpec.unload("modules/library/zen_renderer")
    end)





    -- Loads browser_list_item_layout against the widget stubs used here.
    ctx.load_list_layout = function(stock_update)
        local ListMenuItem = { update = stock_update or function() end, paintTo = function() end }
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
        ZenSpec.replace("ui/widget/container/rightcontainer", ctx.class())
        local ImageWidget = ctx.class()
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
        require("modules/library/cover_art/cover_common").decorate_cover_frame =
            function(frame) return frame end
        require("common/ui/fonts/library_font").getScale = function() return 1 end
        local textbox = require("ui/widget/textboxwidget")
        local textbox_new = textbox.new
        textbox.new = function(self, values)
            values = textbox_new(self, values)
            values.getSize = function(widget) return { w = widget.width, h = 8 } end
            values.init = function() end
            return values
        end
        ZenSpec.fake("device")
        ZenSpec.unload("modules/library/browser/list_item_layout")
        ZenSpec.applyFeature("modules/library/browser/list_item_layout")
        return ListMenuItem
    end




    ctx.row_texts = function(node, out)
        out = out or {}
        if type(node) ~= "table" then return out end
        if node.text then out[#out + 1] = node.text end
        for _i, child in ipairs(node) do ctx.row_texts(child, out) end
        return out
    end





















    -- Replaces common/ui/icons/badge_icon with one whose pack has pack_icons (name ->
    -- path; "/broken.svg" can't be drawn) and that records what it paints.
    ctx.fake_badge_icon = function(pack_icons, icon_paints)
        local real = package.loaded["common/ui/icons/badge_icon"]
        finally(function() package.loaded["common/ui/icons/badge_icon"] = real end)
        ZenSpec.replace("common/ui/icons/badge_icon", {
            paintPack = function(_bb, name, cx, cy, size)
                local icon = pack_icons[name]
                if not icon then return false end
                icon_paints[#icon_paints + 1] = { name = name, icon = icon, cx = cx, cy = cy, size = size }
                return icon ~= "/broken.svg"
            end,
        })
    end
    return ctx
end
