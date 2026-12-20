-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Navbar: what each tab opens, refreshes and keeps active.
describe("file browser navbar navigation", function()
    local ctx = require("fixtures/navbar_navigation")()

    it("dispatches persistent tabs to their intended library views and tracks active state", function()
        ctx.make_instance()
        for _i, id in ipairs({ "home", "authors", "series", "tags", "to_be_read" }) do
            assert.is_true(ctx.State.navbar_open_tab(id))
            assert.are.equal(id == "to_be_read" and "To Be Read" or id:gsub("^%l", string.upper),
                ctx.State.active_tab_label)
        end
        assert.are.same({ "home", "authors", "series", "tags", "to_be_read" }, ctx.calls)
    end)

    it("opens the configured folder and highlights its full subtree only", function()
        local fm = ctx.make_instance()
        ctx.dir_mtimes["/library/Fiction"] = 10
        ctx.calls = {}

        assert.is_true(ctx.State.navbar_open_tab("folder"))
        assert.are.same({ "books:/library/Fiction" }, ctx.calls)
        assert.are.equal("Folder", ctx.State.active_tab_label)

        ctx.FileManager.onPathChanged(fm, "/library/Fiction/Series")
        assert.are.equal("Folder", ctx.State.active_tab_label)

        ctx.FileManager.onPathChanged(fm, "/library/Fictional")
        assert.are.equal("Library", ctx.State.active_tab_label)
    end)

    it("routes archive folder shortcuts through the Archive tab", function()
        ctx.make_instance()
        ctx.calls = {}

        assert.is_true(ctx.State.navbar_open_folder("/archive"))

        assert.are.same({ "books:/archive" }, ctx.calls)
        assert.are.equal("Archive", ctx.State.active_tab_label)
        assert.are.equal("/archive", ctx.FileManager.instance.file_chooser._zen_direct_archive_root)
    end)

    it("rescans a retained Archive listing once after an archive change", function()
        local fm = ctx.make_instance()
        local fc = fm.file_chooser
        fc.path = "/archive"
        fc.refreshPath = function() ctx.calls[#ctx.calls + 1] = "refresh_archive" end
        fc.onGotoPage = function() ctx.calls[#ctx.calls + 1] = "redraw_archive" end
        ctx.State.archive_listing_dirty = true
        ctx.calls = {}

        assert.is_true(ctx.State.navbar_open_tab("archive"))
        assert.is_nil(ctx.State.archive_listing_dirty)
        assert.is_true(ctx.State.navbar_open_tab("archive"))

        assert.are.same({ "refresh_archive", "redraw_archive" }, ctx.calls)
    end)

    it("resumes deferred covers when Archive replaces a visible Home startup", function()
        local fm = ctx.make_instance()
        local fc = fm.file_chooser
        fm._zen_hidden_home_startup = true
        fc._zen_hidden_home_startup = true
        local suspended_cover_jobs = 0
        local cover_resume_calls = 0
        fc._zen_resume_visible_cover_work = function()
            cover_resume_calls = cover_resume_calls + 1
            assert.are.equal(2, suspended_cover_jobs)
            suspended_cover_jobs = 0
            return true
        end
        fc._zen_cancel_hidden_folder_prewarm = function(_self, _reason, mode)
            if mode == "discard" then suspended_cover_jobs = 0 end
        end
        fc.changeToPath = function(_, path)
            ctx.calls[#ctx.calls + 1] = "books:" .. path
            suspended_cover_jobs = 2
        end
        ctx.calls = {}

        assert.is_true(ctx.State.navbar_open_tab("archive"))

        assert.are.same({ "books:/archive" }, ctx.calls)
        assert.is_nil(fm._zen_hidden_home_startup)
        assert.is_nil(fc._zen_hidden_home_startup)
        assert.are.equal(1, cover_resume_calls)
    end)

    it("keeps Library active when Folder contains the library root", function()
        local fm = ctx.make_instance()
        _G.ZEN_SPEC_PLUGIN.config.navbar.folder_path = "/"
        ctx.dir_mtimes["/"] = 10
        fm.file_chooser.changeToPath = function(self, path)
            self.path = path
            ctx.FileManager.onPathChanged(fm, path)
        end

        assert.is_true(ctx.State.navbar_open_tab("folder"))
        assert.are.equal("Folder", ctx.State.active_tab_label)
        assert.is_true(ctx.State.navbar_open_tab("books"))
        assert.are.equal("Library", ctx.State.active_tab_label)
    end)

    it("builds the configured folder when the hidden Home listing is still deferred", function()
        local fm = ctx.make_instance()
        local fc = fm.file_chooser
        local rendered_paths = {}
        _G.ZEN_SPEC_PLUGIN.config.navbar.folder_path = "/library"
        fm.invisible = true
        fm._zen_hidden_home_startup = true
        fc.path = "/library"
        fc._zen_hidden_home_startup = true
        fc._zen_needs_full_listing = true
        fc.refreshPath = function(self)
            assert.is_true(fm.invisible)
            ctx.calls[#ctx.calls + 1] = "refresh:" .. self.path
            self.item_table = { { path = "/library/Book.epub" } }
        end
        fc.onGotoPage = function(_, page)
            ctx.calls[#ctx.calls + 1] = "page:" .. page
        end
        ctx.UIManager._window_stack = {
            { widget = fm },
            { widget = ctx.home_widget },
        }
        ctx.UIManager.setDirty = function(_self, widget, mode)
            if widget == nil and mode == "partial" then ctx.page_refreshes = ctx.page_refreshes + 1 end
            if widget == fm and widget.invisible ~= true then
                rendered_paths[#rendered_paths + 1] = fc.path
            end
        end
        ctx.calls = {}

        assert.is_true(ctx.State.navbar_open_tab("folder"))

        assert.are.same({ "refresh:/library" }, ctx.calls)
        assert.is_nil(fm.invisible)
        assert.is_nil(fm._zen_hidden_home_startup)
        assert.is_nil(fc._zen_hidden_home_startup)
        assert.is_nil(fc._zen_needs_full_listing)
        assert.are.equal("Folder", ctx.State.active_tab_label)
        assert.are.same({ "/library" }, rendered_paths)
        assert.are.equal(1, ctx.page_refreshes)
    end)

    it("keeps Folder active when FileChooser canonicalizes its configured path", function()
        local fm = ctx.make_instance()
        _G.ZEN_SPEC_PLUGIN.config.navbar.folder_path = "/alias/Fiction/"
        ctx.real_paths["/alias/Fiction/"] = "/library/Fiction"
        ctx.real_paths["/alias/Fiction"] = "/library/Fiction"
        ctx.dir_mtimes["/library/Fiction"] = 10
        ctx.calls = {}

        assert.is_true(ctx.State.navbar_open_tab("folder"))
        assert.are.same({ "books:/library/Fiction" }, ctx.calls)

        ctx.FileManager.onPathChanged(fm, "/library/Fiction/Series")
        assert.are.equal("Folder", ctx.State.active_tab_label)
    end)

    it("routes a navbar Open folder action through Folder tab navigation", function()
        local fm = ctx.make_instance()
        local fc = fm.file_chooser
        fm[1] = { fc }
        fm.invisible = true
        fm._zen_hidden_home_startup = true
        fc.path = "/library"
        fc._zen_hidden_home_startup = true
        fc._zen_needs_full_listing = true
        fc.changeToPath = function(self, path)
            ctx.calls[#ctx.calls + 1] = "books:" .. path
            self.path = path
            ctx.FileManager.onPathChanged(fm, path)
        end
        local navbar_config = _G.ZEN_SPEC_PLUGIN.config.navbar
        navbar_config.custom_tabs = {{
            id = "ct_folder",
            type = "action",
            label = "Sci-Fi",
            icon = "tab_folder",
            action = { zen_ui_show_folder = "/library/SciFi" },
        }}
        navbar_config.show_tabs.ct_folder = true
        navbar_config.tab_order = { "home", "ct_folder" }
        ctx.dir_mtimes["/library/SciFi"] = 10
        ctx.State.reinject_fm_navbar()
        ctx.calls = {}

        assert.is_true(ctx.State.navbar_open_tab("ct_folder"))

        assert.are.same({ "books:/library/SciFi" }, ctx.calls)
        assert.are.equal(0, #ctx.dispatcher_executions)
        assert.are.equal("/library/SciFi", fc.path)
        assert.is_nil(fm.invisible)
        assert.is_nil(fm._zen_hidden_home_startup)
        assert.is_nil(fc._zen_hidden_home_startup)
        assert.is_nil(fc._zen_needs_full_listing)
        assert.are.equal("Sci-Fi", ctx.State.active_tab_label)

        ctx.FileManager.onPathChanged(fm, "/library/SciFi/Series")
        assert.are.equal("Sci-Fi", ctx.State.active_tab_label)
    end)

    it("opens independently configured folder tabs and tracks each destination", function()
        local fm = ctx.make_instance()
        local fc = fm.file_chooser
        fm[1] = { fc }
        fc.changeToPath = function(self, path)
            ctx.calls[#ctx.calls + 1] = "books:" .. path
            self.path = path
            ctx.FileManager.onPathChanged(fm, path)
        end
        local navbar_config = _G.ZEN_SPEC_PLUGIN.config.navbar
        navbar_config.custom_tabs = {
            { id = "ct_fiction", type = "folder", folder = "/library/Fiction",
                label = "Fiction", icon = "tab_folder" },
            { id = "ct_nonfiction", type = "folder", folder = "/library/Nonfiction",
                label = "Nonfiction", icon = "tab_folder" },
        }
        navbar_config.show_tabs.ct_fiction = true
        navbar_config.show_tabs.ct_nonfiction = true
        navbar_config.tab_order = { "home", "ct_fiction", "ct_nonfiction" }
        ctx.dir_mtimes["/library/Fiction"] = 10
        ctx.dir_mtimes["/library/Nonfiction"] = 10
        ctx.State.reinject_fm_navbar()
        ctx.calls = {}

        assert.is_true(ctx.State.navbar_open_tab("ct_fiction"))
        assert.is_true(ctx.State.navbar_open_tab("ct_nonfiction"))

        assert.are.same({
            "books:/library/Fiction",
            "books:/library/Nonfiction",
        }, ctx.calls)
        assert.are.equal("Nonfiction", ctx.State.active_tab_label)
        ctx.FileManager.onPathChanged(fm, "/library/Nonfiction/History")
        assert.are.equal("Nonfiction", ctx.State.active_tab_label)
    end)

    it("opens a specific tag for non-navbar destination buttons", function()
        ctx.make_instance()
        ctx.calls = {}

        assert.is_true(ctx.State.navbar_open_tag("Science"))

        assert.are.same({ "tag:Science:tags" }, ctx.calls)
        assert.are.equal("Tags", ctx.State.active_tab_label)
    end)

    it("reveals a deferred FileManager for tabs configured as folder destinations", function()
        local fm = ctx.make_instance()
        local fc = fm.file_chooser
        _G.ZEN_SPEC_PLUGIN.config.navbar.folder_path = "/library"
        _G.ZEN_SPEC_PLUGIN.config.navbar.manga_action = "folder"
        _G.ZEN_SPEC_PLUGIN.config.navbar.manga_folder = "/library/Manga"
        ctx.dir_mtimes["/library/Manga"] = 10
        fm.invisible = true
        fm._zen_hidden_home_startup = true
        fc._zen_hidden_home_startup = true
        fc._zen_needs_full_listing = true
        fc.changeToPath = function(self, path)
            ctx.calls[#ctx.calls + 1] = "books:" .. path
            self.path = path
            ctx.FileManager.onPathChanged(fm, path)
        end
        ctx.UIManager._window_stack = {
            { widget = fm },
            { widget = ctx.home_widget },
        }
        ctx.calls = {}

        assert.is_true(ctx.State.navbar_open_tab("manga"))

        assert.are.same({ "books:/library/Manga" }, ctx.calls)
        assert.is_nil(fm.invisible)
        assert.is_nil(fm._zen_hidden_home_startup)
        assert.is_nil(fc._zen_hidden_home_startup)
        assert.is_nil(fc._zen_needs_full_listing)
        assert.are.equal("Manga", ctx.State.active_tab_label)
        assert.are.equal(1, ctx.page_refreshes)
    end)

    it("handles a cold Folder tap from the live Home navbar", function()
        local fm = ctx.make_instance()
        local fc = fm.file_chooser
        local wrapper = {
            invisible = true,
            _zen_hidden_home_startup = true,
        }
        local rendered_paths = {}
        fm.show_parent = wrapper
        fm[1] = { fc }
        fc.show_parent = wrapper
        fm.invisible = true
        fm._zen_hidden_home_startup = true
        fc.path = "/library"
        fc._zen_hidden_home_startup = true
        fc._zen_needs_full_listing = true
        fc.refreshPath = function(self)
            ctx.calls[#ctx.calls + 1] = "refresh:" .. self.path
            self.item_table = { { path = "/library/Book.epub" } }
        end
        fc.changeToPath = function(self, path)
            ctx.calls[#ctx.calls + 1] = "books:" .. path
            self.path = path
            ctx.FileManager.onPathChanged(fm, path)
        end
        fc.onGotoPage = function(_, page)
            ctx.calls[#ctx.calls + 1] = "page:" .. page
        end
        fc._zen_discard_prepared_item_table = function()
            ctx.calls[#ctx.calls + 1] = "discard_prepared"
        end
        ctx.dir_mtimes["/library/Fiction"] = 10
        local navbar_config = _G.ZEN_SPEC_PLUGIN.config.navbar
        navbar_config.tab_order = { "home", "folder" }
        ctx.UIManager.setDirty = function(_self, widget, mode)
            if widget == nil and mode == "partial" then ctx.page_refreshes = ctx.page_refreshes + 1 end
            if (widget == fm or widget == wrapper) and widget.invisible ~= true then
                rendered_paths[#rendered_paths + 1] = fc.path
            end
        end

        local home_menu
        ctx.home_show_callback = function(inject)
            home_menu = {
                name = "home",
                dimen = { w = 800, h = 600 },
                inner_dimen = { w = 800, h = 600 },
                close_callback = function() ctx.calls[#ctx.calls + 1] = "home_close" end,
                [1] = {
                    dimen = { w = 800, h = 560 },
                    inner_dimen = { w = 800, h = 560 },
                    resetLayout = function() end,
                },
            }
            inject(home_menu, "home")
        end

        assert.is_true(ctx.State.navbar_open_tab("home"))
        local navbar = home_menu[1][1][2]
        ctx.calls = {}

        assert.is_true(navbar:onTapNavBar(nil, { pos = { x = 600, y = 1 } }))

        assert.are.same({
            "home_close",
            "discard_prepared",
            "books:/library/Fiction",
            "discard_prepared",
        }, ctx.calls)
        assert.are.equal("/library/Fiction", fc.path)
        assert.is_nil(fm.invisible)
        assert.is_nil(fm._zen_hidden_home_startup)
        assert.is_nil(fc._zen_hidden_home_startup)
        assert.is_nil(wrapper.invisible)
        assert.is_nil(wrapper._zen_hidden_home_startup)
        assert.are.equal("Folder", ctx.State.active_tab_label)
        assert.are.same({ "/library/Fiction" }, rendered_paths)
        assert.are.equal(2, ctx.page_refreshes)

        local filemanager_navbar = fm[1][1][2]
        ctx.calls = {}
        assert.is_true(filemanager_navbar:onTapNavBar(nil, { pos = { x = 600, y = 1 } }))
        assert.are.same({ "page:1", "discard_prepared" }, ctx.calls)
        assert.are.equal("Folder", ctx.State.active_tab_label)
    end)

    it("falls back to a usable Library when a configured folder is missing", function()
        local fm = ctx.make_instance()
        local fc = fm.file_chooser
        _G.ZEN_SPEC_PLUGIN.config.navbar.manga_action = "folder"
        _G.ZEN_SPEC_PLUGIN.config.navbar.manga_folder = "/library/Missing"
        fm.invisible = true
        fm._zen_hidden_home_startup = true
        fc._zen_hidden_home_startup = true
        fc._zen_needs_full_listing = true
        ctx.calls = {}

        assert.is_true(ctx.State.navbar_open_tab("manga"))

        assert.are.same({ "books:/library" }, ctx.calls)
        assert.is_nil(fm.invisible)
        assert.is_nil(fm._zen_hidden_home_startup)
        assert.is_nil(fc._zen_hidden_home_startup)
        assert.is_nil(fc._zen_needs_full_listing)
        assert.are.equal("Library", ctx.State.active_tab_label)
        assert.are.equal(1, ctx.page_refreshes)
    end)

    it("does not reopen the navbar page already on top", function()
        ctx.make_instance()
        ctx.UIManager._window_stack = {
            { widget = { _zen_navbar_tab_id = "authors" } },
        }

        assert.is_true(ctx.State.navbar_open_tab("authors"))
        assert.are.same({}, ctx.calls)
        assert.are.equal(0, ctx.page_refreshes)
    end)

    it("refreshes the active Library without dropping its cache when its icon is tapped", function()
        local fm = ctx.make_instance()
        local fc = fm.file_chooser
        fc.path = "/library"
        fc._zen_invalidate_item_table_path = function(_self, path)
            ctx.calls[#ctx.calls + 1] = "invalidate:" .. path
        end
        fc.refreshPath = function() ctx.calls[#ctx.calls + 1] = "refresh" end
        ctx.UIManager._window_stack = { { widget = fm } }

        assert.is_true(ctx.State.navbar_open_tab("books"))

        assert.are.same({ "refresh" }, ctx.calls)
        assert.are.equal(1, ctx.page_refreshes)
    end)

    it("keeps the Library listing cache when switching from another tab", function()
        local fm = ctx.make_instance()
        local fc = fm.file_chooser
        fc.path = "/library"
        fc._zen_invalidate_item_table_path = function(_self, path)
            ctx.calls[#ctx.calls + 1] = "invalidate:" .. path
        end
        fc.refreshPath = function() ctx.calls[#ctx.calls + 1] = "refresh" end
        package.loaded["common/core/utils"].closeWidgetsAbove = function(anchor)
            while ctx.UIManager._window_stack[#ctx.UIManager._window_stack].widget ~= anchor do
                table.remove(ctx.UIManager._window_stack)
            end
        end
        ctx.UIManager._window_stack = {
            { widget = fm }, { widget = { _zen_navbar_tab_id = "authors" } },
        }
        fc._zen_folder_aggregate_cache = { values = {}, order = {} }

        assert.is_true(ctx.State.navbar_open_tab("books"))

        assert.are.same({ "refresh" }, ctx.calls)
        assert.is_nil(fc._zen_folder_aggregate_cache)
    end)

    it("refreshes every navbar page switch, including Authors to Library and Home", function()
        local fm = ctx.make_instance()
        ctx.UIManager._window_stack = { { widget = fm } }
        ctx.home_widget._zen_navbar_tab_id = "home"
        ctx.shared.home.isActiveOnTop = function()
            local top = ctx.UIManager._window_stack[#ctx.UIManager._window_stack]
            return top and top.widget == ctx.home_widget
        end
        ctx.shared.home.showHomeView = function()
            ctx.UIManager._window_stack = { { widget = fm }, { widget = ctx.home_widget } }
        end
        ctx.shared.group_view.showAuthorsView = function()
            ctx.UIManager._window_stack = {
                { widget = fm }, { widget = { _zen_navbar_tab_id = "authors" } },
            }
        end
        package.loaded["common/core/utils"].closeWidgetsAbove = function(anchor)
            while ctx.UIManager._window_stack[#ctx.UIManager._window_stack].widget ~= anchor do
                table.remove(ctx.UIManager._window_stack)
            end
        end
        local refreshes = 0
        ctx.UIManager.setDirty = function(_self, widget, mode, region)
            if mode == "partial" then
                assert.is_nil(widget)
                assert.is_nil(region)
                refreshes = refreshes + 1
            end
            assert.are_not.equal("flashui", mode)
        end

        local tabs = {
            "authors", "books", "authors", "home", "books", "series",
            "archive", "tags", "to_be_read", "history", "favorites", "collections",
        }
        for index, id in ipairs(tabs) do
            assert.is_true(ctx.State.navbar_open_tab(id))
            assert.are.equal(index, refreshes)
        end
        assert.is_true(ctx.State.navbar_open_tab("menu"))
        assert.are.equal(#tabs, refreshes)
        assert.is_true(ctx.State.navbar_open_tab("home"))
        assert.are.equal(#tabs + 1, refreshes)
        assert.is_true(ctx.State.navbar_open_tab("home"))
        assert.are.equal(#tabs + 1, refreshes)
    end)

    it("refreshes Authors to retained Home through touch and keyboard navigation", function()
        ctx.device_has_keys = true
        _G.ZEN_SPEC_PLUGIN.config.navbar.tab_order = { "home", "authors" }
        local fm = ctx.make_instance()
        ctx.home_widget._zen_navbar_tab_id = "home"
        ctx.UIManager._window_stack = { { widget = fm }, { widget = ctx.home_widget } }
        ctx.shared.home.isActiveOnTop = function()
            return ctx.UIManager._window_stack[#ctx.UIManager._window_stack].widget == ctx.home_widget
        end
        local authors_menu
        ctx.shared.group_view.showAuthorsView = function(inject)
            authors_menu = {
                name = "authors",
                dimen = { w = 800, h = 600 },
                inner_dimen = { w = 800, h = 600 },
                close_callback = function()
                    assert.are.equal(authors_menu, table.remove(ctx.UIManager._window_stack).widget)
                end,
                [1] = {
                    dimen = { w = 800, h = 560 },
                    inner_dimen = { w = 800, h = 560 },
                    resetLayout = function() end,
                },
            }
            table.insert(ctx.UIManager._window_stack, { widget = authors_menu })
            inject(authors_menu, "authors")
        end
        local refreshes = 0
        ctx.UIManager.setDirty = function(_self, widget, mode)
            if mode == "partial" then
                assert.is_nil(widget)
                refreshes = refreshes + 1
            end
        end
        local activations = {
            function()
                local navbar = authors_menu[1][1][2]
                navbar.getTappedTabId = function() return "home" end
                assert.is_true(navbar:onTapNavBar(nil, { pos = { x = 200, y = 1 } }))
            end,
            function()
                assert.is_true(authors_menu:onZenNavbarFocusDown())
                assert.is_true(authors_menu:onZenNavbarFocusLeft())
                assert.is_true(authors_menu:onZenNavbarConfirm())
            end,
        }
        for _i, activate in ipairs(activations) do
            assert.is_true(ctx.State.navbar_open_tab("authors"))
            refreshes, ctx.page_refreshes = 0, 0
            activate()
            assert.are.equal(ctx.home_widget, ctx.UIManager._window_stack[#ctx.UIManager._window_stack].widget)
            assert.are.equal(1, refreshes)
            assert.is_true(ctx.State.navbar_open_tab("home"))
            assert.are.equal(1, refreshes)
        end
    end)

    it("opens a custom tag tab directly in that tag's detail view", function()
        local navbar = _G.ZEN_SPEC_PLUGIN.config.navbar
        navbar.custom_tabs = {
            { id = "ct_tag", type = "tag", tag = "Science", label = "Science" },
        }
        navbar.show_tabs.ct_tag = true
        table.insert(navbar.tab_order, "ct_tag")
        local fm = ctx.make_instance()
        fm[1] = { fm.file_chooser }
        ctx.State.reinject_fm_navbar()
        ctx.calls = {}

        assert.is_true(ctx.State.navbar_open_tab("ct_tag"))
        assert.are.same({ "tag:Science:ct_tag" }, ctx.calls)
        assert.are.equal("Science", ctx.State.active_tab_label)
    end)

    it("opens a custom status tab directly in that status view", function()
        local navbar = _G.ZEN_SPEC_PLUGIN.config.navbar
        navbar.custom_tabs = {
            { id = "ct_finished", type = "status", status = "complete",
                label = "Finished" },
        }
        navbar.show_tabs.ct_finished = true
        table.insert(navbar.tab_order, "ct_finished")
        local fm = ctx.make_instance()
        fm[1] = { fm.file_chooser }
        local status_menu = {
            name = "status_detail",
            page = 3,
            dimen = { w = 800, h = 600 },
            inner_dimen = { w = 800, h = 600 },
            border_size = 0,
            close_callback = function() ctx.calls[#ctx.calls + 1] = "status_closed" end,
            updateItems = function() ctx.calls[#ctx.calls + 1] = "status_reset" end,
            [1] = {
                dimen = { w = 800, h = 560 },
                inner_dimen = { w = 800, h = 560 },
                resetLayout = function() end,
            },
        }
        ctx.shared.group_view.showStatusView = function(status, label, inject, tab_id)
            ctx.calls[#ctx.calls + 1] = table.concat({
                "status", status, label, tab_id,
            }, ":")
            inject(status_menu, tab_id)
        end
        ctx.State.reinject_fm_navbar()
        ctx.page_refreshes = 0
        ctx.calls = {}

        assert.is_true(ctx.State.navbar_open_tab("ct_finished"))
        assert.same({ "status:complete:Finished:ct_finished" }, ctx.calls)
        assert.are.equal("Finished", ctx.State.active_tab_label)
        assert.are.equal(1, ctx.page_refreshes)

        local status_navbar = status_menu[1][1][2]
        status_navbar.getTappedTabId = function() return "ct_finished" end
        ctx.calls = {}
        assert.is_true(status_navbar:onTapNavBar(nil, { pos = { x = 400, y = 1 } }))
        assert.are.equal(1, status_menu.page)
        assert.are.same({ "status_reset" }, ctx.calls)
        assert.are.equal(2, ctx.page_refreshes)
        assert.is_true(status_navbar:onTapNavBar(nil, { pos = { x = 400, y = 1 } }))
        assert.are.equal(2, ctx.page_refreshes)
    end)

    it("launches available native menu tabs and retains unavailable ones", function()
        local navbar = _G.ZEN_SPEC_PLUGIN.config.navbar
        navbar.custom_tabs = {
            {
                id = "ct_network",
                type = "koreader_menu",
                label = "Network",
                koreader_menu = { id = "network", title = "Network" },
            },
        }
        navbar.show_tabs.ct_network = true
        table.insert(navbar.tab_order, "ct_network")
        local fm = ctx.make_instance()
        fm[1] = { fm.file_chooser }
        ctx.State.reinject_fm_navbar()

        assert.is_true(ctx.State.navbar_open_tab("ct_network"))
        assert.are.same({ "network:filemanager" }, ctx.native_launches)

        ctx.native_available = false
        ctx.State.reinject_fm_navbar()
        assert.is_true(ctx.State.navbar_open_tab("ct_network"))
        assert.are.same({ "network:filemanager" }, ctx.native_launches)
    end)

    it("does not repaint the covered file manager for overlay tabs", function()
        local fm = ctx.make_instance()
        local dirty = {}
        ctx.UIManager.setDirty = function(_self, widget, mode)
            dirty[#dirty + 1] = { widget = widget, mode = mode }
        end

        assert.is_true(ctx.State.navbar_open_tab("authors"))
        for _i, entry in ipairs(dirty) do
            assert.are_not.equal(fm, entry.widget)
        end

        assert.is_true(ctx.State.navbar_open_tab("books"))
        local file_manager_dirty
        for _i, entry in ipairs(dirty) do
            if entry.widget == fm then file_manager_dirty = entry end
        end
        assert.are.equal(fm, file_manager_dirty.widget)
        assert.are.equal("ui", file_manager_dirty.mode)
    end)

    it("prewarms enabled group tabs after Home becomes visible", function()
        local scheduled = {}
        local warmed = {}
        ctx.UIManager.scheduleIn = function(_self, delay, callback)
            scheduled[#scheduled + 1] = { delay = delay, callback = callback }
        end
        ZenSpec.replace("bookinfomanager", {
            isExtractingInBackground = function() return false end,
        })
        ZenSpec.replace("common/data/db_bookinfo", {
            getGroupedByAuthor = function() warmed[#warmed + 1] = "authors" end,
            getGroupedBySeries = function() warmed[#warmed + 1] = "series" end,
            getGroupedByTags = function() warmed[#warmed + 1] = "tags" end,
        })

        assert.is_true(ctx.State.navbar_open_tab("home"))
        assert.are.equal(0.75, scheduled[1].delay)
        while #scheduled > 0 do
            table.remove(scheduled, 1).callback()
        end

        assert.are.same({ "authors", "series", "tags" }, warmed)
    end)

    it("does not prewarm group tabs on constrained devices", function()
        local scheduled = {}
        ctx.allow_group_prewarm = false
        ctx.UIManager.scheduleIn = function(_self, delay, callback)
            scheduled[#scheduled + 1] = { delay = delay, callback = callback }
        end

        assert.is_true(ctx.State.navbar_open_tab("home"))
        assert.are.same({}, scheduled)
    end)

    it("keeps navigation working when optional library providers fail", function()
        ctx.State.rakuyomi = { openLibraryView = function() error("manga plugin did not load") end }
        ZenSpec.replace("modules/library/integrations/kindle_library", { isAvailable = function()
            error("kindle plugin did not load")
        end })
        local navbar_config = _G.ZEN_SPEC_PLUGIN.config.navbar
        navbar_config.show_tabs.kindle = true
        navbar_config.show_tabs.manga = true
        navbar_config.tab_order = { "kindle", "manga", "books" }
        ctx.make_instance()

        ctx.State.navbar_open_tab("kindle")
        ctx.State.navbar_open_tab("manga")
        assert.is_true(ctx.State.navbar_open_tab("books"))
    end)

    it("opens Kindle as a standalone tab and resets it to page one", function()
        local navbar_config = _G.ZEN_SPEC_PLUGIN.config.navbar
        navbar_config.show_tabs.kindle = true
        navbar_config.tab_order = { "kindle" }

        ctx.make_instance()
        assert.is_true(ctx.State.navbar_open_tab("kindle"))
        assert.are.same({ { kindle_library = true } }, ctx.dispatcher_executions)

        local updates = 0
        local menu = {
            name = "kindle_library",
            page = 3,
            dimen = { w = 800, h = 600 },
            inner_dimen = { w = 800, h = 600 },
            updateItems = function() updates = updates + 1 end,
            { dimen = { w = 800, h = 580 } },
        }
        require("ui/widget/menu").init(menu)
        local navbar = menu[1][1][2]

        assert.is_true(menu._zen_standalone_navbar_injected)
        assert.is_true(navbar:onTapNavBar(nil, { pos = { x = 400, y = 1 } }))
        assert.are.equal(1, menu.page)
        assert.are.equal(1, updates)
    end)

    it("dispatches books and stock file-browser tabs to their intended actions", function()
        ctx.make_instance()
        for _i, id in ipairs({
            "books", "archive", "history", "favorites", "collections", "search",
            "page_left", "page_right", "menu",
        }) do
            assert.is_true(ctx.State.navbar_open_tab(id))
        end
        assert.are.same({
            "books:/library", "books:/archive", "history", "favorites", "collections", "search",
            "previous", "next", "menu",
        }, ctx.calls)
        assert.are.equal("Collections", ctx.State.active_tab_label)
    end)

    it("closes History above FileManager before exiting", function()
        local fm = ctx.make_instance()
        local history = { name = "history" }
        ctx.UIManager._window_stack = { { widget = fm }, { widget = history } }
        package.loaded["common/core/utils"].closeWidgetsAbove = function(anchor)
            assert.are.equal(fm, anchor)
            ctx.calls[#ctx.calls + 1] = "close_history"
        end
        ctx.calls = {}

        ctx.FileManager.onClose(fm)

        assert.are.same({ "close_history", "close_filemanager" }, ctx.calls)
    end)

    it("keeps the screensaver above FileManager while powering off", function()
        local fm = ctx.make_instance()
        ctx.UIManager._window_stack = { { widget = fm }, { widget = { name = "screensaver" } } }
        package.loaded["common/core/utils"].closeWidgetsAbove = function()
            ctx.calls[#ctx.calls + 1] = "close_screensaver"
        end
        ctx.calls = {}
        ctx.UIManager._entered_poweroff_stage = true

        ctx.FileManager.onClose(fm)
        ctx.UIManager._entered_poweroff_stage = nil

        assert.are.same({ "close_filemanager" }, ctx.calls)
    end)

    it("executes configured gestures on History, Favorites, and Collections", function()
        local original_guard = ctx.State.broadcast_guard_patched
        ZenSpec.replace("ui/widget/titlebar", {})
        local StandalonePage = dofile(ZenSpec.root .. "/modules/library/pages/standalone_page.lua")
        ctx.State.broadcast_guard_patched = original_guard
        local dispatch = require("modules/library/pages/standalone_page")
        dispatch.enable_gesture_manager_dispatch = StandalonePage.enable_gesture_manager_dispatch
        dispatch.enable_filemanager_dispatch = StandalonePage.enable_filemanager_dispatch

        local FileManagerHistory = require("apps/filemanager/filemanagerhistory")
        local FileManagerCollection = require("apps/filemanager/filemanagercollection")
        for _i, navbar_enabled in ipairs({ true, false }) do
            _G.ZEN_SPEC_PLUGIN.config.features.navbar = navbar_enabled
            for _j, view in ipairs({ "history", "favorites", "collections", "collection_detail" }) do
                local fm = ctx.make_instance()
                local action_calls, page_calls = 0, 0
                local menu = {
                    name = view == "history" and "history" or "collections",
                    dimen = { w = 800, h = 600 },
                    inner_dimen = { w = 800, h = 600 },
                    updateItems = function() end,
                    handleEvent = function(_self, event)
                        if event.handler == "onGesture" then
                            page_calls = page_calls + 1
                            return true
                        end
                        return false
                    end,
                    { dimen = { w = 800, h = 560 } },
                }
                fm.handleEvent = function(_self, event)
                    assert.are.equal("onToggleZenMode", event.handler)
                    action_calls = action_calls + 1
                    return true
                end
                ctx.UIManager._window_stack = { { widget = fm }, { widget = menu } }
                ctx.UIManager.sendEvent = function(self, event)
                    return self._window_stack[#self._window_stack].widget:handleEvent(event)
                end
                fm._ordered_touch_zones = { {
                    def = { id = "multiswipe" },
                    gs_range = { match = function(_self, ges) return ges.ges == "multiswipe" end },
                    handler = function()
                        ctx.UIManager:sendEvent({ handler = "onToggleZenMode" })
                        return true
                    end,
                } }

                if view == "history" then
                    fm.history.booklist_menu = menu
                    FileManagerHistory.onShowHist(fm.history)
                elseif view == "collections" then
                    fm.collections.coll_list = menu
                    FileManagerCollection.onShowCollList(fm.collections)
                else
                    fm.collections.booklist_menu = menu
                    fm.collections.coll_list = view == "collection_detail" and {} or nil
                    FileManagerCollection.onShowColl(fm.collections, view == "collection_detail" and "Reading" or nil)
                end

                assert.is_true(menu:handleEvent({
                    handler = "onGesture", args = { { ges = "multiswipe", pos = { y = 200 } } },
                }))
                assert.are.equal(1, action_calls, view)
                assert.are.equal(0, page_calls, view)
                assert.is_true(menu:handleEvent({
                    handler = "onGesture", args = { { ges = "swipe", direction = "west", pos = { y = 200 } } },
                }))
                assert.are.equal(1, action_calls, view)
                assert.are.equal(1, page_calls, view)
            end
        end
    end)

    it("returns an open collection to the collections root on an active-tab tap", function()
        local fm = ctx.make_instance()
        local restored_item = { _underline_container = { color = "black" } }
        local collection_root = { layout = { { restored_item } } }
        ctx.shared.hideMenuUnderlines = function(menu)
            ctx.calls[#ctx.calls + 1] = "underlines_hidden"
            menu.layout[1][1]._underline_container.color = "white"
        end
        _G.ZEN_SPEC_PLUGIN.config.features.browser_hide_underline = true
        local detail = {
            name = "collections",
            page = 2,
            dimen = { w = 800, h = 600 },
            inner_dimen = { w = 800, h = 600 },
            onReturn = function()
                ctx.calls[#ctx.calls + 1] = "collection_root"
                fm.collections.coll_list = collection_root
            end,
            close_callback = function() ctx.calls[#ctx.calls + 1] = "collections_closed" end,
            updateItems = function() ctx.calls[#ctx.calls + 1] = "detail_reset" end,
            [1] = {
                dimen = { w = 800, h = 560 },
                inner_dimen = { w = 800, h = 560 },
                resetLayout = function() end,
            },
        }
        detail._manager = fm.collections
        fm.collections.coll_list = {}
        fm.collections.booklist_menu = detail

        local FileManagerCollection = require("apps/filemanager/filemanagercollection")
        FileManagerCollection.onShowColl(fm.collections, "Reading")
        local navbar = detail[1][1][2]
        navbar.getTappedTabId = function() return "collections" end
        ctx.calls = {}

        assert.is_true(navbar:onTapNavBar(nil, { pos = { x = 400, y = 1 } }))
        assert.are.same({ "collection_root", "underlines_hidden" }, ctx.calls)
        assert.are.equal("white", restored_item._underline_container.color)
        assert.are.equal(2, detail.page)
    end)

    it("refreshes when revealing the current Library page", function()
        local fm = ctx.make_instance()
        fm.file_chooser.path = "/library"
        fm.file_chooser.refreshPath = function() ctx.calls[#ctx.calls + 1] = "refresh" end
        local next_ticks = {}
        local dirty = {}
        local force_repaints = 0
        ctx.UIManager.nextTick = function(_, callback) next_ticks[#next_ticks + 1] = callback end
        ctx.UIManager.setDirty = function(_self, widget, mode)
            dirty[#dirty + 1] = { widget = widget, mode = mode }
        end
        ctx.UIManager.forceRePaint = function() force_repaints = force_repaints + 1 end
        ctx.calls = {}

        assert.is_true(ctx.State.navbar_open_tab("books"))
        assert.are.same({ "refresh" }, ctx.calls)
        assert.are.equal(1, #next_ticks)
        table.remove(next_ticks, 1)()
        assert.are.same({ mode = "partial" }, dirty[#dirty])
        assert.are.equal(0, force_repaints)
    end)

    it("rejects unknown tab ids without changing the active tab", function()
        ctx.make_instance()
        assert.is_true(ctx.State.navbar_open_tab("authors"))
        assert.is_false(ctx.State.navbar_open_tab("not-a-tab"))
        assert.are.equal("Authors", ctx.State.active_tab_label)
    end)
end)
