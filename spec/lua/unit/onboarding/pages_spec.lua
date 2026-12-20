-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

describe("Quickstart pages", function()
    local original_modules
    local original_settings
    local reader_apply_result
    local color_screen, saved_configs, navbar_refreshes, home_rebuilds
    local auto_result, auto_configs, font_saves, original_defaults, zen_font
    local reopened

    local module_names = {
        "bookinfomanager",
        "modules/onboarding/pages/auto_font_sizes",
        "common/books/cover_utils",
        "common/core/paths",
        "modules/onboarding/pages/book_sample",
        "modules/onboarding/pages/font_page",
        "common/reader/font",
        "document/credocument",
        "libs/libkoreader-lfs",
        "common/ui/fonts/library_font",
        "modules/interface/reader_controls/menus",
        "modules/settings/sections/interface_settings",
        "ui/widget/textboxwidget",
        "ui/widget/textwidget",
        "ui/widget/verticalgroup",
        "ui/widget/verticalspan",
        "common/core/plugin_root",
        "modules/onboarding/pages",
        "common/reader/defaults",
        "common/core/shared_state",
        "common/ui/accent",
        "common/core/zen_logger",
        "config/manager",
        "config/preset_store",
        "config/screensaver_presets",
        "device",
        "gettext",
        "modules/settings/apply",
        "ui/uimanager",
    }

    before_each(function()
        original_modules = {}
        for _i, name in ipairs(module_names) do
            original_modules[name] = package.loaded[name]
        end
        original_settings = G_reader_settings
        color_screen = false
        saved_configs, navbar_refreshes, home_rebuilds = {}, 0, 0

        ZenSpec.replace("bookinfomanager", {})
        ZenSpec.replace("common/books/cover_utils", {})
        ZenSpec.replace("common/core/paths", {
            getHomeDir = function() return "/books" end,
            getConfiguredHomeDir = function()
                return G_reader_settings:readSetting("home_dir")
            end,
        })
        ZenSpec.replace("common/core/plugin_root", "/plugins/zenos.koplugin")
        reader_apply_result = nil
        reopened = 0
        zen_font = "Readerly R"
        ZenSpec.replace("common/reader/defaults", {
            apply = function() return reader_apply_result end,
            font = function() return zen_font, 23 end,
            reopenActiveReader = function() reopened = reopened + 1 end,
        })
        ZenSpec.fake("common/core/zen_logger")
        ZenSpec.replace("config/manager", {
            save = function(config) saved_configs[#saved_configs + 1] = config end,
        })
        ZenSpec.replace("config/preset_store", {})
        ZenSpec.replace("config/screensaver_presets", {
            get = function() return {} end,
        })
        ZenSpec.fake("device", {
            screen = { isColorScreen = function() return color_screen end },
        })
        ZenSpec.unload("common/ui/accent")
        ZenSpec.replace("common/core/shared_state", {
            get = function()
                return { rebuildActive = function() home_rebuilds = home_rebuilds + 1 end }
            end,
        })
        ZenSpec.fake("ui/uimanager")
        ZenSpec.fake("gettext")
        ZenSpec.replace("modules/settings/apply", {
            apply_feature_toggle = function() end,
            refresh_navbar_on_menu_close = function() navbar_refreshes = navbar_refreshes + 1 end,
            defer_until_settings_close = function(_key, callback) callback() end,
        })
        auto_result, auto_configs, font_saves = true, {}, {}
        ZenSpec.replace("modules/onboarding/pages/auto_font_sizes", {
            apply = function(config)
                auto_configs[#auto_configs + 1] = config
                return auto_result
            end,
        })
        ZenSpec.replace("modules/settings/sections/interface_settings", {
            saveLibraryFont = function(config, plugin) font_saves[#font_saves + 1] = { config, plugin } end,
        })
        ZenSpec.replace("modules/onboarding/pages/font_page", { new = function(_self, opts) return opts end })
        ZenSpec.replace("modules/onboarding/pages/book_sample", { get = function() return "Sample prose" end })
        ZenSpec.replace("common/reader/font", {
            resolve = function(name) return { name = name } end,
            getFace = function(info, size) return { orig_font = info.name, size = size } end,
        })
        ZenSpec.replace("document/credocument", {
            default_font = "Noto Serif",
            engineInit = function() return { getFontFaces = function() return { "Bitter", "Noto Serif" } end } end,
        })
        ZenSpec.unload("modules/onboarding/pages")
        _G.G_reader_settings = ZenSpec.memorySettings()
        original_defaults = rawget(_G, "G_defaults")
        _G.G_defaults = { readSetting = function() return 22 end }
    end)

    after_each(function()
        for _i, name in ipairs(module_names) do
            package.loaded[name] = original_modules[name]
        end
        _G.G_reader_settings = original_settings
        _G.G_defaults = original_defaults
    end)

    local function install_page(title, completed, pending)
        local config = {
            _meta = {
                quickstart_completed = completed,
                reader_defaults_apply_on_next_open = pending == true,
            },
            features = {},
            navbar = { show_tabs = {} },
        }
        local pages = require("modules/onboarding/pages").build_install_pages({
            config = config,
            plugin = {},
        })
        for _i, page in ipairs(pages) do
            if page.title == title then return page, config end
        end
    end

    local function reader_page(completed, pending)
        return install_page("Reader", completed, pending)
    end

    local function reader_choices(completed)
        return reader_page(completed).choices
    end

    local function install_pages()
        return require("modules/onboarding/pages").build_install_pages({
            config = {
                _meta = { quickstart_completed = false },
                features = {},
                navbar = { show_tabs = {} },
            },
            plugin = {},
        })
    end

    it("selects Zen Reader defaults before setup has been completed", function()
        local choices = reader_choices(false)

        assert.is_false(choices[1].checked)
        assert.is_true(choices[2].checked)
    end)

    it("keeps existing Reader settings when a completed setup is rerun", function()
        local choices = reader_choices(true)

        assert.is_true(choices[1].checked)
        assert.is_false(choices[2].checked)
    end)

    it("selects the book cover sleep screen before setup has been completed", function()
        local choices = install_page("Sleep Screen", false).choices

        assert.is_false(choices[1].checked)
        assert.is_true(choices[2].checked)
    end)

    it("keeps existing sleep screen settings when a completed setup is rerun", function()
        local choices = install_page("Sleep Screen", true).choices

        assert.is_true(choices[1].checked)
        assert.is_false(choices[2].checked)
    end)

    it("applies Zen Reader defaults to the next book when no reader is active", function()
        reader_apply_result = false
        local page, config = reader_page(false)

        page.on_apply({ zen = true })

        assert.is_true(config._meta.reader_defaults_apply_on_next_open)
    end)

    it("does not defer Zen Reader defaults after applying them to an active book", function()
        reader_apply_result = true
        local page, config = reader_page(true, true)

        page.on_apply({ zen = true })

        assert.is_false(config._meta.reader_defaults_apply_on_next_open)
    end)

    it("reopens the book behind the guide once it closes only when its defaults were deferred", function()
        reader_apply_result = false
        local page = reader_page(true)
        page.on_apply({ zen = true })
        page.after_close()
        assert.are.equal(1, reopened)

        reader_apply_result = true
        page.on_apply({ zen = true })
        page.after_close()
        page.on_apply({ keep = true })
        page.after_close()
        assert.are.equal(1, reopened)
    end)

    it("cancels a deferred application when existing Reader settings are kept", function()
        local page, config = reader_page(true, true)

        page.on_apply({ keep = true })

        assert.is_false(config._meta.reader_defaults_apply_on_next_open)
    end)

    it("still offers Home Folder setup when only the device fallback exists", function()
        local found = false
        for _i, page in ipairs(install_pages()) do
            if page.title == "Home Folder" then found = true end
        end

        assert.is_true(found)
    end)

    it("adds the accent page after Library View only on color screens", function()
        assert.is_nil(install_page("Accent color", false))
        color_screen = true

        local pages = install_pages()
        assert.are.equal("Library View", pages[2].title)
        assert.are.equal("Accent color", pages[3].title)
    end)

    it("asks about scaling before the interface font size and the reading font after Reader", function()
        local titles = {}
        for i, page in ipairs(install_pages()) do titles[page.title] = i end

        assert.are.equal(3, titles["Scaling"])
        assert.are.equal(4, titles["Interface Font Size"])
        assert.are.equal(titles["Reader"] + 1, titles["Reading Font"])
    end)

    it("skips the reading font page without the book engine", function()
        package.loaded["document/credocument"] = nil
        package.preload["document/credocument"] = function() error("no engine") end
        local page = install_page("Reading Font", false)
        package.preload["document/credocument"] = nil

        assert.is_nil(page)
    end)

    it("offers automatic scaling first and keeps font sizes when setup is rerun", function()
        local choices = install_page("Scaling", false).choices
        assert.are.same({ "auto", true }, { choices[1].id, choices[1].checked })
        assert.is_false(choices[2].checked)

        choices = install_page("Scaling", true).choices
        assert.is_false(choices[1].checked)
        assert.are.same({ "keep", true }, { choices[2].id, choices[2].checked })
    end)

    it("resets font sizes and refreshes the interface only when automatic scaling changes them", function()
        local page, config = install_page("Scaling", true)
        page.on_apply({ keep = true })
        assert.are.equal(0, #auto_configs)

        auto_result = false
        page.on_apply({ auto = true })
        assert.are.same({ config }, auto_configs)
        assert.are.equal(0, #font_saves)
        assert.are.equal(0, navbar_refreshes)

        auto_result = true
        page.on_apply({ auto = true })
        assert.are.equal(config, font_saves[1][1])
        assert.are.equal(1, navbar_refreshes)
    end)

    it("previews and saves the interface font size", function()
        local faces = {}
        package.loaded["device"].screen.scaleBySize = function(_self, value) return value end
        ZenSpec.replace("common/ui/fonts/library_font", {
            getFace = function(size) faces[#faces + 1] = size; return size end,
        })
        local Widget = { new = function(_self, values) return values end }
        local Group = { new = function(_self, values)
            values.getSize = function() return { h = 60 } end
            values.free = function() end
            return values
        end }
        ZenSpec.replace("ui/widget/textwidget", Widget)
        ZenSpec.replace("ui/widget/verticalspan", Widget)
        ZenSpec.replace("ui/widget/verticalgroup", Group)
        local page, config = install_page("Interface Font Size", false)
        config.library_font = { font_face = "default", font_size = 21 }

        local opts = page.embed({ pad = 10 })
        assert.are.same({ value = 21, default = 18, min = 10, max = 40, step = 1 }, opts.size)
        assert.is_nil(opts.family)
        local rows = opts.preview(18, nil, 300, 200)
        assert.are.equal(1, #rows)
        assert.are.equal("Book Title", rows[1][1].text)
        assert.are.equal(300, rows[1][1].max_width)
        assert.are.same({ 16.5, 13.5 }, faces)

        opts.on_apply(26)
        assert.are.equal(26, config.library_font.font_size)
        assert.are.equal(config, font_saves[1][1])
    end)

    it("saves a changed reading font as the default for every book", function()
        local saved, menu = {}, nil
        local save = G_reader_settings.saveSetting
        G_reader_settings.saveSetting = function(self, key, value)
            saved[#saved + 1] = key
            return save(self, key, value)
        end
        ZenSpec.replace("modules/interface/reader_controls/menus", {
            fontMenu = function(items, anchor) menu = { items = items, anchor = anchor } end,
        })
        ZenSpec.replace("ui/widget/textboxwidget", { new = function(_self, values) return values end })
        local opts = install_page("Reading Font", false).embed({ pad = 10 })

        -- Reset goes to Zen's reading font, whatever the saved one is.
        assert.are.same({ value = 22, default = 23, min = 12, max = 44, limit = 255, step = 0.5 }, opts.size)
        assert.are.same({ "Noto Serif", "Readerly R" }, { opts.family.value, opts.family.default })
        local preview = opts.preview(30, "Bitter", 400, 300)
        assert.are.equal("Sample prose", preview.text)
        assert.are.same({ orig_font = "Bitter", size = 30 }, preview.face)
        assert.are.same({ 400, 300 }, { preview.width, preview.height })

        local picked
        opts.family.choose("anchor", "Noto Serif", function(name) picked = name end)
        assert.are.equal("anchor", menu.anchor)
        assert.are.same({ "Bitter", "Noto Serif" }, { menu.items[1].text, menu.items[2].text })
        assert.is_false(menu.items[1].checked)
        assert.is_true(menu.items[2].checked)
        assert.are.same({ orig_font = "Bitter", size = 24 }, menu.items[1].face)
        menu.items[1].callback()
        assert.are.equal("Bitter", picked)

        opts.on_apply(22, "Bitter")
        assert.are.same({ "cre_font" }, saved)
        opts.on_apply(25.5, "Bitter")
        assert.are.same({ "cre_font", "copt_font_size" }, saved)
        assert.are.equal(25.5, G_reader_settings:readSetting("copt_font_size"))
        assert.are.equal("Bitter", G_reader_settings:readSetting("cre_font"))
    end)

    it("resets to the saved family where Zen's reading font does not cover the language", function()
        zen_font = nil
        G_reader_settings:saveSetting("cre_font", "Bitter")
        local opts = install_page("Reading Font", false).embed({ pad = 10 })

        assert.are.same({ "Bitter", "Bitter" }, { opts.family.value, opts.family.default })
        assert.are.equal(23, opts.size.default)
    end)

    it("starts the reading font page from the saved defaults", function()
        G_reader_settings:saveSetting("copt_font_size", 23)
        G_reader_settings:saveSetting("cre_font", "Readerly R")
        local opts = install_page("Reading Font", false).embed({ pad = 10 })

        assert.are.equal(23, opts.size.value)
        assert.are.equal("Readerly R", opts.family.value)
    end)

    it("does not add accent setup after updates on monochrome or color screens", function()
        local pages_mod = require("modules/onboarding/pages")

        assert.are.same({}, pages_mod.build_update_pages("4.2.0"))
        color_screen = true
        assert.are.same({}, pages_mod.build_update_pages("4.2.0"))
        assert.are.same({}, pages_mod.build_update_pages("4.2.1"))
    end)

    it("preserves version-specific update pages without adding accent setup", function()
        color_screen = true
        local pages_mod = require("modules/onboarding/pages")
        local feature_page = { title = "What's new" }
        pages_mod.UPDATE_PAGES["4.2.0-beta1"] = { feature_page }
        local pages = pages_mod.build_update_pages("4.2.0-beta1")

        assert.are.equal(feature_page, pages[1])
        assert.are.equal(1, #pages)
        assert.are.equal(1, #pages_mod.UPDATE_PAGES["4.2.0-beta1"])
    end)

    it("keeps the saved accent until the embedded picker applies a selection", function()
        color_screen = true
        local config = { accent_enabled = false, accent_color = "#AABBCC", accent_opacity = 65 }
        local page = require("modules/onboarding/pages").build_accent_page({ config = config })

        assert.are.equal("#AABBCC", page.color_picker.hex)
        assert.are.equal(65, page.color_picker.opacity)
        assert.is_nil(page.on_button)
        assert.is_nil(page.button_text)
        assert.are.equal("Choose an accent color for buttons, sliders, and navigation.", page.description)

        assert.is_false(config.accent_enabled)
        assert.are.equal("#AABBCC", config.accent_color)
        assert.are.equal(0, #saved_configs)
        assert.are.equal(0, navbar_refreshes)
    end)

    it("edits the regular accent during setup even when the night accent is active", function()
        color_screen = true
        package.loaded["device"].screen.night_mode = true
        local config = { accent_color = "#204080", accent_opacity = 80,
            accent_night_enabled = true, accent_night_color = "#CC8844", accent_night_opacity = 40 }
        local page = require("modules/onboarding/pages").build_accent_page({ config = config })

        assert.are.equal("#204080", page.color_picker.hex)
        assert.are.equal(80, page.color_picker.opacity)
        page.color_picker.callback("#0088FF", 75)
        assert.are.equal("#0088FF", config.accent_color)
        assert.are.equal(75, config.accent_opacity)
        assert.is_true(config.accent_night_enabled)
        assert.are.equal("#CC8844", config.accent_night_color)
        assert.are.equal(40, config.accent_night_opacity)
    end)

    it("saves and enables the chosen accent and refreshes navigation and Home", function()
        color_screen = true
        local config = { accent_enabled = false, accent_color = "#000000", accent_opacity = 100 }
        local page = require("modules/onboarding/pages").build_accent_page({ config = config })

        assert.are.equal("#3399FF", page.color_picker.hex)
        assert.are.equal(0, #saved_configs)
        page.color_picker.callback("#0088FF", 75)

        assert.is_true(config.accent_enabled)
        assert.are.equal("#0088FF", config.accent_color)
        assert.are.equal(75, config.accent_opacity)
        assert.are.equal("#0088FF", page.color_picker.hex)
        assert.are.equal(75, page.color_picker.opacity)
        assert.are.same({ config }, saved_configs)
        assert.are.equal(1, navbar_refreshes)
        assert.are.equal(1, home_rebuilds)
    end)

    it("ships Search without Favorites or Continue in the navbar tabs", function()
        local navbar = require("config/defaults").navbar

        assert.is_true(navbar.show_tabs.search)
        assert.is_false(navbar.show_tabs.favorites)
        assert.is_false(navbar.show_tabs.continue)
        assert.are.same({ "books", "authors", "series", "languages", "home", "search" }, navbar.tab_order)
    end)

    it("makes a books folder under the device storage root the home folder", function()
        local made = {}
        package.loaded["common/core/paths"].getHomeDir = function() return "/mnt/us" end
        ZenSpec.replace("libs/libkoreader-lfs", {
            attributes = function() return nil end,
            mkdir = function(path) made[#made + 1] = path; return true end,
        })

        install_page("Home Folder", false).on_apply({ books = true })

        assert.are.same({ "/mnt/us/books" }, made)
        assert.are.equal("/mnt/us/books", G_reader_settings:readSetting("home_dir"))
    end)

    it("leaves the home folder unset when the books folder cannot be made", function()
        ZenSpec.replace("libs/libkoreader-lfs", {
            attributes = function() return nil end,
            mkdir = function() return nil, "Permission denied" end,
        })

        install_page("Home Folder", false).on_apply({ books = true })

        assert.is_nil(G_reader_settings:readSetting("home_dir"))
    end)

    it("writes the guide's choices to disk and redraws the pages behind it", function()
        local saves, flushes, deferred, events = 0, 0, {}, {}
        G_reader_settings.flush = function() flushes = flushes + 1 end
        package.loaded["modules/settings/apply"].defer_until_settings_close =
            function(key, callback) deferred[key] = callback end
        package.loaded["ui/uimanager"].broadcastEvent = function(_self, event) events[#events + 1] = event.handler end
        local plugin = { config = {}, saveConfig = function() saves = saves + 1 end }

        require("modules/onboarding/pages").finish(plugin)

        assert.are.same({ quickstart_completed = true, quickstart_menu_tour_pending = true,
            quickstart_reader_tour_pending = true }, plugin.config._meta)
        assert.are.same({ 1, 1, 1 }, { saves, flushes, navbar_refreshes })
        deferred.quickstart_clock()
        assert.are.same({ "onTimeFormatChanged" }, events)
    end)

    it("keeps the navbar tab order in step with the chosen tabs", function()
        local page, config = install_page("Navbar Tabs", false)
        config.navbar.tab_order = { "books", "authors", "home", "continue", "search" }

        page.on_apply({ home = true, search = true, history = true, stats = true })

        assert.are.same({ "books", "home", "search", "history", "stats" }, config.navbar.tab_order)
        assert.is_true(config.navbar.show_tabs.history)
        assert.is_false(config.navbar.show_tabs.authors)
        assert.is_false(config.navbar.show_tabs.continue)
    end)
end)
