-- Provider part: the paths behind each featured and strip source, and their pages.
return function(pctx, ctx)
    local book_status = require("common/books/book_status")
    local LibraryPaths = require("common/core/paths")
    local normalize_order = ctx.normalize_order
    local HOME_STRIP_MAX_BOOKS, cfg = pctx.HOME_STRIP_MAX_BOOKS, pctx.cfg
    local compact_status_data, dataset, dcfg = pctx.compact_status_data, pctx.dataset, pctx.dcfg
    local featured_widget_for_source, get_book = pctx.featured_widget_for_source, pctx.get_book
    local get_history, is_widget_visible, provider = pctx.get_history, pctx.is_widget_visible, pctx.provider
    local strip_offsets, wants_favorite_badge = pctx.strip_offsets, pctx.wants_favorite_badge

    local tbr_index
    local tbr_index_checked = false
    local function get_tbr_index()
        if tbr_index_checked then return tbr_index end
        tbr_index_checked = true
        tbr_index = require("common/books/tbr_index")
        return tbr_index
    end

    local function tbr_sort_options(order_key, exclude_featured)
        local group_view = cfg and cfg.group_view or {}
        local detail_collate = group_view.detail_collate or {}
        local detail_reverse = group_view.detail_reverse or {}
        local collate_tbl = detail_collate.to_be_read or {}
        local reverse_tbl = detail_reverse.to_be_read or {}
        local reverse = reverse_tbl.to_be_read == true
        if normalize_order(order_key) == "reverse" then reverse = not reverse end
        local options = {
            collate = collate_tbl.to_be_read or "title",
            reverse = reverse,
            include_new = book_status.includeNewInTBREnabled(),
        }
        local index = get_tbr_index()
        if exclude_featured and index
                and is_widget_visible(featured_widget_for_source("to_be_read")) then
            local featured = index.getPage(0, 1, {
                collate = options.collate,
                reverse = reverse_tbl.to_be_read == true,
                include_new = options.include_new,
            })
            options.exclude_path = featured[1]
        end
        return options
    end

    local function get_tbr_paths(limit)
        local max_books = math.min(HOME_STRIP_MAX_BOOKS,
            math.max(1, math.floor(tonumber(limit) or HOME_STRIP_MAX_BOOKS)))
        local index = get_tbr_index()
        if index then
            local current_revision = index.getRevision()
            if dataset.tbr and dataset.tbr_revision == current_revision
                    and dataset.tbr_limit == max_books then
                return dataset.tbr
            end
            dataset.tbr = index.getPage(0, max_books, tbr_sort_options("default", false))
            dataset.tbr_revision = index.getRevision()
            dataset.tbr_limit = max_books
            return dataset.tbr
        end
        dataset.tbr = {}
        return dataset.tbr
    end

    local function get_effective_status(path)
        if dataset.rakuyomi_recent and dataset.rakuyomi_recent[path] then return "reading" end
        local cached = dataset.effective_status[path]
        if cached then return cached end
        local loaded_status = type(book_status.getFileStatusData) == "function"
            and book_status.getFileStatusData(path) or nil
        local status = loaded_status and loaded_status.effective_status
            or book_status.getEffectiveStatusFromFile(path)
        dataset.status_data[path] = compact_status_data(loaded_status)
        dataset.effective_status[path] = status
        return status
    end

    local function get_favorite(path)
        local cached = dataset.favorite[path]
        if cached ~= nil then return cached end
        local ok_rc, ReadCollection = pcall(require, "readcollection")
        cached = ok_rc and ReadCollection
            and ReadCollection:isFileInCollections(path, true) == true or false
        dataset.favorite[path] = cached
        return cached
    end

    local function get_paths_by_statuses(statuses, limit)
        local hist = get_history()
        local out = {}
        -- Every effective status passes: skip per-book lookups; get_book resolves visible ones.
        local accepts_all = statuses.reading and statuses.new
            and statuses.abandoned and statuses.complete
        for _i, path in ipairs(hist) do
            if accepts_all then
                dataset.lazy_status[path] = true
            end
            if accepts_all or statuses[get_effective_status(path)] then
                table.insert(out, path)
                if #out >= limit then break end
            end
        end
        return out
    end

    local function get_paths_by_status(status_key, limit)
        return get_paths_by_statuses({ [status_key] = true }, limit)
    end

    function provider:getContinuePaths()
        return get_paths_by_status("reading", HOME_STRIP_MAX_BOOKS)
    end

    -- library_authors or library_series, kept until the library changes; library_tbr, until the
    -- to-be-read list does; library_collections, counted each time.
    function provider:getLibraryCount(key)
        dataset.library_counts = dataset.library_counts or {}
        local counts = dataset.library_counts
        if key == "library_collections" then
            local ok, ReadCollection = pcall(require, "readcollection")
            local n = 0
            for _name in pairs(ok and type(ReadCollection.coll) == "table" and ReadCollection.coll or {}) do n = n + 1 end
            return n
        elseif key == "library_tbr" then
            local index = get_tbr_index()
            if not index then return 0 end
            if counts.tbr_revision ~= index.getRevision() then
                counts.library_tbr = index.getCount(tbr_sort_options("default", false))
                counts.tbr_revision = index.getRevision()
            end
        elseif counts[key] == nil then
            local db = require("common/data/db_bookinfo")
            if key == "library_authors" then
                counts[key] = #db.getGroupedByAuthor()
            elseif key == "library_series" then
                counts[key] = #db.getGroupedBySeries()
            end
        end
        return counts[key] or 0
    end

    local function append_unique_paths(dst, src, limit, include_path)
        if type(src) ~= "table" then return end
        local seen = {}
        for _i, path in ipairs(dst) do
            if type(path) == "string" and path ~= "" then
                seen[path] = true
            end
        end
        for _i, path in ipairs(src) do
            if type(path) == "string" and path ~= "" and not seen[path]
                    and (not include_path or include_path(path)) then
                seen[path] = true
                table.insert(dst, path)
                if #dst >= limit then break end
            end
        end
    end

    local function reverse_copy(paths)
        local out = {}
        for i = #paths, 1, -1 do
            out[#out + 1] = paths[i]
        end
        return out
    end

    local function copy_paths(paths)
        local out = {}
        for i = 1, #(paths or {}) do
            out[i] = paths[i]
        end
        return out
    end

    local function collect_paths_for_source(source_key, limit, opts)
        opts = type(opts) == "table" and opts or {}
        local source = source_key
        if source ~= "custom_featured"
                and source ~= "custom_strip"
                and source ~= "currently_reading"
                and source ~= "to_be_read"
                and source ~= "favorites"
                and source ~= "tag" then
            source = "recently_read"
        end
        local lim = math.min(HOME_STRIP_MAX_BOOKS,
            math.max(1, math.floor(tonumber(limit) or HOME_STRIP_MAX_BOOKS)))
        if source == "custom_featured" then
            local mcfg = dcfg and dcfg.modules and dcfg.modules.featured or {}
            local path = type(mcfg.path) == "string" and mcfg.path or nil
            return path and { path } or {}
        end
        if source == "custom_strip" then
            local mcfg = dcfg and dcfg.modules and dcfg.modules.strip or {}
            local sources = type(mcfg.sources) == "table" and mcfg.sources or {}
            local custom = type(sources.custom) == "table" and sources.custom or {}
            local legacy = dcfg and dcfg.modules and dcfg.modules.strip_custom or {}
            local paths = type(custom.paths) == "table" and custom.paths
                or type(legacy.paths) == "table" and legacy.paths or {}
            local out = {}
            for _i, path in ipairs(paths) do
                if type(path) == "string" and path ~= "" then
                    out[#out + 1] = path
                    if #out >= lim then break end
                end
            end
            return out
        end
        if source == "tag" then
            local files = require("common/data/db_bookinfo").getTagBooks(opts.tag) or {}
            local out = {}
            for _i, path in ipairs(files) do
                out[#out + 1] = path
                if #out >= lim then break end
            end
            return out
        end
        if source == "currently_reading" then
            return get_paths_by_status("reading", lim)
        end
        if source == "favorites" then
            local ok_collection, ReadCollection = pcall(require, "readcollection")
            if not ok_collection or not ReadCollection then return {} end
            local name = ReadCollection.default_collection_name
            local collection = name and ReadCollection.coll and ReadCollection.coll[name]
            if type(collection) ~= "table" then return {} end
            local entries = {}
            for _key, entry in pairs(collection) do
                if type(entry) == "table" and type(entry.file) == "string"
                        and entry.file ~= "" and LibraryPaths.isInHomeDir(entry.file) then
                    entries[#entries + 1] = entry
                end
            end
            table.sort(entries, function(a, b)
                local ao = tonumber(a.order) or 0
                local bo = tonumber(b.order) or 0
                if ao == bo then return a.file < b.file end
                return ao < bo
            end)
            local out = {}
            for _i, entry in ipairs(entries) do
                out[#out + 1] = entry.file
                if #out >= lim then break end
            end
            return out
        end
        if source == "to_be_read" then
            local tbr = get_tbr_paths(lim)
            local out = {}
            for _i, path in ipairs(tbr) do
                table.insert(out, path)
                if #out >= lim then break end
            end
            return out
        end
        local statuses = { reading = true }
        if opts.filter_unread ~= true then statuses.new = true end
        if opts.filter_tbr ~= true then statuses.abandoned = true end
        if opts.filter_finished ~= true then statuses.complete = true end
        local recent = get_paths_by_statuses(statuses, lim)
        if opts.reverse_sections == true then
            return reverse_copy(recent)
        end
        return recent
    end

    local function is_recent_source(source)
        return source ~= "custom_featured"
            and source ~= "custom_strip"
            and source ~= "currently_reading"
            and source ~= "to_be_read"
            and source ~= "favorites"
            and source ~= "tag"
    end

    local function get_ordered_paths(source, limit, order_key, opts)
        local reverse = normalize_order(order_key) == "reverse"
        local cache_key = table.concat({
            tostring(source),
            reverse and "reverse" or "default",
            opts and opts.filter_unread == true and "unread" or "",
            opts and opts.filter_tbr == true and "tbr" or "",
            opts and opts.filter_finished == true and "finished" or "",
            opts and opts.tag or "",
            opts and opts.path or "",
        }, "\0")
        local cached = dataset.ordered_paths[cache_key]
        if cached then
            if limit and #cached > limit then
                local limited = {}
                for i = 1, limit do limited[i] = cached[i] end
                return limited
            end
            return cached
        end
        local collect_opts = {}
        for key, value in pairs(opts or {}) do
            collect_opts[key] = value
        end
        if reverse and is_recent_source(source) then
            collect_opts.reverse_sections = true
        end

        local paths = collect_paths_for_source(source, HOME_STRIP_MAX_BOOKS, collect_opts)
        if reverse and not is_recent_source(source)
                and source ~= "custom_featured" and source ~= "custom_strip" then
            paths = reverse_copy(paths)
        end
        dataset.ordered_paths[cache_key] = paths
        if limit and #paths > limit then
            local limited = {}
            for i = 1, limit do limited[i] = paths[i] end
            return limited
        end
        return paths
    end

    local function get_up_next_paths()
        if not dataset.up_next then
            dataset.up_next = require("modules/library/home/series_next").paths(get_history(),
                require("common/data/db_bookinfo").getGroupedBySeries(), get_effective_status, HOME_STRIP_MAX_BOOKS)
        end
        return dataset.up_next
    end

    function provider:getFeaturedBook(source_key, order_key, metadata_only, cover_dims)
        local paths
        local used_index = false
        if source_key == "to_be_read" then
            local index = get_tbr_index()
            if index then
                used_index = true
                paths = index.getPage(0, 1,
                    tbr_sort_options(order_key, false))
            end
        end
        if not used_index then
            paths = get_ordered_paths(source_key, nil, order_key)
        end
        local featured_cfg = dcfg and dcfg.modules and dcfg.modules.featured or {}
        local progress_meta = featured_cfg.progress_meta or {}
        metadata_only = metadata_only == true
        local need_time_left = not metadata_only
            and (progress_meta.left == "time_left" or progress_meta.right == "time_left")
        for _i, path in ipairs(paths) do
            local book = get_book(path, need_time_left, metadata_only, cover_dims)
            if book then return book end
        end
    end

    local function strip_page_offset(total, count, offset, page_delta)
        if total < 1 then return 0 end
        local page_size = math.max(1, math.floor(tonumber(count) or 4))
        local pages = math.ceil(total / page_size)
        local current = (tonumber(offset) or 0) % total
        local page = math.floor(current / page_size)
        page = (page + math.floor(tonumber(page_delta) or 0)) % pages
        return page * page_size
    end

    local function get_strip_paths(source_key, count, order_key, component_id)
        local n = tonumber(count) or 5
        if n < 1 then n = 1 end
        local source = source_key
        if source ~= "custom_strip" and source ~= "currently_reading"
                and source ~= "to_be_read" and source ~= "favorites"
                and source ~= "tag" then
            source = "recently_read"
        end
        local mcfg = dcfg and dcfg.modules and dcfg.modules[component_id] or {}
        if component_id == "strip" then
            local sources = type(mcfg.sources) == "table" and mcfg.sources or {}
            local recent = type(sources.recent) == "table" and sources.recent or {}
            local tag = type(sources.tag) == "table" and sources.tag or {}
            mcfg = {
                filter_unread = recent.filter_unread,
                filter_tbr = recent.filter_tbr,
                filter_finished = recent.filter_finished,
                tag = tag.tag,
            }
        end
        local strip_cache_key = table.concat({
            tostring(component_id or source),
            source,
            normalize_order(order_key),
            tostring(n),
            mcfg.filter_unread == true and "unread" or "",
            mcfg.filter_tbr == true and "tbr" or "",
            mcfg.filter_finished == true and "finished" or "",
            mcfg.tag or "",
        }, "\0")
        local cached = dataset.strip_paths[strip_cache_key]
        if cached then return source, cached, n end
        local paths = copy_paths(get_ordered_paths(source, nil, order_key, {
            filter_unread = source == "recently_read" and mcfg.filter_unread == true,
            filter_tbr = source == "recently_read" and mcfg.filter_tbr == true,
            filter_finished = source == "recently_read" and mcfg.filter_finished == true,
            tag = source == "tag" and mcfg.tag or nil,
        }))

        -- Keep strip distinct from featured only when that featured widget is visible.
        local featured_widget_id = featured_widget_for_source(source)
        local should_dedupe_featured = source ~= "custom_strip" and source ~= "tag"
            and is_widget_visible(featured_widget_id)
        if should_dedupe_featured and #paths > 0 then
            local featured_source = source == "currently_reading" and "recently_read" or source
            local featured_paths = get_ordered_paths(featured_source, nil, order_key)
            local featured_path = featured_paths[1]
            if featured_path and featured_path ~= "" then
                local filtered = {}
                for _i, path in ipairs(paths) do
                    if path ~= featured_path then
                        filtered[#filtered + 1] = path
                    end
                end
                paths = filtered
            end
        end

        -- Keep strip density stable: when a source has too few items, backfill
        -- with recent valid history so the row can still show 3-5 covers.
        if source == "currently_reading" and #paths < n then
            append_unique_paths(paths, get_history(), n)
        end

        dataset.strip_paths[strip_cache_key] = paths
        return source, paths, n
    end

    function provider:getBooksForStripPage(source_key, count, order_key, component_id, page_delta)
        if source_key == "to_be_read" then
            local index = get_tbr_index()
            if index then
                local n = tonumber(count) or 4
                if n < 1 then n = 1 end
                local options = tbr_sort_options(order_key, true)
                local total = math.min(index.getCount(options), HOME_STRIP_MAX_BOOKS)
                local offset_key = tostring(component_id or source_key)
                    .. ":" .. source_key .. ":" .. normalize_order(order_key)
                local offset = strip_page_offset(
                    total, n, strip_offsets[offset_key], page_delta)
                local paths = index.getPage(offset, n, options)
                local component_cfg = dcfg and dcfg.modules and dcfg.modules[component_id] or {}
                local resolve_favorite = wants_favorite_badge
                    and component_cfg.show_badges == true
                local books = {}
                for _i, path in ipairs(paths) do
                    local book = get_book(path, false, true)
                    if book then
                        if resolve_favorite then book.is_fav = get_favorite(path) end
                        books[#books + 1] = book
                    end
                end
                return books, total > n or index.isAuditRunning()
            end
        end
        local source, paths, n = get_strip_paths(source_key, count, order_key, component_id)
        local component_cfg = dcfg and dcfg.modules and dcfg.modules[component_id] or {}
        local resolve_favorite = wants_favorite_badge and component_cfg.show_badges == true

        local offset_key = tostring(component_id or source) .. ":" .. source .. ":" .. normalize_order(order_key)
        local offset = strip_page_offset(#paths, n, strip_offsets[offset_key], page_delta)

        local books = {}
        for i = offset + 1, math.min(offset + n, #paths) do
            local path = paths[i]
            local book = get_book(path, false, true)
            if book then
                if resolve_favorite then
                    book.is_fav = get_favorite(path)
                end
                table.insert(books, book)
                if #books >= n then break end
            end
        end
        return books, #paths > n
    end

    function provider:getBooksForStrip(source_key, count, order_key, component_id)
        return self:getBooksForStripPage(source_key, count, order_key, component_id, 0)
    end

    -- The latest book in progress with its time left, for the Currently reading banner.
    function provider:getCurrentBook(cover_dims, metadata_only)
        for _i, path in ipairs(self:getContinuePaths()) do
            local book = get_book(path, not metadata_only, metadata_only == true, cover_dims)
            if book then return book end
        end
    end

    -- Discover, Recently added, Finished this year and Pick back up: a list's worth of books each,
    -- kept for the day or until a book or the library changes.
    local LIST_BOOKS, STALE_DAYS, STALE_SCAN = 12, 14, 200
    local function in_library(path)
        return LibraryPaths.isInHomeDir(path) and require("libs/libkoreader-lfs").attributes(path, "mode") == "file"
            or require("common/books/book_sources").owns(path)
    end
    local BOOK_LISTS = {
        -- Books neither in progress nor finished, shuffled by the day and each reshuffle.
        discover = function(day)
            return require("modules/library/home/book_picks").pick(
                require("common/data/db_bookinfo").getIndexedFiles(), LIST_BOOKS, function(path)
                    if not in_library(path) then return false end
                    local status = get_effective_status(path)
                    return status ~= "reading" and status ~= "complete"
                end, tonumber(day) + (ctx.discover_salt or 0))
        end,
        recently_added = function()
            return require("modules/library/home/book_picks").pick(
                require("common/data/db_bookinfo").getIndexedFiles(), LIST_BOOKS, in_library)
        end,
        finished_year = function(day)
            local out = {}
            for _i, book in ipairs(require("common/data/db_library").finishedIn(math.floor((tonumber(day) or 0) / 10000))) do
                out[#out + 1] = book.file
                if #out >= LIST_BOOKS then break end
            end
            return out
        end,
        -- In progress and not opened for two weeks.
        pick_back_up = function()
            local ok, ReadHistory = pcall(require, "readhistory")
            return require("modules/library/home/book_picks").stale(ok and ReadHistory.hist or {},
                os.time() - STALE_DAYS * 86400, LIST_BOOKS, function(path)
                    return in_library(path) and get_effective_status(path) == "reading"
                end, STALE_SCAN)
        end,
    }
    local function get_list_paths(kind)
        local day = os.date("%Y%m%d")
        dataset.book_lists = dataset.book_lists or {}
        local book_list = dataset.book_lists[kind]
        if not (book_list and book_list.day == day) then
            book_list = { day = day, paths = BOOK_LISTS[kind](day) }
            dataset.book_lists[kind] = book_list
        end
        return book_list.paths
    end

    -- Another shuffle for Discover, until the next day's.
    function provider:reshuffleDiscover()
        ctx.discover_salt = (ctx.discover_salt or 0) + 1
        if dataset.book_lists then dataset.book_lists.discover = nil end
    end

    -- Paths for the book list widgets, by kind; the reading list leaves out the books a Featured book or
    -- Currently reading widget on the page already shows.
    function provider:getWidgetPaths(kind, limit)
        local paths = kind == "up_next" and get_up_next_paths()
            or BOOK_LISTS[kind] and get_list_paths(kind)
            or get_ordered_paths(kind, HOME_STRIP_MAX_BOOKS)
        local skip = {}
        if kind == "currently_reading" and is_widget_visible("featured") then
            local mcfg = dcfg and dcfg.modules and dcfg.modules.featured or {}
            local featured = self:getFeaturedBook(require("modules/library/home/presets")
                .featuredSourceKey(mcfg.default_source), "default", true)
            if featured then skip[featured.path] = true end
        end
        if kind == "currently_reading" and is_widget_visible("current_book") then
            local current = self:getCurrentBook(nil, true)
            if current then skip[current.path] = true end
        end
        local out = {}
        for _i, path in ipairs(paths) do
            if not skip[path] then
                out[#out + 1] = path
                if #out >= limit then break end
            end
        end
        return out
    end


    pctx.get_tbr_index, pctx.tbr_sort_options, pctx.reverse_copy = get_tbr_index, tbr_sort_options, reverse_copy
    pctx.copy_paths, pctx.strip_page_offset, pctx.get_strip_paths = copy_paths, strip_page_offset, get_strip_paths
end
