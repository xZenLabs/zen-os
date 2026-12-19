-- common/book_sources.lua
-- Books with no row in KOReader's bookinfo cache, added to the Authors, Series,
-- Languages and Tags views and everything else built on db_bookinfo. Library
-- sources (see library) are also listed in the Library tab. The Kindle virtual
-- library is built in; other plugins can register their own. The first source
-- in registration order that answers for a path is used.
--
--   require("common/book_sources").register("my_plugin", {
--       -- Required. Each book: { file = path, info = { title, authors, series,
--       -- series_index, language, keywords } } (authors and keywords joined
--       -- with "\n"); library sources may add attr = { size, modification,
--       -- access, change } for sorting. Called on each regrouping: cache it if
--       -- costly. A book the scan also finds is listed once, as the file.
--       -- Keep paths stable: history, collections and edits are kept by path.
--       -- To change one, move those yourself, then call changed({ old, new }).
--       books = function() return { ... } end,
--       -- Optional: true to list the books owns() claims in the Library tab
--       -- like files (folders, counts, covers, flat view, search), through the
--       -- browser's filters. For books with no file at their path: ZenOS
--       -- doesn't check the disk, takes getDocProps() from bookInfo() alone,
--       -- and never searches content. Needs listingKey().
--       -- A downloadable book's path is where its file will be. Once the file
--       -- is there, drop it from books() and owns() and call changed().
--       -- The source must fetch these covers, or CoverBrowser saves the books
--       -- as unreadable, even after a download. Wrap extractInBackground:
--       -- fetch your own covers, pass other paths on, return true when none
--       -- are left, keep isExtractingInBackground() true while fetching (or
--       -- polling stops), and call changed({ path, ... }) as covers arrive.
--       library = true,
--       -- Optional: true for paths this source is in charge of. Taps go to
--       -- open() and long-presses to showContextMenu() (first owner only), the
--       -- book counts as present without a file, and ZenOS's file actions
--       -- (archiving; selecting, if there's no file) aren't offered. Don't
--       -- claim local files you don't handle. bookInfo, status and badge are
--       -- asked for any path, owned or not.
--       owns = function(path) return ... end,
--       -- Optional: open a book. Return true when handled: ZenOS then skips its
--       -- own opening, marking as reading and banner. openFile() calls from
--       -- inside it open as usual.
--       open = function(path, ui) return true end,
--       -- Optional: long-press on a book. Return true when handled.
--       -- showFileDialog() called from inside it shows ZenOS's own dialog: pass
--       -- on item's _zen_is_history and _zen_history_path to keep rows such as
--       -- "Remove from history".
--       showContextMenu = function(menu, item, after_change) return true end,
--       -- Optional: drop cached books (db_bookinfo.invalidate()).
--       invalidate = function() end,
--       -- Optional: metadata shaped like BookInfoManager:getBookInfo()'s, or
--       -- nil. Replaces CoverBrowser's for the whole UI, and ZenOS's editor
--       -- then saves to the sidecar, not the book: answer only for books whose
--       -- metadata you should give. Keep it cheap and don't block: without the
--       -- cover yet, call changed({ path }) when it arrives. getBookInfo() for
--       -- the same path from inside it reads CoverBrowser's database.
--       -- Custom metadata is shown over these fields and those of books().
--       -- Plugins that write it must send KOReader's InvalidateMetadataCache
--       -- event naming the book.
--       bookInfo = function(path, get_cover) return { ... } end,
--       -- Required for library sources, and those that add books to file
--       -- browser listings themselves. A string for each folder whose listing
--       -- shows or counts them (parent folders too), else nil. Listings are
--       -- cached across restarts, so it must change whenever those books do: a
--       -- version or hash, not a counter that restarts. Keep it cheap.
--       listingKey = function(folder) return ... end,
--       -- Optional: for a book with no sidecar here, { status = "reading" |
--       -- "complete" | "abandoned", percent_finished = 0..1, finished_at = Unix
--       -- time or "YYYY-MM-DD", rating = 1..5 }, all optional, or nil. Never
--       -- written back. Keep it cheap; call statusChanged() on changes.
--       status = function(path) return { status = "complete" } end,
--       -- Optional: books read elsewhere, merged into the history on Home and
--       -- in the book switcher: { { file = path, time = Unix time }, ... }.
--       -- This device's entries win; books without a file need owns(). Return a
--       -- cached list; call statusChanged() on changes. "Remove from history"
--       -- hides an entry until it gets a later time.
--       history = function() return { ... } end,
--       -- Optional: a cover badge, { icon = absolute SVG or PNG path }, or nil.
--       -- Only one source's badge shows per cover, so badging books you don't
--       -- own may hide another's. Drawn in ZenOS's badge colours (see
--       -- common/source_badge.lua). Asked on every paint: keep it cheap; call
--       -- statusChanged() on changes. After an error, not asked until then.
--       -- name (optional; letters, digits, "_", "-", not starting with "_" or
--       -- "-") lets icon packs replace it: "<source id>.badge.<name>.svg"/.png.
--       badge = function(path) return { icon = "/path/to/cloud.svg", name = "cloud" } end,
--   })
--
-- Call changed() when a source's books change (with paths, also drops ZenOS's
-- cached covers and metadata for them), statusChanged() when only statuses,
-- history or badges do, and historyChanged(paths) after changing this device's
-- ReadHistory. Each refreshes ZenOS's open views. A source that errors is
-- skipped. Books whose path db_bookinfo already lists aren't added again.

