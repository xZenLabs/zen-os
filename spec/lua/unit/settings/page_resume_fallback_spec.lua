-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Settings reopens on its saved rows by label; when they have moved or gone, it opens on what is left.
describe("Zen settings resume after a move", function()
    local ctx = require("fixtures/settings_page")()
    local plugin = { config = {} }

    local function build(tree)
        require("modules/settings/settings").build = function() return { sub_item_table = tree } end
    end

    -- Saves Extras > Stats as the last page, then rebuilds the tree as `moved`.
    local function reopen_after(moved)
        local stats = { text = "Stats", sub_item_table = { { text = "Graph" } } }
        build({ { text = "Extras", sub_item_table = { stats } } })
        local first = ctx.PageModule.show(plugin)
        first:onMenuSelect(first.item_table[1])
        first:onMenuSelect(first.item_table[1])
        assert.are.equal("Stats", first.title_bar.title)
        first:closeMenu()
        build(moved)
        return ctx.PageModule.show(plugin)
    end

    it("finds a saved row at its new place among the same siblings", function()
        local page = reopen_after({ { text = "Extras", sub_item_table = {
            { text = "Zen OPDS", sub_item_table = { { text = "Mosaic" } } },
            { text = "Stats", sub_item_table = { { text = "Graph" } } },
        } } })
        assert.are.equal("Stats", page.title_bar.title)
        assert.are.equal(2, #page.item_table_stack)
    end)

    it("opens at the root when the first saved row is gone", function()
        local stats = { text = "Stats", sub_item_table = { { text = "Graph" } } }
        local page = reopen_after({ { text = "Integrations", sub_item_table = { stats } } })
        assert.are.equal("Settings", page.title_bar.title)
        assert.are.equal(0, #page.item_table_stack)
        assert.are.equal("Integrations", page.item_table[1].text)
    end)

    it("stops at the deepest saved row that still exists", function()
        local wrapped = { text = "Reading Wrapped", sub_item_table = { { text = "Show" } } }
        local page = reopen_after({ { text = "Extras", sub_item_table = { wrapped } } })
        assert.are.equal("Extras", page.title_bar.title)
        assert.are.equal(1, #page.item_table_stack)
    end)

    it("shows the page when the saved arrange opener is gone", function()
        local opened = false
        build({ { text = "Extras", sub_item_table = { { text = "Stats", sub_item_table = {
            { text = "Graphs", keep_menu_open = true, callback = function() opened = true end },
        } } } } })
        assert.is_true(ctx.PageModule.rememberStandaloneArrangeRoute({
            { text = "Extras", occurrence = 1 },
            { text = "Stats", occurrence = 1 },
        }, "Widgets", { "trend_graph" }))
        local page = ctx.PageModule.show(plugin)
        assert.are.equal("Stats", page.title_bar.title)
        assert.is_false(opened)
        assert.is_false(page.invisible)
        assert.is_false(page._closed)
        assert.is_nil(ctx.PageModule.claimArrangeRoute())
    end)
end)
