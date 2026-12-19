local State = require("common/core/state")
describe("navbar settings", function()
    local arrange_options
    local config
    local original_quick_settings
    local navbar_refreshes
    local saved
    local shown
    local suggested_label
    local suggested_preferred
    local touch_menu
    local picker_options
    local icon_picker_options
    local input_text
    local plugin
    local tbr_order_options
    local dispatcher_update
    local dispatcher_action
    local dispatcher_text
    local choose_folder
    local choose_tag
    local kindle_available
    local original_device
    local screen_is_color

    local function find_arrange_item(id)
        for _i, item in ipairs(arrange_options.item_table) do
            if item.orig_item == id then return item end
        end
    end

    before_each(function()
        original_quick_settings = State.quick_settings
        original_device = package.loaded["device"]
        screen_is_color = false
        ZenSpec.replace("device", { screen = { isColorScreen = function() return screen_is_color end } })
        arrange_options = nil
        navbar_refreshes = 0
        saved = 0
        shown = {}
        suggested_label = nil
        suggested_preferred = nil
        picker_options = nil
        icon_picker_options = nil
        input_text = nil
        tbr_order_options = nil
        dispatcher_update = nil
        dispatcher_action = nil
        dispatcher_text = "Nothing"
        choose_folder = nil
        choose_tag = nil
        kindle_available = false
        touch_menu = {
            item_table = {},
            item_table_stack = {},
            backToSettingsRoot = function() end,
            backToUpperMenu = function(self)
                self.back_count = (self.back_count or 0) + 1
            end,
            updateItems = function(self)
                self.update_count = (self.update_count or 0) + 1
            end,
        }
        plugin = { saveConfig = function() saved = saved + 1 end }
        config = {
            navbar = {
                default_tab = "home",
                show_tabs = { books = true, home = true },
                tab_order = { "books", "home" },
                custom_tabs = {},
            },
        }

        ZenSpec.replace("gettext", function(text) return text end)
        ZenSpec.replace("ffi/util", {
            template = function(text, value)
                return text:gsub("%%1", tostring(value))
            end,
        })
        ZenSpec.replace("ui/uimanager", {
            scheduleIn = function(_self, _delay, callback) callback() end,
            show = function(_self, widget) shown[#shown + 1] = widget end,
            close = function() end,
        })
        ZenSpec.replace("ui/widget/inputdialog", {
            new = function(_self, opts)
                opts.getInputText = function() return input_text end
                return opts
            end,
        })
        ZenSpec.replace("ui/widget/confirmbox", {
            new = function(_self, opts) return opts end,
        })
        ZenSpec.replace("ui/widget/infomessage", {
            new = function(_self, opts) return opts end,
        })
        ZenSpec.replace("common/ui/color_wheel_widget", {
            new = function(_self, opts) return opts end,
        })
        ZenSpec.replace("ui/widget/pathchooser", {
            new = function(_self, opts) return opts end,
        })
        ZenSpec.replace("modules/settings/utils", {
            buildColorSubMenu = function(opts) return opts end,
            get_current_dir = function() return "/current" end,
            get_last_dir = function() return "/last" end,
        })
        ZenSpec.replace("common/core/utils", {
            stripZenPrefix = function(text)
                return text:gsub("^ZenOS%s*[:%-]%s*", "")
            end,
        })
        ZenSpec.replace("common/ui/icons/icon_utils", {
            copyDefaultCustomTabIcon = function() end,
            getIconPickerList = function() return {} end,
            getIconDisplayName = function(name)
                return name == "zen_ui" and "ZenOS" or name
            end,
            suggestIcon = function(_root, label, _fallback, _strip_zen_prefix, preferred)
                suggested_label = label
                suggested_preferred = preferred
                if preferred == "tab_folder" then return "tab_folder" end
                return preferred and "approved_zenfm" or "lightning"
            end,
        })
        ZenSpec.replace("common/core/paths", {
            getHomeDir = function() return "/home" end,
            getArchiveDir = function() end,
        })
        ZenSpec.replace("util", {
            splitFilePathName = function(path)
                return path:match("^(.*)/([^/]*)$")
            end,
        })
        ZenSpec.replace("common/ui/icons/inline_icon_map", setmetatable({}, {
            __index = function(_self, key) return key end,
        }))
        ZenSpec.replace("common/ui/icon_menu_item", {
            decorate = function(item) return item end,
        })
        ZenSpec.replace("modules/interface/app_launcher/plugin_scan", {
            scan = function() return {} end,
            exists = function() return false end,
            installed = function()
                return kindle_available and { kindle = true } or {}
            end,
        })
        ZenSpec.replace("modules/interface/app_launcher/native_menu", {
            scan = function(scope)
                assert.are.equal("filemanager", scope)
                return {
                    { id = "network", title = "Network", text = "Settings › Network" },
                }
            end,
        })
        ZenSpec.replace("common/core/dispatcher_menu", {
            addSubMenu = function(dispatcher, ...)
                return dispatcher:addSubMenu(...)
            end,
            wrap = function(_items, _caller, on_update)
                dispatcher_update = on_update
            end,
        })
        ZenSpec.replace("common/ui/library_destination", {
            folderLabel = function(path) return path:match("([^/]+)$") or path end,
            chooseFolder = function(callback) choose_folder = callback end,
            chooseTag = function(callback) choose_tag = callback end,
        })
        ZenSpec.replace("common/books/tbr_index", {
            showOrder = function(options) tbr_order_options = options end,
        })
        ZenSpec.replace("dispatcher", {
            addSubMenu = function(_self, _caller, _items, location, settings)
                if dispatcher_action then location[settings] = dispatcher_action end
            end,
            menuTextFunc = function() return dispatcher_text end,
        })
        ZenSpec.replace("modules/settings/zen_icon_picker", function(_items, current, on_select)
            icon_picker_options = { current = current, on_select = on_select }
        end)
        ZenSpec.replace("common/ui/zen_arrange_list", {
            show = function(opts) arrange_options = opts end,
        })
        ZenSpec.replace("common/ui/zen_menu_picker", function(opts)
            picker_options = opts
        end)
        ZenSpec.replace("common/core/plugin_root", "/plugin")
        ZenSpec.unload("modules/settings/sections/library_settings/navbar_settings")
    end)

    after_each(function()
        State.quick_settings = original_quick_settings
        package.loaded["device"] = original_device
    end)

    local function build_navbar()
        return require("modules/settings/sections/library_settings/navbar_settings").build({
            config = config,
            plugin = plugin,
            save_and_apply = function() end,
            settings_apply = {
                refresh_navbar_on_menu_close = function()
                    navbar_refreshes = navbar_refreshes + 1
                end,
                refresh_tbr_on_menu_close = function() end,
            },
        })
    end

    it("selects exclusive active-tab styles with their own submenus", function()
        local items = build_navbar().sub_item_table[2].sub_item_table[3].sub_item_table
        local underline, filled, outlined = items[1], items[2], items[3]
        assert.are.equal(4, #items)
        assert.are.same({ "Underline", "Filled", "Outlined" }, { underline.text, filled.text, outlined.text })
        assert.is_true(underline.radio)
        assert.is_true(filled.radio)
        assert.is_true(outlined.radio)
        assert.is_true(underline.checked_func())
        assert.is_false(filled.checked_func())
        assert.is_false(outlined.checked_func())
        local above = underline.sub_item_table[1]
        assert.are.equal("Underline above icon", above.text)
        above.callback()

        filled.checkmark_callback(touch_menu)
        assert.is_false(underline.checked_func())
        assert.is_true(filled.checked_func())
        assert.is_false(config.navbar.active_tab_underline)
        assert.is_false(above.enabled_func())
        filled.checkmark_callback(touch_menu)
        assert.is_true(filled.checked_func())

        outlined.checkmark_callback(touch_menu)
        assert.is_true(outlined.checked_func())
        assert.is_false(underline.checked_func())
        assert.is_false(filled.checked_func())
        assert.is_false(above.enabled_func())
        outlined.checkmark_callback(touch_menu)
        assert.is_true(outlined.checked_func())

        filled.checkmark_callback(touch_menu)
        assert.is_true(filled.checked_func())
        assert.is_false(outlined.checked_func())

        underline.checkmark_callback(touch_menu)
        assert.is_true(underline.checked_func())
        assert.is_false(filled.checked_func())
        assert.is_false(outlined.checked_func())
        assert.is_false(config.navbar.active_tab_filled)
        assert.is_false(config.navbar.active_tab_outlined)
        assert.is_true(above.enabled_func())
        assert.is_true(above.checked_func())
        assert.are.equal(7, saved)
        assert.are.equal(7, navbar_refreshes)
    end)

    it("keeps an always-available outline color inside Underline with a black default", function()
        config.navbar.colored = false
        local items = build_navbar().sub_item_table[2].sub_item_table[3].sub_item_table
        local underline_items = items[1].sub_item_table
        assert.are.equal(2, #underline_items)
        local outline = underline_items[2]
        assert.are.equal("Outline color: #000000", outline.text_func())
        assert.is_nil(outline.enabled_func)
        config.navbar.active_tab_color = { 10, 20, 30 }
        assert.are.equal("Outline color: #0A141E", outline.text_func())

        outline.callback(touch_menu)
        assert.are.equal("Outline color", shown[1].title_text)
        assert.is_nil(shown[1].opacity)
        assert.are.equal("#0A141E", shown[1].hex)
        shown[1].callback("#112233")
        assert.are.same({ 0x11, 0x22, 0x33 }, config.navbar.active_tab_color)
        assert.is_false(config.navbar.colored)
        assert.are.equal(1, touch_menu.update_count)
        assert.are.equal(1, saved)
    end)

    it("keeps the outlined color picker separate from filled and underline colors", function()
        config.navbar.filled_background_color = { 10, 20, 30 }
        config.navbar.filled_outline_color = { 255, 255, 255 }
        config.navbar.active_tab_color = { 40, 50, 60 }
        local items = build_navbar().sub_item_table[2].sub_item_table[3].sub_item_table[3].sub_item_table
        assert.are.equal("Outline color: #000000", items[1].text_func())
        screen_is_color = true
        assert.are.equal("Outline color: #4F6F8F", items[1].text_func())
        items[1].callback(touch_menu)
        assert.are.equal("Outline color", shown[1].title_text)
        assert.are.equal("#4F6F8F", shown[1].hex)
        assert.is_nil(shown[1].opacity)
        shown[1].callback("#123456")
        assert.are.same({ 0x12, 0x34, 0x56 }, config.navbar.outlined_color)
        assert.are.same({ 10, 20, 30 }, config.navbar.filled_background_color)
        assert.are.same({ 255, 255, 255 }, config.navbar.filled_outline_color)
        assert.are.same({ 40, 50, 60 }, config.navbar.active_tab_color)
        assert.are.equal(1, navbar_refreshes)
        assert.are.equal(1, saved)
        assert.are.equal(1, touch_menu.update_count)
        items[1].callback(touch_menu)
        assert.are.equal("#123456", shown[2].hex)
    end)

    it("saves the default-on accent toggle without changing custom colors or opacity", function()
        config.navbar.active_tab_color = { 10, 20, 30 }
        config.navbar.outlined_color = { 40, 50, 60 }
        config.navbar.filled_background_color = { 70, 80, 90 }
        config.navbar.filled_outline_color = { 255, 255, 255 }
        config.navbar.filled_background_opacity = 40
        local colors = {
            config.navbar.active_tab_color, config.navbar.outlined_color,
            config.navbar.filled_background_color, config.navbar.filled_outline_color,
        }
        local toggle = build_navbar().sub_item_table[2].sub_item_table[3].sub_item_table[4]
        assert.are.equal("Use accent color", toggle.text)
        assert.is_true(toggle.checked_func())
        toggle.callback()
        assert.is_false(config.navbar.active_tab_use_accent)
        assert.is_false(toggle.checked_func())
        assert.is_false(build_navbar().sub_item_table[2].sub_item_table[3].sub_item_table[4].checked_func())
        toggle.callback()
        assert.is_true(config.navbar.active_tab_use_accent)
        assert.is_true(toggle.checked_func())
        assert.are.same(colors, {
            config.navbar.active_tab_color, config.navbar.outlined_color,
            config.navbar.filled_background_color, config.navbar.filled_outline_color,
        })
        assert.are.equal(40, config.navbar.filled_background_opacity)
        assert.are.equal(2, saved)
        assert.are.equal(2, navbar_refreshes)
    end)

    it("shows the active-tab accent toggle only on color screens", function()
        local toggle = build_navbar().sub_item_table[2].sub_item_table[3].sub_item_table[4]
        assert.is_false(toggle.show_func())
        screen_is_color = true
        assert.is_true(toggle.show_func())
    end)

    it("edits custom colors independently of the active accent", function()
        screen_is_color = true
        config.accent_color = "#204080"
        local items = build_navbar().sub_item_table[2].sub_item_table[3].sub_item_table
        for _i, entry in ipairs({
            { items[1].sub_item_table[2], "active_tab_color", "#000000" },
            { items[2].sub_item_table[2], "filled_background_color", "#4F6F8F" },
            { items[3].sub_item_table[1], "outlined_color", "#4F6F8F" },
        }) do
            local item, key, default_hex = entry[1], entry[2], entry[3]
            assert.is_truthy(item.text_func():find(default_hex, 1, true))
            item.callback(touch_menu)
            assert.are.equal(default_hex, shown[#shown].hex)
            shown[#shown].callback("#123456", 60)
            assert.are.same({ 0x12, 0x34, 0x56 }, config.navbar[key])
            config.accent_color = "#FF0000"
            assert.is_truthy(item.text_func():find("#123456", 1, true))
            config.accent_color = "#204080"
        end
        assert.are.equal("Outline color: #FFFFFF", items[2].sub_item_table[1].text_func())
    end)

    it("opens filled color wheels with white outline and blue fill defaults", function()
        local items = build_navbar().sub_item_table[2].sub_item_table[3].sub_item_table[2].sub_item_table
        assert.are.equal("Outline color: #FFFFFF", items[1].text_func())
        assert.are.equal("Fill color: #000000", items[2].text_func())
        screen_is_color = true
        assert.are.equal("Fill color: #4F6F8F", items[2].text_func())
        items[1].callback(touch_menu)
        assert.are.equal("#FFFFFF", shown[1].hex)
        assert.is_nil(shown[1].opacity)
        shown[1].callback("#ABCDEF")
        assert.are.equal(1, navbar_refreshes)
        items[2].callback(touch_menu)
        assert.are.equal("Fill color", shown[2].title_text)
        assert.are.equal("#4F6F8F", shown[2].hex)
        assert.are.equal(60, shown[2].opacity)
        shown[2].callback("#123456", 40)
        assert.are.equal(2, navbar_refreshes)
        assert.are.same({ 0xAB, 0xCD, 0xEF }, config.navbar.filled_outline_color)
        assert.are.same({ 0x12, 0x34, 0x56 }, config.navbar.filled_background_color)
        assert.are.equal(40, config.navbar.filled_background_opacity)
        assert.are.equal(2, saved)
        assert.are.equal(2, touch_menu.update_count)
    end)

    it("reopens the fill picker with fully transparent opacity", function()
        config.navbar.filled_background_opacity = 0
        local items = build_navbar().sub_item_table[2].sub_item_table[3].sub_item_table[2].sub_item_table
        items[2].callback(touch_menu)
        assert.are.equal(0, shown[1].opacity)
        shown[1].callback("#123456", 0)
        assert.are.equal(0, config.navbar.filled_background_opacity)
        items[2].callback(touch_menu)
        assert.are.equal(0, shown[2].opacity)
    end)

    it("keeps the default when its tab is hidden", function()
        local navbar = build_navbar()
        navbar.sub_item_table[1].callback()

        find_arrange_item("home").callback(touch_menu)

        assert.is_false(config.navbar.show_tabs.home)
        assert.are.equal("home", config.navbar.default_tab)
        assert.are.equal(1, saved)
        assert.are.equal(0, #shown)
    end)

    it("lets the last enabled tab be hidden and explains the hidden navbar", function()
        build_navbar().sub_item_table[1].callback()

        find_arrange_item("home").callback(touch_menu)
        assert.are.equal(0, #shown)
        find_arrange_item("books").callback(touch_menu)

        assert.is_false(config.navbar.show_tabs.books)
        assert.are.equal(2, saved)
        assert.are.equal(1, #shown)
        assert.are.equal("Navbar hidden. Enable a tab to show it again.", shown[1].text)

        find_arrange_item("books").callback(touch_menu)
        assert.is_true(config.navbar.show_tabs.books)
        assert.are.equal(3, saved)
        assert.are.equal(1, #shown)
    end)

    it("keeps the default when its built-in tab is deleted from the navbar", function()
        local navbar = build_navbar()
        navbar.sub_item_table[1].callback()
        local home_item = find_arrange_item("home")
        local home_settings = home_item.sub_item_table_func()

        home_settings[#home_settings].callback(touch_menu)
        shown[1].ok_callback()

        assert.is_false(config.navbar.show_tabs.home)
        assert.are.same({ "books" }, config.navbar.tab_order)
        assert.are.equal("home", config.navbar.default_tab)
        assert.are.equal(1, touch_menu.back_count)
        assert.are.equal(1, saved)
    end)

    it("opens the shared TBR order before delete", function()
        config.navbar.show_tabs.to_be_read = true
        config.navbar.tab_order[#config.navbar.tab_order + 1] = "to_be_read"
        touch_menu._zen_settings_resume = { path = { "Tabs", "To Be Read" } }
        local navbar = build_navbar()
        navbar.sub_item_table[1].callback()

        local items = find_arrange_item("to_be_read").sub_item_table_func()
        assert.are.equal("Order", items[1].text)
        assert.are.equal("Delete", items[2].text)

        items[1].callback(touch_menu)
        assert.is_table(tbr_order_options)
        assert.are.equal(plugin, tbr_order_options.plugin)
        assert.are.equal(touch_menu._zen_settings_resume, tbr_order_options.settings_resume)
        assert.is_function(tbr_order_options.on_change)
    end)

    it("creates a library-scoped KOReader menu tab", function()
        local navbar = build_navbar()
        navbar.sub_item_table[1].callback()
        local add_item
        for _i, item in ipairs(arrange_options.add_item_table) do
            if item.text == "KOReader menu" then add_item = item end
        end

        add_item.callback(touch_menu)
        assert.are.equal("Choose KOReader menu", picker_options.title)
        picker_options.on_select(picker_options.items[1])

        local custom = config.navbar.custom_tabs[1]
        assert.are.equal("koreader_menu", custom.type)
        assert.are.same({ id = "network", title = "Network" }, custom.koreader_menu)
        assert.are.equal("Network", custom.label)
        assert.are.equal("lightning", custom.icon)
        assert.is_true(config.navbar.show_tabs[custom.id])
        assert.are.equal(custom.id, config.navbar.tab_order[#config.navbar.tab_order])
        assert.are.equal(1, saved)
    end)

    it("stores an approved icon name instead of a control's plugin path", function()
        State.quick_settings = {
            getItems = function()
                return {{
                    id = "zenfm",
                    label = "ZenFM",
                    icon = "/plugins/zenfm.koplugin/icons/zenfm.svg",
                }}
            end,
        }
        local navbar = build_navbar()
        navbar.sub_item_table[1].callback()
        local add_control
        for _i, item in ipairs(arrange_options.add_item_table) do
            if item.text == "Control" then add_control = item end
        end

        add_control.callback(touch_menu)
        picker_options.on_select(picker_options.items[1])

        local added = config.navbar.custom_tabs[1]
        assert.are.equal("/plugins/zenfm.koplugin/icons/zenfm.svg", suggested_preferred)
        assert.are.equal("approved_zenfm", added.icon)
    end)

    it("offers a built-in Folder tab with a configurable path", function()
        local navbar = build_navbar()
        navbar.sub_item_table[1].callback()
        arrange_options.add_item_table[1].callback(touch_menu)

        local folder_picker_item
        for _i, item in ipairs(picker_options.items) do
            if item.id == "folder" then folder_picker_item = item; break end
        end
        assert.is_table(folder_picker_item)
        picker_options.on_select(folder_picker_item)

        navbar = build_navbar()
        navbar.sub_item_table[1].callback()

        local folder_settings = find_arrange_item("folder").sub_item_table_func()
        folder_settings[1].callback(touch_menu)
        shown[1].onConfirm("/home/Fiction")

        assert.are.equal("/home/Fiction", config.navbar.folder_path)
        assert.are.equal(1, touch_menu.update_count)
        assert.are.equal(2, saved)
    end)

    it("offers Kindle only when installed and can hide its virtual folder", function()
        local navbar = build_navbar()
        navbar.sub_item_table[1].callback()
        arrange_options.add_item_table[1].callback(touch_menu)
        local kindle
        for _i, item in ipairs(picker_options.items) do
            if item.id == "kindle" then kindle = item; break end
        end
        assert.is_nil(kindle)

        kindle_available = true
        arrange_options.add_item_table[1].callback(touch_menu)
        for _i, item in ipairs(picker_options.items) do
            if item.id == "kindle" then kindle = item; break end
        end
        assert.is_table(kindle)
        picker_options.on_select(kindle)

        navbar = build_navbar()
        navbar.sub_item_table[1].callback()
        local settings = find_arrange_item("kindle").sub_item_table_func()
        assert.are.equal("Hide Kindle Library folder", settings[1].text)
        assert.is_false(settings[1].checked_func())
        settings[1].callback()
        assert.is_true(config.kindle.hide_library_folder)
    end)

    it("changes the label and icon of an existing built-in Folder tab", function()
        config.navbar.show_tabs.folder = true
        config.navbar.folder_path = "/home/Fiction"
        table.insert(config.navbar.tab_order, 2, "folder")
        local navbar = build_navbar()
        navbar.sub_item_table[1].callback()
        local folder_item = find_arrange_item("folder")
        local folder_settings = folder_item.sub_item_table_func()
        local label_item
        local icon_item
        for _i, item in ipairs(folder_settings) do
            local text = item.text_func and item.text_func() or ""
            if text:sub(1, 7) == "Label: " then label_item = item end
            if text:sub(1, 6) == "Icon: " then icon_item = item end
        end

        assert.is_table(label_item)
        assert.is_table(icon_item)
        assert.are.equal("Label: Folder", label_item.text_func())
        assert.are.equal("Icon: tab_folder", icon_item.text_func())

        input_text = "Novels"
        label_item.callback(touch_menu)
        shown[#shown].buttons[1][2].callback()
        icon_item.callback(touch_menu)
        assert.are.equal("tab_folder", icon_picker_options.current)
        icon_picker_options.on_select("library")

        assert.are.equal("Novels", config.navbar.folder_label)
        assert.are.equal("library", config.navbar.folder_icon)
        assert.are.equal("/home/Fiction", config.navbar.folder_path)
        assert.are.equal("Novels", folder_item.text_func())
        assert.are.equal(2, saved)
    end)

    it("suggests tab_folder for an Open folder action tab", function()
        dispatcher_action = { zen_ui_show_folder = "/home/Fiction" }
        dispatcher_text = "ZenOS: Open folder"
        local navbar = build_navbar()
        navbar.sub_item_table[1].callback()
        local add_action
        for _i, item in ipairs(arrange_options.add_item_table) do
            if item.text == "Action" then add_action = item end
        end

        add_action.callback(touch_menu)
        dispatcher_update(touch_menu)

        local added = config.navbar.custom_tabs[1]
        assert.are.equal("Open folder", added.label)
        assert.are.equal("Open folder", suggested_label)
        assert.are.equal("tab_folder", suggested_preferred)
        assert.are.equal("tab_folder", added.icon)
        assert.are.same(dispatcher_action, added.action)
    end)

    it("adds multiple folder tabs and a specific-tag tab", function()
        local navbar = build_navbar()
        navbar.sub_item_table[1].callback()
        local add_folder
        local add_tag
        for _i, item in ipairs(arrange_options.add_item_table) do
            if item.text == "Folder" then add_folder = item end
            if item.text == "Specific tag" then add_tag = item end
        end

        add_folder.callback(touch_menu)
        choose_folder("/home/Fiction")
        add_folder.callback(touch_menu)
        choose_folder("/home/Nonfiction")
        add_tag.callback(touch_menu)
        choose_tag("Science")

        assert.are.same({
            {
                id = "ct_1", type = "folder", folder = "/home/Fiction",
                label = "Fiction", label_auto = true, icon = "tab_folder",
            },
            {
                id = "ct_2", type = "folder", folder = "/home/Nonfiction",
                label = "Nonfiction", label_auto = true, icon = "tab_folder",
            },
            {
                id = "ct_3", type = "tag", tag = "Science",
                label = "Science", label_auto = true, icon = "tab_tags",
            },
        }, config.navbar.custom_tabs)
        assert.is_true(config.navbar.show_tabs.ct_1)
        assert.is_true(config.navbar.show_tabs.ct_2)
        assert.is_true(config.navbar.show_tabs.ct_3)
    end)

    it("adds a status tab using the status name", function()
        local navbar = build_navbar()
        navbar.sub_item_table[1].callback()
        local add_types = {}
        for _i, item in ipairs(arrange_options.add_item_table) do
            add_types[item.text] = item
        end
        assert.is_nil(add_types.Finished)
        add_types.Tab.callback(touch_menu)

        local add_tabs = {}
        for _i, item in ipairs(picker_options.items) do add_tabs[item.text] = item end
        for _i, label in ipairs({
            "Unread", "Reading", "To Be Read", "On hold", "Finished",
        }) do assert.is_table(add_tabs[label]) end
        assert.are.equal("to_be_read", add_tabs["To Be Read"].id)
        assert.is_nil(add_tabs["To Be Read"].status)
        assert.is_nil(add_tabs["Filter by status"])

        picker_options.on_select(add_tabs.Finished)

        assert.same({
            id = "ct_1", type = "status", status = "complete",
            label = "Finished", label_auto = true, icon = "library",
        }, config.navbar.custom_tabs[1])
        assert.is_true(config.navbar.show_tabs.ct_1)
        assert.are.equal(3, #touch_menu.item_table)
        assert.are.equal("Icon: library", touch_menu.item_table[1].text_func())
        assert.are.equal("Label: Finished", touch_menu.item_table[2].text_func())
        assert.are.equal("Delete", touch_menu.item_table[3].text)
    end)

    it("changes labels and icons for folder and specific-tag tabs", function()
        local navbar = build_navbar()
        navbar.sub_item_table[1].callback()
        local add_folder
        local add_tag
        for _i, item in ipairs(arrange_options.add_item_table) do
            if item.text == "Folder" then add_folder = item end
            if item.text == "Specific tag" then add_tag = item end
        end

        local function edit_existing_tab(id, label, icon)
            touch_menu.item_table = find_arrange_item(id).sub_item_table_func()
            local label_item
            local icon_item
            for _i, item in ipairs(touch_menu.item_table) do
                local text = item.text_func and item.text_func() or ""
                if text:sub(1, 7) == "Label: " then label_item = item end
                if text:sub(1, 6) == "Icon: " then icon_item = item end
            end
            assert.is_table(label_item)
            assert.is_table(icon_item)

            input_text = label
            label_item.callback(touch_menu)
            shown[#shown].buttons[1][2].callback()
            icon_item.callback(touch_menu)
            icon_picker_options.on_select(icon)
        end

        add_folder.callback(touch_menu)
        choose_folder("/home/Fiction")
        add_tag.callback(touch_menu)
        choose_tag("Science")

        navbar = build_navbar()
        navbar.sub_item_table[1].callback()
        edit_existing_tab("ct_1", "Novels", "library")
        edit_existing_tab("ct_2", "Research", "tab_authors")

        assert.are.same({
            {
                id = "ct_1", type = "folder", folder = "/home/Fiction",
                label = "Novels", label_auto = false, icon = "library",
            },
            {
                id = "ct_2", type = "tag", tag = "Science",
                label = "Research", label_auto = false, icon = "tab_authors",
            },
        }, config.navbar.custom_tabs)
        assert.are.equal(6, saved)
    end)

    it("shows the ZenOS icon label without rewriting a legacy custom-tab ID", function()
        config.navbar.custom_tabs = {
            { id = "ct_1", type = "action", label = "Legacy", icon = "zen_ui", action = {} },
        }
        config.navbar.show_tabs.ct_1 = true
        config.navbar.tab_order = { "books", "home", "ct_1" }

        local navbar = build_navbar()
        navbar.sub_item_table[1].callback()
        local sub_items = find_arrange_item("ct_1").sub_item_table_func()
        local icon_label
        for _i, item in ipairs(sub_items) do
            if item.text_func and item.text_func():sub(1, 6) == "Icon: " then
                icon_label = item.text_func()
                break
            end
        end

        assert.are.equal("Icon: ZenOS", icon_label)
        assert.are.equal("zen_ui", config.navbar.custom_tabs[1].icon)
    end)
end)
