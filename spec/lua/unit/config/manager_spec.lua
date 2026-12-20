-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

describe("config manager folder-path migration", function()
    local Manager
    local settings_file
    local stores
    local written_settings
    local write_error
    local google_key_ensures
    local saved_footer_presets
    local launcher_store

    local function reload_manager(language)
        ZenSpec.stub(_G, { G_reader_settings = ZenSpec.memorySettings(language and { language = language } or {}) })
        ZenSpec.unload("config/defaults")
        ZenSpec.unload("config/migrations")
        ZenSpec.unload("config/manager")
        ZenSpec.unload("modules/library/home/config_steps")
        Manager = require("config/manager")
        -- As main.lua does, over this spec's fakes.
        for _i, owner in ipairs({ "modules/library/home/config_steps", "modules/interface/app_launcher/store",
                "modules/interface/app_launcher/plugin_scan", "modules/reader/page_browser/tabs" }) do
            Manager.register(require(owner).config_steps)
        end
    end

    before_each(function()
        saved_footer_presets = package.loaded["common/reader/footer_presets"]
        ZenSpec.replace("device", { hasColorScreen = function() return false end }) -- no screen: migrations keep saved colours
        ZenSpec.unload("common/reader/footer_presets")
        settings_file = { data = {}, flush = function() end }
        written_settings = nil
        write_error = nil
        google_key_ensures = 0
        stores = {
            home = { settings = {}, presets = {} },
            reader = { settings = {}, presets = {} },
        }
        ZenSpec.replace("luasettings", { open = function() return settings_file end })
        ZenSpec.replace("util", {
            tableDeepCopy = function(value) return value end,
            writeToFile = function(data, path)
                if write_error then return nil, write_error end
                written_settings = "-- " .. path .. "\nreturn " .. data .. "\n"
                return true
            end,
            readFromFile = function()
                return written_settings
            end,
        })
        ZenSpec.replace("config/preset_store", {
            rootDir = function() return "/tmp/zen-ui-spec" end,
            getSettings = function() return {} end,
            saveSettings = function() return true end,
            loadStore = function(kind) return stores[kind] or { settings = {}, presets = {} } end,
            getActivePreset = function(kind) return stores[kind].active_preset end,
            saveStore = function(kind, store)
                stores[kind] = store
                return true
            end,
            ensureStore = function() return false end,
        })
        launcher_store = {}
        ZenSpec.unload("modules/interface/app_launcher/store")
        local LauncherStore = require("modules/interface/app_launcher/store")
        LauncherStore.load = function() return launcher_store end
        LauncherStore.save = function(cfg) launcher_store = cfg return cfg end
        ZenSpec.replace("config/hardcover_token", {
            ensureFile = function() return false end,
        })
        ZenSpec.replace("config/google_books_key", {
            ensureFile = function()
                google_key_ensures = google_key_ensures + 1
                return false
            end,
        })
        ZenSpec.replace("modules/library/home/presets", {
            DEFAULT_PRESET_NAME = "Zen Default",
            BOOKSHELF_PRESET_NAME = "Bookshelf",
            applyMosaicTitlesToStrips = function() end,
            defaultHomePage = function() return { quotes = { font_size = 12 } } end,
            normalizeStripConfig = function() return false end,
        })
        ZenSpec.replace("modules/library/home/quotes", {
            ensureFile = function() return false end,
        })
        reload_manager()
    end)

    after_each(function()
        package.loaded["common/reader/footer_presets"] = saved_footer_presets
        ZenSpec.unload("modules/interface/app_launcher/store")
    end)

    it("loads complete defaults for a fresh install", function()
        local config = Manager.load()

        assert.is_true(config.accent_enabled)
        assert.are.equal(100, config.accent_opacity)
        assert.is_false(config.accent_night_enabled)
        assert.are.equal("#000000", config.accent_night_color)
        assert.are.equal(100, config.accent_night_opacity)
        assert.is_true(config.features.navbar)
        assert.is_false(config.rakuyomi.open_on_manga_exit)
        assert.is_true(config.navbar.active_tab_underline)
        assert.is_true(config.navbar.active_tab_use_accent)
        assert.are.same({ 0, 0, 0 }, config.navbar.active_tab_color)
        assert.is_false(config.navbar.active_tab_filled)
        assert.is_false(config.navbar.active_tab_outlined)
        assert.are.same({ 0x4F, 0x6F, 0x8F }, config.navbar.outlined_color)
        assert.are.same({ 255, 255, 255 }, config.navbar.filled_outline_color)
        assert.are.same({ 0x4F, 0x6F, 0x8F }, config.navbar.filled_background_color)
        assert.are.equal(60, config.navbar.filled_background_opacity)
        assert.is_true(config.features.quick_settings)
        assert.is_true(config.features.app_launcher)
        assert.is_true(config.features.zen_mode)
        assert.is_false(config.quick_settings.show_buttons.zen)
        assert.are.same({ "wifi", "night", "rotate", "restart", "sleep" }, config.quick_settings.button_order)
        assert.is_true(config.features.status_bar)
        assert.is_true(config.features.reader_status_bar_margins)
        assert.are.same({ "bluetooth", "wifi", "battery" }, config.status_bar.right_order)
        assert.are.equal("90", config.quick_settings.rotate_action)
        assert.are.equal("", config.quick_settings.gyro_label)
        assert.are.equal("quick_rotate", config.quick_settings.gyro_icon)
        assert.is_true(config.quick_settings.unified_light_slider)
        assert.is_false(config.quick_settings.tailscale_toggle_wifi)
        assert.are.equal("number", config.reader_footer.chapter_time_format)
        assert.are.equal("koreader", config.reader_footer.book_time_format)
        assert.is_false(config.reader_top_status_bar.wifi_hide_when_off)
        assert.is_true(config.reader_top_status_bar.battery_hide_percent)
        assert.is_false(config.status_bar.battery_hide_percent)
        assert.are.same({ "pin" }, config.reader_top_status_bar.right_order)
        assert.are.equal(18, config.page_browser.toc_font_size)
        assert.are.equal(18, config.page_browser.bookmarks_font_size)
        assert.are.same({}, config.folder_cover_paths)
        assert.are.equal("normal", config.browser_cover_badges.badge_size)
        assert.is_false(config.browser_folder_cover.name_centered)
        assert.is_false(config.browser_folder_cover.name_opaque)
        assert.is_false(config.search.substring)
        assert.is_true(config.metadata.hardcover_enabled)
        assert.is_true(config.metadata.google_books_enabled)
        assert.is_true(config.metadata.open_library_enabled)
        assert.is_true(config.metadata.hardcover_auto_match)
        assert.is_false(config.metadata.epub_backup)
        assert.is_true(config.metadata.comic_info)
        assert.are.equal(1, google_key_ensures)
        assert.is_false(config._meta.quickstart_shown_for_version)
    end)

    it("defaults switches and one-time markers read as off when missing to false", function()
        local config = Manager.load()

        assert.is_false(config.developer.show_hidden_outside_home)
        assert.is_false(config.browser_cover_badges.show_favorite_badge)
        assert.is_false(config.highlight_lookup.choose_color)
        local defaults = require("config/defaults")
        for _i, key in ipairs({ "end_book_action_migrated", "end_book_default_applied",
                "reader_vertical_margins_migrated", "reader_status_bar_space_migrated", "home_strip_titles_seeded",
                "zenos_brand_migration_v1", "dict_other_items_migrated", "dict_plugin_items_migrated",
                "end_book_appearance_default_migrated",
                "end_book_stats_font_migrated", "end_book_defaults_v2_migrated", "navbar_bw_fill_solid_migrated" }) do
            assert.is_false(defaults._meta[key], key)
        end
        for _i, key in ipairs({ "buttons_initialized", "annotations_merged", "contrast_split", "menu_buttons_added",
                "book_switcher_added", "book_info_actions" }) do
            assert.is_false(defaults.reader_controls[key], key)
        end
        -- nil has its own meaning for these, so they stay without a default.
        assert.is_nil(defaults.page_browser.last_tab)
        assert.is_nil(defaults.incognito.timeout_at)
        assert.is_nil(defaults.reader_footer.last_status_bar_mode)
        assert.is_nil(defaults.reader_pins.font_size)
        assert.is_nil(defaults.reader_controls.show_page_chevrons)
        assert.is_nil(defaults._meta.installed_plugins)
    end)

    it("moves book info fields from the launcher store into reader controls once", function()
        launcher_store = {
            entries = {},
            book_details_order = { "pages", "read_time" },
            book_details_enabled = { pages = false, pages_today = true },
        }
        local config = Manager.load()
        assert.are.same({
            "pages", "read_time", "time_remaining", "pages_today", "time_today", "progress",
        }, config.reader_controls.book_info.order)
        assert.is_false(config.reader_controls.book_info.enabled.pages)
        assert.is_true(config.reader_controls.book_info.enabled.pages_today)
        assert.is_nil(launcher_store.book_details_order)
        assert.is_nil(launcher_store.book_details_enabled)
        assert.are.same({}, launcher_store.entries)

        config.reader_controls.book_info.enabled.pages = true
        Manager.save(config)
        assert.is_true(Manager.load().reader_controls.book_info.enabled.pages)
    end)

    it("adds the pin at the far right once while retaining header choices", function()
        settings_file.data = { reader_top_status_bar = { left_order = { "current_page" }, right_order = { "battery" } } }
        local config = Manager.load()
        assert.are.same({ "current_page" }, config.reader_top_status_bar.left_order)
        assert.are.same({ "battery", "pin" }, config.reader_top_status_bar.right_order)
        config.reader_top_status_bar.right_order = { "battery" }
        Manager.save(config)
        assert.are.same({ "battery" }, Manager.load().reader_top_status_bar.right_order)
    end)

    it("disables legacy status bar overlap once without changing other footer settings", function()
        G_reader_settings:saveSetting("footer", { reclaim_height = true, text_font_size = 22 })
        stores.reader.settings.footer = { reclaim_height = true, text_font_size = 22 }
        stores.reader.presets.custom = { footer = { reclaim_height = true } }

        local config = Manager.load()
        assert.is_false(G_reader_settings:readSetting("footer").reclaim_height)
        assert.are.equal(22, G_reader_settings:readSetting("footer").text_font_size)
        assert.is_false(stores.reader.settings.footer.reclaim_height)
        assert.is_true(stores.reader.presets.custom.footer.reclaim_height)
        assert.is_true(config._meta.reader_status_bar_space_migrated)

        G_reader_settings:readSetting("footer").reclaim_height = true
        stores.reader.settings.footer.reclaim_height = true
        Manager.load()
        assert.is_true(G_reader_settings:readSetting("footer").reclaim_height)
        assert.is_true(stores.reader.settings.footer.reclaim_height)
    end)

    it("resets vertical margin defaults once for an active Zen reader preset", function()
        stores.reader.active_preset = "(ZenOS) Chapter Time + %"
        G_reader_settings:saveSetting("copt_t_page_margin", 30)
        G_reader_settings:saveSetting("copt_b_page_margin", 30)
        G_reader_settings:saveSetting("copt_h_page_margins", { 40, 50 })

        local config = Manager.load()
        assert.are.equal(15, G_reader_settings:readSetting("copt_t_page_margin"))
        assert.are.equal(15, G_reader_settings:readSetting("copt_b_page_margin"))
        assert.same({ 40, 50 }, G_reader_settings:readSetting("copt_h_page_margins"))
        assert.is_true(config._meta.reader_vertical_margins_migrated)

        G_reader_settings:saveSetting("copt_t_page_margin", 21)
        G_reader_settings:saveSetting("copt_b_page_margin", 23)
        Manager.load()
        assert.are.equal(21, G_reader_settings:readSetting("copt_t_page_margin"))
        assert.are.equal(23, G_reader_settings:readSetting("copt_b_page_margin"))
    end)

    it("keeps global margins when no Zen reader preset is active", function()
        for _i, name in ipairs({ "", "My preset", "(ZenOS) Custom preset", "Backup of Original" }) do
            reload_manager()
            settings_file.data = {}
            stores.reader.active_preset = name ~= "" and name or nil
            G_reader_settings:saveSetting("copt_t_page_margin", 30)
            G_reader_settings:saveSetting("copt_b_page_margin", 42)

            local config = Manager.load()
            assert.are.equal(30, G_reader_settings:readSetting("copt_t_page_margin"))
            assert.are.equal(42, G_reader_settings:readSetting("copt_b_page_margin"))
            assert.is_true(config._meta.reader_vertical_margins_migrated)
        end
    end)

    it("keeps a pin already placed in another header slot", function()
        settings_file.data = { reader_top_status_bar = { left_order = { "pin" }, right_order = { "battery" } } }
        local config = Manager.load()
        assert.are.same({ "pin" }, config.reader_top_status_bar.left_order)
        assert.are.same({ "battery" }, config.reader_top_status_bar.right_order)
    end)

    it("preserves an existing Zen mode control", function()
        settings_file.data = { quick_settings = { button_order = { "zen", "sleep" }, show_buttons = { zen = true } } }
        local config = Manager.load()
        assert.is_true(config.quick_settings.show_buttons.zen)
        assert.are.same({ "zen", "sleep" }, config.quick_settings.button_order)
    end)

    it("preserves saved navbar colors and the legacy Colored flag", function()
        for _i, colored in ipairs({ false, true }) do
            settings_file.data = { navbar = { colored = colored, active_tab_color = { 12, 34, 56 } } }
            local config = Manager.load()
            assert.is_true(config.navbar.active_tab_use_accent)
            assert.are.same({ 12, 34, 56 }, config.navbar.active_tab_color)
            assert.are.equal(colored, config.navbar.colored)
            Manager.save(config)
            assert.are.same({ 12, 34, 56 }, settings_file.data.navbar.active_tab_color)
            assert.are.equal(colored, settings_file.data.navbar.colored)
        end
    end)

    it("preserves a disabled navbar accent through save and reload", function()
        settings_file.data = {
            navbar = { active_tab_use_accent = false, active_tab_color = { 12, 34, 56 } },
        }
        local config = Manager.load()
        assert.is_false(config.navbar.active_tab_use_accent)
        Manager.save(config)
        config = Manager.load()
        assert.is_false(config.navbar.active_tab_use_accent)
        assert.are.same({ 12, 34, 56 }, config.navbar.active_tab_color)
    end)

    it("preserves saved reader margin alignment", function()
        for _i, enabled in ipairs({ false, true }) do
            settings_file.data = { features = { reader_status_bar_margins = enabled } }
            assert.are.equal(enabled, Manager.load().features.reader_status_bar_margins)
        end
    end)

    it("preserves existing default status layouts", function()
        settings_file.data = {
            status_bar = { left_order = { "time" }, center_order = {}, right_order = { "wifi", "battery" } },
        }
        local config = Manager.load()
        assert.are.same({ "time" }, config.status_bar.left_order)
        assert.are.same({}, config.status_bar.center_order)
        assert.are.same({ "wifi", "battery" }, config.status_bar.right_order)
    end)

    it("defaults existing reader top bars to an icon-only battery", function()
        settings_file.data = {
            reader_top_status_bar = { right_order = { "battery" } },
        }
        assert.is_true(Manager.load().reader_top_status_bar.battery_hide_percent)
    end)

    it("preserves customized status layouts when applying new defaults", function()
        settings_file.data = {
            status_bar = { left_order = { "bluetooth", "time" }, center_order = {}, right_order = { "wifi", "battery" } },
        }
        local config = Manager.load()
        assert.are.same({ "bluetooth", "time" }, config.status_bar.left_order)
        assert.are.same({ "wifi", "battery" }, config.status_bar.right_order)
    end)

    it("defaults search matching for the interface script", function()
        reload_manager("zh_CN")
        assert.is_true(Manager.load().search.substring)

        settings_file.data = { search = { substring = true } }
        reload_manager("en_US")
        assert.is_true(Manager.load().search.substring)
    end)

    it("fills missing defaults without sharing them or replacing saved arrays", function()
        settings_file.data = { navbar = { order = { "home" } }, folder_cover_paths = {} }
        local defaults = require("config/defaults")
        local config = Manager.load()
        assert.are.same({ "home" }, config.navbar.order)
        assert.are.same({}, config.folder_cover_paths)
        assert.is_true(config.features.navbar)
        config.features.navbar = false
        assert.is_true(defaults.features.navbar)
        assert.are.equal(config, Manager.load())
        assert.is_false(config.features.navbar)
    end)

    it("reports a verified settings write failure", function()
        settings_file.file = "/tmp/zen-ui-spec/config.lua"
        settings_file.backup = function() return false end
        write_error = "disk full"

        local saved, err = Manager.save({ folder_cover_paths = {} }, true)

        assert.is_nil(saved)
        assert.are.equal("disk full", err)
        assert.is_nil(Manager.get())
    end)

    it("removes the legacy reader config after saving it to the dedicated file", function()
        local flushes = 0
        settings_file.file = "/tmp/zen-ui-spec/config.lua"
        settings_file.backup = function() return false end
        _G.G_reader_settings:saveSetting("zen_ui_config", {
            navbar = { icon_size = 42 },
        })
        _G.G_reader_settings.flush = function()
            assert.are.equal(42, settings_file.data.navbar.icon_size)
            assert.is_string(written_settings)
            flushes = flushes + 1
        end

        assert.are.equal(42, Manager.load().navbar.icon_size)

        assert.is_nil(G_reader_settings:readSetting("zen_ui_config"))
        assert.are.equal(1, flushes)
    end)

    it("cleans up a leftover legacy config without replacing the current config", function()
        settings_file.data = { navbar = { icon_size = 38 } }
        _G.G_reader_settings:saveSetting("zen_ui_config", {
            navbar = { icon_size = 42 },
        })
        Manager.load()
        _G.G_reader_settings:saveSetting("zen_ui_config", {
            navbar = { icon_size = 42 },
        })

        assert.are.equal(38, Manager.load().navbar.icon_size)

        assert.is_nil(G_reader_settings:readSetting("zen_ui_config"))
    end)

    it("keeps the legacy config when saving the dedicated file fails", function()
        _G.G_reader_settings:saveSetting("zen_ui_config", {
            navbar = { icon_size = 42 },
        })
        settings_file.flush = function() return false end

        Manager.load()

        assert.are.equal(42, G_reader_settings:readSetting("zen_ui_config").navbar.icon_size)
    end)

    it("keeps the legacy config when a verified migration write fails", function()
        _G.G_reader_settings:saveSetting("zen_ui_config", {
            navbar = { icon_size = 42 },
        })
        settings_file.file = "/tmp/zen-ui-spec/config.lua"
        settings_file.backup = function() return false end
        write_error = "disk full"

        Manager.load()

        assert.are.equal(42, G_reader_settings:readSetting("zen_ui_config").navbar.icon_size)
    end)

    it("keeps the legacy config when migration readback verification fails", function()
        _G.G_reader_settings:saveSetting("zen_ui_config", {
            navbar = { icon_size = 42 },
        })
        settings_file.file = "/tmp/zen-ui-spec/config.lua"
        settings_file.backup = function() return false end
        require("util").readFromFile = function() return "truncated" end

        Manager.load()

        assert.are.equal(42, G_reader_settings:readSetting("zen_ui_config").navbar.icon_size)
    end)

    it("accepts a verified settings write only after reading it back", function()
        settings_file.file = "/tmp/zen-ui-spec/config.lua"
        settings_file.backup = function() return false end
        local config = { folder_cover_paths = {} }

        assert.is_true(Manager.save(config, true))
        assert.are.equal(config, Manager.get())
    end)

    it("migrates verbose chapter time settings to display formats", function()
        settings_file.data = {
            reader_footer = { verbose_chapter_time = true },
        }
        stores.reader.settings = { verbose_chapter_time = false }
        stores.reader.presets = {
            Full = { verbose_chapter_time = true },
            Legacy = { zen = { verbose_chapter_time = false } },
        }

        local config = Manager.load()

        assert.are.equal("full", config.reader_footer.chapter_time_format)
        assert.is_nil(config.reader_footer.verbose_chapter_time)
        assert.are.equal("number", stores.reader.settings.chapter_time_format)
        assert.is_nil(stores.reader.settings.verbose_chapter_time)
        assert.are.equal("full", stores.reader.presets.Full.chapter_time_format)
        assert.is_nil(stores.reader.presets.Full.verbose_chapter_time)
        assert.are.equal("number", stores.reader.presets.Legacy.chapter_time_format)
        assert.is_nil(stores.reader.presets.Legacy.zen)
    end)

    it("preserves the KOReader chapter time format", function()
        settings_file.data = {
            reader_footer = { chapter_time_format = "koreader" },
        }
        stores.reader.settings = { chapter_time_format = "koreader" }

        local config = Manager.load()

        assert.are.equal("koreader", config.reader_footer.chapter_time_format)
        assert.are.equal("koreader", stores.reader.settings.chapter_time_format)
    end)

    it("preserves an existing rotate action", function()
        settings_file.data = {
            quick_settings = { rotate_action = "cycle" },
        }

        local config = Manager.load()

        assert.are.equal("cycle", config.quick_settings.rotate_action)
    end)

    it("migrates a disabled status bar to empty item lists", function()
        settings_file.data = {
            features = { status_bar = false },
            status_bar = {
                left_order = { "time" },
                center_order = { "date" },
                right_order = { "wifi", "battery" },
            },
        }

        local config = Manager.load()

        assert.is_true(config.features.status_bar)
        assert.are.same({}, config.status_bar.left_order)
        assert.are.same({}, config.status_bar.center_order)
        assert.are.same({}, config.status_bar.right_order)
    end)

    it("recovers the sparse config created by the fresh-install merge bug", function()
        settings_file.data = {
            _meta = {
                schema_version = 1,
                zenos_brand_migration_v1 = true,
                quickstart_shown_for_version = "pre-quickstart",
                quickstart_completed = true,
            },
            features = {},
            navbar = { default_tab = "books" },
            quick_settings = { button_order = { "wifi" } },
        }

        local config = Manager.load()

        assert.is_true(config.features.navbar)
        assert.is_true(config.features.quick_settings)
        assert.is_true(config.features.app_launcher)
        assert.is_true(config.features.zen_mode)
        assert.is_true(config.features.status_bar)
        assert.are.equal("books", config.navbar.default_tab)
        assert.are.same({ "wifi" }, config.quick_settings.button_order)
        assert.is_false(config._meta.quickstart_shown_for_version)
        assert.is_false(config._meta.quickstart_completed)
    end)

    it("keeps JPG and JPEG folder-cover references while preserving clear tombstones", function()
        settings_file.data = {
            folder_cover_paths = {
                ["/library/mixed"] = {
                    [1] = "/images/first.jpg",
                    [2] = "/images/second.JPG",
                    [3] = "/images/legacy.jpeg",
                    [4] = "/images/legacy.png",
                },
                ["/library/unsupported"] = {
                    [1] = "/images/legacy.webp",
                    [2] = "/images/legacy.gif",
                },
                ["/library/cleared"] = {},
            },
        }

        local config = Manager.load()

        assert.are.same({
            [1] = "/images/first.jpg",
            [2] = "/images/second.JPG",
            [3] = "/images/legacy.jpeg",
        }, config.folder_cover_paths["/library/mixed"])
        assert.is_nil(config.folder_cover_paths["/library/unsupported"])
        assert.are.same({}, config.folder_cover_paths["/library/cleared"])
    end)

    it("moves path settings and rewrites cover references for a renamed subtree", function()
        Manager.save({
            folder_sort = {
                ["/library/old"] = { collate = "title", reverse = true },
                ["/library/old/nested"] = { collate = "access", reverse = false },
            },
            folder_display_mode = {
                ["/library/old"] = "mosaic",
                ["/unrelated"] = "list",
            },
            folder_cover_paths = {
                ["/library/old"] = {
                    [1] = "/library/old/art/first.jpg",
                    [3] = "/shared/third.jpg",
                },
                ["/library/old/nested"] = {
                    [2] = "/library/old/nested/second.jpg",
                },
                ["/library/other"] = {
                    [1] = "/library/old/shared.jpg",
                },
                ["/unrelated"] = {
                    [1] = "/elsewhere/poster.jpg",
                },
            },
        })
        assert.is_true(Manager.moveFolderPathSettings("/library/old/", "/library/new"))
        local config = Manager.get()
        assert.is_nil(config.folder_sort["/library/old"])
        assert.are.same({ collate = "title", reverse = true }, config.folder_sort["/library/new"])
        assert.are.same({ collate = "access", reverse = false }, config.folder_sort["/library/new/nested"])
        assert.are.equal("mosaic", config.folder_display_mode["/library/new"])
        assert.are.equal("list", config.folder_display_mode["/unrelated"])
        assert.is_nil(config.folder_cover_paths["/library/old"])
        assert.is_nil(config.folder_cover_paths["/library/old/nested"])
        assert.are.same({
            [1] = "/library/new/art/first.jpg",
            [3] = "/shared/third.jpg",
        }, config.folder_cover_paths["/library/new"])
        assert.are.same({
            [2] = "/library/new/nested/second.jpg",
        }, config.folder_cover_paths["/library/new/nested"])
        assert.are.equal("/library/new/shared.jpg",
            config.folder_cover_paths["/library/other"][1])
        assert.are.equal("/elsewhere/poster.jpg",
            config.folder_cover_paths["/unrelated"][1])
    end)

    it("does not rewrite identical normalized paths", function()
        Manager.save({ folder_sort = { ["/library/same"] = { collate = "title" } } })
        assert.is_false(Manager.moveFolderPathSettings("/library/same/", "/library/same"))
    end)

    it("rewrites a cover reference when its image file moves", function()
        Manager.save({
            folder_cover_paths = {
                ["/library/series"] = {
                    [1] = "/images/old.jpg",
                    [2] = "/images/other.jpg",
                },
            },
        })

        assert.is_true(Manager.movePathSettings(
            "/images/old.jpg", "/artwork/new.jpg"))
        assert.are.same({
            [1] = "/artwork/new.jpg",
            [2] = "/images/other.jpg",
        }, Manager.get().folder_cover_paths["/library/series"])
    end)

    it("migrates missing and legacy quote font sizes to 12", function()
        stores.home = {
            settings = {
                font_size = 18,
                font_size_override = true,
                quotes = {
                    day_seed = 123,
                    font_size = 18,
                    manual_index = 4,
                    use_home_font_size = true,
                },
            },
            presets = {
                missing = { quotes = {} },
                explicit = { quotes = { font_size = 18, font_size_override = true } },
            },
        }

        Manager.load()

        assert.is_nil(stores.home.settings.font_size)
        assert.is_nil(stores.home.settings.font_size_override)
        assert.are.equal(12, stores.home.settings.quotes.font_size)
        assert.is_nil(stores.home.settings.quotes.use_home_font_size)
        assert.is_true(stores.home.settings.quotes.automatic_font_size)
        assert.are.equal(14, stores.home.settings.quotes.max_font_size)
        assert.are.equal("daily", stores.home.settings.quotes.rotation)
        assert.are.same({ default = true }, stores.home.settings.quotes.sources)
        assert.is_nil(stores.home.settings.quotes.day_seed)
        assert.is_nil(stores.home.settings.quotes.manual_index)
        assert.are.equal(12, stores.home.presets.missing.quotes.font_size)
        assert.is_true(stores.home.presets.missing.quotes.automatic_font_size)
        assert.are.equal(14, stores.home.presets.missing.quotes.max_font_size)
        assert.are.equal(18, stores.home.presets.explicit.quotes.font_size)
    end)

    it("enables strip controls for an existing active Bookshelf preset", function()
        stores.home = {
            active_preset = "Bookshelf",
            settings = {
                active_preset = "Bookshelf",
                modules = { strip = { controls = { enabled = false } } },
            },
            presets = {},
        }

        Manager.load()

        assert.is_true(stores.home.settings.modules.strip.controls.enabled)
    end)

    it("enables strip controls for an existing active Zen Default preset", function()
        stores.home = {
            active_preset = "Zen Default",
            settings = {
                active_preset = "Zen Default",
                modules = { strip = { controls = { enabled = false } } },
            },
            presets = {},
        }

        Manager.load()

        assert.is_true(stores.home.settings.modules.strip.controls.enabled)
    end)

    it("removes obsolete folder-cover lifecycle settings", function()
        settings_file.data = {
            features = { browser_folder_cover = true },
            browser_folder_cover = { crop_to_fit = false, cover_mode = "stack" },
            _meta = { gallery_mode_defaulted = true },
        }

        local config = Manager.load()

        assert.is_nil(config.features.browser_folder_cover)
        assert.is_nil(config.browser_folder_cover.crop_to_fit)
        assert.are.equal("stack", config.browser_folder_cover.cover_mode)
        assert.is_nil(config._meta.gallery_mode_defaulted)
    end)

    it("migrates the legacy Library default to bundled Hyperreadable once", function()
        settings_file.data = {
            library_font = { font_face = "default", font_size = 20 },
        }

        local config = Manager.load()
        local expected = "fonts/hyperreadable/Hyperreadable-Regular.ttf"

        assert.are.equal(expected, config.library_font.font_face)
        assert.are.equal(20, config.library_font.font_size)
        assert.is_true(config._meta.library_font_hyperreadable_default_migrated)

        config.library_font.font_face = "default"
        Manager.save(config)

        assert.are.equal("default", Manager.load().library_font.font_face)
    end)

    it("forces the navbar active tab solid black once on monochrome screens", function()
        ZenSpec.fake("device", { screen = { isColorScreen = function() return false end } })
        settings_file.data = { navbar = {
            filled_background_opacity = 40,
            filled_background_color = { 128, 128, 128 },
            active_tab_color = { 90, 90, 90 },
            outlined_color = { 12, 34, 56 },
        } }

        local config = Manager.load()

        assert.are.equal(100, config.navbar.filled_background_opacity)
        assert.are.same({ 0, 0, 0 }, config.navbar.filled_background_color)
        assert.are.same({ 0, 0, 0 }, config.navbar.active_tab_color)
        assert.are.same({ 0, 0, 0 }, config.navbar.outlined_color)
        assert.is_true(config._meta.navbar_bw_fill_solid_migrated)

        config.navbar.filled_background_opacity = 60
        Manager.save(config)

        assert.are.equal(60, Manager.load().navbar.filled_background_opacity)
    end)

    it("keeps navbar fill opacity on color screens", function()
        ZenSpec.fake("device", { screen = { isColorScreen = function() return true end } })
        settings_file.data = { navbar = { filled_background_opacity = 60 } }

        assert.are.equal(60, Manager.load().navbar.filled_background_opacity)
    end)

    it("removes the end-of-book default source while preserving tab order", function()
        local order = { "to_be_read", "continue", "author" }
        settings_file.data = { end_book = { strip_source = "author",
            modules = { strip = { controls = { order = order } } } } }
        local config = Manager.load()
        assert.is_nil(config.end_book.strip_source)
        assert.is_nil(settings_file.data.end_book.strip_source)
        assert.same(order, config.end_book.modules.strip.controls.order)
    end)

    it("migrates legacy double-tap settings to tap actions", function()
        settings_file.data = { developer = {
            double_tap_to_open_books = true, single_tap_to_open_context_menu = true,
        } }
        local developer = Manager.load().developer
        assert.is_true(developer.double_tap)
        assert.are.equal("menu", developer.single_tap_action)
        assert.is_nil(developer.double_tap_to_open_books)
        assert.is_nil(developer.single_tap_to_open_context_menu)
    end)

    it("updates end-of-book appearance defaults once and preserves later choices", function()
        settings_file.data = { end_book = { modules = {
            featured = { show_description = true }, strip = { center_books = true },
        } } }
        local config = Manager.load()
        assert.is_false(config.end_book.modules.featured.show_description)
        assert.is_false(config.end_book.modules.strip.center_books)
        config.end_book.modules.featured.show_description = true
        config.end_book.modules.strip.center_books = true
        Manager.save(config)
        config = Manager.load()
        assert.is_true(config.end_book.modules.featured.show_description)
        assert.is_true(config.end_book.modules.strip.center_books)
    end)

    it("adds rating to saved end-of-book layouts and preserves its order and visibility", function()
        settings_file.data = { end_book = { rows = {
            order = { "strip", "featured", "stats_triplet" }, enabled = { featured = true },
        } } }
        local config = Manager.load()
        assert.same({ "strip", "featured", "stats_triplet", "rating" }, config.end_book.rows.order)
        assert.is_false(config.end_book.rows.enabled.rating)
        config.end_book.rows.order = { "rating", "strip", "featured", "stats_triplet" }
        config.end_book.rows.enabled.rating = true
        Manager.save(config)
        config = Manager.load()
        assert.same({ "rating", "strip", "featured", "stats_triplet" }, config.end_book.rows.order)
        assert.is_true(config.end_book.rows.enabled.rating)
    end)

    it("enables recognized lookup plugins once and preserves later choices", function()
        settings_file.data = {
            highlight_lookup = {
                show_xray = false,
                show_koassistant = false,
                show_ai_assistant = false,
            },
        }

        local config = Manager.load()

        assert.is_true(config.highlight_lookup.show_xray)
        assert.is_true(config.highlight_lookup.show_koassistant)
        assert.is_true(config.highlight_lookup.show_ai_assistant)
        assert.is_true(config._meta.lookup_plugin_items_default_migrated)

        config.highlight_lookup.show_xray = false
        config.highlight_lookup.show_koassistant = false
        config.highlight_lookup.show_ai_assistant = false
        Manager.save(config)

        config = Manager.load()
        assert.is_false(config.highlight_lookup.show_xray)
        assert.is_false(config.highlight_lookup.show_koassistant)
        assert.is_false(config.highlight_lookup.show_ai_assistant)
    end)

    it("copies the highlight menu's plugin toggles to the dictionary once", function()
        settings_file.data = {
            _meta = { lookup_plugin_items_default_migrated = true },
            highlight_lookup = { show_wikipedia = true, show_xray = false },
        }
        local config = Manager.load()
        assert.is_true(config.dict_quick_lookup.show_wikipedia)
        assert.is_false(config.dict_quick_lookup.show_xray)
        assert.is_true(config.dict_quick_lookup.show_koassistant)
        assert.is_true(config._meta.dict_plugin_items_migrated)

        config.dict_quick_lookup.show_xray = true
        Manager.save(config)
        config = Manager.load()
        assert.is_true(config.dict_quick_lookup.show_xray)
        assert.is_false(config.highlight_lookup.show_xray)
    end)

    it("carries the shared other-items toggle over to the dictionary once", function()
        settings_file.data = { highlight_lookup = { allow_unknown_items = true } }
        local config = Manager.load()
        assert.is_true(config.dict_quick_lookup.allow_unknown_items)
        assert.is_true(config.highlight_lookup.allow_unknown_items)

        config.dict_quick_lookup.allow_unknown_items = false
        Manager.save(config)
        config = Manager.load()
        assert.is_false(config.dict_quick_lookup.allow_unknown_items)
        assert.is_true(config.highlight_lookup.allow_unknown_items)
    end)

    it("preserves a custom Library font during the default migration", function()
        settings_file.data = {
            library_font = { font_face = "/fonts/Custom-Regular.ttf", font_size = 18 },
        }

        local config = Manager.load()

        assert.are.equal("/fonts/Custom-Regular.ttf", config.library_font.font_face)
        assert.is_true(config._meta.library_font_hyperreadable_default_migrated)
    end)

    it("makes bundled Library font paths portable across plugin locations", function()
        local copied_paths = {
            "/mnt/onboard/.adds/koreader/plugins/zen_ui.koplugin/fonts/Custom-Regular.ttf",
            "/storage/emulated/0/koreader/plugins/zenos.koplugin/fonts/Custom-Regular.ttf",
        }

        for _i, font_path in ipairs(copied_paths) do
            settings_file.data = {
                _meta = { library_font_hyperreadable_default_migrated = true },
                library_font = { font_face = font_path, font_size = 23 },
            }

            local config = Manager.load()

            assert.are.equal("fonts/Custom-Regular.ttf", config.library_font.font_face)
            assert.are.equal(23, config.library_font.font_size)
        end
    end)

    it("keeps the Library default for locales unsupported by bundled fonts", function()
        reload_manager("vi_VN")
        settings_file.data = {
            library_font = { font_face = "default", font_size = 20 },
        }

        local config = Manager.load()

        assert.are.equal("default", config.library_font.font_face)
        assert.are.equal(20, config.library_font.font_size)
        assert.is_true(config._meta.library_font_hyperreadable_default_migrated)
    end)

    it("resets the bundled Library font after switching to an unsupported locale", function()
        reload_manager("vi_VN")
        settings_file.data = {
            _meta = { library_font_hyperreadable_default_migrated = true },
            library_font = {
                font_face = (require("common/core/plugin_root") or "")
                    .. "/fonts/hyperreadable/Hyperreadable-Regular.ttf",
                font_size = 20,
            },
        }

        local config = Manager.load()

        assert.are.equal("default", config.library_font.font_face)
        assert.are.equal(20, config.library_font.font_size)
    end)

    it("migrates previously shown Quickstart guides as completed", function()
        settings_file.data = {
            _meta = { quickstart_shown_for_version = "2.5.0" },
        }

        local config = Manager.load()

        assert.is_true(config._meta.quickstart_completed)
    end)

    it("moves global search and page-browser layout into their Zen settings", function()
        settings_file.data = {
            reader_page_browser = { layout = "single" },
        }
        ZenSpec.stub(_G, { G_reader_settings = ZenSpec.memorySettings({
            substring_search = false,
            zen_page_browser_layout = "grid",
        }) })

        local config = Manager.load()

        assert.is_false(config.search.substring)
        assert.is_nil(config.reader_page_browser)
        assert.are.equal("single", stores.reader.settings.page_browser_layout)
        assert.is_nil(G_reader_settings:readSetting("substring_search"))
        assert.is_nil(G_reader_settings:readSetting("zen_page_browser_layout"))
    end)

    it("moves Zen-owned globals into the dedicated config", function()
        ZenSpec.stub(_G, { G_reader_settings = ZenSpec.memorySettings({
            uniform_cover_ratio = "3:4",
            opds_default_url = "https://catalog.example",
            zen_series_display_mode = "mosaic_text",
            zen_series_reverse = true,
            zen_tags_global_collate = "access",
            zen_tags_global_reverse = true,
            zen_series_detail_collate_Saga = "title",
            zen_series_detail_reverse_Saga = true,
        }) })

        local config = Manager.load()

        assert.are.equal("3:4", config.uniform_cover_ratio)
        assert.are.equal("https://catalog.example", config.opds.default_url)
        assert.are.equal("mosaic_text", config.group_view.display_mode.series)
        assert.is_true(config.group_view.group_reverse.series)
        assert.are.equal("access", config.group_view.tags_global.collate)
        assert.is_true(config.group_view.tags_global.reverse)
        assert.are.equal("title", config.group_view.detail_collate.series.Saga)
        assert.is_true(config.group_view.detail_reverse.series.Saga)
        for _i, key in ipairs({
            "uniform_cover_ratio", "opds_default_url",
            "zen_series_display_mode", "zen_series_reverse",
            "zen_tags_global_collate", "zen_tags_global_reverse",
            "zen_series_detail_collate_Saga", "zen_series_detail_reverse_Saga",
        }) do
            assert.is_nil(G_reader_settings:readSetting(key), key)
        end
    end)

    it("preserves the carousel page-browser layout", function()
        stores.reader.settings.page_browser_layout = "carousel"

        Manager.load()

        assert.are.equal("carousel", stores.reader.settings.page_browser_layout)
    end)

    it("moves annotation tab preferences to Page Browser settings", function()
        settings_file.data = { annotation_viewer = { tabs = {
            bookmarks = true, highlights = true, annotations = false,
        } } }
        local config = Manager.load()
        assert.is_nil(config.annotation_viewer.tabs)
        assert.is_true(config.page_browser.tabs.bookmarks)
        assert.is_true(config.page_browser.tabs.highlights)
        assert.is_false(config.page_browser.tabs.annotations)
    end)

    -- Imports from older releases run while the saved stamp is below the chain's version.
    describe("one-time steps", function()
        local VERSION = require("config/migrations").VERSION

        local function legacy_globals()
            ZenSpec.stub(_G, { G_reader_settings = ZenSpec.memorySettings({
                zen_tags_global_collate = "access", uniform_cover_ratio = "3:4",
            }) })
        end

        it("run once for a config stamped 1, which every older release saved", function()
            settings_file.data = { _meta = { schema_version = 1 }, localization = { default_locale = "en" } }
            legacy_globals()
            local config = Manager.load()
            assert.equals("access", config.group_view.tags_global.collate)
            assert.is_nil(config.localization)
            assert.equals("3:4", config.uniform_cover_ratio)
            assert.is_nil(G_reader_settings:readSetting("zen_tags_global_collate"))
            assert.equals(VERSION, settings_file.data._meta.schema_version)

            -- The next start leaves legacy keys that turn up again alone.
            reload_manager()
            legacy_globals()
            Manager.load()
            assert.equals("access", G_reader_settings:readSetting("zen_tags_global_collate"))
            assert.equals("3:4", G_reader_settings:readSetting("uniform_cover_ratio"))
        end)

        it("run for a fresh install, which has no stamp", function()
            legacy_globals()
            assert.equals("3:4", Manager.load().uniform_cover_ratio)
            assert.equals(VERSION, settings_file.data._meta.schema_version)
        end)

        it("are skipped at the current stamp", function()
            settings_file.data = { _meta = { schema_version = VERSION } }
            legacy_globals()
            launcher_store = { entries = {}, book_details_order = { "pages" } }
            local config = Manager.load()
            assert.are_not.equal("3:4", config.uniform_cover_ratio)
            assert.equals("access", G_reader_settings:readSetting("zen_tags_global_collate"))
            -- Registered steps are gated too.
            assert.same({ "pages" }, launcher_store.book_details_order)
        end)

        it("are skipped at a newer version's stamp, which is kept", function()
            settings_file.data = { _meta = { schema_version = VERSION + 1 } }
            legacy_globals()
            local config = Manager.load()
            assert.equals("access", G_reader_settings:readSetting("zen_tags_global_collate"))
            assert.equals(VERSION + 1, config._meta.schema_version)
        end)

        it("run again for a config an older release rewrote after a downgrade", function()
            for _i, stamp in ipairs({ VERSION, VERSION + 1 }) do
                reload_manager()
                -- Releases before 5.0 put localization back from their defaults on every save.
                settings_file.data = { _meta = { schema_version = stamp }, localization = { default_locale = "en" } }
                legacy_globals()
                local config = Manager.load()
                assert.equals("access", config.group_view.tags_global.collate)
                assert.equals("3:4", config.uniform_cover_ratio)
                assert.is_nil(config.localization)
                -- A newer release's stamp comes down too, so its own steps see the rewrite.
                assert.equals(VERSION, settings_file.data._meta.schema_version)
            end
        end)

        it("lower a rewritten config's stamp when one throws, so the next start retries", function()
            settings_file.data = { _meta = { schema_version = VERSION }, localization = { default_locale = "en" } }
            legacy_globals()
            local read = G_reader_settings.readSetting
            G_reader_settings.readSetting = function(self, key)
                if key == "uniform_cover_ratio" then error("step broke") end
                return read(self, key)
            end
            Manager.load()
            assert.is_nil(settings_file.data.localization)
            assert.equals(1, settings_file.data._meta.schema_version)
            assert.is_true(settings_file.data._meta.migration_retry)
        end)

        it("leave the stamp where it was when one throws, and the rest still run", function()
            settings_file.data = { _meta = { schema_version = 1 } }
            legacy_globals()
            local read = G_reader_settings.readSetting
            G_reader_settings.readSetting = function(self, key)
                if key == "uniform_cover_ratio" then error("step broke") end
                return read(self, key)
            end
            local config = Manager.load()
            assert.equals("access", config.group_view.tags_global.collate)
            assert.equals(1, settings_file.data._meta.schema_version)
            -- Not the damaged-settings path: the config stays the user's.
            assert.is_nil(Manager.takeRecovery())
        end)
    end)

    -- A real config.lua in a folder of its own: missing, valid, or damaged in each way.
    describe("damaged settings file", function()
        local lfs = require("libs/libkoreader-lfs")
        local dir, path

        local function write(file, text)
            local handle = assert(io.open(file, "w"))
            handle:write(text)
            handle:close()
        end

        local function read(file)
            local handle = io.open(file, "r")
            if not handle then return nil end
            local text = handle:read("*a")
            handle:close()
            return text
        end

        local function broken_files()
            local found = {}
            for entry in lfs.dir(dir) do
                if entry:find("^config%.lua%.broken%-") then found[#found + 1] = entry end
            end
            table.sort(found)
            return found
        end

        local function assert_reset(config, original)
            local recovery = Manager.takeRecovery()
            assert.is_false(recovery.restored)
            assert.equals(original, read(recovery.kept))
            assert.matches("/config%.lua%.broken%-%d+%-%d+[%-%d]*$", recovery.kept)
            assert.is_nil(Manager.takeRecovery())
            -- An existing install: no setup screens, and no first-run step rewrites the user's settings.
            assert.equals("pre-quickstart", config._meta.quickstart_shown_for_version)
            assert.is_true(config._meta.quickstart_completed)
            for _i, step in ipairs({ "screensaver_backup_created", "footer_backup_created",
                    "sort_defaults_applied", "files_per_page_defaulted", "end_book_action_migrated" }) do
                assert.is_true(config._meta[step], step)
            end
            assert.is_true(config.features.navbar)
            -- Saved at once, so a crash before the next save cannot look like a fresh install.
            assert.matches("pre%-quickstart", written_settings)
        end

        before_each(function()
            dir = os.tmpname()
            os.remove(dir)
            assert(lfs.mkdir(dir))
            path = dir .. "/config.lua"
            package.loaded["config/preset_store"].rootDir = function() return dir end
            package.loaded.luasettings = nil -- the real one, writing through the util stub
            reload_manager()
        end)

        after_each(function()
            for entry in lfs.dir(dir) do
                if entry ~= "." and entry ~= ".." then os.remove(dir .. "/" .. entry) end
            end
            os.remove(dir)
            package.loaded.luasettings = nil
        end)

        it("treats a missing file as a fresh install", function()
            local config = Manager.load()
            assert.is_false(config._meta.quickstart_shown_for_version)
            assert.is_nil(Manager.takeRecovery())
        end)

        it("loads a valid file as it is", function()
            write(path, 'return { navbar = { default_tab = "books" }, '
                .. '_meta = { quickstart_shown_for_version = "4.0.0", quickstart_completed = true } }')
            local config = Manager.load()
            assert.equals("books", config.navbar.default_tab)
            assert.equals("4.0.0", config._meta.quickstart_shown_for_version)
            assert.is_nil(Manager.takeRecovery())
            assert.same({}, broken_files())
        end)

        for name, text in pairs({
            ["an empty file"] = "",
            ["a file of whitespace"] = "  \n",
            ["an empty table"] = "return {}",
            ["a syntax error"] = "return { navbar = ",
            ["a file returning a number"] = "return 42",
            ["a file that throws"] = 'error("damaged")',
        }) do
            it("sets aside " .. name .. " and resets without replaying setup", function()
                write(path, text)
                assert_reset(Manager.load(), text)
                assert.is_nil(lfs.attributes(path, "mode"))
            end)
        end

        it("uses the last good backup, config.lua.old, when there is one", function()
            write(path, "return { navbar = ")
            write(path .. ".old", 'return { navbar = { default_tab = "books" }, '
                .. '_meta = { quickstart_shown_for_version = "4.0.0", quickstart_completed = true } }')
            local config = Manager.load()
            assert.equals("books", config.navbar.default_tab)
            assert.equals("4.0.0", config._meta.quickstart_shown_for_version)
            local recovery = Manager.takeRecovery()
            assert.is_true(recovery.restored)
            assert.equals("return { navbar = ", read(recovery.kept))
            assert.is_truthy(read(path .. ".old"))
        end)

        it("resets when config.lua.old is damaged too", function()
            write(path, "return 42")
            write(path .. ".old", "return {")
            assert_reset(Manager.load(), "return 42")
        end)

        it("keeps the oldest damaged file, likely the user's own, and the newest", function()
            write(path .. ".broken-20260101-000000", "oldest")
            write(path .. ".broken-20260102-000000", "older")
            write(path, "return {")
            Manager.load()
            local kept = Manager.takeRecovery().kept
            assert.same({ "config.lua.broken-20260101-000000", kept:match("[^/]+$") }, broken_files())
        end)

        it("sees through the brand migration's parse, which took .old without a word", function()
            write(path, "return { navbar = ")
            write(path .. ".old", 'return { navbar = { default_tab = "books" } }')
            assert.equals("books", require("common/core/brand_migration").readConfigData(path).navbar.default_tab)
            assert.equals("books", Manager.load().navbar.default_tab)
            assert.is_true(Manager.takeRecovery().restored)
            assert.equals(1, #broken_files())
        end)

        it("copies config.lua aside before a migration rewrites it", function()
            local original = 'return { _meta = { schema_version = 1 }, navbar = { default_tab = "books" } }'
            write(path, original)
            Manager.load()
            assert.equals(original, read(path .. ".pre-migration"))
            -- Stamped and saved: the next start has nothing to migrate and copies nothing.
            write(path, written_settings:gsub("^%-%-[^\n]*\n", ""))
            os.remove(path .. ".pre-migration")
            reload_manager()
            Manager.load()
            assert.is_nil(read(path .. ".pre-migration"))
        end)

        it("keeps the copy from before the first try while a failed step is retried", function()
            local original = 'return { _meta = { schema_version = 1 }, navbar = { default_tab = "books" } }'
            write(path, original)
            for _start = 1, 2 do
                reload_manager()
                local read_setting = G_reader_settings.readSetting
                G_reader_settings.readSetting = function(self, key)
                    if key == "uniform_cover_ratio" then error("step broke") end
                    return read_setting(self, key)
                end
                Manager.load()
                write(path, written_settings:gsub("^%-%-[^\n]*\n", ""))
            end
            assert.are_not.equal(original, read(path))
            assert.equals(original, read(path .. ".pre-migration"))
        end)

        it("refreshes the copy for a restored or rewritten file at the copy's stamp", function()
            local VERSION = require("config/migrations").VERSION
            local original = 'return { _meta = { schema_version = 1 }, navbar = { default_tab = "books" } }'
            write(path, original)
            Manager.load()
            assert.equals(original, read(path .. ".pre-migration"))
            -- A backup from before the upgrade, restored over the migrated file.
            local restored = 'return { _meta = { schema_version = 1 }, navbar = { default_tab = "history" } }'
            write(path, restored)
            reload_manager()
            Manager.load()
            assert.equals(restored, read(path .. ".pre-migration"))
            -- An older release saving it again after a downgrade.
            local rewritten = ('return { _meta = { schema_version = %d }, localization = {} }'):format(VERSION)
            write(path, rewritten)
            reload_manager()
            Manager.load()
            assert.equals(rewritten, read(path .. ".pre-migration"))
        end)

        it("change nothing when the one-time steps run again over a config they migrated", function()
            local fixtures = ZenSpec.root .. "/spec/fixtures"
            write(path, (read(fixtures .. "/config-v4.5.0-alpha7.lua"):gsub("@FIXTURES@", fixtures)))
            Manager.load()
            local first = written_settings:gsub("^%-%-[^\n]*\n", "")
            local first_stores = require("common/core/utils").deepcopy(stores)
            -- As an older release saves it after a downgrade: its defaults merge localization back.
            write(path, (first:gsub("^return {", 'return { ["localization"] = { ["default_locale"] = "en" },', 1)))
            reload_manager()
            Manager.load()
            assert.same(loadstring(first)(), loadstring((written_settings:gsub("^%-%-[^\n]*\n", "")))())
            assert.same(first_stores, stores)
        end)

        it("starts on reset defaults when loading throws, keeping the file", function()
            write(path, 'return { navbar = { default_tab = "books" } }')
            local PluginScan = require("modules/interface/app_launcher/plugin_scan")
            local installed = PluginScan.installed
            PluginScan.installed = function() error("scan broke") end
            finally(function() PluginScan.installed = installed end)
            reload_manager()
            local config = Manager.load()
            assert.are_not.equal("books", config.navbar.default_tab)
            assert_reset(config, 'return { navbar = { default_tab = "books" } }')
            assert.same(config, Manager.get())
        end)

        it("keeps the user's file when every load throws, start after start", function()
            local original = 'return { navbar = { default_tab = "books" } }'
            write(path, original)
            local PluginScan = require("modules/interface/app_launcher/plugin_scan")
            local installed = PluginScan.installed
            PluginScan.installed = function() error("scan broke") end
            finally(function() PluginScan.installed = installed end)
            for _start = 1, 3 do
                reload_manager()
                Manager.load()
                -- The saved reset only reached the util stub: put it on disk as a real save would.
                write(path, written_settings:gsub("^%-%-[^\n]*\n", ""))
            end
            local kept = {}
            for _i, name in ipairs(broken_files()) do kept[#kept + 1] = read(dir .. "/" .. name) end
            assert.equals(2, #kept)
            assert.truthy(kept[1] == original or kept[2] == original)
        end)
    end)
end)
