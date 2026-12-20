-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

describe("Quickstart book sample", function()
    local original, Sample, archives, opened
    local modules = { "modules/onboarding/pages/book_sample", "ffi/archiver", "readhistory" }
    local prose = string.rep("It was a bright cold day in April, and the clocks were striking. ", 4)

    local function chapter(paragraphs)
        local html = "<html><head><title>Skip me</title></head><body><h1>Chapter</h1>"
        for _i, text in ipairs(paragraphs) do html = html .. "<p class=\"x\">" .. text .. "</p>\n" end
        return html .. "</body></html>"
    end

    before_each(function()
        original, archives, opened = {}, {}, {}
        for _i, name in ipairs(modules) do original[name] = package.loaded[name] end
        ZenSpec.replace("ffi/archiver", { Reader = { new = function()
            local entries
            return {
                open = function(_self, file)
                    opened[#opened + 1] = file
                    entries = archives[file]
                    return entries ~= nil
                end,
                iterate = function()
                    local i = 0
                    return function()
                        i = i + 1
                        local entry = entries[i]
                        return entry and { index = i, mode = "file", path = entry.path, size = entry.size or #entry.data }
                    end
                end,
                extractToMemory = function(_self, index) return entries[index].data end,
                close = function() end,
            }
        end } })
        ZenSpec.replace("readhistory", { hist = {} })
        ZenSpec.unload("modules/onboarding/pages/book_sample")
        Sample = require("modules/onboarding/pages/book_sample")
    end)

    after_each(function()
        for _i, name in ipairs(modules) do package.loaded[name] = original[name] end
    end)

    it("turns chapter markup into plain paragraphs", function()
        local text = Sample.fromHtml(chapter({
            "Short line.",
            "<span>" .. prose .. "</span>",
            "Tom &amp; Huck&#8217;s   raft\ndrifted on. " .. prose,
        }))

        assert.are.equal(prose:gsub(" $", "") .. "\nTom & Huck’s raft drifted on. " .. prose:gsub(" $", ""), text)
    end)

    it("clips a long paragraph at a word without splitting a character", function()
        local text = Sample.fromHtml(chapter({ string.rep("word ", 2000) }))
        assert.are.equal(1499, #text)
        assert.are.equal("word", text:sub(-4))

        text = Sample.fromHtml(chapter({ string.rep("é", 2000) }))
        assert.are.equal(string.rep("é", 750), text)
    end)

    it("rejects pages without running prose", function()
        assert.is_nil(Sample.fromHtml(chapter({ "Copyright 1949.", "All rights reserved." })))
    end)

    it("reads the first prose chapter of the most recently read EPUB", function()
        package.loaded["readhistory"].hist = {
            { file = "/books/scan.pdf" },
            { file = "/books/gone.epub", dim = true },
            { file = "/books/Recent.EPUB" },
            { file = "/books/older.epub" },
        }
        archives["/books/Recent.EPUB"] = {
            { path = "OEBPS/cover.xhtml", data = chapter({ prose, prose }), size = 900 },
            { path = "OEBPS/style.css", data = string.rep("p{}", 2000) },
            { path = "OEBPS/title.xhtml", data = chapter({ "A Novel" }) .. string.rep(" ", 5000) },
            { path = "OEBPS/ch1.xhtml", data = chapter({ prose, prose }) .. string.rep(" ", 5000) },
        }

        assert.are.equal(prose:gsub(" $", "") .. "\n" .. prose:gsub(" $", ""), Sample.get())
        assert.are.same({ "/books/Recent.EPUB" }, opened)
    end)

    it("falls back to lorem ipsum when no recent EPUB has prose", function()
        package.loaded["readhistory"].hist = { { file = "/books/comic.cbz" }, { file = "/books/broken.epub" } }

        assert.are.equal(Sample.FALLBACK, Sample.get())
        assert.are.same({ "/books/broken.epub" }, opened)
    end)
end)
