-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Books that are not rows in KOReader's bookinfo cache but should still appear
-- in the Authors, Series, Languages and Tags views (and everything built on
-- db_bookinfo: Home rows, end-of-book suggestions, detail sorting). A library
-- source (see library and owns) also has its books listed in the Library tab,
-- like files: in their folders, on folder covers, in the flat view and in
-- search results.
--
-- The Kindle virtual library is the built-in source. Other plugins can
-- register their own, for example a catalog of books that are not on the
-- device yet:
--
--   require("common/books/book_sources").register("my_plugin", {
--       -- Required. Each book: { file = path, info = metadata }, where info
--       -- has the bookinfo fields db_bookinfo groups by: title, authors,
--       -- series, series_index, language, keywords (authors and keywords
--       -- joined with "\n", as in bookinfo). Called when db_bookinfo
--       -- rebuilds a grouping, so return a cached list if it is costly.
--       -- A book may also be a file ZenOS's scan finds (a Kindle book on
--       -- disk, say): ZenOS lists and counts it once, as the file,
--       -- whatever the source. For a library source (see library), a book
--       -- may give attr = { size, modification, access, change } for the
--       -- date and size sorts.
--       -- A book's path is its identity for ZenOS and KOReader: its
--       -- reading history, collections (To Be Read, Favorites) and
--       -- metadata edits are kept by path, and nothing moves them when it
--       -- changes. So keep paths stable. A source that changes one moves
--       -- those itself, and calls changed({ old, new }), which only
--       -- refreshes ZenOS's caches and views.
--       books = function() return { ... } end,
--       -- Optional: true to have ZenOS list this source's books in the
--       -- Library tab like files: in their folders and their counts, on
--       -- folder covers, in the flat view and file search (see
--       -- searchResults), through the browser's filters (show_file).
--       -- It suits books with no file at their path yet (a cloud
--       -- library's books not downloaded), or whose files are kept
--       -- outside the library (the path is then in the library, with no
--       -- file at it). It's opt-in rather than the default because ZenOS
--       -- takes the source's word for its books: it doesn't look for their
--       -- paths on disk, gets their getDocProps() from bookInfo() alone (not
--       -- CoverBrowser's database), and matches them in file search by
--       -- name and metadata, never content. When a book's file arrives in
--       -- the library, the source drops the book from books() and owns()
--       -- and calls changed(); the scan lists the file from then on.
--       -- listingKey() must cover the books' folders and the folders
--       -- above them, and owns() must claim the books: only those it
--       -- claims are listed.
--       -- A book's path is in the library: for a book that can be
--       -- downloaded, where its file will be, so it stays the same when
--       -- the file comes or goes (see books()).
--       -- The source fetches the covers of books with no file at their
--       -- path. CoverBrowser's extractInBackground would save such a path
--       -- as an unreadable book with its cover fetched, and that row
--       -- outlasts a download. So wrap it (plugins start before ZenOS, so
--       -- the wrapper sits below ZenOS's): fetch the source's covers, pass
--       -- other paths on, return true when none are left, keep
--       -- isExtractingInBackground() true while fetching (or CoverBrowser
--       -- stops polling), and call changed({ path, ... }) as covers arrive.
--       library = true,
--       -- Optional: true for paths this source owns. Needed for open and
--       -- showContextMenu, and for its books to stay in the reading history
--       -- views (Home, book switcher) and To Be Read when their file is
--       -- missing.
--       owns = function(path) return ... end,
--       -- Optional: open a book. Return true when handled; ZenOS then skips
--       -- its own opening (and marking the book as reading) and its
--       -- opening banner. Asked wherever ZenOS opens a book
--       -- (filemanagerutil.openFile: the file browser, Home, To Be Read,
--       -- collections, end-of-book suggestions...). Calls to openFile()
--       -- from inside it open as usual.
--       open = function(path, ui) return true end,
--       -- Optional: long-press on a book. Return true when handled. Asked
--       -- wherever ZenOS shows a book's context menu
--       -- (FileChooser:showFileDialog: the file browser, group views,
--       -- Home, To Be Read, collections). item may carry ZenOS context
--       -- fields (_zen_is_history, _zen_history_path, and on Home
--       -- _zen_widget_settings, _zen_edit_layout); a source that shows
--       -- FileChooser:showFileDialog() itself (which then shows ZenOS's own
--       -- dialog) should pass them through so the dialog keeps rows such as
--       -- "Remove from history".
--       showContextMenu = function(menu, item, after_change) return true end,
--       -- Optional: drop cached books (db_bookinfo.invalidate()).
--       invalidate = function() end,
--       -- Optional: CoverBrowser metadata for a book this source owns, in
--       -- the shape BookInfoManager:getBookInfo() returns (title, authors,
--       -- cover_fetched, has_cover, cover_bb when get_cover...). Return nil
--       -- for other paths. Answers getBookInfo() and getDocProps() for
--       -- the whole UI, so keep it cheap and don't block: without the
--       -- cover yet, return the metadata and call changed({ path }) once
--       -- the cover arrives. Calls to getBookInfo() for the same path from
--       -- inside it go to CoverBrowser's database. The book's custom
--       -- metadata (KOReader's custom_metadata.lua: edits made in ZenOS's
--       -- metadata editor or KOReader's Book information, or written by a
--       -- plugin such as a sync plugin) is shown over these fields (and
--       -- those books() gives), as KOReader shows it over a file's own; it
--       -- is never written back to the source. A plugin that writes custom
--       -- metadata announces it as KOReader does, with the
--       -- InvalidateMetadataCache event naming the book.
--       bookInfo = function(path, get_cover) return { ... } end,
--       -- Required for a library source, and for a source that adds its
--       -- books to file browser listings itself (e.g. by wrapping
--       -- FileChooser:getList). Return a string for each folder whose
--       -- listing shows them (including parent folders that count them, or
--       -- show them in flat view), nil for others. It goes into the key of
--       -- ZenOS's cached listings, which are kept across restarts, so it
--       -- must change whenever the books shown there change (a catalog
--       -- version or hash, not a counter that restarts). Called for every
--       -- listing; keep it cheap.
--       listingKey = function(folder) return ... end,
--       -- Optional: reading status for a book that has no sidecar on this
--       -- device (e.g. a catalog book not downloaded yet), as
--       -- { status = "reading"|"complete"|"abandoned", percent_finished =
--       -- 0..1 } (either may be nil), or nil for books it knows nothing
--       -- of. A finished book may add finished_at (Unix time or
--       -- "YYYY-MM-DD"), counted in the books finished this month and
--       -- year. It may also give rating (1..5 stars, as KOReader rates),
--       -- shown in book details when this device has no rating for the
--       -- book; return a table with only rating for a book with no status.
--       -- Read-only: ZenOS never writes it back, and a sidecar on this
--       -- device wins. Asked for every book without a sidecar, so keep it
--       -- cheap (return nil early for paths it doesn't own), and call
--       -- statusChanged() when statuses change.
--       status = function(path) return { status = "complete" } end,
--       -- Optional: books read elsewhere (e.g. on another device), as
--       -- { { file = path, time = Unix time last read }, ... }. They join
--       -- this device's reading history on Home and in the book switcher.
--       -- A book in this device's history keeps its time from there.
--       -- Books without a file show only when owns() claims them.
--       -- Asked whenever those views rebuild, so return a cached list, and
--       -- call statusChanged() when it changes. "Remove from history"
--       -- hides an entry until the source gives it a later time.
--       history = function() return { ... } end,
--   })
--
-- Call changed() when a source's books change, so cached groupings are
-- rebuilt; changed(paths) also drops ZenOS's cached covers and metadata
-- for those books. Call statusChanged() when only their reading statuses
-- or history change: they are read again, groupings are kept. Either one
-- refreshes ZenOS's open views (Home, the file browser, Authors, Series,
-- Languages, Tags and their book lists, To Be Read): those shown at once,
-- Home else when it's next shown. A plugin that changes this device's reading history (ReadHistory), for
-- example by syncing books read elsewhere into it, calls
-- historyChanged(paths) so Home shows the new order. isHomeOnTop() tells
-- whether Home is the page shown. A source that errors is skipped; the
-- views keep working. Books whose path db_bookinfo already lists are not
-- added again.

local logger = require("common/core/zen_logger").new("book_sources")
local State = require("common/core/state")

---@class ZenBookSources
local M = {}

local BUILTIN = {
    kindle = "common/books/book_sources_kindle",
}

local sources = {}  -- id -> source
local order = {}    -- ids, in registration order
local revision = 0
local status_revision = 0
local builtins_loaded = false
local home -- ZenOS's Home page module, once it has loaded (see setHome)
local change_listeners = {} -- see onChanged

local function load_builtins()
    if builtins_loaded then return end
    builtins_loaded = true
    for _i, id in ipairs({ "kindle" }) do
        if not sources[id] then
            local ok, source = pcall(require, BUILTIN[id])
            if ok and type(source) == "table" then
                M.register(id, source)
            elseif not ok then
                logger.warn("built-in book source failed to load", id, source)
            end
        end
    end
end

local function call(id, source, method, ...)
    local fn = source[method]
    if type(fn) ~= "function" then return nil end
    local ok, result = pcall(fn, ...)
    if ok then return result end
    logger.warn("book source failed", id, method, result)
    return nil
end

---@param id string
---@param source table
---@return boolean
function M.register(id, source)
    if type(id) ~= "string" or id == "" or type(source) ~= "table"
            or type(source.books) ~= "function" then
        logger.warn("ignoring invalid book source", tostring(id))
        return false
    end
    load_builtins() -- built-in sources come first
    if not sources[id] then order[#order + 1] = id end
    sources[id] = source
    M.changed()
    return true
end

---@param id string
function M.unregister(id)
    if not sources[id] then return end
    sources[id] = nil
    for i, other in ipairs(order) do
        if other == id then table.remove(order, i) break end
    end
    M.changed()
end

local function drop_cached_covers(paths)
    local decode = package.loaded["common/data/cover_decode_cache"]
    local render = package.loaded["common/data/cover_render_cache"]
    for _i, path in ipairs(paths) do
        if type(path) == "string" then
            for _j, cache in ipairs({ decode, render }) do
                if type(cache) == "table" and type(cache.drop) == "function" then
                    pcall(cache.drop, cache, path)
                end
            end
        end
    end
end

--- listener(paths, kind): kind "books", "status" or "history"; paths nil when any may have changed.
-- Listeners should refresh on the next tick (one refresh for any number of reports).
---@param listener fun(paths: string[]?, kind: string)
function M.onChanged(listener)
    if type(listener) == "function" then change_listeners[#change_listeners + 1] = listener end
end

-- Tells the views what changed.
local function notify(paths, kind)
    paths = type(paths) == "table" and paths or nil
    for _i, listener in ipairs(change_listeners) do
        local ok, err = pcall(listener, paths, kind)
        if not ok then logger.warn("refreshing a view after a book source change failed", err) end
    end
end

--- Marks every source's books as changed (cached groupings are rebuilt).
-- With a list of paths, also drops ZenOS's cached covers and metadata for
-- them (call it when a book's metadata or cover changes, or its file
-- comes or goes). Open views are refreshed.
---@param paths? string[]
function M.changed(paths)
    revision = revision + 1
    if type(paths) == "table" then drop_cached_covers(paths) end
    notify(paths, "books")
end

--- Changes whenever a source is registered, removed or reports a change.
---@return integer
function M.revision()
    load_builtins()
    return revision
end

--- Marks every source's reading statuses (or history) as changed, books
-- unchanged. Open views are refreshed.
function M.statusChanged()
    status_revision = status_revision + 1
    notify(nil, "status")
end

--- This device's reading history changed outside KOReader's own reading
-- (e.g. a sync plugin added books read elsewhere to ReadHistory): Home
-- reads it again and forgets what it cached for these books (paths may be
-- nil), then refreshes.
---@param paths? string[]
function M.historyChanged(paths)
    notify(paths, "history")
end

--- True when ZenOS's Home is the page shown, or about to be (ZenOS can
-- start on Home with the file browser hidden behind it).
---@return boolean
function M.isHomeOnTop()
    if type(home) == "table" and type(home.isActiveOnTop) == "function" then
        local ok, on_top = pcall(home.isActiveOnTop)
        if ok and on_top == true then return true end
    end
    local FileManager = package.loaded["apps/filemanager/filemanager"]
    local fm = type(FileManager) == "table" and FileManager.instance or nil
    return type(fm) == "table" and fm.invisible == true
        and fm._zen_hidden_home_startup == true
end

--- ZenOS's Home page registers itself here (internal), for isHomeOnTop():
-- isActiveOnTop().
---@param api? table
function M.setHome(api)
    home = type(api) == "table" and api or nil
end

--- Changes whenever revision() does or a source reports a status change.
---@return integer
function M.statusRevision()
    return M.revision() + status_revision
end

-- Sources' books with custom metadata (path -> true), from ZenOS's editor, InvalidateMetadataCache events and
-- discover_edits. Only these get a sidecar lookup in books(), so listing a whole library stats no sidecars.
local EDITED_KEY = "zen_book_sources_edited"
-- Fields an edit may override (the bookinfo fields sources give).
local EDITABLE = { "title", "authors", "series", "series_index", "language",
    "keywords", "description" }

local function reader_settings()
    local settings = rawget(_G, "G_reader_settings")
    return type(settings) == "table" and settings or nil
end

local function edited_books()
    local settings = reader_settings()
    local edited = settings and settings:readSetting(EDITED_KEY)
    return type(edited) == "table" and edited or {}
end

-- The book's custom metadata file (KOReader's custom_metadata.lua), or nil.
local function custom_metadata_file(path)
    local ok, DocSettings = pcall(require, "docsettings")
    if not ok or type(DocSettings) ~= "table"
            or type(DocSettings.findCustomMetadataFile) ~= "function" then
        return nil
    end
    local ok_find, file = pcall(DocSettings.findCustomMetadataFile, DocSettings, path)
    return ok_find and type(file) == "string" and file or nil
end

-- The custom fields of a book in EDITED_KEY, read from its sidecar, or nil.
local function edits(path)
    local file = custom_metadata_file(path)
    local props
    local ok, DocSettings = pcall(require, "docsettings")
    if file and ok and type(DocSettings.openSettingsFile) == "function" then
        local ok_open, settings = pcall(DocSettings.openSettingsFile, file)
        local custom = ok_open and settings and type(settings.readSetting) == "function"
            and settings:readSetting("custom_props")
        if type(custom) == "table" then
            for _i, key in ipairs(EDITABLE) do
                if custom[key] ~= nil then
                    props = props or {}
                    props[key] = custom[key]
                end
            end
        end
    end
    return props
end

-- info with the book's edits over it (a copy), or info itself.
local function with_edits(path, info, edited)
    if not edited[path] then return info end
    local props = edits(path)
    if not props then return info end
    local copy = {}
    for key, value in pairs(info) do copy[key] = value end
    for key, value in pairs(props) do copy[key] = value end
    return copy
end

--- All sources' books, in registration order: { { file, info }, ... }.
---@return table[]
function M.books()
    load_builtins()
    local out = {}
    local edited = edited_books()
    local any_edited = next(edited) ~= nil
    for _i, id in ipairs(order) do
        local books = call(id, sources[id], "books")
        if type(books) == "table" then
            for _j, book in ipairs(books) do
                if type(book) == "table" and type(book.file) == "string" and book.file ~= ""
                        and type(book.info) == "table" then
                    if any_edited and edited[book.file] then
                        local info = with_edits(book.file, book.info, edited)
                        if info ~= book.info then book = { file = book.file, info = info, attr = book.attr } end
                    end
                    out[#out + 1] = book
                end
            end
        end
    end
    return out
end

local function owner(path)
    if type(path) ~= "string" then return nil end
    load_builtins()
    for _i, id in ipairs(order) do
        if call(id, sources[id], "owns", path) == true then return id, sources[id] end
    end
end

--- True when a source owns this path (its book counts as present even
-- without a file).
---@param path? string
---@return boolean
function M.owns(path)
    return owner(path) ~= nil
end

--- True when a source owns this path and there is no file at it (e.g. a
-- catalog book not downloaded yet): nothing on the device to act on.
---@param path? string
---@return boolean
function M.ownsWithoutFile(path)
    if owner(path) == nil then return false end
    local ok, util = pcall(require, "util")
    return not (ok and type(util.fileExists) == "function" and util.fileExists(path))
end

-- A path's folder, as lfs spells it ("/" for the root, no trailing "/").
local function folder_of(path)
    local folder, name = path:match("^(.*)/([^/]+)$")
    if folder == "" then folder = "/" end
    return folder, name
end

local function file_attr(attr)
    attr = type(attr) == "table" and attr or {}
    local modification = tonumber(attr.modification) or 0
    return {
        mode = "file",
        size = tonumber(attr.size) or 0,
        modification = modification,
        access = tonumber(attr.access) or modification,
        change = tonumber(attr.change) or modification,
    }
end

-- Each source's owned books by folder: { [id] = { [folder] = { book, ... } } },
-- built when first asked after the books changed (revision: a source calls
-- changed() when its books do). A listing, a count or a folder cover then
-- looks up its folder instead of going through every book.
local folder_index = { revision = nil, by_source = {} }

local function books_by_folder(id, source)
    if folder_index.revision ~= revision then
        folder_index = { revision = revision, by_source = {} }
    end
    local index = folder_index.by_source[id]
    if index then return index end
    index = {}
    local books = call(id, source, "books")
    -- A failed lookup isn't cached: the next listing asks again.
    if type(books) ~= "table" then return index end
    for _i, book in ipairs(books) do
        local file = type(book) == "table" and book.file
        if type(file) == "string" and file ~= "" then
            local folder, name = folder_of(file)
            if folder and call(id, source, "owns", file) == true then
                index[folder] = index[folder] or {}
                table.insert(index[folder], { file = file, name = name, attr = book.attr })
            end
        end
    end
    folder_index.by_source[id] = index
    return index
end

--- Library sources' books in folders ({ [path] = true } or function(folder)), for listings, flat view, folder
-- covers and search; only books their source owns. Books in present (scanned files) are left out, listed once
-- as the file. Returns { { file, name, folder, attr }, ... }, attr a new table each time.
---@param folders table<string, boolean>|fun(folder: string): boolean
---@param present? table<string, boolean>
---@return table[]
function M.booksWithoutFile(folders, present)
    local out = {}
    local wanted = type(folders) == "function" and folders or nil
    if not wanted and (type(folders) ~= "table" or next(folders) == nil) then return out end
    if type(present) ~= "table" then present = {} end
    load_builtins()
    local function add(index, folder)
        for _j, book in ipairs(index[folder] or {}) do
            if not present[book.file] then
                out[#out + 1] = { file = book.file, name = book.name, folder = folder,
                    attr = file_attr(book.attr) }
            end
        end
    end
    for _i, id in ipairs(order) do
        local source = sources[id]
        if source.library == true then
            local index = books_by_folder(id, source)
            if wanted then
                for folder in pairs(index) do
                    if wanted(folder) then add(index, folder) end
                end
            else
                for folder in pairs(folders) do add(index, folder) end
            end
        end
    end
    return out
end

-- Folders KOReader's file search never walks (FileSearcher:getList).
local SEARCH_SKIPPED_FOLDERS = {
    ["/dev"] = true, ["/proc"] = true, ["/sys"] = true, ["/mnt/base-us"] = true,
}

-- True when a search of root walks folder, as FileSearcher:getList walks:
-- root itself, and with subfolders every folder below it reached through
-- folders the browser shows (hidden ones only when shown; not the system
-- folders it skips).
local function searched_folder(folder, root, subfolders, FileChooser)
    if folder == root then return true end
    if not subfolders then return false end
    local prefix = root == "/" and "/" or root .. "/"
    if folder:sub(1, #prefix) ~= prefix then return false end
    local walked = root
    for name in folder:sub(#prefix + 1):gmatch("[^/]+") do
        walked = walked == "/" and "/" .. name or walked .. "/" .. name
        if SEARCH_SKIPPED_FOLDERS[walked]
                or (not FileChooser.show_hidden and name:sub(1, 1) == ".")
                or not FileChooser:show_dir(name) then
            return false
        end
    end
    return true
end

-- The search text as getList hands it to isFileMatch: lowercase, wildcards made Lua patterns with "Use patterns"
-- or always on KOReader v2026.07 and earlier (no FileSearcher.use_patterns).
local function search_query(searcher, text)
    if text == "*" then return text end
    local ok, util = pcall(require, "util")
    text = ok and type(util.stringLower) == "function" and util.stringLower(text) or text:lower()
    if searcher.use_patterns ~= false then
        text = text:gsub("%.", "%%%."):gsub("%*", "%.%*"):gsub("%?", "%.")
    end
    return text
end

--- Library sources' books a file search of root finds, as getList's file entries { { name, fullpath, attr } }:
-- KOReader's walk sees only files. Books in the folders the walk covers, not in found, through its filters and
-- the searcher's isFileMatch. root has no trailing "/".
---@param searcher table
---@param root string
---@param search_string? string
---@param found? table<string, boolean>
---@return table[]
function M.searchResults(searcher, root, search_string, found)
    local out = {}
    if type(searcher) ~= "table" or type(root) ~= "string" or root == "" then return out end
    local FileChooser = require("ui/widget/filechooser")
    local DocumentRegistry = require("document/documentregistry")
    local subfolders = searcher.include_subfolders
    local books = M.booksWithoutFile(function(folder)
        return searched_folder(folder, root, subfolders, FileChooser)
    end, found)
    if #books == 0 then return out end
    local query = search_query(searcher, search_string or "")
    -- Content search would open the book, which may have no file. And these
    -- books have metadata (from their source): they add nothing to "N
    -- books have been skipped".
    local content, no_metadata = searcher.include_content, searcher.no_metadata_count
    searcher.include_content = false
    local ok, err = pcall(function()
        for _i, book in ipairs(books) do
            if not book.name:match("^%._")
                    and (FileChooser.show_unsupported or DocumentRegistry:hasProvider(book.file))
                    and FileChooser:show_file(book.name, book.file)
                    and searcher:isFileMatch(book.name, book.file, query, true) then
                out[#out + 1] = { book.name, book.file, book.attr }
            end
        end
    end)
    searcher.include_content, searcher.no_metadata_count = content, no_metadata
    if not ok then error(err, 0) end
    return out
end

--- Builds the folder index now (e.g. before file search forks its
-- subprocess, which then inherits it instead of building it each search).
function M.prepareFolderIndex()
    M.booksWithoutFile(function() return false end)
end

--- True when path may be selected in the file browser's select mode, whose
-- actions are file operations (delete, move, copy, reading status): not a
-- source's book without a file on the device.
---@param path? string
---@return boolean
function M.selectable(path)
    return not M.ownsWithoutFile(path)
end

-- Keeps books without a file out of a file browser selection table (it
-- drops them as they're added, however they're added).
local selection_guard = {
    __newindex = function(selection, path, value)
        -- Any value, false too: rawset would make the key present, and a
        -- later assignment to a present key skips __newindex.
        if value ~= nil and type(path) == "string" and not M.selectable(path) then return end
        rawset(selection, path, value)
    end,
}

--- Guards a selection table (FileManager.selected_files) and returns it.
---@param selection? table
---@return table?
function M.guardSelection(selection)
    if type(selection) == "table" and getmetatable(selection) == nil then
        for path in pairs(selection) do
            if type(path) == "string" and not M.selectable(path) then selection[path] = nil end
        end
        setmetatable(selection, selection_guard)
    end
    return selection
end

--- Guards the file browser's select mode: "Select all files in folder" leaves books without a file unselected.
-- File search's select mode too, as it hands its selection to the browser; Collections' is left alone.
---@return boolean
function M.installSelectionGuard()
    local ok_fm, FileManager = pcall(require, "apps/filemanager/filemanager")
    if not ok_fm or type(FileManager) ~= "table" or type(FileManager.onToggleSelectMode) ~= "function" then
        return false
    end
    if FileManager._zen_selection_guarded then return true end
    FileManager._zen_selection_guarded = true
    local orig_toggle = FileManager.onToggleSelectMode
    function FileManager:onToggleSelectMode(...)
        local result = orig_toggle(self, ...)
        M.guardSelection(self.selected_files)
        return result
    end
    local ok_fc, FileChooser = pcall(require, "ui/widget/filechooser")
    if ok_fc and type(FileChooser) == "table" and type(FileChooser.selectAllFilesInFolder) == "function" then
        local orig_all = FileChooser.selectAllFilesInFolder
        function FileChooser:selectAllFilesInFolder(do_select, ...)
            local result = orig_all(self, do_select, ...)
            local selection = self.ui and self.ui.selected_files
            if do_select and type(selection) == "table" then
                local undimmed = false
                for _i, item in ipairs(self.item_table or {}) do
                    if item.is_file and item.dim and not selection[item.path] then
                        item.dim = nil
                        undimmed = true
                    end
                end
                if undimmed then self:updateItems(1, true) end
            end
            return result
        end
    end
    local ok_fs, FileSearcher = pcall(require, "apps/filemanager/filemanagerfilesearcher")
    if ok_fs and type(FileSearcher) == "table" and type(FileSearcher.setSelectMode) == "function" then
        local orig_select = FileSearcher.setSelectMode
        function FileSearcher:setSelectMode(...)
            local result = orig_select(self, ...)
            local selection = M.guardSelection(self.selected_files)
            local menu = self.booklist_menu
            if type(selection) == "table" and type(menu) == "table"
                    and type(menu.updateItems) == "function" and not menu._zen_selection_undim then
                -- "Select all" dims every file, then updates the list:
                -- undim those the guarded selection left out first.
                menu._zen_selection_undim = true
                local orig_update = menu.updateItems
                menu.updateItems = function(menu_self, ...)
                    local current = self.selected_files
                    if type(current) == "table" then
                        for _i, item in ipairs(menu_self.item_table or {}) do
                            if item.is_file and item.dim and not current[item.path] then item.dim = nil end
                        end
                    end
                    return orig_update(menu_self, ...)
                end
            end
            return result
        end
    end
    return true
end

-- The library source owning path, if any (see library).
local function library_owner(path)
    if type(path) ~= "string" then return nil end
    load_builtins()
    for _i, id in ipairs(order) do
        local source = sources[id]
        if source.library == true and call(id, source, "owns", path) == true then return id end
    end
end

--- True when a library source owns path: by the source's word it isn't a
-- file the library scan finds, so there's nothing to look up on disk. Asks
-- no file system: a lookup of a missing name in a big FAT folder costs
-- about 1 ms on a Kobo.
---@param path? string
---@return boolean
function M.isLibraryBook(path)
    return library_owner(path) ~= nil
end

-- The source handler running now ("open" or "showContextMenu"), if any: a
-- source opening a file or showing ZenOS's dialog from its handler goes
-- through the wrappers that ask the sources, and gets ZenOS's own.
local handling = {}

-- ZenOS's opening banner, shown on tapping a cover: a source that opens its
-- book some other way (e.g. a details page) leaves nothing to open.
local function cancel_opening_banner()
    local cancel = State.cancel_opening_banner
    if type(cancel) == "function" then pcall(cancel) end
end

--- Opens a source's book. Returns true when a source handled it (ZenOS's
-- opening banner is then cancelled). False while a source's open handler
-- runs, so the files it opens open as usual.
---@param path string
---@param ui? table
---@return boolean
function M.open(path, ui)
    if handling.open then return false end
    local id, source = owner(path)
    if id == nil then return false end
    handling.open = true
    local handled = call(id, source, "open", path, ui) == true
    handling.open = nil
    if handled then cancel_opening_banner() end
    return handled
end

--- Long-press on a source's book. Returns true when a source handled it.
-- False while a source's handler runs, so a source can show ZenOS's own
-- dialog (FileChooser:showFileDialog) from it.
---@param menu? table
---@param item? table
---@param after_change? function
---@return boolean
function M.showContextMenu(menu, item, after_change)
    if handling.showContextMenu then return false end
    local id, source = owner(type(item) == "table" and item.path or nil)
    if id == nil then return false end
    handling.showContextMenu = true
    local handled = call(id, source, "showContextMenu", menu, item, after_change) == true
    handling.showContextMenu = nil
    return handled
end

local answering = {} -- paths whose bookInfo is being built (re-entry guard)

-- The sources' own metadata for a book, without edits. The second result
-- is true when the lookup couldn't be completed (a source's bookInfo
-- failed, or the book's lookup is already under way), so a nil info
-- doesn't mean that no source gives the book's metadata.
local function source_book_info(path, get_cover)
    if type(path) ~= "string" then return nil, false end
    if answering[path] then return nil, true end
    load_builtins()
    answering[path] = true
    local info, failed
    for _i, id in ipairs(order) do
        local source = sources[id]
        if type(source.bookInfo) == "function" then
            local ok, result = pcall(source.bookInfo, path, get_cover)
            if not ok then
                logger.warn("book source failed", id, "bookInfo", result)
                failed = true
            elseif type(result) == "table" then
                info = result
                break
            end
        end
    end
    answering[path] = nil
    return info, failed == true and not info
end

local discovered = {} -- paths whose sidecar was looked for this session

-- Adds a source's book with unannounced custom metadata to EDITED_KEY, once per book per session; returns the list.
-- Asked only when its cover is drawn, so metadata-only passes (sort, grouping, search) stat no sidecars.
local function discover_edits(path)
    local edited = edited_books()
    if edited[path] or discovered[path] then return edited end
    discovered[path] = true
    local settings = reader_settings()
    if settings and custom_metadata_file(path) then
        local kept = {}
        for book in pairs(edited) do kept[book] = true end
        kept[path] = true
        settings:saveSetting(EDITED_KEY, kept)
        -- Rebuild groupings with the book's edits. The views aren't told:
        -- one is drawing the book now, with them.
        revision = revision + 1
        return kept
    end
    return edited
end

--- CoverBrowser metadata from the source that has it, with the edits made
-- in ZenOS over it, or nil.
---@param path string
---@param get_cover? boolean
---@return table?
function M.bookInfo(path, get_cover)
    local info = source_book_info(path, get_cover)
    if not info then return nil end
    return with_edits(path, info, get_cover and discover_edits(path) or edited_books())
end

--- True when a source gives this book's metadata, so the editor keeps edits in the sidecar, not the book file.
-- A failed lookup counts as true: the sidecar is the safe place either way.
---@param path string
---@return boolean
function M.suppliesMetadata(path)
    local info, failed = source_book_info(path, false)
    return info ~= nil or failed == true
end

--- Tells the sources' views that a book's custom metadata changed (written
-- by ZenOS's editor, KOReader's Book information or another plugin): it is
-- shown over the source's metadata from now on, or no more once cleared.
-- Returns true when a source gives the book's metadata.
---@param path string
---@return boolean
function M.customMetadataChanged(path)
    if not M.suppliesMetadata(path) then return false end
    local settings = reader_settings()
    if settings then
        -- Only this book's entry changes: others stay even when their
        -- sidecar can't be found right now (with_edits() copes with that).
        local kept = {}
        for book in pairs(edited_books()) do kept[book] = true end
        kept[path] = custom_metadata_file(path) and true or nil
        settings:saveSetting(EDITED_KEY, kept)
    end
    M.changed({ path })
    return true
end

--- Tells the sources' views that a book's metadata was edited in ZenOS's
-- metadata editor (see customMetadataChanged).
---@param path string
---@return boolean
function M.metadataEdited(path)
    return M.customMetadataChanged(path)
end

local STATUSES = { reading = true, complete = true, abandoned = true }

-- finished_at as "YYYY-MM-DD" (the form of a sidecar's summary.modified).
local function finished_date(value)
    if type(value) == "number" and value > 0 then
        return os.date("%Y-%m-%d", math.floor(value))
    end
    if type(value) == "string" then
        return value:match("^(%d%d%d%d%-%d%d%-%d%d)")
    end
end

-- rating as whole stars, 1..5.
local function stars(value)
    value = tonumber(value)
    if not value then return nil end
    value = math.floor(value + 0.5)
    return value >= 1 and value <= 5 and value or nil
end

-- The status hook's answer from the first source that knows the book.
local function known_status(path)
    if type(path) ~= "string" or path == "" then return nil end
    load_builtins()
    for _i, id in ipairs(order) do
        local source = sources[id]
        if type(source.status) == "function" then
            local result = call(id, source, "status", path)
            if type(result) == "table" then
                local status = STATUSES[result.status] and result.status or nil
                local percent = tonumber(result.percent_finished)
                if percent then percent = math.max(0, math.min(1, percent)) end
                local rating = stars(result.rating)
                if status or percent or rating then
                    return { status = status, percent_finished = percent,
                        finished_at = finished_date(result.finished_at), rating = rating }
                end
            end
        end
    end
end

--- Reading status from the first source that knows the book:
-- { status, percent_finished, finished_at, rating } (any may be nil, but
-- not both status and percent_finished), or nil. finished_at is
-- "YYYY-MM-DD".
---@param path? string
---@return table?
function M.status(path)
    local known = known_status(path)
    if known and (known.status or known.percent_finished) then return known end
end

--- Star rating (1..5) from the first source that knows the book, or nil.
---@param path? string
---@return integer?
function M.rating(path)
    local known = known_status(path)
    return known and known.rating
end

-- Source history entries the user removed: path -> the time removed. Kept
-- in G_reader_settings so they stay hidden across restarts.
local DISMISSED_KEY = "zen_book_sources_dismissed_history"

local function dismissed_history()
    local settings = reader_settings()
    local dismissed = settings and settings:readSetting(DISMISSED_KEY)
    return type(dismissed) == "table" and dismissed or {}
end

--- The sources' history: { { file, time }, ... }, newest first, one entry
-- per book (from the first source that has it), without removed entries.
---@return table[]
function M.history()
    load_builtins()
    local dismissed = dismissed_history()
    local out, seen = {}, {}
    for _i, id in ipairs(order) do
        local source = sources[id]
        if type(source.history) == "function" then
            local entries = call(id, source, "history")
            if type(entries) == "table" then
                for _j, entry in ipairs(entries) do
                    local file = type(entry) == "table" and entry.file
                    local time = type(entry) == "table" and tonumber(entry.time)
                    if type(file) == "string" and file ~= "" and time and not seen[file] then
                        seen[file] = true
                        local removed = tonumber(dismissed[file])
                        if not (removed and time <= removed) then
                            out[#out + 1] = { file = file, time = time }
                        end
                    end
                end
            end
        end
    end
    table.sort(out, function(a, b)
        if a.time ~= b.time then return a.time > b.time end
        return a.file < b.file
    end)
    return out
end

--- ReadHistory.hist with the sources' history merged in by time (newest
-- first). Books already in hist keep their entry there. Returns hist
-- itself when the sources add nothing.
---@param hist? table[]
---@return table[]
function M.mergeHistory(hist)
    hist = type(hist) == "table" and hist or {}
    local extra = M.history()
    if #extra == 0 then return hist end
    local local_files = {}
    for _i, entry in ipairs(hist) do
        if type(entry) == "table" and entry.file then local_files[entry.file] = true end
    end
    local out, next_extra = {}, 1
    local function add_extra_until(time)
        while extra[next_extra] and (time == nil or extra[next_extra].time > time) do
            local entry = extra[next_extra]
            if not local_files[entry.file] then out[#out + 1] = entry end
            next_extra = next_extra + 1
        end
    end
    for _i, entry in ipairs(hist) do
        add_extra_until(type(entry) == "table" and tonumber(entry.time) or 0)
        out[#out + 1] = entry
    end
    add_extra_until(nil)
    return out
end

--- Hides a book's source history entry (its "Remove from history") until
-- a source gives it a later time. Returns true when there was one.
---@param path string
---@return boolean
function M.dismissHistory(path)
    if type(path) ~= "string" or path == "" then return false end
    local time
    for _i, entry in ipairs(M.history()) do
        if entry.file == path then time = entry.time break end
    end
    local settings = reader_settings()
    if not (time and settings) then return false end
    local dismissed = dismissed_history()
    -- Drop entries whose book the sources no longer list, but only when
    -- every source listed its history (a failed one may still have them).
    local listed, complete = {}, true
    for _i, id in ipairs(order) do
        if type(sources[id].history) == "function" then
            local entries = call(id, sources[id], "history")
            if type(entries) == "table" then
                for _j, entry in ipairs(entries) do
                    if type(entry) == "table" and entry.file then listed[entry.file] = true end
                end
            else
                complete = false
            end
        end
    end
    local kept = {}
    for file, removed in pairs(dismissed) do
        if listed[file] or not complete then kept[file] = removed end
    end
    kept[path] = time
    settings:saveSetting(DISMISSED_KEY, kept)
    M.statusChanged()
    return true
end

-- getDocProps() returns these bookinfo fields (CoverBrowser columns 13-20).
local DOC_PROPS = { "pages", "title", "authors", "series", "series_index",
    "language", "keywords", "description" }

--- getDocProps() fields (with ZenOS's edits) and display_title for a source's book; nil for other books. Set on
-- listed items, since CoverBrowser's database has no row for them (series grouping reads it).
---@param path string
---@return table?
function M.docProps(path)
    local info = M.bookInfo(path, false)
    if type(info) ~= "table" then return nil end
    local props = {}
    for _i, key in ipairs(DOC_PROPS) do props[key] = info[key] end
    props.display_title = props.title
        or ((path:match("[^/]+$") or path):gsub("%.[^.]*$", ""))
    return props
end

--- Routes CoverBrowser's getBookInfo() and getDocProps() through the
-- sources, once for all of them. Installed before ZenOS's own wrappers
-- (cover caches), so those see sources' books like any other.
---@return boolean
function M.installMetadataIntegration()
    local ok, BookInfoManager = pcall(require, "bookinfomanager")
    if not ok or type(BookInfoManager) ~= "table"
            or type(BookInfoManager.getBookInfo) ~= "function" then
        return false
    end
    if BookInfoManager._zen_book_sources_patched then return true end
    BookInfoManager._zen_book_sources_patched = true

    local orig_getBookInfo = BookInfoManager.getBookInfo
    function BookInfoManager:getBookInfo(filepath, get_cover, ...)
        local info = M.bookInfo(filepath, get_cover)
        if info then return info end
        return orig_getBookInfo(self, filepath, get_cover, ...)
    end

    local orig_getDocProps = BookInfoManager.getDocProps
    if type(orig_getDocProps) == "function" then
        function BookInfoManager:getDocProps(filepath, ...)
            local info = M.bookInfo(filepath, false)
            -- A library source's book is answered by its source: no
            -- database query (it costs most when sorting a folder of them by
            -- metadata).
            local props = not (info and library_owner(filepath))
                and orig_getDocProps(self, filepath, ...) or nil
            if not info then return props end
            -- A book with a CoverBrowser row (a Kindle book on disk) keeps
            -- the fields its source doesn't give.
            props = type(props) == "table" and props or {}
            for _i, key in ipairs(DOC_PROPS) do
                if info[key] ~= nil then props[key] = info[key] end
            end
            return props
        end
    end
    return true
end

--- Key for a folder's cached listing: the listing keys of the sources whose
-- books it shows ("" when none).
---@param folder string
---@return string
function M.listingKey(folder)
    load_builtins()
    local parts = {}
    for _i, id in ipairs(order) do
        local source = sources[id]
        if type(source.listingKey) == "function" then
            local key = call(id, source, "listingKey", folder)
            if type(key) == "string" or type(key) == "number" then
                parts[#parts + 1] = id .. "=" .. tostring(key)
            end
        end
    end
    return table.concat(parts, "\31")
end

--- Drops the sources' cached books.
function M.invalidate()
    for _i, id in ipairs(order) do call(id, sources[id], "invalidate") end
end

return M
