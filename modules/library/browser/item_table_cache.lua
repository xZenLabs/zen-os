-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Caches file-browser item tables and keeps access sorting tied to read history.
local Features = require("common/core/features")
local State = require("common/core/state")
---@param plugin ZenPlugin
local function apply_browser_item_table_cache(plugin)
    local FileChooser = require("ui/widget/filechooser")
    if FileChooser._zen_item_table_cache_patched then return end
    FileChooser._zen_item_table_cache_patched = true

    local SharedState = require("common/core/shared_state")
    local zen_logger = require("common/core/zen_logger")
    local logger = zen_logger.new("modules/library/browser/item_table_cache")
    local now = zen_logger.now

    local ITEM_TABLE_CACHE_MAX = 32
    local shared_cache = { values = {}, order = {} }

    local function stable_table_key(value)
        if type(value) ~= "table" then return tostring(value) end
        local fields = {}
        for key, field_value in pairs(value) do
            local kind = type(field_value)
            if kind == "string" or kind == "number" or kind == "boolean" or field_value == nil then
                fields[#fields + 1] = tostring(key) .. "=" .. tostring(field_value)
            end
        end
        table.sort(fields)
        return table.concat(fields, "\31")
    end

    -- Books that plugins add to a folder's listing (common/books/book_sources)
    -- change without the folder's timestamp changing.
    local BookSources = require("common/books/book_sources")

    local function status_filter(self)
        local filter = self and self.show_filter or FileChooser.show_filter
        return type(filter) == "table" and filter.status or nil
    end

    local function status_filter_active(self)
        return status_filter(self) ~= nil
    end

    local ctx = {
        plugin = plugin, FileChooser = FileChooser, logger = logger, now = now,
        BookSources = BookSources, status_filter_active = status_filter_active,
    }
    for _i, part in ipairs({ "signatures", "persist", "sorting" }) do
        require("modules/library/browser/item_table_cache/" .. part)(ctx)
    end
    local attr_signature, directory_signature = ctx.attr_signature, ctx.directory_signature
    local calibre_signatures, calibre_unchanged = ctx.calibre_signatures, ctx.calibre_unchanged
    local child_directory_signatures, validate_children = ctx.child_directory_signatures, ctx.validate_children
    local strip_trailing_slashes, apply_history_order = ctx.strip_trailing_slashes, ctx.apply_history_order
    local persist_owner, cancel_persist = ctx.persist_owner, ctx.cancel_persist
    local flush_persisted_cache = ctx.flush_persisted_cache
    local get_persisted, put_persisted = ctx.get_persisted, ctx.put_persisted
    local clear_persisted_cache, drop_persisted_path = ctx.clear_persisted_cache, ctx.drop_persisted_path

    local function folder_sort_override(path)
        local api = State.folder_sort
        if not (api and type(api.get) == "function") then return nil end
        return api.get(path)
    end

    local function folder_sort_key(override)
        if type(override) ~= "table" then return "" end
        return tostring(override.collate or "") .. ":" .. tostring(override.reverse == true)
    end

    local function automatic_series_enabled()
        return Features.not_disabled(plugin, "automatic_series_grouping")
    end

    local function hide_grouped_series_enabled()
        return Features.enabled(plugin, "hide_grouped_series")
    end

    local function dim_finished_enabled()
        local config = plugin and plugin.config and plugin.config.browser_cover_badges
        return type(config) == "table" and config.dim_finished_books == true
    end

    local function up_folder_visibility_key()
        local config = plugin and plugin.config
        local features = type(config) == "table" and config.features
        local folder_config = type(config) == "table" and config.browser_hide_up_folder
        return table.concat({
            tostring(type(features) == "table" and features.browser_hide_up_folder == true),
            tostring(type(folder_config) == "table" and folder_config.hide_up_folder == true),
            tostring(type(folder_config) == "table" and folder_config.lock_home_folder or "zen"),
            tostring(type(features) == "table" and features.zen_mode == true),
        }, ":")
    end

    -- Books that plugins add to a folder's listing (BookSources, above)
    -- change without the folder's timestamp changing.
    local function book_sources_key(path)
        if type(BookSources.listingKey) ~= "function" then return "" end
        local ok, key = pcall(BookSources.listingKey, path)
        return ok and tostring(key) or ""
    end

    -- A status change rewrites only the book's sidecar, which leaves folder
    -- timestamps alone, so filtered listings are keyed on ZenOS's status
    -- revision (bumped by every status change ZenOS makes).
    local function status_filter_key(self)
        local filter = status_filter(self)
        if filter == nil then return "nil" end
        local BookStatus = package.loaded["common/books/book_status"]
        local revision = type(BookStatus) == "table" and type(BookStatus.revision) == "function"
            and BookStatus.revision()
        return stable_table_key(filter) .. "@" .. tostring(revision or 0)
    end

    local function stable_key(self, path, override)
        local flat_config = plugin and plugin.config and plugin.config.browser_flat_view
        local metadata = plugin and plugin.config and plugin.config.metadata
        local show_hidden = self.show_hidden
        if show_hidden == nil then show_hidden = FileChooser.show_hidden end
        local show_flat_view = self.show_flat_view
        if show_flat_view == nil then show_flat_view = FileChooser.show_flat_view end
        local show_unsupported = self.show_unsupported
        if show_unsupported == nil then show_unsupported = FileChooser.show_unsupported end
        return table.concat({
            tostring(path),
            tostring(G_reader_settings:readSetting("collate", "strcoll")),
            tostring(metadata and metadata.author_surname_first == true),
            tostring(G_reader_settings:isTrue("collate_mixed")),
            tostring(G_reader_settings:isTrue("reverse_collate")),
            tostring(show_hidden), status_filter_key(self), folder_sort_key(override),
            tostring(automatic_series_enabled()), tostring(hide_grouped_series_enabled()),
            tostring(dim_finished_enabled()),
            up_folder_visibility_key(), tostring(show_flat_view),
            tostring(flat_config and flat_config.enabled == true),
            tostring(show_unsupported),
            tostring(G_reader_settings:readSetting("show_file_in_bold")),
            tostring(G_reader_settings:readSetting("show_parent_folder")),
            tostring(G_reader_settings:isTrue("lock_home_folder")),
            tostring(G_reader_settings:readSetting("home_dir")),
            tostring(self.show_current_dir_for_hold == true),
            book_sources_key(path),
        }, "\31")
    end

    local function get_cached(path, key)
        local value = shared_cache.values[path]
        return value and value.key == key and validate_children(value, path) and value or nil
    end

    local function put_cached(path, value)
        if not value.child_directory_signatures then
            value.child_directory_signatures = child_directory_signatures(value.table)
        end
        value.last_children_ok = true
        value.last_children_check = now()
        if not shared_cache.values[path] then shared_cache.order[#shared_cache.order + 1] = path end
        shared_cache.values[path] = value
        while #shared_cache.order > ITEM_TABLE_CACHE_MAX do
            shared_cache.values[table.remove(shared_cache.order, 1)] = nil
        end
    end

    function FileChooser:_zen_clear_item_table_cache()
        shared_cache = { values = {}, order = {} }
        self._zen_prepared_item_table = nil
        clear_persisted_cache()
        self._zen_folder_aggregate_cache = nil
        local FolderCover = package.loaded["modules/library/cover_art/folder_cover"]
        if FolderCover and type(FolderCover.clear) == "function" then
            FolderCover.clear()
        end
    end

    function FileChooser:_zen_invalidate_item_table_path(path)
        if type(path) ~= "string" or path == "" then return false end
        if self._zen_prepared_item_table
                and self._zen_prepared_item_table.path == path then
            self._zen_prepared_item_table = nil
        end
        local dropped = shared_cache.values[path] ~= nil
        shared_cache.values[path] = nil
        for index = #shared_cache.order, 1, -1 do
            if shared_cache.order[index] == path then table.remove(shared_cache.order, index) end
        end
        self._zen_folder_aggregate_cache = nil
        local FolderCover = package.loaded["modules/library/cover_art/folder_cover"]
        if FolderCover and type(FolderCover.clear) == "function" then
            FolderCover.clear(path)
        end
        return drop_persisted_path(path) or dropped
    end

    -- True when the cached listing for path recorded a Calibre book list that
    -- has changed since its scan. One or two stats; none without Calibre.
    function FileChooser:_zen_item_table_calibre_changed(path)
        local value = type(path) == "string" and shared_cache.values[path]
        return value and not calibre_unchanged(value) or false
    end

    function FileChooser:_zen_prepare_item_table(path, items)
        if self._dummy or self.name ~= "filemanager"
                or type(path) ~= "string" or type(items) ~= "table" then
            return false
        end
        local cached = shared_cache.values[path]
        if not cached or cached.table ~= items then return false end
        self._zen_prepared_item_table = {
            path = path,
            key = cached.key,
            table = items,
            last_read_file = State.last_read_file,
        }
        return true
    end

    function FileChooser:_zen_discard_prepared_item_table(path)
        local prepared = self._zen_prepared_item_table
        if not prepared or (path and prepared.path ~= path) then return false end
        self._zen_prepared_item_table = nil
        return true
    end

    function FileChooser:_zen_flush_item_table_cache_persist()
        flush_persisted_cache()
    end

    for _i, event in ipairs({ "onFlushSettings", "onSaveSettings" }) do
        local original = FileChooser[event]
        FileChooser[event] = function(self, ...)
            flush_persisted_cache()
            if original then return original(self, ...) end
        end
    end

    function FileChooser:_zen_cancel_item_table_cache_persist()
        cancel_persist()
        if FileChooser._zen_item_table_cache_persist_owner == persist_owner then
            FileChooser._zen_item_table_cache_persist_owner = nil
        end
    end

    local original_genItemTableFromPath = FileChooser.genItemTableFromPath
    function FileChooser:genItemTableFromPath(path)
        if self._dummy or self.name ~= "filemanager" then
            return original_genItemTableFromPath(self, path)
        end

        local deferred = State.defer_filemanager_listing
        if type(deferred) == "table" and deferred.path == path then
            logger.measure("File list generated", 0,
                "cache=deferred", "path=", tostring(path), "items=", 0)
            self._zen_last_item_table_cache_result = {
                cache = "deferred", elapsed_ms = 0, items = 0,
            }
            return {}, true
        end

        local started_at = now()
        local override = folder_sort_override(path)
        local collate_mode = type(override) == "table" and override.collate
            or G_reader_settings:readSetting("collate", "strcoll")
        local collate = (self.collates and self.collates[collate_mode]) or self:getCollate()
        local reverse = type(override) == "table"
            and override.reverse or G_reader_settings:isTrue("reverse_collate")
        local stable = stable_key(self, path, override)
        -- What the shown listing was built with, to tell when a book
        -- source's change leaves it out of date (see BookSources.onChanged
        -- below). Only a listing refreshPath shows counts: Home's queries
        -- and warming build ones nobody sees yet.
        if self._zen_building_shown_listing then
            self._zen_building_shown_listing = nil
            self._zen_listing_stable_keys = self._zen_listing_stable_keys or {}
            self._zen_listing_stable_keys[path] = stable
        end
        local key = stable .. "|" .. directory_signature(path)
        local prepared = self._zen_prepared_item_table
        if prepared then
            self._zen_prepared_item_table = nil
            if prepared.path == path and prepared.key == key
                    and prepared.last_read_file
                        == State.last_read_file then
                logger.measure("File list generated", (now() - started_at) * 1000,
                    "cache=prepared", "path=", tostring(path),
                    "items=", #prepared.table)
                self._zen_last_item_table_cache_result = {
                    cache = "prepared", elapsed_ms = (now() - started_at) * 1000,
                    items = #prepared.table,
                }
                return prepared.table, true
            end
        end
        local cached = get_cached(path, key)
        if cached then
            if collate_mode == "access" then
                cached.table = apply_history_order(self, cached.table, collate, reverse)
            end
            logger.measure("File list generated", (now() - started_at) * 1000,
                "cache=hit", "path=", tostring(path), "items=", #cached.table)
            self._zen_last_item_table_cache_result = {
                cache = "memory_hit", elapsed_ms = (now() - started_at) * 1000,
                items = #cached.table,
            }
            return cached.table, true
        end


        local disk_state
        cached, disk_state = get_persisted(self, path, key)
        if cached then
            if collate_mode == "access" then
                cached.table = apply_history_order(self, cached.table, collate, reverse)
            end
            put_cached(path, cached)
            logger.measure("File list generated", (now() - started_at) * 1000,
                "cache=disk_hit", "path=", tostring(path), "items=", #cached.table,
                "signature_mode=", tostring(cached.tree_signature_mode))
            self._zen_last_item_table_cache_result = {
                cache = "disk_hit", elapsed_ms = (now() - started_at) * 1000,
                items = #cached.table,
                signature_mode = cached.tree_signature_mode,
            }
            return cached.table, true
        end

        local stale = shared_cache.values[path]
        local last_read_file = State.last_read_file
        if collate_mode == "access" and last_read_file
                and stale and stale.stable_key == stable
                and validate_children(stale) then
            local Home = SharedState.get(plugin, "home")
            if Home and type(Home.invalidateBookCache) == "function" then
                pcall(Home.invalidateBookCache, last_read_file, true)
            end
            State.last_read_file = nil
            stale.table = apply_history_order(self, stale.table, collate, reverse)
            stale.key = key
            -- Not persisted: this runs on every reader return; disk hits re-apply history order.
            put_cached(path, stale)
            self._zen_last_item_table_cache_result = {
                cache = "history_reorder", elapsed_ms = (now() - started_at) * 1000,
                items = #stale.table,
            }
            return stale.table, true
        end

        self._zen_flat_view_directories = nil
        -- Read before the scan so a book list saved during it is noticed.
        local calibre = calibre_signatures(path)
        local scanned_at = os.time()
        local result, readable = original_genItemTableFromPath(self, path)
        -- KOReader >= 2026.10 reports unreadable dirs; never cache those
        if readable == false then
            self._zen_flat_view_directories = nil
            return result, false
        end
        if collate_mode == "access" then
            result = apply_history_order(self, result, collate, reverse)
        end
        local value = {
            key = key, stable_key = stable, table = result,
            scanned_at = scanned_at, scanned_until = os.time(),
            calibre_signatures = calibre,
        }
        local directories = self._zen_flat_view_directories
        self._zen_flat_view_directories = nil
        if directories and directories[path] then
            value.recursive = true
            value.child_directory_signatures = {}
            for dir, attributes in pairs(directories) do
                value.child_directory_signatures[dir] = attr_signature(attributes)
            end
        end
        put_cached(path, value)
        local persisted = put_persisted(self, path, value)
        logger.measure("File list generated", (now() - started_at) * 1000,
            "cache=miss", "prior=", disk_state, "path=", tostring(path),
            "items=", #result, "snapshot=", persisted and "queued" or "skipped")
        self._zen_last_item_table_cache_result = {
            cache = "miss", elapsed_ms = (now() - started_at) * 1000,
            items = #result,
        }
        return result, true
    end

    -- KOReader shows every listing through refreshPath (changeToPath calls
    -- it): the first listing it builds is the one shown.
    local original_refreshPath = FileChooser.refreshPath
    function FileChooser:refreshPath(...)
        self._zen_building_shown_listing = true
        if original_refreshPath then original_refreshPath(self, ...) end
        self._zen_building_shown_listing = nil
    end

    function FileChooser:_zen_warm_item_table(path)
        if self._dummy or self.name ~= "filemanager"
                or type(path) ~= "string" or path == "" then return nil end
        local deferred = State.defer_filemanager_listing
        if type(deferred) == "table" and deferred.path == path then
            return nil, { cache = "deferred", elapsed_ms = 0, items = 0 }
        end
        local started_at = now()
        local ok, result = pcall(self.genItemTableFromPath, self, path)
        local detail = self._zen_last_item_table_cache_result or {}
        detail.elapsed_ms = (now() - started_at) * 1000
        if not ok then
            detail.cache = "error"
            detail.error = tostring(result)
            logger.warn("Library snapshot warm failed", "path=", path, tostring(result))
            return nil, detail
        end
        detail.items = type(result) == "table" and #result or 0
        logger.measure("Library snapshot warmed", detail.elapsed_ms,
            "cache=", tostring(detail.cache), "path=", path, "items=", detail.items,
            "signature_mode=", tostring(detail.signature_mode or "none"))
        return result, detail
    end

    -- Book source changes (BookSources.onChanged).

    -- The folder a path is in ("/" for one at the root), or nil (a source's
    -- own path, such as "cloud:123").
    local function parent_dir(path)
        local parent = type(path) == "string" and path:match("^(.*)/[^/]*$")
        if parent == "" then return "/" end
        return parent or nil
    end

    -- True when folder is dir or a folder above it (whose listing counts its
    -- books, or shows them in flat view).
    local function at_or_above(folder, dir)
        if folder == dir then return true end
        if folder == "/" then return dir:sub(1, 1) == "/" end
        return dir:sub(1, #folder + 1) == folder .. "/"
    end

    -- Redraw the browser on the next tick (once per tick) when its listing is out of date: it shows a changed book's
    -- folder or one above, its key changed, or (status/history change) it lists source books or sorts by last read.
    if type(BookSources.onChanged) == "function" then
        local pending_refresh -- { dirs = { ... }, status = bool }, until the next tick
        BookSources.onChanged(function(changed_paths, kind)
            -- An entry's time may have changed in place, which the memo's
            -- snapshot check can't see. Dropped even with no browser open,
            -- or one opened later would sort by the old times.
            if kind ~= "books" then ctx.history_index_memo = nil end
            local FileManager = package.loaded["apps/filemanager/filemanager"]
            local chooser = type(FileManager) == "table" and FileManager.instance
                and FileManager.instance.file_chooser
            if not (chooser and chooser.name == "filemanager") then return end
            -- A listing prepared for the next refresh has the old order or
            -- statuses, and its key doesn't show it.
            if kind ~= "books" then chooser:_zen_discard_prepared_item_table() end
            local first = pending_refresh == nil
            pending_refresh = pending_refresh or { dirs = {}, status = false }
            -- The latest report's browser is the one refreshed (a new one
            -- may have opened since the first report this tick).
            pending_refresh.chooser = chooser
            for _i, path in ipairs(changed_paths or {}) do
                pending_refresh.dirs[#pending_refresh.dirs + 1] = parent_dir(path)
            end
            if kind ~= "books" then pending_refresh.status = true end
            if not first then return end
            local UIManager = require("ui/uimanager")
            UIManager:nextTick(function()
                local report = pending_refresh
                pending_refresh = nil
                chooser = report.chooser
                local current = FileManager.instance and FileManager.instance.file_chooser
                if current ~= chooser or type(chooser.path) ~= "string" then return end
                local shown = strip_trailing_slashes(chooser.path)
                local function out_of_date()
                    for _i, dir in ipairs(report.dirs) do
                        if at_or_above(shown, dir) then return true end
                    end
                    local built = chooser._zen_listing_stable_keys
                        and chooser._zen_listing_stable_keys[chooser.path]
                    if built and built ~= stable_key(chooser, chooser.path,
                            folder_sort_override(chooser.path)) then
                        return true
                    end
                    if not report.status then return false end
                    local override = folder_sort_override(chooser.path)
                    local collate = type(override) == "table" and override.collate
                        or G_reader_settings:readSetting("collate", "strcoll")
                    return book_sources_key(chooser.path) ~= "" or collate == "access"
                end
                if out_of_date() then
                    -- A book changed in place leaves folder timestamps (and
                    -- so the cache key) alone: rebuild from the filesystem.
                    local invalidated = false
                    for _i, dir in ipairs(report.dirs) do
                        if at_or_above(shown, dir) then
                            chooser:_zen_invalidate_item_table_path(dir)
                            invalidated = true
                        end
                    end
                    if invalidated then
                        chooser:_zen_invalidate_item_table_path(chooser.path)
                    end
                    chooser:refreshPath()
                end
            end)
        end)
    end

    local function patch_coverbrowser(coverbrowser)
        if not coverbrowser or coverbrowser._zen_item_table_cache_invalidation then return end
        -- Stock CoverBrowser exposes onInvalidateMetadataCache(file); onBookInfoUpdated is legacy.
        local method = type(coverbrowser.onBookInfoUpdated) == "function" and "onBookInfoUpdated"
            or type(coverbrowser.onInvalidateMetadataCache) == "function" and "onInvalidateMetadataCache"
        if not method then return end
        coverbrowser._zen_item_table_cache_invalidation = true
        local original = coverbrowser[method]
        coverbrowser[method] = function(self, file, ...)
            local result = original(self, file, ...)
            local ok, FileManager = pcall(require, "apps/filemanager/filemanager")
            local chooser = ok and FileManager.instance and FileManager.instance.file_chooser
            if G_reader_settings:readSetting("collate", "strcoll") ~= "access"
                    or status_filter_active(chooser or FileChooser) then
                local dir = type(file) == "string" and file:match("^(.*)/[^/]+$")
                if dir and dir ~= "" then
                    FileChooser._zen_invalidate_item_table_path(chooser or FileChooser, dir)
                else
                    FileChooser._zen_clear_item_table_cache(chooser or FileChooser)
                end
            else
                local FolderCover = package.loaded["modules/library/cover_art/folder_cover"]
                if FolderCover and type(FolderCover.clear) == "function" then FolderCover.clear() end
            end
            return result
        end
    end

    local ok_userpatch, userpatch = pcall(require, "userpatch")
    if ok_userpatch and userpatch and type(userpatch.registerPatchPluginFunc) == "function" then
        userpatch.registerPatchPluginFunc("coverbrowser", patch_coverbrowser)
    else
        local ok_coverbrowser, coverbrowser = pcall(require, "coverbrowser")
        if ok_coverbrowser then patch_coverbrowser(coverbrowser) end
    end
end

return { apply = apply_browser_item_table_cache }
