-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- A faster cover poll while CoverBrowser extracts the visible page.
return function(ctx)
    local BookInfoManager = require("bookinfomanager")
    local UIManager = require("ui/uimanager")
    local COVER_POLL_SETTLE_LIMIT = 5
    local COVER_POLL_S, copy_region, cover_poll_delay = ctx.COVER_POLL_S, ctx.copy_region, ctx.cover_poll_delay
    local cover_work_block_reason, is_extracting = ctx.cover_work_block_reason, ctx.is_extracting
    local is_extracting_files, item_refresh_region = ctx.is_extracting_files, ctx.item_refresh_region
    local logger, now, reconcile_completed_extraction = ctx.logger, ctx.now, ctx.reconcile_completed_extraction
    local schedule_hydration, submit_hydration_refresh = ctx.schedule_hydration, ctx.submit_hydration_refresh
    local suspend_hydration = ctx.suspend_hydration

    -- CoverMenu only checks its extraction batch once a second. Polling at the
    -- same initial cadence as Bookshelf makes each committed cover visible
    -- promptly, without changing extraction order or adding a second process.
    local function release_cover_poll(menu, poll)
        UIManager:unschedule(poll)
        if menu._zen_cover_poll_action ~= poll then return end
        if menu.items_update_action == poll then
            menu.items_update_action = menu._zen_cover_poll_original
        end
        menu._zen_cover_poll_action = nil
        menu._zen_cover_poll_original = nil
        menu._zen_cover_poll_generation = nil
    end

    local function accelerate_cover_poll(menu)
        if cover_work_block_reason(menu) then return end
        local original = menu.items_update_action
        local generation = menu._zen_cover_hydration_generation
        local active_poll = menu._zen_cover_poll_action
        if active_poll then
            if original == active_poll
                    and menu._zen_cover_poll_generation == generation then
                return
            end
            if original == active_poll then
                original = menu._zen_cover_poll_original
            end
            release_cover_poll(menu, active_poll)
        end
        if type(original) ~= "function" then return end

        UIManager:unschedule(original)
        local settle_polls = 0
        local polls = 0
        local poll
        poll = function()
            if menu._zen_cover_poll_action ~= poll
                    or menu.items_update_action ~= poll
                    or menu._zen_cover_hydration_generation ~= generation then
                release_cover_poll(menu, poll)
                return
            end
            local block_reason = cover_work_block_reason(menu)
            if block_reason then
                release_cover_poll(menu, poll)
                if menu._zen_cover_hydrate_fn then
                    suspend_hydration(menu, nil, generation)
                end
                logger.measure("Cover extraction poll stopped", 0,
                    "reason=" .. block_reason,
                    "page=", menu.page)
                return
            end
            local before = #(menu.items_to_update or {})
            local before_items = {}
            for index = 1, before do
                local item = menu.items_to_update[index]
                if item then before_items[item] = item_refresh_region(item) end
            end
            local started_at = now()
            if not is_extracting_files() then reconcile_completed_extraction() end
            local original_setDirty = UIManager.setDirty
            local held_paint = false
            UIManager.setDirty = function(ui, widget, ...)
                if widget == menu.show_parent then
                    held_paint = true
                    return
                end
                return original_setDirty(ui, widget, ...)
            end
            local poll_result = { pcall(original) }
            UIManager.setDirty = original_setDirty
            if not poll_result[1] then error(poll_result[2]) end
            schedule_hydration(menu)
            local remaining = #(menu.items_to_update or {})
            local remaining_items = {}
            for index = 1, remaining do
                remaining_items[menu.items_to_update[index]] = true
            end
            local changed_region
            for item, region in pairs(before_items) do
                if not remaining_items[item] then
                    local path = item.filepath
                    local active = BookInfoManager._zen_cover_extract_active
                    if path and type(active) == "table" then
                        local ready_paths = BookInfoManager._zen_cover_extract_ready_paths
                        if type(ready_paths) ~= "table" then
                            ready_paths = {}
                            BookInfoManager._zen_cover_extract_ready_paths = ready_paths
                        end
                        ready_paths[path] = true
                    end
                    if region then
                        changed_region = changed_region
                            and changed_region:combine(region) or region
                    end
                end
            end
            UIManager:unschedule(poll)
            if before ~= remaining then
                logger.measure("Cover extraction poll", (now() - started_at) * 1000,
                    "page=", menu.page,
                    "updated=", before - remaining,
                    "remaining=", remaining)
            end
            if held_paint and changed_region then
                local pending = copy_region(menu._zen_cover_pending_refresh)
                menu._zen_cover_pending_refresh = pending
                    and pending:combine(changed_region) or changed_region
            end
            local still_extracting = is_extracting()
            if remaining > 0 and not still_extracting then
                settle_polls = remaining < before and 0 or settle_polls + 1
            else
                settle_polls = 0
            end
            local keep_polling = menu.items_update_action == poll and remaining > 0
                and (still_extracting or settle_polls < COVER_POLL_SETTLE_LIMIT)
            local hydration_pending = menu._zen_cover_hydrate_fn ~= nil
                or #(menu._zen_cover_hydration_items or {}) > 0
            if menu._zen_cover_pending_refresh and not hydration_pending
                    and (remaining == 0 or not keep_polling) then
                local region = copy_region(menu._zen_cover_pending_refresh)
                menu._zen_cover_pending_refresh = nil
                submit_hydration_refresh(
                    menu, generation, region, before - remaining, 0)
            end
            if keep_polling then
                polls = polls + 1
                UIManager:scheduleIn(cover_poll_delay(polls), poll)
            else
                if remaining > 0 and settle_polls >= COVER_POLL_SETTLE_LIMIT then
                    logger.measure("Cover extraction poll stopped", 0,
                        "reason=settle_timeout",
                        "page=", menu.page,
                        "remaining=", remaining)
                end
                release_cover_poll(menu, poll)
            end
        end
        menu._zen_cover_poll_action = poll
        menu._zen_cover_poll_original = original
        menu._zen_cover_poll_generation = generation
        menu.items_update_action = poll
        UIManager:scheduleIn(COVER_POLL_S, poll)
    end

    ctx.release_cover_poll, ctx.accelerate_cover_poll = release_cover_poll, accelerate_cover_poll
end