local logger = require("common/zen_logger").new("book_sources")

local M = {}

local BUILTIN = {
    kindle = "common/book_sources_kindle",
}

local sources = {}  -- id -> source
local order = {}    -- ids, in registration order
local revision = 0
local status_revision = 0
local builtins_loaded = false
local loading_builtins = false
local home -- ZenOS's Home page module, once it has loaded (see setHome)
local change_listeners = {} -- see onChanged
-- Sources whose badge() failed: not asked again (it'd log on every paint) until
-- registered again or statusChanged().
local badge_failed = {} -- id -> true
local badge_name_warned = {} -- id -> true: its badge names can't be used

local function notify(paths, kind)
    paths = type(paths) == "table" and paths or nil
    for _i, listener in ipairs(change_listeners) do
        local ok, err = pcall(listener, paths, kind)
        if not ok then logger.warn("refreshing a view after a book source change failed", err) end
    end
end

-- A source came or went: its books, statuses, history and badges with it.
local function sources_changed()
    revision = revision + 1
    -- Built-in sources load on first use, maybe while a listing is built, and
    -- have no statuses, history or badges.
    notify(nil, loading_builtins and "books" or "sources")
end

local function load_builtins()
    if builtins_loaded then return end
    builtins_loaded = true
    loading_builtins = true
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
    loading_builtins = false
end

local function call(id, source, method, ...)
    local fn = source[method]
    if type(fn) ~= "function" then return nil end
    local ok, result = pcall(fn, ...)
    if ok then return result end
    logger.warn("book source failed", id, method, result)
    return nil
end

function M.register(id, source)
    if type(id) ~= "string" or id == "" or type(source) ~= "table"
            or type(source.books) ~= "function" then
        logger.warn("ignoring invalid book source", tostring(id))
        return false
    end
    load_builtins() -- built-in sources come first
    if not sources[id] then order[#order + 1] = id end
    sources[id] = source
    badge_failed[id] = nil
    sources_changed()
    return true
end

function M.unregister(id)
    if not sources[id] then return end
    sources[id] = nil
    badge_failed[id] = nil
    for i, other in ipairs(order) do
        if other == id then table.remove(order, i) break end
    end
    sources_changed()
end

local function drop_cached_covers(paths)
    local decode = package.loaded["common/cover_decode_cache"]
    local render = package.loaded["common/cover_render_cache"]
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

--- For ZenOS's views: listener(paths, kind), kind "books", "status",
-- "history" or "sources" (one was registered or removed); nil paths: any book
-- may have changed. Listeners should refresh on the next tick, once for any
-- number of reports.
function M.onChanged(listener)
    if type(listener) == "function" then change_listeners[#change_listeners + 1] = listener end
end

--- Marks every source's books as changed and refreshes open views. With paths
-- (metadata or cover changed, file came or went), drops their cached covers.
function M.changed(paths)
    revision = revision + 1
    if type(paths) == "table" then drop_cached_covers(paths) end
    notify(paths, "books")
end

--- Changes whenever a source is registered, removed or reports a change.
function M.revision()
    load_builtins()
    return revision
end

--- Marks statuses, history and badges as changed and refreshes open views.
function M.statusChanged()
    status_revision = status_revision + 1
    badge_failed = {} -- ask the ones that failed again
    notify(nil, "status")
end

--- This device's ReadHistory changed outside KOReader's own reading (e.g. a
-- sync): Home reloads it and drops its cache for these books (paths may be nil).
function M.historyChanged(paths)
    notify(paths, "history")
end

--- True when ZenOS's Home is the page shown, or about to be (startup on Home
-- hides the file browser behind it).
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

--- Internal: Home registers its isActiveOnTop() for isHomeOnTop().
function M.setHome(api)
    home = type(api) == "table" and api or nil
end

--- Changes whenever revision() does or a source reports a status change.
function M.statusRevision()
    return M.revision() + status_revision
end

-- ---- metadata edits ---------------------------------------------------
-- Setting: sources' books known to have custom metadata (path -> true). books()
-- reads only these sidecars, rather than stat one per book.
local EDITED_KEY = "zen_book_sources_edited"
-- Fields an edit may override.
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

-- The custom fields in a book's sidecar, or nil.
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

--- True when a source owns this path (see owns in the contract above).
function M.owns(path)
    return owner(path) ~= nil
end

--- True when a source owns this path and there is no file at it.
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

-- Each source's owned books: { [id] = { [folder] = { book, ... } } }, built on
-- first use after a revision, so listings don't go through every book.
local folder_index = { revision = nil, by_source = {} }

local function books_by_folder(id, source)
    if folder_index.revision ~= revision then
        folder_index = { revision = revision, by_source = {} }
    end
    local index = folder_index.by_source[id]
    if index then return index end
    index = {}
    local books = call(id, source, "books")
    -- Don't cache a failure: the next listing asks again.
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

--- The library sources' owned books in folders ({ [path] = true } or a
-- function(folder)), less those in present ({ [path] = true }, the files the
-- scan found): { { file, name, folder, attr }, ... }, attr like lfs attributes
-- (a new table each time, zero where the book gives none).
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

-- File search ---------------------------------------------------------------

-- Folders KOReader's file search never walks (FileSearcher:getList).
local SEARCH_SKIPPED_FOLDERS = {
    ["/dev"] = true, ["/proc"] = true, ["/sys"] = true, ["/mnt/base-us"] = true,
}

-- True when FileSearcher:getList would walk folder in a search of root.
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

-- The search text as FileSearcher:getList passes it to isFileMatch: lowercase,
-- with wildcards made Lua patterns unless "Use patterns" is off (use_patterns
-- is nil in KOReader v2026.07 and earlier, which always does).
local function search_query(searcher, text)
    if text == "*" then return text end
    local ok, util = pcall(require, "util")
    text = ok and type(util.stringLower) == "function" and util.stringLower(text) or text:lower()
    if searcher.use_patterns ~= false then
        text = text:gsub("%.", "%%%."):gsub("%*", "%.%*"):gsub("%?", "%.")
    end
    return text
end

--- The library sources' books a file search of root finds, for ZenOS to add to
-- FileSearcher:getList's: { { name, fullpath, attr }, ... }. root has no
-- trailing "/"; found ({ [path] = true }) is what getList found.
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
    -- No content search: there may be no file to open. And don't count these
    -- books in "N books have been skipped": they have metadata.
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

--- Builds the folder index now, e.g. for file search's subprocess to inherit.
function M.prepareFolderIndex()
    M.booksWithoutFile(function() return false end)
end

--- True when path may be selected in select mode, whose actions need a file.
function M.selectable(path)
    return not M.ownsWithoutFile(path)
end

-- Keeps books without a file out of a selection table, however they're added.
local selection_guard = {
    __newindex = function(selection, path, value)
        -- False too: once a key is present, assignments skip __newindex.
        if value ~= nil and type(path) == "string" and not M.selectable(path) then return end
        rawset(selection, path, value)
    end,
}

--- Guards a selection table (FileManager.selected_files) and returns it.
function M.guardSelection(selection)
    if type(selection) == "table" and getmetatable(selection) == nil then
        for path in pairs(selection) do
            if type(path) == "string" and not M.selectable(path) then selection[path] = nil end
        end
        setmetatable(selection, selection_guard)
    end
    return selection
end

--- Guards the selections of the file browser and file search; "Select all"
-- leaves books without a file unselected and undimmed. Collections' select mode
-- is left alone: it acts on collections.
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
                -- "Select all" dims every file: undim those the guard left out.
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

-- The library source owning path, if any.
local function library_owner(path)
    if type(path) ~= "string" then return nil end
    load_builtins()
    for _i, id in ipairs(order) do
        local source = sources[id]
        if source.library == true and call(id, source, "owns", path) == true then return id end
    end
end

--- True when a library source owns path, so there's no file to look up (a miss
-- in a big FAT folder costs about 1 ms on a Kobo).
function M.isLibraryBook(path)
    return library_owner(path) ~= nil
