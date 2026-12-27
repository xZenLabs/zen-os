-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

local State = require("common/core/state")
local Navigation

describe("library navigation", function()
    before_each(function()
        for _i, name in ipairs({
            "force_default_library_tab", "open_target_tab",
            "open_target_folder", "open_home_after_filemanager",
            "open_target_tag",
            "keep_book_location", "last_read_file",
            "library_state", "navbar_open_default_tab",
            "navbar_open_folder", "navbar_open_tab",
            "navbar_is_default_tab_active", "navbar_default_tab_icon",
            "navbar_resolve_default_tab",
        }) do
            State[name] = nil
        end
        ZenSpec.stub(_G, { G_reader_settings = ZenSpec.memorySettings({
            allow_commaneer_filemanager = true,
            home_dir = "/library",
        }) })
        ZenSpec.replace("ui/event", {
            new = function(_, name) return { name = name } end,
        })
        ZenSpec.fake("device", { home_dir = "/sdcard" })
        ZenSpec.replace("config/manager", { get = function() return {} end })
        ZenSpec.replace("MangaReader", { is_showing = false })
        ZenSpec.replace("apps/filemanager/filemanager", {})
        ZenSpec.fake("ui/uimanager", {
            scheduleIn = function(_self, _delay, callback) callback() end,
        })
        ZenSpec.replace("common/core/utils", {
            closeWidgetsAbove = function(anchor)
                assert.is_true(anchor.tearing_down)
                anchor.overlays_closed = true
            end,
        })
        ZenSpec.unload("common/core/paths")
        ZenSpec.unload("common/reader/library_navigation")
        Navigation = require("common/reader/library_navigation")
    end)

    local function reader(file)
        local state = {
            document = { file = file or "/library/Book.epub" },
            doc_settings = {},
            tearing_down = false,
        }
        function state:handleEvent(event)
            assert.is_true(self.tearing_down)
            self.event = event
        end
        function state:onClose()
            assert.is_false(self.tearing_down)
            assert.is_true(self.overlays_closed)
            self.closed = true
        end
        function state:showFileManager(file_path)
            self.shown = file_path
        end
        return state
    end

    it("opens the default navbar tab after closing the menu and library overlays", function()
        local order = {}
        local fm = {}
        ZenSpec.replace("apps/filemanager/filemanager", { instance = fm })
        ZenSpec.replace("common/core/utils", {
            closeWidgetsAbove = function(anchor)
                assert.are.equal(fm, anchor)
                order[#order + 1] = "overlays"
            end,
        })
        State.navbar_open_default_tab = function() order[#order + 1] = "default" end
        Navigation.openDefault(fm, nil, function() order[#order + 1] = "menu" end)
        assert.are.same({ "menu", "overlays", "default" }, order)
        State.navbar_is_default_tab_active = function() return true end
        Navigation.openDefault(fm, nil, function() order[#order + 1] = "menu" end)
        assert.are.same({ "menu", "overlays", "default", "menu" }, order)
        State.navbar_resolve_default_tab = function() return "books" end
        Navigation.openDefault(fm, nil, function() order[#order + 1] = "menu" end)
        assert.are.same({ "menu", "overlays", "default", "menu", "menu", "overlays", "default" }, order)
    end)

    it("returns Home from the reader safely and preserves restore behavior", function()
        local ui = reader()
        local callback
        require("ui/uimanager").scheduleIn = function(_self, delay, scheduled)
            assert.are.equal(0, delay)
            callback = scheduled
        end
        Navigation.openDefault(ui, {
            config = { features = { restore_library_view = true } },
        }, function() assert.is_true(ui.tearing_down) end)
        assert.is_true(ui.tearing_down)
        assert.is_nil(ui.closed)
        callback()
        assert.is_false(ui.tearing_down)
        assert.is_true(ui.closed)
        assert.is_nil(State.force_default_library_tab)
    end)

    it("forces the default from an outside book even when restore is enabled", function()
        Navigation.openDefault(reader("/outside/Book.epub"), {
            config = { features = { restore_library_view = true } },
        }, function() end)
        assert.is_true(State.force_default_library_tab)
        assert.is_nil(State.keep_book_location)
    end)

    it("uses the configured home directory when Navbar is disabled", function()
        local chooser = {
            path_items = { ["/library"] = 4 },
            changeToPath = function(self, path) self.path = path end,
        }
        local fm = { file_chooser = chooser }
        ZenSpec.replace("apps/filemanager/filemanager", { instance = fm })
        ZenSpec.replace("common/core/utils", { closeWidgetsAbove = function() end })
        Navigation.openDefault(fm, nil, function() end)
        assert.are.equal("/library", chooser.path)
        assert.is_nil(chooser.path_items["/library"])
    end)

    it("uses the default navbar icon with a Library fallback", function()
        assert.are.equal("library", Navigation.defaultTabIcon())
        State.navbar_default_tab_icon = function() return "" end
        assert.are.equal("library", Navigation.defaultTabIcon())
        State.navbar_default_tab_icon = function() return "tab_series" end
        assert.are.equal("tab_series", Navigation.defaultTabIcon())
    end)

    it("closes reader overlays before rebuilding the library", function()
        local ui = reader()
        local dialog = {}
        ui.dialog = dialog
        ZenSpec.replace("common/core/utils", {
            closeWidgetsAbove = function(anchor)
                assert.are.equal(dialog, anchor)
                assert.is_true(ui.tearing_down)
                ui.overlays_closed = true
            end,
        })

        Navigation.showFromReader(ui, {
            config = { features = { restore_library_view = false } },
        })

        assert.is_true(ui.closed)
        assert.is_true(State.force_default_library_tab)
    end)

    it("returns to the file manager with a requested non-retained tab", function()
        local ui = reader()
        local plugin = { config = { features = { restore_library_view = true } } }

        assert.is_true(Navigation.showFromReader(ui, plugin, { target_tab = "history" }))
        assert.are.equal("CloseConfigMenu", ui.event.name)
        assert.is_true(ui.closed)
        assert.are.equal("/library/Book.epub", ui.shown)
        assert.are.equal("history", State.open_target_tab)
    end)

    it("sends Library buttons to the Library unless restoring a spot other than Home", function()
        local plugin = { config = { features = { restore_library_view = false } } }
        assert.same({ target_tab = "books" }, Navigation.libraryOptions(plugin))
        plugin.config.features.restore_library_view = true
        assert.same({}, Navigation.libraryOptions(plugin))
        State.library_state = { tab = "series" }
        assert.same({}, Navigation.libraryOptions(plugin))
        State.library_state = { tab = "home" }
        assert.same({ target_tab = "books" }, Navigation.libraryOptions(plugin))
    end)

    it("opens a requested tab itself when showFiles did not", function()
        local opened = {}
        State.navbar_open_tab = function(tab) opened[#opened + 1] = tab; return true end
        Navigation.showFromReader(reader(), nil, { target_tab = "books" })
        Navigation.showFromReader(reader(), nil, { open_home = true })
        assert.same({ "books", "home" }, opened)
        assert.is_nil(State.open_target_tab)
        assert.is_nil(State.open_home_after_filemanager)
    end)

    it("opens tabs without the navbar", function()
        local chooser = {
            path_items = { ["/library"] = 4 },
            changeToPath = function(self, path) self.path = path end,
        }
        ZenSpec.replace("apps/filemanager/filemanager", { instance = { file_chooser = chooser } })
        local shown = {}
        ZenSpec.replace("common/core/shared_state", { get = function(_plugin, key)
            return key == "home" and { showHomeView = function() shown[#shown + 1] = "home" end }
                or { showSeriesView = function() shown[#shown + 1] = "series" end }
        end })
        assert.is_true(Navigation.openTab(nil, "books"))
        assert.are.equal("/library", chooser.path)
        assert.is_true(Navigation.openTab(nil, "home"))
        assert.is_true(Navigation.openTab(nil, "series"))
        assert.same({ "home", "series" }, shown)
        assert.is_false(Navigation.openTab(nil, "history"))
    end)

    it("runs a post-close action after releasing the document and before opening its folder", function()
        local order = {}
        ZenSpec.replace("MangaReader", {
            is_showing = true,
            onReturn = function() error("archive must close ReaderUI") end,
        })
        local ui = reader("/library/Fiction/Book.epub")
        function ui:onClose()
            order[#order + 1] = "close"
            self.document = nil
        end
        function ui:showFileManager()
            order[#order + 1] = "open"
        end

        Navigation.showFromReader(ui, nil, {
            target_folder = "/library/Fiction/",
            after_close = function()
                assert.is_nil(ui.document)
                order[#order + 1] = "move"
            end,
        })

        assert.are.same({ "close", "move", "open" }, order)
        assert.are.equal("/library/Fiction/", State.open_target_folder)
    end)

    it("returns to the file manager with a requested specific tag", function()
        local ui = reader()
        local plugin = { config = { features = { restore_library_view = true } } }

        assert.is_true(Navigation.showFromReader(ui, plugin, { target_tag = "Science" }))

        assert.are.equal("Science", State.open_target_tag)
        assert.is_nil(State.force_default_library_tab)
        assert.is_true(ui.closed)
    end)

    it("opens folder and tag destinations when Navbar is disabled", function()
        local folders = {}
        local tags = {}
        ZenSpec.replace("apps/filemanager/filemanager", { instance = {
            file_chooser = {
                changeToPath = function(_self, path) folders[#folders + 1] = path end,
            },
        } })
        ZenSpec.replace("common/core/shared_state", {
            get = function()
                return {
                    showTagDetail = function(tag) tags[#tags + 1] = tag end,
                }
            end,
        })
        local plugin = { config = { features = { restore_library_view = true } } }

        Navigation.showFromReader(reader(), plugin, { target_folder = "/library/Fiction" })
        Navigation.showFromReader(reader(), plugin, { target_tag = "Science" })

        assert.are.same({ "/library/Fiction" }, folders)
        assert.are.same({ "Science" }, tags)
        assert.is_nil(State.open_target_folder)
        assert.is_nil(State.open_target_tag)
    end)

    it("treats a dispatched Archive folder as a direct root without Navbar", function()
        local chooser = {
            changeToPath = function(self, path) self.path = path end,
        }
        ZenSpec.replace("apps/filemanager/filemanager", { instance = {
            file_chooser = chooser,
        } })
        local Paths = require("common/core/paths")
        Paths.getArchiveDir = function() return "/archive" end
        Paths.isArchiveRoot = function(path) return path == "/archive" end

        Navigation.showFromReader(reader(), {
            config = { features = { restore_library_view = true } },
        }, { target_folder = "/archive" })

        assert.are.equal("/archive", chooser.path)
        assert.are.equal("/archive", chooser._zen_direct_archive_root)
        assert.is_true(chooser._zen_opening_archive_root)
    end)

    it("uses Navbar folder navigation when FileManager survives Reader teardown", function()
        local direct_changes = {}
        local navbar_opens = {}
        ZenSpec.replace("apps/filemanager/filemanager", { instance = {
            file_chooser = {
                changeToPath = function(_self, path)
                    direct_changes[#direct_changes + 1] = path
                end,
            },
        } })
        State.navbar_open_folder = function(path)
            navbar_opens[#navbar_opens + 1] = path
            return true
        end

        Navigation.showFromReader(reader(), {
            config = { features = { restore_library_view = true } },
        }, { target_folder = "/library/Fiction" })

        assert.are.same({ "/library/Fiction" }, navbar_opens)
        assert.are.same({}, direct_changes)
        assert.is_nil(State.open_target_folder)
    end)

    it("keeps a book outside home instead of forcing the default tab", function()
        local ui = reader("/outside/Book.epub")
        local plugin = { config = { features = { restore_library_view = false } } }

        Navigation.showFromReader(ui, plugin)

        assert.is_true(State.keep_book_location)
        assert.is_nil(State.force_default_library_tab)
    end)

    it("restores Home after opening an outside PDF from Continue", function()
        local ui = reader("/outside/Book.pdf")
        State.library_state = { tab = "home" }

        Navigation.showFromReader(ui, {
            config = { features = { restore_library_view = true } },
        })

        assert.is_nil(State.keep_book_location)
        assert.are.equal("home", State.library_state.tab)
    end)

    it("uses KOReader's Android home when no explicit home is stored", function()
        ZenSpec.stub(_G, { G_reader_settings = ZenSpec.memorySettings({
            allow_commaneer_filemanager = true,
        }) })
        local ui = reader("/storage/emulated/0/Book.epub")

        Navigation.showFromReader(ui, {
            config = { features = { restore_library_view = true } },
        })

        assert.is_nil(State.force_default_library_tab)
        assert.is_nil(State.keep_book_location)
    end)

    it("preserves a physical folder return when restore is enabled", function()
        local ui = reader("/library/Fiction/Book.epub")

        Navigation.showFromReader(ui, {
            config = { features = { restore_library_view = true } },
        })

        assert.is_true(ui.closed)
        assert.are.equal("/library/Fiction/Book.epub", ui.shown)
        assert.is_nil(State.force_default_library_tab)
    end)

    it("hides the passive focused underline after restoring a physical folder", function()
        local item = {
            _underline_container = { color = "black" },
            onUnfocus = function(self)
                self._underline_container.color = "white"
            end,
        }
        local chooser = {
            layout = { { item } },
            selected = { x = 1, y = 1 },
            prev_itemnumber = 4,
        }
        ZenSpec.replace("apps/filemanager/filemanager", {
            instance = { file_chooser = chooser },
        })

        Navigation.showFromReader(reader("/library/Fiction/Book.epub"), {
            config = { features = {
                restore_library_view = true,
                browser_hide_underline = true,
            } },
        })

        assert.are.equal("white", item._underline_container.color)
        assert.are.equal(4, chooser.prev_itemnumber)
    end)

    it("preserves captured group state when restore is enabled", function()
        local ui = reader("/library/Fiction/Book.epub")
        local state = {
            tab = "series",
            page = 3,
            detail_group = "Saga",
            detail_page = 2,
        }
        State.library_state = state

        Navigation.showFromReader(ui, {
            config = { features = { restore_library_view = true } },
        })

        assert.is_true(ui.closed)
        assert.is_nil(State.force_default_library_tab)
        assert.are.equal(state, State.library_state)
    end)

    it("arms the configured default before Reader teardown when restore is disabled", function()
        local ui = reader()
        local original_close = ui.onClose
        function ui:onClose()
            assert.is_true(State.force_default_library_tab)
            return original_close(self)
        end

        Navigation.showFromReader(ui, {
            config = { features = { restore_library_view = false } },
        })

        assert.is_true(ui.closed)
        assert.are.equal("/library/Book.epub", ui.shown)
    end)

    it("forces an explicit default even when Android reports an outside path", function()
        local ui = reader("/outside/Book.epub")

        Navigation.showFromReader(ui, {
            config = { features = { restore_library_view = true } },
        }, { force_default = true })

        assert.is_true(State.force_default_library_tab)
        assert.is_nil(State.keep_book_location)
    end)

    it("opens the default directly when a surviving FileManager bypasses showFiles", function()
        local ui = reader()
        local default_opens = 0
        State.library_state = { tab = "series", page = 2 }
        State.navbar_open_default_tab = function()
            default_opens = default_opens + 1
        end

        Navigation.showFromReader(ui, {
            config = { features = { restore_library_view = true } },
        }, { force_default = true })

        assert.are.equal(1, default_opens)
        assert.is_nil(State.force_default_library_tab)
        assert.is_nil(State.library_state)
    end)

    it("opens the default after a surviving teardown when restore is disabled", function()
        local ui = reader()
        local default_opens = 0
        State.library_state = { tab = "authors", page = 3 }
        State.navbar_open_default_tab = function()
            default_opens = default_opens + 1
        end

        Navigation.showFromReader(ui, {
            config = { features = { restore_library_view = false } },
        })

        assert.are.equal(1, default_opens)
        assert.is_nil(State.force_default_library_tab)
        assert.is_nil(State.library_state)
    end)

    it("uses explicit home before a simultaneous folder target", function()
        local ui = reader()
        Navigation.showFromReader(ui, {
            config = { features = { restore_library_view = false } },
        }, {
            open_home = true,
            target_folder = "/library/Series",
        })

        assert.is_true(State.open_home_after_filemanager)
        assert.is_nil(State.open_target_folder)
        assert.is_true(ui.closed)
        assert.are.equal("/library/Book.epub", ui.shown)
    end)

    it("returns to the library when a partially initialized Rakuyomi reader fails", function()
        ZenSpec.replace("MangaReader", {
            is_showing = true, chapter = {},
            onReturn = function() error("manga plugin did not initialize") end,
        })
        local ui = reader()
        Navigation.showFromReader(ui, { config = { rakuyomi = { open_on_manga_exit = true } } })
        assert.is_true(ui.closed)
        assert.are.equal("/library/Book.epub", ui.shown)
    end)

    it("returns to Rakuyomi instead of closing Reader when available", function()
        local returns = 0
        ZenSpec.replace("MangaReader", {
            is_showing = true,
            chapter = { _zen_rakuyomi_source_tab = "manga" },
            onReturn = function() returns = returns + 1 end,
        })
        local ui = reader()

        Navigation.showFromReader(ui, {
            config = {
                features = { restore_library_view = true },
                rakuyomi = { open_on_manga_exit = true, return_to_chapter_list_on_exit = true },
            },
        })

        assert.are.equal(1, returns)
        assert.is_nil(ui.closed)
    end)

    it("returns a Rakuyomi UI open from the default button regardless of navbar return settings", function()
        local returns = 0
        G_reader_settings:saveSetting("allow_commaneer_filemanager", false)
        ZenSpec.replace("MangaReader", {
            is_showing = true,
            chapter = { _zen_rakuyomi_source_tab = "manga" },
            onReturn = function() returns = returns + 1 end,
        })
        local ui = reader("/data/rakuyomi/chapter.cbz")

        Navigation.openDefault(ui, { config = {
            features = { restore_library_view = false },
            rakuyomi = { open_on_manga_exit = true, return_to_chapter_list_on_exit = false },
        } }, function() end)

        assert.equals(1, returns)
        assert.is_nil(ui.closed)
        assert.is_nil(State.force_default_library_tab)
    end)

    it("uses Zen's exit setting for Rakuyomi manga by default and when reopening is disabled", function()
        ZenSpec.replace("MangaReader", {
            is_showing = true,
            chapter = { _zen_rakuyomi_source_tab = "manga" },
            onReturn = function() error("Reopening Rakuyomi is disabled") end,
        })
        for _i, rakuyomi in ipairs({ {}, { open_on_manga_exit = false } }) do
            for _j, restore in ipairs({ true, false }) do
                local ui = reader("/library/chapter.cbz")
                local state = { tab = "home", page = 2 }
                State.library_state = state
                State.force_default_library_tab = nil

                Navigation.openDefault(ui, { config = {
                    features = { restore_library_view = restore },
                    rakuyomi = rakuyomi,
                } }, function() end)

                assert.is_true(ui.closed)
                assert.equals("/library/chapter.cbz", ui.shown)
                assert.equals(state, State.library_state)
                assert.equals(not restore or nil, State.force_default_library_tab)
            end
        end
    end)

    it("restores Home for a Home manga open when library restore is enabled", function()
        ZenSpec.replace("MangaReader", {
            is_showing = true,
            chapter = { _zen_rakuyomi_source_tab = "home" },
            onReturn = function() error("Home manga must use navbar return settings") end,
        })
        local ui = reader("/library/chapter.cbz")
        local state = { tab = "home", page = 2 }
        State.library_state = state

        Navigation.openDefault(ui, { config = {
            features = { restore_library_view = true },
            rakuyomi = { return_to_chapter_list_on_exit = true },
        } }, function() end)

        assert.is_true(ui.closed)
        assert.equals(state, State.library_state)
        assert.is_nil(State.force_default_library_tab)
    end)

    it("opens the configured default for a Home manga when library restore is disabled", function()
        ZenSpec.replace("MangaReader", {
            is_showing = true,
            chapter = { _zen_rakuyomi_source_tab = "home" },
            onReturn = function() error("Home manga must use navbar return settings") end,
        })
        local ui = reader("/library/chapter.cbz")

        Navigation.openDefault(ui, { config = {
            features = { restore_library_view = false },
            rakuyomi = { return_to_chapter_list_on_exit = true },
        } }, function() end)

        assert.is_true(ui.closed)
        assert.is_true(State.force_default_library_tab)
    end)

    it("uses normal navbar return for chapters opened without Rakuyomi", function()
        ZenSpec.replace("MangaReader", {
            is_showing = true,
            onReturn = function() error("This chapter was not opened from the Rakuyomi UI") end,
        })
        local ui = reader("/library/chapter.cbz")

        Navigation.showFromReader(ui, { config = {
            features = { restore_library_view = false },
            rakuyomi = { return_to_chapter_list_on_exit = true },
        } })

        assert.is_true(ui.closed)
    end)
end)
