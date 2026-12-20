-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- The data provider each Home build reads books, strips, quotes and stats from.
return function(ctx)
    local DecodeCache = require("common/data/cover_decode_cache")
    local RenderCache = require("common/data/cover_render_cache")
    local HomeQuotes = require("modules/library/home/quotes")
    local OptionalProvider = require("common/core/optional_provider")
    local UIManager = require("ui/uimanager")
    local _ = require("gettext")
    local now = require("common/core/zen_logger").now
    local HOME_STRIP_MAX_BOOKS = 40
    local M, RAKUYOMI_PROVIDER = ctx.M, ctx.RAKUYOMI_PROVIDER
    local clear_home_dataset_derived = ctx.clear_home_dataset_derived
    local collect_stats_fields, copy_home_strip_pages = ctx.collect_stats_fields, ctx.copy_home_strip_pages
    local get_home_dataset = ctx.get_home_dataset
    local home_dataset_signature = ctx.home_dataset_signature
    local invalidate_home_book_cache, normalize_order = ctx.invalidate_home_book_cache, ctx.normalize_order
    local queue_cover_upgrade = ctx.queue_cover_upgrade
    local stats_fields_key = ctx.stats_fields_key

    local function build_data_provider(cfg, dcfg, strip_page_state)
        -- Per-provider state shared with the data_provider parts.
        local pctx = {}
        local provider = {}
        local dataset = get_home_dataset(cfg)
        local function is_tmpfs_chapter(path)
            return OptionalProvider.call(RAKUYOMI_PROVIDER, "isTmpfsChapterFile", path) == true
        end
        local rakuyomi_cfg = type(cfg) == "table" and cfg.rakuyomi or nil
        local exclude_rakuyomi = type(rakuyomi_cfg) == "table"
            and rakuyomi_cfg.exclude_from_home == true
        if dataset.exclude_rakuyomi ~= exclude_rakuyomi then
            dataset.exclude_rakuyomi = exclude_rakuyomi
            dataset.history = nil
            dataset.rakuyomi_recent = nil
            clear_home_dataset_derived(dataset)
        end
        local cover_badges = type(cfg) == "table" and type(cfg.browser_cover_badges) == "table"
            and cfg.browser_cover_badges or {}
        local wants_favorite_badge = cover_badges.show_favorite_badge == true
        pctx.stats_cached = nil
        local stats_cached_key = nil
        pctx.goal_stats_cached = nil
        local goal_stats_cached_key = nil
        local strip_offsets = copy_home_strip_pages(strip_page_state)
        pctx.book_cache_hits = 0
        pctx.book_cache_misses = 0
        pctx.book_lookup_ms = 0
        local quote_select_ms = 0
        local quote_annotation_ms = 0
        local quote_annotation_books = 0
        local quote_annotation_cache_hits = 0
        local quote_annotation_cache_misses = 0
        local quote_sidecar_cache_hits = 0
        local quote_sidecar_cache_misses = 0
        local quote_state_writes = 0
        local quote_layout_ms = 0
        local quote_layout_cache_hits = 0
        local quote_layout_cache_misses = 0
        local quote_layout_probes = 0
        local current_quote

        pctx.HOME_STRIP_MAX_BOOKS, pctx.cfg, pctx.dataset, pctx.dcfg = HOME_STRIP_MAX_BOOKS, cfg, dataset, dcfg
        pctx.exclude_rakuyomi, pctx.is_tmpfs_chapter, pctx.provider = exclude_rakuyomi, is_tmpfs_chapter, provider
        pctx.strip_offsets, pctx.wants_favorite_badge = strip_offsets, wants_favorite_badge
        require("modules/library/home/data_provider/books")(pctx, ctx)
        local get_stats, get_book = pctx.get_stats, pctx.get_book

        require("modules/library/home/data_provider/sources")(pctx, ctx)
        local get_tbr_index, tbr_sort_options = pctx.get_tbr_index, pctx.tbr_sort_options
        local reverse_copy, copy_paths, strip_page_offset = pctx.reverse_copy, pctx.copy_paths, pctx.strip_page_offset
        local get_strip_paths = pctx.get_strip_paths

        require("modules/library/home/data_provider/groups")(pctx, ctx)
        local folder_items, source_groups, group_tag_paths = pctx.folder_items, pctx.source_groups, pctx.group_tag_paths
        local resolve_drill_files, descriptor_key = pctx.resolve_drill_files, pctx.descriptor_key
        local paginate, descriptor_paths = pctx.paginate, pctx.descriptor_paths

        local function books_from_tag_page(page)
            local books = {}
            for _i, value in ipairs(page) do
                local group = type(value) == "table" and value or nil
                local book = get_book(group and group.files[1] or value, false, true)
                if book then
                    if group then
                        book.is_group = true
                        book.group_kind = "series"
                        book.group_label = group.series
                        book.group_count = #group.files
                        book.group_files = group.files
                    end
                    books[#books + 1] = book
                end
            end
            return books
        end

        -- A remembered group can be gone after a restart, e.g. when its author was renamed.
        function provider:isStripGroupMissing(request)
            local drill = request.drill
            if type(drill) ~= "table" or drill.files or drill.path or drill.series then return false end
            local groups = source_groups(request.kind)
            for _i, group in ipairs(groups) do
                if group.label == drill.label then return false end
            end
            return #groups > 0
        end

        function provider:getStripItemsForPage(request, count, order_key, component_id, page_delta)
            request = type(request) == "table" and request or { kind = "recent" }
            local kind = request.kind or "recent"
            if kind == "folder" then
                local path = type(request.drill) == "table" and request.drill.path
                    or request.value
                local page, adjacent = paginate(
                    folder_items(path), request, count, order_key, component_id, page_delta)
                local items = {}
                for _i, value in ipairs(page) do
                    local book = type(value) == "table" and value
                        or get_book(value, false, true)
                    if book then items[#items + 1] = book end
                end
                return items, adjacent
            end
            if type(request.drill) == "table" then
                local paths = copy_paths(resolve_drill_files(request))
                if normalize_order(order_key) == "reverse" then paths = reverse_copy(paths) end
                local values = (kind == "tags" or kind == "tag")
                    and request.drill.series ~= true and group_tag_paths(paths) or paths
                local page, adjacent = paginate(
                    values, request, count, order_key, component_id, page_delta)
                return books_from_tag_page(page), adjacent
            end
            if kind == "authors" or kind == "series" or kind == "languages"
                    or kind == "tags"
                    or kind == "collections" then
                local groups = source_groups(kind)
                if normalize_order(order_key) == "reverse" then groups = reverse_copy(groups) end
                local page, adjacent = paginate(
                    groups, request, count, order_key, component_id, page_delta)
                local items = {}
                for _i, group in ipairs(page) do
                    local book = get_book(group.files[1], false, true)
                    if book then
                        book.is_group = true
                        book.group_kind = kind
                        book.group_label = group.label
                        book.group_count = #group.files
                        book.group_files = group.files
                        items[#items + 1] = book
                    end
                end
                return items, adjacent
            end
            if kind == "continue" or kind == "kindle" or kind == "favorites" or kind == "tag" or kind == "status"
                    or kind == "custom" then
                local paths = descriptor_paths(request)
                if kind ~= "continue" and normalize_order(order_key) == "reverse" then paths = reverse_copy(paths) end
                if kind == "tag" then paths = group_tag_paths(paths) end
                local page, adjacent = paginate(
                    paths, request, count, order_key, component_id, page_delta)
                return books_from_tag_page(page), adjacent
            end
            local source = kind == "to_be_read" and "to_be_read" or "recently_read"
            return self:getBooksForStripPage(
                source, count, order_key, component_id, page_delta)
        end

        function provider:shiftStripItems(request, count, order_key, direction, component_id, refresh)
            request = type(request) == "table" and request or { kind = "recent" }
            if request.kind == "recent" or request.kind == "to_be_read" then
                local source = request.kind == "to_be_read" and "to_be_read"
                    or "recently_read"
                return self:shiftStrip(source, count, order_key, direction, component_id, refresh)
            end
            local values = request.kind == "folder" and folder_items(
                    type(request.drill) == "table" and request.drill.path or request.value)
                or request.drill and resolve_drill_files(request)
                or descriptor_paths(request)
                or source_groups(request.kind)
            if (request.kind == "tags" and request.drill
                    or request.kind == "tag") and not (request.drill and request.drill.series) then
                values = group_tag_paths(values)
            end
            local n = math.max(1, tonumber(count) or 4)
            if type(values) ~= "table" or #values <= n then return false end
            local key = tostring(component_id or "strip") .. ":" .. descriptor_key(request, order_key)
            strip_offsets[key] = strip_page_offset(
                #values, n, strip_offsets[key], direction == "previous" and -1 or 1)
            if type(refresh) == "function" then refresh() end
            return true
        end

        function provider:shiftStrip(source_key, count, order_key, direction, component_id, refresh)
            if source_key == "to_be_read" then
                local index = get_tbr_index()
                if index then
                    local n = tonumber(count) or 4
                    if n < 1 then n = 1 end
                    local options = tbr_sort_options(order_key, true)
                    local total = math.min(index.getCount(options), HOME_STRIP_MAX_BOOKS)
                    if total <= n then return false end
                    local offset_key = tostring(component_id or source_key)
                        .. ":" .. source_key .. ":" .. normalize_order(order_key)
                    strip_offsets[offset_key] = strip_page_offset(
                        total, n, strip_offsets[offset_key],
                        direction == "previous" and -1 or 1)
                    if type(refresh) == "function" then refresh() end
                    return true
                end
            end
            local source, paths, n = get_strip_paths(source_key, count, order_key, component_id)
            if #paths <= n then return false end
            local offset_key = tostring(component_id or source) .. ":" .. source .. ":" .. normalize_order(order_key)
            strip_offsets[offset_key] = strip_page_offset(
                #paths, n, strip_offsets[offset_key], direction == "previous" and -1 or 1)
            if type(refresh) == "function" then
                refresh()
            elseif ctx.home_menu and ctx.home_menu._home_rebuild then
                ctx.home_menu:_home_rebuild()
            end
            return true
        end

        -- Paging state of a strip source as the strip shows it (current page,
        -- number of pages, item count), for the same request/source, count and
        -- order the strip passes to getStripItemsForPage()/getBooksForStripPage().
        -- Reads the cached path lists only; no book is loaded.
        function provider:getStripPageInfo(request, count, order_key, component_id, page_delta)
            local n = math.max(1, math.floor(tonumber(count) or 4))
            local total, key
            local kind = type(request) == "table" and (request.kind or "recent") or request
            if type(request) == "table" and kind ~= "recent" and kind ~= "to_be_read" then
                local values
                if kind == "folder" then
                    values = folder_items(type(request.drill) == "table"
                        and request.drill.path or request.value)
                elseif type(request.drill) == "table" then
                    values = resolve_drill_files(request)
                elseif kind == "authors" or kind == "series" or kind == "languages"
                        or kind == "tags" or kind == "collections" then
                    values = source_groups(kind)
                else
                    values = descriptor_paths(request)
                end
                total = type(values) == "table" and #values or 0
                key = tostring(component_id or "strip") .. ":" .. descriptor_key(request, order_key)
            else
                local source_key = kind == "to_be_read" and "to_be_read" or "recently_read"
                local index = source_key == "to_be_read" and get_tbr_index() or nil
                if index then
                    total = math.min(index.getCount(tbr_sort_options(order_key, true)), HOME_STRIP_MAX_BOOKS)
                    key = tostring(component_id or source_key)
                        .. ":" .. source_key .. ":" .. normalize_order(order_key)
                else
                    local source, paths = get_strip_paths(source_key, n, order_key, component_id)
                    total = #paths
                    key = tostring(component_id or source) .. ":" .. source .. ":" .. normalize_order(order_key)
                end
            end
            local offset = strip_page_offset(total, n, strip_offsets[key], page_delta)
            return {
                total = total,
                total_pages = math.max(1, math.ceil(total / n)),
                current_page = math.floor(offset / n) + 1,
            }
        end

        function provider:isStripCoverWorkBusy()
            local ok_bim, BookInfoManager = pcall(require, "bookinfomanager")
            return ok_bim and OptionalProvider.call(BookInfoManager,
                "isExtractingInBackground", BookInfoManager) or false
        end

        function provider:warmStripCover(book, width, height)
            local path = type(book) == "table" and book.path or nil
            width, height = tonumber(width), tonumber(height)
            if type(path) ~= "string" or path == "" or not width or width < 1
                    or not height or height < 1 then
                return "failed"
            end
            if type(RenderCache.hasReusable) == "function"
                    and RenderCache:hasReusable(path, width, height) then
                return "cached"
            end

            local ok_bim, BookInfoManager = pcall(require, "bookinfomanager")
            if not ok_bim or not BookInfoManager then return "failed" end
            local metadata = type(DecodeCache.getFreshMetadata) == "function"
                and DecodeCache:getFreshMetadata(path, now(), 30) or nil
            metadata = metadata or OptionalProvider.call(BookInfoManager, "getBookInfo", BookInfoManager, path, false)
            local specs = { max_cover_w = width, max_cover_h = height }
            if not metadata or not metadata.cover_fetched then
                queue_cover_upgrade(path, "strip", specs)
                return "pending"
            end
            if not metadata.has_cover or metadata.ignore_cover then
                invalidate_home_book_cache(path, true)
                return "ready"
            end
            if type(BookInfoManager.isCachedCoverInvalid) == "function"
                    and BookInfoManager.isCachedCoverInvalid(metadata, specs) then
                queue_cover_upgrade(path, "strip", specs)
                return "pending"
            end

            local info = OptionalProvider.call(BookInfoManager, "getBookInfo", BookInfoManager, path, true)
            if not info then return "failed" end
            local source = info.cover_bb
            info.cover_bb = nil
            if not info.cover_fetched then
                if source and source.free then pcall(source.free, source) end
                queue_cover_upgrade(path, "strip", specs)
                return "pending"
            end
            if not info.has_cover or info.ignore_cover then
                if source and source.free then pcall(source.free, source) end
                invalidate_home_book_cache(path, true)
                return "ready"
            end
            if not source then return "failed" end

            local final, cache_owned = RenderCache:renderShared(path, source, width, height)
            if not final then return "failed" end
            if cache_owned then
                RenderCache:releaseShared(path, final)
                return "warmed"
            end
            if final.free then pcall(final.free, final) end
            return "failed"
        end

        function provider:resetStripPages()
            local changed = false
            for offset_key, offset in pairs(strip_offsets) do
                if tonumber(offset) ~= 0 then
                    changed = true
                end
                strip_offsets[offset_key] = nil
            end
            return changed
        end

        function provider:getStripPageState()
            return copy_home_strip_pages(strip_offsets)
        end

        function provider:getCurrentQuote()
            if current_quote then return current_quote end
            local quote_cfg = dcfg.quotes or {}
            local rotation = quote_cfg.rotation == "refresh" and "refresh" or "daily"
            local started_at = os.clock()
            local perf
            current_quote, perf = HomeQuotes.selectQuote(quote_cfg, rotation)
            quote_select_ms = quote_select_ms + (os.clock() - started_at) * 1000
            if type(perf) == "table" then
                quote_annotation_ms = quote_annotation_ms + (tonumber(perf.annotation_ms) or 0)
                quote_annotation_books = quote_annotation_books
                    + (tonumber(perf.annotation_books) or 0)
                quote_annotation_cache_hits = quote_annotation_cache_hits
                    + (tonumber(perf.annotation_cache_hits) or 0)
                quote_annotation_cache_misses = quote_annotation_cache_misses
                    + (tonumber(perf.annotation_cache_misses) or 0)
                quote_sidecar_cache_hits = quote_sidecar_cache_hits
                    + (tonumber(perf.sidecar_cache_hits) or 0)
                quote_sidecar_cache_misses = quote_sidecar_cache_misses
                    + (tonumber(perf.sidecar_cache_misses) or 0)
                quote_state_writes = quote_state_writes + (tonumber(perf.state_writes) or 0)
            end
            return current_quote
        end

        function provider:recordQuoteLayout(elapsed_ms, cache_hit, probes)
            quote_layout_ms = quote_layout_ms + (tonumber(elapsed_ms) or 0)
            quote_layout_probes = quote_layout_probes + (tonumber(probes) or 0)
            if cache_hit then
                quote_layout_cache_hits = quote_layout_cache_hits + 1
            else
                quote_layout_cache_misses = quote_layout_cache_misses + 1
            end
        end

        function provider:clearQuote()
            current_quote = nil
        end

        -- refresh repaints only the quotes row; without it Home rebuilds.
        local function step_quote(delta, refresh)
            local quote_cfg = dcfg.quotes or {}
            current_quote = HomeQuotes.stepQuote(quote_cfg, delta)
            if not current_quote then return end
            if type(refresh) == "function" then
                refresh()
            elseif ctx.home_menu and ctx.home_menu._home_rebuild then
                ctx.home_menu:_home_rebuild()
            end
        end

        function provider:nextQuote(refresh)
            step_quote(1, refresh)
        end

        function provider:prevQuote(refresh)
            step_quote(-1, refresh)
        end

        function provider:openQuote(quote)
            if not (quote and quote.is_annotation and quote.filepath) then return false end
            local filepath, pos0, page = quote.filepath, quote.pos0, quote.page
            local filename = filepath:match("([^/\\]+)$") or filepath

            local function open()
                UIManager:nextTick(function()
                    local FileManager = require("apps/filemanager/filemanager")
                    local filemanagerutil = require("apps/filemanager/filemanagerutil")
                    local fm = FileManager.instance
                    if filemanagerutil.openFile then
                        filemanagerutil.openFile(fm, filepath)
                    elseif fm and type(fm.openFile) == "function" then
                        fm:openFile(filepath)
                    else
                        local ReaderUI = require("apps/reader/readerui")
                        ReaderUI:showReader(filepath)
                    end
                    if pos0 or page then
                        UIManager:scheduleIn(0.5, function()
                            local reader = package.loaded["apps/reader/readerui"]
                            local instance = reader and reader.instance
                            if not instance then return end
                            local Event = require("ui/event")
                            if pos0 then
                                instance:handleEvent(Event:new("GotoXPointer", pos0))
                            elseif page then
                                instance:handleEvent(Event:new("GotoPage", tonumber(page) or page))
                            end
                        end)
                    end
                end)
            end

            local ConfirmBox = require("ui/widget/confirmbox")
            UIManager:nextTick(function()
                UIManager:show(ConfirmBox:new{
                    text = _("Open this file?") .. "\n\n" .. filename,
                    ok_text = _("Open"),
                    cancel_text = _("Cancel"),
                    ok_callback = open,
                })
            end)
            return true
        end

        provider.stats = {}
        provider.goal_stats = provider.stats

        function provider:prepareStats(rows, force)
            local goals = type(dcfg.goals) == "table" and dcfg.goals or {}
            local goal_fields = goals.exclude_cbz_cbr == true
                and collect_stats_fields(rows, dcfg, "reading_goals") or nil
            -- Comic-free goals: triplet queries unfiltered, goals filtered, no field twice.
            local fields = collect_stats_fields(rows, dcfg, nil, goal_fields and "reading_goals" or nil)
            local key = stats_fields_key(fields)
            if force or key ~= stats_cached_key then
                pctx.stats_cached = nil
                stats_cached_key = key
                if force and ctx.home_stats_cache.key == key then ctx.home_stats_cache.value = nil end
            end
            self.stats = key ~= "" and get_stats(fields) or {}
            self.goal_stats = self.stats
            if goal_fields then
                local goal_key = stats_fields_key(goal_fields)
                if force or goal_key ~= goal_stats_cached_key then
                    pctx.goal_stats_cached = nil
                    goal_stats_cached_key = goal_key
                    if force and ctx.home_goal_stats_cache.key == goal_key then
                        ctx.home_goal_stats_cache.value = nil
                    end
                end
                self.goal_stats = get_stats(goal_fields, true)
            end
            return self.stats
        end

        function provider:refreshStats(rows)
            return self:prepareStats(rows, true)
        end

        function provider:getStats(rows)
            return self:prepareStats(rows, false)
        end

        function provider:clearStats()
            pctx.stats_cached = nil
            stats_cached_key = nil
            pctx.goal_stats_cached = nil
            goal_stats_cached_key = nil
            self.stats = {}
            self.goal_stats = self.stats
            return self.stats
        end

        function provider:isDatasetStale()
            return dataset ~= ctx.home_dataset_cache or dataset.signature ~= home_dataset_signature()
        end

        function provider:resetPerformanceStats()
            pctx.book_cache_hits = 0
            pctx.book_cache_misses = 0
            pctx.book_lookup_ms = 0
            quote_select_ms = 0
            quote_annotation_ms = 0
            quote_annotation_books = 0
            quote_annotation_cache_hits = 0
            quote_annotation_cache_misses = 0
            quote_sidecar_cache_hits = 0
            quote_sidecar_cache_misses = 0
            quote_state_writes = 0
            quote_layout_ms = 0
            quote_layout_cache_hits = 0
            quote_layout_cache_misses = 0
            quote_layout_probes = 0
        end

        function provider:getPerformanceStats()
            return {
                book_cache_hits = pctx.book_cache_hits,
                book_cache_misses = pctx.book_cache_misses,
                book_lookup_ms = math.floor(pctx.book_lookup_ms + 0.5),
                quote_select_ms = math.floor(quote_select_ms * 10 + 0.5) / 10,
                quote_annotation_ms = math.floor(quote_annotation_ms * 10 + 0.5) / 10,
                quote_annotation_books = quote_annotation_books,
                quote_annotation_cache_hits = quote_annotation_cache_hits,
                quote_annotation_cache_misses = quote_annotation_cache_misses,
                quote_sidecar_cache_hits = quote_sidecar_cache_hits,
                quote_sidecar_cache_misses = quote_sidecar_cache_misses,
                quote_state_writes = quote_state_writes,
                quote_layout_ms = math.floor(quote_layout_ms * 10 + 0.5) / 10,
                quote_layout_cache_hits = quote_layout_cache_hits,
                quote_layout_cache_misses = quote_layout_cache_misses,
                quote_layout_probes = quote_layout_probes,
                dataset_generation = dataset.generation,
            }
        end

        return provider
    end

    M.newDataProvider = build_data_provider

    ctx.build_data_provider = build_data_provider
end
