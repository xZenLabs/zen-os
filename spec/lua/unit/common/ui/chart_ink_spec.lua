-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

require("ffi/loadlib")

describe("chart ink", function()
    local BB = require("ffi/blitbuffer")
    local accent, rounded, ChartInk

    before_each(function()
        accent, rounded = nil, false
        ZenSpec.replace("common/ui/accent", {
            isEnabled = function() return type(accent) == "cdata" end,
            color = function() return accent end,
        })
        ZenSpec.replace("config/manager", { get = function()
            return { features = { browser_cover_rounded_corners = rounded } }
        end })
        ZenSpec.unload("common/ui/chart_ink")
        ChartInk = require("common/ui/chart_ink")
    end)

    it("blends the accent over white by share, and has none without an accent", function()
        assert.is_nil(ChartInk.tint(0.5))
        accent = BB.ColorRGB32(0x20, 0x40, 0x80, 0xFF)
        assert.equals(accent, ChartInk.tint(1))
        local half = ChartInk.tint(0.5)
        assert.equals(0x8F, half:getR())
        assert.equals(0xBF, half:getB())
    end)

    it("follows Rounded corners for bar tops", function()
        assert.is_false(ChartInk.roundedBars())
        rounded = true
        assert.is_true(ChartInk.roundedBars())
    end)

    it("rounds only the top corners of a bar, in gray or in colour", function()
        for _i, case in ipairs({ { BB.TYPE_BB8, BB.COLOR_BLACK }, { BB.TYPE_BBRGB32, BB.ColorRGB32(0, 0, 0, 0xFF) } }) do
            local bb = BB.new(20, 20, case[1])
            bb:fill(BB.COLOR_WHITE)
            ChartInk.fill(bb, 2, 2, 10, 12, case[2], 4, true)
            local function ink(x, y) return bb:getPixel(x, y):getColor8().a end
            assert.equals(255, ink(2, 2))   -- top-left corner cut
            assert.equals(0, ink(6, 2))     -- top edge middle
            assert.equals(0, ink(2, 13))    -- bottom-left corner square
            assert.equals(0, ink(11, 13))
            bb:free()
        end
    end)

    it("outlines a bar with round top corners and a flat foot", function()
        for _i, case in ipairs({ { BB.TYPE_BB8, BB.COLOR_BLACK }, { BB.TYPE_BBRGB32, BB.ColorRGB32(0, 0, 0, 0xFF) } }) do
            for _r, radius in ipairs({ 0, 1, 4 }) do
                local bb = BB.new(20, 20, case[1])
                bb:fill(BB.COLOR_WHITE)
                ChartInk.border(bb, 2, 2, 10, 12, 2, case[2], radius, true)
                local function ink(x, y) return bb:getPixel(x, y):getColor8().a end
                assert.equals(radius > 0 and 255 or 0, ink(2, 2))
                assert.equals(0, ink(6, 2))
                for x = 2, 11 do assert.equals(0, ink(x, 13)) end -- the whole foot
                for y = 6, 13 do assert.equals(0, ink(2, y)); assert.equals(0, ink(11, y)) end
                assert.equals(255, ink(6, 8)) -- hollow
                assert.equals(255, ink(1, 13))
                assert.equals(255, ink(12, 13))
                assert.equals(255, ink(6, 14))
                bb:free()
            end
        end
    end)
end)
