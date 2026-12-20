-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

local State = require("common/core/state")
local M = {}
local OptionalProvider = require("common/core/optional_provider")

local Geom

local action_tabs_close_library = {
    continue = true,
    search = true,
    calibre_search = true,
    stats = true,
    exit = true,
}

local manga_source_tabs = setmetatable({}, { __mode = "k" }) -- Session state, never persisted with manga metadata.
-- Shared with the parts; FileManager, UIManager, logger and zen_plugin are set by apply.
local ctx = { manga_source_tabs = manga_source_tabs }

local function live_plugin()
    local filemanager = package.loaded["apps/filemanager/filemanager"]
    local instance = filemanager and filemanager.instance
    if type(instance) == "table" and type(instance.rakuyomi) == "table" then
        return instance.rakuyomi
    end
end

local function loaded_plugin()
    local ok_loader, loader = pcall(require, "pluginloader")
    if not ok_loader or not loader then return nil end

    local loaded = loader.loaded_plugins
    if type(loaded) == "table" and type(loaded.rakuyomi) == "table" then
        return loaded.rakuyomi
    end

    if type(loader.getPluginInstance) == "function" then
        local ok_plugin, plugin = pcall(loader.getPluginInstance, loader, "rakuyomi")
        if ok_plugin and type(plugin) == "table" then
            return plugin
        end
    end
end

function M.is_available()
    return live_plugin() ~= nil or loaded_plugin() ~= nil
end

local function get_zen_config()
    local plugin = ctx.zen_plugin
    if plugin and type(plugin.config) == "table" then
        return plugin.config
    end

    return require("config/manager").get()
end

local function is_library_view(widget)
    return widget and widget.name == "library_view"
end

local function find_recent_series(file)
    local config = get_zen_config()
    local recent = config and config.rakuyomi and config.rakuyomi.recent_series or {}
    for _i, series in ipairs(recent) do
        if series.file == file then return series end
    end
end

local function is_chapter_listing(widget)
    return widget and widget.name == "chapter_listing"
end

