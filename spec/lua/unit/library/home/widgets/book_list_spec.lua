-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

describe("home book list widget", function()
    local BookList
    local drawn

    before_each(function()
        drawn = nil
        ZenSpec.replace("modules/library/home/widgets/book_list_view", {
            mosaic = function(_ctx, spec) drawn = { "mosaic", spec.kind } return "mosaic" end,
            list = function(_ctx, spec) drawn = { "list", spec.kind } return "list" end,
        })
        ZenSpec.unload("modules/library/home/widgets/book_list")
        BookList = require("modules/library/home/widgets/book_list")
    end)

    local function widget(layout)
        return BookList.new{ id = "tbr", size = { units = 3 }, min_units = 2, layout = layout,
            spec = { kind = "to_be_read", title = "To be read", empty = "None" } }
    end

    it("draws its default layout until mosaic or list is chosen", function()
        local comp = widget("mosaic")
        comp.build({ module_cfg = {} })
        assert.same({ "mosaic", "to_be_read" }, drawn)
        comp.build({ module_cfg = { layout = "list" } })
        assert.same({ "list", "to_be_read" }, drawn)
        comp.build({ module_cfg = { layout = "unknown" } })
        assert.same({ "mosaic", "to_be_read" }, drawn)
        widget("list").build({})
        assert.same({ "list", "to_be_read" }, drawn)
    end)

    it("offers mosaic or list, then alignment and book titles for the mosaic and a title, saving each change", function()
        local cfg, saves = {}, 0
        local items = widget("mosaic").settings({ cfg = cfg, save = function() saves = saves + 1 end })
        assert.equals(5, #items)
        assert.is_true(items[1].checked_func())
        assert.is_true(items[3].enabled_func())
        items[3].sub_item_table[2].callback()
        assert.equals("center", cfg.align)
        assert.is_true(items[4].checked_func())
        items[4].callback()
        assert.is_false(cfg.show_title)
        assert.is_true(items[5].checked_func())
        items[5].callback()
        assert.is_false(cfg.show_book_titles)
        items[2].callback()
        assert.equals("list", cfg.layout)
        assert.is_false(items[3].enabled_func())
        assert.is_false(items[5].enabled_func())
        assert.equals(4, saves)
    end)

    -- Covers 2:3 inside a box.
    local function fit(w, h) return math.min(w, math.floor(h * 2 / 3)) end

    local function grid(...)
        local g = BookList.mosaic(...)
        return { g.n, g.cols, g.w }
    end

    it("keeps the mosaic to one row of large covers, however many books there are", function()
        assert.same({ 3, 3, 179 }, grid(3, 560, 330, 11, 35, 96, fit))
        assert.same({ 3, 3, 179 }, grid(10, 560, 330, 11, 35, 96, fit))
        assert.same({ 1, 1, 196 }, grid(1, 560, 330, 11, 35, 96, fit))
        -- A half-width Kindle tile.
        assert.same({ 3, 3, 168 }, grid(8, 548, 299, 13, 46, 172, fit))
    end)

    it("uses two rows in a tall widget once their covers are large enough", function()
        assert.same({ 8, 4, 133 }, grid(12, 580, 470, 10, 30, 96, fit))
        assert.same({ 4, 2, 145 }, grid(4, 300, 600, 10, 30, 96, fit))
        assert.same({ 3, 2, 145 }, grid(3, 300, 600, 10, 30, 96, fit))
        assert.same({ 2, 2, 285 }, grid(12, 580, 470, 10, 30, 134, fit))
    end)

    it("keeps one row in a tall widget when the same books are as large in it", function()
        assert.same({ 4, 4, 137 }, grid(4, 580, 470, 10, 30, 96, fit))
    end)

    it("stacks two books in a tall narrow widget, where one row would leave it half empty", function()
        assert.same({ 2, 1, 176 }, grid(2, 300, 600, 10, 30, 96, fit))
        assert.same({ 2, 1, 160 }, grid(5, 160, 600, 10, 30, 96, fit))
    end)

    it("shows one book in a tiny widget", function()
        assert.same({ 1, 1, 6 }, grid(3, 10, 40, 10, 30, 96, fit))
    end)
end)