end

-- The source handlers running now ("open", "showContextMenu"): their own calls
-- to the wrapped functions get ZenOS's behaviour.
local handling = {}

-- Tapping a cover shows ZenOS's opening banner, but a source may open something
-- else (e.g. a details page).
local function cancel_opening_banner()
    local cancel = rawget(_G, "__ZEN_UI_CANCEL_OPENING_BANNER")
    if type(cancel) == "function" then pcall(cancel) end
end

--- Opens a source's book; true when a source handled it. False while an open
-- handler runs, so the files it opens open as usual.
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

--- Long-press on a source's book; true when a source handled it. False while a
-- handler runs, so it can show ZenOS's own dialog.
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

-- The sources' own metadata for a book, without edits. Second result: true when
-- nil may not mean no source gives it (bookInfo failed or is already running).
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

-- Adds a book whose custom metadata was never announced to EDITED_KEY; returns
-- the edited list. Looks once per book per session, and only when its cover is
-- asked for, so sorting or searching a listing doesn't stat sidecars.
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
        -- Rebuild groupings; no notify, as a view is drawing the book now.
        revision = revision + 1
        return kept
    end
    return edited
end

--- CoverBrowser metadata from the source that has it, with edits, or nil.
function M.bookInfo(path, get_cover)
    local info = source_book_info(path, get_cover)
    if not info then return nil end
    return with_edits(path, info, get_cover and discover_edits(path) or edited_books())
