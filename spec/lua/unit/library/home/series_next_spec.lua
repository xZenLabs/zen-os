-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

describe("home up next in series", function()
    local SeriesNext = require("modules/library/home/series_next")

    local function series(...)
        local items = {}
        for i, file in ipairs({ ... }) do items[i] = { file = file } end
        return { items = items }
    end

    it("gives the first unread book after the last finished or in progress, newest series first", function()
        local status = { a1 = "complete", a2 = "new", a3 = "new", b1 = "complete", b2 = "reading",
            b3 = "abandoned", b4 = "new", c1 = "complete", c2 = "complete" }
        local groups = { series("a1", "a2", "a3"), series("b1", "b2", "b3", "b4"), series("c1", "c2") }
        local function of(path) return status[path] end
        assert.same({ "b4", "a2" }, SeriesNext.paths({ "b1", "x", "a1", "b2", "c2" }, groups, of, 5))
        assert.same({ "b4" }, SeriesNext.paths({ "b1", "a1" }, groups, of, 1))
        assert.same({}, SeriesNext.paths({ "x" }, groups, of, 5))
    end)

    it("matches a history path written another way for the same file", function()
        local groups = { series("/storage/emulated/0/Books/s1.epub", "/storage/emulated/0/Books/s2.epub") }
        local status = { ["/storage/emulated/0/Books/s1.epub"] = "complete" }
        assert.same({ "/storage/emulated/0/Books/s2.epub" },
            SeriesNext.paths({ "/sdcard/Books/s1.epub" }, groups, function(path) return status[path] end, 5))
    end)
end)
