-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Settings page: search across ZenOS and KOReader settings.
describe("Zen settings page", function()
    local ctx = require("fixtures/settings_page")()

    it("searches every settings branch and navigates to a matching row", function()
        local timeout = { text = "Screen timeout" }
        local controls = { text = "Controls", sub_item_table = { timeout } }
        local library = {
            text = "Library",
            sub_item_table = {{ text = "Items per page" }},
        }
        local settings = ctx.make_page({ controls, library })

        settings:onMenuSelect(library)
        settings:_onSearchChanged("screen")

        assert.is_true(settings._search_active)
        assert.are.equal(1, #settings.item_table)
        assert.are.equal("Screen timeout", settings.item_table[1].text)
        assert.are.equal("Controls", settings.item_table[1]._zen_settings_breadcrumb)

        settings:onMenuSelect(settings.item_table[1])
        assert.is_false(settings._search_active)
        assert.are.equal(controls.sub_item_table, settings.item_table)
        assert.are.equal("Controls", settings.title_bar.title)
        assert.is_true(settings.title_bar.search_collapsed)
        assert.are.equal(1, settings.itemnumber)
    end)

    it("does not build dynamic menus while typing a settings search", function()
        local native_builds = 0
        local settings = ctx.make_page({
            {
                text = "KOReader",
                sub_item_table_func = function()
                    native_builds = native_builds + 1
                    return {{ text = "Native child" }}
                end,
            },
            { text = "Other", sub_item_table = {{ text = "Zen child" }} },
        })

        settings:_onSearchChanged("Zen child")
        assert.are.equal(0, native_builds)
        assert.are.equal("Zen child", settings.item_table[1].text)

        settings:_onSearchChanged("KOReader")
        assert.are.equal(0, native_builds)
        assert.is_true(settings.item_table[1]._zen_has_submenu)
        settings:onMenuSelect(settings.item_table[1])
        assert.are.equal(1, native_builds)
        assert.are.equal("Native child", settings.item_table[1].text)
    end)

    it("searches sections built on entry as if they were built up front", function()
        local function tree(lazy)
            local builds = 0
            local function section(text, children)
                local item = { text = text }
                local function build()
                    builds = builds + 1
                    return children()
                end
                if lazy then
                    item.sub_item_table_func, item._zen_settings_section = build, true
                else
                    item.sub_item_table = build()
                end
                return item
            end
            local items = {
                section("Library", function()
                    return { { text = "Items per page" }, { text = "Covers", sub_item_table = { { text = "Cover size" } } } }
                end),
                section("Reader", function()
                    return { { text = "Page turns", help_text = "Covers taps and swipes" },
                        { text = "Hidden", show_func = function() return false end } }
                end),
                { text = "KOReader", sub_item_table_func = function() return { { text = "Native page" } } end },
            }
            return items, function() return builds end
        end
        local function results(settings, query)
            local found = {}
            for _i, row in ipairs(settings:_searchResults(query)) do
                found[#found + 1] = row.text .. " | " .. row._zen_settings_breadcrumb .. " | " .. tostring(row._zen_has_submenu)
            end
            return found
        end
        local eager = ctx.make_page((tree(false)))
        local lazy_items, builds = tree(true)
        local lazy = ctx.make_page(lazy_items)
        assert.are.equal(0, builds())

        for _i, query in ipairs({ "cover", "page", "hidden", "reader", "library", "native" }) do
            assert.are.same(results(eager, query), results(lazy, query), query)
        end
        assert.are.equal(2, builds()) -- once each, on the first search

        lazy:_onSearchChanged("cover size")
        lazy:onMenuSelect(lazy.item_table[1])
        assert.are.equal("Covers", lazy.title_bar.title)
        assert.are.equal("Cover size", lazy.item_table[1].text)
    end)

    it("indexes static labels without evaluating dynamic font labels", function()
        local label_calls = 0
        local font = {
            _zen_search_text = "Font",
            text_func = function()
                label_calls = label_calls + 1
                return "Font: custom"
            end,
            sub_item_table = {{ text = "Font face" }},
        }
        local settings = ctx.make_page({
            { text = "Library", sub_item_table = { font } },
        })

        settings:_onSearchChanged("Font face")
        assert.are.equal(0, label_calls)
        assert.are.equal("Font face", settings.item_table[1].text)
        settings:onMenuSelect(settings.item_table[1])
        assert.are.equal(0, label_calls)
        assert.are.equal("Font", settings._resume_path[2].text)
    end)

    it("indexes a submenu two menus share under each, and stops at a cycle", function()
        local shared = {{ text = "Off" }}
        local loop = { text = "Loop" }
        loop.sub_item_table = { loop }
        local settings = ctx.make_page({
            { text = "Page buttons", sub_item_table = {{ text = "Hold to skip", sub_item_table = shared }} },
            { text = "Page number", sub_item_table = {{ text = "Hold to skip", sub_item_table = shared }, loop } },
        })

        local crumbs = {}
        for _i, entry in ipairs(settings:_buildSearchIndex()) do
            if entry.label == "Off" then crumbs[#crumbs + 1] = entry.breadcrumb end
        end
        assert.are.same({ "Page buttons › Hold to skip", "Page number › Hold to skip" }, crumbs)
    end)

    it("hides gated settings from menus and search", function()
        local visible_plugin = { text = "Visible plugin", show_func = function() return true end }
        local hidden_plugin = { text = "Hidden plugin", show_func = function() return false end }
        local reader = {
            text = "Reader",
            sub_item_table = { visible_plugin, hidden_plugin },
        }
        local settings = ctx.make_page({
            { text = "Hidden root", show_func = function() return false end },
            reader,
        })

        assert.are.equal(1, #settings.item_table)
        assert.are.equal(reader, settings.item_table[1])
        settings:onMenuSelect(reader)
        assert.are.equal(1, #settings.item_table)
        assert.are.equal(visible_plugin, settings.item_table[1])

        settings:_onSearchChanged("plugin")
        assert.are.equal(1, #settings.item_table)
        assert.are.equal("Visible plugin", settings.item_table[1].text)
    end)

    it("does not run dynamic help actions while indexing settings", function()
        local help_calls = 0
        local custom_text = {
            text = "Custom text",
            help_text_func = function() help_calls = help_calls + 1 end,
        }
        local settings = ctx.make_page({
            { text = "Bottom status bar", sub_item_table = { custom_text } },
        })

        settings:_onSearchChanged("custom")

        assert.are.equal(0, help_calls)
        assert.are.equal(1, #settings.item_table)
        assert.are.equal("Custom text", settings.item_table[1].text)
    end)

    it("closes settings immediately when KOReader exits during a search", function()
        local settings = ctx.make_page({ { text = "Screen timeout" } })

        settings.title_bar.search_expanded = true
        settings:_onSearchChanged("screen")

        assert.is_true(settings:onExit())
        assert.is_true(settings._closed)
        assert.are.equal(1, ctx.deferred_apply_flushes)
    end)

    it("preserves submenu titles when filtering an already filtered table", function()
        local settings = ctx.make_page({})
        local item = { text = "Controls", sub_item_table = {
            { text = "Visible" },
            { text = "Hidden", show_func = function() return false end },
        } }
        settings:onMenuSelect(item)
        local filtered = settings:_resolveSubItems({ sub_item_table = settings.item_table })
        assert.are.equal("Controls", filtered._zen_title)
        assert.are.equal(1, #filtered)
    end)

    it("releases native selector views when navigating away during search", function()
        for _i, action in ipairs({ "root", "close", "result" }) do
            local released = 0
            local settings = ctx.make_page({{ text = "Other", sub_item_table = {{ text = "Option" }} }})
            settings:_openSubmenu({ text = "Selector" }, {
                { text = "Value" },
                _zen_on_leave = function() released = released + 1 end,
            })
            settings:_onSearchChanged("Other")
            if action == "root" then settings:backToRootMenu()
            elseif action == "close" then settings:closeMenu()
            else settings:onMenuSelect(settings.item_table[1]) end
            assert.are.equal(1, released)
        end
    end)

    it("collapses an empty search pill to an icon when opening a submenu", function()
        local controls = { text = "Controls", sub_item_table = {{ text = "Screen timeout" }} }
        local settings = ctx.make_page({ controls })

        settings:_onSearchChanged("control")
        settings:_onSearchChanged("")
        settings:onMenuSelect(controls)

        assert.are.equal("Controls", settings.title_bar.title)
        assert.is_true(settings.title_bar.search_visible)
        assert.is_true(settings.title_bar.search_collapsed)
    end)

    it("opens an arrange-only item from search", function()
        local opened = 0
        local home = {
            text = "Home",
            _zen_search_items_func = function()
                return {
                    {
                        text = "Quotes",
                        _zen_search_breadcrumb = "Home",
                        _zen_search_open = function() opened = opened + 1 end,
                    },
                }
            end,
        }
        local settings = ctx.make_page({ home })

        settings:_onSearchChanged("quotes")

        assert.are.equal(1, #settings.item_table)
        assert.are.equal("Quotes", settings.item_table[1].text)
        assert.are.equal("Home", settings.item_table[1]._zen_settings_breadcrumb)
        assert.is_true(settings.item_table[1]._zen_has_submenu)

        settings:onMenuSelect(settings.item_table[1])

        assert.are.equal(1, opened)
        assert.is_false(settings._search_active)
        assert.is_true(settings.title_bar.search_collapsed)
    end)

    it("searches KOReader's own settings from a per-menu cache and opens them in place", function()
        local saved_native = package.loaded["modules/interface/app_launcher/native_menu"]
        local saved_bridge = package.loaded["modules/settings/koreader_settings"]
        ZenSpec.replace("apps/reader/readerui", {})
        ZenSpec.unload("modules/interface/app_launcher/native_menu")
        ZenSpec.unload("modules/settings/koreader_settings")
        local ok, err = pcall(function()
            require("modules/settings/koreader_settings").install = function() end
            local NativeMenu = require("modules/interface/app_launcher/native_menu")
            local menu = require("apps/filemanager/filemanager").instance.menu
            local label_calls, font_builds, hidden_shown, screen_label = 0, 0, false, "Screen"
            local timeout = {
                text = "Screen timeout", help_text = "Sleep delay", keep_menu_open = true,
                callback = function() screen_label = "Display" end,
            }
            local function tabs()
                return {
                    {
                        id = "setting",
                        {
                            text_func = function()
                                label_calls = label_calls + 1
                                return screen_label
                            end,
                            sub_item_table = {
                                { text = "Rotation" },
                                timeout,
                                { text = "Hidden option", show_func = function() return hidden_shown end },
                            },
                        },
                        {
                            text = "Fonts",
                            sub_item_table_func = function()
                                font_builds = font_builds + 1
                                return {{ text = "Font face" }}
                            end,
                        },
                        {
                            text = "Locked",
                            enabled_func = function() return false end,
                            sub_item_table = {{ text = "Locked child" }},
                        },
                        { text = "Empty", sub_item_table_func = function() return {} end },
                    },
                    { id = "zen_ui", { text = "Injected option" } },
                }
            end
            menu.tab_item_table = tabs()
            local function new_page()
                return ctx.make_page({{
                    text = "KOReader",
                    _zen_settings_root = "koreader",
                    _zen_search_items_func = function() return NativeMenu.searchItems("KOReader") end,
                    sub_item_table_func = function() return NativeMenu.settingsItems("active") end,
                }})
            end
            local settings = new_page()

            settings:_onSearchChanged("sleep delay")
            assert.are.equal(1, #settings.item_table)
            assert.are.equal("Screen timeout", settings.item_table[1].text)
            assert.are.equal("KOReader › Settings › Screen", settings.item_table[1]._zen_settings_breadcrumb)
            assert.is_false(settings.item_table[1]._zen_has_submenu)
            settings:_onSearchChanged("font")
            assert.are.equal("Fonts", settings.item_table[1].text)
            assert.is_true(settings.item_table[1]._zen_has_submenu)
            assert.are.equal(0, font_builds)
            settings:_onSearchChanged("injected")
            assert.are.equal(0, #settings.item_table)
            settings:_onSearchChanged("hidden")
            assert.are.equal(0, #settings.item_table)

            -- Toggles drop the page index and new pages build their own; the native rows stay cached.
            hidden_shown = true
            settings._search_index = nil
            settings:_onSearchChanged("hidden")
            assert.are.equal(1, #settings.item_table)
            new_page():_onSearchChanged("screen")
            assert.are.equal(1, label_calls)
            menu.tab_item_table = tabs()
            new_page():_onSearchChanged("screen")
            assert.are.equal(2, label_calls)

            settings = new_page()
            settings:_onSearchChanged("timeout")
            settings:onMenuSelect(settings.item_table[1])
            assert.is_false(settings._search_active)
            assert.are.equal("Screen", settings.title_bar.title)
            assert.are.equal(3, #settings.item_table_stack)
            assert.are.equal(2, settings.itemnumber)
            assert.are.equal("Screen timeout", settings.item_table[2].text)

            -- A native action may rename rows, so the next search re-reads them.
            settings:onMenuSelect(settings.item_table[2])
            settings:_onSearchChanged("display")
            assert.are.equal("Display", settings.item_table[1].text)

            -- Disabled or empty submenus can't open, so their row is focused and painted instead.
            for _i, case in ipairs({ { "locked", 3 }, { "empty", 4 } }) do
                settings:_onSearchChanged(case[1])
                settings:onMenuSelect(settings.item_table[1])
                assert.are.equal("Settings", settings.title_bar.title)
                assert.are.equal(case[2], settings.itemnumber)
                assert.are.equal(settings.item_table, settings.updated_item_tables[#settings.updated_item_tables])
            end

            settings:_onSearchChanged("fonts")
            settings:onMenuSelect(settings.item_table[1])
            assert.are.equal(1, font_builds)
            assert.are.equal("Font face", settings.item_table[1].text)
        end)
        package.loaded["modules/interface/app_launcher/native_menu"] = saved_native
        package.loaded["modules/settings/koreader_settings"] = saved_bridge
        assert.is_true(ok, err)
    end)

    it("keeps native item tables stable for plugins that push submenus later", function()
        local owner = {}
        local saved_native = package.loaded["modules/interface/app_launcher/native_menu"]
        local saved_bridge = package.loaded["modules/settings/koreader_settings"]
        ZenSpec.replace("modules/interface/app_launcher/native_menu", {
            isSettingsOwner = function(candidate) return candidate == owner end,
        })
        ZenSpec.unload("modules/settings/koreader_settings")
        local ok, err = pcall(function()
            local Bridge = require("modules/settings/koreader_settings")
            local picker = {{ text = "Next page" }}
            local function push(menu)
                table.insert(menu.item_table_stack, menu.item_table)
                menu.item_table = picker
                menu:updateItems(1)
            end
            local deferred
            local device = {
                {
                    text = "Map a button…",
                    keep_menu_open = true,
                    callback = function(menu)
                        local at_start = menu.item_table
                        deferred = function()
                            if menu.item_table == at_start then push(menu) end
                        end
                    end,
                },
                {
                    text = "Button 1",
                    keep_menu_open = true,
                    sub_item_table_func = function()
                        return {{ text = "Change action…", keep_menu_open = true, callback = push }}
                    end,
                },
            }
            local settings = ctx.make_page(Bridge.copyItems({{
                text = "Device", sub_item_table_func = function() return device end,
            }}, owner, true))

            settings:onMenuSelect(settings.item_table[1])
            settings:onMenuSelect(settings.item_table[1])
            deferred()
            assert.are.equal(picker, settings.item_table)

            settings:backToUpperMenu()
            settings:onMenuSelect(settings.item_table[2])
            settings:onMenuSelect(settings.item_table[1])
            assert.are.equal(picker, settings.item_table)
        end)
        package.loaded["modules/interface/app_launcher/native_menu"] = saved_native
        package.loaded["modules/settings/koreader_settings"] = saved_bridge
        assert.is_true(ok, err)
    end)
end)
