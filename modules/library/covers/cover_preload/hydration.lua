-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Revealing extracted covers in place: hydration chunks, refresh regions and deferred launches.
return function(ctx)
    local BookInfoManager = require("bookinfomanager")
    local Device = require("device")
    local Geom = require("ui/geometry")
    local UIManager = require("ui/uimanager")
    local cache = require("common/data/cover_decode_cache")
    local render_cache = require("common/data/cover_render_cache")
    local HYDRATE_CHUNK = 4
    local HYDRATE_BUDGET_S = 0.04
    local EXTRACTION_DEBOUNCE_S = 0.15
    local COVER_POLL_S, cover_work_block_reason, delta = ctx.COVER_POLL_S, ctx.cover_work_block_reason, ctx.delta
    local fullscreen_overlay_covers_filemanager = ctx.fullscreen_overlay_covers_filemanager
    local get_upvalue, logger, now = ctx.get_upvalue, ctx.logger, ctx.now

    local function cancel(menu)
        if menu._zen_cover_status_preload_fn then
            UIManager:unschedule(menu._zen_cover_status_preload_fn)
            menu._zen_cover_status_preload_fn = nil
        end
        menu._zen_cover_status_preload_state = nil
        menu._zen_cover_status_preload_jobs = nil
        if menu._zen_cover_preload_fn then
            UIManager:unschedule(menu._zen_cover_preload_fn)
            menu._zen_cover_preload_fn = nil
        end
        menu._zen_cover_preload_jobs = nil
    end

    local function clear_hydration_items(items)
        for _i, item in ipairs(items or {}) do
            item._zen_cover_hydration_queued = nil
            item._zen_cover_hydration_kind = nil
        end
    end

    local function next_hydration_tick(fn)
        local schedule = UIManager.tickAfterNext or UIManager.nextTick
        if type(schedule) == "function" then
            schedule(UIManager, fn)
        else
            UIManager:scheduleIn(0.001, fn)
        end
    end

    local function cancel_hydration(menu)
        if ctx.cancel_hidden_folder_prewarm then
            ctx.cancel_hidden_folder_prewarm(menu, "hydration_cancelled", "discard")
        end
        if menu._zen_cover_hydrate_fn then
            UIManager:unschedule(menu._zen_cover_hydrate_fn)
            menu._zen_cover_hydrate_fn = nil
        end
        clear_hydration_items(menu._zen_cover_hydration_active_items)
        clear_hydration_items(menu._zen_cover_hydration_items)
        clear_hydration_items(menu._zen_cover_suspended_hydration_items)
        menu._zen_cover_hydration_active_items = nil
        menu._zen_cover_hydration_items = {}
        menu._zen_cover_suspended_hydration_items = nil
        menu._zen_cover_suspended_hydration_generation = nil
        menu._zen_cover_collecting_reveal = nil
        menu._zen_cover_reveal = nil
        menu._zen_cover_pending_refresh = nil
    end

    local function suspend_hydration(menu, jobs, generation, refresh_region)
        if menu._zen_cover_hydrate_fn then
            UIManager:unschedule(menu._zen_cover_hydrate_fn)
            menu._zen_cover_hydrate_fn = nil
        end
        local suspended = menu._zen_cover_suspended_hydration_items
        if menu._zen_cover_suspended_hydration_generation ~= generation
                or type(suspended) ~= "table" then
            clear_hydration_items(suspended)
            suspended = {}
        end
        local active = jobs or menu._zen_cover_hydration_active_items or {}
        if active ~= suspended then
            for index = 1, #active do suspended[#suspended + 1] = active[index] end
        end
        local queued = menu._zen_cover_hydration_items or {}
        for index = 1, #queued do suspended[#suspended + 1] = queued[index] end
        menu._zen_cover_hydration_active_items = nil
        menu._zen_cover_hydration_items = {}
        menu._zen_cover_suspended_hydration_items = suspended
        menu._zen_cover_suspended_hydration_generation = generation
        if refresh_region then
            local pending = menu._zen_cover_pending_refresh
            menu._zen_cover_pending_refresh = pending
                and pending:combine(refresh_region) or refresh_region
        end
    end

    local function clear_suspended_extraction_launch(menu)
        local suspended = menu._zen_cover_suspended_extract_launch
        if suspended and suspended.resume_fn then
            UIManager:unschedule(suspended.resume_fn)
        end
        menu._zen_cover_suspended_extract_launch = nil
    end

    local function cancel_extraction_launch(menu)
        if menu._zen_cover_extract_delay_fn then
            UIManager:unschedule(menu._zen_cover_extract_delay_fn)
            menu._zen_cover_extract_delay_fn = nil
        end
        clear_suspended_extraction_launch(menu)
    end

    -- CoverBrowser starts its extraction from nextTick and kills any existing
    -- batch first. A swipe through several pages therefore used to kill each
    -- batch before it could finish. Delay only that launch callback, coalescing
    -- rapid page changes into one batch for the page where the user stops.
    local function defer_extraction_launch(menu, original, ...)
        local original_nextTick = UIManager.nextTick
        UIManager.nextTick = function(ui, fn, ...)
            local files_to_index = get_upvalue(fn, "files_to_index")
            if type(files_to_index) ~= "table" then
                return original_nextTick(ui, fn, ...)
            end
            local args = { ... }
            return original_nextTick(ui, function()
                local queued_at = now()
                if menu._zen_cover_extract_delay_fn then
                    UIManager:unschedule(menu._zen_cover_extract_delay_fn)
                end
                clear_suspended_extraction_launch(menu)
                local launch = {
                    fn = fn,
                    args = args,
                    queued_at = queued_at,
                    generation = menu._zen_cover_hydration_generation,
                }
                local delayed
                delayed = function()
                    if menu._zen_cover_extract_delay_fn ~= delayed then return end
                    menu._zen_cover_extract_delay_fn = nil
                    if menu._zen_cover_hydration_generation ~= launch.generation then
                        logger.measure("Cover extraction skipped", 0,
                            "page=", menu.page,
                            "reason=superseded")
                        return
                    end
                    local block_reason = cover_work_block_reason(menu)
                    if block_reason == "hidden_under_home" then
                        launch.suspended_at = now()
                        menu._zen_cover_suspended_extract_launch = launch
                        logger.measure("Cover extraction suspended", 0,
                            "page=", menu.page,
                            "generation=", launch.generation,
                            "debounce_ms=",
                                math.floor((launch.suspended_at - queued_at) * 1000 + 0.5),
                            "reason=hidden_under_home")
                        return
                    elseif block_reason then
                        logger.measure("Cover extraction skipped", 0,
                            "page=", menu.page,
                            "reason=" .. block_reason)
                        return
                    end
                    logger.measure("Cover extraction launched", 0,
                        "page=", menu.page,
                        "debounce_ms=", math.floor((now() - queued_at) * 1000 + 0.5))
                    fn(unpack(args))
                end
                menu._zen_cover_extract_delay_fn = delayed
                UIManager:scheduleIn(EXTRACTION_DEBOUNCE_S, delayed)
            end, ...)
        end
        local results = { pcall(original, menu, ...) }
        UIManager.nextTick = original_nextTick
        if not results[1] then error(results[2]) end
        table.remove(results, 1)
        return unpack(results)
    end

    local function resume_suspended_extraction_launch(menu, generation)
        local launch = menu._zen_cover_suspended_extract_launch
        if type(launch) ~= "table" then return false end
        if launch.generation ~= generation then
            clear_suspended_extraction_launch(menu)
            return false
        end
        if launch.resume_fn then return true end

        local resume
        resume = function()
            if menu._zen_cover_suspended_extract_launch ~= launch
                    or launch.resume_fn ~= resume then
                return
            end
            launch.resume_fn = nil
            if menu._zen_cover_hydration_generation ~= launch.generation then
                menu._zen_cover_suspended_extract_launch = nil
                logger.measure("Cover extraction skipped", 0,
                    "page=", menu.page,
                    "reason=superseded")
                return
            end
            local block_reason = cover_work_block_reason(menu)
            if block_reason == "hidden_under_home" then
                logger.measure("Cover extraction suspended", 0,
                    "page=", menu.page,
                    "generation=", launch.generation,
                    "reason=hidden_under_home")
                return
            end
            menu._zen_cover_suspended_extract_launch = nil
            if block_reason then
                logger.measure("Cover extraction skipped", 0,
                    "page=", menu.page,
                    "reason=" .. block_reason)
                return
            end
            logger.measure("Cover extraction launched", 0,
                "page=", menu.page,
                "generation=", launch.generation,
                "debounce_ms=", math.floor((now() - launch.queued_at) * 1000 + 0.5),
                "resumed=", true,
                "suspended_ms=", launch.suspended_at
                    and math.floor((now() - launch.suspended_at) * 1000 + 0.5) or 0)
            launch.fn(unpack(launch.args))
        end
        launch.resume_fn = resume
        next_hydration_tick(resume)
        return true
    end

    local function valid_region(region)
        return region and tonumber(region.w) and tonumber(region.h)
            and region.w > 0 and region.h > 0
    end

    local function copy_region(region)
        if not valid_region(region) then return nil end
        return Geom:new{
            x = tonumber(region.x) or 0,
            y = tonumber(region.y) or 0,
            w = region.w,
            h = region.h,
        }
    end

    local function grid_refresh_region(menu)
        local total = #(menu.item_table or {})
        local perpage = tonumber(menu.perpage)
        local page = tonumber(menu.page)
        if total == 0 or not perpage or perpage < 1 or not page then return nil end
        local visible = math.max(0, math.min(perpage, total - (page - 1) * perpage))
        if visible == 0 then return nil end
        local dimen = menu.dimen
        local title = menu.title_bar and menu.title_bar.dimen
        if not valid_region(dimen) then return nil end
        local x = tonumber(dimen.x) or 0
        local y = (tonumber(dimen.y) or 0) + (title and tonumber(title.h) or 0)
        local bottom = (tonumber(dimen.y) or 0) + dimen.h
        if y >= bottom then return nil end
        local height = bottom - y
        local item_height = tonumber(menu.item_height)
        local columns = math.max(1, tonumber(menu.nb_cols) or 1)
        local margin = math.max(0, tonumber(menu.item_margin) or 0)
        if item_height and item_height > 0 then
            local rows = math.ceil(visible / columns)
            height = math.min(height, rows * item_height + (rows + 1) * margin)
        elseif valid_region(menu.inner_dimen) then
            height = math.min(height, menu.inner_dimen.h)
        end
        return Geom:new{ x = x, y = y, w = dimen.w, h = height }
    end

    local function pagination_refresh_region(menu)
        if (tonumber(menu.page_num) or 1) <= 1 then return nil end
        local page_info = menu.page_info
        local page_dimen = page_info and page_info.dimen
        local region = page_dimen and tonumber(page_dimen.x) and tonumber(page_dimen.y)
            and copy_region(page_dimen) or nil
        if region then return region end
        if not (page_info and type(page_info.getSize) == "function"
                and valid_region(menu.dimen)) then
            return nil
        end
        local ok, size = pcall(page_info.getSize, page_info)
        if not ok or not valid_region(size) then return nil end
        return Geom:new{
            x = tonumber(menu.dimen.x) or 0,
            y = (tonumber(menu.dimen.y) or 0) + menu.dimen.h - size.h,
            w = menu.dimen.w,
            h = size.h,
        }
    end

    local function page_refresh_region(menu, previous_grid)
        local grid = grid_refresh_region(menu)
        local region = copy_region(previous_grid)
        if grid then region = region and region:combine(grid) or grid end
        local pagination = pagination_refresh_region(menu)
        if pagination then region = region and region:combine(pagination) or pagination end
        return region, grid
    end

    local function kindle_color_light_mode()
        return Device.isKindle and Device:isKindle()
            and Device.hasColorScreen and Device:hasColorScreen()
            and Device.screen and not Device.screen.night_mode
    end

    local function cover_refresh_dither(dither)
        -- TODO: remove once upstream fixes https://github.com/koreader/koreader/issues/14729.
        return dither and not kindle_color_light_mode()
    end

    local function call_with_scoped_dirty(menu, region, reveal, fn, ...)
        local args = { ... }
        local original_setDirty = UIManager.setDirty
        local scoped = false
        UIManager.setDirty = function(ui, widget, refreshtype, refreshregion, refreshdither)
            if widget == menu.show_parent then
                if not scoped and region and type(refreshtype) == "function" then
                    scoped = true
                    local original_refresh = refreshtype
                    refreshtype = function()
                        local refresh = { original_refresh() }
                        return refresh[1], region, cover_refresh_dither(refresh[3])
                    end
                end
                if reveal then
                    reveal.dirty_calls[#reveal.dirty_calls + 1] = {
                        refreshtype = refreshtype,
                        refreshregion = refreshregion,
                        refreshdither = refreshdither,
                    }
                    return
                end
            end
            return original_setDirty(ui, widget, refreshtype, refreshregion, refreshdither)
        end
        local results = { pcall(fn, unpack(args)) }
        UIManager.setDirty = original_setDirty
        if not results[1] then error(results[2]) end
        table.remove(results, 1)
        return unpack(results)
    end

    local refresh_mode_priority = {
        fast = 1,
        partial = 2,
        ui = 3,
        flashui = 4,
        full = 5,
    }

    local function flush_reveal(menu, reveal, reason, hydrated, failed)
        if menu._zen_cover_reveal ~= reveal
                or menu._zen_cover_hydration_generation ~= reveal.generation then
            return false
        end
        menu._zen_cover_reveal = nil
        local refresh_mode
        local refresh_region
        local refresh_dither = false
        local full_region = false
        for _i, call in ipairs(reveal.dirty_calls) do
            local mode = call.refreshtype
            local region = call.refreshregion
            local dither = call.refreshdither
            if type(mode) == "function" then
                mode, region, dither = mode()
            end
            if not refresh_mode
                    or (refresh_mode_priority[mode] or 0)
                        > (refresh_mode_priority[refresh_mode] or 0) then
                refresh_mode = mode
            end
            if region == nil then
                full_region = true
            elseif not full_region then
                refresh_region = refresh_region and refresh_region:combine(region) or region
            end
            refresh_dither = refresh_dither or dither == true
        end
        local combined_refresh = #reveal.dirty_calls > 0 and menu.show_parent ~= nil
            and not fullscreen_overlay_covers_filemanager(menu)
        if combined_refresh then
            menu.show_parent.dithered = cover_refresh_dither(hydrated > 0 or menu.show_parent.dithered)
            local final_region = copy_region(reveal.refresh_region)
            if not final_region and not full_region then final_region = refresh_region end
            UIManager:setDirty(menu.show_parent, function()
                local dither = refresh_dither or hydrated > 0 or menu.show_parent.dithered == true
                return refresh_mode or "ui", final_region, cover_refresh_dither(dither)
            end)
        end
        local revealed_at = now()
        menu._zen_cover_initial_reveal_at = revealed_at
        menu._zen_cover_initial_reveal_generation = reveal.generation
        local input_to_reveal_ms = reveal.input_started_at
            and (revealed_at - reveal.input_started_at) * 1000 or 0
        logger.measure("Cover page revealed", (now() - reveal.started_at) * 1000,
            "page=", reveal.page,
            "reason=", reason,
            "queued=", reveal.queued or 0,
            "hydrated=", hydrated,
            "fallbacks=", #(menu.items_to_update or {}) + failed,
            "wall_ms=", math.floor((now() - reveal.started_at) * 1000 + 0.5),
            "input_to_reveal_submit_ms=",
                math.floor(input_to_reveal_ms * 10 + 0.5) / 10,
            "combined_refresh=", combined_refresh)
        return combined_refresh
    end

    local function item_refresh_region(item)
        local region = item and (item.refresh_dimen
            or (item[1] and item[1].dimen)
            or item.dimen)
        return copy_region(region)
    end

    local function sort_hydration_jobs(jobs)
        local ordered = {}
        for index = 1, #jobs do
            local region = item_refresh_region(jobs[index])
            ordered[index] = {
                item = jobs[index],
                index = index,
                x = region and region.x,
                y = region and region.y,
            }
        end
        table.sort(ordered, function(left, right)
            if left.y and right.y and left.y ~= right.y then return left.y < right.y end
            if left.y and not right.y then return true end
            if right.y and not left.y then return false end
            if left.x and right.x and left.x ~= right.x then return left.x < right.x end
            return left.index < right.index
        end)
        for index = 1, #ordered do jobs[index] = ordered[index].item end
    end

    local function submit_hydration_refresh(menu, generation, region, hydrated, failed)
        if not (region and menu.show_parent)
                or menu._zen_cover_hydration_generation ~= generation
                or cover_work_block_reason(menu)
                or fullscreen_overlay_covers_filemanager(menu) then
            return false
        end
        -- Extraction waves are accumulated before this point; never add a
        -- second e-ink refresh for the same visible page generation.
        if menu._zen_cover_refresh_submitted_generation == generation then
            logger.measure("Cover hydration refresh skipped", 0,
                "page=", menu.page,
                "generation=", generation,
                "reason=already_submitted")
            return false
        end
        menu._zen_cover_refresh_submitted_generation = generation
        menu.show_parent.dithered = cover_refresh_dither(hydrated > 0 or menu.show_parent.dithered)
        local full_color_refresh = hydrated > 0
            and Device.hasColorScreen and Device:hasColorScreen()
            and not (Device.isKobo and Device:isKobo())
            and not kindle_color_light_mode()
        local refresh_region = region
        if full_color_refresh then refresh_region = nil end
        UIManager:setDirty(menu.show_parent, function()
            local refreshtype = BookInfoManager:getSetting("flash_ui_cover_images")
                and "flashui" or "ui"
            return refreshtype, refresh_region, cover_refresh_dither(hydrated > 0)
        end)
        local full_area = menu.dimen and menu.dimen.w and menu.dimen.h
            and menu.dimen.w * menu.dimen.h or 0
        local region_pct = full_color_refresh and 100 or full_area > 0
            and math.floor(region.w * region.h * 1000 / full_area + 0.5) / 10 or 100
        local revealed_at = menu._zen_cover_initial_reveal_generation == generation
            and menu._zen_cover_initial_reveal_at or nil
        logger.measure("Cover hydration refresh submitted", 0,
            "page=", menu.page,
            "generation=", generation,
            "hydrated=", hydrated,
            "failed=", failed,
            "region_pct=", region_pct,
            "reveal_to_refresh_ms=", revealed_at
                and math.floor((now() - revealed_at) * 1000 + 0.5) or -1)
        return true
    end

    local function schedule_hydration(menu, supplied_jobs)
        if menu._zen_cover_collecting_reveal then return end
        if menu._zen_cover_hydrate_fn then return end
        local jobs = supplied_jobs or menu._zen_cover_hydration_items
        if type(jobs) ~= "table" or #jobs == 0 then
            return
        end
        if not supplied_jobs then menu._zen_cover_hydration_items = {} end
        local initial_batch = supplied_jobs ~= nil
        local generation = menu._zen_cover_hydration_generation
        local block_reason = cover_work_block_reason(menu)
        if block_reason then
            suspend_hydration(menu, jobs, generation)
            logger.measure("Cover hydration skipped", 0,
                "reason=" .. block_reason, "page=", menu.page)
            return
        end
        sort_hydration_jobs(jobs)
        local started_at = now()
        local work_ms = 0
        local hydrated = 0
        local failed = 0
        local chunks = 0
        local refresh_region
        local before = cache:stats()
        local before_render = render_cache:stats()
        local step
        step = function()
            if menu._zen_cover_hydrate_fn ~= step
                    or menu._zen_cover_hydration_generation ~= generation then
                return
            end
            local current_block_reason = cover_work_block_reason(menu)
            if current_block_reason then
                suspend_hydration(menu, jobs, generation, refresh_region)
                logger.measure("Cover hydration skipped", work_ms,
                    "reason=" .. current_block_reason, "page=", menu.page,
                    "wall_ms=", math.floor((now() - started_at) * 1000 + 0.5))
                return
            end
            if menu._zen_cover_poll_action and not initial_batch then
                UIManager:scheduleIn(COVER_POLL_S, step)
                return
            end
            local chunk_started_at = now()
            local processed = 0
            while #jobs > 0 and processed < HYDRATE_CHUNK
                    and (processed == 0 or now() - chunk_started_at < HYDRATE_BUDGET_S) do
                local item = table.remove(jobs, 1)
                processed = processed + 1
                local hydration_kind = item._zen_cover_hydration_kind
                local hydrating_folder = hydration_kind == "folder"
                item._zen_cover_hydration_queued = nil
                item._zen_cover_hydration_kind = nil
                if item.menu == menu then
                    if hydrating_folder then
                        item._zen_folder_hydrating = true
                    else
                        item._zen_cover_hydrating = true
                    end
                    local ok, hydrate_err = pcall(item.update, item)
                    item._zen_folder_hydrating = nil
                    item._zen_cover_hydrating = nil
                    if ok and item._has_cover_image then
                        hydrated = hydrated + 1
                        local region = item_refresh_region(item)
                        if region then
                            refresh_region = refresh_region
                                and refresh_region:combine(region) or region
                        end
                    else
                        failed = failed + 1
                        if not ok then
                            logger.warn("Cover hydration failed",
                                tostring(item.filepath), tostring(hydrate_err))
                        end
                    end
                end
                if hydrating_folder then break end
            end
            chunks = chunks + 1
            work_ms = work_ms + (now() - chunk_started_at) * 1000
            if #jobs > 0 then
                next_hydration_tick(step)
                return
            end
            local queued = menu._zen_cover_hydration_items or {}
            if #queued > 0 then
                menu._zen_cover_hydration_items = {}
                for index = 1, #queued do jobs[#jobs + 1] = queued[index] end
                sort_hydration_jobs(jobs)
                next_hydration_tick(step)
                return
            end
            menu._zen_cover_hydrate_fn = nil
            menu._zen_cover_hydration_active_items = nil
            local after = cache:stats()
            local after_render = render_cache:stats()
            logger.measure("Cover hydration completed", work_ms,
                "page=", menu.page,
                "hydrated=", hydrated,
                "failed=", failed,
                "chunks=", chunks,
                "full_reads=", delta(after, before, "full_reads"),
                "decode_reads=", delta(after, before, "decode_reads"),
                "render_cache_hits=", delta(after_render, before_render, "hits"),
                "render_shared_hits=", delta(after_render, before_render, "shared_hits"),
                "render_exact_copy_hits=",
                    delta(after_render, before_render, "exact_copy_hits"),
                "render_resized_hits=", delta(after_render, before_render, "resized_hits"),
                "wall_ms=", math.floor((now() - started_at) * 1000 + 0.5))
            local pending_region = copy_region(menu._zen_cover_pending_refresh)
            menu._zen_cover_pending_refresh = nil
            if pending_region then
                refresh_region = refresh_region
                    and refresh_region:combine(pending_region) or pending_region
            end
            if refresh_region and menu._zen_cover_poll_action then
                menu._zen_cover_pending_refresh = refresh_region
                logger.measure("Cover hydration refresh deferred", 0,
                    "page=", menu.page,
                    "generation=", generation,
                    "hydrated=", hydrated,
                    "failed=", failed,
                    "reason=extraction_pending")
            else
                local submitted = submit_hydration_refresh(
                    menu, generation, refresh_region, hydrated, failed)
                if not submitted and refresh_region
                        and cover_work_block_reason(menu)
                        and menu._zen_cover_hydration_generation == generation then
                    menu._zen_cover_pending_refresh = refresh_region
                end
            end
        end
        menu._zen_cover_hydration_active_items = jobs
        menu._zen_cover_hydrate_fn = step
        next_hydration_tick(step)
    end


    ctx.cancel, ctx.clear_hydration_items, ctx.cancel_hydration = cancel, clear_hydration_items, cancel_hydration
    ctx.suspend_hydration, ctx.cancel_extraction_launch = suspend_hydration, cancel_extraction_launch
    ctx.defer_extraction_launch = defer_extraction_launch
    ctx.resume_suspended_extraction_launch, ctx.copy_region = resume_suspended_extraction_launch, copy_region
    ctx.page_refresh_region, ctx.cover_refresh_dither = page_refresh_region, cover_refresh_dither
    ctx.call_with_scoped_dirty, ctx.flush_reveal = call_with_scoped_dirty, flush_reveal
    ctx.item_refresh_region, ctx.sort_hydration_jobs = item_refresh_region, sort_hydration_jobs
    ctx.submit_hydration_refresh, ctx.schedule_hydration = submit_hydration_refresh, schedule_hydration
end
