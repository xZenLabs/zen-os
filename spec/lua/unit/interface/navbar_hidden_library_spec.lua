-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Navbar: warming, revealing and validating the Library kept hidden behind Home.
describe("file browser navbar navigation", function()
    local ctx = require("fixtures/navbar_navigation")()

    it("idle-warms only the deferred Library listing while Home remains visible", function()
        local fm = ctx.make_instance()
        fm.file_chooser._zen_needs_full_listing = true
        fm.file_chooser._zen_warm_item_table = function(_, path)
            ctx.calls[#ctx.calls + 1] = "warm:" .. path
            return { { path = "/library/Book.epub" } },
                { cache = "disk_hit", items = 42 }
        end
        fm.file_chooser._zen_warm_cover_page = function(_, items, page)
            ctx.calls[#ctx.calls + 1] = "warm_covers:" .. tostring(page) .. ":" .. #items
            return true
        end
        local scheduled = {}
        ctx.UIManager.scheduleIn = function(_self, delay, callback)
            scheduled[#scheduled + 1] = { delay = delay, callback = callback }
        end
        ctx.calls = {}

        assert.is_true(ctx.State.navbar_open_tab("home"))
        local listing_warm
        for _i, entry in ipairs(scheduled) do
            if entry.delay == 0.9 then listing_warm = entry.callback end
        end
        assert.is_function(listing_warm)
        listing_warm()

        assert.are.same({ "home", "warm:/library", "warm_covers:1:1" }, ctx.calls)
        assert.are.equal("Hidden Library listing warmed", ctx.measurements[1].message)
        assert.are.equal("true", ctx.measurement_detail(ctx.measurements[1], "cover_page_warm="))
        assert.are.equal("scheduled",
            ctx.measurement_detail(ctx.measurements[1], "cover_page_warm_reason="))
        assert.is_true(fm.file_chooser._zen_needs_full_listing)
    end)

    it("retries hidden Library warming after a temporary Home overlay", function()
        local fm = ctx.make_instance()
        local home_on_top = false
        local warm_calls = 0
        fm.file_chooser._zen_needs_full_listing = true
        fm.file_chooser._zen_warm_item_table = function()
            warm_calls = warm_calls + 1
            return {}, { cache = "disk_hit", items = 0 }
        end
        ctx.shared.home.isActiveOnTop = function() return home_on_top end
        local scheduled = {}
        ctx.UIManager.scheduleIn = function(_self, delay, callback)
            scheduled[#scheduled + 1] = { delay = delay, callback = callback }
        end
        ctx.calls = {}

        assert.is_true(ctx.State.navbar_open_tab("home"))
        local first_warm
        for _i, entry in ipairs(scheduled) do
            if entry.delay == 0.9 then first_warm = entry.callback end
        end
        assert.is_function(first_warm)
        first_warm()

        assert.are.equal(0, warm_calls)
        local retry = scheduled[#scheduled]
        assert.are.equal(0.5, retry.delay)
        assert.are.equal(first_warm, retry.callback)
        assert.are.equal(retry.callback, fm._zen_hidden_library_warm_fn)

        home_on_top = true
        retry.callback()

        assert.are.equal(1, warm_calls)
        assert.is_nil(fm._zen_hidden_library_warm_fn)
        local warmed
        for _i, measurement in ipairs(ctx.measurements) do
            if measurement.message == "Hidden Library listing warmed" then
                warmed = measurement
            end
        end
        assert.is_table(warmed)
    end)

    it("materializes page one under Home and reveals it without a second refresh", function()
        local fm = ctx.make_instance()
        local fc = fm.file_chooser
        local warmed_items = { { path = "/library/Book.epub", is_file = true } }
        fm.invisible = true
        fm._zen_hidden_home_startup = true
        fc.path = "/library"
        fc.page = 1
        fc.item_table = {}
        fc._zen_hidden_home_startup = true
        fc._zen_needs_full_listing = true
        ctx.dir_mtimes["/library"] = 10
        local hidden_dirty = 0
        ctx.UIManager.setDirty = function(_self, widget)
            if widget == fm then hidden_dirty = hidden_dirty + 1 end
        end
        fc._zen_warm_item_table = function(_, path)
            ctx.calls[#ctx.calls + 1] = "warm:" .. path
            return warmed_items, { cache = "disk_hit", items = 1 }
        end
        fc._zen_prepare_item_table = function(_, path, items)
            ctx.calls[#ctx.calls + 1] = "prepare:" .. path
            return items == warmed_items
        end
        fc.refreshPath = function(self)
            ctx.calls[#ctx.calls + 1] = "refresh"
            ctx.UIManager:setDirty(fm, "ui")
            self.item_table = warmed_items
            self.page = 1
            self._zen_last_item_table_cache_result = { cache = "prepared" }
        end
        fc._zen_warm_cover_page = function(_, items, page, on_complete)
            ctx.calls[#ctx.calls + 1] = "warm_covers:" .. tostring(page) .. ":" .. #items
            on_complete()
            return true
        end
        fc._zen_start_hidden_folder_prewarm = function(_, guard)
            ctx.calls[#ctx.calls + 1] = "prewarm_folders:" .. tostring(guard())
            fc._zen_hidden_folder_prewarm_state = {}
            return true, 2
        end
        fc._zen_cancel_hidden_folder_prewarm = function(_, reason, mode)
            ctx.calls[#ctx.calls + 1] = "cancel_folder_prewarm:"
                .. tostring(reason) .. ":" .. tostring(mode)
            fc._zen_hidden_folder_prewarm_state = nil
            return true
        end
        local scheduled = {}
        ctx.UIManager.scheduleIn = function(_self, delay, callback)
            scheduled[#scheduled + 1] = { delay = delay, callback = callback }
        end
        ctx.calls = {}

        assert.is_true(ctx.State.navbar_open_tab("home"))
        local listing_warm
        for _i, entry in ipairs(scheduled) do
            if entry.delay == 0.9 then listing_warm = entry.callback end
        end
        assert.is_function(listing_warm)
        listing_warm()

        assert.are.same({
            "home", "cancel_folder_prewarm:left_home:discard",
            "warm:/library", "prepare:/library",
            "warm_covers:1:1", "refresh", "prewarm_folders:true",
        }, ctx.calls)
        assert.is_table(fc._zen_idle_materialized_library)
        assert.is_true(rawequal(warmed_items, fc.item_table))
        assert.is_true(fc._zen_needs_full_listing)
        assert.is_true(fm.invisible)
        assert.are.equal(0, hidden_dirty)

        ctx.shared.home.suspendActive = function() return true end
        ctx.UIManager._window_stack = {
            { widget = fm },
            { widget = ctx.home_widget },
        }
        local reveal_dirty
        ctx.UIManager.setDirty = function(_self, widget, mode)
            if widget and widget.invisible ~= true then
                local top = ctx.UIManager._window_stack[#ctx.UIManager._window_stack]
                reveal_dirty = { widget = widget, mode = mode, top = top and top.widget }
            end
        end
        ctx.calls = {}
        assert.is_true(ctx.State.navbar_open_tab("books"))

        assert.are.same({
            "cancel_folder_prewarm:library_reveal:preserve",
        }, ctx.calls)
        assert.are.same({ widget = fm, mode = "ui", top = fm }, reveal_dirty)
        assert.is_true(rawequal(warmed_items, fc.item_table))
        assert.is_nil(fc._zen_idle_materialized_library)
        assert.is_nil(fc._zen_needs_full_listing)
        assert.is_nil(fc._zen_hidden_home_startup)
        assert.is_nil(fm._zen_hidden_home_startup)
        assert.is_nil(fm.invisible)
        local materialized
        for _i, measurement in ipairs(ctx.measurements) do
            if measurement.message == "Hidden Library page materialized" then
                materialized = measurement
            end
        end
        assert.is_table(materialized)
        assert.are.equal("prepared",
            ctx.measurement_detail(materialized, "listing_cache="))
        assert.are.equal(1,
            ctx.measurement_detail(materialized, "suppressed_dirty="))
    end)

    it("cancels a pending hidden Library warm when leaving Home", function()
        local fm = ctx.make_instance()
        fm.file_chooser._zen_needs_full_listing = true
        local warmed = false
        fm.file_chooser._zen_warm_item_table = function()
            warmed = true
            return {}, { cache = "miss", items = 0 }
        end
        local listing_warm
        local unscheduled
        ctx.UIManager.scheduleIn = function(_self, delay, callback)
            if delay == 0.9 then listing_warm = callback end
        end
        ctx.UIManager.unschedule = function(_self, callback)
            unscheduled = callback
        end

        assert.is_true(ctx.State.navbar_open_tab("home"))
        assert.is_function(listing_warm)
        assert.is_true(ctx.State.navbar_open_tab("books"))
        assert.are.equal(listing_warm, unscheduled)
        listing_warm()
        assert.is_false(warmed)
    end)

    it("cancels active page-one cover warming when leaving Home", function()
        local fm = ctx.make_instance()
        fm.file_chooser._zen_needs_full_listing = true
        local cover_warm_active = false
        local cover_warm_cancelled = 0
        fm.file_chooser._zen_warm_item_table = function()
            return { { path = "/library/Book.epub" } },
                { cache = "disk_hit", items = 1 }
        end
        fm.file_chooser._zen_warm_cover_page = function()
            cover_warm_active = true
            return true
        end
        fm.file_chooser._zen_cancel_warm_cover_page = function()
            if cover_warm_active then
                cover_warm_active = false
                cover_warm_cancelled = cover_warm_cancelled + 1
            end
        end
        local listing_warm
        ctx.UIManager.scheduleIn = function(_self, delay, callback)
            if delay == 0.9 then listing_warm = callback end
        end

        assert.is_true(ctx.State.navbar_open_tab("home"))
        listing_warm()
        assert.is_true(cover_warm_active)

        assert.is_true(ctx.State.navbar_open_tab("books"))
        assert.is_false(cover_warm_active)
        assert.are.equal(1, cover_warm_cancelled)
    end)

    it("reveals a retained Library page before validating it", function()
        local fm = ctx.make_instance()
        fm.file_chooser.path = "/library"
        fm.file_chooser.page = 3
        fm.file_chooser._zen_lib_mtime_snapshot = { ["/library"] = 10 }
        fm.file_chooser._zen_lib_mtime_snapshot_at = os.clock()
        local cover_resume_calls = 0
        local status_updates = 0
        fm.file_chooser._zen_resume_visible_cover_work = function()
            cover_resume_calls = cover_resume_calls + 1
            return true
        end
        fm._updateStatusBar = function()
            status_updates = status_updates + 1
        end
        ctx.dir_mtimes["/library"] = 10

        local next_ticks = {}
        ctx.UIManager.nextTick = function(_self, callback)
            next_ticks[#next_ticks + 1] = callback
        end

        assert.is_true(ctx.State.navbar_open_tab("home"))
        assert.are.equal(0, #next_ticks)
        ctx.calls = {}

        assert.is_true(ctx.State.navbar_open_tab("books"))
        assert.are.same({}, ctx.calls)
        assert.are.equal(3, fm.file_chooser.page)
        assert.are.equal(1, cover_resume_calls)
        assert.are.equal(1, #next_ticks)

        table.remove(next_ticks, 1)()
        assert.are.same({}, ctx.calls)
        assert.is_nil(fm.file_chooser._zen_home_retained_library)
        assert.are.equal(0, ctx.dir_scan_calls)
        assert.are.equal(0, status_updates)
        assert.are.equal("Home to Library first reveal", ctx.measurements[1].message)
        assert.are.equal("Home to Library validation completed", ctx.measurements[2].message)
        assert.are.equal("skipped",
            ctx.measurement_detail(ctx.measurements[2], "recursive_validation="))
    end)

    it("routes Back from a live Home overlay through Library validation", function()
        local fm = ctx.make_instance()
        fm.file_chooser.path = "/library"
        fm.file_chooser.page = 2
        local cover_resume_calls = 0
        fm.file_chooser._zen_resume_visible_cover_work = function()
            cover_resume_calls = cover_resume_calls + 1
            return true
        end
        local home_menu
        ctx.home_show_callback = function(inject)
            local body = {
                dimen = { w = 800, h = 560 },
                inner_dimen = { w = 800, h = 560 },
                resetLayout = function() end,
            }
            home_menu = {
                name = "home",
                dimen = { w = 800, h = 600 },
                inner_dimen = { w = 800, h = 600 },
                close_callback = function() ctx.calls[#ctx.calls + 1] = "home_close" end,
                [1] = body,
            }
            inject(home_menu, "home")
        end

        assert.is_true(ctx.State.navbar_open_tab("home"))
        assert.is_table(home_menu)
        ctx.calls = {}

        assert.is_true(home_menu:onBack())
        assert.are.same({ "home_close" }, ctx.calls)
        assert.are.equal("Library", ctx.State.active_tab_label)
        assert.are.equal(1, cover_resume_calls)
        assert.is_nil(fm.file_chooser._zen_home_retained_library)
    end)

    it("re-stats known subdirs when the Library root is untouched", function()
        local fm = ctx.make_instance()
        fm.file_chooser.path = "/library"
        fm.file_chooser.page = 2
        fm.file_chooser._zen_lib_mtime_snapshot = {
            ["/library"] = 10,
            ["/library/sub"] = 20,
        }
        fm.file_chooser._zen_lib_mtime_subdirs = { "/library/sub" }
        fm.file_chooser._zen_lib_mtime_snapshot_at = os.clock() - 31
        fm.file_chooser._zen_invalidate_item_table_path = function(_, path)
            ctx.calls[#ctx.calls + 1] = "invalidate:" .. path
        end
        ctx.dir_mtimes["/library"] = 10
        ctx.dir_mtimes["/library/sub"] = 20
        ctx.dir_entries["/library"] = { "sub" }

        local next_ticks = {}
        ctx.UIManager.nextTick = function(_self, callback)
            next_ticks[#next_ticks + 1] = callback
        end
        assert.is_true(ctx.State.navbar_open_tab("home"))
        ctx.dir_mtimes["/library/sub"] = 21
        ctx.calls = {}

        assert.is_true(ctx.State.navbar_open_tab("books"))
        assert.are.same({}, ctx.calls)
        table.remove(next_ticks, 1)()
        assert.are.same({ "invalidate:/library", "books:/library" }, ctx.calls)
        assert.are.equal("re-statted",
            ctx.measurement_detail(ctx.measurements[2], "recursive_validation="))
        assert.are.equal("true", ctx.measurement_detail(ctx.measurements[2], "listing_changed="))
        assert.are.equal(0, ctx.dir_scan_calls)
    end)

    it("refreshes after first reveal when recursive Library validation changes", function()
        local fm = ctx.make_instance()
        fm.file_chooser.path = "/library"
        fm.file_chooser.page = 2
        fm.file_chooser._zen_lib_mtime_snapshot = {
            ["/library"] = 10,
            ["/library/sub"] = 20,
        }
        fm.file_chooser._zen_invalidate_item_table_path = function(_, path)
            ctx.calls[#ctx.calls + 1] = "invalidate:" .. path
        end
        ctx.dir_mtimes["/library"] = 10
        ctx.dir_mtimes["/library/sub"] = 20
        ctx.dir_entries["/library"] = { "sub" }

        local next_ticks = {}
        ctx.UIManager.nextTick = function(_self, callback)
            next_ticks[#next_ticks + 1] = callback
        end
        assert.is_true(ctx.State.navbar_open_tab("home"))
        ctx.dir_mtimes["/library/sub"] = 21
        ctx.calls = {}

        assert.is_true(ctx.State.navbar_open_tab("books"))
        assert.are.same({}, ctx.calls)
        table.remove(next_ticks, 1)()
        assert.are.same({ "invalidate:/library", "books:/library" }, ctx.calls)
        assert.are.equal("scanned",
            ctx.measurement_detail(ctx.measurements[2], "recursive_validation="))
        assert.are.equal("true", ctx.measurement_detail(ctx.measurements[2], "listing_changed="))
        assert.are.equal("true", ctx.measurement_detail(ctx.measurements[2], "refreshed="))
    end)

    it("checks the flat listing cache when revealing a retained Library", function()
        local fm = ctx.make_instance()
        local fc = fm.file_chooser
        fc.path = "/library"
        fc.page = 2
        fc._zen_lib_mtime_snapshot = { ["/library"] = 10 }
        fc._zen_lib_mtime_snapshot_at = os.clock()
        ctx.dir_mtimes["/library"] = 10
        _G.ZEN_SPEC_PLUGIN.config.browser_flat_view = { enabled = true }
        local next_ticks = {}
        ctx.UIManager.nextTick = function(_self, callback)
            next_ticks[#next_ticks + 1] = callback
        end
        assert.is_true(ctx.State.navbar_open_tab("home"))
        local cache_state = "memory_hit"
        fc._zen_warm_item_table = function(_self, path)
            ctx.calls[#ctx.calls + 1] = "warm:" .. path
            return { { path = "/library/Author/Series/Title/New.epub" } }, { cache = cache_state }
        end
        ctx.calls = {}

        assert.is_true(ctx.State.navbar_open_tab("books"))
        assert.are.same({}, ctx.calls)
        table.remove(next_ticks, 1)()
        assert.are.same({ "warm:/library" }, ctx.calls)
        assert.are.equal("false", ctx.measurement_detail(ctx.measurements[2], "refreshed="))
        while #next_ticks > 0 do table.remove(next_ticks, 1)() end

        assert.is_true(ctx.State.navbar_open_tab("home"))
        while #next_ticks > 0 do table.remove(next_ticks, 1)() end
        cache_state = "miss"
        ctx.calls = {}
        assert.is_true(ctx.State.navbar_open_tab("books"))
        while #next_ticks > 0 do table.remove(next_ticks, 1)() end
        assert.are.same({ "warm:/library", "books:/library" }, ctx.calls)
        assert.are.equal("true", ctx.measurement_detail(ctx.measurements[#ctx.measurements], "refreshed="))
    end)

    it("ignores sidecar directories during recursive Library validation", function()
        local fm = ctx.make_instance()
        fm.file_chooser.path = "/library"
        fm.file_chooser.page = 2
        fm.file_chooser._zen_lib_mtime_snapshot = { ["/library"] = 10 }
        ctx.dir_mtimes["/library"] = 10
        ctx.dir_mtimes["/library/Book.sdr"] = 20
        ctx.dir_entries["/library"] = { "Book.sdr" }

        local next_ticks = {}
        ctx.UIManager.nextTick = function(_self, callback)
            next_ticks[#next_ticks + 1] = callback
        end
        assert.is_true(ctx.State.navbar_open_tab("home"))
        ctx.dir_mtimes["/library/Book.sdr"] = 21
        ctx.calls = {}

        assert.is_true(ctx.State.navbar_open_tab("books"))
        table.remove(next_ticks, 1)()
        assert.are.same({}, ctx.calls)
        assert.are.equal(1, ctx.dir_scan_calls)
    end)

    it("rebuilds before reveal when retained Library sorting changed", function()
        local fm = ctx.make_instance()
        fm.file_chooser.path = "/library"
        fm.file_chooser.page = 2
        ctx.dir_mtimes["/library"] = 10
        local next_ticks = {}
        ctx.UIManager.nextTick = function(_self, callback)
            next_ticks[#next_ticks + 1] = callback
        end

        assert.is_true(ctx.State.navbar_open_tab("home"))
        _G.G_reader_settings:saveSetting("collate", "date")
        ctx.calls = {}

        assert.is_true(ctx.State.navbar_open_tab("books"))
        assert.are.same({ "books:/library" }, ctx.calls)
    end)

    it("rebuilds before reveal when Calibre changed the retained Library", function()
        local fm = ctx.make_instance()
        local fc = fm.file_chooser
        fc.path = "/library"
        fc.page = 2
        ctx.dir_mtimes["/library"] = 10
        ctx.UIManager.nextTick = function() end
        local calibre_changed = false
        fc._zen_item_table_calibre_changed = function(_self, path)
            return path == "/library" and calibre_changed
        end

        assert.is_true(ctx.State.navbar_open_tab("home"))
        calibre_changed = true
        ctx.calls = {}

        assert.is_true(ctx.State.navbar_open_tab("books"))
        assert.are.same({ "books:/library" }, ctx.calls)
    end)
end)
