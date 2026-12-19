describe("home shelf widget", function()
    local Shelf
    local drawn

    before_each(function()
        drawn = nil
        ZenSpec.replace("modules/library/home/widgets/book_shelf", {
            covers = function(_ctx, spec) drawn = { "covers", spec.kind } return "covers" end,
            list = function(_ctx, spec) drawn = { "list", spec.kind } return "list" end,
        })
        ZenSpec.unload("modules/library/home/widgets/shelf_widget")
        Shelf = require("modules/library/home/widgets/shelf_widget")
    end)

    local function widget(layout)
        return Shelf.new{ id = "tbr", size = { units = 3 }, min_units = 2, layout = layout,
            spec = { kind = "to_be_read", title = "To be read", empty = "None" } }
    end

    it("draws its default layout until covers or list is chosen", function()
        local comp = widget("covers")
        comp.build({ module_cfg = {} })
        assert.same({ "covers", "to_be_read" }, drawn)
        comp.build({ module_cfg = { layout = "list" } })
        assert.same({ "list", "to_be_read" }, drawn)
        comp.build({ module_cfg = { layout = "grid" } })
        assert.same({ "covers", "to_be_read" }, drawn)
        widget("list").build({})
        assert.same({ "list", "to_be_read" }, drawn)
    end)

    it("offers grid or list, then alignment and book titles for the grid and a title, saving each change", function()
        local cfg, saves = {}, 0
        local items = widget("covers").settings({ cfg = cfg, save = function() saves = saves + 1 end })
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

    it("lays covers out in the columns that show every book largest", function()
        local g = Shelf.grid(4, 580, 470, 10, 30, 40, fit)
        assert.same({ n = 4, cols = 4, w = 137 }, { n = g.n, cols = g.cols, w = g.w })
        g = Shelf.grid(4, 300, 600, 10, 30, 40, fit)
        assert.same({ n = 4, cols = 2, w = 145 }, { n = g.n, cols = g.cols, w = g.w })
        g = Shelf.grid(2, 580, 420, 10, 30, 40, fit)
        assert.same({ n = 2, cols = 2, w = 260 }, { n = g.n, cols = g.cols, w = g.w })
    end)

    it("shows fewer books rather than covers below the minimum width", function()
        local g = Shelf.grid(6, 120, 100, 10, 30, 40, fit)
        assert.same({ 2, 46 }, { g.n, g.w }) -- 3 would be 33 wide
        g = Shelf.grid(3, 50, 40, 10, 30, 40, fit)
        assert.same({ 1, 6 }, { g.n, g.w }) -- none fit: still one
    end)
end)
