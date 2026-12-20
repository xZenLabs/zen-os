-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Decoding and rendering a whole page of covers ahead of a page turn.
return function(ctx)
    local BookInfoManager = require("bookinfomanager")
    local Device = require("device")
    local FileChooser = require("ui/widget/filechooser")
    local UIManager = require("ui/uimanager")
    local cache = require("common/data/cover_decode_cache")
    local render_cache = require("common/data/cover_render_cache")
    local memory_policy = require("common/data/memory_policy")
    local CoverUtils = require("common/books/cover_utils")
    local FolderCover = require("modules/library/cover_art/folder_cover")
    local State = require("common/core/state")
    local PAGE_WARM_MAX_FILES = tonumber(CoverUtils.MAX_FILES_PER_PAGE) or 12
    local CoverMenu, PAGE_WARM_COOLDOWN_S = ctx.CoverMenu, ctx.PAGE_WARM_COOLDOWN_S
    local PAGE_WARM_CPU_BUDGET_S, PRELOAD_TICK_S = ctx.PAGE_WARM_CPU_BUDGET_S, ctx.PRELOAD_TICK_S
    local add_folder_jobs, add_path, cancel = ctx.add_folder_jobs, ctx.add_path, ctx.cancel
    local cover_job_specs, delta = ctx.cover_job_specs, ctx.delta
    local home_covers_filemanager, is_extracting = ctx.home_covers_filemanager, ctx.is_extracting
    local logger, now = ctx.logger, ctx.now

    local function free_bitmap(bb)
        if bb and type(bb.free) == "function" then pcall(bb.free, bb) end
    end

    local function touch_cached_render(path, width, height)
        if type(render_cache.touchReusable) == "function" then
            return render_cache:touchReusable(path, width, height)
        end
        return (type(render_cache.hasReusable) == "function"
                and render_cache:hasReusable(path, width, height))
            or (type(render_cache.hasExact) == "function"
                and render_cache:hasExact(path, width, height))
    end

    local function warm_job(job, outcomes)
        if job.kind == "gallery" then
            local ok, warmed, cached = pcall(FolderCover.warmGallery,
                job.menu, job.entry, job.menu_text, job.width, job.height, {
                    cover_specs = job.cover_specs,
                    uniform = job.uniform,
                    entries = job.entries,
                    physical = job.physical,
                    count = job.count,
                    descriptor_cache_hit = job.descriptor_cache_hit,
                    enumeration_ms = job.enumeration_ms,
                    descriptor_exact = job.descriptor_exact,
                })
            if not ok then
                outcomes.failed = outcomes.failed + 1
            elseif warmed then
                outcomes.gallery_warmed = outcomes.gallery_warmed + 1
            elseif cached then
                outcomes.gallery_cached = outcomes.gallery_cached + 1
            else
                outcomes.failed = outcomes.failed + 1
            end
            return
        end
        if job.final_render and not job.preserve_aspect
                and touch_cached_render(job.path, job.render_width, job.render_height) then
            outcomes.final_render_cached = outcomes.final_render_cached + 1
            return
        end
        local decoded_cached = cache:has(job.path)
        local previous = State.cover_preload_active
        State.cover_preload_active = true
        local ok_info, info = pcall(BookInfoManager.getBookInfo,
            BookInfoManager, job.path, true)
        State.cover_preload_active = previous

        local has_real_cover = ok_info and info and info.cover_bb
            and info.has_cover and not info.ignore_cover
        if not job.final_render and has_real_cover then
            if decoded_cached then
                outcomes.decoded_cached = outcomes.decoded_cached + 1
            else
                outcomes.decoded_warmed = outcomes.decoded_warmed + 1
            end
            if info and info.cover_bb then
                free_bitmap(info.cover_bb)
                info.cover_bb = nil
            end
            return
        end
        if has_real_cover then
            if decoded_cached then
                outcomes.decoded_cached = outcomes.decoded_cached + 1
            else
                outcomes.decoded_warmed = outcomes.decoded_warmed + 1
            end
            local source = info.cover_bb
            info.cover_bb = nil
            local render_width, render_height = job.render_width, job.render_height
            if job.preserve_aspect then
                local source_w, source_h = tonumber(info.cover_w), tonumber(info.cover_h)
                if not source_w or source_w <= 0 or not source_h or source_h <= 0 then
                    local ok, width, height = pcall(function()
                        return source:getWidth(), source:getHeight()
                    end)
                    if ok then source_w, source_h = width, height end
                end
                render_width, render_height = CoverUtils.fitDims(
                    job.width, job.height, source_w, source_h)
            end
            local before = render_cache:stats()
            local ok_render, final, cache_owned = pcall(render_cache.renderShared, render_cache,
                job.path, source, render_width, render_height)
            local after = render_cache:stats()
            if ok_render and final and cache_owned then
                if type(render_cache.releaseShared) == "function" then
                    render_cache:releaseShared(job.path, final)
                end
                if delta(after, before, "puts") > 0 then
                    outcomes.final_render_warmed = outcomes.final_render_warmed + 1
                elseif delta(after, before, "hits") > 0 then
                    outcomes.final_render_cached = outcomes.final_render_cached + 1
                else
                    outcomes.failed = outcomes.failed + 1
                end
                return
            end
            if ok_render and final then free_bitmap(final) end
            outcomes.failed = outcomes.failed + 1
            return
        end

        if info and info.cover_bb then
            free_bitmap(info.cover_bb)
            info.cover_bb = nil
        end
        local before = render_cache:stats()
        local generated_result = { pcall(CoverUtils.genCoverShared,
            job.path, job.width, job.height, nil, info or false) }
        local ok_generated = generated_result[1]
        local generated = generated_result[2]
        local cache_owned = generated_result[5]
        local cache_key = generated_result[6]
        local after = render_cache:stats()
        if ok_generated and generated and cache_owned then
            if type(render_cache.releaseShared) == "function" then
                render_cache:releaseShared(cache_key, generated)
            end
            if delta(after, before, "puts") > 0 then
                outcomes.generated_warmed = outcomes.generated_warmed + 1
            elseif delta(after, before, "hits") > 0 then
                outcomes.generated_cached = outcomes.generated_cached + 1
            else
                outcomes.failed = outcomes.failed + 1
            end
            return
        end
        if ok_generated and generated then free_bitmap(generated) end
        outcomes.failed = outcomes.failed + 1
    end

    local function collect_cover_page_jobs(menu, items, page)
        local perpage = tonumber(menu.perpage)
        page = tonumber(page)
        local width, height, render_width, render_height, preserve_aspect =
            cover_job_specs(menu, true)
        if type(items) ~= "table" or not perpage or perpage < 1
                or not page or page < 1 or page % 1 ~= 0 or not width then
            return {}
        end
        local first = (page - 1) * perpage + 1
        local last = math.min(#items, first + perpage - 1)
        local folder_mode, folder_max_covers = CoverUtils.getMode()
        local jobs, gallery_jobs, seen, deferred_stack_jobs = {}, {}, {}, {}
        for index = first, last do
            local item = items[index]
            if type(item) == "table" then
                local is_file = item.is_file or item.file
                    or (item.attr and item.attr.mode == "file")
                if is_file then
                    add_path(jobs, seen, item.path or item.file,
                        width, height, render_width, render_height, true, preserve_aspect)
                else
                    add_folder_jobs(menu, item, jobs, gallery_jobs, seen,
                        folder_mode, folder_max_covers, width, height,
                        render_width, render_height, preserve_aspect,
                        PAGE_WARM_MAX_FILES, deferred_stack_jobs)
                end
                if #jobs + #gallery_jobs >= PAGE_WARM_MAX_FILES then break end
            end
        end
        for _i, job in ipairs(gallery_jobs) do jobs[#jobs + 1] = job end
        for _i, job in ipairs(deferred_stack_jobs) do
            if #jobs >= PAGE_WARM_MAX_FILES then break end
            add_path(jobs, seen, job.path, job.width, job.height,
                job.render_width, job.render_height,
                job.final_render, job.preserve_aspect)
        end
        return jobs
    end

    local function page_warm_outcomes()
        return {
            decoded_warmed = 0,
            decoded_cached = 0,
            final_render_warmed = 0,
            final_render_cached = 0,
            generated_warmed = 0,
            generated_cached = 0,
            gallery_warmed = 0,
            gallery_cached = 0,
            failed = 0,
        }
    end

    local function page_warm_total(outcomes, suffix)
        return (outcomes["final_render_" .. suffix] or 0)
            + (outcomes["generated_" .. suffix] or 0)
            + (outcomes["gallery_" .. suffix] or 0)
    end

    local function finish_cover_page_warm(menu, state, message, reason)
        if menu._zen_cover_page_warm_state ~= state then return false end
        if state.step then UIManager:unschedule(state.step) end
        menu._zen_cover_page_warm_state = nil
        menu._zen_cover_page_warm_fn = nil
        local outcomes = state.outcomes
        logger.measure(message, state.work_s * 1000,
            "page=", state.page,
            "cover_jobs=", state.total,
            "processed=", state.total - #state.jobs,
            "remaining=", #state.jobs,
            "warmed=", page_warm_total(outcomes, "warmed"),
            "already_cached=", page_warm_total(outcomes, "cached"),
            "failed=", outcomes.failed,
            "bursts=", state.bursts,
            "reason=", reason,
            "wall_ms=", math.floor((now() - state.started_at) * 1000 + 0.5))
        if reason == "completed" and type(state.on_complete) == "function" then
            local ok, err = pcall(state.on_complete, menu, state.page)
            if not ok then
                logger.warn("Cover page idle warm completion failed", tostring(err))
            end
        end
        return true
    end

    local function cancel_cover_page_warm(menu, reason)
        local state = menu and menu._zen_cover_page_warm_state
        if type(state) ~= "table" then return false end
        return finish_cover_page_warm(
            menu, state, "Cover page idle warm cancelled", reason or "cancelled")
    end

    local function warm_cover_page(menu, items, page, on_complete)
        if menu._zen_needs_full_listing ~= true then return false, "listing_visible" end
        if not home_covers_filemanager(menu) then return false, "not_hidden" end
        if Device.screen_saver_mode == true then return false, "screen_saver" end
        if State.suppress_filemanager_covers == true
                or menu.no_refresh_covers == true or menu.cover_specs == false
                or menu._do_cover_images == false then
            return false, "covers_suppressed"
        end
        local jobs = collect_cover_page_jobs(menu, items, page)
        if #jobs == 0 then return false, "no_files" end
        local profile = memory_policy.applyCoverBudgets(render_cache, cache)
        if not memory_policy.canPreload(profile) then
            return false, "memory_" .. tostring(profile.pressure)
        end
        if is_extracting() then return false, "background_extraction" end

        cancel_cover_page_warm(menu, "replaced")
        cancel(menu)
        local state = {
            jobs = jobs,
            total = #jobs,
            page = page,
            started_at = now(),
            work_s = 0,
            burst_work_s = 0,
            bursts = 1,
            outcomes = page_warm_outcomes(),
            on_complete = on_complete,
        }
        local step
        step = function()
            if menu._zen_cover_page_warm_state ~= state
                    or menu._zen_cover_page_warm_fn ~= step then return end
            local reason
            if menu._zen_needs_full_listing ~= true then
                reason = "listing_visible"
            elseif not home_covers_filemanager(menu) then
                reason = "not_hidden"
            elseif Device.screen_saver_mode == true then
                reason = "screen_saver"
            elseif State.suppress_filemanager_covers == true then
                reason = "covers_suppressed"
            elseif menu._zen_cover_hydrate_fn then
                reason = "hydration_active"
            else
                local current_profile = memory_policy.applyCoverBudgets(render_cache, cache)
                if not memory_policy.canPreload(current_profile) then
                    reason = "memory_" .. tostring(current_profile.pressure)
                elseif is_extracting() then
                    reason = "background_extraction"
                end
            end
            if reason then
                finish_cover_page_warm(
                    menu, state, "Cover page idle warm cancelled", reason)
                return
            end

            local job = table.remove(state.jobs, 1)
            local started_at = now()
            warm_job(job, state.outcomes)
            local elapsed_s = now() - started_at
            state.work_s = state.work_s + elapsed_s
            state.burst_work_s = state.burst_work_s + elapsed_s
            if #state.jobs == 0 then
                finish_cover_page_warm(
                    menu, state, "Cover page idle warm completed", "completed")
            elseif state.burst_work_s >= PAGE_WARM_CPU_BUDGET_S then
                state.burst_work_s = 0
                state.bursts = state.bursts + 1
                UIManager:scheduleIn(PAGE_WARM_COOLDOWN_S, step)
            else
                UIManager:scheduleIn(PRELOAD_TICK_S, step)
            end
        end
        state.step = step
        menu._zen_cover_page_warm_state = state
        menu._zen_cover_page_warm_fn = step
        UIManager:scheduleIn(PRELOAD_TICK_S, step)
        return true
    end

    CoverMenu._zen_warm_cover_page = warm_cover_page
    FileChooser._zen_warm_cover_page = warm_cover_page
    CoverMenu._zen_cancel_warm_cover_page = cancel_cover_page_warm
    FileChooser._zen_cancel_warm_cover_page = cancel_cover_page_warm

    ctx.touch_cached_render, ctx.warm_job = touch_cached_render, warm_job
    ctx.cancel_cover_page_warm = cancel_cover_page_warm
end
