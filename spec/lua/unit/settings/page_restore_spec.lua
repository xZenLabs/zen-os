-- Settings page: closing, the refresh after it, and restoring the last page.
describe("Zen settings page", function()
    local ctx = require("fixtures/settings_page")()

    it("closes every arrange overlay without losing the deepest resume route", function()
        local restored_path
        require("modules/settings/settings").build = function()
            return {
                sub_item_table = {{
                    text = "Widgets",
                    keep_menu_open = true,
                    callback = function()
                        restored_path = ctx.PageModule.claimArrangeRoute().path
                    end,
                }},
            }
        end
        local plugin = { config = {} }
        local page = ctx.PageModule.show(plugin)
        local closed = {}
        local opener = { text = "Widgets", occurrence = 1 }
        local deepest_path = { "strip", "Controls", "Tabs", "To Be Read" }
        ctx.PageModule.noteArrangeRoute({ opener = opener, path = deepest_path })
        local lower_arrange = {
            _zen_arrange_close_all = function()
                closed[#closed + 1] = "lower"
                ctx.PageModule.noteArrangeRoute({
                    opener = opener,
                    path = { "strip", "Controls" },
                })
            end,
        }
        local upper_arrange = {
            _zen_arrange_close_all = function()
                closed[#closed + 1] = "upper"
                ctx.PageModule.noteArrangeRoute({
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

        assert.is_true(ctx.PageModule.closeActive())
        assert.are.same({ "upper", "lower", "settings" }, closed)
        assert.is_true(page._closed)
        UIManager._window_stack = nil

        ctx.PageModule.show(plugin)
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
                            restored_path = ctx.PageModule.claimArrangeRoute().path
                        end,
                    }},
                }},
            }
        end
        local ok, standalone_resume = ctx.PageModule.rememberStandaloneArrangeRoute({
            { text = "Home", occurrence = 1 },
        }, "Widgets", { "strip" })
        assert.is_true(ok)
        assert.are.same({ "strip" }, standalone_resume.path)

        local opener = standalone_resume.opener
        local deepest_path = {
            "strip", "Controls", "Tabs", "to_be_read", "Order",
        }
        ctx.PageModule.noteArrangeRoute({ opener = opener, path = deepest_path })
        local closed = {}
        local UIManager = require("ui/uimanager")
        UIManager._window_stack = {
            { widget = {
                _zen_arrange_close_all = function()
                    closed[#closed + 1] = "strip"
                    ctx.PageModule.noteArrangeRoute({
                        opener = opener,
                        path = { "strip" },
                    })
                end,
            }},
            { widget = {
                _zen_arrange_close_all = function()
                    closed[#closed + 1] = "tabs"
                    ctx.PageModule.noteArrangeRoute({
                        opener = opener,
                        path = { "strip", "Controls", "Tabs" },
                    })
                end,
            }},
        }

        assert.is_true(ctx.PageModule.closeActive())
        assert.are.same({ "tabs", "strip" }, closed)
        UIManager._window_stack = nil

        ctx.PageModule.show({ config = {} })
        assert.are.same(deepest_path, restored_path)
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
        ctx.make_page({}).title_bar.close_callback()
        assert.are.equal(1, refreshes)
        assert.are.equal(1, full_refreshes)

        local group = { _zen_status_refresh = function()
            refreshes = refreshes + 1
        end }
        UIManager._window_stack = { { widget = fm }, { widget = group } }
        ctx.make_page({}).title_bar.close_callback()
        assert.are.equal(2, refreshes)
        assert.are.equal(2, full_refreshes)

        local home = { _zen_home_refresh_clock_widgets = function()
            refreshes = refreshes + 1
        end }
        UIManager._window_stack = { { widget = fm }, { widget = home }, { widget = { toast = true } } }
        ctx.make_page({}).title_bar.close_callback()
        assert.are.equal(3, refreshes)
        assert.are.equal(3, full_refreshes)

        UIManager._window_stack = { { widget = reader } }
        ctx.make_page({}).title_bar.close_callback()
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
        local settings = ctx.make_page({})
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
            local settings = ctx.make_page({})
            assert.is_true(settings:onExit())
            assert.is_true(settings._closed)
            assert.is_nil(ctx.State.settings_page)
        end
        assert.are.equal(2, ctx.deferred_apply_flushes)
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
            local settings = ctx.make_page({})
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
        local first = ctx.PageModule.show(plugin)
        first:onMenuSelect(first.item_table[1])
        first:onMenuSelect(first.item_table[1])
        first:closeMenu()

        now = 106
        local shown_titles = {}
        local UIManager = require("ui/uimanager")
        UIManager.show = function(_self, widget)
            shown_titles[#shown_titles + 1] = widget.title_bar.title
            ctx.shown_widgets[#ctx.shown_widgets + 1] = widget
        end
        local restored = ctx.PageModule.show(plugin)
        assert.are.same({ "Zen OPDS" }, shown_titles)
        assert.are.equal("Zen OPDS", restored.title_bar.title)
        assert.are.equal(2, #restored.item_table_stack)
        assert.are.same({ restored.item_table }, restored.updated_item_tables)
        restored:closeMenu()

        now = 113
        local expired = ctx.PageModule.show(plugin)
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
                    local route = ctx.PageModule.claimArrangeRoute()
                    if route.path[1] == "quotes" then
                        restored_arrange_path = route.path
                        require("ui/uimanager"):show({ title = "Quotes" })
                    else
                        ctx.PageModule.noteArrangeRoute({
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
        local first = ctx.PageModule.show(plugin)
        first:onMenuSelect(first.item_table[1])
        first:onMenuSelect(first.item_table[1])
        first:onMenuSelect(first.item_table[1])
        first:closeMenu()

        ctx.shown_widgets = {}
        local refresh
        require("device").hasColorScreen = function() return true end
        require("ui/uimanager").show = function(_self, widget, mode)
            ctx.shown_widgets[#ctx.shown_widgets + 1] = widget
            if widget.name == "zen_settings" then refresh = mode end
        end
        local restored = ctx.PageModule.show(plugin)
        assert.are.equal("Stats", restored.title_bar.title)
        assert.are.same({ "quotes" }, restored_arrange_path)
        assert.are.equal(2, #ctx.shown_widgets)
        assert.are.equal(restored, ctx.shown_widgets[1])
        assert.is_true(ctx.shown_widgets[1].invisible)
        assert.is_nil(refresh())
        assert.are.equal("Quotes", ctx.shown_widgets[2].title)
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
                route = ctx.PageModule.claimArrangeRoute()
                ctx.PageModule.noteArrangeRoute(route)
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
        local first = ctx.PageModule.show(plugin)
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

        local restored = ctx.PageModule.show(plugin)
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
                    local route = ctx.PageModule.claimArrangeRoute()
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

        assert.is_true(ctx.PageModule.rememberStandaloneArrangeRoute({
            { text = "Extras", occurrence = 1 },
            { text = "Stats", occurrence = 1 },
        }, "Widgets", { "trend_graph" }))

        local restored = ctx.PageModule.show({ config = {} })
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
                    local route = ctx.PageModule.claimArrangeRoute()
                    opened_paths[#opened_paths + 1] = route.path
                    if #opened_paths == 1 then
                        ctx.PageModule.noteArrangeRoute({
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

        local page = ctx.PageModule.show({ config = {} })
        page:onMenuSelect(page.item_table[1])
        page:onMenuSelect(page.item_table[1])
        page:onMenuSelect(page.item_table[1])

        assert.are.same({}, opened_paths[1])
        assert.are.same({}, opened_paths[2])
    end)
end)
