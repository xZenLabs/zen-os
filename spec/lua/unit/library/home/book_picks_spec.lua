-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

describe("home book picks", function()
    local Picks = require("modules/library/home/book_picks")

    local function files(n)
        local out = {}
        for i = 1, n do out[i] = "book" .. i end
        return out
    end
    local function any() return true end

    it("takes the first books that pass, asking only as far as it shows", function()
        local asked = 0
        local picked = Picks.pick(files(50), 3, function(path)
            asked = asked + 1
            return path ~= "book2"
        end)
        assert.same({ "book1", "book3", "book4" }, picked)
        assert.equals(4, asked)
        assert.same({ "book1", "book2" }, Picks.pick(files(2), 5, any))
        assert.same({}, Picks.pick({}, 5, any, 7))
    end)

    it("shuffles the same way for a seed and another way for the next, leaving the list alone", function()
        local library = files(40)
        local first = Picks.pick(library, 6, any, 20261220)
        assert.same(first, Picks.pick(library, 6, any, 20261220))
        assert.same(files(40), library)
        assert.equals(6, #first)
        local seen = {}
        for _i, path in ipairs(first) do
            assert.is_nil(seen[path])
            seen[path] = true
        end
        assert.are_not.same(first, Picks.pick(library, 6, any, 20261221))
        assert.are_not.same({ "book1", "book2", "book3", "book4", "book5", "book6" }, first)
        -- A whole shuffle keeps every book once.
        local all = Picks.pick(library, 40, any, 3)
        table.sort(all)
        local sorted = files(40)
        table.sort(sorted)
        assert.same(sorted, all)
    end)

    it("skips books that do not pass in a shuffle", function()
        local picked = Picks.pick(files(20), 20, function(path) return path ~= "book7" end, 5)
        assert.equals(19, #picked)
        for _i, path in ipairs(picked) do assert.are_not.equal("book7", path) end
    end)

    it("gives books not opened since a time, most recent first, within its scan", function()
        local hist = {
            { file = "today", time = 1000 }, { file = "old1", time = 400 }, { file = "old1", time = 300 },
            { file = "done", time = 250 }, { file = "old2", time = 200 }, { file = "old3", time = 100 }, { time = 50 },
        }
        local function keep(path) return path ~= "done" end
        assert.same({ "old1", "old2", "old3" }, Picks.stale(hist, 500, 5, keep, 10))
        assert.same({ "old1", "old2" }, Picks.stale(hist, 500, 2, keep, 10))
        assert.same({ "old1" }, Picks.stale(hist, 500, 5, keep, 2))
        -- A book opened again since is recent, however old its earlier entry.
        assert.same({}, Picks.stale({ { file = "a", time = 900 }, { file = "a", time = 100 } }, 500, 5, any, 10))
    end)
end)
