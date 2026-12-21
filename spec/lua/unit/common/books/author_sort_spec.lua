-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

require("ffi/loadlib")
local AuthorSort = require("common/books/author_sort")
local sort_key = require("common/books/sort_key")

describe("author sort", function()
    it("skips middle names, initials, particles and suffixes in last-name order", function()
        local expected = {
            ["Edgar Allan Poe"] = "Poe",
            ["Thomas C. Foster"] = "Foster",
            ["Delphine de Vigan"] = "Vigan",
            ["Erich Maria Remarque"] = "Remarque",
            ["Ramón María del Valle-Inclán"] = "Valle-Inclán",
            ["J. R. R. Tolkien"] = "Tolkien",
            ["Martin Luther King, Jr."] = "King",
            ["Mary Ann O'Neill"] = "O'Neill",
        }
        for author, surname in pairs(expected) do
            assert.are.equal(surname, AuthorSort.key(author, "authors_last"), author)
        end
    end)

    it("keeps compound surnames and uses the first author by default", function()
        assert.are.equal("García Márquez", AuthorSort.key("Gabriel García Márquez", "authors_last"))
        assert.are.equal("Vargas Llosa", AuthorSort.key("Mario Vargas Llosa", "authors_last"))
        assert.are.equal("García Márquez", AuthorSort.key("Gabriel José García Márquez", "authors_last"))
        assert.are.equal("Pérez Galdós", AuthorSort.key("Benito Pérez Galdós", "authors_last"))
        assert.are.equal("de la Cruz", AuthorSort.key("Juana de la Cruz", "authors_last"))
        assert.are.equal("Le Guin", AuthorSort.key("Ursula K. Le Guin", "authors_last"))
        assert.are.equal("Poe", AuthorSort.key("Edgar Allan Poe, Thomas C. Foster", "authors_last"))
        assert.are.equal("Edgar", AuthorSort.key("Edgar Allan Poe, Thomas C. Foster", "authors"))
        assert.are.equal("García Márquez", AuthorSort.key("Gabriel García Márquez, Mario Vargas Llosa", "authors_last"))
        assert.are.equal("Lovelace", AuthorSort.key("Ada Lovelace\nGrace Hopper", "authors_last"))
        assert.are.equal("Ada", AuthorSort.key("Ada Lovelace\nGrace Hopper", "authors"))
        assert.are.equal("Voltaire", AuthorSort.key("Voltaire", "authors_last"))
        assert.are.equal("", AuthorSort.key(nil, "authors_last"))
    end)

    it("keeps commas inside names in surname-first libraries", function()
        ZenSpec.replace("config/manager", { get = function()
            return { metadata = { author_surname_first = true } }
        end })
        assert.are.equal("Tolkien", AuthorSort.key("Tolkien, John Ronald Reuel", "authors_last"))
        assert.are.equal("García Márquez", AuthorSort.key("García Márquez, Gabriel", "authors_last"))
        assert.are.equal("Gabriel", AuthorSort.key("García Márquez, Gabriel", "authors"))
        assert.are.equal("Poe", AuthorSort.key("Poe, Edgar Allan\nFoster, Thomas C.", "authors_last"))
        assert.are.equal("Edgar", AuthorSort.key("Poe, Edgar Allan\nFoster, Thomas C.", "authors"))
    end)

    it("sorts compound surnames and Latin diacritics by their base letters", function()
        local authors = {
            "Alice Klein", "Tatiana Țîbuleac", "Gabriel García Márquez",
            "Karel Čapek", "Jane Austen", "Octavia Butler", "Aaron Zulu",
        }
        table.sort(authors, function(a, b) return AuthorSort.less(a, b, "authors_last") end)
        assert.are.same({
            "Jane Austen", "Octavia Butler", "Karel Čapek", "Gabriel García Márquez",
            "Alice Klein", "Tatiana Țîbuleac", "Aaron Zulu",
        }, authors)
        assert.is_true(AuthorSort.less("Čestmír Novák", "David Brown", "authors"))
        assert.is_true(AuthorSort.less("Karel C\u{030C}apek", "Octavia Delta", "authors_last"))
        assert.is_false(AuthorSort.less("Karel Čapek", "Karel Čapek", "authors_last"))
    end)

    it("normalizes composed and combining Latin marks without stripping other scripts", function()
        assert.are.equal("capek tibuleac", sort_key("ČAPEK ȚÎBULEAC"))
        assert.are.equal("capek tibuleac", sort_key("C\u{030C}apek T\u{0326}i\u{0302}buleac"))
        assert.are.equal("a", sort_key("A\u{0302}\u{0323}"))
        assert.are.equal("a", sort_key("a\u{0301}\u{0301}"))
        assert.are.equal("й ё 中文", sort_key("Й Ё 中文"))
        assert.are.equal("broken \255", sort_key("Broken \255"))
        assert.are.equal("", sort_key(nil))
    end)

    it("caches author keys per sort and preserves first-name, last-name and full-name ties", function()
        local authors = { "Émile Zola", "Émile Čapek", "Austen, Jane", "Gabriel García Márquez", "Jane Austen" }
        local original_key = AuthorSort.key
        local calls = {}
        AuthorSort.key = function(value, mode)
            calls[value] = (calls[value] or 0) + 1
            return original_key(value, mode)
        end
        local ok, err = pcall(function()
            for _i, mode in ipairs({ "authors", "authors_last" }) do
                local expected, actual = { unpack(authors) }, { unpack(authors) }
                table.sort(expected, function(a, b) return AuthorSort.less(a, b, mode) end)
                calls = {}
                local compare = AuthorSort.comparator(mode)
                table.sort(actual, compare)
                table.sort(actual, compare)
                assert.are.same(expected, actual)
                for _j, author in ipairs(authors) do assert.are.equal(1, calls[author]) end
            end
        end)
        AuthorSort.key = original_key
        assert(ok, err)
    end)

    it("orders by count first and falls back to the name comparison on ties", function()
        local name_calls = 0
        local function name_less() name_calls = name_calls + 1; return true end
        assert.is_true(AuthorSort.countLess(3, 1, name_less))
        assert.is_false(AuthorSort.countLess(1, 3, name_less))
        assert.are.equal(0, name_calls)
        assert.is_true(AuthorSort.countLess(2, 2, name_less))
        assert.are.equal(1, name_calls)
        assert.is_true(AuthorSort.isMode("count"))
        assert.are.equal("count", AuthorSort.normalize("count"))
    end)
end)