end

--- True when a source gives this book's metadata, so ZenOS's editor saves to the
-- sidecar. Also when bookInfo failed, so edits never end up in a source's file.
function M.suppliesMetadata(path)
    local info, failed = source_book_info(path, false)
    return info ~= nil or failed == true
end

--- Call when a book's custom metadata was written or cleared. Returns true when
-- a source gives the book's metadata.
function M.customMetadataChanged(path)
    if not M.suppliesMetadata(path) then return false end
    local settings = reader_settings()
    if settings then
        -- Keep the others, even if their sidecar can't be found right now.
        local kept = {}
        for book in pairs(edited_books()) do kept[book] = true end
        kept[path] = custom_metadata_file(path) and true or nil
        settings:saveSetting(EDITED_KEY, kept)
    end
    M.changed({ path })
    return true
end

--- A book was edited in ZenOS's metadata editor (see customMetadataChanged).
function M.metadataEdited(path)
    return M.customMetadataChanged(path)
end

local STATUSES = { reading = true, complete = true, abandoned = true }

-- finished_at as "YYYY-MM-DD", like a sidecar's summary.modified.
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

--- Reading status from the first source that knows the book: { status,
-- percent_finished, finished_at, rating }, with one of the first two, or nil.
function M.status(path)
    local known = known_status(path)
    if known and (known.status or known.percent_finished) then return known end
