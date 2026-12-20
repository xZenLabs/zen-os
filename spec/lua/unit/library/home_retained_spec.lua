-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Home retained across Library, overlays and reading sessions.
describe("home data and book caches", function()
    local fx = require("fixtures/home_cache")()

    it("suspends retained Home without rebuilding it in the background", function()
        local Home, internals = fx.load_home()
        local UIManager = require("ui/uimanager")
        local rebuilds = 0
        local resumes = 0
        local menu = {
            _zen_home_focus_index = 2,
            _zen_home_focus_id = "stats_triplet",
            _zen_home_focus_key = "widget:stats_triplet",
            _zen_home_focus_suspended = true,
            _home_rebuild = function() rebuilds = rebuilds + 1 end,
            _zen_home_resume = function(self)
                resumes = resumes + 1
                self._zen_home_suspended = nil
                return true, "reused"
            end,
        }
        internals.set_home_menu(menu)
        UIManager._window_stack = { { widget = menu } }
        UIManager._dirty = { [menu] = "ui" }

        assert.is_true(Home.suspendActive())
        assert.is_true(menu._zen_home_suspended)
        assert.is_nil(menu._zen_home_focus_index)
        assert.is_nil(menu._zen_home_focus_id)
        assert.is_nil(menu._zen_home_focus_key)
        assert.is_nil(menu._zen_home_focus_suspended)
        assert.is_nil(UIManager._dirty[menu])
        assert.is_true(Home.rebuildActive())
        assert.are.equal(0, rebuilds)
        assert.is_true(menu._zen_home_needs_rebuild)
        assert.is_true(menu._zen_home_refresh_stats)
        assert.is_true(menu._zen_home_reload_config)

        assert.are.same({ true, "reused" }, { Home.resumeActive() })
        assert.are.equal(1, resumes)
    end)

    it("refreshes Home once on the next tick when book sources report changes", function()
        local Home, internals = fx.load_home()
        local UIManager = require("ui/uimanager")
        local ticks, resumes = {}, 0
        local orig_next_tick = UIManager.nextTick
        finally(function() UIManager.nextTick = orig_next_tick end)
        UIManager.nextTick = function(_self, callback) ticks[#ticks + 1] = callback end
        local menu = {
            _home_rebuild = function() error("refreshes through resume") end,
            _zen_home_resume = function(self)
                resumes = resumes + 1
                self._zen_home_needs_rebuild = nil
                return true, "rebuilt"
            end,
        }
        internals.set_home_menu(menu)
        UIManager._window_stack = { { widget = menu } }

        Home.sourcesChanged({ "/cloud/a.epub" })
        Home.sourcesChanged()
        assert.is_true(menu._zen_home_needs_rebuild)
        assert.are.equal(0, resumes)
        assert.are.equal(1, #ticks)
        ticks[1]()
        assert.are.equal(1, resumes)
        -- Scheduled again after the refresh.
        Home.sourcesChanged()
        assert.are.equal(2, #ticks)
    end)

    it("leaves Home's refresh for when it's shown again after book sources change", function()
        local Home, internals = fx.load_home()
        local UIManager = require("ui/uimanager")
        local menu = {
            _home_rebuild = function() error("Home is hidden") end,
            _zen_home_resume = function() error("Home is hidden") end,
        }
        local dialog = {}
        internals.set_home_menu(menu)
        UIManager._window_stack = { { widget = menu }, { widget = dialog } }

        Home.sourcesChanged({ "/cloud/a.epub" })
        assert.is_true(menu._zen_home_needs_rebuild)
        -- Resumed when the dialog closes.
        assert.is_true(menu._zen_home_needs_repaint)
    end)

    it("rebuilds Home when book sources change without naming books", function()
        local internals = select(2, fx.load_home())
        local UIManager = require("ui/uimanager")
        local menu = {
            _home_rebuild = function() error("Home is hidden") end,
            _zen_home_resume = function() error("Home is hidden") end,
        }
        internals.set_home_menu(menu)
        UIManager._window_stack = { { widget = menu }, { widget = {} } }

        require("common/books/book_sources").changed()
        assert.is_true(menu._zen_home_needs_rebuild)
    end)

    it("registers with the book sources, which tell whether Home is on top", function()
        local Home, internals = fx.load_home()
        local UIManager = require("ui/uimanager")
        local BookSources = require("common/books/book_sources")
        local menu = {}
        internals.set_home_menu(menu)
        UIManager._window_stack = { { widget = menu } }
        assert.is_true(BookSources.isHomeOnTop())
        UIManager._window_stack = { { widget = menu }, { widget = {} } }
        assert.is_false(BookSources.isHomeOnTop())

        -- Told of changes.
        local reports = {}
        local real = Home.sourcesChanged
        finally(function() Home.sourcesChanged = real end)
        Home.sourcesChanged = function(paths) reports[#reports + 1] = { paths = paths } end
        BookSources.changed({ "/cloud/a.epub" })
        BookSources.statusChanged()
        BookSources.historyChanged()
        assert.are.same({ { paths = { "/cloud/a.epub" } }, {}, {} }, reports)
    end)

    it("declines tag-strip navigation when Home has no book strip", function()
        local Home, internals = fx.load_home()
        internals.set_home_menu({ _zen_home_has_strip = false })

        assert.is_false(Home.showTagInStrip("Science"))
    end)

    it("refreshes a stale retained navbar before resuming Home", function()
        local Home, internals = fx.load_home()
        local UIManager = require("ui/uimanager")
        local order = {}
        local menu = {
            _zen_reinject_navbar = function()
                order[#order + 1] = "navbar"
            end,
            _zen_home_resume = function()
                order[#order + 1] = "resume"
                return true, "reused"
            end,
        }
        internals.set_home_menu(menu)
        UIManager._window_stack = { { widget = menu } }

        assert.is_true(Home.invalidateNavbar())
        assert.is_true(menu._zen_navbar_refresh_pending)
        assert.are.same({ true, "reused" }, { Home.resumeActive() })
        assert.are.same({ "navbar", "resume" }, order)
        assert.is_nil(menu._zen_navbar_refresh_pending)
    end)

    it("rebuilds an invalidated TBR strip after its settings overlay closes", function()
        local dirtied = {}
        local UIManager = {
            _window_stack = {},
            nextTick = function(_self, callback) callback() end,
            scheduleIn = function() end,
            setDirty = function(_self, widget, refresh)
                dirtied[#dirtied + 1] = { widget = widget, refresh = refresh }
            end,
            close = function(self, widget)
                for index = #self._window_stack, 1, -1 do
                    if self._window_stack[index].widget == widget then
                        table.remove(self._window_stack, index)
                        break
                    end
                end
            end,
        }
        ZenSpec.replace("ui/uimanager", UIManager)
        ZenSpec.unload("modules/library/home")

        local Home, internals = fx.load_home()
        local rebuilds = 0
        local resumes = 0
        local home = {
            _home_rebuild = function(self)
                rebuilds = rebuilds + 1
                self._zen_home_needs_rebuild = nil
                self._zen_home_reload_config = nil
            end,
            _zen_home_resume = function(self)
                resumes = resumes + 1
                self._zen_home_needs_repaint = nil
                self:_home_rebuild()
                UIManager:setDirty(self, "ui")
                return true, "rebuilt"
            end,
        }
        local settings = {}
        internals.set_home_menu(home)
        UIManager._window_stack = {
            { widget = home },
            { widget = settings },
        }

        Home.invalidateTBRCache()
        assert.are.equal(0, rebuilds)
        assert.is_true(home._zen_home_needs_rebuild)
        assert.is_true(home._zen_home_reload_config)
        assert.is_true(home._zen_home_needs_repaint)

        UIManager:close(settings)
        assert.are.equal(1, resumes)
        assert.are.equal(1, rebuilds)
        assert.are.same({ { widget = home, refresh = "ui" } }, dirtied)
    end)

    it("repaints Home after the last generic startup overlay closes", function()
        local closed = {}
        local dirtied = {}
        local UIManager = {
            _window_stack = {},
            nextTick = function(_self, callback) callback() end,
            scheduleIn = function() end,
            setDirty = function(_self, widget, refresh, region)
                dirtied[#dirtied + 1] = {
                    widget = widget,
                    refresh = refresh,
                    region = region,
                }
            end,
            close = function(self, widget, refresh, region)
                closed[#closed + 1] = {
                    widget = widget,
                    refresh = refresh,
                    region = region,
                }
                for index = #self._window_stack, 1, -1 do
                    if self._window_stack[index].widget == widget then
                        table.remove(self._window_stack, index)
                        break
                    end
                end
                return "closed"
            end,
        }
        ZenSpec.replace("ui/uimanager", UIManager)
        ZenSpec.unload("modules/library/home")

        local Home, internals = fx.load_home()
        local request_home_repaint = internals.request_home_repaint
        local resumes = 0
        local home = {
            _zen_home_resume = function(self)
                resumes = resumes + 1
                self._zen_home_needs_repaint = nil
                UIManager:setDirty(self, "ui")
                return true, "rebuilt"
            end,
        }
        local first_overlay = { invisible = true }
        local last_overlay = {}
        local passive_helper = { toast = true, invisible = true }
        local notification = { toast = true }
        local close_region = {}
        internals.set_home_menu(home)
        UIManager._window_stack = {
            { widget = home },
            { widget = first_overlay },
            { widget = last_overlay },
            { widget = passive_helper },
            { widget = notification },
        }

        assert.is_false(request_home_repaint(home, "partial"))
        assert.is_true(home._zen_home_needs_repaint)
        assert.are.equal("closed",
            UIManager:close(last_overlay, "flashui", close_region))
        assert.are.same({}, dirtied)

        assert.are.equal("closed",
            UIManager:close(first_overlay, "flashui", close_region))
        assert.are.same({
            { widget = last_overlay, refresh = "flashui", region = close_region },
            { widget = first_overlay, refresh = "flashui", region = close_region },
        }, closed)
        assert.are.same({
            { widget = home, refresh = "ui" },
        }, dirtied)
        assert.are.equal(1, resumes)
        assert.is_true(Home.isActiveOnTop())
        assert.are.equal(passive_helper, UIManager._window_stack[2].widget)
        assert.are.equal(notification, UIManager._window_stack[3].widget)
        assert.is_nil(home._zen_home_needs_repaint)
    end)

    it("does not reveal suspended or replaced Home views", function()
        local dirtied = {}
        local UIManager = {
            _window_stack = {},
            nextTick = function(_self, callback) callback() end,
            scheduleIn = function() end,
            setDirty = function(_self, widget, refresh)
                dirtied[#dirtied + 1] = { widget = widget, refresh = refresh }
            end,
            close = function(self, widget)
                for index = #self._window_stack, 1, -1 do
                    if self._window_stack[index].widget == widget then
                        table.remove(self._window_stack, index)
                        break
                    end
                end
            end,
        }
        ZenSpec.replace("ui/uimanager", UIManager)
        ZenSpec.unload("modules/library/home")

        local internals = select(2, fx.load_home())
        local request_home_repaint = internals.request_home_repaint
        local suspended_home = { _zen_home_suspended = true }
        local blocker = {}
        internals.set_home_menu(suspended_home)
        UIManager._window_stack = {
            { widget = suspended_home },
            { widget = blocker },
        }

        assert.is_false(request_home_repaint(suspended_home, "ui"))
        UIManager:close(blocker)
        assert.are.same({}, dirtied)
        assert.is_true(suspended_home._zen_home_needs_repaint)

        local replacement = {}
        local replacement_blocker = {}
        internals.set_home_menu(replacement)
        UIManager._window_stack = {
            { widget = suspended_home },
            { widget = replacement_blocker },
        }
        UIManager:close(replacement_blocker)
        assert.are.same({}, dirtied)
    end)

    it("requires retained Home to be raised before resuming it", function()
        local Home, internals = fx.load_home()
        local UIManager = require("ui/uimanager")
        local menu = {
            _home_rebuild = function() end,
            _zen_home_resume = function() return true, "reused" end,
        }
        internals.set_home_menu(menu)
        UIManager._window_stack = { { widget = {} } }

        assert.are.same({ false, "not_top" }, { Home.resumeActive() })
        UIManager._window_stack[#UIManager._window_stack + 1] = { widget = menu }
        assert.are.same({ true, "reused" }, { Home.resumeActive() })
    end)

    it("parks a built Home across a reading session and discards it only when forced", function()
        local Home, internals = fx.load_home()
        local UIManager = require("ui/uimanager")
        local closed = {}
        UIManager.close = function(_self, widget) closed[#closed + 1] = widget end
        local fm = {}
        local menu = { _zen_home_rebuild_rows = function() return true end }
        internals.set_home_menu(menu)
        UIManager._window_stack = { { widget = fm }, { widget = menu } }

        assert.is_true(Home.park())
        assert.are.same({ { widget = fm } }, UIManager._window_stack)
        assert.is_true(menu._zen_home_parked)
        assert.is_true(menu._zen_home_suspended)
        assert.is_true(menu._zen_navbar_refresh_pending)
        assert.is_false(Home.park())

        Home.closeAll() -- FileManager teardown while the reader opens
        assert.are.same({}, closed)
        assert.is_true(Home.hasActive())

        Home.discardParked() -- critical memory pressure (shutdown passes closeAll(true))
        assert.are.same({ menu }, closed)
        assert.is_false(Home.hasActive())
    end)

    it("does not park a Home that was never built", function()
        local Home, internals = fx.load_home()
        local menu = {}
        internals.set_home_menu(menu)
        require("ui/uimanager")._window_stack = { { widget = menu } }
        assert.is_false(Home.park())
        assert.is_nil(menu._zen_home_parked)
    end)

    it("defers queued Home cover work after Home is hidden", function()
        local scheduled = {}
        local extraction_calls = 0
        local UIManager = require("ui/uimanager")
        UIManager.scheduleIn = function(_self, delay, callback)
            scheduled[#scheduled + 1] = { delay = delay, callback = callback }
        end
        require("bookinfomanager").getBookInfo = function()
            return {
                title = "Alpha",
                cover_fetched = false,
                has_cover = false,
            }
        end
        require("bookinfomanager").isExtractingInBackground = function() return false end
        require("bookinfomanager").extractInBackground = function()
            extraction_calls = extraction_calls + 1
            return true
        end

        local Home, internals = fx.load_home()
        local menu = { _home_rebuild = function() end }
        internals.set_home_menu(menu)
        UIManager._window_stack = { { widget = menu } }
        local provider = Home.newDataProvider({ browser_cover_badges = {} }, {
            rows = {
                order = { "featured" },
                enabled = { featured = true },
                max_rows = 1,
            },
            modules = { featured = { default_source = { kind = "recent" } } },
        })

        provider:getFeaturedBook("recently_read", "default")
        assert.are.equal(0.3, scheduled[1].delay)
        UIManager._window_stack = { { widget = {} } }
        table.remove(scheduled, 1).callback()

        assert.are.equal(0, extraction_calls)
        assert.is_true(menu._zen_home_cover_rows_stale)
    end)
end)
