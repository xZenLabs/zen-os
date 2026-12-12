describe("file browser navbar navigation", function()
    local FileManager
    local shared
    local calls
    local library_font_sizes
    local UIManager
    local home_widget
    local allow_group_prewarm
    local original_memory_policy
    local base_observation
    local measurements
    local dir_entries
    local dir_mtimes
    local dir_scan_calls
    local home_show_callback
    local home_refresh_type
    local setup_observation
    local initial_reinject_callback
    local device_input
    local native_available
    local native_launches
    local dispatcher_executions
    local real_paths
    local page_refreshes
    local device_has_keys
    local screen_rotation_mode
    local screen_is_color
    local built_widgets
    local original_color_text_widget
    local original_feedback
    local original_rakuyomi
    local original_manga_reader
    local original_kindle

    local function class(methods)
        methods = methods or {}
        methods.extend = methods.extend or function(self, child)
            child = child or {}
            child.extend = self.extend
            return setmetatable(child, { __index = self })
        end
        methods.new = methods.new or function(self, values)
            values = values or {}
            values.dimen = values.dimen or { w = values.width or 20, h = values.height or 20 }
            values.dimen.x, values.dimen.y = values.dimen.x or 0, values.dimen.y or 0
            values.getSize = values.getSize or function(widget) return widget.dimen end
            values.free = values.free or function() end
            values.paintTo = values.paintTo or self.paintTo
            built_widgets[#built_widgets + 1] = { widget = values, class = self }
            return values
        end
        return methods
    end

    local function measurement_detail(measurement, key)
        for index = 1, #(measurement and measurement.details or {}) - 1 do
            if measurement.details[index] == key then
                return measurement.details[index + 1]
            end
        end
    end

    before_each(function()
        original_rakuyomi = rawget(_G, "__ZEN_UI_RAKUYOMI")
        original_manga_reader = package.loaded.MangaReader
        original_kindle = package.loaded["modules/filebrowser/patches/kindle_virtual_library"]
        original_feedback = package.loaded["common/ui/button_feedback"]
        ZenSpec.replace("common/ui/button_feedback", {
            flashButton = function() error("navbar buttons must not flash") end,
        })
        calls = {}
        library_font_sizes = {}
        home_widget = {}
        allow_group_prewarm = true
        base_observation = nil
        measurements = {}
        dir_entries = {}
        dir_mtimes = {}
        dir_scan_calls = 0
        home_show_callback = nil
        home_refresh_type = nil
        setup_observation = nil
        initial_reinject_callback = nil
        native_available = true
        native_launches = {}
        dispatcher_executions = {}
        real_paths = {}
        page_refreshes = 0
        device_has_keys = false
        screen_rotation_mode = 0
        screen_is_color = false
        built_widgets = {}
        device_input = {
            disable_double_tap = true,
            tap_interval_override = nil,
        }
        original_memory_policy = package.loaded["common/memory_policy"]
        original_color_text_widget = package.loaded["common/ui/color_text_widget"]
        ZenSpec.unload("common/ui/color_text_widget")
        shared = {
            home = {
                showHomeView = function(inject, refresh_type)
                    calls[#calls + 1] = "home"
                    home_refresh_type = refresh_type
                    if home_show_callback then home_show_callback(inject) end
                end,
                closeAll = function() calls[#calls + 1] = "close_home" end,
                getActiveWidgets = function() return { home_widget } end,
                isActiveOnTop = function() return true end,
            },
            group_view = {
                showAuthorsView = function() calls[#calls + 1] = "authors" end,
                showSeriesView = function() calls[#calls + 1] = "series" end,
                showTagsView = function() calls[#calls + 1] = "tags" end,
                showTagDetail = function(tag, _inject, tab_id)
                    calls[#calls + 1] = "tag:" .. tag .. ":" .. tab_id
                end,
                showStatusView = function(status, label, _inject, tab_id)
                    calls[#calls + 1] = table.concat({
                        "status", status, label, tab_id,
                    }, ":")
                end,
                showTBRView = function() calls[#calls + 1] = "to_be_read" end,
                closeAll = function() calls[#calls + 1] = "close_groups" end,
            },
        }
        FileManager = class({
            onClose = function() calls[#calls + 1] = "close_filemanager" end,
            setupLayout = function(self)
                setup_observation = {
                    hidden = rawget(_G, "__ZEN_UI_HIDDEN_HOME_BOOTSTRAP"),
                    deferred = rawget(_G, "__ZEN_UI_DEFER_FILEMANAGER_LISTING"),
                    invisible = self.invisible,
                }
                if self._test_setup_file_chooser then
                    self.file_chooser = self._test_setup_file_chooser
                end
            end,
            showFiles = function(self, path, focused)
                base_observation = {
                    hidden = rawget(_G, "__ZEN_UI_HIDDEN_HOME_BOOTSTRAP"),
                    deferred = rawget(_G, "__ZEN_UI_DEFER_FILEMANAGER_LISTING"),
                    target_folder = rawget(_G, "__ZEN_UI_OPEN_TARGET_FOLDER"),
                }
                FileManager.instance = self._test_next_instance or self
                self._test_next_instance = nil
                calls[#calls + 1] = "base:" .. tostring(path) .. ":" .. tostring(focused)
            end,
            onShowingReader = function() end,
            onSetRotationMode = function(_, mode)
                screen_rotation_mode = mode
            end,
        })
        FileManager.instance = nil
        ZenSpec.replace("apps/filemanager/filemanager", FileManager)
        ZenSpec.replace("ui/widget/filechooser", class({
            init = function() end,
            onPathChanged = function() end,
            onMenuSelect = function() end,
            onClose = function() end,
        }))
        ZenSpec.replace("apps/filemanager/filemanagerhistory", class({ onShowHist = function() end }))
        ZenSpec.replace("apps/filemanager/filemanagerfilesearcher", class({ onShowSearchResults = function() end }))
        ZenSpec.replace("apps/filemanager/filemanagercollection", class({
            onShowColl = function() end,
            onShowCollList = function() end,
        }))
        ZenSpec.replace("apps/filemanager/filemanagerutil", {})
        ZenSpec.replace("ui/widget/menu", class({ init = function() end, updateItems = function() end }))
        for _i, name in ipairs({
            "ui/widget/container/framecontainer", "ui/widget/container/inputcontainer",
            "ui/widget/horizontalgroup", "ui/widget/horizontalspan", "ui/widget/iconwidget",
            "ui/widget/linewidget", "ui/widget/textwidget", "ui/widget/verticalgroup",
            "ui/widget/verticalspan", "ui/widget/widget", "ui/widget/infomessage",
            "ui/gesturerange",
        }) do
            ZenSpec.replace(name, class())
        end
        ZenSpec.replace("ffi/blitbuffer", {
            COLOR_BLACK = "black", COLOR_DARK_GRAY = "dark", COLOR_WHITE = "white",
            TYPE_BB8 = 1,
            ColorRGB32 = function(r, g, b, a) return { r, g, b, a } end,
            new = function(w, h)
                return {
                    getWidth = function() return w end,
                    getHeight = function() return h end,
                    fill = function() end,
                    blitFrom = function() end,
                    invertRect = function(self) self.inverted = true end,
                    free = function() end,
                }
            end,
        })
        ZenSpec.replace("device", {
            input = device_input,
            screen = {
                scaleBySize = function(_, value) return value end,
                getWidth = function() return 800 end,
                getHeight = function() return 600 end,
                getRotationMode = function() return screen_rotation_mode end,
                isColorScreen = function() return screen_is_color end,
            },
            hasKeys = function() return device_has_keys end,
        })
        ZenSpec.replace("ui/geometry", {
            new = function(_, values)
                function values:contains() return true end
                return values
            end,
        })
        ZenSpec.replace("ui/event", { new = function(_, name) return { name = name } end })
        ZenSpec.replace("ui/rendertext", { getGlyphByIndex = function() return nil end })
        ZenSpec.replace("ffi/util", {
            realpath = function(path) return real_paths[path] or path end,
        })
        ZenSpec.replace("dispatcher", {
            getDisplayList = function(settings)
                return settings.kindle_library and { { key = "kindle_library" } } or {}
            end,
            execute = function(_self, action)
                dispatcher_executions[#dispatcher_executions + 1] = action
            end,
        })
        UIManager = {
            _window_stack = {},
            -- A page switch is one full-screen "partial" refresh (flash cadence is KOReader's).
            setDirty = function(_self, widget, mode)
                if widget == nil and mode == "partial" then page_refreshes = page_refreshes + 1 end
            end,
            forceRePaint = function() page_refreshes = page_refreshes + 1 end,
            nextTick = function(_, callback)
                initial_reinject_callback = initial_reinject_callback or callback
                callback()
            end,
            scheduleIn = function() end,
            unschedule = function() end,
            show = function() end,
            close = function() end,
            closeWidgetsAbove = function() end,
            broadcastEvent = function() end,
        }
        ZenSpec.replace("ui/uimanager", UIManager)
        ZenSpec.replace("common/utils", {
            deepcopy = function(value)
                if type(value) ~= "table" then return value end
                local result = {}
                for key, child in pairs(value) do result[key] = child end
                return result
            end,
            resolveLocalIcon = function(_, icon) return icon end,
            resolveIcon = function(_dir, icon) return "/icons/" .. icon .. ".svg" end,
            closeWidgetsAbove = function() end,
        })
        ZenSpec.replace("common/paths", {
            getHomeDir = function() return "/library" end,
            getArchiveDir = function() return "/archive" end,
            isArchiveRoot = function(path) return path:gsub("/+$", "") == "/archive" end,
            isInHomeDir = function(path) return path:sub(1, 8) == "/library" end,
        })
        ZenSpec.replace("common/plugin_root", "/plugin")
        ZenSpec.replace("common/shared_state", {
            get = function(_, key) return shared[key] end,
        })
        ZenSpec.replace("common/memory_policy", {
            canPrewarmGroups = function() return allow_group_prewarm end,
        })
        ZenSpec.replace("modules/filebrowser/patches/standalone_page", {
            enable_gesture_manager_dispatch = function() end,
            enable_filemanager_dispatch = function() end,
        })
        ZenSpec.replace("common/ui/background", {
            library_active = function() return false end,
        })
        ZenSpec.replace("modules/menu/app_launcher/plugin_scan", {})
        ZenSpec.replace("modules/menu/app_launcher/native_menu", {
            exists = function(id, scope)
                return native_available and id == "network" and scope == "filemanager"
            end,
            resolve = function(id, scope)
                if not native_available or id ~= "network" or scope ~= "filemanager" then
                    return nil
                end
                return function()
                    native_launches[#native_launches + 1] = id .. ":" .. scope
                end
            end,
        })
        ZenSpec.replace("modules/filebrowser/patches/library_font", {
            getFace = function(size)
                library_font_sizes[#library_font_sizes + 1] = size
                return { size = size }
            end,
            getFontName = function() return "font" end,
            scaleValue = function() error("navbar used library font size") end,
        })
        ZenSpec.replace("libs/libkoreader-lfs", {
            attributes = function(path, field)
                if field == "mode" and (path == "/library" or path == "/archive"
                        or dir_mtimes[path]) then
                    return "directory"
                end
                if field == "modification" then return dir_mtimes[path] end
            end,
            dir = function(path)
                dir_scan_calls = dir_scan_calls + 1
                local entries = dir_entries[path] or {}
                local index = 0
                return function()
                    index = index + 1
                    return entries[index]
                end
            end,
        })
        ZenSpec.replace("gettext", function(text) return text end)
        ZenSpec.replace("common/zen_logger", {
            new = function()
                return {
                    dbg = function() end,
                    info = function() end,
                    perf = function() end,
                    warn = function() end,
                    measure = function(message, elapsed, ...)
                        measurements[#measurements + 1] = {
                            message = message,
                            elapsed = elapsed,
                            details = { ... },
                        }
                    end,
                }
            end,
        })
        _G.G_reader_settings = ZenSpec.memorySettings()
        _G.__ZEN_UI_PLUGIN = {
            config = {
                features = { navbar = true, restore_library_view = false },
                navbar = {
                    active_tab_use_accent = false,
                    show_tabs = {
                        books = true, archive = true, folder = true, home = true,
                        authors = true, series = true,
                        tags = true, to_be_read = true, history = true,
                        favorites = true, collections = true, search = true,
                        page_left = true, page_right = true, menu = true,
                    },
                    tab_order = {
                        "home", "books", "archive", "authors", "series", "tags", "to_be_read",
                        "history", "favorites", "collections", "search",
                        "page_left", "page_right", "menu",
                    },
                    default_tab = "home",
                    folder_path = "/library/Fiction/",
                    show_icons = false,
                    show_labels = true,
                    label_size = 17,
                },
            },
        }
        ZenSpec.unload("modules/filebrowser/patches/navbar")
        require("modules/filebrowser/patches/navbar")()
    end)

    after_each(function()
        _G.__ZEN_UI_RAKUYOMI = original_rakuyomi
        package.loaded.MangaReader = original_manga_reader
        package.loaded["modules/filebrowser/patches/kindle_virtual_library"] = original_kindle
        for _i, name in ipairs({
            "__ZEN_UI_PLUGIN", "__ZEN_UI_NAVBAR_OPEN_DEFAULT_TAB", "__ZEN_UI_NAVBAR_OPEN_TAB",
            "__ZEN_UI_NAVBAR_OPEN_FOLDER", "__ZEN_UI_NAVBAR_OPEN_TAG",
            "__ZEN_UI_NAVBAR_RESOLVE_DEFAULT_TAB", "__ZEN_UI_NAVBAR_IS_DEFAULT_TAB_ACTIVE",
            "__ZEN_UI_NAVBAR_DEFAULT_TAB_ICON",
            "__ZEN_UI_NAVBAR_SELECTED_TAB", "__ZEN_UI_NAVBAR_SELECTION_ORIGIN",
            "__ZEN_UI_NAVBAR_PAGE_REFRESH_SERIAL",
            "__ZEN_UI_ACTIVE_TAB_LABEL",
            "__ZEN_UI_REINJECT_FM_NAVBAR", "__ZEN_UI_REINJECT_NAVBARS",
            "__ZEN_UI_LIBRARY_STATE", "__ZEN_UI_OPEN_HOME_AFTER_FILEMANAGER",
            "__ZEN_UI_OPEN_TARGET_TAB", "__ZEN_UI_FORCE_DEFAULT_LIBRARY_TAB",
            "__ZEN_UI_OPEN_TARGET_FOLDER", "__ZEN_UI_OPEN_TARGET_TAG",
            "__ZEN_UI_KEEP_BOOK_LOCATION",
            "__ZEN_UI_HIDDEN_HOME_BOOTSTRAP", "__ZEN_UI_DEFER_FILEMANAGER_LISTING",
            "__ZEN_UI_ARCHIVE_LISTING_DIRTY",
            "__ZEN_UI_RAKUYOMI_CHAPTER_LIST_RESTORED",
        }) do
            _G[name] = nil
        end
        package.loaded["common/memory_policy"] = original_memory_policy
        package.loaded["common/ui/color_text_widget"] = original_color_text_widget
        package.loaded["common/ui/button_feedback"] = original_feedback
    end)

    local function make_instance()
        local instance = {
            file_chooser = {
                path = "/library/subfolder",
                path_items = {},
                item_table = {},
                changeToPath = function(_, path) calls[#calls + 1] = "books:" .. path end,
                updateItems = function() calls[#calls + 1] = "covers" end,
                onPrevPage = function() calls[#calls + 1] = "previous" end,
                onNextPage = function() calls[#calls + 1] = "next" end,
                showFileDialog = function() calls[#calls + 1] = "menu" end,
            },
            history = { onShowHist = function() calls[#calls + 1] = "history" end },
            collections = {
                onShowColl = function() calls[#calls + 1] = "favorites" end,
                onShowCollList = function() calls[#calls + 1] = "collections" end,
            },
            filesearcher = { onShowFileSearch = function() calls[#calls + 1] = "search" end },
        }
        FileManager.instance = instance
        return instance
    end

    local function stack_widgets()
        local widgets = {}
        for _i, window in ipairs(UIManager._window_stack) do
            widgets[#widgets + 1] = window.widget
        end
        return widgets
    end

    it("keeps configured tab order and resolves the first enabled default", function()
        assert.are.equal("home", _G.__ZEN_UI_NAVBAR_RESOLVE_DEFAULT_TAB())
        assert.are.same({
            "home", "books", "archive", "authors", "series", "tags", "to_be_read",
            "history", "favorites", "collections", "search",
            "page_left", "page_right", "menu",
        }, { unpack(_G.__ZEN_UI_PLUGIN.config.navbar.tab_order, 1, 14) })
        assert.are.equal("Home", _G.__ZEN_UI_ACTIVE_TAB_LABEL)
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
        _G.__ZEN_UI_PLUGIN.config.navbar.show_tabs.home = false

        assert.are.equal("home", _G.__ZEN_UI_NAVBAR_RESOLVE_DEFAULT_TAB())
        assert.are.equal("home", _G.__ZEN_UI_NAVBAR_DEFAULT_TAB_ICON())
        assert.are.equal("home", _G.__ZEN_UI_NAVBAR_OPEN_DEFAULT_TAB())
        assert.are.same({ "home" }, calls)
    end)

    it("applies updated label and icon to the existing built-in Folder tab", function()
        local navbar = _G.__ZEN_UI_PLUGIN.config.navbar
        navbar.folder_label = "Novels"
        navbar.folder_icon = "library"
        navbar.default_tab = "folder"
        table.insert(navbar.tab_order, 1, "folder")
        dir_mtimes["/library/Fiction"] = 1
        local fm = make_instance()
        fm[1] = { fm.file_chooser }

        _G.__ZEN_UI_REINJECT_FM_NAVBAR()

        assert.are.equal("library", _G.__ZEN_UI_NAVBAR_DEFAULT_TAB_ICON())
        assert.is_true(_G.__ZEN_UI_NAVBAR_OPEN_TAB("folder"))
        assert.are.equal("Novels", _G.__ZEN_UI_ACTIVE_TAB_LABEL)
    end)

    it("recognizes an already-active default tab", function()
        local fm = make_instance()
        UIManager._window_stack = { { widget = { _zen_navbar_tab_id = "home" } } }
        assert.is_true(_G.__ZEN_UI_NAVBAR_IS_DEFAULT_TAB_ACTIVE())

        _G.__ZEN_UI_PLUGIN.config.navbar.default_tab = "authors"
        assert.is_false(_G.__ZEN_UI_NAVBAR_IS_DEFAULT_TAB_ACTIVE())
        assert.is_true(_G.__ZEN_UI_NAVBAR_OPEN_TAB("authors"))
        UIManager._window_stack = { { widget = { _zen_navbar_tab_id = "authors" } } }
        assert.is_true(_G.__ZEN_UI_NAVBAR_IS_DEFAULT_TAB_ACTIVE())

        _G.__ZEN_UI_PLUGIN.config.navbar.default_tab = "books"
        assert.is_false(_G.__ZEN_UI_NAVBAR_IS_DEFAULT_TAB_ACTIVE())
        FileManager.onPathChanged(fm, "/library/folder")
        UIManager._window_stack = { { widget = fm } }
        assert.is_true(_G.__ZEN_UI_NAVBAR_IS_DEFAULT_TAB_ACTIVE())

        _G.__ZEN_UI_PLUGIN.config.navbar.default_tab = "tags"
        assert.is_false(_G.__ZEN_UI_NAVBAR_IS_DEFAULT_TAB_ACTIVE())
        assert.is_true(_G.__ZEN_UI_NAVBAR_OPEN_TAB("tags"))
        UIManager._window_stack = { { widget = { _zen_navbar_tab_id = "tags" } } }
        assert.is_true(_G.__ZEN_UI_NAVBAR_IS_DEFAULT_TAB_ACTIVE())
    end)

    it("reloads and opens a file-manager-backed Library default at the root", function()
        _G.__ZEN_UI_PLUGIN.config.features.restore_library_view = true
        _G.__ZEN_UI_PLUGIN.config.navbar.default_tab = "books"
        assert.are.equal("books", _G.__ZEN_UI_NAVBAR_RESOLVE_DEFAULT_TAB())

        local fm = make_instance()
        calls = {}
        FileManager._test_next_instance = fm
        _G.__ZEN_UI_FORCE_DEFAULT_LIBRARY_TAB = true
        FileManager.showFiles(FileManager, "/library/subfolder", "/library/Book.epub")

        assert.are.same({ "base:/library:nil", "covers" }, calls)
        assert.are.equal("Library", _G.__ZEN_UI_ACTIVE_TAB_LABEL)
        assert.is_nil(fm.file_chooser._zen_needs_cover_refresh)
        assert.is_nil(_G.__ZEN_UI_FORCE_DEFAULT_LIBRARY_TAB)
    end)

    it("keeps the physical folder and focused book when restoring Reader", function()
        _G.__ZEN_UI_PLUGIN.config.features.restore_library_view = true
        local fm = make_instance()
        FileManager._test_next_instance = fm
        calls = {}

        FileManager.showFiles(FileManager,
            "/library/Fiction", "/library/Fiction/Book.epub")

        assert.are.same({
            "base:/library/Fiction:/library/Fiction/Book.epub",
        }, calls)
        assert.is_nil(_G.__ZEN_UI_FORCE_DEFAULT_LIBRARY_TAB)
    end)

    it("skips chapter-list restoration during a RAM chapter handoff", function()
        _G.__ZEN_UI_PLUGIN.config.rakuyomi = { open_on_manga_exit = true }
        local restored = 0
        _G.__ZEN_UI_RAKUYOMI = {
            _chapter_handoff_pending = true,
            openChapterListingFromFile = function() restored = restored + 1; return true end,
        }
        _G.__ZEN_UI_LIBRARY_STATE = {
            tab = "manga", force_restore = true, rakuyomi_return_file = "/data/rakuyomi/tmpfs/current.cbz",
        }
        local state = _G.__ZEN_UI_LIBRARY_STATE
        local fm = make_instance()
        FileManager._test_next_instance = fm
        calls = {}

        FileManager.showFiles(FileManager, "/library", nil)

        assert.equals(0, restored)
        assert.same({ "base:/library:nil" }, calls)
        assert.is_nil(fm.invisible)
        assert.equals(state, _G.__ZEN_UI_LIBRARY_STATE)
    end)

    it("follows Zen's exit setting when reopening Rakuyomi is disabled during reading", function()
        local opened_library, opened_chapters = 0, 0
        _G.__ZEN_UI_RAKUYOMI = {
            openLibraryView = function() opened_library = opened_library + 1; return true end,
            openChapterListingFromFile = function() opened_chapters = opened_chapters + 1; return true end,
        }
        _G.__ZEN_UI_PLUGIN.config.rakuyomi = {
            open_on_manga_exit = false, return_to_chapter_list_on_exit = true,
        }
        for _i, restore in ipairs({ false, true }) do
            _G.__ZEN_UI_PLUGIN.config.features.restore_library_view = restore
            _G.__ZEN_UI_FORCE_DEFAULT_LIBRARY_TAB = not restore or nil
            _G.__ZEN_UI_LIBRARY_STATE = {
                tab = "manga", force_restore = true, rakuyomi_return_file = "/library/chapter.cbz",
            }
            local fm = make_instance()
            FileManager._test_next_instance = fm
            calls = {}

            FileManager.showFiles(FileManager, "/library", "/library/chapter.cbz")

            assert.equals(0, opened_chapters)
            assert.equals(0, opened_library)
            assert.is_nil(_G.__ZEN_UI_LIBRARY_STATE)
            if not restore then assert.equals("home", calls[#calls]) end
        end
    end)

    it("defers Rakuyomi Home to the pending reader return callback", function()
        local opened_library = 0
        ZenSpec.replace("MangaReader", { _zen_rakuyomi_return_pending = true })
        _G.__ZEN_UI_RAKUYOMI = {
            openLibraryView = function() opened_library = opened_library + 1; return true end,
        }
        _G.__ZEN_UI_PLUGIN.config.rakuyomi = {
            open_on_manga_exit = true, return_to_chapter_list_on_exit = false,
        }
        _G.__ZEN_UI_LIBRARY_STATE = { tab = "manga", force_restore = true }
        local fm = make_instance()
        FileManager._test_next_instance = fm

        FileManager.showFiles(FileManager, "/library", "/library/chapter.cbz")

        assert.equals(0, opened_library)
        assert.is_nil(fm.invisible)
    end)

    it("keeps the Rakuyomi library and chapter-list return options when reopening is enabled", function()
        local opened_library, opened_chapters = 0, 0
        UIManager._dirty = {}
        _G.__ZEN_UI_RAKUYOMI = {
            openLibraryView = function() opened_library = opened_library + 1; return true end,
            openChapterListingFromFile = function(file)
                assert.equals("/library/chapter.cbz", file)
                opened_chapters = opened_chapters + 1
                return true
            end,
        }
        for _i, chapter_list in ipairs({ false, true }) do
            _G.__ZEN_UI_PLUGIN.config.rakuyomi = {
                open_on_manga_exit = true, return_to_chapter_list_on_exit = chapter_list,
            }
            _G.__ZEN_UI_LIBRARY_STATE = {
                tab = "manga", force_restore = true, rakuyomi_return_file = "/library/chapter.cbz",
            }
            local fm = make_instance()
            FileManager._test_next_instance = fm

            FileManager.showFiles(FileManager, "/library", "/library/chapter.cbz")

            assert.equals(1, opened_library)
            assert.equals(chapter_list and 1 or 0, opened_chapters)
            assert.is_nil(fm.invisible)
        end
    end)

    it("lets a forced default Home override saved Series state", function()
        _G.__ZEN_UI_PLUGIN.config.features.restore_library_view = true
        _G.__ZEN_UI_LIBRARY_STATE = { tab = "series", page = 2 }
        _G.__ZEN_UI_FORCE_DEFAULT_LIBRARY_TAB = true
        local fm = make_instance()
        FileManager._test_next_instance = fm
        calls = {}

        FileManager.showFiles(FileManager, "/library/Series", "/library/Series/Book.epub")

        assert.are.same({ "base:/library:nil", "home" }, calls)
        assert.is_true(fm.invisible)
        assert.is_nil(_G.__ZEN_UI_LIBRARY_STATE)
        assert.is_nil(_G.__ZEN_UI_FORCE_DEFAULT_LIBRARY_TAB)
    end)

    it("defers hidden FileManager construction for a default Home startup", function()
        _G.__ZEN_UI_PLUGIN.config.features.restore_library_view = true
        local fm = make_instance()
        FileManager.onPathChanged(fm, "/library")
        calls = {}
        measurements = {}
        FileManager._test_next_instance = fm

        FileManager.showFiles(FileManager, "/library", nil)

        assert.are.same({ "base:/library:nil", "home" }, calls)
        assert.is_true(base_observation.hidden)
        assert.are.equal("/library", base_observation.deferred.path)
        assert.is_true(fm.invisible)
        assert.is_true(fm.file_chooser._zen_needs_full_listing)
        assert.is_nil(_G.__ZEN_UI_HIDDEN_HOME_BOOTSTRAP)
        assert.is_nil(_G.__ZEN_UI_DEFER_FILEMANAGER_LISTING)
        for _i, measurement in ipairs(measurements) do
            assert.are_not.equal("Library to Home first reveal", measurement.message)
        end

        calls = {}
        assert.is_true(_G.__ZEN_UI_NAVBAR_OPEN_TAB("books"))
        assert.are.same({ "books:/library" }, calls)
        assert.is_nil(fm.invisible)
        assert.is_nil(fm.file_chooser._zen_needs_full_listing)
        assert.is_nil(fm.file_chooser._zen_hidden_home_startup)
    end)

    it("builds a Reader folder target directly without hidden Home startup", function()
        local target = "/library/Fiction"
        dir_mtimes[target] = 10
        local fm = make_instance()
        fm.file_chooser.path = target
        FileManager._test_next_instance = fm
        _G.__ZEN_UI_OPEN_TARGET_FOLDER = target
        calls = {}

        FileManager.showFiles(FileManager, "/library", "/library/Book.epub")

        assert.are.same({ "base:/library/Fiction:nil" }, calls)
        assert.are.equal(target, base_observation.target_folder)
        assert.is_nil(base_observation.hidden)
        assert.is_nil(fm.invisible)
        assert.is_nil(fm._zen_hidden_home_startup)
        assert.is_nil(fm.file_chooser._zen_hidden_home_startup)
        assert.is_nil(_G.__ZEN_UI_OPEN_TARGET_FOLDER)
        assert.are.equal("Folder", _G.__ZEN_UI_ACTIVE_TAB_LABEL)
    end)

    it("finishes deferred Home when Android restores a focused book", function()
        _G.__ZEN_UI_PLUGIN.config.features.restore_library_view = true
        local fm = make_instance()
        fm.invisible = true
        fm._zen_hidden_home_startup = true
        fm.file_chooser._zen_hidden_home_startup = true
        fm.file_chooser._zen_needs_full_listing = true
        FileManager._test_next_instance = fm
        calls = {}

        FileManager.showFiles(FileManager, "/library", "/library/Book.epub")

        assert.are.same({
            "base:/library:/library/Book.epub",
            "home",
        }, calls)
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
                    hidden = rawget(_G, "__ZEN_UI_HIDDEN_HOME_BOOTSTRAP"),
                    deferred = rawget(_G, "__ZEN_UI_DEFER_FILEMANAGER_LISTING"),
                }
            end,
        }
        local fm = {
            root_path = "/library/subfolder",
            focused_file = nil,
            _test_setup_file_chooser = file_chooser,
        }
        fm[1] = { file_chooser }
        FileManager.instance = nil

        FileManager.setupLayout(fm)

        assert.is_true(setup_observation.hidden)
        assert.are.equal("/library", setup_observation.deferred.path)
        assert.is_true(setup_observation.invisible)
        assert.are.equal("/library", fm.root_path)
        assert.is_true(fm.invisible)
        assert.is_true(fm._zen_hidden_home_startup)
        assert.is_true(file_chooser._zen_hidden_home_startup)
        assert.is_true(file_chooser._zen_needs_full_listing)
        assert.is_true(injected_update.hidden)
        assert.are.equal("/library", injected_update.deferred.path)
        assert.is_nil(_G.__ZEN_UI_HIDDEN_HOME_BOOTSTRAP)
        assert.is_nil(_G.__ZEN_UI_DEFER_FILEMANAGER_LISTING)
        assert.are.equal("Cold Home setup deferred", measurements[1].message)
        assert.are.equal("/library", measurement_detail(measurements[1], "path="))
        assert.is_true(measurement_detail(measurements[1], "listing_deferred="))
        assert.is_true(measurement_detail(measurements[1], "covers_suppressed="))
    end)

    it("keeps FileManager visible when returning to a PDF outside Library", function()
        local fm = {
            root_path = "/outside",
            focused_file = nil,
        }
        FileManager.instance = nil
        _G.__ZEN_UI_KEEP_BOOK_LOCATION = true

        FileManager.setupLayout(fm)

        assert.is_nil(fm.invisible)
        assert.is_nil(fm._zen_hidden_home_startup)
        assert.are.equal("/outside", fm.root_path)
    end)

    it("opens deferred Home below every existing startup widget without polling", function()
        local fm = make_instance()
        fm.invisible = true
        fm._zen_hidden_home_startup = true
        fm.file_chooser._zen_hidden_home_startup = true
        fm.file_chooser._zen_needs_full_listing = true
        local plugin_widget = {}
        local invisible_widget = { invisible = true }
        local lock_modal = { modal = true }
        local notification = { toast = true }
        UIManager._window_stack = {
            { widget = fm },
            { widget = plugin_widget },
            { widget = invisible_widget },
            { widget = lock_modal },
            { widget = notification },
        }
        local scheduled = {}
        UIManager.scheduleIn = function(_self, delay)
            scheduled[#scheduled + 1] = delay
        end
        home_show_callback = function()
            -- UIManager initially places a non-modal Home above non-modal widgets.
            table.insert(UIManager._window_stack, 4, { widget = home_widget })
        end
        calls = {}

        initial_reinject_callback()
        initial_reinject_callback()

        assert.are.same({ "home" }, calls)
        assert.is_true(fm._zen_default_tab_bootstrapped)
        assert.is_nil(fm._zen_default_tab_retry_fn)
        for _i, delay in ipairs(scheduled) do
            assert.are_not.equal(0.25, delay)
        end
        assert.are.same({
            fm, home_widget, plugin_widget, invisible_widget,
            lock_modal, notification,
        }, stack_widgets())
    end)

    it("preserves the top plugin widget's input state while preparing Home", function()
        local fm = make_instance()
        fm.invisible = true
        fm._zen_hidden_home_startup = true
        fm.file_chooser._zen_hidden_home_startup = true
        fm.file_chooser._zen_needs_full_listing = true
        local plugin_widget = {}
        UIManager._window_stack = {
            { widget = fm },
            { widget = plugin_widget },
        }
        device_input.disable_double_tap = false
        device_input.tap_interval_override = "plugin"
        UIManager._input_gestures_disabled = true
        local ignore_touch_states = {}
        UIManager.setIgnoreTouchInput = function(self, state)
            ignore_touch_states[#ignore_touch_states + 1] = state
            self._input_gestures_disabled = state == true
        end
        home_show_callback = function()
            table.insert(UIManager._window_stack, { widget = home_widget })
            -- Mirror UIManager:show() side effects before Zen restores the real top widget.
            device_input.disable_double_tap = true
            device_input.tap_interval_override = nil
            UIManager._input_gestures_disabled = false
            home_widget._restored_input_gestures = true
        end
        calls = {}

        initial_reinject_callback()
        initial_reinject_callback()

        assert.are.same({ "home" }, calls)
        assert.is_true(fm._zen_default_tab_bootstrapped)
        assert.are.same({ fm, home_widget, plugin_widget }, stack_widgets())
        assert.is_false(device_input.disable_double_tap)
        assert.are.equal("plugin", device_input.tap_interval_override)
        assert.is_true(UIManager._input_gestures_disabled)
        assert.is_nil(home_widget._restored_input_gestures)
        assert.are.same({ true }, ignore_touch_states)
    end)

    it("does not defer initial setupLayout when Library is the default", function()
        _G.__ZEN_UI_PLUGIN.config.navbar.default_tab = "books"
        local fm = {
            root_path = "/library/subfolder",
            _test_setup_file_chooser = { path_items = {} },
        }
        FileManager.instance = nil

        FileManager.setupLayout(fm)

        assert.is_nil(setup_observation.hidden)
        assert.is_nil(setup_observation.deferred)
        assert.is_nil(fm.invisible)
        assert.is_nil(fm._zen_hidden_home_startup)
    end)

    it("does not request another repaint after setupLayout", function()
        _G.__ZEN_UI_PLUGIN.config.navbar.default_tab = "books"
        local file_chooser = { path_items = {} }
        local fm = {
            root_path = "/library",
            _test_setup_file_chooser = file_chooser,
            { file_chooser },
        }
        FileManager.instance = fm
        local dirty_calls = 0
        UIManager.setDirty = function() dirty_calls = dirty_calls + 1 end

        FileManager.setupLayout(fm)

        assert.are.equal(0, dirty_calls)
    end)

    it("reapplies a Library default after cold-start path tracking", function()
        _G.__ZEN_UI_PLUGIN.config.navbar.default_tab = "books"
        local fm = make_instance()
        fm.file_chooser.path = "/library/Fiction"
        fm[1] = { fm.file_chooser }
        FileManager.onPathChanged(fm, fm.file_chooser.path)
        UIManager._window_stack = { { widget = fm } }
        calls = {}

        initial_reinject_callback()

        assert.are.same({ "books:/library" }, calls)
        assert.are.equal("Library", _G.__ZEN_UI_ACTIVE_TAB_LABEL)
        assert.is_true(fm._zen_default_tab_bootstrapped)
    end)

    it("defers hidden FileManager construction when restoring Home", function()
        _G.__ZEN_UI_PLUGIN.config.features.restore_library_view = true
        _G.__ZEN_UI_LIBRARY_STATE = { tab = "home", page = 2 }
        local fm = make_instance()
        calls = {}
        FileManager._test_next_instance = fm

        FileManager.showFiles(FileManager, "/library/subfolder", "/library/Book.epub")

        assert.are.same({
            "base:/library/subfolder:/library/Book.epub",
            "home",
        }, calls)
        assert.is_true(base_observation.hidden)
        assert.are.equal("/library/subfolder", base_observation.deferred.path)
        assert.is_true(fm.invisible)
        assert.is_true(fm.file_chooser._zen_needs_full_listing)

        calls = {}
        assert.is_true(_G.__ZEN_UI_NAVBAR_OPEN_TAB("books"))
        assert.are.same({ "books:/library" }, calls)
        assert.is_nil(fm.invisible)
        assert.is_nil(fm.file_chooser._zen_needs_full_listing)
    end)

    it("idle-warms only the deferred Library listing while Home remains visible", function()
        local fm = make_instance()
        fm.file_chooser._zen_needs_full_listing = true
        fm.file_chooser._zen_warm_item_table = function(_, path)
            calls[#calls + 1] = "warm:" .. path
            return { { path = "/library/Book.epub" } },
                { cache = "disk_hit", items = 42 }
        end
        fm.file_chooser._zen_warm_cover_page = function(_, items, page)
            calls[#calls + 1] = "warm_covers:" .. tostring(page) .. ":" .. #items
            return true
        end
        local scheduled = {}
        UIManager.scheduleIn = function(_self, delay, callback)
            scheduled[#scheduled + 1] = { delay = delay, callback = callback }
        end
        calls = {}

        assert.is_true(_G.__ZEN_UI_NAVBAR_OPEN_TAB("home"))
        local listing_warm
        for _i, entry in ipairs(scheduled) do
            if entry.delay == 0.9 then listing_warm = entry.callback end
        end
        assert.is_function(listing_warm)
        listing_warm()

        assert.are.same({ "home", "warm:/library", "warm_covers:1:1" }, calls)
        assert.are.equal("Hidden Library listing warmed", measurements[1].message)
        assert.are.equal("true", measurement_detail(measurements[1], "cover_page_warm="))
        assert.are.equal("scheduled",
            measurement_detail(measurements[1], "cover_page_warm_reason="))
        assert.is_true(fm.file_chooser._zen_needs_full_listing)
    end)

    it("retries hidden Library warming after a temporary Home overlay", function()
        local fm = make_instance()
        local home_on_top = false
        local warm_calls = 0
        fm.file_chooser._zen_needs_full_listing = true
        fm.file_chooser._zen_warm_item_table = function()
            warm_calls = warm_calls + 1
            return {}, { cache = "disk_hit", items = 0 }
        end
        shared.home.isActiveOnTop = function() return home_on_top end
        local scheduled = {}
        UIManager.scheduleIn = function(_self, delay, callback)
            scheduled[#scheduled + 1] = { delay = delay, callback = callback }
        end
        calls = {}

        assert.is_true(_G.__ZEN_UI_NAVBAR_OPEN_TAB("home"))
        local first_warm
        for _i, entry in ipairs(scheduled) do
            if entry.delay == 0.9 then first_warm = entry.callback end
        end
        assert.is_function(first_warm)
        first_warm()

        assert.are.equal(0, warm_calls)
        local retry = scheduled[#scheduled]
        assert.are.equal(0.5, retry.delay)
        assert.are.equal(first_warm, retry.callback)
        assert.are.equal(retry.callback, fm._zen_hidden_library_warm_fn)

        home_on_top = true
        retry.callback()

        assert.are.equal(1, warm_calls)
        assert.is_nil(fm._zen_hidden_library_warm_fn)
        local warmed
        for _i, measurement in ipairs(measurements) do
            if measurement.message == "Hidden Library listing warmed" then
                warmed = measurement
            end
        end
        assert.is_table(warmed)
    end)

    it("materializes page one under Home and reveals it without a second refresh", function()
        local fm = make_instance()
        local fc = fm.file_chooser
        local warmed_items = { { path = "/library/Book.epub", is_file = true } }
        fm.invisible = true
        fm._zen_hidden_home_startup = true
        fc.path = "/library"
        fc.page = 1
        fc.item_table = {}
        fc._zen_hidden_home_startup = true
        fc._zen_needs_full_listing = true
        dir_mtimes["/library"] = 10
        local hidden_dirty = 0
        UIManager.setDirty = function(_self, widget)
            if widget == fm then hidden_dirty = hidden_dirty + 1 end
        end
        fc._zen_warm_item_table = function(_, path)
            calls[#calls + 1] = "warm:" .. path
            return warmed_items, { cache = "disk_hit", items = 1 }
        end
        fc._zen_prepare_item_table = function(_, path, items)
            calls[#calls + 1] = "prepare:" .. path
            return items == warmed_items
        end
        fc.refreshPath = function(self)
            calls[#calls + 1] = "refresh"
            UIManager:setDirty(fm, "ui")
            self.item_table = warmed_items
            self.page = 1
            self._zen_last_item_table_cache_result = { cache = "prepared" }
        end
        fc._zen_warm_cover_page = function(_, items, page, on_complete)
            calls[#calls + 1] = "warm_covers:" .. tostring(page) .. ":" .. #items
            on_complete()
            return true
        end
        fc._zen_start_hidden_folder_prewarm = function(_, guard)
            calls[#calls + 1] = "prewarm_folders:" .. tostring(guard())
            fc._zen_hidden_folder_prewarm_state = {}
            return true, 2
        end
        fc._zen_cancel_hidden_folder_prewarm = function(_, reason, mode)
            calls[#calls + 1] = "cancel_folder_prewarm:"
                .. tostring(reason) .. ":" .. tostring(mode)
            fc._zen_hidden_folder_prewarm_state = nil
            return true
        end
        local scheduled = {}
        UIManager.scheduleIn = function(_self, delay, callback)
            scheduled[#scheduled + 1] = { delay = delay, callback = callback }
        end
        calls = {}

        assert.is_true(_G.__ZEN_UI_NAVBAR_OPEN_TAB("home"))
        local listing_warm
        for _i, entry in ipairs(scheduled) do
            if entry.delay == 0.9 then listing_warm = entry.callback end
        end
        assert.is_function(listing_warm)
        listing_warm()

        assert.are.same({
            "home", "cancel_folder_prewarm:left_home:discard",
            "warm:/library", "prepare:/library",
            "warm_covers:1:1", "refresh", "prewarm_folders:true",
        }, calls)
        assert.is_table(fc._zen_idle_materialized_library)
        assert.is_true(rawequal(warmed_items, fc.item_table))
        assert.is_true(fc._zen_needs_full_listing)
        assert.is_true(fm.invisible)
        assert.are.equal(0, hidden_dirty)

        shared.home.suspendActive = function() return true end
        UIManager._window_stack = {
            { widget = fm },
            { widget = home_widget },
        }
        local reveal_dirty
        UIManager.setDirty = function(_self, widget, mode)
            if widget and widget.invisible ~= true then
                local top = UIManager._window_stack[#UIManager._window_stack]
                reveal_dirty = { widget = widget, mode = mode, top = top and top.widget }
            end
        end
        calls = {}
        assert.is_true(_G.__ZEN_UI_NAVBAR_OPEN_TAB("books"))

        assert.are.same({
            "cancel_folder_prewarm:library_reveal:preserve",
        }, calls)
        assert.are.same({ widget = fm, mode = "ui", top = fm }, reveal_dirty)
        assert.is_true(rawequal(warmed_items, fc.item_table))
        assert.is_nil(fc._zen_idle_materialized_library)
        assert.is_nil(fc._zen_needs_full_listing)
        assert.is_nil(fc._zen_hidden_home_startup)
        assert.is_nil(fm._zen_hidden_home_startup)
        assert.is_nil(fm.invisible)
        local materialized
        for _i, measurement in ipairs(measurements) do
            if measurement.message == "Hidden Library page materialized" then
                materialized = measurement
            end
        end
        assert.is_table(materialized)
        assert.are.equal("prepared",
            measurement_detail(materialized, "listing_cache="))
        assert.are.equal(1,
            measurement_detail(materialized, "suppressed_dirty="))
    end)

    it("cancels a pending hidden Library warm when leaving Home", function()
        local fm = make_instance()
        fm.file_chooser._zen_needs_full_listing = true
        local warmed = false
        fm.file_chooser._zen_warm_item_table = function()
            warmed = true
            return {}, { cache = "miss", items = 0 }
        end
        local listing_warm
        local unscheduled
        UIManager.scheduleIn = function(_self, delay, callback)
            if delay == 0.9 then listing_warm = callback end
        end
        UIManager.unschedule = function(_self, callback)
            unscheduled = callback
        end

        assert.is_true(_G.__ZEN_UI_NAVBAR_OPEN_TAB("home"))
        assert.is_function(listing_warm)
        assert.is_true(_G.__ZEN_UI_NAVBAR_OPEN_TAB("books"))
        assert.are.equal(listing_warm, unscheduled)
        listing_warm()
        assert.is_false(warmed)
    end)

    it("cancels active page-one cover warming when leaving Home", function()
        local fm = make_instance()
        fm.file_chooser._zen_needs_full_listing = true
        local cover_warm_active = false
        local cover_warm_cancelled = 0
        fm.file_chooser._zen_warm_item_table = function()
            return { { path = "/library/Book.epub" } },
                { cache = "disk_hit", items = 1 }
        end
        fm.file_chooser._zen_warm_cover_page = function()
            cover_warm_active = true
            return true
        end
        fm.file_chooser._zen_cancel_warm_cover_page = function()
            if cover_warm_active then
                cover_warm_active = false
                cover_warm_cancelled = cover_warm_cancelled + 1
            end
        end
        local listing_warm
        UIManager.scheduleIn = function(_self, delay, callback)
            if delay == 0.9 then listing_warm = callback end
        end

        assert.is_true(_G.__ZEN_UI_NAVBAR_OPEN_TAB("home"))
        listing_warm()
        assert.is_true(cover_warm_active)

        assert.is_true(_G.__ZEN_UI_NAVBAR_OPEN_TAB("books"))
        assert.is_false(cover_warm_active)
        assert.are.equal(1, cover_warm_cancelled)
    end)

    it("reveals a retained Library page before validating it", function()
        local fm = make_instance()
        fm.file_chooser.path = "/library"
        fm.file_chooser.page = 3
        fm.file_chooser._zen_lib_mtime_snapshot = { ["/library"] = 10 }
        fm.file_chooser._zen_lib_mtime_snapshot_at = os.clock()
        local cover_resume_calls = 0
        local status_updates = 0
        fm.file_chooser._zen_resume_visible_cover_work = function()
            cover_resume_calls = cover_resume_calls + 1
            return true
        end
        fm._updateStatusBar = function()
            status_updates = status_updates + 1
        end
        dir_mtimes["/library"] = 10

        local next_ticks = {}
        UIManager.nextTick = function(_self, callback)
            next_ticks[#next_ticks + 1] = callback
        end

        assert.is_true(_G.__ZEN_UI_NAVBAR_OPEN_TAB("home"))
        assert.are.equal(0, #next_ticks)
        calls = {}

        assert.is_true(_G.__ZEN_UI_NAVBAR_OPEN_TAB("books"))
        assert.are.same({}, calls)
        assert.are.equal(3, fm.file_chooser.page)
        assert.are.equal(1, cover_resume_calls)
        assert.are.equal(1, #next_ticks)

        table.remove(next_ticks, 1)()
        assert.are.same({}, calls)
        assert.is_nil(fm.file_chooser._zen_home_retained_library)
        assert.are.equal(0, dir_scan_calls)
        assert.are.equal(0, status_updates)
        assert.are.equal("Home to Library first reveal", measurements[1].message)
        assert.are.equal("Home to Library validation completed", measurements[2].message)
        assert.are.equal("skipped",
            measurement_detail(measurements[2], "recursive_validation="))
    end)

    it("routes Back from a live Home overlay through Library validation", function()
        local fm = make_instance()
        fm.file_chooser.path = "/library"
        fm.file_chooser.page = 2
        local cover_resume_calls = 0
        fm.file_chooser._zen_resume_visible_cover_work = function()
            cover_resume_calls = cover_resume_calls + 1
            return true
        end
        local home_menu
        home_show_callback = function(inject)
            local body = {
                dimen = { w = 800, h = 560 },
                inner_dimen = { w = 800, h = 560 },
                resetLayout = function() end,
            }
            home_menu = {
                name = "home",
                dimen = { w = 800, h = 600 },
                inner_dimen = { w = 800, h = 600 },
                close_callback = function() calls[#calls + 1] = "home_close" end,
                [1] = body,
            }
            inject(home_menu, "home")
        end

        assert.is_true(_G.__ZEN_UI_NAVBAR_OPEN_TAB("home"))
        assert.is_table(home_menu)
        calls = {}

        assert.is_true(home_menu:onBack())
        assert.are.same({ "home_close" }, calls)
        assert.are.equal("Library", _G.__ZEN_UI_ACTIVE_TAB_LABEL)
        assert.are.equal(1, cover_resume_calls)
        assert.is_nil(fm.file_chooser._zen_home_retained_library)
    end)

    it("re-stats known subdirs when the Library root is untouched", function()
        local fm = make_instance()
        fm.file_chooser.path = "/library"
        fm.file_chooser.page = 2
        fm.file_chooser._zen_lib_mtime_snapshot = {
            ["/library"] = 10,
            ["/library/sub"] = 20,
        }
        fm.file_chooser._zen_lib_mtime_subdirs = { "/library/sub" }
        fm.file_chooser._zen_lib_mtime_snapshot_at = os.clock() - 31
        fm.file_chooser._zen_invalidate_item_table_path = function(_, path)
            calls[#calls + 1] = "invalidate:" .. path
        end
        dir_mtimes["/library"] = 10
        dir_mtimes["/library/sub"] = 20
        dir_entries["/library"] = { "sub" }

        local next_ticks = {}
        UIManager.nextTick = function(_self, callback)
            next_ticks[#next_ticks + 1] = callback
        end
        assert.is_true(_G.__ZEN_UI_NAVBAR_OPEN_TAB("home"))
        dir_mtimes["/library/sub"] = 21
        calls = {}

        assert.is_true(_G.__ZEN_UI_NAVBAR_OPEN_TAB("books"))
        assert.are.same({}, calls)
        table.remove(next_ticks, 1)()
        assert.are.same({ "invalidate:/library", "books:/library" }, calls)
        assert.are.equal("re-statted",
            measurement_detail(measurements[2], "recursive_validation="))
        assert.are.equal("true", measurement_detail(measurements[2], "listing_changed="))
        assert.are.equal(0, dir_scan_calls)
    end)

    it("refreshes after first reveal when recursive Library validation changes", function()
        local fm = make_instance()
        fm.file_chooser.path = "/library"
        fm.file_chooser.page = 2
        fm.file_chooser._zen_lib_mtime_snapshot = {
            ["/library"] = 10,
            ["/library/sub"] = 20,
        }
        fm.file_chooser._zen_invalidate_item_table_path = function(_, path)
            calls[#calls + 1] = "invalidate:" .. path
        end
        dir_mtimes["/library"] = 10
        dir_mtimes["/library/sub"] = 20
        dir_entries["/library"] = { "sub" }

        local next_ticks = {}
        UIManager.nextTick = function(_self, callback)
            next_ticks[#next_ticks + 1] = callback
        end
        assert.is_true(_G.__ZEN_UI_NAVBAR_OPEN_TAB("home"))
        dir_mtimes["/library/sub"] = 21
        calls = {}

        assert.is_true(_G.__ZEN_UI_NAVBAR_OPEN_TAB("books"))
        assert.are.same({}, calls)
        table.remove(next_ticks, 1)()
        assert.are.same({ "invalidate:/library", "books:/library" }, calls)
        assert.are.equal("scanned",
            measurement_detail(measurements[2], "recursive_validation="))
        assert.are.equal("true", measurement_detail(measurements[2], "listing_changed="))
        assert.are.equal("true", measurement_detail(measurements[2], "refreshed="))
    end)

    it("checks the flat listing cache when revealing a retained Library", function()
        local fm = make_instance()
        local fc = fm.file_chooser
        fc.path = "/library"
        fc.page = 2
        fc._zen_lib_mtime_snapshot = { ["/library"] = 10 }
        fc._zen_lib_mtime_snapshot_at = os.clock()
        dir_mtimes["/library"] = 10
        _G.__ZEN_UI_PLUGIN.config.browser_flat_view = { enabled = true }
        local next_ticks = {}
        UIManager.nextTick = function(_self, callback)
            next_ticks[#next_ticks + 1] = callback
        end
        assert.is_true(_G.__ZEN_UI_NAVBAR_OPEN_TAB("home"))
        local cache_state = "memory_hit"
        fc._zen_warm_item_table = function(_self, path)
            calls[#calls + 1] = "warm:" .. path
            return { { path = "/library/Author/Series/Title/New.epub" } }, { cache = cache_state }
        end
        calls = {}

        assert.is_true(_G.__ZEN_UI_NAVBAR_OPEN_TAB("books"))
        assert.are.same({}, calls)
        table.remove(next_ticks, 1)()
        assert.are.same({ "warm:/library" }, calls)
        assert.are.equal("false", measurement_detail(measurements[2], "refreshed="))
        while #next_ticks > 0 do table.remove(next_ticks, 1)() end

        assert.is_true(_G.__ZEN_UI_NAVBAR_OPEN_TAB("home"))
        while #next_ticks > 0 do table.remove(next_ticks, 1)() end
        cache_state = "miss"
        calls = {}
        assert.is_true(_G.__ZEN_UI_NAVBAR_OPEN_TAB("books"))
        while #next_ticks > 0 do table.remove(next_ticks, 1)() end
        assert.are.same({ "warm:/library", "books:/library" }, calls)
        assert.are.equal("true", measurement_detail(measurements[#measurements], "refreshed="))
    end)

    it("ignores sidecar directories during recursive Library validation", function()
        local fm = make_instance()
        fm.file_chooser.path = "/library"
        fm.file_chooser.page = 2
        fm.file_chooser._zen_lib_mtime_snapshot = { ["/library"] = 10 }
        dir_mtimes["/library"] = 10
        dir_mtimes["/library/Book.sdr"] = 20
        dir_entries["/library"] = { "Book.sdr" }

        local next_ticks = {}
        UIManager.nextTick = function(_self, callback)
            next_ticks[#next_ticks + 1] = callback
        end
        assert.is_true(_G.__ZEN_UI_NAVBAR_OPEN_TAB("home"))
        dir_mtimes["/library/Book.sdr"] = 21
        calls = {}

        assert.is_true(_G.__ZEN_UI_NAVBAR_OPEN_TAB("books"))
        table.remove(next_ticks, 1)()
        assert.are.same({}, calls)
        assert.are.equal(1, dir_scan_calls)
    end)

    it("rebuilds before reveal when retained Library sorting changed", function()
        local fm = make_instance()
        fm.file_chooser.path = "/library"
        fm.file_chooser.page = 2
        dir_mtimes["/library"] = 10
        local next_ticks = {}
        UIManager.nextTick = function(_self, callback)
            next_ticks[#next_ticks + 1] = callback
        end

        assert.is_true(_G.__ZEN_UI_NAVBAR_OPEN_TAB("home"))
        _G.G_reader_settings:saveSetting("collate", "date")
        calls = {}

        assert.is_true(_G.__ZEN_UI_NAVBAR_OPEN_TAB("books"))
        assert.are.same({ "books:/library" }, calls)
    end)

    it("rebuilds before reveal when Calibre changed the retained Library", function()
        local fm = make_instance()
        local fc = fm.file_chooser
        fc.path = "/library"
        fc.page = 2
        dir_mtimes["/library"] = 10
        UIManager.nextTick = function() end
        local calibre_changed = false
        fc._zen_item_table_calibre_changed = function(_self, path)
            return path == "/library" and calibre_changed
        end

        assert.is_true(_G.__ZEN_UI_NAVBAR_OPEN_TAB("home"))
        calibre_changed = true
        calls = {}

        assert.is_true(_G.__ZEN_UI_NAVBAR_OPEN_TAB("books"))
        assert.are.same({ "books:/library" }, calls)
    end)

    it("dispatches persistent tabs to their intended library views and tracks active state", function()
        make_instance()
        for _i, id in ipairs({ "home", "authors", "series", "tags", "to_be_read" }) do
            assert.is_true(_G.__ZEN_UI_NAVBAR_OPEN_TAB(id))
            assert.are.equal(id == "to_be_read" and "To Be Read" or id:gsub("^%l", string.upper),
                _G.__ZEN_UI_ACTIVE_TAB_LABEL)
        end
        assert.are.same({ "home", "authors", "series", "tags", "to_be_read" }, calls)
    end)

    it("opens the configured folder and highlights its full subtree only", function()
        local fm = make_instance()
        dir_mtimes["/library/Fiction"] = 10
        calls = {}

        assert.is_true(_G.__ZEN_UI_NAVBAR_OPEN_TAB("folder"))
        assert.are.same({ "books:/library/Fiction" }, calls)
        assert.are.equal("Folder", _G.__ZEN_UI_ACTIVE_TAB_LABEL)

        FileManager.onPathChanged(fm, "/library/Fiction/Series")
        assert.are.equal("Folder", _G.__ZEN_UI_ACTIVE_TAB_LABEL)

        FileManager.onPathChanged(fm, "/library/Fictional")
        assert.are.equal("Library", _G.__ZEN_UI_ACTIVE_TAB_LABEL)
    end)

    it("routes archive folder shortcuts through the Archive tab", function()
        make_instance()
        calls = {}

        assert.is_true(_G.__ZEN_UI_NAVBAR_OPEN_FOLDER("/archive"))

        assert.are.same({ "books:/archive" }, calls)
        assert.are.equal("Archive", _G.__ZEN_UI_ACTIVE_TAB_LABEL)
        assert.are.equal("/archive", FileManager.instance.file_chooser._zen_direct_archive_root)
    end)

    it("rescans a retained Archive listing once after an archive change", function()
        local fm = make_instance()
        local fc = fm.file_chooser
        fc.path = "/archive"
        fc.refreshPath = function() calls[#calls + 1] = "refresh_archive" end
        fc.onGotoPage = function() calls[#calls + 1] = "redraw_archive" end
        _G.__ZEN_UI_ARCHIVE_LISTING_DIRTY = true
        calls = {}

        assert.is_true(_G.__ZEN_UI_NAVBAR_OPEN_TAB("archive"))
        assert.is_nil(_G.__ZEN_UI_ARCHIVE_LISTING_DIRTY)
        assert.is_true(_G.__ZEN_UI_NAVBAR_OPEN_TAB("archive"))

        assert.are.same({ "refresh_archive", "redraw_archive" }, calls)
    end)

    it("resumes deferred covers when Archive replaces a visible Home startup", function()
        local fm = make_instance()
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
            calls[#calls + 1] = "books:" .. path
            suspended_cover_jobs = 2
        end
        calls = {}

        assert.is_true(_G.__ZEN_UI_NAVBAR_OPEN_TAB("archive"))

        assert.are.same({ "books:/archive" }, calls)
        assert.is_nil(fm._zen_hidden_home_startup)
        assert.is_nil(fc._zen_hidden_home_startup)
        assert.are.equal(1, cover_resume_calls)
    end)

    it("keeps Library active when Folder contains the library root", function()
        local fm = make_instance()
        _G.__ZEN_UI_PLUGIN.config.navbar.folder_path = "/"
        dir_mtimes["/"] = 10
        fm.file_chooser.changeToPath = function(self, path)
            self.path = path
            FileManager.onPathChanged(fm, path)
        end

        assert.is_true(_G.__ZEN_UI_NAVBAR_OPEN_TAB("folder"))
        assert.are.equal("Folder", _G.__ZEN_UI_ACTIVE_TAB_LABEL)
        assert.is_true(_G.__ZEN_UI_NAVBAR_OPEN_TAB("books"))
        assert.are.equal("Library", _G.__ZEN_UI_ACTIVE_TAB_LABEL)
    end)

    it("builds the configured folder when the hidden Home listing is still deferred", function()
        local fm = make_instance()
        local fc = fm.file_chooser
        local rendered_paths = {}
        _G.__ZEN_UI_PLUGIN.config.navbar.folder_path = "/library"
        fm.invisible = true
        fm._zen_hidden_home_startup = true
        fc.path = "/library"
        fc._zen_hidden_home_startup = true
        fc._zen_needs_full_listing = true
        fc.refreshPath = function(self)
            assert.is_true(fm.invisible)
            calls[#calls + 1] = "refresh:" .. self.path
            self.item_table = { { path = "/library/Book.epub" } }
        end
        fc.onGotoPage = function(_, page)
            calls[#calls + 1] = "page:" .. page
        end
        UIManager._window_stack = {
            { widget = fm },
            { widget = home_widget },
        }
        UIManager.setDirty = function(_self, widget, mode)
            if widget == nil and mode == "partial" then page_refreshes = page_refreshes + 1 end
            if widget == fm and widget.invisible ~= true then
                rendered_paths[#rendered_paths + 1] = fc.path
            end
        end
        calls = {}

        assert.is_true(_G.__ZEN_UI_NAVBAR_OPEN_TAB("folder"))

        assert.are.same({ "refresh:/library" }, calls)
        assert.is_nil(fm.invisible)
        assert.is_nil(fm._zen_hidden_home_startup)
        assert.is_nil(fc._zen_hidden_home_startup)
        assert.is_nil(fc._zen_needs_full_listing)
        assert.are.equal("Folder", _G.__ZEN_UI_ACTIVE_TAB_LABEL)
        assert.are.same({ "/library" }, rendered_paths)
        assert.are.equal(1, page_refreshes)
    end)

    it("keeps Folder active when FileChooser canonicalizes its configured path", function()
        local fm = make_instance()
        _G.__ZEN_UI_PLUGIN.config.navbar.folder_path = "/alias/Fiction/"
        real_paths["/alias/Fiction/"] = "/library/Fiction"
        real_paths["/alias/Fiction"] = "/library/Fiction"
        dir_mtimes["/library/Fiction"] = 10
        calls = {}

        assert.is_true(_G.__ZEN_UI_NAVBAR_OPEN_TAB("folder"))
        assert.are.same({ "books:/library/Fiction" }, calls)

        FileManager.onPathChanged(fm, "/library/Fiction/Series")
        assert.are.equal("Folder", _G.__ZEN_UI_ACTIVE_TAB_LABEL)
    end)

    it("routes a navbar Open folder action through Folder tab navigation", function()
        local fm = make_instance()
        local fc = fm.file_chooser
        fm[1] = { fc }
        fm.invisible = true
        fm._zen_hidden_home_startup = true
        fc.path = "/library"
        fc._zen_hidden_home_startup = true
        fc._zen_needs_full_listing = true
        fc.changeToPath = function(self, path)
            calls[#calls + 1] = "books:" .. path
            self.path = path
            FileManager.onPathChanged(fm, path)
        end
        local navbar_config = _G.__ZEN_UI_PLUGIN.config.navbar
        navbar_config.custom_tabs = {{
            id = "ct_folder",
            type = "action",
            label = "Sci-Fi",
            icon = "tab_folder",
            action = { zen_ui_show_folder = "/library/SciFi" },
        }}
        navbar_config.show_tabs.ct_folder = true
        navbar_config.tab_order = { "home", "ct_folder" }
        dir_mtimes["/library/SciFi"] = 10
        _G.__ZEN_UI_REINJECT_FM_NAVBAR()
        calls = {}

        assert.is_true(_G.__ZEN_UI_NAVBAR_OPEN_TAB("ct_folder"))

        assert.are.same({ "books:/library/SciFi" }, calls)
        assert.are.equal(0, #dispatcher_executions)
        assert.are.equal("/library/SciFi", fc.path)
        assert.is_nil(fm.invisible)
        assert.is_nil(fm._zen_hidden_home_startup)
        assert.is_nil(fc._zen_hidden_home_startup)
        assert.is_nil(fc._zen_needs_full_listing)
        assert.are.equal("Sci-Fi", _G.__ZEN_UI_ACTIVE_TAB_LABEL)

        FileManager.onPathChanged(fm, "/library/SciFi/Series")
        assert.are.equal("Sci-Fi", _G.__ZEN_UI_ACTIVE_TAB_LABEL)
    end)

    it("opens independently configured folder tabs and tracks each destination", function()
        local fm = make_instance()
        local fc = fm.file_chooser
        fm[1] = { fc }
        fc.changeToPath = function(self, path)
            calls[#calls + 1] = "books:" .. path
            self.path = path
            FileManager.onPathChanged(fm, path)
        end
        local navbar_config = _G.__ZEN_UI_PLUGIN.config.navbar
        navbar_config.custom_tabs = {
            { id = "ct_fiction", type = "folder", folder = "/library/Fiction",
                label = "Fiction", icon = "tab_folder" },
            { id = "ct_nonfiction", type = "folder", folder = "/library/Nonfiction",
                label = "Nonfiction", icon = "tab_folder" },
        }
        navbar_config.show_tabs.ct_fiction = true
        navbar_config.show_tabs.ct_nonfiction = true
        navbar_config.tab_order = { "home", "ct_fiction", "ct_nonfiction" }
        dir_mtimes["/library/Fiction"] = 10
        dir_mtimes["/library/Nonfiction"] = 10
        _G.__ZEN_UI_REINJECT_FM_NAVBAR()
        calls = {}

        assert.is_true(_G.__ZEN_UI_NAVBAR_OPEN_TAB("ct_fiction"))
        assert.is_true(_G.__ZEN_UI_NAVBAR_OPEN_TAB("ct_nonfiction"))

        assert.are.same({
            "books:/library/Fiction",
            "books:/library/Nonfiction",
        }, calls)
        assert.are.equal("Nonfiction", _G.__ZEN_UI_ACTIVE_TAB_LABEL)
        FileManager.onPathChanged(fm, "/library/Nonfiction/History")
        assert.are.equal("Nonfiction", _G.__ZEN_UI_ACTIVE_TAB_LABEL)
    end)

    it("opens a specific tag for non-navbar destination buttons", function()
        make_instance()
        calls = {}

        assert.is_true(_G.__ZEN_UI_NAVBAR_OPEN_TAG("Science"))

        assert.are.same({ "tag:Science:tags" }, calls)
        assert.are.equal("Tags", _G.__ZEN_UI_ACTIVE_TAB_LABEL)
    end)

    it("reveals a deferred FileManager for tabs configured as folder destinations", function()
        local fm = make_instance()
        local fc = fm.file_chooser
        _G.__ZEN_UI_PLUGIN.config.navbar.folder_path = "/library"
        _G.__ZEN_UI_PLUGIN.config.navbar.manga_action = "folder"
        _G.__ZEN_UI_PLUGIN.config.navbar.manga_folder = "/library/Manga"
        dir_mtimes["/library/Manga"] = 10
        fm.invisible = true
        fm._zen_hidden_home_startup = true
        fc._zen_hidden_home_startup = true
        fc._zen_needs_full_listing = true
        fc.changeToPath = function(self, path)
            calls[#calls + 1] = "books:" .. path
            self.path = path
            FileManager.onPathChanged(fm, path)
        end
        UIManager._window_stack = {
            { widget = fm },
            { widget = home_widget },
        }
        calls = {}

        assert.is_true(_G.__ZEN_UI_NAVBAR_OPEN_TAB("manga"))

        assert.are.same({ "books:/library/Manga" }, calls)
        assert.is_nil(fm.invisible)
        assert.is_nil(fm._zen_hidden_home_startup)
        assert.is_nil(fc._zen_hidden_home_startup)
        assert.is_nil(fc._zen_needs_full_listing)
        assert.are.equal("Manga", _G.__ZEN_UI_ACTIVE_TAB_LABEL)
        assert.are.equal(1, page_refreshes)
    end)

    it("handles a cold Folder tap from the live Home navbar", function()
        local fm = make_instance()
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
            calls[#calls + 1] = "refresh:" .. self.path
            self.item_table = { { path = "/library/Book.epub" } }
        end
        fc.changeToPath = function(self, path)
            calls[#calls + 1] = "books:" .. path
            self.path = path
            FileManager.onPathChanged(fm, path)
        end
        fc.onGotoPage = function(_, page)
            calls[#calls + 1] = "page:" .. page
        end
        fc._zen_discard_prepared_item_table = function()
            calls[#calls + 1] = "discard_prepared"
        end
        dir_mtimes["/library/Fiction"] = 10
        local navbar_config = _G.__ZEN_UI_PLUGIN.config.navbar
        navbar_config.tab_order = { "home", "folder" }
        UIManager.setDirty = function(_self, widget, mode)
            if widget == nil and mode == "partial" then page_refreshes = page_refreshes + 1 end
            if (widget == fm or widget == wrapper) and widget.invisible ~= true then
                rendered_paths[#rendered_paths + 1] = fc.path
            end
        end

        local home_menu
        home_show_callback = function(inject)
            home_menu = {
                name = "home",
                dimen = { w = 800, h = 600 },
                inner_dimen = { w = 800, h = 600 },
                close_callback = function() calls[#calls + 1] = "home_close" end,
                [1] = {
                    dimen = { w = 800, h = 560 },
                    inner_dimen = { w = 800, h = 560 },
                    resetLayout = function() end,
                },
            }
            inject(home_menu, "home")
        end

        assert.is_true(_G.__ZEN_UI_NAVBAR_OPEN_TAB("home"))
        local navbar = home_menu[1][1][2]
        calls = {}

        assert.is_true(navbar:onTapNavBar(nil, { pos = { x = 600, y = 1 } }))

        assert.are.same({
            "home_close",
            "discard_prepared",
            "books:/library/Fiction",
            "discard_prepared",
        }, calls)
        assert.are.equal("/library/Fiction", fc.path)
        assert.is_nil(fm.invisible)
        assert.is_nil(fm._zen_hidden_home_startup)
        assert.is_nil(fc._zen_hidden_home_startup)
        assert.is_nil(wrapper.invisible)
        assert.is_nil(wrapper._zen_hidden_home_startup)
        assert.are.equal("Folder", _G.__ZEN_UI_ACTIVE_TAB_LABEL)
        assert.are.same({ "/library/Fiction" }, rendered_paths)
        assert.are.equal(2, page_refreshes)

        local filemanager_navbar = fm[1][1][2]
        calls = {}
        assert.is_true(filemanager_navbar:onTapNavBar(nil, { pos = { x = 600, y = 1 } }))
        assert.are.same({ "page:1", "discard_prepared" }, calls)
        assert.are.equal("Folder", _G.__ZEN_UI_ACTIVE_TAB_LABEL)
    end)

    it("falls back to a usable Library when a configured folder is missing", function()
        local fm = make_instance()
        local fc = fm.file_chooser
        _G.__ZEN_UI_PLUGIN.config.navbar.manga_action = "folder"
        _G.__ZEN_UI_PLUGIN.config.navbar.manga_folder = "/library/Missing"
        fm.invisible = true
        fm._zen_hidden_home_startup = true
        fc._zen_hidden_home_startup = true
        fc._zen_needs_full_listing = true
        calls = {}

        assert.is_true(_G.__ZEN_UI_NAVBAR_OPEN_TAB("manga"))

        assert.are.same({ "books:/library" }, calls)
        assert.is_nil(fm.invisible)
        assert.is_nil(fm._zen_hidden_home_startup)
        assert.is_nil(fc._zen_hidden_home_startup)
        assert.is_nil(fc._zen_needs_full_listing)
        assert.are.equal("Library", _G.__ZEN_UI_ACTIVE_TAB_LABEL)
        assert.are.equal(1, page_refreshes)
    end)

    it("does not reopen the navbar page already on top", function()
        make_instance()
        UIManager._window_stack = {
            { widget = { _zen_navbar_tab_id = "authors" } },
        }

        assert.is_true(_G.__ZEN_UI_NAVBAR_OPEN_TAB("authors"))
        assert.are.same({}, calls)
        assert.are.equal(0, page_refreshes)
    end)

    it("refreshes the active Library without dropping its cache when its icon is tapped", function()
        local fm = make_instance()
        local fc = fm.file_chooser
        fc.path = "/library"
        fc._zen_invalidate_item_table_path = function(_self, path)
            calls[#calls + 1] = "invalidate:" .. path
        end
        fc.refreshPath = function() calls[#calls + 1] = "refresh" end
        UIManager._window_stack = { { widget = fm } }

        assert.is_true(_G.__ZEN_UI_NAVBAR_OPEN_TAB("books"))

        assert.are.same({ "refresh" }, calls)
        assert.are.equal(1, page_refreshes)
    end)

    it("keeps the Library listing cache when switching from another tab", function()
        local fm = make_instance()
        local fc = fm.file_chooser
        fc.path = "/library"
        fc._zen_invalidate_item_table_path = function(_self, path)
            calls[#calls + 1] = "invalidate:" .. path
        end
        fc.refreshPath = function() calls[#calls + 1] = "refresh" end
        package.loaded["common/utils"].closeWidgetsAbove = function(anchor)
            while UIManager._window_stack[#UIManager._window_stack].widget ~= anchor do
                table.remove(UIManager._window_stack)
            end
        end
        UIManager._window_stack = {
            { widget = fm }, { widget = { _zen_navbar_tab_id = "authors" } },
        }
        fc._zen_folder_aggregate_cache = { values = {}, order = {} }

        assert.is_true(_G.__ZEN_UI_NAVBAR_OPEN_TAB("books"))

        assert.are.same({ "refresh" }, calls)
        assert.is_nil(fc._zen_folder_aggregate_cache)
    end)

    it("refreshes every navbar page switch, including Authors to Library and Home", function()
        local fm = make_instance()
        UIManager._window_stack = { { widget = fm } }
        home_widget._zen_navbar_tab_id = "home"
        shared.home.isActiveOnTop = function()
            local top = UIManager._window_stack[#UIManager._window_stack]
            return top and top.widget == home_widget
        end
        shared.home.showHomeView = function()
            UIManager._window_stack = { { widget = fm }, { widget = home_widget } }
        end
        shared.group_view.showAuthorsView = function()
            UIManager._window_stack = {
                { widget = fm }, { widget = { _zen_navbar_tab_id = "authors" } },
            }
        end
        package.loaded["common/utils"].closeWidgetsAbove = function(anchor)
            while UIManager._window_stack[#UIManager._window_stack].widget ~= anchor do
                table.remove(UIManager._window_stack)
            end
        end
        local refreshes = 0
        UIManager.setDirty = function(_self, widget, mode, region)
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
            assert.is_true(_G.__ZEN_UI_NAVBAR_OPEN_TAB(id))
            assert.are.equal(index, refreshes)
        end
        assert.is_true(_G.__ZEN_UI_NAVBAR_OPEN_TAB("menu"))
        assert.are.equal(#tabs, refreshes)
        assert.is_true(_G.__ZEN_UI_NAVBAR_OPEN_TAB("home"))
        assert.are.equal(#tabs + 1, refreshes)
        assert.is_true(_G.__ZEN_UI_NAVBAR_OPEN_TAB("home"))
        assert.are.equal(#tabs + 1, refreshes)
    end)

    it("refreshes Authors to retained Home through touch and keyboard navigation", function()
        device_has_keys = true
        _G.__ZEN_UI_PLUGIN.config.navbar.tab_order = { "home", "authors" }
        local fm = make_instance()
        home_widget._zen_navbar_tab_id = "home"
        UIManager._window_stack = { { widget = fm }, { widget = home_widget } }
        shared.home.isActiveOnTop = function()
            return UIManager._window_stack[#UIManager._window_stack].widget == home_widget
        end
        local authors_menu
        shared.group_view.showAuthorsView = function(inject)
            authors_menu = {
                name = "authors",
                dimen = { w = 800, h = 600 },
                inner_dimen = { w = 800, h = 600 },
                close_callback = function()
                    assert.are.equal(authors_menu, table.remove(UIManager._window_stack).widget)
                end,
                [1] = {
                    dimen = { w = 800, h = 560 },
                    inner_dimen = { w = 800, h = 560 },
                    resetLayout = function() end,
                },
            }
            table.insert(UIManager._window_stack, { widget = authors_menu })
            inject(authors_menu, "authors")
        end
        local refreshes = 0
        UIManager.setDirty = function(_self, widget, mode)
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
            assert.is_true(_G.__ZEN_UI_NAVBAR_OPEN_TAB("authors"))
            refreshes, page_refreshes = 0, 0
            activate()
            assert.are.equal(home_widget, UIManager._window_stack[#UIManager._window_stack].widget)
            assert.are.equal(1, refreshes)
            assert.is_true(_G.__ZEN_UI_NAVBAR_OPEN_TAB("home"))
            assert.are.equal(1, refreshes)
        end
    end)

    it("opens a custom tag tab directly in that tag's detail view", function()
        local navbar = _G.__ZEN_UI_PLUGIN.config.navbar
        navbar.custom_tabs = {
            { id = "ct_tag", type = "tag", tag = "Science", label = "Science" },
        }
        navbar.show_tabs.ct_tag = true
        table.insert(navbar.tab_order, "ct_tag")
        local fm = make_instance()
        fm[1] = { fm.file_chooser }
        _G.__ZEN_UI_REINJECT_FM_NAVBAR()
        calls = {}

        assert.is_true(_G.__ZEN_UI_NAVBAR_OPEN_TAB("ct_tag"))
        assert.are.same({ "tag:Science:ct_tag" }, calls)
        assert.are.equal("Science", _G.__ZEN_UI_ACTIVE_TAB_LABEL)
    end)

    it("opens a custom status tab directly in that status view", function()
        local navbar = _G.__ZEN_UI_PLUGIN.config.navbar
        navbar.custom_tabs = {
            { id = "ct_finished", type = "status", status = "complete",
                label = "Finished" },
        }
        navbar.show_tabs.ct_finished = true
        table.insert(navbar.tab_order, "ct_finished")
        local fm = make_instance()
        fm[1] = { fm.file_chooser }
        local status_menu = {
            name = "status_detail",
            page = 3,
            dimen = { w = 800, h = 600 },
            inner_dimen = { w = 800, h = 600 },
            border_size = 0,
            close_callback = function() calls[#calls + 1] = "status_closed" end,
            updateItems = function() calls[#calls + 1] = "status_reset" end,
            [1] = {
                dimen = { w = 800, h = 560 },
                inner_dimen = { w = 800, h = 560 },
                resetLayout = function() end,
            },
        }
        shared.group_view.showStatusView = function(status, label, inject, tab_id)
            calls[#calls + 1] = table.concat({
                "status", status, label, tab_id,
            }, ":")
            inject(status_menu, tab_id)
        end
        _G.__ZEN_UI_REINJECT_FM_NAVBAR()
        page_refreshes = 0
        calls = {}

        assert.is_true(_G.__ZEN_UI_NAVBAR_OPEN_TAB("ct_finished"))
        assert.same({ "status:complete:Finished:ct_finished" }, calls)
        assert.are.equal("Finished", _G.__ZEN_UI_ACTIVE_TAB_LABEL)
        assert.are.equal(1, page_refreshes)

        local status_navbar = status_menu[1][1][2]
        status_navbar.getTappedTabId = function() return "ct_finished" end
        calls = {}
        assert.is_true(status_navbar:onTapNavBar(nil, { pos = { x = 400, y = 1 } }))
        assert.are.equal(1, status_menu.page)
        assert.are.same({ "status_reset" }, calls)
        assert.are.equal(2, page_refreshes)
        assert.is_true(status_navbar:onTapNavBar(nil, { pos = { x = 400, y = 1 } }))
        assert.are.equal(2, page_refreshes)
    end)

    it("launches available native menu tabs and retains unavailable ones", function()
        local navbar = _G.__ZEN_UI_PLUGIN.config.navbar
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
        local fm = make_instance()
        fm[1] = { fm.file_chooser }
        _G.__ZEN_UI_REINJECT_FM_NAVBAR()

        assert.is_true(_G.__ZEN_UI_NAVBAR_OPEN_TAB("ct_network"))
        assert.are.same({ "network:filemanager" }, native_launches)

        native_available = false
        _G.__ZEN_UI_REINJECT_FM_NAVBAR()
        assert.is_true(_G.__ZEN_UI_NAVBAR_OPEN_TAB("ct_network"))
        assert.are.same({ "network:filemanager" }, native_launches)
    end)

    it("does not repaint the covered file manager for overlay tabs", function()
        local fm = make_instance()
        local dirty = {}
        UIManager.setDirty = function(_self, widget, mode)
            dirty[#dirty + 1] = { widget = widget, mode = mode }
        end

        assert.is_true(_G.__ZEN_UI_NAVBAR_OPEN_TAB("authors"))
        for _i, entry in ipairs(dirty) do
            assert.are_not.equal(fm, entry.widget)
        end

        assert.is_true(_G.__ZEN_UI_NAVBAR_OPEN_TAB("books"))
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
        UIManager.scheduleIn = function(_self, delay, callback)
            scheduled[#scheduled + 1] = { delay = delay, callback = callback }
        end
        ZenSpec.replace("bookinfomanager", {
            isExtractingInBackground = function() return false end,
        })
        ZenSpec.replace("common/db_bookinfo", {
            getGroupedByAuthor = function() warmed[#warmed + 1] = "authors" end,
            getGroupedBySeries = function() warmed[#warmed + 1] = "series" end,
            getGroupedByTags = function() warmed[#warmed + 1] = "tags" end,
        })

        assert.is_true(_G.__ZEN_UI_NAVBAR_OPEN_TAB("home"))
        assert.are.equal(0.75, scheduled[1].delay)
        while #scheduled > 0 do
            table.remove(scheduled, 1).callback()
        end

        assert.are.same({ "authors", "series", "tags" }, warmed)
    end)

    it("does not prewarm group tabs on constrained devices", function()
        local scheduled = {}
        allow_group_prewarm = false
        UIManager.scheduleIn = function(_self, delay, callback)
            scheduled[#scheduled + 1] = { delay = delay, callback = callback }
        end

        assert.is_true(_G.__ZEN_UI_NAVBAR_OPEN_TAB("home"))
        assert.are.same({}, scheduled)
    end)

    it("resets strip pages when Home is already on top", function()
        make_instance()
        shared.home.isActiveOnTop = function() return true end
        shared.home.resetStripPages = function() calls[#calls + 1] = "reset_strips" end

        assert.is_true(_G.__ZEN_UI_NAVBAR_OPEN_TAB("home"))
        assert.are.same({ "reset_strips" }, calls)
    end)

    it("raises an existing Home view instead of rebuilding it", function()
        make_instance()
        local covering_widget = {}
        UIManager._window_stack = {
            { widget = home_widget },
            { widget = covering_widget },
        }
        calls = {}

        assert.is_true(_G.__ZEN_UI_NAVBAR_OPEN_TAB("home"))

        assert.are.equal(home_widget, UIManager._window_stack[#UIManager._window_stack].widget)
        assert.are.same({}, calls)
    end)

    it("retains Home below Library and resumes the same view", function()
        local fm = make_instance()
        fm.file_chooser.path = "/library"
        fm.file_chooser.page = 2
        fm.file_chooser.item_table = { { path = "/library/Book.epub" } }
        dir_mtimes["/library"] = 10
        shared.home.isActiveOnTop = function()
            local top = UIManager._window_stack[#UIManager._window_stack]
            return top and top.widget == home_widget
        end
        shared.home.suspendActive = function()
            calls[#calls + 1] = "suspend_home"
            return true
        end
        shared.home.resumeActive = function()
            calls[#calls + 1] = "resume_home"
            return true, "reused"
        end
        UIManager._window_stack = {
            { widget = fm },
            { widget = home_widget },
        }
        calls = {}

        assert.is_true(_G.__ZEN_UI_NAVBAR_OPEN_TAB("books"))
        assert.are.equal(fm, UIManager._window_stack[#UIManager._window_stack].widget)
        assert.are.same({ "suspend_home" }, calls)

        calls = {}
        assert.is_true(_G.__ZEN_UI_NAVBAR_OPEN_TAB("home"))
        assert.are.equal(home_widget,
            UIManager._window_stack[#UIManager._window_stack].widget)
        assert.are.same({ "resume_home" }, calls)

        local reveal
        for _i, measurement in ipairs(measurements) do
            if measurement.message == "Library to Home first reveal" then
                reveal = measurement
            end
        end
        assert.is_table(reveal)
        assert.are.same({ "mode=", "retained", "view_reused=", "true" },
            reveal.details)
    end)

    it("uses one page refresh between Library and Home", function()
        local fm = make_instance()
        assert.is_true(_G.__ZEN_UI_NAVBAR_OPEN_TAB("books"))
        fm.file_chooser.path = "/library"
        fm.file_chooser.item_table = { { path = "/library/Book.epub" } }
        dir_mtimes["/library"] = 10
        UIManager._window_stack = {
            { widget = fm },
            { widget = home_widget },
        }
        local flash_count = 0
        local page_count = 0
        UIManager.setDirty = function(_self, _widget, mode)
            if mode == "flashui" then flash_count = flash_count + 1 end
            if mode == "partial" then page_count = page_count + 1 end
        end
        shared.home.resumeActive = function(refresh_type)
            home_refresh_type = refresh_type
            UIManager:setDirty(home_widget, refresh_type)
            return true, "reused"
        end

        assert.is_true(_G.__ZEN_UI_NAVBAR_OPEN_TAB("home"))
        assert.is_nil(home_refresh_type)
        assert.are.equal(0, flash_count)
        assert.are.equal(1, page_count)
        assert.is_true(_G.__ZEN_UI_NAVBAR_OPEN_TAB("books"))
        assert.are.equal(0, flash_count)
        assert.are.equal(2, page_count)
    end)

    it("reveals a reinitialized hidden FileManager before handling Library taps", function()
        local fm = make_instance()
        fm.invisible = true
        fm._zen_hidden_home_startup = true
        fm.file_chooser = {
            path = "/library",
            path_items = {},
            item_table = { { path = "/library/Book.epub" } },
            page = 1,
        }
        dir_mtimes["/library"] = 10
        shared.home.isActiveOnTop = function()
            local top = UIManager._window_stack[#UIManager._window_stack]
            return top and top.widget == home_widget
        end
        shared.home.suspendActive = function() return true end
        local taps = 0
        fm.handleEvent = function(_, event)
            taps = taps + 1
            return event.name == "Gesture"
        end
        UIManager._window_stack = {
            { widget = fm },
            { widget = home_widget },
        }
        local reveal
        UIManager.setDirty = function(_self, widget, mode)
            local top = UIManager._window_stack[#UIManager._window_stack]
            reveal = {
                widget = widget,
                mode = mode,
                top = top and top.widget,
                invisible = widget and widget.invisible,
            }
        end

        assert.is_true(_G.__ZEN_UI_NAVBAR_OPEN_TAB("books"))

        assert.is_nil(fm.invisible)
        assert.is_nil(fm._zen_hidden_home_startup)
        assert.are.same({
            mode = "partial",
            top = fm,
        }, reveal)
        local top = UIManager._window_stack[#UIManager._window_stack].widget
        assert.is_true(top:handleEvent({ name = "Gesture" }))
        assert.are.equal(1, taps)
    end)

    it("uses the wrapped FileManager stack anchor when preserving Home", function()
        local fm = make_instance()
        local wrapper = {}
        fm.show_parent = wrapper
        fm.file_chooser.path = "/library"
        fm.file_chooser.page = 1
        fm.file_chooser.item_table = { { path = "/library/Book.epub" } }
        dir_mtimes["/library"] = 10
        shared.home.isActiveOnTop = function()
            local top = UIManager._window_stack[#UIManager._window_stack]
            return top and top.widget == home_widget
        end
        shared.home.suspendActive = function() return true end
        UIManager._window_stack = {
            { widget = wrapper },
            { widget = home_widget },
        }
        local close_anchor
        package.loaded["common/utils"].closeWidgetsAbove = function(anchor)
            close_anchor = anchor
        end

        assert.is_true(_G.__ZEN_UI_NAVBAR_OPEN_TAB("books"))

        assert.are.equal(wrapper, close_anchor)
        assert.are.equal(home_widget, UIManager._window_stack[1].widget)
        assert.are.equal(wrapper, UIManager._window_stack[2].widget)
    end)

    it("records a real navbar tap to retained Home with one page refresh", function()
        local fm = make_instance()
        fm.file_chooser.path = "/library"
        fm.file_chooser.page = 1
        fm.file_chooser.item_table = { { path = "/library/Book.epub" } }
        fm[1] = { fm.file_chooser }
        dir_mtimes["/library"] = 10
        shared.home.isActiveOnTop = function()
            local top = UIManager._window_stack[#UIManager._window_stack]
            return top and top.widget == home_widget
        end
        shared.home.suspendActive = function() return true end
        shared.home.resumeActive = function()
            calls[#calls + 1] = "resume_home"
            UIManager:setDirty(home_widget, "ui")
            return true, "reused"
        end
        UIManager._window_stack = {
            { widget = fm },
            { widget = home_widget },
        }
        assert.is_true(_G.__ZEN_UI_NAVBAR_OPEN_TAB("books"))
        _G.__ZEN_UI_REINJECT_FM_NAVBAR()
        local navbar = fm[1][1][2]
        assert.is_table(navbar)
        assert.is_function(navbar.onTapNavBar)

        local dirty = {}
        local force_repaints = 0
        UIManager.setDirty = function(_self, widget, mode)
            dirty[#dirty + 1] = { widget = widget, mode = mode }
        end
        UIManager.forceRePaint = function() force_repaints = force_repaints + 1 end
        calls = {}
        assert.is_true(navbar:onTapNavBar(nil, { pos = { x = 50, y = 1 } }))

        assert.are.same({ "resume_home" }, calls)
        assert.are.equal(0, force_repaints)
        assert.are.same({ mode = "partial" }, dirty[#dirty])
        local reveal
        for _i, measurement in ipairs(measurements) do
            if measurement.message == "Library to Home first reveal" then
                reveal = measurement
            end
        end
        assert.is_table(reveal)
        assert.are.equal("retained", measurement_detail(reveal, "mode="))
    end)

    it("keeps the screen-edge navbar dead zones", function()
        local fm = make_instance()
        fm[1] = { fm.file_chooser }
        _G.__ZEN_UI_REINJECT_FM_NAVBAR()
        local navbar = fm[1][1][2]

        calls = {}
        assert.is_false(navbar:onTapNavBar(nil, { pos = { x = 1, y = 1 } }))
        assert.is_false(navbar:onTapNavBar(nil, { pos = { x = 799, y = 1 } }))
        assert.are.same({}, calls)
    end)

    it("refreshes the full screen after file-manager rotation", function()
        local fm = make_instance()
        local dirty = {}
        UIManager.setDirty = function(_, widget, mode)
            dirty[#dirty + 1] = { widget, mode }
        end
        FileManager.onSetRotationMode(fm, 1)
        assert.are.equal(1, screen_rotation_mode)
        assert.are.same({ { fm, "full" } }, dirty)
        FileManager.onSetRotationMode(fm, 1)
        assert.are.equal(1, #dirty)
        _G.__ZEN_UI_PLUGIN.config.features.navbar = false
        FileManager.onSetRotationMode(fm, 2)
        assert.are.equal(1, #dirty)
    end)

    it("opens the KOReader plus menu when holding the navbar outside home folders", function()
        local fm = make_instance()
        fm[1] = { fm.file_chooser }
        fm.onShowPlusMenu = function() calls[#calls + 1] = "plus_menu" end
        _G.__ZEN_UI_REINJECT_FM_NAVBAR()
        local navbar = fm[1][1][2]
        assert.is_table(navbar.ges_events.HoldNavBar)

        fm.file_chooser.path = "/outside"
        assert.is_true(navbar:onHoldNavBar(nil, { pos = { x = 400, y = 1 } }))
        fm.file_chooser.path = "/library/subfolder"
        assert.is_false(navbar:onHoldNavBar(nil, { pos = { x = 400, y = 1 } }))
        assert.are.same({ "plus_menu" }, calls)
    end)

    it("activates a focused file-manager navbar tab on Press", function()
        device_has_keys = true
        local fm = make_instance()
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
        assert.is_true(_G.__ZEN_UI_NAVBAR_OPEN_TAB("books"))
        fc.selected = { x = 1, y = 1 }
        fc.layout = { { first_item }, { last_item } }
        calls = {}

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

        assert.are.same({ "home" }, calls)
    end)

    it("activates a focused standalone navbar tab on Press", function()
        device_has_keys = true
        local fm = make_instance()
        fm[1] = { fm.file_chooser }
        local home_menu
        local focus_events = {}
        local content_moves = 0
        local content_presses = 0
        home_show_callback = function(inject)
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
        assert.is_true(_G.__ZEN_UI_NAVBAR_OPEN_TAB("books"))
        assert.is_true(_G.__ZEN_UI_NAVBAR_OPEN_TAB("home"))
        calls = {}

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

        assert.are.same({ "books:/library" }, calls)
    end)

    it("opens the top menu from the physical Menu key on standalone pages", function()
        device_has_keys = true
        local fm = make_instance()
        fm[1] = { fm.file_chooser }
        fm.menu = {
            onShowMenu = function()
                calls[#calls + 1] = "top_menu"
                return true
            end,
        }
        local home_menu
        home_show_callback = function(inject)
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
        assert.is_true(_G.__ZEN_UI_NAVBAR_OPEN_TAB("home"))
        calls = {}

        assert.is_true(home_menu:onKeyPress({
            match = function(_self, sequence) return sequence[1] == "Menu" end,
        }))

        assert.are.same({ "top_menu" }, calls)
    end)

    it("restores the standalone frame fill after disabling wallpaper", function()
        local fm = make_instance()
        fm[1] = { fm.file_chooser }
        local home_menu
        home_show_callback = function(inject)
            home_menu = {
                name = "home",
                dimen = { w = 800, h = 600 },
                inner_dimen = { w = 800, h = 600 },
                updateItems = function() end,
                { dimen = { w = 800, h = 560 } },
            }
            inject(home_menu, "home")
        end
        assert.is_true(_G.__ZEN_UI_NAVBAR_OPEN_TAB("home"))
        local frame = home_menu[1]
        local body = frame[1][1]
        local old_navbar = frame[1][2]
        assert.are.equal("white", frame.background)

        frame.background = nil -- Wallpaper painting clears the retained frame's fill.
        _G.__ZEN_UI_PLUGIN.config.library_background = { enabled = false }
        UIManager._window_stack = { { widget = fm }, { widget = home_menu } }
        _G.__ZEN_UI_REINJECT_NAVBARS()

        assert.are.equal(frame, home_menu[1])
        assert.are.equal(body, frame[1][1])
        assert.are_not.equal(old_navbar, frame[1][2])
        assert.are.equal("white", frame.background)
    end)

    it("uses rendered tab centers when tapping a standalone navbar background", function()
        local fm = make_instance()
        fm[1] = { fm.file_chooser }
        local navbar_config = _G.__ZEN_UI_PLUGIN.config.navbar
        navbar_config.show_tabs.stats = true
        navbar_config.tab_order = { "home", "books", "authors", "stats", "to_be_read" }

        local stats_page = {
            name = "stats",
            dimen = { w = 800, h = 600 },
            inner_dimen = { w = 800, h = 600 },
            border_size = 0,
            updateItems = function() calls[#calls + 1] = "stats_reset" end,
            { dimen = { w = 800, h = 580 } },
        }
        local stats_plugin
        ZenSpec.replace("modules/filebrowser/patches/stats_page", {
            create = function(_create_status_row, _repaint_title_bar, plugin)
                stats_plugin = plugin
                return stats_page, true
            end,
        })

        assert.is_true(_G.__ZEN_UI_NAVBAR_OPEN_TAB("stats"))
        assert.are.equal(_G.__ZEN_UI_PLUGIN, stats_plugin)
        assert.are.equal(1, page_refreshes)
        local navbar = stats_page[1][1][2]
        calls = {}

        assert.is_true(navbar:onTapNavBar(nil, { pos = { x = 620, y = 1 } }))
        assert.are.same({ "to_be_read" }, calls)
        assert.are.equal(2, page_refreshes)
    end)

    describe("with no visible tabs", function()
        local function set_tabs(enabled)
            local navbar_config = _G.__ZEN_UI_PLUGIN.config.navbar
            for id in pairs(navbar_config.show_tabs) do navbar_config.show_tabs[id] = false end
            for _i, id in ipairs(enabled) do navbar_config.show_tabs[id] = true end
        end

        local function open_stats(fm)
            local stats_page = {
                name = "stats",
                dimen = { w = 800, h = 600 },
                inner_dimen = { w = 800, h = 600 },
                border_size = 0,
                close_callback = function() calls[#calls + 1] = "stats_closed" end,
                updateItems = function() end,
                { dimen = { w = 800, h = 580 } },
            }
            ZenSpec.replace("modules/filebrowser/patches/stats_page", {
                create = function() return stats_page, true end,
            })
            assert.is_true(_G.__ZEN_UI_NAVBAR_OPEN_TAB("stats"))
            UIManager._window_stack = { { widget = fm }, { widget = stats_page } }
            return stats_page
        end

        it("removes the navbar from a standalone view and restores it when a tab returns", function()
            local fm = make_instance()
            fm[1] = { fm.file_chooser }
            set_tabs({ "authors", "stats" })
            _G.__ZEN_UI_PLUGIN.config.navbar.tab_order = { "authors", "stats" }
            local stats_page = open_stats(fm)
            assert.is_not_nil(stats_page[1][1][2])
            assert.is_true(stats_page.height < 600)

            set_tabs({})
            _G.__ZEN_UI_REINJECT_NAVBARS()

            assert.is_nil(stats_page[1][1][2])
            assert.are.equal(0, stats_page._zen_navbar_height)
            assert.are.equal(0, _G.__ZEN_UI_NAVBAR_HEIGHT)
            assert.are.equal(600, stats_page.height)

            set_tabs({ "authors", "stats" })
            _G.__ZEN_UI_REINJECT_NAVBARS()

            assert.is_not_nil(stats_page[1][1][2])
            assert.is_true(stats_page._zen_navbar_height > 0)
            assert.is_true(stats_page.height < 600)
        end)

        it("reopens a group view full height when the last tab is hidden", function()
            local fm = make_instance()
            fm[1] = { fm.file_chooser }
            set_tabs({ "authors", "books" })
            _G.__ZEN_UI_PLUGIN.config.navbar.tab_order = { "authors", "books" }
            local authors_menu = {
                name = "authors",
                dimen = { w = 800, h = 600 },
                inner_dimen = { w = 800, h = 600 },
                border_size = 0,
                close_callback = function()
                    calls[#calls + 1] = "authors_closed"
                    table.remove(UIManager._window_stack)
                end,
                updateItems = function() end,
                { dimen = { w = 800, h = 580 } },
            }
            shared.group_view.showAuthorsView = function(inject)
                calls[#calls + 1] = "authors"
                inject(authors_menu, "authors")
            end
            assert.is_true(_G.__ZEN_UI_NAVBAR_OPEN_TAB("authors"))
            UIManager._window_stack = { { widget = fm }, { widget = authors_menu } }
            calls = {}

            set_tabs({})
            _G.__ZEN_UI_REINJECT_NAVBARS()

            assert.are.same({ "authors_closed", "authors" }, calls)
            assert.are.equal(0, _G.__ZEN_UI_NAVBAR_HEIGHT)
        end)

        it("refreshes the parent view a reopened detail view exposes", function()
            local fm = make_instance()
            fm[1] = { fm.file_chooser }
            set_tabs({ "authors", "books" })
            _G.__ZEN_UI_PLUGIN.config.navbar.tab_order = { "authors", "books" }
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
                    calls[#calls + 1] = name .. "_closed"
                    for i = #UIManager._window_stack, 1, -1 do
                        if UIManager._window_stack[i].widget == view then table.remove(UIManager._window_stack, i) end
                    end
                end
                return view
            end
            local parent, detail = make_view("authors"), make_view("authors_detail")
            local inject
            shared.group_view.showAuthorsView = function(fn)
                inject = fn
                calls[#calls + 1] = "authors"
                fn(parent, "authors")
            end
            assert.is_true(_G.__ZEN_UI_NAVBAR_OPEN_TAB("authors"))
            inject(detail, "authors")
            UIManager._window_stack = { { widget = fm }, { widget = parent }, { widget = detail } }
            assert.is_true(parent._zen_navbar_height > 0)
            calls = {}

            set_tabs({})
            _G.__ZEN_UI_REINJECT_NAVBARS()

            assert.are.same({ "authors_detail_closed", "authors_closed", "authors" }, calls)
            assert.are.equal(0, _G.__ZEN_UI_NAVBAR_HEIGHT)
        end)

        it("reopens Home full height when the last tab is hidden", function()
            local fm = make_instance()
            fm[1] = { fm.file_chooser }
            set_tabs({ "home", "books" })
            _G.__ZEN_UI_PLUGIN.config.navbar.tab_order = { "home", "books" }
            local home_menu
            home_show_callback = function(inject)
                home_menu = {
                    name = "home",
                    dimen = { w = 800, h = 600 },
                    inner_dimen = { w = 800, h = 600 },
                    { dimen = { w = 800, h = 560 }, resetLayout = function() end },
                }
                inject(home_menu, "home")
            end
            assert.is_true(_G.__ZEN_UI_NAVBAR_OPEN_TAB("home"))
            UIManager._window_stack = { { widget = fm }, { widget = home_menu } }
            calls = {}

            set_tabs({})
            _G.__ZEN_UI_REINJECT_NAVBARS()

            assert.are.same({ "home" }, calls)
            assert.are.equal(0, _G.__ZEN_UI_NAVBAR_HEIGHT)
            assert.are.equal(0, home_menu._zen_navbar_height)
        end)

        it("gives a view opened without tabs a standalone navbar once a tab is enabled", function()
            local fm = make_instance()
            fm[1] = { fm.file_chooser }
            set_tabs({})
            _G.__ZEN_UI_PLUGIN.config.navbar.tab_order = { "authors", "books" }
            local stats_page = open_stats(fm)

            assert.is_nil(stats_page[1][1][2])
            assert.are.equal(0, stats_page._zen_navbar_height)
            assert.are.equal(0, _G.__ZEN_UI_NAVBAR_HEIGHT)
            assert.is_function(stats_page._zen_reinject_navbar)

            set_tabs({ "authors", "books" })
            _G.__ZEN_UI_REINJECT_NAVBARS()
            local navbar = stats_page[1][1][2]
            assert.is_not_nil(navbar)
            calls = {}

            assert.is_true(navbar:onTapNavBar(nil, { pos = { x = 100, y = 1 } }))
            assert.are.same({ "stats_closed", "authors" }, calls)
        end)
    end)

    it("keeps navigation working when optional library providers fail", function()
        _G.__ZEN_UI_RAKUYOMI = { openLibraryView = function() error("manga plugin did not load") end }
        ZenSpec.replace("modules/filebrowser/patches/kindle_virtual_library", { isAvailable = function()
            error("kindle plugin did not load")
        end })
        local navbar_config = _G.__ZEN_UI_PLUGIN.config.navbar
        navbar_config.show_tabs.kindle = true
        navbar_config.show_tabs.manga = true
        navbar_config.tab_order = { "kindle", "manga", "books" }
        make_instance()

        _G.__ZEN_UI_NAVBAR_OPEN_TAB("kindle")
        _G.__ZEN_UI_NAVBAR_OPEN_TAB("manga")
        assert.is_true(_G.__ZEN_UI_NAVBAR_OPEN_TAB("books"))
    end)

    it("opens Kindle as a standalone tab and resets it to page one", function()
        local navbar_config = _G.__ZEN_UI_PLUGIN.config.navbar
        navbar_config.show_tabs.kindle = true
        navbar_config.tab_order = { "kindle" }

        make_instance()
        assert.is_true(_G.__ZEN_UI_NAVBAR_OPEN_TAB("kindle"))
        assert.are.same({ { kindle_library = true } }, dispatcher_executions)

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
        make_instance()
        for _i, id in ipairs({
            "books", "archive", "history", "favorites", "collections", "search",
            "page_left", "page_right", "menu",
        }) do
            assert.is_true(_G.__ZEN_UI_NAVBAR_OPEN_TAB(id))
        end
        assert.are.same({
            "books:/library", "books:/archive", "history", "favorites", "collections", "search",
            "previous", "next", "menu",
        }, calls)
        assert.are.equal("Collections", _G.__ZEN_UI_ACTIVE_TAB_LABEL)
    end)

    it("closes History above FileManager before exiting", function()
        local fm = make_instance()
        local history = { name = "history" }
        UIManager._window_stack = { { widget = fm }, { widget = history } }
        package.loaded["common/utils"].closeWidgetsAbove = function(anchor)
            assert.are.equal(fm, anchor)
            calls[#calls + 1] = "close_history"
        end
        calls = {}

        FileManager.onClose(fm)

        assert.are.same({ "close_history", "close_filemanager" }, calls)
    end)

    it("keeps the screensaver above FileManager while powering off", function()
        local fm = make_instance()
        UIManager._window_stack = { { widget = fm }, { widget = { name = "screensaver" } } }
        package.loaded["common/utils"].closeWidgetsAbove = function()
            calls[#calls + 1] = "close_screensaver"
        end
        calls = {}
        UIManager._entered_poweroff_stage = true

        FileManager.onClose(fm)
        UIManager._entered_poweroff_stage = nil

        assert.are.same({ "close_filemanager" }, calls)
    end)

    it("executes configured gestures on History, Favorites, and Collections", function()
        local original_titlebar = package.loaded["ui/widget/titlebar"]
        local original_guard = rawget(_G, "__ZEN_UI_BROADCAST_GUARD_PATCHED")
        ZenSpec.replace("ui/widget/titlebar", {})
        local StandalonePage = dofile(ZenSpec.root .. "/modules/filebrowser/patches/standalone_page.lua")
        package.loaded["ui/widget/titlebar"] = original_titlebar
        _G.__ZEN_UI_BROADCAST_GUARD_PATCHED = original_guard
        local dispatch = require("modules/filebrowser/patches/standalone_page")
        dispatch.enable_gesture_manager_dispatch = StandalonePage.enable_gesture_manager_dispatch
        dispatch.enable_filemanager_dispatch = StandalonePage.enable_filemanager_dispatch

        local FileManagerHistory = require("apps/filemanager/filemanagerhistory")
        local FileManagerCollection = require("apps/filemanager/filemanagercollection")
        for _i, navbar_enabled in ipairs({ true, false }) do
            _G.__ZEN_UI_PLUGIN.config.features.navbar = navbar_enabled
            for _j, view in ipairs({ "history", "favorites", "collections", "collection_detail" }) do
                local fm = make_instance()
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
                UIManager._window_stack = { { widget = fm }, { widget = menu } }
                UIManager.sendEvent = function(self, event)
                    return self._window_stack[#self._window_stack].widget:handleEvent(event)
                end
                fm._ordered_touch_zones = { {
                    def = { id = "multiswipe" },
                    gs_range = { match = function(_self, ges) return ges.ges == "multiswipe" end },
                    handler = function()
                        UIManager:sendEvent({ handler = "onToggleZenMode" })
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
        local fm = make_instance()
        local restored_item = { _underline_container = { color = "black" } }
        local collection_root = { layout = { { restored_item } } }
        shared.hideMenuUnderlines = function(menu)
            calls[#calls + 1] = "underlines_hidden"
            menu.layout[1][1]._underline_container.color = "white"
        end
        _G.__ZEN_UI_PLUGIN.config.features.browser_hide_underline = true
        local detail = {
            name = "collections",
            page = 2,
            dimen = { w = 800, h = 600 },
            inner_dimen = { w = 800, h = 600 },
            onReturn = function()
                calls[#calls + 1] = "collection_root"
                fm.collections.coll_list = collection_root
            end,
            close_callback = function() calls[#calls + 1] = "collections_closed" end,
            updateItems = function() calls[#calls + 1] = "detail_reset" end,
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
        calls = {}

        assert.is_true(navbar:onTapNavBar(nil, { pos = { x = 400, y = 1 } }))
        assert.are.same({ "collection_root", "underlines_hidden" }, calls)
        assert.are.equal("white", restored_item._underline_container.color)
        assert.are.equal(2, detail.page)
    end)

    it("refreshes when revealing the current Library page", function()
        local fm = make_instance()
        fm.file_chooser.path = "/library"
        fm.file_chooser.refreshPath = function() calls[#calls + 1] = "refresh" end
        local next_ticks = {}
        local dirty = {}
        local force_repaints = 0
        UIManager.nextTick = function(_, callback) next_ticks[#next_ticks + 1] = callback end
        UIManager.setDirty = function(_self, widget, mode)
            dirty[#dirty + 1] = { widget = widget, mode = mode }
        end
        UIManager.forceRePaint = function() force_repaints = force_repaints + 1 end
        calls = {}

        assert.is_true(_G.__ZEN_UI_NAVBAR_OPEN_TAB("books"))
        assert.are.same({ "refresh" }, calls)
        assert.are.equal(1, #next_ticks)
        table.remove(next_ticks, 1)()
        assert.are.same({ mode = "partial" }, dirty[#dirty])
        assert.are.equal(0, force_repaints)
    end)

    it("rejects unknown tab ids without changing the active tab", function()
        make_instance()
        assert.is_true(_G.__ZEN_UI_NAVBAR_OPEN_TAB("authors"))
        assert.is_false(_G.__ZEN_UI_NAVBAR_OPEN_TAB("not-a-tab"))
        assert.are.equal("Authors", _G.__ZEN_UI_ACTIVE_TAB_LABEL)
    end)

    it("uses the library face at the navbar's configured label size", function()
        local fm = make_instance()
        fm[1] = { fm.file_chooser }
        _G.__ZEN_UI_REINJECT_FM_NAVBAR()
        local used_configured_size = false
        for _i, size in ipairs(library_font_sizes) do
            if size == 17 then used_configured_size = true end
        end
        assert.is_true(used_configured_size)
    end)

    it("fills the active tab black on monochrome screens unless a color was picked", function()
        local navbar = _G.__ZEN_UI_PLUGIN.config.navbar
        navbar.show_icons = true
        navbar.active_tab_filled = true
        navbar.filled_background_opacity = 100
        local fm = make_instance()
        fm[1] = { fm.file_chooser }
        for _i, case in ipairs({ { nil, { 0, 0, 0, 255 } }, { { 12, 34, 56 }, { 12, 34, 56, 255 } } }) do
            navbar.filled_background_color = case[1]
            built_widgets = {}
            _G.__ZEN_UI_REINJECT_FM_NAVBAR()
            local frame
            for _j, entry in ipairs(built_widgets) do
                if entry.widget.radius and entry.widget.background then frame = entry.widget end
            end
            assert.are.same(case[2], frame.background)
        end
    end)

    it("centers the active white icon and label in one blue frame", function()
        local navbar = _G.__ZEN_UI_PLUGIN.config.navbar
        screen_is_color = true
        navbar.active_tab_use_accent = false
        navbar.show_icons = true
        navbar.active_tab_filled = true
        navbar.filled_background_opacity = 100
        navbar.colored = false
        local fm = make_instance()
        fm[1] = { fm.file_chooser }
        built_widgets = {}
        _G.__ZEN_UI_REINJECT_FM_NAVBAR()
        local filled
        local frame
        local fill_count = 0
        local padded_count = 0
        for _i, entry in ipairs(built_widgets) do
            local widget = entry.widget
            if widget._tint_color then
                filled = entry
            end
            if widget.radius then
                padded_count = padded_count + 1
                assert.are.equal(7, widget.padding_left)
                assert.are.equal(7, widget.padding_right)
                assert.are.equal(4, widget.padding_top)
                assert.are.equal(4, widget.padding_bottom)
                assert.are.equal(11, widget.radius)
            end
            if widget.radius and widget.background then
                frame = widget
                fill_count = fill_count + 1
            end
            assert.is_nil(widget._background_color)
            assert.is_false(widget.background ~= nil and widget.dimen.h == 2)
        end
        assert.are.equal(1, fill_count)
        assert.is_true(padded_count > 1)
        assert.are.equal(filled.widget, frame[1][1])
        assert.are.equal("Home", frame[1][2].text)
        assert.are.same({ 255, 255, 255, 255 }, frame[1][2].fgcolor)
        assert.are.same({ 255, 255, 255, 255 }, filled.widget._tint_color)
        assert.are.same({ 0x4F, 0x6F, 0x8F, 255 }, frame.background)

        local icon = filled.widget
        local mask = package.loaded["ffi/blitbuffer"].new(34, 34)
        icon._tint_mask = mask
        icon._bb = { getType = function() return 1 end }
        icon._offset_x, icon._offset_y = 0, 0
        local drawing = {}
        filled.class.paintTo(icon, {
            colorblitFromRGB32 = function(_self, source, x, y, _ox, _oy, w, h, color)
                drawing[#drawing + 1] = { source, x, y, w, h, color }
            end,
        }, 10, 20)
        assert.are.same({
            { mask, 10, 20, 34, 34, { 255, 255, 255, 255 } },
        }, drawing)
    end)

    it("paints a transient tab through the render-only selection", function()
        local navbar = _G.__ZEN_UI_PLUGIN.config.navbar
        navbar.show_icons = true
        navbar.active_tab_filled = true
        navbar.filled_background_opacity = 100
        navbar.colored = false
        -- Keep the transient tab on the visible page so its frame is built.
        navbar.tab_order = { "home", "menu" }
        local fm = make_instance()
        fm[1] = { fm.file_chooser }

        -- active_tab stays Home; only the render-only selection names the menu tab.
        _G.__ZEN_UI_NAVBAR_SELECTED_TAB = "menu"
        built_widgets = {}
        _G.__ZEN_UI_REINJECT_FM_NAVBAR()

        local filled
        for index = 1, #built_widgets do
            local widget = built_widgets[index].widget
            if widget.radius and widget.background then
                filled = widget
            end
        end

        assert.is_not_nil(filled)
        assert.are.equal("Menu", filled[1][2].text)
    end)

    it("keeps the active tab painted when a hidden tab is selected", function()
        local navbar = _G.__ZEN_UI_PLUGIN.config.navbar
        navbar.show_icons = true
        navbar.active_tab_filled = true
        navbar.filled_background_opacity = 100
        navbar.colored = false
        navbar.show_tabs.menu = false
        navbar.tab_order = { "home", "books" }
        local fm = make_instance()
        fm[1] = { fm.file_chooser }

        assert.is_true(_G.__ZEN_UI_NAVBAR_OPEN_TAB("books"))
        -- A programmatic open can select a tab that is not in the visible row.
        _G.__ZEN_UI_NAVBAR_SELECTED_TAB = "menu"
        built_widgets = {}
        _G.__ZEN_UI_REINJECT_FM_NAVBAR()

        local filled
        for index = 1, #built_widgets do
            local widget = built_widgets[index].widget
            if widget.radius and widget.background then
                filled = widget
            end
        end

        assert.is_not_nil(filled)
        assert.are.equal("Library", filled[1][2].text)
    end)

    it("drops the render-only selection once the plugin view closes", function()
        local fm = make_instance()
        fm[1] = { fm.file_chooser }
        local plugin_view = { name = "library_view" }
        UIManager._window_stack = { { widget = fm } }

        -- What a transient tab tap records: the tab plus the view it came from.
        _G.__ZEN_UI_NAVBAR_SELECTED_TAB = "ct_rakuyomi"
        _G.__ZEN_UI_NAVBAR_SELECTION_ORIGIN = fm
        table.insert(UIManager._window_stack, { widget = plugin_view })

        table.remove(UIManager._window_stack)
        UIManager:close(plugin_view)

        assert.is_nil(_G.__ZEN_UI_NAVBAR_SELECTED_TAB)
        assert.is_nil(_G.__ZEN_UI_NAVBAR_SELECTION_ORIGIN)
    end)

    it("keeps the render-only selection while a nested plugin view stays on top", function()
        local fm = make_instance()
        fm[1] = { fm.file_chooser }
        local library_view = { name = "library_view" }
        local chapter_page = { name = "manga_page" }
        UIManager._window_stack = {
            { widget = fm }, { widget = library_view }, { widget = chapter_page },
        }

        _G.__ZEN_UI_NAVBAR_SELECTED_TAB = "ct_rakuyomi"
        _G.__ZEN_UI_NAVBAR_SELECTION_ORIGIN = fm

        table.remove(UIManager._window_stack)
        UIManager:close(chapter_page)

        assert.are.equal("ct_rakuyomi", _G.__ZEN_UI_NAVBAR_SELECTED_TAB)
        assert.are.equal(fm, _G.__ZEN_UI_NAVBAR_SELECTION_ORIGIN)
    end)

    it("drops the render-only selection when a tracked tab or a folder is opened", function()
        local fm = make_instance()
        UIManager._window_stack = { { widget = fm } }
        _G.__ZEN_UI_NAVBAR_SELECTED_TAB = "menu"
        _G.__ZEN_UI_NAVBAR_SELECTION_ORIGIN = fm

        assert.is_true(_G.__ZEN_UI_NAVBAR_OPEN_TAB("books"))
        assert.is_nil(_G.__ZEN_UI_NAVBAR_SELECTED_TAB)
        assert.is_nil(_G.__ZEN_UI_NAVBAR_SELECTION_ORIGIN)

        _G.__ZEN_UI_NAVBAR_SELECTED_TAB = "menu"
        _G.__ZEN_UI_NAVBAR_SELECTION_ORIGIN = fm
        FileManager.onPathChanged(fm, "/library/folder")
        assert.is_nil(_G.__ZEN_UI_NAVBAR_SELECTED_TAB)
        assert.is_nil(_G.__ZEN_UI_NAVBAR_SELECTION_ORIGIN)
    end)

    it("keeps no render-only selection for tabs that only run an action", function()
        local fm = make_instance()
        fm[1] = { fm.file_chooser }
        UIManager._window_stack = { { widget = fm } }
        _G.__ZEN_UI_REINJECT_FM_NAVBAR()
        local navbar = fm[1][1][2]
        navbar.getTappedTabId = function() return "page_right" end
        _G.__ZEN_UI_NAVBAR_SELECTED_TAB = "menu"
        _G.__ZEN_UI_NAVBAR_SELECTION_ORIGIN = fm
        calls = {}

        -- The page turn is the whole action: no view opens, so nothing stands for
        -- it and the stale highlight goes away with it.
        assert.is_true(navbar:onTapNavBar(nil, { pos = { x = 400, y = 1 } }))
        assert.are.same({ "next" }, calls)
        assert.is_nil(_G.__ZEN_UI_NAVBAR_SELECTED_TAB)
        assert.is_nil(_G.__ZEN_UI_NAVBAR_SELECTION_ORIGIN)
    end)

    it("keeps no render-only selection for the exit tab", function()
        local fm = make_instance()
        fm[1] = { fm.file_chooser }
        UIManager._window_stack = { { widget = fm } }
        _G.__ZEN_UI_REINJECT_FM_NAVBAR()
        local navbar = fm[1][1][2]
        navbar.getTappedTabId = function() return "exit" end
        -- The File Manager is the view that closes, so its navbar is gone before
        -- the close hook could ever see the origin back on top.
        fm.onClose = function()
            table.remove(UIManager._window_stack)
            UIManager:close(fm)
        end
        _G.__ZEN_UI_NAVBAR_SELECTED_TAB = nil
        _G.__ZEN_UI_NAVBAR_SELECTION_ORIGIN = nil

        assert.is_true(navbar:onTapNavBar(nil, { pos = { x = 400, y = 1 } }))
        assert.are.equal(0, #UIManager._window_stack)
        assert.is_nil(_G.__ZEN_UI_NAVBAR_SELECTED_TAB)
        assert.is_nil(_G.__ZEN_UI_NAVBAR_SELECTION_ORIGIN)
    end)

    it("repaints the current navbar when open_tab leaves it on top", function()
        local fm = make_instance()
        fm[1] = { fm.file_chooser }
        UIManager._window_stack = { { widget = fm } }
        _G.__ZEN_UI_REINJECT_FM_NAVBAR()
        local reinjects = 0
        _G.__ZEN_UI_REINJECT_NAVBARS = function() reinjects = reinjects + 1 end
        calls = {}

        assert.is_true(_G.__ZEN_UI_NAVBAR_OPEN_TAB("menu"))
        assert.are.equal(1, reinjects)
        assert.are.equal("menu", _G.__ZEN_UI_NAVBAR_SELECTED_TAB)
    end)

    it("frames the active content with both icons and labels or either one alone", function()
        local navbar = _G.__ZEN_UI_PLUGIN.config.navbar
        navbar.filled_background_opacity = 100
        local fm = make_instance()
        fm[1] = { fm.file_chooser }
        local FrameContainer = package.loaded["ui/widget/container/framecontainer"]
        FrameContainer.paintTo = function() end
        for _i, outlined in ipairs({ false, true }) do
            navbar.active_tab_filled = not outlined
            navbar.active_tab_outlined = outlined
            for _j, display in ipairs({ { true, true }, { true, false }, { false, true } }) do
                navbar.show_icons, navbar.show_labels = display[1], display[2]
                built_widgets = {}
                _G.__ZEN_UI_REINJECT_FM_NAVBAR()
                local frame, selected_count = nil, 0
                for _k, entry in ipairs(built_widgets) do
                    local widget = entry.widget
                    if widget.radius and widget.paintTo ~= FrameContainer.paintTo then
                        frame = widget
                        selected_count = selected_count + 1
                    end
                end
                assert.are.equal(1, selected_count)
                local content = frame[1]
                local label_index = display[1] and 2 or 1
                if display[1] then
                    assert.are.equal(34, content[1].width)
                    assert.is_nil(content[1].radius)
                end
                if display[2] then
                    local label = content[label_index]
                    assert.are.equal("Home", label.text)
                    assert.is_true(label.max_width + frame.padding_left + frame.padding_right <= 780 / 7)
                else
                    assert.is_nil(content[label_index].text)
                end
            end
        end
    end)

    it("keeps filled and outlined frames equal, wide with labels and compact without them", function()
        local navbar = _G.__ZEN_UI_PLUGIN.config.navbar
        navbar.tab_order = { "home", "books" }
        navbar.home_label = "H"
        navbar.books_label = string.rep("Long label ", 8)
        navbar.show_icons = true
        navbar.filled_background_opacity = 100
        local fm = make_instance()
        fm[1] = { fm.file_chooser }
        local bidi = package.loaded["ui/bidi"]
        local ui_size = package.loaded["ui/size"]
        ZenSpec.replace("ui/bidi", { mirroredUILayout = function() return false end })
        ZenSpec.replace("ui/size", { border = { window = 0 }, padding = { default = 0 } })
        for _i, name in ipairs({
            "ui/widget/verticalgroup", "ui/widget/horizontalspan", "ui/widget/verticalspan",
            "ui/widget/container/framecontainer",
        }) do
            local mock = package.loaded[name]
            ZenSpec.unload(name)
            local get_size = require(name).getSize
            ZenSpec.replace(name, mock)
            local new = mock.new
            mock.new = function(self, values)
                values.getSize = get_size
                return new(self, values)
            end
        end
        ZenSpec.replace("ui/bidi", bidi)
        ZenSpec.replace("ui/size", ui_size)
        local TextWidget = package.loaded["ui/widget/textwidget"]
        local new_text = TextWidget.new
        TextWidget.new = function(self, values)
            values.width = math.min(#(values.text or "") * 8, values.max_width or math.huge)
            return new_text(self, values)
        end
        for _i, show_labels in ipairs({ true, false }) do
            navbar.show_labels = show_labels
            local expected_size
            for _j, outlined in ipairs({ false, true }) do
                navbar.active_tab_filled = not outlined
                navbar.active_tab_outlined = outlined
                built_widgets = {}
                _G.__ZEN_UI_REINJECT_FM_NAVBAR()
                local frames = {}
                for _k, entry in ipairs(built_widgets) do
                    if entry.widget.radius then frames[#frames + 1] = entry.widget end
                end
                assert.are.equal(2, #frames)
                for _k, frame in ipairs(frames) do
                    local size = frame:getSize()
                    expected_size = expected_size or { w = size.w, h = size.h }
                    assert.are.same(expected_size, { w = size.w, h = size.h })
                    if show_labels then
                        assert.is_true(size.w > (780 / 2) * 0.9)
                        assert.is_true(size.w <= 780 / 2)
                    else
                        local icon_size = frame[1][1]:getSize()
                        assert.is_true(size.w >= icon_size.w * 1.5)
                        assert.is_true(size.h >= icon_size.h * 1.5)
                        assert.is_true(size.w >= size.h)
                        assert.is_true(size.w < size.h * 1.2)
                    end
                end
            end
        end
    end)

    it("paints filled and outlined selections without fading icons or touching their surroundings", function()
        local mock = package.loaded["ffi/blitbuffer"]
        ZenSpec.unload("ffi/blitbuffer")
        local Blitbuffer = require("ffi/blitbuffer")
        ZenSpec.replace("ffi/blitbuffer", mock)
        mock.ColorRGB32, mock.new = Blitbuffer.ColorRGB32, Blitbuffer.new
        mock.COLOR_BLACK = Blitbuffer.COLOR_BLACK
        mock.TYPE_BBRGB32 = Blitbuffer.TYPE_BBRGB32
        local FrameContainer = package.loaded["ui/widget/container/framecontainer"]
        FrameContainer.paintTo = function(frame, bb, x, y)
            local size = frame:getSize()
            if frame.background then
                bb:paintRoundedRectRGB32(x, y, size.w, size.h, frame.background, frame.radius)
            end
            bb:paintRectRGB32(x + 8, y + 8, 4, 4, frame[1][1]._tint_color or Blitbuffer.COLOR_BLACK)
        end
        local navbar = _G.__ZEN_UI_PLUGIN.config.navbar
        screen_is_color = true
        navbar.active_tab_use_accent = false
        navbar.show_icons = true
        navbar.outlined_color = { 12, 34, 56 }
        local fm = make_instance()
        fm[1] = { fm.file_chooser }
        assert.are.equal(60, navbar.filled_background_opacity)
        for _i, style in ipairs({ { false, 60 }, { false, 0 }, { false, 50 }, { false, 100 }, { true, 100 } }) do
            local outlined, opacity = style[1], style[2]
            navbar.active_tab_filled = not outlined
            navbar.active_tab_outlined = outlined
            navbar.filled_background_opacity = opacity
            built_widgets = {}
            _G.__ZEN_UI_REINJECT_FM_NAVBAR()
            local frame, selected_count = nil, 0
            for _j, entry in ipairs(built_widgets) do
                if entry.widget.radius and entry.widget.paintTo ~= FrameContainer.paintTo then
                    frame = entry.widget
                    selected_count = selected_count + 1
                end
            end
            assert.are.equal(1, selected_count)
            assert.are.equal(7, frame.padding_left)
            assert.are.equal(4, frame.padding_top)
            assert.are.equal(11, frame.radius)
            if outlined then assert.is_nil(frame[1][1]._tint_color) end
            for _j, mode in ipairs({ { false, 0 }, { true, 0 }, { true, 1 }, { false, 0 } }) do
                local screen = package.loaded["device"].screen
                screen.night_mode = mode[1]
                for _k, buffer_type in ipairs({ Blitbuffer.TYPE_BBRGB32, Blitbuffer.TYPE_BB8 }) do
                    local bb = Blitbuffer.new(30, 30, buffer_type)
                    bb:setInverse(mode[2])
                    local background = Blitbuffer.ColorRGB32(40, 80, 100, 255)
                    bb:paintRectRGB32(0, 0, 30, 30, screen.night_mode and background:invert() or background)
                    frame:paintTo(bb, 4, 6)
                    bb:setInverse(0)
                    local function visiblePixel(x, y)
                        local pixel = bb:getPixel(x, y)
                        return screen.night_mode and mode[2] == 0 and pixel:invert() or pixel
                    end
                    local expected = background:getColorRGB32()
                    local alpha = math.floor((outlined and 0 or opacity) * 255 / 100 + 0.5)
                    expected:blend(Blitbuffer.ColorRGB32(0x4F, 0x6F, 0x8F,
                        alpha))
                    if buffer_type == Blitbuffer.TYPE_BB8 then
                        expected = background:getColor8()
                        expected:blend(Blitbuffer.ColorRGB32(0x4F, 0x6F, 0x8F,
                            alpha):getColor8A())
                    end
                    local pixel = visiblePixel(7, 16)
                    -- Inversion and grayscale conversion may round one level apart.
                    assert.is_true(math.abs(expected:getR() - pixel:getR()) <= 1)
                    assert.is_true(math.abs(expected:getG() - pixel:getG()) <= 1)
                    assert.is_true(math.abs(expected:getB() - pixel:getB()) <= 1)
                    assert.is_true(math.abs(background:getColor8():getR()
                        - visiblePixel(4, 6):getColor8():getR()) <= 1)
                    if outlined then
                        local outline = Blitbuffer.ColorRGB32(12, 34, 56, 255)
                        if buffer_type == Blitbuffer.TYPE_BB8 then outline = outline:getColor8() end
                        local border_pixel = visiblePixel(4, 16)
                        assert.is_true(math.abs(outline:getR() - border_pixel:getR()) <= 1)
                        assert.is_true(math.abs(outline:getG() - border_pixel:getG()) <= 1)
                        assert.is_true(math.abs(outline:getB() - border_pixel:getB()) <= 1)
                    end
                    local glyph = outlined and 0 or 255
                    assert.are.equal(screen.night_mode and 255 - glyph or glyph, visiblePixel(13, 15):getR())
                    if outlined then
                        assert.is_nil(frame.background)
                    else
                        assert.is_not_nil(frame.background)
                    end
                    bb:free()
                end
            end
            if not outlined and opacity > 0 and opacity < 100 then
                -- Translucent fill buffer is reused across paints and freed with the widget.
                local fill = frame._zen_fill
                assert.is_not_nil(fill)
                local bb = Blitbuffer.new(30, 30, Blitbuffer.TYPE_BBRGB32)
                frame:paintTo(bb, 4, 6)
                bb:free()
                assert.are.equal(fill, frame._zen_fill)
                frame:free()
                assert.is_nil(frame._zen_fill)
            end
        end
    end)

    it("measures the navbar height once per layout signature", function()
        local Menu = require("ui/widget/menu")
        local function navbars_built()
            local count = 0
            for _i, entry in ipairs(built_widgets) do
                local events = entry.widget.ges_events
                if events and events.TapNavBar then count = count + 1 end
            end
            return count
        end
        Menu.init({ name = "filemanager" })
        built_widgets = {}
        Menu.init({ name = "filemanager" })
        assert.are.equal(0, navbars_built())
        _G.__ZEN_UI_PLUGIN.config.navbar.icon_size = 40
        Menu.init({ name = "filemanager" })
        assert.are.equal(1, navbars_built())
    end)

    it("uses accent fill opacity without applying the saved custom opacity again", function()
        local mock = package.loaded["ffi/blitbuffer"]
        ZenSpec.unload("ffi/blitbuffer")
        local Blitbuffer = require("ffi/blitbuffer")
        ZenSpec.replace("ffi/blitbuffer", mock)
        mock.ColorRGB32 = Blitbuffer.ColorRGB32
        mock.COLOR_WHITE = Blitbuffer.COLOR_WHITE
        local painted_background
        package.loaded["ui/widget/container/framecontainer"].paintTo = function(frame)
            painted_background = frame.background
        end
        screen_is_color = true
        local config = _G.__ZEN_UI_PLUGIN.config
        config.accent_color = "#204080"
        local navbar = config.navbar
        navbar.active_tab_filled = true
        navbar.active_tab_use_accent = true
        navbar.show_icons = true
        navbar.filled_background_color = { 12, 34, 56 }
        navbar.filled_background_opacity = 0
        local fm = make_instance()
        fm[1] = { fm.file_chooser }
        for _i, entry in ipairs({
            { 100, { 32, 64, 128 } },
            { 50, { 143, 159, 191 } },
            { 0, { 255, 255, 255 } },
            { 50, { 239, 223, 191 }, true },
        }) do
            config.accent_opacity = entry[1]
            package.loaded["device"].screen.night_mode = entry[3]
            built_widgets = {}
            _G.__ZEN_UI_REINJECT_FM_NAVBAR()
            local selected_frame
            for _j, widget_entry in ipairs(built_widgets) do
                local widget = widget_entry.widget
                if widget.background then selected_frame = widget end
            end
            assert.is_not_nil(selected_frame)
            selected_frame:paintTo({}, 0, 0)
            local rgb = entry[2]
            assert.are.equal(tostring(Blitbuffer.ColorRGB32(rgb[1], rgb[2], rgb[3], 255)),
                tostring(painted_background))
            assert.are.equal(0, navbar.filled_background_opacity)
            assert.are.same({ 12, 34, 56 }, navbar.filled_background_color)
        end
    end)

    it("updates retained navbar colors when the night accent becomes active", function()
        local mock = package.loaded["ffi/blitbuffer"]
        ZenSpec.unload("ffi/blitbuffer")
        local Blitbuffer = require("ffi/blitbuffer")
        ZenSpec.replace("ffi/blitbuffer", mock)
        mock.ColorRGB32 = Blitbuffer.ColorRGB32
        mock.COLOR_BLACK = Blitbuffer.COLOR_BLACK
        mock.COLOR_WHITE = Blitbuffer.COLOR_WHITE
        local paints = 0
        package.loaded["ui/widget/container/inputcontainer"].paintTo = function() paints = paints + 1 end
        screen_is_color = true
        local screen = package.loaded["device"].screen
        screen.night_mode = false
        local config = _G.__ZEN_UI_PLUGIN.config
        config.accent_color = "#204080"
        config.accent_night_enabled = true
        config.accent_night_color = "#CC8844"
        config.navbar.active_tab_filled = true
        config.navbar.active_tab_use_accent = true
        local fm = make_instance()
        fm[1] = { fm.file_chooser }
        built_widgets = {}
        _G.__ZEN_UI_REINJECT_FM_NAVBAR()
        local navbar
        for _i, entry in ipairs(built_widgets) do
            if entry.widget.getTappedTabId then navbar = entry.widget end
        end
        assert.is_not_nil(navbar)
        local freed = 0
        navbar[1].free = function() freed = freed + 1 end
        built_widgets = {}
        navbar:paintTo({}, 0, 0)
        assert.are.equal(0, #built_widgets)
        assert.are.equal(0, freed)
        screen.night_mode = true
        navbar:paintTo({}, 0, 0)
        assert.are.equal(1, freed)
        local night_frame
        for _i, entry in ipairs(built_widgets) do
            if entry.widget.background then night_frame = entry.widget end
        end
        assert.are.equal(tostring(Blitbuffer.ColorRGB32(204, 136, 68, 255)), tostring(night_frame.background))
        navbar[1].free = function() freed = freed + 1 end
        built_widgets = {}
        screen.night_mode = false
        navbar:paintTo({}, 0, 0)
        assert.are.equal(2, freed)
        local day_frame
        for _i, entry in ipairs(built_widgets) do
            if entry.widget.background then day_frame = entry.widget end
        end
        assert.are.equal(tostring(Blitbuffer.ColorRGB32(32, 64, 128, 255)), tostring(day_frame.background))
        assert.are.equal(3, paints)
    end)

    it("preserves icon and underline colors when dark mode changes without rebuilding", function()
        local mock = package.loaded["ffi/blitbuffer"]
        ZenSpec.unload("ffi/blitbuffer")
        local Blitbuffer = require("ffi/blitbuffer")
        ZenSpec.replace("ffi/blitbuffer", mock)
        mock.ColorRGB32 = Blitbuffer.ColorRGB32
        mock.COLOR_BLACK = Blitbuffer.COLOR_BLACK
        local screen = package.loaded["device"].screen
        screen_is_color = true
        local navbar = _G.__ZEN_UI_PLUGIN.config.navbar
        navbar.show_icons = true
        navbar.active_tab_filled = true
        navbar.filled_background_opacity = 100
        navbar.filled_outline_color = { 10, 20, 30 }
        local fm = make_instance()
        fm[1] = { fm.file_chooser }
        built_widgets = {}
        _G.__ZEN_UI_REINJECT_FM_NAVBAR()
        local icon
        for _i, entry in ipairs(built_widgets) do
            if entry.widget._tint_color then icon = entry.widget end
        end
        icon._bb = { getType = function() return 1 end }
        icon._offset_x, icon._offset_y = 0, 0
        local painted_color
        local bb = {
            colorblitFromRGB32 = function(_self, _source, _x, _y, _ox, _oy, _w, _h, color)
                painted_color = color
            end,
            paintRectRGB32 = function(_self, _x, _y, _w, _h, color) painted_color = color end,
        }
        for _i, night_mode in ipairs({ false, true, false }) do
            screen.night_mode = night_mode
            icon:paintTo(bb, 0, 0)
            assert.are.equal(night_mode and icon._tint_color:invert() or icon._tint_color, painted_color)
        end
        assert.are.same({ 10, 20, 30 }, navbar.filled_outline_color)

        navbar.active_tab_filled = false
        assert.are.same({ 0, 0, 0 }, navbar.active_tab_color)
        navbar.active_tab_color = { 0x33, 0x99, 0xFF }
        navbar.colored = false
        built_widgets = {}
        _G.__ZEN_UI_REINJECT_FM_NAVBAR()
        local underline
        for _i, entry in ipairs(built_widgets) do
            local widget = entry.widget
            if widget.paintTo and widget.dimen.h == 2 then underline = widget end
        end
        local color = Blitbuffer.ColorRGB32(0x33, 0x99, 0xFF, 255)
        for _i, night_mode in ipairs({ false, true, false }) do
            screen.night_mode = night_mode
            underline:paintTo(bb, 0, 0)
            assert.are.equal(night_mode and color:invert() or color, painted_color)
        end
        assert.are.same({ 0x33, 0x99, 0xFF }, navbar.active_tab_color)
        assert.is_false(navbar.colored)
    end)

    it("inverts black active labels and decorations when night mode toggles", function()
        local mock = package.loaded["ffi/blitbuffer"]
        ZenSpec.unload("ffi/blitbuffer")
        local Blitbuffer = require("ffi/blitbuffer")
        ZenSpec.replace("ffi/blitbuffer", mock)
        mock.ColorRGB32, mock.isColor8 = Blitbuffer.ColorRGB32, Blitbuffer.isColor8
        mock.COLOR_BLACK = Blitbuffer.COLOR_BLACK
        local TextWidget = package.loaded["ui/widget/textwidget"]
        TextWidget.paintTo = function(widget, bb, x, y)
            bb:paintRectRGB32(x, y, 1, 1, widget.fgcolor)
        end
        local FrameContainer = package.loaded["ui/widget/container/framecontainer"]
        FrameContainer.paintTo = function() end
        local screen = package.loaded["device"].screen
        screen_is_color = true
        local navbar = _G.__ZEN_UI_PLUGIN.config.navbar
        navbar.active_tab_color, navbar.outlined_color = { 0, 0, 0 }, { 0, 0, 0 }
        assert.is_false(navbar.active_tab_use_accent)
        local fm = make_instance()
        fm[1] = { fm.file_chooser }
        for _i, outlined in ipairs({ false, true }) do
            navbar.active_tab_underline, navbar.active_tab_outlined = not outlined, outlined
            for _j, show_icons in ipairs({ false, true }) do
                navbar.show_icons = show_icons
                built_widgets = {}
                _G.__ZEN_UI_REINJECT_FM_NAVBAR()
                local label, decoration
                for _k, entry in ipairs(built_widgets) do
                    local widget = entry.widget
                    if widget.text == "Home" and widget.fgcolor then label = widget end
                    if widget.paintTo and (outlined and widget.radius and widget.paintTo ~= FrameContainer.paintTo
                            or not outlined and widget.dimen.h == 2) then
                        decoration = widget
                    end
                end
                assert.is_not_nil(label)
                assert.is_not_nil(decoration)
                label.updateSize = function() end
                for _k, night_mode in ipairs({ false, true, false }) do
                    screen.night_mode = night_mode
                    for _l, inverse in ipairs({ 0, 1 }) do
                        local bb = Blitbuffer.new(30, 30, Blitbuffer.TYPE_BBRGB32)
                        bb:setInverse(inverse)
                        bb:fill(Blitbuffer.COLOR_WHITE)
                        label:paintTo(bb, 0, 0)
                        decoration:paintTo(bb, 4, 6)
                        bb:setInverse(0)
                        for _m, position in ipairs({ { 0, 0 }, outlined and { 4, 16 } or { 10, 6 } }) do
                            local pixel = bb:getPixel(position[1], position[2])
                            if night_mode ~= (inverse == 1) then pixel = pixel:invert() end
                            assert.are.equal(night_mode and 255 or 0, pixel:getR())
                        end
                        bb:free()
                    end
                end
            end
        end
    end)

    it("uses the selected style's color for active labels when icons are hidden", function()
        screen_is_color = true
        local navbar = _G.__ZEN_UI_PLUGIN.config.navbar
        navbar.active_tab_filled = true
        navbar.filled_background_opacity = 100
        navbar.filled_outline_color = { 10, 20, 30 }
        navbar.filled_background_color = { 40, 50, 60 }
        navbar.active_tab_color = { 0x33, 0x99, 0xFF }
        navbar.colored = false
        local fm = make_instance()
        fm[1] = { fm.file_chooser }
        built_widgets = {}
        _G.__ZEN_UI_REINJECT_FM_NAVBAR()
        local filled_labels = {}
        for _i, entry in ipairs(built_widgets) do
            local widget = entry.widget
            assert.is_nil(widget._background_color)
            if widget.text == "Home" and widget.fgcolor then
                filled_labels[#filled_labels + 1] = widget
            end
        end
        assert.are.equal(1, #filled_labels)
        assert.are.same({ 10, 20, 30, 255 }, filled_labels[1].fgcolor)

        navbar.active_tab_filled = false
        navbar.active_tab_outlined = true
        navbar.outlined_color = { 70, 80, 90 }
        built_widgets = {}
        _G.__ZEN_UI_REINJECT_FM_NAVBAR()
        local outlined_count = 0
        for _i, entry in ipairs(built_widgets) do
            local widget = entry.widget
            if widget.text == "Home" and widget.fgcolor then
                outlined_count = outlined_count + 1
                assert.are.same({ 70, 80, 90, 255 }, widget.fgcolor)
            end
        end
        assert.are.equal(1, outlined_count)

        navbar.active_tab_outlined = false
        navbar.active_tab_underline = true
        built_widgets = {}
        _G.__ZEN_UI_REINJECT_FM_NAVBAR()
        local underline_count = 0
        for _i, entry in ipairs(built_widgets) do
            local widget = entry.widget
            assert.is_nil(widget._background_color)
            if widget.paintTo and widget.dimen.h == 2 then underline_count = underline_count + 1 end
            if widget.text == "Home" and widget.fgcolor then
                assert.are.same({ 0x33, 0x99, 0xFF, 255 }, widget.fgcolor)
            end
        end
        assert.are.equal(1, underline_count)
    end)

    it("switches every navbar style between accent and custom colors with icons or labels", function()
        local mock = package.loaded["ffi/blitbuffer"]
        ZenSpec.unload("ffi/blitbuffer")
        local Blitbuffer = require("ffi/blitbuffer")
        ZenSpec.replace("ffi/blitbuffer", mock)
        mock.ColorRGB32 = Blitbuffer.ColorRGB32
        mock.COLOR_BLACK = Blitbuffer.COLOR_BLACK
        local FrameContainer = package.loaded["ui/widget/container/framecontainer"]
        FrameContainer.paintTo = function() end
        screen_is_color = true
        local config = _G.__ZEN_UI_PLUGIN.config
        config.accent_color = "#204080"
        local navbar = config.navbar
        navbar.filled_background_opacity = 100
        local fm = make_instance()
        fm[1] = { fm.file_chooser }
        for _i, entry in ipairs({
            { "active_tab_underline", "active_tab_color" },
            { "active_tab_outlined", "outlined_color" },
            { "active_tab_filled", "filled_background_color" },
        }) do
            local style, key = entry[1], entry[2]
            navbar.active_tab_underline = style == "active_tab_underline"
            navbar.active_tab_outlined = style == "active_tab_outlined"
            navbar.active_tab_filled = style == "active_tab_filled"
            navbar[key] = { 12, 34, 56 }
            for _j, use_accent in ipairs({ true, false, true }) do
                navbar.active_tab_use_accent = use_accent
                local expected = use_accent and Blitbuffer.ColorRGB32(32, 64, 128, 255)
                    or Blitbuffer.ColorRGB32(12, 34, 56, 255)
                for _k, show_icons in ipairs({ false, true }) do
                    navbar.show_icons = show_icons
                    built_widgets = {}
                    _G.__ZEN_UI_REINJECT_FM_NAVBAR()
                    local checked = false
                    for _l, widget_entry in ipairs(built_widgets) do
                        local widget = widget_entry.widget
                        if style == "active_tab_underline" then
                            assert.is_nil(widget._tint_color)
                            if widget.text == "Home" and widget.fgcolor then
                                assert.are.equal(tostring(expected), tostring(widget.fgcolor))
                            end
                        end
                        if style == "active_tab_filled" and widget.text == "Home" and widget.fgcolor then
                            assert.are.equal(tostring(Blitbuffer.ColorRGB32(255, 255, 255, 255)),
                                tostring(widget.fgcolor))
                        elseif not show_icons and widget.text == "Home" and widget.fgcolor then
                            assert.are.equal(tostring(expected), tostring(widget.fgcolor))
                            checked = true
                        elseif style == "active_tab_filled" and widget.background then
                            assert.are.equal(tostring(expected), tostring(widget.background))
                            checked = true
                        elseif widget.paintTo and (
                                style == "active_tab_outlined" and widget.radius and widget.paintTo ~= FrameContainer.paintTo
                                or style == "active_tab_underline" and widget.dimen.h == 2) then
                            local color
                            local bb = {
                                paintRectRGB32 = function(_self, _x, _y, _w, _h, c) color = c end,
                                paintBorderRGB32 = function(_self, _x, _y, _w, _h, _border, c) color = c end,
                            }
                            widget:paintTo(bb, 0, 0)
                            assert.are.equal(tostring(expected), tostring(color))
                            checked = true
                        end
                    end
                    assert.is_true(checked)
                end
                assert.are.same({ 12, 34, 56 }, navbar[key])
            end
        end
    end)

    it("captures the active view and closes library overlays before Reader opens", function()
        local fm = make_instance()
        _G.__ZEN_UI_PLUGIN.config.features.restore_library_view = true
        assert.is_true(_G.__ZEN_UI_NAVBAR_OPEN_TAB("series"))
        shared.group_view.getActivePage = function(tab_id)
            assert.are.equal("series", tab_id)
            return 4
        end
        shared.group_view.getActiveDetail = function()
            return { group_name = "Saga", page = 3 }
        end
        calls = {}

        FileManager.onShowingReader(fm)

        assert.are.same({ "close_groups", "close_home" }, calls)
        assert.are.equal("series", _G.__ZEN_UI_LIBRARY_STATE.tab)
        assert.are.equal(4, _G.__ZEN_UI_LIBRARY_STATE.page)
        assert.are.equal("Saga", _G.__ZEN_UI_LIBRARY_STATE.detail_group)
        assert.are.equal(3, _G.__ZEN_UI_LIBRARY_STATE.detail_page)
    end)

    it("defers FileManager listing before opening Home after Reader closes", function()
        local fm = make_instance()
        _G.__ZEN_UI_OPEN_HOME_AFTER_FILEMANAGER = true
        calls = {}

        FileManager.showFiles(fm, "/library/subfolder", "/library/Book.epub")

        assert.are.same({ "base:/library:nil", "home" }, calls)
        assert.is_true(base_observation.hidden)
        assert.are.equal("/library", base_observation.deferred.path)
        assert.is_true(fm.invisible)
        assert.is_true(fm.file_chooser._zen_needs_full_listing)
        assert.is_nil(fm.file_chooser._zen_needs_cover_refresh)
        assert.are.equal("Home", _G.__ZEN_UI_ACTIVE_TAB_LABEL)
    end)
end)
