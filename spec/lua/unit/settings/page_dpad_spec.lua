-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Settings page on a D-pad device (#1000): where the cursor lands after a redraw, Back and the page edge.
describe("Zen settings page with a D-pad", function()
    local ctx = require("fixtures/settings_page")()
    local Menu = ctx.Menu

    -- Stock Menu: rows of the current page under the header row, a D-pad device focusing select_number or the first.
    function Menu:updateItems(select_number)
        self.page_num = math.max(1, math.ceil(#self.item_table / self.perpage))
        self.item_group = {}
        self.layout = { { "close", _zen_settings_titlebar = true } }
        for row_i = 1, self.perpage do
            local item = self.item_table[(self.page - 1) * self.perpage + row_i]
            if not item then break end
            self.item_group[row_i] = { entry = item }
            self.layout[#self.layout + 1] = { self.item_group[row_i] }
        end
        self.selected = { x = 1, y = (select_number or 1) + 1 }
    end

    function Menu:getFocusItem()
        local row = self.layout[self.selected.y]
        return row and row[self.selected.x]
    end

    function Menu:getPageNumber(index)
        return math.ceil(index / self.perpage)
    end

    function Menu:onGotoPage(page)
        self.page = page
        self:updateItems(1, true)
        return true
    end

    function Menu:onFocusMove(args)
        self.stock_moves = (self.stock_moves or 0) + 1
        self.selected.y = self.selected.y + args[2]
        return true
    end

    local function focused(page)
        local row = page:getFocusItem()
        return row and row.entry and row.entry.text
    end

    local function focus(page, text)
        for row_i, row in ipairs(page.item_group) do
            if row.entry.text == text then page.selected = { x = 1, y = row_i + 1 } end
        end
        assert.are.equal(text, focused(page))
    end

    local function rows(count, extra)
        local items = {}
        for index = 1, count do
            items[index] = { text = "Row " .. index }
            for key, value in pairs(extra or {}) do items[index][key] = value end
        end
        return items
    end

    local function paged(items, perpage)
        local page = ctx.make_page(items)
        page.perpage = perpage
        page:updateItems(1)
        return page
    end

    before_each(function()
        require("device").hasDPad = function() return true end
    end)

    it("keeps the cursor on a row toggled in place", function()
        local on = false
        local page = ctx.make_page(rows(6, {
            checked_func = function() return on end,
            callback = function() on = not on end,
        }))
        focus(page, "Row 4")

        page:onMenuSelect(page.item_table[4])

        assert.is_true(on)
        assert.are.equal("Row 4", focused(page))
    end)

    it("comes back to the row that opened a submenu, on its page", function()
        local items = rows(5)
        items[5].sub_item_table = rows(2)
        local page = paged(items, 3)
        page:onGotoPage(2)
        focus(page, "Row 5")

        page:onMenuSelect(items[5])
        assert.are.equal(1, #page.item_table_stack)
        page:backToUpperMenu()

        assert.are.equal(2, page.page)
        assert.are.equal("Row 5", focused(page))
    end)

    it("turns the page past the last row and back above the first", function()
        local page = paged(rows(5), 3)
        focus(page, "Row 3")

        page:onFocusMove({ 0, 1 })
        assert.are.equal(2, page.page)
        assert.are.equal("Row 4", focused(page))

        page:onFocusMove({ 0, -1 })
        assert.are.equal(1, page.page)
        assert.are.equal("Row 3", focused(page))
        assert.is_nil(page.stock_moves)
    end)

    it("leaves the first page's top and the last page's end to the header wrap", function()
        local page = paged(rows(5), 3)
        page:onFocusMove({ 0, -1 })
        assert.are.equal(1, page.stock_moves)
        page:onGotoPage(2)
        focus(page, "Row 5")
        page:onFocusMove({ 0, 1 })
        assert.are.equal(2, page.stock_moves)
        assert.are.equal(2, page.page)
    end)
end)
