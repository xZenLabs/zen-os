describe("home pages", function()
    local Pages
    local ORDER = { "datetime", "featured", "quotes" }

    before_each(function()
        for _i, id in ipairs({ "datetime", "featured", "stats_triplet", "reading_goals", "strip", "quotes",
                "weather", "notes", "heatmap", "activity" }) do
            ZenSpec.replace("modules/library/home/widgets/" .. id, { id = id, build = function() end })
        end
        ZenSpec.unload("modules/library/home/components/registry")
        ZenSpec.unload("modules/library/home/pages")
        Pages = require("modules/library/home/pages")
    end)

    local function home()
        return { rows = { order = ORDER, enabled = { datetime = true, featured = true } } }
    end

    it("keeps page 1 in rows so a store without pages has one page", function()
        local dcfg = home()
        Pages.normalize(dcfg, ORDER)
        assert.is_nil(dcfg.pages)
        assert.equals(1, Pages.count(dcfg))
        assert.equals(dcfg.rows, Pages.rows(dcfg, 1))
        assert.equals(dcfg.rows, Pages.rows(dcfg, 3))
        assert.equals("Home", Pages.title(dcfg, 1))
    end)

    it("adds empty pages up to the limit", function()
        local dcfg = home()
        for i = 2, Pages.MAX do assert.equals(i, Pages.add(dcfg, "P" .. i, ORDER)) end
        assert.is_nil(Pages.add(dcfg, "one too many", ORDER))
        assert.equals(Pages.MAX, Pages.count(dcfg))
        assert.is_false(Pages.rows(dcfg, 2).enabled.datetime)
        assert.equals("P2", Pages.title(dcfg, 2))
    end)

    it("keeps a widget on the first page that has it", function()
        local dcfg = home()
        Pages.add(dcfg, "Two", ORDER)
        Pages.rows(dcfg, 2).enabled.featured = true
        Pages.rows(dcfg, 2).enabled.quotes = true
        Pages.normalize(dcfg, ORDER)
        assert.is_false(Pages.rows(dcfg, 2).enabled.featured)
        assert.is_true(Pages.rows(dcfg, 2).enabled.quotes)
        assert.equals(2, Pages.pageOf(dcfg, "quotes"))
        assert.equals(1, Pages.pageOf(dcfg, "featured"))
    end)

    it("leaves an empty first page empty instead of taking the defaults back from other pages", function()
        local dcfg = home()
        Pages.add(dcfg, "Empty", ORDER)
        Pages.reorder(dcfg, { 2, 1 })
        Pages.normalize(dcfg, ORDER, { datetime = true, featured = true })
        assert.is_false(dcfg.rows.enabled.datetime)
        assert.equals(2, Pages.pageOf(dcfg, "datetime"))
        assert.equals(2, Pages.pageOf(dcfg, "featured"))
    end)

    it("gives a sole page with no widget the defaults", function()
        local dcfg = { rows = { order = ORDER, enabled = {} } }
        Pages.normalize(dcfg, ORDER, { quotes = true })
        assert.is_true(dcfg.rows.enabled.quotes)
    end)

    it("moves the rows of the new first page into rows when reordering or removing", function()
        local dcfg = home()
        Pages.add(dcfg, "Two", ORDER)
        Pages.rows(dcfg, 2).enabled.quotes = true
        local first, second = dcfg.rows, Pages.rows(dcfg, 2)
        Pages.reorder(dcfg, { 2, 1 })
        assert.equals(second, dcfg.rows)
        assert.equals(first, Pages.rows(dcfg, 2))
        assert.is_nil(dcfg.pages[1].rows)
        assert.equals("Two", Pages.title(dcfg, 1))
        assert.is_true(Pages.remove(dcfg, 1))
        assert.equals(first, dcfg.rows)
        assert.equals(1, Pages.count(dcfg))
        assert.is_false(Pages.remove(dcfg, 1))
    end)

    it("keeps each page's box with its widgets through normalize, reorder and remove", function()
        local dcfg = home()
        dcfg.rows.box = { color = "mixed" }
        Pages.add(dcfg, "Two", ORDER)
        Pages.rows(dcfg, 2).box = { border = true }
        Pages.normalize(dcfg, ORDER)
        assert.same({ color = "mixed" }, Pages.rows(dcfg, 1).box)
        Pages.reorder(dcfg, { 2, 1 })
        assert.same({ border = true }, Pages.rows(dcfg, 1).box)
        assert.same({ color = "mixed" }, Pages.rows(dcfg, 2).box)
        Pages.remove(dcfg, 1)
        assert.same({ color = "mixed" }, dcfg.rows.box)
    end)
end)
