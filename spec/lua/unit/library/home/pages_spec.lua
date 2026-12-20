-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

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

    it("lets a widget be on several pages", function()
        local dcfg = home()
        Pages.add(dcfg, "Two", ORDER)
        Pages.rows(dcfg, 2).enabled.featured = true
        Pages.normalize(dcfg, ORDER)
        assert.is_true(Pages.rows(dcfg, 1).enabled.featured)
        assert.is_true(Pages.rows(dcfg, 2).enabled.featured)
    end)

    it("gives each page its own widget settings and preset through a view", function()
        local dcfg = home()
        dcfg.modules, dcfg.goals, dcfg.active_preset = { featured = { width = 3 } }, { daily = 1 }, "Zen Default"
        Pages.add(dcfg, "Two", ORDER)
        local view = Pages.view(dcfg, 2)
        assert.equals(dcfg, Pages.view(dcfg, 1))
        assert.equals(dcfg, Pages.root(view))
        assert.equals(2, Pages.pageOfView(view))
        assert.same({}, view.modules)
        assert.is_nil(view.active_preset)
        assert.equals(dcfg.goals, view.goals) -- Home's, shared with Stats
        view.modules.featured = { width = 4 }
        view.active_preset, view.show_status_bar = "Dashboard", false
        assert.equals(3, dcfg.modules.featured.width)
        assert.equals("Zen Default", dcfg.active_preset)
        assert.equals("Dashboard", dcfg.pages[2].active_preset)
        assert.is_false(dcfg.show_status_bar)
        assert.equals(Pages.rows(view, 2), view.rows)
        view.strip_memory = { active_id = "tbr" }
        assert.is_nil(dcfg.strip_memory) -- each page's strip remembers its own tab
    end)

    it("copies page 1's settings of its widgets to a page from before pages had their own", function()
        local dcfg = home()
        dcfg.modules = { quotes = { width = 3 }, featured = { width = 4 } }
        dcfg.quotes = { rotation = "refresh" }
        dcfg.pages = { {}, { title = "Old", rows = { order = ORDER, enabled = { quotes = true } } } }
        Pages.normalize(dcfg, ORDER)
        local view = Pages.view(dcfg, 2)
        assert.same({ quotes = { width = 3 } }, view.modules)
        assert.same({ rotation = "refresh" }, view.quotes)
        assert.are_not.equal(dcfg.modules.quotes, view.modules.quotes)
        view.modules.quotes.width = 6
        Pages.normalize(dcfg, ORDER)
        assert.equals(6, Pages.view(dcfg, 2).modules.quotes.width)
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

    it("moves each page's settings with it through reorder and remove", function()
        local dcfg = home()
        dcfg.modules, dcfg.active_preset = { featured = { width = 3 } }, "One"
        Pages.add(dcfg, "Two", ORDER)
        local second = Pages.view(dcfg, 2)
        second.modules.featured, second.active_preset = { width = 4 }, "Two"
        Pages.reorder(dcfg, { 2, 1 })
        assert.equals(4, dcfg.modules.featured.width)
        assert.equals("Two", dcfg.active_preset)
        assert.equals(3, Pages.view(dcfg, 2).modules.featured.width)
        assert.equals("One", second.active_preset) -- a view follows its index
        Pages.remove(dcfg, 1)
        assert.equals(3, dcfg.modules.featured.width)
        assert.equals("One", dcfg.active_preset)
        assert.is_nil(dcfg.pages)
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

    it("keeps each page's box and spacing with its widgets through normalize, reorder and remove", function()
        local dcfg = home()
        dcfg.rows.box = { color = "mixed" }
        Pages.add(dcfg, "Two", ORDER)
        Pages.rows(dcfg, 2).box = { border = true }
        Pages.rows(dcfg, 2).spacing = { margin = 20, gap = 0 }
        Pages.normalize(dcfg, ORDER)
        assert.same({ color = "mixed" }, Pages.rows(dcfg, 1).box)
        Pages.reorder(dcfg, { 2, 1 })
        assert.same({ border = true }, Pages.rows(dcfg, 1).box)
        assert.same({ margin = 20, gap = 0 }, Pages.rows(dcfg, 1).spacing)
        assert.same({ color = "mixed" }, Pages.rows(dcfg, 2).box)
        Pages.remove(dcfg, 1)
        assert.same({ color = "mixed" }, dcfg.rows.box)
    end)
end)
