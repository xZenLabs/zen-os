-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

describe("Zen pager positioning", function()
    local Pager
    local saved_modules
    local saved_settings
    local painted_icons
    local module_names = {
        "ffi/blitbuffer",
        "ui/font",
        "ui/geometry",
        "ui/widget/iconwidget",
        "ui/rendertext",
        "ui/uimanager",
        "device",
        "common/ui/fonts/library_font",
        "common/ui/zen_pager",
        "common/ui/button_feedback",
    }

    before_each(function()
        saved_settings = G_reader_settings
        painted_icons = {}
        _G.G_reader_settings = { isFalse = function() return false end }
        saved_modules = {}
        for _i, name in ipairs(module_names) do
            saved_modules[name] = package.loaded[name] or false
        end
        ZenSpec.replace("ffi/blitbuffer", {
            COLOR_BLACK = "black",
            COLOR_DARK_GRAY = "dark_gray",
            COLOR_LIGHT_GRAY = "light_gray",
        })
        ZenSpec.replace("ui/font", {})
        ZenSpec.replace("ui/geometry", { new = function(_self, values) return values end })
        ZenSpec.replace("ui/widget/iconwidget", {
            new = function(_self, values)
                return { paintTo = function(_icon, _bb, x, y)
                    painted_icons[#painted_icons + 1] = { values.icon, x, y }
                end }
            end,
        })
        ZenSpec.replace("ui/rendertext", {})
        ZenSpec.replace("ui/uimanager", {})
        ZenSpec.fake("device")
        ZenSpec.replace("common/ui/fonts/library_font", {})
        ZenSpec.unload("common/ui/button_feedback")
        ZenSpec.unload("common/ui/zen_pager")
        Pager = require("common/ui/zen_pager")
    end)

    after_each(function()
        _G.G_reader_settings = saved_settings
        for _i, name in ipairs(module_names) do
            package.loaded[name] = saved_modules[name] or nil
        end
    end)

    it("falls back to the config defaults without a plugin or a stored key", function()
        local defaults = require("config/defaults").zen_scroll_bar
        Pager.setPlugin(nil)
        assert.are.equal(defaults.page_number_format, Pager.getPageFormat())
        assert.are.equal(defaults.hold_skip, Pager.getHoldSkip())
        assert.are.equal(defaults.style, Pager.getStyle())
        Pager.setPlugin({ config = { zen_scroll_bar = { hold_skip = "20" } } })
        assert.are.equal("20", Pager.getHoldSkip())
        assert.are.equal(defaults.page_number_format, Pager.getPageFormat())
        Pager.setPlugin(nil)
    end)

    it("centers a footer in the fixed space after a full page of rows", function()
        assert.are.equal(485, Pager.getCenteredFooterY(220, 750, 40, true))
    end)

    it("keeps full pages and tight layouts at the bottom", function()
        assert.are.equal(750, Pager.getCenteredFooterY(750, 750, 40, false))
        assert.are.equal(750, Pager.getCenteredFooterY(750, 750, 40, true))
    end)

    it("uses a centered footer spanning 92 percent of its container", function()
        local x, width = Pager.getFooterGeometry(0, 1000)

        assert.are.equal(40, x)
        assert.are.equal(920, width)
    end)

    it("uses compact dots for one caller without changing the default strip", function()
        local dots = {}
        Pager.paintPill = function(_bb, x, y, w, h, color)
            dots[#dots + 1] = { x = x, y = y, w = w, h = h, color = color }
        end
        Pager.paint({}, 10, 20, 100, 20, 2, 3, "dots", nil, 8)
        assert.are.same({
            { x = 40, y = 26, w = 8, h = 8, color = "dark_gray" },
            { x = 56, y = 26, w = 8, h = 8, color = "black" },
            { x = 72, y = 26, w = 8, h = 8, color = "dark_gray" },
        }, dots)
        dots = {}
        Pager.paint({}, 10, 20, 100, 20, 2, 3, "dots")
        assert.are.same({ x = 33, y = 25, w = 10, h = 10, color = "dark_gray" }, dots[1])
        assert.are.equal(22, dots[2].x - dots[1].x)
    end)

    it("adds page buttons beside configured dots and centers them between", function()
        Pager.PN_ICON_SZ, Pager.CHEV_W, Pager.FOOTER_H = 30, 50, 20
        local cfg = { style = "dots" }
        Pager.setPlugin({ config = { zen_scroll_bar = cfg } })
        local dots = {}
        Pager.paintPill = function(_bb, x, y) dots[#dots + 1] = { x, y } end

        assert.is_false(Pager.hasPageButtons())
        Pager.paint({}, 0, 100, 400, 40, 1, 2)
        assert.are.same({}, painted_icons)
        assert.are.same({ 184, 115 }, dots[1])

        cfg.page_buttons = true
        dots = {}
        assert.is_true(Pager.hasPageButtons())
        assert.are.equal(Pager.PN_FOOTER_H, Pager.getFooterHeight())
        Pager.paint({}, 0, 100, 400, 40, 1, 2)
        assert.are.same({ { "chevron.left", 10, 105 }, { "chevron.right", 360, 105 } }, painted_icons)
        assert.are.same({ 184, 115 }, dots[1])

        cfg.style, dots = "bar", {}
        Pager.paint({}, 0, 100, 400, 40, 1, 2)
        assert.are.same({ 50, 117 }, dots[1])

        painted_icons = {}
        Pager.paint({}, 0, 100, 400, 40, 1, 2, "dots")
        assert.are.same({}, painted_icons)
        Pager.setPlugin(nil)
    end)

    it("widens chevron targets and extends only their bottoms by a bounded amount", function()
        assert.are.equal("left", Pager.getPageNumberZone(180, 250, 100, 200, 400, 40, 500))
        assert.are.equal("right", Pager.getPageNumberZone(420, 250, 100, 200, 400, 40, 500))
        assert.are.equal("center", Pager.getPageNumberZone(300, 220, 100, 200, 400, 40, 500))
        assert.is_nil(Pager.getPageNumberZone(300, 250, 100, 200, 400, 40, 500))
        assert.is_nil(Pager.getPageNumberZone(180, 264, 100, 200, 400, 40, 500))
        assert.are.equal(250, Pager.getChevronHitBottom(200, 40, 250))
    end)

    it("uses shared rounded feedback with padding around the tapped chevron", function()
        local Feedback = require("common/ui/button_feedback")
        for _i, side in ipairs({ "left", "right" }) do
            local flashed
            Feedback.flash = function(region) flashed = region end
            Pager.flashChevron(side, 100, 200, 400, 42)
            assert.are.same({ x = side == "left" and 108 or 448,
                y = 199, w = 44, h = 44 }, flashed)
        end
    end)

    it("skips feedback on the center and when button feedback is disabled", function()
        Pager.flashChevron("center", 100, 200, 400, 42)
        Pager.flashChevron(nil, 100, 200, 400, 42)
        G_reader_settings.isFalse = function(_self, key)
            assert.are.equal("flash_ui", key)
            return true
        end
        Pager.flashChevron("left", 100, 200, 400, 42)
        Pager.flashChevron("right", 100, 200, 400, 42)
    end)
end)
