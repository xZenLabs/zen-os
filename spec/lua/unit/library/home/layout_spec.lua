describe("home layout packing", function()
    local Layout, Registry

    before_each(function()
        for _i, id in ipairs({ "datetime", "featured", "stats_triplet", "reading_goals", "strip", "quotes", "weather", "notes", "heatmap", "activity" }) do
            ZenSpec.replace("modules/library/home/widgets/" .. id, { id = id, build = function() end })
        end
        ZenSpec.unload("modules/library/home/components/registry")
        ZenSpec.unload("modules/library/home/layout")
        Registry = require("modules/library/home/components/registry")
        Layout = require("modules/library/home/layout")
    end)

    local function item(id, w, size, extra)
        local entry = { id = id, type = id, size = size or "s", _home_w = w }
        for key, value in pairs(extra or {}) do entry[key] = value end
        return entry
    end

    local function ids(row)
        local out = {}
        for _i, entry in ipairs(row.items) do out[#out + 1] = entry.id end
        return out
    end

    it("takes a widget's width from its settings, full when unset or not one it lays out at", function()
        assert.equals(3, Registry.itemWidth(Registry.get("featured"), { width = 3 }))
        assert.equals(6, Registry.itemWidth(Registry.get("featured"), { width = 2 }))
        assert.equals(6, Registry.itemWidth(Registry.get("strip"), { width = 3 }))
        assert.equals(6, Registry.itemWidth(Registry.get("quotes"), nil))
        assert.equals(2, Registry.itemWidth({ id = "x", widths = { 2, 6 } }, { width = 2 }))
    end)

    it("fills rows left to right and starts a new row when an item does not fit", function()
        local rows = Layout.pack({
            item("a"), item("b", 3), item("c", 2), item("d", 4), item("e", 3),
        }, 20)
        assert.are.same({ { "a" }, { "b", "c" }, { "d" }, { "e" } },
            { ids(rows[1]), ids(rows[2]), ids(rows[3]), ids(rows[4]) })
        assert.are.same({ 0, 3 }, { rows[2].items[1]._home_col, rows[2].items[2]._home_col })
    end)

    it("gives a widget narrowed for landscape its width back when it is alone in its row", function()
        local rows = Layout.pack({
            item("featured", 3, "s", { _home_wide = 6 }), item("strip", 6),
            item("quotes", 3, "s", { _home_wide = 6 }), item("reading_goals", 3, "s", { _home_wide = 4 }),
            item("stats_triplet", 3, "s", { _home_wide = 4 }),
        }, 20, 0)
        assert.same({ 6, 6, 3, 3, 4 }, {
            rows[1].items[1]._home_w, rows[2].items[1]._home_w,
            rows[3].items[1]._home_w, rows[3].items[2]._home_w, rows[4].items[1]._home_w,
        })
    end)

    it("never lets columns overlap or leave the content width", function()
        for _i, content_w in ipairs({ 300, 599, 1000, 1263 }) do
            for _j, gap in ipairs({ 0, 4, 9 }) do
                for _k, widths in ipairs({ { 2, 2, 2 }, { 3, 3 }, { 4, 2 }, { 2, 4 }, { 6 } }) do
                    local col, right = 0, 0
                    for _l, w in ipairs(widths) do
                        local x, width = Layout.columns(content_w, gap, col, w)
                        assert.is_true(x >= right + (col > 0 and gap - 1 or 0))
                        right = x + width
                        col = col + w
                    end
                    assert.is_true(right <= content_w)
                end
            end
        end
    end)

    it("leaves out rows whose minimum heights no longer fit, and everything after them", function()
        local rows, overflow = Layout.pack({
            item("featured", 6, { units = 3.5 }),
            item("strip", 6, { units = 2.5 }),
            item("quotes", 6, { units = 1.5 }),
            item("extra", 6, "l"),
            item("last", 6, "xs"),
        }, 5)
        assert.equals(3, #rows)
        assert.are.same({ "extra", "last" }, { overflow[1].id, overflow[2].id })
    end)

    it("sizes a side-by-side row by its tallest item and its largest minimum", function()
        local rows = Layout.pack({
            item("stats_triplet", 3, "xs"), item("featured", 3, { units = 3.5 }),
        }, 10)
        assert.equals(1, #rows)
        assert.equals("featured", rows[1].component.id)
        assert.equals(2, Registry.minUnits(rows[1].component))
    end)

    it("uses the tallest preferred height, or none when any item has none", function()
        local function prefer(h) return function() return h end end
        local rows = Layout.pack({
            item("a", 3, "s", { preferredHeight = prefer(80) }),
            item("b", 3, "s", { preferredHeight = prefer(120) }),
            item("c", 3, "s", { preferredHeight = prefer(80) }),
            item("d", 3),
        }, 10, 8)
        assert.equals(120, rows[1].component.preferredHeight({ width = 600, config = {} }))
        assert.is_nil(rows[2].component.preferredHeight({ width = 600, config = {} }))
    end)

    it("lets a fill item take a row's free columns without sizing the row", function()
        local function prefer(h) return function() return h end end
        local a = item("a", 3, "s", { preferredHeight = prefer(80) })
        local rows = Layout.pack({ a, item("+", 3, { units = 1 }, { fill = true }) }, 10, 8)
        assert.are.same({ "a", "+" }, ids(rows[1]))
        assert.equals(a, rows[1].component)
        local alone = item("+", 6, { units = 1 }, { fill = true })
        assert.equals(alone, Layout.pack({ alone }, 10)[1].component)
    end)

    it("sizes a widget with its own height by that height, without growth", function()
        local comp = Registry.get("featured")
        assert.are.same({ 2, 3, 4, 5, 6, 7, 8 }, Registry.heights(comp))
        assert.is_nil(Registry.itemHeight(comp, {}))
        assert.equals(2, Registry.itemHeight(comp, { height = 1 }))
        assert.equals(8, Registry.itemHeight(comp, { height = 30 }))
        local fixed = Registry.resolveItem("featured", comp, { height = 3, width = 3 })
        assert.are.same({ 3, 3, 3 }, { fixed._home_fixed, fixed._home_units, Registry.minUnits(fixed) })
        local auto = Registry.resolveItem("strip", Registry.get("strip"), {})
        assert.is_nil(auto._home_fixed)
        local units = Registry.layoutUnits({ fixed, auto }, 10)
        assert.equals(3, units[1])
        assert.is_true(units[2] > Registry.baseSizeUnits(auto)) -- the automatic one takes the growth
        local tried = Registry.resolveItem("featured", comp, { height = 3 }, { height = false })
        assert.is_nil(tried._home_fixed)
    end)

    it("fixes a side-by-side row only when every widget in it has its own height", function()
        local function prefer(h) return function() return h end end
        local rows = Layout.pack({
            item("a", 3, "s", { _home_fixed = 2, _home_units = 2 }), item("b", 3, "s", { _home_fixed = 4, _home_units = 4 }),
            item("c", 3, "s", { _home_fixed = 3, _home_units = 3, preferredHeight = prefer(80) }),
            item("d", 3, "s", { preferredHeight = prefer(80) }),
        }, 20)
        assert.equals(4, rows[1].component._home_fixed)
        assert.equals(4, Registry.minUnits(rows[1].component))
        assert.is_false(rows[2].component._home_fixed)
        assert.equals(3, Registry.minUnits(rows[2].component))
        assert.is_nil(rows[2].component.preferredHeight({ width = 600, config = {} }))
    end)

    it("keeps a full-width single item as its own row component", function()
        local entry = item("quotes", 6, { units = 1.5 })
        local rows = Layout.pack({ entry }, 10)
        assert.equals(entry, rows[1].component)
    end)
end)
