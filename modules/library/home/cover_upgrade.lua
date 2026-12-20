-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Queued cover upgrades for Home books first drawn with a too-small cover.
return function(ctx)
    local OptionalProvider = require("common/core/optional_provider")
    local UIManager = require("ui/uimanager")
    local COVER_ROWS = { featured = true, strip = true }
    local M, invalidate_home_book_cache, logger = ctx.M, ctx.invalidate_home_book_cache, ctx.logger
    local mark_home_cover_rows_stale = ctx.mark_home_cover_rows_stale
    local request_home_repaint = ctx.request_home_repaint

    -- Default extraction bounds before layout supplies a cover's actual size.
    local function home_cover_specs()
        local Screen = require("device").screen
        local short_side = math.min(Screen:getWidth(), Screen:getHeight())
        local long_side = math.max(Screen:getWidth(), Screen:getHeight())
        return { max_cover_w = math.floor(short_side / 3), max_cover_h = math.floor(long_side / 3) }
    end

    -- cover_sizetag holds the native size, cover_w/cover_h the cached bitmap's: compare what getCachedCoverSize
    -- would give at our spec with what is cached.
    local function home_cover_too_small(bi, specs)
        if not bi.cover_w or not bi.cover_h then return true end
        local img_w, img_h = tostring(bi.cover_sizetag or ""):match("(%d+)x(%d+)")
        if not img_w then return true end
        img_w, img_h = tonumber(img_w), tonumber(img_h)
        local max_w, max_h = specs.max_cover_w, specs.max_cover_h
        local target_w, target_h
        if img_w > max_w or img_h > max_h then
            local scale = math.min(max_w / img_w, max_h / img_h)
            target_w = math.floor(img_w * scale)
            target_h = math.floor(img_h * scale)
        else
            target_w, target_h = img_w, img_h
        end
        return target_w > bi.cover_w or target_h > bi.cover_h
    end

    local _pending_cover_upgrade_paths = {}
    local _cover_upgrade_scheduled = false
    local _cover_upgrade_consumers = {}
    -- Paths in our running extractInBackground() batch: their rows read "invalid" until their turn, and requeuing
    -- one kills the whole subprocess (it always kills the previous one), orphaning the rest of the batch.
    local _inflight_cover_upgrade_paths = {}

    local function active_cover_menu()
        local stack = UIManager._window_stack or {}
        for index = #stack, 1, -1 do
            local widget = stack[index] and stack[index].widget
            if widget and not widget.toast then
                if widget == ctx.home_menu or widget.name == "zen_end_book" and not widget.closed then
                    return widget
                end
                return
            end
        end
    end

    -- One extractInBackground() batch for everything queued, at each path's requested size; polls until each lands
    -- (or the subprocess dies), invalidating its home-cache entry and notifying consumers.
    local function flush_cover_upgrade_queue()
        _cover_upgrade_scheduled = false
        local pending = _pending_cover_upgrade_paths
        local paths = {}
        for path in pairs(pending) do
            paths[#paths + 1] = path
        end
        _pending_cover_upgrade_paths = {}
        if #paths == 0 then return end

        local ok_bim, BookInfoManager = pcall(require, "bookinfomanager")
        if not ok_bim or not BookInfoManager then
            logger.warn("bookinfomanager require failed, cannot upgrade covers")
            for _i, path in ipairs(paths) do _cover_upgrade_consumers[path] = nil end
            return
        end

        -- CoverBrowser owns a single extraction subprocess. Do not let a delayed
        -- cover upgrade cancel the file browser's in-flight page batch after
        -- the user has navigated away; those unresolved rows otherwise keep their
        -- loading placeholder until a manual page change creates a new batch.
        local cover_menu = active_cover_menu()
        if not cover_menu then
            for _i, path in ipairs(paths) do
                invalidate_home_book_cache(path, true)
                _cover_upgrade_consumers[path] = nil
            end
            mark_home_cover_rows_stale()
            return
        end
        if OptionalProvider.call(BookInfoManager, "isExtractingInBackground", BookInfoManager) then
            for _i, path in ipairs(paths) do
                _pending_cover_upgrade_paths[path] = pending[path]
            end
            _cover_upgrade_scheduled = true
            require("ui/uimanager"):scheduleIn(1, flush_cover_upgrade_queue)
            return
        end

        local files = {}
        for _i, path in ipairs(paths) do
            files[#files + 1] = { filepath = path, cover_specs = pending[path] }
            _inflight_cover_upgrade_paths[path] = true
        end

        local launched = OptionalProvider.call(BookInfoManager, "extractInBackground", BookInfoManager, files)
        if not launched then
            for _i, path in ipairs(paths) do
                _inflight_cover_upgrade_paths[path] = nil
                _cover_upgrade_consumers[path] = nil
            end
            return
        end

        local waiting = {}
        for _i, path in ipairs(paths) do
            waiting[path] = true
        end
        local needs_full_rebuild = false

        -- Poll per path (as covermenu.lua's items_update_action does), not for the subprocess exit: one crashing book
        -- must not strand the books extracted before it.
        local function poll()
            local is_still_extracting = OptionalProvider.call(BookInfoManager, "isExtractingInBackground", BookInfoManager)
            for path in pairs(waiting) do
                local bi = OptionalProvider.call(BookInfoManager, "getBookInfo", BookInfoManager, path, false)
                if bi and bi.cover_fetched then
                    waiting[path] = nil
                    _inflight_cover_upgrade_paths[path] = nil
                    invalidate_home_book_cache(path, true)
                    local consumers = _cover_upgrade_consumers[path]
                    _cover_upgrade_consumers[path] = nil
                    if consumers and consumers.full then needs_full_rebuild = true end
                    if consumers and consumers.strip then
                        local menu = active_cover_menu()
                        if cover_menu.name == "zen_end_book" and not cover_menu.closed then menu = cover_menu end
                        if menu and menu._zen_home_notify_strip_cover then
                            menu:_zen_home_notify_strip_cover(path)
                        else
                            mark_home_cover_rows_stale()
                        end
                    end
                end
            end
            if next(waiting) and is_still_extracting then
                UIManager:scheduleIn(1, poll)
            else
                -- Either fully done, or the subprocess is gone and some paths
                -- never got their turn (crashed/killed). Release those so a
                -- future visit to the home screen can requeue and retry them.
                for path in pairs(waiting) do
                    _inflight_cover_upgrade_paths[path] = nil
                    _cover_upgrade_consumers[path] = nil
                end
                local menu = ctx.home_menu
                if needs_full_rebuild and M.isActiveOnTop() and menu
                        and menu._zen_home_rebuild_rows
                        and menu._zen_home_rebuild_rows(COVER_ROWS) then
                    request_home_repaint(menu, "ui")
                elseif needs_full_rebuild and M.isActiveOnTop() and menu and menu._home_rebuild then
                    menu:_home_rebuild()
                elseif needs_full_rebuild then
                    mark_home_cover_rows_stale()
                end
            end
        end
        UIManager:scheduleIn(1, poll)
    end

    -- Merge queued size requests without restarting an in-flight extraction.
    local function queue_cover_upgrade(path, consumer, specs)
        if type(path) ~= "string" or path == "" then return end
        local consumers = _cover_upgrade_consumers[path]
        if not consumers then
            consumers = {}
            _cover_upgrade_consumers[path] = consumers
        end
        consumers[consumer == "strip" and "strip" or "full"] = true
        if _inflight_cover_upgrade_paths[path] then return end
        specs = specs or home_cover_specs()
        local queued = _pending_cover_upgrade_paths[path]
        if queued then
            queued.max_cover_w = math.max(queued.max_cover_w, specs.max_cover_w)
            queued.max_cover_h = math.max(queued.max_cover_h, specs.max_cover_h)
        else
            _pending_cover_upgrade_paths[path] = specs
        end
        if not _cover_upgrade_scheduled then
            _cover_upgrade_scheduled = true
            require("ui/uimanager"):scheduleIn(0.3, flush_cover_upgrade_queue)
        end
    end

    ctx.home_cover_specs, ctx.home_cover_too_small = home_cover_specs, home_cover_too_small
    ctx.queue_cover_upgrade = queue_cover_upgrade
end
