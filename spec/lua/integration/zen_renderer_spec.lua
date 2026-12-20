-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Zen renderer: tiles, list rows, folder labels and focus.
describe("Zen renderer", function()
    local ctx = require("fixtures/zen_renderer")()

    it("uses Zen tiles for books, folders, and virtual groups", function()
        ZenSpec.applyFeature("modules/library/zen_renderer")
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

        ctx.MosaicMenu._updateItemsBuildUI(menu)

        assert.is_not_nil(ctx.MosaicMenu._zen_mosaic_item_class)
        assert.are.equal(1, ctx.stock_created)
        assert.are.equal(1, #menu.items_to_update)
        assert.are.equal(4, #ctx.folder_requests)
        assert.is_true(ctx.folder_requests[1].options.uniform)
        assert.is_true(ctx.folder_requests[1].options.cover_specs.uniform)
        assert.are.same({ width = 96, height = 144, options = {
            border = 2, uniform = true,
            decorate = ctx.cover_requests[1].options.decorate,
        } }, ctx.cover_requests[1])
        assert.is_function(ctx.cover_requests[1].options.decorate)
        local found_stock_item = false
        for index = 1, 128 do
            local name = debug.getupvalue(ctx.MosaicMenu._updateItemsBuildUI, index)
            if name == "MosaicMenuItem" then
                found_stock_item = true
                break
            end
        end
        assert.is_true(found_stock_item)
    end)

    it("dims only folders whose books are all finished", function()
        _G.ZEN_SPEC_PLUGIN.config.browser_cover_badges = { dim_finished_books = true }
        ZenSpec.applyFeature("modules/library/zen_renderer")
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

        ctx.MosaicMenu._updateItemsBuildUI(menu)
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

    it("dims a finished book without cached cover metadata", function()
        ctx.resolved_status = "complete"
        _G.ZEN_SPEC_PLUGIN.config.browser_cover_badges = { dim_finished_books = true }
        ZenSpec.applyFeature("modules/library/zen_renderer")
        local menu = {
            name = "filemanager",
            item_table = { { title = "Finished", is_file = true, path = "/finished.epub" } },
            item_group = {}, layout = {}, items_to_update = {}, page = 1,
            perpage = 1, nb_cols = 2, item_margin = 1, item_width = 100,
            item_height = 150, item_dimen = { copy = function() return {} end },
            inner_dimen = { w = 110 }, _do_cover_images = true,
        }

        ctx.MosaicMenu._updateItemsBuildUI(menu)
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
        ZenSpec.replace("ui/widget/container/rightcontainer", ctx.class())
        _G.ZEN_SPEC_PLUGIN.config.browser_cover_badges = { dim_finished_books = true }
        ZenSpec.unload("modules/library/browser/list_item_layout")
        ZenSpec.applyFeature("modules/library/browser/list_item_layout")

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
        _G.ZEN_SPEC_PLUGIN.config.features.browser_cover_rounded_corners = true
        local outline
        row:paintTo({
            paintBorder = function(_bb, ...) outline = { ... } end,
        }, 5, 7)
        assert.are.same({ 9, 11, 312, 56, 3, 0, 8 }, outline)
        _G.ZEN_SPEC_PLUGIN.config.features.browser_cover_rounded_corners = false
        row:paintTo({ paintBorder = function(_bb, ...) outline = { ... } end }, 5, 7)
        assert.are.same({ 9, 11, 312, 56, 3, 0, 0 }, outline)
        require("apps/filemanager/filemanager").instance = nil
    end)

    it("leases cached list-row covers without reading the cover blob", function()
        local leased, released = {}, {}
        local shared_bb = { getWidth = function() return 30 end }
        local RenderCache = require("common/data/cover_render_cache")
        RenderCache.getShared = function(_self, path, width, height)
            leased[#leased + 1] = { path, width, height }
            return shared_bb
        end
        RenderCache.releaseShared = function(_self, path, bb)
            released[#released + 1] = { path, bb }
        end
        ctx.fresh_metadata = {
            title = "Cached", cover_fetched = "Y", has_cover = "Y",
            cover_w = 600, cover_h = 900, cover_sizetag = "600x900",
        }
        local ListMenuItem = ctx.load_list_layout()

        local row = setmetatable({
            entry = { path = "/books/cached.epub", is_file = true },
            filepath = "/books/cached.epub",
            do_cover_image = true, width = 320, height = 64,
            menu = { getBookInfo = function() return {} end },
            _underline_container = {},
        }, { __index = ListMenuItem })
        row:update()

        assert.are.same({}, ctx.book_info_requests)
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
        local HorizontalGroup = ctx.class()
        function HorizontalGroup:new(values)
            values.getSize = function(group)
                local w = 0
                for _i, child in ipairs(group) do w = w + (child.width or child:getSize().w) end
                return { w = w, h = 8 }
            end
            return values
        end
        ZenSpec.replace("ui/widget/horizontalgroup", HorizontalGroup)
        require("common/books/book_status").getFileStatusData = function()
            return { effective_status = "reading", percent_finished = 0.22, sidecar_checked = true }
        end
        ctx.fresh_metadata = { title = "Reading" }
        local ListMenuItem = ctx.load_list_layout()
        local function render()
            ctx.painted_text = {}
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

        _G.ZEN_SPEC_PLUGIN.config.browser_list_item_layout = { show_progress_bar = false }
        texts = render()
        assert.are.equal(1, #bars)
        assert.is_true(texts["22% Read"])
    end)

    it("defers cold list folder previews to the shared hydration queue", function()
        local ListMenuItem = ctx.load_list_layout()
        require("modules/library/cover_art/folder_cover").title = function(_entry, text) return text end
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

        assert.is_true(ctx.folder_requests[1].options.cached_only)
        assert.are.same({ row }, menu._zen_cover_hydration_items)
        assert.are.equal("folder", row._zen_cover_hydration_kind)
        assert.are.equal(1, requests)

        menu._zen_cover_hydration_items = {}
        row._zen_cover_hydration_queued = nil
        row._zen_folder_hydrating = true
        row._underline_container = {}
        row:update()
        assert.is_false(ctx.folder_requests[2].options.cached_only)
        assert.is_true(ctx.folder_requests[2].options.allow_expensive)
        assert.are.same({}, menu._zen_cover_hydration_items)
    end)

    it("caps list-mode folder names at two lines", function()
        local wleft = { height_adjust = true, line_height = 0.25, getLineHeight = function() return 8 end,
            free = function() end, init = function(widget) widget.measured = widget.height end }
        local stock_text
        local ListMenuItem = ctx.load_list_layout(function(item)
            stock_text = item.text
            item[1] = { { [2] = { { { [2] = wleft } } } } }
        end)
        require("modules/library/cover_art/folder_cover").title = function(_entry, text) return "T:" .. text end
        local row = setmetatable({
            entry = { path = "/folder" }, text = "Folder", do_cover_image = false, width = 320, height = 120,
            menu = {}, _underline_container = {},
        }, { __index = ListMenuItem })

        row:update()

        assert.are.equal("T:Folder", stock_text)
        assert.are.equal("Folder", row.text)
        assert.are.same({ false, 60, 60, 24 }, { wleft.height_adjust, wleft.height, wleft.measured, wleft.face.size })
    end)

    it("shows folder and book counts on cover-mode folder rows, none on the up-folder row", function()
        local icons = require("common/ui/icons/inline_icon_map")
        local ListMenuItem = ctx.load_list_layout()
        require("modules/library/cover_art/folder_cover").title = function(_entry, text) return text end
        local function render(entry, mandatory)
            local row = setmetatable({
                entry = entry, text = "Folder", mandatory = mandatory, do_cover_image = true, width = 320, height = 64,
                menu = {}, _underline_container = {}, _zen_folder_hydrating = true,
            }, { __index = ListMenuItem })
            row:update()
            return ctx.row_texts(row._underline_container), row
        end

        local texts, row = render({ path = "/folder" }, "3 " .. icons.folder_count .. " 1 " .. icons.file_count)
        assert.are.same({ "Folder", "3 Folders", "1 Book" }, texts)
        assert.is_true(row._foldercover_processed)
        assert.are.equal(2, row._zen_folder_count)
        assert.are.same({ "Folder", "2 Books" }, (render({ path = "/group", _zen_files = {} }, 9)))
        texts = render({ path = "/up", is_go_up = true }, 4)
        assert.are.equal(2, #texts)
        assert.are.equal(icons.folder_up, texts[1])
        assert.matches("%.%./$", texts[2])
    end)

    it("keeps only the list metadata that fits under the title, in its saved order", function()
        ctx.fresh_metadata = {
            title = "Meta", authors = "First\nSecond", series = "Saga", series_index = "2",
            keywords = "x; y\nz", cover_fetched = "Y",
        }
        local ListMenuItem = ctx.load_list_layout()
        local function render(height)
            local row = setmetatable({
                entry = { path = "/books/meta.epub", is_file = true }, filepath = "/books/meta.epub",
                do_cover_image = false, width = 480, height = height,
                menu = { getBookInfo = function() return {} end }, _underline_container = {},
            }, { __index = ListMenuItem })
            row:update()
            return ctx.row_texts(row._underline_container)
        end

        assert.are.same({ "Meta", "First, Second", "#2 – Saga", "x, y, z", "New" }, render(64))
        assert.are.same({ "Meta", "First, Second", "New" }, render(30))
    end)

    it("falls back to the stock row when the full cover is still too small", function()
        ctx.fresh_metadata = { title = "Small", cover_fetched = "Y", has_cover = "Y" }
        local freed, dropped, stock = 0, nil, 0
        local bim = require("bookinfomanager")
        bim.isCachedCoverInvalid = function() return true end
        bim.getBookInfo = function(_self, _path, get_cover)
            if get_cover then return { cover_bb = { free = function() freed = freed + 1 end } } end
        end
        require("common/data/cover_render_cache").drop = function(_self, path) dropped = path end
        local ListMenuItem = ctx.load_list_layout(function() stock = stock + 1 end)
        local menu = { getBookInfo = function() return {} end }
        local row = setmetatable({
            entry = { path = "/books/small.epub", is_file = true }, filepath = "/books/small.epub",
            do_cover_image = true, width = 320, height = 64, menu = menu, _underline_container = {},
        }, { __index = ListMenuItem })

        row:update()

        assert.are.same({ 1, "/books/small.epub", 1 }, { freed, dropped, stock })
        assert.are.same({ max_cover_w = 33, max_cover_h = 50 }, menu.cover_specs)
        assert.is_nil(row._underline_container[1])
    end)

    it("uses Zen folder tiles and the library background for opted-in choosers", function()
        ZenSpec.applyFeature("modules/library/zen_renderer")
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

        ctx.MosaicMenu._updateItemsBuildUI(menu)

        assert.are.equal(0, ctx.stock_created)
        assert.are.equal(1, #ctx.folder_requests)
        assert.is_false(ctx.folder_requests[1].options.load_covers)
        assert.are.same({ menu }, ctx.background_menus)
    end)

    it("checks a mosaic background once per second and after its setting changes", function()
        ZenSpec.applyFeature("modules/library/zen_renderer")
        local Background = require("common/ui/background")
        local checks = 0
        Background.library_path = function()
            checks = checks + 1
            return "/library/background.jpg"
        end
        Background.paintScreenRegion = function() return true end
        local config = _G.ZEN_SPEC_PLUGIN.config
        config.library_background = { enabled = true, path = "/library/background.jpg" }
        local item = setmetatable({
            menu = { name = "filemanager" }, width = 100, height = 150,
            _zen_cover_frame = {},
        }, { __index = ctx.MosaicMenu._zen_mosaic_item_class })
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
        _G.ZEN_SPEC_PLUGIN.config.browser_folder_cover = { name_opaque = true }
        _G.ZEN_SPEC_PLUGIN.config.features.browser_cover_rounded_corners = true
        ZenSpec.applyFeature("modules/library/zen_renderer")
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

        ctx.MosaicMenu._updateItemsBuildUI(menu)

        assert.are.equal(1, #ctx.folder_name_labels)
        local item = menu.layout[1][1]
        local overlay = item._underline_container[1][1]
        local label_container = overlay[2][1]
        local label_widget = label_container[1]
        local label_strip = label_widget[1]
        local cover_size = item._zen_cover_frame:getSize()
        assert.are.equal(cover_size.w - 14, ctx.folder_name_labels[1].width)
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
        assert.are.equal(ctx.folder_name_labels[1], label_widget[2][1])
        assert.are.equal("center", ctx.folder_name_labels[1].alignment)
        assert.is_true(ctx.folder_name_labels[1].height_adjust)
        assert.is_true(ctx.folder_name_labels[1].height_overflow_show_ellipsis)
        assert.are.equal(16, ctx.folder_name_labels[1].height)
        assert.are.equal(0, ctx.folder_name_labels[1].fgcolor)
        local text_target = {}
        function text_target:colorblitFromRGB32(mask, x, y, _offset_x, _offset_y, width, height, color)
            self.mask, self.x, self.y = mask, x, y
            self.width, self.height, self.color = width, height, color
        end
        ctx.folder_name_labels[1]:paintTo(text_target, 3, 4)
        assert.are.equal(3, text_target.x)
        assert.are.equal(4, text_target.y)
        assert.are.equal(0, text_target.color)

        ctx.textbox_line_height = 12
        local two_line_menu = folder_menu("folder1234567891011")
        ctx.MosaicMenu._updateItemsBuildUI(two_line_menu)
        local two_line_label = ctx.folder_name_labels[#ctx.folder_name_labels]
        assert.are.equal(19, two_line_label.face.size)
        assert.are.equal(2, #two_line_label.vertical_string_list)
        assert.are.equal(2, two_line_label.lines_per_page)
        assert.are.equal(24, two_line_label.height)

        _G.ZEN_SPEC_PLUGIN.config.browser_folder_cover.name_opaque = false
        local translucent_menu = folder_menu(string.rep("Translucent folder name ", 10))
        ctx.MosaicMenu._updateItemsBuildUI(translucent_menu)
        local translucent_overlay = translucent_menu.layout[1][1]._underline_container[1][1]
        local translucent_strip = translucent_overlay[2][1][1][1]

        assert.are.equal(math.floor(0.75 * 0xFF + 0.5), translucent_strip.alpha)
        assert.are.same({ value = math.floor(0.75 * 0xFF + 0.5) },
            translucent_strip.strip.background_mask.rects[1].color)

        local short_menu = folder_menu("Short")
        ctx.MosaicMenu._updateItemsBuildUI(short_menu)
        local short_overlay = short_menu.layout[1][1]._underline_container[1][1]
        local short_strip = short_overlay[2][1][1][1]
        assert.are.equal(translucent_strip.dimen.h, short_strip.dimen.h)
        assert.are.equal(translucent_strip.strip, short_strip.strip)

        _G.ZEN_SPEC_PLUGIN.config.browser_folder_cover.name_centered = true
        local centered_menu = folder_menu("Centered")
        ctx.MosaicMenu._updateItemsBuildUI(centered_menu)
        local centered_overlay = centered_menu.layout[1][1]._underline_container[1][1]
        assert.are.equal("center", centered_overlay[2][1].kind)
        assert.are.equal(0, centered_overlay[2][1][1][1].radius)
    end)

    it("shows keyboard focus while idle underlines are hidden", function()
        ZenSpec.applyFeature("modules/library/zen_renderer")
        local item = setmetatable({ _underline_container = {} }, {
            __index = ctx.MosaicMenu._zen_mosaic_item_class,
        })

        item:onFocus()
        assert.are.equal(0, item._underline_container.color)

        _G.ZEN_SPEC_PLUGIN.config.features.browser_hide_underline = true
        item:onFocus()
        assert.are.equal(0, item._underline_container.color)
        item:onUnfocus()
        assert.are.equal(1, item._underline_container.color)
    end)
end)
