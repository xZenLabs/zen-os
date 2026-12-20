-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Preloading book status for the next pages in small idle chunks.
return function(ctx)
    local Device = require("device")
    local UIManager = require("ui/uimanager")
    local book_status = require("common/books/book_status")
    local cache = require("common/data/cover_decode_cache")
    local render_cache = require("common/data/cover_render_cache")
    local memory_policy = require("common/data/memory_policy")
    local STATUS_PRELOAD_DELAY_S = 0.05
    local STATUS_PRELOAD_CHUNK = 4
    local STATUS_PRELOAD_BUDGET_S = 0.015
    local PRELOAD_TICK_S, cover_work_block_reason = ctx.PRELOAD_TICK_S, ctx.cover_work_block_reason
    local is_extracting, logger, now = ctx.is_extracting, ctx.logger, ctx.now

    local function finish_status_preload(menu, state, message, reason)
        if menu._zen_cover_status_preload_state ~= state then return false end
        if state.step then UIManager:unschedule(state.step) end
        menu._zen_cover_status_preload_state = nil
        menu._zen_cover_status_preload_fn = nil
        menu._zen_cover_status_preload_jobs = nil
        logger.measure(message, state.work_ms,
            "target_page=", state.target_page,
            "status_jobs=", state.total,
            "warmed=", state.warmed,
            "failed=", state.failed,
            "remaining=", #state.jobs,
            "reason=", reason,
            "wall_ms=", math.floor((now() - state.started_at) * 1000 + 0.5))
        return true
    end

    local function status_preload_block_reason(menu)
        local reason = cover_work_block_reason(menu)
        if reason then return reason end
        if Device.screen_saver_mode == true then return "screen_saver" end
        if menu.no_refresh_covers == true or menu.cover_specs == false
                or menu._do_cover_images == false then
            return "covers_disabled"
        end
        local profile = memory_policy.applyCoverBudgets(render_cache, cache)
        if not memory_policy.canPreload(profile) then
            return "memory_" .. tostring(profile.pressure)
        end
        if is_extracting() then return "background_extraction" end
    end

    local function schedule_status_preload(menu, jobs, target_page)
        if type(jobs) ~= "table" or #jobs == 0 then return false end
        local reason = status_preload_block_reason(menu)
        if reason then
            logger.measure("Cover status preload skipped", 0,
                "target_page=", target_page,
                "status_jobs=", #jobs,
                "reason=", reason)
            return false
        end
        local state = {
            jobs = jobs,
            total = #jobs,
            target_page = target_page,
            started_at = now(),
            work_ms = 0,
            warmed = 0,
            failed = 0,
        }
        local step
        step = function()
            if menu._zen_cover_status_preload_state ~= state
                    or menu._zen_cover_status_preload_fn ~= step then return end
            local current_reason = status_preload_block_reason(menu)
            if current_reason then
                finish_status_preload(
                    menu, state, "Cover status preload skipped", current_reason)
                return
            end
            local chunk_started_at = now()
            local deadline = chunk_started_at + STATUS_PRELOAD_BUDGET_S
            local processed = 0
            while processed < STATUS_PRELOAD_CHUNK and #state.jobs > 0
                    and (processed == 0 or now() < deadline) do
                local path = table.remove(state.jobs, 1)
                processed = processed + 1
                local ok = pcall(book_status.getFileStatusData, path)
                if ok then
                    state.warmed = state.warmed + 1
                else
                    state.failed = state.failed + 1
                end
            end
            state.work_ms = state.work_ms + (now() - chunk_started_at) * 1000
            if #state.jobs > 0 then
                UIManager:scheduleIn(PRELOAD_TICK_S, step)
                return
            end
            finish_status_preload(
                menu, state, "Cover status preload completed", "completed")
        end
        state.step = step
        menu._zen_cover_status_preload_state = state
        menu._zen_cover_status_preload_fn = step
        menu._zen_cover_status_preload_jobs = jobs
        UIManager:scheduleIn(STATUS_PRELOAD_DELAY_S, step)
        return true
    end

    ctx.schedule_status_preload = schedule_status_preload
end