end

--- The cover badge from the first source that gives one for this path:
-- { icon = path, name = icon pack name or nil }, or nil.
function M.badge(path)
    if type(path) ~= "string" or path == "" then return nil end
    for _i, id in ipairs(order) do
        local source = sources[id]
        if type(source.badge) == "function" and not badge_failed[id] then
            local ok, result = pcall(source.badge, path)
            if not ok then
                badge_failed[id] = true
                logger.warn("book source failed; its badges are off until it reports a change",
                    id, "badge", result)
            elseif type(result) == "table" and type(result.icon) == "string" and result.icon ~= "" then
                local badge = { icon = result.icon }
                -- Prefixed with the source's id to avoid clashes. The whole must be
                -- a valid icon pack name (see common/icon_packs.lua).
                if type(result.name) == "string" and result.name:match("^[%w][%w_-]*$") then
                    local name = id .. ".badge." .. result.name
                    if name:match("^[%w][%w._-]*$") and #name <= 128 then
                        badge.name = name
                    elseif not badge_name_warned[id] then
                        badge_name_warned[id] = true
                        logger.warn("book source's badges can't be replaced by icon packs:"
                            .. " not a valid icon name", name)
                    end
                end
                return badge
            end
        end
    end
end

--- Star rating (1..5) from the first source that knows the book, or nil.
function M.rating(path)
    local known = known_status(path)
    return known and known.rating
end

-- Setting: source history entries the user removed (path -> entry time).
local DISMISSED_KEY = "zen_book_sources_dismissed_history"

local function dismissed_history()
    local settings = reader_settings()
    local dismissed = settings and settings:readSetting(DISMISSED_KEY)
    return type(dismissed) == "table" and dismissed or {}
end

--- The sources' history without removed entries: { { file, time }, ... }, newest
-- first, one per book (from the first source that has it).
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

--- hist (ReadHistory.hist) with the sources' history merged in; its own entries
-- win. Returns hist itself when the sources have none.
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

--- Hides a book's source history entry until a source gives it a later time.
-- Returns true when there was one.
function M.dismissHistory(path)
    if type(path) ~= "string" or path == "" then return false end
    local time
    for _i, entry in ipairs(M.history()) do
        if entry.file == path then time = entry.time break end
    end
    local settings = reader_settings()
    if not (time and settings) then return false end
    local dismissed = dismissed_history()
    -- Drop entries no longer listed, unless a source failed (it may have them).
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

-- The bookinfo fields getDocProps() returns.
local DOC_PROPS = { "pages", "title", "authors", "series", "series_index",
    "language", "keywords", "description" }

--- getDocProps() fields, with edits and display_title, for a source's book, or
-- nil. Set on listed items without a file, which have no database row to read.
function M.docProps(path)
    local info = M.bookInfo(path, false)
    if type(info) ~= "table" then return nil end
    local props = {}
    for _i, key in ipairs(DOC_PROPS) do props[key] = info[key] end
    props.display_title = props.title
        or ((path:match("[^/]+$") or path):gsub("%.[^.]*$", ""))
    return props
end

--- Routes CoverBrowser's getBookInfo() and getDocProps() through the sources.
-- Install before ZenOS's own wrappers, so those see sources' books too.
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
            -- No database query for library books: costly when sorting a folder.
            local props = not (info and library_owner(filepath))
                and orig_getDocProps(self, filepath, ...) or nil
            if not info then return props end
            -- Keep CoverBrowser's fields where the source gives none.
            props = type(props) == "table" and props or {}
            for _i, key in ipairs(DOC_PROPS) do
                if info[key] ~= nil then props[key] = info[key] end
            end
            return props
        end
    end
    return true
end

--- The sources' listing keys for a folder's cached listing ("" when none).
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
