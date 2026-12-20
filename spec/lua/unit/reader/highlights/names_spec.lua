-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

describe("reader highlight names", function()
    local function apply(plugin)
        return ZenSpec.applyFeature("modules/reader/highlights/names", plugin)
    end

    before_each(function()
        _G.ZEN_SPEC_PLUGIN = nil
        ZenSpec.unload("modules/reader/highlights/names")
    end)

    after_each(function()
        _G.ZEN_SPEC_PLUGIN = nil
        ZenSpec.unload("modules/reader/highlights/names")
    end)

    it("applies configured names without replacing native color customizations", function()
        local ReaderHighlight = {
            highlight_colors = {
                { "Red", "red" },
                { "Blue", "blue" },
            },
            getHighlightColorString = function(_self, color_name, force_orig)
                if color_name == "red" and not force_orig then return "Native red" end
                return color_name == "red" and "Red" or "Blue"
            end,
            getHighlightColorList = function()
                return {
                    { "Native red", "red", "#ff0000" },
                    { "Native blue", "blue", "#0000ff" },
                }
            end,
        }
        ZenSpec.replace("apps/reader/modules/readerhighlight", ReaderHighlight)
        local plugin = {
            config = { highlight_lookup = { color_names = { red = "Important" } } },
        }

        apply(plugin)

        assert.are.equal("Important", ReaderHighlight.highlight_colors[1][1])
        assert.are.equal("Blue", ReaderHighlight.highlight_colors[2][1])
        assert.are.equal("Important", ReaderHighlight:getHighlightColorString("red"))
        assert.are.equal("Red", ReaderHighlight:getHighlightColorString("red", true))
        local colors = ReaderHighlight:getHighlightColorList()
        assert.are.equal("Important", colors[1][1])
        assert.are.equal("Native blue", colors[2][1])

        plugin.config.highlight_lookup.color_names.red = nil
        apply(plugin)
        assert.are.equal("Red", ReaderHighlight.highlight_colors[1][1])
        assert.are.equal("Native red", ReaderHighlight:getHighlightColorString("red"))
    end)

    it("exposes added slots, hides deleted ones, and keeps both resolvable", function()
        local Blitbuffer = require("ffi/blitbuffer")
        local Colors = require("modules/reader/highlights/names/colors")
        local ReaderHighlight = {
            highlight_colors = { { "Red", "red" }, { "Blue", "blue" } },
            getHighlightColorString = function(_self, color_name) return color_name end,
        }
        ZenSpec.replace("apps/reader/modules/readerhighlight", ReaderHighlight)
        local settings = { color_names = {}, color_codes = {}, color_slots = { "red", "blue" } }
        local plugin = { config = { highlight_lookup = settings } }
        local function keys()
            local out = {}
            for _i, color in ipairs(ReaderHighlight.highlight_colors) do out[#out + 1] = color[2] end
            return table.concat(out, ",")
        end

        local key = Colors.add(settings, "#112233")
        apply(plugin)
        apply(plugin)
        assert.are.equal("red,blue,custom1,", keys() .. ",")
        assert.are.equal("Custom 1", ReaderHighlight.highlight_colors[3][1])
        assert.are.equal("#112233", Blitbuffer.HIGHLIGHT_COLORS[key])
        settings.color_names[key] = "Mine"
        apply(plugin)
        assert.are.equal("Mine", ReaderHighlight.highlight_colors[3][1])

        assert.is_true(Colors.remove(settings, "red"))
        assert.is_true(Colors.remove(settings, key))
        apply(plugin)
        assert.are.equal("blue", keys())
        assert.are.equal("#112233", Blitbuffer.HIGHLIGHT_COLORS[key])
        assert.are.equal("Mine", ReaderHighlight:getHighlightColorString(key))
        settings.color_names[key] = nil
        assert.are.equal("Custom 1", ReaderHighlight:getHighlightColorString(key))
        assert.is_false(Colors.remove(settings, "blue"))

        settings.color_slots = nil
        apply(plugin)
        assert.are.equal("red,blue", keys())
        assert.are.equal("custom2", Colors.add(settings, "#445566"))
        settings.color_codes = {}
        apply(plugin)
        assert.is_nil(Blitbuffer.HIGHLIGHT_COLORS[key])
    end)

    it("lists colors in the arranged slot order", function()
        local ReaderHighlight = {
            highlight_colors = { { "Red", "red" }, { "Blue", "blue" }, { "Gray", "gray" } },
        }
        ZenSpec.replace("apps/reader/modules/readerhighlight", ReaderHighlight)
        local list = ReaderHighlight.highlight_colors
        apply({ config = { highlight_lookup = { color_slots = { "gray", "red", "blue" } } } })

        assert.are.equal(list, ReaderHighlight.highlight_colors)
        assert.are.same({ { "Gray", "gray" }, { "Red", "red" }, { "Blue", "blue" } }, list)
    end)

    it("supports older palettes that do not expose color helper methods", function()
        local ReaderHighlight = {
            highlight_colors = { { "Yellow", "yellow" } },
        }
        ZenSpec.replace("apps/reader/modules/readerhighlight", ReaderHighlight)
        _G.ZEN_SPEC_PLUGIN = {
            config = { highlight_lookup = { color_names = { yellow = "Funny" } } },
        }

        ZenSpec.applyFeature("modules/reader/highlights/names")

        assert.are.equal("Funny", ReaderHighlight.highlight_colors[1][1])
    end)

    it("applies configured colors to current and legacy highlight paths", function()
        local Blitbuffer = require("ffi/blitbuffer")
        local original_red = Blitbuffer.HIGHLIGHT_COLORS.red
        local original_reader_settings = G_reader_settings
        local original_device = package.loaded["device"]
        local screen = { night_mode = false }
        ZenSpec.fake("device", { screen = screen })
        _G.G_reader_settings = {
            isTrue = function(_self, key) return key == "night_mode" end,
        }
        local ReaderHighlight = {
            highlight_colors = {
                { "Red", "red" },
                { "Gray", "gray" },
            },
            getHighlightColorCode = function(_self, color_name)
                return color_name == "red" and original_red or nil
            end,
            getHighlightColor = function(self, color_name, force_orig, honor_night_mode)
                local code = self:getHighlightColorCode(color_name, force_orig, honor_night_mode)
                return code and Blitbuffer.colorFromString(code) or Blitbuffer.gray(0.2)
            end,
            getHighlightColorList = function(self)
                return {
                    { "Red", "red", self:getHighlightColor("red") },
                    { "Gray", "gray", self:getHighlightColor("gray") },
                }
            end,
        }
        ZenSpec.replace("apps/reader/modules/readerhighlight", ReaderHighlight)
        local plugin = {
            config = {
                highlight_lookup = {
                    color_names = {},
                    color_codes = { red = "#123456", gray = "#abcdef" },
                },
            },
        }

        apply(plugin)

        assert.are.equal("#123456", ReaderHighlight:getHighlightColorCode("red"))
        assert.are.equal("#abcdef", ReaderHighlight:getHighlightColorCode("gray"))
        assert.are.equal(0x12, ReaderHighlight:getHighlightColor("red"):getR())
        assert.are.equal(0xab, ReaderHighlight:getHighlightColor("gray"):getR())
        assert.are.equal("#123456", Blitbuffer.HIGHLIGHT_COLORS.red)
        assert.are.equal(0xab, ReaderHighlight:getHighlightColorList()[2][3]:getR())

        screen.night_mode = true
        G_reader_settings.isTrue = function() return false end
        assert.are.equal("#edcba9", ReaderHighlight:getHighlightColorCode("red", false, true))
        assert.are.equal(0xed, ReaderHighlight:getHighlightColorList()[1][3]:getR())
        assert.are.equal(0x12, ReaderHighlight:getHighlightColor("red"):getR())

        plugin.config.highlight_lookup.color_codes = {}
        apply(plugin)
        assert.are.equal(original_red, ReaderHighlight:getHighlightColorCode("red"))
        assert.are.equal(original_red, Blitbuffer.HIGHLIGHT_COLORS.red)
        _G.G_reader_settings = original_reader_settings
        ZenSpec.replace("device", original_device)
    end)

    it("keeps configured colors accurate in legacy night-mode menus", function()
        local Blitbuffer = require("ffi/blitbuffer")
        local original_device = package.loaded["device"]
        ZenSpec.fake("device", { screen = { night_mode = true } })
        local ReaderHighlight = {
            highlight_colors = { { "Red", "red" } },
            getHighlightColor = function(_self, color_name)
                return Blitbuffer.colorFromString(Blitbuffer.HIGHLIGHT_COLORS[color_name])
            end,
            getHighlightColorList = function(self)
                return { self:getHighlightColor("red") }
            end,
        }
        ZenSpec.replace("apps/reader/modules/readerhighlight", ReaderHighlight)

        ZenSpec.applyFeature("modules/reader/highlights/names", {
            config = { highlight_lookup = { color_codes = { red = "#ff63a8" } } },
        })

        local displayed = ReaderHighlight:getHighlightColorList()[1]:invert()
        assert.are.same({ 0xff, 0x63, 0xa8 },
            { displayed:getR(), displayed:getG(), displayed:getB() })
        ZenSpec.replace("device", original_device)
    end)

    it("keeps legacy color lists unchanged", function()
        local color = require("ffi").new("struct { uint8_t r; uint8_t g; uint8_t b; uint8_t a; }")
        local ReaderHighlight = {
            highlight_colors = { { "Yellow", "yellow" } },
            getHighlightColorList = function() return { color } end,
        }
        ZenSpec.replace("apps/reader/modules/readerhighlight", ReaderHighlight)

        ZenSpec.applyFeature("modules/reader/highlights/names")

        assert.are.equal(color, ReaderHighlight:getHighlightColorList()[1])
    end)
end)
