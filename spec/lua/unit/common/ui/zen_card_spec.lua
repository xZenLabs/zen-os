describe("zen card", function()
    local ZenCard
    local colour

    before_each(function()
        colour = true
        ZenSpec.replace("common/ui/accent", { isSupported = function() return colour end })
        ZenSpec.unload("common/ui/zen_card")
        ZenCard = require("common/ui/zen_card")
    end)

    it("draws a palette key, a custom colour, mixed colours or a border, and nothing else", function()
        assert.is_not_nil(ZenCard.active({ color = "blue" }))
        assert.is_not_nil(ZenCard.active({ color = "#A1b2C3" }))
        assert.is_not_nil(ZenCard.active({ color = "mixed" }))
        assert.is_not_nil(ZenCard.active({ border = true }))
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
        colour = false
        assert.equals("gray_light", ZenCard.itemStyle(box, 1).color)
        assert.equals("gray", ZenCard.itemStyle(box, 2).color)
        assert.equals("gray_light", ZenCard.itemStyle(box, 3).color)
        local plain = { color = "#FFEEDD" }
        assert.equals(plain, ZenCard.itemStyle(plain, 4))
    end)
end)
