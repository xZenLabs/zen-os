local BookStatus = require("common/books/book_status")
local BookSources = require("common/books/book_sources")
local BookWalker = require("common/books/book_walker")
local ConfigManager = require("config/manager")
local Cache = require("common/data/docprops_cache")
local DocSettings = require("docsettings")
local DocumentRegistry = require("document/documentregistry")
local FileChooser = require("ui/widget/filechooser")
local ReadCollection = require("readcollection")
local UIManager = require("ui/uimanager")
local lfs = require("libs/libkoreader-lfs")
local paths = require("common/core/paths")
local title_sort = require("common/books/title_sort")
local key_cache = require("common/data/sort_key_cache")
local util = require("util")
local zen_logger = require("common/core/zen_logger")

local logger = zen_logger.new("tbr_index")
local now = zen_logger.now
---@class ZenTbrIndex
local M = {}

local DEFAULT_COLLECTION_NAME = "To Be Read"
local COLLECTION_MARKER = "zenos_tbr"
local CUSTOM_ORDER_SETTING = "zenos_tbr_order"
local MANUAL_COLLATE = "manual"
local STATUS_TABLE = "zen_doc_status_cache"
local SCAN_MAX_DIRS = 20000 -- bounds scans of oversized homes (e.g. desktop $HOME)
local SCAN_SLICE_S = 0.015
local SCAN_YIELD_S = 0.01

local status_rows
local inventory
local result_cache = {}
local status_buckets
local status_bucket_mode
local revision = 0
local audit
local reconciled_scope
local collection_signature
local collection_members
local explicit_cache
local explicit_checked_at
local resolved_collection_name
local count_result_key
local count_result
local count_result_revision

local function load_status_rows()
    if status_rows then return status_rows end
    status_rows = Cache.withDB(function(connection)
        local rows = {}
        local stmt = connection:prepare(([[
            SELECT path, signature, status, percent_finished, effective_status
            FROM %s
        ]]):format(STATUS_TABLE))
        if not stmt then return rows end
        while true do
            local row = stmt:step()
            if not row then break end
            rows[row[1]] = {
                signature = row[2],
                status = row[3] ~= "" and row[3] or nil,
                percent_finished = tonumber(row[4]) and tonumber(row[4]) >= 0
                    and tonumber(row[4]) or nil,
                effective_status = row[5],
            }
        end
        stmt:close()
        return rows
    end)
    return status_rows
end

local function get_status_row(path)
    return load_status_rows()[path]
end

local function write_status_row(path, signature, status, percent_finished, effective_status)
    local written = Cache.withDB(function(connection)
        local stmt = connection:prepare(([[
            INSERT OR REPLACE INTO %s
                (path, signature, home_root, status, percent_finished,
                 effective_status, updated_at)
            VALUES (?, ?, ?, ?, ?, ?, ?)
        ]]):format(STATUS_TABLE))
        if not stmt then return false end
        stmt:bind(
            path,
            signature,
            paths.getHomeDir() or "",
            status or "",
            tonumber(percent_finished) or -1,
            effective_status or "unknown",
            os.time()
        ):step()
        stmt:close()
        return true
    end)
    if not written then return false end
    if status_rows then
        status_rows[path] = {
            signature = signature,
            status = status,
            percent_finished = percent_finished,
            effective_status = effective_status,
        }
    end
    return true
end

local function delete_status_row(path)
    local deleted = Cache.withDB(function(connection)
        local stmt = connection:prepare("DELETE FROM " .. STATUS_TABLE .. " WHERE path = ?")
        if not stmt then return false end
        stmt:bind(path):step()
        stmt:close()
        return true
    end)
    if deleted and status_rows then status_rows[path] = nil end
end

local function status_transaction(callback)
    return Cache.withDB(function(connection)
        connection:exec("BEGIN")
        local ok_callback, result = pcall(callback)
        if not ok_callback then
            status_rows = nil
            local rolled_back, rollback_err = pcall(connection.exec, connection, "ROLLBACK")
            if not rolled_back then
                logger.warn("Status cache rollback failed:", rollback_err)
            end
            error(result, 0)
        end
        local committed, commit_err = pcall(connection.exec, connection, "COMMIT")
        if not committed then
            status_rows = nil
            error(commit_err, 0)
        end
        return result
    end)
