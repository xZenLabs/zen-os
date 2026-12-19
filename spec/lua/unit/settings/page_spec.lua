local State = require("common/core/state")
describe("Zen settings page", function()
    local Page
    local PageModule
    local saved_modules
    local shown_widgets, broadcasts
    local deferred_apply_flushes
    local translation_refreshes
    local saved_reader_settings

    local dependency_names = {
        "gettext",
        "ui/bidi",
        "ui/widget/menu",
        "ui/widget/container/framecontainer",
        "ui/font",
        "ui/widget/textwidget",
        "common/ui/color_text_widget",
        "ui/widget/infomessage",
        "ui/uimanager",
        "ffi/utf8proc",
        "util",
        "device",
        "ui/size",
        "ffi/blitbuffer",
        "ui/widget/inputdialog",
        "common/core/i18n",
        "common/ui/icon_menu_item",
        "common/ui/truncated_text_message",
        "modules/system/menu_top_swipe",
        "modules/settings/settings",
        "modules/settings/apply",
        "common/ui/zen_settings_titlebar",
        "apps/filemanager/filemanager",
        "apps/reader/readerui",
        "common/reader/themes",
        "common/core/dispatch",
        "modules/interface/bluetooth/bluetooth",
        "modules/settings/sections/reader_settings",
        "modules/settings/utils",
        "common/ui/zen_arrange_list",
    }

    local Menu = {}

    function Menu:extend(prototype)
        prototype = prototype or {}
        setmetatable(prototype, { __index = self })
        prototype.__index = prototype
        return prototype
    end

    function Menu:new(instance)
        instance = instance or {}
        setmetatable(instance, { __index = self })
        instance:init()
        return instance
    end

    function Menu:init()
        self.item_table_stack = {}
        self.perpage = 10
        self.page = self.item_table.current and self:getPageNumber(self.item_table.current) or 1
        self.title_bar = self.custom_title_bar
        self:updateItems(1)
    end

    function Menu:updateItems(select_number)
        self.last_select_number = select_number
        self.updated_item_tables = self.updated_item_tables or {}
        self.updated_item_tables[#self.updated_item_tables + 1] = self.item_table
    end

    function Menu:onTap()
        self.top_menu_taps = (self.top_menu_taps or 0) + 1
        return true
    end

    function Menu:onSwipe()
        self.top_menu_swipes = (self.top_menu_swipes or 0) + 1
        return true
    end

    function Menu:getPageNumber()
        return 1
    end

    function Menu.onCloseWidget() end

    before_each(function()
        saved_modules = {}
        shown_widgets, broadcasts = {}, {}
        deferred_apply_flushes = 0
        translation_refreshes = 0
        saved_reader_settings = G_reader_settings
        for _i, name in ipairs(dependency_names) do
            saved_modules[name] = package.loaded[name] or false
        end
        ZenSpec.replace("gettext", function(text) return text end)
        ZenSpec.replace("ui/bidi", { mirroredUILayout = function() return false end })
        ZenSpec.replace("ui/widget/menu", Menu)
        ZenSpec.replace("ui/widget/container/framecontainer", {
            new = function(_self, spec) return spec end,
        })
        ZenSpec.replace("ui/font", { getFace = function() end })
        ZenSpec.replace("ui/widget/textwidget", {
            new = function(_self, spec) return spec end,
        })
        ZenSpec.replace("common/ui/color_text_widget", {})
        ZenSpec.replace("ui/widget/infomessage", {
            new = function(_self, opts)
                opts.movable = {}
                return opts
            end,
        })
        ZenSpec.replace("ui/uimanager", {
            close = function() end,
            broadcastEvent = function(_self, event) broadcasts[#broadcasts + 1] = event.handler end,
            nextTick = function(_self, callback) callback() end,
            show = function(_self, widget) shown_widgets[#shown_widgets + 1] = widget end,
        })
        ZenSpec.replace("ffi/utf8proc", {
            lowercase = function(text) return text:lower() end,
        })
        ZenSpec.replace("util", { fixUtf8 = function(text) return text end })
        ZenSpec.replace("device", {
            hasColorScreen = function() return false end,
            screen = {
                getWidth = function() return 600 end,
                getHeight = function() return 800 end,
            },
        })
        ZenSpec.replace("ui/size", {
            line = { thin = 1 },
            padding = { small = 4 },
        })
        ZenSpec.replace("ffi/blitbuffer", { COLOR_LIGHT_GRAY = 1 })
        ZenSpec.replace("ui/widget/inputdialog", { init = function() end })
        ZenSpec.replace("common/core/i18n", {
            refresh = function()
                translation_refreshes = translation_refreshes + 1
            end,
        })
        ZenSpec.replace("common/ui/icon_menu_item", {
            getSettingsFontSize = function() return 18 end,
            getSettingsRowHeight = function() return 64 end,
            installMenuPatch = function() end,
        })
        ZenSpec.replace("modules/settings/settings", {
            build = function() return { sub_item_table = {} } end,
        })
        ZenSpec.replace("modules/settings/apply", {
            flush_deferred_on_settings_close = function()
                deferred_apply_flushes = deferred_apply_flushes + 1
            end,
        })
        ZenSpec.replace("apps/filemanager/filemanager", {
            instance = {
                menu = {
                    onShowMenu = function(self)
                        self.opened = (self.opened or 0) + 1
                    end,
                },
            },
        })
        ZenSpec.replace("common/ui/zen_settings_titlebar", {
            new = function(_self, opts)
                opts.setState = function(self, title, back_visible, search_visible)
                    self.title = title
                    self.back_visible = back_visible
                    self.search_visible = search_visible
                end
                opts.setQuery = function(self, query) self.query = query end
                opts.setAction = function(self, action) self.action = action end
                opts.collapseSearch = function(self)
                    self.search_collapsed = true
                end
                return opts
            end,
        })
        ZenSpec.unload("common/ui/truncated_text_message")
        ZenSpec.unload("common/reader/themes")
        ZenSpec.unload("modules/settings/page")
        PageModule = require("modules/settings/page")
        Page = PageModule.Page
    end)

    after_each(function()
        _G.G_reader_settings = saved_reader_settings
        State.settings_page = nil
        ZenSpec.unload("modules/settings/page")
        for _i, name in ipairs(dependency_names) do
            package.loaded[name] = saved_modules[name] or nil
        end
    end)

    local function make_page(items)
        items._zen_title = "Settings"
        return Page:new{
            title = "Settings",
            item_table = items,
            _root_items = items,
        }
    end

    it("repaints live Wi-Fi toggles on external network changes", function()
        local wifi_on = false
        local settings = make_page({{
            text = "Wi-Fi", checked_func = function() return wifi_on end,
        }})
        local UIManager = require("ui/uimanager")
        local top = settings
        UIManager.topdown_widgets_iter = function()
            local widgets = { top, { toast = true } }
            return function() return table.remove(widgets) end
        end
        local painted_states = {}
        UIManager.setDirty = function(_self, widget, refresh, region)
            assert.are.equal(settings, widget)
            assert.are.equal("ui", refresh)
            assert.are.equal(settings.dimen, region)
            painted_states[#painted_states + 1] = settings.item_table[1].checked_func()
        end

        wifi_on = true
        settings:onNetworkConnected()
        wifi_on = false
        settings:onNetworkDisconnected()
        wifi_on = true
        settings:onNetworkStateChanged()
        assert.are.same({ true, false, true }, painted_states)

        top = { covers_fullscreen = true }
        settings:onNetworkStateChanged()
        top = settings
        settings:closeMenu()
        settings:onNetworkStateChanged()
        assert.are.same({ true, false, true }, painted_states)
    end)

    it("loads the settings builder only when opening Settings", function()
        local name = "modules/settings/settings"
        local builder, preload = package.loaded[name], package.preload[name]
        local loads = 0
        package.loaded[name] = nil
        package.preload[name] = function()
            loads = loads + 1
            return builder
        end
        local ok, err = pcall(function()
            ZenSpec.unload("modules/settings/page")
            PageModule = require("modules/settings/page")
            assert.are.equal(0, loads)
            local page = PageModule.show({ config = {} })
            assert.are.equal(1, loads)
            assert.are.equal(page, shown_widgets[1])
        end)
        package.preload[name], package.loaded[name] = preload, builder
        assert.is_true(ok, err)
    end)

    it("shows no root back button, navigates submenus, and updates radio choices", function()
        local choice = "a"
        local radio = {
            text = "Choice B",
            radio = true,
            checked_func = function() return choice == "b" end,
            callback = function() choice = "b" end,
        }
        local library_items = { radio }
        local library = { text = "Library >", sub_item_table = library_items }
        local settings = make_page({ library })

        assert.is_false(settings.title_bar.back_visible)
        assert.is_true(settings.title_bar.search_visible)
        assert.is_true(settings.title_bar.title_full_width)
        assert.are.equal("Library", library._zen_display_text)
        assert.is_true(library._zen_has_submenu)

        settings.page = 2
        settings:onMenuSelect(library)
        assert.are.equal(1, settings.page)
        assert.are.equal("Library", settings.title_bar.title)
        assert.is_true(settings.title_bar.back_visible)
        assert.is_true(settings.title_bar.search_visible)

        settings:onMenuSelect(radio)
        assert.are.equal("b", choice)
        assert.is_true(radio.checked_func())

        settings:backToUpperMenu()
        assert.are.equal("Settings", settings.title_bar.title)
        assert.is_false(settings.title_bar.back_visible)
        assert.is_true(settings.title_bar.search_visible)
    end)

    it("returns from the font chooser to the page that opened it", function()
        local fonts = {
            { text = "Font A", menu_item_id = "a" },
            { text = "Font B", menu_item_id = "b" },
            open_on_menu_item_id_func = function() return "b" end,
        }
        local font = { text = "Font", sub_item_table = fonts }
        local reader = { text = "Reader", sub_item_table = { font } }
        local settings = make_page({ reader })
        settings.getPageNumber = function(_self, index) return index end

        settings.page = 3
        settings:onMenuSelect(reader)
        settings.page = 2
        settings:onMenuSelect(font)
        assert.are.equal(2, settings.page)
        settings.page = 6

        settings:backToUpperMenu()
        assert.are.equal(reader.sub_item_table, settings.item_table)
        assert.are.equal(2, settings.page)
        assert.is_nil(settings.itemnumber)
        settings:backToUpperMenu()
        assert.are.equal(settings._root_items, settings.item_table)
        assert.are.equal(3, settings.page)
    end)

    it("reopens the selected font page after closing Settings immediately", function()
        local get_page_number = Menu.getPageNumber
        Menu.getPageNumber = function(self, index)
            return math.ceil(math.min(index, #self.item_table) / self.perpage)
        end
        finally(function() Menu.getPageNumber = get_page_number end)
        local selected = 1
        local fonts = { open_on_menu_item_id_func = function() return selected end }
        for index = 1, 25 do
            local font_id = index
            fonts[index] = {
                text = "Font " .. index, menu_item_id = font_id, radio = true,
                checked_func = function() return selected == font_id end,
                callback = function() selected = font_id end,
            }
        end
        local font = { text = "Font", sub_item_table = fonts }
        local reader = { text = "Reader", sub_item_table = { font } }
        require("modules/settings/settings").build = function()
            return { sub_item_table = { reader } }
        end
        local plugin = { config = {} }
        local settings = PageModule.show(plugin)
        settings:onMenuSelect(reader)
        settings:onMenuSelect(font)
        settings:onMenuSelect(fonts[23])
        settings:closeMenu()

        local reopened = PageModule.show(plugin)
        assert.are.equal("Font", reopened.title_bar.title)
        assert.are.equal(2, #reopened.item_table_stack)
        assert.are.equal(23, reopened.itemnumber)
        assert.are.equal(3, reopened.page)
        assert.is_true(reopened.item_table[23].checked_func())
    end)

    it("honors disabled controls and resolves callback factories on each action", function()
        local active, taps, holds = false, 0, 0
        local item = {
            text = "Control", keep_menu_open = true,
            enabled_func = function() return active end,
            callback_func = function() return function() taps = taps + 1 end end,
            hold_callback_func = function() return function() holds = holds + 1 end end,
        }
        local settings = make_page({ item })
        settings:onMenuSelect(item)
        settings:onMenuHold(item)
        assert.are.equal(0, taps + holds)
        active = true
        settings:onMenuSelect(item)
        settings:onMenuHold(item)
        assert.are.equal(1, taps)
        assert.are.equal(1, holds)
    end)

    it("shows a header action only at the settings root", function()
        local action = { text = "Update available" }
        local child = { text = "Child" }
        local root = {{ text = "Section", sub_item_table = { child } }}
        root._zen_header_action_func = function() return action end
        local settings = make_page(root)

        assert.are.equal(action, settings.title_bar.action)
        settings:onMenuSelect(root[1])
        assert.is_nil(settings.title_bar.action)
        settings:backToUpperMenu()
        assert.are.equal(action, settings.title_bar.action)
    end)

    it("toggles configurable submenu rows only from their outer switch", function()
        local active = false
        local callback_menu
        local date = {
            text = "Date",
            checked_func = function() return active end,
            checkmark_callback = function(touch_menu)
                callback_menu = touch_menu
                active = not active
            end,
            sub_item_table = {{ text = "MM/DD/YY" }},
            _zen_settings_control_bounds = { left = 0.75, right = 0.9 },
        }
        local settings = make_page({ date })

        settings:onMenuSelect(date, { x = 0.8 })
        assert.is_true(active)
        assert.are.equal(settings, callback_menu)
        assert.are.equal(settings._root_items, settings.item_table)

        settings:onMenuSelect(date, { x = 0.95 })
        assert.are.equal(date.sub_item_table, settings.item_table)
        assert.are.equal("Date", settings.title_bar.title)
    end)

    it("returns to the settings root on Back hold without forcing row focus", function()
        local detail = { text = "Detail", sub_item_table = {{ text = "Option" }} }
        local library = { text = "Library >", sub_item_table = { detail } }
        local settings = make_page({ library })

        settings:onMenuSelect(library)
        settings:onMenuSelect(detail)
        assert.are.equal("Detail", settings.title_bar.title)
        assert.is_function(settings.title_bar.back_hold_callback)

        settings.itemnumber = 2
        assert.are.same({}, broadcasts)
        settings.title_bar.back_hold_callback()

        -- Stacked subpages (Wi-Fi, Bluetooth, button mapping) close on this.
        assert.are.same({ "onCloseZenSettingsSubpages" }, broadcasts)
        assert.are.equal("Settings", settings.title_bar.title)
        assert.are.equal(settings._root_items, settings.item_table)
        assert.are.equal(0, #settings.item_table_stack)
        assert.is_false(settings.title_bar.back_visible)
        assert.is_true(require("modules/settings/page").backToRoot())
        settings:closeMenu()
        assert.are.equal(3, #broadcasts)
        assert.is_false(require("modules/settings/page").backToRoot())
        assert.is_nil(settings.itemnumber)
    end)

    it("goes back from submenus on an east swipe starting in the west 33 percent", function()
        local library = { text = "Library >", sub_item_table = {{ text = "Option" }} }
        local settings = make_page({ library })
        settings:onMenuSelect(library)

        assert.is_true(settings:onSwipe(nil, { direction = "east", pos = { x = 198 } }))
        assert.are.equal(settings._root_items, settings.item_table)

        assert.is_true(settings:onSwipe(nil, { direction = "east", pos = { x = 199 } }))
        assert.is_true(settings:onSwipe(nil, { direction = "west", pos = { x = 100 } }))
        assert.is_true(settings:onSwipe(nil, { direction = "east", pos = { x = 100 } }))
        assert.is_false(settings._closed)
        assert.are.equal(3, settings.top_menu_swipes)
    end)

    it("shows full truncated row text on hold while preserving explicit help", function()
        local plain = { text = "Plain setting" }
        local truncated = {
            text = "A setting label too long for its row",
            _zen_settings_text_truncated = true,
        }
        local help = { text = "Helped setting", help_text = "Helpful details" }
        local settings = make_page({ plain, truncated, help })
        settings.item_group = {
            {
                entry = truncated,
                _underline_container = { dimen = { x = 20, y = 300, w = 560, h = 64 } },
            },
        }

        assert.is_true(settings:onMenuHold(plain, true))
        assert.are.equal(0, #shown_widgets)

        assert.is_true(settings:onMenuHold(truncated, true))
        assert.are.equal(1, #shown_widgets)
        assert.are.equal("A setting label too long for its row", shown_widgets[1].text)
        assert.is_false(shown_widgets[1].show_icon)
        assert.are.same({ y = 296, h = 72 }, shown_widgets[1].movable.anchor)

        assert.is_true(settings:onMenuHold(help, true))
        assert.are.equal(2, #shown_widgets)
        assert.are.equal("Helpful details", shown_widgets[2].text)
    end)

    it("clears controls on opening in dark mode or on color screens without reflashing navigation", function()
        local Device = require("device")
        local refreshes = {}
        require("modules/settings/settings").build = function()
            return { sub_item_table = {{ text = "Interface", sub_item_table = {{ text = "Option" }} }} }
        end
        require("ui/uimanager").show = function(_self, widget, refresh)
            shown_widgets[#shown_widgets + 1] = widget
            refreshes[#refreshes + 1] = refresh
        end
        for _i, case in ipairs({
            { night = false, color = false, mode = "ui" },
            { night = true, color = false, mode = "full" },
            { night = false, color = true, mode = "full" },
            { night = true, color = true, mode = "full" },
        }) do
            Device.screen.night_mode = case.night
            Device.hasColorScreen = function() return case.color end
            local page = PageModule.show({ config = {} })
            assert.are.equal(_i, #refreshes)
            assert.are.equal(case.mode, refreshes[_i]())
            assert.are.equal(page, PageModule.show(page.plugin))
            page:onMenuSelect(page.item_table[1])
            page:backToUpperMenu()
            assert.are.equal(_i, #refreshes)
            page:closeMenu()
            assert.is_nil(refreshes[_i]())
        end
    end)

    it("reuses the active settings page", function()
        local plugin = { config = {} }
        local first = PageModule.show(plugin)
        local second = PageModule.show(plugin)

        assert.are.equal(first, second)
        assert.are.equal(1, #shown_widgets)
        assert.are.equal(1, translation_refreshes)

        first:closeMenu()
        local reopened = PageModule.show(plugin)
        assert.are_not.equal(first, reopened)
        assert.are.equal(2, #shown_widgets)
        assert.are.equal(2, translation_refreshes)
    end)

    it("uses the Zen settings page for a standalone root with an X", function()
        local plugin = { config = {} }
        local root = {{ text = "Health", mandatory = "75%", sub_item_table = {{ text = "Current capacity" }} }}
        local previous = PageModule.show(plugin)
        local page = PageModule.show(plugin, { title = "Battery", root_items = root })

        assert.is_false(previous._closed)
        assert.are.equal(page, State.settings_page)
        assert.are.equal(page, shown_widgets[2])
        assert.are.equal("zen_settings", page.name)
        assert.is_true(page.covers_fullscreen)
        assert.are.equal(root, page.item_table)
        assert.is_true(root[1]._zen_settings_row)
        assert.is_true(root[1]._zen_has_submenu)
        assert.is_false(page.title_bar.back_visible)
        assert.is_false(page.title_bar.search_visible)
        assert.is_function(page.title_bar.close_callback)

        page:onMenuSelect(root[1])
        assert.are.equal("Health", page.title_bar.title)
        assert.is_true(page.title_bar.back_visible)
        assert.is_false(page.title_bar.search_visible)
        page.title_bar.back_callback()
        assert.are.equal("Battery", page.title_bar.title)
        page.title_bar.close_callback()
        assert.is_true(page._closed)

        -- Settings underneath takes over again
        assert.is_false(previous._closed)
        assert.are.equal(previous, State.settings_page)
        local settings = PageModule.show(plugin)
        assert.are.equal(previous, settings)
        assert.are.equal("Settings", settings.title_bar.title)
        assert.is_true(settings.title_bar.search_visible)

        -- With no Settings underneath, a standalone page closes to nothing
        settings:closeMenu()
        local alone = PageModule.show(plugin, { title = "Battery", root_items = root })
        alone:closeMenu()
        assert.is_nil(State.settings_page)
        assert.are_not.equal(previous, PageModule.show(plugin))
    end)

    it("closes every arrange overlay without losing the deepest resume route", function()
        local restored_path
        require("modules/settings/settings").build = function()
            return {
                sub_item_table = {{
                    text = "Widgets",
                    keep_menu_open = true,
                    callback = function()
                        restored_path = PageModule.claimArrangeRoute().path
                    end,
                }},
            }
        end
        local plugin = { config = {} }
        local page = PageModule.show(plugin)
        local closed = {}
        local opener = { text = "Widgets", occurrence = 1 }
        local deepest_path = { "strip", "Controls", "Tabs", "To Be Read" }
        PageModule.noteArrangeRoute({ opener = opener, path = deepest_path })
        local lower_arrange = {
            _zen_arrange_close_all = function()
                closed[#closed + 1] = "lower"
                PageModule.noteArrangeRoute({
                    opener = opener,
                    path = { "strip", "Controls" },
                })
            end,
        }
        local upper_arrange = {
            _zen_arrange_close_all = function()
                closed[#closed + 1] = "upper"
                PageModule.noteArrangeRoute({
                    opener = opener,
                    path = { "strip", "Controls", "Tabs" },
                })
            end,
        }
        local UIManager = require("ui/uimanager")
        UIManager._window_stack = {
            { widget = page },
            { widget = lower_arrange },
            { widget = upper_arrange },
        }
        local orig_close = page.closeMenu
        page.closeMenu = function(self)
            closed[#closed + 1] = "settings"
            return orig_close(self)
        end

        assert.is_true(PageModule.closeActive())
        assert.are.same({ "upper", "lower", "settings" }, closed)
        assert.is_true(page._closed)
        UIManager._window_stack = nil

        PageModule.show(plugin)
        assert.are.same(deepest_path, restored_path)
    end)

    it("closes and restores a standalone nested arrange stack", function()
        local restored_path
        require("modules/settings/settings").build = function()
            return {
                sub_item_table = {{
                    text = "Home",
                    sub_item_table = {{
                        text = "Widgets",
                        keep_menu_open = true,
                        callback = function()
                            restored_path = PageModule.claimArrangeRoute().path
                        end,
                    }},
                }},
            }
        end
        local ok, standalone_resume = PageModule.rememberStandaloneArrangeRoute({
            { text = "Home", occurrence = 1 },
        }, "Widgets", { "strip" })
        assert.is_true(ok)
        assert.are.same({ "strip" }, standalone_resume.path)

        local opener = standalone_resume.opener
        local deepest_path = {
            "strip", "Controls", "Tabs", "to_be_read", "Order",
        }
        PageModule.noteArrangeRoute({ opener = opener, path = deepest_path })
        local closed = {}
        local UIManager = require("ui/uimanager")
        UIManager._window_stack = {
            { widget = {
                _zen_arrange_close_all = function()
                    closed[#closed + 1] = "strip"
                    PageModule.noteArrangeRoute({
                        opener = opener,
                        path = { "strip" },
                    })
                end,
            }},
            { widget = {
                _zen_arrange_close_all = function()
                    closed[#closed + 1] = "tabs"
                    PageModule.noteArrangeRoute({
                        opener = opener,
                        path = { "strip", "Controls", "Tabs" },
                    })
                end,
            }},
        }

        assert.is_true(PageModule.closeActive())
        assert.are.same({ "tabs", "strip" }, closed)
        UIManager._window_stack = nil

        PageModule.show({ config = {} })
        assert.are.same(deepest_path, restored_path)
    end)

    it("allows the underlying screen to repaint when a deferred page closes", function()
        local settings = make_page({})
        settings.invisible = true
        settings._deferred_arrange_parent = true

        settings:closeMenu()

        assert.is_false(settings.invisible)
        assert.is_nil(settings._deferred_arrange_parent)
    end)

    it("flushes deferred setting changes after closing", function()
        local settings = make_page({})

        settings:closeMenu()

        assert.are.equal(1, deferred_apply_flushes)
    end)

    it("refreshes the visible status bar and full screen before the first repaint after closing with X", function()
        local UIManager = require("ui/uimanager")
        local pending_refresh
        UIManager.nextTick = function(_self, callback) pending_refresh = callback end
        UIManager.unschedule = function(_self, callback)
            assert.are.equal(pending_refresh, callback)
            pending_refresh = nil
        end
        UIManager.close = function(_self, widget)
            local stack = UIManager._window_stack
            stack[#stack + 1] = { widget = widget }
            widget:onCloseWidget()
            table.remove(stack)
        end
        local fm = require("apps/filemanager/filemanager").instance
        local reader = {}
        ZenSpec.replace("apps/reader/readerui", { instance = reader })
        local refreshes = 0
        local full_refreshes = 0
        UIManager.setDirty = function(_self, widget, refresh, region)
            if widget == "all" then
                assert.are.equal("full", refresh)
                assert.is_nil(region)
                full_refreshes = full_refreshes + 1
            else
                assert.are.equal(reader, widget)
                assert.are.equal("ui", refresh)
                refreshes = refreshes + 1
            end
        end
        fm._updateStatusBar = function() refreshes = refreshes + 1 end

        UIManager._window_stack = { { widget = fm } }
        make_page({}).title_bar.close_callback()
        assert.are.equal(1, refreshes)
        assert.are.equal(1, full_refreshes)

        local group = { _zen_status_refresh = function()
            refreshes = refreshes + 1
        end }
        UIManager._window_stack = { { widget = fm }, { widget = group } }
        make_page({}).title_bar.close_callback()
        assert.are.equal(2, refreshes)
        assert.are.equal(2, full_refreshes)

        local home = { _zen_home_refresh_clock_widgets = function()
            refreshes = refreshes + 1
        end }
        UIManager._window_stack = { { widget = fm }, { widget = home }, { widget = { toast = true } } }
        make_page({}).title_bar.close_callback()
        assert.are.equal(3, refreshes)
        assert.are.equal(3, full_refreshes)

        UIManager._window_stack = { { widget = reader } }
        make_page({}).title_bar.close_callback()
        assert.are.equal(4, refreshes)
        assert.are.equal(4, full_refreshes)
        assert.is_nil(pending_refresh)
    end)

    it("flashes the themed reader immediately after settings leave the window stack", function()
        local UIManager = require("ui/uimanager")
        local reader = { document = {} }
        ZenSpec.replace("apps/reader/readerui", { instance = reader })
        local pending_refresh
        UIManager.nextTick = function(_self, callback) pending_refresh = callback end
        UIManager.unschedule = function(_self, callback)
            assert.are.equal(pending_refresh, callback)
            pending_refresh = nil
        end
        local settings = make_page({})
        UIManager._window_stack = { { widget = reader }, { widget = settings } }
        UIManager.close = function(_self, widget)
            widget:onCloseWidget()
            table.remove(UIManager._window_stack)
        end
        local flashes = 0
        ZenSpec.replace("common/reader/themes", {
            isActive = function() return true end,
            refreshFull = function(widget)
                assert.are.equal("all", widget)
                assert.are.equal(reader, UIManager._window_stack[#UIManager._window_stack].widget)
                flashes = flashes + 1
            end,
        })

        settings.title_bar.close_callback()
        assert.are.equal(1, flashes)
        assert.is_nil(pending_refresh)
        settings:closeMenu()
        assert.are.equal(1, flashes)
    end)

    it("skips the settings close refresh when quitting KOReader", function()
        local UIManager = require("ui/uimanager")
        UIManager.close = function(_self, widget) widget:onCloseWidget() end
        local reader = { document = {} }
        ZenSpec.replace("apps/reader/readerui", { instance = reader })
        ZenSpec.replace("common/reader/themes", {
            isActive = function() return true end,
            refreshFull = function() error("must not flash the reader when quitting") end,
        })
        UIManager.setDirty = function() error("must not refresh settings when quitting") end
        local fm = require("apps/filemanager/filemanager").instance
        fm._updateStatusBar = function() error("must not refresh the status bar when quitting") end

        for _i, top in ipairs({ fm, reader }) do
            UIManager._window_stack = { { widget = top } }
            local settings = make_page({})
            assert.is_true(settings:onExit())
            assert.is_true(settings._closed)
            assert.is_nil(State.settings_page)
        end
        assert.are.equal(2, deferred_apply_flushes)
    end)

    it("flashes the themed reader after settings have closed", function()
        _G.G_reader_settings = ZenSpec.memorySettings({ night_mode = true })
        local UIManager = require("ui/uimanager")
        local Screen = require("device").screen
        Screen.night_mode = true
        Screen.waveform_full = 2
        Screen.waveform_flashnight = 8
        local reader = { document = {}, show_parent = {} }
        ZenSpec.replace("apps/reader/readerui", { instance = reader })
        local plugin = {
            config = {
                features = { reader_themes = true },
                reader_themes = { dark_mode = "dark_graphite", light_mode = "light_tan" },
            },
        }
        local callback
        UIManager.nextTick = function(_self, action) callback = action end
        UIManager.setDirty = function() end
        local flashes = 0
        UIManager.forceRePaint = function()
            flashes = flashes + 1
            assert.are.equal(Screen.night_mode and 2 or 8, Screen.waveform_flashnight)
            local top = UIManager._window_stack[#UIManager._window_stack].widget
            assert.is_true(top == reader or top == reader.show_parent)
        end

        local function close_settings(top)
            local settings = make_page({})
            settings.plugin = plugin
            UIManager._window_stack = { { widget = reader }, { widget = settings } }
            local before_close = flashes
            local night_mode = Screen.night_mode
            settings:onCloseWidget()
            assert.are.equal(before_close, flashes)
            UIManager._window_stack = { { widget = top } }
            callback()
            assert.are.equal(8, Screen.waveform_flashnight)
            assert.are.equal(night_mode, Screen.night_mode)
        end

        close_settings(reader)
        assert.are.equal(1, flashes)
        close_settings(reader.show_parent)
        assert.are.equal(2, flashes)
        close_settings(require("apps/filemanager/filemanager").instance)
        assert.are.equal(2, flashes)
        plugin.config.features.reader_themes = false
        close_settings(reader)
        assert.are.equal(2, flashes)
        plugin.config.features.reader_themes = true
        plugin.config.reader_themes.dark_mode = "default"
        close_settings(reader)
        assert.are.equal(2, flashes)

        Screen.night_mode = false
        G_reader_settings:saveSetting("night_mode", false)
        close_settings(reader)
        assert.are.equal(3, flashes)
        ZenSpec.replace("apps/reader/readerui", { instance = nil })
        close_settings(reader)
        assert.are.equal(3, flashes)
    end)

    it("restores the last page for six seconds after closing", function()
        local original_time = os.time
        local now = 100
        rawset(os, "time", function() return now end)

        require("modules/settings/settings").build = function()
            local opds = { text = "Zen OPDS", sub_item_table = {{ text = "Mosaic" }} }
            return {
                sub_item_table = {
                    { text = "Extras", sub_item_table = { opds } },
                },
            }
        end

        local plugin = { config = {} }
        local first = PageModule.show(plugin)
        first:onMenuSelect(first.item_table[1])
        first:onMenuSelect(first.item_table[1])
        first:closeMenu()

        now = 106
        local shown_titles = {}
        local UIManager = require("ui/uimanager")
        UIManager.show = function(_self, widget)
            shown_titles[#shown_titles + 1] = widget.title_bar.title
            shown_widgets[#shown_widgets + 1] = widget
        end
        local restored = PageModule.show(plugin)
        assert.are.same({ "Zen OPDS" }, shown_titles)
        assert.are.equal("Zen OPDS", restored.title_bar.title)
        assert.are.equal(2, #restored.item_table_stack)
        assert.are.same({ restored.item_table }, restored.updated_item_tables)
        restored:closeMenu()

        now = 113
        local expired = PageModule.show(plugin)
        assert.are.equal("Settings", expired.title_bar.title)

        rawset(os, "time", original_time)
    end)

    it("restores settings-launched arrange pages generically", function()
        local restored_arrange_path

        require("modules/settings/settings").build = function()
            local widgets = {
                text = "Widgets",
                keep_menu_open = true,
                callback = function()
                    local route = PageModule.claimArrangeRoute()
                    if route.path[1] == "quotes" then
                        restored_arrange_path = route.path
                        require("ui/uimanager"):show({ title = "Quotes" })
                    else
                        PageModule.noteArrangeRoute({
                            opener = route.opener,
                            path = { "quotes" },
                        })
                    end
                end,
            }
            return {
                sub_item_table = {
                    {
                        text = "Extras",
                        sub_item_table = {
                            { text = "Stats", sub_item_table = { widgets } },
                        },
                    },
                },
            }
        end

        local plugin = { config = {} }
        local first = PageModule.show(plugin)
        first:onMenuSelect(first.item_table[1])
        first:onMenuSelect(first.item_table[1])
        first:onMenuSelect(first.item_table[1])
        first:closeMenu()

        shown_widgets = {}
        local refresh
        require("device").hasColorScreen = function() return true end
        require("ui/uimanager").show = function(_self, widget, mode)
            shown_widgets[#shown_widgets + 1] = widget
            if widget.name == "zen_settings" then refresh = mode end
        end
        local restored = PageModule.show(plugin)
        assert.are.equal("Stats", restored.title_bar.title)
        assert.are.same({ "quotes" }, restored_arrange_path)
        assert.are.equal(2, #shown_widgets)
        assert.are.equal(restored, shown_widgets[1])
        assert.is_true(shown_widgets[1].invisible)
        assert.is_nil(refresh())
        assert.are.equal("Quotes", shown_widgets[2].title)
    end)

    it("keeps highlight settings as the parent of newly opened and restored menu editors", function()
        local route
        require("device").isTouchDevice = function() return true end
        require("common/ui/icon_menu_item").decorate = function(item) return item end
        ZenSpec.replace("common/core/dispatch", {})
        ZenSpec.replace("modules/interface/bluetooth/bluetooth", { isAvailable = function() return false end })
        ZenSpec.replace("modules/settings/utils", {
            make_enable_feature_item = function(_feature, text) return { text = text } end,
        })
        ZenSpec.replace("common/ui/zen_arrange_list", {
            show = function()
                route = PageModule.claimArrangeRoute()
                PageModule.noteArrangeRoute(route)
            end,
        })
        ZenSpec.unload("modules/settings/sections/reader_settings")
        require("modules/settings/settings").build = function(plugin)
            return { sub_item_table = {{
                text = "Reader",
                sub_item_table = require("modules/settings/sections/reader_settings").build({
                    config = plugin.config, plugin = plugin, save_and_apply = function() end,
                }),
            }} }
        end
        local plugin = { config = { features = {}, reader_themes = {} } }
        local first = PageModule.show(plugin)
        assert.is_true(first:openPath({
            { key = "text", value = "Reader" },
            { key = "text", value = "Highlight / Lookup" },
            { key = "text", value = "Highlight" },
        }))
        first:onMenuSelect(first.item_table[1])
        assert.is_false(first._closed)
        assert.are.equal("Highlight", first.title_bar.title)
        assert.are.equal("Menu items", route.opener.text)
        first:closeMenu()

        local restored = PageModule.show(plugin)
        assert.is_false(restored._closed)
        assert.are.equal("Highlight", restored.title_bar.title)
        assert.are.equal(restored, route.deferred_parent)
        restored:backToUpperMenu()
        assert.are.equal("Highlight / Lookup", restored.title_bar.title)
        restored:backToUpperMenu()
        assert.are.equal("Reader", restored.title_bar.title)
        assert.is_false(restored._closed)
    end)

    it("restores a standalone widget-settings route from the top menu", function()
        local restored_arrange_path

        require("modules/settings/settings").build = function()
            local widgets = {
                text = "Widgets",
                keep_menu_open = true,
                callback = function()
                    local route = PageModule.claimArrangeRoute()
                    restored_arrange_path = route.path
                end,
            }
            return {
                sub_item_table = {
                    {
                        text = "Extras",
                        sub_item_table = {
                            { text = "Stats", sub_item_table = { widgets } },
                        },
                    },
                },
            }
        end

        assert.is_true(PageModule.rememberStandaloneArrangeRoute({
            { text = "Extras", occurrence = 1 },
            { text = "Stats", occurrence = 1 },
        }, "Widgets", { "trend_graph" }))

        local restored = PageModule.show({ config = {} })
        assert.are.equal("Stats", restored.title_bar.title)
        assert.are.same({ "trend_graph" }, restored_arrange_path)
    end)

    it("does not replay an arrange route while the settings page stays open", function()
        local opened_paths = {}

        require("modules/settings/settings").build = function()
            local buttons = {
                text = "Buttons",
                keep_menu_open = true,
                callback = function()
                    local route = PageModule.claimArrangeRoute()
                    opened_paths[#opened_paths + 1] = route.path
                    if #opened_paths == 1 then
                        PageModule.noteArrangeRoute({
                            opener = route.opener,
                            path = { "screenshot" },
                        })
                    end
                end,
            }
            return {
                sub_item_table = {
                    { text = "Controls", sub_item_table = { buttons } },
                },
            }
        end

        local page = PageModule.show({ config = {} })
        page:onMenuSelect(page.item_table[1])
        page:onMenuSelect(page.item_table[1])
        page:onMenuSelect(page.item_table[1])

        assert.are.same({}, opened_paths[1])
        assert.are.same({}, opened_paths[2])
    end)

    it("covers the underlying page when first opened", function()
        local settings = make_page({})

        assert.is_true(settings.covers_fullscreen)
        assert.is_nil(settings.title_bar.more_visible)
    end)

    it("restores the parent title when the parent table refreshes on back", function()
        local library = { text = "Library", sub_item_table = {{ text = "Layout" }} }
        local root = { library }
        root.needs_refresh = true
        root.refresh_func = function() return { library } end
        local settings = make_page(root)

        settings.page = 2
        settings:onMenuSelect(library)
        assert.are.equal("Library", settings.title_bar.title)
        settings.page = 3

        settings:backToUpperMenu()
        assert.are.equal("Settings", settings.title_bar.title)
        assert.are.equal(2, settings.page)
        assert.is_false(settings.title_bar.back_visible)
    end)

    it("searches every settings branch and navigates to a matching row", function()
        local timeout = { text = "Screen timeout" }
        local controls = { text = "Controls", sub_item_table = { timeout } }
        local library = {
            text = "Library",
            sub_item_table = {{ text = "Items per page" }},
        }
        local settings = make_page({ controls, library })

        settings:onMenuSelect(library)
        settings:_onSearchChanged("screen")

        assert.is_true(settings._search_active)
        assert.are.equal(1, #settings.item_table)
        assert.are.equal("Screen timeout", settings.item_table[1].text)
        assert.are.equal("Controls", settings.item_table[1]._zen_settings_breadcrumb)

        settings:onMenuSelect(settings.item_table[1])
        assert.is_false(settings._search_active)
        assert.are.equal(controls.sub_item_table, settings.item_table)
        assert.are.equal("Controls", settings.title_bar.title)
        assert.is_true(settings.title_bar.search_collapsed)
        assert.are.equal(1, settings.itemnumber)
    end)

    it("does not build dynamic menus while typing a settings search", function()
        local native_builds = 0
        local settings = make_page({
            {
                text = "KOReader",
                sub_item_table_func = function()
                    native_builds = native_builds + 1
                    return {{ text = "Native child" }}
                end,
            },
            { text = "Other", sub_item_table = {{ text = "Zen child" }} },
        })

        settings:_onSearchChanged("Zen child")
        assert.are.equal(0, native_builds)
        assert.are.equal("Zen child", settings.item_table[1].text)

        settings:_onSearchChanged("KOReader")
        assert.are.equal(0, native_builds)
        assert.is_true(settings.item_table[1]._zen_has_submenu)
        settings:onMenuSelect(settings.item_table[1])
        assert.are.equal(1, native_builds)
        assert.are.equal("Native child", settings.item_table[1].text)
    end)

    it("searches sections built on entry as if they were built up front", function()
        local function tree(lazy)
            local builds = 0
            local function section(text, children)
                local item = { text = text }
                local function build()
                    builds = builds + 1
                    return children()
                end
                if lazy then
                    item.sub_item_table_func, item._zen_settings_section = build, true
                else
                    item.sub_item_table = build()
                end
                return item
            end
            local items = {
                section("Library", function()
                    return { { text = "Items per page" }, { text = "Covers", sub_item_table = { { text = "Cover size" } } } }
                end),
                section("Reader", function()
                    return { { text = "Page turns", help_text = "Covers taps and swipes" },
                        { text = "Hidden", show_func = function() return false end } }
                end),
                { text = "KOReader", sub_item_table_func = function() return { { text = "Native page" } } end },
            }
            return items, function() return builds end
        end
        local function results(settings, query)
            local found = {}
            for _i, row in ipairs(settings:_searchResults(query)) do
                found[#found + 1] = row.text .. " | " .. row._zen_settings_breadcrumb .. " | " .. tostring(row._zen_has_submenu)
            end
            return found
        end
        local eager = make_page((tree(false)))
        local lazy_items, builds = tree(true)
        local lazy = make_page(lazy_items)
        assert.are.equal(0, builds())

        for _i, query in ipairs({ "cover", "page", "hidden", "reader", "library", "native" }) do
            assert.are.same(results(eager, query), results(lazy, query), query)
        end
        assert.are.equal(2, builds()) -- once each, on the first search

        lazy:_onSearchChanged("cover size")
        lazy:onMenuSelect(lazy.item_table[1])
        assert.are.equal("Covers", lazy.title_bar.title)
        assert.are.equal("Cover size", lazy.item_table[1].text)
    end)

    it("indexes static labels without evaluating dynamic font labels", function()
        local label_calls = 0
        local font = {
            _zen_search_text = "Font",
            text_func = function()
                label_calls = label_calls + 1
                return "Font: custom"
            end,
            sub_item_table = {{ text = "Font face" }},
        }
        local settings = make_page({
            { text = "Library", sub_item_table = { font } },
        })

        settings:_onSearchChanged("Font face")
        assert.are.equal(0, label_calls)
        assert.are.equal("Font face", settings.item_table[1].text)
        settings:onMenuSelect(settings.item_table[1])
        assert.are.equal(0, label_calls)
        assert.are.equal("Font", settings._resume_path[2].text)
    end)

    it("hides gated settings from menus and search", function()
        local visible_plugin = { text = "Visible plugin", show_func = function() return true end }
        local hidden_plugin = { text = "Hidden plugin", show_func = function() return false end }
        local reader = {
            text = "Reader",
            sub_item_table = { visible_plugin, hidden_plugin },
        }
        local settings = make_page({
            { text = "Hidden root", show_func = function() return false end },
            reader,
        })

        assert.are.equal(1, #settings.item_table)
        assert.are.equal(reader, settings.item_table[1])
        settings:onMenuSelect(reader)
        assert.are.equal(1, #settings.item_table)
        assert.are.equal(visible_plugin, settings.item_table[1])

        settings:_onSearchChanged("plugin")
        assert.are.equal(1, #settings.item_table)
        assert.are.equal("Visible plugin", settings.item_table[1].text)
    end)

    it("does not run dynamic help actions while indexing settings", function()
        local help_calls = 0
        local custom_text = {
            text = "Custom text",
            help_text_func = function() help_calls = help_calls + 1 end,
        }
        local settings = make_page({
            { text = "Bottom status bar", sub_item_table = { custom_text } },
        })

        settings:_onSearchChanged("custom")

        assert.are.equal(0, help_calls)
        assert.are.equal(1, #settings.item_table)
        assert.are.equal("Custom text", settings.item_table[1].text)
    end)

    it("closes settings immediately when KOReader exits during a search", function()
        local settings = make_page({ { text = "Screen timeout" } })

        settings.title_bar.search_expanded = true
        settings:_onSearchChanged("screen")

        assert.is_true(settings:onExit())
        assert.is_true(settings._closed)
        assert.are.equal(1, deferred_apply_flushes)
    end)

    it("preserves submenu titles when filtering an already filtered table", function()
        local settings = make_page({})
        local item = { text = "Controls", sub_item_table = {
            { text = "Visible" },
            { text = "Hidden", show_func = function() return false end },
        } }
        settings:onMenuSelect(item)
        local filtered = settings:_resolveSubItems({ sub_item_table = settings.item_table })
        assert.are.equal("Controls", filtered._zen_title)
        assert.are.equal(1, #filtered)
    end)

    it("releases native selector views when navigating away during search", function()
        for _i, action in ipairs({ "root", "close", "result" }) do
            local released = 0
            local settings = make_page({{ text = "Other", sub_item_table = {{ text = "Option" }} }})
            settings:_openSubmenu({ text = "Selector" }, {
                { text = "Value" },
                _zen_on_leave = function() released = released + 1 end,
            })
            settings:_onSearchChanged("Other")
            if action == "root" then settings:backToRootMenu()
            elseif action == "close" then settings:closeMenu()
            else settings:onMenuSelect(settings.item_table[1]) end
            assert.are.equal(1, released)
        end
    end)

    it("collapses an empty search pill to an icon when opening a submenu", function()
        local controls = { text = "Controls", sub_item_table = {{ text = "Screen timeout" }} }
        local settings = make_page({ controls })

        settings:_onSearchChanged("control")
        settings:_onSearchChanged("")
        settings:onMenuSelect(controls)

        assert.are.equal("Controls", settings.title_bar.title)
        assert.is_true(settings.title_bar.search_visible)
        assert.is_true(settings.title_bar.search_collapsed)
    end)

    it("dispatches tap and hold input definitions and honors selected submenu IDs", function()
        local settings = Page:new{ item_table = {}, title = "Settings" }
        local inputs = {}
        function settings:onInput(input) inputs[#inputs + 1] = input end
        settings:onMenuSelect({ tap_input_func = function() return { title = "Tap input" } end, keep_menu_open = true })
        settings:onMenuHold({ hold_input = { title = "Hold input" } })
        assert.are.equal("Tap input", inputs[1].title)
        assert.are.equal("Hold input", inputs[2].title)
        local children = {
            { text = "First", menu_item_id = "first" },
            { text = "Selected", menu_item_id = "selected" },
            open_on_menu_item_id_func = function() return "selected" end,
        }
        settings:onMenuSelect({ text = "Choices", sub_item_table = children })
        assert.are.equal(2, settings.itemnumber)
    end)

    it("opens the KOReader menu from the physical Menu key", function()
        local settings = make_page({})
        local menu = require("apps/filemanager/filemanager").instance.menu

        assert.is_true(settings:onLeftButtonTap())
        assert.are.equal(1, menu.opened)
    end)

    it("keeps top-menu taps away from header controls and their edges", function()
        local settings = make_page({})
        settings.title_bar.search_button = { dimen = { x = 50, y = 10, w = 20, h = 24 } }
        settings.title_bar.close_button = { dimen = { x = 100, y = 10, w = 24, h = 24 } }

        assert.is_true(settings:onTap(nil, { pos = { x = 46, y = 20 } }))
        assert.is_true(settings:onTap(nil, { pos = { x = 85, y = 20 } }))
        assert.is_true(settings:onTap(nil, { pos = { x = 85, y = 0 } }))
        assert.is_nil(settings.top_menu_taps)
        assert.is_true(settings:onSwipe(nil, { pos = { x = 55, y = 20 } }))
        assert.are.equal(1, settings.top_menu_swipes)
    end)

    it("leaves unoccupied header space for the KOReader top menu", function()
        local settings = make_page({})
        settings.title_bar.close_button = { dimen = { x = 50, y = 10, w = 24, h = 24 } }

        assert.is_true(settings:onTap(nil, { pos = { x = 100, y = 10 } }))
        assert.is_true(settings:onSwipe(nil, { pos = { x = 100, y = 10 } }))
        assert.are.equal(1, settings.top_menu_taps)
        assert.are.equal(1, settings.top_menu_swipes)
    end)

    it("opens an arrange-only item from search", function()
        local opened = 0
        local home = {
            text = "Home",
            _zen_search_items_func = function()
                return {
                    {
                        text = "Quotes",
                        _zen_search_breadcrumb = "Home",
                        _zen_search_open = function() opened = opened + 1 end,
                    },
                }
            end,
        }
        local settings = make_page({ home })

        settings:_onSearchChanged("quotes")

        assert.are.equal(1, #settings.item_table)
        assert.are.equal("Quotes", settings.item_table[1].text)
        assert.are.equal("Home", settings.item_table[1]._zen_settings_breadcrumb)
        assert.is_true(settings.item_table[1]._zen_has_submenu)

        settings:onMenuSelect(settings.item_table[1])

        assert.are.equal(1, opened)
        assert.is_false(settings._search_active)
        assert.is_true(settings.title_bar.search_collapsed)
    end)

    it("searches KOReader's own settings from a per-menu cache and opens them in place", function()
        local saved_native = package.loaded["modules/interface/app_launcher/native_menu"]
        local saved_bridge = package.loaded["modules/settings/koreader_settings"]
        ZenSpec.replace("apps/reader/readerui", {})
        ZenSpec.unload("modules/interface/app_launcher/native_menu")
        ZenSpec.unload("modules/settings/koreader_settings")
        local ok, err = pcall(function()
            require("modules/settings/koreader_settings").install = function() end
            local NativeMenu = require("modules/interface/app_launcher/native_menu")
            local menu = require("apps/filemanager/filemanager").instance.menu
            local label_calls, font_builds, hidden_shown, screen_label = 0, 0, false, "Screen"
            local timeout = {
                text = "Screen timeout", help_text = "Sleep delay", keep_menu_open = true,
                callback = function() screen_label = "Display" end,
            }
            local function tabs()
                return {
                    {
                        id = "setting",
                        {
                            text_func = function()
                                label_calls = label_calls + 1
                                return screen_label
                            end,
                            sub_item_table = {
                                { text = "Rotation" },
                                timeout,
                                { text = "Hidden option", show_func = function() return hidden_shown end },
                            },
                        },
                        {
                            text = "Fonts",
                            sub_item_table_func = function()
                                font_builds = font_builds + 1
                                return {{ text = "Font face" }}
                            end,
                        },
                        {
                            text = "Locked",
                            enabled_func = function() return false end,
                            sub_item_table = {{ text = "Locked child" }},
                        },
                        { text = "Empty", sub_item_table_func = function() return {} end },
                    },
                    { id = "zen_ui", { text = "Injected option" } },
                }
            end
            menu.tab_item_table = tabs()
            local function new_page()
                return make_page({{
                    text = "KOReader",
                    _zen_settings_root = "koreader",
                    _zen_search_items_func = function() return NativeMenu.searchItems("KOReader") end,
                    sub_item_table_func = function() return NativeMenu.settingsItems("active") end,
                }})
            end
            local settings = new_page()

            settings:_onSearchChanged("sleep delay")
            assert.are.equal(1, #settings.item_table)
            assert.are.equal("Screen timeout", settings.item_table[1].text)
            assert.are.equal("KOReader › Settings › Screen", settings.item_table[1]._zen_settings_breadcrumb)
            assert.is_false(settings.item_table[1]._zen_has_submenu)
            settings:_onSearchChanged("font")
            assert.are.equal("Fonts", settings.item_table[1].text)
            assert.is_true(settings.item_table[1]._zen_has_submenu)
            assert.are.equal(0, font_builds)
            settings:_onSearchChanged("injected")
            assert.are.equal(0, #settings.item_table)
            settings:_onSearchChanged("hidden")
            assert.are.equal(0, #settings.item_table)

            -- Toggles drop the page index and new pages build their own; the native rows stay cached.
            hidden_shown = true
            settings._search_index = nil
            settings:_onSearchChanged("hidden")
            assert.are.equal(1, #settings.item_table)
            new_page():_onSearchChanged("screen")
            assert.are.equal(1, label_calls)
            menu.tab_item_table = tabs()
            new_page():_onSearchChanged("screen")
            assert.are.equal(2, label_calls)

            settings = new_page()
            settings:_onSearchChanged("timeout")
            settings:onMenuSelect(settings.item_table[1])
            assert.is_false(settings._search_active)
            assert.are.equal("Screen", settings.title_bar.title)
            assert.are.equal(3, #settings.item_table_stack)
            assert.are.equal(2, settings.itemnumber)
            assert.are.equal("Screen timeout", settings.item_table[2].text)

            -- A native action may rename rows, so the next search re-reads them.
            settings:onMenuSelect(settings.item_table[2])
            settings:_onSearchChanged("display")
            assert.are.equal("Display", settings.item_table[1].text)

            -- Disabled or empty submenus can't open, so their row is focused and painted instead.
            for _i, case in ipairs({ { "locked", 3 }, { "empty", 4 } }) do
                settings:_onSearchChanged(case[1])
                settings:onMenuSelect(settings.item_table[1])
                assert.are.equal("Settings", settings.title_bar.title)
                assert.are.equal(case[2], settings.itemnumber)
                assert.are.equal(settings.item_table, settings.updated_item_tables[#settings.updated_item_tables])
            end

            settings:_onSearchChanged("fonts")
            settings:onMenuSelect(settings.item_table[1])
            assert.are.equal(1, font_builds)
            assert.are.equal("Font face", settings.item_table[1].text)
        end)
        package.loaded["modules/interface/app_launcher/native_menu"] = saved_native
        package.loaded["modules/settings/koreader_settings"] = saved_bridge
        assert.is_true(ok, err)
    end)

    it("keeps native item tables stable for plugins that push submenus later", function()
        local owner = {}
        local saved_native = package.loaded["modules/interface/app_launcher/native_menu"]
        local saved_bridge = package.loaded["modules/settings/koreader_settings"]
        ZenSpec.replace("modules/interface/app_launcher/native_menu", {
            isSettingsOwner = function(candidate) return candidate == owner end,
        })
        ZenSpec.unload("modules/settings/koreader_settings")
        local ok, err = pcall(function()
            local Bridge = require("modules/settings/koreader_settings")
            local picker = {{ text = "Next page" }}
            local function push(menu)
                table.insert(menu.item_table_stack, menu.item_table)
                menu.item_table = picker
                menu:updateItems(1)
            end
            local deferred
            local device = {
                {
                    text = "Map a button…",
                    keep_menu_open = true,
                    callback = function(menu)
                        local at_start = menu.item_table
                        deferred = function()
                            if menu.item_table == at_start then push(menu) end
                        end
                    end,
                },
                {
                    text = "Button 1",
                    keep_menu_open = true,
                    sub_item_table_func = function()
                        return {{ text = "Change action…", keep_menu_open = true, callback = push }}
                    end,
                },
            }
            local settings = make_page(Bridge.copyItems({{
                text = "Device", sub_item_table_func = function() return device end,
            }}, owner, true))

            settings:onMenuSelect(settings.item_table[1])
            settings:onMenuSelect(settings.item_table[1])
            deferred()
            assert.are.equal(picker, settings.item_table)

            settings:backToUpperMenu()
            settings:onMenuSelect(settings.item_table[2])
            settings:onMenuSelect(settings.item_table[1])
            assert.are.equal(picker, settings.item_table)
        end)
        package.loaded["modules/interface/app_launcher/native_menu"] = saved_native
        package.loaded["modules/settings/koreader_settings"] = saved_bridge
        assert.is_true(ok, err)
    end)

end)
