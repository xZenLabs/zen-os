-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

local Sandbox = require("runtime_sandbox")
-- The started process's State: like the globals it replaced, each start begins without one.
local function zen_state() return require("common/core/state") end

-- main.lua as KOReader runs it: real config, presets and registries in a private data
-- dir; the screens, the device-facing services and the four feature areas are fakes
-- (feature_order_spec covers what the areas load).
describe("ZenOS main lifecycle", function()
    local VERSION = "9.9.9"
    local FM_TABS = { "filemanager_settings", "setting", "tools", "search", "plus_menu", "main" }
    local READER_TABS = { "navi", "typeset", "setting", "tools", "search", "filemanager", "main" }

    local real_date = os.date
    local sandbox, base_loaded, base_globals
    local log, args, warnings, ui, ZenOS
    local version, changelogs, update_pages, skipped_text, has_update
    local incompatible, root_conflict, year_duration, plugin_root
    local bim, loaded_plugins, dispatcher_actions, FileManagerMenu, ReaderMenu, TouchMenu

    local function called(name, ...)
        log[#log + 1] = name
        args[name] = { ... }
    end

    -- Logs every call as "<prefix>.<method>"; results[method] is the return value.
    local function recorder(prefix, results)
        return setmetatable({}, { __index = function(self, method)
            local function fn(...)
                called(prefix .. "." .. method, ...)
                return results and results[method]
            end
            rawset(self, method, fn)
            return fn
        end })
    end

    local function fake_uimanager()
        local manager = { timers = {}, shown = {}, closed = {}, events = {} }
        function manager:scheduleIn(delay, action)
            table.insert(self.timers, { delay = delay, action = action })
        end
        function manager:nextTick(action) self:scheduleIn(0, action) end
        function manager:tickAfterNext(action) self:scheduleIn(0, action) end
        function manager:unschedule(action)
            for i = #self.timers, 1, -1 do
                if self.timers[i].action == action then table.remove(self.timers, i) end
            end
        end
        function manager:show(widget) table.insert(self.shown, widget) end
        function manager:close(widget) table.insert(self.closed, widget) end
        function manager:broadcastEvent(event) table.insert(self.events, event.handler) end
        function manager:forceRePaint() end
        function manager:setDirty() end
        return manager
    end

    local function run_timers()
        for _round = 1, 50 do
            if #ui.timers == 0 then return end
            local next_index = 1
            for i, timer in ipairs(ui.timers) do
                if timer.delay < ui.timers[next_index].delay then next_index = i end
            end
            table.remove(ui.timers, next_index).action()
        end
        error("timers keep rescheduling")
    end

    local function screen(kind)
        return { new = function(_self, o)
            o.kind = o.title == "Reading Wrapped" and "wrapped_notice" or kind
            function o:onClose() if self.on_close then self.on_close() end end
            return o
        end }
    end

    local function shown_kinds()
        local kinds = {}
        for _i, widget in ipairs(ui.shown) do kinds[#kinds + 1] = widget.kind end
        return kinds
    end

    local function find_tab(menu, id)
        for i, tab in ipairs(menu.tab_item_table) do
            if tab.id == id then return i, tab end
        end
    end

    -- Controls and the Launcher add their own tab before main.lua places it; these
    -- follow sync_tab in quick_settings.lua and app_launcher.lua.
    local function sync_controls_tab(menu)
        local config = require("config/manager").get()
        local index = find_tab(menu, "quicksettings")
        if not config.features.quick_settings then
            if index then table.remove(menu.tab_item_table, index) end
        elseif not index then
            table.insert(menu.tab_item_table, 1, { id = "quicksettings" })
        end
    end

    local function sync_launcher_tab(menu)
        local config = require("config/manager").get()
        local index = find_tab(menu, "app_launcher")
        if not config.features.app_launcher
                or require("common/core/utils").controlReplacesMenuTab(config, "launcher") then
            if index then table.remove(menu.tab_item_table, index) end
        elseif not index then
            local controls = find_tab(menu, "quicksettings")
            table.insert(menu.tab_item_table, controls and controls + 1 or 1, { id = "app_launcher" })
        end
    end

    local function menu_class(stock)
        local class = {}
        class.__index = class
        function class:setUpdateItemTable()
            self.tab_item_table = {}
            for _i, id in ipairs(stock) do table.insert(self.tab_item_table, { id = id }) end
            sync_controls_tab(self)
            sync_launcher_tab(self)
        end
        function class:onShowMenu()
            sync_launcher_tab(self)
            return "shown"
        end
        return class
    end

    local function fake_updater()
        return setmetatable({
            has_update = function() return has_update end,
            build_skipped_changelog_text = function(from, to)
                called("updater.build_skipped_changelog_text", from, to)
                return skipped_text
            end,
        }, getmetatable(recorder("updater")))
    end

    local function install_fakes()
        loaded_plugins = {}
        dispatcher_actions = {}
        FileManagerMenu, ReaderMenu = menu_class(FM_TABS), menu_class(READER_TABS)
        TouchMenu = { init = function() end, switchMenuTab = function() return "switched" end }
        local function warn(...)
            local words = {}
            for i = 1, select("#", ...) do words[i] = tostring((select(i, ...))) end
            local text = table.concat(words, " ")
            -- Ours only, and a slow machine is not a failed start.
            if text:find("^ZenOS:") and not text:find("SLOW:", 1, true) then
                warnings[#warnings + 1] = text
            end
        end
        local quiet = { levels = { dbg = 1, info = 2, warn = 3, err = 4 }, level = 3 }
        -- Like KOReader's, setLevel swaps the level functions in.
        function quiet:setLevel()
            self.dbg, self.info, self.warn, self.err = function() end, function() end, warn, warn
        end
        quiet:setLevel()

        ui = fake_uimanager()
        local fakes = {
            logger = quiet,
            ["ui/uimanager"] = ui,
            ["modules/settings/zen_updater"] = fake_updater(),
            pluginloader = { loaded_plugins = loaded_plugins },
            bookinfomanager = bim,
            -- Bundled fonts are copied into fontdir: never KOReader's own.
            fontlist = {
                fontdir = sandbox.dir .. "/fonts", fontlist = {}, fontinfo = {}, fontnames = {},
                getFontList = function(self) return self.fontlist end,
            },
            dispatcher = {
                registerAction = function(_self, id, action) dispatcher_actions[id] = action end,
                _addItem = function() end,
            },
            ["ui/widget/touchmenu"] = TouchMenu,
            ["ui/widget/filechooser"] = {
                _zen_flush_item_table_cache_persist = function() called("filechooser.flush") end,
                _zen_cancel_item_table_cache_persist = function() called("filechooser.cancel") end,
            },
            ["apps/filemanager/filemanager"] = {},
            ["apps/filemanager/filemanagermenu"] = FileManagerMenu,
            ["apps/reader/modules/readermenu"] = ReaderMenu,
            ["common/core/plugin_root"] = plugin_root,
            ["common/core/i18n"] = recorder("i18n"),
            ["common/ui/icons/inject_icons"] = true,
            ["common/ui/icons/icon_packs"] = {
                initialize = function() called("icon_packs.initialize") end,
                resolve = function(name, dir) return dir .. name .. ".svg" end,
                onPacksActivated = function() end,
            },
            ["common/ui/glyph_icons"] = recorder("glyph_icons"),
            ["common/device/battery_stats"] = recorder("battery"),
            ["common/device/hid_keys"] = recorder("hid_keys"),
            ["common/core/clock_timer"] = recorder("clock_timer"),
            ["common/reader/default_sync"] = recorder("reader_default_sync"),
            ["common/books/cover_utils"] = recorder("cover_utils"),
            ["common/books/tbr_index"] = recorder("tbr_index"),
            ["common/books/book_sources"] = recorder("book_sources"),
            ["common/data/docprops_cache"] = recorder("docprops_cache"),
            ["common/data/db_stats"] = {
                queryYearDuration = function() return year_duration end,
                readingYear = function() return 2026 end,
            },
            ["common/ui/wrapped_screen"] = screen("wrapped"),
            ["common/ui/zen_screen"] = screen("update"),
            ["modules/onboarding/screen"] = screen("quickstart"),
            ["modules/onboarding/tours/menu_tour"] = recorder("menu_tour"),
            ["modules/onboarding/pages"] = {
                CHANGELOGS = changelogs,
                build_install_pages = function() return { { id = "welcome" } } end,
                build_update_pages = function() return update_pages end,
                finish = function(plugin) called("quickstart.finish", plugin) end,
            },
            ["modules/library/integrations/incompatible_plugins_check"] = { apply = function() return incompatible end },
            ["modules/manifest"] = {}, -- no features: these cases are about main.lua
            ["modules/reader/annotations/book_note"] = recorder("book_note"),
            ["modules/interface/app_launcher/model"] = recorder("launcher_model"),
            ["modules/interface/bluetooth/bluetooth"] = recorder("bluetooth"),
            ["modules/interface/bluetooth/adapters/kindle_hid"] = recorder("kindle_hid", { teardown = true }),
            ["modules/system/incognito_mode"] = recorder("incognito"),
            ["modules/settings/page"] = recorder("settings_page"),
        }
        for name, module in pairs(fakes) do package.loaded[name] = module end
    end

    -- A process start: every module loads again over whatever is on disk.
    local function start()
        for name in pairs(package.loaded) do
            if not base_loaded[name] then package.loaded[name] = nil end
        end
        for key in pairs(_G) do
            if base_globals[key] == nil then rawset(_G, key, nil) end
        end
        local meta = assert(io.open(plugin_root .. "/_meta.lua", "w"))
        meta:write(("return { name = \"zenos\", version = %q }\n"):format(version))
        meta:close()
        install_fakes()
        -- The last process got past its first frame: these starts never add up to safe mode.
        os.remove(require("datastorage"):getSettingsDir() .. "/ZenOS/unfinished_boots")
        zen_state().quick_settings = { syncTab = sync_controls_tab }
        if root_conflict then
            local BrandMigration = require("common/core/brand_migration")
            BrandMigration.checkRootConflict = function()
                return { inert = true, status = "plugin_conflict" }
            end
            BrandMigration.notify = function(state) called("brand.notify", state.status) end
        end
        ZenOS = dofile(ZenSpec.root .. "/main.lua")
        log, args = {}, {}
        return ZenOS
    end

    local function file_manager()
        return { menu = recorder("fm_menu") }
    end

    local function reader()
        return { menu = recorder("reader_menu"), document = { file = "/books/open.epub" } }
    end

    -- PluginLoader builds one instance per FileManager and per ReaderUI.
    local function open(host)
        host = host or file_manager()
        return ZenOS:new{ ui = host, document = host.document }
    end

    local function boot(host)
        start()
        return open(host)
    end

    local function stored_config()
        return dofile(require("config/manager").settingsPath())
    end

    local function stored_presets(kind)
        return dofile(require("config/preset_store").kindPath(kind))
    end

    -- Persisted state of an install that last ran `shown_for`.
    local function installed(shown_for, edit)
        local plugin = boot()
        plugin.config._meta.quickstart_shown_for_version = shown_for or VERSION
        plugin.config._meta.wrapped_shown_for = "2025"
        if edit then edit(plugin.config) end
        plugin:saveConfig()
    end

    local function pin_date(month)
        local now = os.time{ year = 2026, month = month, day = 15, hour = 12 }
        os.date = function(format, time) return real_date(format, time or now) end -- luacheck: ignore 122
    end

    local function break_module(name)
        package.loaded[name] = nil
        package.preload[name] = function() error("module is gone: " .. name) end
    end

    before_each(function()
        sandbox = Sandbox.enter()
        base_loaded, base_globals = {}, {}
        for name in pairs(package.loaded) do base_loaded[name] = true end
        for key in pairs(_G) do base_globals[key] = true end
        plugin_root = sandbox.dir .. "/plugins/zenos.koplugin"
        require("libs/libkoreader-lfs").mkdir(plugin_root)
        warnings = {}
        version, changelogs, update_pages, skipped_text = VERSION, {}, {}, nil
        has_update, incompatible, root_conflict, year_duration = false, false, false, 0
        log, args = {}, {}
        -- CoverBrowser's settings database outlives a restart.
        bim = { settings = {} }
        function bim:getSetting(key) return self.settings[key] end
        function bim:saveSetting(key, value) self.settings[key] = value end
        pin_date(6)
    end)

    after_each(function()
        os.date = real_date -- luacheck: ignore 122
        sandbox.leave()
    end)

    describe("first-run defaults", function()
        local function user_settings()
            G_reader_settings:saveSetting("collate", "strcoll")
            G_reader_settings:saveSetting("screensaver_type", "cover")
            G_reader_settings:saveSetting("screensaver_message", "Asleep")
            G_reader_settings:makeTrue("screensaver_show_message")
            G_reader_settings:saveSetting("footer", { battery = true, items_separator = "dot" })
            G_reader_settings:saveSetting("reader_footer_mode", 3)
        end

        it("sorts by recently read, backs up the screensaver and footer, and sets the library grid", function()
            user_settings()
            boot()

            assert.equals("access", G_reader_settings:readSetting("collate"))
            assert.is_true(G_reader_settings:readSetting("collate_mixed"))
            assert.same({ files_per_page = 5, nb_cols_portrait = 3, nb_rows_portrait = 2 }, bim.settings)
            local FileChooser = package.loaded["ui/widget/filechooser"]
            assert.same({ 5, 3, 2 },
                { FileChooser.files_per_page, FileChooser.nb_cols_portrait, FileChooser.nb_rows_portrait })

            local screensaver = stored_presets("screensaver")
            assert.equals("backup", screensaver.active_preset)
            assert.equals("cover", screensaver.presets.backup.screensaver_type)
            assert.equals("Asleep", screensaver.presets.backup.screensaver_message)
            assert.is_true(screensaver.presets.backup.screensaver_show_message)
            assert.equals("cover", screensaver.settings.screensaver_type)

            local footer = stored_presets("reader")
            local backup = footer.presets["Backup of Original"]
            assert.equals("Backup of Original", footer.active_preset)
            assert.is_true(backup.builtin)
            assert.same({ true, "dot" }, { backup.footer.battery, backup.footer.items_separator })
            assert.equals(3, backup.reader_footer_mode)
            assert.equals("KOReader", backup.reader_footer_custom_text)
            assert.equals(1, backup.reader_footer_custom_text_repetitions)
            assert.same({ true, "dot" }, { footer.settings.footer.battery, footer.settings.footer.items_separator })

            local meta = stored_config()._meta
            assert.same({ true, true, true, true }, {
                meta.screensaver_backup_created, meta.footer_backup_created,
                meta.sort_defaults_applied, meta.files_per_page_defaulted,
            })
            assert.same({}, warnings)
        end)

        it("waits for footer settings before backing the footer up", function()
            boot()
            assert.is_false(stored_config()._meta.footer_backup_created)
            assert.is_nil(stored_presets("reader").presets["Backup of Original"])

            G_reader_settings:saveSetting("footer", { time = true })
            boot()
            assert.is_true(stored_config()._meta.footer_backup_created)
            assert.is_true(stored_presets("reader").presets["Backup of Original"].footer.time)
        end)

        local function change_everything()
            G_reader_settings:saveSetting("collate", "title")
            G_reader_settings:saveSetting("collate_mixed", false)
            G_reader_settings:saveSetting("screensaver_type", "disable")
            G_reader_settings:saveSetting("footer", { time = true })
            bim.settings = { files_per_page = 8 }
        end

        local function assert_untouched()
            assert.equals("title", G_reader_settings:readSetting("collate"))
            assert.is_false(G_reader_settings:readSetting("collate_mixed"))
            assert.same({ files_per_page = 8 }, bim.settings)
            assert.equals("cover", stored_presets("screensaver").presets.backup.screensaver_type)
            local footer = stored_presets("reader").presets["Backup of Original"].footer
            assert.same({ true, "dot", nil }, { footer.battery, footer.items_separator, footer.time })
        end

        it("leaves later choices alone when ReaderUI builds a second instance", function()
            user_settings()
            boot()
            change_everything()
            open(reader())
            assert_untouched()
        end)

        it("leaves later choices alone on the next start", function()
            user_settings()
            boot()
            change_everything()
            boot()
            assert_untouched()
        end)

        -- Flash wear and boot time: each step group writes the config once, each backup its store once.
        it("batches first-run and start-up screen writes", function()
            user_settings()
            local LuaSettings = require("luasettings")
            local flush, writes = LuaSettings.flush, {}
            LuaSettings.flush = function(self, ...)
                if self ~= G_reader_settings then
                    local name = self.file:match("[^/]+$")
                    writes[name] = (writes[name] or 0) + 1
                end
                return flush(self, ...)
            end
            local ok, err = pcall(function()
                boot()
                -- Load writes the config and creates the stores; first-run steps and the start-up
                -- screens add one config write each, each backup one store write.
                assert.same({ ["config.lua"] = 3, ["home.lua"] = 1, ["stats.lua"] = 1,
                    ["reader.lua"] = 2, ["screensaver.lua"] = 2 }, writes)

                installed("9.9.8", function(config) config.updater.just_updated_version = VERSION end)
                writes = {}
                boot()
                assert.same({ ["config.lua"] = 1 }, writes)
                -- The updater's own write is left to that one.
                assert.is_true(args["updater.clear_update_state"][2])
            end)
            LuaSettings.flush = flush
            assert(ok, err)
        end)

        it("gives an existing install the list default without the fresh-install mosaic", function()
            installed(VERSION, function(config) config._meta.files_per_page_defaulted = false end)
            bim.settings = {}
            boot()
            assert.same({ files_per_page = 5 }, bim.settings)
        end)
    end)

    describe("startup screen", function()
        it("shows only the quickstart on a fresh install, even in December with a year of reading", function()
            pin_date(12)
            year_duration = 36000
            local plugin = boot()
            -- Saved before the screen is up, so a force-quit does not replay it.
            assert.equals(VERSION, stored_config()._meta.quickstart_shown_for_version)
            assert.same({}, ui.shown)

            run_timers()
            assert.same({ "quickstart" }, shown_kinds())
            assert.same({ { id = "welcome" } }, ui.shown[1].pages)

            ui.shown[1].on_close()
            run_timers()
            assert.same({ "quickstart" }, shown_kinds())
            assert.equals(plugin, args["quickstart.finish"][1])
            assert.equals(plugin, args["menu_tour.start"][1])
            assert.is_true(bim.settings.no_hint_description)
            assert.is_false(G_reader_settings:readSetting("show_bottom_menu"))
        end)

        it("shows the changelog after an update that has an entry", function()
            installed("9.9.8")
            changelogs = { [VERSION] = { "Add a thing" } }
            boot()
            assert.equals(VERSION, stored_config()._meta.quickstart_shown_for_version)

            run_timers()
            assert.same({ "update" }, shown_kinds())
            assert.equals("Updated to v" .. VERSION, ui.shown[1].subtitle)
            assert.same({ "Add a thing" }, ui.shown[1].changelog)
            assert.same({ "9.9.8", VERSION }, args["updater.build_skipped_changelog_text"])
            assert.is_truthy(args["updater.clear_update_state"])
        end)

        it("shows the update screen without a list when the version has no entry", function()
            installed("9.9.8")
            boot()
            run_timers()
            assert.same({ "update" }, shown_kinds())
            assert.equals("Updated to v" .. VERSION, ui.shown[1].subtitle)
            assert.is_nil(ui.shown[1].changelog)
            assert.is_nil(ui.shown[1].scroll_text)
        end)

        it("shows every skipped version's notes in place of the list", function()
            installed("9.9.1")
            changelogs = { [VERSION] = { "Add a thing" } }
            skipped_text = "9.9.2 to 9.9.9"
            boot()
            run_timers()
            assert.is_nil(ui.shown[1].changelog)
            assert.equals("9.9.2 to 9.9.9", ui.shown[1].scroll_text)
        end)

        it("finds a beta's entry under its release version", function()
            installed("9.9.8")
            version = "9.9.9-beta2"
            changelogs = { [VERSION] = { "Add a thing" } }
            boot()
            run_timers()
            assert.equals("Updated to v9.9.9-beta2", ui.shown[1].subtitle)
            assert.same({ "Add a thing" }, ui.shown[1].changelog)
        end)

        it("shows the update screen once when the updater flags a reinstall of the same version", function()
            installed(VERSION, function(config) config.updater.just_updated_version = VERSION end)
            boot()
            assert.equals("", stored_config().updater.just_updated_version)
            run_timers()
            assert.same({ "update" }, shown_kinds())

            boot()
            run_timers()
            assert.same({}, shown_kinds())
        end)

        it("follows the changelog with the update's pages, then the Wrapped check", function()
            installed("9.9.8")
            update_pages = { { id = "new" } }
            pin_date(12)
            year_duration = 36000
            boot()
            run_timers()
            assert.same({ "update" }, shown_kinds())

            ui.shown[1].on_close()
            assert.same({ "update", "quickstart" }, shown_kinds())
            assert.same({ { id = "new" } }, ui.shown[2].pages)

            ui.shown[2].on_close()
            assert.same({ "update", "quickstart", "wrapped_notice" }, shown_kinds())
        end)

        it("checks Wrapped as soon as a changelog without pages closes", function()
            installed("9.9.8")
            pin_date(12)
            year_duration = 36000
            boot()
            run_timers()
            assert.same({ "update" }, shown_kinds())
            ui.shown[1].on_close()
            assert.same({ "update", "wrapped_notice" }, shown_kinds())
        end)

        it("shows Wrapped in December once the year has reading in it", function()
            installed()
            pin_date(12)
            year_duration = 36000
            boot()
            run_timers()
            assert.same({ "wrapped_notice" }, shown_kinds())
            ui.shown[1]._on_button_action()
            assert.same({ "wrapped_notice", "wrapped" }, shown_kinds())
            assert.equals("2026", stored_config()._meta.wrapped_shown_for)

            boot()
            run_timers()
            assert.same({}, shown_kinds())
        end)

        it("shows nothing in December without reading, or outside December", function()
            installed()
            pin_date(12)
            boot()
            run_timers()
            assert.same({}, shown_kinds())

            installed()
            year_duration = 36000
            pin_date(6)
            boot()
            run_timers()
            assert.same({}, shown_kinds())
        end)

        it("checks Wrapped once per process, not once per instance", function()
            installed()
            pin_date(12)
            year_duration = 36000
            boot()
            open(reader())
            run_timers()
            assert.same({ "wrapped_notice" }, shown_kinds())
        end)

        it("resumes a pending menu tour in place of the Wrapped check", function()
            installed(VERSION, function(config) config._meta.quickstart_menu_tour_pending = true end)
            pin_date(12)
            year_duration = 36000
            local plugin = boot()
            run_timers()
            assert.same({}, shown_kinds())
            assert.equals(plugin, args["menu_tour.start"][1])
        end)

        it("treats an install older than the quickstart as up to date", function()
            installed(VERSION, function(config) config._meta.quickstart_shown_for_version = nil end)
            boot()
            assert.equals(VERSION, stored_config()._meta.quickstart_shown_for_version)
            run_timers()
            assert.same({}, shown_kinds())
        end)
    end)

    describe("menu tabs", function()
        local function tabs(menu)
            local ids = {}
            for _i, tab in ipairs(menu.tab_item_table) do ids[#ids + 1] = tab.id end
            return ids
        end

        local function build(class)
            local menu = setmetatable({ ui = {} }, class)
            menu:setUpdateItemTable()
            return menu
        end

        -- A finished install, so no tour is holding the replaced tabs in place.
        local function boot_with(edit)
            installed(VERSION, edit)
            return boot()
        end

        local function replaced(...)
            local buttons = { ... }
            return function(config)
                for _i, id in ipairs(buttons) do config.quick_settings.show_buttons[id] = true end
            end
        end

        it("puts Controls and Launcher first and Zen Settings and Library last", function()
            boot_with()
            assert.same({ "quicksettings", "app_launcher", "filemanager_settings", "setting", "tools",
                "search", "plus_menu", "main", "zen_ui", "zen_library_home" }, tabs(build(FileManagerMenu)))
            -- KOReader's own file browser tab goes: Library replaces it.
            assert.same({ "quicksettings", "app_launcher", "navi", "typeset", "setting", "tools",
                "search", "main", "zen_ui", "zen_library_home" }, tabs(build(ReaderMenu)))
        end)

        it("drops the Zen Settings tab when Controls has the button", function()
            boot_with(replaced("zen_settings"))
            assert.same({ "quicksettings", "app_launcher", "filemanager_settings", "setting", "tools",
                "search", "plus_menu", "main", "zen_library_home" }, tabs(build(FileManagerMenu)))
        end)

        it("drops the Library tab when Controls has the button", function()
            boot_with(replaced("library_home"))
            assert.same({ "quicksettings", "app_launcher", "navi", "typeset", "setting", "tools",
                "search", "main", "zen_ui" }, tabs(build(ReaderMenu)))
        end)

        it("drops the Launcher tab when Controls has the button", function()
            boot_with(replaced("launcher"))
            assert.same({ "quicksettings", "filemanager_settings", "setting", "tools",
                "search", "plus_menu", "main", "zen_ui", "zen_library_home" }, tabs(build(FileManagerMenu)))
        end)

        it("leaves only Controls when it has all three buttons", function()
            boot_with(replaced("zen_settings", "library_home", "launcher"))
            assert.same({ "quicksettings", "filemanager_settings", "setting", "tools",
                "search", "plus_menu", "main" }, tabs(build(FileManagerMenu)))
        end)

        it("keeps every tab while the menu tour is pending or Controls is off", function()
            local all = { "quicksettings", "app_launcher", "filemanager_settings", "setting", "tools",
                "search", "plus_menu", "main", "zen_ui", "zen_library_home" }
            local buttons = replaced("zen_settings", "library_home", "launcher")
            boot_with(function(config)
                buttons(config)
                config._meta.quickstart_menu_tour_pending = true
            end)
            assert.same(all, tabs(build(FileManagerMenu)))

            boot_with(function(config)
                buttons(config)
                config.features.quick_settings = false
            end)
            table.remove(all, 1)
            assert.same(all, tabs(build(FileManagerMenu)))
        end)

        it("leaves the Launcher tab out when the Launcher is off", function()
            boot_with(function(config) config.features.app_launcher = false end)
            assert.same({ "quicksettings", "filemanager_settings", "setting", "tools",
                "search", "plus_menu", "main", "zen_ui", "zen_library_home" }, tabs(build(FileManagerMenu)))
        end)

        it("mirrors the order for left-handed layouts", function()
            boot_with(function(config) config.quick_settings.flip_lh_rh_icon = true end)
            assert.same({ "zen_library_home", "zen_ui", "filemanager_settings", "setting", "tools",
                "search", "plus_menu", "main", "app_launcher", "quicksettings" }, tabs(build(FileManagerMenu)))
        end)

        it("hides Zen Settings in lockdown while Controls can still unlock", function()
            local function lockdown(config)
                config.features.lockdown_mode = true
                config.lockdown.disable_settings_panel = true
            end
            boot_with(lockdown)
            assert.is_nil(find_tab(build(FileManagerMenu), "zen_ui"))

            boot_with(function(config)
                lockdown(config)
                config.features.quick_settings = false
            end)
            assert.is_truthy(find_tab(build(FileManagerMenu), "zen_ui"))
        end)

        it("re-places the tabs each time the menu opens", function()
            local plugin = boot_with()
            local menu = build(FileManagerMenu)
            local before = tabs(menu)

            plugin.config.quick_settings.show_buttons.zen_settings = true
            plugin.config.features.app_launcher = false
            assert.equals("shown", menu:onShowMenu())
            assert.same({ "quicksettings", "filemanager_settings", "setting", "tools",
                "search", "plus_menu", "main", "zen_library_home" }, tabs(menu))

            plugin.config.quick_settings.show_buttons.zen_settings = false
            plugin.config.features.app_launcher = true
            sync_launcher_tab(menu)
            menu:onShowMenu()
            assert.same(before, tabs(menu))
        end)

        -- A settings change refreshes open menus at once, before the Launcher syncs its own tab.
        it("drops the Launcher tab on a settings refresh once Controls has the button", function()
            local plugin = boot_with()
            local menu = build(FileManagerMenu)
            plugin.config.quick_settings.show_buttons.launcher = true
            zen_state().refresh_settings(true)
            assert.same({ "quicksettings", "filemanager_settings", "setting", "tools",
                "search", "plus_menu", "main", "zen_ui", "zen_library_home" }, tabs(menu))
        end)

        it("marks the Zen Settings tab while an update is waiting", function()
            boot_with()
            local menu = build(FileManagerMenu)
            local zen_tab = select(2, find_tab(menu, "zen_ui"))
            assert.equals("_zen_settings_tab", zen_tab.icon)
            assert.equals("library", select(2, find_tab(menu, "zen_library_home")).icon)

            has_update = true
            zen_state().settings_page = recorder("page")
            log = {}
            require("modules/settings/zen_updater")._on_update_found()
            assert.equals(plugin_root .. "/icons/zen_ui_update.svg", zen_tab.icon)
            assert.same({ "page.updateItems" }, log)

            has_update = false
            menu:onShowMenu()
            assert.equals("_zen_settings_tab", select(2, find_tab(menu, "zen_ui")).icon)
        end)

        it("opens Zen Settings and the Library from their tabs after closing the menu", function()
            local plugin = boot_with()
            local navigation = require("common/reader/library_navigation")
            navigation.openDefault = function(host, for_plugin, close_menu)
                called("library.openDefault", host, for_plugin)
                close_menu()
            end
            local menu = build(ReaderMenu)
            run_timers()
            log = {}

            menu.menu_container = { id = "container" }
            select(2, find_tab(menu, "zen_ui")).callback()
            run_timers()
            assert.same({ "settings_page.show" }, log)
            assert.equals(plugin, args["settings_page.show"][1])
            assert.same({ { id = "container" } }, ui.closed)
            assert.is_nil(menu.menu_container)

            menu.menu_container = { id = "again" }
            select(2, find_tab(menu, "zen_library_home")).callback()
            assert.same({ menu.ui, plugin }, args["library.openDefault"])
            assert.same({ id = "again" }, ui.closed[2])
            assert.is_nil(menu.menu_container)
        end)

        it("hides the archive tab once when an archive folder appears, and refreshes open views", function()
            local plugin = boot_with(function(config) config.navbar.show_tabs.archive = true end)
            local menu = build(FileManagerMenu)
            zen_state().settings_page = recorder("page")
            zen_state().reinject_navbars = function() called("navbars.reinject") end
            log = {}

            menu:onShowMenu()
            assert.same({}, log)
            assert.is_true(plugin.config.navbar.show_tabs.archive)

            local settings = assert(io.open(
                require("datastorage"):getSettingsDir() .. "/move_to_archive_settings.lua", "w"))
            settings:write("return { archive_dir_path = \"/books/archive\" }\n")
            settings:close()
            menu:onShowMenu()
            assert.same({ "page.updateItems", "navbars.reinject" }, log)
            assert.is_false(stored_config().navbar.show_tabs.archive)
        end)

        -- TouchMenuBar puts its stretch gap before the last icon; the pair moves past it.
        local function touch_menu(ids)
            local icons, group, tab_table = {}, {}, {}
            local function widget(name) return { name = name, getSize = function() return { w = 10 } end } end
            for i, id in ipairs(ids) do
                tab_table[i] = { id = id }
                icons[i] = widget(id)
                if i == #ids then
                    group[#group + 1] = widget("stretch")
                    group[#group + 1] = widget("stretch_sep")
                end
                group[#group + 1] = icons[i]
                if i < #ids then group[#group + 1] = widget("sep" .. i) end
            end
            group.resetLayout = function() called("bar.resetLayout") end
            local seps = {}
            for _i, item in ipairs(group) do
                if item.name:match("^sep") or item.name == "stretch_sep" then seps[#seps + 1] = item end
            end
            return {
                tab_item_table = tab_table,
                bar = { bar_icon_group = group, icon_widgets = icons, icon_seps = seps, bar_sep = {}, width = 200 },
            }
        end

        local function layout(menu)
            local names = {}
            for _i, item in ipairs(menu.bar.bar_icon_group) do names[#names + 1] = item.name end
            return table.concat(names, " ")
        end

        it("keeps the closing pair of tabs together on the right of the bar", function()
            boot_with()
            log = {}
            local menu = touch_menu({ "setting", "zen_ui", "zen_library_home" })
            TouchMenu.init(menu)
            assert.equals("setting sep1 stretch stretch_sep zen_ui sep2 zen_library_home", layout(menu))
            assert.same({ "bar.resetLayout" }, log)

            menu = touch_menu({ "setting", "app_launcher", "quicksettings" })
            TouchMenu.init(menu)
            assert.equals("setting sep1 stretch stretch_sep app_launcher sep2 quicksettings", layout(menu))

            menu = touch_menu({ "setting", "tools", "main" })
            TouchMenu.init(menu)
            assert.equals("setting sep1 tools sep2 stretch stretch_sep main", layout(menu))
        end)

        it("moves the selected tab's border along with the regrouped icons", function()
            boot_with()
            local menu = touch_menu({ "setting", "zen_ui", "zen_library_home" })
            menu.cur_tab = 1
            TouchMenu.init(menu)
            assert.same({ { s = 0, e = 10 } }, menu.bar.bar_sep.empty_segments)

            assert.equals("switched", TouchMenu.switchMenuTab(menu, 2))
            assert.same({ { s = 40, e = 50 } }, menu.bar.bar_sep.empty_segments)
            local styles = {}
            for _i, sep in ipairs(menu.bar.icon_seps) do styles[sep.name] = sep.style end
            assert.same({ sep1 = "none", stretch_sep = "solid", sep2 = "solid" }, styles)
        end)
    end)

    describe("lifecycle handlers", function()
        local home, group_view

        local function boot_with_views(host)
            local plugin = boot(host)
            home, group_view = recorder("home"), recorder("group_view")
            require("common/core/shared_state").register(plugin, { home = home, group_view = group_view })
            require("modules/library/home/quotes").invalidateAnnotations = function(file)
                called("quotes.invalidateAnnotations", file)
            end
            log, args = {}, {}
            return plugin
        end

        local HANDLERS = {
            { "onSuspend", {}, { "battery.suspend", "updater.cancel_wakeup_check", "filechooser.flush",
                "clock_timer.pause", "bluetooth.onSuspend", "hid_keys.stopRescan", "incognito.onSuspend" } },
            { "onResume", {}, { "battery.resume", "updater.schedule_wakeup_check", "incognito.onResume",
                "bluetooth.onResume", "hid_keys.rescanSoon" } },
            { "onNetworkConnected", {}, { "battery.wifiChanged", "updater.on_network_connected" } },
            { "onNetworkDisconnecting", {}, { "bluetooth.onNetworkDisconnecting" } },
            { "onNetworkDisconnected", {}, { "battery.wifiChanged", "bluetooth.onNetworkDisconnected" } },
            { "onNetworkStateChanged", {}, { "battery.wifiChanged" } },
            { "onCharging", {}, { "battery.chargingChanged" } },
            { "onNotCharging", {}, { "battery.chargingChanged" } },
            { "onBluetoothStateChanged", {}, { "battery.bluetoothChanged", "hid_keys.rescanSoon" } },
            { "onRefreshAdditionalContent", {}, { "battery.bluetoothChanged" } },
            { "onEvdevInputInsert", { "/dev/input/event5" }, { "hid_keys.onInsert" } },
            { "onEvdevInputRemove", { "/dev/input/event5" }, { "hid_keys.onRemove" } },
            { "onAnnotationsModified", {}, { "quotes.invalidateAnnotations", "home.refreshDateDependentActive" } },
            { "onCloseDocument", {}, { "quotes.invalidateAnnotations", "home.refreshDateDependentActive" } },
            { "onBookMetadataChanged", {}, { "tbr_index.invalidateStatusCache", "home.invalidateTBRCache" } },
            { "onInvalidateMetadataCache", { "/books/a.epub" }, { "book_sources.customMetadataChanged" } },
            { "onCloseWidget", {}, { "battery.flush", "filechooser.flush", "group_view.closeAll",
                "home.closeAll", "docprops_cache.close" } },
        }

        for _i, case in ipairs(HANDLERS) do
            local name, handler_args, effects = case[1], case[2], case[3]
            it(name .. " reaches its services in order", function()
                local plugin = boot_with_views()
                plugin[name](plugin, unpack(handler_args))
                assert.same(effects, log)
            end)
        end

        it("passes each handler's subject on", function()
            local plugin = boot_with_views(reader())
            plugin:onResume()
            assert.equals(plugin, args["incognito.onResume"][1])
            plugin:onEvdevInputInsert("/dev/input/event5")
            assert.same({ "/dev/input/event5" }, args["hid_keys.onInsert"])
            plugin:onEvdevInputRemove("/dev/input/event6")
            assert.same({ "/dev/input/event6" }, args["hid_keys.onRemove"])
            plugin:onInvalidateMetadataCache("/books/a.epub")
            assert.same({ "/books/a.epub" }, args["book_sources.customMetadataChanged"])
            plugin:onCloseDocument()
            assert.same({ "/books/open.epub" }, args["quotes.invalidateAnnotations"])
            assert.same({ true }, args["home.refreshDateDependentActive"])

            log = {}
            plugin:onInvalidateMetadataCache(nil)
            assert.same({}, log)
        end)

        it("restarts the clock two seconds after the last resume, unless the device sleeps first", function()
            local plugin = boot_with_views()
            ui.timers = {}
            plugin:onResume()
            plugin:onResume()
            assert.equals(1, #ui.timers)
            assert.equals(2, ui.timers[1].delay)
            log = {}
            run_timers()
            assert.same({ "clock_timer.resume" }, log)

            plugin:onResume()
            plugin:onSuspend()
            assert.same({}, ui.timers)
        end)

        it("does nothing in any handler once the brand check finds two plugin folders", function()
            root_conflict = true
            local host = file_manager()
            local plugin = boot(host)
            assert.same({ "brand.notify" }, log)
            assert.same({ "plugin_conflict" }, args["brand.notify"])
            assert.is_nil(plugin.config)
            assert.is_nil(loaded_plugins.zen_ui)
            assert.same({}, ui.events)
            assert.same({}, dispatcher_actions)

            log, ui.timers = {}, {}
            for _i, case in ipairs(HANDLERS) do
                plugin[case[1]](plugin, unpack(case[2]))
            end
            assert.same({}, log)
            assert.same({}, ui.timers)
        end)

        it("stays out of the way when an incompatible plugin needs a restart first", function()
            incompatible = true
            local plugin = boot()
            assert.is_nil(plugin.config)
            assert.same({}, ui.events)
            assert.same({}, ui.timers)
            plugin:onCloseWidget()
        end)

        it("deletes its settings and undoes its system changes", function()
            local plugin = boot_with_views()
            local settings_dir = require("config/preset_store").rootDir()
            local lfs = require("libs/libkoreader-lfs")
            assert.equals("directory", lfs.attributes(settings_dir, "mode"))
            G_reader_settings:saveSetting("end_document_action", "zen_end_book")
            local updater = require("modules/settings/zen_updater")
            assert.is_function(updater._on_update_found)

            -- KOReader has deleted the plugin's files by now: nothing new can load.
            table.insert(package.loaders, 1, function(name)
                if name:match("^common/") or name:match("^config/") or name:match("^modules/") then
                    error("plugin files are gone: " .. name)
                end
            end)
            assert.is_true(plugin:deletePluginSettings())

            assert.same({ "updater.cancel_wakeup_check", "battery.stop", "filechooser.cancel",
                "docprops_cache.close", "kindle_hid.teardown" }, log)
            assert.is_nil(rawget(updater, "_on_update_found"))
            assert.equals("book_status", G_reader_settings:readSetting("end_document_action"))
            assert.is_nil(lfs.attributes(settings_dir, "mode"))
        end)

        it("still deletes its settings while inert", function()
            root_conflict = true
            local plugin = boot()
            log = {}
            assert.is_true(plugin:deletePluginSettings())
            assert.same({ "updater.cancel_wakeup_check", "battery.stop", "filechooser.cancel",
                "docprops_cache.close", "kindle_hid.teardown" }, log)
        end)

        -- An update swaps the tree under a running plugin: old handlers may find a module gone.
        it("finishes suspend and resume when the incognito module no longer loads", function()
            local plugin = boot_with_views()
            break_module("modules/system/incognito_mode")
            plugin:onSuspend()
            plugin:onResume()
            assert.same({ "battery.suspend", "updater.cancel_wakeup_check", "filechooser.flush",
                "clock_timer.pause", "bluetooth.onSuspend", "hid_keys.stopRescan",
                "battery.resume", "updater.schedule_wakeup_check", "bluetooth.onResume",
                "hid_keys.rescanSoon" }, log)
        end)

        it("finishes the book handlers when their modules no longer load", function()
            local plugin = boot_with_views()
            break_module("modules/library/home/quotes")
            break_module("common/books/tbr_index")
            break_module("common/books/book_sources")
            plugin:onCloseDocument()
            plugin:onAnnotationsModified()
            plugin:onBookMetadataChanged()
            plugin:onInvalidateMetadataCache("/books/a.epub")
            assert.same({ "home.refreshDateDependentActive", "home.refreshDateDependentActive",
                "home.invalidateTBRCache" }, log)
        end)
    end)

    describe("public surface", function()
        it("offers the registration functions as soon as the plugin file loads", function()
            start()
            for _i, name in ipairs({ "REGISTER_HOME_ITEM", "UNREGISTER_HOME_ITEM",
                    "REGISTER_STATUS_ITEM", "UNREGISTER_STATUS_ITEM" }) do
                assert.is_function(rawget(_G, "__ZENOS_" .. name), name)
                assert.equals(rawget(_G, "__ZENOS_" .. name), rawget(_G, "__ZEN_UI_" .. name), name)
            end
            assert.equals(1, rawget(_G, "__ZENOS_API").version)
        end)

        it("tells the plugins of its own host it is ready, and drops what they registered on close", function()
            start()
            local host, heard = file_manager(), {}
            host.handleEvent = function(_self, event) heard[#heard + 1] = event.handler end
            local plugin = open(host)
            assert.same({ "onZenUIReady", "onZenOSReady" }, heard)

            local other = { name = "weather", ui = host }
            local zen = rawget(_G, "__ZENOS_API").forPlugin(other)
            local spec = { id = "now", label = "Now", fetch = function() end }
            assert.is_true(zen.registerStatusItem(spec))
            plugin:onCloseWidget()
            assert.is_false(zen.registerStatusItem(spec))
        end)

        it("announces itself under both names, to each host", function()
            start()
            assert.equals("zenos", ZenOS.name)
            local host = file_manager()
            local plugin = open(host)
            assert.same({ "onZenUIReady", "onZenOSReady" }, ui.events)
            assert.equals(plugin, loaded_plugins.zen_ui)
            assert.equals(plugin, host.zen_ui)
            assert.equals(plugin, args["fm_menu.registerToMainMenu"][2])
            assert.equals(plugin.config.library_font, rawget(_G, "__ZEN_UI_LIBRARY_FONT_CFG"))
            assert.equals(require("config/manager").get(), plugin.config)

            local reader_plugin = open(reader())
            assert.same({ "onZenUIReady", "onZenOSReady", "onZenUIReady", "onZenOSReady" }, ui.events)
            assert.equals(plugin.config, reader_plugin.config)
        end)

        it("registers its dispatcher actions under the zen_ui ids", function()
            local plugin = boot()
            local ids = {}
            for id, action in pairs(dispatcher_actions) do
                ids[#ids + 1] = id
                assert.is_string(action.event, id)
            end
            table.sort(ids)
            assert.same({
                "zen_ui_disable_pin_lock", "zen_ui_enable_pin_lock",
                "zen_ui_kosync_sync", "zen_ui_lock_screen", "zen_ui_show_annotation_viewer", "zen_ui_show_annotations",
                "zen_ui_show_authors", "zen_ui_show_battery_stats", "zen_ui_show_book_switcher",
                "zen_ui_show_bookmarks", "zen_ui_show_folder", "zen_ui_show_highlights",
                "zen_ui_show_home", "zen_ui_show_library", "zen_ui_show_page_browser",
                "zen_ui_show_pinned_pages", "zen_ui_show_reader_controls", "zen_ui_show_series",
                "zen_ui_show_stats", "zen_ui_show_tags", "zen_ui_show_toc",
                "zen_ui_toggle_incognito_mode", "zen_ui_toggle_lockdown_mode",
                "zen_ui_toggle_next_lock", "zen_ui_toggle_pin_lock",
                "zen_ui_toggle_reader_bottom_status_bar", "zen_ui_toggle_reader_status_bars",
                "zen_ui_toggle_reader_themes", "zen_ui_toggle_reader_top_status_bar",
                "zen_ui_toggle_zen_mode", "zen_ui_unlock_screen",
            }, ids)
            assert.is_function(plugin.onToggleZenMode)
            assert.is_function(plugin.onShowZenUIHome)
        end)

        it("starts in the reader without a warning", function()
            boot(reader())
            assert.same({}, warnings)
        end)

        it("rebuilds a rolling document's call cache, which a last-file start filled before the patches", function()
            local host = reader()
            host.rolling = {}
            host.document.setupCallCache = function() called("document.setupCallCache") end
            boot(host)
            assert.is_truthy(args["document.setupCallCache"])
        end)

        it("refuses a nil timer callback in place of crashing later", function()
            start()
            ui.timers = {} -- the crash marker's own, from plugin load
            ui:scheduleIn(1, nil)
            ui:nextTick(nil)
            assert.same({}, ui.timers)
            ui:nextTick(function() end)
            assert.equals(1, #ui.timers)
        end)
    end)
end)
