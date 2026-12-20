-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Navbar: default tabs, Reader returns and the deferred Home startup.
describe("file browser navbar navigation", function()
    local ctx = require("fixtures/navbar_navigation")()

    it("keeps configured tab order and resolves the first enabled default", function()
        assert.are.equal("home", ctx.State.navbar_resolve_default_tab())
        assert.are.same({
            "home", "books", "archive", "authors", "series", "tags", "to_be_read",
            "history", "favorites", "collections", "search",
            "page_left", "page_right", "menu",
        }, { unpack(_G.ZEN_SPEC_PLUGIN.config.navbar.tab_order, 1, 14) })
        assert.are.equal("Home", ctx.State.active_tab_label)
    end)

    it("keeps the move chooser fullscreen without a navbar", function()
        local Menu = require("ui/widget/menu")
        local chooser = {
            height = 600,
            covers_fullscreen = true,
            is_borderless = true,
            title_bar_fm_style = true,
            select_directory = true,
            select_file = false,
            _zen_renderer = true,
            _zen_no_forced_repaint = true,
        }

        Menu.init(chooser)

        assert.are.equal(600, chooser.height)
        assert.is_nil(chooser._zen_prevent_swipe_close)
        assert.is_nil(chooser.onMultiSwipe)
    end)

    it("keeps the named folder cover picker fullscreen without a navbar", function()
        local Menu = require("ui/widget/menu")
        local picker = {
            name = "folder_cover_picker",
            height = 600,
            covers_fullscreen = true,
            is_borderless = true,
            title_bar_fm_style = true,
            _zen_no_forced_repaint = true,
        }

        Menu.init(picker)

        assert.are.equal(600, picker.height)
        assert.is_nil(picker._zen_prevent_swipe_close)
        assert.is_nil(picker.onMultiSwipe)
    end)

    it("opens a hidden default tab and keeps its top-menu icon", function()
        _G.ZEN_SPEC_PLUGIN.config.navbar.show_tabs.home = false

        assert.are.equal("home", ctx.State.navbar_resolve_default_tab())
        assert.are.equal("home", ctx.State.navbar_default_tab_icon())
        assert.are.equal("home", ctx.State.navbar_open_default_tab())
        assert.are.same({ "home" }, ctx.calls)
    end)

    it("applies updated label and icon to the existing built-in Folder tab", function()
        local navbar = _G.ZEN_SPEC_PLUGIN.config.navbar
        navbar.folder_label = "Novels"
        navbar.folder_icon = "library"
        navbar.default_tab = "folder"
        table.insert(navbar.tab_order, 1, "folder")
        ctx.dir_mtimes["/library/Fiction"] = 1
        local fm = ctx.make_instance()
        fm[1] = { fm.file_chooser }

        ctx.State.reinject_fm_navbar()

        assert.are.equal("library", ctx.State.navbar_default_tab_icon())
        assert.is_true(ctx.State.navbar_open_tab("folder"))
        assert.are.equal("Novels", ctx.State.active_tab_label)
    end)

    it("recognizes an already-active default tab", function()
        local fm = ctx.make_instance()
        ctx.UIManager._window_stack = { { widget = { _zen_navbar_tab_id = "home" } } }
        assert.is_true(ctx.State.navbar_is_default_tab_active())

        _G.ZEN_SPEC_PLUGIN.config.navbar.default_tab = "authors"
        assert.is_false(ctx.State.navbar_is_default_tab_active())
        assert.is_true(ctx.State.navbar_open_tab("authors"))
        ctx.UIManager._window_stack = { { widget = { _zen_navbar_tab_id = "authors" } } }
        assert.is_true(ctx.State.navbar_is_default_tab_active())

        _G.ZEN_SPEC_PLUGIN.config.navbar.default_tab = "books"
        assert.is_false(ctx.State.navbar_is_default_tab_active())
        ctx.FileManager.onPathChanged(fm, "/library/folder")
        ctx.UIManager._window_stack = { { widget = fm } }
        assert.is_true(ctx.State.navbar_is_default_tab_active())

        _G.ZEN_SPEC_PLUGIN.config.navbar.default_tab = "tags"
        assert.is_false(ctx.State.navbar_is_default_tab_active())
        assert.is_true(ctx.State.navbar_open_tab("tags"))
        ctx.UIManager._window_stack = { { widget = { _zen_navbar_tab_id = "tags" } } }
        assert.is_true(ctx.State.navbar_is_default_tab_active())
    end)

    it("reloads and opens a file-manager-backed Library default at the root", function()
        _G.ZEN_SPEC_PLUGIN.config.features.restore_library_view = true
        _G.ZEN_SPEC_PLUGIN.config.navbar.default_tab = "books"
        assert.are.equal("books", ctx.State.navbar_resolve_default_tab())

        local fm = ctx.make_instance()
        ctx.calls = {}
        ctx.FileManager._test_next_instance = fm
        ctx.State.force_default_library_tab = true
        ctx.FileManager.showFiles(ctx.FileManager, "/library/subfolder", "/library/Book.epub")

        assert.are.same({ "base:/library:nil", "covers" }, ctx.calls)
        assert.are.equal("Library", ctx.State.active_tab_label)
        assert.is_nil(fm.file_chooser._zen_needs_cover_refresh)
        assert.is_nil(ctx.State.force_default_library_tab)
    end)

    it("keeps the physical folder and focused book when restoring Reader", function()
        _G.ZEN_SPEC_PLUGIN.config.features.restore_library_view = true
        local fm = ctx.make_instance()
        ctx.FileManager._test_next_instance = fm
        ctx.calls = {}

        ctx.FileManager.showFiles(ctx.FileManager,
            "/library/Fiction", "/library/Fiction/Book.epub")

        assert.are.same({
            "base:/library/Fiction:/library/Fiction/Book.epub",
        }, ctx.calls)
        assert.is_nil(ctx.State.force_default_library_tab)
    end)

    it("skips chapter-list restoration during a RAM chapter handoff", function()
        _G.ZEN_SPEC_PLUGIN.config.rakuyomi = { open_on_manga_exit = true }
        local restored = 0
        ctx.State.rakuyomi = {
            _chapter_handoff_pending = true,
            openChapterListingFromFile = function() restored = restored + 1; return true end,
        }
        ctx.State.library_state = {
            tab = "manga", force_restore = true, rakuyomi_return_file = "/data/rakuyomi/tmpfs/current.cbz",
        }
        local state = ctx.State.library_state
        local fm = ctx.make_instance()
        ctx.FileManager._test_next_instance = fm
        ctx.calls = {}

        ctx.FileManager.showFiles(ctx.FileManager, "/library", nil)

        assert.equals(0, restored)
        assert.same({ "base:/library:nil" }, ctx.calls)
        assert.is_nil(fm.invisible)
        assert.equals(state, ctx.State.library_state)
    end)

    it("follows Zen's exit setting when reopening Rakuyomi is disabled during reading", function()
        local opened_library, opened_chapters = 0, 0
        ctx.State.rakuyomi = {
            openLibraryView = function() opened_library = opened_library + 1; return true end,
            openChapterListingFromFile = function() opened_chapters = opened_chapters + 1; return true end,
        }
        _G.ZEN_SPEC_PLUGIN.config.rakuyomi = {
            open_on_manga_exit = false, return_to_chapter_list_on_exit = true,
        }
        for _i, restore in ipairs({ false, true }) do
            _G.ZEN_SPEC_PLUGIN.config.features.restore_library_view = restore
            ctx.State.force_default_library_tab = not restore or nil
            ctx.State.library_state = {
                tab = "manga", force_restore = true, rakuyomi_return_file = "/library/chapter.cbz",
            }
            local fm = ctx.make_instance()
            ctx.FileManager._test_next_instance = fm
            ctx.calls = {}

            ctx.FileManager.showFiles(ctx.FileManager, "/library", "/library/chapter.cbz")

            assert.equals(0, opened_chapters)
            assert.equals(0, opened_library)
            assert.is_nil(ctx.State.library_state)
            if not restore then assert.equals("home", ctx.calls[#ctx.calls]) end
        end
    end)

    it("defers Rakuyomi Home to the pending reader return callback", function()
        local opened_library = 0
        ZenSpec.replace("MangaReader", { _zen_rakuyomi_return_pending = true })
        ctx.State.rakuyomi = {
            openLibraryView = function() opened_library = opened_library + 1; return true end,
        }
        _G.ZEN_SPEC_PLUGIN.config.rakuyomi = {
            open_on_manga_exit = true, return_to_chapter_list_on_exit = false,
        }
        ctx.State.library_state = { tab = "manga", force_restore = true }
        local fm = ctx.make_instance()
        ctx.FileManager._test_next_instance = fm

        ctx.FileManager.showFiles(ctx.FileManager, "/library", "/library/chapter.cbz")

        assert.equals(0, opened_library)
        assert.is_nil(fm.invisible)
    end)

    it("keeps the Rakuyomi library and chapter-list return options when reopening is enabled", function()
        local opened_library, opened_chapters = 0, 0
        ctx.UIManager._dirty = {}
        ctx.State.rakuyomi = {
            openLibraryView = function() opened_library = opened_library + 1; return true end,
            openChapterListingFromFile = function(file)
                assert.equals("/library/chapter.cbz", file)
                opened_chapters = opened_chapters + 1
                return true
            end,
        }
        for _i, chapter_list in ipairs({ false, true }) do
            _G.ZEN_SPEC_PLUGIN.config.rakuyomi = {
                open_on_manga_exit = true, return_to_chapter_list_on_exit = chapter_list,
            }
            ctx.State.library_state = {
                tab = "manga", force_restore = true, rakuyomi_return_file = "/library/chapter.cbz",
            }
            local fm = ctx.make_instance()
            ctx.FileManager._test_next_instance = fm

            ctx.FileManager.showFiles(ctx.FileManager, "/library", "/library/chapter.cbz")

            assert.equals(1, opened_library)
            assert.equals(chapter_list and 1 or 0, opened_chapters)
            assert.is_nil(fm.invisible)
        end
    end)

    it("lets a forced default Home override saved Series state", function()
        _G.ZEN_SPEC_PLUGIN.config.features.restore_library_view = true
        ctx.State.library_state = { tab = "series", page = 2 }
        ctx.State.force_default_library_tab = true
        local fm = ctx.make_instance()
        ctx.FileManager._test_next_instance = fm
        ctx.calls = {}

        ctx.FileManager.showFiles(ctx.FileManager, "/library/Series", "/library/Series/Book.epub")

        assert.are.same({ "base:/library:nil", "home" }, ctx.calls)
        assert.is_true(fm.invisible)
        assert.is_nil(ctx.State.library_state)
        assert.is_nil(ctx.State.force_default_library_tab)
    end)

    it("defers hidden FileManager construction for a default Home startup", function()
        _G.ZEN_SPEC_PLUGIN.config.features.restore_library_view = true
        local fm = ctx.make_instance()
        ctx.FileManager.onPathChanged(fm, "/library")
        ctx.calls = {}
        ctx.measurements = {}
        ctx.FileManager._test_next_instance = fm

        ctx.FileManager.showFiles(ctx.FileManager, "/library", nil)

        assert.are.same({ "base:/library:nil", "home" }, ctx.calls)
        assert.is_true(ctx.base_observation.hidden)
        assert.are.equal("/library", ctx.base_observation.deferred.path)
        assert.is_true(fm.invisible)
        assert.is_true(fm.file_chooser._zen_needs_full_listing)
        assert.is_nil(ctx.State.hidden_home_bootstrap)
        assert.is_nil(ctx.State.defer_filemanager_listing)
        for _i, measurement in ipairs(ctx.measurements) do
            assert.are_not.equal("Library to Home first reveal", measurement.message)
        end

        ctx.calls = {}
        assert.is_true(ctx.State.navbar_open_tab("books"))
        assert.are.same({ "books:/library" }, ctx.calls)
        assert.is_nil(fm.invisible)
        assert.is_nil(fm.file_chooser._zen_needs_full_listing)
        assert.is_nil(fm.file_chooser._zen_hidden_home_startup)
    end)

    it("builds a Reader folder target directly without hidden Home startup", function()
        local target = "/library/Fiction"
        ctx.dir_mtimes[target] = 10
        local fm = ctx.make_instance()
        fm.file_chooser.path = target
        ctx.FileManager._test_next_instance = fm
        ctx.State.open_target_folder = target
        ctx.calls = {}

        ctx.FileManager.showFiles(ctx.FileManager, "/library", "/library/Book.epub")

        assert.are.same({ "base:/library/Fiction:nil" }, ctx.calls)
        assert.are.equal(target, ctx.base_observation.target_folder)
        assert.is_nil(ctx.base_observation.hidden)
        assert.is_nil(fm.invisible)
        assert.is_nil(fm._zen_hidden_home_startup)
        assert.is_nil(fm.file_chooser._zen_hidden_home_startup)
        assert.is_nil(ctx.State.open_target_folder)
        assert.are.equal("Folder", ctx.State.active_tab_label)
    end)

    it("finishes deferred Home when Android restores a focused book", function()
        _G.ZEN_SPEC_PLUGIN.config.features.restore_library_view = true
        local fm = ctx.make_instance()
        fm.invisible = true
        fm._zen_hidden_home_startup = true
        fm.file_chooser._zen_hidden_home_startup = true
        fm.file_chooser._zen_needs_full_listing = true
        ctx.FileManager._test_next_instance = fm
        ctx.calls = {}

        ctx.FileManager.showFiles(ctx.FileManager, "/library", "/library/Book.epub")

        assert.are.same({
            "base:/library:/library/Book.epub",
            "home",
        }, ctx.calls)
        assert.is_true(fm._zen_default_tab_bootstrapped)
    end)

    it("defers cold default-Home construction from the initial setupLayout seam", function()
        local injected_update
        local file_chooser = {
            path_items = {},
            height = 600,
            dimen = { h = 600 },
            inner_dimen = { h = 600 },
            updateItems = function()
                injected_update = {
                    hidden = ctx.State.hidden_home_bootstrap,
                    deferred = ctx.State.defer_filemanager_listing,
                }
            end,
        }
        local fm = {
            root_path = "/library/subfolder",
            focused_file = nil,
            _test_setup_file_chooser = file_chooser,
        }
        fm[1] = { file_chooser }
        ctx.FileManager.instance = nil

        ctx.FileManager.setupLayout(fm)

        assert.is_true(ctx.setup_observation.hidden)
        assert.are.equal("/library", ctx.setup_observation.deferred.path)
        assert.is_true(ctx.setup_observation.invisible)
        assert.are.equal("/library", fm.root_path)
        assert.is_true(fm.invisible)
        assert.is_true(fm._zen_hidden_home_startup)
        assert.is_true(file_chooser._zen_hidden_home_startup)
        assert.is_true(file_chooser._zen_needs_full_listing)
        assert.is_true(injected_update.hidden)
        assert.are.equal("/library", injected_update.deferred.path)
        assert.is_nil(ctx.State.hidden_home_bootstrap)
        assert.is_nil(ctx.State.defer_filemanager_listing)
        assert.are.equal("Cold Home setup deferred", ctx.measurements[1].message)
        assert.are.equal("/library", ctx.measurement_detail(ctx.measurements[1], "path="))
        assert.is_true(ctx.measurement_detail(ctx.measurements[1], "listing_deferred="))
        assert.is_true(ctx.measurement_detail(ctx.measurements[1], "covers_suppressed="))
    end)

    it("keeps FileManager visible when returning to a PDF outside Library", function()
        local fm = {
            root_path = "/outside",
            focused_file = nil,
        }
        ctx.FileManager.instance = nil
        ctx.State.keep_book_location = true

        ctx.FileManager.setupLayout(fm)

        assert.is_nil(fm.invisible)
        assert.is_nil(fm._zen_hidden_home_startup)
        assert.are.equal("/outside", fm.root_path)
    end)

    it("opens deferred Home below every existing startup widget without polling", function()
        local fm = ctx.make_instance()
        fm.invisible = true
        fm._zen_hidden_home_startup = true
        fm.file_chooser._zen_hidden_home_startup = true
        fm.file_chooser._zen_needs_full_listing = true
        local plugin_widget = {}
        local invisible_widget = { invisible = true }
        local lock_modal = { modal = true }
        local notification = { toast = true }
        ctx.UIManager._window_stack = {
            { widget = fm },
            { widget = plugin_widget },
            { widget = invisible_widget },
            { widget = lock_modal },
            { widget = notification },
        }
        local scheduled = {}
        ctx.UIManager.scheduleIn = function(_self, delay)
            scheduled[#scheduled + 1] = delay
        end
        ctx.home_show_callback = function()
            -- UIManager initially places a non-modal Home above non-modal widgets.
            table.insert(ctx.UIManager._window_stack, 4, { widget = ctx.home_widget })
        end
        ctx.calls = {}

        ctx.initial_reinject_callback()
        ctx.initial_reinject_callback()

        assert.are.same({ "home" }, ctx.calls)
        assert.is_true(fm._zen_default_tab_bootstrapped)
        assert.is_nil(fm._zen_default_tab_retry_fn)
        for _i, delay in ipairs(scheduled) do
            assert.are_not.equal(0.25, delay)
        end
        assert.are.same({
            fm, ctx.home_widget, plugin_widget, invisible_widget,
            lock_modal, notification,
        }, ctx.stack_widgets())
    end)

    it("preserves the top plugin widget's input state while preparing Home", function()
        local fm = ctx.make_instance()
        fm.invisible = true
        fm._zen_hidden_home_startup = true
        fm.file_chooser._zen_hidden_home_startup = true
        fm.file_chooser._zen_needs_full_listing = true
        local plugin_widget = {}
        ctx.UIManager._window_stack = {
            { widget = fm },
            { widget = plugin_widget },
        }
        ctx.device_input.disable_double_tap = false
        ctx.device_input.tap_interval_override = "plugin"
        ctx.UIManager._input_gestures_disabled = true
        local ignore_touch_states = {}
        ctx.UIManager.setIgnoreTouchInput = function(self, state)
            ignore_touch_states[#ignore_touch_states + 1] = state
            self._input_gestures_disabled = state == true
        end
        ctx.home_show_callback = function()
            table.insert(ctx.UIManager._window_stack, { widget = ctx.home_widget })
            -- Mirror UIManager:show() side effects before Zen restores the real top widget.
            ctx.device_input.disable_double_tap = true
            ctx.device_input.tap_interval_override = nil
            ctx.UIManager._input_gestures_disabled = false
            ctx.home_widget._restored_input_gestures = true
        end
        ctx.calls = {}

        ctx.initial_reinject_callback()
        ctx.initial_reinject_callback()

        assert.are.same({ "home" }, ctx.calls)
        assert.is_true(fm._zen_default_tab_bootstrapped)
        assert.are.same({ fm, ctx.home_widget, plugin_widget }, ctx.stack_widgets())
        assert.is_false(ctx.device_input.disable_double_tap)
        assert.are.equal("plugin", ctx.device_input.tap_interval_override)
        assert.is_true(ctx.UIManager._input_gestures_disabled)
        assert.is_nil(ctx.home_widget._restored_input_gestures)
        assert.are.same({ true }, ignore_touch_states)
    end)

    it("does not defer initial setupLayout when Library is the default", function()
        _G.ZEN_SPEC_PLUGIN.config.navbar.default_tab = "books"
        local fm = {
            root_path = "/library/subfolder",
            _test_setup_file_chooser = { path_items = {} },
        }
        ctx.FileManager.instance = nil

        ctx.FileManager.setupLayout(fm)

        assert.is_nil(ctx.setup_observation.hidden)
        assert.is_nil(ctx.setup_observation.deferred)
        assert.is_nil(fm.invisible)
        assert.is_nil(fm._zen_hidden_home_startup)
    end)

    it("does not request another repaint after setupLayout", function()
        _G.ZEN_SPEC_PLUGIN.config.navbar.default_tab = "books"
        local file_chooser = { path_items = {} }
        local fm = {
            root_path = "/library",
            _test_setup_file_chooser = file_chooser,
            { file_chooser },
        }
        ctx.FileManager.instance = fm
        local dirty_calls = 0
        ctx.UIManager.setDirty = function() dirty_calls = dirty_calls + 1 end

        ctx.FileManager.setupLayout(fm)

        assert.are.equal(0, dirty_calls)
    end)

    it("reapplies a Library default after cold-start path tracking", function()
        _G.ZEN_SPEC_PLUGIN.config.navbar.default_tab = "books"
        local fm = ctx.make_instance()
        fm.file_chooser.path = "/library/Fiction"
        fm[1] = { fm.file_chooser }
        ctx.FileManager.onPathChanged(fm, fm.file_chooser.path)
        ctx.UIManager._window_stack = { { widget = fm } }
        ctx.calls = {}

        ctx.initial_reinject_callback()

        assert.are.same({ "books:/library" }, ctx.calls)
        assert.are.equal("Library", ctx.State.active_tab_label)
        assert.is_true(fm._zen_default_tab_bootstrapped)
    end)

    it("defers hidden FileManager construction when restoring Home", function()
        _G.ZEN_SPEC_PLUGIN.config.features.restore_library_view = true
        ctx.State.library_state = { tab = "home", page = 2 }
        local fm = ctx.make_instance()
        ctx.calls = {}
        ctx.FileManager._test_next_instance = fm

        ctx.FileManager.showFiles(ctx.FileManager, "/library/subfolder", "/library/Book.epub")

        assert.are.same({
            "base:/library/subfolder:/library/Book.epub",
            "home",
        }, ctx.calls)
        assert.is_true(ctx.base_observation.hidden)
        assert.are.equal("/library/subfolder", ctx.base_observation.deferred.path)
        assert.is_true(fm.invisible)
        assert.is_true(fm.file_chooser._zen_needs_full_listing)

        ctx.calls = {}
        assert.is_true(ctx.State.navbar_open_tab("books"))
        assert.are.same({ "books:/library" }, ctx.calls)
        assert.is_nil(fm.invisible)
        assert.is_nil(fm.file_chooser._zen_needs_full_listing)
    end)

    it("captures the active view and closes library overlays before Reader opens", function()
        local fm = ctx.make_instance()
        _G.ZEN_SPEC_PLUGIN.config.features.restore_library_view = true
        assert.is_true(ctx.State.navbar_open_tab("series"))
        ctx.shared.group_view.getActivePage = function(tab_id)
            assert.are.equal("series", tab_id)
            return 4
        end
        ctx.shared.group_view.getActiveDetail = function()
            return { group_name = "Saga", page = 3 }
        end
        ctx.calls = {}

        ctx.FileManager.onShowingReader(fm)

        assert.are.same({ "close_groups", "close_home" }, ctx.calls)
        assert.are.equal("series", ctx.State.library_state.tab)
        assert.are.equal(4, ctx.State.library_state.page)
        assert.are.equal("Saga", ctx.State.library_state.detail_group)
        assert.are.equal(3, ctx.State.library_state.detail_page)
    end)

    it("defers FileManager listing before opening Home after Reader closes", function()
        local fm = ctx.make_instance()
        ctx.State.open_home_after_filemanager = true
        ctx.calls = {}

        ctx.FileManager.showFiles(fm, "/library/subfolder", "/library/Book.epub")

        assert.are.same({ "base:/library:nil", "home" }, ctx.calls)
        assert.is_true(ctx.base_observation.hidden)
        assert.are.equal("/library", ctx.base_observation.deferred.path)
        assert.is_true(fm.invisible)
        assert.is_true(fm.file_chooser._zen_needs_full_listing)
        assert.is_nil(fm.file_chooser._zen_needs_cover_refresh)
        assert.are.equal("Home", ctx.State.active_tab_label)
    end)
end)
