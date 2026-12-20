-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

describe("home stat widget", function()
    local Stat, built

    before_each(function()
        built = nil
        ZenSpec.replace("modules/library/home/widgets/stats_triplet", {
            FIELDS = {
                today_duration = { id = "today_duration", label = "Read today" },
                library_authors = { id = "library_authors", label = "Authors", library = true, open = "authors" },
            },
            buildStats = function(ctx, fields)
                built = { ctx = ctx, fields = fields }
                return "widget"
            end,
        })
        ZenSpec.fake("device")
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

    it("opens a library count's view on a tap or key press, and leaves a reading stat alone", function()
        local opened, actions = {}, nil
        local function ctx(field, touch)
            ZenSpec.fake("device", { isTouchDevice = function() return touch end })
            return { width = 100, height = 40, module_cfg = { field = field },
                executeControl = function(entry) opened[#opened + 1] = entry.id return true end,
                setWidgetActions = function(a) actions = a end }
        end
        ZenSpec.replace("ui/geometry", { new = function(_self, o)
            o.contains = function(self, pos) return pos.x < self.w and pos.y < self.h end
            return o
        end })
        ZenSpec.replace("ui/gesturerange", { new = function(_self, o) return o end })
        ZenSpec.replace("ui/widget/container/inputcontainer", { new = function(_self, o) return o end })

        assert.equals("widget", Stat.build(ctx("today_duration", true)))
        assert.is_nil(actions)

        local tile = Stat.build(ctx("library_authors", true))
        assert.equals("widget", tile[1])
        assert.is_false(tile:onTapStat(nil, { pos = { x = 300, y = 10 } }))
        assert.is_true(tile:onTapStat(nil, { pos = { x = 50, y = 10 } }))
        assert.is_true(actions.activate())
        assert.same({ "authors", "authors" }, opened)

        -- Without touch the tile is the plain widget, opened by its key action.
        assert.equals("widget", Stat.build(ctx("library_authors", false)))
        assert.is_true(actions.activate())
    end)

    it("can be on Home more than once and as narrow as a sixth", function()
        assert.is_true(Stat.multiple)
        assert.equals(1, Stat.widths[1])
    end)
end)
