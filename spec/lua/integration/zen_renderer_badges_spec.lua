-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Zen renderer: status, progress, favorite and series badges.
describe("Zen renderer", function()
    local ctx = require("fixtures/zen_renderer")()

    it("paints status, page, and series badges at the configured scale", function()
        ZenSpec.applyFeature("modules/library/zen_renderer")
        _G.ZEN_SPEC_PLUGIN.config.browser_cover_badges = {
            show_mosaic_progress = true,
            show_native_progress_bar = true,
            show_favorite_badge = true,
            badge_size = "compact",
        }
        _G.ZEN_SPEC_PLUGIN.config.browser_page_count = { show_page_count = true }
        _G.ZEN_SPEC_PLUGIN.config.browser_series_badge = { show_series_badge = true }
        local item_class = ctx.MosaicMenu._zen_mosaic_item_class
        local item = setmetatable({
            _zen_cover_frame = { dimen = { x = 0, y = 0, w = 100, h = 150 }, bordersize = 1 },
            _zen_effective_status = "reading",
            percent_finished = 0.456,
            _zen_is_fav = true,
            _zen_page_label = "120 p.",
            _zen_series_label = "#2",
            _zen_is_book = true,
            filepath = "/book.epub",
        }, { __index = item_class })
        local compact = {}
        local rounded_progress
        local bb = {
            paintRectRGB32 = function(_self, x, y, width, height)
                compact[#compact + 1] = { x = x, y = y, width = width, height = height }
            end,
            paintRect = function() end,
            paintRoundedRect = function(_self, _x, _y, width, height, _color, radius)
                rounded_progress = { width = width, height = height, radius = radius }
            end,
        }

        item:paintTo(bb, 0, 0)

        assert.is_true(#compact > 0)
        assert.is_true(table.concat(ctx.painted_text, " "):find("46%%") ~= nil)
        assert.is_true(table.concat(ctx.painted_text, " "):find("120 p%.") ~= nil)
        assert.is_true(table.concat(ctx.painted_text, " "):find("#2") ~= nil)
        assert.is_true(table.concat(ctx.painted_text, " "):find("☆") ~= nil)
        assert.are.equal(1, ctx.native_progress_paints)
        assert.are.equal(4, ctx.native_progress.radius)
        assert.are.same({ width = 39, height = 4, radius = 2 }, rounded_progress)
        assert.are.equal(7, item._zen_progress_badge.size)
        assert.are.equal(7, item._zen_pages_badge.size)
        assert.are.equal(7, item._zen_series_badge.size)
        assert.are.equal(8, item._zen_favorite_badge.size)

        _G.ZEN_SPEC_PLUGIN.config.browser_cover_badges.show_native_progress_bar = false
        item:paintTo(bb, 0, 0)
        assert.are.equal(1, ctx.native_progress_paints)

        _G.ZEN_SPEC_PLUGIN.config.browser_cover_badges.show_native_progress_bar = true
        _G.ZEN_SPEC_PLUGIN.config.browser_cover_badges.badge_size = "extra_large"
        local large = {}
        bb.paintRectRGB32 = function(_self, x, y, width, height)
            large[#large + 1] = { x = x, y = y, width = width, height = height }
        end
        item:paintTo(bb, 0, 0)

        local function widest(calls)
            local width = 0
            for _i, call in ipairs(calls) do width = math.max(width, call.width) end
            return width
        end
        assert.is_true(widest(large) > widest(compact))
        assert.are.equal(11, item._zen_progress_badge.size)
        assert.are.equal(11, item._zen_pages_badge.size)
        assert.are.equal(11, item._zen_series_badge.size)
        assert.is_true(item._zen_favorite_badge.size > 8)

        local Badges = require("common/ui/badges")
        Badges.getBadgeColor = function() return "accent" end
        Badges.getBadgeTextColor = function() return 0 end
        local accent_fill = false
        bb.paintRectRGB32 = function(_self, _x, _y, _width, _height, color)
            if color == "accent" then accent_fill = true end
        end
        item:paintTo(bb, 0, 0)
        assert.is_true(accent_fill)
        for _i, key in ipairs({ "_zen_progress_badge", "_zen_pages_badge", "_zen_series_badge", "_zen_favorite_badge" }) do
            assert.are.equal(0, item[key].color)
        end
    end)

    it("draws the favorite badge from the icon pack's favorite_badge when it has one", function()
        _G.ZEN_SPEC_PLUGIN.config.browser_cover_badges = { show_favorite_badge = true }
        local pack_icons, icon_paints = {}, {}
        ctx.fake_badge_icon(pack_icons, icon_paints)
        ZenSpec.applyFeature("modules/library/zen_renderer")
        local item = setmetatable({
            _zen_cover_frame = { dimen = { x = 0, y = 0, w = 100, h = 150 }, bordersize = 1 },
            _zen_effective_status = "new",
            _zen_is_fav = true,
            _zen_is_book = true,
            filepath = "/book.epub",
        }, { __index = ctx.MosaicMenu._zen_mosaic_item_class })
        local bb = {
            paintRectRGB32 = function() end,
            paintRect = function() end,
            paintRoundedRect = function() end,
        }
        local function star_painted()
            return table.concat(ctx.painted_text, " "):find("☆") ~= nil
        end

        -- No pack icon: the star.
        item:paintTo(bb, 0, 0)
        assert.is_true(star_painted())
        assert.are.same({}, icon_paints)

        -- The pack's icon, in the star's place, top-left.
        pack_icons.favorite_badge = "/pack/favorite_badge.svg"
        ctx.painted_text = {}
        item:paintTo(bb, 0, 0)
        assert.is_false(star_painted())
        assert.are.equal(1, #icon_paints)
        assert.are.equal("/pack/favorite_badge.svg", icon_paints[1].icon)
        assert.is_true(icon_paints[1].cx < 50 and icon_paints[1].cy < 75)
        assert.is_true(icon_paints[1].size > 0)

        -- An icon that can't be drawn: the star after all.
        pack_icons.favorite_badge = "/broken.svg"
        ctx.painted_text = {}
        item:paintTo(bb, 0, 0)
        assert.is_true(star_painted())
    end)

    it("draws the read status badge from the icon pack's status icons when it has them", function()
        _G.ZEN_SPEC_PLUGIN.config.browser_cover_badges = { show_mosaic_progress = true }
        local pack_icons, icon_paints, checks = {}, {}, 0
        local Badges = require("common/ui/badges")
        local real_check = Badges.paintBadgeCheck
        finally(function() Badges.paintBadgeCheck = real_check end)
        Badges.paintBadgeCheck = function() checks = checks + 1 end
        ctx.fake_badge_icon(pack_icons, icon_paints)
        ZenSpec.applyFeature("modules/library/zen_renderer")
        local item = setmetatable({
            _zen_cover_frame = { dimen = { x = 0, y = 0, w = 100, h = 150 }, bordersize = 1 },
            _zen_is_book = true,
            filepath = "/book.epub",
        }, { __index = ctx.MosaicMenu._zen_mosaic_item_class })
        local bb = {
            paintRectRGB32 = function() end,
            paintRect = function() end,
            paintRoundedRect = function() end,
        }
        local icons = require("common/ui/icons/inline_icon_map")
        local function paint(status, percent)
            item._zen_effective_status, item.percent_finished = status, percent
            ctx.painted_text = {}
            for k in pairs(icon_paints) do icon_paints[k] = nil end
            item:paintTo(bb, 0, 0)
            return table.concat(ctx.painted_text, " ")
        end

        -- Without pack icons: ZenOS's own.
        paint("complete")
        assert.are.equal(1, checks)
        assert.is_truthy(paint("tbr"):find(icons.tbr, 1, true))
        assert.is_truthy(paint("abandoned"):find(icons.on_hold, 1, true))

        pack_icons.complete_badge = "/pack/complete_badge.svg"
        pack_icons.tbr_badge = "/pack/tbr_badge.svg"
        pack_icons.on_hold_badge = "/pack/on_hold_badge.png"
        paint("complete")
        assert.are.equal(1, checks)
        assert.are.equal("complete_badge", icon_paints[1].name)
        -- In the top-right badge.
        assert.is_true(icon_paints[1].cx > 50 and icon_paints[1].cy < 40 and icon_paints[1].size > 0)
        assert.is_nil(paint("tbr"):find(icons.tbr, 1, true))
        assert.are.equal("tbr_badge", icon_paints[1].name)
        assert.is_nil(paint("abandoned"):find(icons.on_hold, 1, true))
        assert.are.equal("on_hold_badge", icon_paints[1].name)
        -- The percentage stays text.
        assert.is_truthy(paint("reading", 0.5):find("50%", 1, true))
        assert.are.same({}, icon_paints)

        -- An icon that can't be drawn: ZenOS's own after all.
        pack_icons.complete_badge = "/broken.svg"
        paint("complete")
        assert.are.equal(2, checks)
    end)

    it("fits a 100% progress label inside the badge at every badge and font size", function()
        ZenSpec.applyFeature("modules/library/zen_renderer")
        package.loaded["ui/font"].getFace = function(_self, _name, size) return { size = size } end
        local textwidget = package.loaded["ui/widget/textwidget"]
        local text_new = textwidget.new
        -- Widths in the measured cfont ratio to the badge: "100%" ~1.14x its width, "46%" ~0.9x.
        textwidget.new = function(self, values)
            values = text_new(self, values)
            values.getSize = function(widget)
                return { w = math.floor(#widget.text * widget.face.size * 1.4), h = 8 }
            end
            return values
        end
        local Badges = require("common/ui/badges")
        local saved_color = Badges.getBadgeColor
        Badges.getBadgeColor = function() return "fill" end
        local item_class = ctx.MosaicMenu._zen_mosaic_item_class
        for _i, badges in ipairs({
            { badge_size = "compact" },
            { badge_size = "extra_large" },
            { badge_size = "compact", badge_font_size = 30 },
        }) do
            badges.show_mosaic_progress = true
            _G.ZEN_SPEC_PLUGIN.config.browser_cover_badges = badges
            for _j, case in ipairs({ { 1, "100%" }, { 0.46, "46%" } }) do
                local item = setmetatable({
                    _zen_cover_frame = { dimen = { x = 0, y = 0, w = 300, h = 450 }, bordersize = 1 },
                    _zen_effective_status = "reading",
                    percent_finished = case[1],
                    _zen_is_book = true,
                    filepath = "/book.epub",
                }, { __index = item_class })
                local badge_w = 0
                item:paintTo({
                    paintRectRGB32 = function(_self, _x, _y, width, _height, color)
                        if color == "fill" then badge_w = math.max(badge_w, width) end
                    end,
                    paintRect = function() end,
                }, 0, 0)
                local label = item._zen_progress_badge
                assert.are.equal(case[2], label.widget.text)
                assert.is_true(label.widget:getSize().w < badge_w)
                if case[2] == "100%" then
                    assert.is_true(label.widget.face.size < label.size)
                elseif not badges.badge_font_size then
                    assert.are.equal(label.size, label.widget.face.size)
                end
            end
        end
        Badges.getBadgeColor = saved_color
    end)

    it("honors finished dimming and the new-banner setting", function()
        ZenSpec.applyFeature("modules/library/zen_renderer")
        _G.ZEN_SPEC_PLUGIN.config.browser_cover_badges = {
            dim_finished_books = true,
            show_mosaic_progress = true,
        }
        ctx.resolved_status = "complete"
        local menu = {
            item_table = { { title = "Book", is_file = true, path = "/book.epub" } },
            item_group = {}, layout = {}, items_to_update = {}, page = 1,
            perpage = 1, nb_cols = 2, item_margin = 1, item_width = 320,
            item_height = 400, item_dimen = { copy = function() return {} end },
            inner_dimen = { w = 330 }, _do_cover_images = true,
        }
        ctx.MosaicMenu._updateItemsBuildUI(menu)
        local item = menu.layout[1][1]
        local dimmed = 0
        local badge_rects = 0
        local bb = {
            paintRectRGB32 = function() badge_rects = badge_rects + 1 end,
            paintRect = function() end,
            lightenRect = function() dimmed = dimmed + 1 end,
        }

        item:paintTo(bb, 0, 0)
        assert.are.equal(1, dimmed)
        assert.is_true(badge_rects > 0)
        assert.are.equal(6, item._zen_cover_frame._zen_cover_border_color)

        _G.ZEN_SPEC_PLUGIN.config.browser_cover_badges = { show_new_banner = true }
        item._zen_effective_status = "new"
        item:paintTo(bb, 0, 0)
        assert.is_nil(item._zen_cover_frame._zen_cover_border_color)
        assert.are.same({ "New" }, ctx.banner_labels)
        assert.are.same({ { span = 100, thick = 35 } }, ctx.banner_sizes)
        assert.are.same({ "cover", "border", "cover", "New", "border" }, ctx.cover_paint_order)

        menu.select_file = true
        item:paintTo(bb, 0, 0)
        assert.are.same({ "New" }, ctx.banner_labels)
    end)
end)
