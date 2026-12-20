-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- File browser covers: hydration budgets, hidden folder work behind Home, and overlays.
describe("filebrowser cover preloading", function()
    local ctx = require("fixtures/filebrowser_cover_preload")()

    it("hydrates at most one cold folder per scheduled tick", function()
        local CoverMenu = require("covermenu")
        local Geom = require("ui/geometry")
        local hydrated = {}
        ctx.update_items = function(menu)
            for index = 1, 2 do
                local item = {
                    menu = menu,
                    _zen_cover_hydration_queued = true,
                    _zen_cover_hydration_kind = "folder",
                    [1] = { dimen = Geom:new{
                        x = index * 100, y = 100, w = 90, h = 120,
                    } },
                }
                item.update = function(self)
                    assert.is_true(self._zen_folder_hydrating)
                    hydrated[#hydrated + 1] = index
                    self._has_cover_image = true
                end
                menu._zen_cover_hydration_items[#menu._zen_cover_hydration_items + 1] = item
            end
            menu:_zen_request_cover_hydration()
        end
        ZenSpec.applyFeature("modules/library/covers/cover_preload")
        local menu = {
            item_table = { { path = "/folder", attr = { mode = "directory" } } },
            page = 1, page_num = 1, perpage = 1, nb_cols = 2,
            display_mode_type = "mosaic", show_parent = {},
            no_refresh_covers = true,
            cover_specs = { max_cover_w = 100, max_cover_h = 150 },
        }

        CoverMenu.updateItems(menu)
        assert.are.equal(1, #ctx.scheduled)

        table.remove(ctx.scheduled, 1)()
        assert.are.same({ 1 }, hydrated)
        assert.are.equal(1, #ctx.scheduled)
        assert.are.equal(0, ctx.scheduled_delays[#ctx.scheduled_delays])
        assert.are.same({}, ctx.dirty)

        table.remove(ctx.scheduled, 1)()
        assert.are.same({ 1, 2 }, hydrated)
        assert.are.equal(1, #ctx.dirty)
        assert.are.same({ x = 100, y = 100, w = 190, h = 120 }, ctx.dirty[1].region)
        assert.are.equal(2, ctx.metric_value(ctx.measurements[#ctx.measurements - 1], "chunks="))
    end)

    it("bounds ordinary cover hydration across scheduled ticks", function()
        local CoverMenu = require("covermenu")
        local Geom = require("ui/geometry")
        local hydrated = {}
        ctx.update_items = function(menu)
            for index = 1, 5 do
                local item = {
                    menu = menu,
                    _zen_cover_hydration_queued = true,
                    [1] = { dimen = Geom:new{
                        x = index * 20, y = 100, w = 18, h = 120,
                    } },
                }
                item.update = function(self)
                    assert.is_true(self._zen_cover_hydrating)
                    hydrated[#hydrated + 1] = index
                    self._has_cover_image = true
                end
                menu._zen_cover_hydration_items[#menu._zen_cover_hydration_items + 1] = item
            end
            menu:_zen_request_cover_hydration()
        end
        ZenSpec.applyFeature("modules/library/covers/cover_preload")
        local menu = {
            item_table = { { is_file = true, path = "/book.epub" } },
            page = 1, page_num = 1, perpage = 1, nb_cols = 2,
            display_mode_type = "mosaic", show_parent = {},
            no_refresh_covers = true,
            cover_specs = { max_cover_w = 100, max_cover_h = 150 },
        }

        CoverMenu.updateItems(menu)
        assert.are.equal(1, #ctx.scheduled)

        table.remove(ctx.scheduled, 1)()
        assert.are.same({ 1, 2, 3, 4 }, hydrated)
        assert.are.equal(1, #ctx.scheduled)
        assert.are.equal(0, ctx.scheduled_delays[#ctx.scheduled_delays])

        table.remove(ctx.scheduled, 1)()
        assert.are.same({ 1, 2, 3, 4, 5 }, hydrated)
        assert.are.equal(2, ctx.metric_value(ctx.measurements[#ctx.measurements - 1], "chunks="))
    end)

    it("retains startup Home hydration until FileManager is revealed", function()
        local CoverMenu = require("covermenu")
        local Geom = require("ui/geometry")
        local hydrated = {}
        ctx.update_items = function(menu)
            for index = 1, 2 do
                local item = {
                    menu = menu,
                    _zen_cover_hydration_queued = true,
                    dimen = Geom:new{ x = index * 100, y = 20, w = 90, h = 120 },
                    update = function(self)
                        hydrated[#hydrated + 1] = index
                        self._has_cover_image = true
                    end,
                }
                menu._zen_cover_hydration_items[1] = item
                menu:_zen_request_cover_hydration()
            end
        end
        ZenSpec.applyFeature("modules/library/covers/cover_preload")
        local menu = {
            _zen_hidden_home_startup = true,
            item_table = { { is_file = true, path = "/book.epub" } },
            page = 1, page_num = 2, perpage = 1,
            display_mode_type = "mosaic", show_parent = {},
            cover_specs = { max_cover_w = 100, max_cover_h = 150 },
        }

        CoverMenu.updateItems(menu)

        assert.are.same({}, ctx.scheduled)
        assert.are.same({}, hydrated)
        assert.are.same({}, menu._zen_cover_hydration_items)
        assert.are.equal(2, #menu._zen_cover_suspended_hydration_items)
        local page_update = ctx.measurement_named("Cover page updated")
        assert.are.equal(2, ctx.metric_value(page_update, "hydration_queued="))
        assert.are.equal("Cover preload skipped", ctx.measurements[#ctx.measurements][1])
        assert.are.equal("reason=hidden_home_startup", ctx.measurements[#ctx.measurements][3])

        menu._zen_hidden_home_startup = nil
        assert.is_true(menu:_zen_resume_visible_cover_work())
        table.remove(ctx.scheduled, 1)()

        assert.are.same({ 1, 2 }, hydrated)
        assert.is_nil(menu._zen_cover_suspended_hydration_items)
        assert.are.equal(1, #ctx.dirty)
    end)

    it("prewarms real and virtual folder tiles behind startup Home", function()
        local CoverMenu = require("covermenu")
        local Geom = require("ui/geometry")
        local UIManager = require("ui/uimanager")
        local hydrated = {}
        local parent = { invisible = true }
        ctx.update_items = function(menu)
            local cases = {
                {
                    label = "physical",
                    entry = { path = "/folder", attr = { mode = "directory" } },
                },
                {
                    label = "virtual",
                    entry = { is_series_group = true, series_items = {} },
                },
                {
                    label = "book",
                    entry = { is_file = true, path = "/book.epub" },
                    kind = "book",
                },
            }
            for index, case in ipairs(cases) do
                local label = case.label
                local item = {
                    menu = menu,
                    entry = case.entry,
                    _zen_cover_hydration_queued = true,
                    _zen_cover_hydration_kind = case.kind or "folder",
                    dimen = Geom:new{ x = index * 100, y = 20, w = 90, h = 120 },
                    update = function(self)
                        if label == "book" then error("book prewarmed behind Home") end
                        assert.is_true(self._zen_folder_hydrating)
                        hydrated[#hydrated + 1] = label
                        self._has_cover_image = true
                        UIManager:setDirty(menu.show_parent, "ui")
                    end,
                }
                menu._zen_cover_hydration_items[1] = item
                menu:_zen_request_cover_hydration()
            end
        end
        ZenSpec.applyFeature("modules/library/covers/cover_preload")
        local menu = {
            _zen_hidden_home_startup = true,
            item_table = { { is_file = true, path = "/book.epub" } },
            page = 1, page_num = 1, perpage = 1,
            display_mode_type = "mosaic", show_parent = parent,
            cover_specs = { max_cover_w = 100, max_cover_h = 150 },
        }

        CoverMenu.updateItems(menu)
        local started, jobs = menu:_zen_start_hidden_folder_prewarm(function()
            return true
        end)

        assert.is_true(started)
        assert.are.equal(2, jobs)
        assert.are.equal(1, #ctx.scheduled)
        assert.are.equal(0.05, ctx.scheduled_delays[#ctx.scheduled_delays])
        table.remove(ctx.scheduled, 1)()
        assert.are.same({ "physical" }, hydrated)
        assert.are.same({}, ctx.dirty)
        assert.are.equal(1, #ctx.scheduled)
        table.remove(ctx.scheduled, 1)()

        assert.are.same({ "physical", "virtual" }, hydrated)
        assert.are.same({}, ctx.dirty)
        assert.is_true(parent.dithered)
        assert.is_nil(menu._zen_hidden_folder_prewarm_state)
        assert.is_nil(menu._zen_cover_pending_refresh)
        assert.are.equal(1, #menu._zen_cover_suspended_hydration_items)
        assert.are.equal("book",
            menu._zen_cover_suspended_hydration_items[1]._zen_cover_hydration_kind)
    end)

    it("preserves unfinished hidden folder work for an early Library reveal", function()
        local CoverMenu = require("covermenu")
        local Geom = require("ui/geometry")
        local hydrated = {}
        local parent = { invisible = true }
        ctx.update_items = function(menu)
            for index = 1, 2 do
                local item_index = index
                local item = {
                    menu = menu,
                    _zen_cover_hydration_queued = true,
                    _zen_cover_hydration_kind = "folder",
                    dimen = Geom:new{ x = index * 100, y = 20, w = 90, h = 120 },
                    update = function(self)
                        assert.is_true(self._zen_folder_hydrating)
                        hydrated[#hydrated + 1] = item_index
                        self._has_cover_image = true
                    end,
                }
                menu._zen_cover_hydration_items[1] = item
                menu:_zen_request_cover_hydration()
            end
        end
        ZenSpec.applyFeature("modules/library/covers/cover_preload")
        local menu = {
            _zen_hidden_home_startup = true,
            item_table = { { attr = { mode = "directory" }, path = "/folder" } },
            page = 1, page_num = 1, perpage = 1,
            display_mode_type = "mosaic", show_parent = parent,
            cover_specs = { max_cover_w = 100, max_cover_h = 150 },
        }

        CoverMenu.updateItems(menu)
        assert.is_true(menu:_zen_start_hidden_folder_prewarm(function() return true end))
        table.remove(ctx.scheduled, 1)()
        assert.are.same({ 1 }, hydrated)
        assert.are.same({}, ctx.dirty)

        assert.is_true(menu:_zen_cancel_hidden_folder_prewarm("library_reveal"))
        menu._zen_hidden_home_startup = nil
        parent.invisible = nil
        assert.is_true(menu:_zen_resume_visible_cover_work())
        table.remove(ctx.scheduled, 1)()

        assert.are.same({ 1, 2 }, hydrated)
        assert.are.equal(1, #ctx.dirty)
        assert.is_nil(menu._zen_cover_suspended_hydration_items)
    end)

    it("retries a coverless hidden folder when Library becomes visible", function()
        local CoverMenu = require("covermenu")
        local Geom = require("ui/geometry")
        local attempts = 0
        local parent = { invisible = true }
        ctx.update_items = function(menu)
            local item = {
                menu = menu,
                _zen_cover_hydration_queued = true,
                _zen_cover_hydration_kind = "folder",
                dimen = Geom:new{ x = 100, y = 20, w = 90, h = 120 },
                update = function(self)
                    attempts = attempts + 1
                    self._has_cover_image = attempts > 1
                end,
            }
            menu._zen_cover_hydration_items[1] = item
            menu:_zen_request_cover_hydration()
        end
        ZenSpec.applyFeature("modules/library/covers/cover_preload")
        local menu = {
            _zen_hidden_home_startup = true,
            item_table = { { attr = { mode = "directory" }, path = "/folder" } },
            page = 1, page_num = 1, perpage = 1,
            display_mode_type = "mosaic", show_parent = parent,
            cover_specs = { max_cover_w = 100, max_cover_h = 150 },
        }

        CoverMenu.updateItems(menu)
        assert.is_true(menu:_zen_start_hidden_folder_prewarm(function() return true end))
        table.remove(ctx.scheduled, 1)()

        assert.are.equal(1, attempts)
        assert.are.same({}, ctx.dirty)
        assert.are.equal(1, #menu._zen_cover_suspended_hydration_items)
        local retry = menu._zen_cover_suspended_hydration_items[1]
        assert.is_true(retry._zen_cover_hydration_queued)
        assert.are.equal("folder", retry._zen_cover_hydration_kind)

        menu._zen_hidden_home_startup = nil
        parent.invisible = nil
        assert.is_true(menu:_zen_resume_visible_cover_work())
        table.remove(ctx.scheduled, 1)()

        assert.are.equal(2, attempts)
        assert.are.equal(1, #ctx.dirty)
        assert.is_nil(menu._zen_cover_suspended_hydration_items)
    end)

    it("suppresses every dirty target during hidden folder work", function()
        local CoverMenu = require("covermenu")
        local Geom = require("ui/geometry")
        local UIManager = require("ui/uimanager")
        local parent = { invisible = true }
        ctx.update_items = function(menu)
            local item = {
                menu = menu,
                _zen_cover_hydration_queued = true,
                _zen_cover_hydration_kind = "folder",
                dimen = Geom:new{ x = 100, y = 20, w = 90, h = 120 },
                update = function(self)
                    self._has_cover_image = true
                    UIManager:setDirty(menu.show_parent, "ui")
                    UIManager:setDirty(menu, "ui")
                    UIManager:setDirty(nil, "full")
                    UIManager:setDirty("all", "full")
                end,
            }
            menu._zen_cover_hydration_items[1] = item
            menu:_zen_request_cover_hydration()
        end
        ZenSpec.applyFeature("modules/library/covers/cover_preload")
        local menu = {
            _zen_hidden_home_startup = true,
            item_table = { { attr = { mode = "directory" }, path = "/folder" } },
            page = 1, page_num = 1, perpage = 1,
            display_mode_type = "mosaic", show_parent = parent,
            cover_specs = { max_cover_w = 100, max_cover_h = 150 },
        }

        CoverMenu.updateItems(menu)
        assert.is_true(menu:_zen_start_hidden_folder_prewarm(function() return true end))
        table.remove(ctx.scheduled, 1)()

        assert.are.same({}, ctx.dirty)
        local completed = ctx.measurement_named("Hidden folder cover prewarm completed")
        assert.are.equal(4, ctx.metric_value(completed, "suppressed_dirty="))
    end)

    it("finishes hidden folder work after yielding between bursts", function()
        local CoverMenu = require("covermenu")
        local Geom = require("ui/geometry")
        local hydrated = {}
        local parent = { invisible = true }
        local advance
        ctx.update_items = function(menu)
            for index = 1, 4 do
                local item_index = index
                local item = {
                    menu = menu,
                    _zen_cover_hydration_queued = true,
                    _zen_cover_hydration_kind = "folder",
                    -- Monotonic coordinates keep the hydration sort deterministic.
                    dimen = Geom:new{ x = index * 100, y = 20, w = 90, h = 120 },
                    update = function(self)
                        hydrated[#hydrated + 1] = item_index
                        self._has_cover_image = true
                        for _tick_index = 1, 80 do advance() end
                    end,
                }
                menu._zen_cover_hydration_items[1] = item
                menu:_zen_request_cover_hydration()
            end
        end
        ZenSpec.applyFeature("modules/library/covers/cover_preload")
        advance = require("common/core/zen_logger").now
        local menu = {
            _zen_hidden_home_startup = true,
            item_table = { { attr = { mode = "directory" }, path = "/folder" } },
            page = 1, page_num = 1, perpage = 1,
            display_mode_type = "mosaic", show_parent = parent,
            cover_specs = { max_cover_w = 100, max_cover_h = 150 },
        }

        CoverMenu.updateItems(menu)
        assert.is_true(menu:_zen_start_hidden_folder_prewarm(function() return true end))
        local iterations = 0
        while #ctx.scheduled > 0 and iterations < 24 do
            iterations = iterations + 1
            table.remove(ctx.scheduled, 1)()
        end

        assert.are.same({ 1, 2, 3, 4 }, hydrated)
        assert.is_true(iterations < 24)
        assert.are.same({}, ctx.dirty)
        assert.is_nil(menu._zen_hidden_folder_prewarm_state)
        assert.is_nil(menu._zen_cover_suspended_hydration_items)
        local yielded = false
        for _i, delay in ipairs(ctx.scheduled_delays) do
            if delay > 0.05 then yielded = true; break end
        end
        assert.is_true(yielded)
    end)

    it("defers hidden folder work until background extraction settles", function()
        local CoverMenu = require("covermenu")
        local Geom = require("ui/geometry")
        local attempts = 0
        ctx.update_items = function(menu)
            menu._zen_cover_hydration_items[1] = {
                menu = menu,
                _zen_cover_hydration_queued = true,
                _zen_cover_hydration_kind = "folder",
                dimen = Geom:new{ x = 100, y = 20, w = 90, h = 120 },
                update = function(self)
                    attempts = attempts + 1
                    self._has_cover_image = true
                end,
            }
            menu:_zen_request_cover_hydration()
        end
        ZenSpec.applyFeature("modules/library/covers/cover_preload")
        local menu = {
            _zen_hidden_home_startup = true,
            item_table = { { attr = { mode = "directory" }, path = "/folder" } },
            page = 1, page_num = 1, perpage = 1,
            display_mode_type = "mosaic", show_parent = { invisible = true },
            cover_specs = { max_cover_w = 100, max_cover_h = 150 },
        }

        CoverMenu.updateItems(menu)
        ctx.extracting = true
        assert.is_true(menu:_zen_start_hidden_folder_prewarm(function() return true end))
        assert.are.equal(0.5, ctx.scheduled_delays[#ctx.scheduled_delays])
        table.remove(ctx.scheduled, 1)()

        assert.are.equal(0, attempts)
        assert.is_table(menu._zen_hidden_folder_prewarm_state)
        assert.are.equal(0.5, ctx.scheduled_delays[#ctx.scheduled_delays])
        ctx.extracting = false
        table.remove(ctx.scheduled, 1)()

        assert.are.equal(1, attempts)
        assert.is_nil(menu._zen_hidden_folder_prewarm_state)
        assert.are.same({}, ctx.dirty)
        assert.is_table(ctx.measurement_named("Hidden folder cover prewarm deferred"))
    end)

    it("discards hidden folder jobs when cancellation is non-preserving", function()
        local CoverMenu = require("covermenu")
        local Geom = require("ui/geometry")
        local hydrated = {}
        local items = {}
        local parent = { invisible = true }
        ctx.update_items = function(menu)
            local kinds = { "folder", "folder", "book" }
            for index, kind in ipairs(kinds) do
                local item_index = index
                local item = {
                    menu = menu,
                    _zen_cover_hydration_queued = true,
                    _zen_cover_hydration_kind = kind,
                    dimen = Geom:new{ x = index * 100, y = 20, w = 90, h = 120 },
                    update = function(self)
                        hydrated[#hydrated + 1] = item_index
                        self._has_cover_image = true
                    end,
                }
                items[index] = item
                menu._zen_cover_hydration_items[1] = item
                menu:_zen_request_cover_hydration()
            end
        end
        ZenSpec.applyFeature("modules/library/covers/cover_preload")
        local menu = {
            _zen_hidden_home_startup = true,
            item_table = { { attr = { mode = "directory" }, path = "/folder" } },
            page = 1, page_num = 1, perpage = 1,
            display_mode_type = "mosaic", show_parent = parent,
            cover_specs = { max_cover_w = 100, max_cover_h = 150 },
        }

        CoverMenu.updateItems(menu)
        assert.is_true(menu:_zen_start_hidden_folder_prewarm(function() return true end))
        table.remove(ctx.scheduled, 1)()
        local stale_tick = ctx.scheduled[1]
        assert.are.same({ 1 }, hydrated)

        assert.is_true(menu:_zen_cancel_hidden_folder_prewarm("left_home", "discard"))
        assert.are.equal(0, #ctx.scheduled)
        stale_tick()

        assert.are.same({ 1 }, hydrated)
        assert.are.same({}, ctx.dirty)
        assert.is_nil(menu._zen_hidden_folder_prewarm_state)
        assert.is_nil(menu._zen_cover_suspended_hydration_items)
        assert.is_nil(menu._zen_cover_suspended_hydration_generation)
        for _i, item in ipairs(items) do
            assert.is_nil(item._zen_cover_hydration_queued)
            assert.is_nil(item._zen_cover_hydration_kind)
        end
        local cancelled = ctx.measurement_named("Hidden folder cover prewarm cancelled")
        assert.are.equal("discard", ctx.metric_value(cancelled, "mode="))
        assert.are.equal("left_home", ctx.metric_value(cancelled, "reason="))
    end)

    it("refuses hydration and preload while covers are globally suppressed", function()
        local CoverMenu = require("covermenu")
        local UIManager = require("ui/uimanager")
        local hydrated = false
        ctx.update_items = function(menu)
            UIManager:setDirty(menu.show_parent, "ui")
            menu._zen_cover_hydration_items[1] = {
                menu = menu,
                _zen_cover_hydration_queued = true,
                update = function(self)
                    hydrated = true
                    self._has_cover_image = true
                end,
            }
            menu:_zen_request_cover_hydration()
        end
        ZenSpec.applyFeature("modules/library/covers/cover_preload")
        local menu = {
            item_table = {
                { is_file = true, path = "/current.epub" },
                { is_file = true, path = "/next.epub" },
            },
            page = 1, page_num = 2, perpage = 1,
            display_mode_type = "mosaic", show_parent = {},
            cover_specs = { max_cover_w = 100, max_cover_h = 150 },
        }
        ctx.State.suppress_filemanager_covers = true

        CoverMenu.updateItems(menu)

        assert.is_false(hydrated)
        assert.are.same({}, ctx.scheduled)
        assert.are.same({}, menu._zen_cover_hydration_items)
        assert.are.equal("Cover preload skipped", ctx.measurements[#ctx.measurements][1])
        assert.are.equal("reason=covers_suppressed", ctx.measurements[#ctx.measurements][3])
    end)

    it("suspends and resumes visible hydration across a Home overlay", function()
        local CoverMenu = require("covermenu")
        local Geom = require("ui/geometry")
        local UIManager = require("ui/uimanager")
        local parent = {}
        local hydrated = false
        ctx.update_items = function(menu)
            menu._zen_cover_hydration_items[1] = {
                menu = menu,
                _zen_cover_hydration_queued = true,
                dimen = Geom:new{ x = 10, y = 20, w = 90, h = 120 },
                update = function(self)
                    hydrated = true
                    self._has_cover_image = true
                end,
            }
            menu:_zen_request_cover_hydration()
        end
        ZenSpec.applyFeature("modules/library/covers/cover_preload")
        local menu = {
            item_table = { { is_file = true, path = "/book.epub" } },
            page = 1, page_num = 1, perpage = 1,
            display_mode_type = "mosaic", show_parent = parent,
            cover_specs = { max_cover_w = 100, max_cover_h = 150 },
        }

        CoverMenu.updateItems(menu)
        local hydration = table.remove(ctx.scheduled, 1)
        UIManager._window_stack = {
            { widget = parent },
            { widget = { name = "home" } },
        }
        hydration()

        assert.is_false(hydrated)
        assert.are.same({}, menu._zen_cover_hydration_items)
        assert.are.equal(1, #menu._zen_cover_suspended_hydration_items)
        assert.are.equal("Cover hydration skipped", ctx.measurements[#ctx.measurements][1])
        assert.are.equal("reason=hidden_under_home", ctx.measurements[#ctx.measurements][3])

        UIManager._window_stack = { { widget = parent } }
        assert.is_true(menu:_zen_resume_visible_cover_work())
        table.remove(ctx.scheduled, 1)()

        assert.is_true(hydrated)
        assert.is_nil(menu._zen_cover_suspended_hydration_items)
        assert.are.equal(1, #ctx.dirty)
        assert.are.equal("Cover hydration refresh submitted", ctx.measurements[#ctx.measurements][1])
    end)

    it("does not refresh hydrated covers beneath a fullscreen overlay", function()
        local CoverMenu = require("covermenu")
        local Geom = require("ui/geometry")
        local UIManager = require("ui/uimanager")
        local parent = {}
        local hydrated = false
        ctx.update_items = function(menu)
            menu._zen_cover_hydration_items[1] = {
                menu = menu,
                _zen_cover_hydration_queued = true,
                dimen = Geom:new{ x = 10, y = 20, w = 90, h = 120 },
                update = function(self)
                    hydrated = true
                    self._has_cover_image = true
                end,
            }
            menu:_zen_request_cover_hydration()
        end
        ZenSpec.applyFeature("modules/library/covers/cover_preload")
        local menu = {
            item_table = { { is_file = true, path = "/book.epub" } },
            page = 1, page_num = 1, perpage = 1,
            display_mode_type = "mosaic", show_parent = parent,
            cover_specs = { max_cover_w = 100, max_cover_h = 150 },
        }

        CoverMenu.updateItems(menu)
        UIManager._window_stack = {
            { widget = parent },
            { widget = { covers_fullscreen = true } },
        }
        table.remove(ctx.scheduled, 1)()

        assert.is_true(hydrated)
        assert.are.same({}, ctx.dirty)
    end)

    for _i, case in ipairs({
        { name = "Kobo cover flashes", kobo = true, flash = true, mode = "flashui" },
        { name = "Kindle light covers with wallpaper", kindle = true, flash = true, background = true, mode = "flashui" },
        { name = "Kindle light covers without wallpaper", kindle = true, flash = true, mode = "flashui" },
        { name = "Kindle light list with wallpaper", kindle = true, flash = true, background = true, display = "list", mode = "flashui" },
        { name = "Kindle light list without wallpaper", kindle = true, flash = true, display = "list", mode = "flashui" },
        { name = "Kindle light extracted covers", kindle = true, extracted = true, flash = false, mode = "ui" },
        { name = "Kindle light extracted list covers", kindle = true, extracted = true, display = "list", flash = false, mode = "ui" },
        { name = "Kindle dark cover flashes", kindle = true, night = true, flash = true, fullscreen = true, mode = "flashui" },
        { name = "Kindle monochrome cover flashes", kindle = true, color = false, flash = true, mode = "flashui" },
        { name = "other color device cover flashes", flash = true, fullscreen = true, mode = "flashui" },
        { name = "Kobo UI refreshes", kobo = true, flash = false, mode = "ui" },
        { name = "Kindle light UI refreshes", kindle = true, flash = false, mode = "ui" },
        { name = "Kindle dark UI refreshes", kindle = true, night = true, flash = false, fullscreen = true, mode = "ui" },
    }) do
        it("uses " .. case.mode .. " after hydration with " .. case.name, function()
            local CoverMenu = require("covermenu")
            local Geom = require("ui/geometry")
            local UIManager = require("ui/uimanager")
            ctx.device.isKobo = function() return case.kobo end
            ctx.device.isKindle = function() return case.kindle == true end
            ctx.device.hasColorScreen = function() return case.color ~= false end
            ctx.device.screen = { night_mode = case.night == true, hw_dithering = true }
            require("common/ui/background").library_active = function() return case.background == true end
            require("bookinfomanager").getSetting = function(_self, key)
                return key == "flash_ui_cover_images" and case.flash
            end
            ctx.update_items = function(menu)
                local item = {
                    menu = menu,
                    _zen_cover_hydration_queued = true,
                    dimen = Geom:new{ x = 10, y = 20, w = 90, h = 120 },
                    update = function(self) self._has_cover_image = true end,
                }
                if case.extracted then
                    menu.items_to_update = { item }
                    menu.items_update_action = function()
                        menu.show_parent.dithered = true
                        table.remove(menu.items_to_update, 1)
                        UIManager:setDirty(menu.show_parent, function()
                            return case.flash and "flashui" or "ui", item.dimen, true
                        end)
                    end
                else
                    menu._zen_cover_hydration_items[1] = item
                    menu:_zen_request_cover_hydration()
                end
            end
            ZenSpec.applyFeature("modules/library/covers/cover_preload")
            local menu = {
                item_table = { { is_file = true, path = "/book.epub" } },
                page = 1, page_num = 1, perpage = 1,
                display_mode_type = case.display or "mosaic", show_parent = {},
                dimen = Geom:new{ x = 0, y = 0, w = 600, h = 800 },
                cover_specs = { max_cover_w = 100, max_cover_h = 150 },
            }

            CoverMenu.updateItems(menu)
            table.remove(ctx.scheduled, 1)()

            assert.are.equal(1, #ctx.dirty)
            assert.are.equal(case.mode, ctx.dirty[1].mode)
            if case.fullscreen then
                assert.is_nil(ctx.dirty[1].region)
            else
                assert.are.same({ x = 10, y = 20, w = 90, h = 120 }, ctx.dirty[1].region)
            end
            local expected_dither = not (case.kindle and case.color ~= false and not case.night)
            assert.are.equal(expected_dither, ctx.dirty[1].dither)
            assert.are.equal(expected_dither, menu.show_parent.dithered)
            assert.is_true(ctx.device.screen.hw_dithering)
            assert.are.equal(case.fullscreen and 100 or 2.3,
                ctx.metric_value(ctx.measurements[#ctx.measurements], "region_pct="))
        end)
    end

    it("restarts extracted-cover polling after returning from Home", function()
        local CoverMenu = require("covermenu")
        local Geom = require("ui/geometry")
        local UIManager = require("ui/uimanager")
        local parent = {}
        ctx.update_items = function(menu)
            local item = {
                filepath = "/pending.epub",
                dimen = Geom:new{ x = 10, y = 20, w = 90, h = 120 },
            }
            menu.items_to_update = { item }
            menu.items_update_action = function()
                table.remove(menu.items_to_update, 1)
                UIManager:setDirty(menu.show_parent, "ui")
            end
        end
        ZenSpec.applyFeature("modules/library/covers/cover_preload")
        local menu = {
            item_table = { { is_file = true, path = "/pending.epub" } },
            page = 1, page_num = 1, perpage = 1,
            display_mode_type = "mosaic", show_parent = parent,
            cover_specs = { max_cover_w = 100, max_cover_h = 150 },
        }

        CoverMenu.updateItems(menu)
        UIManager._window_stack = {
            { widget = parent },
            { widget = { name = "home" } },
        }
        table.remove(ctx.scheduled, 1)()

        assert.are.equal(1, #menu.items_to_update)
        assert.is_nil(menu._zen_cover_poll_action)

        UIManager._window_stack = { { widget = parent } }
        assert.is_true(menu:_zen_resume_visible_cover_work())
        table.remove(ctx.scheduled, 1)()

        assert.are.equal(0, #menu.items_to_update)
        assert.are.equal(1, #ctx.dirty)
        assert.are.same({ x = 10, y = 20, w = 90, h = 120 }, ctx.dirty[1].region)
    end)

    it("resumes a delayed extraction when Home arrives before launch", function()
        local BookInfoManager = require("bookinfomanager")
        local CoverMenu = require("covermenu")
        local UIManager = require("ui/uimanager")
        local parent = {}
        ctx.update_items = function(menu)
            local item = { filepath = "/pending.epub" }
            menu.items_to_update = { item }
            local files_to_index = { { filepath = item.filepath, cover_specs = menu.cover_specs } }
            UIManager:nextTick(function()
                BookInfoManager:extractInBackground(files_to_index)
            end)
            menu.items_update_action = function() end
        end
        ZenSpec.applyFeature("modules/library/covers/cover_preload")
        local menu = {
            item_table = { { is_file = true, path = "/pending.epub" } },
            page = 1, page_num = 1, perpage = 1,
            display_mode_type = "mosaic", show_parent = parent,
            cover_specs = { max_cover_w = 100, max_cover_h = 150 },
        }

        CoverMenu.updateItems(menu)
        assert.are.same({ 0.15, 0.4 }, ctx.scheduled_delays)
        UIManager._window_stack = {
            { widget = parent },
            { widget = { name = "home" } },
        }
        table.remove(ctx.scheduled, 1)()

        assert.are.equal(0, #ctx.extraction_launches)
        assert.is_table(menu._zen_cover_suspended_extract_launch)
        assert.are.equal("Cover extraction suspended", ctx.measurements[#ctx.measurements][1])

        UIManager._window_stack = { { widget = parent } }
        assert.is_true(menu:_zen_resume_visible_cover_work())
        assert.are.equal(0, #ctx.extraction_launches)
        assert.are.equal(2, #ctx.scheduled)

        table.remove(ctx.scheduled, 2)()

        assert.are.equal(1, #ctx.extraction_launches)
        assert.are.equal("/pending.epub", ctx.extraction_launches[1][1].filepath)
        assert.is_nil(menu._zen_cover_suspended_extract_launch)
        assert.are.equal(0, #ctx.dirty)
        assert.are.equal("Cover extraction launched", ctx.measurements[#ctx.measurements][1])
    end)

    it("does not compete with extraction that starts during its delay", function()
        local CoverMenu = require("covermenu")
        ZenSpec.applyFeature("modules/library/covers/cover_preload")
        local menu = {
            item_table = {
                { is_file = true, path = "/current.epub" },
                { is_file = true, path = "/next.epub" },
            },
            page = 1,
            page_num = 2,
            perpage = 1,
            display_mode_type = "mosaic",
            cover_specs = { max_cover_w = 100, max_cover_h = 150 },
        }

        menu._zen_cover_preload_direction = 1 -- preload follows page turns
        CoverMenu.updateItems(menu)
        ctx.extracting = true
        table.remove(ctx.scheduled, 1)()
        table.remove(ctx.scheduled, 1)()

        assert.are.same({}, ctx.warmed)
        local status_preload = ctx.measurement_named("Cover status preload skipped")
        local cover_preload = ctx.measurement_named("Cover preload skipped")
        assert.are.equal("background_extraction",
            ctx.metric_value(status_preload, "reason="))
        assert.are.equal("reason=background_extraction_after_delay", cover_preload[3])
    end)
end)