end

local function clear_results(bump_revision)
    result_cache = {}
    explicit_cache = nil
    count_result_key, count_result, count_result_revision = nil, nil, nil
    status_buckets = nil
    status_bucket_mode = nil
    if bump_revision then revision = revision + 1 end
end

local function configured_scope()
    local candidates = {}
    local function add_root(root)
        if type(root) ~= "string" or root == "" then return end
        root = paths.normPath(root:gsub("/*$", ""))
        if root ~= "" then candidates[#candidates + 1] = root end
    end
    add_root(paths.getHomeDir())
    local config = ConfigManager.get() or {}
    for _i, root in ipairs(type(config.additional_home_dirs) == "table"
            and config.additional_home_dirs or {}) do
        add_root(root)
    end
    table.sort(candidates, function(a, b)
        if #a ~= #b then return #a < #b end
        return a < b
    end)
    local roots = {}
    for _i, candidate in ipairs(candidates) do
        local nested = false
        for _j, root in ipairs(roots) do
            if candidate == root or candidate:sub(1, #root + 1) == root .. "/" then
                nested = true
                break
            end
        end
        if not nested then roots[#roots + 1] = candidate end
    end
    return {
        roots = roots,
        key = table.concat(roots, "\31"),
    }
end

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
    if not force and audit and audit.scan and audit.scan.scope.key == scope.key then
        return inventory and inventory.list or {}, scope, false
    end
    if not force and not dirs_changed(inventory, scope) then
        reconciled_scope = scope.key
        return inventory.list, scope, inventory.complete == true
    end

    local started_at = now()
    local books, dirs, complete = scan_scope(scope)
    if not complete and inventory and inventory.scope_key == scope.key then
        logger.warn("TBR path refresh kept the previous inventory")
        reconciled_scope = scope.key
        return inventory.list, scope, false
    end
    local changed = not inventory or inventory.scope_key ~= scope.key
        or not same_books(inventory.list, books)
    inventory = {
        scope_key = scope.key,
        list = books,
        dirs = dirs,
        complete = complete,
    }
    reconciled_scope = scope.key
    -- A directory-only change may be a new or changed sidecar.
    clear_results(changed)
    logger.measure("TBR paths refreshed", (now() - started_at) * 1000,
        "books=", #books, "changed=", changed)
    return books, scope, complete
end

local function marked_collection_name()
    if type(ReadCollection.coll) ~= "table"
            or type(ReadCollection.coll_settings) ~= "table" then
        return nil
    end
    if resolved_collection_name then
        local settings = ReadCollection.coll_settings[resolved_collection_name]
        if type(ReadCollection.coll[resolved_collection_name]) == "table"
                and type(settings) == "table" and settings[COLLECTION_MARKER] == true then
            return resolved_collection_name
        end
        resolved_collection_name = nil
    end
    for name, settings in pairs(ReadCollection.coll_settings) do
        if type(settings) == "table" and settings[COLLECTION_MARKER] == true
                and type(ReadCollection.coll[name]) == "table" then
            resolved_collection_name = name
            return name
        end
    end
end

local function collection_name()
    return marked_collection_name() or DEFAULT_COLLECTION_NAME
end

local function ensure_collection()
    if type(ReadCollection.coll) ~= "table"
            or type(ReadCollection.coll_settings) ~= "table" then
        return false
    end
    if marked_collection_name() then return true end
    local created = false
    if not ReadCollection.coll[DEFAULT_COLLECTION_NAME] then
        ReadCollection:addCollection(DEFAULT_COLLECTION_NAME)
        created = true
    end
    local settings = ReadCollection.coll_settings[DEFAULT_COLLECTION_NAME]
    if type(settings) ~= "table" then return false end
    settings[COLLECTION_MARKER] = true
    resolved_collection_name = DEFAULT_COLLECTION_NAME
    ReadCollection:write({ [DEFAULT_COLLECTION_NAME] = true })
    collection_signature = nil
    clear_results(created)
    return true
end

local function explicit_paths()
    ensure_collection()
    local coll = ReadCollection.coll and ReadCollection.coll[collection_name()] or {}
    local members = {}
    local changed = collection_members == nil
    for filepath, entry in pairs(coll) do
        local path = type(entry) == "table" and entry.file or filepath
        members[filepath] = path
        if not collection_members or collection_members[filepath] ~= path then
            changed = true
        end
    end
    if not changed then
        for filepath in pairs(collection_members) do
            if members[filepath] == nil then changed = true; break end
        end
    end
    -- ponytail: Recheck external file removals after five seconds without a change notice.
    if not changed and explicit_cache and now() - explicit_checked_at < 5 then
        return explicit_cache
    end

    local files = {}
    for _filepath, path in pairs(members) do
        local is_file = type(path) == "string" and paths.isInHomeDir(path)
            and lfs.attributes(path, "mode") == "file"
        -- Books from a book source (Kindle, a plugin's catalog) have no file.
        if is_file or type(path) == "string" and BookSources.owns(path) then
            files[#files + 1] = path
        end
    end
    table.sort(files)
    local signature = table.concat(files, "\31")
    if collection_signature ~= nil and collection_signature ~= signature then
        clear_results(true)
    end
    collection_signature = signature
    collection_members = members
    explicit_cache = files
    explicit_checked_at = now()
    return files
end

local function custom_order()
    local settings = ReadCollection.coll_settings
        and ReadCollection.coll_settings[collection_name()]
    local order = settings and settings[CUSTOM_ORDER_SETTING]
    return type(order) == "table" and order or {}
end

local function remaining_collection_entries(coll, seen)
    local entries = {}
    for path, entry in pairs(coll or {}) do
        if seen[path] == nil then entries[#entries + 1] = entry end
    end
    table.sort(entries, function(a, b)
        local a_order = tonumber(a.order) or math.huge
        local b_order = tonumber(b.order) or math.huge
        if a_order == b_order then return (a.file or "") < (b.file or "") end
        return a_order < b_order
    end)
    return entries
end

local function apply_collection_order(coll_name, paths_order)
    local coll = ReadCollection.coll[coll_name]
    local explicit = {}
    local seen = {}
    for _i, path in ipairs(paths_order) do
        local entry = coll[path]
        if entry and not seen[path] then
            explicit[#explicit + 1] = entry
            seen[path] = true
        end
    end
    for _i, entry in ipairs(remaining_collection_entries(coll, seen)) do
        explicit[#explicit + 1] = entry
    end
    ReadCollection:updateCollectionOrder(coll_name, explicit)
end

---@param plugin? ZenPlugin
function M.refreshViews(plugin)
    if type(plugin) ~= "table" then return end
    local SharedState = require("common/core/shared_state")
    local home = SharedState.get(plugin, "home")
    if home and type(home.invalidateTBRCache) == "function" then
        home.invalidateTBRCache()
    end
    local group_view = SharedState.get(plugin, "group_view")
    if group_view and type(group_view.refreshTBRView) == "function" then
        group_view.refreshTBRView()
    end
    local collections = SharedState.get(plugin, "collections")
    if collections and type(collections.refreshTBRCollection) == "function" then
        collections.refreshTBRCollection()
    end
end

local function sidecar_signature(path, attr)
    if type(DocSettings.findSidecarFile) ~= "function" then return nil end
    local ok_sidecar, sidecar = pcall(DocSettings.findSidecarFile, DocSettings, path)
    if not ok_sidecar or not sidecar then return nil end
    local sidecar_attr = lfs.attributes(sidecar)
    if not sidecar_attr or sidecar_attr.mode ~= "file" then return nil end
    return table.concat({
        tostring(attr and attr.size or 0),
        tostring(attr and attr.modification or 0),
        sidecar,
        tostring(sidecar_attr.size or 0),
        tostring(sidecar_attr.modification or 0),
        tostring(BookStatus.fileUpdatesAsNewEnabled()),
    }, "\31")
end

local function read_status(path, doc_settings)
    local doc = doc_settings
    if not doc then
        local ok_doc, opened = pcall(DocSettings.open, DocSettings, path)
        if not ok_doc or not opened then return nil end
        doc = opened
    end
    local summary = doc:readSetting("summary") or {}
    local status = summary.status
    status = BookStatus.migrateLegacyMarker(path, status, doc)
    local percent_finished = doc:readSetting("percent_finished")
    return {
        status = status,
        percent_finished = percent_finished,
        effective_status = BookStatus.getComputedStatus(
            path, status, percent_finished, doc),
    }
end

-- Book sources (common/books/book_sources) can give the status of books without
-- a sidecar here, e.g. a cloud book read on another device. Read-only:
-- never stored in the status table, and a sidecar wins.
local source_status_revision

local function source_revision()
    local fn = BookSources.statusRevision or BookSources.revision
    if type(fn) ~= "function" then return 0 end
    local ok, value = pcall(fn)
    return ok and value or 0
end

-- Drops cached results once a source reports that statuses changed.
local function sync_source_statuses()
    local current = source_revision()
    if source_status_revision ~= nil and source_status_revision ~= current then
        clear_results(true)
    end
    source_status_revision = current
end

local function source_status(path)
    if type(BookSources.status) ~= "function" then return nil end
    local ok, known = pcall(BookSources.status, path)
    if not (ok and type(known) == "table") then return nil end
    return {
        status = known.status,
        percent_finished = known.percent_finished,
        effective_status = BookStatus.getEffectiveStatus(
            known.status, known.percent_finished),
    }
end

local function has_sidecar(path)
    if type(DocSettings.findSidecarFile) ~= "function" then return false end
    local ok, sidecar = pcall(DocSettings.findSidecarFile, DocSettings, path)
    return ok and sidecar ~= nil and sidecar ~= false
end

local function status_for(path, attr, doc_settings)
    if doc_settings then
        local cached = get_status_row(path)
        local status = read_status(path, doc_settings)
        if not status then return cached or { effective_status = "unknown" } end
        if not cached or cached.status ~= status.status
                or cached.percent_finished ~= status.percent_finished
                or cached.effective_status ~= status.effective_status then
            local signature = cached and cached.signature or table.concat({
                tostring(attr and attr.size or 0),
                tostring(attr and attr.modification or 0),
                "open-doc",
            }, "\31")
            write_status_row(path, signature, status.status, status.percent_finished,
                status.effective_status)
        end
        return status
    end
    local signature = sidecar_signature(path, attr)
    if not signature then
        return source_status(path) or { effective_status = "new" }
    end
    local cached = get_status_row(path)
    if cached and cached.signature == signature then return cached end
    local status = read_status(path)
    if not status then return cached or { effective_status = "unknown" } end
    write_status_row(path, signature, status.status, status.percent_finished,
        status.effective_status)
    return status
end

local function migration_needed()
    local config = ConfigManager.get()
    return not (config and config._meta and config._meta.tbr_collection_migrated == true)
end

local function migrate_legacy_tbr()
    if not migration_needed() then return end
    local inventory_result = { ensure_inventory() }
    local books = inventory_result[1]
    local complete = inventory_result[3]
    if not complete then return end
    if not ensure_collection() then return end
    local coll_name = collection_name()

    local migrated = 0
    local collection_changed = false
    local filemanagerutil = require("apps/filemanager/filemanagerutil")
    local BookList = require("ui/widget/booklist")
    status_transaction(function()
        for _i, book in ipairs(books) do
            local signature = sidecar_signature(book.path, book.attr)
            if signature then
                local cached = get_status_row(book.path)
                if not cached or cached.signature ~= signature or cached.status == "abandoned" then
                    local ok_doc, doc = pcall(DocSettings.open, DocSettings, book.path)
                    if ok_doc and doc then
                        local summary = doc:readSetting("summary") or {}
                        local status = BookStatus.migrateLegacyMarker(
                            book.path, summary.status, doc)
                        if status == "abandoned" then
                            if not ReadCollection:isFileInCollection(book.path, coll_name) then
                                ReadCollection:addItem(book.path, coll_name, book.attr)
                                collection_changed = true
                            end
                            summary.status = nil
                            filemanagerutil.saveSummary(doc, summary)
                            BookList.setBookInfoCacheProperty(book.path, "status", nil)
                            delete_status_row(book.path)
                            migrated = migrated + 1
                        else
                            local percent_finished = doc:readSetting("percent_finished")
                            write_status_row(book.path, signature, status, percent_finished,
                                BookStatus.getComputedStatus(
                                    book.path, status, percent_finished, doc))
                        end
                    end
                end
            end
        end
    end)
    if collection_changed then ReadCollection:write({ [coll_name] = true }) end

    local config = ConfigManager.get()
    if type(config) == "table" then
        config._meta = type(config._meta) == "table" and config._meta or {}
        config._meta.tbr_collection_migrated = true
        ConfigManager.save(config)
    end
    collection_signature = nil
    clear_results(migrated > 0)
    logger.info("legacy TBR statuses migrated", migrated)
end

local function sync_sources(include_new)
    ensure_collection()
    if migration_needed() then migrate_legacy_tbr() end
    local books, scope
    if include_new then
        books, scope = ensure_inventory()
    else
        scope = configured_scope()
        reconciled_scope = scope.key
    end
    local explicit = explicit_paths()
    return books or {}, explicit, scope
end

local function filename_title(path)
    return (path:match("([^/]+)$") or path):gsub("%.[^%.]+$", "")
end

local function metadata_title(path, info)
    local title = info and info.title
    return type(title) == "string" and title ~= "" and title or filename_title(path)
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

local function result_key(options, scope_key)
    return table.concat({
        "tbr",
        scope_key or "",
        options.include_new == true and "new" or "explicit",
        tostring(options.collate or "title"),
        options.reverse == true and "reverse" or "forward",
        tostring(options.exclude_path or ""),
    }, "\30")
end

local function get_status_buckets(books, mode)
    if status_buckets and status_bucket_mode == mode then return status_buckets end
    local buckets = status_transaction(function()
        local buckets, listed = {}, {}
        local function add(path, effective_status)
            local display = BookStatus.getDisplayStatus(path, effective_status)
            buckets[display] = buckets[display] or {}
            buckets[display][#buckets[display] + 1] = path
        end
        for _i, book in ipairs(books) do
            listed[book.path] = true
            add(book.path, status_for(book.path, book.attr).effective_status)
        end
        -- A book source's books outside the scanned folders (a catalog book
        -- not on the device), when their source knows their status.
        local ok_books, source_books = pcall(BookSources.books)
        for _i, book in ipairs(ok_books and type(source_books) == "table" and source_books or {}) do
            local path = book.file
            if not listed[path] then
                listed[path] = true
                local status = source_status(path)
                if status and not has_sidecar(path) then
                    add(path, status.effective_status)
                end
            end
        end
        return buckets
    end)
    status_buckets = buckets
    status_bucket_mode = mode
    return buckets
end

local function build_status_result(statuses, options)
    options = type(options) == "table" and options or {}
    local keys = {}
    for status, enabled in pairs(type(statuses) == "table" and statuses or {}) do
        if enabled == true and type(status) == "string" then
            keys[#keys + 1] = status
        end
    end
    if #keys == 0 then return {} end
    table.sort(keys)

    local books, scope = ensure_inventory()
    sync_source_statuses()
    explicit_paths()
    local status_mode = BookStatus.includeNewInTBREnabled()
        and "new-is-tbr" or "new-is-unread"
    local key = table.concat({
        "status", scope.key, table.concat(keys, "\31"),
        status_mode,
        tostring(options.collate or "title"),
        options.reverse == true and "reverse" or "forward",
        tostring(options.exclude_path or ""),
    }, "\30")
    if result_cache[key] then return result_cache[key] end

    local files = {}
    local buckets = get_status_buckets(books, status_mode)
    for _i, status in ipairs(keys) do
        for _j, path in ipairs(buckets[status] or {}) do
            if path ~= options.exclude_path then files[#files + 1] = path end
        end
    end
    files = sort_paths(files, options.collate, options.reverse == true)
    result_cache[key] = files
    return files
end

local function build_result(options)
    options = type(options) == "table" and options or {}
    local books, explicit, scope = sync_sources(options.include_new == true)
    sync_source_statuses()
    local key = result_key(options, scope.key)
    if result_cache[key] then return result_cache[key] end

    local included = {}
    local files = {}
    for _i, path in ipairs(explicit) do
        if path ~= options.exclude_path then
            included[path] = true
            files[#files + 1] = path
        end
    end
    if options.include_new == true then
        local new_files = status_transaction(function()
            local new_files = {}
            for _i, book in ipairs(books) do
                if not included[book.path] and book.path ~= options.exclude_path then
                    local status = status_for(book.path, book.attr)
                    if status.effective_status == "new" then
                        new_files[#new_files + 1] = book.path
                    end
                end
            end
            return new_files
        end)
        for _i, path in ipairs(new_files) do files[#files + 1] = path end
    end
    files = sort_paths(files, options.collate, options.reverse == true)
    result_cache[key] = files
    return files
end

---@return boolean
function M.ensureCollection()
    return ensure_collection()
end

---@return string
function M.collectionName()
    ensure_collection()
    return collection_name()
end

---@param path string
---@return boolean
function M.isExplicit(path)
    ensure_collection()
    return ReadCollection:isFileInCollection(path, collection_name()) == true
end

---@param path string
---@param enabled? boolean
---@return boolean
function M.setExplicit(path, enabled)
    if type(path) ~= "string" or path == "" or not ensure_collection() then return false end
    local coll_name = collection_name()
    local present = ReadCollection:isFileInCollection(path, coll_name) == true
    if enabled == true and not present then
        local attr = lfs.attributes(path)
        if not attr or attr.mode ~= "file" then return false end
        ReadCollection:addItem(path, coll_name, attr)
    elseif enabled ~= true and present then
        ReadCollection:removeItem(path, coll_name)
    else
        return false
    end
    local settings = ReadCollection.coll_settings[coll_name]
    local order = settings and settings[CUSTOM_ORDER_SETTING]
    if type(order) == "table" then
        settings.collate = nil
        settings.collate_reverse = nil
        apply_collection_order(coll_name, order)
    end
    ReadCollection:write({ [coll_name] = true })
    collection_signature = nil
    clear_results(true)
    return true
end

---@param paths_order string[]
---@return boolean
function M.setOrder(paths_order)
    if type(paths_order) ~= "table" or not ensure_collection() then return false end
    local coll_name = collection_name()
    local coll = ReadCollection.coll[coll_name]
    local settings = ReadCollection.coll_settings[coll_name]
    if type(coll) ~= "table" or type(settings) ~= "table" then return false end

    local saved = {}
    local seen = {}
    for _i, path in ipairs(paths_order) do
        if type(path) == "string" and path ~= "" and not seen[path] then
            saved[#saved + 1] = path
            seen[path] = true
        end
    end
    settings[CUSTOM_ORDER_SETTING] = saved
    settings.collate = nil
    settings.collate_reverse = nil

    apply_collection_order(coll_name, saved)
    ReadCollection:write({ [coll_name] = true })

    local config = ConfigManager.get()
    if type(config) == "table" then
        util.tableSetValue(config, MANUAL_COLLATE,
            "group_view", "detail_collate", "to_be_read", "to_be_read")
        util.tableSetValue(config, false,
            "group_view", "detail_reverse", "to_be_read", "to_be_read")
        ConfigManager.save(config)
    end

    collection_signature = nil
    clear_results(true)
    return true
end

---@param from_path string
---@param to_path string
---@param recursive? boolean
---@return boolean
function M.moveOrderPath(from_path, to_path, recursive)
    if type(from_path) ~= "string" or from_path == ""
            or type(to_path) ~= "string" or to_path == ""
            or not ensure_collection() then
        return false
    end
    local coll_name = collection_name()
    local settings = ReadCollection.coll_settings[coll_name]
    local order = settings and settings[CUSTOM_ORDER_SETTING]
    if type(order) ~= "table" then return false end
    local from_prefix = from_path:gsub("/+$", "") .. "/"
    local to_prefix = to_path:gsub("/+$", "") .. "/"
    local changed = false
    for index, path in ipairs(order) do
        if path == from_path then
            order[index] = to_path
            changed = true
        elseif recursive == true and type(path) == "string"
                and path:sub(1, #from_prefix) == from_prefix then
            order[index] = to_prefix .. path:sub(#from_prefix + 1)
            changed = true
        end
    end
    if not changed then return false end
    ReadCollection:write({ [coll_name] = true })
    collection_signature = nil
    clear_results(true)
    return true
end

---@param options? table
function M.showOrder(options)
    options = type(options) == "table" and options or {}
    local files = M.getAll({
        include_new = BookStatus.includeNewInTBREnabled(),
        collate = MANUAL_COLLATE,
    })
    local metadata = require("common/data/db_bookinfo").getLightMetadata()
    local items = {}
    for _i, path in ipairs(files) do
        local info = metadata[path] or {}
        items[#items + 1] = {
            text = metadata_title(path, info),
            orig_item = path,
        }
    end

    local _ = require("gettext")
    local settings_resume = options.settings_resume
    if type(settings_resume) == "table" then
        local path = {}
        for _i, key in ipairs(settings_resume.path or {}) do path[#path + 1] = key end
        path[#path + 1] = _("Order")
        settings_resume = {
            opener = settings_resume.opener,
            path = path,
            deferred_parent = settings_resume.deferred_parent,
        }
    end
    require("common/ui/zen_arrange_list").show{
        title = _("Order"),
        item_table = items,
        plugin = options.plugin,
        settings_resume = settings_resume,
        hide_footer_cancel = true,
        callback = function()
            local ordered = {}
            for _i, item in ipairs(items) do ordered[#ordered + 1] = item.orig_item end
            if M.setOrder(ordered) then
                M.refreshViews(options.plugin)
                if type(options.on_change) == "function" then
                    options.on_change()
                end
            end
        end,
    }
end

---@param name? string
function M.collectionChanged(name)
    if name and name ~= collection_name() then return end
    collection_signature = nil
    clear_results(true)
end

---@param path string
---@param doc_settings? table
---@param candidate? table
---@return boolean
function M.refreshPath(path, doc_settings, candidate)
    if type(path) ~= "string" or path == "" then return false end
    local attr = candidate and candidate.attr or lfs.attributes(path)
    if not attr or attr.mode ~= "file" then
        delete_status_row(path)
        inventory = nil
        clear_results(true)
        return true
    end
    local previous = get_status_row(path)
    local current = status_for(path, attr, doc_settings)
    local changed = not previous or previous.status ~= current.status
        or previous.effective_status ~= current.effective_status
    local access_sorted = false
    if not changed then
        for key in pairs(result_cache) do
            if key:find("\30access\30", 1, true) then
                access_sorted = true
                break
            end
        end
    end
    if changed or access_sorted then clear_results(true) end
    return changed
end

---@param options? table
---@return integer
function M.getCount(options)
    local all = build_result(options)
    count_result_key = result_key(
        type(options) == "table" and options or {}, configured_scope().key)
    count_result = all
    count_result_revision = revision
    return #all
end

---@param offset number
---@param limit number
---@param options? table
---@return string[]
function M.getPage(offset, limit, options)
    offset = math.max(0, math.floor(tonumber(offset) or 0))
    limit = math.max(1, math.floor(tonumber(limit) or 1))
    local all
    local key = result_key(type(options) == "table" and options or {}, configured_scope().key)
    if key == count_result_key and count_result_revision == revision then
        all = count_result
    else
        all = build_result(options)
    end
    count_result_key, count_result, count_result_revision = nil, nil, nil
    local page = {}
    for index = offset + 1, math.min(#all, offset + limit) do
        page[#page + 1] = all[index]
    end
    return page
end

---@param options? table
---@return string[]
function M.getAll(options)
    local all = build_result(options)
    local copy = {}
    for index = 1, #all do copy[index] = all[index] end
    return copy
end

---@param statuses table<string, boolean>
---@param options? table
---@return string[]
function M.getByStatuses(statuses, options)
    local all = build_status_result(statuses, options)
    local copy = {}
    for index = 1, #all do copy[index] = all[index] end
    return copy
end

---@return string[]
function M.getInventoryPaths()
    local books = ensure_inventory()
    local result = {}
    for _i, book in ipairs(books) do result[#result + 1] = book.path end
    return result
end

---@return integer
function M.getRevision()
    explicit_paths()
    sync_source_statuses()
    return revision
end

-- Revision without the collection resync; cheap enough for per-item cache keys.
---@return integer
function M.peekRevision()
    sync_source_statuses()
    return revision
end

---@return boolean
function M.isAuditRunning()
    return audit ~= nil
end

---@return boolean
function M.isAuditComplete()
    return inventory ~= nil and inventory.complete == true
        and reconciled_scope == configured_scope().key
end

function M.invalidateStatusCache()
    clear_results(true)
end

function M.invalidateAudit()
    M.cancelAudit()
    inventory = nil
    reconciled_scope = nil
    clear_results(true)
end

local function add_callback(callbacks, callback)
    if type(callback) == "function" then callbacks[#callbacks + 1] = callback end
end

local function run_callbacks(callbacks)
    for _i, callback in ipairs(callbacks) do
        local ok_callback, err = pcall(callback)
        if not ok_callback then logger.warn("TBR refresh callback failed", tostring(err)) end
    end
end

---@param first? table|fun()
---@param second? fun()
---@param third? fun()
---@return boolean
function M.scheduleAudit(first, second, third)
    local on_change, on_complete
    if type(first) == "table" then
        on_change, on_complete = second, third
    else
        on_change, on_complete = first, second
    end
    if audit then
        add_callback(audit.on_change, on_change)
        add_callback(audit.on_complete, on_complete)
        return false
    end
    audit = { on_change = {}, on_complete = {} }
    add_callback(audit.on_change, on_change)
    add_callback(audit.on_complete, on_complete)
    local scope = configured_scope()
    if not inventory or inventory.scope_key ~= scope.key then
        audit.scan = new_scope_scan(scope)
    end
    audit.step = function()
        local current = audit
        if not current then return end
        if current.scan then
            -- Chained nextTick keeps UIManager's task queue dirty and starves input; yield with a real delay.
            local deadline = now() + SCAN_SLICE_S
            local done
            repeat done = scan_scope_step(current.scan) until done or now() >= deadline
            if not done then
                UIManager:scheduleIn(SCAN_YIELD_S, current.step)
                return
            end
        end
        local before = revision
        if current.scan then
            local books, dirs, complete = finish_scope_scan(current.scan)
            local changed = not inventory or inventory.scope_key ~= scope.key
                or not same_books(inventory.list, books)
            inventory = {
                scope_key = scope.key,
                list = books,
                dirs = dirs,
                complete = complete,
            }
            reconciled_scope = scope.key
            clear_results(changed)
        else
            ensure_inventory()
        end
        audit = nil
        if revision ~= before then run_callbacks(current.on_change) end
        run_callbacks(current.on_complete)
    end
    UIManager:nextTick(audit.step)
    return true
end

function M.cancelAudit()
    if not audit then return end
    if type(UIManager.unschedule) == "function" then UIManager:unschedule(audit.step) end
    audit = nil
end

function M.close()
    M.cancelAudit()
    Cache.close()
    status_rows = nil
end

return M
