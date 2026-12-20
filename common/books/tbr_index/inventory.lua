-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- TBR index part: the library scan, its inventory and result sorting; loads with the first query.
---@param ctx table
return function(ctx)
    local BookStatus = require("common/books/book_status")
    local BookWalker = require("common/books/book_walker")
    local DocumentRegistry = require("document/documentregistry")
    local FileChooser = require("ui/widget/filechooser")
    local ReadCollection = require("readcollection")
    local lfs = require("libs/libkoreader-lfs")
    local title_sort = require("common/books/title_sort")
    local key_cache = require("common/data/sort_key_cache")
    local now = require("common/core/zen_logger").now
    local logger, clear_results, configured_scope = ctx.logger, ctx.clear_results, ctx.configured_scope
    local collection_name, custom_order = ctx.collection_name, ctx.custom_order
    local remaining_collection_entries, metadata_title = ctx.remaining_collection_entries, ctx.metadata_title
    local MANUAL_COLLATE = ctx.MANUAL_COLLATE
    local SCAN_MAX_DIRS = 20000 -- bounds scans of oversized homes (e.g. desktop $HOME)

    local function is_visible_name(name)
        return FileChooser.show_hidden == true or name:sub(1, 1) ~= "."
    end

    local function is_visible_dir(name)
        if not is_visible_name(name) or name == "." or name == ".." then return false end
        if type(FileChooser.show_dir) ~= "function" then return true end
        local ok_show, shown = pcall(FileChooser.show_dir, FileChooser, name)
        return ok_show and shown == true
    end

    local function is_supported_file(name, path)
        if not is_visible_name(name) or name:sub(1, 2) == "._" then return false end
        for _i, pattern in ipairs(FileChooser.exclude_files or {}) do
            if name:match(pattern) then return false end
        end
        if BookStatus.isImageFile(path) then return false end
        local ok_provider, supported = pcall(DocumentRegistry.hasProvider, DocumentRegistry, path)
        return ok_provider and supported == true
    end

    local function new_scope_scan(scope)
        local scan = {
            scope = scope,
            books = {},
            dirs = {},
            readable_root = false,
            stack = {},
            seen = {},
            queued = #scope.roots,
        }
        for root_index = #scope.roots, 1, -1 do
            scan.stack[#scan.stack + 1] = scope.roots[root_index]
        end
        return scan
    end

    -- Inode identity catches symlink loops while still following symlinked libraries.
    local function dir_identity(path, attr)
        if attr.ino and attr.ino ~= 0 then return tostring(attr.dev) .. ":" .. tostring(attr.ino) end
        return path
    end

    local function scan_scope_step(scan)
        local directory = table.remove(scan.stack)
        if directory then
            local dir_attr = lfs.attributes(directory)
            local identity = dir_attr and dir_identity(directory, dir_attr)
            if dir_attr and dir_attr.mode == "directory" and not scan.seen[identity] then
                scan.seen[identity] = true
                scan.dirs[directory] = dir_attr.modification or 0
                local ok_dir, iter, dir_obj = pcall(lfs.dir, directory)
                if ok_dir and type(iter) == "function" then
                    scan.readable_root = true
                    while true do
                        local ok_next, name = pcall(iter, dir_obj)
                        if not ok_next or not name then break end
                        if name ~= "." and name ~= ".." then
                            local path = directory .. "/" .. name
                            local attr = lfs.attributes(path)
                            if attr and attr.mode == "directory" and is_visible_dir(name)
                                    and not BookWalker.shouldSkipDir(directory, name) then
                                if scan.queued < SCAN_MAX_DIRS then
                                    scan.queued = scan.queued + 1
                                    scan.stack[#scan.stack + 1] = path
                                else
                                    scan.truncated = true
                                end
                            elseif attr and attr.mode == "file" and is_supported_file(name, path) then
                                scan.books[#scan.books + 1] = {
                                    path = path,
                                    name = name,
                                    attr = attr,
                                }
                            end
                        end
                    end
                    if dir_obj and type(dir_obj.close) == "function" then
                        pcall(dir_obj.close, dir_obj)
                    end
                end
            end
        end
        return #scan.stack == 0
    end

    local function finish_scope_scan(scan)
        if scan.truncated then logger.warn("TBR scan capped at", SCAN_MAX_DIRS, "directories") end
        table.sort(scan.books, function(a, b) return a.path < b.path end)
        return scan.books, scan.dirs, scan.readable_root or #scan.scope.roots == 0
    end

    local function scan_scope(scope)
        local scan = new_scope_scan(scope)
        while not scan_scope_step(scan) do end
        return finish_scope_scan(scan)
    end

    local DIRS_CHECK_TTL_S = 2
    local dirs_checked_inventory
    local dirs_checked_at

    -- One Home build queries the index several times; stat the library at most every DIRS_CHECK_TTL_S.
    local function dirs_changed(cached, scope)
        if not cached or cached.scope_key ~= scope.key then return true end
        if cached.complete ~= true then return true end
        local checked_at = now()
        if dirs_checked_inventory == cached and checked_at - dirs_checked_at < DIRS_CHECK_TTL_S then
            return false
        end
        for directory, old_mtime in pairs(cached.dirs) do
            local current_mtime = lfs.attributes(directory, "modification")
            if current_mtime == nil or current_mtime ~= old_mtime then return true end
        end
        dirs_checked_inventory, dirs_checked_at = cached, checked_at
        return false
    end

    local function same_books(first, second)
        if not first or #first ~= #second then return false end
        for index = 1, #second do
            if first[index].path ~= second[index].path then return false end
        end
        return true
    end

    local function ensure_inventory(force)
        local scope = configured_scope()
        if not force and ctx.audit and ctx.audit.scan and ctx.audit.scan.scope.key == scope.key then
            return ctx.inventory and ctx.inventory.list or {}, scope, false
        end
        if not force and not dirs_changed(ctx.inventory, scope) then
            ctx.reconciled_scope = scope.key
            return ctx.inventory.list, scope, ctx.inventory.complete == true
        end

        local started_at = now()
        local books, dirs, complete = scan_scope(scope)
        if not complete and ctx.inventory and ctx.inventory.scope_key == scope.key then
            logger.warn("TBR path refresh kept the previous inventory")
            ctx.reconciled_scope = scope.key
            return ctx.inventory.list, scope, false
        end
        local changed = not ctx.inventory or ctx.inventory.scope_key ~= scope.key
            or not same_books(ctx.inventory.list, books)
        ctx.inventory = {
            scope_key = scope.key,
            list = books,
            dirs = dirs,
            complete = complete,
        }
        ctx.reconciled_scope = scope.key
        -- A directory-only change may be a new or changed sidecar.
        clear_results(changed)
        logger.measure("TBR paths refreshed", (now() - started_at) * 1000,
            "books=", #books, "changed=", changed)
        return books, scope, complete
    end

    local function sort_paths(files, collate, reverse)
        collate = collate or "title"
        local metadata = {}
        if collate == "title" or collate == "title_natural"
                or collate == "series" or collate == "series_index"
                or collate == MANUAL_COLLATE then
            metadata = require("common/data/db_bookinfo").getLightMetadata()
        end
        local manual_rank = {}
        if collate == MANUAL_COLLATE then
            local saved = custom_order()
            for index, path in ipairs(saved) do
                if type(path) == "string" and manual_rank[path] == nil then
                    manual_rank[path] = index
                end
            end
            local rank = #saved
            local coll = ReadCollection.coll and ReadCollection.coll[collection_name()]
            for _i, entry in ipairs(remaining_collection_entries(coll, manual_rank)) do
                rank = rank + 1
                manual_rank[entry.file] = rank
            end
        end
        local items = {}
        for _i, path in ipairs(files) do
            local info = metadata[path] or {}
            local value
            if collate == "access" then
                value = lfs.attributes(path, "access") or 0
            elseif collate == "series_index" then
                value = tonumber(info.series_index) or math.huge
            elseif collate == "series" then
                value = info.series or ""
            else
                value = metadata_title(path, info)
            end
            items[#items + 1] = {
                path = path,
                value = value,
                rank = manual_rank[path],
                doc_props = collate == "title_natural" and { display_title = value } or nil,
            }
        end

        local natural_sort
        if collate == "title_natural" then
            local ok_booklist, BookList = pcall(require, "ui/widget/booklist")
            local natural = ok_booklist and BookList.collates and BookList.collates.title_natural
            natural_sort = natural and natural.init_sort_func and natural.init_sort_func()
        end
        local title_key = key_cache(title_sort.sortKey)
        table.sort(items, function(a, b)
            if collate == MANUAL_COLLATE then
                local a_rank = a.rank or math.huge
                local b_rank = b.rank or math.huge
                if a_rank ~= b_rank then return a_rank < b_rank end
                local a_title = title_key(a.value)
                local b_title = title_key(b.value)
                if a_title == b_title then return a.path < b.path end
                return a_title < b_title
            end
            if a.value == b.value then return a.path < b.path end
            if collate == "access" then
                if reverse then return a.value < b.value end
                return a.value > b.value
            end
            if collate == "series_index" then
                if reverse then return a.value > b.value end
                return a.value < b.value
            end
            if natural_sort then
                if reverse then return natural_sort(b, a) end
                return natural_sort(a, b)
            end
            local first = collate == "title" and title_key(a.value) or tostring(a.value)
            local second = collate == "title" and title_key(b.value) or tostring(b.value)
            first, second = first:lower(), second:lower()
            if reverse then return first > second end
            return first < second
        end)

        local sorted = {}
        if collate == MANUAL_COLLATE and reverse then
            for index = #items, 1, -1 do sorted[#sorted + 1] = items[index].path end
        else
            for _i, item in ipairs(items) do sorted[#sorted + 1] = item.path end
        end
        return sorted
    end

    ctx.ensure_inventory, ctx.new_scope_scan, ctx.scan_scope_step = ensure_inventory, new_scope_scan, scan_scope_step
    ctx.finish_scope_scan, ctx.same_books, ctx.sort_paths = finish_scope_scan, same_books, sort_paths
end
