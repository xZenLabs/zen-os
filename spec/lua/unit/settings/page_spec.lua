-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Settings page: opening, navigation, rows and the header.
describe("Zen settings page", function()
    local ctx = require("fixtures/settings_page")()

    it("repaints live Wi-Fi toggles on external network changes", function()
        local wifi_on = false
        local settings = ctx.make_page({{
            text = "Wi-Fi", checked_func = function() return wifi_on end,
        }})
        local UIManager = require("ui/uimanager")
        local top = settings
        UIManager.topdown_widgets_iter = function()
            local widgets = { top, { toast = true } }
            return function() return table.remove(widgets) end
        end
        local painted_states = {}
        UIManager.setDirty = function(_self, widget, refresh, region)
            assert.are.equal(settings, widget)
            assert.are.equal("ui", refresh)
            assert.are.equal(settings.dimen, region)
            painted_states[#painted_states + 1] = settings.item_table[1].checked_func()
        end

        wifi_on = true
        settings:onNetworkConnected()
        wifi_on = false
        settings:onNetworkDisconnected()
        wifi_on = true
        settings:onNetworkStateChanged()
        assert.are.same({ true, false, true }, painted_states)

        top = { covers_fullscreen = true }
        settings:onNetworkStateChanged()
        top = settings
        settings:closeMenu()
        settings:onNetworkStateChanged()
        assert.are.same({ true, false, true }, painted_states)
    end)

    it("loads the settings builder only when opening Settings", function()
        local name = "modules/settings/settings"
        local builder, preload = package.loaded[name], package.preload[name]
        local loads = 0
        package.loaded[name] = nil
        package.preload[name] = function()
            loads = loads + 1
            return builder
        end
        local ok, err = pcall(function()
            ZenSpec.unload("modules/settings/page")
            ctx.PageModule = require("modules/settings/page")
            assert.are.equal(0, loads)
            local page = ctx.PageModule.show({ config = {} })
            assert.are.equal(1, loads)
            assert.are.equal(page, ctx.shown_widgets[1])
        end)
        package.preload[name], package.loaded[name] = preload, builder
        assert.is_true(ok, err)
    end)

    it("shows no root back button, navigates submenus, and updates radio choices", function()
        local choice = "a"
        local radio = {
            text = "Choice B",
            radio = true,
            checked_func = function() return choice == "b" end,
            callback = function() choice = "b" end,
        }
        local library_items = { radio }
        local library = { text = "Library >", sub_item_table = library_items }
        local settings = ctx.make_page({ library })

        assert.is_false(settings.title_bar.back_visible)
        assert.is_true(settings.title_bar.search_visible)
        assert.is_true(settings.title_bar.title_full_width)
        assert.are.equal("Library", library._zen_display_text)
        assert.is_true(library._zen_has_submenu)

        settings.page = 2
        settings:onMenuSelect(library)
        assert.are.equal(1, settings.page)
        assert.are.equal("Library", settings.title_bar.title)
        assert.is_true(settings.title_bar.back_visible)
        assert.is_true(settings.title_bar.search_visible)

        settings:onMenuSelect(radio)
        assert.are.equal("b", choice)
        assert.is_true(radio.checked_func())

        settings:backToUpperMenu()
        assert.are.equal("Settings", settings.title_bar.title)
        assert.is_false(settings.title_bar.back_visible)
        assert.is_true(settings.title_bar.search_visible)
    end)

    it("returns from the font chooser to the page that opened it", function()
        local fonts = {
            { text = "Font A", menu_item_id = "a" },
            { text = "Font B", menu_item_id = "b" },
            open_on_menu_item_id_func = function() return "b" end,
        }
        local font = { text = "Font", sub_item_table = fonts }
        local reader = { text = "Reader", sub_item_table = { font } }
        local settings = ctx.make_page({ reader })
        settings.getPageNumber = function(_self, index) return index end

        settings.page = 3
        settings:onMenuSelect(reader)
        settings.page = 2
        settings:onMenuSelect(font)
        assert.are.equal(2, settings.page)
        settings.page = 6

        settings:backToUpperMenu()
        assert.are.equal(reader.sub_item_table, settings.item_table)
        assert.are.equal(2, settings.page)
        assert.is_nil(settings.itemnumber)
        settings:backToUpperMenu()
        assert.are.equal(settings._root_items, settings.item_table)
        assert.are.equal(3, settings.page)
    end)

    it("reopens the selected font page after closing Settings immediately", function()
        local get_page_number = ctx.Menu.getPageNumber
        ctx.Menu.getPageNumber = function(self, index)
            return math.ceil(math.min(index, #self.item_table) / self.perpage)
        end
        finally(function() ctx.Menu.getPageNumber = get_page_number end)
        local selected = 1
        local fonts = { open_on_menu_item_id_func = function() return selected end }
        for index = 1, 25 do
            local font_id = index
            fonts[index] = {
                text = "Font " .. index, menu_item_id = font_id, radio = true,
                checked_func = function() return selected == font_id end,
                callback = function() selected = font_id end,
            }
        end
        local font = { text = "Font", sub_item_table = fonts }
        local reader = { text = "Reader", sub_item_table = { font } }
        require("modules/settings/settings").build = function()
            return { sub_item_table = { reader } }
        end
        local plugin = { config = {} }
        local settings = ctx.PageModule.show(plugin)
        settings:onMenuSelect(reader)
        settings:onMenuSelect(font)
        settings:onMenuSelect(fonts[23])
        settings:closeMenu()

        local reopened = ctx.PageModule.show(plugin)
        assert.are.equal("Font", reopened.title_bar.title)
        assert.are.equal(2, #reopened.item_table_stack)
        assert.are.equal(23, reopened.itemnumber)
        assert.are.equal(3, reopened.page)
        assert.is_true(reopened.item_table[23].checked_func())
    end)

    it("honors disabled controls and resolves callback factories on each action", function()
        local active, taps, holds = false, 0, 0
        local item = {
            text = "Control", keep_menu_open = true,
            enabled_func = function() return active end,
            callback_func = function() return function() taps = taps + 1 end end,
            hold_callback_func = function() return function() holds = holds + 1 end end,
        }
        local settings = ctx.make_page({ item })
        settings:onMenuSelect(item)
        settings:onMenuHold(item)
        assert.are.equal(0, taps + holds)
        active = true
        settings:onMenuSelect(item)
        settings:onMenuHold(item)
        assert.are.equal(1, taps)
        assert.are.equal(1, holds)
    end)

    it("shows a header action only at the settings root", function()
        local action = { text = "Update available" }
        local child = { text = "Child" }
        local root = {{ text = "Section", sub_item_table = { child } }}
        root._zen_header_action_func = function() return action end
        local settings = ctx.make_page(root)

        assert.are.equal(action, settings.title_bar.action)
        settings:onMenuSelect(root[1])
        assert.is_nil(settings.title_bar.action)
        settings:backToUpperMenu()
        assert.are.equal(action, settings.title_bar.action)
    end)

    it("toggles configurable submenu rows only from their outer switch", function()
        local active = false
        local callback_menu
        local date = {
            text = "Date",
            checked_func = function() return active end,
            checkmark_callback = function(touch_menu)
                callback_menu = touch_menu
                active = not active
            end,
            sub_item_table = {{ text = "MM/DD/YY" }},
            _zen_settings_control_bounds = { left = 0.75, right = 0.9 },
        }
        local settings = ctx.make_page({ date })

        settings:onMenuSelect(date, { x = 0.8 })
        assert.is_true(active)
        assert.are.equal(settings, callback_menu)
        assert.are.equal(settings._root_items, settings.item_table)

        settings:onMenuSelect(date, { x = 0.95 })
        assert.are.equal(date.sub_item_table, settings.item_table)
        assert.are.equal("Date", settings.title_bar.title)
    end)

    it("returns to the settings root on Back hold without forcing row focus", function()
        local detail = { text = "Detail", sub_item_table = {{ text = "Option" }} }
        local library = { text = "Library >", sub_item_table = { detail } }
        local settings = ctx.make_page({ library })

        settings:onMenuSelect(library)
        settings:onMenuSelect(detail)
        assert.are.equal("Detail", settings.title_bar.title)
        assert.is_function(settings.title_bar.back_hold_callback)

        settings.itemnumber = 2
        assert.are.same({}, ctx.broadcasts)
        settings.title_bar.back_hold_callback()

        -- Stacked subpages (Wi-Fi, Bluetooth, button mapping) close on this.
        assert.are.same({ "onCloseZenSettingsSubpages" }, ctx.broadcasts)
        assert.are.equal("Settings", settings.title_bar.title)
        assert.are.equal(settings._root_items, settings.item_table)
        assert.are.equal(0, #settings.item_table_stack)
        assert.is_false(settings.title_bar.back_visible)
        assert.is_true(require("modules/settings/page").backToRoot())
        settings:closeMenu()
        assert.are.equal(3, #ctx.broadcasts)
        assert.is_false(require("modules/settings/page").backToRoot())
        assert.is_nil(settings.itemnumber)
    end)

    it("goes back from submenus on an east swipe starting in the west 33 percent", function()
        local library = { text = "Library >", sub_item_table = {{ text = "Option" }} }
        local settings = ctx.make_page({ library })
        settings:onMenuSelect(library)

        assert.is_true(settings:onSwipe(nil, { direction = "east", pos = { x = 198 } }))
        assert.are.equal(settings._root_items, settings.item_table)

        assert.is_true(settings:onSwipe(nil, { direction = "east", pos = { x = 199 } }))
        assert.is_true(settings:onSwipe(nil, { direction = "west", pos = { x = 100 } }))
        assert.is_true(settings:onSwipe(nil, { direction = "east", pos = { x = 100 } }))
        assert.is_false(settings._closed)
        assert.are.equal(3, settings.top_menu_swipes)
    end)

    it("shows full truncated row text on hold while preserving explicit help", function()
        local plain = { text = "Plain setting" }
        local truncated = {
            text = "A setting label too long for its row",
            _zen_settings_text_truncated = true,
        }
        local help = { text = "Helped setting", help_text = "Helpful details" }
        local settings = ctx.make_page({ plain, truncated, help })
        settings.item_group = {
            {
                entry = truncated,
                _underline_container = { dimen = { x = 20, y = 300, w = 560, h = 64 } },
            },
        }

        assert.is_true(settings:onMenuHold(plain, true))
        assert.are.equal(0, #ctx.shown_widgets)

        assert.is_true(settings:onMenuHold(truncated, true))
        assert.are.equal(1, #ctx.shown_widgets)
        assert.are.equal("A setting label too long for its row", ctx.shown_widgets[1].text)
        assert.is_false(ctx.shown_widgets[1].show_icon)
        assert.are.same({ y = 296, h = 72 }, ctx.shown_widgets[1].movable.anchor)

        assert.is_true(settings:onMenuHold(help, true))
        assert.are.equal(2, #ctx.shown_widgets)
        assert.are.equal("Helpful details", ctx.shown_widgets[2].text)
    end)

    it("clears controls on opening in dark mode or on color screens without reflashing navigation", function()
        local Device = require("device")
        local refreshes = {}
        require("modules/settings/settings").build = function()
            return { sub_item_table = {{ text = "Interface", sub_item_table = {{ text = "Option" }} }} }
        end
        require("ui/uimanager").show = function(_self, widget, refresh)
            ctx.shown_widgets[#ctx.shown_widgets + 1] = widget
            refreshes[#refreshes + 1] = refresh
        end
        for _i, case in ipairs({
            { night = false, color = false, mode = "ui" },
            { night = true, color = false, mode = "full" },
            { night = false, color = true, mode = "full" },
            { night = true, color = true, mode = "full" },
        }) do
            Device.screen.night_mode = case.night
            Device.hasColorScreen = function() return case.color end
            local page = ctx.PageModule.show({ config = {} })
            assert.are.equal(_i, #refreshes)
            assert.are.equal(case.mode, refreshes[_i]())
            assert.are.equal(page, ctx.PageModule.show(page.plugin))
            page:onMenuSelect(page.item_table[1])
            page:backToUpperMenu()
            assert.are.equal(_i, #refreshes)
            page:closeMenu()
            assert.is_nil(refreshes[_i]())
        end
    end)

    it("reuses the active settings page", function()
        local plugin = { config = {} }
        local first = ctx.PageModule.show(plugin)
        local second = ctx.PageModule.show(plugin)

        assert.are.equal(first, second)
        assert.are.equal(1, #ctx.shown_widgets)
        assert.are.equal(1, ctx.translation_refreshes)

        first:closeMenu()
        local reopened = ctx.PageModule.show(plugin)
        assert.are_not.equal(first, reopened)
        assert.are.equal(2, #ctx.shown_widgets)
        assert.are.equal(2, ctx.translation_refreshes)
    end)

    it("uses the Zen settings page for a standalone root with an X", function()
        local plugin = { config = {} }
        local root = {{ text = "Health", mandatory = "75%", sub_item_table = {{ text = "Current capacity" }} }}
        local previous = ctx.PageModule.show(plugin)
        local page = ctx.PageModule.show(plugin, { title = "Battery", root_items = root })

        assert.is_false(previous._closed)
        assert.are.equal(page, ctx.State.settings_page)
        assert.are.equal(page, ctx.shown_widgets[2])
        assert.are.equal("zen_settings", page.name)
        assert.is_true(page.covers_fullscreen)
        assert.are.equal(root, page.item_table)
        assert.is_true(root[1]._zen_settings_row)
        assert.is_true(root[1]._zen_has_submenu)
        assert.is_false(page.title_bar.back_visible)
        assert.is_false(page.title_bar.search_visible)
        assert.is_function(page.title_bar.close_callback)

        page:onMenuSelect(root[1])
        assert.are.equal("Health", page.title_bar.title)
        assert.is_true(page.title_bar.back_visible)
        assert.is_false(page.title_bar.search_visible)
        page.title_bar.back_callback()
        assert.are.equal("Battery", page.title_bar.title)
        page.title_bar.close_callback()
        assert.is_true(page._closed)

        -- Settings underneath takes over again
        assert.is_false(previous._closed)
        assert.are.equal(previous, ctx.State.settings_page)
        local settings = ctx.PageModule.show(plugin)
        assert.are.equal(previous, settings)
        assert.are.equal("Settings", settings.title_bar.title)
        assert.is_true(settings.title_bar.search_visible)

        -- With no Settings underneath, a standalone page closes to nothing
        settings:closeMenu()
        local alone = ctx.PageModule.show(plugin, { title = "Battery", root_items = root })
        alone:closeMenu()
        assert.is_nil(ctx.State.settings_page)
        assert.are_not.equal(previous, ctx.PageModule.show(plugin))
    end)

    it("allows the underlying screen to repaint when a deferred page closes", function()
        local settings = ctx.make_page({})
        settings.invisible = true
        settings._deferred_arrange_parent = true

        settings:closeMenu()

        assert.is_false(settings.invisible)
        assert.is_nil(settings._deferred_arrange_parent)
    end)

    it("flushes deferred setting changes after closing", function()
        local settings = ctx.make_page({})

        settings:closeMenu()

        assert.are.equal(1, ctx.deferred_apply_flushes)
    end)

    it("covers the underlying page when first opened", function()
        local settings = ctx.make_page({})

        assert.is_true(settings.covers_fullscreen)
        assert.is_nil(settings.title_bar.more_visible)
    end)

    it("restores the parent title when the parent table refreshes on back", function()
        local library = { text = "Library", sub_item_table = {{ text = "Layout" }} }
        local root = { library }
        root.needs_refresh = true
        root.refresh_func = function() return { library } end
        local settings = ctx.make_page(root)

        settings.page = 2
        settings:onMenuSelect(library)
        assert.are.equal("Library", settings.title_bar.title)
        settings.page = 3

        settings:backToUpperMenu()
        assert.are.equal("Settings", settings.title_bar.title)
        assert.are.equal(2, settings.page)
        assert.is_false(settings.title_bar.back_visible)
    end)

    it("dispatches tap and hold input definitions and honors selected submenu IDs", function()
        local settings = ctx.Page:new{ item_table = {}, title = "Settings" }
        local inputs = {}
        function settings:onInput(input) inputs[#inputs + 1] = input end
        settings:onMenuSelect({ tap_input_func = function() return { title = "Tap input" } end, keep_menu_open = true })
        settings:onMenuHold({ hold_input = { title = "Hold input" } })
        assert.are.equal("Tap input", inputs[1].title)
        assert.are.equal("Hold input", inputs[2].title)
        local children = {
            { text = "First", menu_item_id = "first" },
            { text = "Selected", menu_item_id = "selected" },
            open_on_menu_item_id_func = function() return "selected" end,
        }
        settings:onMenuSelect({ text = "Choices", sub_item_table = children })
        assert.are.equal(2, settings.itemnumber)
    end)

    it("opens the KOReader menu from the physical Menu key", function()
        local settings = ctx.make_page({})
        local menu = require("apps/filemanager/filemanager").instance.menu

        assert.is_true(settings:onLeftButtonTap())
        assert.are.equal(1, menu.opened)
    end)

    it("keeps top-menu taps away from header controls and their edges", function()
        local settings = ctx.make_page({})
        settings.title_bar.search_button = { dimen = { x = 50, y = 10, w = 20, h = 24 } }
        settings.title_bar.close_button = { dimen = { x = 100, y = 10, w = 24, h = 24 } }

        assert.is_true(settings:onTap(nil, { pos = { x = 46, y = 20 } }))
        assert.is_true(settings:onTap(nil, { pos = { x = 85, y = 20 } }))
        assert.is_true(settings:onTap(nil, { pos = { x = 85, y = 0 } }))
        assert.is_nil(settings.top_menu_taps)
        assert.is_true(settings:onSwipe(nil, { pos = { x = 55, y = 20 } }))
        assert.are.equal(1, settings.top_menu_swipes)
    end)

    it("leaves unoccupied header space for the KOReader top menu", function()
        local settings = ctx.make_page({})
        settings.title_bar.close_button = { dimen = { x = 50, y = 10, w = 24, h = 24 } }

        assert.is_true(settings:onTap(nil, { pos = { x = 100, y = 10 } }))
        assert.is_true(settings:onSwipe(nil, { pos = { x = 100, y = 10 } }))
        assert.are.equal(1, settings.top_menu_taps)
        assert.are.equal(1, settings.top_menu_swipes)
    end)
end)
