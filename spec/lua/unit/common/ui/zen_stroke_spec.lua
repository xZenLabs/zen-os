-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

describe("Stroke", function()
    local Stroke, original_settings, smooth

    -- Records every blended pixel as its alpha; a pixel blended twice is an error.
    local function canvas(w, h)
        local pixels = {}
        return {
            pixels = pixels,
            getWidth = function() return w end,
            getHeight = function() return h end,
            setPixelBlend = function(_self, x, y, color)
                assert.is_true(x >= 0 and x < w and y >= 0 and y < h, "pixel outside the buffer")
                local key = x .. "," .. y
                assert.is_nil(pixels[key], "pixel blended twice: " .. key)
                pixels[key] = color.alpha
            end,
        }
    end
    local color = { getColorRGB32 = function() return { alpha = 0xFF } end }

    local function count(pixels, alpha)
        local n = 0
        for _key, value in pairs(pixels) do
            if alpha == nil or value == alpha then n = n + 1 end
        end
        return n
    end

    before_each(function()
        smooth = true
        original_settings = rawget(_G, "G_reader_settings")
        _G.G_reader_settings = { nilOrTrue = function() return smooth end }
        ZenSpec.unload("common/ui/zen_stroke")
        Stroke = require("common/ui/zen_stroke")
    end)

    after_each(function()
        _G.G_reader_settings = original_settings
        ZenSpec.unload("common/ui/zen_stroke")
    end)

    it("keeps a straight line of even thickness crisp on whole pixel rows", function()
        local bb = canvas(100, 40)
        local stroke = Stroke.new(0, 0, 100, 40)
        stroke:line(20, 20, 60, 20, 4)
        stroke:paint(bb, color)
        for row = 18, 21 do assert.are.equal(0xFF, bb.pixels["40," .. row]) end
        assert.is_nil(bb.pixels["40,17"])
        assert.is_nil(bb.pixels["40,22"])
    end)

    it("softens the edges of a slanted line unless UI anti-aliasing is off", function()
        local bb = canvas(100, 100)
        local stroke = Stroke.new(0, 0, 100, 100)
        stroke:line(10, 10, 80, 50, 3)
        stroke:paint(bb, color)
        local soft = count(bb.pixels) - count(bb.pixels, 0xFF)
        assert.is_true(soft > 40)

        smooth = false
        bb = canvas(100, 100)
        stroke = Stroke.new(0, 0, 100, 100)
        stroke:line(10, 10, 80, 50, 3)
        stroke:paint(bb, color)
        assert.are.equal(count(bb.pixels), count(bb.pixels, 0xFF))
    end)

    it("blends overlapping segments once, at the stronger coverage", function()
        local single = canvas(100, 100)
        local stroke = Stroke.new(0, 0, 100, 100)
        stroke:line(10, 10, 80, 50, 3)
        stroke:paint(single, color)

        -- The same line in two halves that share a joint.
        local joined = canvas(100, 100)
        stroke = Stroke.new(0, 0, 100, 100)
        stroke:line(10, 10, 45, 30, 3)
        stroke:line(45, 30, 80, 50, 3)
        stroke:paint(joined, color)
        assert.are.same(single.pixels, joined.pixels)
    end)

    it("leaves gaps between dashes and runs the pattern on across joined lines", function()
        local single = canvas(120, 20)
        local stroke = Stroke.new(0, 0, 120, 20)
        assert.are.equal(4, stroke:dashes(10, 10, 110, 10, 3, 8, 8))
        stroke:paint(single, color)
        assert.are.equal(0xFF, single.pixels["12,10"])
        assert.is_nil(single.pixels["23,10"])
        assert.are.equal(0xFF, single.pixels["28,10"])

        local joined = canvas(120, 20)
        stroke = Stroke.new(0, 0, 120, 20)
        local offset = stroke:dashes(10, 10, 53, 10, 3, 8, 8)
        stroke:dashes(53, 10, 110, 10, 3, 8, 8, offset)
        stroke:paint(joined, color)
        assert.are.same(single.pixels, joined.pixels)
    end)

    it("draws a dot as a disc of the given diameter", function()
        local bb = canvas(60, 60)
        local stroke = Stroke.new(0, 0, 60, 60)
        stroke:dot(30, 30, 9)
        stroke:paint(bb, color)
        assert.are.equal(0xFF, bb.pixels["30,30"])
        assert.are.equal(0xFF, bb.pixels["26,30"])
        assert.are.equal(0xFF, bb.pixels["34,30"])
        assert.is_nil(bb.pixels["36,30"])
        assert.is_nil(bb.pixels["34,34"])
    end)

    it("clips to its area and to the buffer", function()
        local bb = canvas(50, 50)
        local stroke = Stroke.new(40, 40, 30, 30)
        stroke:line(0, 45, 200, 45, 3)
        stroke:paint(bb, color)
        assert.is_true(count(bb.pixels) > 0)
        for key in pairs(bb.pixels) do
            assert.is_true(tonumber(key:match("^(%d+),")) >= 40)
        end
        stroke = Stroke.new(0, 0, 20, 20)
        stroke:line(100, 100, 200, 200, 3)
        stroke:paint(canvas(50, 50), color)
        assert.is_nil(stroke.left)
    end)
end)
