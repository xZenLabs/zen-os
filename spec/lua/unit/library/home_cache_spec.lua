-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Home data: history books, book sources and the stats cache.
describe("home data and book caches", function()
    local fx = require("fixtures/home_cache")()

    it("reuses history/status data across providers and opens one sidecar per book miss", function()
        local Home = fx.load_home()
        local build_data_provider = Home.newDataProvider
        local cfg = { browser_cover_badges = {} }
        local dcfg = {
            rows = {
                order = { "strip_recent" },
                enabled = { strip_recent = true },
                max_rows = 1,
            },
            modules = { strip_recent = {} },
        }

        local first = build_data_provider(cfg, dcfg)
        local second = build_data_provider(cfg, dcfg)
        assert.are.equal(1, #first:getBooksForStrip("recently_read", 4, "default", "strip_recent"))
        assert.are.equal(1, #second:getBooksForStrip("recently_read", 4, "default", "strip_recent"))

        assert.are.equal(1, fx.history_reload_count)
        assert.are.equal(1, fx.status_lookup_count)
        assert.are.equal(1, fx.doc_open_count)
        assert.are.equal(1, #fx.stable_contexts)
        assert.is_true(fx.stable_contexts[1].sidecar_checked)
        assert.is_nil(fx.stable_contexts[1].doc_settings)
        assert.is_true(fx.stable_contexts[1].book_info_checked)
        assert.is_table(fx.stable_contexts[1].book_info)
        assert.are.equal(0, fx.favorite_lookup_count)

        table.remove(fx.history_items, 1)
        Home.invalidateBookCache("/library/alpha.epub", true)
        local after_removal = build_data_provider(cfg, dcfg)
        assert.are.equal(0,
            #after_removal:getBooksForStrip("recently_read", 4, "default", "strip_recent"))
        assert.are.equal(2, fx.history_reload_count)
    end)

    it("keeps the history it is building when a book source changes mid-build", function()
        local Home = fx.load_home()
        local BookSources = require("common/books/book_sources")
        local merge = BookSources.mergeHistory
        -- A source's first registration notifies Home, which drops the cached history.
        ZenSpec.stub(BookSources, {
            mergeHistory = function(hist)
                Home.sourcesChanged()
                return merge(hist)
            end,
        })
        local provider = Home.newDataProvider({ browser_cover_badges = {} }, {
            rows = { order = { "strip_recent" }, enabled = { strip_recent = true }, max_rows = 1 },
            modules = { strip_recent = {} },
        })
        assert.are.equal(1, #provider:getBooksForStrip("recently_read", 4, "default", "strip_recent"))
    end)

    it("normalizes Android history paths before validating the file", function()
        fx.history_items[1].file = "/sdcard/alpha.epub"
        ZenSpec.replace("libs/libkoreader-lfs", {
            attributes = function(path, key)
                if path ~= "/storage/emulated/0/alpha.epub" then return nil end
                if key == "mode" then return "file" end
                if key == "modification" then return 1 end
                return { mode = "file", modification = 1 }
            end,
        })
        ZenSpec.replace("common/core/paths", {
            getHomeDir = function() return "/storage/emulated/0" end,
            normPath = function(path)
                return path:gsub("^/sdcard/", "/storage/emulated/0/")
            end,
            isInHomeDir = function(path)
                return path:sub(1, 20) == "/storage/emulated/0/"
            end,
        })

        local Home = fx.load_home()
        local provider = Home.newDataProvider({ browser_cover_badges = {} }, {
            rows = {
                order = { "featured" },
                enabled = { featured = true },
                max_rows = 1,
            },
            modules = { featured = { default_source = { kind = "recent" } } },
        })

        assert.are.equal("/storage/emulated/0/alpha.epub",
            provider:getFeaturedBook("recently_read", "default").path)
    end)

    it("includes Kindle history outside the configured library in Home widgets", function()
        local kindle_path = "/kindle-cache/book.epub"
        fx.history_items[1].file = kindle_path
        ZenSpec.replace("modules/library/integrations/kindle_library", {
            isBookPath = function(path) return path == kindle_path end,
        })
        ZenSpec.replace("libs/libkoreader-lfs", {
            attributes = function(path)
                if path ~= kindle_path then return { mode = "file", modification = 1 } end
            end,
        })

        local Home = fx.load_home()
        local provider = Home.newDataProvider({ browser_cover_badges = {} }, {
            rows = { order = { "strip" }, enabled = { strip = true } },
            modules = { strip = {} },
        })

        assert.are.equal(kindle_path,
            provider:getFeaturedBook("recently_read", "default").path)
        assert.are.equal(kindle_path,
            provider:getBooksForStrip("recently_read", 4, "default", "strip")[1].path)
    end)

    it("includes history books a book source owns outside the library, with a file", function()
        -- e.g. a converted Kindle book, read from its cache path
        local cache_path = "/kindle-cache/book.epub"
        fx.history_items[1].file = cache_path
        local real_sources = package.loaded["common/books/book_sources"]
        finally(function()
            package.loaded["common/books/book_sources"] = real_sources
            package.loaded["modules/library/home"] = nil -- holds the stub
        end)
        ZenSpec.replace("common/books/book_sources", {
            owns = function(path) return path == cache_path end,
            mergeHistory = function(hist) return hist end,
        })
        ZenSpec.replace("libs/libkoreader-lfs", {
            attributes = function(_path, key)
                if key == "mode" then return "file" end
                if key == "modification" then return 1 end
                return { mode = "file", modification = 1 }
            end,
        })

        local Home = fx.load_home()
        local provider = Home.newDataProvider({ browser_cover_badges = {} }, {
            rows = { order = { "strip" }, enabled = { strip = true } },
            modules = { strip = {} },
        })

        assert.are.equal(cache_path,
            provider:getFeaturedBook("recently_read", "default").path)
        assert.are.equal(cache_path,
            provider:getBooksForStrip("recently_read", 4, "default", "strip")[1].path)
    end)

    it("includes history books a book source owns in Home widgets, without a file", function()
        local cloud_path = "/storage/emulated/0/cloud-1.epub"
        fx.history_items[1].file = cloud_path
        local real_sources = package.loaded["common/books/book_sources"]
        finally(function()
            package.loaded["common/books/book_sources"] = real_sources
            package.loaded["modules/library/home"] = nil -- holds the stub
        end)
        ZenSpec.replace("common/books/book_sources", {
            owns = function(path) return path == cloud_path end,
            mergeHistory = function(hist) return hist end,
        })
        ZenSpec.replace("libs/libkoreader-lfs", {
            attributes = function(path)
                if path ~= cloud_path then return { mode = "file", modification = 1 } end
            end,
        })

        local Home = fx.load_home()
        local provider = Home.newDataProvider({ browser_cover_badges = {} }, {
            rows = { order = { "strip" }, enabled = { strip = true } },
            modules = { strip = {} },
        })

        assert.are.equal(cloud_path,
            provider:getFeaturedBook("recently_read", "default").path)
        assert.are.equal(cloud_path,
            provider:getBooksForStrip("recently_read", 4, "default", "strip")[1].path)
    end)

    it("reads stable page labels, sidecar pages and Rakuyomi metadata into Home books", function()
        local settings = {
            percent_finished = 0.5, summary = { status = "reading" }, stats = { pages = 300 },
            partial_md5_checksum = "abc", pagemap_use_page_labels = true,
            pagemap_current_page_label = "xii", pagemap_last_page_label = "250",
        }
        local doc = { readSetting = function(_self, key) return settings[key] end }
        require("docsettings").open = function()
            fx.doc_open_count = fx.doc_open_count + 1
            return doc
        end
        local writes = {}
        ZenSpec.replace("bookinfomanager", {
            getBookInfo = function()
                return { title = "Alpha", authors = "Author", cover_fetched = true, ignore_cover = true }
            end,
            setBookInfoProperties = function(_self, path, metadata) writes[#writes + 1] = { path, metadata } end,
        })
        local raku = { title = "Raku", series = "Saga", series_index = "3" }
        require("modules/library/integrations/rakuyomi").getMetadata = function(path)
            if path == "/library/gamma.epub" then return { title = "Alpha" } end
            return raku
        end
        local Home = fx.load_home()
        local function fields(book)
            local out = {}
            for _i, key in ipairs({ "title", "authors", "series", "series_index", "percent", "status", "pages",
                    "current_page", "stable_pages", "stable_current_page", "stable_current_label", "stable_last_label",
                    "has_real_cover", "is_cover_pending", "_zen_has_sidecar", "_zen_partial_md5_checksum",
                    "_zen_time_left_pages", "_zen_cover_loaded", "_zen_full_status" }) do
                out[key] = book[key]
            end
            return out
        end
        local dcfg = { rows = { order = {}, enabled = {} }, modules = {} }

        local provider = Home.newDataProvider({ browser_cover_badges = {} }, dcfg)
        assert.are.same({
            title = "Raku", authors = "Author", series = "Saga", series_index = 3, percent = 0.5, status = "reading",
            pages = 250, current_page = 150, stable_pages = 250, stable_current_page = 125,
            stable_current_label = "xii", stable_last_label = "250", has_real_cover = false,
            _zen_has_sidecar = true, _zen_partial_md5_checksum = "abc", _zen_time_left_pages = 300,
            _zen_cover_loaded = true, _zen_full_status = true,
        }, fields(provider:getBook("/library/alpha.epub")))
        assert.are.same({ { "/library/alpha.epub", raku } }, writes)

        provider = Home.newDataProvider({ browser_cover_badges = { dim_finished_books = true } }, dcfg)
        assert.are.same({
            title = "Raku", authors = "Author", series = "Saga", series_index = 3, percent = 0.25, status = "reading",
            pages = 250, current_page = 75, stable_pages = 250, stable_current_page = 63,
            stable_current_label = "xii", stable_last_label = "250", has_real_cover = false,
            _zen_has_sidecar = true, _zen_partial_md5_checksum = "abc", _zen_time_left_pages = 300,
            _zen_cover_loaded = false, _zen_full_status = false,
        }, fields(provider:getBook("/library/beta.epub", true)))
        assert.are.equal(2, #writes)

        -- unchanged metadata is not written back; no labels, so the stable count is the page count
        settings.pagemap_use_page_labels = nil
        assert.are.same({
            title = "Alpha", authors = "Author", percent = 0.5, status = "reading", pages = 300, current_page = 150,
            stable_pages = 300, has_real_cover = false, _zen_has_sidecar = true, _zen_partial_md5_checksum = "abc",
            _zen_time_left_pages = 300, _zen_cover_loaded = true, _zen_full_status = true,
        }, fields(provider:getBook("/library/gamma.epub")))
        assert.are.equal(2, #writes)
    end)

    it("keeps a book source's progress without a sidecar, and unknown apart from 0%", function()
        local known
        require("common/books/book_status").getFileStatusData = function() return known end
        local Home = fx.load_home()
        local build_data_provider = Home.newDataProvider
        local path = "/library/alpha.epub"
        local function get_percent(percent_finished)
            known = { status = "complete", percent_finished = percent_finished }
            Home.invalidateBookCache(path, true)
            local provider = build_data_provider({ browser_cover_badges = {} }, {
                rows = { order = {}, enabled = {} }, modules = {},
            })
            return provider:getBook(path).percent
        end

        assert.are.equal(0.4, get_percent(0.4))
        assert.are.equal(0, get_percent(0))
        assert.is_nil(get_percent(nil))
    end)

    it("shows books a book source says were read elsewhere in Home's history", function()
        local cloud_path = "/storage/emulated/0/cloud-2.epub"
        fx.history_items[1] = { file = "/library/alpha.epub", time = 100 }
        local real_sources = package.loaded["common/books/book_sources"]
        finally(function()
            package.loaded["common/books/book_sources"] = real_sources
            package.loaded["modules/library/home"] = nil -- holds the stub
        end)
        ZenSpec.replace("common/books/book_sources", {
            owns = function(path) return path == cloud_path end,
            mergeHistory = function(hist)
                local merged = { { file = cloud_path, time = 200 } }
                for _i, entry in ipairs(hist) do merged[#merged + 1] = entry end
                return merged
            end,
        })
        ZenSpec.replace("libs/libkoreader-lfs", {
            attributes = function(path, field)
                if path == cloud_path then return nil end
                if field == "mode" then return "file" end
                return { mode = "file", modification = 1 }
            end,
        })

        local Home = fx.load_home()
        local provider = Home.newDataProvider({ browser_cover_badges = {} }, {
            rows = { order = { "strip" }, enabled = { strip = true } },
            modules = { strip = {} },
        })
        local strip = provider:getBooksForStrip("recently_read", 4, "default", "strip")

        assert.are.equal(cloud_path, strip[1].path)
        assert.are.equal("/library/alpha.epub", strip[2].path)
    end)

    it("drops a book from Home's history once its book source no longer has it", function()
        local cloud_path = "/storage/emulated/0/cloud-2.epub"
        local owned = true
        fx.history_items[1] = { file = "/library/alpha.epub", time = 100 }
        local real_sources = package.loaded["common/books/book_sources"]
        finally(function()
            package.loaded["common/books/book_sources"] = real_sources
            package.loaded["modules/library/home"] = nil -- holds the stub
        end)
        ZenSpec.replace("common/books/book_sources", {
            owns = function(path) return owned and path == cloud_path end,
            mergeHistory = function(hist)
                local merged = owned and { { file = cloud_path, time = 200 } } or {}
                for _i, entry in ipairs(hist) do merged[#merged + 1] = entry end
                return merged
            end,
        })
        ZenSpec.replace("libs/libkoreader-lfs", {
            attributes = function(path, field)
                if path == cloud_path then return nil end
                if field == "mode" then return "file" end
                return { mode = "file", modification = 1 }
            end,
        })
        local Home = fx.load_home()
        local provider = Home.newDataProvider({ browser_cover_badges = {} }, {
            rows = { order = { "strip" }, enabled = { strip = true } },
            modules = { strip = {} },
        })
        assert.are.equal(cloud_path,
            provider:getBooksForStrip("recently_read", 4, "default", "strip")[1].path)

        owned = false
        Home.sourcesChanged({ cloud_path })

        assert.are.equal("/library/alpha.epub",
            provider:getBooksForStrip("recently_read", 4, "default", "strip")[1].path)
    end)

    it("drops a deleted book from Home's history when the history only dims it", function()
        local deleted = {}
        fx.history_items[1] = { file = "/library/alpha.epub", time = 300 }
        fx.history_items[2] = { file = "/library/beta.epub", time = 200 }
        fx.history_items[3] = { file = "/library/gamma.epub", time = 100 }
        local ReadHistory = require("readhistory")
        -- KOReader's default: dim the entry, leave history.lua alone.
        ReadHistory.fileDeleted = function(self, path_or_index)
            for _i, entry in ipairs(self.hist) do
                if entry.file == path_or_index then entry.dim = true end
            end
            if self.hist[path_or_index] then self.hist[path_or_index].dim = true end
        end
        ZenSpec.replace("libs/libkoreader-lfs", {
            attributes = function(path, field)
                if deleted[path] then return nil end
                if field == "mode" then return "file" end
                return { mode = "file", modification = 1 }
            end,
        })
        local Home = fx.load_home()
        local provider = Home.newDataProvider({ browser_cover_badges = {} }, {
            rows = { order = { "strip" }, enabled = { strip = true } },
            modules = { strip = {} },
        })
        local function first_recent()
            return provider:getBooksForStrip("recently_read", 4, "default", "strip")[1].path
        end
        assert.are.equal("/library/alpha.epub", first_recent())

        deleted["/library/alpha.epub"] = true
        ReadHistory:fileDeleted("/library/alpha.epub")
        assert.are.equal("/library/beta.epub", first_recent())

        -- Folder and multi-select deletes pass the history index.
        deleted["/library/beta.epub"] = true
        ReadHistory:fileDeleted(2)
        assert.are.equal("/library/gamma.epub", first_recent())
    end)

    it("drops a Home book whose file is gone instead of opening or holding it", function()
        local gone, refreshed = "/library/gone.epub", {}
        ZenSpec.replace("libs/libkoreader-lfs", {
            attributes = function(path, field)
                if path == gone then return nil end
                if field == "mode" then return "file" end
                return { mode = "file", modification = 1 }
            end,
        })
        local fm = require("apps/filemanager/filemanager").instance
        fm.file_chooser = { showFileDialog = function() error("missing book has no menu") end }
        local Widget = { new = function(_self, values) return values end }
        for _i, name in ipairs({ "ui/widget/horizontalgroup", "ui/widget/horizontalspan",
                "ui/widget/verticalgroup", "ui/widget/verticalspan", "ui/widget/container/framecontainer",
                "ui/widget/container/inputcontainer", "ui/gesturerange" }) do
            ZenSpec.replace(name, Widget)
        end
        ZenSpec.replace("ui/font", { getFace = function() return {} end })
        ZenSpec.replace("apps/filemanager/filemanagerutil", {
            openFile = function() error("missing book is not opened") end,
        })
        require("device").screen.scaleBySize = function(_self, value) return value end
        require("common/ui/background").clearWhiteBackgrounds = function() end
        require("modules/library/home/components/registry").gridHeights = function() return { 900 } end
        local Home, internals = fx.load_home()
        Home.sourcesChanged = function(paths) refreshed[#refreshed + 1] = paths[1] end
        local build_home_content = internals.build_home_content
        local rows = {{ id = "featured", build = function(ctx)
            assert.is_true(ctx.showBookMenu(gone))
            ctx.openBook(gone)
            return { paintTo = function() end }
        end }}
        build_home_content({ height = 900, dimen = { h = 900 } }, {},
            { show_status_bar = false, modules = {} }, rows, {})
        assert.same({ gone, gone }, refreshed)
    end)

    it("keeps local Home books when optional provider calls fail", function()
        fx.history_items[1] = { file = "/kindle/book.kfx", time = 200 }
        fx.history_items[2] = { file = "/library/alpha.epub", time = 100 }
        local function failed() error("provider did not load") end
        ZenSpec.replace("modules/library/integrations/rakuyomi", {
            getRecentSeries = failed, isTmpfsChapterFile = failed, getMetadata = failed,
        })
        ZenSpec.replace("modules/library/integrations/kindle_library", {
            isBookPath = failed, getBookPaths = failed,
        })
        local Home = fx.load_home()
        local provider = Home.newDataProvider({ browser_cover_badges = {} }, {
            rows = { order = { "strip" }, enabled = { strip = true } }, modules = {},
        })

        assert.same({ "/library/alpha.epub" }, provider:getContinuePaths())
        assert.equals("Alpha", provider:getFeaturedBook("recently_read", "default").title)
        assert.equals("/library/alpha.epub",
            provider:getBooksForStrip("recently_read", 4, "default", "strip")[1].path)
        assert.same({}, provider:getStripItemsForPage({ kind = "kindle" }, 4, "default", "strip"))
    end)

    it("skips a failed manga card when choosing the featured Home book", function()
        local integration = require("modules/library/integrations/rakuyomi")
        local temporary = "/data/rakuyomi/tmpfs/chapter.cbz"
        integration.getRecentSeries = function() return {{ file = temporary, time = 200 }} end
        integration.getRecentBook = function() error("manga provider did not load") end
        integration.isTmpfsChapterFile = function(path) return path == temporary end
        fx.history_items[1].time = 100
        local Home = fx.load_home()
        local provider = Home.newDataProvider({ browser_cover_badges = {} }, { modules = {} })

        assert.equals("/library/alpha.epub", provider:getFeaturedBook("recently_read", "default").path)
        assert.equals("/library/alpha.epub",
            provider:getBooksForStrip("recently_read", 4, "default", "strip")[1].path)
    end)

    it("keeps a Home book when a provider's metadata hook fails", function()
        require("bookinfomanager").getBookInfo = function() error("broken provider metadata hook") end
        local Home = fx.load_home()
        local provider = Home.newDataProvider({ browser_cover_badges = {} }, { modules = {} })

        assert.equals("/library/alpha.epub", provider:getFeaturedBook("recently_read", "default").path)
    end)

    it("excludes Rakuyomi chapters from recent Home books when enabled", function()
        fx.history_items[1].file = "/library/chapter.cbz"
        fx.history_items[2] = { file = "/library/alpha.epub" }
        fx.State.rakuyomi = {
            isChapterFile = function(path) return path == "/library/chapter.cbz" end,
        }

        local Home = fx.load_home()
        local build_data_provider = Home.newDataProvider
        local dcfg = {
            rows = { order = { "strip" }, enabled = { strip = true } },
            modules = { featured = { default_source = { kind = "recent" } }, strip = {} },
        }
        local excluded = build_data_provider({
            browser_cover_badges = {}, rakuyomi = { exclude_from_home = true },
        }, dcfg)
        assert.are.equal("/library/alpha.epub",
            excluded:getFeaturedBook("recently_read", "default").path)
        assert.are.equal("/library/alpha.epub",
            excluded:getBooksForStrip("recently_read", 4, "default", "strip")[1].path)

        local included = build_data_provider({ browser_cover_badges = {} }, dcfg)
        assert.are.equal("/library/chapter.cbz",
            included:getFeaturedBook("recently_read", "default").path)
    end)

    it("always excludes tmpfs chapters from Home history, including paths inside the library", function()
        fx.history_items[1].file = "/library/rakuyomi/tmpfs/current.cbz"
        fx.history_items[2] = { file = "/data/rakuyomi/tmpfs/next.cbz" }
        fx.history_items[3] = { file = "/library/chapter.cbz" }
        fx.history_items[4] = { file = "/library/alpha.epub" }
        require("modules/library/integrations/rakuyomi").isTmpfsChapterFile = function(path)
            return path:find("/rakuyomi/tmpfs/", 1, true) ~= nil
        end
        fx.State.rakuyomi = { isChapterFile = function(path) return path:sub(-4) == ".cbz" end }
        local Home = fx.load_home()
        local build_data_provider = Home.newDataProvider
        local dcfg = { rows = { order = { "strip" }, enabled = { strip = true } }, modules = { strip = {} } }
        for _i, exclude in ipairs({ false, true }) do
            local provider = build_data_provider({ browser_cover_badges = {},
                rakuyomi = { exclude_from_home = exclude } }, dcfg)
            local expected = exclude and { "/library/alpha.epub" }
                or { "/library/chapter.cbz", "/library/alpha.epub" }
            assert.same(expected, provider:getContinuePaths())
            assert.equals(expected[1], provider:getFeaturedBook("recently_read", "default").path)
            local books = provider:getBooksForStrip("recently_read", 4, "default", "strip")
            assert.equals(#expected, #books)
            for index, path in ipairs(expected) do assert.equals(path, books[index].path) end
        end
    end)

    it("mixes two Rakuyomi series and two EPUBs by last-read date without duplicate chapter cards", function()
        local file = "/data/rakuyomi/tmpfs/current.cbz"
        local other = "/data/rakuyomi/tmpfs/other.cbz"
        fx.history_items[1] = { file = "/library/alpha.epub", time = 300 }
        fx.history_items[2] = { file = other, time = 200 }
        fx.history_items[3] = { file = "/library/beta.epub", time = 100 }
        fx.history_items[4] = { file = "/library/chapter.cbz", time = 50 }
        fx.history_items[5] = { file = "/data/rakuyomi/older-series.cbz", time = 10 }
        local integration = require("modules/library/integrations/rakuyomi")
        integration.isChapterFile = function(path) return path:sub(-4) == ".cbz" end
        integration.isTmpfsChapterFile = function(path) return path == file or path == other end
        integration.getRecentSeries = function()
            return { { file = file, time = 400 }, { file = other, time = 200 } }
        end
        integration.getRecentBook = function(recent)
            return { path = recent.file, title = recent.file == file and "Series" or "Other series",
                chapter_label = "Ch. 12", status = "reading" }
        end
        fx.State.rakuyomi = integration
        local attributes = require("libs/libkoreader-lfs").attributes
        require("libs/libkoreader-lfs").attributes = function(path, key)
            if path ~= file and path ~= other then return attributes(path, key) end
        end
        local Home = fx.load_home()
        local build_data_provider = Home.newDataProvider
        local dcfg = { rows = { enabled = { strip = true } }, modules = { strip = {} } }
        local provider = build_data_provider({ browser_cover_badges = {} }, dcfg)
        local expected = { file, "/library/alpha.epub", other, "/library/beta.epub" }
        assert.same(expected, provider:getContinuePaths())
        local books = provider:getBooksForStrip("recently_read", 4, "default", "strip")
        assert.equals(4, #books)
        for index, path in ipairs(expected) do assert.equals(path, books[index].path) end
        assert.equals("Series", books[1].title)
        assert.equals("Ch. 12", books[1].chapter_label)
        assert.equals("Other series", books[3].title)
        assert.equals(file, provider:getFeaturedBook("recently_read", "default").path)
        Home.invalidateBookCache(other, true)
        table.remove(fx.history_items, 2)
        assert.same(expected, provider:getContinuePaths())
        local excluded = build_data_provider({ browser_cover_badges = {},
            rakuyomi = { exclude_from_home = true } }, dcfg)
        assert.same({ "/library/alpha.epub", "/library/beta.epub" }, excluded:getContinuePaths())
    end)

    it("marks retained Home stale and reloads chapter details when its book cache is invalidated", function()
        local recent = { file = "/data/rakuyomi/tmpfs/current.cbz", time = 200, chapter_label = "Ch. 12" }
        local integration = require("modules/library/integrations/rakuyomi")
        integration.getRecentSeries = function() return { recent } end
        integration.getRecentBook = function(series)
            return { path = series.file, title = "Series", chapter_label = series.chapter_label, status = "reading" }
        end
        local Home, internals = fx.load_home()
        local menu = { _zen_home_suspended = true }
        internals.set_home_menu(menu)
        local provider = Home.newDataProvider({ browser_cover_badges = {} }, { modules = {} })
        assert.equals("Ch. 12", provider:getFeaturedBook("recently_read", "default").chapter_label)
        recent = { file = "/data/rakuyomi/tmpfs/next.cbz", time = 300, chapter_label = "Ch. 13" }
        Home.invalidateBookCache(recent.file, true)
        assert.is_true(menu._zen_home_needs_rebuild)
        local book = provider:getFeaturedBook("recently_read", "default")
        assert.equals(recent.file, book.path)
        assert.equals("Ch. 13", book.chapter_label)
    end)

    it("rejects tmpfs books from custom Home sources before cache or metadata lookup", function()
        local temporary = "/library/rakuyomi/tmpfs/current.cbz"
        local is_tmpfs = false
        require("modules/library/integrations/rakuyomi").isTmpfsChapterFile = function(path)
            return is_tmpfs and path == temporary
        end
        local Home = fx.load_home()
        local provider = Home.newDataProvider({ browser_cover_badges = {} }, {
            rows = { order = { "strip" }, enabled = { strip = true } },
            modules = { featured = { path = temporary }, strip = {
                sources = { custom = { paths = { temporary, "/library/chapter.cbz" } } },
            } },
        })
        assert.is_table(provider:getBook(temporary, true))
        local reads = fx.book_info_reads
        is_tmpfs = true
        assert.is_nil(provider:getBook(temporary, true))
        assert.is_nil(provider:getFeaturedBook("custom_featured", "default"))
        assert.equals(reads, fx.book_info_reads)
        for _i, books in ipairs({ provider:getBooksForStrip("custom_strip", 4, "default", "strip"),
                (provider:getStripItemsForPage({ kind = "custom", paths = { temporary, "/library/chapter.cbz" } },
                    4, "default", "strip", 0)) }) do
            assert.equals(1, #books)
            assert.equals("/library/chapter.cbz", books[1].path)
        end
    end)

    it("reuses matching Home stats across provider rebuilds", function()
        local Home = fx.load_home()
        local build_data_provider = Home.newDataProvider
        local dcfg = {
            middle_stats_triplet = { "today_pages", "today_duration", "streak" },
            modules = {},
        }
        local rows = { { id = "stats_triplet", stats_fields = function() return { "today_pages" } end } }
        local first = build_data_provider({ browser_cover_badges = {} }, dcfg)
        local second = build_data_provider({ browser_cover_badges = {} }, dcfg)

        assert.are.equal(12, first:prepareStats(rows).today_pages)
        assert.are.equal(12, second:prepareStats(rows).today_pages)
        assert.are.equal(1, fx.stats_query_count)

        second:prepareStats(rows, true)
        assert.are.equal(2, fx.stats_query_count)
    end)

    it("keeps comic-free goal totals separate from other Home stats", function()
        local Home = fx.load_home()
        local provider = Home.newDataProvider({ browser_cover_badges = {} }, {
            goals = { exclude_cbz_cbr = true, periods = { "daily" } },
            modules = {},
        })
        local function today() return { "today_pages" } end
        local rows = { { id = "stats_triplet", stats_fields = today }, { id = "reading_goals", stats_fields = today } }

        assert.are.equal(12, provider:prepareStats(rows).today_pages)
        assert.are.equal(7, provider.goal_stats.today_pages)
        assert.are.equal(2, fx.stats_query_count)
    end)
end)
