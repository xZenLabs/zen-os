-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Home's dataset, book and stats caches, keyed on history, sidecar and library signatures.
return function(ctx)
    local book_status = require("common/books/book_status")
    local MemoryPolicy = require("common/data/memory_policy")
    local HOME_BOOK_CACHE_MAX = 32

    local _home_dataset_generation = 0
    local function file_signature(path)
        local attr = path and require("libs/libkoreader-lfs").attributes(path)
        return attr and (tostring(attr.size) .. ":" .. tostring(attr.modification)) or "-"
    end

    -- Fingerprint of what the dataset caches: history, collections and book statuses.
    local function home_dataset_signature()
        local ok_ds, DataStorage = pcall(require, "datastorage")
        local ReadHistory = package.loaded["readhistory"]
        local hist = type(ReadHistory) == "table" and type(ReadHistory.hist) == "table"
            and ReadHistory.hist or {}
        local first = hist[1] or {}
        return table.concat({
            tostring(type(book_status.revision) == "function" and book_status.revision() or 0),
            ok_ds and file_signature(DataStorage:getDataDir() .. "/history.lua") or "-",
            ok_ds and file_signature(DataStorage:getSettingsDir() .. "/collection.lua") or "-",
            tostring(#hist), tostring(first.file), tostring(first.time),
        }, "|")
    end

    -- Stats change only when statistics.sqlite3 is written, the (shifted) day rolls over,
    -- or, for finished-book counts, a book status changes.
    local function home_stats_signature(fields)
        local db_path = require("common/data/db_connection").getStatsDbPath()
        local StatsDB = package.loaded["common/data/db_stats"]
        local shift = type(StatsDB) == "table" and type(StatsDB.dayShift) == "function"
            and tonumber(StatsDB.dayShift()) or 0
        local parts = {
            file_signature(db_path), file_signature(db_path and db_path .. "-wal"),
            os.date("%Y-%j", os.time() - shift),
        }
        if type(fields) == "table" and (fields.finished_this_month or fields.finished_this_year
                or fields.finished_total or fields.reading_books or fields.library_books) then
            parts[#parts + 1] = tostring(book_status.revision())
        end
        return table.concat(parts, "|")
    end

    local function home_stats_stale(cache)
        return cache.value ~= nil and cache.signature ~= home_stats_signature(cache.fields)
    end

    local function new_home_dataset()
        _home_dataset_generation = _home_dataset_generation + 1
        return {
            generation = _home_dataset_generation,
            signature = home_dataset_signature(),
            effective_status = {},
            status_data = {},
            lazy_status = {},
            favorite = {},
            ordered_paths = {},
            strip_paths = {},
        }
    end

    local function get_home_dataset(cfg)
        local file_updates_as_new = cfg.group_view and cfg.group_view.file_updates_as_new == true or false
        if not ctx.home_dataset_cache or ctx.home_dataset_cache.signature ~= home_dataset_signature()
                or ctx.home_dataset_cache.file_updates_as_new ~= file_updates_as_new then
            ctx.home_dataset_cache = new_home_dataset()
            ctx.home_dataset_cache.file_updates_as_new = file_updates_as_new
        end
        return ctx.home_dataset_cache
    end

    local function clear_home_dataset_derived(dataset)
        if not dataset then return end
        dataset.ordered_paths = {}
        dataset.strip_paths = {}
        dataset.kindle_paths = nil
        dataset.tbr = nil
        dataset.up_next = nil
        dataset.book_lists = nil
    end

    local function invalidate_home_dataset_path(path, history_changed)
        if type(path) ~= "string" or path == "" then return end
        local dataset = ctx.home_dataset_cache
        if not dataset then return end
        dataset.generation = dataset.generation + 1
        dataset.effective_status[path] = nil
        dataset.status_data[path] = nil
        dataset.favorite[path] = nil
        if history_changed then dataset.history = nil end
        clear_home_dataset_derived(dataset)
    end

    local function invalidate_home_library_dataset()
        local loaded_index = package.loaded["common/books/tbr_index"]
        if loaded_index and type(loaded_index.invalidateAudit) == "function" then
            loaded_index.invalidateAudit()
        elseif loaded_index and type(loaded_index.cancelAudit) == "function" then
            loaded_index.cancelAudit()
        end
        local dataset = ctx.home_dataset_cache
        if dataset then
            dataset.generation = dataset.generation + 1
            dataset.tbr_audit_requested = nil
            dataset.library_counts = nil
            clear_home_dataset_derived(dataset)
        end
    end

    local function free_cached_book(book)
        if book and book.cover_bb and book.cover_bb.free then
            pcall(function() book.cover_bb:free() end)
            book.cover_bb = nil
        end
    end

    local function clone_cached_book(book, include_internal, include_cover)
        if type(book) ~= "table" then return nil end
        local out = {}
        for k, v in pairs(book) do
            if k ~= "cover_bb" and (include_internal or k:sub(1, 5) ~= "_zen_") then
                out[k] = v
            end
        end
        if include_cover ~= false and book.cover_bb and book.cover_bb.copy then
            local ok, cover_bb = pcall(book.cover_bb.copy, book.cover_bb)
            if ok then out.cover_bb = cover_bb end
        end
        if include_cover == false and book.has_real_cover then out.is_cover_pending = true end
        return out
    end

    local function get_home_book_cache_key(path, cfg)
        local ok_lfs, lfs = pcall(require, "libs/libkoreader-lfs")
        local file_mtime = ok_lfs and lfs.attributes(path, "modification") or 0
        local sidecar_mtime = 0
        local ok_ds, DocSettings = pcall(require, "docsettings")
        if ok_lfs and ok_ds and DocSettings and type(DocSettings.findSidecarFile) == "function" then
            local ok_sidecar, sidecar_file = pcall(DocSettings.findSidecarFile, DocSettings, path)
            if ok_sidecar and sidecar_file then
                sidecar_mtime = lfs.attributes(sidecar_file, "modification") or 0
            end
        end
        return table.concat({
            path,
            tostring(file_mtime or 0),
            tostring(sidecar_mtime or 0),
            tostring(cfg.group_view and cfg.group_view.file_updates_as_new == true or false),
        }, "|")
    end

    -- keep_status: cover-only changes; the status cache is sidecar-signature validated.
    local function invalidate_home_book_cache(path, keep_status)
        if type(path) ~= "string" or path == "" then return end
        if not keep_status and type(book_status.invalidate) == "function" then
            book_status.invalidate(path)
        end
        local prefix = path .. "|"
        for key, book in pairs(ctx.home_book_cache) do
            if key:sub(1, #prefix) == prefix then
                ctx.home_book_cache_bytes = math.max(
                    0, ctx.home_book_cache_bytes - (book._zen_cache_bytes or 0))
                free_cached_book(book)
                ctx.home_book_cache[key] = nil
            end
        end
        for i = #ctx.home_book_cache_order, 1, -1 do
            if ctx.home_book_cache_order[i]:sub(1, #prefix) == prefix then
                table.remove(ctx.home_book_cache_order, i)
            end
        end
    end

    local function remove_home_book_cache_entry(key)
        local book = key and ctx.home_book_cache[key]
        if not book then return end
        ctx.home_book_cache[key] = nil
        ctx.home_book_cache_bytes = math.max(
            0, ctx.home_book_cache_bytes - (book._zen_cache_bytes or 0))
        free_cached_book(book)
    end

    local function trim_home_book_cache()
        while #ctx.home_book_cache_order > HOME_BOOK_CACHE_MAX
                or ctx.home_book_cache_bytes > ctx.home_book_cache_byte_budget do
            local evict = table.remove(ctx.home_book_cache_order, 1)
            if not evict then break end
            remove_home_book_cache_entry(evict)
        end
    end

    -- Drops every cached book (freeing their covers), e.g. when any book may
    -- have changed.
    local function clear_home_book_cache()
        for key in pairs(ctx.home_book_cache) do remove_home_book_cache_entry(key) end
        ctx.home_book_cache_order = {}
    end

    local function cache_home_book(key, book)
        remove_home_book_cache_entry(key)
        for i = #ctx.home_book_cache_order, 1, -1 do
            if ctx.home_book_cache_order[i] == key then
                table.remove(ctx.home_book_cache_order, i)
            end
        end
        local expected_bytes = MemoryPolicy.bitmapBytes(book.cover_bb)
        if expected_bytes > ctx.home_book_cache_byte_budget then return end
        while #ctx.home_book_cache_order >= HOME_BOOK_CACHE_MAX
                or ctx.home_book_cache_bytes + expected_bytes > ctx.home_book_cache_byte_budget do
            local evict = table.remove(ctx.home_book_cache_order, 1)
            if not evict then break end
            remove_home_book_cache_entry(evict)
        end
        local cached = clone_cached_book(book, true)
        cached._zen_cache_bytes = MemoryPolicy.bitmapBytes(cached.cover_bb)
        if cached._zen_cache_bytes > ctx.home_book_cache_byte_budget then
            free_cached_book(cached)
            return
        end
        ctx.home_book_cache[key] = cached
        ctx.home_book_cache_bytes = ctx.home_book_cache_bytes + cached._zen_cache_bytes
        ctx.home_book_cache_order[#ctx.home_book_cache_order + 1] = key
        trim_home_book_cache()
    end

    ctx.home_dataset_signature, ctx.home_stats_signature = home_dataset_signature, home_stats_signature
    ctx.home_stats_stale, ctx.new_home_dataset = home_stats_stale, new_home_dataset
    ctx.get_home_dataset, ctx.clear_home_dataset_derived = get_home_dataset, clear_home_dataset_derived
    ctx.invalidate_home_dataset_path = invalidate_home_dataset_path
    ctx.invalidate_home_library_dataset, ctx.clone_cached_book = invalidate_home_library_dataset, clone_cached_book
    ctx.get_home_book_cache_key = get_home_book_cache_key
    ctx.invalidate_home_book_cache = invalidate_home_book_cache
    ctx.remove_home_book_cache_entry, ctx.trim_home_book_cache = remove_home_book_cache_entry, trim_home_book_cache
    ctx.clear_home_book_cache, ctx.cache_home_book = clear_home_book_cache, cache_home_book
end
