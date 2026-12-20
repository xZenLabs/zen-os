-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Item table cache part: read-history order and folder dates for sorting listings.
---@param ctx table
return function(ctx)
    local HistoryIndex = require("modules/library/sorting/history_index")
    local ffiUtil = require("ffi/util")
    local lfs = require("libs/libkoreader-lfs")
    local paths = require("common/core/paths")
    local FileChooser, BookSources = ctx.FileChooser, ctx.BookSources
    local FOLDER_AGGREGATE_CACHE_MAX = 128

    local function folder_aggregate_cache(self)
        if not self._zen_folder_aggregate_cache then
            self._zen_folder_aggregate_cache = { values = {}, order = {} }
        end
        return self._zen_folder_aggregate_cache
    end

    local function cache_folder_aggregate(self, path, mtime, access, modification)
        local cache = folder_aggregate_cache(self)
        if not cache.values[path] then cache.order[#cache.order + 1] = path end
        cache.values[path] = { mtime = mtime, access = access, modification = modification }
        while #cache.order > FOLDER_AGGREGATE_CACHE_MAX do
            cache.values[table.remove(cache.order, 1)] = nil
        end
    end

    -- exists: the caller knows the path is there (a listed folder). On a Kobo a missing name in a big FAT folder
    -- costs ~1 ms uncached, so a source's books skip the look-up; other paths stat first (fast once cached).
    local function canonical_path(path, exists)
        if not path then return nil end
        if exists == nil then
            if type(BookSources.isLibraryBook) == "function" then
                local ok, listed = pcall(BookSources.isLibraryBook, path)
                if ok and listed then exists = false end
            end
            if exists == nil then exists = lfs.attributes(path, "mode") ~= nil end
        end
        local real = exists and ffiUtil.realpath(path) or nil
        return paths.normPath((real or path):gsub("/$", ""))
    end

    -- Rebuild the index only when ReadHistory changed: reload() rebuilds the table on every file change, in-place
    -- mutations change its length or ends, and a rebuild walks every entry through realpath().
    local function history_time_map()
        local ReadHistory = package.loaded["readhistory"]
        local hist = ReadHistory and ReadHistory.hist
        local memo = ctx.history_index_memo
        if memo and type(hist) == "table" and memo.len == #hist
                and memo.first == hist[1] and memo.last == hist[#hist] then
            -- The snapshot still matches, whether hist is the same table or a
            -- reload with identical content.
            return memo.index
        end
        local index = HistoryIndex.load(canonical_path)
        if type(hist) == "table" then
            ctx.history_index_memo = {
                hist = hist, len = #hist,
                first = hist[1], last = hist[#hist],
                index = index,
            }
        end
        return index
    end

    local function is_special_item(item)
        return item.is_go_up or (item.path and item.path:sub(-2) == "/.")
    end

    local function apply_history_order(chooser, item_table, collate, reverse_collate)
        if type(item_table) ~= "table" then return item_table end
        local map = history_time_map()
        local reverse = type(reverse_collate) == "boolean"
            and reverse_collate or G_reader_settings:isTrue("reverse_collate")
        local mixed = collate.can_collate_mixed and G_reader_settings:isTrue("collate_mixed")
        local directory_paths = {}
        for _i, item in ipairs(item_table) do
            if not is_special_item(item) and item.attr and item.attr.mode == "directory" then
                item._zen_canonical_path = canonical_path(item.path, true)
                directory_paths[#directory_paths + 1] = item._zen_canonical_path
            end
        end
        local directory_times = HistoryIndex.maxDescendantTimes(map, directory_paths)

        for _i, item in ipairs(item_table) do
            if not is_special_item(item) then
                local is_directory = item.attr and item.attr.mode == "directory"
                local read_time
                if is_directory then
                    read_time = directory_times[item._zen_canonical_path]
                else
                    -- Memoized on the cached item: realpath per file per listing is costly.
                    read_time = HistoryIndex.fileTime(map, item.path, function(path)
                        if item._zen_canonical_path == nil then
                            item._zen_canonical_path = canonical_path(path) or false
                        end
                        return item._zen_canonical_path or nil
                    end)
                end
                if read_time then
                    item.attr = item.attr or {}
                    -- The file's own access time, restored if it leaves the history.
                    if item._zen_fs_access == nil then
                        item._zen_fs_access = item.attr.access or false
                    end
                    item.attr.access = read_time
                    if not is_directory and collate.mandatory_func ~= nil then
                        item.mandatory = chooser:getMenuItemMandatory(item, collate)
                    end
                elseif not is_directory and item._zen_fs_access ~= nil and item.attr then
                    -- A cached item that was in the history but no longer is.
                    item.attr.access = item._zen_fs_access or nil
                    item._zen_fs_access = nil
                    if collate.mandatory_func ~= nil then
                        item.mandatory = chooser:getMenuItemMandatory(item, collate)
                    end
                end
                item._zen_sort_key = read_time or (item.attr and item.attr.modification) or 0
                item._zen_sort_text = tostring(item.text or ""):lower()
            end
        end

        local function compare(a, b)
            local a_key, b_key = a._zen_sort_key or 0, b._zen_sort_key or 0
            if a_key == b_key then
                return a._zen_sort_text < b._zen_sort_text
            end
            if reverse then return a_key < b_key end
            return a_key > b_key
        end

        -- The same table is re-sorted on every refresh, and consecutive
        -- listings rarely change the keys; verifying the current order is
        -- O(n) and skips the O(n log n) sort when it already holds.
        local function already_ordered(items)
            for i = 2, #items do
                if not compare(items[i - 1], items[i]) then return false end
            end
            return true
        end

        local head, directories, files = {}, {}, {}
        for _i, item in ipairs(item_table) do
            if is_special_item(item) then
                head[#head + 1] = item
            elseif item.attr and item.attr.mode == "directory" then
                directories[#directories + 1] = item
            else
                files[#files + 1] = item
            end
        end

        local result = {}
        for _i, item in ipairs(head) do result[#result + 1] = item end
        if mixed then
            local body = {}
            for _i, item in ipairs(directories) do body[#body + 1] = item end
            for _i, item in ipairs(files) do body[#body + 1] = item end
            if not already_ordered(body) then table.sort(body, compare) end
            for _i, item in ipairs(body) do result[#result + 1] = item end
        else
            if not already_ordered(directories) then table.sort(directories, compare) end
            if not already_ordered(files) then table.sort(files, compare) end
            for _i, item in ipairs(directories) do result[#result + 1] = item end
            for _i, item in ipairs(files) do result[#result + 1] = item end
        end
        -- Keep the table identity when the order holds so downstream memos (series grouping) hit.
        for index = 1, #result do
            if result[index] ~= item_table[index] then return result end
        end
        return #result == #item_table and item_table or result
    end

    local original_getListItem = FileChooser.getListItem
    function FileChooser:getListItem(dirpath, filename, fullpath, attributes, collate)
        if self._dummy or self.name ~= "filemanager" then
            return original_getListItem(self, dirpath, filename, fullpath, attributes, collate)
        end
        if attributes.mode == "directory" and collate
                and collate ~= (self.collates and self.collates.access)
                and collate.can_collate_mixed and collate.mandatory_func and not collate.item_func then
            local item = original_getListItem(self, dirpath, filename, fullpath, attributes, collate)
            local mtime = attributes.modification or 0
            local aggregate = folder_aggregate_cache(self).values[fullpath]
            local cached = aggregate and aggregate.mtime == mtime
            local max_access = cached and aggregate.access or attributes.access or 0
            local max_modification = cached and aggregate.modification or mtime
            if not cached then
                local ok, iterator, directory = pcall(lfs.dir, fullpath)
                if ok then
                    for child in iterator, directory do
                        if child ~= "." and child ~= ".." then
                            local child_attr = lfs.attributes(fullpath .. "/" .. child)
                            if child_attr and child_attr.mode == "file" then
                                max_access = math.max(max_access, child_attr.access or 0)
                                max_modification = math.max(max_modification, child_attr.modification or 0)
                            end
                        end
                    end
                end
                cache_folder_aggregate(self, fullpath, mtime, max_access, max_modification)
            end
            local copied = {}
            for key, value in pairs(attributes) do copied[key] = value end
            copied.access, copied.modification = max_access, max_modification
            item.attr = copied
            return item
        end

        return original_getListItem(self, dirpath, filename, fullpath, attributes, collate)
    end

    ctx.apply_history_order = apply_history_order
end
