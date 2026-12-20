-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Warming the next pages' covers in bounded idle chunks after a page settles.
return function(ctx)
    local UIManager = require("ui/uimanager")
    local cache = require("common/data/cover_decode_cache")
    local render_cache = require("common/data/cover_render_cache")
    local memory_policy = require("common/data/memory_policy")
    local CoverUtils = require("common/books/cover_utils")
    local FolderCover = require("modules/library/cover_art/folder_cover")
    local PRELOAD_DELAY_S = 0.35
    local PRELOAD_CHUNK = 4
    local PRELOAD_BUDGET_S = 0.03
    local PRELOAD_TICK_S, cancel, collect_jobs = ctx.PRELOAD_TICK_S, ctx.cancel, ctx.collect_jobs
    local cover_work_block_reason, delta, is_extracting = ctx.cover_work_block_reason, ctx.delta, ctx.is_extracting
    local logger, now, schedule_status_preload = ctx.logger, ctx.now, ctx.schedule_status_preload
    local touch_cached_render, warm_job = ctx.touch_cached_render, ctx.warm_job

    local function schedule(menu, memory_profile)
        cancel(menu)
        local block_reason = cover_work_block_reason(menu)
        if block_reason then
            logger.measure("Cover preload skipped", 0,
                "reason=" .. block_reason, "page=", menu.page)
            return
        end
        if menu.no_refresh_covers == true or menu.cover_specs == false
                or menu._do_cover_images == false then
            return
        end
        -- Only an actual page turn predicts the next page; plain opens/refreshes don't preload.
        local direction = menu._zen_cover_preload_direction
        if not direction then return end
        menu._zen_cover_preload_direction = nil
        local jobs, target_pages, status_jobs = collect_jobs(menu, direction)
        if #jobs == 0 and #status_jobs == 0 then return end
        local target_page = target_pages[1]
        schedule_status_preload(menu, status_jobs, target_page)
        if #jobs == 0 then return end
        local cover_w, cover_h = jobs[1].width, jobs[1].height
        local cover_jobs = #jobs
        local already_final = 0
        local already_generated = 0
        local already_gallery = 0
        local pending = {}
        local hydration_active = menu._zen_cover_hydrate_fn ~= nil
        for _i, job in ipairs(jobs) do
            local cached_job = false
            if not hydration_active and job.kind == "gallery"
                    and type(FolderCover.isGalleryCached) == "function" then
                cached_job = FolderCover.isGalleryCached(
                    job.menu, job.entry, job.menu_text, job.width, job.height, {
                        entries = job.entries,
                        uniform = job.uniform,
                    })
                if cached_job then already_gallery = already_gallery + 1 end
            elseif not hydration_active and job.final_render and not job.preserve_aspect
                    and touch_cached_render(
                        job.path, job.render_width, job.render_height) then
                cached_job = true
                already_final = already_final + 1
            elseif not hydration_active
                    and type(CoverUtils.hasCachedGeneratedCover) == "function" then
                local metadata = type(cache.getFreshMetadata) == "function"
                    and cache:getFreshMetadata(job.path, now(), 30) or nil
                if type(metadata) == "table" and metadata.cover_fetched
                        and (not metadata.has_cover or metadata.ignore_cover) then
                    cached_job = CoverUtils.hasCachedGeneratedCover(
                        job.path, job.width, job.height, nil, metadata)
                    if cached_job then already_generated = already_generated + 1 end
                end
            end
            if not cached_job then pending[#pending + 1] = job end
        end
        jobs = pending
        local already_cached = already_final + already_generated + already_gallery
        if #jobs == 0 then
            logger.measure("Cover preload completed", 0,
                "target_page=", target_page,
                "lookahead_pages=", #target_pages,
                "cover_jobs=", cover_jobs,
                "cover_w=", cover_w,
                "cover_h=", cover_h,
                "warmed=", 0,
                "already_cached=", already_cached,
                "decoded_warmed=", 0,
                "decoded_cached=", 0,
                "final_render_warmed=", 0,
                "final_render_cached=", already_final,
                "generated_warmed=", 0,
                "generated_cached=", already_generated,
                "gallery_warmed=", 0,
                "gallery_cached=", already_gallery,
                "failed=", 0,
                "wall_ms=", 0)
            return
        end
        memory_profile = memory_profile
            or memory_policy.applyCoverBudgets(render_cache, cache)
        if not memory_policy.canPreload(memory_profile) then
            logger.measure("Cover preload skipped", 0,
                "reason=memory_" .. tostring(memory_profile.pressure),
                "target_page=", target_page,
                "lookahead_pages=", #target_pages,
                "cover_jobs=", cover_jobs,
                "queued=", #jobs)
            return
        end
        if is_extracting() then
            logger.measure("Cover preload skipped", 0,
                "reason=background_extraction",
                "target_page=", target_page,
                "lookahead_pages=", #target_pages,
                "cover_jobs=", cover_jobs,
                "queued=", #jobs)
            return
        end

        menu._zen_cover_preload_jobs = jobs
        local started_at = now()
        local before_render = render_cache:stats()
        local work_ms = 0
        local outcomes = {
            decoded_warmed = 0,
            decoded_cached = 0,
            final_render_warmed = 0,
            final_render_cached = already_final,
            generated_warmed = 0,
            generated_cached = already_generated,
            gallery_warmed = 0,
            gallery_cached = already_gallery,
            failed = 0,
        }

        local step
        step = function()
            if menu._zen_cover_preload_fn ~= step then return end
            local current_block_reason = cover_work_block_reason(menu)
            if current_block_reason then
                menu._zen_cover_preload_fn = nil
                menu._zen_cover_preload_jobs = nil
                logger.measure("Cover preload skipped", work_ms,
                    "reason=" .. current_block_reason,
                    "target_page=", target_page,
                    "lookahead_pages=", #target_pages,
                    "cover_jobs=", cover_jobs,
                    "queued=", #jobs,
                    "wall_ms=", math.floor((now() - started_at) * 1000 + 0.5))
                return
            end
            if menu._zen_cover_hydrate_fn then
                UIManager:scheduleIn(PRELOAD_TICK_S, step)
                return
            end
            local current_memory = memory_policy.applyCoverBudgets(render_cache, cache)
            if not memory_policy.canPreload(current_memory) then
                menu._zen_cover_preload_fn = nil
                menu._zen_cover_preload_jobs = nil
                logger.measure("Cover preload skipped", work_ms,
                    "reason=memory_" .. tostring(current_memory.pressure),
                    "target_page=", target_page,
                    "lookahead_pages=", #target_pages,
                    "cover_jobs=", cover_jobs,
                    "queued=", #jobs,
                    "wall_ms=", math.floor((now() - started_at) * 1000 + 0.5))
                return
            end
            if is_extracting() then
                menu._zen_cover_preload_fn = nil
                menu._zen_cover_preload_jobs = nil
                logger.measure("Cover preload skipped", work_ms,
                    "reason=background_extraction_after_delay",
                    "target_page=", target_page,
                    "lookahead_pages=", #target_pages,
                    "cover_jobs=", cover_jobs,
                    "queued=", #jobs,
                    "wall_ms=", math.floor((now() - started_at) * 1000 + 0.5))
                return
            end
            local chunk_started_at = now()
            local deadline = chunk_started_at + PRELOAD_BUDGET_S
            local processed = 0
            while processed < PRELOAD_CHUNK and #jobs > 0
                    and (processed == 0 or now() < deadline) do
                local job = table.remove(jobs, 1)
                processed = processed + 1
                warm_job(job, outcomes)
            end
            work_ms = work_ms + (now() - chunk_started_at) * 1000
            if #jobs > 0 then
                UIManager:scheduleIn(PRELOAD_TICK_S, step)
                return
            end
            menu._zen_cover_preload_fn = nil
            menu._zen_cover_preload_jobs = nil
            local after_render = render_cache:stats()
            logger.measure("Cover preload completed", work_ms,
                "target_page=", target_page,
                "lookahead_pages=", #target_pages,
                "cover_jobs=", cover_jobs,
                "cover_w=", cover_w,
                "cover_h=", cover_h,
                "warmed=", outcomes.final_render_warmed + outcomes.generated_warmed
                    + outcomes.gallery_warmed,
                "already_cached=", outcomes.final_render_cached + outcomes.generated_cached
                    + outcomes.gallery_cached,
                "decoded_warmed=", outcomes.decoded_warmed,
                "decoded_cached=", outcomes.decoded_cached,
                "final_render_warmed=", outcomes.final_render_warmed,
                "final_render_cached=", outcomes.final_render_cached,
                "generated_warmed=", outcomes.generated_warmed,
                "generated_cached=", outcomes.generated_cached,
                "gallery_warmed=", outcomes.gallery_warmed,
                "gallery_cached=", outcomes.gallery_cached,
                "failed=", outcomes.failed,
                "render_shared_hits=", delta(after_render, before_render, "shared_hits"),
                "render_exact_copy_hits=",
                    delta(after_render, before_render, "exact_copy_hits"),
                "render_resized_hits=", delta(after_render, before_render, "resized_hits"),
                "wall_ms=", math.floor((now() - started_at) * 1000 + 0.5))
        end
        menu._zen_cover_preload_fn = step
        UIManager:scheduleIn(PRELOAD_DELAY_S, step)
    end

    ctx.schedule = schedule
end
