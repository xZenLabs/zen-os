describe("home stat widget", function()
    local Stat, built

    before_each(function()
        built = nil
        ZenSpec.replace("modules/library/home/widgets/stats_triplet", {
            FIELDS = {
                today_duration = { id = "today_duration", label = "Read today" },
                library_authors = { id = "library_authors", label = "Authors", library = true },
            },
            buildStats = function(ctx, fields)
                built = { ctx = ctx, fields = fields }
                return "widget"
            end,
        })
        ZenSpec.unload("modules/library/home/widgets/stat")
        Stat = require("modules/library/home/widgets/stat")
    end)

    it("defaults to time read today in a big plain cell", function()
        local mcfg = { field = "gone" }
        Stat.defaults(mcfg)
        assert.equals("today_duration", mcfg.field)
        assert.equals("none", mcfg.stat_style)
        assert.is_nil(mcfg.max_font_size)
        assert.equals("Stat: Read today", Stat.title(mcfg))
    end)

    it("asks the stats database only for its own field, and nothing for a library count", function()
        assert.are.same({ "today_duration" }, Stat.stats_fields({ field = "today_duration" }))
        assert.are.same({}, Stat.stats_fields({ field = "library_authors" }))
    end)

    it("builds one cell for its field", function()
        assert.equals("widget", Stat.build({ module_cfg = { field = "library_authors" } }))
        assert.equals(1, #built.fields)
        assert.equals("library_authors", built.fields[1].id)
        assert.is_true(built.ctx.module_cfg.max_font_size > 18)
        assert.equals("library_authors", built.ctx.module_cfg.field)
    end)

    it("can be on Home more than once and as narrow as a sixth", function()
        assert.is_true(Stat.multiple)
        assert.equals(1, Stat.widths[1])
    end)
end)
