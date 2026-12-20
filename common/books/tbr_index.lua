-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

local BookStatus = require("common/books/book_status")
local BookSources = require("common/books/book_sources")
local ConfigManager = require("config/manager")
local Cache = require("common/data/docprops_cache")
local DocSettings = require("docsettings")
local ReadCollection = require("readcollection")
local UIManager = require("ui/uimanager")
local lfs = require("libs/libkoreader-lfs")
local paths = require("common/core/paths")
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
local SCAN_SLICE_S = 0.015
local SCAN_YIELD_S = 0.01

local PARTS = "common/books/tbr_index/"
-- Shared with the parts, with the state they change too: inventory, reconciled_scope, audit,
-- collection_signature.
local ctx = { logger = logger, CUSTOM_ORDER_SETTING = CUSTOM_ORDER_SETTING, MANUAL_COLLATE = MANUAL_COLLATE }
local status_rows
local result_cache = {}
local status_buckets
local status_bucket_mode
local revision = 0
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
    ctx.collection_signature = nil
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
    if ctx.collection_signature ~= nil and ctx.collection_signature ~= signature then
        clear_results(true)
    end
    ctx.collection_signature = signature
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

ctx.clear_results, ctx.configured_scope, ctx.migration_needed = clear_results, configured_scope, migration_needed
ctx.ensure_collection, ctx.collection_name, ctx.custom_order = ensure_collection, collection_name, custom_order
ctx.remaining_collection_entries, ctx.apply_collection_order = remaining_collection_entries, apply_collection_order
ctx.get_status_row, ctx.write_status_row, ctx.delete_status_row = get_status_row, write_status_row, delete_status_row
ctx.status_transaction, ctx.sidecar_signature = status_transaction, sidecar_signature

-- The scan, the inventory and sorting load with the first query: boot and book opens don't need them.
local ensure_inventory, new_scope_scan, scan_scope_step, finish_scope_scan, same_books, sort_paths
local function load_inventory()
    if ensure_inventory then return end
    require(PARTS .. "inventory")(ctx)
    ensure_inventory, new_scope_scan, scan_scope_step = ctx.ensure_inventory, ctx.new_scope_scan, ctx.scan_scope_step
    finish_scope_scan, same_books, sort_paths = ctx.finish_scope_scan, ctx.same_books, ctx.sort_paths
end

local migrate_legacy_tbr
local order_fns
local function order_part()
    order_fns = order_fns or require(PARTS .. "order")(M, ctx)
    return order_fns
end

local function sync_sources(include_new)
    ensure_collection()
    if migration_needed() then
        migrate_legacy_tbr = migrate_legacy_tbr or require(PARTS .. "migrate")(ctx)
        migrate_legacy_tbr()
    end
    local books, scope
    if include_new then
        books, scope = ensure_inventory()
    else
        scope = configured_scope()
        ctx.reconciled_scope = scope.key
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
ctx.metadata_title = metadata_title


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
    ctx.collection_signature = nil
    clear_results(true)
    return true
end

---@param paths_order string[]
---@return boolean
function M.setOrder(paths_order) return order_part().setOrder(paths_order) end

---@param from_path string
---@param to_path string
---@param recursive? boolean
---@return boolean
function M.moveOrderPath(from_path, to_path, recursive)
    return order_part().moveOrderPath(from_path, to_path, recursive)
end

---@param options? table
function M.showOrder(options) order_part().showOrder(options) end

---@param name? string
function M.collectionChanged(name)
    if name and name ~= collection_name() then return end
    ctx.collection_signature = nil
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
        ctx.inventory = nil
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
    load_inventory()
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
    load_inventory()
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
    load_inventory()
    local all = build_result(options)
    local copy = {}
    for index = 1, #all do copy[index] = all[index] end
    return copy
end

---@param statuses table<string, boolean>
---@param options? table
---@return string[]
function M.getByStatuses(statuses, options)
    load_inventory()
    local all = build_status_result(statuses, options)
    local copy = {}
    for index = 1, #all do copy[index] = all[index] end
    return copy
end

---@return string[]
function M.getInventoryPaths()
    load_inventory()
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
    return ctx.audit ~= nil
end

---@return boolean
function M.isAuditComplete()
    return ctx.inventory ~= nil and ctx.inventory.complete == true
        and ctx.reconciled_scope == configured_scope().key
end

function M.invalidateStatusCache()
    clear_results(true)
end

function M.invalidateAudit()
    M.cancelAudit()
    ctx.inventory = nil
    ctx.reconciled_scope = nil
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
    load_inventory()
    local on_change, on_complete
    if type(first) == "table" then
        on_change, on_complete = second, third
    else
        on_change, on_complete = first, second
    end
    if ctx.audit then
        add_callback(ctx.audit.on_change, on_change)
        add_callback(ctx.audit.on_complete, on_complete)
        return false
    end
    ctx.audit = { on_change = {}, on_complete = {} }
    add_callback(ctx.audit.on_change, on_change)
    add_callback(ctx.audit.on_complete, on_complete)
    local scope = configured_scope()
    if not ctx.inventory or ctx.inventory.scope_key ~= scope.key then
        ctx.audit.scan = new_scope_scan(scope)
    end
    ctx.audit.step = function()
        local current = ctx.audit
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
            local changed = not ctx.inventory or ctx.inventory.scope_key ~= scope.key
                or not same_books(ctx.inventory.list, books)
            ctx.inventory = {
                scope_key = scope.key,
                list = books,
                dirs = dirs,
                complete = complete,
            }
            ctx.reconciled_scope = scope.key
            clear_results(changed)
        else
            ensure_inventory()
        end
        ctx.audit = nil
        if revision ~= before then run_callbacks(current.on_change) end
        run_callbacks(current.on_complete)
    end
    UIManager:nextTick(ctx.audit.step)
    return true
end

function M.cancelAudit()
    if not ctx.audit then return end
    if type(UIManager.unschedule) == "function" then UIManager:unschedule(ctx.audit.step) end
    ctx.audit = nil
end

function M.close()
    M.cancelAudit()
    Cache.close()
    status_rows = nil
end

return M
