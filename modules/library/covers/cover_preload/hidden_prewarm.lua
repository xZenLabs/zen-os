-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Warming a folder's covers while the library is hidden under Home.
return function(ctx)
    local Device = require("device")
    local FileChooser = require("ui/widget/filechooser")
    local UIManager = require("ui/uimanager")
    local cache = require("common/data/cover_decode_cache")
    local render_cache = require("common/data/cover_render_cache")
    local memory_policy = require("common/data/memory_policy")
    local State = require("common/core/state")
    local HIDDEN_FOLDER_PREWARM_RETRY_S = 0.5
    local HIDDEN_FOLDER_PREWARM_MAX_RETRIES = 6
    local CoverMenu, PAGE_WARM_COOLDOWN_S = ctx.CoverMenu, ctx.PAGE_WARM_COOLDOWN_S
    local PAGE_WARM_CPU_BUDGET_S, PRELOAD_TICK_S = ctx.PAGE_WARM_CPU_BUDGET_S, ctx.PRELOAD_TICK_S
    local clear_hydration_items, cover_refresh_dither = ctx.clear_hydration_items, ctx.cover_refresh_dither
    local hidden_home_bootstrap, is_extracting, logger = ctx.hidden_home_bootstrap, ctx.is_extracting, ctx.logger
    local now, sort_hydration_jobs = ctx.now, ctx.sort_hydration_jobs

    local function preserve_hidden_folder_jobs(menu, state)
        local jobs = state.jobs or {}
        local retry_jobs = state.retry_jobs or {}
        if menu._zen_cover_hydration_generation ~= state.generation then
            clear_hydration_items(jobs)
            clear_hydration_items(retry_jobs)
            return 0
        end
        local remaining = #jobs + #retry_jobs
        if remaining == 0 then return 0 end
        local suspended = menu._zen_cover_suspended_hydration_items
        if menu._zen_cover_suspended_hydration_generation ~= state.generation
                or type(suspended) ~= "table" then
            clear_hydration_items(suspended)
            suspended = {}
        end
        for index = 1, #jobs do suspended[#suspended + 1] = jobs[index] end
        for index = 1, #retry_jobs do suspended[#suspended + 1] = retry_jobs[index] end
        menu._zen_cover_suspended_hydration_items = suspended
        menu._zen_cover_suspended_hydration_generation = state.generation
        return remaining
    end

    local function discard_hidden_folder_jobs(menu, state)
        clear_hydration_items(state and state.jobs)
        clear_hydration_items(state and state.retry_jobs)
        clear_hydration_items(menu._zen_cover_suspended_hydration_items)
        menu._zen_cover_suspended_hydration_items = nil
        menu._zen_cover_suspended_hydration_generation = nil
        menu._zen_cover_pending_refresh = nil
    end

    local function cancel_hidden_folder_prewarm(menu, reason, mode)
        local state = menu and menu._zen_hidden_folder_prewarm_state
        if not menu then return false end
        mode = mode == "discard" and "discard" or "preserve"
        if type(state) ~= "table" then
            if mode == "discard" then discard_hidden_folder_jobs(menu) end
            return false
        end
        if state.step then UIManager:unschedule(state.step) end
        menu._zen_hidden_folder_prewarm_state = nil
        local remaining
        if mode == "discard" then
            remaining = #state.jobs + #(state.retry_jobs or {})
            discard_hidden_folder_jobs(menu, state)
        else
            remaining = preserve_hidden_folder_jobs(menu, state)
        end
        logger.measure("Hidden folder cover prewarm cancelled", state.work_s * 1000,
            "page=", menu.page,
            "jobs=", state.total,
            "processed=", state.processed,
            "remaining=", remaining,
            "warmed=", state.warmed,
            "failed=", state.failed,
            "deferrals=", state.deferrals,
            "mode=", mode,
            "reason=", reason or "cancelled",
            "wall_ms=", math.floor((now() - state.started_at) * 1000 + 0.5))
        return true
    end

    local function hidden_folder_prewarm_block_reason(menu, state)
        if menu._zen_cover_hydration_generation ~= state.generation then
            return "generation_changed"
        end
        if not hidden_home_bootstrap(menu) then return "not_hidden" end
        if Device.screen_saver_mode == true then return "screen_saver" end
        if State.suppress_filemanager_covers == true then
            return "covers_suppressed"
        end
        if menu.no_refresh_covers == true then return "refresh_suppressed" end
        if menu.cover_specs == false or menu._do_cover_images == false then
            return "covers_disabled"
        end
        if is_extracting() then return "background_extraction" end
        local profile = memory_policy.applyCoverBudgets(render_cache, cache)
        if not memory_policy.canPreload(profile) then
            return "memory_" .. tostring(profile.pressure)
        end
        local ok, safe = pcall(state.guard)
        if not ok or safe ~= true then return "home_not_top" end
    end

    local function retryable_hidden_folder_block(reason)
        return reason == "background_extraction" or reason == "home_not_top"
            or reason == "covers_suppressed"
            or (type(reason) == "string" and reason:sub(1, 7) == "memory_")
    end

    local function start_hidden_folder_prewarm(menu, guard)
        if type(guard) ~= "function" then return false, "guard_missing" end
        if menu._zen_cover_hydrate_fn then return false, "hydration_active" end
        if menu._zen_hidden_folder_prewarm_state then
            return false, "already_running"
        end
        local generation = menu._zen_cover_hydration_generation
        local suspended = menu._zen_cover_suspended_hydration_items
        if type(suspended) ~= "table" or #suspended == 0
                or menu._zen_cover_suspended_hydration_generation ~= generation then
            return false, "no_folder_jobs"
        end
        local jobs = {}
        local retained = {}
        for _i, item in ipairs(suspended) do
            if item._zen_cover_hydration_kind == "folder" then
                jobs[#jobs + 1] = item
            else
                retained[#retained + 1] = item
            end
        end
        if #jobs == 0 then return false, "no_folder_jobs" end
        local state = {
            generation = generation,
            guard = guard,
            jobs = jobs,
            total = #jobs,
            started_at = now(),
            work_s = 0,
            burst_work_s = 0,
            bursts = 1,
            deferrals = 0,
            processed = 0,
            warmed = 0,
            failed = 0,
            retry_jobs = {},
            suppressed_dirty = 0,
        }
        local block_reason = hidden_folder_prewarm_block_reason(menu, state)
        if block_reason and not retryable_hidden_folder_block(block_reason) then
            return false, block_reason
        end
        menu._zen_cover_suspended_hydration_items = #retained > 0 and retained or nil
        menu._zen_cover_suspended_hydration_generation = #retained > 0
            and generation or nil
        sort_hydration_jobs(jobs)

        local step
        step = function()
            if menu._zen_hidden_folder_prewarm_state ~= state then return end
            local reason = hidden_folder_prewarm_block_reason(menu, state)
            if reason then
                if retryable_hidden_folder_block(reason)
                        and state.deferrals < HIDDEN_FOLDER_PREWARM_MAX_RETRIES then
                    state.deferrals = state.deferrals + 1
                    logger.measure("Hidden folder cover prewarm deferred", state.work_s * 1000,
                        "page=", menu.page,
                        "remaining=", #jobs + #state.retry_jobs,
                        "retry=", state.deferrals,
                        "max_retries=", HIDDEN_FOLDER_PREWARM_MAX_RETRIES,
                        "reason=", reason)
                    UIManager:scheduleIn(HIDDEN_FOLDER_PREWARM_RETRY_S, step)
                else
                    local mode = reason == "generation_changed" and "discard" or "preserve"
                    cancel_hidden_folder_prewarm(menu, reason, mode)
                end
                return
            end

            local item = table.remove(jobs, 1)
            local started_at = now()
            item._zen_cover_hydration_queued = nil
            item._zen_cover_hydration_kind = nil
            local ok, hydrate_err = false, "stale item"
            if item.menu == menu then
                item._zen_folder_hydrating = true
                local original_set_dirty = UIManager.setDirty
                UIManager.setDirty = function()
                    state.suppressed_dirty = state.suppressed_dirty + 1
                end
                ok, hydrate_err = pcall(item.update, item)
                UIManager.setDirty = original_set_dirty
                item._zen_folder_hydrating = nil
            end
            local elapsed_s = now() - started_at
            state.work_s = state.work_s + elapsed_s
            state.burst_work_s = state.burst_work_s + elapsed_s
            state.processed = state.processed + 1
            if ok and item._has_cover_image then
                state.warmed = state.warmed + 1
                if menu.show_parent then menu.show_parent.dithered = cover_refresh_dither(true) end
            else
                state.failed = state.failed + 1
                item._zen_cover_hydration_queued = true
                item._zen_cover_hydration_kind = "folder"
                state.retry_jobs[#state.retry_jobs + 1] = item
                if not ok then
                    logger.warn("Hidden folder cover prewarm failed",
                        tostring(item.filepath), tostring(hydrate_err))
                end
            end

            if #jobs == 0 then
                menu._zen_hidden_folder_prewarm_state = nil
                local unresolved = preserve_hidden_folder_jobs(menu, state)
                logger.measure("Hidden folder cover prewarm completed", state.work_s * 1000,
                    "page=", menu.page,
                    "jobs=", state.total,
                    "warmed=", state.warmed,
                    "failed=", state.failed,
                    "unresolved=", unresolved,
                    "bursts=", state.bursts,
                    "deferrals=", state.deferrals,
                    "suppressed_dirty=", state.suppressed_dirty,
                    "wall_ms=", math.floor((now() - state.started_at) * 1000 + 0.5))
            elseif state.burst_work_s >= PAGE_WARM_CPU_BUDGET_S then
                state.burst_work_s = 0
                state.bursts = state.bursts + 1
                UIManager:scheduleIn(PAGE_WARM_COOLDOWN_S, step)
            else
                UIManager:scheduleIn(PRELOAD_TICK_S, step)
            end
        end
        state.step = step
        menu._zen_hidden_folder_prewarm_state = state
        local delay = block_reason and HIDDEN_FOLDER_PREWARM_RETRY_S or PRELOAD_TICK_S
        if block_reason then state.deferrals = 1 end
        UIManager:scheduleIn(delay, step)
        logger.measure("Hidden folder cover prewarm started", 0,
            "page=", menu.page,
            "generation=", generation,
            "jobs=", state.total,
            "retained=", #retained,
            "deferred_reason=", block_reason or "none")
        return true, state.total
    end

    CoverMenu._zen_start_hidden_folder_prewarm = start_hidden_folder_prewarm
    FileChooser._zen_start_hidden_folder_prewarm = start_hidden_folder_prewarm
    CoverMenu._zen_cancel_hidden_folder_prewarm = cancel_hidden_folder_prewarm
    FileChooser._zen_cancel_hidden_folder_prewarm = cancel_hidden_folder_prewarm

    ctx.cancel_hidden_folder_prewarm = cancel_hidden_folder_prewarm
    ctx.start_hidden_folder_prewarm = start_hidden_folder_prewarm
end
