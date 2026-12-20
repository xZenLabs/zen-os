-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

describe("Quickstart menu tour", function()
    local saved_modules
    local scheduled
    local shown
    local coachmark_specs
    local gettext_inputs
    local menu
    local touch_menu
    local zen_dimen
    local zen_settings_dimen
    local plugin
    local settings_page
    local koreader_dimen
    local settings_open_options

    local module_names = {
        "apps/filemanager/filemanager",
        "modules/onboarding/tours/menu_coachmark",
        "modules/onboarding/tours/menu_tour",
        "gettext",
        "ui/uimanager",
        "modules/settings/page",
    }

    local function run_next_scheduled()
        local task = table.remove(scheduled, 1)
        assert.is_table(task)
        assert.are.equal(0.1, task.delay)
        task.callback()
    end

    local function run_until_shown()
        for _i = 1, 10 do
            if #shown > 0 then return end
            run_next_scheduled()
        end
        assert.fail("menu tour coachmark was not shown")
    end

    before_each(function()
        saved_modules = {}
        for _i, name in ipairs(module_names) do
            saved_modules[name] = package.loaded[name]
        end

        scheduled = {}
        shown = {}
        coachmark_specs = {}
        gettext_inputs = {}
        settings_open_options = nil

        ZenSpec.replace("gettext", function(text)
            gettext_inputs[#gettext_inputs + 1] = text
            return text
        end)
        ZenSpec.fake("ui/uimanager", {
            scheduleIn = function(_self, delay, callback)
                scheduled[#scheduled + 1] = { delay = delay, callback = callback }
            end,
            show = function(_self, widget)
                shown[#shown + 1] = widget
            end,
        })

        local Coachmark = {}
        function Coachmark:new(spec)
            coachmark_specs[#coachmark_specs + 1] = spec
            return spec
        end
        ZenSpec.replace("modules/onboarding/tours/menu_coachmark", Coachmark)

        zen_dimen = { w = 64, h = 64 }
        zen_settings_dimen = { w = 48, h = 48 }
        local other_button_dimen = { x = 18, y = 90, w = 64, h = 64 }
        local other_tab_dimen = { x = 20, y = 10, w = 48, h = 48 }
        local quicksettings_tab_dimen = { x = 500, y = 10, w = 48, h = 48 }

        touch_menu = {
            closeMenu = function(self) self.closed = true end,
            updateItems = function(self, page)
                self.updated_page = page
            end,
            _zen_panel_refs = {
                buttons = {
                    { id = "sleep", widget = { dimen = other_button_dimen } },
                    { id = "zen", widget = { dimen = zen_dimen } },
                    { id = "wifi", widget = { dimen = { x = 170, y = 90, w = 64, h = 64 } } },
                },
            },
            bar = {
                icon_widgets = {
                    { dimen = other_tab_dimen },
                    {
                        dimen = { x = 390, y = 4, w = 104, h = 60 },
                        image = { dimen = zen_settings_dimen },
                    },
                    { dimen = quicksettings_tab_dimen },
                },
            },
        }

        local tabs = {
            { id = "history" },
            { id = "zen_ui" },
            { id = "quicksettings" },
        }
        menu = {
            setUpdateItemTable = function(self)
                self.set_update_calls = (self.set_update_calls or 0) + 1
                self.tab_item_table = tabs
            end,
            onShowMenu = function(self, tab_index)
                self.show_calls = (self.show_calls or 0) + 1
                self.opened_tab_index = tab_index
                touch_menu.tab_item_table = self.tab_item_table
                touch_menu.cur_tab = tab_index
                self.menu_container = { touch_menu }
            end,
        }

        plugin = {
            config = {
                _meta = { quickstart_menu_tour_pending = true },
            },
            ui = { menu = menu },
            saveConfig = function(self)
                self.save_calls = (self.save_calls or 0) + 1
            end,
        }
        koreader_dimen = { w = 560, h = 64 }
        local koreader_item = { _zen_settings_root = "koreader" }
        settings_page = {
            item_table = { {}, {}, {}, {}, {}, {}, koreader_item, {} },
            item_group = {{ entry = koreader_item, _underline_container = { dimen = koreader_dimen } }},
            backToRootMenu = function(self) self.root_resets = (self.root_resets or 0) + 1 end,
            getPageNumber = function(_self, index) return math.ceil(index / 4) end,
            updateItems = function(self, selection) self.updated_selection = selection end,
            closeMenu = function(self) self._closed = true end,
        }
        ZenSpec.replace("modules/settings/page", {
            show = function(owner, opts)
                assert.are.equal(plugin, owner)
                settings_open_options = opts
                return settings_page
            end,
        })
        ZenSpec.replace("apps/filemanager/filemanager", { instance = { menu = menu } })
        ZenSpec.unload("modules/onboarding/tours/menu_tour")
    end)

    after_each(function()
        ZenSpec.unload("modules/onboarding/tours/menu_tour")
        for _i, name in ipairs(module_names) do
            package.loaded[name] = saved_modules[name]
        end
    end)

    it("waits for painted reordered targets and builds the two exact steps", function()
        require("modules/onboarding/tours/menu_tour").start(plugin)

        assert.are.equal(1, menu.set_update_calls)
        assert.are.equal(1, menu.show_calls)
        assert.are.equal(3, menu.opened_tab_index)
        assert.are.equal(0, #shown)
        assert.are.equal(1, #scheduled)

        run_next_scheduled()
        assert.are.equal(0, #shown)
        assert.are.equal(1, #scheduled)

        zen_dimen.x, zen_dimen.y = 94, 90
        zen_settings_dimen.x, zen_settings_dimen.y = 418, 10
        run_until_shown()

        assert.are.equal(1, #coachmark_specs)
        assert.are.equal(coachmark_specs[1], shown[1])
        assert.are.same({
            "Zen Mode is enabled. KOReader menus are hidden.",
            "Disable Zen Mode with this icon to adjust KOReader settings that aren’t available in Zen Settings.",
            "This does not disable ZenOS—it only shows or hides KOReader’s menus.",
            "This is Zen Settings. ZenOS settings/updates and common KOReader settings live here.",
            "Adjust KOReader settings here. These tabs were previously located in the top menu",
        }, gettext_inputs)
        assert.are.equal(2, #shown[1].steps)
        assert.are.same({
            text = "Zen Mode is enabled. KOReader menus are hidden.\n\n"
                .. "Disable Zen Mode with this icon to adjust KOReader settings "
                .. "that aren’t available in Zen Settings.\n\nThis does not disable "
                .. "ZenOS—it only shows or hides KOReader’s menus.",
            target = zen_dimen,
        }, shown[1].steps[1])
        assert.are.same({
            text = "This is Zen Settings. ZenOS settings/updates and common KOReader settings live here.",
            target = zen_settings_dimen,
        }, shown[1].steps[2])
    end)

    it("shows Zen Settings first without a Zen control, then opens and highlights KOReader", function()
        table.remove(touch_menu._zen_panel_refs.buttons, 2)
        zen_settings_dimen.x, zen_settings_dimen.y = 418, 10

        require("modules/onboarding/tours/menu_tour").start(plugin)
        run_until_shown()
        assert.are.same({{
            text = "This is Zen Settings. ZenOS settings/updates and common KOReader settings live here.",
            target = zen_settings_dimen,
        }}, shown[1].steps)
        shown[1].on_complete()

        assert.is_true(touch_menu.closed)
        assert.are.same({ path = {} }, settings_open_options)
        assert.are.equal(1, settings_page.root_resets)
        assert.are.equal(2, settings_page.page)
        assert.are.equal(1, settings_page.updated_selection)
        assert.is_true(plugin.config._meta.quickstart_menu_tour_pending)
        assert.is_nil(plugin.save_calls)
        run_next_scheduled()
        assert.are.equal(1, #shown)

        koreader_dimen.x, koreader_dimen.y = 20, 300
        run_next_scheduled()
        assert.are.same({{
            text = "Adjust KOReader settings here. These tabs were previously located in the top menu",
            target = koreader_dimen,
        }}, shown[2].steps)
        shown[2].on_complete()
        assert.is_false(plugin.config._meta.quickstart_menu_tour_pending)
        assert.are.equal(1, plugin.save_calls)
        assert.is_true(settings_page._closed)
        assert.is_nil(touch_menu.updated_page)
    end)

    it("closes settings before continuing to the reader tour without a Zen control", function()
        table.remove(touch_menu._zen_panel_refs.buttons, 2)
        zen_settings_dimen.x, zen_settings_dimen.y = 418, 10
        koreader_dimen.x, koreader_dimen.y = 20, 300
        plugin.config._meta.quickstart_reader_tour_pending = true
        local starts = 0
        menu._zen_start_reader_tour = function()
            assert.is_true(settings_page._closed)
            starts = starts + 1
        end

        require("modules/onboarding/tours/menu_tour").start(plugin)
        run_until_shown()
        shown[1].on_complete()
        assert.are.equal(0, starts)
        run_next_scheduled()
        shown[2].on_complete()
        assert.are.equal(1, starts)
    end)

    it("closes settings and keeps the tour pending when the KOReader coachmark is cancelled", function()
        table.remove(touch_menu._zen_panel_refs.buttons, 2)
        zen_settings_dimen.x, zen_settings_dimen.y = 418, 10
        koreader_dimen.x, koreader_dimen.y = 20, 300

        require("modules/onboarding/tours/menu_tour").start(plugin)
        run_until_shown()
        shown[1].on_complete()
        run_next_scheduled()
        shown[2].on_cancel()

        assert.is_true(settings_page._closed)
        assert.is_true(plugin.config._meta.quickstart_menu_tour_pending)
        assert.is_nil(plugin.save_calls)
        assert.are.equal(1, #scheduled)
        assert.are.equal(0.5, scheduled[1].delay)
    end)

    it("clears the pending marker and saves when the coachmark completes", function()
        zen_dimen.x, zen_dimen.y = 94, 90
        zen_settings_dimen.x, zen_settings_dimen.y = 418, 10

        require("modules/onboarding/tours/menu_tour").start(plugin)
        run_until_shown()
        shown[1].on_complete()

        assert.is_false(plugin.config._meta.quickstart_menu_tour_pending)
        assert.are.equal(1, plugin.save_calls)
        assert.are.equal(1, touch_menu.updated_page)

        local scheduled_before = #scheduled
        local shown_before = #shown
        local menu_shows_before = menu.show_calls
        require("modules/onboarding/tours/menu_tour").start(plugin)

        assert.are.equal(scheduled_before, #scheduled)
        assert.are.equal(shown_before, #shown)
        assert.are.equal(menu_shows_before, menu.show_calls)
        assert.are.equal(1, plugin.save_calls)
    end)

    it("starts the reader tour after the menu tour when a book is open", function()
        local reader_tour_starts = 0
        menu._zen_start_reader_tour = function()
            reader_tour_starts = reader_tour_starts + 1
        end
        plugin.config._meta.quickstart_reader_tour_pending = true
        zen_dimen.x, zen_dimen.y = 94, 90
        zen_settings_dimen.x, zen_settings_dimen.y = 418, 10

        require("modules/onboarding/tours/menu_tour").start(plugin)
        run_until_shown()
        shown[1].on_complete()

        assert.are.equal(1, reader_tour_starts)
    end)

    it("reuses an already-open menu instead of stacking another container", function()
        menu:setUpdateItemTable()
        menu.menu_container = { touch_menu }
        touch_menu.tab_item_table = menu.tab_item_table
        local quicksettings_switches = 0
        touch_menu.bar.icon_widgets[3].callback = function()
            quicksettings_switches = quicksettings_switches + 1
            touch_menu.cur_tab = 3
        end
        package.loaded["ui/uimanager"].isWidgetShown = function(_self, widget)
            return widget == menu.menu_container
        end

        require("modules/onboarding/tours/menu_tour").start(plugin)

        assert.are.equal(1, quicksettings_switches)
        assert.is_nil(menu.show_calls)
        assert.are.equal(1, #scheduled)
    end)

    it("forces Controls when the Launcher overrides the requested opening tab", function()
        local controls_switches = 0
        menu.onShowMenu = function(self, tab_index)
            self.show_calls = (self.show_calls or 0) + 1
            self.opened_tab_index = tab_index
            touch_menu.tab_item_table = self.tab_item_table
            touch_menu.cur_tab = 1
            touch_menu.switchMenuTab = function(t_self, index)
                controls_switches = controls_switches + 1
                t_self.cur_tab = index
            end
            self.menu_container = { touch_menu }
        end

        require("modules/onboarding/tours/menu_tour").start(plugin)

        assert.are.equal(3, menu.opened_tab_index)
        assert.are.equal(1, controls_switches)
        assert.are.equal(3, touch_menu.cur_tab)
        assert.are.equal(1, #scheduled)
    end)

    it("keeps the tour pending and schedules a retry when the coachmark is cancelled", function()
        zen_dimen.x, zen_dimen.y = 94, 90
        zen_settings_dimen.x, zen_settings_dimen.y = 418, 10

        require("modules/onboarding/tours/menu_tour").start(plugin)
        run_until_shown()
        shown[1].on_cancel()

        assert.is_true(plugin.config._meta.quickstart_menu_tour_pending)
        assert.is_nil(plugin.save_calls)
        assert.are.equal(1, #scheduled)
        assert.are.equal(0.5, scheduled[1].delay)
    end)

    it("leaves the tour pending for a reader torn down by a reload", function()
        plugin.ui.tearing_down = true

        assert.is_false(require("modules/onboarding/tours/menu_tour").start(plugin))

        assert.is_nil(menu.show_calls)
        assert.are.equal(0, #shown)
        assert.is_true(plugin.config._meta.quickstart_menu_tour_pending)
    end)

    it("does nothing unless the pending marker is exactly true", function()
        plugin.config._meta.quickstart_menu_tour_pending = nil

        require("modules/onboarding/tours/menu_tour").start(plugin)

        assert.is_nil(menu.set_update_calls)
        assert.is_nil(menu.show_calls)
        assert.are.equal(0, #scheduled)
        assert.are.equal(0, #shown)
        assert.is_nil(plugin.save_calls)
    end)
end)
