-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

describe("home edit mode", function()
    local Editor, Pages
    local ORDER = { "datetime", "featured", "strip", "quotes" }

    before_each(function()
        for _i, id in ipairs({ "datetime", "featured", "stats_triplet", "reading_goals", "strip", "quotes",
                "weather", "notes", "heatmap", "activity" }) do
            ZenSpec.replace("modules/library/home/widgets/" .. id, { id = id, label = id, size = "s", build = function() end })
        end
        -- Half width at its narrowest, so a drop where it is has no narrower spot to offer.
        ZenSpec.replace("modules/library/home/widgets/quotes",
            { id = "quotes", label = "quotes", size = "s", widths = { 3, 4, 6 }, build = function() end })
        ZenSpec.replace("modules/library/home/widgets/stat",
            { id = "stat", label = "stat", size = "xs", multiple = true, widths = { 1, 2, 3, 6 }, build = function() end })
        ZenSpec.unload("modules/library/home/components/registry")
        ZenSpec.unload("modules/library/home/pages")
        ZenSpec.unload("modules/library/home/editor")
        Pages = require("modules/library/home/pages")
        Editor = require("modules/library/home/editor")
    end)

    local function home()
        local dcfg = { modules = {}, rows = { order = { "datetime", "featured", "strip", "quotes" },
            enabled = { datetime = true, featured = true, quotes = true } } }
        Pages.normalize(dcfg, ORDER, {})
        return dcfg
    end

    it("drops a widget where another one is, before it from below and after it from above", function()
        local dcfg = home()
        assert.is_true(Editor.moveTo(dcfg, 1, "quotes", "datetime"))
        assert.are.same({ "quotes", "datetime", "featured" }, Editor.ids(dcfg, 1))
        assert.is_true(Editor.moveTo(dcfg, 1, "quotes", "featured"))
        assert.are.same({ "datetime", "featured", "quotes" }, Editor.ids(dcfg, 1))
        assert.is_false(Editor.moveTo(dcfg, 1, "quotes", "quotes"))
    end)

    it("sets a width only while the page still packs", function()
        local dcfg = home()
        assert.are.same({ 3, 4, 6 }, Editor.widths("featured"))
        assert.are.same({ true, true }, { Editor.setWidth(dcfg, 1, "featured", 3) })
        assert.equals(3, Editor.width(dcfg, 1, "featured"))
        assert.are.same({ false, true }, { Editor.setWidth(dcfg, 1, "featured", 3) })
    end)

    it("counts side-by-side widgets once when checking a page for room", function()
        local dcfg = home()
        for _i, id in ipairs({ "stats_triplet", "reading_goals", "strip", "notes", "weather", "heatmap", "activity" }) do
            if Editor.fits(dcfg, 1, id) then Editor.place(dcfg, 1, id) end
        end
        local spare
        for _i, entry in ipairs(Editor.addable(dcfg, 1)) do spare = spare or entry.id end
        assert.is_truthy(spare)
        assert.is_false(Editor.fits(dcfg, 1, spare))
        for _i, id in ipairs(Editor.ids(dcfg, 1)) do dcfg.modules[id] = { width = 3 } end
        dcfg.modules[spare] = { width = 3 }
        assert.is_true(Editor.fits(dcfg, 1, spare))
    end)

    it("shows a widget on several pages, each with its own settings", function()
        local dcfg = home()
        Pages.add(dcfg, "Two", ORDER)
        Editor.place(dcfg, 2, "featured")
        Editor.setWidth(dcfg, 2, "featured", 3)
        assert.are.same({ "datetime", "featured", "quotes" }, Editor.ids(dcfg, 1))
        assert.are.same({ "featured" }, Editor.ids(dcfg, 2))
        assert.equals(6, Editor.width(dcfg, 1, "featured"))
        assert.equals(3, Editor.width(dcfg, 2, "featured"))
        local addable = {}
        for _i, entry in ipairs(Editor.addable(dcfg, 2)) do addable[entry.id] = true end
        assert.is_nil(addable.featured)
        assert.is_true(addable.quotes)
    end)

    it("selects the widget after a removed one, else the one before", function()
        local dcfg = home()
        assert.equals("featured", Editor.remove(dcfg, 1, "datetime"))
        assert.equals("featured", Editor.remove(dcfg, 1, "quotes"))
        assert.is_nil(Editor.remove(dcfg, 1, "featured"))
    end)

    it("adds numbered copies of a widget that can be on Home more than once", function()
        local dcfg = home()
        local Registry = require("modules/library/home/components/registry")
        local function addable(type_id)
            for _i, entry in ipairs(Editor.addable(dcfg, 1)) do
                if entry.id == type_id or entry.id:match("^" .. type_id .. "_%d+$") then return entry end
            end
        end
        assert.equals("stat", addable("stat").id)
        Editor.place(dcfg, 1, "stat")
        assert.equals("stat_2", addable("stat").id)
        Editor.place(dcfg, 1, "stat_2")
        assert.equals("stat", Registry.get("stat_2").id)
        assert.is_nil(Registry.get("quotes_2"))
        assert.are.same({ "datetime", "featured", "quotes", "stat", "stat_2" }, Editor.ids(dcfg, 1))
        assert.is_nil(addable("featured"))
        Editor.remove(dcfg, 1, "stat")
        assert.equals("stat", addable("stat").id)
    end)

    it("lists only the widgets a page has room for when asked", function()
        local dcfg = home()
        for _i, id in ipairs({ "stats_triplet", "reading_goals", "strip", "notes", "weather", "heatmap", "activity" }) do
            if Editor.fits(dcfg, 1, id) then Editor.place(dcfg, 1, id) end
        end
        assert.is_true(#Editor.addable(dcfg, 1, true) < #Editor.addable(dcfg, 1))
        for _i, entry in ipairs(Editor.addable(dcfg, 1, true)) do assert.is_true(Editor.fits(dcfg, 1, entry.id)) end
        Pages.add(dcfg, "Blank", ORDER)
        assert.equals(#Editor.addable(dcfg, 2), #Editor.addable(dcfg, 2, true))
    end)

    it("sets a height only while the page still packs, and back to automatic", function()
        local dcfg = home()
        assert.is_nil(Editor.height(dcfg, 1, "featured"))
        assert.are.same({ true, true }, { Editor.setSize(dcfg, 1, "featured", nil, 3) })
        assert.equals(3, Editor.height(dcfg, 1, "featured"))
        assert.are.same({ false, false }, { Editor.setSize(dcfg, 1, "featured", nil, 8) })
        assert.equals(3, Editor.height(dcfg, 1, "featured"))
        assert.are.same({ true, true }, { Editor.setSize(dcfg, 1, "featured", 3, false) })
        assert.are.same({ 3, nil }, { Editor.width(dcfg, 1, "featured"), Editor.height(dcfg, 1, "featured") })
    end)

    it("narrows the widget beside one it widens when that keeps them in one row", function()
        local dcfg = home()
        Editor.setWidth(dcfg, 1, "datetime", 3)
        Editor.setWidth(dcfg, 1, "featured", 3)
        assert.are.same({ true, true }, { Editor.setWidth(dcfg, 1, "featured", 4) })
        assert.are.same({ 2, 4 }, { Editor.width(dcfg, 1, "datetime"), Editor.width(dcfg, 1, "featured") })
        -- Full width leaves no room at datetime's narrowest: it moves to a row of its own instead.
        assert.are.same({ true, true }, { Editor.setWidth(dcfg, 1, "featured", 6) })
        assert.are.same({ 2, 6 }, { Editor.width(dcfg, 1, "datetime"), Editor.width(dcfg, 1, "featured") })
    end)

    it("keeps a widget's own height beside a taller one, stacks the next under it, and narrows the stack together", function()
        local dcfg = home()
        assert.are.same({ true, true }, { Editor.setSize(dcfg, 1, "featured", 3, 4) })
        for _i, id in ipairs({ "stat", "stat_2" }) do
            Editor.place(dcfg, 1, id)
            assert.is_true(Editor.moveTo(dcfg, 1, id, "quotes"))
            assert.are.same({ true, true }, { Editor.setSize(dcfg, 1, id, 3, 2) })
        end
        local function row_of(id)
            local items = {}
            for _i, item_id in ipairs(Editor.ids(dcfg, 1)) do items[#items + 1] = Pages.item(dcfg, 1, item_id) end
            for _i, row in ipairs((require("modules/library/home/layout").pack(items, 20, 0))) do
                local spots, found = {}, false
                for _k, item in ipairs(row.items) do
                    spots[#spots + 1] = { item.id, item._home_col, item._home_y }
                    found = found or item.id == id
                end
                if found then return spots end
            end
        end
        assert.are.same({ { "featured", 0, 0 }, { "stat", 3, 0 }, { "stat_2", 3, 2 } }, row_of("stat"))
        assert.are.same({ 2, 2 }, { Editor.height(dcfg, 1, "stat"), Editor.height(dcfg, 1, "stat_2") })
        assert.are.same({ true, true }, { Editor.setWidth(dcfg, 1, "featured", 4) })
        assert.are.same({ { "featured", 0, 0 }, { "stat", 4, 0 }, { "stat_2", 4, 2 } }, row_of("stat"))
    end)

    local function spots(dcfg)
        local items = {}
        for _i, item_id in ipairs(Editor.ids(dcfg, 1)) do items[#items + 1] = Pages.item(dcfg, 1, item_id) end
        local out = {}
        for r, row in ipairs((require("modules/library/home/layout").pack(items, 20, 0))) do
            for _k, item in ipairs(row.items) do out[item.id] = { r, item._home_col, item._home_w } end
        end
        return out
    end

    it("drops a widget on blank room, keeping the room it leaves blank", function()
        local dcfg = home()
        Editor.setWidth(dcfg, 1, "datetime", 3)
        Editor.setWidth(dcfg, 1, "featured", 3)
        Editor.setWidth(dcfg, 1, "quotes", 3)
        -- datetime and featured share row 1; quotes has row 2 to itself, blank on its right.
        assert.is_nil(Editor.spot(dcfg, 1, "quotes", 2, 1)) -- where it is
        local spot = Editor.spot(dcfg, 1, "quotes", 2, 4.5)
        assert.are.same({ 2, 3, 3, 0 }, { spot.row, spot.col, spot.w, spot.y })
        assert.is_true(Editor.moveToSpot(dcfg, 1, "quotes", spot))
        assert.are.same({ 2, 3, 3 }, spots(dcfg).quotes)
        -- Moving featured down leaves its half of row 1 blank rather than pulling quotes up.
        assert.is_true(Editor.moveToSpot(dcfg, 1, "featured", Editor.spot(dcfg, 1, "featured", 2, 1)))
        assert.are.same({ datetime = { 1, 0, 3 }, featured = { 2, 0, 3 }, quotes = { 2, 3, 3 } }, spots(dcfg))
        -- A wide widget pushes the date down without shrinking.
        Editor.setWidth(dcfg, 1, "datetime", 2)
        Editor.place(dcfg, 1, "stat")
        Editor.setWidth(dcfg, 1, "stat", 6)
        spot = Editor.spot(dcfg, 1, "stat", 1, 5)
        assert.are.same({ 1, 0, 6 }, { spot.row, spot.col, spot.w })
        assert.is_true(Editor.moveToSpot(dcfg, 1, "stat", spot))
        assert.are.same({ stat = { 1, 0, 6 }, datetime = { 2, 0, 2 }, featured = { 3, 0, 3 },
            quotes = { 3, 3, 3 } }, spots(dcfg))
    end)

    it("pushes into a free column below and keeps widgets above the drop", function()
        local dcfg = home()
        dcfg.modules = { datetime = { width = 3, height = 4 }, featured = { width = 3, height = 2 },
            quotes = { width = 3 } }
        local gap = Editor.spot(dcfg, 1, "quotes", 1, 4.5, math.huge)
        assert.is_true(gap.below)
        local under = Editor.spot(dcfg, 1, "quotes", 1, 4.5, 2)
        assert.is_true(under.below)
        assert.is_true(Editor.moveToSpot(dcfg, 1, "quotes", under))
        assert.are.same({ datetime = { 1, 0, 3 }, featured = { 1, 3, 3 }, quotes = { 2, 3, 3 } }, spots(dcfg))
        local above = Editor.spot(dcfg, 1, "quotes", 1, 4.5)
        assert.is_true(Editor.moveToSpot(dcfg, 1, "quotes", above))
        assert.are.same({ datetime = { 1, 0, 3 }, quotes = { 1, 3, 3 }, featured = { 2, 3, 3 } }, spots(dcfg))
    end)

    it("narrows only when pushing would overflow and refuses a drop with no room", function()
        local dcfg = home()
        dcfg.modules = { datetime = { width = 3, height = 2 }, featured = { width = 6, height = 2 },
            quotes = { width = 3, height = 2 }, stat = { width = 3, height = 2 } }
        dcfg.rows.order = { "datetime", "featured", "quotes", "stat" }
        dcfg.rows.enabled.stat = true
        local registry = require("modules/library/home/components/registry")
        stub(registry, "pageCapacity", function() return 6 end)
        local spot = Editor.spot(dcfg, 1, "stat", 1, 3)
        assert.equals(1, spot.w)
        assert.is_nil(Editor.spot(dcfg, 1, "stat", 2, 3))
        registry.pageCapacity:revert()
    end)

    it("widens into blank room and swaps widgets dropped on one another once the page is placed by hand", function()
        local dcfg = home()
        Editor.setWidth(dcfg, 1, "datetime", 2)
        Editor.setWidth(dcfg, 1, "featured", 3)
        assert.is_true(Editor.moveToSpot(dcfg, 1, "featured", Editor.spot(dcfg, 1, "featured", 1, 4.5)))
        assert.are.same({ { 1, 0, 2 }, { 1, 3, 3 } }, { spots(dcfg).datetime, spots(dcfg).featured })
        assert.are.same({ true, true }, { Editor.setWidth(dcfg, 1, "datetime", 3) })
        assert.are.same({ { 1, 0, 3 }, { 1, 3, 3 } }, { spots(dcfg).datetime, spots(dcfg).featured })
        -- Full-width quotes takes datetime's row, so featured beside it goes to a row of its own.
        assert.are.same({ true, true }, { Editor.moveTo(dcfg, 1, "datetime", "quotes") })
        assert.are.same({ quotes = { 1, 0, 6 }, featured = { 2, 3, 3 }, datetime = { 3, 0, 3 } }, spots(dcfg))
    end)

    it("steps past the row next to it, keeping a page that flows flowing", function()
        local dcfg = home()
        Editor.setWidth(dcfg, 1, "featured", 3)
        Editor.setWidth(dcfg, 1, "quotes", 3)
        -- datetime over featured and quotes: down past both, and back up.
        assert.are.same({ true, true }, { Editor.step(dcfg, 1, "datetime", 0, 1) })
        assert.are.same({ "featured", "quotes", "datetime" }, Editor.ids(dcfg, 1))
        assert.are.same({ false, true }, { Editor.step(dcfg, 1, "datetime", 0, 1) })
        assert.are.same({ false, true }, { Editor.step(dcfg, 1, "datetime", 1, 0) })
        assert.are.same({ true, true }, { Editor.step(dcfg, 1, "datetime", 0, -1) })
        assert.are.same({ "datetime", "featured", "quotes" }, Editor.ids(dcfg, 1))
        -- Sideways the two halves trade places; nothing is past the edge.
        assert.are.same({ true, true }, { Editor.step(dcfg, 1, "featured", 1, 0) })
        assert.are.same({ datetime = { 1, 0, 6 }, quotes = { 2, 0, 3 }, featured = { 2, 3, 3 } }, spots(dcfg))
        assert.are.same({ false, true }, { Editor.step(dcfg, 1, "featured", 1, 0) })
        assert.is_nil(Pages.places(dcfg, 1))
    end)

    it("steps into blank room, out of a shared row, and past rows on a page placed by hand", function()
        local dcfg = home()
        Editor.setWidth(dcfg, 1, "datetime", 2)
        Editor.setWidth(dcfg, 1, "featured", 3)
        assert.are.same({ datetime = { 1, 0, 2 }, featured = { 1, 2, 3 }, quotes = { 2, 0, 6 } }, spots(dcfg))
        assert.is_true(Editor.step(dcfg, 1, "featured", 1, 0)) -- the one blank column
        assert.are.same({ 1, 3, 3 }, spots(dcfg).featured)
        assert.is_true(Editor.step(dcfg, 1, "datetime", 1, 0))
        assert.are.same({ 1, 1, 2 }, spots(dcfg).datetime)
        -- Widgets of different widths trade places without overlapping.
        assert.is_true(Editor.step(dcfg, 1, "datetime", 1, 0))
        assert.are.same({ datetime = { 1, 4, 2 }, featured = { 1, 1, 3 }, quotes = { 2, 0, 6 } }, spots(dcfg))
        -- Alone in its row, quotes trades places with the whole row above.
        assert.is_true(Editor.step(dcfg, 1, "quotes", 0, -1))
        assert.are.same({ quotes = { 1, 0, 6 }, datetime = { 2, 4, 2 }, featured = { 2, 1, 3 } }, spots(dcfg))
        -- Nothing is below datetime: it leaves its row, then comes back up beside featured.
        assert.is_true(Editor.step(dcfg, 1, "datetime", 0, 1))
        assert.are.same({ quotes = { 1, 0, 6 }, featured = { 2, 1, 3 }, datetime = { 3, 4, 2 } }, spots(dcfg))
        assert.are.same({ false, true }, { Editor.step(dcfg, 1, "datetime", 0, 1) })
        assert.is_true(Editor.step(dcfg, 1, "datetime", 0, -1))
        assert.are.same({ quotes = { 1, 0, 6 }, featured = { 2, 1, 3 }, datetime = { 2, 4, 2 } }, spots(dcfg))
    end)

    it("steps over a widget stacked in its row, and stays put when the page has no room", function()
        local dcfg = home()
        dcfg.modules = { datetime = { width = 3, height = 4 }, featured = { width = 3, height = 2 },
            quotes = { width = 3, height = 2 } }
        assert.are.same({ datetime = { 1, 0, 3 }, featured = { 1, 3, 3 }, quotes = { 1, 3, 3 } }, spots(dcfg))
        assert.is_true(Editor.step(dcfg, 1, "quotes", 0, -1))
        assert.are.same({ "datetime", "quotes", "featured" }, Editor.ids(dcfg, 1))
        local registry = require("modules/library/home/components/registry")
        stub(registry, "pageCapacity", function() return 4 end)
        assert.are.same({ false, false }, { Editor.step(dcfg, 1, "datetime", 0, 1) })
        registry.pageCapacity:revert()
        assert.are.same({ "datetime", "quotes", "featured" }, Editor.ids(dcfg, 1))
    end)

    it("puts a new widget in blank room, at its own width first, else the widest that fits", function()
        local dcfg = home()
        -- Room for it at the end leaves a page that flows flowing.
        Editor.place(dcfg, 1, "notes")
        assert.is_nil(Pages.places(dcfg, 1))
        Editor.remove(dcfg, 1, "notes")
        for _i, id in ipairs({ "datetime", "featured", "quotes" }) do Editor.setWidth(dcfg, 1, id, 3) end
        dcfg.modules.stat = { width = 3 }
        Editor.place(dcfg, 1, "stat")
        assert.are.same({ 2, 3, 3 }, spots(dcfg).stat)
        local last
        for _i = 1, 20 do
            local id = Editor.newId(dcfg, 1, "stat")
            dcfg.modules[id] = { width = 6 }
            if not Editor.fits(dcfg, 1, id) then break end
            Editor.place(dcfg, 1, id)
            last = id
        end
        assert.equals(6, Editor.width(dcfg, 1, last))
        Editor.setWidth(dcfg, 1, last, 3)
        local id = Editor.newId(dcfg, 1, "stat")
        dcfg.modules[id] = { width = 6 }
        assert.is_true(Editor.fits(dcfg, 1, id))
        Editor.place(dcfg, 1, id)
        assert.are.same({ spots(dcfg)[last][1], 3, 3 }, spots(dcfg)[id])
        assert.is_false(Editor.canAdd(dcfg, 1))
    end)

    it("keeps landscape's layout apart from portrait's once edited there", function()
        local w, h = 1448, 1072
        ZenSpec.fake("device", { screen = { getWidth = function() return w end, getHeight = function() return h end } })
        local dcfg = home()
        -- Until edited, landscape shows portrait's layout, a full-width widget at half width.
        assert.equals(3, Editor.width(dcfg, 1, "featured"))
        assert.are.same({ true, true }, { Editor.setSize(dcfg, 1, "featured", 4, nil) })
        assert.is_true(Editor.moveTo(dcfg, 1, "quotes", "datetime"))
        Editor.remove(dcfg, 1, "datetime")
        assert.are.same({ "quotes", "featured" }, Editor.ids(dcfg, 1))
        assert.equals(4, Editor.width(dcfg, 1, "featured"))

        w, h = h, w
        assert.are.same({ "datetime", "featured", "quotes" }, Editor.ids(dcfg, 1))
        assert.equals(6, Editor.width(dcfg, 1, "featured"))
        assert.is_nil((Pages.view(dcfg, 1).modules.featured or {}).width)
        assert.are.same({ true, true }, { Editor.setSize(dcfg, 1, "featured", 3, nil) })

        w, h = h, w
        assert.equals(4, Editor.width(dcfg, 1, "featured"))
        assert.are.same({ "quotes", "featured" }, Editor.ids(dcfg, 1))
    end)
end)
