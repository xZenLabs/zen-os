-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

describe("library statistics", function()
    local open_calls
    local mtime

    before_each(function()
        local today = os.date("%Y-%m-%d")
        local old_day = os.date("%Y-%m-%d", os.time() - 400 * 86400)
        local summaries = {
            ["/books/complete.epub"] = { status = "complete", modified = today },
            ["/books/old.epub"] = { status = "complete", modified = old_day },
            ["/books/reading.epub"] = { status = "reading" },
            ["/books/chapter.cbz"] = { status = "complete", modified = today },
            ["/books/comic.cbz"] = { status = "complete", modified = today },
            ["/books/archive.CBR"] = { status = "complete", modified = today },
        }
        open_calls = 0
        mtime = 1000

        ZenSpec.fake("common/core/zen_logger")
        ZenSpec.replace("common/core/paths", {
            getHomeDir = function() return "/books" end,
            isInHomeDir = function() return true end,
        })
        ZenSpec.replace("libs/libkoreader-lfs", {
            attributes = function()
                return { modification = mtime, size = 128 }
            end,
        })
        ZenSpec.replace("modules/library/integrations/rakuyomi", {
            isChapterFile = function(path) return path == "/books/chapter.cbz" end,
        })
        ZenSpec.replace("readhistory", {
            hist = {
                { file = "/books/complete.epub" },
                { file = "/books/old.epub" },
                { file = "/books/reading.epub" },
                { file = "/books/chapter.cbz" },
                { file = "/books/comic.cbz" },
                { file = "/books/archive.CBR" },
            },
            reload = function() end,
        })
        ZenSpec.replace("docsettings", {
            findSidecarFile = function(_, file)
                return file .. ".sdr/metadata.epub.lua"
            end,
            openSettingsFile = function(sidecar_file)
                open_calls = open_calls + 1
                local file = sidecar_file:match("^([^%s]+)%.sdr/")
                return { data = { summary = summaries[file] } }
            end,
        })
        ZenSpec.unload("common/data/db_library")
    end)

    after_each(function()
        package.loaded["common/books/book_sources"] = nil
        ZenSpec.unload("common/data/db_library")
        ZenSpec.unload("modules/library/integrations/rakuyomi")
    end)

    it("counts completed books by date but excludes Rakuyomi chapters", function()
        local counts = require("common/data/db_library").getBookCounts()

        assert.are.equal(4, counts.finished)
        assert.are.equal(3, counts.finished_this_month)
        assert.are.equal(3, counts.finished_this_year)
        assert.are.equal(4, #counts.finished_books)
        assert.are.equal("/books/old.epub", counts.finished_books[4].file)
    end)

    it("excludes every CBZ and CBR from goal completion counts", function()
        local counts = require("common/data/db_library").getBookCounts(true)

        assert.are.equal(2, counts.finished)
        assert.are.equal(1, counts.finished_this_month)
        assert.are.equal(1, counts.finished_this_year)
    end)

    it("counts a sidecar with progress but no status as reading", function()
        ZenSpec.replace("readhistory", {
            hist = { { file = "/books/legacy.epub" }, { file = "/books/blank.epub" } },
            reload = function() end,
        })
        ZenSpec.replace("docsettings", {
            findSidecarFile = function(_, file) return file .. ".sdr/metadata.epub.lua" end,
            openSettingsFile = function(sidecar_file)
                if sidecar_file:find("legacy", 1, true) then
                    return { data = { summary = {}, percent_finished = 0.4 } }
                end
                return { data = {} }
            end,
        })
        local counts = require("common/data/db_library").getBookCounts()

        assert.are.equal(1, counts.reading)
        assert.are.equal(0, counts.finished)
        assert.are.equal(2, counts.total)
    end)

    it("reuses parsed sidecar summaries on later scans", function()
        local LibraryDB = require("common/data/db_library")
        LibraryDB.getBookCounts()
        local parsed = open_calls

        LibraryDB.invalidateCache()
        LibraryDB.getBookCounts()

        assert.are.equal(parsed, open_calls)
    end)

    it("re-parses only changed sidecars and keeps one entry per sidecar", function()
        local LibraryDB = require("common/data/db_library")
        LibraryDB.getBookCounts()
        local parsed = open_calls

        mtime = 2000
        LibraryDB.invalidateCache()
        LibraryDB.getBookCounts()
        assert.are.equal(parsed * 2, open_calls)

        LibraryDB.invalidateCache()
        LibraryDB.getBookCounts()
        assert.are.equal(parsed * 2, open_calls)
    end)

    it("lists a year's finished books newest first, reading only sidecars written that year", function()
        local year = tonumber(os.date("%Y"))
        local year_start = os.time({ year = year, month = 1, day = 1, hour = 0 })
        local opened = {}
        ZenSpec.replace("libs/libkoreader-lfs", { attributes = function(path)
            return { modification = path:find("old", 1, true) and year_start - 30 * 86400 or year_start + 86400, size = 128 }
        end })
        local docsettings = package.loaded["docsettings"]
        local open_file = docsettings.openSettingsFile
        docsettings.openSettingsFile = function(sidecar_file)
            opened[#opened + 1] = sidecar_file:match("([^/]+)%.sdr/")
            local settings = open_file(sidecar_file)
            if sidecar_file:find("comic", 1, true) then settings.data.summary.modified = year .. "-01-02" end
            return settings
        end
        local LibraryDB = require("common/data/db_library")

        local finished = LibraryDB.finishedIn(year)

        -- Not the Rakuyomi chapter, the book still being read, or last year's.
        assert.are.same({
            { file = "/books/complete.epub", modified = os.date("%Y-%m-%d") },
            { file = "/books/archive.CBR", modified = os.date("%Y-%m-%d") },
            { file = "/books/comic.cbz", modified = year .. "-01-02" },
        }, { finished[1], finished[2], finished[3] })
        assert.are.equal(3, #finished)
        assert.are.same({ "complete.epub", "reading.epub", "chapter.cbz", "comic.cbz", "archive.CBR" }, opened)
        -- The full count still reads the sidecar the partial walk skipped, and no other.
        assert.are.equal(4, LibraryDB.getBookCounts().finished)
        assert.are.equal("old.epub", opened[6])
        assert.are.equal(6, #opened)
    end)

    describe("book sources", function()
        local statuses, revision, source_books

        before_each(function()
            local today = os.date("%Y-%m-%d")
            statuses = {
                ["/cloud/done.epub"] = { status = "complete", finished_at = today },
                ["/cloud/undated.epub"] = { status = "complete" },
                ["/cloud/now.epub"] = { status = "reading" },
                ["/cloud/comic.cbz"] = { status = "complete", finished_at = today },
                -- Has a sidecar here (in history): the sidecar wins.
                ["/books/reading.epub"] = { status = "complete", finished_at = today },
            }
            revision = 1
            source_books = {}
            for _i, file in ipairs({ "/cloud/done.epub", "/cloud/undated.epub",
                    "/cloud/now.epub", "/cloud/comic.cbz", "/cloud/unknown.epub",
                    "/books/reading.epub" }) do
                source_books[#source_books + 1] = { file = file, info = {} }
            end
            ZenSpec.replace("docsettings", {
                findSidecarFile = function(_, file)
                    if file:sub(1, 7) == "/books/" then return file .. ".sdr/metadata.epub.lua" end
                end,
                openSettingsFile = function(sidecar_file)
                    local file = sidecar_file:match("^([^%s]+)%.sdr/")
                    local summaries = {
                        ["/books/complete.epub"] = { status = "complete", modified = today },
                        ["/books/reading.epub"] = { status = "reading" },
                    }
                    return { data = { summary = summaries[file] } }
                end,
            })
            ZenSpec.replace("readhistory", {
                hist = { { file = "/books/complete.epub" }, { file = "/books/reading.epub" } },
                reload = function() end,
            })
            ZenSpec.replace("common/books/book_sources", {
                statusRevision = function() return revision end,
                books = function() return source_books end,
                status = function(path) return statuses[path] end,
            })
        end)

        it("counts books without a sidecar by their source's status", function()
            local counts = require("common/data/db_library").getBookCounts()

            assert.are.equal(4, counts.finished)
            assert.are.equal(3, counts.finished_this_month)
            assert.are.equal(3, counts.finished_this_year)
            assert.are.equal(2, counts.reading)
            assert.are.equal(6, counts.total)
        end)

        it("counts a source book with progress but no status as reading", function()
            statuses["/cloud/progress.epub"] = { percent_finished = 0.3 }
            source_books[#source_books + 1] = { file = "/cloud/progress.epub", info = {} }
            local counts = require("common/data/db_library").getBookCounts()

            assert.are.equal(3, counts.reading)
            assert.are.equal(4, counts.finished)
            assert.are.equal(7, counts.total)
        end)

        it("leaves out the sources' comics when asked to", function()
            local counts = require("common/data/db_library").getBookCounts(true)

            assert.are.equal(3, counts.finished)
            assert.are.equal(2, counts.finished_this_month)
        end)

        it("recounts as soon as a source reports a change", function()
            local LibraryDB = require("common/data/db_library")
            assert.are.equal(2, LibraryDB.getBookCounts().reading)

            statuses["/cloud/now.epub"] = { status = "complete", finished_at = os.date("%Y-%m-%d") }
            assert.are.equal(2, LibraryDB.getBookCounts().reading)

            revision = 2
            local counts = LibraryDB.getBookCounts()
            assert.are.equal(1, counts.reading)
            assert.are.equal(4, counts.finished_this_month)
        end)
    end)
end)
