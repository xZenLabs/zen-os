-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Measure cover-page work and warm adjacent pages in bounded idle chunks.
local State = require("common/core/state")
local function apply_cover_preload()
    local CoverMenu = require("covermenu")
    if CoverMenu.__zen_cover_preload_patched then return end
    CoverMenu.__zen_cover_preload_patched = true

    local BookInfoManager = require("bookinfomanager")
    local Device = require("device")
    local FileChooser = require("ui/widget/filechooser")
    local Menu = require("ui/widget/menu")
    local UIManager = require("ui/uimanager")
    local cache = require("common/data/cover_decode_cache")
    local render_cache = require("common/data/cover_render_cache")
    local memory_policy = require("common/data/memory_policy")
    local zen_logger = require("common/core/zen_logger")
    local logger = zen_logger.new("cover_preload")
    local now = zen_logger.now
    local ok_dbg, dbg = pcall(require, "dbg")
    local measurements_enabled = ok_dbg and dbg and dbg.is_on == true

    memory_policy.applyCoverBudgets(render_cache, cache)

    local PRELOAD_TICK_S = 0.05
    local PAGE_WARM_CPU_BUDGET_S = 0.2
    local PAGE_WARM_COOLDOWN_S = 0.25
    local COVER_POLL_S = 0.4
    local COVER_POLL_SLOW_S = 1 -- stock CoverMenu cadence once the first covers have landed
    local COVER_POLL_FAST_COUNT = 3

    local function cover_poll_delay(polls)
        return polls < COVER_POLL_FAST_COUNT and COVER_POLL_S or COVER_POLL_SLOW_S
    end

    local function get_upvalue(fn, name)
        if type(fn) ~= "function" then return nil end
        for index = 1, 128 do
            local upvalue_name, value = debug.getupvalue(fn, index)
            if not upvalue_name then break end
            if upvalue_name == name then return value end
        end
    end

    -- Keep page-build and tile-paint timing separate: page updates include the
    -- former, while e-ink refresh traces make the latter visible to the user.
    local function install_tile_measurements()
        local ok, MosaicMenu = pcall(require, "mosaicmenu")
        if not ok then return end
        local stock_item = get_upvalue(MosaicMenu._updateItemsBuildUI, "MosaicMenuItem")
        local zen_item = MosaicMenu._zen_mosaic_item_class
        local function patch_item(MosaicMenuItem)
            if not MosaicMenuItem or MosaicMenuItem._zen_cover_measure_patched then return end
            MosaicMenuItem._zen_cover_measure_patched = true

            local original_update = MosaicMenuItem.update
            function MosaicMenuItem:update(...)
                local measure = self.menu and self.menu._zen_cover_build_measure
                if not measure then return original_update(self, ...) end
                local started_at = now()
                local result = original_update(self, ...)
                measure.tile_count = measure.tile_count + 1
                measure.tile_ms = measure.tile_ms + (now() - started_at) * 1000
                return result
            end

            local original_paintTo = MosaicMenuItem.paintTo
            function MosaicMenuItem:paintTo(bb, x, y)
                local measure = self.menu and self.menu._zen_cover_paint_measure
                if not measure then return original_paintTo(self, bb, x, y) end
                local started_at = now()
                local result = original_paintTo(self, bb, x, y)
                measure.tile_count = measure.tile_count + 1
                measure.tile_ms = measure.tile_ms + (now() - started_at) * 1000
                if not measure.first_logged then
                    measure.first_logged = true
                    local input_to_first_tile_ms = measure.input_started_at
                        and (now() - measure.input_started_at) * 1000 or 0
                    logger.measure("Cover first tile painted", measure.tile_ms,
                        "page=", measure.page,
                        "has_cover=", self._has_cover_image == true,
                        "page_turn_direction=", measure.direction or "none",
                        "input_to_first_tile_ms=",
                            math.floor(input_to_first_tile_ms * 10 + 0.5) / 10)
                end
                if not measure.logged and measure.tile_count >= measure.expected then
                    measure.logged = true
                    local input_to_last_tile_ms = measure.input_started_at
                        and (now() - measure.input_started_at) * 1000 or 0
                    logger.measure("Cover page painted", measure.tile_ms,
                        "page=", measure.page,
                        "tiles=", measure.tile_count,
                        "wall_ms=", math.floor((now() - measure.started_at) * 1000 + 0.5),
                        "page_turn_direction=", measure.direction or "none",
                        "input_to_last_tile_ms=", math.floor(input_to_last_tile_ms * 10 + 0.5) / 10)
                end
                return result
            end
        end
        patch_item(stock_item)
        patch_item(zen_item)
    end

    if measurements_enabled then install_tile_measurements() end

    local function delta(after, before, key)
        return (after[key] or 0) - (before[key] or 0)
    end

    local function is_extracting()
        return type(BookInfoManager.isExtractingInBackground) == "function"
            and BookInfoManager:isExtractingInBackground()
    end

    -- Whether CoverBrowser's own extraction subprocess is running. A book
    -- source that fetches its covers some other way can report that through
    -- isExtractingInBackground() (so CoverBrowser keeps polling for them),
    -- but a source's download must not hold back extracting real files.
    local function is_extracting_files()
        local pids = BookInfoManager.subprocesses_pids
        if type(pids) == "table" then return #pids > 0 end
        return is_extracting()
    end

    -- A book a source owns with no file (e.g. a catalog book not downloaded):
    -- the source gets its cover itself, so CoverBrowser never extracts it.
    local function source_cover(path)
        local BookSources = package.loaded["common/books/book_sources"]
        return type(BookSources) == "table" and type(BookSources.ownsWithoutFile) == "function"
            and BookSources.ownsWithoutFile(path) == true
    end

    local function hidden_home_bootstrap(menu)
        return State.hidden_home_bootstrap == true
            or (menu and menu._zen_hidden_home_startup == true)
            or (menu and menu.show_parent
                and menu.show_parent._zen_hidden_home_startup == true)
    end

    local function home_covers_filemanager(menu)
        local parent = menu and menu.show_parent
        if parent and parent.invisible == true then return true end
        local stack = UIManager._window_stack
        if not parent or type(stack) ~= "table" then return false end
        local parent_index
        for index = 1, #stack do
            local widget = stack[index] and stack[index].widget
            if widget == parent or widget == menu then parent_index = index end
        end
        if not parent_index then return false end
        for index = parent_index + 1, #stack do
            local widget = stack[index] and stack[index].widget
            if widget and (widget.name == "home"
                    or widget._zen_navbar_tab_id == "home"
                    or widget._zen_home_show_status_bar ~= nil) then
                return true
            end
        end
        return false
    end

    local function fullscreen_overlay_covers_filemanager(menu)
        local parent = menu and menu.show_parent
        local stack = UIManager._window_stack
        if not parent or type(stack) ~= "table" then return false end
        local parent_index
        for index = 1, #stack do
            local widget = stack[index] and stack[index].widget
            if widget == parent or widget == menu then parent_index = index end
        end
        if not parent_index then return false end
        for index = parent_index + 1, #stack do
            local widget = stack[index] and stack[index].widget
            if widget and widget.covers_fullscreen then return true end
        end
        return false
    end

    local function cover_work_block_reason(menu)
        if hidden_home_bootstrap(menu) then return "hidden_home_startup" end
        if State.suppress_filemanager_covers == true then
            return "covers_suppressed"
        end
        if home_covers_filemanager(menu) then return "hidden_under_home" end
    end

    -- Shared with the parts: each builder reads what it needs and adds what it defines.
    local ctx = {
        COVER_POLL_S = COVER_POLL_S, COVER_POLL_SLOW_S = COVER_POLL_SLOW_S, CoverMenu = CoverMenu,
        PAGE_WARM_COOLDOWN_S = PAGE_WARM_COOLDOWN_S, PAGE_WARM_CPU_BUDGET_S = PAGE_WARM_CPU_BUDGET_S,
        PRELOAD_TICK_S = PRELOAD_TICK_S, cover_poll_delay = cover_poll_delay,
        cover_work_block_reason = cover_work_block_reason, delta = delta,
        fullscreen_overlay_covers_filemanager = fullscreen_overlay_covers_filemanager, get_upvalue = get_upvalue,
        hidden_home_bootstrap = hidden_home_bootstrap, home_covers_filemanager = home_covers_filemanager,
        is_extracting = is_extracting, is_extracting_files = is_extracting_files, logger = logger, now = now,
        source_cover = source_cover,
    }
    require("modules/library/covers/cover_preload/extraction")(ctx)
    require("modules/library/covers/cover_preload/hydration")(ctx)
    local cancel, clear_hydration_items = ctx.cancel, ctx.clear_hydration_items
    local cancel_hydration, cancel_extraction_launch = ctx.cancel_hydration, ctx.cancel_extraction_launch
    local defer_extraction_launch = ctx.defer_extraction_launch
    local resume_suspended_extraction_launch, copy_region = ctx.resume_suspended_extraction_launch, ctx.copy_region
    local page_refresh_region, cover_refresh_dither = ctx.page_refresh_region, ctx.cover_refresh_dither
    local call_with_scoped_dirty, flush_reveal = ctx.call_with_scoped_dirty, ctx.flush_reveal
    local submit_hydration_refresh, schedule_hydration = ctx.submit_hydration_refresh, ctx.schedule_hydration
    require("modules/library/covers/cover_preload/hidden_prewarm")(ctx)
    local cancel_hidden_folder_prewarm = ctx.cancel_hidden_folder_prewarm
    local start_hidden_folder_prewarm = ctx.start_hidden_folder_prewarm
    require("modules/library/covers/cover_preload/poll")(ctx)
    local release_cover_poll, accelerate_cover_poll = ctx.release_cover_poll, ctx.accelerate_cover_poll
    require("modules/library/covers/cover_preload/jobs")(ctx)
    require("modules/library/covers/cover_preload/status_preload")(ctx)
    require("modules/library/covers/cover_preload/page_warm")(ctx)
    local cancel_cover_page_warm = ctx.cancel_cover_page_warm
    require("modules/library/covers/cover_preload/schedule")(ctx)
    local schedule = ctx.schedule

    local function resume_visible_cover_work(menu)
        local block_reason = cover_work_block_reason(menu)
        if block_reason then
            if block_reason ~= "hidden_under_home" then
                cancel_extraction_launch(menu)
            end
            logger.measure("Cover work resume skipped", 0,
                "page=", menu.page,
                "reason=" .. block_reason)
            return false
        end
        cancel_hidden_folder_prewarm(menu, "library_reveal", "preserve")
        local generation = menu._zen_cover_hydration_generation
        local suspended = menu._zen_cover_suspended_hydration_items
        local suspended_generation = menu._zen_cover_suspended_hydration_generation
        menu._zen_cover_suspended_hydration_items = nil
        menu._zen_cover_suspended_hydration_generation = nil
        local resumed = 0
        if type(suspended) == "table" and suspended_generation == generation then
            resumed = #suspended
            if resumed > 0 then schedule_hydration(menu, suspended) end
        else
            clear_hydration_items(suspended)
        end
        local extraction_launch_resumed = resume_suspended_extraction_launch(menu, generation)
        local extraction_pending = #(menu.items_to_update or {}) > 0
        if extraction_pending then accelerate_cover_poll(menu) end
        if resumed == 0 and not extraction_pending and menu._zen_cover_pending_refresh then
            local region = copy_region(menu._zen_cover_pending_refresh)
            menu._zen_cover_pending_refresh = nil
            submit_hydration_refresh(menu, generation, region, 0, 0)
        end
        schedule(menu)
        logger.measure("Cover work resumed", 0,
            "page=", menu.page,
            "generation=", generation,
            "hydration_jobs=", resumed,
            "extraction_pending=", extraction_pending,
            "extraction_launch_resumed=", extraction_launch_resumed)
        return resumed > 0 or extraction_pending or extraction_launch_resumed
    end

    local function measured_updateItems(menu, original, ...)
        if menu._zen_cover_measure_active then return original(menu, ...) end
        menu._zen_request_cover_hydration = schedule_hydration
        menu._zen_resume_visible_cover_work = resume_visible_cover_work
        menu._zen_start_hidden_folder_prewarm = start_hidden_folder_prewarm
        menu._zen_cancel_hidden_folder_prewarm = cancel_hidden_folder_prewarm
        local turn_measure = measurements_enabled and menu._zen_cover_turn_measure or nil
        menu._zen_cover_turn_measure = nil
        local reveal
        if menu.display_mode_type == "mosaic" and menu.show_parent
                and not cover_work_block_reason(menu) then
            reveal = {
                generation = menu._zen_cover_hydration_generation,
                page = menu.page,
                started_at = now(),
                input_started_at = turn_measure and turn_measure.started_at,
                dirty_calls = {},
                queued = 0,
            }
            menu._zen_cover_reveal = reveal
            menu._zen_cover_collecting_reveal = reveal
        end
        menu._zen_cover_measure_active = true
        if measurements_enabled then
            menu._zen_cover_build_measure = {
                tile_count = 0,
                tile_ms = 0,
                metadata_ms = 0,
                status_ms = 0,
                stable_page_sidecar_opens = 0,
                stable_page_booklist_reads = 0,
                cover_widget_ms = 0,
                pending_fallback_ms = 0,
            }
            menu._zen_folder_build_measure = {
                builds = 0,
                descriptor_hits = 0,
                candidates = 0,
                enumeration_ms = 0,
                explicit_ms = 0,
                collect_ms = 0,
                draw_ms = 0,
                composite_hits = 0,
                composite_builds = 0,
            }
        end
        local memory_profile = memory_policy.applyCoverBudgets(render_cache, cache)
        local before = measurements_enabled and cache:stats() or nil
        local before_render = measurements_enabled and render_cache:stats() or nil
        local started_at = measurements_enabled and now() or nil
        if menu.display_mode_type == "mosaic" then
            menu._zen_file_cover_specs = nil
        end
        local previous_grid = copy_region(menu._zen_cover_last_grid_region)
        local refresh_region = menu._zen_cover_turn_active
            and page_refresh_region(menu, previous_grid) or nil
        local result
        if refresh_region or reveal then
            result = call_with_scoped_dirty(
                menu, refresh_region, reveal, defer_extraction_launch, menu, original, ...)
        else
            result = defer_extraction_launch(menu, original, ...)
        end
        -- UIManager inherits this hint before it runs refresh callbacks.
        if menu.show_parent then
            menu.show_parent.dithered = cover_refresh_dither(menu.show_parent.dithered)
        end
        local resolved_region, current_grid = page_refresh_region(menu, previous_grid)
        menu._zen_cover_last_grid_region = current_grid
        if menu._zen_cover_turn_active then refresh_region = resolved_region end
        if reveal and menu._zen_cover_turn_active then
            reveal.refresh_region = resolved_region
        end
        if refresh_region then
            local full_area = menu.dimen and menu.dimen.w and menu.dimen.h
                and menu.dimen.w * menu.dimen.h or 0
            menu._zen_cover_refresh_region_pct = full_area > 0
                and math.floor(refresh_region.w * refresh_region.h * 1000
                    / full_area + 0.5) / 10 or 100
        else
            menu._zen_cover_refresh_region_pct = 100
        end
        if menu._zen_cover_collecting_reveal == reveal then
            menu._zen_cover_collecting_reveal = nil
        end
        local initial_jobs
        local initial_queued = 0
        if reveal then
            initial_jobs = menu._zen_cover_hydration_items or {}
            menu._zen_cover_hydration_items = {}
            initial_queued = #initial_jobs
            reveal.queued = initial_queued
            if #reveal.dirty_calls == 0 then
                menu._zen_cover_reveal = nil
                reveal = nil
            end
        end
        local function begin_initial_reveal()
            if not initial_jobs then return end
            if reveal then
                local reason = menu._zen_cover_direct_jump_active and "immediate_jump"
                    or (menu._zen_cover_turn_active and "immediate_turn" or "immediate")
                flush_reveal(menu, reveal, reason, 0, 0)
            end
            if #initial_jobs > 0 then
                schedule_hydration(menu, initial_jobs)
            end
        end
        if not cover_work_block_reason(menu) then accelerate_cover_poll(menu) end
        menu._zen_cover_measure_active = nil
        if not measurements_enabled then
            begin_initial_reveal()
            schedule(menu, memory_profile)
            return result
        end

        local elapsed_ms = (now() - started_at) * 1000
        local after = cache:stats()
        local after_render = render_cache:stats()
        local build_measure = menu._zen_cover_build_measure
        menu._zen_cover_build_measure = nil
        local folder_measure = menu._zen_folder_build_measure
        menu._zen_folder_build_measure = nil
        local hits = delta(after, before, "hits")
        local misses = delta(after, before, "misses")
        local requests = hits + misses
        local hit_rate = requests > 0 and math.floor(hits * 1000 / requests + 0.5) / 10 or 0
        local perpage = tonumber(menu.perpage) or 0
        local first = ((tonumber(menu.page) or 1) - 1) * perpage + 1
        local visible = math.max(0, math.min(perpage, #(menu.item_table or {}) - first + 1))
        menu._zen_cover_paint_measure = {
            expected = visible,
            page = menu.page,
            started_at = now(),
            input_started_at = turn_measure and turn_measure.started_at,
            direction = turn_measure and turn_measure.direction,
            tile_count = 0,
            tile_ms = 0,
        }
        local input_to_update_ms = turn_measure
            and (now() - turn_measure.started_at) * 1000 or 0
        local file_specs = menu._zen_file_cover_specs
        local suspended_hydration =
            menu._zen_cover_suspended_hydration_generation
                == menu._zen_cover_hydration_generation
            and #(menu._zen_cover_suspended_hydration_items or {}) or 0
        local queued_hydration = initial_queued
            + #(menu._zen_cover_hydration_items or {}) + suspended_hydration
        local folder_hydration = 0
        local function count_folder_jobs(items)
            for _i, item in ipairs(items or {}) do
                if item._zen_cover_hydration_kind == "folder" then
                    folder_hydration = folder_hydration + 1
                end
            end
        end
        count_folder_jobs(initial_jobs)
        count_folder_jobs(menu._zen_cover_hydration_items)
        if suspended_hydration > 0 then
            count_folder_jobs(menu._zen_cover_suspended_hydration_items)
        end
        logger.measure("Cover page updated", elapsed_ms,
            "mode=", tostring(menu.display_mode_type),
            "page=", tostring(menu.page),
            "visible_items=", visible,
            "total_items=", #(menu.item_table or {}),
            "cache_hits=", hits,
            "cache_misses=", misses,
            "hit_rate_pct=", hit_rate,
            "avoided_decompressions=", hits,
            "avoided_db_reads=", delta(after, before, "fast_hits"),
            "metadata_cache_hits=", delta(after, before, "metadata_hits"),
            "hydration_queued=", queued_hydration,
            "folder_hydration_queued=", folder_hydration,
            "book_hydration_queued=", queued_hydration - folder_hydration,
            "full_reads=", delta(after, before, "full_reads"),
            "decode_reads=", delta(after, before, "decode_reads"),
            "decode_ms=", math.floor(delta(after, before, "decode_read_ms") * 10 + 0.5) / 10,
            "validation_ms=", math.floor(delta(after, before, "validation_ms") * 10 + 0.5) / 10,
            "tile_builds=", build_measure.tile_count,
            "tile_build_ms=", math.floor(build_measure.tile_ms * 10 + 0.5) / 10,
            "metadata_ms=", math.floor((build_measure.metadata_ms or 0) * 10 + 0.5) / 10,
            "status_ms=", math.floor((build_measure.status_ms or 0) * 10 + 0.5) / 10,
            "stable_page_sidecar_opens=", build_measure.stable_page_sidecar_opens or 0,
            "stable_page_booklist_reads=", build_measure.stable_page_booklist_reads or 0,
            "cover_widget_ms=",
                math.floor((build_measure.cover_widget_ms or 0) * 10 + 0.5) / 10,
            "pending_fallback_ms=",
                math.floor((build_measure.pending_fallback_ms or 0) * 10 + 0.5) / 10,
            "folder_builds=", folder_measure.builds,
            "folder_descriptor_hits=", folder_measure.descriptor_hits,
            "folder_candidates=", folder_measure.candidates,
            "folder_enumeration_ms=",
                math.floor(folder_measure.enumeration_ms * 10 + 0.5) / 10,
            "folder_explicit_ms=",
                math.floor(folder_measure.explicit_ms * 10 + 0.5) / 10,
            "folder_collect_ms=",
                math.floor(folder_measure.collect_ms * 10 + 0.5) / 10,
            "folder_draw_ms=", math.floor(folder_measure.draw_ms * 10 + 0.5) / 10,
            "folder_composite_hits=", folder_measure.composite_hits,
            "folder_composite_builds=", folder_measure.composite_builds,
            "render_cache_hits=", delta(after_render, before_render, "hits"),
            "render_cache_misses=", delta(after_render, before_render, "misses"),
            "render_shared_hits=", delta(after_render, before_render, "shared_hits"),
            "render_exact_copy_hits=",
                delta(after_render, before_render, "exact_copy_hits"),
            "render_resized_hits=", delta(after_render, before_render, "resized_hits"),
            "render_cache_mb=", math.floor((after_render.bytes or 0) / 1024 / 1024 * 10 + 0.5) / 10,
            "cache_mb=", math.floor((after.bytes or 0) / 1024 / 1024 * 10 + 0.5) / 10,
            "memory_pressure=", memory_profile.pressure,
            "memory_available_mb=", memory_profile.available_bytes
                and math.floor(memory_profile.available_bytes / 1024 / 1024 + 0.5) or -1,
            "render_budget_mb=",
                math.floor((after_render.byte_budget or 0) / 1024 / 1024 * 10 + 0.5) / 10,
            "decode_budget_mb=",
                math.floor((after.byte_budget or 0) / 1024 / 1024 * 10 + 0.5) / 10,
            "cover_w=", type(file_specs) == "table" and file_specs.max_cover_w or 0,
            "cover_h=", type(file_specs) == "table" and file_specs.max_cover_h or 0,
            "refresh_region_pct=", menu._zen_cover_refresh_region_pct,
            "page_turn_direction=", turn_measure and turn_measure.direction or "none",
            "input_to_update_ms=", math.floor(input_to_update_ms * 10 + 0.5) / 10)
        begin_initial_reveal()
        schedule(menu, memory_profile)
        return result
    end

    local function cancel_page_update(menu)
        if menu._zen_cover_page_update_fn then
            UIManager:unschedule(menu._zen_cover_page_update_fn)
            menu._zen_cover_page_update_fn = nil
        end
    end

    local function updateItems(menu, original, ...)
        if menu._zen_cover_measure_active then return original(menu, ...) end
        cancel_page_update(menu)
        cancel_cover_page_warm(menu, "page_update")
        cancel(menu)
        cancel_hydration(menu)
        cancel_extraction_launch(menu)
        menu._zen_cover_hydration_generation =
            (menu._zen_cover_hydration_generation or 0) + 1
        if not (menu._zen_cover_turn_active and menu.display_mode_type == "mosaic"
                and menu.show_parent and not cover_work_block_reason(menu)) then
            return measured_updateItems(menu, original, ...)
        end
        -- Coalesce this input batch without delaying a single page turn.
        local args = table.pack(...)
        local turn_measure = menu._zen_cover_turn_measure
        local direct_jump = menu._zen_cover_direct_jump_active
        local update
        update = function()
            if menu._zen_cover_page_update_fn ~= update then return end
            local input = Device.input
            local detector = input and input.gesture_detector
            for _k, contact in pairs(detector and detector.active_contacts or {}) do
                if contact.down then
                    -- Let the next tap/swipe finish before committing this page.
                    UIManager:scheduleIn(0.05, update)
                    return
                end
            end
            menu._zen_cover_page_update_fn = nil
            menu._zen_cover_turn_active = true
            menu._zen_cover_direct_jump_active = direct_jump
            menu._zen_cover_turn_measure = turn_measure
            measured_updateItems(menu, original, unpack(args, 1, args.n))
            menu._zen_cover_direct_jump_active = nil
            menu._zen_cover_turn_active = nil
        end
        menu._zen_cover_page_update_fn = update
        UIManager:scheduleIn(0, update)
    end

    local original_updateItems = CoverMenu.updateItems
    CoverMenu.updateItems = function(menu, ...)
        return updateItems(menu, original_updateItems, ...)
    end

    local original_filechooser_updateItems = FileChooser.updateItems
    if original_filechooser_updateItems ~= original_updateItems then
        FileChooser.updateItems = function(menu, ...)
            if menu._updateItemsBuildUI and menu.display_mode_type then
                return updateItems(menu, original_filechooser_updateItems, ...)
            end
            return original_filechooser_updateItems(menu, ...)
        end
    else
        FileChooser.updateItems = CoverMenu.updateItems
    end

    local function patch_page_turn(owner, method, direction, label)
        local marker = "__zen_cover_preload_" .. method .. "_patched"
        if rawget(owner, marker) or type(owner[method]) ~= "function" then return end
        owner[marker] = true
        local original = owner[method]
        owner[method] = function(menu, ...)
            if menu._zen_cover_turn_active then return original(menu, ...) end
            menu._zen_cover_turn_active = true
            menu._zen_cover_preload_direction = direction
            local turn_measure
            if measurements_enabled then
                turn_measure = { direction = label, started_at = now() }
                menu._zen_cover_turn_measure = turn_measure
            end
            local result = original(menu, ...)
            if turn_measure and menu._zen_cover_turn_measure == turn_measure then
                menu._zen_cover_turn_measure = nil
            end
            menu._zen_cover_turn_active = nil
            return result
        end
    end
    patch_page_turn(Menu, "onNextPage", 1, "next")
    patch_page_turn(Menu, "onPrevPage", -1, "previous")
    patch_page_turn(CoverMenu, "onNextPage", 1, "next")
    patch_page_turn(CoverMenu, "onPrevPage", -1, "previous")
    patch_page_turn(FileChooser, "onNextPage", 1, "next")
    patch_page_turn(FileChooser, "onPrevPage", -1, "previous")

    local function patch_goto_page(owner)
        local marker = "__zen_cover_preload_onGotoPage_patched"
        if rawget(owner, marker) or type(owner.onGotoPage) ~= "function" then return end
        owner[marker] = true
        local original = owner.onGotoPage
        owner.onGotoPage = function(menu, page, ...)
            if menu._zen_cover_turn_active then return original(menu, page, ...) end
            local current = tonumber(menu.page)
            local target = tonumber(page)
            if not current or not target or current == target then
                return original(menu, page, ...)
            end
            local direction = target > current and 1 or -1
            local label = direction > 0 and "jump_forward" or "jump_backward"
            menu._zen_cover_turn_active = true
            menu._zen_cover_direct_jump_active = true
            menu._zen_cover_preload_direction = direction
            local turn_measure
            if measurements_enabled then
                turn_measure = { direction = label, started_at = now() }
                menu._zen_cover_turn_measure = turn_measure
            end
            local result = original(menu, page, ...)
            if turn_measure and menu._zen_cover_turn_measure == turn_measure then
                menu._zen_cover_turn_measure = nil
            end
            menu._zen_cover_direct_jump_active = nil
            menu._zen_cover_turn_active = nil
            return result
        end
    end
    patch_goto_page(Menu)
    patch_goto_page(CoverMenu)
    patch_goto_page(FileChooser)

    local original_onCloseWidget = CoverMenu.onCloseWidget
    local function onCloseWidget(menu, ...)
        cancel_page_update(menu)
        cancel_cover_page_warm(menu, "menu_closed")
        cancel(menu)
        cancel_hydration(menu)
        if menu._zen_cover_poll_action then
            release_cover_poll(menu, menu._zen_cover_poll_action)
        end
        menu._zen_request_cover_hydration = nil
        menu._zen_resume_visible_cover_work = nil
        menu._zen_start_hidden_folder_prewarm = nil
        menu._zen_cancel_hidden_folder_prewarm = nil
        cancel_extraction_launch(menu)
        return original_onCloseWidget(menu, ...)
    end
    CoverMenu.onCloseWidget = onCloseWidget
    if FileChooser.onCloseWidget == original_onCloseWidget then
        FileChooser.onCloseWidget = onCloseWidget
    end
end

return { apply = apply_cover_preload }
