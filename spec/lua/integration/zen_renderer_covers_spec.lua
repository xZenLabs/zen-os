-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Zen renderer: cover sources, hydration and extraction.
describe("Zen renderer", function()
    local ctx = require("fixtures/zen_renderer")()

    it("uses an exact shared real cover without requesting the decoded blob", function()
        ctx.render_exact = true
        ctx.fresh_metadata = {
            title = "Cached",
            cover_fetched = "Y",
            has_cover = "Y",
            cover_w = 600,
            cover_h = 900,
        }
        ZenSpec.applyFeature("modules/library/zen_renderer")
        local menu = {
            name = "filemanager",
            item_table = { { title = "Cached", is_file = true, path = "/cached.epub" } },
            item_group = {}, layout = {}, items_to_update = {}, page = 1,
            perpage = 1, nb_cols = 2, item_margin = 1, item_width = 100,
            item_height = 150, item_dimen = { copy = function() return {} end },
            inner_dimen = { w = 110 }, _do_cover_images = true,
        }

        ctx.MosaicMenu._updateItemsBuildUI(menu)

        assert.are.same({}, ctx.book_info_requests)
        assert.is_true(ctx.cover_books[1].has_real_cover)
        assert.is_nil(ctx.cover_books[1].cover_bb)
    end)

    it("uses a larger Home render without deferring Library hydration", function()
        ctx.render_reusable = true
        ctx.fresh_metadata = {
            title = "Cached",
            cover_fetched = "Y",
            has_cover = "Y",
            cover_w = 600,
            cover_h = 900,
        }
        ZenSpec.applyFeature("modules/library/zen_renderer")
        local menu = {
            name = "filemanager",
            item_table = { { title = "Cached", is_file = true, path = "/cached.epub" } },
            item_group = {}, layout = {}, items_to_update = {}, page = 1,
            perpage = 1, nb_cols = 2, item_margin = 1, item_width = 100,
            item_height = 150, item_dimen = { copy = function() return {} end },
            inner_dimen = { w = 110 }, _do_cover_images = true,
        }

        ctx.MosaicMenu._updateItemsBuildUI(menu)

        assert.are.same({}, ctx.book_info_requests)
        assert.is_true(ctx.cover_books[1].has_real_cover)
        assert.is_false(ctx.cover_books[1].is_cover_pending)
        assert.are.equal(0, #(menu._zen_cover_hydration_items or {}))
    end)

    it("uses fresh no-cover metadata without repeating a full book-info read", function()
        ctx.fresh_metadata = {
            title = "Placeholder",
            authors = "Author",
            cover_fetched = "Y",
            has_cover = false,
        }
        ZenSpec.applyFeature("modules/library/zen_renderer")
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

        ctx.MosaicMenu._updateItemsBuildUI(menu)

        assert.are.same({}, ctx.book_info_requests)
        assert.are.equal(ctx.fresh_metadata, ctx.cover_books[1].bookinfo)
        assert.is_false(ctx.cover_books[1].has_real_cover)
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
        ZenSpec.replace("common/books/book_status", {
            getFileStatusData = function()
                status_reads = status_reads + 1
                return { effective_status = "new", sidecar_checked = true }
            end,
        })
        ZenSpec.unload("modules/library/zen_renderer")
        ZenSpec.applyFeature("modules/library/zen_renderer")
        local menu = {
            name = "filemanager",
            item_table = { { title = "Deferred", is_file = true, path = "/deferred.epub" } },
            item_group = {}, layout = {}, items_to_update = {}, page = 1,
            perpage = 1, nb_cols = 2, item_margin = 1, item_width = 100,
            item_height = 150, item_dimen = { copy = function() return {} end },
            inner_dimen = { w = 110 }, _do_cover_images = true,
        }

        ctx.MosaicMenu._updateItemsBuildUI(menu)
        local item = menu.layout[1][1]

        assert.are.same({ false }, cover_reads)
        assert.are.equal(0, #menu.items_to_update)
        assert.are.equal(1, #menu._zen_cover_hydration_items)
        assert.is_true(ctx.cover_books[1].is_cover_pending)
        assert.are.equal(1, status_reads)

        ctx.fresh_metadata = metadata
        item._zen_cover_hydration_queued = nil
        item._zen_cover_hydrating = true
        item._underline_container[1].free = function() end
        item:update()
        item._zen_cover_hydrating = nil

        assert.are.same({ false, true }, cover_reads)
        assert.is_true(item._has_cover_image)
        assert.is_false(ctx.cover_books[#ctx.cover_books].is_cover_pending)
        assert.are.equal(1, status_reads)
    end)

    it("uses cached-only folder previews during the initial page pass", function()
        ZenSpec.applyFeature("modules/library/zen_renderer")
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

        ctx.MosaicMenu._updateItemsBuildUI(menu)
        local item = menu.layout[1][1]

        assert.is_true(ctx.folder_requests[1].options.load_covers)
        assert.is_true(ctx.folder_requests[1].options.cached_only)
        assert.is_nil(ctx.folder_requests[1].options.load_descriptor)
        assert.is_true(item._has_cover_image)
        assert.are.equal(0, #(menu._zen_cover_hydration_items or {}))
    end)

    it("queues a cold folder and loads it only during folder hydration", function()
        ZenSpec.applyFeature("modules/library/zen_renderer")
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

        ctx.MosaicMenu._updateItemsBuildUI(menu)
        local item = menu.layout[1][1]

        assert.is_false(item._has_cover_image)
        assert.are.equal(1, #menu._zen_cover_hydration_items)
        assert.are.equal("folder", item._zen_cover_hydration_kind)
        assert.is_true(ctx.folder_requests[1].options.cached_only)

        item._zen_cover_hydration_queued = nil
        item._zen_cover_hydration_kind = nil
        item._zen_folder_hydrating = true
        item._underline_container[1].free = function() end
        item:update()
        item._zen_folder_hydrating = nil

        assert.is_false(ctx.folder_requests[2].options.cached_only)
        assert.is_true(item._has_cover_image)
    end)

    it("keeps folder previews in the initial pass after preloading", function()
        ZenSpec.applyFeature("modules/library/zen_renderer")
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

        ctx.MosaicMenu._updateItemsBuildUI(menu)
        local item = menu.layout[1][1]

        assert.is_true(ctx.folder_requests[1].options.load_covers)
        assert.is_true(item._has_cover_image)
        assert.are.equal(0, #(menu._zen_cover_hydration_items or {}))
    end)

    it("uses non-uniform sizing for group previews when configured", function()
        _G.ZEN_SPEC_PLUGIN.config.features.browser_cover_mosaic_uniform = false
        ctx.calc_dimensions = function() return 64, 96 end
        ZenSpec.applyFeature("modules/library/zen_renderer")
        local menu = {
            name = "authors",
            item_table = { { title = "Author", _zen_files = { "/book.epub" } } },
            item_group = {}, layout = {}, items_to_update = {}, page = 1,
            perpage = 1, nb_cols = 2, item_margin = 1, item_width = 100,
            item_height = 150, item_dimen = { copy = function() return {} end },
            inner_dimen = { w = 110 }, _do_cover_images = true,
        }

        ctx.MosaicMenu._updateItemsBuildUI(menu)

        assert.is_false(ctx.folder_requests[1].options.uniform)
        assert.is_false(ctx.folder_requests[1].options.cover_specs.uniform)
        assert.are.equal(96, ctx.folder_requests[1].options.cover_specs.max_cover_w)
        assert.are.equal(146, ctx.folder_requests[1].options.cover_specs.max_cover_h)
    end)

    it("reuses a fitted non-uniform book render and measures the tile build", function()
        _G.ZEN_SPEC_PLUGIN.config.features.browser_cover_mosaic_uniform = false
        _G.ZEN_SPEC_PLUGIN.config.browser_page_count = { show_page_count = true }
        local fitted
        package.loaded["common/books/cover_utils"].fitDims = function(max_w, max_h, source_w, source_h)
            fitted = { max_w, max_h, source_w, source_h }
            return 60, 90
        end
        ctx.render_reusable = true
        ctx.fresh_metadata = {
            title = "Fitted", pages = 80, cover_fetched = "Y", has_cover = "Y", cover_w = 400, cover_h = 600,
        }
        ZenSpec.applyFeature("modules/library/zen_renderer")
        local measure = {}
        local menu = {
            name = "filemanager",
            item_table = { { title = "Fitted", is_file = true, path = "/fitted.epub" } },
            item_group = {}, layout = {}, items_to_update = {}, page = 1,
            perpage = 1, nb_cols = 2, item_margin = 1, item_width = 100,
            item_height = 150, item_dimen = { copy = function() return {} end },
            inner_dimen = { w = 110 }, _do_cover_images = true, _zen_cover_build_measure = measure,
        }

        ctx.MosaicMenu._updateItemsBuildUI(menu)

        assert.are.same({ 400, 600 }, { fitted[3], fitted[4] })
        assert.are.same({}, ctx.book_info_requests)
        assert.is_true(ctx.cover_books[1].has_real_cover)
        assert.is_true(menu.layout[1][1]._has_cover_image)
        assert.are.equal("80 p.", menu.layout[1][1]._zen_page_label)
        for _i, key in ipairs({ "metadata_ms", "status_ms", "cover_widget_ms" }) do
            assert.is_number(measure[key])
        end
        assert.are.equal(0, measure.stable_page_sidecar_opens)
        assert.are.equal(0, measure.stable_page_booklist_reads)
        assert.is_nil(measure.pending_fallback_ms)
    end)

    it("supplies the rendered book cover before opening a Zen mosaic tile", function()
        ZenSpec.applyFeature("modules/library/zen_renderer")
        local captured_cover
        local selected_entry
        ctx.State.set_opening_banner_cover = function(cover)
            captured_cover = cover
        end
        local cover = { dimen = { x = 20, y = 30, w = 80, h = 120 } }
        local entry = { path = "/book.epub" }
        local item = setmetatable({
            _zen_cover_frame = cover,
            _zen_is_book = true,
            entry = entry,
            menu = { onMenuSelect = function(_, selected) selected_entry = selected end },
        }, { __index = ctx.MosaicMenu._zen_mosaic_item_class })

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
        ZenSpec.applyFeature("modules/library/zen_renderer")
        local captured_cover
        ctx.State.set_opening_banner_cover = function(cover)
            captured_cover = cover
        end
        local cover = { dimen = { x = 20, y = 30, w = 80, h = 120 } }
        local entry = { path = "/book.epub" }
        local item = setmetatable({
            _zen_cover_frame = cover,
            _zen_is_book = true,
            entry = entry,
            menu = { onMenuSelect = function() end },
        }, { __index = ctx.MosaicMenu._zen_mosaic_item_class })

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
        _G.ZEN_SPEC_PLUGIN.config.browser_page_count = { show_page_count = true }
        ZenSpec.unload("modules/library/zen_renderer")
        ZenSpec.applyFeature("modules/library/zen_renderer")

        local function build()
            local menu = {
                item_table = { { title = "Book", is_file = true, path = "/book.epub" } },
                item_group = {}, layout = {}, items_to_update = {}, page = 1,
                perpage = 1, nb_cols = 2, item_margin = 1, item_width = 100,
                item_height = 150, item_dimen = { copy = function() return {} end },
                inner_dimen = { w = 110 }, _do_cover_images = true,
            }
            ctx.MosaicMenu._updateItemsBuildUI(menu)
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
        ctx.render_reusable = true
        ctx.fresh_metadata = {
            title = "Book", cover_fetched = "Y", has_cover = "Y",
            cover_w = 600, cover_h = 900,
        }
        ZenSpec.replace("apps/filemanager/filemanager", {
            instance = { selected_files = { ["/book.epub"] = true } },
        })
        ZenSpec.applyFeature("modules/library/zen_renderer")
        local menu = {
            name = "filemanager",
            item_table = { { title = "Book", is_file = true, path = "/book.epub", dim = true } },
            item_group = {}, layout = {}, items_to_update = {}, page = 1,
            perpage = 1, nb_cols = 2, item_margin = 1, item_width = 100,
            item_height = 150, item_dimen = { copy = function() return {} end },
            inner_dimen = { w = 110 }, _do_cover_images = true,
        }

        ctx.MosaicMenu._updateItemsBuildUI(menu)

        local item = menu.layout[1][1]
        assert.is_nil(item._zen_cover_frame.dim)
        assert.is_false(item.file_deleted)
        assert.is_true(ctx.cover_books[1].has_real_cover)
        _G.ZEN_SPEC_PLUGIN.config.features.browser_cover_rounded_corners = true
        local outline
        item:paintTo({
            paintRect = function() end,
            paintBorder = function(_bb, ...) outline = { ... } end,
        }, 0, 0)
        assert.are.same({ 0, 0, 100, 150, 3, 0, 8 }, outline)
        _G.ZEN_SPEC_PLUGIN.config.features.browser_cover_rounded_corners = false
        item:paintTo({
            paintRect = function() end,
            paintBorder = function(_bb, ...) outline = { ... } end,
        }, 0, 0)
        assert.are.same({ 0, 0, 100, 150, 3, 0, 0 }, outline)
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
        _G.ZEN_SPEC_PLUGIN.config.browser_cover_badges = {
            show_mosaic_progress = true,
            show_favorite_badge = true,
        }
        _G.ZEN_SPEC_PLUGIN.config.browser_page_count = { show_page_count = true }
        _G.ZEN_SPEC_PLUGIN.config.browser_series_badge = { show_series_badge = true }
        local config_manager, tbr_index = package.loaded["config/manager"], package.loaded["common/books/tbr_index"]
        finally(function()
            package.loaded["config/manager"], package.loaded["common/books/tbr_index"] = config_manager, tbr_index
        end)
        ZenSpec.replace("config/manager", { get = function() return {} end })
        ZenSpec.replace("common/books/tbr_index", { isExplicit = function() return false end })
        ZenSpec.unload("common/books/book_status")
        ZenSpec.unload("common/core/utils")
        ZenSpec.unload("common/ui/icons/icon_utils")
        ZenSpec.unload("common/ui/badges")
        ZenSpec.unload("modules/library/zen_renderer")
        ZenSpec.applyFeature("modules/library/zen_renderer")
        local menu = {
            item_table = { { title = "Book", is_file = true, path = "/book.epub" } },
            item_group = {}, layout = {}, items_to_update = {}, page = 1,
            perpage = 1, nb_cols = 2, item_margin = 1, item_width = 100,
            item_height = 150, item_dimen = { copy = function() return {} end },
            inner_dimen = { w = 110 }, _do_cover_images = true,
        }
        ctx.MosaicMenu._updateItemsBuildUI(menu)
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
end)
