-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Home covers: strip cache entries, scheduled cover work and extraction.
describe("home data and book caches", function()
    local fx = require("fixtures/home_cache")()

    it("keeps strip cache entries metadata-only and clears them for Reader", function()
        local full_cover_reads = 0
        local function cover()
            local bb = { stride = 6, h = 1, freed = false }
            function bb:getHeight() return self.h end
            function bb:copy() return cover() end
            function bb:free() self.freed = true end
            return bb
        end
        require("bookinfomanager").getBookInfo = function(_self, _path, get_cover)
            fx.book_info_reads = fx.book_info_reads + 1
            if get_cover then full_cover_reads = full_cover_reads + 1 end
            return {
                title = "Book",
                authors = "Author",
                cover_fetched = true,
                has_cover = true,
                cover_sizetag = "300x400",
                cover_w = 300,
                cover_h = 400,
                cover_bb = cover(),
            }
        end
        fx.history_items[2] = { file = "/library/beta.epub" }

        local Home = fx.load_home()
        Home.setCoverCacheBudget(10)
        local provider = Home.newDataProvider({ browser_cover_badges = {} }, {
            rows = {
                order = { "strip_recent" },
                enabled = { strip_recent = true },
                max_rows = 1,
            },
            modules = { strip_recent = {} },
        })

        provider:getBooksForStrip("recently_read", 2, "default", "strip_recent")
        local stats = Home.getCoverCacheStats()
        assert.are.equal(0, stats.bytes)
        assert.are.equal(2, stats.count)
        assert.are.equal(2, fx.book_info_reads)
        assert.are.equal(0, full_cover_reads)

        provider:getBooksForStrip("recently_read", 2, "default", "strip_recent")
        assert.are.equal(2, fx.book_info_reads)
        assert.are.equal(0, full_cover_reads)

        Home.setCoverCacheBudget(0)
        stats = Home.getCoverCacheStats()
        assert.are.equal(0, stats.bytes)
        assert.are.equal(0, stats.count)
    end)

    it("hydrates real covers when drilling into books already cached with their bitmaps", function()
        local function cover()
            return { stride = 6, h = 1, copy = cover,
                getHeight = function() return 1 end, free = function() end }
        end
        require("bookinfomanager").getBookInfo = function(_self, path, get_cover)
            fx.book_info_reads = fx.book_info_reads + 1
            local has_cover = path == "/library/alpha.epub"
            return {
                title = "Book", cover_fetched = true, has_cover = has_cover,
                cover_sizetag = "300x450", cover_w = 300, cover_h = 450,
                cover_bb = has_cover and get_cover and cover() or nil,
            }
        end
        local Home = fx.load_home()
        local provider = Home.newDataProvider({ browser_cover_badges = {} }, {
            rows = { enabled = { strip = true } }, modules = {},
        })
        assert.is_table(provider:getBook("/library/alpha.epub").cover_bb)
        assert.is_nil(provider:getBook("/library/no-cover.epub").cover_bb)
        local books = provider:getStripItemsForPage({ kind = "series", drill = {
            label = "Series", files = { "/library/alpha.epub", "/library/no-cover.epub" },
        } }, 4, "default", "strip", 0)

        assert.is_true(books[1].has_real_cover)
        assert.is_nil(books[1].cover_bb)
        assert.is_true(books[1].is_cover_pending)
        assert.is_false(books[2].has_real_cover)
        assert.is_nil(books[2].is_cover_pending)
        assert.equals(2, fx.book_info_reads)
        local full_book = provider:getBook("/library/alpha.epub")
        assert.is_table(full_book.cover_bb)
        assert.is_nil(full_book.is_cover_pending)
    end)

    it("warms a strip cover only from scheduled cover work", function()
        local full_cover_reads = 0
        local rendered
        local released
        require("bookinfomanager").getBookInfo = function(_self, _path, get_cover)
            fx.book_info_reads = fx.book_info_reads + 1
            local info = {
                title = "Alpha",
                authors = "Author",
                cover_fetched = true,
                has_cover = true,
                cover_w = 300,
                cover_h = 450,
            }
            if get_cover then
                full_cover_reads = full_cover_reads + 1
                info.cover_bb = { free = function() end }
            end
            return info
        end
        local RenderCache = require("common/data/cover_render_cache")
        RenderCache.renderShared = function(_self, path, source, width, height)
            rendered = { path = path, source = source, width = width, height = height }
            return source, true
        end
        RenderCache.releaseShared = function(_self, path, bb)
            released = { path = path, bb = bb }
            return true
        end

        local Home = fx.load_home()
        local provider = Home.newDataProvider({ browser_cover_badges = {} }, {
            rows = {
                order = { "strip_recent" },
                enabled = { strip_recent = true },
                max_rows = 1,
            },
            modules = { strip_recent = {} },
        })

        local book = provider:getBooksForStrip(
            "recently_read", 4, "default", "strip_recent")[1]
        assert.is_true(book.has_real_cover)
        assert.is_true(book.is_cover_pending)
        assert.is_nil(book.cover_bb)
        assert.are.equal(0, full_cover_reads)

        assert.are.equal("warmed", provider:warmStripCover(book, 100, 150))
        assert.are.equal(1, full_cover_reads)
        assert.are.same({
            path = "/library/alpha.epub",
            source = rendered.source,
            width = 100,
            height = 150,
        }, rendered)
        assert.are.same({ path = "/library/alpha.epub", bb = rendered.source }, released)
    end)

    for _i, fetched in ipairs({ false, true }) do
        it("hydrates a " .. (fetched and "cached" or "new") .. " landscape cover after one size upgrade", function()
            local scheduled, extracted, rendered = {}, {}, {}
            local busy = true
            local cover_w, cover_h = 100, 150
            local cover_fetched = fetched
            local screen = require("device").screen
            screen.getWidth = function() return 900 end
            screen.getHeight = function() return 600 end
            local UIManager = require("ui/uimanager")
            UIManager.scheduleIn = function(_self, delay, callback)
                scheduled[#scheduled + 1] = { delay = delay, callback = callback }
            end
            local function fitted_size(specs)
                local scale = math.min(specs.max_cover_w / 600, specs.max_cover_h / 900)
                return math.floor(600 * scale + 0.5), math.floor(900 * scale + 0.5)
            end
            local BookInfoManager = require("bookinfomanager")
            BookInfoManager.getBookInfo = function(_self, _path, get_cover)
                return {
                    title = "Alpha", cover_fetched = cover_fetched, has_cover = true,
                    cover_w = cover_w, cover_h = cover_h, cover_sizetag = "600x900",
                    cover_bb = get_cover and { free = function() end } or nil,
                }
            end
            BookInfoManager.isCachedCoverInvalid = function(info, specs)
                local width, height = fitted_size(specs)
                return width > info.cover_w or height > info.cover_h
            end
            BookInfoManager.isExtractingInBackground = function() return busy end
            BookInfoManager.extractInBackground = function(_self, files)
                extracted[#extracted + 1] = files
                cover_w, cover_h = fitted_size(files[1].cover_specs)
                cover_fetched = true
                return true
            end
            require("common/data/cover_render_cache").renderShared = function(_self, _path, source, width, height)
                rendered[#rendered + 1] = { width, height }
                return source, true
            end
            local Home, internals = fx.load_home()
            local notified = {}
            local menu = {
                _zen_home_notify_strip_cover = function(_self, path)
                    notified[#notified + 1] = path
                end,
            }
            internals.set_home_menu(menu)
            UIManager._window_stack = { { widget = menu } }
            local provider = Home.newDataProvider({ browser_cover_badges = {} }, {
                rows = { enabled = { strip = true } }, modules = {},
            })
            local book = provider:getBooksForStrip("recently_read", 4, "default", "strip")[1]

            assert.are.equal("pending", provider:warmStripCover(book, 200, 360))
            assert.are.equal(1, #scheduled)
            table.remove(scheduled, 1).callback()
            assert.are.equal(0, #extracted)
            assert.are.equal(1, #scheduled)

            -- A second consumer needs more width while extraction is deferred.
            assert.are.equal("pending", provider:warmStripCover(book, 240, 320))
            busy = false
            table.remove(scheduled, 1).callback()
            table.remove(scheduled, 1).callback()

            assert.are.same({ "/library/alpha.epub" }, notified)
            assert.are.equal("warmed", provider:warmStripCover(book, 204, 307))
            assert.are.equal("warmed", provider:warmStripCover(book, 200, 360))
            assert.are.equal("warmed", provider:warmStripCover(book, 240, 320))
            assert.are.same({ { 204, 307 }, { 200, 360 }, { 240, 320 } }, rendered)
            assert.are.equal(1, #extracted)
            assert.are.equal(0, #scheduled)
        end)
    end

    it("notifies strip listeners without rebuilding Home for each extracted cover", function()
        local scheduled = {}
        local extraction_started = false
        local screen = require("device").screen
        screen.getWidth = function() return 900 end
        screen.getHeight = function() return 600 end
        local UIManager = require("ui/uimanager")
        UIManager.scheduleIn = function(_self, delay, callback)
            scheduled[#scheduled + 1] = { delay = delay, callback = callback }
        end
        require("bookinfomanager").getBookInfo = function()
            return {
                title = "Alpha",
                cover_fetched = extraction_started,
                has_cover = extraction_started,
                cover_w = 300,
                cover_h = 450,
            }
        end
        require("bookinfomanager").isExtractingInBackground = function()
            return extraction_started
        end
        require("bookinfomanager").extractInBackground = function(_self, files)
            assert.are.equal("/library/alpha.epub", files[1].filepath)
            assert.are.same({ max_cover_w = 200, max_cover_h = 300 }, files[1].cover_specs)
            extraction_started = true
            return true
        end

        local Home, internals = fx.load_home()
        local notified = {}
        local rebuilds = 0
        local menu = {
            _zen_home_notify_strip_cover = function(_self, path)
                notified[#notified + 1] = path
            end,
            _home_rebuild = function() rebuilds = rebuilds + 1 end,
        }
        internals.set_home_menu(menu)
        UIManager._window_stack = { { widget = menu } }
        local provider = Home.newDataProvider({ browser_cover_badges = {} }, {
            rows = {
                order = { "strip_recent" },
                enabled = { strip_recent = true },
                max_rows = 1,
            },
            modules = { strip_recent = {} },
        })

        provider:getBooksForStrip("recently_read", 4, "default", "strip_recent")
        assert.are.equal(0.3, scheduled[1].delay)
        table.remove(scheduled, 1).callback()
        assert.are.equal(1, scheduled[1].delay)
        table.remove(scheduled, 1).callback()

        assert.are.same({ "/library/alpha.epub" }, notified)
        assert.are.equal(0, rebuilds)
    end)

    it("extracts unindexed end-of-book covers and settles books without covers", function()
        local scheduled, notified, extracted = {}, {}, 0
        local fetched = false
        local indexed = false
        local UIManager = require("ui/uimanager")
        UIManager.scheduleIn = function(_self, delay, callback)
            scheduled[#scheduled + 1] = { delay = delay, callback = callback }
        end
        local BookInfoManager = require("bookinfomanager")
        BookInfoManager.getBookInfo = function()
            if not indexed then return end
            return { title = "Alpha", cover_fetched = fetched, has_cover = false }
        end
        BookInfoManager.isExtractingInBackground = function() return false end
        BookInfoManager.extractInBackground = function(_self, files)
            assert.equals("/library/alpha.epub", files[1].filepath)
            extracted = extracted + 1
            indexed = true
            fetched = true
            return true
        end
        local Home, internals = fx.load_home()
        local home_menu = { _home_rebuild = function() error("rebuilt hidden Home") end }
        internals.set_home_menu(home_menu)
        local page = { name = "zen_end_book", _zen_home_notify_strip_cover = function(_self, path)
            notified[#notified + 1] = path
        end }
        UIManager._window_stack = { { widget = home_menu }, { widget = page } }
        local provider = Home.newDataProvider({ browser_cover_badges = {} }, {
            rows = { enabled = { strip = true } }, modules = {},
        })
        local book = provider:getBooksForStrip("recently_read", 4, "default", "strip")[1]
        assert.is_true(book.is_cover_pending)
        assert.equals("pending", provider:warmStripCover(book, 200, 300))
        table.remove(scheduled, 1).callback()
        assert.equals(1, extracted)
        UIManager._window_stack = { { widget = page }, { widget = {} } }
        table.remove(scheduled, 1).callback()
        assert.same({ "/library/alpha.epub" }, notified)
        assert.equals("ready", provider:warmStripCover(book, 200, 300))
        local settled = provider:getBooksForStrip("recently_read", 4, "default", "strip")[1]
        assert.is_nil(settled.is_cover_pending)
        assert.is_false(settled.has_real_cover)
        assert.equals(0, #scheduled)
        page.closed = true
        fetched = false
        assert.equals("pending", provider:warmStripCover(book, 200, 300))
        table.remove(scheduled, 1).callback()
        assert.equals(1, extracted)
        assert.equals(0, #scheduled)
    end)

    it("contains provider errors during deferred Home cover loading", function()
        local scheduled = {}
        local UIManager = require("ui/uimanager")
        UIManager.scheduleIn = function(_self, _delay, callback) scheduled[#scheduled + 1] = callback end
        local BookInfoManager = require("bookinfomanager")
        BookInfoManager.getBookInfo = function() return { title = "Alpha" } end
        BookInfoManager.isExtractingInBackground = function() return false end
        BookInfoManager.extractInBackground = function() return true end
        local Home, internals = fx.load_home()
        local menu = {}
        internals.set_home_menu(menu)
        UIManager._window_stack = {{ widget = menu }}
        local provider = Home.newDataProvider({ browser_cover_badges = {} }, { modules = {} })

        provider:getFeaturedBook("recently_read", "default")
        table.remove(scheduled, 1)()
        assert.equals(1, #scheduled)
        BookInfoManager.getBookInfo = function() error("provider metadata hook failed") end
        BookInfoManager.isExtractingInBackground = function() error("provider extraction hook failed") end
        table.remove(scheduled, 1)()
        assert.equals(0, #scheduled)
        assert.is_false(provider:isStripCoverWorkBusy())

        Home.invalidateBookCache("/library/alpha.epub")
        BookInfoManager.extractInBackground = function() error("provider did not initialize") end
        provider:getFeaturedBook("recently_read", "default")
        table.remove(scheduled, 1)()
        assert.equals(0, #scheduled)
    end)

    it("coalesces featured cover extraction into one batch-completion rebuild", function()
        local scheduled = {}
        local extraction_started = false
        local UIManager = require("ui/uimanager")
        UIManager.scheduleIn = function(_self, delay, callback)
            scheduled[#scheduled + 1] = { delay = delay, callback = callback }
        end
        require("bookinfomanager").getBookInfo = function()
            return {
                title = "Alpha",
                cover_fetched = extraction_started,
                has_cover = extraction_started,
                cover_w = 300,
                cover_h = 450,
            }
        end
        require("bookinfomanager").isExtractingInBackground = function()
            return extraction_started
        end
        require("bookinfomanager").extractInBackground = function()
            extraction_started = true
            return true
        end

        local Home, internals = fx.load_home()
        local notifications = 0
        local rebuilds = 0
        local menu = {
            _zen_home_notify_strip_cover = function()
                notifications = notifications + 1
            end,
            _home_rebuild = function() rebuilds = rebuilds + 1 end,
        }
        internals.set_home_menu(menu)
        UIManager._window_stack = { { widget = menu } }
        local provider = Home.newDataProvider({ browser_cover_badges = {} }, {
            rows = {
                order = { "featured" },
                enabled = { featured = true },
                max_rows = 1,
            },
            modules = { featured = { default_source = { kind = "recent" } } },
        })

        provider:getFeaturedBook("recently_read", "default")
        table.remove(scheduled, 1).callback()
        table.remove(scheduled, 1).callback()

        assert.are.equal(0, notifications)
        assert.are.equal(1, rebuilds)
    end)
end)
