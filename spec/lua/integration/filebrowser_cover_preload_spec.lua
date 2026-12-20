-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- File browser covers: idle warming and next-page preload.
describe("filebrowser cover preloading", function()
    local ctx = require("fixtures/filebrowser_cover_preload")()

    it("idle-warms one deferred page file per tick without repainting", function()
        local FileChooser = require("ui/widget/filechooser")
        ZenSpec.applyFeature("modules/library/covers/cover_preload")
        local update_calls = 0
        ctx.update_items = function() update_calls = update_calls + 1 end
        local parent = { invisible = true }
        local menu = {
            _zen_needs_full_listing = true,
            perpage = 3,
            display_mode_type = "mosaic",
            show_parent = parent,
            cover_specs = { max_cover_w = 100, max_cover_h = 150, uniform = true },
        }
        local items = {
            { is_file = true, path = "/first.epub" },
            { attr = { mode = "directory" }, path = "/folder" },
            { is_file = true, path = "/second.epub" },
            { is_file = true, path = "/next-page.epub" },
        }

        local completed = 0
        local callback_page
        local callback_state
        local callback_measurement
        assert.is_true(FileChooser._zen_warm_cover_page(menu, items, 1,
            function(active_menu, page)
                completed = completed + 1
                callback_page = page
                callback_state = active_menu._zen_cover_page_warm_state
                callback_measurement = ctx.measurements[#ctx.measurements][1]
            end))
        assert.are.same({}, ctx.warmed)
        assert.are.equal(1, #ctx.scheduled)
        assert.are.equal(0.05, ctx.scheduled_delays[1])

        table.remove(ctx.scheduled, 1)()
        assert.are.same({ "/first.epub" }, ctx.warmed)
        assert.are.equal(1, #ctx.scheduled)
        assert.are.same({}, ctx.dirty)

        table.remove(ctx.scheduled, 1)()
        assert.are.same({ "/first.epub", "/second.epub" }, ctx.warmed)
        assert.are.equal(0, #ctx.scheduled)
        assert.are.equal(0, update_calls)
        assert.are.same({}, ctx.dirty)
        assert.are.equal(2, ctx.render_puts)
        assert.is_nil(menu._zen_cover_page_warm_state)
        assert.are.equal(1, completed)
        assert.are.equal(1, callback_page)
        assert.is_nil(callback_state)
        assert.are.equal("Cover page idle warm completed", callback_measurement)
        assert.are.equal("Cover page idle warm completed", ctx.measurements[#ctx.measurements][1])
        assert.are.equal(2, ctx.metric_value(ctx.measurements[#ctx.measurements], "cover_jobs="))
        assert.are.equal(2, ctx.metric_value(ctx.measurements[#ctx.measurements], "warmed="))
    end)

    it("finishes the initial page warm after yielding between CPU bursts", function()
        local FileChooser = require("ui/widget/filechooser")
        local BookInfoManager = require("bookinfomanager")
        ZenSpec.applyFeature("modules/library/covers/cover_preload")
        local advance = require("common/core/zen_logger").now
        local original_get_book_info = BookInfoManager.getBookInfo
        BookInfoManager.getBookInfo = function(self, path)
            for _tick_index = 1, 80 do advance() end
            return original_get_book_info(self, path)
        end
        local items = {}
        for index = 1, 4 do
            items[index] = { is_file = true, path = "/" .. index .. ".epub" }
        end
        local menu = {
            _zen_needs_full_listing = true,
            perpage = 4,
            display_mode_type = "mosaic",
            show_parent = { invisible = true },
            cover_specs = { max_cover_w = 100, max_cover_h = 150, uniform = true },
        }

        assert.is_true(FileChooser._zen_warm_cover_page(menu, items, 1))
        while #ctx.scheduled > 0 do table.remove(ctx.scheduled, 1)() end

        assert.are.same({ "/1.epub", "/2.epub", "/3.epub", "/4.epub" }, ctx.warmed)
        assert.is_nil(menu._zen_cover_page_warm_state)
        assert.are.equal("Cover page idle warm completed", ctx.measurements[#ctx.measurements][1])
        assert.is_true(ctx.metric_value(ctx.measurements[#ctx.measurements], "bursts=") > 1)
        local yielded = false
        for _i, delay in ipairs(ctx.scheduled_delays) do
            if delay == 0.25 then yielded = true; break end
        end
        assert.is_true(yielded)
    end)

    it("idle-warms a virtual folder cover with the visible page books", function()
        local FileChooser = require("ui/widget/filechooser")
        ctx.folder_cover_mode = "gallery"
        ZenSpec.applyFeature("modules/library/covers/cover_preload")
        local series = {
            text = "Saga",
            path = "/library/Saga",
            is_directory = true,
            is_series_group = true,
            series_items = {
                { is_file = true, path = "/saga-1.epub" },
                { is_file = true, path = "/saga-2.epub" },
            },
            attr = { mode = "directory" },
        }
        local menu = {
            _zen_needs_full_listing = true,
            perpage = 2,
            display_mode_type = "mosaic",
            show_parent = { invisible = true },
            cover_specs = { max_cover_w = 100, max_cover_h = 150, uniform = true },
        }

        assert.is_true(FileChooser._zen_warm_cover_page(menu, {
            { is_file = true, path = "/loose.epub" },
            series,
        }, 1))
        while #ctx.scheduled > 0 do table.remove(ctx.scheduled, 1)() end

        assert.are.same({ "/loose.epub" }, ctx.warmed)
        assert.are.same({
            "cover:/loose.epub", "gallery:/library/Saga",
        }, ctx.preload_order)
        assert.are.equal(1, #ctx.gallery_warms)
        assert.are.equal(series, ctx.gallery_warms[1].entry)
        assert.are.same(series.series_items, ctx.gallery_warms[1].options.entries)
        assert.are.same({}, ctx.dirty)
        assert.are.equal(2, ctx.metric_value(ctx.measurements[#ctx.measurements], "cover_jobs="))
        assert.are.equal(2, ctx.metric_value(ctx.measurements[#ctx.measurements], "warmed="))
    end)

    it("uses final physical and virtual folder bounds during idle rendering", function()
        local FileChooser = require("ui/widget/filechooser")
        ctx.folder_preview_entries["/physical"] = { "/physical/book.epub" }
        ZenSpec.applyFeature("modules/library/covers/cover_preload")
        local menu = {
            _zen_needs_full_listing = true,
            perpage = 2,
            display_mode_type = "mosaic",
            show_parent = { invisible = true },
            cover_specs = { max_cover_w = 275, max_cover_h = 413, uniform = true },
        }
        local items = {
            { path = "/physical", attr = { mode = "directory" } },
            {
                path = "/virtual",
                is_series_group = true,
                series_items = {
                    { is_file = true, path = "/virtual/book.epub" },
                },
            },
        }

        assert.is_true(FileChooser._zen_warm_cover_page(menu, items, 1))
        while #ctx.scheduled > 0 do table.remove(ctx.scheduled, 1)() end

        assert.are.same({
            { path = "/physical/book.epub", width = 275, height = 412 },
            { path = "/virtual/book.epub", width = 275, height = 412 },
        }, ctx.render_calls)
    end)

    it("derives deferred cover dimensions before the first tile exists", function()
        local FileChooser = require("ui/widget/filechooser")
        ZenSpec.applyFeature("modules/library/covers/cover_preload")
        local menu = {
            _zen_needs_full_listing = true,
            perpage = 1,
            item_width = 100,
            item_height = 150,
            display_mode_type = "mosaic",
            show_parent = { invisible = true },
        }

        assert.is_true(FileChooser._zen_warm_cover_page(menu, {
            { is_file = true, path = "/first.epub" },
        }, 1))
        table.remove(ctx.scheduled, 1)()

        assert.are.same({
            { path = "/first.epub", width = 96, height = 144 },
        }, ctx.render_calls)
        assert.are.same({}, ctx.dirty)
    end)

    it("cancels an idle page warm without letting a stale tick continue", function()
        local FileChooser = require("ui/widget/filechooser")
        ZenSpec.applyFeature("modules/library/covers/cover_preload")
        local menu = {
            _zen_needs_full_listing = true,
            perpage = 3,
            display_mode_type = "mosaic",
            show_parent = { invisible = true },
            cover_specs = { max_cover_w = 100, max_cover_h = 150 },
        }
        local items = {
            { is_file = true, path = "/one.epub" },
            { is_file = true, path = "/two.epub" },
            { is_file = true, path = "/three.epub" },
        }

        local completed = 0
        assert.is_true(FileChooser._zen_warm_cover_page(menu, items, 1, function()
            completed = completed + 1
        end))
        table.remove(ctx.scheduled, 1)()
        local stale_tick = ctx.scheduled[1]
        assert.are.same({ "/one.epub" }, ctx.warmed)
        assert.are.equal(0, completed)

        assert.is_true(FileChooser._zen_cancel_warm_cover_page(menu, "left_home"))
        assert.are.equal(0, #ctx.scheduled)
        stale_tick()

        assert.are.same({ "/one.epub" }, ctx.warmed)
        assert.are.same({}, ctx.dirty)
        assert.is_nil(menu._zen_cover_page_warm_state)
        assert.are.equal("Cover page idle warm cancelled", ctx.measurements[#ctx.measurements][1])
        assert.are.equal("left_home", ctx.metric_value(ctx.measurements[#ctx.measurements], "reason="))
    end)

    it("stops an idle page warm when its resource guard changes", function()
        local FileChooser = require("ui/widget/filechooser")
        ZenSpec.applyFeature("modules/library/covers/cover_preload")
        local menu = {
            _zen_needs_full_listing = true,
            perpage = 2,
            display_mode_type = "mosaic",
            show_parent = { invisible = true },
            cover_specs = { max_cover_w = 100, max_cover_h = 150 },
        }
        local items = {
            { is_file = true, path = "/one.epub" },
            { is_file = true, path = "/two.epub" },
        }

        assert.is_true(FileChooser._zen_warm_cover_page(menu, items, 1))
        ctx.memory_pressure = "low"
        table.remove(ctx.scheduled, 1)()

        assert.are.same({}, ctx.warmed)
        assert.are.same({}, ctx.dirty)
        assert.is_nil(menu._zen_cover_page_warm_state)
        assert.are.equal("memory_low", ctx.metric_value(ctx.measurements[#ctx.measurements], "reason="))

        ctx.memory_pressure = "normal"
        ctx.extracting = true
        assert.is_false(FileChooser._zen_warm_cover_page(menu, items, 1))
        ctx.extracting = false
        menu.show_parent.invisible = nil
        assert.is_false(FileChooser._zen_warm_cover_page(menu, items, 1))
        menu.show_parent.invisible = true
        ctx.device.screen_saver_mode = true
        assert.is_false(FileChooser._zen_warm_cover_page(menu, items, 1))
        assert.are.equal(0, #ctx.scheduled)
    end)

    it("caps a deferred page warm to twelve files", function()
        local FileChooser = require("ui/widget/filechooser")
        ZenSpec.applyFeature("modules/library/covers/cover_preload")
        local items = {}
        for index = 1, 15 do
            items[index] = { is_file = true, path = "/" .. index .. ".epub" }
        end
        local menu = {
            _zen_needs_full_listing = true,
            perpage = 15,
            display_mode_type = "mosaic",
            show_parent = { invisible = true },
            cover_specs = { max_cover_w = 100, max_cover_h = 150 },
        }

        assert.is_true(FileChooser._zen_warm_cover_page(menu, items, 1))
        while #ctx.scheduled > 0 do table.remove(ctx.scheduled, 1)() end

        assert.are.equal(12, #ctx.warmed)
        assert.are.equal(12, ctx.metric_value(ctx.measurements[#ctx.measurements], "cover_jobs="))
        assert.are.same({}, ctx.dirty)
    end)

    it("warms every stack folder's first member before extra members", function()
        local FileChooser = require("ui/widget/filechooser")
        ctx.folder_cover_mode = "stack"
        ZenSpec.applyFeature("modules/library/covers/cover_preload")
        local items = {}
        local expected_first = {}
        for folder_index = 1, 7 do
            local entries = {}
            for book_index = 1, 4 do
                entries[book_index] = "/folder-" .. folder_index
                    .. "/book-" .. book_index .. ".epub"
            end
            expected_first[folder_index] = entries[1]
            if folder_index == 4 then
                items[folder_index] = {
                    is_series_group = true,
                    series_items = entries,
                    path = "/series-4",
                }
            else
                local path = "/folder-" .. folder_index
                ctx.folder_preview_entries[path] = entries
                items[folder_index] = {
                    path = path,
                    attr = { mode = "directory" },
                }
            end
        end
        local menu = {
            _zen_needs_full_listing = true,
            perpage = 7,
            display_mode_type = "mosaic",
            show_parent = { invisible = true },
            cover_specs = { max_cover_w = 100, max_cover_h = 150, uniform = true },
        }

        assert.is_true(FileChooser._zen_warm_cover_page(menu, items, 1))
        while #ctx.scheduled > 0 do table.remove(ctx.scheduled, 1)() end

        assert.are.equal(12, #ctx.warmed)
        for index = 1, 7 do assert.are.equal(expected_first[index], ctx.warmed[index]) end
        assert.are.equal(7, #ctx.folder_preview_limits)
        for _i, limit in ipairs(ctx.folder_preview_limits) do assert.are.equal(4, limit) end
        for _i, call in ipairs(ctx.render_calls) do
            assert.are.equal(72, call.width)
            assert.are.equal(108, call.height)
        end
        assert.are.equal(12, ctx.metric_value(ctx.measurements[#ctx.measurements], "cover_jobs="))
    end)

    it("pre-renders non-uniform stack members at their fitted dimensions", function()
        local FileChooser = require("ui/widget/filechooser")
        ctx.folder_cover_mode = "stack"
        ctx.folder_preview_entries["/folder"] = {
            "/folder/first.epub", "/folder/second.epub",
        }
        ctx.book_infos["/folder/first.epub"] = { cover_w = 120, cover_h = 80 }
        ctx.book_infos["/folder/second.epub"] = { cover_w = 120, cover_h = 80 }
        ZenSpec.applyFeature("modules/library/covers/cover_preload")
        local menu = {
            _zen_needs_full_listing = true,
            perpage = 1,
            display_mode_type = "mosaic",
            show_parent = { invisible = true },
            cover_specs = { max_cover_w = 100, max_cover_h = 150, uniform = false },
        }

        assert.is_true(FileChooser._zen_warm_cover_page(menu, {
            { path = "/folder", attr = { mode = "directory" } },
        }, 1))
        while #ctx.scheduled > 0 do table.remove(ctx.scheduled, 1)() end

        assert.are.same({
            { path = "/folder/first.epub", width = 72, height = 48 },
            { path = "/folder/second.epub", width = 72, height = 48 },
        }, ctx.render_calls)
        assert.are.equal(2, ctx.metric_value(ctx.measurements[#ctx.measurements], "warmed="))
    end)

    it("warms only the next page and reports page and preload measurements", function()
        local CoverMenu = require("covermenu")
        ZenSpec.applyFeature("modules/library/covers/cover_preload")
        local menu = {
            item_table = {
                { is_file = true, path = "/current-1.epub" },
                { is_file = true, path = "/current-2.epub" },
                { is_file = true, path = "/next.epub" },
                { _zen_files = { "/group-1.epub", "/group-2.epub" } },
            },
            page = 1,
            page_num = 2,
            perpage = 2,
            display_mode_type = "mosaic",
            cover_specs = { max_cover_w = 100, max_cover_h = 150 },
        }

        menu._zen_cover_preload_direction = 1 -- preload follows page turns
        CoverMenu.updateItems(menu)
        assert.are.same({ 0.05, 0.35 }, ctx.scheduled_delays)
        local iterations = 0
        while #ctx.scheduled > 0 and iterations < 10 do
            iterations = iterations + 1
            local fn = table.remove(ctx.scheduled, 1)
            fn()
        end

        assert.are.equal(2, iterations)
        assert.are.same({ "/next.epub" }, ctx.status_warmed)
        assert.are.same({
            "/next.epub",
            "/group-1.epub",
        }, ctx.warmed)
        assert.are.same({
            "status:/next.epub",
            "cover:/next.epub",
            "cover:/group-1.epub",
        }, ctx.preload_order)
        assert.are.same({ 1 }, ctx.folder_preview_limits)
        assert.are.equal("Cover page updated", ctx.measurements[1][1])
        local status_preload = ctx.measurement_named("Cover status preload completed")
        local cover_preload = ctx.measurement_named("Cover preload completed")
        assert.are.equal(1, ctx.metric_value(status_preload, "status_jobs="))
        assert.are.equal(1, ctx.metric_value(status_preload, "warmed="))
        assert.are.equal("completed", ctx.metric_value(status_preload, "reason="))
        assert.are.equal(2, ctx.metric_value(cover_preload, "decoded_warmed="))
        assert.are.equal(2, ctx.metric_value(cover_preload, "final_render_warmed="))
        assert.are.equal(0, ctx.metric_value(cover_preload, "generated_warmed="))
        assert.are.equal(0, ctx.metric_value(cover_preload, "failed="))
        assert.are.same({
            { path = "/next.epub", width = 100, height = 150 },
            { path = "/group-1.epub", width = 100, height = 150 },
        }, ctx.render_calls)
    end)

    it("does not preload the next page after a plain folder open or refresh", function()
        local CoverMenu = require("covermenu")
        ZenSpec.applyFeature("modules/library/covers/cover_preload")
        local menu = {
            item_table = {
                { is_file = true, path = "/current.epub" },
                { is_file = true, path = "/next.epub" },
            },
            page = 1, page_num = 2, perpage = 1,
            display_mode_type = "mosaic",
            cover_specs = { max_cover_w = 100, max_cover_h = 150 },
        }

        CoverMenu.updateItems(menu)
        local iterations = 0
        while #ctx.scheduled > 0 and iterations < 10 do
            iterations = iterations + 1
            table.remove(ctx.scheduled, 1)()
        end

        assert.are.same({}, ctx.status_warmed)
        assert.are.same({}, ctx.warmed)
    end)

    it("interleaves cover work with a multi-tick adjacent status queue", function()
        local CoverMenu = require("covermenu")
        local items = {}
        local expected_status = {}
        for index = 1, 5 do
            items[#items + 1] = {
                is_file = true, path = "/current-" .. index .. ".epub",
            }
        end
        for index = 1, 5 do
            local path = "/next-" .. index .. ".epub"
            items[#items + 1] = { is_file = true, path = path }
            expected_status[index] = path
        end
        ZenSpec.applyFeature("modules/library/covers/cover_preload")
        local menu = {
            item_table = items,
            page = 1, page_num = 2, perpage = 5,
            display_mode_type = "mosaic",
            cover_specs = { max_cover_w = 100, max_cover_h = 150 },
        }

        menu._zen_cover_preload_direction = 1 -- preload follows page turns
        CoverMenu.updateItems(menu)
        table.remove(ctx.scheduled, 1)()
        assert.are.same({
            expected_status[1], expected_status[2],
            expected_status[3], expected_status[4],
        }, ctx.status_warmed)
        assert.are.same({}, ctx.warmed)

        table.remove(ctx.scheduled, 1)()
        assert.are.same({
            expected_status[1], expected_status[2],
            expected_status[3], expected_status[4],
        }, ctx.warmed)
        assert.are.same({
            "status:" .. expected_status[1],
            "status:" .. expected_status[2],
            "status:" .. expected_status[3],
            "status:" .. expected_status[4],
            "cover:" .. expected_status[1],
            "cover:" .. expected_status[2],
            "cover:" .. expected_status[3],
            "cover:" .. expected_status[4],
        }, ctx.preload_order)

        while #ctx.scheduled > 0 do table.remove(ctx.scheduled, 1)() end
        assert.are.same(expected_status, ctx.status_warmed)
        assert.are.same(expected_status, ctx.warmed)
        assert.are.equal("status:" .. expected_status[5], ctx.preload_order[9])
        assert.are.equal("cover:" .. expected_status[5], ctx.preload_order[10])
        assert.is_nil(menu._zen_cover_status_preload_fn)
        assert.is_nil(menu._zen_cover_preload_fn)
        assert.are.equal(5,
            ctx.metric_value(ctx.measurement_named("Cover status preload completed"), "warmed="))
        assert.are.equal(5,
            ctx.metric_value(ctx.measurement_named("Cover preload completed"), "warmed="))
    end)

    it("preloads one physical-folder candidate for single-cover mode", function()
        local CoverMenu = require("covermenu")
        ctx.folder_preview_entries["/folder"] = {
            "/folder/first.epub", "/folder/second.epub",
            "/folder/third.epub", "/folder/fourth.epub",
        }
        ZenSpec.applyFeature("modules/library/covers/cover_preload")
        local menu = {
            item_table = {
                { is_file = true, path = "/current.epub" },
                { path = "/folder", attr = { mode = "directory" } },
            },
            page = 1, page_num = 2, perpage = 1,
            display_mode_type = "mosaic",
            cover_specs = { max_cover_w = 100, max_cover_h = 150 },
        }

        menu._zen_cover_preload_direction = 1 -- preload follows page turns
        CoverMenu.updateItems(menu)
        while #ctx.scheduled > 0 do table.remove(ctx.scheduled, 1)() end

        assert.are.same({ "/folder/first.epub" }, ctx.warmed)
        assert.are.same({ 1 }, ctx.folder_preview_limits)
        assert.are.same({
            { path = "/folder/first.epub", width = 100, height = 150 },
        }, ctx.render_calls)
    end)

    it("preloads a one-cover gallery as one full-size child", function()
        local CoverMenu = require("covermenu")
        ctx.folder_cover_mode = "gallery"
        ctx.folder_preview_entries["/folder"] = { "/folder/only.epub" }
        ZenSpec.applyFeature("modules/library/covers/cover_preload")
        local menu = {
            item_table = {
                { is_file = true, path = "/current.epub" },
                { path = "/folder", attr = { mode = "directory" } },
            },
            page = 1, page_num = 2, perpage = 1,
            display_mode_type = "mosaic",
            cover_specs = { max_cover_w = 100, max_cover_h = 150 },
        }

        menu._zen_cover_preload_direction = 1 -- preload follows page turns
        CoverMenu.updateItems(menu)
        while #ctx.scheduled > 0 do table.remove(ctx.scheduled, 1)() end

        assert.are.same({ "/folder/only.epub" }, ctx.warmed)
        assert.are.same({ 4 }, ctx.folder_preview_limits)
        assert.are.equal(0, #ctx.gallery_warms)
        assert.are.same({
            { path = "/folder/only.epub", width = 100, height = 150 },
        }, ctx.render_calls)
        local measurement = ctx.measurement_named("Cover preload completed")
        assert.are.equal(1, ctx.metric_value(measurement, "final_render_warmed="))
        assert.are.equal(0, ctx.metric_value(measurement, "gallery_warmed="))
    end)

    it("skips automatic preload jobs for a physical folder with explicit covers", function()
        local CoverMenu = require("covermenu")
        ctx.folder_cover_mode = "gallery"
        ctx.folder_explicit_covers["/folder"] = true
        ctx.folder_preview_entries["/folder"] = {
            "/folder/first.epub", "/folder/second.epub",
            "/folder/third.epub", "/folder/fourth.epub",
        }
        ZenSpec.applyFeature("modules/library/covers/cover_preload")
        local menu = {
            item_table = {
                { is_file = true, path = "/current-1.epub" },
                { is_file = true, path = "/current-2.epub" },
                { path = "/folder", attr = { mode = "directory" } },
                { is_file = true, path = "/next.epub" },
            },
            page = 1, page_num = 2, perpage = 2,
            display_mode_type = "mosaic",
            cover_specs = { max_cover_w = 100, max_cover_h = 150 },
        }

        menu._zen_cover_preload_direction = 1 -- preload follows page turns
        CoverMenu.updateItems(menu)
        while #ctx.scheduled > 0 do table.remove(ctx.scheduled, 1)() end

        assert.are.same({ "/next.epub" }, ctx.warmed)
        assert.are.equal(0, #ctx.gallery_warms)
        assert.are.same({
            { path = "/next.epub", width = 100, height = 150 },
        }, ctx.render_calls)
        assert.are.same({ { path = "/folder", mode = "gallery" } },
            ctx.folder_cover_file_checks)
        assert.are.same({}, ctx.folder_preview_limits)
    end)

    it("rechecks a cached folder candidate after visible hydration can evict it", function()
        local CoverMenu = require("covermenu")
        local path = "/folder/first.epub"
        local key = ctx.render_key(path, 100, 150)
        ctx.folder_preview_entries["/folder"] = { path }
        ctx.render_entries[key] = true
        ctx.update_items = function(menu)
            menu._zen_cover_hydration_items = { {
                menu = menu,
                _zen_cover_hydration_kind = "folder",
                update = function(item)
                    ctx.render_entries[key] = nil
                    item._has_cover_image = true
                end,
            } }
        end
        ZenSpec.applyFeature("modules/library/covers/cover_preload")
        local menu = {
            item_table = {
                { is_file = true, path = "/current.epub" },
                { path = "/folder", attr = { mode = "directory" } },
            },
            page = 1, page_num = 2, perpage = 1,
            display_mode_type = "mosaic",
            cover_specs = { max_cover_w = 100, max_cover_h = 150 },
            show_parent = {},
        }

        menu._zen_cover_preload_direction = 1 -- preload follows page turns
        CoverMenu.updateItems(menu)
        while #ctx.scheduled > 0 do table.remove(ctx.scheduled, 1)() end

        assert.are.same({ path }, ctx.warmed)
        assert.is_true(ctx.render_entries[key])
        assert.are.equal(1, ctx.metric_value(
            ctx.measurement_named("Cover preload completed"), "final_render_warmed="))
    end)

    it("pre-renders one gallery bitmap instead of warming four child jobs", function()
        local CoverMenu = require("covermenu")
        ctx.folder_cover_mode = "gallery"
        ctx.folder_preview_entries["/folder"] = {
            "/folder/first.epub", "/folder/second.epub",
            "/folder/third.epub", "/folder/fourth.epub",
        }
        ZenSpec.applyFeature("modules/library/covers/cover_preload")
        local menu = {
            item_table = {
                { is_file = true, path = "/current.epub" },
                { path = "/folder", attr = { mode = "directory" } },
            },
            page = 1, page_num = 2, perpage = 1,
            display_mode_type = "mosaic",
            cover_specs = { max_cover_w = 100, max_cover_h = 150 },
        }

        menu._zen_cover_preload_direction = 1 -- preload follows page turns
        CoverMenu.updateItems(menu)
        while #ctx.scheduled > 0 do table.remove(ctx.scheduled, 1)() end

        assert.are.same({}, ctx.warmed)
        assert.are.same({ 4 }, ctx.folder_preview_limits)
        assert.are.same({}, ctx.render_calls)
        assert.are.equal(1, #ctx.gallery_warms)
        assert.are.equal(1, ctx.metric_value(ctx.measurements[#ctx.measurements], "cover_jobs="))
        assert.are.equal(1, ctx.metric_value(ctx.measurements[#ctx.measurements], "warmed="))
        assert.are.equal(1, ctx.metric_value(ctx.measurements[#ctx.measurements], "gallery_warmed="))
    end)

    it("status-prewarms adjacent files when every cover job is cached", function()
        local CoverMenu = require("covermenu")
        ctx.folder_cover_mode = "gallery"
        ctx.folder_preview_entries["/folder"] = {
            "/folder/first.epub", "/folder/second.epub",
        }
        ctx.book_infos["/placeholder.epub"] = {
            cover_fetched = true,
            has_cover = false,
            title = "Placeholder",
            authors = "Author",
        }
        ctx.render_entries[ctx.render_key("generated:/placeholder.epub", 100, 150)] = true
        ctx.gallery_cached["/folder"] = true
        ZenSpec.applyFeature("modules/library/covers/cover_preload")
        local menu = {
            item_table = {
                { is_file = true, path = "/current-1.epub" },
                { is_file = true, path = "/current-2.epub" },
                { is_file = true, path = "/placeholder.epub" },
                { path = "/folder", attr = { mode = "directory" } },
            },
            page = 1, page_num = 2, perpage = 2,
            display_mode_type = "mosaic",
            cover_specs = { max_cover_w = 100, max_cover_h = 150 },
        }

        menu._zen_cover_preload_direction = 1 -- preload follows page turns
        CoverMenu.updateItems(menu)

        assert.are.equal(1, #ctx.scheduled)
        assert.are.equal(0.05, ctx.scheduled_delays[1])
        assert.are.same({}, ctx.warmed)
        assert.are.equal(0, #ctx.gallery_warms)
        table.remove(ctx.scheduled, 1)()

        assert.are.same({ "/placeholder.epub" }, ctx.status_warmed)
        local cover_preload = ctx.measurement_named("Cover preload completed")
        local status_preload = ctx.measurement_named("Cover status preload completed")
        assert.are.equal(1, ctx.metric_value(cover_preload, "generated_cached="))
        assert.are.equal(1, ctx.metric_value(cover_preload, "gallery_cached="))
        assert.are.equal(2, ctx.metric_value(cover_preload, "already_cached="))
        assert.are.equal(1, ctx.metric_value(status_preload, "warmed="))
    end)

    it("cancels stale adjacent status and cover queues on the next page update", function()
        local CoverMenu = require("covermenu")
        ZenSpec.applyFeature("modules/library/covers/cover_preload")
        local menu = {
            item_table = {
                { is_file = true, path = "/current.epub" },
                { is_file = true, path = "/stale.epub" },
                { is_file = true, path = "/latest.epub" },
            },
            page = 1, page_num = 3, perpage = 1,
            display_mode_type = "mosaic",
            cover_specs = { max_cover_w = 100, max_cover_h = 150 },
        }

        menu._zen_cover_preload_direction = 1 -- preload follows page turns
        CoverMenu.updateItems(menu)
        local stale_status_tick = ctx.scheduled[1]
        local stale_cover_tick = ctx.scheduled[2]
        menu.page = 2
        menu._zen_cover_preload_direction = 1 -- preload follows page turns
        CoverMenu.updateItems(menu)
        stale_status_tick()
        stale_cover_tick()
        assert.are.same({}, ctx.status_warmed)
        assert.are.same({}, ctx.warmed)

        while #ctx.scheduled > 0 do table.remove(ctx.scheduled, 1)() end
        assert.are.same({ "/latest.epub" }, ctx.status_warmed)
        assert.are.same({ "/latest.epub" }, ctx.warmed)
        assert.is_nil(menu._zen_cover_status_preload_state)
        assert.is_nil(menu._zen_cover_status_preload_fn)
        assert.is_nil(menu._zen_cover_status_preload_jobs)
        assert.is_nil(menu._zen_cover_preload_fn)
        assert.is_nil(menu._zen_cover_preload_jobs)
    end)

    it("warms ordinary page covers before prioritizing gallery composites", function()
        local CoverMenu = require("covermenu")
        ctx.folder_cover_mode = "gallery"
        ctx.folder_preview_entries["/folder"] = {
            "/folder/first.epub", "/folder/second.epub",
        }
        ZenSpec.applyFeature("modules/library/covers/cover_preload")
        local menu = {
            item_table = {
                { is_file = true, path = "/current-1.epub" },
                { is_file = true, path = "/current-2.epub" },
                { path = "/folder", attr = { mode = "directory" } },
                { is_file = true, path = "/next.epub" },
            },
            page = 1, page_num = 2, perpage = 2,
            display_mode_type = "mosaic",
            cover_specs = { max_cover_w = 100, max_cover_h = 150 },
        }

        menu._zen_cover_preload_direction = 1 -- preload follows page turns
        CoverMenu.updateItems(menu)
        while #ctx.scheduled > 0 do table.remove(ctx.scheduled, 1)() end

        assert.are.same({
            "status:/next.epub", "cover:/next.epub", "gallery:/folder",
        }, ctx.preload_order)
    end)

    it("delegates generated gallery covers to the composite warmer", function()
        local CoverMenu = require("covermenu")
        ctx.folder_cover_mode = "gallery"
        ctx.folder_preview_entries["/folder"] = {
            "/folder/first.epub", "/folder/second.epub",
            "/folder/third.epub", "/folder/fourth.epub",
        }
        for _i, path in ipairs(ctx.folder_preview_entries["/folder"]) do
            ctx.book_infos[path] = { has_cover = false, title = path, authors = "Author" }
        end
        ZenSpec.applyFeature("modules/library/covers/cover_preload")
        local menu = {
            item_table = {
                { is_file = true, path = "/current.epub" },
                { path = "/folder", attr = { mode = "directory" } },
            },
            page = 1, page_num = 2, perpage = 1,
            display_mode_type = "mosaic",
            cover_specs = { max_cover_w = 100, max_cover_h = 150 },
        }

        menu._zen_cover_preload_direction = 1 -- preload follows page turns
        CoverMenu.updateItems(menu)
        while #ctx.scheduled > 0 do table.remove(ctx.scheduled, 1)() end

        assert.are.same({}, ctx.generated)
        assert.are.equal(0, ctx.metric_value(ctx.measurements[#ctx.measurements], "generated_warmed="))
        assert.are.equal(1, ctx.metric_value(ctx.measurements[#ctx.measurements], "gallery_warmed="))
        assert.are.equal(0, ctx.metric_value(ctx.measurements[#ctx.measurements], "failed="))
    end)

    it("preloads every cover source required by a gallery page", function()
        local CoverMenu = require("covermenu")
        ctx.folder_cover_mode = "gallery"
        local items = {}
        for index = 1, 7 do
            items[#items + 1] = { is_file = true, path = "/current-" .. index .. ".epub" }
        end
        for folder_index = 1, 7 do
            local path = "/folder-" .. folder_index
            local entries = {}
            for cover_index = 1, 4 do
                entries[cover_index] = path .. "/book-" .. cover_index .. ".epub"
            end
            ctx.folder_preview_entries[path] = entries
            items[#items + 1] = { path = path, attr = { mode = "directory" } }
        end
        ZenSpec.applyFeature("modules/library/covers/cover_preload")
        local menu = {
            item_table = items,
            page = 1, page_num = 2, perpage = 7,
            display_mode_type = "mosaic",
            cover_specs = { max_cover_w = 100, max_cover_h = 150 },
        }

        menu._zen_cover_preload_direction = 1 -- preload follows page turns
        CoverMenu.updateItems(menu)
        while #ctx.scheduled > 0 do table.remove(ctx.scheduled, 1)() end

        assert.are.equal(0, #ctx.warmed)
        assert.are.equal(7, #ctx.folder_preview_limits)
        for _i, limit in ipairs(ctx.folder_preview_limits) do
            assert.are.equal(4, limit)
        end
        assert.are.equal(7, #ctx.gallery_warms)
        assert.are.equal(7, ctx.metric_value(ctx.measurements[#ctx.measurements], "cover_jobs="))
    end)

    it("does not warm covers while available memory is low", function()
        local CoverMenu = require("covermenu")
        ctx.memory_pressure = "low"
        ZenSpec.applyFeature("modules/library/covers/cover_preload")
        local menu = {
            item_table = {
                { is_file = true, path = "/current.epub" },
                { is_file = true, path = "/next.epub" },
            },
            page = 1,
            page_num = 2,
            perpage = 1,
            display_mode_type = "mosaic",
            cover_specs = { max_cover_w = 100, max_cover_h = 150 },
        }

        menu._zen_cover_preload_direction = 1 -- preload follows page turns
        CoverMenu.updateItems(menu)

        assert.are.equal(0, #ctx.scheduled)
        assert.are.same({}, ctx.warmed)
        assert.are.same({}, ctx.status_warmed)
        local status_preload = ctx.measurement_named("Cover status preload skipped")
        local cover_preload = ctx.measurement_named("Cover preload skipped")
        assert.are.equal("memory_low", ctx.metric_value(status_preload, "reason="))
        assert.are.equal("reason=memory_low", cover_preload[3])
    end)

    it("turns adjacent real and generated covers into final-render hits", function()
        local CoverMenu = require("covermenu")
        local RenderCache = require("common/data/cover_render_cache")
        local CoverUtils = require("common/books/cover_utils")
        local BookInfoManager = require("bookinfomanager")
        local function set_zen_specs(active_menu)
            active_menu._zen_file_cover_specs = {
                max_cover_w = 93,
                max_cover_h = 137,
                uniform = true,
            }
        end
        ctx.update_items = set_zen_specs
        ctx.book_infos["/placeholder.epub"] = {
            has_cover = false,
            title = "Placeholder",
            authors = "Author",
        }
        ZenSpec.applyFeature("modules/library/covers/cover_preload")
        local menu = {
            item_table = {
                { is_file = true, path = "/current-1.epub" },
                { is_file = true, path = "/current-2.epub" },
                { is_file = true, path = "/real.epub" },
                { is_file = true, path = "/placeholder.epub" },
            },
            page = 1,
            page_num = 2,
            perpage = 2,
            display_mode_type = "mosaic",
            cover_specs = { max_cover_w = 93, max_cover_h = 137 },
        }

        menu._zen_cover_preload_direction = 1 -- preload follows page turns
        CoverMenu.updateItems(menu)
        while #ctx.scheduled > 0 do table.remove(ctx.scheduled, 1)() end

        local preload = ctx.measurement_named("Cover preload completed")
        assert.are.equal(1, ctx.metric_value(preload, "final_render_warmed="))
        assert.are.equal(1, ctx.metric_value(preload, "generated_warmed="))
        assert.are.same({
            {
                path = "/placeholder.epub", width = 93, height = 137,
                cached_width = 91, cached_height = 137,
            },
        }, ctx.generated)
        local scalings_after_preload = ctx.render_scalings

        ctx.update_items = function(active_menu)
            set_zen_specs(active_menu)
            if active_menu.page ~= 2 then return end
            local real = BookInfoManager:getBookInfo("/real.epub", true)
            local real_cover = RenderCache:render(
                "/real.epub", real.cover_bb,
                CoverUtils.calcDims(
                    active_menu._zen_file_cover_specs.max_cover_w,
                    active_menu._zen_file_cover_specs.max_cover_h
                )
            )
            real_cover:free()
            local placeholder = CoverUtils.genCover(
                "/placeholder.epub",
                active_menu.cover_specs.max_cover_w,
                active_menu.cover_specs.max_cover_h
            )
            placeholder:free()
        end
        menu.page = 2
        menu._zen_cover_preload_direction = 1 -- preload follows page turns
        CoverMenu.updateItems(menu)

        local page_update = ctx.last_measurement_named("Cover page updated")
        assert.are.equal("Cover page updated", page_update[1])
        assert.are.equal(2, ctx.metric_value(page_update, "render_cache_hits="))
        assert.are.equal(0, ctx.metric_value(page_update, "render_cache_misses="))
        assert.are.equal(scalings_after_preload, ctx.render_scalings)
    end)

    it("uses exact Zen book dimensions and warms one page ahead", function()
        local CoverMenu = require("covermenu")
        ctx.update_items = function(menu)
            menu._zen_file_cover_specs = {
                max_cover_w = 93,
                max_cover_h = 137,
                uniform = true,
            }
            -- A folder tile built later may overwrite CoverBrowser's shared specs.
            menu.cover_specs = { max_cover_w = 100, max_cover_h = 150 }
        end
        ZenSpec.applyFeature("modules/library/covers/cover_preload")
        local menu = {
            item_table = {
                { is_file = true, path = "/current.epub" },
                { is_file = true, path = "/next.epub" },
                { is_file = true, path = "/after-next.epub" },
            },
            page = 1,
            page_num = 3,
            perpage = 1,
            display_mode_type = "mosaic",
            cover_specs = { max_cover_w = 100, max_cover_h = 150 },
        }

        menu._zen_cover_preload_direction = 1 -- preload follows page turns
        CoverMenu.updateItems(menu)
        while #ctx.scheduled > 0 do table.remove(ctx.scheduled, 1)() end

        assert.are.same({ "/next.epub" }, ctx.warmed)
        assert.are.same({
            { path = "/next.epub", width = 91, height = 137 },
        }, ctx.render_calls)
        local preload = ctx.measurement_named("Cover preload completed")
        assert.are.equal(1, ctx.metric_value(preload, "lookahead_pages="))
    end)

    it("warms non-uniform real covers at their natural aspect ratio", function()
        local CoverMenu = require("covermenu")
        ctx.update_items = function(menu)
            menu._zen_file_cover_specs = {
                max_cover_w = 100,
                max_cover_h = 150,
                uniform = false,
            }
        end
        ctx.book_infos["/landscape.epub"] = { cover_w = 120, cover_h = 80 }
        ZenSpec.applyFeature("modules/library/covers/cover_preload")
        local menu = {
            item_table = {
                { is_file = true, path = "/current.epub" },
                { is_file = true, path = "/landscape.epub" },
            },
            page = 1,
            page_num = 2,
            perpage = 1,
            display_mode_type = "mosaic",
            cover_specs = { max_cover_w = 100, max_cover_h = 150 },
        }

        menu._zen_cover_preload_direction = 1 -- preload follows page turns
        CoverMenu.updateItems(menu)
        while #ctx.scheduled > 0 do table.remove(ctx.scheduled, 1)() end

        assert.are.same({
            { path = "/landscape.epub", width = 100, height = 67 },
        }, ctx.render_calls)
    end)

    it("matches generated-cover cache dimensions in uniform and non-uniform layouts", function()
        local CoverMenu = require("covermenu")
        local CoverUtils = require("common/books/cover_utils")
        ZenSpec.applyFeature("modules/library/covers/cover_preload")
        local cases = {
            {
                path = "/uniform-placeholder.epub",
                width = 90,
                height = 135,
                cached_width = 90,
                cached_height = 135,
            },
            {
                path = "/nonuniform-placeholder.epub",
                width = 120,
                height = 137,
                cached_width = 91,
                cached_height = 137,
            },
        }

        for case_index = 1, #cases do
            local case = cases[case_index]
            ctx.book_infos[case.path] = { has_cover = false, title = "Title", authors = "Author" }
            local menu = {
                item_table = {
                    { is_file = true, path = "/current-" .. case_index .. ".epub" },
                    { is_file = true, path = case.path },
                },
                page = 1,
                page_num = 2,
                perpage = 1,
                display_mode_type = "mosaic",
                cover_specs = { max_cover_w = case.width, max_cover_h = case.height },
            }

            menu._zen_cover_preload_direction = 1 -- preload follows page turns
            CoverMenu.updateItems(menu)
            while #ctx.scheduled > 0 do table.remove(ctx.scheduled, 1)() end

            local warmed_cover = ctx.generated[#ctx.generated]
            assert.are.equal(case.width, warmed_cover.width)
            assert.are.equal(case.height, warmed_cover.height)
            assert.are.equal(case.cached_width, warmed_cover.cached_width)
            assert.are.equal(case.cached_height, warmed_cover.cached_height)
            local hits_before = ctx.render_hits
            local cover = CoverUtils.genCover(case.path, case.width, case.height)
            cover:free()
            assert.are.equal(hits_before + 1, ctx.render_hits)
        end
    end)

    it("reports cached decode and final-render outcomes independently", function()
        local CoverMenu = require("covermenu")
        local RenderCache = require("common/data/cover_render_cache")
        ctx.decoded["/next.epub"] = true
        RenderCache:put("/next.epub", 100, 150, ctx.bitmap("/next.epub"))
        ZenSpec.applyFeature("modules/library/covers/cover_preload")
        local menu = {
            item_table = {
                { is_file = true, path = "/current.epub" },
                { is_file = true, path = "/next.epub" },
            },
            page = 1,
            page_num = 2,
            perpage = 1,
            display_mode_type = "mosaic",
            cover_specs = { max_cover_w = 100, max_cover_h = 150 },
        }

        menu._zen_cover_preload_direction = 1 -- preload follows page turns
        CoverMenu.updateItems(menu)
        while #ctx.scheduled > 0 do table.remove(ctx.scheduled, 1)() end

        assert.are.equal(0, ctx.metric_value(ctx.measurements[2], "decoded_cached="))
        assert.are.equal(1, ctx.metric_value(ctx.measurements[2], "final_render_cached="))
        assert.are.equal(0, ctx.metric_value(ctx.measurements[2], "final_render_warmed="))
    end)
end)
