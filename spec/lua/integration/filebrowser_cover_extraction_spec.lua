-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- File browser covers: extraction polling and covers fetched from a source.
describe("filebrowser cover preloading", function()
    local ctx = require("fixtures/filebrowser_cover_preload")()

    it("polls a visible extraction before CoverMenu's one-second interval", function()
        local Geom = require("ui/geometry")
        ctx.update_items = function(menu)
            menu.items_to_update = { {
                filepath = "/next.epub",
                dimen = Geom:new{ x = 10, y = 20, w = 90, h = 120 },
            } }
            menu.items_update_action = function()
                require("ui/uimanager"):setDirty(menu.show_parent, "fast")
                table.remove(menu.items_to_update, 1)
            end
        end
        local CoverMenu = require("covermenu")
        ZenSpec.applyFeature("modules/library/covers/cover_preload")
        local menu = {
            item_table = { { is_file = true, path = "/current.epub" } },
            page = 1,
            page_num = 1,
            perpage = 1,
            display_mode_type = "mosaic",
            show_parent = {},
            cover_specs = { max_cover_w = 100, max_cover_h = 150 },
        }

        CoverMenu.updateItems(menu)
        table.remove(ctx.scheduled, 1)()

        assert.are.equal(0, #menu.items_to_update)
        assert.are.equal("Cover extraction poll", ctx.measurements[2][1])
        assert.are.equal("ui", ctx.dirty[1].mode)
    end)

    it("keeps polling the current page briefly after extraction stops", function()
        local polls = 0
        ctx.update_items = function(menu)
            menu.items_to_update = { { filepath = "/next.epub" } }
            menu.items_update_action = function()
                polls = polls + 1
                if polls == 2 then table.remove(menu.items_to_update, 1) end
            end
        end
        local CoverMenu = require("covermenu")
        ZenSpec.applyFeature("modules/library/covers/cover_preload")
        local menu = {
            item_table = { { is_file = true, path = "/current.epub" } },
            page = 1,
            page_num = 1,
            perpage = 1,
            display_mode_type = "mosaic",
            show_parent = {},
            cover_specs = { max_cover_w = 100, max_cover_h = 150 },
        }

        CoverMenu.updateItems(menu)
        table.remove(ctx.scheduled, 1)()

        assert.are.equal(1, polls)
        assert.are.equal(1, #menu.items_to_update)
        assert.are.equal(menu.items_update_action, menu._zen_cover_poll_action)
        assert.are.equal(1, #ctx.scheduled)

        table.remove(ctx.scheduled, 1)()

        assert.are.equal(2, polls)
        assert.are.equal(0, #menu.items_to_update)
        assert.is_nil(menu._zen_cover_poll_action)
    end)

    it("backs off the extraction poll to one second after the first polls", function()
        ctx.update_items = function(menu)
            menu.items_to_update = { { filepath = "/next.epub" } }
            menu.items_update_action = function() end
        end
        local BookInfoManager = require("bookinfomanager")
        local saved_extracting = BookInfoManager.isExtractingInBackground
        BookInfoManager.isExtractingInBackground = function() return true end
        local CoverMenu = require("covermenu")
        ZenSpec.applyFeature("modules/library/covers/cover_preload")
        local menu = {
            item_table = { { is_file = true, path = "/current.epub" } },
            page = 1, page_num = 1, perpage = 1,
            display_mode_type = "mosaic", show_parent = {},
            cover_specs = { max_cover_w = 100, max_cover_h = 150 },
        }

        CoverMenu.updateItems(menu)
        ctx.scheduled_delays = {}
        for _i = 1, 5 do table.remove(ctx.scheduled, 1)() end
        BookInfoManager.isExtractingInBackground = saved_extracting

        assert.are.same({ 0.4, 0.4, 1, 1, 1 }, ctx.scheduled_delays)
    end)

    it("reconciles completed extraction before polling the final page", function()
        local BookInfoManager = require("bookinfomanager")
        local CoverMenu = require("covermenu")
        local UIManager = require("ui/uimanager")
        local Geom = require("ui/geometry")
        ctx.update_items = function(menu)
            local item = {
                filepath = "/final.epub",
                dimen = Geom:new{ x = 10, y = 20, w = 90, h = 120 },
            }
            menu.items_to_update = { item }
            local files_to_index = { { filepath = item.filepath, cover_specs = menu.cover_specs } }
            UIManager:nextTick(function()
                BookInfoManager:extractInBackground(files_to_index)
            end)
            menu.items_update_action = function()
                assert.are.same({ item.filepath }, ctx.decode_drops)
                assert.are.same({ item.filepath }, ctx.render_drops)
                assert.are.equal(1, ctx.db_closes)
                table.remove(menu.items_to_update, 1)
                UIManager:setDirty(menu.show_parent, "ui")
            end
        end
        ZenSpec.applyFeature("modules/library/covers/cover_preload")
        local menu = {
            item_table = { { is_file = true, path = "/final.epub" } },
            page = 1,
            page_num = 1,
            perpage = 1,
            display_mode_type = "mosaic",
            show_parent = {},
            cover_specs = { max_cover_w = 100, max_cover_h = 150 },
        }

        CoverMenu.updateItems(menu)
        assert.are.same({ 0.15, 0.4 }, ctx.scheduled_delays)
        table.remove(ctx.scheduled, 1)()
        assert.are.equal(1, #ctx.extraction_launches)

        ctx.extracting = false
        table.remove(ctx.scheduled, 1)()

        assert.are.equal(0, #menu.items_to_update)
        assert.is_nil(menu._zen_cover_poll_action)
        assert.are.equal("ui", ctx.dirty[1].mode)
        table.remove(ctx.scheduled, 1)()
        assert.are.equal(0, #ctx.scheduled)
    end)

    it("preserves a cover populated before the extraction watcher settles", function()
        local BookInfoManager = require("bookinfomanager")
        local CoverMenu = require("covermenu")
        local Geom = require("ui/geometry")
        local UIManager = require("ui/uimanager")
        local path = "/early.epub"
        ctx.update_items = function(menu)
            local item = {
                filepath = path,
                dimen = Geom:new{ x = 10, y = 20, w = 90, h = 120 },
            }
            menu.items_to_update = { item }
            local files_to_index = { { filepath = path, cover_specs = menu.cover_specs } }
            UIManager:nextTick(function()
                BookInfoManager:extractInBackground(files_to_index)
            end)
            menu.items_update_action = function()
                ctx.decoded[path] = true
                ctx.render_entries[ctx.render_key(path, 100, 150)] = true
                table.remove(menu.items_to_update, 1)
            end
        end
        ZenSpec.applyFeature("modules/library/covers/cover_preload")
        local menu = {
            item_table = { { is_file = true, path = path } },
            page = 1, page_num = 1, perpage = 1,
            display_mode_type = "mosaic", show_parent = {},
            cover_specs = { max_cover_w = 100, max_cover_h = 150 },
        }

        CoverMenu.updateItems(menu)
        table.remove(ctx.scheduled, 1)()
        table.remove(ctx.scheduled, 1)()

        assert.is_true(ctx.extracting)
        assert.is_true(ctx.decoded[path])
        assert.are.equal(0, #menu.items_to_update)

        ctx.extracting = false
        table.remove(ctx.scheduled, 1)()

        assert.is_true(ctx.decoded[path])
        assert.are.same({}, ctx.decode_drops)
        assert.are.same({}, ctx.render_drops)
        assert.is_nil(BookInfoManager._zen_cover_extract_active)
        assert.are.equal("Cover extraction reconciled", ctx.measurements[#ctx.measurements][1])
        assert.are.equal(1, ctx.metric_value(ctx.measurements[#ctx.measurements], "preserved="))
    end)

    it("stops polling a permanently unresolved page after the settle limit", function()
        local polls = 0
        ctx.update_items = function(menu)
            menu.items_to_update = { { filepath = "/missing.epub" } }
            menu.items_update_action = function() polls = polls + 1 end
        end
        local CoverMenu = require("covermenu")
        ZenSpec.applyFeature("modules/library/covers/cover_preload")
        local menu = {
            item_table = { { is_file = true, path = "/current.epub" } },
            page = 1,
            page_num = 1,
            perpage = 1,
            display_mode_type = "mosaic",
            show_parent = {},
            cover_specs = { max_cover_w = 100, max_cover_h = 150 },
        }

        CoverMenu.updateItems(menu)
        while #ctx.scheduled > 0 and polls < 20 do table.remove(ctx.scheduled, 1)() end

        assert.are.equal(5, polls)
        assert.are.equal(1, #menu.items_to_update)
        assert.is_nil(menu._zen_cover_poll_action)
        assert.are.equal("Cover extraction poll stopped", ctx.measurements[#ctx.measurements][1])
        assert.are.equal("reason=settle_timeout", ctx.measurements[#ctx.measurements][3])
    end)

    it("replaces superseded extraction polls without letting stale callbacks interfere", function()
        local raw_actions = {}
        local polled_pages = {}
        ctx.update_items = function(menu)
            local page = menu.page
            menu.items_to_update = { { filepath = "/page-" .. page .. ".epub" } }
            local action = function()
                polled_pages[#polled_pages + 1] = page
                table.remove(menu.items_to_update, 1)
            end
            raw_actions[#raw_actions + 1] = action
            menu.items_update_action = action
        end
        local CoverMenu = require("covermenu")
        ZenSpec.applyFeature("modules/library/covers/cover_preload")
        local menu = {
            item_table = { { is_file = true, path = "/current.epub" } },
            page = 1,
            page_num = 2,
            perpage = 1,
            display_mode_type = "mosaic",
            show_parent = {},
            cover_specs = { max_cover_w = 100, max_cover_h = 150 },
        }

        CoverMenu.updateItems(menu)
        local stale_poll = menu.items_update_action
        menu.page = 2
        CoverMenu.updateItems(menu)
        local current_poll = menu.items_update_action

        assert.are_not.equal(stale_poll, current_poll)
        assert.are_not.equal(raw_actions[2], current_poll)
        assert.are.equal(current_poll, menu._zen_cover_poll_action)
        assert.are.equal(1, #ctx.scheduled)

        stale_poll()
        assert.are.same({}, polled_pages)
        assert.are.equal(current_poll, menu._zen_cover_poll_action)
        assert.are.equal(1, #menu.items_to_update)

        current_poll()
        assert.are.same({ 2 }, polled_pages)
        assert.are.equal(0, #menu.items_to_update)
        assert.is_nil(menu._zen_cover_poll_action)
        assert.are.equal(raw_actions[2], menu.items_update_action)
    end)

    it("cancels the active extraction poll when the menu closes", function()
        ctx.update_items = function(menu)
            menu.items_to_update = { { filepath = "/next.epub" } }
            menu.items_update_action = function() end
        end
        local CoverMenu = require("covermenu")
        ZenSpec.applyFeature("modules/library/covers/cover_preload")
        local menu = {
            item_table = { { is_file = true, path = "/current.epub" } },
            page = 1,
            page_num = 1,
            perpage = 1,
            display_mode_type = "mosaic",
            show_parent = {},
            cover_specs = { max_cover_w = 100, max_cover_h = 150 },
        }

        CoverMenu.updateItems(menu)
        local original = menu._zen_cover_poll_original
        CoverMenu.onCloseWidget(menu)

        assert.are.same({}, ctx.scheduled)
        assert.is_nil(menu._zen_cover_poll_action)
        assert.is_nil(menu._zen_cover_poll_generation)
        assert.are.equal(original, menu.items_update_action)
    end)

    it("coalesces rapid page changes before starting extraction", function()
        local BookInfoManager = require("bookinfomanager")
        local UIManager = require("ui/uimanager")
        ctx.update_items = function()
            local files_to_index = { { filepath = "/current.epub" } }
            UIManager:nextTick(function()
                BookInfoManager:extractInBackground(files_to_index)
            end)
        end
        local CoverMenu = require("covermenu")
        ZenSpec.applyFeature("modules/library/covers/cover_preload")
        local menu = {
            item_table = { { is_file = true, path = "/current.epub" } },
            page = 1,
            page_num = 1,
            perpage = 1,
            display_mode_type = "mosaic",
            cover_specs = { max_cover_w = 100, max_cover_h = 150 },
        }

        CoverMenu.updateItems(menu)
        CoverMenu.updateItems(menu)
        assert.are.equal(1, #ctx.scheduled)
        table.remove(ctx.scheduled, 1)()

        assert.are.equal(1, #ctx.extraction_launches)
    end)

    it("keeps extraction scheduled when a short page also requests a repaint", function()
        local BookInfoManager = require("bookinfomanager")
        local UIManager = require("ui/uimanager")
        local repaints = 0
        ctx.update_items = function()
            local files_to_index = { { filepath = "/archive/book.epub" } }
            UIManager:nextTick(function()
                BookInfoManager:extractInBackground(files_to_index)
            end)
            UIManager:nextTick(function() repaints = repaints + 1 end)
        end
        local CoverMenu = require("covermenu")
        ZenSpec.applyFeature("modules/library/covers/cover_preload")
        local menu = {
            item_table = { { is_file = true, path = "/archive/book.epub" } },
            page = 1, page_num = 1, perpage = 9,
            display_mode_type = "mosaic",
            cover_specs = { max_cover_w = 100, max_cover_h = 150 },
        }

        CoverMenu.updateItems(menu)
        assert.are.equal(1, repaints)
        assert.are.equal(0, #ctx.extraction_launches)
        assert.are.equal(1, #ctx.scheduled)
        table.remove(ctx.scheduled, 1)()
        assert.are.equal(1, #ctx.extraction_launches)
        assert.are.equal("/archive/book.epub", ctx.extraction_launches[1][1].filepath)
    end)

    it("keeps the active extraction and replaces stale queued pages", function()
        local BookInfoManager = require("bookinfomanager")
        local UIManager = require("ui/uimanager")
        ctx.update_items = function(menu)
            local files_to_index = { { filepath = menu.path, cover_specs = menu.cover_specs } }
            UIManager:nextTick(function()
                BookInfoManager:extractInBackground(files_to_index)
            end)
        end
        local CoverMenu = require("covermenu")
        ZenSpec.applyFeature("modules/library/covers/cover_preload")
        assert.are.equal(1, BookInfoManager.subprocesses_collect_interval)
        local first = {
            item_table = {}, page = 1, page_num = 1, perpage = 1,
            display_mode_type = "mosaic", path = "/first.epub",
            cover_specs = { max_cover_w = 100, max_cover_h = 150 },
        }
        local last = {
            item_table = {}, page = 1, page_num = 1, perpage = 1,
            display_mode_type = "mosaic", path = "/last.epub",
            cover_specs = { max_cover_w = 100, max_cover_h = 150 },
        }

        CoverMenu.updateItems(first)
        table.remove(ctx.scheduled, 1)()
        CoverMenu.updateItems(last)
        table.remove(ctx.scheduled, #ctx.scheduled)()

        assert.are.equal(1, #ctx.extraction_launches)
        assert.are.equal("/first.epub", ctx.extraction_launches[1][1].filepath)

        ctx.extracting = false
        table.remove(ctx.scheduled, 1)()
        assert.are.equal(2, #ctx.extraction_launches)
        assert.are.equal("/last.epub", ctx.extraction_launches[2][1].filepath)
    end)

    describe("books whose covers a source fetches", function()
        local BookInfoManager
        local invalidated

        before_each(function()
            ZenSpec.replace("common/books/book_sources", {
                ownsWithoutFile = function(path) return path:match("^/cloud/") ~= nil end,
            })
            BookInfoManager = require("bookinfomanager")
            BookInfoManager.subprocesses_pids = {}
            invalidated = {}
            require("ui/widget/filechooser")._zen_invalidate_item_table_path = function(_self, path)
                invalidated[#invalidated + 1] = path
            end
            G_reader_settings:saveSetting("collate", "title")
            ZenSpec.applyFeature("modules/library/covers/cover_preload")
        end)

        after_each(function()
            G_reader_settings:delSetting("collate")
        end)

        local function paths(files)
            local out = {}
            for index, file in ipairs(files) do out[index] = file.filepath end
            return out
        end

        it("hands them down at once while CoverBrowser extracts, and queues only files", function()
            BookInfoManager.subprocesses_pids = { 42 }
            ctx.extracting = true
            assert.is_true(BookInfoManager:extractInBackground({
                { filepath = "/books/a.epub" }, { filepath = "/cloud/b.epub" },
            }))
            assert.are.equal(1, #ctx.extraction_launches)
            assert.are.same({ "/cloud/b.epub" }, paths(ctx.extraction_launches[1]))
            assert.are.same({ "/books/a.epub" }, paths(BookInfoManager._zen_cover_extract_pending))
        end)

        it("does not hold files back while only a source is busy", function()
            ctx.extracting = true -- the source reports its download; no subprocess
            BookInfoManager:extractInBackground({
                { filepath = "/books/a.epub" }, { filepath = "/cloud/b.epub" },
            })
            assert.are.equal(1, #ctx.extraction_launches)
            assert.are.same({ "/books/a.epub", "/cloud/b.epub" }, paths(ctx.extraction_launches[1]))
            assert.is_nil(BookInfoManager._zen_cover_extract_pending)
            assert.are.same({ "/books/a.epub" }, paths(BookInfoManager._zen_cover_extract_active))
        end)

        it("never reconciles a batch of source books", function()
            BookInfoManager:extractInBackground({ { filepath = "/cloud/b.epub" } })
            assert.are.equal(1, #ctx.extraction_launches)
            assert.is_nil(BookInfoManager._zen_cover_extract_active)
            assert.is_nil(BookInfoManager._zen_cover_extract_watch)
            ctx.extracting = false
            while #ctx.scheduled > 0 do table.remove(ctx.scheduled, 1)() end
            assert.are.same({}, invalidated)
            assert.are.same({}, ctx.decode_drops)
            assert.are.equal(0, ctx.db_closes)
        end)

        it("reconciles a mixed batch for its files only", function()
            BookInfoManager:extractInBackground({
                { filepath = "/books/a.epub" }, { filepath = "/cloud/b.epub" },
            })
            ctx.extracting = false
            while #ctx.scheduled > 0 do table.remove(ctx.scheduled, 1)() end
            assert.are.same({ "/books" }, invalidated)
            assert.are.same({ "/books/a.epub" }, ctx.decode_drops)
        end)
    end)
end)
