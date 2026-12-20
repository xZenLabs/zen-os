-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Controls panel: visibility, Settings, Home and Launcher tabs, and hold actions.
describe("quick settings plugin controls", function()
    local ctx = require("fixtures/quick_settings_controls")()

    it("offers Battery Stats as a control and opens the Zen page", function()
        _G.ZEN_SPEC_PLUGIN.config._meta = { installed_plugins = {} }
        local controls = {}
        for _i, item in ipairs(ctx.State.quick_settings.getItems()) do
            controls[item.id] = item
        end
        assert.are.equal("/tmp/zen-ui/icons/quick_battery.svg", controls.battery_stats.icon)

        local opened_plugin, closes
        ZenSpec.replace("modules/settings/battery_stats_menu", {
            open = function(plugin) opened_plugin = plugin end,
        })
        local touch_menu = { closeMenu = function() closes = (closes or 0) + 1 end }
        assert.is_true(ctx.State.quick_settings.activate("battery_stats", touch_menu))
        assert.are.equal(1, closes)
        assert.are.equal(_G.ZEN_SPEC_PLUGIN, opened_plugin)
    end)

    it("offers Annotations as a control and opens the annotation viewer", function()
        local plugin, closes, opened = _G.ZEN_SPEC_PLUGIN
        local original = plugin.onShowZenUIAnnotationViewer
        plugin.onShowZenUIAnnotationViewer = function(self) opened = self end
        local found
        for _i, item in ipairs(ctx.State.quick_settings.getItems()) do
            if item.id == "annotations" then found = item end
        end
        assert.are.equal("Annotations", found and found.label)
        local touch_menu = { closeMenu = function() closes = (closes or 0) + 1 end }
        assert.is_true(ctx.State.quick_settings.activate("annotations", touch_menu))
        plugin.onShowZenUIAnnotationViewer = original
        assert.are.equal(1, closes)
        assert.are.equal(plugin, opened)
    end)

    it("preserves configured controls while the setup tour is pending", function()
        _G.ZEN_SPEC_PLUGIN.config._meta = { quickstart_menu_tour_pending = true }
        local menu = {}
        ctx.FileManagerMenu.setUpdateItemTable(menu)
        local function rendered_ids()
            local touch_menu = { item_width = 600 }
            menu.tab_item_table[1].panel(touch_menu)
            local ids = {}
            for _i, ref in ipairs(touch_menu._zen_panel_refs.buttons) do
                ids[#ids + 1] = ref.id
            end
            return ids
        end

        assert.are.same({ "tailscale" }, rendered_ids())
        assert.are.same({ "tailscale" }, _G.ZEN_SPEC_PLUGIN.config.quick_settings.button_order)

        _G.ZEN_SPEC_PLUGIN.config._meta.quickstart_menu_tour_pending = false
        assert.are.same({ "tailscale" }, rendered_ids())
    end)

    it("hides reader controls only in the library without changing their saved order", function()
        local config = _G.ZEN_SPEC_PLUGIN.config.quick_settings
        local settingsList = {
            reader_action = { reader = true },
            rolling_action = { rolling = true },
            paging_action = { paging = true },
        }
        require("dispatcher").registerAction = function(key) return settingsList[key] end
        require("common/core/dispatch").isActionActive = function() return false end
        ZenSpec.unload("modules/interface/app_launcher/action_filter")
        ZenSpec.unload("modules/interface/quick_settings")
        ZenSpec.applyFeature("modules/interface/quick_settings")
        config.custom_buttons = {
            { id = "cb_1", type = "action", label = "Reader", action = { reader_action = true } },
            { id = "cb_2", type = "action", label = "Rolling", action = { rolling_action = true } },
            { id = "cb_3", type = "action", label = "Paging", action = { paging_action = true } },
            { id = "cb_4", type = "folder", label = "Folder", reader_action = true },
            { id = "cb_5", type = "action", label = "Override",
                action = { reader_action = true }, reader_action = false },
        }
        config.button_order = { "tailscale", "cb_1", "cb_2", "cb_3", "cb_4", "cb_5" }
        local order = { unpack(config.button_order) }
        for _i, id in ipairs(order) do config.show_buttons[id] = true end
        config.reader_actions = { tailscale = true }
        local menu, reader_menu = {}, { tab_item_table = {} }
        ctx.FileManagerMenu.setUpdateItemTable(menu)
        require("apps/reader/modules/readermenu").setUpdateItemTable(reader_menu)
        local library_host, reader_host = {}, {}
        require("apps/filemanager/filemanager").instance = { menu = menu }
        require("apps/reader/readerui").instance = { document = {} }
        local function rendered_ids(host)
            local tab = (host == library_host and menu or reader_menu).tab_item_table[1]
            local touch_menu = { item_width = 600, show_parent = host, item_table = tab }
            tab.panel(touch_menu)
            local ids = {}
            for _i, ref in ipairs(touch_menu._zen_panel_refs.buttons) do ids[#ids + 1] = ref.id end
            return ids
        end

        assert.are.same({ "cb_5" }, rendered_ids(library_host))
        assert.are.same(order, rendered_ids(reader_host))
        menu.menu_container = library_host
        assert.are.same({ "cb_5" }, rendered_ids(library_host))
        assert.are.same(order, config.button_order)
        for _i, id in ipairs(order) do assert.is_true(config.show_buttons[id]) end
        config.custom_buttons[5].reader_action = true
        assert.are.same({}, rendered_ids(library_host))
        assert.are.same(order, rendered_ids(reader_host))
        config.custom_buttons[5].reader_action = false
        config.custom_buttons[1].reader_action = false
        assert.are.same({ "cb_1", "cb_5" }, rendered_ids(library_host))
    end)

    it("closes Controls and opens Zen Settings in the same UI tick", function()
        local closes = 0
        local callbacks = {}
        local UIManager = require("ui/uimanager")
        UIManager.nextTick = function(_self, callback)
            callbacks[#callbacks + 1] = callback
        end
        assert.is_true(ctx.State.quick_settings.activate("zen_settings", {
            closeMenu = function()
                closes = closes + 1
                UIManager:nextTick(function()
                    assert.are.equal(1, ctx.settings_shows)
                end)
            end,
            updateItems = function() end,
            item_table = { panel = true },
        }))

        assert.are.equal(0, closes)
        assert.are.equal(0, ctx.settings_shows)
        assert.are.equal(1, #callbacks)
        callbacks[1]()
        assert.are.equal(1, closes)
        assert.are.equal(1, ctx.settings_shows)
        assert.are.equal(2, #callbacks)
        callbacks[2]()
    end)

    it("opens Home from the active reader and refreshes its default navbar icon", function()
        local reader = { document = {} }
        require("apps/reader/readerui").instance = reader
        require("apps/filemanager/filemanager").instance = {}
        ctx.default_tab_icon = "tab_series"
        local home
        for _i, item in ipairs(ctx.State.quick_settings.getItems()) do
            if item.id == "library_home" then home = item end
        end
        assert.are.equal("Home", home.label)
        assert.are.equal("/tmp/zen-ui/icons/tab_series.svg", home.icon)
        local closes = 0
        assert.is_true(ctx.State.quick_settings.activate("library_home", {
            closeMenu = function() closes = closes + 1 end,
        }))
        assert.are.equal(reader, ctx.library_open.ui)
        assert.are.equal(_G.ZEN_SPEC_PLUGIN, ctx.library_open.plugin)
        assert.are.equal(1, closes)
        ctx.default_tab_icon = "/tmp/zen-ui/icons/archive.svg"
        for _i, item in ipairs(ctx.State.quick_settings.getItems()) do
            if item.id == "library_home" then
                assert.are.equal(ctx.default_tab_icon, item.icon)
            end
        end
    end)

    it("keeps the Zen Settings control inert when Lockdown disables settings", function()
        _G.ZEN_SPEC_PLUGIN.config.lockdown = { disable_settings_panel = true }
        _G.ZEN_SPEC_PLUGIN.config.features.lockdown_mode = true

        assert.is_true(ctx.State.quick_settings.isDisabled("zen_settings"))
        assert.is_false(ctx.State.quick_settings.activate("zen_settings"))
        assert.are.equal(0, ctx.settings_shows)
    end)

    it("opens Launcher inside Controls when disabled and its patch was not loaded", function()
        local plugin = _G.ZEN_SPEC_PLUGIN
        plugin.config.features.app_launcher = false
        _G.ZEN_SPEC_PLUGIN = nil
        local touch_menu = {
            closeMenu = function() error("Launcher should remain inside Controls") end,
            updateItems = function() end,
            item_table = { panel = true },
        }

        assert.is_true(ctx.State.quick_settings.activate("launcher", touch_menu))
        assert.are.equal(1, ctx.launcher_apply_calls)
        assert.are.equal(plugin, ctx.launcher_apply_plugin)
        assert.are.equal(1, ctx.launcher_opens)
        assert.is_true(touch_menu.opened_launcher)
    end)

    it("adds and removes the Controls tab live with the remembered menu context", function()
        local features = _G.ZEN_SPEC_PLUGIN.config.features
        local ReaderMenu = require("apps/reader/modules/readermenu")
        for _i, case in ipairs({ { ctx.FileManagerMenu, true }, { ReaderMenu, false } }) do
            local menu = { tab_item_table = {} }
            case[1].setUpdateItemTable(menu)
            local function ids()
                local out = {}
                for _j, tab in ipairs(menu.tab_item_table) do out[#out + 1] = tab.id end
                return out
            end
            menu.tab_item_table[#menu.tab_item_table + 1] = { id = "zen_ui" }
            assert.are.same({ "quicksettings", "zen_ui" }, ids())

            features.quick_settings = false
            ctx.State.quick_settings.syncTab(menu)
            assert.are.same({ "zen_ui" }, ids())

            features.quick_settings = true
            ctx.State.quick_settings.syncTab(menu)
            assert.are.same({ "quicksettings", "zen_ui" }, ids())
            assert.are.equal(case[2], menu.tab_item_table[1]._zen_quick_settings_library)
        end
    end)

    it("preserves the Settings and Home pair when restoring the Launcher tab", function()
        local plugin = _G.ZEN_SPEC_PLUGIN
        plugin.config.features.app_launcher = true
        _G.ZEN_SPEC_PLUGIN = nil
        local ReaderMenu = require("apps/reader/modules/readermenu")
        for _i, Menu in ipairs({ ctx.FileManagerMenu, ReaderMenu }) do
            Menu.onShowMenu = function(self) return self.tab_item_table end
        end
        ctx.apply_launcher(plugin)

        for _i, Menu in ipairs({ ctx.FileManagerMenu, ReaderMenu }) do
            for _j, case in ipairs({
                {
                    { "quicksettings", "zen_ui", "zen_library_home" },
                    { "quicksettings", "app_launcher", "zen_ui", "zen_library_home" },
                },
                {
                    { "zen_ui", "zen_library_home" },
                    { "app_launcher", "zen_ui", "zen_library_home" },
                },
                {
                    { "zen_library_home", "zen_ui", "quicksettings" },
                    { "zen_library_home", "zen_ui", "app_launcher", "quicksettings" },
                },
                {
                    { "zen_library_home", "zen_ui" },
                    { "zen_library_home", "zen_ui", "app_launcher" },
                },
            }) do
                local menu = setmetatable({ tab_item_table = {} }, { __index = Menu })
                for _k, id in ipairs(case[1]) do
                    menu.tab_item_table[#menu.tab_item_table + 1] = { id = id }
                end
                local actual = {}
                for _k, tab in ipairs(menu:onShowMenu()) do actual[#actual + 1] = tab.id end
                assert.are.same(case[2], actual)
            end
        end
    end)

    it("opens the same optional Launcher pages from Controls and the menu tab", function()
        local plugin = _G.ZEN_SPEC_PLUGIN
        plugin.ui = { file_chooser = {} }
        _G.ZEN_SPEC_PLUGIN = nil
        local ReaderMenu = require("apps/reader/modules/readermenu")
        for _i, Menu in ipairs({ ctx.FileManagerMenu, ReaderMenu }) do
            Menu.onShowMenu = function(self) return self.tab_item_table end
        end
        ctx.apply_launcher(plugin)
        local ReaderUI = require("apps/reader/readerui")
        local PagePlan = require("modules/interface/app_launcher/page_plan")
        local cfg = {
            show_book_switcher = true,
            book_switcher_reader_only = true,
        }
        for _i, case in ipairs({
            { ReaderMenu, { document = { file = "/books/current.epub" } }, {
                { kind = "book_switcher" }, { kind = "buttons", index = 1 },
            } },
            { ctx.FileManagerMenu, false, { { kind = "buttons", index = 1 } } },
        }) do
            ReaderUI.instance = case[2] or nil
            plugin.config.features.app_launcher = true
            plugin.config.quick_settings.show_buttons.launcher = false
            local menu = setmetatable({ tab_item_table = {} }, { __index = case[1] })
            menu:setUpdateItemTable()
            local launcher
            for _j, tab in ipairs(menu.tab_item_table) do
                if tab.id == "app_launcher" then launcher = tab end
            end
            local controls = {
                item_table = { id = "quicksettings" },
                tab_item_table = menu.tab_item_table,
                updateItems = function() end,
            }
            assert.is_true(ctx.State.quick_settings.activate("launcher", controls))
            assert.are.equal(launcher, controls.item_table)
            assert.are.same(case[3], PagePlan.build(1, cfg,
                controls.item_table._zen_app_launcher_library))

            plugin.config.features.app_launcher = false
            controls.item_table = { id = "quicksettings" }
            controls.tab_item_table = {}
            assert.is_true(ctx.State.quick_settings.activate("launcher", controls))
            assert.are.same(case[3], PagePlan.build(1, cfg,
                controls.item_table._zen_app_launcher_library))

            plugin.config.features.app_launcher = true
            plugin.config.quick_settings.show_buttons.launcher = true
            menu:setUpdateItemTable()
            for _j, tab in ipairs(menu:onShowMenu()) do
                assert.are_not.equal("app_launcher", tab.id)
            end
            controls.item_table = { id = "quicksettings" }
            controls.tab_item_table = menu.tab_item_table
            assert.is_true(ctx.State.quick_settings.activate("launcher", controls))
            assert.are.equal("app_launcher", controls.item_table.id)
            assert.are.same(case[3], PagePlan.build(1, cfg,
                controls.item_table._zen_app_launcher_library))
        end
    end)

    it("places the shared status row like Controls and reserves space on every Launcher page", function()
        local plugin = _G.ZEN_SPEC_PLUGIN
        plugin.config.features.app_launcher = true
        ctx.apply_launcher(plugin)
        local Widget = require("ui/widget/container/centercontainer")
        local TextWidget = require("ui/widget/textwidget")
        local original_new = TextWidget.new
        TextWidget.new = function(self, values)
            local widget = original_new(self, values)
            widget.free = function() end
            return widget
        end
        require("device").screen.getHeight = function() return 600 end
        local cfg = {
            entries = {},
            show_book_switcher = true,
            page_order = { "buttons", "book_switcher" },
        }
        for index = 1, 18 do
            cfg.entries[index] = { type = "folder", label = "Folder", children = {} }
        end
        local Model = require("modules/interface/app_launcher/model")
        Model.ensure = function() return cfg end
        Model.enabled_entries = function(entries) return entries end
        Model.display_label = function(entry) return entry.label end
        Model.find_by_id = function() return nil, nil, cfg.entries[1] end
        local content_height
        require("modules/interface/app_launcher/book_switcher_page").build = function(opts)
            content_height = opts.height
            return Widget:new{ width = opts.width, height = opts.height },
                { buttons = {}, layout_rows = {} }
        end
        local status_row = Widget:new{ width = 600, height = 32 }
        local status_enabled = true
        require("common/core/shared_state").get = function(owner, key)
            assert.are.equal(plugin, owner)
            if key == "buildStatusRow" then
                return function(width, opts)
                    assert.are.equal(600, width)
                    assert.are.same({ padding = 6, font_name = "x_smallinfofont" }, opts)
                    return status_enabled and status_row or nil
                end
            end
        end
        local menu = {}
        ctx.FileManagerMenu.setUpdateItemTable(menu)
        local controls_menu = { item_width = 600 }
        local controls = menu.tab_item_table[1].panel(controls_menu)
        assert.are.equal(8, controls[1].width)
        assert.are.equal(status_row, controls[2])
        local controls_status = controls_menu._zen_panel_refs.status_row
        assert.are.equal(controls, controls_status.parent)
        assert.are.equal(status_row, controls[controls_status.index])
        assert.are.equal(status_row, controls_status.build())
        local launcher = ctx.State.build_app_launcher_preview
        for _i, enabled in ipairs({ true, false }) do
            status_enabled = enabled
            local button_pages = enabled and 2 or 1
            for page = 1, button_pages + 1 do
                local touch_menu = {
                    item_width = 600, height = 504, screen_size = { h = 600 },
                    bar = Widget:new{ height = 40 },
                    footer = Widget:new{ height = 40 },
                    footer_top_margin = Widget:new{ height = 8 },
                    _app_launcher_page = page,
                }
                local panel = menu.tab_item_table[2].panel(touch_menu)
                assert.are.equal(button_pages + 1, touch_menu._zen_panel_refs.page_num)
                if enabled then
                    assert.are.equal(controls[1].width, panel[1].width)
                    assert.are.equal(status_row, panel[2])
                    local status = touch_menu._zen_panel_refs.status_row
                    assert.are.equal(panel, status.parent)
                    assert.are.equal(status_row, panel[status.index])
                    assert.are.equal(status_row, status.build())
                else
                    assert.is_nil(touch_menu._zen_panel_refs.status_row)
                end
                if page > button_pages then
                    assert.are.equal(enabled and 376 or 416, content_height)
                end
            end
            cfg.entries = {}
            cfg.show_book_switcher = false
            local empty = launcher(600)
            assert.are.equal(enabled and status_row or "Launcher",
                enabled and empty[2] or empty[2].text)
            cfg.entries = {{ type = "folder", label = "Folder", children = {} }}
            local folder_menu = { item_width = 600, _app_launcher_folder_id = "folder" }
            local folder = menu.tab_item_table[2].panel(folder_menu)
            assert.are.equal(1, folder_menu._zen_panel_refs.page_num)
            if enabled then assert.are.equal(status_row, folder[2]) end
            for index = 2, 18 do
                cfg.entries[index] = { type = "folder", label = "Folder", children = {} }
            end
            cfg.show_book_switcher = true
        end

        -- The launcher sizes its own grid: columns round up against the 96dp
        -- target, cells stretch across the longest row, and rows fill before wrapping.
        -- The status-row stub above pins its own call contract at scale 1, so
        -- these grid scenarios exercise the button rows without the status row.
        require("common/core/shared_state").get = function() return nil end

        local function grid_menu()
            return {
                item_width = 600, height = 2000, screen_size = { h = 600 },
                bar = Widget:new{ height = 40 },
                footer = Widget:new{ height = 40 },
                footer_top_margin = Widget:new{ height = 8 },
                _app_launcher_page = 1,
            }
        end
        local function set_entries(count)
            cfg.entries = {}
            for index = 1, count do
                cfg.entries[index] = { type = "folder", label = "Folder", children = {} }
            end
        end

        -- Rounding down at the 96dp target is what dropped a fifth icon onto a
        -- row of its own while the Controls tab fitted all five.
        require("device").screen.scaleBySize = function(_self, value)
            return math.floor(value * 1.25)
        end
        set_entries(5)
        local packed = grid_menu()
        menu.tab_item_table[2].panel(packed)
        assert.are.equal(1, #packed._zen_panel_refs.layout_rows)
        assert.are.equal(5, #packed._zen_panel_refs.layout_rows[1])
        -- Every cell is 576/5 wide and the row fills the 10dp inset box.
        assert.are.equal(576 / 5, packed._zen_panel_refs.buttons[1].widget.width)

        -- Where only four columns fit, rows fill before wrapping: 4+1.
        require("device").screen.scaleBySize = function(_self, value)
            return math.floor(value * 1.5)
        end
        set_entries(5)
        local filled = grid_menu()
        menu.tab_item_table[2].panel(filled)
        local rows = filled._zen_panel_refs.layout_rows
        assert.are.equal(2, #rows)
        assert.are.equal(4, #rows[1])
        assert.are.equal(1, #rows[2])
        assert.are.equal(570 / 4, filled._zen_panel_refs.buttons[1].widget.width)

        -- A fixed items-per-row setting overrides the auto column count.
        cfg.columns = 3
        local fixed = grid_menu()
        menu.tab_item_table[2].panel(fixed)
        rows = fixed._zen_panel_refs.layout_rows
        assert.are.equal(2, #rows)
        assert.are.equal(3, #rows[1])
        assert.are.equal(2, #rows[2])
        cfg.columns = 0
    end)

    it("runs plugin menu and rotate holds from Controls and Launcher buttons", function()
        local plugin = _G.ZEN_SPEC_PLUGIN
        local target, holds = { key = "marked", method = "__menu_callback" }, {}
        local PluginScan = require("modules/interface/app_launcher/plugin_scan")
        PluginScan.exists = function() return true end
        PluginScan.hold = function(held, menu) holds[#holds + 1] = { plugin = held, menu = menu }; return true end

        local config = plugin.config.quick_settings
        config.custom_buttons = {{ id = "cb_1", type = "plugin", label = "Marked", plugin = target }}
        config.button_order, config.show_buttons.cb_1 = { "cb_1" }, true
        plugin.config.features.app_launcher = true
        ctx.apply_launcher(plugin)
        local Widget = require("ui/widget/container/centercontainer")
        local TextWidget = require("ui/widget/textwidget")
        local original_new = TextWidget.new
        TextWidget.new = function(self, values)
            local widget = original_new(self, values)
            widget.free = function() end
            return widget
        end
        local cfg = { entries = {
            { type = "plugin", label = "Marked", plugin = target },
            { type = "folder", label = "Folder", children = {} },
            { type = "quick_setting", label = "Rotate", quick_setting_id = "rotate" },
        } }
        local Model = require("modules/interface/app_launcher/model")
        Model.ensure = function() return cfg end
        Model.enabled_entries = function(entries) return entries end
        Model.display_label = function(entry) return entry.label end
        require("common/core/shared_state").get = function() return nil end
        require("device").screen.getHeight = function() return 600 end
        local menu = {}
        ctx.FileManagerMenu.setUpdateItemTable(menu)

        local controls = { item_width = 600 }
        menu.tab_item_table[1].panel(controls)
        controls._zen_panel_refs.buttons[1].hold_callback()
        local launcher = {
            item_width = 600, height = 2000, screen_size = { h = 600 },
            bar = Widget:new{ height = 40 }, footer = Widget:new{ height = 40 },
            footer_top_margin = Widget:new{ height = 8 }, _app_launcher_page = 1,
        }
        menu.tab_item_table[2].panel(launcher)
        local tiles = launcher._zen_panel_refs.buttons
        assert.is_true(tiles[1].hold_callback())
        assert.is_nil(tiles[2].hold_callback)
        local picker
        require("ui/uimanager").show = function(_self, widget) picker = widget end
        ZenSpec.replace("ui/widget/buttondialog", { new = function(_self, values) return values end })
        ZenSpec.replace("common/ui/library_button_font", function(rows) return rows end)
        assert.is_true(tiles[3].hold_callback())
        assert.are.equal(4, #picker.buttons)

        assert.are.equal(2, #holds)
        assert.are.equal(target, holds[1].plugin)
        assert.are.equal(controls, holds[1].menu)
        assert.are.equal(target, holds[2].plugin)
        assert.are.equal(launcher, holds[2].menu)
    end)

    it("rotates once by a held choice without changing the tap action", function()
        local Screen = require("device").screen
        local UIManager = require("ui/uimanager")
        local config = _G.ZEN_SPEC_PLUGIN.config.quick_settings
        local shown, closed, closes, modes = nil, nil, 0, {}
        Screen.getRotationMode = function() return Screen.DEVICE_ROTATED_UPRIGHT end
        UIManager.show = function(_self, widget) shown = widget end
        UIManager.close = function(_self, widget) closed = widget end
        UIManager.broadcastEvent = function(_self, event)
            assert.are.equal("SetRotationMode", event.name)
            modes[#modes + 1] = event.args[1]
        end
        ZenSpec.replace("ui/widget/buttondialog", { new = function(_self, values) return values end })
        ZenSpec.replace("common/ui/library_button_font", function(rows) return rows end)
        config.rotate_action = "90"
        local saves = ctx.save_calls
        local touch_menu = { closeMenu = function() closes = closes + 1 end }

        assert.is_true(ctx.State.quick_settings.hold("rotate", touch_menu))
        local labels = {}
        assert.are.equal("Rotate", shown.title)
        for _i, row in ipairs(shown.buttons) do labels[_i] = #row == 1 and row[1].text end
        assert.are.same({ "Cycle", "90°", "180°", "270°" }, labels)

        shown.buttons[3][1].callback()
        assert.are.equal(shown, closed)
        assert.are.equal(1, closes)
        assert.are.same({ Screen.DEVICE_ROTATED_UPSIDE_DOWN }, modes)
        assert.are.equal("90", config.rotate_action)
        assert.are.equal(saves, ctx.save_calls)

        assert.is_true(ctx.State.quick_settings.activate("rotate", touch_menu))
        assert.are.same({ Screen.DEVICE_ROTATED_UPSIDE_DOWN, Screen.DEVICE_ROTATED_CLOCKWISE }, modes)
    end)

    it("runs independently configured folder and tag destination buttons", function()
        local config = _G.ZEN_SPEC_PLUGIN.config.quick_settings
        config.custom_buttons = {
            { id = "cb_1", type = "folder", folder = "/library/Fiction",
                label = "Fiction", icon = "tab_folder" },
            { id = "cb_2", type = "folder", folder = "/library/Nonfiction",
                label = "Nonfiction", icon = "tab_folder" },
            { id = "cb_3", type = "tag", tag = "Science",
                label = "Science", icon = "tab_tags" },
        }
        local closes = 0
        local touch_menu = {
            closeMenu = function() closes = closes + 1 end,
            updateItems = function() end,
            item_table = { panel = true },
        }

        assert.is_true(ctx.State.quick_settings.activate("cb_1", touch_menu))
        assert.is_true(ctx.State.quick_settings.activate("cb_2", touch_menu))
        assert.is_true(ctx.State.quick_settings.activate("cb_3", touch_menu))

        assert.are.equal(3, closes)
        assert.are.same(config.custom_buttons, ctx.destination_entries)
    end)
end)