local function close_top_chapter_listing()
    local stack = ctx.UIManager._window_stack
    local top = type(stack) == "table" and stack[#stack]
    local widget = top and top.widget
    if is_chapter_listing(widget) then
        ctx.UIManager:close(widget)
    end
end

local function open_on_manga_exit_enabled()
    local config = get_zen_config()
    return config and config.rakuyomi and config.rakuyomi.open_on_manga_exit == true
end

local function return_to_chapter_list_on_exit_enabled()
    local config = get_zen_config()
    local rakuyomi = config and config.rakuyomi
    if type(rakuyomi) ~= "table" then return true end
    if rakuyomi.return_to_chapter_list_on_exit ~= nil then
        return rakuyomi.return_to_chapter_list_on_exit ~= false
    end
    if rakuyomi.return_to_chapter_list_on_reader_exit ~= nil then
        return rakuyomi.return_to_chapter_list_on_reader_exit ~= false
    end
    return true
end

function M.isLibraryView(widget)
    return is_library_view(widget)
end

function M.isScrollBarMenu(widget)
    local name = widget and widget.name
    return name == "available_sources_listing"
        or name == "chapter_listing"
        or name == "installed_sources_listing"
        or name == "library_view"
        or name == "manga_search_results"
        or name == "notification_view"
end

function M.getStandaloneTabId(widget)
    if is_library_view(widget) then
        return "manga"
    end
end

function M.shouldCloseBeforeActionTab(widget, tab_id)
    return is_library_view(widget)
        and (action_tabs_close_library[tab_id] == true
            or type(tab_id) == "string" and tab_id:sub(1, 3) == "ct_")
end

local function normalize_path(path)
    if type(path) ~= "string" or path == "" then return nil end
    return require("common/core/paths").normPath((path:gsub("/+$", "")))
end

local function path_is_inside(path, directory)
    path = normalize_path(path)
    directory = normalize_path(directory)

    if not (path and directory) then return false end

    local dir_prefix = directory
    if dir_prefix:sub(-1) ~= "/" then
        dir_prefix = dir_prefix .. "/"
    end

    if path:sub(1, #dir_prefix) ~= dir_prefix then
        return false
    end

    local remainder = path:sub(#dir_prefix + 1)
    return remainder ~= "" and not remainder:find("/")
end

local function get_data_dir()
    local DataStorage = require("datastorage")
    return DataStorage:getFullDataDir() or DataStorage:getDataDir()
end

local function absolute_data_path(path)
    if type(path) ~= "string" or path == "" or path:sub(1, 1) == "/" then
        return path
    end
    path = path:gsub("^%./", "")
    return get_data_dir() .. "/" .. path
end

local storage_path_loaded = false
local storage_path_cache

local function get_storage_path()
    if storage_path_loaded then
        return storage_path_cache
    end
    storage_path_loaded = true
    local home = get_data_dir() .. "/rakuyomi"
    local storage = home .. "/downloads"
    local content = require("util").readFromFile(home .. "/settings.json", "rb")
    if content then
        local ok_json, rapidjson = pcall(require, "rapidjson")
        local ok_decode, settings = false, nil
        if ok_json then
            ok_decode, settings = pcall(rapidjson.decode, content)
        end
        if ok_decode and type(settings) == "table"
                and type(settings.storage_path) == "string"
                and settings.storage_path ~= "" then
            storage = absolute_data_path(settings.storage_path)
        end
    end
    storage_path_cache = normalize_path(storage)
    return storage_path_cache
end

function M.isTmpfsChapterFile(path)
    if type(path) ~= "string" then return false end
    local storage = get_storage_path()
    return path_is_inside(path, (storage:match("^(.*)/[^/]+$") or storage) .. "/tmpfs")
end

local origin_metadata_cache = {}

local function read_zip_comment(path)
    local file = io.open(path, "rb")
    if not file then return nil end

    local size = file:seek("end")
    if not size or size <= 0 then
        file:close()
        return nil
    end

    local read_size = math.min(size, 65535 + 22)
    file:seek("set", size - read_size)
    local data = file:read(read_size)
    file:close()
    if not data then return nil end

    for pos = read_size - 21, 1, -1 do
        if data:sub(pos, pos + 3) == "PK\005\006" then
            local len_low = data:byte(pos + 20) or 0
            local len_high = data:byte(pos + 21) or 0
            local comment_len = len_low + len_high * 256
            if pos + 21 + comment_len == read_size and comment_len > 0 then
                return data:sub(pos + 22, pos + 21 + comment_len)
            end
        end
    end
end

local function has_origin_metadata(path)
    if origin_metadata_cache[path] ~= nil then
        return origin_metadata_cache[path]
    end

    local comment = read_zip_comment(path)
    local has_origin = type(comment) == "string"
        and comment:find('"chapter_id"', 1, true) ~= nil
        and comment:find('"manga_id"', 1, true) ~= nil
        and comment:find('"source_id"', 1, true) ~= nil
    origin_metadata_cache[path] = has_origin
    return has_origin
end

-- Rakuyomi's storage_path is user-configurable and may be pointed at the
-- KOReader library folder itself. In that case every book in the library sits
-- "inside storage", so path containment proves nothing -- fall back to the
-- authoritative zip-comment origin check instead.
local function storage_shadows_library()
    local home = normalize_path(require("common/core/paths").getHomeDir())
    if not home then return false end
    return home == get_storage_path()
end

function M.isChapterFile(path)
    if type(path) ~= "string" then
        return false
    end

    local storage = get_storage_path()
    local in_storage = not storage_shadows_library()
        and path_is_inside(path, storage) == true
    local has_origin = in_storage or has_origin_metadata(path)
    return has_origin
end

function M.getMetadataProvider(path)
    if type(path) ~= "string" or path:lower():sub(-4) ~= ".cbz"
            or not M.isChapterFile(path) then
        return nil
    end

    local ok_cbz, CbzDocument = pcall(require, "extensions/CbzDocument")
    if ok_cbz and type(CbzDocument) == "table" then
        return CbzDocument
    end
end

function M.installMetadataIntegration()
    local ok_bim, BookInfoManager = pcall(require, "bookinfomanager")
    local ok_registry, DocumentRegistry = pcall(require, "document/documentregistry")
    if not (ok_bim and ok_registry)
            or type(BookInfoManager) ~= "table"
            or type(BookInfoManager.extractBookInfo) ~= "function"
            or type(DocumentRegistry) ~= "table"
            or type(DocumentRegistry.getProvider) ~= "function" then
        return false
    end
    if BookInfoManager._zen_rakuyomi_metadata_patched then
        return true
    end

    local BookInfo = require("apps/filemanager/filemanagerbookinfo")
    local DocSettings = require("docsettings")
    local orig_getCoverImage = BookInfo.getCoverImage
    function BookInfo:getCoverImage(document, file, force_orig)
        local filepath = file or document and document.file
        local cover_path = not force_orig and M.getSeriesCoverPath(filepath)
        if cover_path and not DocSettings:findCustomCoverFile(filepath) then
            local cover = require("common/books/cover_utils").loadExplicitCover(cover_path)
            if cover then return cover.data end
        end
        return orig_getCoverImage(self, document, file, force_orig)
    end

    local orig_extractBookInfo = BookInfoManager.extractBookInfo
    function BookInfoManager:extractBookInfo(filepath, ...)
        local provider = M.getMetadataProvider(filepath)
        if not provider then
            return orig_extractBookInfo(self, filepath, ...)
        end

        local orig_getProvider = DocumentRegistry.getProvider
        DocumentRegistry.getProvider = function(registry, file, ...)
            if file == filepath then
                return provider
            end
            return orig_getProvider(registry, file, ...)
        end
        local ok_extract, result = pcall(orig_extractBookInfo, self, filepath, ...)
        DocumentRegistry.getProvider = orig_getProvider
        if not ok_extract then
            error(result, 0)
        end
        return result
    end

    local orig_getBookInfo = BookInfoManager.getBookInfo
    if type(orig_getBookInfo) == "function"
            and type(BookInfoManager.deleteBookInfo) == "function" then
        local checked_cache_rows = {}
        function BookInfoManager:getBookInfo(filepath, get_cover, ...)
            local recent = find_recent_series(filepath)
            local cover_path = M.getSeriesCoverPath(filepath)
            if cover_path and DocSettings:findCustomCoverFile(filepath) then cover_path = nil end
            local bookinfo = orig_getBookInfo(self, filepath, not cover_path and get_cover, ...)
            if recent then bookinfo = bookinfo or {} end
            if bookinfo and not recent and not bookinfo.title and not checked_cache_rows[filepath]
                    and M.getMetadataProvider(filepath) then
                checked_cache_rows[filepath] = true
                self:deleteBookInfo(filepath)
                return nil
            end
            if bookinfo and cover_path and not bookinfo.ignore_cover then
                if get_cover then
                    local cover = require("common/books/cover_utils").loadExplicitCover(
                        cover_path, bookinfo.cover_w, bookinfo.cover_h)
                    if not cover then
                        bookinfo = orig_getBookInfo(self, filepath, get_cover, ...) or (recent and {})
                        cover_path = nil
                    else
                        bookinfo.cover_bb = cover.data
                        bookinfo.cover_w, bookinfo.cover_h = cover.w, cover.h
                        bookinfo.cover_sizetag = cover.w .. "x" .. cover.h
                    end
                end
                if cover_path then bookinfo.has_cover, bookinfo.cover_fetched = "Y", "Y" end
            end
            if recent then
                local book = OptionalProvider.call(M, "getRecentBook", recent, true) or {}
                if not bookinfo.ignore_meta then
                    for _i, key in ipairs({ "title", "authors", "series", "series_index", "chapter_label",
                            "keywords", "description", "language" }) do
                        if book[key] ~= nil and book[key] ~= "" then bookinfo[key] = book[key] end
                    end
                end
                bookinfo.pages = bookinfo.pages or book.pages
            end
            return bookinfo
        end
    end

    BookInfoManager._zen_rakuyomi_metadata_patched = true
    return true
end

function M.onStandaloneNavbarInjected(widget, exit_target_predicate)
    if not is_library_view(widget) then return end
    M.installCloseGuard(exit_target_predicate)
end

function M.refreshAfterResize(widget)
    if is_library_view(widget) and type(widget.updateItems) == "function"
            and widget.item_group and widget.content_group then
        widget:updateItems(widget.itemnumber)
        return true
    end
    return false
end

function M.configureScrollBarFooter(widget)
    if not M.isScrollBarMenu(widget) or not widget.page_return_arrow then
        return false
    end
    widget.onReturn = false
    widget.page_return_arrow:hide()
    widget.page_return_arrow.show = function() end
    widget.page_return_arrow.showHide = function() end
    widget.page_return_arrow.callback = nil
    widget.page_return_arrow.hold_callback = nil
    widget.page_return_arrow.dimen = Geom:new{ w = 0, h = 0 }
    widget.page_return_arrow.getSize = function()
        return widget.page_return_arrow.dimen
    end
    return true
end

ctx.live_plugin, ctx.loaded_plugin, ctx.get_zen_config = live_plugin, loaded_plugin, get_zen_config
ctx.is_library_view, ctx.find_recent_series = is_library_view, find_recent_series
ctx.close_top_chapter_listing = close_top_chapter_listing
ctx.open_on_manga_exit_enabled = open_on_manga_exit_enabled
ctx.return_to_chapter_list_on_exit_enabled = return_to_chapter_list_on_exit_enabled
ctx.get_storage_path, ctx.read_zip_comment = get_storage_path, read_zip_comment

-- The entry loads at boot for everyone (is_available); each part loads on its first call.
local parts = {}
local function part(name)
    parts[name] = parts[name] or require("modules/library/integrations/rakuyomi/" .. name)(M, ctx)
    return parts[name]
end
ctx.part = part

function M.getSeriesCoverPath(path)
    if type(path) ~= "string" or path:lower():sub(-4) ~= ".cbz" then return nil end
    return part("covers").getSeriesCoverPath(path)
end

function M.getMetadata(path)
    local CbzDocument = M.getMetadataProvider(path)
    if not CbzDocument then return nil end
    return part("covers").getMetadata(path, CbzDocument)
end

function M.getRecentSeries(history)
    if not M.is_available() then return {} end
    return part("recent").getRecentSeries(history)
end

function M.getRecentBook(recent, metadata_only) return part("recent").getRecentBook(recent, metadata_only) end
function M.loadRecentDetails(file) return part("recent").loadRecentDetails(file) end
function M.resumeRecentSeries(file) return part("recent").resumeRecentSeries(file) end

function M.onEndOfBook(ui)
    local path = ui and ui.document and ui.document.file
    if not M.getMetadataProvider(path) then return false end
    return part("reader").onEndOfBook(ui, path)
end

function M.openLibraryView(options) return part("navigation").openLibraryView(options) end
function M.openChapterListingFromFile(filepath, hide_top_close)
    return part("navigation").openChapterListingFromFile(filepath, hide_top_close)
end
function M.closeLibraryView(widget) return part("navigation").closeLibraryView(widget) end
function M.installCloseGuard(exit_target_predicate) part("navigation").installCloseGuard(exit_target_predicate) end

function M.installShowReaderCapture() part("reader").installShowReaderCapture() end
function M.installReaderReturnPatch() part("reader").installReaderReturnPatch() end
function M.installResumePatch() part("reader").installResumePatch() end
function M.installReadingDirectionPatch() part("reader").installReadingDirectionPatch() end
function M.installLoadingDialogPatch() part("reader").installLoadingDialogPatch() end
function M.installChapterOpenPatch() part("reader").installChapterOpenPatch() end

---@param plugin ZenPlugin
function M.apply(plugin)
    if State.rakuyomi == M then
        return
    end

    ctx.FileManager = require("apps/filemanager/filemanager")
    Geom = require("ui/geometry")
    ctx.UIManager = require("ui/uimanager")
    ctx.logger = require("common/core/zen_logger").new("rakuyomi")

    ctx.zen_plugin = plugin
    State.rakuyomi = M
    M.installShowReaderCapture()
    M.installReaderReturnPatch()
    M.installResumePatch()
    M.installReadingDirectionPatch()
    M.installLoadingDialogPatch()
    M.installChapterOpenPatch()
end

return M
