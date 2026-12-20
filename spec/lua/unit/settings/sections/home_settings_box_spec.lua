-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

describe("Home widget width and height settings", function()
    local Pages, pctx
    local w, h
    local ORDER = { "datetime", "featured", "quotes" }

    before_each(function()
        w, h = 1072, 1448
        ZenSpec.fake("device", { screen = { getWidth = function() return w end, getHeight = function() return h end } })
        for _i, id in ipairs({ "datetime", "featured", "stats_triplet", "reading_goals", "strip", "quotes",
                "weather", "notes", "heatmap", "activity", "stat" }) do
            ZenSpec.replace("modules/library/home/widgets/" .. id, { id = id, label = id, size = "s", build = function() end })
        end
        for _i, name in ipairs({ "modules/library/home/components/registry", "modules/library/home/pages",
                "modules/library/home/editor", "modules/settings/sections/home_settings/box" }) do
            ZenSpec.unload(name)
        end
        Pages = require("modules/library/home/pages")
        local dcfg = { modules = {}, rows = { order = ORDER, enabled = { datetime = true, featured = true, quotes = true } } }
        Pages.normalize(dcfg, ORDER, {})
        pctx = { dcfg = Pages.view(dcfg, 1), page = 1, reinit_refresh = function() end }
        require("modules/settings/sections/home_settings/box")(pctx)
    end)

    local function choose(item, text)
        for _i, radio in ipairs(item.sub_item_table) do
            if radio.text == text then return radio.callback() end
        end
        error("no option " .. text)
    end

    it("sets landscape's own size in landscape and portrait's in portrait", function()
        w, h = h, w
        local width, height = pctx.build_width_item("featured"), pctx.build_height_item("featured")
        assert.are.equal("Width: Half", width.text_func())
        choose(width, "Two thirds")
        choose(height, "3")
        assert.are.same({ width = 4, height = 3 }, pctx.dcfg.landscape.sizes.featured)
        assert.is_nil(pctx.dcfg.modules.featured)
        assert.are.equal("Height: 3", height.text_func())

        w, h = h, w
        assert.are.equal("Width: Full", width.text_func())
        assert.are.equal("Height: Automatic", height.text_func())
        choose(width, "Half")
        assert.are.equal(3, pctx.dcfg.modules.featured.width)
        assert.are.equal(4, pctx.dcfg.landscape.sizes.featured.width)
    end)

    it("leaves width and height to edit mode's corner handle on a touch screen", function()
        ZenSpec.fake("device", { isTouchDevice = function() return true end })
        ZenSpec.unload("modules/settings/sections/home_settings/box")
        require("modules/settings/sections/home_settings/box")(pctx)
        assert.is_nil(pctx.build_width_item("featured"))
        assert.is_nil(pctx.build_height_item("featured"))
    end)
end)
