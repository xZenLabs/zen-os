-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- File browser covers: page-turn measurement, coalescing and staged reveals.
describe("filebrowser cover preloading", function()
    local ctx = require("fixtures/filebrowser_cover_preload")()

    it("measures page-turn input through update and the last painted tile", function()
        local CoverMenu = require("covermenu")
        local Menu = require("ui/widget/menu")
        ctx.next_page = function(menu)
            menu.page = menu.page + 1
            return CoverMenu.updateItems(menu)
        end
        ZenSpec.applyFeature("modules/library/covers/cover_preload")
        local menu = {
            item_table = {
                { is_file = true, path = "/current.epub" },
                { is_file = true, path = "/next.epub" },
            },
            page = 1,
            page_num = 2,
            perpage = 1,
            display_mode_type = "mosaic",
            cover_specs = { max_cover_w = 100, max_cover_h = 150 },
        }

        Menu.onNextPage(menu)
        ctx.mosaic_item.paintTo({ menu = menu }, {}, 0, 0)

        assert.are.equal("Cover page updated", ctx.measurements[1][1])
        assert.are.equal("next", ctx.metric_value(ctx.measurements[1], "page_turn_direction="))
        assert.is_true(ctx.metric_value(ctx.measurements[1], "input_to_update_ms=") > 0)
        assert.are.equal("Cover first tile painted", ctx.measurements[2][1])
        assert.are.equal("next", ctx.metric_value(ctx.measurements[2], "page_turn_direction="))
        assert.is_true(ctx.metric_value(ctx.measurements[2], "input_to_first_tile_ms=") > 0)
        assert.are.equal("Cover page painted", ctx.measurements[3][1])
        assert.are.equal("next", ctx.metric_value(ctx.measurements[3], "page_turn_direction="))
        assert.is_true(ctx.metric_value(ctx.measurements[3], "input_to_last_tile_ms=") > 0)
    end)

    it("measures FileChooser's concrete page-turn handler", function()
        local CoverMenu = require("covermenu")
        local FileChooser = require("ui/widget/filechooser")
        ctx.next_page = function(menu)
            menu.page = menu.page + 1
            return CoverMenu.updateItems(menu)
        end
        ZenSpec.applyFeature("modules/library/covers/cover_preload")
        local menu = {
            item_table = {
                { is_file = true, path = "/current.epub" },
                { is_file = true, path = "/next.epub" },
            },
            page = 1,
            page_num = 2,
            perpage = 1,
            display_mode_type = "mosaic",
            cover_specs = { max_cover_w = 100, max_cover_h = 150 },
        }

        FileChooser.onNextPage(menu)

        assert.are.equal("next", ctx.metric_value(ctx.measurements[1], "page_turn_direction="))
        assert.is_true(ctx.metric_value(ctx.measurements[1], "input_to_update_ms=") > 0)
    end)

    it("coalesces rapid navigation before building or refreshing mosaic pages", function()
        local CoverMenu = require("covermenu")
        local FileChooser = require("ui/widget/filechooser")
        local Menu = require("ui/widget/menu")
        local UIManager = require("ui/uimanager")
        local Geom = require("ui/geometry")
        local built, hydrated = {}, {}
        ctx.next_page = function(menu)
            menu.page = menu.page + 1
            CoverMenu.updateItems(menu, 1, true)
            return true
        end
        ctx.previous_page = function(menu)
            menu.page = menu.page - 1
            FileChooser.updateItems(menu, 1, true)
            return true
        end
        ctx.goto_page = function(menu, page)
            menu.page = page
            CoverMenu.updateItems(menu, 1, true)
            return true
        end
        ctx.update_items = function(menu, select_number, no_recalculate_dimen)
            local page = menu.page
            built[#built + 1] = page
            if page > 1 then
                assert.are.equal(1, select_number)
                assert.is_true(no_recalculate_dimen)
            end
            UIManager:setDirty(menu.show_parent, "ui")
            menu._zen_cover_hydration_items[1] = {
                menu = menu,
                _zen_cover_hydration_queued = true,
                dimen = Geom:new{ x = 20, y = 100, w = 90, h = 120 },
                update = function(self)
                    hydrated[#hydrated + 1] = page
                    self._has_cover_image = true
                end,
            }
            menu:_zen_request_cover_hydration()
        end
        ZenSpec.applyFeature("modules/library/covers/cover_preload")
        local menu = {
            item_table = {}, page = 1, page_num = 8, perpage = 1,
            display_mode_type = "mosaic", show_parent = {},
            _updateItemsBuildUI = function() end,
            dimen = Geom:new{ x = 0, y = 0, w = 600, h = 800 },
        }

        CoverMenu.updateItems(menu)
        local stale_hydration = ctx.scheduled[1]
        assert.is_true(Menu.onNextPage(menu))
        local stale_turn = menu._zen_cover_page_update_fn
        assert.is_true(Menu.onNextPage(menu))
        assert.are.equal(3, menu.page)
        assert.is_true(FileChooser.onPrevPage(menu))
        assert.are.equal(2, menu.page)
        assert.is_true(CoverMenu.onGotoPage(menu, 5))
        assert.are.same({ 1 }, built)
        assert.are.equal(1, #ctx.dirty)
        assert.are.equal(1, #ctx.scheduled)

        stale_hydration()
        stale_turn()
        assert.are.same({}, hydrated)
        assert.are.same({ 1 }, built)
        assert.are.equal(1, #ctx.dirty)

        table.remove(ctx.scheduled, 1)()
        assert.are.same({ 1, 5 }, built)
        assert.are.equal(2, #ctx.dirty)
        assert.are.equal("jump_forward",
            ctx.metric_value(ctx.last_measurement_named("Cover page updated"), "page_turn_direction="))
        assert.is_nil(menu._zen_cover_turn_active)
        table.remove(ctx.scheduled, 1)()
        assert.are.same({ 5 }, hydrated)
        assert.are.equal(3, #ctx.dirty)

        Menu.onNextPage(menu)
        local closed_turn = menu._zen_cover_page_update_fn
        CoverMenu.onCloseWidget(menu)
        closed_turn()
        assert.are.same({ 1, 5 }, built)
        assert.are.equal(3, #ctx.dirty)
        assert.is_nil(menu._zen_cover_page_update_fn)
    end)

    it("waits for an ongoing contact so the next tap can supersede a queued page", function()
        local CoverMenu = require("covermenu")
        local Menu = require("ui/widget/menu")
        local UIManager = require("ui/uimanager")
        local contact = { down = true }
        ctx.device.input = { gesture_detector = { active_contacts = { [0] = contact } } }
        local built = {}
        ctx.next_page = function(menu)
            menu.page = menu.page + 1
            CoverMenu.updateItems(menu)
            return true
        end
        ctx.update_items = function(menu)
            built[#built + 1] = menu.page
            UIManager:setDirty(menu.show_parent, "ui")
        end
        ZenSpec.applyFeature("modules/library/covers/cover_preload")
        local menu = {
            item_table = {}, page = 1, page_num = 4, perpage = 1,
            display_mode_type = "mosaic", show_parent = {},
        }

        CoverMenu.updateItems(menu)
        assert.is_true(Menu.onNextPage(menu))
        local stale = menu._zen_cover_page_update_fn
        assert.are.equal(0, ctx.scheduled_delays[1])
        ctx.settle_page_turn(menu)
        assert.are.same({ 1 }, built)
        assert.are.equal(1, #ctx.dirty)
        assert.are.equal(1, #ctx.scheduled)
        assert.are.equal(stale, menu._zen_cover_page_update_fn)

        contact.down = false
        assert.is_true(Menu.onNextPage(menu))
        stale()
        assert.are.same({ 1 }, built)
        assert.are.equal(0, ctx.scheduled_delays[1])
        ctx.settle_page_turn(menu)
        assert.are.same({ 1, 3 }, built)
        assert.are.equal(2, #ctx.dirty)
        assert.is_nil(menu._zen_cover_page_update_fn)

        contact.down = true
        Menu.onNextPage(menu)
        ctx.settle_page_turn(menu)
        local closed = menu._zen_cover_page_update_fn
        CoverMenu.onCloseWidget(menu)
        closed()
        assert.are.same({ 1, 3 }, built)
        assert.are.equal(2, #ctx.dirty)
        assert.are.equal(0, #ctx.scheduled)
    end)

    it("tracks direct page jumps and scopes full-page mosaic refreshes", function()
        local CoverMenu = require("covermenu")
        local Menu = require("ui/widget/menu")
        local UIManager = require("ui/uimanager")
        ctx.goto_page = function(menu, page)
            menu.page = page
            return CoverMenu.updateItems(menu)
        end
        ctx.update_items = function(menu)
            UIManager:setDirty(menu.show_parent, function()
                return "ui", menu.dimen, true
            end)
        end
        ZenSpec.applyFeature("modules/library/covers/cover_preload")
        local parent = {}
        local menu = {
            item_table = {
                { is_file = true, path = "/one.epub" },
                { is_file = true, path = "/two.epub" },
            },
            page = 1,
            page_num = 2,
            perpage = 1,
            display_mode_type = "mosaic",
            show_parent = parent,
            dimen = { x = 0, y = 0, w = 600, h = 800 },
            title_bar = { dimen = { h = 50 } },
            cover_specs = { max_cover_w = 100, max_cover_h = 150 },
        }

        Menu.onGotoPage(menu, 2)
        ctx.settle_page_turn(menu)

        assert.are.equal("jump_forward",
            ctx.metric_value(ctx.measurements[1], "page_turn_direction="))
        assert.are.equal("ui", ctx.dirty[1].mode)
        assert.are.same({ x = 0, y = 50, w = 600, h = 750 }, ctx.dirty[1].region)
        assert.is_true(ctx.dirty[1].dither)
        assert.are.equal(93.8, ctx.metric_value(ctx.measurements[1], "refresh_region_pct="))
    end)

    for _i, case in ipairs({
        { name = "Kobo color", kobo = true, color = true, flash = true, covers = true, background = true, mode = "flashui" },
        { name = "Kobo monochrome", kobo = true, color = false, flash = true, covers = true, mode = "flashui" },
        { name = "Kindle color light with wallpaper", kindle = true, color = true, flash = true, covers = true, background = true, mode = "flashui" },
        { name = "Kindle color light without wallpaper", kindle = true, color = true, flash = true, covers = true, mode = "flashui" },
        { name = "Kindle color light list with wallpaper", kindle = true, color = true, flash = true, covers = true, background = true, display = "list", mode = "flashui" },
        { name = "Kindle color light list without wallpaper", kindle = true, color = true, flash = true, covers = true, display = "list", mode = "flashui" },
        { name = "Kindle color dark", kindle = true, color = true, night = true, flash = true, covers = true, mode = "flashui" },
        { name = "Kindle color dark list", kindle = true, color = true, night = true, flash = true, covers = true, display = "list", mode = "flashui" },
        { name = "Kindle monochrome", kindle = true, color = false, flash = true, covers = true, mode = "flashui" },
        { name = "other color device", color = true, flash = true, covers = true, mode = "flashui" },
        { name = "Kindle color explicit full refresh", kindle = true, color = true, covers = true, input_mode = "full", mode = "full" },
        { name = "Kindle color with UI refreshes", kindle = true, color = true, flash = false, covers = true, background = true, mode = "ui" },
        { name = "Kobo color with UI refreshes", kobo = true, color = true, flash = false, covers = true, mode = "ui" },
        { name = "Kobo color list", kobo = true, color = true, flash = true, covers = true, background = true, display = "list", mode = "flashui" },
        { name = "Kobo color without images", kobo = true, color = true, flash = true, covers = false, mode = "ui" },
        { name = "Kindle color without images", kindle = true, color = true, flash = true, covers = false, mode = "ui" },
    }) do
        it("uses one " .. case.mode .. " refresh per cached page turn on " .. case.name, function()
            local CoverMenu = require("covermenu")
            local FileChooser = require("ui/widget/filechooser")
            local Menu = require("ui/widget/menu")
            local UIManager = require("ui/uimanager")
            local BookInfoManager = require("bookinfomanager")
            ctx.device.isKobo = function() return case.kobo end
            ctx.device.isKindle = function() return case.kindle == true end
            ctx.device.hasColorScreen = function() return case.color end
            ctx.device.screen = { night_mode = case.night == true, hw_dithering = true }
            require("common/ui/background").library_active = function() return case.background == true end
            BookInfoManager.getSetting = function(_self, key)
                return key == "flash_ui_cover_images" and case.flash
            end
            ctx.next_page = function(menu)
                menu.page = menu.page + 1
                return CoverMenu.updateItems(menu)
            end
            ctx.previous_page = function(menu)
                menu.page = menu.page - 1
                return CoverMenu.updateItems(menu)
            end
            ctx.goto_page = function(menu, page)
                menu.page = page
                return CoverMenu.updateItems(menu)
            end
            local stock_mode = case.input_mode or case.covers and case.flash and "flashui" or "ui"
            local expected_dither = case.covers and not (case.kindle and case.color and not case.night)
            local queued_refreshes = {}
            UIManager.setDirty = function(_self, widget, callback)
                queued_refreshes[#queued_refreshes + 1] = { widget = widget, callback = callback }
            end
            local function repaint()
                for _j, call in ipairs(queued_refreshes) do
                    -- UIManager inherits the parent's hint before running callbacks.
                    local painted_dither = call.widget.dithered == true
                    local mode, region, dither = call.callback()
                    ctx.dirty[#ctx.dirty + 1] = { mode = mode, region = region, dither = dither or painted_dither }
                end
                queued_refreshes = {}
            end
            ctx.update_items = function(menu)
                menu._has_cover_images = case.covers
                menu.show_parent.dithered = case.covers
                UIManager:setDirty(menu.show_parent, function()
                    return stock_mode, menu.dimen, menu.show_parent.dithered
                end)
            end
            ZenSpec.applyFeature("modules/library/covers/cover_preload")
            local menu = {
                item_table = {
                    { is_file = true, path = "/one.epub" },
                    { is_file = true, path = "/two.epub" },
                    { is_file = true, path = "/three.epub" },
                    { is_file = true, path = "/four.epub" },
                },
                page = 1, page_num = 2, perpage = 2,
                display_mode_type = case.display or "mosaic", show_parent = {},
                dimen = { x = 0, y = 0, w = 600, h = 800 },
                title_bar = { dimen = { h = 50 } },
                cover_specs = { max_cover_w = 100, max_cover_h = 150 },
                layout = { {
                    { dimen = { x = 20, y = 80, w = 250, h = 300 } },
                    { dimen = { x = 330, y = 80, w = 250, h = 300 } },
                } },
            }

            CoverMenu.updateItems(menu)
            repaint()
            Menu.onNextPage(menu)
            if not case.display then
                assert.are.equal(0, ctx.scheduled_delays[1])
                ctx.settle_page_turn(menu)
            end
            repaint()
            FileChooser.onPrevPage(menu)
            if not case.display then ctx.settle_page_turn(menu) end
            repaint()
            CoverMenu.onGotoPage(menu, 2)
            if not case.display then ctx.settle_page_turn(menu) end
            repaint()

            assert.are.equal(4, #ctx.dirty)
            for index, call in ipairs(ctx.dirty) do
                assert.are.equal(case.mode, call.mode)
                assert.are.equal(expected_dither, call.dither)
                assert.are.same(index == 1 and menu.dimen
                    or { x = 0, y = 50, w = 600, h = 750 }, call.region)
            end
            assert.are.equal(case.covers, menu._has_cover_images)
            assert.are.equal(expected_dither, menu.show_parent.dithered)
            assert.is_true(ctx.device.screen.hw_dithering)
            if case.kindle and case.color then
                ctx.device.screen.night_mode = not ctx.device.screen.night_mode
                CoverMenu.updateItems(menu)
                repaint()
                local toggled_dither = case.covers and ctx.device.screen.night_mode
                assert.are.equal(case.mode, ctx.dirty[5].mode)
                assert.are.equal(toggled_dither, ctx.dirty[5].dither)
                assert.are.equal(toggled_dither, menu.show_parent.dithered)
                assert.is_true(ctx.device.screen.hw_dithering)
            end
        end)
    end

    it("preserves the stock waveform when painting reveals image content", function()
        local CoverMenu = require("covermenu")
        local UIManager = require("ui/uimanager")
        local refresh_callback
        ctx.device.isKobo = function() return true end
        ctx.device.hasColorScreen = function() return true end
        UIManager.setDirty = function(_self, _widget, callback)
            refresh_callback = callback
        end
        ctx.update_items = function(menu)
            UIManager:setDirty(menu.show_parent, function()
                return "ui", menu.dimen, false
            end)
        end
        ZenSpec.applyFeature("modules/library/covers/cover_preload")
        local menu = {
            item_table = { { is_file = true, path = "/book.epub" } },
            page = 1, page_num = 1, perpage = 1,
            display_mode_type = "mosaic", show_parent = { dithered = false },
            dimen = { x = 0, y = 0, w = 600, h = 800 },
            cover_specs = { max_cover_w = 100, max_cover_h = 150 },
        }

        CoverMenu.updateItems(menu)
        menu.show_parent.dithered = true
        local mode, region, dither = refresh_callback()

        assert.are.equal("ui", mode)
        assert.are.same(menu.dimen, region)
        assert.is_true(dither)
    end)

    it("reveals direct page jumps before hydrating cold covers", function()
        local CoverMenu = require("covermenu")
        local Geom = require("ui/geometry")
        local Menu = require("ui/widget/menu")
        local UIManager = require("ui/uimanager")
        local hydrated = {}
        ctx.goto_page = function(menu, page)
            menu.page = page
            return CoverMenu.updateItems(menu)
        end
        ctx.update_items = function(menu)
            UIManager:setDirty(menu.show_parent, function()
                return "ui", menu.dimen, true
            end)
            for index = 1, 2 do
                local item = {
                    menu = menu,
                    _zen_cover_hydration_queued = true,
                    [1] = { dimen = Geom:new{
                        x = index * 100, y = 100, w = 90, h = 120,
                    } },
                }
                item.update = function(self)
                    hydrated[#hydrated + 1] = index
                    self._has_cover_image = true
                end
                menu._zen_cover_hydration_items[#menu._zen_cover_hydration_items + 1] = item
            end
            menu:_zen_request_cover_hydration()
        end
        ZenSpec.applyFeature("modules/library/covers/cover_preload")
        local menu = {
            item_table = {
                { is_file = true, path = "/one.epub" },
                { is_file = true, path = "/two.epub" },
            },
            page = 9, page_num = 9, perpage = 2,
            display_mode_type = "mosaic", show_parent = {},
            dimen = Geom:new{ x = 0, y = 0, w = 600, h = 800 },
            title_bar = { dimen = { h = 50 } },
            cover_specs = { max_cover_w = 100, max_cover_h = 150 },
        }

        Menu.onGotoPage(menu, 1)
        assert.are.equal(0, #ctx.dirty)
        assert.are.equal(0, ctx.scheduled_delays[1])
        ctx.settle_page_turn(menu)

        assert.are.equal(1, #ctx.dirty)
        assert.are.same({}, hydrated)
        assert.are.equal("immediate_jump",
            ctx.metric_value(ctx.measurements[#ctx.measurements], "reason="))

        table.remove(ctx.scheduled, 1)()

        assert.are.same({ 1, 2 }, hydrated)
        assert.are.equal(2, #ctx.dirty)
        assert.is_nil(menu._zen_cover_direct_jump_active)
    end)

    it("reveals ordinary page turns before top-left hydration", function()
        local CoverMenu = require("covermenu")
        local Geom = require("ui/geometry")
        local Menu = require("ui/widget/menu")
        local UIManager = require("ui/uimanager")
        local hydrated = {}
        ctx.next_page = function(menu)
            menu.page = menu.page + 1
            return CoverMenu.updateItems(menu)
        end
        ctx.update_items = function(menu)
            UIManager:setDirty(menu.show_parent, "ui")
            local positions = { 200, 100 }
            for index = 1, 2 do
                local item = {
                    menu = menu,
                    _zen_cover_hydration_queued = true,
                    dimen = Geom:new{ x = positions[index], y = 100, w = 90, h = 120 },
                }
                item.update = function(self)
                    hydrated[#hydrated + 1] = positions[index]
                    self._has_cover_image = true
                end
                menu._zen_cover_hydration_items[#menu._zen_cover_hydration_items + 1] = item
            end
            menu:_zen_request_cover_hydration()
        end
        ZenSpec.applyFeature("modules/library/covers/cover_preload")
        local menu = {
            item_table = {
                { is_file = true, path = "/one.epub" },
                { is_file = true, path = "/two.epub" },
            },
            page = 1, page_num = 2, perpage = 1,
            display_mode_type = "mosaic", show_parent = {},
            dimen = Geom:new{ x = 0, y = 0, w = 600, h = 800 },
            title_bar = { dimen = { h = 50 } },
            cover_specs = { max_cover_w = 100, max_cover_h = 150 },
        }

        Menu.onNextPage(menu)

        assert.are.equal(0, #ctx.dirty)
        assert.are.equal(0, ctx.scheduled_delays[1])
        ctx.settle_page_turn(menu)
        assert.are.equal(1, #ctx.dirty)
        assert.are.same({}, hydrated)
        assert.are.equal("immediate_turn",
            ctx.metric_value(ctx.measurements[#ctx.measurements], "reason="))
        assert.are.equal(0, ctx.scheduled_delays[1])

        table.remove(ctx.scheduled, 1)()

        assert.are.same({ 100, 200 }, hydrated)
        assert.are.equal(2, #ctx.dirty)
        assert.are.same({ x = 100, y = 100, w = 190, h = 120 }, ctx.dirty[2].region)
    end)

    it("clears the prior full grid on a turn to a partial last page", function()
        local CoverMenu = require("covermenu")
        local Geom = require("ui/geometry")
        local Menu = require("ui/widget/menu")
        local UIManager = require("ui/uimanager")
        ctx.next_page = function(menu)
            menu.page = menu.page + 1
            return CoverMenu.updateItems(menu)
        end
        ctx.update_items = function(menu)
            UIManager:setDirty(menu.show_parent, "ui")
        end
        ZenSpec.applyFeature("modules/library/covers/cover_preload")
        local menu = {
            item_table = {
                { is_file = true, path = "/one.epub" },
                { is_file = true, path = "/two.epub" },
                { is_file = true, path = "/three.epub" },
                { is_file = true, path = "/four.epub" },
                { is_file = true, path = "/five.epub" },
            },
            page = 1, page_num = 2, perpage = 4, nb_cols = 2,
            item_height = 200, item_margin = 10,
            display_mode_type = "mosaic", show_parent = {},
            dimen = Geom:new{ x = 0, y = 0, w = 600, h = 760 },
            title_bar = { dimen = { h = 50 } },
            cover_specs = { max_cover_w = 100, max_cover_h = 150 },
        }

        CoverMenu.updateItems(menu)
        ctx.dirty = {}
        Menu.onNextPage(menu)
        ctx.settle_page_turn(menu)

        assert.are.equal(1, #ctx.dirty)
        assert.are.same({ x = 0, y = 50, w = 600, h = 430 }, ctx.dirty[1].region)
        assert.are.equal(56.6, ctx.metric_value(ctx.measurements[#ctx.measurements - 1],
            "refresh_region_pct="))
    end)

    it("reveals a cold mosaic page before one combined hydration repaint", function()
        local CoverMenu = require("covermenu")
        local Geom = require("ui/geometry")
        local UIManager = require("ui/uimanager")
        local hydrated = {}
        ctx.update_items = function(menu)
            UIManager:setDirty(menu.show_parent, function()
                return "ui", menu.dimen, true
            end)
            for index = 1, 2 do
                local item = {
                    menu = menu,
                    _zen_cover_hydration_queued = true,
                    _zen_cover_hydration_kind = "folder",
                    [1] = { dimen = Geom:new{
                        x = index * 100, y = 100, w = 90, h = 120,
                    } },
                }
                item.update = function(self)
                    hydrated[#hydrated + 1] = index
                    self._has_cover_image = true
                end
                menu._zen_cover_hydration_items[#menu._zen_cover_hydration_items + 1] = item
            end
            menu:_zen_request_cover_hydration()
        end
        ZenSpec.applyFeature("modules/library/covers/cover_preload")
        local menu = {
            item_table = { { path = "/folder", attr = { mode = "directory" } } },
            page = 1, page_num = 1, perpage = 1, nb_cols = 2,
            display_mode_type = "mosaic", show_parent = {},
            dimen = Geom:new{ x = 0, y = 0, w = 600, h = 800 },
            cover_specs = { max_cover_w = 100, max_cover_h = 150 },
        }

        CoverMenu.updateItems(menu)
        assert.are.equal(1, #ctx.dirty)
        assert.are.equal("Cover page revealed", ctx.measurements[2][1])
        assert.are.equal("immediate", ctx.metric_value(ctx.measurements[2], "reason="))

        table.remove(ctx.scheduled, 1)()
        assert.are.same({ 1 }, hydrated)
        assert.are.equal(1, #ctx.dirty)

        table.remove(ctx.scheduled, 1)()
        assert.are.same({ 1, 2 }, hydrated)
        assert.are.equal(2, #ctx.dirty)
        assert.are.equal("ui", ctx.dirty[2].mode)
        assert.is_true(ctx.dirty[2].dither)
        assert.are.equal("Cover hydration refresh submitted", ctx.measurements[#ctx.measurements][1])
        assert.are.equal(2, ctx.metric_value(ctx.measurements[#ctx.measurements], "hydrated="))
        assert.are.same({ x = 100, y = 100, w = 190, h = 120 }, ctx.dirty[2].region)
    end)

    it("reveals generated fallbacks without waiting for missing metadata", function()
        local CoverMenu = require("covermenu")
        local UIManager = require("ui/uimanager")
        ctx.update_items = function(menu)
            menu.items_to_update = { { filepath = "/missing.epub" } }
            menu.items_update_action = function() end
            UIManager:setDirty(menu.show_parent, "ui")
        end
        ZenSpec.applyFeature("modules/library/covers/cover_preload")
        local menu = {
            item_table = { { is_file = true, path = "/missing.epub" } },
            page = 1, page_num = 1, perpage = 1,
            display_mode_type = "mosaic", show_parent = {},
            cover_specs = { max_cover_w = 100, max_cover_h = 150 },
        }

        CoverMenu.updateItems(menu)

        assert.are.equal(1, #ctx.dirty)
        assert.are.equal("ui", ctx.dirty[1].mode)
        assert.are.equal("Cover page revealed", ctx.measurements[#ctx.measurements][1])
        assert.are.equal("immediate", ctx.metric_value(ctx.measurements[#ctx.measurements], "reason="))
        assert.are.equal(0, ctx.metric_value(ctx.measurements[#ctx.measurements], "queued="))
    end)

    it("reveals a hydration failure as a finished fallback", function()
        local CoverMenu = require("covermenu")
        local UIManager = require("ui/uimanager")
        ctx.update_items = function(menu)
            UIManager:setDirty(menu.show_parent, "ui")
            menu._zen_cover_hydration_items[1] = {
                menu = menu,
                _zen_cover_hydration_queued = true,
                update = function() error("bad cover") end,
            }
            menu:_zen_request_cover_hydration()
        end
        ZenSpec.applyFeature("modules/library/covers/cover_preload")
        local menu = {
            item_table = { { is_file = true, path = "/bad.epub" } },
            page = 1, page_num = 1, perpage = 1,
            display_mode_type = "mosaic", show_parent = {},
            cover_specs = { max_cover_w = 100, max_cover_h = 150 },
        }

        CoverMenu.updateItems(menu)
        assert.are.equal(1, #ctx.dirty)
        assert.are.equal("immediate", ctx.metric_value(ctx.measurements[2], "reason="))
        table.remove(ctx.scheduled, 1)()

        assert.are.equal(1, #ctx.dirty)
        assert.are.equal("Cover hydration completed", ctx.measurements[#ctx.measurements][1])
        assert.are.equal(1, ctx.metric_value(ctx.measurements[#ctx.measurements], "failed="))
    end)

    it("batches extracted-cover hydration into one later repaint", function()
        local CoverMenu = require("covermenu")
        local Geom = require("ui/geometry")
        local UIManager = require("ui/uimanager")
        ctx.update_items = function(menu)
            UIManager:setDirty(menu.show_parent, "ui")
            local item = {
                menu = menu,
                filepath = "/missing.epub",
                [1] = { dimen = Geom:new{ x = 10, y = 20, w = 90, h = 120 } },
            }
            item.update = function(self)
                self._has_cover_image = true
            end
            menu.items_to_update = { item }
            menu.items_update_action = function()
                table.remove(menu.items_to_update, 1)
                item._zen_cover_hydration_queued = true
                menu._zen_cover_hydration_items[1] = item
                menu:_zen_request_cover_hydration()
                UIManager:setDirty(menu.show_parent, "ui")
            end
        end
        ZenSpec.applyFeature("modules/library/covers/cover_preload")
        local menu = {
            item_table = { { is_file = true, path = "/missing.epub" } },
            page = 1, page_num = 1, perpage = 1,
            display_mode_type = "mosaic", show_parent = {},
            cover_specs = { max_cover_w = 100, max_cover_h = 150 },
        }

        CoverMenu.updateItems(menu)
        assert.are.equal(1, #ctx.dirty)

        table.remove(ctx.scheduled, 1)()
        assert.are.equal(1, #ctx.dirty)
        assert.is_nil(menu._zen_cover_poll_action)

        table.remove(ctx.scheduled, 1)()
        assert.are.equal(2, #ctx.dirty)
        assert.are.equal("ui", ctx.dirty[2].mode)
    end)

    it("combines initial hydration and extraction into one follow-up refresh", function()
        local CoverMenu = require("covermenu")
        local Geom = require("ui/geometry")
        local UIManager = require("ui/uimanager")
        local hydrated = {}
        ctx.update_items = function(menu)
            UIManager:setDirty(menu.show_parent, "ui")
            local initial = {
                menu = menu,
                dimen = Geom:new{ x = 10, y = 20, w = 90, h = 120 },
                _zen_cover_hydration_queued = true,
            }
            initial.update = function(self)
                hydrated[#hydrated + 1] = "initial"
                self._has_cover_image = true
            end
            menu._zen_cover_hydration_items[1] = initial
            menu:_zen_request_cover_hydration()

            local extracted = {
                menu = menu,
                filepath = "/extracted.epub",
                dimen = Geom:new{ x = 200, y = 20, w = 90, h = 120 },
            }
            extracted.update = function(self)
                hydrated[#hydrated + 1] = "extracted"
                self._has_cover_image = true
            end
            menu.items_to_update = { extracted }
            menu.items_update_action = function()
                table.remove(menu.items_to_update, 1)
                extracted._zen_cover_hydration_queued = true
                menu._zen_cover_hydration_items[1] = extracted
                menu:_zen_request_cover_hydration()
                UIManager:setDirty(menu.show_parent, "ui")
            end
        end
        ZenSpec.applyFeature("modules/library/covers/cover_preload")
        local menu = {
            item_table = { { is_file = true, path = "/book.epub" } },
            page = 1, page_num = 1, perpage = 1,
            display_mode_type = "mosaic", show_parent = {},
            cover_specs = { max_cover_w = 100, max_cover_h = 150 },
        }

        CoverMenu.updateItems(menu)
        table.remove(ctx.scheduled, 2)()

        assert.are.same({ "initial" }, hydrated)
        assert.are.equal(1, #ctx.dirty)
        assert.are.equal("Cover hydration refresh deferred", ctx.measurements[#ctx.measurements][1])

        table.remove(ctx.scheduled, 1)()
        table.remove(ctx.scheduled, 1)()

        assert.are.same({ "initial", "extracted" }, hydrated)
        assert.are.equal(2, #ctx.dirty)
        assert.are.same({ x = 10, y = 20, w = 280, h = 120 }, ctx.dirty[2].region)
        local submissions = 0
        for index = 1, #ctx.measurements do
            if ctx.measurements[index][1] == "Cover hydration refresh submitted" then
                submissions = submissions + 1
            end
        end
        assert.are.equal(1, submissions)

        local late = {
            menu = menu,
            dimen = Geom:new{ x = 400, y = 20, w = 90, h = 120 },
            _zen_cover_hydration_queued = true,
        }
        late.update = function(self) self._has_cover_image = true end
        menu._zen_cover_hydration_items[1] = late
        menu:_zen_request_cover_hydration()
        table.remove(ctx.scheduled, 1)()

        assert.is_true(late._has_cover_image)
        assert.are.equal(2, #ctx.dirty)
        assert.are.equal("Cover hydration refresh skipped", ctx.measurements[#ctx.measurements][1])
        assert.are.equal("reason=already_submitted", ctx.measurements[#ctx.measurements][7])
    end)

    it("discards a superseded staged reveal", function()
        local CoverMenu = require("covermenu")
        local Geom = require("ui/geometry")
        local UIManager = require("ui/uimanager")
        local hydrated_pages = {}
        ctx.update_items = function(menu)
            local page = menu.page
            UIManager:setDirty(menu.show_parent, "ui")
            local item = {
                menu = menu,
                _zen_cover_hydration_queued = true,
                dimen = Geom:new{ x = 20, y = page * 100, w = 90, h = 120 },
                update = function(self)
                    hydrated_pages[#hydrated_pages + 1] = page
                    self._has_cover_image = true
                end,
            }
            menu._zen_cover_hydration_items[1] = item
            menu:_zen_request_cover_hydration()
        end
        ZenSpec.applyFeature("modules/library/covers/cover_preload")
        local menu = {
            item_table = {
                { is_file = true, path = "/one.epub" },
                { is_file = true, path = "/two.epub" },
            },
            page = 1, page_num = 2, perpage = 1,
            display_mode_type = "mosaic", show_parent = {},
            cover_specs = { max_cover_w = 100, max_cover_h = 150 },
        }

        CoverMenu.updateItems(menu)
        local stale = ctx.scheduled[1]
        menu.page = 2
        CoverMenu.updateItems(menu)
        local current = ctx.scheduled[1]

        stale()
        assert.are.same({}, hydrated_pages)
        assert.are.equal(2, #ctx.dirty)

        current()
        assert.are.same({ 2 }, hydrated_pages)
        assert.are.equal(3, #ctx.dirty)
    end)

    it("cancels a staged reveal when the cover menu closes", function()
        local CoverMenu = require("covermenu")
        local UIManager = require("ui/uimanager")
        ctx.update_items = function(menu)
            UIManager:setDirty(menu.show_parent, "ui")
            menu._zen_cover_hydration_items[1] = {
                menu = menu,
                _zen_cover_hydration_queued = true,
                update = function() error("closed reveal ran") end,
            }
            menu:_zen_request_cover_hydration()
        end
        ZenSpec.applyFeature("modules/library/covers/cover_preload")
        local menu = {
            item_table = { { is_file = true, path = "/book.epub" } },
            page = 1, page_num = 1, perpage = 1,
            display_mode_type = "mosaic", show_parent = {},
            cover_specs = { max_cover_w = 100, max_cover_h = 150 },
        }

        CoverMenu.updateItems(menu)
        local stale = ctx.scheduled[1]
        CoverMenu.onCloseWidget(menu)
        stale()

        assert.are.equal(1, #ctx.dirty)
        assert.is_nil(menu._zen_cover_reveal)
    end)

    it("hydrates only the current page without waiting for unrelated extraction", function()
        local CoverMenu = require("covermenu")
        local Geom = require("ui/geometry")
        local hydrated_pages = {}
        ctx.update_items = function(menu)
            local item = {
                menu = menu,
                [1] = { dimen = Geom:new{
                    x = 20, y = menu.page * 100, w = 200, h = 90,
                } },
            }
            item.update = function(self)
                assert.is_true(self._zen_cover_hydrating)
                hydrated_pages[#hydrated_pages + 1] = self.menu.page
                self._has_cover_image = true
            end
            item._zen_cover_hydration_queued = true
            menu._zen_cover_hydration_items[#menu._zen_cover_hydration_items + 1] = item
            menu:_zen_request_cover_hydration()
        end
        ZenSpec.applyFeature("modules/library/covers/cover_preload")
        local menu = {
            item_table = {
                { is_file = true, path = "/one.epub" },
                { is_file = true, path = "/two.epub" },
            },
            page = 1,
            page_num = 2,
            perpage = 1,
            nb_cols = 1,
            display_mode_type = "mosaic",
            show_parent = {},
            no_refresh_covers = true,
            cover_specs = { max_cover_w = 100, max_cover_h = 150 },
        }

        CoverMenu.updateItems(menu)
        menu.page = 2
        CoverMenu.updateItems(menu)

        assert.are.equal(1, #ctx.scheduled)
        assert.are.equal(0, ctx.scheduled_delays[#ctx.scheduled_delays])
        ctx.extracting = true
        table.remove(ctx.scheduled, 1)()

        assert.are.same({ 2 }, hydrated_pages)
        assert.are.equal(0, #ctx.scheduled)
        assert.are.same({ x = 20, y = 200, w = 200, h = 90 }, ctx.dirty[1].region)
        assert.is_true(ctx.dirty[1].dither)
        assert.are.equal("Cover hydration refresh submitted", ctx.measurements[#ctx.measurements][1])
        assert.are.equal(1, ctx.metric_value(ctx.measurements[#ctx.measurements], "hydrated="))
    end)
end)
