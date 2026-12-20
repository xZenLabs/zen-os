-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

describe("zen card", function()
    local ZenCard
    local colour

    before_each(function()
        colour = true
        ZenSpec.replace("common/ui/accent", { isSupported = function() return colour end })
        ZenSpec.replace("device", { screen = { scaleBySize = function(_self, n) return n end } })
        ZenSpec.replace("ui/size", { border = { thin = 1 } })
        ZenSpec.unload("common/ui/zen_card")
        ZenCard = require("common/ui/zen_card")
    end)

    it("draws a palette key, a custom colour, mixed colours or a border, and nothing else", function()
        assert.is_not_nil(ZenCard.active({ color = "blue" }))
        assert.is_not_nil(ZenCard.active({ color = "#A1b2C3" }))
        assert.is_not_nil(ZenCard.active({ color = "mixed" }))
        assert.is_not_nil(ZenCard.active({ border = true }))
        assert.is_not_nil(ZenCard.active({ border = "darker" }))
        assert.is_nil(ZenCard.active({ color = "none" }))
        assert.is_nil(ZenCard.active({ color = "#12345" }))
        assert.is_nil(ZenCard.active(nil))
    end)

    it("gives each widget the next colour with mixed, grays on a grayscale screen", function()
        local box = { color = "mixed", border = true }
        assert.equals("blue", ZenCard.itemStyle(box, 1).color)
        assert.equals("green", ZenCard.itemStyle(box, 2).color)
        assert.equals("blue", ZenCard.itemStyle(box, 7).color)
        assert.is_true(ZenCard.itemStyle(box, 2).border)
        assert.equals(40, ZenCard.itemStyle({ color = "mixed", opacity = 40 }, 1).opacity)
        colour = false
        assert.equals("gray_light", ZenCard.itemStyle(box, 1).color)
        assert.equals("gray", ZenCard.itemStyle(box, 2).color)
        assert.equals("gray_light", ZenCard.itemStyle(box, 3).color)
        local plain = { color = "#FFEEDD" }
        assert.equals(plain, ZenCard.itemStyle(plain, 4))
    end)

    local function recorder()
        local calls = {}
        local function record(name)
            return function(_self, x, y, w, h, a, b, c)
                calls[#calls + 1] = { name = name, x = x, y = y, w = w, h = h, color = name:find("Border") and b or a }
            end
        end
        return calls, {
            blendRectRGB32 = record("blendRectRGB32"), paintRectRGB32 = record("paintRectRGB32"),
            paintBorder = record("paintBorder"), paintBorderRGB32 = record("paintBorderRGB32"),
        }
    end

    it("fills solid at full opacity, blends below it, and paints nothing at zero", function()
        local calls, bb = recorder()
        ZenCard.paintFill(bb, 0, 0, 100, 100, { color = "#204060" })
        assert.equals("paintRectRGB32", calls[1].name)
        calls, bb = recorder()
        ZenCard.paintFill(bb, 0, 0, 100, 100, { color = "#204060", opacity = 50 })
        assert.equals("blendRectRGB32", calls[1].name)
        assert.equals(128, calls[1].color.alpha)
        calls, bb = recorder()
        ZenCard.paintFill(bb, 0, 0, 100, 100, { color = "#204060", opacity = 0 })
        assert.equals(0, #calls)
    end)

    it("keeps a partial fill inside the repainted region", function()
        local calls, bb = recorder()
        ZenCard.paintFill(bb, 0, 0, 100, 100, { color = "blue" }, { x = 40, y = 40, w = 20, h = 10 })
        assert.is_true(#calls > 0)
        for _i, call in ipairs(calls) do
            assert.is_true(call.x >= 40 and call.y >= 40 and call.x + call.w <= 60 and call.y + call.h <= 50)
        end
    end)

    it("draws a darker border in the background's color, and black or dark gray without one", function()
        local calls, bb = recorder()
        ZenCard.paintBorder(bb, 0, 0, 100, 100, { color = "#C8A064", border = "darker" })
        assert.equals("paintBorderRGB32", calls[1].name)
        assert.same({ 110, 88, 55 }, { calls[1].color.r, calls[1].color.g, calls[1].color.b })
        calls, bb = recorder()
        ZenCard.paintBorder(bb, 0, 0, 100, 100, { border = "darker" })
        assert.equals("paintBorder", calls[1].name)
        calls, bb = recorder()
        ZenCard.paintBorder(bb, 0, 0, 100, 100, { color = "blue" })
        assert.equals(0, #calls)
    end)

    it("clears white fills inside the box on every paint, for content swapped in place", function()
        local cleared = {}
        ZenSpec.replace("common/ui/background", { fill_depth = 0,
            clearWhiteBackgrounds = function(widget) cleared[#cleared + 1] = widget[1] end })
        local holder = { "first", paintTo = function() end }
        local card = ZenCard:new{ width = 100, height = 50, padding = 4, style = {}, holder }
        card:paintTo({}, 0, 0)
        holder[1] = "second"
        card:paintTo({}, 0, 0)
        assert.are.same({ "first", "second" }, cleared)
    end)
end)
