describe("home edit mode", function()
    local Editor, Pages
    local ORDER = { "datetime", "featured", "strip", "quotes" }

    before_each(function()
        for _i, id in ipairs({ "datetime", "featured", "stats_triplet", "reading_goals", "strip", "quotes",
                "weather", "notes", "heatmap", "activity" }) do
            ZenSpec.replace("modules/library/home/widgets/" .. id, { id = id, label = id, size = "s", build = function() end })
        end
        ZenSpec.replace("modules/library/home/widgets/stat",
            { id = "stat", label = "stat", size = "xs", multiple = true, build = function() end })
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

    it("moves a widget past the ones that are off", function()
        local dcfg = home()
        assert.is_true(Editor.move(dcfg, 1, "quotes", -1))
        assert.are.same({ "datetime", "quotes", "featured" }, Editor.ids(dcfg, 1))
        assert.is_false(Editor.move(dcfg, 1, "datetime", -1))
    end)

    it("steps a widget's width down through the widths it lays out at, then back to full", function()
        local dcfg = home()
        local seen = {}
        for _i = 1, 4 do
            assert.is_true(Editor.nextWidth(dcfg, "featured"))
            seen[#seen + 1] = dcfg.modules.featured.width
        end
        assert.are.same({ 4, 3, 6, 4 }, seen)
        assert.is_false(Editor.nextWidth(dcfg, "strip"))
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

    it("moves a widget between pages and selects a neighbour after removing one", function()
        local dcfg = home()
        Pages.add(dcfg, "Two", ORDER)
        Editor.place(dcfg, 2, "featured")
        assert.are.same({ "datetime", "quotes" }, Editor.ids(dcfg, 1))
        assert.are.same({ "featured" }, Editor.ids(dcfg, 2))
        assert.equals("quotes", Editor.remove(dcfg, 1, "datetime"))
        assert.is_nil(Editor.remove(dcfg, 1, "quotes"))
        local addable = {}
        for _i, entry in ipairs(Editor.addable(dcfg, 1)) do addable[entry.id] = entry.page or 0 end
        assert.equals(2, addable.featured)
        assert.equals(0, addable.quotes)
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
end)
