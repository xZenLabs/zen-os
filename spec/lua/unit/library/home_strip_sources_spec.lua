-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Home strips: sources, pages and group drills.
describe("home data and book caches", function()
    local fx = require("fixtures/home_cache")()

    it("loads a tag strip from the tag index without consulting reading history", function()
        local requested_tag
        ZenSpec.replace("common/data/db_bookinfo", {
            getTagBooks = function(tag)
                requested_tag = tag
                return { "/library/alpha.epub" }
            end,
        })
        local Home = fx.load_home()
        local build_data_provider = Home.newDataProvider
        local provider = build_data_provider({ browser_cover_badges = {} }, {
            rows = {
                order = { "strip_tag" },
                enabled = { strip_tag = true },
                max_rows = 1,
            },
            modules = { strip_tag = { tag = "Science" } },
        })

        local books = provider:getBooksForStrip("tag", 4, "default", "strip_tag")

        assert.are.equal("Science", requested_tag)
        assert.are.equal("/library/alpha.epub", books[1].path)
        assert.are.equal(0, fx.history_reload_count)
        assert.are.equal(0, fx.doc_open_count)
    end)

    it("loads a custom strip as metadata-only without opening sidecars", function()
        local Home = fx.load_home()
        local provider = Home.newDataProvider({ browser_cover_badges = {} }, {
            rows = {
                order = { "strip_custom" },
                enabled = { strip_custom = true },
                max_rows = 1,
            },
            modules = {
                strip_custom = { paths = { "/library/alpha.epub" } },
            },
        })

        local books = provider:getBooksForStrip(
            "custom_strip", 4, "default", "strip_custom")

        assert.are.equal("/library/alpha.epub", books[1].path)
        assert.are.equal(0, fx.doc_open_count)
    end)

    it("caps recent strip candidates at 40 without a library fallback walk", function()
        for i = #fx.history_items, 1, -1 do
            table.remove(fx.history_items, i)
        end
        for i = 1, 45 do
            fx.history_items[#fx.history_items + 1] = {
                file = string.format("/library/book-%02d.epub", i),
            }
        end
        ZenSpec.replace("common/books/book_walker", {
            walk = function()
                error("Recent strips must not walk the library")
            end,
        })
        ZenSpec.unload("modules/library/home")
        local Home = fx.load_home()
        local build_data_provider = Home.newDataProvider
        local provider = build_data_provider({ browser_cover_badges = {} }, {
            rows = {
                order = { "strip_recent" },
                enabled = { strip_recent = true },
                max_rows = 1,
            },
            modules = { strip_recent = {} },
        })

        local books = provider:getBooksForStripPage(
            "recently_read", 4, "default", "strip_recent", 10)

        assert.are.equal("/library/book-01.epub", books[1].path)
        -- The unfiltered recent source accepts every status: only visible books are looked up.
        assert.are.equal(4, fx.status_lookup_count)
    end)

    it("requests only visible TBR rows from the persistent index", function()
        local indexed = {
            "/library/tbr-1.epub", "/library/tbr-2.epub", "/library/tbr-3.epub",
            "/library/tbr-4.epub", "/library/tbr-5.epub", "/library/tbr-6.epub",
        }
        local page_calls = {}
        local all_calls = 0
        ZenSpec.replace("common/books/tbr_index", {
            refreshPath = function() end,
            getRevision = function() return 1 end,
            getCount = function() return #indexed end,
            getPage = function(offset, limit)
                page_calls[#page_calls + 1] = { offset = offset, limit = limit }
                local out = {}
                for index = offset + 1, math.min(#indexed, offset + limit) do
                    out[#out + 1] = indexed[index]
                end
                return out, #indexed
            end,
            getAll = function()
                all_calls = all_calls + 1
                return indexed
            end,
            isAuditRunning = function() return false end,
            scheduleAudit = function() return true end,
            cancelAudit = function() end,
        })
        ZenSpec.replace("common/data/db_bookinfo", {
            getTBRIndexCandidates = function() return {} end,
        })
        ZenSpec.fake("ui/uimanager", {
            nextTick = function(_self, fn) fn() end,
        })
        ZenSpec.unload("modules/library/home")

        local Home = fx.load_home()
        local build_data_provider = Home.newDataProvider
        local provider = build_data_provider({
            browser_cover_badges = {},
            group_view = {
                detail_collate = { to_be_read = { to_be_read = "title" } },
                detail_reverse = { to_be_read = { to_be_read = false } },
            },
        }, {
            rows = {
                order = { "strip_tbr" },
                enabled = { strip_tbr = true },
                max_rows = 1,
            },
            modules = { strip_tbr = {} },
        })

        local featured = provider:getFeaturedBook("to_be_read", "default")
        local first = provider:getBooksForStripPage(
            "to_be_read", 4, "default", "strip_tbr", 0)
        local adjacent = provider:getBooksForStripPage(
            "to_be_read", 4, "default", "strip_tbr", 1)

        assert.are.equal("/library/tbr-1.epub", featured.path)
        assert.are.equal("/library/tbr-1.epub", first[1].path)
        assert.are.equal("/library/tbr-2.epub", first[2].path)
        assert.are.equal("/library/tbr-4.epub", first[4].path)
        assert.are.equal("/library/tbr-5.epub", adjacent[1].path)
        assert.are.equal("/library/tbr-6.epub", adjacent[2].path)
        assert.are.equal(2, #adjacent)
        assert.are.same({
            { offset = 0, limit = 1 },
            { offset = 0, limit = 4 },
            { offset = 4, limit = 4 },
        }, page_calls)
        assert.are.equal(0, all_calls)
        assert.are.equal(1, fx.doc_open_count)
    end)

    it("caps TBR strip pages to the first 40 indexed books", function()
        local indexed = {}
        for i = 1, 45 do
            indexed[#indexed + 1] = string.format("/library/tbr-%02d.epub", i)
        end
        ZenSpec.replace("common/books/tbr_index", {
            refreshPath = function() end,
            getCount = function() return #indexed end,
            getPage = function(offset, limit)
                local out = {}
                for i = offset + 1, math.min(#indexed, offset + limit) do
                    out[#out + 1] = indexed[i]
                end
                return out
            end,
            isAuditRunning = function() return false end,
            scheduleAudit = function() return true end,
            cancelAudit = function() end,
        })
        ZenSpec.replace("common/data/db_bookinfo", {
            getTBRIndexCandidates = function() return {} end,
        })
        ZenSpec.fake("ui/uimanager", {
            nextTick = function(_, fn) fn() end,
        })
        ZenSpec.unload("modules/library/home")

        local Home = fx.load_home()
        local build_data_provider = Home.newDataProvider
        local provider = build_data_provider({
            browser_cover_badges = {},
            group_view = {
                detail_collate = { to_be_read = { to_be_read = "title" } },
                detail_reverse = { to_be_read = { to_be_read = false } },
            },
        }, {
            rows = {
                order = { "strip_tbr" },
                enabled = { strip_tbr = true },
                max_rows = 1,
            },
            modules = { strip_tbr = {} },
        })

        local books = provider:getBooksForStripPage(
            "to_be_read", 2, "default", "strip_tbr", 20)

        assert.are.equal("/library/tbr-01.epub", books[1].path)
    end)

    it("resolves favorite state only for strips that display badges", function()
        local Home = fx.load_home()
        local build_data_provider = Home.newDataProvider
        local cfg = { browser_cover_badges = { show_favorite_badge = true } }
        local dcfg = {
            rows = {
                order = { "strip_recent" },
                enabled = { strip_recent = true },
                max_rows = 1,
            },
            modules = { strip_recent = { show_badges = true } },
        }

        local provider = build_data_provider(cfg, dcfg)
        local books = provider:getBooksForStrip("recently_read", 4, "default", "strip_recent")
        assert.is_true(books[1].is_fav)
        assert.are.equal(1, fx.favorite_lookup_count)
    end)

    it("loads Favorites as a first-class strip source", function()
        ZenSpec.replace("readcollection", {
            default_collection_name = "favorites",
            coll = {
                favorites = {
                    archived = { file = "/archive/old.epub", order = 0 },
                    a = { file = "/library/alpha.epub", order = 2 },
                    b = { file = "/library/beta.epub", order = 1 },
                },
            },
            coll_settings = {},
        })
        local Home = fx.load_home()
        local provider = Home.newDataProvider({ browser_cover_badges = {} }, {
            rows = { order = { "strip" }, enabled = { strip = true } },
            modules = { strip = {} },
        })

        local books, adjacent = provider:getStripItemsForPage(
            { kind = "favorites" }, 1, "default", "strip", 0)
        assert.are.equal("/library/beta.epub", books[1].path)
        assert.is_true(adjacent)
    end)

    it("loads Kindle books as a cached first-class strip source", function()
        local list_calls = 0
        ZenSpec.replace("modules/library/integrations/kindle_library", {
            getBookPaths = function()
                list_calls = list_calls + 1
                return {
                    "/mnt/us/documents/alpha.kfx",
                    "/mnt/us/documents/beta.kfx",
                }
            end,
        })
        local Home = fx.load_home()
        local provider = Home.newDataProvider({ browser_cover_badges = {} }, {
            rows = { order = { "strip" }, enabled = { strip = true } },
            modules = { strip = {} },
        })

        local books, adjacent = provider:getStripItemsForPage(
            { kind = "kindle" }, 1, "default", "strip", 0)
        assert.are.equal("/mnt/us/documents/alpha.kfx", books[1].path)
        assert.is_true(adjacent)

        assert.is_true(provider:shiftStripItems(
            { kind = "kindle" }, 1, "default", "next", "strip"))
        books = provider:getStripItemsForPage(
            { kind = "kindle" }, 1, "default", "strip", 0)
        assert.are.equal("/mnt/us/documents/beta.kfx", books[1].path)
        assert.are.equal(1, list_calls)
    end)

    it("paginates Continue in recent-read order while excluding finished and unstarted books", function()
        local statuses = { "reading", "complete", "new", "reading", "abandoned", "reading" }
        fx.history_items = {}
        for index, status in ipairs(statuses) do
            local path = "/library/" .. index .. ".epub"
            fx.history_items[index] = { file = path }
            statuses[path] = status
        end
        require("readhistory").hist = fx.history_items
        require("common/books/book_status").getFileStatusData = function(path)
            return { effective_status = statuses[path], percent_finished = 0.25 }
        end
        local Home = fx.load_home()
        local provider = Home.newDataProvider({ browser_cover_badges = {} }, {
            rows = { order = { "strip" }, enabled = { strip = true } }, modules = { strip = {} },
        })
        assert.same({ "/library/1.epub", "/library/4.epub", "/library/6.epub" }, provider:getContinuePaths())
        local source = { kind = "continue" }
        local books, adjacent = provider:getStripItemsForPage(source, 2, "reverse", "strip", 0)
        assert.are.equal("/library/1.epub", books[1].path)
        assert.are.equal("/library/4.epub", books[2].path)
        assert.is_true(adjacent)
        assert.same({ total = 3, total_pages = 2, current_page = 1 },
            provider:getStripPageInfo(source, 2, "reverse", "strip"))
        assert.is_true(provider:shiftStripItems(source, 2, "reverse", "next", "strip"))
        books = provider:getStripItemsForPage(source, 2, "reverse", "strip", 0)
        assert.are.equal(1, #books)
        assert.are.equal("/library/6.epub", books[1].path)
        assert.are.equal(2, provider:getStripPageInfo(source, 2, "reverse", "strip").current_page)
        assert.are.equal(1, fx.history_reload_count)
    end)

    it("fills the Discover, Recently added, Finished this year and Pick back up book lists", function()
        local status = { ["/library/reading.epub"] = "reading", ["/library/done.epub"] = "complete",
            ["/library/stale.epub"] = "reading", ["/library/dropped.epub"] = "complete" }
        local indexed = { "/library/newest.epub", "/elsewhere/gone.epub", "/library/reading.epub",
            "/library/done.epub", "/library/unread.epub" }
        local index_reads, finished_year = 0, nil
        ZenSpec.replace("common/data/db_bookinfo", { getIndexedFiles = function()
            index_reads = index_reads + 1
            return indexed
        end })
        ZenSpec.replace("common/data/db_library", { finishedIn = function(year)
            finished_year = year
            return { { file = "/library/done.epub", modified = "today" }, { file = "/library/dropped.epub" } }
        end })
        local now = os.time()
        fx.history_items = {
            { file = "/library/reading.epub", time = now - 86400 },
            { file = "/library/stale.epub", time = now - 20 * 86400 },
            { file = "/library/dropped.epub", time = now - 30 * 86400 },
            { file = "/elsewhere/gone.epub", time = now - 40 * 86400 },
        }
        require("readhistory").hist = fx.history_items
        require("common/books/book_status").getFileStatusData = function(path)
            return { effective_status = status[path] or "new" }
        end
        local Home = fx.load_home()
        local provider = Home.newDataProvider({ browser_cover_badges = {} }, {
            rows = { order = { "discover" }, enabled = { discover = true } }, modules = {},
        })

        -- Newest file first, without what left the library.
        assert.same({ "/library/newest.epub", "/library/reading.epub", "/library/done.epub" },
            provider:getWidgetPaths("recently_added", 3))
        assert.same({ "/library/done.epub", "/library/dropped.epub" }, provider:getWidgetPaths("finished_year", 12))
        assert.equals(tonumber(os.date("%Y")), finished_year)
        -- In progress, last opened over two weeks ago.
        assert.same({ "/library/stale.epub" }, provider:getWidgetPaths("pick_back_up", 12))
        -- Discover: books not started, the same on a rebuild, kept without another read of the index.
        local discover = provider:getWidgetPaths("discover", 12)
        table.sort(discover)
        assert.same({ "/library/newest.epub", "/library/unread.epub" }, discover)
        provider:getWidgetPaths("discover", 12)
        assert.equals(2, index_reads)
        provider:reshuffleDiscover()
        assert.equals(2, #provider:getWidgetPaths("discover", 12))
        assert.equals(3, index_reads)
    end)

    it("loads a named status as a first-class strip source", function()
        local requested
        ZenSpec.replace("common/books/tbr_index", {
            getByStatuses = function(statuses)
                requested = statuses
                return { "/library/alpha.epub" }
            end,
        })
        local Home = fx.load_home()
        local provider = Home.newDataProvider({ browser_cover_badges = {} }, {
            rows = { order = { "strip" }, enabled = { strip = true } },
            modules = { strip = {} },
        })

        local books = provider:getStripItemsForPage(
            { kind = "status", value = "complete" }, 4, "default", "strip", 0)
        assert.same({ complete = true }, requested)
        assert.are.equal("/library/alpha.epub", books[1].path)
    end)

    it("includes subfolders in folder strip sources", function()
        ZenSpec.replace("libs/libkoreader-lfs", {
            attributes = function(path, key)
                local mode = path:match("%.epub$") and "file" or "directory"
                if key == "mode" then return mode end
                return { mode = mode, modification = 1 }
            end,
        })
        ZenSpec.replace("document/documentregistry", {
            hasProvider = function() return true end,
        })
        ZenSpec.replace("apps/filemanager/filemanager", {
            instance = {
                file_chooser = {
                    genItemTableFromPath = function(_self, path)
                        if path == "/library/Subfolder" then
                            return {{
                                path = path .. "/nested.epub",
                                attr = { mode = "file" },
                            }}
                        end
                        return {
                            { text = "..", is_go_up = true,
                                attr = { mode = "directory" } },
                            { text = "Subfolder/", path = path .. "/Subfolder",
                                attr = { mode = "directory" } },
                            { path = path .. "/alpha.epub", attr = { mode = "file" } },
                        }
                    end,
                },
            },
        })
        local Home = fx.load_home()
        local provider = Home.newDataProvider({ browser_cover_badges = {} }, {
            rows = { order = { "strip" }, enabled = { strip = true } },
            modules = { strip = {} },
        })
        local source = { kind = "folder", value = "/library" }

        local items = provider:getStripItemsForPage(
            source, 4, "default", "strip", 0)
        assert.are.equal(2, #items)
        assert.is_true(items[1].is_folder)
        assert.are.equal("Subfolder", items[1].group_label)
        assert.are.equal("/library/alpha.epub", items[2].path)
        assert.are.same({ total = 2, total_pages = 2, current_page = 1 },
            provider:getStripPageInfo(source, 1, "default", "strip", 0))

        source.drill = { label = "Subfolder", path = "/library/Subfolder" }
        items = provider:getStripItemsForPage(source, 4, "default", "strip", 0)
        assert.are.equal("/library/Subfolder/nested.epub", items[1].path)
        assert.are.same({ total = 1, total_pages = 1, current_page = 1 },
            provider:getStripPageInfo(source, 1, "default", "strip", 0))
    end)

    it("refreshes cached book statuses when the file-update setting changes", function()
        local cfg = { group_view = { file_updates_as_new = true }, browser_cover_badges = { dim_finished_books = true } }
        local Home = fx.load_home()
        local build = Home.newDataProvider
        local dcfg = {
            rows = { order = { "strip" }, enabled = { strip = true } },
            modules = { strip = {} },
        }
        local source = { kind = "custom", paths = { "/library/alpha.epub" } }
        fx.resolved_status = "new"
        local books = build(cfg, dcfg):getStripItemsForPage(source, 4, "default", "strip", 0)
        assert.are.equal("new", books[1].status)

        cfg.group_view.file_updates_as_new = false
        fx.resolved_status = "complete"
        books = build(cfg, dcfg):getStripItemsForPage(source, 4, "default", "strip", 0)
        assert.are.equal("complete", books[1].status)
        assert.are.equal(2, fx.doc_open_count)

        cfg.group_view.file_updates_as_new = true
        fx.resolved_status = "new"
        books = build(cfg, dcfg):getStripItemsForPage(source, 4, "default", "strip", 0)
        assert.are.equal("new", books[1].status)
    end)

    it("prefers authoritative status for dimming over cached metadata", function()
        fx.resolved_status = "complete"
        ZenSpec.replace("ui/widget/booklist", {
            hasBookInfoCache = function() return true end,
            getBookInfo = function()
                return { status = "reading", percent_finished = 0.25 }
            end,
        })
        local Home = fx.load_home()
        local provider = Home.newDataProvider({
            browser_cover_badges = { dim_finished_books = true },
        }, {
            rows = { order = { "strip" }, enabled = { strip = true } },
            modules = { strip = {} },
        })

        local books = provider:getStripItemsForPage({
            kind = "custom", paths = { "/library/alpha.epub" },
        }, 4, "default", "strip", 0)

        assert.are.equal("complete", books[1].status)
        assert.are.equal(1, fx.doc_open_count)
    end)

    it("keeps the final strip page partial before wrapping", function()
        local favorites = {}
        for i = 1, 6 do
            favorites[tostring(i)] = {
                file = "/library/book-" .. tostring(i) .. ".epub",
                order = i,
            }
        end
        ZenSpec.replace("readcollection", {
            default_collection_name = "favorites",
            coll = { favorites = favorites },
            coll_settings = {},
        })
        local Home = fx.load_home()
        local provider = Home.newDataProvider({ browser_cover_badges = {} }, {
            rows = { order = { "strip" }, enabled = { strip = true } },
            modules = { strip = {} },
        })
        local source = { kind = "favorites" }

        assert.is_true(provider:shiftStripItems(source, 4, "default", "next", "strip"))
        local partial = provider:getStripItemsForPage(source, 4, "default", "strip", 0)
        assert.are.same({ "/library/book-5.epub", "/library/book-6.epub" }, {
            partial[1].path,
            partial[2].path,
        })
        assert.are.equal(2, #partial)

        assert.is_true(provider:shiftStripItems(source, 4, "default", "next", "strip"))
        local restarted = provider:getStripItemsForPage(source, 4, "default", "strip", 0)
        assert.are.same({
            "/library/book-1.epub",
            "/library/book-2.epub",
            "/library/book-3.epub",
            "/library/book-4.epub",
        }, {
            restarted[1].path,
            restarted[2].path,
            restarted[3].path,
            restarted[4].path,
        })
    end)

    it("keeps the final recent strip page partial before wrapping", function()
        for i = #fx.history_items, 1, -1 do
            table.remove(fx.history_items, i)
        end
        for i = 1, 6 do
            fx.history_items[#fx.history_items + 1] = {
                file = "/library/recent-" .. tostring(i) .. ".epub",
            }
        end
        local Home = fx.load_home()
        local provider = Home.newDataProvider({ browser_cover_badges = {} }, {
            rows = { order = { "strip_recent" }, enabled = { strip_recent = true } },
            modules = { strip_recent = {} },
        })

        assert.is_true(provider:shiftStrip(
            "recently_read", 4, "default", "next", "strip_recent"))
        local partial = provider:getBooksForStripPage(
            "recently_read", 4, "default", "strip_recent", 0)
        assert.are.same({ "/library/recent-5.epub", "/library/recent-6.epub" }, {
            partial[1].path,
            partial[2].path,
        })
        assert.are.equal(2, #partial)

        assert.is_true(provider:shiftStrip(
            "recently_read", 4, "default", "next", "strip_recent"))
        local restarted = provider:getBooksForStripPage(
            "recently_read", 4, "default", "strip_recent", 0)
        assert.are.same({
            "/library/recent-1.epub",
            "/library/recent-2.epub",
            "/library/recent-3.epub",
            "/library/recent-4.epub",
        }, {
            restarted[1].path,
            restarted[2].path,
            restarted[3].path,
            restarted[4].path,
        })
    end)

    it("restores the active strip page across provider rebuilds", function()
        ZenSpec.replace("readcollection", {
            default_collection_name = "favorites",
            coll = {
                favorites = {
                    a = { file = "/library/alpha.epub", order = 2 },
                    b = { file = "/library/beta.epub", order = 1 },
                },
            },
            coll_settings = {},
        })
        local Home = fx.load_home()
        local build_data_provider = Home.newDataProvider
        local dcfg = {
            rows = { order = { "strip" }, enabled = { strip = true } },
            modules = { strip = {} },
        }
        local first = build_data_provider({ browser_cover_badges = {} }, dcfg)

        assert.is_true(first:shiftStripItems(
            { kind = "favorites" }, 1, "default", "next", "strip"))
        local restored = build_data_provider(
            { browser_cover_badges = {} }, dcfg, first:getStripPageState())
        local books = restored:getStripItemsForPage(
            { kind = "favorites" }, 1, "default", "strip", 0)

        assert.are.equal("/library/alpha.epub", books[1].path)
    end)

    it("restores a collection drill from its remembered label", function()
        ZenSpec.replace("readcollection", {
            coll = {
                Adventure = {
                    archived = { file = "/archive/old.epub", order = 0 },
                    a = { file = "/library/alpha.epub", order = 1 },
                    b = { file = "/library/beta.epub", order = 2 },
                },
            },
            coll_settings = {},
        })
        local Home = fx.load_home()
        local provider = Home.newDataProvider({ browser_cover_badges = {} }, {
            rows = { order = { "strip" }, enabled = { strip = true } },
            modules = { strip = {} },
        })

        local books = provider:getStripItemsForPage({
            kind = "collections",
            drill = { label = "Adventure" },
        }, 4, "default", "strip", 0)

        assert.are.equal(2, #books)
        assert.are.equal("/library/alpha.epub", books[1].path)
    end)

    it("reports a remembered group that no longer exists", function()
        local groups = {
            { author = "Brandon Sanderson", files = { "/library/alpha.epub" } },
            { author = "Robert Jordan", files = { "/library/alpha.epub" } },
        }
        ZenSpec.replace("common/data/db_bookinfo", {
            getGroupedByAuthor = function() return groups end,
        })
        local Home = fx.load_home()
        local provider = Home.newDataProvider({ browser_cover_badges = {} }, {
            rows = { order = { "strip" }, enabled = { strip = true } },
            modules = { strip = {} },
        })
        local function missing(drill)
            return provider:isStripGroupMissing({ kind = "authors", drill = drill })
        end

        assert.is_true(missing({ label = "Robert Jordan\nBrandon Sanderson" }))
        assert.is_false(missing({ label = "Robert Jordan" }))
        assert.is_false(missing({ label = "Just opened", files = {} }))
        assert.is_false(missing(nil))

        -- Nothing indexed (yet) says nothing about the group.
        groups = {}
        provider = Home.newDataProvider({ browser_cover_badges = {} }, {
            rows = { order = { "strip" }, enabled = { strip = true } },
            modules = { strip = {} },
        })
        assert.is_false(missing({ label = "Robert Jordan" }))
    end)

    it("sorts Authors strip stacks like the Authors page", function()
        ZenSpec.replace("common/data/db_bookinfo", {
            getGroupedByAuthor = function()
                return {
                    { author = "Aaron Zulu", files = { "/library/alpha.epub" } },
                    { author = "Zoe Alpha", files = { "/library/beta.epub" } },
                }
            end,
        })
        local Home = fx.load_home()
        local cfg = {
            browser_cover_badges = {},
            group_view = {
                authors_collate = "authors_last",
                group_reverse = { authors = false },
            },
        }
        local provider = Home.newDataProvider(cfg, {
            rows = { order = { "strip" }, enabled = { strip = true } },
            modules = { strip = {} },
        })

        local groups = provider:getStripItemsForPage(
            { kind = "authors" }, 4, "default", "strip", 0)

        assert.are.same({ "Zoe Alpha", "Aaron Zulu" }, {
            groups[1].group_label,
            groups[2].group_label,
        })

        cfg.group_view.group_reverse.authors = true
        groups = provider:getStripItemsForPage(
            { kind = "authors" }, 4, "default", "strip", 0)
        assert.are.same({ "Aaron Zulu", "Zoe Alpha" }, {
            groups[1].group_label,
            groups[2].group_label,
        })
    end)

    it("returns tag stacks and drills into their books", function()
        ZenSpec.replace("common/data/db_bookinfo", {
            getGroupedByTags = function()
                return {{
                    tag = "Science",
                    files = { "/library/alpha.epub", "/library/beta.epub" },
                }}
            end,
        })
        local Home = fx.load_home()
        local provider = Home.newDataProvider({ browser_cover_badges = {} }, {
            rows = { order = { "strip" }, enabled = { strip = true } },
            modules = { strip = {} },
        })

        local groups = provider:getStripItemsForPage(
            { kind = "tags" }, 4, "default", "strip", 0)
        assert.is_true(groups[1].is_group)
        assert.are.equal("Science", groups[1].group_label)
        assert.are.equal(2, groups[1].group_count)

        local books = provider:getStripItemsForPage({
            kind = "tags",
            drill = { label = "Science" },
        }, 4, "default", "strip", 0)
        assert.are.equal(2, #books)
        assert.is_nil(books[1].is_group)
    end)

    it("groups series in Home tag books and restores a series drill", function()
        local tagged = { "/library/alpha.epub", "/library/beta.epub", "/library/solo.epub" }
        ZenSpec.replace("common/data/db_bookinfo", {
            getGroupedByTags = function()
                return { { tag = "Science", files = tagged } }
            end,
            getTagBooks = function() return tagged end,
            getLightMetadata = function()
                return {
                    [tagged[1]] = { series = "Saga", series_index = 2 },
                    [tagged[2]] = { series = "Saga", series_index = 1 },
                }
            end,
            groupPathsBySeries = fx.group_paths_by_series,
        })
        local Home = fx.load_home()
        local provider = Home.newDataProvider({
            features = { automatic_series_grouping = true },
            browser_cover_badges = {},
        }, {
            rows = { order = { "strip" }, enabled = { strip = true } },
            modules = { strip = {} },
        })

        local tag = { kind = "tags", drill = { label = "Science" } }
        local books = provider:getStripItemsForPage(tag, 4, "default", "strip", 0)
        assert.are.equal(2, #books)
        assert.are.equal("Saga", books[1].group_label)
        assert.are.same({ tagged[2], tagged[1] }, books[1].group_files)
        local series = provider:getStripItemsForPage({
            kind = "tags",
            drill = { label = "Saga", series = true, parent = { label = "Science" } },
        }, 4, "default", "strip", 0)
        assert.are.same({ tagged[2], tagged[1] }, {
            series[1].path, series[2].path,
        })
        local direct = provider:getStripItemsForPage(
            { kind = "tag", value = "Science" }, 4, "default", "strip", 0)
        assert.are.equal("Saga", direct[1].group_label)
    end)

    it("returns language stacks and drills into their books", function()
        ZenSpec.replace("common/data/db_bookinfo", {
            getGroupedByLanguage = function()
                return {{
                    language = "en",
                    files = { "/library/alpha.epub", "/library/beta.epub" },
                }}
            end,
        })
        local Home = fx.load_home()
        local provider = Home.newDataProvider({ browser_cover_badges = {} }, {
            rows = { order = { "strip" }, enabled = { strip = true } },
            modules = { strip = {} },
        })

        local groups = provider:getStripItemsForPage(
            { kind = "languages" }, 4, "default", "strip", 0)
        assert.is_true(groups[1].is_group)
        assert.are.equal("English", groups[1].group_label)
        assert.are.equal(2, groups[1].group_count)

        local books = provider:getStripItemsForPage({
            kind = "languages",
            drill = { label = "English" },
        }, 4, "default", "strip", 0)
        assert.are.equal(2, #books)
        assert.is_nil(books[1].is_group)
    end)
end)
