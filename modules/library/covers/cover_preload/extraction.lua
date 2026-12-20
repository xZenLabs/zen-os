-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- One CoverBrowser extraction at a time, keeping only the newest pending page.
return function(ctx)
    local BookInfoManager = require("bookinfomanager")
    local FileChooser = require("ui/widget/filechooser")
    local UIManager = require("ui/uimanager")
    local cache = require("common/data/cover_decode_cache")
    local render_cache = require("common/data/cover_render_cache")
    local COVER_POLL_S, COVER_POLL_SLOW_S = ctx.COVER_POLL_S, ctx.COVER_POLL_SLOW_S
    local cover_poll_delay, is_extracting_files, logger = ctx.cover_poll_delay, ctx.is_extracting_files, ctx.logger
    local source_cover = ctx.source_cover

    local METADATA_COLLATES = {
        title = true, authors = true, authors_last = true, series = true, keywords = true,
    }

    -- Polling may re-cache pre-extraction metadata while the child is running.
    local function reconcile_completed_extraction()
        if is_extracting_files() then return false end
        local files = BookInfoManager._zen_cover_extract_active
        if type(files) ~= "table" then return false end
        BookInfoManager._zen_cover_extract_active = nil
        local ready_paths = BookInfoManager._zen_cover_extract_ready_paths or {}
        BookInfoManager._zen_cover_extract_ready_paths = nil
        local preserved = 0
        for index = 1, #files do
            local path = files[index] and files[index].filepath
            if path then
                -- The visible poll can consume a completed DB row before the
                -- subprocess watcher observes that the batch has stopped. The
                -- launch already invalidated every path, so a decoded entry now
                -- is the final cover and must survive this late reconciliation.
                if ready_paths[path] == true
                        and type(cache.has) == "function" and cache:has(path) then
                    preserved = preserved + 1
                else
                    cache:drop(path)
                    render_cache:drop(path)
                end
            end
        end
        if type(BookInfoManager.closeDbConnection) == "function" then
            BookInfoManager:closeDbConnection()
        end
        -- Metadata sorts listed these folders before extraction; drop those cached orders.
        local collate = G_reader_settings:readSetting("collate")
        if METADATA_COLLATES[collate]
                and type(FileChooser._zen_invalidate_item_table_path) == "function" then
            local seen = {}
            for index = 1, #files do
                local dir = files[index] and files[index].filepath
                dir = dir and dir:match("^(.*)/[^/]+$")
                if dir and not seen[dir] then
                    seen[dir] = true
                    FileChooser:_zen_invalidate_item_table_path(dir)
                end
            end
        end
        logger.measure("Cover extraction reconciled", 0,
            "files=", #files,
            "preserved=", preserved)
        return true
    end

    -- CoverBrowser kills its active subprocess whenever a new page requests
    -- covers. Keep the active batch intact and retain only the newest pending
    -- page, so fast paging cannot turn normal navigation into failed attempts.
    local function serialize_extraction()
        if BookInfoManager.__zen_cover_extraction_queue_patched
                or type(BookInfoManager.extractInBackground) ~= "function" then
            return
        end
        BookInfoManager.__zen_cover_extraction_queue_patched = true
        local original_extract = BookInfoManager.extractInBackground
        local original_terminate = BookInfoManager.terminateBackgroundJobs
        if type(BookInfoManager.subprocesses_collect_interval) == "number" then
            BookInfoManager.subprocesses_collect_interval = math.min(
                BookInfoManager.subprocesses_collect_interval,
                COVER_POLL_SLOW_S
            )
        end

        -- Copies the request: files to extract, and books whose covers a
        -- source fetches (handed down at once, never queued or reconciled:
        -- they start no subprocess and change no metadata).
        local function copy_files(files)
            local copied, sourced = {}, {}
            for index = 1, #(files or {}) do
                local item = files[index]
                if item and item.filepath then
                    local list = source_cover(item.filepath) and sourced or copied
                    list[#list + 1] = {
                        filepath = item.filepath,
                        cover_specs = item.cover_specs,
                    }
                end
            end
            return copied, sourced
        end

        local function watch_queue()
            if BookInfoManager._zen_cover_extract_watch then return end
            local watch
            local polls = 0
            watch = function()
                if BookInfoManager._zen_cover_extract_watch ~= watch then return end
                if is_extracting_files() then
                    polls = polls + 1
                    UIManager:scheduleIn(cover_poll_delay(polls), watch)
                    return
                end
                reconcile_completed_extraction()
                BookInfoManager._zen_cover_extract_watch = nil
                local pending = BookInfoManager._zen_cover_extract_pending
                BookInfoManager._zen_cover_extract_pending = nil
                if not pending then return end
                logger.measure("Cover extraction dequeued", 0,
                    "files=", #pending)
                local launched = original_extract(BookInfoManager, pending)
                if launched then
                    BookInfoManager._zen_cover_extract_active = pending
                    BookInfoManager._zen_cover_extract_ready_paths = {}
                    watch_queue()
                end
            end
            BookInfoManager._zen_cover_extract_watch = watch
            UIManager:scheduleIn(COVER_POLL_S, watch)
        end

        function BookInfoManager:extractInBackground(files, ...)
            local copied, sourced = copy_files(files)
            if #copied == 0 and #sourced == 0 then return original_extract(self, files, ...) end
            if #copied == 0 then return original_extract(self, sourced, ...) end
            if is_extracting_files() then
                self._zen_cover_extract_pending = copied
                logger.measure("Cover extraction queued", 0,
                    "files=", #copied,
                    "replaces_pending=", 1)
                watch_queue()
                if #sourced > 0 then original_extract(self, sourced, ...) end
                return true
            end
            reconcile_completed_extraction()
            local batch = copied
            if #sourced > 0 then
                batch = {}
                for index = 1, #copied do batch[index] = copied[index] end
                for index = 1, #sourced do batch[#batch + 1] = sourced[index] end
            end
            local launched = original_extract(self, batch, ...)
            if launched then
                self._zen_cover_extract_active = copied
                self._zen_cover_extract_ready_paths = {}
                watch_queue()
            end
            return launched
        end

        if type(original_terminate) == "function" then
            function BookInfoManager:terminateBackgroundJobs(...)
                self._zen_cover_extract_pending = nil
                return original_terminate(self, ...)
            end
        end
    end

    serialize_extraction()

    ctx.reconcile_completed_extraction = reconcile_completed_extraction
end
