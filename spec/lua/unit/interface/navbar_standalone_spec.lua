-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Navbar: retained Home, standalone pages, keys and holds.
describe("file browser navbar navigation", function()
    local ctx = require("fixtures/navbar_navigation")()

    it("resets strip pages when Home is already on top", function()
        ctx.make_instance()
        ctx.shared.home.isActiveOnTop = function() return true end
        ctx.shared.home.resetStripPages = function() ctx.calls[#ctx.calls + 1] = "reset_strips" end

        assert.is_true(ctx.State.navbar_open_tab("home"))
        assert.are.same({ "reset_strips" }, ctx.calls)
    end)

    it("raises an existing Home view instead of rebuilding it", function()
        ctx.make_instance()
        local covering_widget = {}
        ctx.UIManager._window_stack = {
            { widget = ctx.home_widget },
            { widget = covering_widget },
        }
        ctx.calls = {}

        assert.is_true(ctx.State.navbar_open_tab("home"))

        assert.are.equal(ctx.home_widget, ctx.UIManager._window_stack[#ctx.UIManager._window_stack].widget)
        assert.are.same({}, ctx.calls)
    end)

    it("retains Home below Library and resumes the same view", function()
        local fm = ctx.make_instance()
        fm.file_chooser.path = "/library"
        fm.file_chooser.page = 2
        fm.file_chooser.item_table = { { path = "/library/Book.epub" } }
        ctx.dir_mtimes["/library"] = 10
        ctx.shared.home.isActiveOnTop = function()
            local top = ctx.UIManager._window_stack[#ctx.UIManager._window_stack]
            return top and top.widget == ctx.home_widget
        end
        ctx.shared.home.suspendActive = function()
            ctx.calls[#ctx.calls + 1] = "suspend_home"
            return true
        end
        ctx.shared.home.resumeActive = function()
            ctx.calls[#ctx.calls + 1] = "resume_home"
            return true, "reused"
        end
        ctx.UIManager._window_stack = {
            { widget = fm },
            { widget = ctx.home_widget },
        }
        ctx.calls = {}

        assert.is_true(ctx.State.navbar_open_tab("books"))
        assert.are.equal(fm, ctx.UIManager._window_stack[#ctx.UIManager._window_stack].widget)
        assert.are.same({ "suspend_home" }, ctx.calls)

        ctx.calls = {}
        assert.is_true(ctx.State.navbar_open_tab("home"))
        assert.are.equal(ctx.home_widget,
            ctx.UIManager._window_stack[#ctx.UIManager._window_stack].widget)
        assert.are.same({ "resume_home" }, ctx.calls)

        local reveal
        for _i, measurement in ipairs(ctx.measurements) do
            if measurement.message == "Library to Home first reveal" then
                reveal = measurement
            end
        end
        assert.is_table(reveal)
        assert.are.same({ "mode=", "retained", "view_reused=", "true" },
            reveal.details)
    end)

    it("uses one page refresh between Library and Home", function()
        local fm = ctx.make_instance()
        assert.is_true(ctx.State.navbar_open_tab("books"))
        fm.file_chooser.path = "/library"
        fm.file_chooser.item_table = { { path = "/library/Book.epub" } }
        ctx.dir_mtimes["/library"] = 10
        ctx.UIManager._window_stack = {
            { widget = fm },
            { widget = ctx.home_widget },
        }
        local flash_count = 0
        local page_count = 0
        ctx.UIManager.setDirty = function(_self, _widget, mode)
            if mode == "flashui" then flash_count = flash_count + 1 end
            if mode == "partial" then page_count = page_count + 1 end
        end
        ctx.shared.home.resumeActive = function(refresh_type)
            ctx.home_refresh_type = refresh_type
            ctx.UIManager:setDirty(ctx.home_widget, refresh_type)
            return true, "reused"
        end

        assert.is_true(ctx.State.navbar_open_tab("home"))
        assert.is_nil(ctx.home_refresh_type)
        assert.are.equal(0, flash_count)
        assert.are.equal(1, page_count)
        assert.is_true(ctx.State.navbar_open_tab("books"))
        assert.are.equal(0, flash_count)
        assert.are.equal(2, page_count)
    end)

    it("reveals a reinitialized hidden FileManager before handling Library taps", function()
        local fm = ctx.make_instance()
        fm.invisible = true
        fm._zen_hidden_home_startup = true
        fm.file_chooser = {
            path = "/library",
            path_items = {},
            item_table = { { path = "/library/Book.epub" } },
            page = 1,
        }
        ctx.dir_mtimes["/library"] = 10
        ctx.shared.home.isActiveOnTop = function()
            local top = ctx.UIManager._window_stack[#ctx.UIManager._window_stack]
            return top and top.widget == ctx.home_widget
        end
        ctx.shared.home.suspendActive = function() return true end
        local taps = 0
        fm.handleEvent = function(_, event)
            taps = taps + 1
            return event.name == "Gesture"
        end
        ctx.UIManager._window_stack = {
            { widget = fm },
            { widget = ctx.home_widget },
        }
        local reveal
        ctx.UIManager.setDirty = function(_self, widget, mode)
            local top = ctx.UIManager._window_stack[#ctx.UIManager._window_stack]
            reveal = {
                widget = widget,
                mode = mode,
                top = top and top.widget,
                invisible = widget and widget.invisible,
            }
        end

        assert.is_true(ctx.State.navbar_open_tab("books"))

        assert.is_nil(fm.invisible)
        assert.is_nil(fm._zen_hidden_home_startup)
        assert.are.same({
            mode = "partial",
            top = fm,
        }, reveal)
        local top = ctx.UIManager._window_stack[#ctx.UIManager._window_stack].widget
        assert.is_true(top:handleEvent({ name = "Gesture" }))
        assert.are.equal(1, taps)
    end)

    it("uses the wrapped FileManager stack anchor when preserving Home", function()
        local fm = ctx.make_instance()
        local wrapper = {}
        fm.show_parent = wrapper
        fm.file_chooser.path = "/library"
        fm.file_chooser.page = 1
        fm.file_chooser.item_table = { { path = "/library/Book.epub" } }
        ctx.dir_mtimes["/library"] = 10
        ctx.shared.home.isActiveOnTop = function()
            local top = ctx.UIManager._window_stack[#ctx.UIManager._window_stack]
            return top and top.widget == ctx.home_widget
        end
        ctx.shared.home.suspendActive = function() return true end
        ctx.UIManager._window_stack = {
            { widget = wrapper },
            { widget = ctx.home_widget },
        }
        local close_anchor
        package.loaded["common/core/utils"].closeWidgetsAbove = function(anchor)
            close_anchor = anchor
        end

        assert.is_true(ctx.State.navbar_open_tab("books"))

        assert.are.equal(wrapper, close_anchor)
        assert.are.equal(ctx.home_widget, ctx.UIManager._window_stack[1].widget)
        assert.are.equal(wrapper, ctx.UIManager._window_stack[2].widget)
    end)

    it("records a real navbar tap to retained Home with one page refresh", function()
        local fm = ctx.make_instance()
        fm.file_chooser.path = "/library"
        fm.file_chooser.page = 1
        fm.file_chooser.item_table = { { path = "/library/Book.epub" } }
        fm[1] = { fm.file_chooser }
        ctx.dir_mtimes["/library"] = 10
        ctx.shared.home.isActiveOnTop = function()
            local top = ctx.UIManager._window_stack[#ctx.UIManager._window_stack]
            return top and top.widget == ctx.home_widget
        end
        ctx.shared.home.suspendActive = function() return true end
        ctx.shared.home.resumeActive = function()
            ctx.calls[#ctx.calls + 1] = "resume_home"
            ctx.UIManager:setDirty(ctx.home_widget, "ui")
            return true, "reused"
        end
        ctx.UIManager._window_stack = {
            { widget = fm },
            { widget = ctx.home_widget },
        }
        assert.is_true(ctx.State.navbar_open_tab("books"))
        ctx.State.reinject_fm_navbar()
        local navbar = fm[1][1][2]
        assert.is_table(navbar)
        assert.is_function(navbar.onTapNavBar)

        local dirty = {}
        local force_repaints = 0
        ctx.UIManager.setDirty = function(_self, widget, mode)
            dirty[#dirty + 1] = { widget = widget, mode = mode }
        end
        ctx.UIManager.forceRePaint = function() force_repaints = force_repaints + 1 end
        ctx.calls = {}
        assert.is_true(navbar:onTapNavBar(nil, { pos = { x = 50, y = 1 } }))

        assert.are.same({ "resume_home" }, ctx.calls)
        assert.are.equal(0, force_repaints)
        assert.are.same({ mode = "partial" }, dirty[#dirty])
        local reveal
        for _i, measurement in ipairs(ctx.measurements) do
            if measurement.message == "Library to Home first reveal" then
                reveal = measurement
            end
        end
        assert.is_table(reveal)
        assert.are.equal("retained", ctx.measurement_detail(reveal, "mode="))
    end)

    it("keeps the screen-edge navbar dead zones", function()
        local fm = ctx.make_instance()
        fm[1] = { fm.file_chooser }
        ctx.State.reinject_fm_navbar()
        local navbar = fm[1][1][2]

        ctx.calls = {}
        assert.is_false(navbar:onTapNavBar(nil, { pos = { x = 1, y = 1 } }))
        assert.is_false(navbar:onTapNavBar(nil, { pos = { x = 799, y = 1 } }))
        assert.are.same({}, ctx.calls)
    end)

    it("refreshes the full screen after file-manager rotation", function()
        local fm = ctx.make_instance()
        local dirty = {}
        ctx.UIManager.setDirty = function(_, widget, mode)
            dirty[#dirty + 1] = { widget, mode }
        end
        ctx.FileManager.onSetRotationMode(fm, 1)
        assert.are.equal(1, ctx.screen_rotation_mode)
        assert.are.same({ { fm, "full" } }, dirty)
        ctx.FileManager.onSetRotationMode(fm, 1)
        assert.are.equal(1, #dirty)
        _G.ZEN_SPEC_PLUGIN.config.features.navbar = false
        ctx.FileManager.onSetRotationMode(fm, 2)
        assert.are.equal(1, #dirty)
    end)

    it("opens the KOReader plus menu when holding the navbar outside home folders", function()
        local fm = ctx.make_instance()
        fm[1] = { fm.file_chooser }
        fm.onShowPlusMenu = function() ctx.calls[#ctx.calls + 1] = "plus_menu" end
        ctx.State.reinject_fm_navbar()
        local navbar = fm[1][1][2]
        assert.is_table(navbar.ges_events.HoldNavBar)

        fm.file_chooser.path = "/outside"
        assert.is_true(navbar:onHoldNavBar(nil, { pos = { x = 400, y = 1 } }))
        fm.file_chooser.path = "/library/subfolder"
        assert.is_false(navbar:onHoldNavBar(nil, { pos = { x = 400, y = 1 } }))
        assert.are.same({ "plus_menu" }, ctx.calls)
    end)

    it("activates a focused file-manager navbar tab on Press", function()
        ctx.device_has_keys = true
        local fm = ctx.make_instance()
        local fc = fm.file_chooser
        local focus_events = {}
        local content_moves = 0
        local content_presses = 0
        local first_item = {}
        local last_item = {
            handleEvent = function(_self, event)
                focus_events[#focus_events + 1] = event.name
                return true
            end,
        }
        fc.onFocusMove = function(self, args)
            content_moves = content_moves + 1
            self.selected.y = self.selected.y + (args[2] or 0)
            return true
        end
        fc.onPress = function()
            content_presses = content_presses + 1
            return true
        end
        fm[1] = { fc }
        assert.is_true(ctx.State.navbar_open_tab("books"))
        fc.selected = { x = 1, y = 1 }
        fc.layout = { { first_item }, { last_item } }
        ctx.calls = {}

        assert.is_true(fc:onFocusMove({ 0, 1 }))
        assert.are.equal(1, content_moves)
        assert.is_true(fc:onFocusMove({ 0, 1 }))
        assert.are.same({ "Unfocus" }, focus_events)
        assert.is_true(fc:onFocusMove({ 0, -1 }))
        assert.are.same({ "Unfocus", "Focus" }, focus_events)
        assert.is_true(fc:onPress())
        assert.are.equal(1, content_presses)
        assert.is_true(fc:onFocusMove({ 0, 1 }))
        assert.is_true(fc:onFocusMove({ -1, 0 }))
        assert.is_true(fc:onPress())

        assert.are.same({ "home" }, ctx.calls)
    end)

    it("activates a focused standalone navbar tab on Press", function()
        ctx.device_has_keys = true
        local fm = ctx.make_instance()
        fm[1] = { fm.file_chooser }
        local home_menu
        local focus_events = {}
        local content_moves = 0
        local content_presses = 0
        ctx.home_show_callback = function(inject)
            local body = {
                dimen = { w = 800, h = 560 },
                inner_dimen = { w = 800, h = 560 },
                resetLayout = function() end,
            }
            local first_item = {}
            local last_item = {
                handleEvent = function(_self, event)
                    focus_events[#focus_events + 1] = event.name
                    return true
                end,
            }
            home_menu = {
                name = "home",
                dimen = { w = 800, h = 600 },
                inner_dimen = { w = 800, h = 600 },
                updateItems = function() end,
                selected = { x = 1, y = 1 },
                layout = { { first_item }, { last_item } },
                onFocusMove = function(self, args)
                    content_moves = content_moves + 1
                    self.selected.y = self.selected.y + (args[2] or 0)
                    return true
                end,
                onPress = function()
                    content_presses = content_presses + 1
                    return true
                end,
                [1] = body,
            }
            inject(home_menu, "home")
        end
        assert.is_true(ctx.State.navbar_open_tab("books"))
        assert.is_true(ctx.State.navbar_open_tab("home"))
        ctx.calls = {}

        assert.is_true(home_menu:onZenNavbarFocusDown())
        assert.are.equal(1, content_moves)
        assert.is_true(home_menu:onFocusMove({ 0, 1 }))
        assert.are.same({ "Unfocus" }, focus_events)
        assert.is_true(home_menu:onFocusMove({ 0, -1 }))
        assert.are.same({ "Unfocus", "Focus" }, focus_events)
        assert.is_true(home_menu:onZenNavbarConfirm())
        assert.are.equal(1, content_presses)
        assert.is_true(home_menu:onFocusMove({ 0, 1 }))
        assert.is_true(home_menu:onFocusMove({ 1, 0 }))
        assert.is_true(home_menu:onPress())

        assert.are.same({ "books:/library" }, ctx.calls)
    end)

    it("opens the top menu from the physical Menu key on standalone pages", function()
        ctx.device_has_keys = true
        local fm = ctx.make_instance()
        fm[1] = { fm.file_chooser }
        fm.menu = {
            onShowMenu = function()
                ctx.calls[#ctx.calls + 1] = "top_menu"
                return true
            end,
        }
        local home_menu
        ctx.home_show_callback = function(inject)
            home_menu = {
                name = "home",
                dimen = { w = 800, h = 600 },
                inner_dimen = { w = 800, h = 600 },
                updateItems = function() end,
                [1] = {
                    dimen = { w = 800, h = 560 },
                    inner_dimen = { w = 800, h = 560 },
                    resetLayout = function() end,
                },
            }
            inject(home_menu, "home")
        end
        assert.is_true(ctx.State.navbar_open_tab("home"))
        ctx.calls = {}

        assert.is_true(home_menu:onKeyPress({
            match = function(_self, sequence) return sequence[1] == "Menu" end,
        }))

        assert.are.same({ "top_menu" }, ctx.calls)
    end)

    it("restores the standalone frame fill after disabling wallpaper", function()
        local fm = ctx.make_instance()
        fm[1] = { fm.file_chooser }
        local home_menu
        ctx.home_show_callback = function(inject)
            home_menu = {
                name = "home",
                dimen = { w = 800, h = 600 },
                inner_dimen = { w = 800, h = 600 },
                updateItems = function() end,
                { dimen = { w = 800, h = 560 } },
            }
            inject(home_menu, "home")
        end
        assert.is_true(ctx.State.navbar_open_tab("home"))
        local frame = home_menu[1]
        local body = frame[1][1]
        local old_navbar = frame[1][2]
        assert.are.equal("white", frame.background)

        frame.background = nil -- Wallpaper painting clears the retained frame's fill.
        _G.ZEN_SPEC_PLUGIN.config.library_background = { enabled = false }
        ctx.UIManager._window_stack = { { widget = fm }, { widget = home_menu } }
        ctx.State.reinject_navbars()

        assert.are.equal(frame, home_menu[1])
        assert.are.equal(body, frame[1][1])
        assert.are_not.equal(old_navbar, frame[1][2])
        assert.are.equal("white", frame.background)
    end)

    it("uses rendered tab centers when tapping a standalone navbar background", function()
        local fm = ctx.make_instance()
        fm[1] = { fm.file_chooser }
        local navbar_config = _G.ZEN_SPEC_PLUGIN.config.navbar
        navbar_config.show_tabs.stats = true
        navbar_config.tab_order = { "home", "books", "authors", "stats", "to_be_read" }

        local stats_page = {
            name = "stats",
            dimen = { w = 800, h = 600 },
            inner_dimen = { w = 800, h = 600 },
            border_size = 0,
            updateItems = function() ctx.calls[#ctx.calls + 1] = "stats_reset" end,
            { dimen = { w = 800, h = 580 } },
        }
        local stats_plugin
        ZenSpec.replace("modules/library/stats", {
            create = function(_create_status_row, _repaint_title_bar, plugin)
                stats_plugin = plugin
                return stats_page, true
            end,
        })

        assert.is_true(ctx.State.navbar_open_tab("stats"))
        assert.are.equal(_G.ZEN_SPEC_PLUGIN, stats_plugin)
        assert.are.equal(1, ctx.page_refreshes)
        local navbar = stats_page[1][1][2]
        ctx.calls = {}

        assert.is_true(navbar:onTapNavBar(nil, { pos = { x = 620, y = 1 } }))
        assert.are.same({ "to_be_read" }, ctx.calls)
        assert.are.equal(2, ctx.page_refreshes)
    end)

    describe("with no visible tabs", function()
        local function set_tabs(enabled)
            local navbar_config = _G.ZEN_SPEC_PLUGIN.config.navbar
            for id in pairs(navbar_config.show_tabs) do navbar_config.show_tabs[id] = false end
            for _i, id in ipairs(enabled) do navbar_config.show_tabs[id] = true end
        end

        local function open_stats(fm)
            local stats_page = {
                name = "stats",
                dimen = { w = 800, h = 600 },
                inner_dimen = { w = 800, h = 600 },
                border_size = 0,
                close_callback = function() ctx.calls[#ctx.calls + 1] = "stats_closed" end,
                updateItems = function() end,
                { dimen = { w = 800, h = 580 } },
            }
            ZenSpec.replace("modules/library/stats", {
                create = function() return stats_page, true end,
            })
            assert.is_true(ctx.State.navbar_open_tab("stats"))
            ctx.UIManager._window_stack = { { widget = fm }, { widget = stats_page } }
            return stats_page
        end

        it("removes the navbar from a standalone view and restores it when a tab returns", function()
            local fm = ctx.make_instance()
            fm[1] = { fm.file_chooser }
            set_tabs({ "authors", "stats" })
            _G.ZEN_SPEC_PLUGIN.config.navbar.tab_order = { "authors", "stats" }
            local stats_page = open_stats(fm)
            assert.is_not_nil(stats_page[1][1][2])
            assert.is_true(stats_page.height < 600)

            set_tabs({})
            ctx.State.reinject_navbars()

            assert.is_nil(stats_page[1][1][2])
            assert.are.equal(0, stats_page._zen_navbar_height)
            assert.are.equal(0, ctx.State.navbar_height)
            assert.are.equal(600, stats_page.height)

            set_tabs({ "authors", "stats" })
            ctx.State.reinject_navbars()

            assert.is_not_nil(stats_page[1][1][2])
            assert.is_true(stats_page._zen_navbar_height > 0)
            assert.is_true(stats_page.height < 600)
        end)

        it("reopens a group view full height when the last tab is hidden", function()
            local fm = ctx.make_instance()
            fm[1] = { fm.file_chooser }
            set_tabs({ "authors", "books" })
            _G.ZEN_SPEC_PLUGIN.config.navbar.tab_order = { "authors", "books" }
            local authors_menu = {
                name = "authors",
                dimen = { w = 800, h = 600 },
                inner_dimen = { w = 800, h = 600 },
                border_size = 0,
                close_callback = function()
                    ctx.calls[#ctx.calls + 1] = "authors_closed"
                    table.remove(ctx.UIManager._window_stack)
                end,
                updateItems = function() end,
                { dimen = { w = 800, h = 580 } },
            }
            ctx.shared.group_view.showAuthorsView = function(inject)
                ctx.calls[#ctx.calls + 1] = "authors"
                inject(authors_menu, "authors")
            end
            assert.is_true(ctx.State.navbar_open_tab("authors"))
            ctx.UIManager._window_stack = { { widget = fm }, { widget = authors_menu } }
            ctx.calls = {}

            set_tabs({})
            ctx.State.reinject_navbars()

            assert.are.same({ "authors_closed", "authors" }, ctx.calls)
            assert.are.equal(0, ctx.State.navbar_height)
        end)

        it("refreshes the parent view a reopened detail view exposes", function()
            local fm = ctx.make_instance()
            fm[1] = { fm.file_chooser }
            set_tabs({ "authors", "books" })
            _G.ZEN_SPEC_PLUGIN.config.navbar.tab_order = { "authors", "books" }
            local function make_view(name)
                local view = {
                    name = name,
                    dimen = { w = 800, h = 600 },
                    inner_dimen = { w = 800, h = 600 },
                    border_size = 0,
                    updateItems = function() end,
                    { dimen = { w = 800, h = 580 } },
                }
                view.close_callback = function()
                    ctx.calls[#ctx.calls + 1] = name .. "_closed"
                    for i = #ctx.UIManager._window_stack, 1, -1 do
                        if ctx.UIManager._window_stack[i].widget == view then table.remove(ctx.UIManager._window_stack, i) end
                    end
                end
                return view
            end
            local parent, detail = make_view("authors"), make_view("authors_detail")
            local inject
            ctx.shared.group_view.showAuthorsView = function(fn)
                inject = fn
                ctx.calls[#ctx.calls + 1] = "authors"
                fn(parent, "authors")
            end
            assert.is_true(ctx.State.navbar_open_tab("authors"))
            inject(detail, "authors")
            ctx.UIManager._window_stack = { { widget = fm }, { widget = parent }, { widget = detail } }
            assert.is_true(parent._zen_navbar_height > 0)
            ctx.calls = {}

            set_tabs({})
            ctx.State.reinject_navbars()

            assert.are.same({ "authors_detail_closed", "authors_closed", "authors" }, ctx.calls)
            assert.are.equal(0, ctx.State.navbar_height)
        end)

        it("reopens Home full height when the last tab is hidden", function()
            local fm = ctx.make_instance()
            fm[1] = { fm.file_chooser }
            set_tabs({ "home", "books" })
            _G.ZEN_SPEC_PLUGIN.config.navbar.tab_order = { "home", "books" }
            local home_menu
            ctx.home_show_callback = function(inject)
                home_menu = {
                    name = "home",
                    dimen = { w = 800, h = 600 },
                    inner_dimen = { w = 800, h = 600 },
                    { dimen = { w = 800, h = 560 }, resetLayout = function() end },
                }
                inject(home_menu, "home")
            end
            assert.is_true(ctx.State.navbar_open_tab("home"))
            ctx.UIManager._window_stack = { { widget = fm }, { widget = home_menu } }
            ctx.calls = {}

            set_tabs({})
            ctx.State.reinject_navbars()

            assert.are.same({ "home" }, ctx.calls)
            assert.are.equal(0, ctx.State.navbar_height)
            assert.are.equal(0, home_menu._zen_navbar_height)
        end)

        it("gives a view opened without tabs a standalone navbar once a tab is enabled", function()
            local fm = ctx.make_instance()
            fm[1] = { fm.file_chooser }
            set_tabs({})
            _G.ZEN_SPEC_PLUGIN.config.navbar.tab_order = { "authors", "books" }
            local stats_page = open_stats(fm)

            assert.is_nil(stats_page[1][1][2])
            assert.are.equal(0, stats_page._zen_navbar_height)
            assert.are.equal(0, ctx.State.navbar_height)
            assert.is_function(stats_page._zen_reinject_navbar)

            set_tabs({ "authors", "books" })
            ctx.State.reinject_navbars()
            local navbar = stats_page[1][1][2]
            assert.is_not_nil(navbar)
            ctx.calls = {}

            assert.is_true(navbar:onTapNavBar(nil, { pos = { x = 100, y = 1 } }))
            assert.are.same({ "stats_closed", "authors" }, ctx.calls)
        end)
    end)
end)
