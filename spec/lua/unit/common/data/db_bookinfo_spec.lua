-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

describe("book info grouping cache", function()
    local exec_calls
    local DbBookInfo
    local now_value
    local limit_group_cache
    local prepared_queries
    local kindle_paths
    local kindle_metadata

    before_each(function()
        exec_calls = 0
        now_value = 0
        limit_group_cache = false
        prepared_queries = {}
        kindle_paths = {}
        kindle_metadata = {}
        ZenSpec.replace("common/data/memory_policy", {
            limitGroupCache = function() return limit_group_cache end,
        })
        ZenSpec.replace("libs/libkoreader-lfs", {
            attributes = function(path, key)
                local attr
                if path == "/settings/bookinfo.sqlite3" then
                    attr = { size = 100, modification = 200, mode = "file" }
                elseif path == "/settings/bookinfo.sqlite3-wal" then
                    attr = nil
                else
                    attr = { size = 10, modification = 20, mode = "file" }
                end
                return key and attr and attr[key] or attr
            end,
        })
        ZenSpec.replace("common/core/paths", {
            getHomeDir = function() return "/books" end,
            normPath = function(path) return path end,
            isInHomeDir = function() return true end,
        })
        ZenSpec.replace("ui/data/isolanguage", {
            getBCPLanguageTag = function(_self, code)
                return code == "eng" and "en" or code
            end,
        })
        ZenSpec.replace("modules/library/integrations/kindle_library", {
            getBookPaths = function() return kindle_paths end,
        })
        ZenSpec.replace("bookinfomanager", {
            db_location = "/settings/bookinfo.sqlite3",
            db_conn = {
                prepare = function(_self, sql)
                    local query = { sql = sql, binds = {}, rows = {} }
                    prepared_queries[#prepared_queries + 1] = query
                    return {
                        bind = function(_stmt, ...)
                            query.binds = { ... }
                        end,
                        step = function()
                            return table.remove(query.rows, 1)
                        end,
                        clearbind = function() end,
                        reset = function() end,
                        close = function() end,
                    }
                end,
                exec = function(_self, sql)
                    exec_calls = exec_calls + 1
                    if sql:find("title, authors, series", 1, true) then
                        return {
                            { "/books/", "/books/" },
                            { "a.epub", "b.epub" },
                            { "Title A", "Title B" },
                            { "Author A", "Author B" },
                            { "Series A", "Series B" },
                            { 2, 1 },
                            { "Tag A", "Tag B" },
                        }
                    end
                    if sql:find("filename, language", 1, true) then
                        return {
                            { "/books/", "/books/", "/books/" },
                            { "a.epub", "b.epub", "c.epub" },
                            { " en ", "eng", "fr" },
                        }
                    end
                    return {
                        { "/books/", "/books/" },
                        { "a.epub", "b.epub" },
                        { "Author A", "Author B" },
                    }
                end,
            },
            openDbConnection = function() end,
            getBookInfo = function(_self, path) return kindle_metadata[path] end,
        })
        ZenSpec.replace("readhistory", {
            hist = { { file = "/books/b.epub" } },
        })
        ZenSpec.replace("common/core/zen_logger", {
            now = function() return now_value end,
            new = function()
                return {
                    measure = function() end,
                    warn = function() end,
                    info = function() end,
                    dbg = function() end,
                }
            end,
        })
        ZenSpec.unload("common/books/book_sources")
        ZenSpec.unload("common/books/book_sources_kindle")
        ZenSpec.unload("common/data/db_bookinfo")
        DbBookInfo = require("common/data/db_bookinfo")
    end)


    it("only groups a sole series when requested and it contains multiple books", function()
        local files = { "/books/b.epub", "/books/a.epub" }
        local metadata = {
            [files[1]] = { series = "Saga", series_index = 2 },
            [files[2]] = { series = "Saga", series_index = 1 },
        }

        assert.are.same(files, DbBookInfo.groupPathsBySeries(files, metadata))
        assert.are.same({ { series = "Saga", files = { files[2], files[1] } } },
            DbBookInfo.groupPathsBySeries(files, metadata, true))
        assert.are.same({ files[1] }, DbBookInfo.groupPathsBySeries({ files[1] }, metadata, true))
    end)

    it("reuses group shapes until explicitly invalidated", function()
        local first = DbBookInfo.getGroupedByAuthor()
        local second = DbBookInfo.getGroupedByAuthor()

        assert.are.equal(1, exec_calls)
        assert.are.equal(first, second)
        assert.are.same({ hits = 1, misses = 1 }, DbBookInfo.getCacheStats())

        DbBookInfo.invalidate()
        DbBookInfo.getGroupedByAuthor()

        assert.are.equal(2, exec_calls)
        assert.are.same({ hits = 1, misses = 2 }, DbBookInfo.getCacheStats())
    end)

    it("keeps unchanged group shapes warm across normal tab-switch intervals", function()
        local first = DbBookInfo.getGroupedByAuthor()
        now_value = 31
        local after_thirty_seconds = DbBookInfo.getGroupedByAuthor()

        assert.are.equal(first, after_thirty_seconds)
        assert.are.equal(1, exec_calls)

        now_value = 301
        DbBookInfo.getGroupedByAuthor()
        assert.are.equal(2, exec_calls)
    end)

    it("retains only the most recent full grouping on constrained devices", function()
        limit_group_cache = true
        DbBookInfo.getGroupedByAuthor()
        DbBookInfo.getGroupedBySeries()
        DbBookInfo.getGroupedByAuthor()

        assert.are.equal(3, exec_calls)
    end)

    it("returns one tag's books from the cached tag groups", function()
        local groups = DbBookInfo.getGroupedByTags()
        local files = DbBookInfo.getTagBooks(groups[1].tag)

        assert.are.same(groups[1].files, files)
        assert.are.equal(1, exec_calls)
    end)

    it("combines equivalent language codes", function()
        local groups = DbBookInfo.getGroupedByLanguage()

        assert.are.same({
            { language = "en", files = { "/books/a.epub", "/books/b.epub" } },
            { language = "fr", files = { "/books/c.epub" } },
        }, groups)
        assert.are.equal(1, exec_calls)
    end)

    it("includes Kindle virtual library metadata in every group view", function()
        local path = "/kindle-cache/book.epub"
        kindle_paths = { path }
        kindle_metadata[path] = {
            title = "Kindle Book",
            authors = "Kindle Author",
            series = "Kindle Saga",
            series_index = 2,
            language = "en-US",
            keywords = "Adventure, Fiction",
        }

        local authors = DbBookInfo.getGroupedByAuthor()
        local series = DbBookInfo.getGroupedBySeries()
        local languages = DbBookInfo.getGroupedByLanguage()
        local tags = DbBookInfo.getGroupedByTags()
        local metadata = DbBookInfo.getLightMetadata()

        assert.are.same({ path }, authors[#authors].files)
        assert.are.equal("Kindle Author", authors[#authors].author)
        assert.are.equal(path, series[#series].items[1].file)
        assert.are.equal("Kindle Saga", series[#series].series)
        assert.are.same({ "/books/a.epub", "/books/b.epub", path }, languages[1].files)
        assert.are.equal("en", languages[1].language)
        assert.are.same({ path }, tags[1].files)
        assert.are.equal("Adventure", tags[1].tag)
        assert.are.equal("Kindle Book", metadata[path].title)
    end)

    it("includes registered book sources and rebuilds groups when they change", function()
        local path = "/books/cloud-1.epub"
        local books = {}
        local BookSources = require("common/books/book_sources")
        BookSources.register("cloud", { books = function() return books end })
        local before = DbBookInfo.getGroupedByAuthor()

        books = { { file = path, info = { title = "Cloud Book", authors = "Cloud Author",
            series = "Cloud Saga", series_index = 1 } } }
        BookSources.changed()
        local authors = DbBookInfo.getGroupedByAuthor()
        local series = DbBookInfo.getGroupedBySeries()

        assert.are_not.equal(before, authors)
        assert.are.equal("Cloud Author", authors[#authors].author)
        assert.are.same({ path }, authors[#authors].files)
        assert.are.equal("Cloud Saga", series[#series].series)
        assert.are.equal("Cloud Book", DbBookInfo.getLightMetadata()[path].title)
    end)

    it("does not add a source's book that the database already lists", function()
        require("common/books/book_sources").register("dup", {
            books = function()
                return { { file = "/books/a.epub", info = { authors = "Other Author" } } }
            end,
        })
        for _i, group in ipairs(DbBookInfo.getGroupedByAuthor()) do
            assert.are_not.equal("Other Author", group.author)
        end
    end)

    it("lists every indexed file newest first, then the sources' books it lacks, without touching the files", function()
        local sql
        require("bookinfomanager").db_conn.exec = function(_self, query)
            sql = query
            return { { "/books/", "/books/", "/gone/" }, { "new.epub", "old.epub", "lost.epub" } }
        end
        ZenSpec.stub(require("libs/libkoreader-lfs"), { attributes = function() error("stat") end })
        require("common/books/book_sources").register("cloud", { books = function()
            return { { file = "/books/old.epub", info = {} }, { file = "/books/cloud.epub", info = {} } }
        end })

        assert.are.same({ "/books/new.epub", "/books/old.epub", "/gone/lost.epub", "/books/cloud.epub" },
            DbBookInfo.getIndexedFiles())
        assert.is_truthy(sql:find("in_progress = 0 ORDER BY filemtime DESC", 1, true))
    end)

    it("splits comma-separated authors and lines without duplicating a book or splitting suffixes", function()
        require("bookinfomanager").db_conn.exec = function()
            return { { "/books/" }, { "poems.epub" },
                { "Edgar Allan Poe, Thomas C. Foster\nEdgar Allan Poe, Martin Luther King, Jr." } }
        end
        assert.are.same({
            { author = "Edgar Allan Poe", files = { "/books/poems.epub" } },
            { author = "Martin Luther King, Jr.", files = { "/books/poems.epub" } },
            { author = "Thomas C. Foster", files = { "/books/poems.epub" } },
        }, DbBookInfo.getGroupedByAuthor())
    end)

    it("lists a book under each author and preserves commas in surname-first libraries", function()
        ZenSpec.replace("config/manager", { get = function()
            return { metadata = { author_surname_first = true } }
        end })
        require("bookinfomanager").db_conn.exec = function()
            return {
                { "/books/", "/books/", "/books/", "/books/" },
                { "eye.epub", "memory.epub", "left-hand.epub", "blank.epub" },
                { "Robert Jordan", "Robert Jordan\n Brandon Sanderson \r\n\nRobert Jordan",
                    "Le Guin, Ursula K.", " \n " },
            }
        end
        require("common/books/book_sources").register("cloud", { books = function()
            return {
                { file = "/books/cloud-1.epub", info = { authors = { "Brandon Sanderson", "Janci Patterson" } } },
                { file = "/books/cloud-2.epub", info = { authors = "Robert Jordan\nTeresa Patterson" } },
            }
        end })

        assert.are.same({
            { author = "Brandon Sanderson", files = { "/books/memory.epub", "/books/cloud-1.epub" } },
            { author = "Janci Patterson", files = { "/books/cloud-1.epub" } },
            { author = "Le Guin, Ursula K.", files = { "/books/left-hand.epub" } },
            { author = "Robert Jordan", files = { "/books/eye.epub", "/books/memory.epub", "/books/cloud-2.epub" } },
            { author = "Teresa Patterson", files = { "/books/cloud-2.epub" } },
        }, DbBookInfo.getGroupedByAuthor())
    end)

    it("loads lightweight sorting metadata in one batch", function()
        local metadata = DbBookInfo.getLightMetadata()

        assert.are.equal("Title A", metadata["/books/a.epub"].title)
        assert.are.equal("Author A", metadata["/books/a.epub"].authors)
        assert.are.equal("Series B", metadata["/books/b.epub"].series)
        assert.are.equal(1, metadata["/books/b.epub"].series_index)
        assert.are.equal(1, exec_calls)
    end)

    it("skips per-book stats when building library-wide sort metadata", function()
        local lfs = require("libs/libkoreader-lfs")
        local attributes = lfs.attributes
        local book_stats = 0
        lfs.attributes = function(path, key)
            if path:find("%.epub$") then book_stats = book_stats + 1 end
            return attributes(path, key)
        end

        local metadata = DbBookInfo.getLightMetadata()

        assert.are.equal("Title A", metadata["/books/a.epub"].title)
        assert.are.equal(0, book_stats)
    end)

    it("prepares one blob-less metadata statement per connection", function()
        local columns = {
            "directory", "filename", "filesize", "filemtime", "in_progress", "unsupported",
            "cover_fetched", "has_meta", "has_cover", "cover_sizetag", "ignore_meta",
            "ignore_cover", "pages", "title", "authors", "series", "series_index",
            "language", "keywords", "description", "cover_w", "cover_h",
            "cover_bb_type", "cover_bb_stride", "cover_bb_data",
        }
        local manager = require("bookinfomanager")
        manager.get_stmt = {
            _header = function(_self, header)
                for index, name in ipairs(columns) do header[index] = name end
            end,
        }

        local first = DbBookInfo.getMetadataStatement(manager)
        local second = DbBookInfo.getMetadataStatement(manager)

        assert.is_not_nil(first)
        assert.are.equal(first, second)
        assert.are.equal(1, #prepared_queries)
        assert.is_nil(prepared_queries[1].sql:find("cover_bb", 1, true))
        assert.matches("cover_w,cover_h FROM bookinfo WHERE directory=%? AND filename=%?",
            prepared_queries[1].sql)

        columns[14] = "renamed"
        manager.db_conn = setmetatable({}, { __index = manager.db_conn })
        assert.is_nil(DbBookInfo.getMetadataStatement(manager))
        manager.get_stmt = nil
    end)

    it("loads and caches one directory with bound normalized paths", function()
        local conn = require("bookinfomanager").db_conn
        local original_prepare = conn.prepare
        conn.prepare = function(self, sql)
            local stmt = original_prepare(self, sql)
            local query = prepared_queries[#prepared_queries]
            query.rows = {
                { "/books/folder/", "a.epub", "Title A", "Author A", "Series A", 2, "Tag A" },
            }
            return stmt
        end

        local first = DbBookInfo.getLightMetadata("/books/folder")
        local second = DbBookInfo.getLightMetadata("/books/folder/")

        assert.are.equal("Title A", first["/books/folder/a.epub"].title)
        assert.are.equal("Author A", first["/books/folder/a.epub"].authors)
        assert.are.equal("Tag A", first["/books/folder/a.epub"].keywords)
        assert.are.equal(first, second)
        assert.are.equal(1, #prepared_queries)
        assert.matches("WHERE directory = %? OR directory = %? OR directory = %?",
            prepared_queries[1].sql)
        assert.are.same({ "/books/folder/", "/books/folder/", "/books/folder/" },
            prepared_queries[1].binds)
        assert.are.equal(0, exec_calls)
    end)

    it("binds directory text instead of interpolating it into SQL", function()
        DbBookInfo.getLightMetadata("/books/O'Brien")

        assert.are.equal(1, #prepared_queries)
        assert.is_nil(prepared_queries[1].sql:find("O'Brien", 1, true))
        assert.are.equal("/books/O'Brien/", prepared_queries[1].binds[1])
    end)

    it("queries raw and normalized Android directory aliases", function()
        require("common/core/paths").normPath = function(path)
            return path:gsub("^/sdcard/", "/storage/emulated/0/")
        end

        DbBookInfo.getLightMetadata("/sdcard/folder")

        assert.are.same({
            "/sdcard/folder/", "/storage/emulated/0/folder/", "/sdcard/folder/",
        }, prepared_queries[1].binds)
    end)

    it("adds paths and keywords to statistics books by exact title and authors in one scan", function()
        local scans, stats = {}, {}
        package.loaded["bookinfomanager"].db_conn.exec = function(_self, sql)
            scans[#scans + 1] = sql
            -- NULL keywords leave holes in the column.
            return {
                { "Dune", "Dune", "Emma", "Emma", "Other" }, { "Frank Herbert", "Frank Herbert", "", "Jane Austen", "" },
                { "Science Fiction, Classics", nil, "Anonymous", "Romance\nClassics", "Poetry" },
                { "/gone/", "/books/", "/books/", "/books/", "/books/" },
                { "dune.epub", "dune.epub", "emma-anon.epub", "emma.epub", "other.epub" },
            }
        end
        package.loaded["libs/libkoreader-lfs"].attributes = function(path)
            stats[#stats + 1] = path
            return path:find("^/books/") and "file" or nil
        end
        local books = {
            { title = "Dune", authors = "Frank Herbert" }, { title = "Emma", authors = "N/A" },
            { title = "Emma", authors = "Jane Austen" }, { title = "Gone", authors = "N/A" },
        }

        DbBookInfo.addCacheInfo(books)

        assert.are.equal(1, #scans)
        assert.is_nil(scans[1]:find("keywords !=", 1, true))
        -- Keywords survive a deleted file; the path is the first file still in the library.
        assert.are.same({ "Science Fiction\n Classics", "Anonymous", "Romance\nClassics" },
            { books[1].keywords, books[2].keywords, books[3].keywords })
        assert.is_nil(books[4].keywords)
        assert.are.same({ "/books/dune.epub", "/books/emma-anon.epub", "/books/emma.epub", false },
            { books[1].path, books[2].path, books[3].path, books[4].path })
        -- Only wanted books are checked on disk.
        assert.are.same({ "/gone/dune.epub", "/books/dune.epub", "/books/emma-anon.epub", "/books/emma.epub" }, stats)
    end)

    it("leaves keywords off books whose title and authors match conflicting rows", function()
        local rows = {
            { "Twins", "A", "Horror" }, { "Twins", "A", "Comedy" }, { "Twins", "A", "Horror" },
            { "Copy", "B", "Poetry" }, { "Copy", "B", "Poetry" },
        }
        -- Row order, then the first row of each book in it.
        for _i, case in ipairs({ { { 1, 2, 3, 4, 5 }, 1, 4 }, { { 5, 3, 2, 4, 1 }, 3, 5 } }) do
            package.loaded["bookinfomanager"].db_conn.exec = function()
                local result = { {}, {}, {}, {}, {} }
                for position, row in ipairs(case[1]) do
                    for column = 1, 3 do result[column][position] = rows[row][column] end
                    result[4][position], result[5][position] = "/books/", row .. ".epub"
                end
                return result
            end
            local books = { { title = "Twins", authors = "A" }, { title = "Copy", authors = "B" } }

            DbBookInfo.addCacheInfo(books)

            assert.is_nil(books[1].keywords)
            assert.are.equal("Poetry", books[2].keywords)
            assert.are.same({ "/books/" .. case[2] .. ".epub", "/books/" .. case[3] .. ".epub" },
                { books[1].path, books[2].path })
        end
    end)

    it("counts no books, rather than returning a table, without KOReader's book info manager", function()
        ZenSpec.unload("bookinfomanager")
        package.preload.bookinfomanager = function() error("cover browser disabled") end
        ZenSpec.unload("common/data/db_bookinfo")
        local ok, Db = pcall(require, "common/data/db_bookinfo")
        package.preload.bookinfomanager = nil
        assert(ok, Db)

        assert.are.equal(0, Db.getTotalBookCount())
    end)

    it("bounds cached directories on constrained devices", function()
        limit_group_cache = true
        for index = 1, 5 do
            DbBookInfo.getLightMetadata("/books/folder-" .. index)
        end
        DbBookInfo.getLightMetadata("/books/folder-1")

        assert.are.equal(6, #prepared_queries)
    end)
end)
