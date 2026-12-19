local State = require("common/core/state")
local function appearance(section) return section.sub_item_table[6].sub_item_table end

describe("Interface settings", function()
    local saved_modules
    local saved_reinject_navbars

    local dependencies = {
        "device",
        "common/ui/color_wheel_widget",
        "common/device/color_style",
        "gettext",
        "ui/uimanager",
        "datastorage",
        "common/core/paths",
        "common/ui/fonts/library_font_path",
        "common/core/shared_state",
        "common/ui/icons/inline_icon_map",
        "common/ui/icon_menu_item",
        "modules/settings/sections/status_bar_settings",
        "modules/settings/sections/menu_settings",
        "modules/settings/sections/app_launcher_settings",
        "modules/settings/sections/navbar_settings",
        "modules/settings/apply",
        "modules/settings/utils",
        "apps/filemanager/filemanager",
        "fontlist",
        "ui/font",
        "ffi/util",
        "ui/widget/confirmbox",
        "ui/widget/fontchooser",
        "ui/widget/infomessage",
        "ui/widget/pathchooser",
        "ui/widget/spinwidget",
        "common/ui/background",
        "common/books/book_status",
        "common/books/tbr_index",
    }

    before_each(function()
        saved_reinject_navbars = State.reinject_navbars
        saved_modules = {}
        for _i, name in ipairs(dependencies) do
            saved_modules[name] = package.loaded[name] or false
        end
        ZenSpec.fake("gettext")
        ZenSpec.fake("device", { screen = { isColorScreen = function() return false end } })
        ZenSpec.replace("common/device/color_style", { isSupported = function() return false end })
        ZenSpec.replace("ui/uimanager", {})
        ZenSpec.replace("datastorage", {
            getFullDataDir = function() return "/koreader" end,
        })
        ZenSpec.replace("common/core/paths", {})
        ZenSpec.replace("common/core/shared_state", {})
        ZenSpec.replace("common/ui/icons/inline_icon_map", {})
        ZenSpec.replace("common/ui/icon_menu_item", {
            decorate = function(item) return item end,
        })
        ZenSpec.replace("modules/settings/sections/status_bar_settings", {
            build = function() return {} end,
        })
        ZenSpec.replace("modules/settings/apply", {})
        ZenSpec.replace("modules/settings/utils", {
            buildColorSubMenu = function() return {} end,
            newImagePathChooser = function(options)
                options._image_layout = true
                return options
            end,
        })
        for _i, section in ipairs({ "menu_settings", "app_launcher_settings", "navbar_settings" }) do
            ZenSpec.replace("modules/settings/sections/" .. section, { build = function() return { sub_item_table = {} } end })
        end
        for _i, part in ipairs({ { "custom_icons", "Custom icons" }, { "zen_search", "Zen Search" },
                { "zen_keyboard", "Zen Keyboard" }, { "lockdown", "Lockdown mode" } }) do
            ZenSpec.replace("modules/settings/sections/interface_settings/" .. part[1], function() return { text = part[2] } end)
        end
        ZenSpec.unload("common/ui/fonts/library_font_path")
        ZenSpec.unload("modules/settings/sections/interface_settings")
    end)

    after_each(function()
        State.reinject_navbars = saved_reinject_navbars
        ZenSpec.unload("modules/settings/sections/interface_settings")
        for _i, name in ipairs(dependencies) do
            package.loaded[name] = saved_modules[name] or nil
        end
    end)

    it("builds Interface in menu order and leaves the Controls rows alone", function()
        local controls = { { text = "Buttons" } }
        package.loaded["modules/settings/sections/menu_settings"].build = function()
            return { sub_item_table = controls }
        end
        package.loaded["modules/settings/sections/status_bar_settings"].build = function()
            return { text = "Status bar" }
        end
        local section = require("modules/settings/sections/interface_settings").build({
            config = { features = {} }, plugin = {}, save_and_apply = function() end,
        })
        local labels = {}
        for _i, item in ipairs(section.sub_item_table) do labels[#labels + 1] = item.text end
        assert.are.same({ "Controls", "Launcher", "Navbar", "Status bar", "Gestures", "Appearance", "Zen Search",
            "Zen Keyboard", "Zen mode", "Lockdown mode" }, labels)
        labels = {}
        for _i, item in ipairs(appearance(section)) do labels[#labels + 1] = item.text end
        assert.are.same({ "Accent color", "Font", "Wallpaper", "Custom icons", "Blur menu background" }, labels)
        assert.are.equal(controls, section.sub_item_table[1].sub_item_table)
        assert.are.same({ { text = "Buttons" } }, controls)
    end)

    it("offers Vivid colors after Accent color only where the screen supports it", function()
        local saves, vivid = 0, true
        local color_style = package.loaded["common/device/color_style"]
        local build = require("modules/settings/sections/interface_settings").build
        local ctx = { config = { features = {} }, plugin = { saveConfig = function() saves = saves + 1 end },
            save_and_apply = function() end }
        for _i, item in ipairs(appearance(build(ctx))) do
            assert.are_not.equal("Vivid colors", item.text)
        end
        color_style.isSupported = function() return true end
        color_style.isVivid = function() return vivid end
        color_style.setVivid = function(_config, on) vivid = on; return true end
        local toggle = appearance(build(ctx))[2]
        assert.are.equal("Vivid colors", toggle.text)
        assert.is_true(toggle.checked_func())
        toggle.callback()
        assert.is_false(toggle.checked_func())
        assert.are.equal(1, saves)
        -- A switch the screen refused is not saved.
        color_style.setVivid = function() return false end
        toggle.callback()
        assert.is_false(toggle.checked_func())
        assert.are.equal(1, saves)
    end)

    it("toggles menu background blur", function()
        local saves = 0
        local config = { features = {}, quick_settings = {} }
        local section = require("modules/settings/sections/interface_settings").build({
            config = config,
            plugin = {},
            save_and_apply = function(feature)
                assert.are.equal("quick_settings", feature)
                saves = saves + 1
            end,
        })
        local hatching = appearance(section)[5]
        assert.are.equal("Blur menu background", hatching.text)
        assert.is_false(hatching.checked_func())
        hatching.callback()
        assert.is_true(hatching.checked_func())
        assert.is_true(config.quick_settings.background_hatching)
        assert.are.equal(1, saves)
    end)

    it("picks each top swipe half's tab and toggles the back swipe", function()
        local saves, updates = 0, 0
        local config = { features = {}, gestures = {
            top_swipe_left = "quicksettings", top_swipe_right = "app_launcher", back_swipe = true,
        } }
        local section = require("modules/settings/sections/interface_settings").build({
            config = config, plugin = { saveConfig = function() saves = saves + 1 end },
        })
        local gestures = section.sub_item_table[5]
        local split, left, right, back = unpack(gestures.sub_item_table)
        local menu = { updateItems = function() updates = updates + 1 end }
        assert.is_false(split.checked_func())
        assert.is_false(left.enabled_func())
        split.callback(menu)
        assert.is_true(config.gestures.top_swipe_split)
        assert.is_true(left.enabled_func() and right.enabled_func())
        assert.are.equal("Swipe down on left half: Controls", left.text_func())
        assert.are.equal("Swipe down on right half: Launcher", right.text_func())
        assert.is_true(left.sub_item_table[1].checked_func())
        left.sub_item_table[2].callback(menu)
        assert.are.equal("app_launcher", config.gestures.top_swipe_left)
        assert.are.equal("Swipe down on left half: Launcher", left.text_func())
        assert.is_true(left.sub_item_table[2].checked_func())
        assert.is_false(left.sub_item_table[1].checked_func())
        assert.is_true(back.checked_func())
        back.callback(menu)
        assert.is_false(config.gestures.back_swipe)
        assert.is_false(back.checked_func())
        back.callback(menu)
        assert.is_true(config.gestures.back_swipe)
        assert.are.equal(4, saves)
        assert.are.equal(4, updates)
    end)

    it("toggles Zen mode through the shared action and disables the control during lockdown", function()
        local toggles = 0
        local config = { features = { zen_mode = true } }
        local section = require("modules/settings/sections/interface_settings").build({
            config = config,
            plugin = { onToggleZenMode = function()
                toggles = toggles + 1
                config.features.zen_mode = not config.features.zen_mode
            end },
        })
        local toggle = section.sub_item_table[#section.sub_item_table - 1]
        assert.are.equal("Zen mode", toggle.text)
        assert.are.equal("quick_zen", toggle.icon_name)
        assert.is_true(toggle.enabled_func())
        assert.is_true(toggle.checked_func())
        toggle.callback()
        assert.is_false(toggle.checked_func())
        toggle.callback()
        assert.is_true(toggle.checked_func())
        assert.are.equal(2, toggles)
        config.features.lockdown_mode = true
        assert.is_false(toggle.enabled_func())
    end)

    it("saves and resets the accent through the color wheel and defers surface refresh", function()
        package.loaded["device"].screen.isColorScreen = function() return true end
        local picker, deferred, saves, updates
        saves, updates = 0, 0
        package.loaded["ui/uimanager"].show = function(_self, widget) picker = widget end
        package.loaded["modules/settings/apply"].defer_until_settings_close =
            function(key, callback) deferred = { key = key, callback = callback } end
        ZenSpec.replace("common/ui/color_wheel_widget", { new = function(_self, options) return options end })
        local config = { features = {}, accent_color = "#204080" }
        local section = require("modules/settings/sections/interface_settings").build({
            config = config,
            plugin = { saveConfig = function() saves = saves + 1 end },
            save_and_apply = function() end,
        })
        local accent = appearance(section)[1]
        local menu = { updateItems = function() updates = updates + 1 end }
        assert.is_true(accent.show_func())
        assert.is_true(accent.enabled_func())
        assert.are.equal("Accent color: #204080", accent.sub_item_table[1].text_func())
        accent.sub_item_table[1].callback(menu)
        assert.are.equal("#204080", picker.hex)
        assert.are.equal(100, picker.opacity)
        picker.callback("#336699", 37)
        assert.are.equal("#336699", config.accent_color)
        assert.are.equal(37, config.accent_opacity)
        assert.are.equal("background_surfaces", deferred.key)
        assert.are.equal(1, saves)
        assert.are.equal(1, updates)
        accent.sub_item_table[1].callback(menu)
        assert.are.equal(37, picker.opacity)
        accent.sub_item_table[2].callback(menu)
        assert.are.equal("#000000", config.accent_color)
        assert.are.equal(100, config.accent_opacity)
        assert.are.equal(2, saves)
        accent.sub_item_table[1].callback(menu)
        assert.are.equal("#3399FF", picker.hex)
        assert.are.equal(100, picker.opacity)
        assert.are.equal("#000000", config.accent_color)
        assert.are.equal(2, saves)
        picker.callback("#204080", 0)
        accent.sub_item_table[1].callback(menu)
        assert.are.equal(0, config.accent_opacity)
        assert.are.equal(0, picker.opacity)
        assert.are.equal(3, saves)
    end)

    it("hides accent settings and disables editing on monochrome screens", function()
        local config = { features = {}, accent_color = "#336699" }
        package.loaded["ui/uimanager"].show = function() error("monochrome must not open the color wheel") end
        local section = require("modules/settings/sections/interface_settings").build({
            config = config,
            plugin = { saveConfig = function() error("monochrome must not change the accent") end },
            save_and_apply = function() end,
        })
        local accent = appearance(section)[1]
        assert.is_false(accent.show_func())
        assert.is_false(accent.enabled_func())
        accent.checkmark_callback()
        for _i, item in ipairs(accent.sub_item_table) do
            assert.is_false(item.enabled_func())
            item.callback()
            if item.checkmark_callback then item.checkmark_callback() end
        end
        assert.are.equal("#336699", config.accent_color)
        assert.is_nil(config.accent_night_enabled)
    end)

    it("toggles the accent on its root row while preserving color settings", function()
        package.loaded["device"].screen.isColorScreen = function() return true end
        local saves, updates, deferred = 0, 0
        package.loaded["modules/settings/apply"].defer_until_settings_close =
            function(key) deferred = key end
        local config = { features = {}, accent_color = "#336699", accent_opacity = 37 }
        local section = require("modules/settings/sections/interface_settings").build({
            config = config, plugin = { saveConfig = function() saves = saves + 1 end },
            save_and_apply = function() end,
        })
        local accent = appearance(section)[1]
        local menu = { updateItems = function() updates = updates + 1 end }
        assert.is_true(accent.checked_func())
        assert.are.equal(3, #accent.sub_item_table)
        accent.checkmark_callback(menu)
        assert.is_false(accent.checked_func())
        assert.is_false(config.accent_enabled)
        assert.are.equal("#336699", config.accent_color)
        assert.are.equal(37, config.accent_opacity)
        assert.are.equal("background_surfaces", deferred)
        accent.checkmark_callback(menu)
        assert.is_true(accent.checked_func())
        assert.are.equal(2, saves)
        assert.are.equal(2, updates)
    end)

    it("edits and toggles the night accent independently of the regular accent", function()
        local screen = package.loaded["device"].screen
        screen.isColorScreen = function() return true end
        screen.night_mode = true
        local picker, deferred
        local saves, updates = 0, 0
        package.loaded["ui/uimanager"].show = function(_self, widget) picker = widget end
        package.loaded["modules/settings/apply"].defer_until_settings_close =
            function(key) deferred = key end
        ZenSpec.replace("common/ui/color_wheel_widget", { new = function(_self, options) return options end })
        local config = { features = {}, accent_color = "#204080", accent_opacity = 80,
            accent_night_color = "#CC8844", accent_night_opacity = 40 }
        local section = require("modules/settings/sections/interface_settings").build({
            config = config, plugin = { saveConfig = function() saves = saves + 1 end },
        })
        local accent = appearance(section)[1]
        local night = accent.sub_item_table[3]
        local menu = { updateItems = function() updates = updates + 1 end }
        assert.are.equal("Night mode accent: #CC8844", night.text_func())
        assert.is_false(night.checked_func())
        night.callback(menu)
        assert.are.equal("Night mode accent", picker.title_text)
        assert.are.equal("#CC8844", picker.hex)
        assert.are.equal(40, picker.opacity)
        picker.callback("#AA6633", 25)
        assert.is_true(night.checked_func())
        assert.are.equal("#AA6633", config.accent_night_color)
        assert.are.equal(25, config.accent_night_opacity)
        assert.are.equal("#204080", config.accent_color)
        assert.are.equal(80, config.accent_opacity)
        assert.are.equal("background_surfaces", deferred)
        accent.sub_item_table[1].callback(menu)
        assert.are.equal("#204080", picker.hex)
        assert.are.equal(80, picker.opacity)
        night.checkmark_callback(menu)
        assert.is_false(night.checked_func())
        night.callback(menu)
        assert.are.equal("#AA6633", picker.hex)
        assert.are.equal(25, picker.opacity)
        night.checkmark_callback(menu)
        assert.is_true(night.checked_func())
        assert.are.equal(3, saves)
        assert.are.equal(3, updates)
        accent.sub_item_table[2].callback(menu)
        assert.are.equal("#000000", config.accent_color)
        assert.are.equal("#AA6633", config.accent_night_color)
        assert.are.equal(25, config.accent_night_opacity)
    end)

    it("resets the Library font to bundled Hyperreadable", function()
        local confirmation
        local saves = 0
        package.loaded["ui/uimanager"].show = function(_self, widget)
            confirmation = widget
        end
        package.loaded["ui/uimanager"].scheduleIn = function() end
        package.loaded["modules/settings/apply"].reinit_filemanager = function() end
        package.loaded["modules/settings/apply"].prompt_restart = function() end
        ZenSpec.replace("ui/widget/confirmbox", {
            new = function(_self, options) return options end,
        })
        ZenSpec.replace("apps/filemanager/filemanager", {})

        local config = {
            browser_hide_up_folder = {},
            features = {},
            library_font = { font_face = "/fonts/Custom-Regular.ttf", font_size = 24 },
        }
        local items = require("modules/settings/sections/interface_settings").build({
            config = config,
            plugin = { saveConfig = function() saves = saves + 1 end },
            save_and_apply = function() end,
        }).sub_item_table[6].sub_item_table -- Appearance

        local function find_item(item_table, text)
            for _i, item in ipairs(item_table) do
                if item.text == text then return item end
                if type(item.sub_item_table) == "table" then
                    local found = find_item(item.sub_item_table, text)
                    if found then return found end
                end
            end
        end

        find_item(items, "Reset font").callback()
        confirmation.ok_callback()

        assert.are.equal(require("config/defaults").library_font.font_face, config.library_font.font_face)
        assert.are.equal(18, config.library_font.font_size)
        assert.are.equal(1, saves)
    end)

    it("lists Library fonts inside settings and stores portable paths", function()
        local name_path
        local saves = 0
        local plugin_root = assert(require("common/core/plugin_root"))
        local font_path = "fonts/hyperreadable/Hyperreadable-Regular.ttf"
        local resolved_font_path = plugin_root .. "/" .. font_path
        local selected = plugin_root .. "/fonts/hyperreadable/Hyperreadable-Bold.ttf"
        local stock_font_path = "./fonts/noto/NotoSans-Regular.ttf"
        local external_path = "/mnt/fonts/External-Regular.ttf"
        package.loaded["ui/uimanager"].scheduleIn = function() end
        package.loaded["modules/settings/apply"].reinit_filemanager = function() end
        package.loaded["modules/settings/apply"].prompt_restart = function() end
        ZenSpec.replace("ui/widget/fontchooser", {
            getFontNameText = function(path)
                name_path = path
                return path:match("([^/]+)$")
            end,
            isFontRegistered = function(path)
                return path == resolved_font_path or path == stock_font_path
                    or path == selected or path == external_path
            end,
        })
        ZenSpec.replace("ui/font", {
            fontmap = { cfont = "NotoSans-Regular.ttf" },
        })
        ZenSpec.replace("ffi/util", {
            strcoll = function(a, b) return a < b end,
        })
        ZenSpec.replace("fontlist", {
            fontinfo = {
                [resolved_font_path] = {},
                [selected] = {},
                [stock_font_path] = {},
                [external_path] = {},
            },
        })
        ZenSpec.replace("apps/filemanager/filemanager", {})

        local config = {
            browser_hide_up_folder = {},
            features = {},
            library_font = { font_face = font_path, font_size = 24 },
        }
        local items = require("modules/settings/sections/interface_settings").build({
            config = config,
            plugin = { saveConfig = function() saves = saves + 1 end },
            save_and_apply = function() end,
        }).sub_item_table[6].sub_item_table -- Appearance

        local font_item
        for _i, item in ipairs(items) do
            if type(item.sub_item_table) == "table" then
                for _j, sub_item in ipairs(item.sub_item_table) do
                    if sub_item.text == "Reset font" then
                        for _k, sibling in ipairs(item.sub_item_table) do
                            if sibling.hold_callback then font_item = sibling end
                        end
                        break
                    end
                end
            end
        end
        assert.is_not_nil(font_item)
        assert.are.equal("Font: Hyperreadable-Regular.ttf", font_item.text_func())
        assert.are.equal(resolved_font_path, name_path)

        local menu_updates = 0
        local touchmenu = { updateItems = function() menu_updates = menu_updates + 1 end }
        local font_choices = font_item.sub_item_table_func(touchmenu)
        assert.are.equal(resolved_font_path, font_choices.open_on_menu_item_id_func())
        local function choice(file)
            for _i, item in ipairs(font_choices) do
                if item.menu_item_id == file then return item end
            end
        end
        assert.is_true(choice(resolved_font_path).checked_func())

        choice(selected).callback()
        assert.are.equal("fonts/hyperreadable/Hyperreadable-Bold.ttf",
            config.library_font.font_face)
        assert.are.equal(1, saves)
        assert.is_true(choice(selected).checked_func())

        choice(external_path).callback()
        assert.are.equal(external_path, config.library_font.font_face)
        assert.are.equal(2, saves)

        config.library_font.font_face = "cfont"
        font_choices = font_item.sub_item_table_func(touchmenu)
        assert.are.equal(stock_font_path, font_choices.open_on_menu_item_id_func())
        assert.is_true(choice(stock_font_path).checked_func())
        assert.are.equal("cfont", config.library_font.font_face)
        assert.are.equal(2, saves)

        config.library_font.font_face = "/missing/Unavailable-Regular.ttf"
        font_choices = font_item.sub_item_table_func(touchmenu)
        assert.are.equal(resolved_font_path, font_choices.open_on_menu_item_id_func())
        assert.are.equal(font_path, config.library_font.font_face)
        assert.are.equal(3, saves)
        assert.are.equal(3, menu_updates)
    end)

    it("shows the selected Library font path on hold without resetting it", function()
        local message
        local saves = 0
        package.loaded["ui/uimanager"].show = function(_self, widget)
            message = widget
        end
        ZenSpec.replace("ui/widget/infomessage", {
            new = function(_self, options) return options end,
        })

        local font_path = "fonts/Custom-Regular.ttf"
        local resolved_font_path = assert(require("common/core/plugin_root")) .. "/" .. font_path
        local config = {
            browser_hide_up_folder = {},
            features = {},
            library_font = { font_face = font_path, font_size = 24 },
        }
        local items = require("modules/settings/sections/interface_settings").build({
            config = config,
            plugin = { saveConfig = function() saves = saves + 1 end },
            save_and_apply = function() end,
        }).sub_item_table[6].sub_item_table -- Appearance

        local font_item
        for _i, item in ipairs(items) do
            if type(item.sub_item_table) == "table" then
                for _j, sub_item in ipairs(item.sub_item_table) do
                    if sub_item.text == "Reset font" then
                        for _k, sibling in ipairs(item.sub_item_table) do
                            if sibling.hold_callback then font_item = sibling end
                        end
                        break
                    end
                end
            end
        end
        assert.is_not_nil(font_item)
        font_item.hold_callback()

        assert.are.equal(resolved_font_path, message.text)
        assert.is_false(message.show_icon)
        assert.are.equal(font_path, config.library_font.font_face)
        assert.are.equal(0, saves)
    end)

    it("edits wallpaper opacity and inversion and refreshes the cached surfaces", function()
        local picker
        local saves = 0
        local cache_clears = 0
        local reinitializations = 0
        local scheduled = 0
        local menu_updates = 0
        local navbar_invalidations = 0
        local home_rebuilds = 0
        local navbar_reinjections = 0
        local home = {
            invalidateNavbar = function() navbar_invalidations = navbar_invalidations + 1 end,
            rebuildActive = function() home_rebuilds = home_rebuilds + 1 end,
        }
        package.loaded["common/core/shared_state"].get = function() return home end
        State.reinject_navbars = function()
            navbar_reinjections = navbar_reinjections + 1
        end
        package.loaded["modules/settings/utils"].show_value_picker =
            function(title, value, callback, min, max)
                picker = {
                    title = title,
                    value = value,
                    callback = callback,
                    min = min,
                    max = max,
                }
            end
        package.loaded["modules/settings/apply"].reinit_filemanager_on_menu_close =
            function() reinitializations = reinitializations + 1 end
        local deferred = {}
        package.loaded["modules/settings/apply"].defer_until_settings_close =
            function(key, callback)
                if not deferred[key] then scheduled = scheduled + 1 end
                deferred[key] = callback
            end
        ZenSpec.replace("common/ui/background", {
            clearCache = function() cache_clears = cache_clears + 1 end,
        })

        local config = {
            browser_hide_up_folder = {},
            features = {},
            library_background = {
                enabled = true,
                path = "/library/background.jpg",
            },
        }
        local items = require("modules/settings/sections/interface_settings").build({
            config = config,
            plugin = { saveConfig = function() saves = saves + 1 end },
            save_and_apply = function() end,
        }).sub_item_table[6].sub_item_table -- Appearance
        local background
        for _i, item in ipairs(items) do
            if item.text == "Wallpaper" then
                background = item
                break
            end
        end
        local opacity = assert(background).sub_item_table[2]
        local inversion = background.sub_item_table[3]

        assert.is_true(background.checked_func())
        assert.is_function(background.checkmark_callback)
        assert.are.equal("Invert with dark mode", inversion.text)
        assert.is_true(inversion.checked_func())
        assert.are.equal("Opacity: 100%", opacity.text_func())
        assert.is_true(opacity.enabled_func())
        opacity.callback({ updateItems = function() menu_updates = menu_updates + 1 end })
        assert.are.same({
            title = "Wallpaper - Opacity",
            value = 100,
            min = 0,
            max = 100,
            callback = picker.callback,
        }, picker)

        picker.callback(37.6)
        assert.are.equal(38, config.library_background.opacity)
        assert.are.equal(1, saves)
        assert.are.equal(1, cache_clears)
        assert.are.equal(1, reinitializations)
        assert.are.equal(1, scheduled)
        assert.are.equal(1, menu_updates)
        assert.are.equal("Opacity: 38%", opacity.text_func())

        assert.is_function(inversion.callback)
        inversion.callback()
        assert.is_false(config.library_background.invert_with_dark_mode)
        assert.is_false(inversion.checked_func())
        assert.are.equal(2, saves)
        assert.are.equal(2, cache_clears)
        assert.are.equal(2, reinitializations)

        inversion.callback()
        assert.is_true(config.library_background.invert_with_dark_mode)
        assert.is_true(inversion.checked_func())
        assert.are.equal(3, saves)
        assert.are.equal(3, cache_clears)

        background.checkmark_callback()
        assert.is_false(config.library_background.enabled)
        assert.is_false(background.checked_func())
        assert.are.equal(4, saves)
        assert.are.equal(4, cache_clears)
        assert.are.equal(4, reinitializations)
        assert.are.equal(1, scheduled)
        assert.are.equal(0, navbar_invalidations)
        assert.are.equal(0, home_rebuilds)
        assert.are.equal(0, navbar_reinjections)

        deferred.background_surfaces()

        assert.are.equal(1, navbar_invalidations)
        assert.are.equal(1, home_rebuilds)
        assert.are.equal(1, navbar_reinjections)
    end)

    it("validates the image when enabling the wallpaper parent switch", function()
        local shown
        local saves = 0
        local cache_clears = 0
        local reinitializations = 0
        local scheduled = 0
        package.loaded["ui/uimanager"].show = function(_, dialog) shown = dialog end
        package.loaded["ui/uimanager"].scheduleIn = function()
            scheduled = scheduled + 1
        end
        package.loaded["modules/settings/apply"].reinit_filemanager_on_menu_close =
            function() reinitializations = reinitializations + 1 end
        local deferred = {}
        package.loaded["modules/settings/apply"].defer_until_settings_close =
            function(key, callback)
                if not deferred[key] then scheduled = scheduled + 1 end
                deferred[key] = callback
            end
        ZenSpec.replace("ui/widget/infomessage", {
            new = function(_, spec) return spec end,
        })
        local background_module = {
            validateImage = function() return false, "missing" end,
            clearCache = function() cache_clears = cache_clears + 1 end,
        }
        ZenSpec.replace("common/ui/background", background_module)

        local config = {
            browser_hide_up_folder = {},
            features = {},
            library_background = {
                enabled = false,
                path = "/library/missing.jpg",
            },
        }
        local items = require("modules/settings/sections/interface_settings").build({
            config = config,
            plugin = { saveConfig = function() saves = saves + 1 end },
            save_and_apply = function() end,
        }).sub_item_table[6].sub_item_table -- Appearance
        local background
        for _i, item in ipairs(items) do
            if item.text == "Wallpaper" then
                background = item
                break
            end
        end

        assert.is_false(background.checked_func())
        assert.are.equal(3, #background.sub_item_table)
        background.checkmark_callback()

        assert.is_false(config.library_background.enabled)
        assert.are.equal("Background image file not found.", shown.text)
        assert.are.equal(0, saves)
        assert.are.equal(0, cache_clears)

        background_module.validateImage = function() return true end
        background.checkmark_callback()

        assert.is_true(config.library_background.enabled)
        assert.is_true(background.checked_func())
        assert.are.equal(1, saves)
        assert.are.equal(1, cache_clears)
        assert.are.equal(1, reinitializations)
        assert.are.equal(1, scheduled)
    end)

    it("uses the wallpapers directory as the wallpaper picker default and Home", function()
        local chooser
        local home_path
        package.loaded["ui/uimanager"].show = function(_, widget) chooser = widget end
        ZenSpec.replace("ui/widget/pathchooser", {
            new = function(_self, values) return values end,
        })

        local items = require("modules/settings/sections/interface_settings").build({
            config = {
                browser_hide_up_folder = {},
                features = {},
                library_background = { path = "" },
            },
            plugin = { saveConfig = function() end },
            save_and_apply = function() end,
        }).sub_item_table[6].sub_item_table -- Appearance
        local background
        for _i, item in ipairs(items) do
            if item.text == "Wallpaper" then background = item; break end
        end

        background.sub_item_table[1].callback()
        assert.are.equal("/koreader/resources/wallpapers", chooser.path)
        assert.is_true(chooser._image_layout)
        assert.is_true(chooser.goHome({
            changeToPath = function(_, path) home_path = path end,
        }))
        assert.are.equal("/koreader/resources/wallpapers", home_path)
    end)

end)
