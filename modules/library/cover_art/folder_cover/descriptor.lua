-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Folder cover part: folder scans for cover candidates (sorted like the folder, cached) and for all-finished.
---@param ctx table
return function(ctx)
    local lfs = require("libs/libkoreader-lfs")
    local now = require("common/core/zen_logger").now
    local State = require("common/core/state")
    local BookStatus = require("common/books/book_status")
    local DESCRIPTOR_CACHE_MAX = 32
    local HISTORY_CACHE_TTL_S = 2
    local DOC_EXTENSIONS = {
        azw = true, azw3 = true, cb7 = true, cbr = true, cbz = true, chm = true,
        djv = true, djvu = true, doc = true, docx = true, epub = true, epub3 = true,
        fb2 = true, fb3 = true, html = true, htm = true, kpub = true, md = true,
        mobi = true, odt = true, pdf = true, pdb = true, prc = true, rtf = true,
        txt = true, xhtml = true, zip = true,
    }
    ctx.descriptor_cache = { values = {}, order = {} }

    local METADATA_COLLATES = {
        authors = true,
        authors_last = true,
        keywords = true,
        series = true,
        title = true,
        title_natural = true,
    }
    local NO_METADATA = "\u{FFFF}"

    local function history_revision()
        local ok, ReadHistory = pcall(require, "readhistory")
        if not ok or type(ReadHistory) ~= "table" then return "none" end
        local first = type(ReadHistory.hist) == "table" and ReadHistory.hist[1]
        return table.concat({
            tostring(ReadHistory.last_read_time or 0),
            tostring(type(ReadHistory.hist) == "table" and #ReadHistory.hist or 0),
            tostring(first and first.file or ""),
            tostring(first and first.time or 0),
        }, "\30")
    end

    local function history_snapshot()
        local checked_at = now()
        local revision = history_revision()
        if ctx.history_cache and ctx.history_cache.revision == revision
                and checked_at - ctx.history_cache.loaded_at < HISTORY_CACHE_TTL_S then
            return ctx.history_cache.value, revision
        end
        local HistoryIndex = require("modules/library/sorting/history_index")
        local paths = require("common/core/paths")
        local value = HistoryIndex.load(paths.normPath)
        revision = history_revision()
        ctx.history_cache = { value = value, revision = revision, loaded_at = checked_at }
        return value, revision
    end

    local function sort_policy(menu, path)
        local settings = rawget(_G, "G_reader_settings")
        local override_api = State.folder_sort
        local override = override_api and type(override_api.get) == "function"
            and override_api.get(path) or nil
        local collate_id = type(override) == "table" and override.collate
            or (settings and type(settings.readSetting) == "function"
                and settings:readSetting("collate", "strcoll") or "strcoll")
        local reverse = type(override) == "table" and override.reverse == true
            or (not override and settings and type(settings.isTrue) == "function"
                and settings:isTrue("reverse_collate") or false)
        local collate = menu and menu.collates and menu.collates[collate_id]
        if not collate and menu and type(menu.getCollate) == "function" then
            local ok, fallback, fallback_id = pcall(menu.getCollate, menu)
            if ok then
                collate = fallback
                collate_id = fallback_id or collate_id
            end
        end
        return collate_id or "strcoll", reverse, collate
    end

    local function elapsed_ms(started_at)
        return (now() - started_at) * 1000
    end

    -- Book sources (common/books/book_sources): library sources' books (a catalog's
    -- books not downloaded yet, say) are in their folder's cover like its files.
    local function book_sources()
        local BookSources = package.loaded["common/books/book_sources"]
        return type(BookSources) == "table" and BookSources or nil
    end

    -- Changes when the sources' books in path, or their statuses, change.
    local function sources_key(path)
        local BookSources = book_sources()
        if not BookSources then return "" end
        local key = ""
        if type(BookSources.listingKey) == "function" then
            local ok, value = pcall(BookSources.listingKey, path)
            if ok and value ~= nil then key = tostring(value) end
        end
        if key ~= "" and type(BookSources.statusRevision) == "function" then
            key = key .. "\31" .. tostring(BookSources.statusRevision())
        end
        return key
    end

    local function descriptor_key(menu, path)
        local settings = rawget(_G, "G_reader_settings")
        local collate, reverse = sort_policy(menu, path)
        local mixed = settings and type(settings.isTrue) == "function"
            and settings:isTrue("collate_mixed") or false
        local history_generation = collate == "access"
            and select(2, history_snapshot()) or ""
        return table.concat({
            tostring(path),
            tostring(lfs.attributes(path, "modification") or 0),
            tostring(collate), tostring(reverse), tostring(mixed),
            tostring(history_generation),
            tostring(menu and menu.show_hidden),
            tostring(menu and menu.show_filter and menu.show_filter.status),
            sources_key(path),
        }, "\30")
    end

    local function sort_metadata(path)
        local loaded, metadata = pcall(require("common/data/db_bookinfo").getLightMetadata, path)
        return loaded and type(metadata) == "table" and metadata or {}
    end

    local function fallback_doc_props(item)
        local title = item.text:gsub("%.[^%.]+$", "")
        return {
            display_title = title,
            title = title,
            authors = NO_METADATA,
            series = NO_METADATA,
            series_index = nil,
            keywords = NO_METADATA,
        }
    end

    local function prepare_candidate(menu, item, collate_id, collate, metadata, history,
            allow_expensive)
        if collate_id == "access" and history then
            local HistoryIndex = require("modules/library/sorting/history_index")
            local paths = require("common/core/paths")
            local read_time = HistoryIndex.fileTime(history, item.path, paths.normPath)
            item.attr.access = read_time or item.attr.modification or item.attr.access or 0
        elseif METADATA_COLLATES[collate_id] then
            local paths = require("common/core/paths")
            local info = metadata[item.path] or metadata[paths.normPath(item.path)]
            if not info and allow_expensive and collate
                    and type(collate.item_func) == "function" then
                return pcall(collate.item_func, item, menu and menu.ui)
            end
            info = info or {}
            local fallback = fallback_doc_props(item)
            item.doc_props = {
                display_title = info.title or fallback.display_title,
                title = info.title or fallback.title,
                authors = info.authors or fallback.authors,
                series = info.series or fallback.series,
                series_index = tonumber(info.series_index),
                keywords = info.keywords or fallback.keywords,
            }
            return info.title ~= nil or info.authors ~= nil or info.series ~= nil
                or info.keywords ~= nil
        elseif collate_id == "type" then
            item.suffix = item.text:match("%.([^%.]+)$") or ""
        elseif collate and type(collate.item_func) == "function" then
            if allow_expensive then
                return pcall(collate.item_func, item, menu and menu.ui)
            end
            item.opened = false
            item.percent_finished = 0
            item.sort_percent = -1
            item.rating = 0
            item.doc_props = fallback_doc_props(item)
            return false
        end
        return true
    end

    local function candidate_sort(menu, path)
        local collate_id, reverse, collate = sort_policy(menu, path)
        local sorting
        if collate and type(collate.init_sort_func) == "function" then
            local ok, result = pcall(collate.init_sort_func)
            if ok and type(result) == "function" then sorting = result end
        end
        if sorting and reverse then
            local unreversed = sorting
            sorting = function(a, b) return unreversed(b, a) end
        end
        local history = collate_id == "access" and history_snapshot() or nil
        -- Tiebreak key computed once per candidate rather than twice per comparison.
        local function fallback_key(item)
            local key = item._zen_sort_fallback
            if not key then
                local value = tostring(item.path or item.file or item.text or "")
                key = value:lower() .. "\30" .. value
                item._zen_sort_fallback = key
            end
            return key
        end
        local function both(a, b) return sorting(a, b), sorting(b, a) end
        local function less(a, b)
            if sorting then
                local ok, before, after = pcall(both, a, b)
                if ok and before ~= after then return before end
            end
            return fallback_key(a) < fallback_key(b)
        end
        return collate_id, collate, history, less
    end

    local function retain_candidate(candidates, item, limit, less)
        local position = #candidates + 1
        for index = 1, #candidates do
            if less(item, candidates[index]) then
                position = index
                break
            end
        end
        if position <= limit then table.insert(candidates, position, item) end
        if #candidates > limit then table.remove(candidates) end
    end

    local function visible_name(menu, name)
        return not (name == "." or name == ".." or name:sub(1, 2) == "._"
            or (name:sub(1, 1) == "." and not (menu and menu.show_hidden == true))
            or not DOC_EXTENSIONS[name:lower():match("%.([^%.]+)$")])
    end

    local function shown(menu, name, fullpath)
        if menu and type(menu.show_file) == "function" then
            local ok_show, result = pcall(menu.show_file, menu, name, fullpath)
            if ok_show and result == false then return false end
        end
        return true
    end

    local function visible_book(menu, path, name, needs_attributes)
        if not visible_name(menu, name) then return nil end
        local fullpath = path .. "/" .. name
        local attr = needs_attributes and lfs.attributes(fullpath) or { mode = "file" }
        if needs_attributes and (type(attr) ~= "table" or attr.mode ~= "file") then
            return nil
        end
        if not shown(menu, name, fullpath) then return nil end
        return fullpath, attr
    end

    -- The library sources' books in folder path that the folder shows (see
    -- BookSources.booksWithoutFile), leaving out paths in present (files the
    -- scan found): { { file, name, attr }, ... }.
    local function source_books(menu, path, present)
        local BookSources = book_sources()
        if not BookSources or type(BookSources.booksWithoutFile) ~= "function" then return {} end
        local folder = path:gsub("/+$", "")
        if folder == "" then folder = "/" end
        local ok, books = pcall(BookSources.booksWithoutFile, { [folder] = true }, present)
        if not ok or type(books) ~= "table" then return {} end
        local out = {}
        for _i, book in ipairs(books) do
            if visible_name(menu, book.name) and shown(menu, book.name, book.file) then
                out[#out + 1] = book
            end
        end
        return out
    end

    local function scan_descriptor(menu, path, max_covers, fallback_count, allow_expensive)
        local status_filter = menu and menu.show_filter and menu.show_filter.status
        local count_known = not status_filter and type(fallback_count) == "number"
        local count = count_known and fallback_count or 0
        local candidates = {}
        local target = count_known and math.min(max_covers, count) or max_covers
        if target == 0 then
            return { count = count, entries = candidates, exact = true }
        end
        local ok, iter, dir_obj = pcall(lfs.dir, path)
        if not ok then
            return { count = fallback_count or 0, entries = candidates, exact = true }
        end
        local collate_id, collate, history, less = candidate_sort(menu, path)
        local metadata
        local exact = true
        local needs_attributes = collate_id == "access" or collate_id == "date"
            or collate_id == "size"
        local function add(fullpath, name, attr)
            if not count_known then count = count + 1 end
            if METADATA_COLLATES[collate_id] and metadata == nil then
                metadata = sort_metadata(path)
            end
            local candidate = {
                is_file = true,
                file = fullpath,
                path = fullpath,
                text = name,
                attr = attr,
            }
            if not prepare_candidate(menu, candidate, collate_id, collate,
                    metadata or {}, history, allow_expensive) then
                exact = false
            end
            retain_candidate(candidates, candidate, target, less)
        end
        local present, base = {}, path:gsub("/+$", "")
        for name in iter, dir_obj do
            present[base .. "/" .. name] = true
            local fullpath, attr = visible_book(menu, path, name, needs_attributes)
            if fullpath then add(fullpath, name, attr) end
        end
        for _i, book in ipairs(source_books(menu, path, present)) do
            add(book.file, book.name, book.attr)
        end
        return { count = count, entries = candidates, exact = exact }
    end

    local FILE_COUNT = "(%d+)%s*" .. require("common/ui/icons/inline_icon_map").file_count

    local function mandatory_file_count(mandatory)
        if type(mandatory) == "number" then return mandatory end
        if type(mandatory) ~= "string" then return nil end
        return tonumber(mandatory:match(FILE_COUNT))
            or tonumber(mandatory:match("^%D*(%d+)%D*$"))
    end

    local function get_descriptor(menu, entry, max_covers, allow_expensive)
        local path = entry.path
        local key = descriptor_key(menu, path)
        local cached = ctx.descriptor_cache.values[path]
        if cached and cached.key == key and cached.max_covers >= max_covers
                and (not allow_expensive or cached.exact ~= false) then
            if #cached.entries > max_covers then
                local entries = {}
                for index = 1, max_covers do entries[index] = cached.entries[index] end
                return {
                    key = cached.key,
                    count = cached.count,
                    entries = entries,
                    exact = cached.exact,
                    max_covers = max_covers,
                }, true, 0
            end
            return cached, true, 0
        end

        local started_at = now()
        local descriptor = scan_descriptor(
            menu, path, max_covers, mandatory_file_count(entry.mandatory or entry.count),
            allow_expensive)
        local enumeration_ms = elapsed_ms(started_at)
        descriptor.key = key
        descriptor.max_covers = max_covers
        if not ctx.descriptor_cache.values[path] then
            ctx.descriptor_cache.order[#ctx.descriptor_cache.order + 1] = path
        end
        ctx.descriptor_cache.values[path] = descriptor
        while #ctx.descriptor_cache.order > DESCRIPTOR_CACHE_MAX do
            ctx.descriptor_cache.values[table.remove(ctx.descriptor_cache.order, 1)] = nil
        end
        return descriptor, false, enumeration_ms
    end

    local function member_status(entry)
        if entry._zen_effective_status then return entry._zen_effective_status end
        if entry.status ~= nil or entry.percent_finished ~= nil then
            return BookStatus.getEffectiveStatus(entry.status, entry.percent_finished)
        end
        local path = entry.path or entry.file
        if not path then return end
        local ok, status = pcall(BookStatus.getEffectiveStatusFromFile, path)
        if ok then return status end
    end

    local function scan_all_finished(menu, path)
        local ok, iter, dir_obj = pcall(lfs.dir, path)
        if not ok then return false end
        local collate_id = sort_policy(menu, path)
        local needs_attributes = collate_id == "access" or collate_id == "date"
            or collate_id == "size"
        local seen = 0
        local present, base = {}, path:gsub("/+$", "")
        for name in iter, dir_obj do
            present[base .. "/" .. name] = true
            local book = visible_book(menu, path, name, needs_attributes)
            if book then
                seen = seen + 1
                if member_status({ path = book }) ~= "complete" then return false end
            end
        end
        for _i, book in ipairs(source_books(menu, path, present)) do
            seen = seen + 1
            if member_status({ path = book.file }) ~= "complete" then return false end
        end
        return seen > 0
    end

    ctx.elapsed_ms, ctx.sources_key, ctx.scan_descriptor = elapsed_ms, sources_key, scan_descriptor
    ctx.mandatory_file_count, ctx.get_descriptor = mandatory_file_count, get_descriptor
    ctx.member_status, ctx.scan_all_finished = member_status, scan_all_finished
end
