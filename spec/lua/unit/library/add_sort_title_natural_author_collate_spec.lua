-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

require("ffi/loadlib")
describe("filebrowser author collates", function()
    local BookList
    local stock_item_func
    local NO_AUTHOR = "\u{FFFF}"

    local function book(title, authors)
        return { doc_props = { display_title = title, authors = authors } }
    end

    local function sorted(collate_id, items)
        table.sort(items, BookList.collates[collate_id].init_sort_func())
        local titles = {}
        for _i, entry in ipairs(items) do titles[#titles + 1] = entry.doc_props.display_title end
        return titles
    end

    local function library()
        return {
            book("Z", "Alice Zimmer"),
            book("B", "Bob Adams"),
            book("C", "Carol Miller"),
        }
    end

    before_each(function()
        stock_item_func = function() end
        BookList = {
            collates = {
                title = { init_sort_func = function() return function() return false end end },
                authors = {
                    menu_order = 110,
                    item_func = stock_item_func,
                    init_sort_func = function() return function() return false end end,
                },
            },
        }
        ZenSpec.replace("ui/widget/booklist", BookList)
        ZenSpec.fake("gettext")
        ZenSpec.unload("modules/library/add_sort_title_natural")
        ZenSpec.applyFeature("modules/library/add_sort_title_natural")
    end)

    it("orders by first name for authors and by last name for authors_last", function()
        assert.are.same({ "Z", "B", "C" }, sorted("authors", library()))
        assert.are.same({ "B", "C", "Z" }, sorted("authors_last", library()))
    end)

    it("sorts books without an author after every authored book in both modes", function()
        for _i, mode in ipairs({ "authors", "authors_last" }) do
            local items = { book("N", NO_AUTHOR), book("Z", "Zed Zulu"), book("A", "Ann Able") }
            assert.are.same({ "A", "Z", "N" }, sorted(mode, items))
        end
    end)

    it("breaks same-author ties by title", function()
        for _i, mode in ipairs({ "authors", "authors_last" }) do
            local items = {
                book("Volume 2", "Ann Able"), book("Volume 1", "Ann Able"), book("Other", "Bo Baker"),
            }
            assert.are.same({ "Volume 1", "Volume 2", "Other" }, sorted(mode, items))
        end
    end)

    it("registers authors_last next to authors and reuses the stock item hook", function()
        local collate = BookList.collates.authors_last
        assert.are.equal(stock_item_func, collate.item_func)
        assert.are.equal(111, collate.menu_order)
        assert.is_nil(collate.can_collate_mixed)
        assert.are.equal("Authors: Last name", collate.text)
    end)

    it("does not wrap the author collates twice", function()
        local first = BookList.collates.authors.init_sort_func
        ZenSpec.applyFeature("modules/library/add_sort_title_natural")
        assert.are.equal(first, BookList.collates.authors.init_sort_func)
    end)
end)
