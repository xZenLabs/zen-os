describe("file browser item-table cache", function()
    local FileChooser
    local generated
    local saved_modules
    local saved_settings
    local saved_plugin
    local collate_mode
    local mixed
    local setting_values
    local history_times
    local descendant_times
    local source_items
    local directory_mtime
    local directory_entries
    local directory_mtimes
    local persisted_store
    local scheduled
    local filename_wrap
    local directory_wrap
    local home_invalidations
    local fake_now
    local attributes_calls
    local directory_reads
    local flat_directories
    local source_readable
    local listing_keys
    local calibre_files
    local change_listeners

    local module_names = {
        "common/cover_utils",
        "ui/widget/container/alphacontainer", "ui/bidi", "ffi/blitbuffer",
        "ui/widget/container/bottomcontainer", "ui/widget/container/centercontainer",
        "device", "ui/widget/filechooser", "ui/widget/container/framecontainer",
        "ui/widget/horizontalgroup", "ui/widget/horizontalspan", "ui/widget/imagewidget",
        "ui/widget/container/leftcontainer", "ui/widget/linewidget",
        "ui/widget/overlapgroup", "ui/widget/container/rightcontainer", "ui/size",
        "ui/widget/textboxwidget", "ui/widget/textwidget", "ui/widget/container/topcontainer",
        "ui/widget/verticalgroup", "ui/widget/verticalspan", "ffi/util",
        "libs/libkoreader-lfs", "common/history_index", "common/zen_logger",
        "common/paths", "modules/filebrowser/patches/library_font", "common/utils",
        "gettext", "apps/filemanager/filemanager", "luasettings",
        "config/preset_store", "ui/uimanager", "version",
        "common/shared_state", "common/book_sources", "common/book_status",
    }

    local function new_filechooser_class()
        return {
            collates = {
                title = { id = "title" },
                access = {
                    id = "access",
                    can_collate_mixed = true,
                    mandatory_func = function() return "2026-08-01 12:00" end,
                },
            },
            getCollate = function(self)
                return self.collates[collate_mode], collate_mode
            end,
            getMenuItemMandatory = function(_self, item, collate)
                return collate.mandatory_func(item)
            end,
            getListItem = function(self, _dirpath, filename, fullpath, attributes)
                return {
                    text = filename, path = fullpath, attr = attributes,
                    dim = self.ui and self.ui.selected_files[fullpath],
                }
            end,
            genItemTableFromPath = function(self, path)
                generated[path] = (generated[path] or 0) + 1
                if flat_directories then
                    self._zen_flat_view_directories = {}
                    for _i, dir in ipairs(flat_directories) do
                        self._zen_flat_view_directories[dir] = {
                            modification = directory_mtimes[dir] or directory_mtime,
                            change = directory_mtimes[dir] or directory_mtime,
                            size = 1, ino = 1,
                        }
                    end
                end
                return source_items[path] or { { path = path } }, source_readable[path]
            end,
            -- Like KOReader's: shows the listing it builds.
            refreshPath = function(self)
                self.shown_items = self:genItemTableFromPath(self.path)
            end,
        }
    end

    local function apply_new_filechooser()
        FileChooser = new_filechooser_class()
        ZenSpec.replace("ui/widget/filechooser", FileChooser)
        ZenSpec.unload("modules/filebrowser/patches/browser_item_table_cache")
        require("modules/filebrowser/patches/browser_item_table_cache")()
        return setmetatable({ name = "filemanager" }, { __index = FileChooser })
    end

    -- Snapshot writes happen on FlushSettings (suspend) / SaveSettings (FM close).
    local function run_scheduled()
        FileChooser:onFlushSettings()
    end

    before_each(function()
        generated = {}
        collate_mode = "title"
        mixed = false
        setting_values = {}
        history_times = {}
        descendant_times = {}
        source_items = {}
        directory_mtime = 1
        directory_entries = {}
        directory_mtimes = {}
        persisted_store = {
            data = {},
            flush = function(self) self.flushed = (self.flushed or 0) + 1 end,
        }
        scheduled = {}
        filename_wrap = function(text) return text end
        directory_wrap = function(text) return text end
        home_invalidations = {}
        fake_now = 0
        attributes_calls = 0
        directory_reads = 0
        flat_directories = nil
        source_readable = {}
        listing_keys = {}
        calibre_files = {}
        change_listeners = {}
        saved_modules = {}
        for _i, name in ipairs(module_names) do
            saved_modules[name] = package.loaded[name]
        end
        saved_settings = _G.G_reader_settings
        saved_plugin = _G.__ZEN_UI_PLUGIN

        FileChooser = new_filechooser_class()
        ZenSpec.replace("common/cover_utils", { BORDER_SIZE = 2 })
        for _i, name in ipairs({
            "ui/widget/container/alphacontainer", "ui/bidi", "ffi/blitbuffer",
            "ui/widget/container/bottomcontainer", "ui/widget/container/centercontainer",
            "ui/widget/container/framecontainer", "ui/widget/horizontalgroup",
            "ui/widget/horizontalspan", "ui/widget/imagewidget", "ui/widget/container/leftcontainer",
            "ui/widget/linewidget", "ui/widget/overlapgroup", "ui/widget/container/rightcontainer",
            "ui/widget/textboxwidget", "ui/widget/textwidget", "ui/widget/container/topcontainer",
            "ui/widget/verticalgroup", "ui/widget/verticalspan", "common/utils",
        }) do
            ZenSpec.replace(name, {})
        end
        ZenSpec.replace("device", { screen = { scaleBySize = function(_, value) return value end } })
        ZenSpec.replace("ui/widget/filechooser", FileChooser)
        ZenSpec.replace("ui/size", { line = { medium = 1 } })
        ZenSpec.replace("ffi/util", { realpath = function(path) return path end })
        ZenSpec.replace("libs/libkoreader-lfs", {
            attributes = function(path, field)
                attributes_calls = attributes_calls + 1
                if path:match("metadata%.calibre$") then
                    local file = calibre_files[path]
                    if not file then return nil end
                    local attr = {
                        mode = "file", modification = file.modification,
                        change = file.modification, size = file.size, ino = 1,
                    }
                    if field then return attr[field] end
                    return attr
                end
                local mode = path:match("%.[^/]+$") and "file" or "directory"
                local attr = {
                    mode = mode,
                    modification = directory_mtimes[path] or directory_mtime,
                    change = directory_mtimes[path] or directory_mtime,
                    size = 1,
                    ino = 1,
                }
                return field and attr[field] or attr
            end,
            dir = function(path)
                directory_reads = directory_reads + 1
                local entries = { ".", ".." }
                for _i, child in ipairs(directory_entries[path] or {}) do
                    entries[#entries + 1] = child
                end
                local index = 0
                return function()
                    index = index + 1
                    return entries[index]
                end
            end,
        })
        ZenSpec.replace("ui/bidi", { filename = filename_wrap, directory = directory_wrap })
        ZenSpec.replace("common/history_index", {
            load = function() return history_times end,
            fileTime = function(index, path) return index[path] end,
            maxDescendantTimes = function() return descendant_times end,
        })
        ZenSpec.replace("common/zen_logger", {
            now = function() return fake_now end,
            new = function()
                return { measure = function() end, dbg = function() end, warn = function() end }
            end,
        })
        ZenSpec.replace("common/paths", {
            getHomeDir = function() return "/library" end,
            normPath = function(path) return path end,
        })
        ZenSpec.replace("common/shared_state", {
            get = function(_plugin, key)
                if key ~= "home" then return end
                return {
                    invalidateBookCache = function(path, history_changed)
                        home_invalidations[#home_invalidations + 1] = {
                            path = path,
                            history_changed = history_changed,
                        }
                    end,
                }
            end,
        })
        ZenSpec.replace("modules/filebrowser/patches/library_font", {})
        ZenSpec.replace("gettext", function(text) return text end)
        ZenSpec.replace("apps/filemanager/filemanager", { setupLayout = function() end })
        ZenSpec.replace("luasettings", {
            open = function() return persisted_store end,
        })
        ZenSpec.replace("config/preset_store", {
            rootDir = function() return "/settings/ZenOS" end,
        })
        ZenSpec.replace("ui/uimanager", {
            scheduleIn = function(_self, _delay, callback)
                scheduled[#scheduled + 1] = callback
            end,
            unschedule = function(_self, callback)
                for index = #scheduled, 1, -1 do
                    if scheduled[index] == callback then table.remove(scheduled, index) end
                end
            end,
        })
        ZenSpec.replace("version", { version = "test-koreader" })
        ZenSpec.replace("common/book_sources", {
            listingKey = function(path) return listing_keys[path] or "" end,
            onChanged = function(listener) change_listeners[#change_listeners + 1] = listener end,
        })
        _G.G_reader_settings = {
            readSetting = function(_, key, default)
                if key == "collate" then return collate_mode end
                if setting_values[key] ~= nil then return setting_values[key] end
                return default
            end,
            isTrue = function(_, key)
                if key == "collate_mixed" then return mixed end
                return setting_values[key] == true
            end,
        }
        _G.__ZEN_UI_PLUGIN = {
            version = "test-plugin",
            config = {
                features = { browser_hide_up_folder = true, zen_mode = true },
                browser_hide_up_folder = { hide_up_folder = true, lock_home_folder = "zen" },
            },
        }
        ZenSpec.unload("modules/filebrowser/patches/browser_item_table_cache")
        require("modules/filebrowser/patches/browser_item_table_cache")()
    end)

    after_each(function()
        if FileChooser and FileChooser._zen_cancel_item_table_cache_persist then
            FileChooser:_zen_cancel_item_table_cache_persist()
        end
        ZenSpec.unload("modules/filebrowser/patches/browser_item_table_cache")
        _G.__ZEN_UI_DEFER_FILEMANAGER_LISTING = nil
        _G.__ZEN_UI_LAST_READ_FILE = nil
        for _i, name in ipairs(module_names) do
            package.loaded[name] = saved_modules[name]
        end
        _G.G_reader_settings = saved_settings
        _G.__ZEN_UI_PLUGIN = saved_plugin
    end)

    it("rebuilds item selection state when scanning an unchanged file", function()
        local chooser = setmetatable({
            name = "filemanager", ui = { selected_files = {} },
        }, { __index = FileChooser })
        local attr = { mode = "file", modification = 1 }
        local first = chooser:getListItem("/library", "a.epub", "/library/a.epub", attr,
            FileChooser.collates.title)
        chooser.ui.selected_files["/library/a.epub"] = true
        local second = chooser:getListItem("/library", "a.epub", "/library/a.epub", attr,
            FileChooser.collates.title)
        assert.is_nil(first.dim)
        assert.is_true(second.dim)
    end)

    it("propagates KOReader folder readability and skips caching unreadable folders", function()
        local chooser = setmetatable({ name = "filemanager" }, { __index = FileChooser })
        source_readable["/locked"] = false

        local _items, readable = chooser:genItemTableFromPath("/locked")
        assert.is_false(readable)
        _items, readable = chooser:genItemTableFromPath("/locked")
        assert.is_false(readable)
        assert.are.equal(2, generated["/locked"])

        _items, readable = chooser:genItemTableFromPath("/library")
        assert.is_true(readable)
        _items, readable = chooser:genItemTableFromPath("/library")
        assert.is_true(readable)
        assert.are.equal(1, generated["/library"])
    end)
    it("keeps the library root cached while a child folder is open", function()
        local chooser = setmetatable({ name = "filemanager" }, { __index = FileChooser })

        chooser:genItemTableFromPath("/library")
        chooser:genItemTableFromPath("/library/series")
        chooser:genItemTableFromPath("/library")

        assert.are.equal(1, generated["/library"])
        assert.are.equal(1, generated["/library/series"])
    end)

    it("refreshes a parent listing when a child folder changes", function()
        directory_mtimes["/library"] = 1
        directory_mtimes["/library/series"] = 1
        source_items["/library"] = {
            {
                text = "series/", path = "/library/series",
                mandatory = "1 \xef\x80\x96", attr = { mode = "directory", modification = 1 },
            },
        }
        local chooser = setmetatable({ name = "filemanager" }, { __index = FileChooser })

        local before = chooser:genItemTableFromPath("/library")
        assert.are.equal("1 \xef\x80\x96", before[1].mandatory)

        -- Within the child-validation window the cached listing is reused...
        local quick = chooser:genItemTableFromPath("/library")
        assert.are.equal(1, generated["/library"])
        assert.are.equal(before, quick)

        -- ...and the next full validation detects the changed child folder.
        fake_now = fake_now + 10
        directory_mtimes["/library/series"] = 2
        source_items["/library"] = {
            {
                text = "series/", path = "/library/series",
                mandatory = "2 \xef\x80\x96", attr = { mode = "directory", modification = 2 },
            },
        }
        local after = chooser:genItemTableFromPath("/library")

        assert.are.equal("2 \xef\x80\x96", after[1].mandatory)
        assert.are.equal(2, generated["/library"])
    end)

    it("returns a synthetic empty list only during hidden Home bootstrap", function()
        local chooser = setmetatable({ name = "filemanager" }, { __index = FileChooser })
        _G.__ZEN_UI_DEFER_FILEMANAGER_LISTING = { path = "/library" }

        local deferred = chooser:genItemTableFromPath("/library")
        assert.are.same({}, deferred)
        assert.is_nil(generated["/library"])

        _G.__ZEN_UI_DEFER_FILEMANAGER_LISTING = nil
        local materialized = chooser:genItemTableFromPath("/library")
        assert.are.equal(1, #materialized)
        assert.are.equal(1, generated["/library"])
    end)

    it("refreshes flat listings immediately after nested additions and deletions", function()
        flat_directories = { "/library", "/library/Author", "/library/Author/Title" }
        directory_mtimes["/library/Author/Title"] = 1
        source_items["/library"] = {}
        local chooser = setmetatable({ name = "filemanager" }, { __index = FileChooser })
        assert.are.same({}, chooser:genItemTableFromPath("/library"))
        chooser:genItemTableFromPath("/library")
        assert.are.equal(1, generated["/library"])

        directory_mtimes["/library/Author/Title"] = 2
        source_items["/library"] = {
            { path = "/library/Author/Title/Book.epub", is_file = true },
        }
        assert.are.equal(1, #chooser:genItemTableFromPath("/library"))
        directory_mtimes["/library/Author/Title"] = 3
        source_items["/library"] = {}
        assert.are.same({}, chooser:genItemTableFromPath("/library"))
        assert.are.equal(3, generated["/library"])
    end)

    it("rescans flat listings built in a directory's timestamp second", function()
        local scan_time = os.time()
        local time_stub = stub(os, "time", function() return scan_time end)
        finally(function() time_stub:revert() end)
        directory_mtime = scan_time
        flat_directories = { "/library", "/library/Nested" }
        local book = { path = "/library/Nested/Book.epub", is_file = true }
        source_items["/library"] = { book }
        local chooser = setmetatable({ name = "filemanager" }, { __index = FileChooser })
        chooser:genItemTableFromPath("/library")
        source_items["/library"] = {}
        assert.are.same({}, chooser:genItemTableFromPath("/library"))
        run_scheduled()
        source_items["/library"] = { book }
        -- FAT32 keeps timestamps in 2 s steps, so the listing is trusted again
        -- only once the clock is two seconds past the directory's timestamp.
        scan_time = scan_time + 2

        chooser = apply_new_filechooser()
        assert.are.same({ book }, chooser:genItemTableFromPath("/library"))
        chooser:genItemTableFromPath("/library")
        assert.are.equal(3, generated["/library"])
    end)

    it("validates all scanned flat directories after restoring a snapshot", function()
        flat_directories = { "/library", "/library/Author", "/library/Author/Series/Title" }
        directory_mtimes["/library/Author/Series/Title"] = 1
        local chooser = setmetatable({ name = "filemanager" }, { __index = FileChooser })
        chooser:genItemTableFromPath("/library")
        run_scheduled()

        chooser = apply_new_filechooser()
        chooser:genItemTableFromPath("/library")
        assert.are.equal("disk_hit", chooser._zen_last_item_table_cache_result.cache)

        directory_mtimes["/library/Author/Series/Title"] = 2
        source_items["/library"] = {}
        assert.are.same({}, chooser:genItemTableFromPath("/library"))
        assert.are.equal(2, generated["/library"])
    end)

    it("refreshes cached folders when up-folder visibility changes", function()
        local chooser = setmetatable({ name = "filemanager" }, { __index = FileChooser })

        chooser:genItemTableFromPath("/library/series")
        _G.__ZEN_UI_PLUGIN.config.browser_hide_up_folder.hide_up_folder = false
        chooser:genItemTableFromPath("/library/series")

        assert.are.equal(2, generated["/library/series"])
    end)

    it("refreshes cached folders when series visibility changes", function()
        local chooser = setmetatable({ name = "filemanager" }, { __index = FileChooser })

        chooser:genItemTableFromPath("/library")
        _G.__ZEN_UI_PLUGIN.config.features.hide_grouped_series = true
        chooser:genItemTableFromPath("/library")
        _G.__ZEN_UI_PLUGIN.config.features.automatic_series_grouping = false
        chooser:genItemTableFromPath("/library")

        assert.are.equal(3, generated["/library"])
    end)

    it("keys listings by stock parent-folder and hold-directory settings", function()
        local chooser = setmetatable({ name = "filemanager" }, { __index = FileChooser })

        chooser:genItemTableFromPath("/library/series")
        setting_values.show_parent_folder = false
        chooser:genItemTableFromPath("/library/series")
        chooser.show_current_dir_for_hold = true
        chooser:genItemTableFromPath("/library/series")

        assert.are.equal(3, generated["/library/series"])
    end)

    it("refreshes a folder when the books a source adds to it change", function()
        local chooser = setmetatable({ name = "filemanager" }, { __index = FileChooser })

        listing_keys["/library"] = "cloud=v1"
        chooser:genItemTableFromPath("/library")
        chooser:genItemTableFromPath("/library")
        listing_keys["/library"] = "cloud=v2"
        chooser:genItemTableFromPath("/library")
        chooser:genItemTableFromPath("/library/series")
        listing_keys["/library"] = "cloud=v3"
        chooser:genItemTableFromPath("/library/series")

        assert.are.equal(2, generated["/library"])
        assert.are.equal(1, generated["/library/series"])
    end)

    describe("when book sources change", function()
        local chooser, redrawn, ticks

        before_each(function()
            chooser = setmetatable({ name = "filemanager", path = "/library" },
                { __index = FileChooser })
            redrawn = 0
            chooser.refreshPath = function() redrawn = redrawn + 1 end
            package.loaded["apps/filemanager/filemanager"].instance = { file_chooser = chooser }
            ticks = {}
            package.loaded["ui/uimanager"].nextTick = function(_self, callback)
                ticks[#ticks + 1] = callback
            end
        end)

        -- Builds and shows the listing (the class's refreshPath: the
        -- chooser's own one counts redraws).
        local function show()
            FileChooser.refreshPath(chooser)
        end

        local function report(paths, kind)
            assert.are.equal(1, #change_listeners)
            change_listeners[1](paths, kind or "books")
        end

        local function run_ticks()
            local pending = ticks
            ticks = {}
            for _i, callback in ipairs(pending) do callback() end
        end

        it("redraws the shown folder once after its books change", function()
            report({ "/library/a.epub" })
            report({ "/library/b.epub" })
            assert.are.equal(0, redrawn)
            assert.are.equal(1, #ticks)
            run_ticks()
            assert.are.equal(1, redrawn)

            -- Books in a folder below it (counted, or shown in flat view).
            report({ "/library/Author/c.epub" })
            run_ticks()
            assert.are.equal(2, redrawn)

            -- Not for books in another folder.
            report({ "/other/d.epub" })
            run_ticks()
            assert.are.equal(2, redrawn)
        end)

        it("redraws the folder a book went to from a source path with no folder", function()
            report({ "cloud:123", "/library/title.epub" })
            run_ticks()
            assert.are.equal(1, redrawn)
        end)

        it("redraws when the sources' books in its listing change", function()
            listing_keys["/library"] = "cloud=v1"
            show()
            report()
            run_ticks()
            assert.are.equal(0, redrawn)

            listing_keys["/library"] = "cloud=v2"
            report()
            run_ticks()
            assert.are.equal(1, redrawn)
        end)

        it("redraws when a listing nobody has seen yet acknowledged the change", function()
            listing_keys["/library"] = "cloud=v1"
            show()
            listing_keys["/library"] = "cloud=v2"
            report()
            -- Home's queries and warming build the folder before the tick.
            chooser:genItemTableFromPath("/library")
            chooser:_zen_warm_item_table("/library")
            run_ticks()
            assert.are.equal(1, redrawn)
        end)

        it("redraws after a status change only when it lists sources' books", function()
            report(nil, "status")
            run_ticks()
            assert.are.equal(0, redrawn)

            listing_keys["/library"] = "cloud=v1"
            show()
            report(nil, "status")
            run_ticks()
            assert.are.equal(1, redrawn)
        end)

        it("rebuilds the items, keeping the listing, after a status change", function()
            local rebuilt = 0
            chooser.updateItems = function(_self, select_number, no_recalculate_dimen)
                assert.is_nil(select_number)
                assert.is_true(no_recalculate_dimen)
                rebuilt = rebuilt + 1
            end
            report(nil, "status")
            run_ticks()
            assert.are.equal(0, redrawn)
            assert.are.equal(1, rebuilt)

            -- Not after a history change: no badge changed.
            report(nil, "history")
            run_ticks()
            assert.are.equal(1, rebuilt)

            -- A listing that is out of date is rebuilt instead.
            listing_keys["/library"] = "cloud=v1"
            show()
            report(nil, "status")
            run_ticks()
            assert.are.equal(1, redrawn)
            assert.are.equal(1, rebuilt)
        end)

        it("rebuilds the items when a source comes or goes", function()
            local rebuilt = 0
            chooser.updateItems = function() rebuilt = rebuilt + 1 end
            show()
            report(nil, "books")
            run_ticks()
            assert.are.equal(0, rebuilt)

            -- With other reports in the same tick, still once.
            report(nil, "sources")
            report(nil, "books")
            run_ticks()
            assert.are.equal(0, redrawn)
            assert.are.equal(1, rebuilt)

            -- A listing that is out of date is rebuilt instead.
            listing_keys["/library"] = "cloud=v1"
            report(nil, "sources")
            run_ticks()
            assert.are.equal(1, redrawn)
            assert.are.equal(1, rebuilt)
        end)

        it("redraws after a history change when sorted by last read", function()
            report(nil, "history")
            run_ticks()
            assert.are.equal(0, redrawn)
            collate_mode = "access"
            report(nil, "history")
            run_ticks()
            assert.are.equal(1, redrawn)
        end)

        it("redraws after a history change when the folder's own sort is by last read", function()
            local real = rawget(_G, "__ZEN_FOLDER_SORT")
            finally(function() _G.__ZEN_FOLDER_SORT = real end)
            _G.__ZEN_FOLDER_SORT = {
                get = function(path) if path == "/library" then return { collate = "access" } end end,
            }
            report(nil, "history")
            run_ticks()
            assert.are.equal(1, redrawn)
        end)

        it("reads history times again after a history change", function()
            local real = package.loaded["readhistory"]
            finally(function() package.loaded["readhistory"] = real end)
            package.loaded["readhistory"] = { hist = { { file = "/library/a.epub", time = 1 } } }
            local HistoryIndex = package.loaded["common/history_index"]
            local load, loads = HistoryIndex.load, 0
            HistoryIndex.load = function(...) loads = loads + 1 return load(...) end
            collate_mode = "access"
            chooser:genItemTableFromPath("/library")
            chooser:genItemTableFromPath("/library")
            local before = loads
            assert.is_true(before > 0)

            -- The same history entries, one with a new time: only the report tells.
            package.loaded["readhistory"].hist[1].time = 2
            report(nil, "history")
            chooser:genItemTableFromPath("/library")
            assert.is_true(loads > before)
        end)

        it("reads history times again after a history change with no browser open", function()
            local real = package.loaded["readhistory"]
            finally(function() package.loaded["readhistory"] = real end)
            package.loaded["readhistory"] = { hist = { { file = "/library/a.epub", time = 1 } } }
            local HistoryIndex = package.loaded["common/history_index"]
            local load, loads = HistoryIndex.load, 0
            HistoryIndex.load = function(...) loads = loads + 1 return load(...) end
            collate_mode = "access"
            chooser:genItemTableFromPath("/library")
            local before = loads
            assert.is_true(before > 0)

            local FileManager = package.loaded["apps/filemanager/filemanager"]
            local instance = FileManager.instance
            FileManager.instance = nil
            package.loaded["readhistory"].hist[1].time = 2
            report(nil, "history")
            assert.are.equal(0, #ticks)

            FileManager.instance = instance
            chooser:genItemTableFromPath("/library")
            assert.is_true(loads > before)
        end)

        it("leaves a browser that isn't shown alone", function()
            package.loaded["apps/filemanager/filemanager"].instance = nil
            report({ "/library/a.epub" })
            assert.are.equal(0, #ticks)
        end)
    end)

    it("rejects a persisted listing once its book source is gone", function()
        listing_keys["/library"] = "cloud=v1"
        local chooser = setmetatable({ name = "filemanager" }, { __index = FileChooser })
        chooser:genItemTableFromPath("/library")
        run_scheduled()

        local same = apply_new_filechooser()
        same:genItemTableFromPath("/library")
        assert.are.equal(1, generated["/library"])

        listing_keys["/library"] = nil
        local removed = apply_new_filechooser()
        removed:genItemTableFromPath("/library")
        assert.are.equal(2, generated["/library"])
    end)

    it("promotes a folder when one of its descendant books is read", function()
        collate_mode = "access"
        mixed = true
        source_items["/library"] = {
            {
                text = "Earlier/", path = "/library/Earlier",
                mandatory = "1 \xef\x80\x96", attr = { mode = "directory", modification = 1 },
            },
            {
                text = "Later/", path = "/library/Later",
                mandatory = "2 \xef\x80\x96", attr = { mode = "directory", modification = 1 },
            },
        }
        descendant_times = {
            ["/library/Earlier"] = 20,
            ["/library/Later"] = 10,
        }
        directory_mtimes["/library/Earlier"] = 1
        directory_mtimes["/library/Later"] = 1
        local chooser = setmetatable({ name = "filemanager" }, { __index = FileChooser })

        local before = chooser:genItemTableFromPath("/library")
        assert.are.equal("Earlier/", before[1].text)
        assert.are.equal("1 \xef\x80\x96", before[1].mandatory)

        descendant_times["/library/Later"] = 30
        directory_mtime = 2
        _G.__ZEN_UI_LAST_READ_FILE = "/library/Later/book.epub"
        local stat_base = attributes_calls
        local after = chooser:genItemTableFromPath("/library")

        -- The refresh re-sorts without scanning the child directories again
        -- (only the root signature for the cache key).
        assert.are.equal(1, attributes_calls - stat_base)
        assert.are.equal("Later/", after[1].text)
        assert.are.equal("2 \xef\x80\x96", after[1].mandatory)
        assert.are.equal(1, generated["/library"])
        assert.are.same({ {
            path = "/library/Later/book.epub",
            history_changed = true,
        } }, home_invalidations)
        assert.is_nil(_G.__ZEN_UI_LAST_READ_FILE)
    end)

    it("sorts access collate oldest-first when reverse collate is enabled", function()
        collate_mode = "access"
        mixed = true
        setting_values["reverse_collate"] = true
        source_items["/library"] = {
            {
                text = "Old/", path = "/library/Old",
                mandatory = "1 \xef\x80\x96", attr = { mode = "directory", modification = 1 },
            },
            {
                text = "New/", path = "/library/New",
                mandatory = "2 \xef\x80\x96", attr = { mode = "directory", modification = 1 },
            },
        }
        descendant_times = {
            ["/library/Old"] = 10,
            ["/library/New"] = 20,
        }
        directory_mtimes["/library/Old"] = 1
        directory_mtimes["/library/New"] = 1
        local chooser = setmetatable({ name = "filemanager" }, { __index = FileChooser })

        local result = chooser:genItemTableFromPath("/library")
        assert.are.equal("Old/", result[1].text)
        assert.are.equal("New/", result[2].text)

        -- Memory-hit refresh re-applies the order without regenerating.
        local second = chooser:genItemTableFromPath("/library")
        assert.are.equal(1, generated["/library"])
        assert.are.equal("Old/", second[1].text)
        assert.are.equal("New/", second[2].text)
    end)

    it("skips child-folder scans for history-based access sorting", function()
        local chooser = setmetatable({ name = "filemanager" }, { __index = FileChooser })
        local item = chooser:getListItem("/library", "series", "/library/series",
            { mode = "directory", modification = 1, access = 2 }, FileChooser.collates.access)

        assert.are.equal(0, directory_reads)
        assert.are.equal(0, attributes_calls)
        assert.are.equal(2, item.attr.access)
    end)

    it("resolves only paths that are there for last-read sorting", function()
        -- Looking up a missing name (a library source's book, a deleted book
        -- still in the history) is slow on a Kobo, and realpath() of one
        -- fails, leaving the path as it was.
        collate_mode = "access"
        source_items["/library"] = {
            { text = "real.epub", path = "/library/real.epub", attr = { mode = "file", modification = 1 } },
        }
        package.loaded["common/book_sources"].isLibraryBook = function(path)
            return path == "/library/cloud.epub"
        end
        local lfs = package.loaded["libs/libkoreader-lfs"]
        local stat = lfs.attributes
        local stated = {}
        lfs.attributes = function(path, field)
            stated[path] = true
            if path == "/library/deleted.epub" then return nil end
            return stat(path, field)
        end
        local resolved = {}
        package.loaded["ffi/util"].realpath = function(path)
            resolved[#resolved + 1] = path
            return "/real" .. path
        end
        local normalized
        package.loaded["common/history_index"].load = function(normalize)
            normalized = { normalize("/library/cloud.epub"), normalize("/library/deleted.epub"),
                normalize("/library/real.epub") }
            return history_times
        end
        local chooser = setmetatable({ name = "filemanager" }, { __index = FileChooser })

        chooser:genItemTableFromPath("/library")

        assert.are.same({ "/library/cloud.epub", "/library/deleted.epub", "/real/library/real.epub" }, normalized)
        assert.are.same({ "/library/real.epub" }, resolved)
        assert.is_nil(stated["/library/cloud.epub"], "a library source's book: no file system look-up")
        assert.is_true(stated["/library/deleted.epub"])
    end)

    it("restores a scalar-only listing snapshot in a fresh cache instance", function()
        source_items["/library"] = {
            {
                text = "Book.epub", path = "/library/Book.epub",
                attr = { mode = "file", modification = 7, size = 12 },
                is_file = true, bidi_wrap_func = filename_wrap,
            },
        }
        local chooser = setmetatable({ name = "filemanager" }, { __index = FileChooser })

        chooser:genItemTableFromPath("/library")
        run_scheduled()
        assert.are.equal(1, generated["/library"])
        local saved = persisted_store.data.values["/library"].table[1]
        assert.is_nil(saved.bidi_wrap_func)
        assert.are.same({ mode = "file", modification = 7, size = 12 }, saved.attr)

        local restored_chooser = apply_new_filechooser()
        local restored = restored_chooser:genItemTableFromPath("/library")
        assert.are.equal(1, generated["/library"])
        assert.are.equal(filename_wrap, restored[1].bidi_wrap_func)
        assert.are.equal("disk_hit",
            restored_chooser._zen_last_item_table_cache_result.cache)
    end)

    it("rejects stale and incompatible persisted snapshots", function()
        source_items["/library"] = {
            { text = "Book.epub", path = "/library/Book.epub", is_file = true },
        }
        local chooser = setmetatable({ name = "filemanager" }, { __index = FileChooser })
        chooser:genItemTableFromPath("/library")
        run_scheduled()

        directory_mtime = 2
        local stale_chooser = apply_new_filechooser()
        stale_chooser:genItemTableFromPath("/library")
        assert.are.equal(2, generated["/library"])
        run_scheduled()

        _G.__ZEN_UI_PLUGIN.version = "next-plugin"
        local incompatible_chooser = apply_new_filechooser()
        incompatible_chooser:genItemTableFromPath("/library")
        assert.are.equal(3, generated["/library"])
        assert.are.equal("miss",
            incompatible_chooser._zen_last_item_table_cache_result.cache)
    end)

    it("reuses normal listings when only a grandchild directory changed", function()
        directory_entries["/library"] = { "series" }
        directory_entries["/library/series"] = { "volume" }
        directory_entries["/library/series/volume"] = { "Book.epub" }
        directory_mtimes["/library"] = 1
        directory_mtimes["/library/series"] = 1
        directory_mtimes["/library/series/volume"] = 1
        source_items["/library"] = {
            {
                text = "series/", path = "/library/series",
                attr = { mode = "directory", modification = 1 },
            },
        }
        local chooser = setmetatable({ name = "filemanager" }, { __index = FileChooser })
        chooser:genItemTableFromPath("/library")
        run_scheduled()
        assert.are.equal(0, directory_reads)
        assert.are.equal("root", persisted_store.data.values["/library"].tree_signature_mode)

        directory_mtimes["/library/series/volume"] = 2
        local restored_chooser = apply_new_filechooser()
        restored_chooser:genItemTableFromPath("/library")

        assert.are.equal(1, generated["/library"])
        assert.are.equal("disk_hit", restored_chooser._zen_last_item_table_cache_result.cache)
    end)

    it("rejects a recursive flat listing when a depth-two directory changed", function()
        directory_entries["/library"] = { "series" }
        directory_entries["/library/series"] = { "volume" }
        directory_mtimes["/library/series/volume"] = 1
        source_items["/library"] = {
            { text = "Book.epub", path = "/library/series/volume/Book.epub", is_file = true },
        }
        local chooser = setmetatable({ name = "filemanager", show_flat_view = true },
            { __index = FileChooser })
        chooser:genItemTableFromPath("/library")
        run_scheduled()
        assert.are.equal("full", persisted_store.data.values["/library"].tree_signature_mode)

        directory_mtimes["/library/series/volume"] = 2
        local restored_chooser = apply_new_filechooser()
        restored_chooser.show_flat_view = true
        restored_chooser:genItemTableFromPath("/library")

        assert.are.equal(2, generated["/library"])
        assert.are.equal("miss", restored_chooser._zen_last_item_table_cache_result.cache)
    end)

    it("persists a normal listing without traversing a large tree", function()
        directory_entries["/library"] = {}
        for index = 1, 257 do
            directory_entries["/library"][index] = "folder" .. index
        end
        source_items["/library"] = {
            { text = "Book.epub", path = "/library/Book.epub", is_file = true },
        }
        local chooser = setmetatable({ name = "filemanager" }, { __index = FileChooser })

        chooser:genItemTableFromPath("/library")
        run_scheduled()

        local saved = persisted_store.data.values["/library"]
        assert.is_not_nil(saved)
        assert.are.equal("root", saved.tree_signature_mode)
        assert.are.equal(0, directory_reads)
        assert.are.equal(1, #persisted_store.data.order)

        local restored_chooser = apply_new_filechooser()
        local restored = restored_chooser:genItemTableFromPath("/library")
        assert.are.equal(1, #restored)
        assert.are.equal(1, generated["/library"])
        assert.are.equal("disk_hit",
            restored_chooser._zen_last_item_table_cache_result.cache)
    end)

    it("rejects a root-validated snapshot when the root changes", function()
        directory_entries["/library"] = {}
        for index = 1, 257 do
            directory_entries["/library"][index] = "folder" .. index
        end
        source_items["/library"] = {
            { text = "Book.epub", path = "/library/Book.epub", is_file = true },
        }
        local chooser = setmetatable({ name = "filemanager" }, { __index = FileChooser })
        chooser:genItemTableFromPath("/library")
        run_scheduled()
        assert.are.equal("root", persisted_store.data.values["/library"].tree_signature_mode)

        directory_mtime = 2
        local restored_chooser = apply_new_filechooser()
        restored_chooser:genItemTableFromPath("/library")

        assert.are.equal(2, generated["/library"])
        assert.are.equal("miss", restored_chooser._zen_last_item_table_cache_result.cache)
    end)

    it("rejects a root-only snapshot for recursive flat view", function()
        directory_entries["/library"] = {}
        for index = 1, 257 do
            directory_entries["/library"][index] = "folder" .. index
        end
        source_items["/library"] = {
            { text = "Book.epub", path = "/library/Book.epub", is_file = true },
        }
        local chooser = setmetatable({
            name = "filemanager",
            show_flat_view = true,
        }, { __index = FileChooser })

        chooser:genItemTableFromPath("/library")
        run_scheduled()

        assert.is_nil(persisted_store.data.values["/library"])
        assert.are.equal(0, #persisted_store.data.order)
    end)

    it("ignores sidecar directories while building a full tree signature", function()
        directory_entries["/library"] = { "series" }
        for index = 1, 300 do
            directory_entries["/library"][#directory_entries["/library"] + 1] =
                "Book" .. index .. ".sdr"
        end
        source_items["/library"] = {
            { text = "Book.epub", path = "/library/Book.epub", is_file = true },
        }
        local chooser = setmetatable({ name = "filemanager", show_flat_view = true },
            { __index = FileChooser })

        chooser:genItemTableFromPath("/library")
        run_scheduled()

        local saved = persisted_store.data.values["/library"]
        assert.is_not_nil(saved)
        assert.are.equal("full", saved.tree_signature_mode)

        local restored_chooser = apply_new_filechooser()
        restored_chooser.show_flat_view = true
        restored_chooser:genItemTableFromPath("/library")
        assert.are.equal(1, generated["/library"])
        assert.are.equal("disk_hit",
            restored_chooser._zen_last_item_table_cache_result.cache)
        assert.are.equal("full",
            restored_chooser._zen_last_item_table_cache_result.signature_mode)
    end)

    it("does not restore or write snapshots while a status filter is active", function()
        source_items["/library"] = {
            { text = "All.epub", path = "/library/All.epub", is_file = true },
        }
        local chooser = setmetatable({ name = "filemanager" }, { __index = FileChooser })
        chooser:genItemTableFromPath("/library")
        run_scheduled()

        source_items["/library"] = {
            { text = "Reading.epub", path = "/library/Reading.epub", is_file = true },
        }
        local filtered_chooser = apply_new_filechooser()
        FileChooser.show_filter = { status = { reading = true } }
        local filtered = filtered_chooser:genItemTableFromPath("/library")
        run_scheduled()

        assert.are.equal(2, generated["/library"])
        assert.are.equal("Reading.epub", filtered[1].text)
        assert.are.equal("miss", filtered_chooser._zen_last_item_table_cache_result.cache)
        assert.are.equal("All.epub", persisted_store.data.values["/library"].table[1].text)
    end)

    it("does not persist item tables containing runtime objects", function()
        source_items["/library"] = {
            {
                text = "Book.epub", path = "/library/Book.epub", is_file = true,
                callback = function() end,
            },
        }
        local chooser = setmetatable({ name = "filemanager" }, { __index = FileChooser })

        chooser:genItemTableFromPath("/library")
        run_scheduled()

        assert.is_nil(persisted_store.data.values)
        assert.are.equal(1, generated["/library"])
    end)

    it("warms only the item table and reports whether the listing was reused", function()
        source_items["/library"] = {
            { text = "Book.epub", path = "/library/Book.epub", is_file = true },
        }
        local chooser = setmetatable({ name = "filemanager" }, { __index = FileChooser })

        local first, first_detail = chooser:_zen_warm_item_table("/library")
        local second, second_detail = chooser:_zen_warm_item_table("/library")

        assert.are.equal(1, #first)
        assert.are.equal(1, #second)
        assert.are.equal("miss", first_detail.cache)
        assert.are.equal("memory_hit", second_detail.cache)
        assert.are.equal(1, generated["/library"])
    end)

    it("hands a warmed listing to the next generation exactly once", function()
        source_items["/library"] = {
            { text = "Book.epub", path = "/library/Book.epub", is_file = true },
        }
        local chooser = setmetatable({ name = "filemanager" }, { __index = FileChooser })
        local warmed = chooser:_zen_warm_item_table("/library")

        assert.is_true(chooser:_zen_prepare_item_table("/library", warmed))
        local prepared = chooser:genItemTableFromPath("/library")
        assert.is_true(rawequal(warmed, prepared))
        assert.are.equal("prepared", chooser._zen_last_item_table_cache_result.cache)
        assert.is_nil(chooser._zen_prepared_item_table)

        local cached = chooser:genItemTableFromPath("/library")
        assert.is_true(rawequal(warmed, cached))
        assert.are.equal("memory_hit", chooser._zen_last_item_table_cache_result.cache)
        assert.are.equal(1, generated["/library"])
    end)

    it("rejects a prepared listing when its generation key changes", function()
        local chooser = setmetatable({ name = "filemanager" }, { __index = FileChooser })
        local warmed = chooser:_zen_warm_item_table("/library")
        assert.is_true(chooser:_zen_prepare_item_table("/library", warmed))

        mixed = true
        chooser:genItemTableFromPath("/library")

        assert.are.equal("miss", chooser._zen_last_item_table_cache_result.cache)
        assert.are.equal(2, generated["/library"])
        assert.is_nil(chooser._zen_prepared_item_table)
    end)

    it("clears a matching prepared listing during path invalidation", function()
        local chooser = setmetatable({ name = "filemanager" }, { __index = FileChooser })
        local warmed = chooser:_zen_warm_item_table("/library")
        assert.is_true(chooser:_zen_prepare_item_table("/library", warmed))

        assert.is_true(chooser:_zen_invalidate_item_table_path("/library"))
        assert.is_nil(chooser._zen_prepared_item_table)
        chooser:genItemTableFromPath("/library")
        assert.are.equal(2, generated["/library"])
    end)

    it("invalidates only the requested listing snapshot", function()
        local chooser = setmetatable({ name = "filemanager" }, { __index = FileChooser })
        chooser:_zen_warm_item_table("/library")
        chooser:_zen_warm_item_table("/library/series")

        assert.is_true(chooser:_zen_invalidate_item_table_path("/library"))
        chooser:_zen_warm_item_table("/library")
        chooser:_zen_warm_item_table("/library/series")

        assert.are.equal(2, generated["/library"])
        assert.are.equal(1, generated["/library/series"])
    end)

    it("defers snapshot writes to a flush event and cancels them before cleanup", function()
        local chooser = setmetatable({ name = "filemanager" }, { __index = FileChooser })
        chooser:genItemTableFromPath("/library")
        chooser:_zen_clear_item_table_cache()
        chooser:_zen_clear_item_table_cache()

        assert.are.equal(0, #scheduled)
        assert.is_nil(persisted_store.flushed)
        chooser:_zen_cancel_item_table_cache_persist()
        persisted_store.data = { removed = true }
        run_scheduled()
        chooser:onSaveSettings()

        assert.is_nil(persisted_store.flushed)
        assert.are.same({ removed = true }, persisted_store.data)
    end)

    it("batches several listings into one write and skips idle flushes", function()
        local chooser = setmetatable({ name = "filemanager" }, { __index = FileChooser })
        chooser:genItemTableFromPath("/library")
        chooser:genItemTableFromPath("/library/series")
        chooser:onSaveSettings()
        chooser:onFlushSettings()

        assert.are.equal(1, persisted_store.flushed)
        assert.are.same({ "/library", "/library/series" }, persisted_store.data.order)
    end)

    it("does not rewrite the snapshot when a reader return only reorders history", function()
        collate_mode = "access"
        source_items["/library"] = {
            { text = "A.epub", path = "/library/A.epub", is_file = true,
                attr = { mode = "file", modification = 1 } },
        }
        local chooser = setmetatable({ name = "filemanager" }, { __index = FileChooser })
        chooser:genItemTableFromPath("/library")
        run_scheduled()
        assert.are.equal(1, persisted_store.flushed)

        directory_mtime = 2
        _G.__ZEN_UI_LAST_READ_FILE = "/library/A.epub"
        chooser:genItemTableFromPath("/library")
        run_scheduled()

        assert.are.equal("history_reorder", chooser._zen_last_item_table_cache_result.cache)
        assert.are.equal(1, persisted_store.flushed)
    end)

    it("drops a deferred snapshot whose folder changed before the flush", function()
        source_items["/library"] = {
            { text = "Book.epub", path = "/library/Book.epub", is_file = true },
        }
        local chooser = setmetatable({ name = "filemanager" }, { __index = FileChooser })
        chooser:genItemTableFromPath("/library")
        directory_mtime = 2
        run_scheduled()

        assert.is_nil(persisted_store.data.values["/library"])
    end)

    it("releases the loaded snapshot after a flush and reloads only for a matching key", function()
        source_items["/library"] = {
            { text = "Book.epub", path = "/library/Book.epub", is_file = true },
        }
        local opens = 0
        package.loaded["luasettings"].open = function()
            opens = opens + 1
            return persisted_store
        end
        local chooser = setmetatable({ name = "filemanager" }, { __index = FileChooser })
        chooser:genItemTableFromPath("/library")
        run_scheduled()
        assert.are.equal(1, opens)

        chooser:genItemTableFromPath("/library/other")
        assert.are.equal(1, opens)

        chooser:_zen_invalidate_item_table_path("/library")
        chooser:_zen_invalidate_item_table_path("/library/other")
        assert.are.equal(1, opens)
    end)

    it("rescans a normal listing whose folder changed in the scan's timestamp window", function()
        local scan_time = 1000
        local time_stub = stub(os, "time", function() return scan_time end)
        finally(function() time_stub:revert() end)
        -- FAT32 rounds down to an even second, so a write just after the scan
        -- can carry a timestamp one second before it.
        directory_mtimes["/library"] = scan_time - 1
        local chooser = setmetatable({ name = "filemanager" }, { __index = FileChooser })
        chooser:genItemTableFromPath("/library")
        chooser:genItemTableFromPath("/library")
        assert.are.equal(2, generated["/library"])

        scan_time = scan_time + 5
        chooser:genItemTableFromPath("/library")
        chooser:genItemTableFromPath("/library")
        assert.are.equal(3, generated["/library"])
    end)

    it("rescans a normal listing whose child folder changed in the scan's timestamp window", function()
        local scan_time = 1000
        local time_stub = stub(os, "time", function() return scan_time end)
        finally(function() time_stub:revert() end)
        directory_mtimes["/library"] = 1
        directory_mtimes["/library/Author"] = scan_time
        source_items["/library"] = {
            { text = "Author/", path = "/library/Author", attr = { mode = "directory" } },
        }
        local chooser = setmetatable({ name = "filemanager" }, { __index = FileChooser })
        chooser:genItemTableFromPath("/library")
        chooser:genItemTableFromPath("/library")
        assert.are.equal(1, generated["/library"])

        fake_now = fake_now + 10
        chooser:genItemTableFromPath("/library")
        assert.are.equal(2, generated["/library"])
    end)

    it("keeps listings whose folders carry timestamps later than the scan", function()
        local scan_time = 1000
        local time_stub = stub(os, "time", function() return scan_time end)
        finally(function() time_stub:revert() end)
        directory_mtime = scan_time + 3600
        source_items["/library"] = {
            { text = "Author/", path = "/library/Author", attr = { mode = "directory" } },
        }
        local chooser = setmetatable({ name = "filemanager" }, { __index = FileChooser })
        chooser:genItemTableFromPath("/library")
        fake_now = fake_now + 10
        chooser:genItemTableFromPath("/library")
        assert.are.equal(1, generated["/library"])
    end)

    it("rescans listings in and above a Calibre library when its book list changes", function()
        setting_values["inbox_dir"] = "/library/Calibre/"
        calibre_files["/other/Lib/metadata.calibre"] = { modification = 1, size = 10 }
        local paths = { "/library", "/library/Calibre", "/library/Calibre/Author",
            "/library/Calibrated", "/other/Lib/Author", "/other/Elsewhere" }
        local chooser = setmetatable({ name = "filemanager" }, { __index = FileChooser })
        local function generate_all()
            fake_now = fake_now + 10
            for _i, path in ipairs(paths) do chooser:genItemTableFromPath(path) end
        end
        generate_all()
        generate_all()
        assert.are.equal(1, generated["/library"])

        -- Calibre's first book list in the inbox, then a re-sent book that
        -- overwrites its file without touching any folder.
        assert.is_false(chooser:_zen_item_table_calibre_changed("/library"))
        calibre_files["/library/Calibre/.metadata.calibre"] = { modification = 1, size = 100 }
        assert.is_true(chooser:_zen_item_table_calibre_changed("/library"))
        assert.is_false(chooser:_zen_item_table_calibre_changed("/library/Calibrated"))
        generate_all()
        assert.is_false(chooser:_zen_item_table_calibre_changed("/library"))
        calibre_files["/library/Calibre/.metadata.calibre"] = { modification = 1, size = 140 }
        generate_all()
        assert.are.equal(3, generated["/library"])
        assert.are.equal(3, generated["/library/Calibre"])
        assert.are.equal(3, generated["/library/Calibre/Author"])
        assert.are.equal(1, generated["/library/Calibrated"])
        assert.are.equal(1, generated["/other/Lib/Author"])

        -- A library outside the inbox is found above the listing.
        calibre_files["/other/Lib/metadata.calibre"] = { modification = 1, size = 20 }
        generate_all()
        assert.are.equal(2, generated["/other/Lib/Author"])
        assert.are.equal(1, generated["/other/Elsewhere"])

        -- Restored snapshots check the book list too.
        run_scheduled()
        calibre_files["/library/Calibre/.metadata.calibre"] = { modification = 1, size = 180 }
        apply_new_filechooser():genItemTableFromPath("/library")
        assert.are.equal(4, generated["/library"])
    end)

    it("rescans when the book list was saved in the scan's timestamp window", function()
        local scan_time = 1000
        local time_stub = stub(os, "time", function() return scan_time end)
        finally(function() time_stub:revert() end)
        directory_mtime = 1
        setting_values["inbox_dir"] = "/library"
        calibre_files["/library/.metadata.calibre"] = { modification = scan_time, size = 10 }
        local chooser = setmetatable({ name = "filemanager" }, { __index = FileChooser })
        chooser:genItemTableFromPath("/library")
        scan_time = scan_time + 5
        chooser:genItemTableFromPath("/library")
        assert.are.equal(2, generated["/library"])
        chooser:genItemTableFromPath("/library")
        assert.are.equal(2, generated["/library"])
    end)

    it("rebuilds a status-filtered listing after a status change", function()
        local revision = 1
        package.loaded["common/book_status"] = { revision = function() return revision end }
        local chooser = setmetatable({
            name = "filemanager", show_filter = { status = { reading = true } },
        }, { __index = FileChooser })
        chooser:genItemTableFromPath("/library")
        chooser:genItemTableFromPath("/library")
        assert.are.equal(1, generated["/library"])

        revision = 2
        chooser:genItemTableFromPath("/library")
        assert.are.equal(2, generated["/library"])

        -- Unfiltered listings ignore status changes.
        chooser.show_filter = {}
        chooser:genItemTableFromPath("/library")
        revision = 3
        chooser:genItemTableFromPath("/library")
        assert.are.equal(3, generated["/library"])
    end)
end)
