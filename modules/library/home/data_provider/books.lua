-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Provider part: stats, history and each book's cached metadata and status.
return function(pctx, ctx)
    local book_status = require("common/books/book_status")
    local DecodeCache = require("common/data/cover_decode_cache")
    local RenderCache = require("common/data/cover_render_cache")
    local HomePresets = require("modules/library/home/presets")
    local OptionalProvider = require("common/core/optional_provider")
    local BookSources = require("common/books/book_sources")
    local LibraryPaths = require("common/core/paths")
    local utils = require("common/core/utils")
    local now = require("common/core/zen_logger").now
    local State = require("common/core/state")
    local RAKUYOMI_PROVIDER, cache_home_book = ctx.RAKUYOMI_PROVIDER, ctx.cache_home_book
    local clone_cached_book, get_home_book_cache_key = ctx.clone_cached_book, ctx.get_home_book_cache_key
    local home_cover_specs, home_cover_too_small = ctx.home_cover_specs, ctx.home_cover_too_small
    local home_stats_signature, queue_cover_upgrade = ctx.home_stats_signature, ctx.queue_cover_upgrade
    local remove_home_book_cache_entry, resolve_rows = ctx.remove_home_book_cache_entry, ctx.resolve_rows
    local stats_fields_key = ctx.stats_fields_key
    local HOME_STRIP_MAX_BOOKS, cfg, dataset, dcfg = pctx.HOME_STRIP_MAX_BOOKS, pctx.cfg, pctx.dataset, pctx.dcfg
    local exclude_rakuyomi, is_tmpfs_chapter, provider = pctx.exclude_rakuyomi, pctx.is_tmpfs_chapter, pctx.provider

    local function is_widget_visible(widget_id)
        if type(widget_id) ~= "string" or widget_id == "" then return false end
        for _i, comp in ipairs(resolve_rows(dcfg or {})) do
            if comp.id == widget_id then return true end
        end
        return false
    end

    local function featured_widget_for_source(source)
        local mcfg = dcfg and dcfg.modules and dcfg.modules.featured or {}
        local configured = HomePresets.featuredSourceKey(mcfg.default_source)
        local requested = source == "currently_reading" and "recently_read" or source
        if requested == configured then return "featured" end
    end

    -- Stats field -> getBookCounts key; one library walk serves them all.
    local BOOK_COUNT_FIELDS = {
        finished_this_month = "finished_this_month", finished_this_year = "finished_this_year",
        finished_total = "finished", reading_books = "reading", library_books = "total",
    }

    local function add_finished_counts(stats, fields, exclude_cbz_cbr)
        local counts
        for field, key in pairs(BOOK_COUNT_FIELDS) do
            if fields and fields[field] then
                counts = counts or require("common/data/db_library").getBookCounts(exclude_cbz_cbr) or {}
                stats[field] = counts[key] or 0
            end
        end
    end

    local function get_stats(fields, exclude_cbz_cbr)
        local result
        if exclude_cbz_cbr then
            result = pctx.goal_stats_cached
        else
            result = pctx.stats_cached
        end
        if result then return result end
        local key = stats_fields_key(fields)
        local shared_cache = exclude_cbz_cbr and ctx.home_goal_stats_cache or ctx.home_stats_cache
        local signature = home_stats_signature(fields)
        if shared_cache.value and shared_cache.key == key
                and shared_cache.signature == signature then
            result = shared_cache.value
        else
            local StatsDB = require("common/data/db_stats")
            if type(StatsDB.queryHomeStats) == "function" then
                result = StatsDB.queryHomeStats(fields, exclude_cbz_cbr) or {}
            elseif not exclude_cbz_cbr and type(StatsDB.queryStats) == "function" then
                result = StatsDB.queryStats() or {}
            else
                result = {}
            end
            add_finished_counts(result, fields, exclude_cbz_cbr)
            shared_cache.key = key
            shared_cache.value = result
            shared_cache.fields = fields
            shared_cache.signature = signature
        end
        if exclude_cbz_cbr then
            pctx.goal_stats_cached = result
        else
            pctx.stats_cached = result
        end
        return result
    end

    local function get_history()
        if dataset.history then
            return dataset.history
        end
        -- Local, so a source change clearing the cache mid-build cannot drop the list.
        local history = {}
        dataset.history = history
        local ok_rh, ReadHistory = pcall(require, "readhistory")
        if not ok_rh or not ReadHistory then
            return history
        end

        if type(ReadHistory.reload) == "function" then
            pcall(ReadHistory.reload, ReadHistory, false)
        end

        local recent = not exclude_rakuyomi
            and OptionalProvider.call(RAKUYOMI_PROVIDER, "getRecentSeries", ReadHistory.hist or {})
        -- Books read elsewhere, from book sources (Kindle, a plugin's catalog).
        local hist = BookSources.mergeHistory(ReadHistory.hist)
        recent = type(recent) == "table" and recent or {}
        dataset.rakuyomi_recent = {}
        for _i, series in ipairs(recent) do dataset.rakuyomi_recent[series.file] = series end
        local recent_index = 1
        local lfs = require("libs/libkoreader-lfs")
        local function is_rakuyomi_history_path(path)
            if path:lower():sub(-4) ~= ".cbz" then return false end
            local integration = State.rakuyomi
            if not (type(integration) == "table"
                    and type(integration.isChapterFile) == "function") then
                return false
            end
            local ok_chapter, is_chapter = pcall(integration.isChapterFile, path)
            return ok_chapter and is_chapter == true
        end

        for _i, entry in ipairs(hist) do
            local raw_path = entry and entry.file
            local path = type(raw_path) == "string" and LibraryPaths.normPath(raw_path) or nil
            while recent[recent_index] and (entry.time or 0) <= recent[recent_index].time do
                table.insert(history, recent[recent_index].file)
                recent_index = recent_index + 1
                if #history >= HOME_STRIP_MAX_BOOKS then break end
            end
            if #history >= HOME_STRIP_MAX_BOOKS then break end
            local in_library = path ~= nil and LibraryPaths.isInHomeDir(path)
            local is_file = path ~= nil and lfs.attributes(path, "mode") == "file"
            -- Books from a book source (Kindle, a plugin's catalog) may have no
            -- file, or one outside the library (a converted Kindle book's cache).
            local is_source = path ~= nil and not (is_file and in_library)
                and BookSources.owns(path)
            local is_rakuyomi = path ~= nil and not is_source
                and (#recent > 0 or exclude_rakuyomi or not in_library)
                and is_rakuyomi_history_path(path)
            if path ~= nil
                and path ~= ""
                and not is_tmpfs_chapter(path)
                and (is_source or is_file)
                and (is_source or in_library or is_rakuyomi)
                and not dataset.rakuyomi_recent[path]
                and not ((#recent > 0 or exclude_rakuyomi) and is_rakuyomi) then
                table.insert(history, path)
                if #history >= HOME_STRIP_MAX_BOOKS then break end
            end
        end
        while recent[recent_index] and #history < HOME_STRIP_MAX_BOOKS do
            table.insert(history, recent[recent_index].file)
            recent_index = recent_index + 1
        end

        return history
    end

    local function populate_time_left(book)
        if not book or book._zen_time_left_loaded then return end
        book._zen_time_left_loaded = true
        if not book._zen_has_sidecar then return end

        local StatsDB = require("common/data/db_stats")
        if type(StatsDB.queryBookAveragePageTime) ~= "function" then return end
        local avg_time, db_pages = StatsDB.queryBookAveragePageTime(
            book.path, book._zen_partial_md5_checksum)
        local db_total_pages = tonumber(db_pages)
        local total_pages = db_total_pages and db_total_pages > 0 and db_total_pages
            or tonumber(book._zen_time_left_pages)
        local current_page = book.current_page
        if total_pages and book.percent_finished then
            current_page = math.floor(total_pages * book.percent_finished + 0.5)
            if book.percent_finished > 0 and current_page < 1 then current_page = 1 end
            if current_page > total_pages then current_page = total_pages end
        end
        if avg_time and avg_time > 0 and total_pages and current_page
                and current_page < total_pages then
            book.time_left_secs = math.floor((total_pages - current_page) * avg_time)
        end
    end

    local function bookinfo_without_cover(info)
        if type(info) ~= "table" then return false end
        local copy = {}
        for key, value in pairs(info) do
            if key ~= "cover_bb" then copy[key] = value end
        end
        return copy
    end

    local function compact_status_data(data)
        if type(data) ~= "table" then return nil end
        local compact = {
            status = data.status,
            percent_finished = data.percent_finished,
            effective_status = data.effective_status,
            pages = data.pages,
            has_sidecar = data.been_opened == true,
        }
        local doc = data.doc_settings
        if not doc then return compact end
        compact.has_sidecar = true
        local stats = doc:readSetting("stats")
        compact.pages = compact.pages or (stats and stats.pages)
        compact.partial_md5_checksum = doc:readSetting("partial_md5_checksum")
        if doc:readSetting("pagemap_use_page_labels") == true then
            compact.stable_current_label = doc:readSetting("pagemap_current_page_label")
            compact.stable_last_label = doc:readSetting("pagemap_last_page_label")
            compact.stable_pages = tonumber(doc:readSetting("pagemap_doc_pages"))
                or tonumber(compact.stable_last_label)
            compact.stable_current_page = tonumber(compact.stable_current_label)
            if not compact.stable_current_page and compact.stable_pages
                    and compact.percent_finished then
                compact.stable_current_page = math.floor(
                    compact.stable_pages * compact.percent_finished + 0.5)
            end
            if compact.stable_current_page and compact.stable_pages then
                if compact.percent_finished and compact.percent_finished > 0
                        and compact.stable_current_page < 1 then
                    compact.stable_current_page = 1
                end
                if compact.stable_current_page > compact.stable_pages then
                    compact.stable_current_page = compact.stable_pages
                end
            end
        end
        return compact
    end

    -- BookInfoManager metadata with Rakuyomi's overrides, and the cover; queues cover extraction when due.
    local function read_book_info(path, load_cover, metadata_only)
        local ok_bim, BookInfoManager = pcall(require, "bookinfomanager")
        local cover_bb, title, authors, series, series_index, pages, description
        local book_info
        local has_real_cover = false
        local cover_pending = false
        if ok_bim and BookInfoManager then
            local bi
            if not load_cover and type(DecodeCache.getFreshMetadata) == "function" then
                bi = DecodeCache:getFreshMetadata(path, now(), 30)
            end
            bi = bi or OptionalProvider.call(BookInfoManager, "getBookInfo", BookInfoManager, path, load_cover)
            book_info = bi
            if bi then
                title = bi.title
                authors = bi.authors
                series = bi.series
                series_index = bi.series_index
                pages = bi.pages
                description = bi.description
            end
            local metadata = OptionalProvider.call(RAKUYOMI_PROVIDER, "getMetadata", path)
            if metadata then
                title = metadata.title or title
                authors = metadata.authors or authors
                series = metadata.series or series
                series_index = metadata.series_index or series_index
                description = metadata.description or description
                if bi and type(BookInfoManager.setBookInfoProperties) == "function" then
                    -- Write only on change: each DB write invalidates the group-tab caches.
                    local changed = false
                    for key, value in pairs(metadata) do
                        if bi[key] ~= value then changed = true; break end
                    end
                    if changed then
                        pcall(BookInfoManager.setBookInfoProperties,
                            BookInfoManager, path, metadata)
                    end
                end
            end
            has_real_cover = not not (bi and bi.cover_fetched and bi.has_cover
                and not bi.ignore_cover)
            cover_pending = not bi or has_real_cover
                or not not (not bi.cover_fetched and not bi.ignore_cover)
            if not load_cover then
                if bi and bi.cover_bb then
                    bi.cover_bb:free()
                    bi.cover_bb = nil
                end
                if metadata_only and cover_pending and not has_real_cover then
                    queue_cover_upgrade(path, "strip")
                end
            elseif bi and bi.cover_bb and has_real_cover then
                cover_bb = bi.cover_bb:copy()
                bi.cover_bb:free()
                bi.cover_bb = nil
                -- Cached cover may be too small (e.g. extracted for a small
                -- list row); queue a background re-extraction at full size
                -- and use today's (possibly upscaled) cover in the meantime.
                if home_cover_too_small(bi, home_cover_specs()) then
                    queue_cover_upgrade(path, "full")
                end
            elseif bi and (bi.cover_fetched or bi.ignore_cover) then -- luacheck: ignore 542
                if bi.cover_bb then bi.cover_bb:free() end
                bi.cover_bb = nil
                -- Extraction was already tried and found no usable cover (or the
                -- user chose to ignore it): nothing to gain from retrying.
            else
                if bi and bi.cover_bb then bi.cover_bb:free() end
                if bi then bi.cover_bb = nil end
                -- Never extracted at all (fresh cache, or only metadata was ever
                -- fetched): queue a first extraction at home-screen size instead
                -- of waiting for the file browser to stumble onto this book.
                queue_cover_upgrade(path, "full")
            end
        end
        return {
            cover_bb = cover_bb, title = title, authors = authors, series = series, series_index = series_index,
            pages = pages, description = description, book_info = book_info,
            has_real_cover = has_real_cover, cover_pending = cover_pending,
        }
    end

    -- Status and progress: the status scan's compact data for metadata-only lookups, the sidecar otherwise.
    local function read_status(path, metadata_only, book_info, pages)
        local time_left_pages = pages

        local pct = nil
        local status = nil
        local current_page = nil
        local stable_pages = nil
        local stable_current_page = nil
        local stable_current_label = nil
        local stable_last_label = nil
        local doc_settings = nil
        local status_data, full_status
        local partial_md5_checksum = nil
        if metadata_only then
            local badges = cfg and cfg.browser_cover_badges
            if type(badges) == "table" and badges.dim_finished_books == true then
                status_data = compact_status_data(
                    book_status.getFileStatusData(path, book_info))
            else
                status_data = dataset.status_data[path]
            end
            if not status_data and dataset.lazy_status[path] then
                -- Recent paths skipped the status scan; resolve only the visible ones.
                local loaded = book_status.getFileStatusData(path)
                status_data = compact_status_data(loaded)
                dataset.effective_status[path] = loaded.effective_status
            end
            if not status_data then
                local BookList = package.loaded["ui/widget/booklist"]
                if BookList and type(BookList.hasBookInfoCache) == "function"
                        and BookList.hasBookInfoCache(path) then
                    status_data = compact_status_data(BookList.getBookInfo(path))
                end
            end
            dataset.status_data[path] = status_data
            if status_data then
                pct = status_data.percent_finished
                status = status_data.status
                time_left_pages = status_data.pages or time_left_pages
                if not pages then pages = status_data.pages end
                stable_pages = status_data.stable_pages
                stable_current_page = status_data.stable_current_page
                stable_current_label = status_data.stable_current_label
                stable_last_label = status_data.stable_last_label
                partial_md5_checksum = status_data.partial_md5_checksum
            end
        else
            -- Shares book_status's cache (primed on reader close) instead of re-parsing the sidecar.
            full_status = book_status.getFileStatusData(path)
            doc_settings = full_status.doc_settings
            if not doc_settings then
                -- No sidecar: a book source may know its status and progress
                -- (a catalog book read on another device).
                pct = full_status.percent_finished
                status = full_status.status
            end
        end
        return {
            pages = pages, time_left_pages = time_left_pages, pct = pct, status = status,
            current_page = current_page, stable_pages = stable_pages, stable_current_page = stable_current_page,
            stable_current_label = stable_current_label, stable_last_label = stable_last_label,
            doc_settings = doc_settings, status_data = status_data, full_status = full_status,
            partial_md5_checksum = partial_md5_checksum,
        }
    end

    -- Progress, current page and stable page labels from the sidecar, else from the known percentage.
    local function read_progress(st)
        local pct, status, time_left_pages, pages = st.pct, st.status, st.time_left_pages, st.pages
        local current_page, partial_md5_checksum, doc_settings = st.current_page, st.partial_md5_checksum, st.doc_settings
        local stable_pages, stable_current_page = st.stable_pages, st.stable_current_page
        local stable_current_label, stable_last_label = st.stable_current_label, st.stable_last_label
        if doc_settings then
            pct = doc_settings:readSetting("percent_finished")
            local summary = doc_settings:readSetting("summary")
            status = summary and summary.status
            local stats = doc_settings:readSetting("stats")
            if not time_left_pages then
                time_left_pages = stats and stats.pages
            end
            if not pages then pages = time_left_pages end
            local total_pages = tonumber(time_left_pages)
            if total_pages and pct then
                current_page = math.floor(total_pages * pct + 0.5)
                if pct > 0 and current_page < 1 then current_page = 1 end
                if current_page > total_pages then current_page = total_pages end
            end
            partial_md5_checksum = doc_settings:readSetting("partial_md5_checksum")
            if doc_settings:readSetting("pagemap_use_page_labels") == true then
                stable_current_label = doc_settings:readSetting("pagemap_current_page_label")
                stable_last_label = doc_settings:readSetting("pagemap_last_page_label")
                stable_pages = tonumber(doc_settings:readSetting("pagemap_doc_pages"))
                    or tonumber(stable_last_label)
                stable_current_page = tonumber(stable_current_label)
                if not stable_current_page and stable_pages and pct then
                    stable_current_page = math.floor(stable_pages * pct + 0.5)
                end
                if stable_current_page and stable_pages then
                    if pct and pct > 0 and stable_current_page < 1 then stable_current_page = 1 end
                    if stable_current_page > stable_pages then stable_current_page = stable_pages end
                end
            end
        elseif pct then
            local total_pages = tonumber(time_left_pages)
            if total_pages then
                current_page = math.floor(total_pages * pct + 0.5)
                if pct > 0 and current_page < 1 then current_page = 1 end
                if current_page > total_pages then current_page = total_pages end
            end
        end
        st.pct, st.status, st.time_left_pages, st.pages = pct, status, time_left_pages, pages
        st.current_page, st.partial_md5_checksum = current_page, partial_md5_checksum
        st.stable_pages, st.stable_current_page = stable_pages, stable_current_page
        st.stable_current_label, st.stable_last_label = stable_current_label, stable_last_label
    end

    -- cover_dims ({ w, h }): final cover size; skips decoding a cover RenderCache already holds.
    local function get_book(path, need_time_left, metadata_only, cover_dims)
        if dataset.rakuyomi_recent and dataset.rakuyomi_recent[path] then
            local book = OptionalProvider.call(RAKUYOMI_PROVIDER,
                "getRecentBook", dataset.rakuyomi_recent[path], metadata_only)
            if type(book) == "table" then return book end
        end
        if not path or is_tmpfs_chapter(path) then return nil end
        local started_at = os.clock()
        local load_cover = not metadata_only
        if load_cover and type(cover_dims) == "table" and type(RenderCache.hasReusable) == "function"
                and RenderCache:hasReusable(path, cover_dims.w, cover_dims.h) then
            load_cover = false
        end
        local cache_key = get_home_book_cache_key(path, cfg)
        local cached = ctx.home_book_cache[cache_key]
        if cached and (metadata_only or cached._zen_full_status
                and (not load_cover or cached._zen_cover_loaded ~= false)) then
            pctx.book_cache_hits = pctx.book_cache_hits + 1
            if need_time_left then populate_time_left(cached) end
            pctx.book_lookup_ms = pctx.book_lookup_ms + (os.clock() - started_at) * 1000
            return clone_cached_book(cached, false, load_cover)
        elseif cached then
            remove_home_book_cache_entry(cache_key)
            for i = #ctx.home_book_cache_order, 1, -1 do
                if ctx.home_book_cache_order[i] == cache_key then
                    table.remove(ctx.home_book_cache_order, i)
                end
            end
        end
        pctx.book_cache_misses = pctx.book_cache_misses + 1
        local cover_loaded = load_cover
        local info = read_book_info(path, load_cover, metadata_only)
        local st = read_status(path, metadata_only, info.book_info, info.pages)
        read_progress(st)
        local cover_bb, title, authors, series = info.cover_bb, info.title, info.authors, info.series
        local series_index, description, book_info = info.series_index, info.description, info.book_info
        local has_real_cover, cover_pending = info.has_real_cover, info.cover_pending
        local pages, time_left_pages, pct, status = st.pages, st.time_left_pages, st.pct, st.status
        local current_page, doc_settings, status_data = st.current_page, st.doc_settings, st.status_data
        local full_status, partial_md5_checksum, stable_pages = st.full_status, st.partial_md5_checksum, st.stable_pages
        local stable_current_page, stable_current_label = st.stable_current_page, st.stable_current_label
        local stable_last_label = st.stable_last_label
        pages = stable_pages or utils.getStablePageCount(
            path, pages or time_left_pages, {
                doc_settings = doc_settings,
                sidecar_checked = true,
                book_info = book_info,
                book_info_checked = true,
            })
        local computed_status
        if metadata_only then
            computed_status = status_data and status_data.effective_status
                or book_status.getEffectiveStatus(status, pct)
        elseif doc_settings then
            computed_status = full_status.effective_status
        else
            computed_status = book_status.getComputedStatus(path, status, pct)
        end
        local display_status = full_status and doc_settings and full_status.display_status
            or book_status.getDisplayStatus and book_status.getDisplayStatus(path, computed_status)
            or computed_status

        if not title or title == "" then
            title = (path:match("([^/]+)$") or path):gsub("%.[^%.]+$", "")
        end

        local book = {
            path = path,
            title = title,
            authors = authors or "",
            series = series,
            series_index = tonumber(series_index),
            cover_bb = cover_bb,
            cover_w = book_info and tonumber(book_info.cover_w) or nil,
            cover_h = book_info and tonumber(book_info.cover_h) or nil,
            has_real_cover = has_real_cover,
            is_cover_pending = metadata_only and cover_pending or nil,
            bookinfo = bookinfo_without_cover(book_info),
            percent = pct, -- nil when unknown, which isn't 0%
            percent_finished = pct,
            status = display_status,
            pages = pages,
            current_page = current_page,
            time_left_secs = nil,
            stable_pages = stable_pages or pages,
            stable_current_page = stable_current_page,
            stable_current_label = stable_current_label,
            stable_last_label = stable_last_label,
            description = description,
            _zen_has_sidecar = doc_settings ~= nil
                or status_data and status_data.has_sidecar == true,
            _zen_partial_md5_checksum = partial_md5_checksum,
            _zen_time_left_pages = time_left_pages,
            _zen_cover_loaded = cover_loaded,
            _zen_full_status = not metadata_only,
        }
        if need_time_left then populate_time_left(book) end
        cache_home_book(cache_key, book)
        pctx.book_lookup_ms = pctx.book_lookup_ms + (os.clock() - started_at) * 1000
        return book
    end

    -- cover_dims as get_book takes them.
    function provider:getBook(path, metadata_only, cover_dims)
        return get_book(path, false, metadata_only, cover_dims)
    end


    pctx.is_widget_visible, pctx.featured_widget_for_source = is_widget_visible, featured_widget_for_source
    pctx.get_stats, pctx.get_history, pctx.compact_status_data = get_stats, get_history, compact_status_data
    pctx.get_book = get_book
end
