-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

local State = require("common/core/state")
describe("Controls destination settings", function()
    local function find_item(section, text)
        for _i, item in ipairs(section.sub_item_table) do
            if item.text == text then return item end
        end
    end
    local function buttons_item(section) return find_item(section, "Buttons \u{25B8}") end
    local arrange_options
    local choose_folder
    local choose_tag
    local config
    local dispatcher_action
    local dispatcher_text
    local dispatcher_update
    local icon_picker_callback
    local icon_picker_current
    local input_text
    local shown_widget
    local suggested_label

    before_each(function()
        arrange_options = nil
        choose_folder = nil
        choose_tag = nil
        dispatcher_action = nil
        dispatcher_text = "Nothing"
        dispatcher_update = nil
        icon_picker_callback = nil
        icon_picker_current = nil
        input_text = ""
        shown_widget = nil
        suggested_label = nil
        config = {
            quick_settings = {
                button_order = {},
                show_buttons = {},
                custom_buttons = {},
                next_custom_id = 0,
                gyro_label = "",
                gyro_icon = "quick_rotate",
                zen_settings_label = "",
                zen_settings_icon = "zen_ui",
                launcher_label = "",
                launcher_icon = "app_launcher",
                unified_light_slider = true,
                tailscale_toggle_wifi = false,
                background_hatching = false,
            },
        }
        ZenSpec.fake("gettext")
        ZenSpec.replace("ffi/util", {
            template = function(text, value) return text:gsub("%%1", tostring(value)) end,
        })
        ZenSpec.fake("device", {
            hasGSensor = function() return true end,
        })
        ZenSpec.fake("ui/uimanager", {
            show = function(_self, widget) shown_widget = widget end,
        })
        ZenSpec.replace("ui/widget/inputdialog", {
            new = function(_self, options)
                options.getInputText = function() return input_text end
                return options
            end,
        })
        ZenSpec.replace("config/defaults", { quick_settings = {
            button_order = {}, show_buttons = {},
            show_frontlight = true, show_warmth = true,
            gyro_label = "", gyro_icon = "quick_rotate",
            zen_settings_label = "", zen_settings_icon = "zen_ui",
            launcher_label = "", launcher_icon = "app_launcher",
            unified_light_slider = true,
            reader_actions = {},
            tailscale_toggle_wifi = false,
            background_hatching = false,
        } })
        ZenSpec.replace("common/ui/icons/inline_icon_map", setmetatable({}, {
            __index = function(_self, key) return key end,
        }))
        ZenSpec.replace("common/ui/icon_menu_item", {
            decorate = function(item) return item end,
        })
        ZenSpec.replace("modules/interface/app_launcher/native_menu", { scan = function() return {} end })
        ZenSpec.replace("modules/interface/app_launcher/plugin_scan", {
            scan = function() return {} end, quickRSS = function() end,
        })
        ZenSpec.replace("common/core/dispatcher_menu", {
            addSubMenu = function(dispatcher, ...)
                return dispatcher:addSubMenu(...)
            end,
            wrap = function(_items, _caller, on_update)
                dispatcher_update = on_update
            end,
        })
        ZenSpec.replace("common/core/utils", {
            deepcopy = function(value) return value end,
            stripZenPrefix = function(text)
                return text:gsub("^ZenOS%s*[:%-]%s*", "")
            end,
        })
        ZenSpec.replace("common/ui/icons/icon_utils", {
            suggestIcon = function(label, _strip, preferred)
                suggested_label = label
                return preferred or "lightning"
            end,
            getIconPickerList = function() return {} end,
            getIconDisplayName = function(name) return name end,
        })
        ZenSpec.replace("modules/interface/bluetooth/bluetooth", { isAvailable = function() return false end })
        ZenSpec.replace("common/ui/library_destination", {
            folderLabel = function(path) return path:match("([^/]+)$") or path end,
            chooseFolder = function(callback) choose_folder = callback end,
            chooseTag = function(callback) choose_tag = callback end,
        })
        ZenSpec.replace("common/ui/zen_arrange_list", {
            show = function(opts) arrange_options = opts end,
        })
        ZenSpec.replace("modules/settings/zen_icon_picker", function(_icons, current, callback)
            icon_picker_current = current
            icon_picker_callback = callback
        end)
        ZenSpec.replace("dispatcher", {
            addSubMenu = function(_self, _caller, _items, location, settings)
                if dispatcher_action then location[settings] = dispatcher_action end
            end,
            menuTextFunc = function() return dispatcher_text end,
        })
        ZenSpec.unload("modules/interface/app_launcher/action_filter")
        ZenSpec.replace("apps/filemanager/filemanager", {})
        ZenSpec.replace("apps/reader/readerui", {})
        ZenSpec.unload("modules/settings/sections/menu_settings")
    end)

    it("toggles the Controls tab through the Enable item", function()
        config.features = { quick_settings = true }
        local applied = {}
        local section = require("modules/settings/sections/menu_settings").build({
            config = config,
            plugin = {},
            save_and_apply = function(feature) applied[#applied + 1] = feature end,
        })
        local enable = section.sub_item_table[1]
        assert.are.equal("Enable", enable.text)
        assert.is_true(enable.checked_func())
        enable.callback()
        assert.is_false(config.features.quick_settings)
        assert.is_false(enable.checked_func())
        enable.callback()
        assert.is_true(config.features.quick_settings)
        assert.are.same({ "quick_settings", "quick_settings" }, applied)
    end)

    it("offers ZenPM as a built-in control only when installed", function()
        local picker
        local saves = 0
        ZenSpec.replace("common/ui/zen_menu_picker", function(options) picker = options end)
        for _i, installed in ipairs({ false, true }) do
            config._meta = { installed_plugins = { zenpm = installed } }
            local section = require("modules/settings/sections/menu_settings").build({
                config = config,
                plugin = {},
                save_and_apply = function() saves = saves + 1 end,
            })
            buttons_item(section).callback()
            arrange_options.add_item_table[1].callback()
            local zenpm_item
            for _j, item in ipairs(picker.items) do
                if item.id == "zenpm" then zenpm_item = item end
            end
            if installed then
                assert.is_table(zenpm_item)
                assert.are.equal("ZenPM", zenpm_item.text)
                picker.on_select(zenpm_item)
            else
                assert.is_nil(zenpm_item)
            end
        end
        assert.are.same({ "zenpm" }, config.quick_settings.button_order)
        assert.is_true(config.quick_settings.show_buttons.zenpm)
        assert.are.equal(1, saves)
    end)

    it("adds multiple folders and one-tag destination buttons", function()
        local section = require("modules/settings/sections/menu_settings").build({
            config = config,
            plugin = {},
            save_and_apply = function() end,
        })
        buttons_item(section).callback()
        local add_folder
        local add_tag
        for _i, item in ipairs(arrange_options.add_item_table) do
            if item.text == "Folder" then add_folder = item end
            if item.text == "Specific tag" then add_tag = item end
        end

        add_folder.callback()
        choose_folder("/library/Fiction")
        add_folder.callback()
        choose_folder("/library/Nonfiction")
        add_tag.callback()
        choose_tag("Science")

        assert.are.same({
            { id = "cb_1", type = "folder", folder = "/library/Fiction",
                label = "Fiction", label_auto = true, icon = "folder" },
            { id = "cb_2", type = "folder", folder = "/library/Nonfiction",
                label = "Nonfiction", label_auto = true, icon = "folder" },
            { id = "cb_3", type = "tag", tag = "Science",
                label = "Science", label_auto = true, icon = "tab_tags" },
        }, config.quick_settings.custom_buttons)
    end)

    it("strips the ZenOS prefix from a new action label and icon suggestion", function()
        dispatcher_action = { zen_ui_home = true }
        dispatcher_text = "ZenOS: Home"
        local section = require("modules/settings/sections/menu_settings").build({
            config = config,
            plugin = {},
            save_and_apply = function() end,
        })
        buttons_item(section).callback()
        local add_action
        for _i, item in ipairs(arrange_options.add_item_table) do
            if item.text == "Action" then add_action = item; break end
        end
        local touch_menu = {
            item_table = {},
            item_table_stack = {},
            updateItems = function() end,
        }

        add_action.callback(touch_menu)
        dispatcher_update(touch_menu)

        assert.are.equal("Home", config.quick_settings.custom_buttons[1].label)
        assert.are.equal("Home", suggested_label)
    end)

    it("edits and resets the autorotate label and icon", function()
        config.quick_settings.button_order = { "gyro" }
        config.quick_settings.show_buttons.gyro = true
        local saves = 0
        local section = require("modules/settings/sections/menu_settings").build({
            config = config,
            plugin = {},
            save_and_apply = function() saves = saves + 1 end,
        })
        buttons_item(section).callback()

        local autorotate
        for _i, item in ipairs(arrange_options.item_table) do
            if item.orig_item == "gyro" then autorotate = item end
        end
        local items = autorotate.sub_item_table_func()
        local touch_menu = { updateItems = function() end }

        assert.are.equal("Icon: quick_rotate", items[1].text_func())
        items[1].callback(touch_menu)
        assert.are.equal("quick_rotate", icon_picker_current)
        icon_picker_callback("atom")
        assert.are.equal("atom", config.quick_settings.gyro_icon)

        input_text = "Turn with device"
        items[2].callback(touch_menu)
        shown_widget.buttons[1][2].callback()
        assert.are.equal("Turn with device", config.quick_settings.gyro_label)
        assert.are.equal("Turn with device", autorotate.text_func())

        input_text = ""
        items[2].callback(touch_menu)
        shown_widget.buttons[1][2].callback()
        assert.are.equal("", config.quick_settings.gyro_label)
        assert.are.equal("Autorotate", autorotate.text_func())
        assert.are.equal(3, saves)
    end)

    it("changes and resets the icon of any built-in control", function()
        local original_controls = State.quick_settings
        finally(function() State.quick_settings = original_controls end)
        State.quick_settings = {
            defaultIcon = function(id) return id == "wifi" and "/tmp/zen-ui/icons/quick_wifi.svg" or nil end,
        }
        ZenSpec.replace("ui/widget/confirmbox", {
            new = function(_self, options) return options end,
        })
        config.quick_settings.button_order = { "wifi" }
        config.quick_settings.show_buttons.wifi = true
        local saves = 0
        local section = require("modules/settings/sections/menu_settings").build({
            config = config,
            plugin = {},
            save_and_apply = function() saves = saves + 1 end,
        })
        buttons_item(section).callback()

        local wifi
        for _i, item in ipairs(arrange_options.item_table) do
            if item.orig_item == "wifi" then wifi = item end
        end
        local icon = wifi.sub_item_table_func()[1]
        assert.are.equal("Icon: quick_wifi", icon.text_func())
        icon.callback({ updateItems = function() end })
        assert.are.equal("quick_wifi", icon_picker_current)
        icon_picker_callback("appbar.settings")
        assert.are.equal("appbar.settings", config.quick_settings.wifi_icon)
        assert.are.equal("Icon: appbar.settings", icon.text_func())
        icon.callback({ updateItems = function() end })
        assert.are.equal("appbar.settings", icon_picker_current)

        local reset
        for _i, item in ipairs(section.sub_item_table) do
            if item.text == "Reset to defaults" then reset = item end
        end
        reset.callback()
        shown_widget.ok_callback()
        assert.is_nil(config.quick_settings.wifi_icon)
        assert.are.equal("Icon: quick_wifi", icon.text_func())
        assert.are.equal(2, saves)
    end)

    it("configures linked Wi-Fi from the Tailscale control submenu", function()
        config.quick_settings.button_order = { "tailscale" }
        config.quick_settings.show_buttons.tailscale = true
        local saves = 0
        local section = require("modules/settings/sections/menu_settings").build({
            config = config,
            plugin = {},
            save_and_apply = function() saves = saves + 1 end,
        })
        buttons_item(section).callback()

        local tailscale
        for _i, item in ipairs(arrange_options.item_table) do
            if item.orig_item == "tailscale" then tailscale = item end
        end
        local setting = tailscale.sub_item_table_func()[1]

        assert.are.equal("Tailscale \u{25B8}", tailscale.text_func())
        assert.are.equal("Toggle Wi-Fi with Tailscale", setting.text)
        assert.is_false(setting.checked_func())
        setting.callback()
        assert.is_true(setting.checked_func())
        assert.are.equal(1, saves)
    end)

    local function arranged(section, id)
        buttons_item(section).callback()
        for _i, item in ipairs(arrange_options.item_table) do
            if item.orig_item == id then return item end
        end
    end

    it("leaves the Show in Controls switches to the Buttons entries", function()
        local section = require("modules/settings/sections/menu_settings").build({
            config = config, plugin = {}, save_and_apply = function() end,
        })
        for _i, item in ipairs(section.sub_item_table) do
            assert.is_nil(item.text and item.text:find("in Controls", 1, true))
        end
    end)

    it("toggles Zen Settings in its Buttons entry and keeps it movable", function()
        config.quick_settings.button_order = { "zen_settings" }
        local saves = 0
        local section = require("modules/settings/sections/menu_settings").build({
            config = config,
            plugin = {},
            save_and_apply = function() saves = saves + 1 end,
        })
        local movable = arranged(section, "zen_settings")
        assert.is_table(movable)
        assert.is_nil(movable.checked_func)
        assert.is_nil(movable.callback)
        assert.are.equal("Settings", movable.text_func())

        local items = movable.sub_item_table_func()
        local touch_menu = { updateItems = function() end }
        assert.are.equal(4, #items)
        local setting = items[1]
        assert.are.equal("Show Zen Settings in Controls", setting.text)
        assert.is_false(setting.checked_func())
        setting.callback(touch_menu)
        assert.is_true(setting.checked_func())
        assert.are.same({ "zen_settings" }, config.quick_settings.button_order)
        assert.are.equal("Icon: zen_ui", items[2].text_func())
        items[2].callback(touch_menu)
        icon_picker_callback("atom")
        assert.are.equal("atom", config.quick_settings.zen_settings_icon)

        input_text = "Preferences"
        items[3].callback(touch_menu)
        shown_widget.buttons[1][2].callback()
        assert.are.equal("Preferences", config.quick_settings.zen_settings_label)
        assert.are.equal("Preferences", movable.text_func())

        setting.callback(touch_menu)
        assert.is_false(setting.checked_func())
        assert.are.equal(4, saves)
    end)

    it("toggles Home in its Buttons entry and keeps it movable without duplicates", function()
        config.quick_settings.button_order = { "library_home" }
        local saves = 0
        local section = require("modules/settings/sections/menu_settings").build({
            config = config,
            plugin = {},
            save_and_apply = function(feature)
                assert.are.equal("quick_settings", feature)
                saves = saves + 1
            end,
        })
        local home = arranged(section, "library_home")
        assert.are.equal("Home", home.text)
        assert.is_nil(home.checked_func)
        assert.is_nil(home.callback)
        local home_items = home.sub_item_table_func()
        local setting = home_items[1]
        assert.are.equal("Show Home in Controls", setting.text)
        assert.are.equal("Icon: Default", home_items[2].text_func())
        assert.are.equal("Reader action", home_items[3].text)
        assert.is_false(setting.checked_func())
        setting.callback()
        assert.is_true(setting.checked_func())
        setting.callback()
        assert.is_false(setting.checked_func())
        setting.callback()
        assert.are.same({ "library_home" }, config.quick_settings.button_order)
        assert.are.equal(3, saves)
    end)

    it("adds Home, Launcher and Zen Settings from Add > Control and toggles each in its entry", function()
        local picker
        local saves, updates = 0, 0
        ZenSpec.replace("common/ui/zen_menu_picker", function(options) picker = options end)
        ZenSpec.replace("ui/widget/infomessage", { new = function(_self, options) return options end })
        local section = require("modules/settings/sections/menu_settings").build({
            config = config,
            plugin = {},
            save_and_apply = function() saves = saves + 1 end,
        })
        local touch_menu = { updateItems = function() updates = updates + 1 end, backToUpperMenu = function() end }
        for _i, id in ipairs({ "library_home", "launcher", "zen_settings" }) do
            buttons_item(section).callback()
            arrange_options.add_item_table[1].callback()
            local offered
            for _j, item in ipairs(picker.items) do
                if item.id == id then offered = item end
            end
            picker.on_select(offered)
            assert.is_true(config.quick_settings.show_buttons[id])
        end
        assert.are.same({ "library_home", "launcher", "zen_settings" }, config.quick_settings.button_order)

        buttons_item(section).callback()
        local entry = arrange_options.item_table[2]
        assert.are.equal("launcher", entry.orig_item)
        assert.is_nil(entry.checked_func)
        local toggle = entry.sub_item_table_func()[1]
        assert.are.equal("Show Launcher in Controls", toggle.text)
        assert.truthy(toggle.help_text:find("tab", 1, true))
        assert.is_true(toggle.checked_func())
        toggle.callback(touch_menu)
        assert.is_false(config.quick_settings.show_buttons.launcher)
        assert.is_false(toggle.checked_func())
        toggle.callback(touch_menu)
        assert.is_true(toggle.checked_func())
        assert.are.same({ "library_home", "launcher", "zen_settings" }, config.quick_settings.button_order)
        assert.are.equal(5, saves)
        assert.are.equal(2, updates)

        -- The nine-button limit holds here too.
        config.quick_settings.show_buttons.launcher = false
        config.quick_settings.button_order = { "library_home", "launcher", "zen_settings",
            "wifi", "night", "gyro", "zen", "lockdown", "incognito", "rotate" }
        for _i, id in ipairs({ "wifi", "night", "gyro", "zen", "lockdown", "incognito", "rotate" }) do
            config.quick_settings.show_buttons[id] = true
        end
        toggle.callback(touch_menu)
        assert.is_false(toggle.checked_func())
        assert.are.equal("Maximum 9 buttons allowed", shown_widget.text)
        assert.are.equal(5, saves)
    end)

    it("keeps Home and Launcher off when Controls already has nine visible buttons", function()
        config.quick_settings.button_order = {
            "wifi", "night", "gyro", "zen", "lockdown", "incognito", "rotate", "usb", "search",
        }
        for _i, id in ipairs(config.quick_settings.button_order) do
            config.quick_settings.show_buttons[id] = true
        end
        table.insert(config.quick_settings.button_order, "library_home")
        table.insert(config.quick_settings.button_order, "launcher")
        ZenSpec.replace("ui/widget/infomessage", {
            new = function(_self, options) return options end,
        })
        local section = require("modules/settings/sections/menu_settings").build({
            config = config,
            plugin = {},
            save_and_apply = function() error("Controls must stay unchanged") end,
        })
        for _i, id in ipairs({ "library_home", "launcher" }) do
            local setting = arranged(section, id).sub_item_table_func()[1]
            setting.callback()
            assert.is_false(setting.checked_func())
        end
        assert.is_not_true(config.quick_settings.show_buttons.library_home)
        assert.are.equal(11, #config.quick_settings.button_order)
        assert.are.equal("Maximum 9 buttons allowed", shown_widget.text)
    end)

    it("toggles Launcher in its Buttons entry and keeps its label and icon editable", function()
        config.quick_settings.button_order = { "launcher" }
        local saves = 0
        local section = require("modules/settings/sections/menu_settings").build({
            config = config,
            plugin = {},
            save_and_apply = function() saves = saves + 1 end,
        })
        local launcher = arranged(section, "launcher")
        assert.is_table(launcher)
        assert.is_nil(launcher.checked_func)
        assert.is_nil(launcher.callback)
        assert.are.equal("Launcher", launcher.text_func())

        local items = launcher.sub_item_table_func()
        local touch_menu = { updateItems = function() end }
        assert.are.equal(5, #items)
        local setting = items[1]
        assert.are.equal("Show Launcher in Controls", setting.text)
        assert.is_false(setting.checked_func())
        setting.callback(touch_menu)
        assert.is_true(setting.checked_func())
        assert.are.equal("Icon: app_launcher", items[2].text_func())
        items[2].callback(touch_menu)
        icon_picker_callback("grid")
        assert.are.equal("grid", config.quick_settings.launcher_icon)

        input_text = "Apps"
        items[3].callback(touch_menu)
        shown_widget.buttons[1][2].callback()
        assert.are.equal("Apps", config.quick_settings.launcher_label)
        assert.are.equal("Apps", launcher.text_func())
        setting.callback(touch_menu)
        assert.is_false(setting.checked_func())
        setting.callback(touch_menu)
        assert.is_true(setting.checked_func())
        assert.are.same({ "launcher" }, config.quick_settings.button_order)
        assert.are.equal(5, saves)
    end)

    it("toggles reader action classification for built-in and custom controls", function()
        local settingsList = { reader_action = { reader = true } }
        require("dispatcher").registerAction = function(key) return settingsList[key] end
        local saves, refreshes = 0, 0
        local button = { id = "cb_1", label = "Custom", action = { reader_action = true } }
        config.quick_settings.custom_buttons = { button }
        config.quick_settings.button_order = { "wifi", "cb_1" }
        local section = require("modules/settings/sections/menu_settings").build({
            config = config,
            plugin = {},
            save_and_apply = function(feature)
                assert.are.equal("quick_settings", feature)
                saves = saves + 1
            end,
        })
        buttons_item(section).callback()
        local touch_menu = { updateItems = function() refreshes = refreshes + 1 end }
        local function reader_item(items)
            for _i, item in ipairs(items) do
                if item.text == "Reader action" then return item end
            end
            error("Missing Reader action toggle")
        end
        local builtin = reader_item(arrange_options.item_table[1].sub_item_table_func())
        assert.are.equal("When enabled, this action is hidden in the library.", builtin.help_text)
        assert.is_false(builtin.checked_func())
        builtin.callback(touch_menu)
        assert.is_true(config.quick_settings.reader_actions.wifi)
        assert.is_true(builtin.checked_func())
        builtin.callback(touch_menu)
        assert.is_false(builtin.checked_func())

        for _i, button_type in ipairs({ "action", "plugin", "koreader_menu", "folder", "tag" }) do
            button.type = button_type
            button.folder = "/library"
            button.reader_action = nil
            local item = reader_item(arrange_options.item_table[2].sub_item_table_func())
            local default = button_type == "action"
            assert.are.equal(default, item.checked_func())
            item.callback(touch_menu)
            assert.are.equal(not default, button.reader_action)
            assert.are.equal(not default, item.checked_func())
            item.callback(touch_menu)
            assert.are.equal(default, item.checked_func())
        end
        assert.are.equal(12, saves)
        assert.are.equal(12, refreshes)

        button.id = nil
        button.type = "action"
        button.reader_action = nil
        button._zen_draft_commit = function() error("Draft must not be committed") end
        local draft = reader_item(arrange_options.item_table[2].sub_item_table_func())
        draft.callback(touch_menu)
        assert.is_false(button.reader_action)
        assert.are.equal(12, saves)
        assert.are.equal(13, refreshes)
    end)

    it("always hides reader actions in the library and resets per-button reader flags", function()
        ZenSpec.replace("ui/widget/confirmbox", {
            new = function(_self, options) return options end,
        })
        local saves = 0
        local section = require("modules/settings/sections/menu_settings").build({
            config = config,
            plugin = {},
            save_and_apply = function() saves = saves + 1 end,
        })
        local reset
        for _i, item in ipairs(section.sub_item_table) do
            assert.are_not.equal("Hide reader actions in library", item.text)
            if item.text == "Reset to defaults" then reset = item end
        end
        config.quick_settings.reader_actions = { wifi = true }
        reset.callback()
        shown_widget.ok_callback()
        assert.are.same({}, config.quick_settings.reader_actions)
        assert.are.equal(1, saves)
    end)

    local function sliders_row(section)
        for _i, item in ipairs(section.sub_item_table) do
            if item.sub_title == "Sliders" then return item end
        end
    end

    local function choice_labels(row)
        local labels = {}
        for _i, item in ipairs(row.sub_item_table) do labels[#labels + 1] = item.text end
        return labels
    end

    it("picks the sliders in one choice over the saved keys and restores them on reset", function()
        local device = require("device")
        device.hasFrontlight = function() return true end
        device.hasNaturalLight = function() return true end
        config.quick_settings.show_frontlight = false
        config.quick_settings.show_warmth = false
        ZenSpec.replace("ui/widget/confirmbox", {
            new = function(_self, options) return options end,
        })
        local saves = 0
        local section = require("modules/settings/sections/menu_settings").build({
            config = config,
            plugin = {},
            save_and_apply = function(feature)
                assert.are.equal("quick_settings", feature)
                saves = saves + 1
            end,
        })
        local reset
        for _i, item in ipairs(section.sub_item_table) do
            assert.are_not.equal("Show brightness slider", item.text)
            assert.are_not.equal("Show warmth slider", item.text)
            assert.are_not.equal("Unified brightness/warmth slider", item.text)
            if item.text == "Reset to defaults" then reset = item end
        end
        local row = sliders_row(section)
        assert.are.same({ "Off", "Brightness", "Warmth", "Both", "Unified" }, choice_labels(row))
        local off, brightness, warmth, both, unified = unpack(row.sub_item_table)
        for _i, item in ipairs(row.sub_item_table) do assert.is_true(item.radio) end
        -- Unified wins while it is saved on, whatever the other two say.
        assert.are.equal("Sliders: Unified", row.text_func())
        assert.is_true(unified.checked_func())
        assert.is_false(off.checked_func())
        warmth.callback()
        assert.are.same({ false, true, false }, { config.quick_settings.show_frontlight,
            config.quick_settings.show_warmth, config.quick_settings.unified_light_slider })
        assert.are.equal("Sliders: Warmth", row.text_func())
        both.callback()
        assert.is_true(both.checked_func())
        brightness.callback()
        assert.are.equal("Sliders: Brightness", row.text_func())
        off.callback()
        assert.is_true(off.checked_func())
        unified.callback()
        assert.is_true(config.quick_settings.unified_light_slider)
        assert.are.equal("Sliders: Unified", row.text_func())
        assert.are.equal(5, saves)

        off.callback()
        reset.callback()
        shown_widget.ok_callback()
        assert.is_true(unified.checked_func())
        assert.are.equal(7, saves)
    end)

    it("offers only Off and Brightness on brightness-only devices", function()
        local device = require("device")
        device.hasFrontlight = function() return true end
        device.hasNaturalLight = function() return false end
        config.quick_settings.show_frontlight = true
        config.quick_settings.show_warmth = true
        local section = require("modules/settings/sections/menu_settings").build({
            config = config,
            plugin = {},
            save_and_apply = function() end,
        })
        local row = sliders_row(section)
        assert.are.same({ "Off", "Brightness" }, choice_labels(row))
        -- A saved warmth or unified slider has nothing to show here.
        assert.is_true(row.sub_item_table[2].checked_func())
        assert.are.equal("Sliders: Brightness", row.text_func())
    end)

    -- What the Controls panel shows for each saved show_frontlight, show_warmth, unified_light_slider (t/f),
    -- read off the 4.5.0 panel (modules/menu/patches/quick_settings.lua:1694-1727, unchanged in panel.lua).
    local PANEL_SLIDERS = {
        [true] = { fff = "Off", tff = "Brightness", ftf = "Warmth", ttf = "Both",
            fft = "Unified", tft = "Unified", ftt = "Unified", ttt = "Unified" },
        [false] = { fff = "Off", tff = "Brightness", ftf = "Off", ttf = "Brightness",
            fft = "Off", tft = "Brightness", ftt = "Off", ttt = "Brightness" },
    }

    it("shows each saved slider combination as the choice the panel already shows, and keeps it", function()
        local device = require("device")
        device.hasFrontlight = function() return true end
        local qs = config.quick_settings
        local function key()
            return (qs.show_frontlight and "t" or "f") .. (qs.show_warmth and "t" or "f")
                .. (qs.unified_light_slider and "t" or "f")
        end
        for natural_light, panel in pairs(PANEL_SLIDERS) do
            device.hasNaturalLight = function() return natural_light end
            for saved, shown in pairs(panel) do
                qs.show_frontlight, qs.show_warmth, qs.unified_light_slider =
                    saved:sub(1, 1) == "t", saved:sub(2, 2) == "t", saved:sub(3, 3) == "t"
                ZenSpec.unload("modules/settings/sections/menu_settings")
                local row = sliders_row(require("modules/settings/sections/menu_settings").build({
                    config = config, plugin = {}, save_and_apply = function() end,
                }))
                local case = (natural_light and "natural light " or "") .. saved
                assert.are.equal("Sliders: " .. shown, row.text_func(), case)
                assert.are.equal(saved, key(), case) -- reading it saved nothing
                local checked = {}
                for _i, choice in ipairs(row.sub_item_table) do
                    if choice.checked_func() then checked[#checked + 1] = choice end
                end
                assert.are.same({ shown }, { checked[1] and checked[1].text, checked[2] }, case)
                checked[1].callback() -- choosing it again
                assert.are.equal(shown, panel[key()], case)
            end
        end
    end)
end)
