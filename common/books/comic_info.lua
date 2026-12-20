-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Embedded ComicInfo.xml metadata for cbz; MuPDF reports none for comic archives.
---@class ZenComicInfo
local M = {}

local MAX_XML_BYTES = 1024 * 1024

local trim = require("common/core/utils").trim

local function field(xml, tag)
    local value = xml:match("<" .. tag .. "%s*>(.-)</" .. tag .. ">")
    if not value then return nil end
    value = trim(require("util").htmlEntitiesToUtf8((value:gsub("<!%[CDATA%[(.-)%]%]>", "%1"))))
    return value ~= "" and value or nil
end

-- ComicInfo lists are comma separated; KOReader keeps one entry per line.
local function lines(value, more)
    local seen, out = {}, {}
    for entry in ((value or "") .. "," .. (more or "")):gmatch("[^,]+") do
        entry = trim(entry)
        if entry ~= "" and not seen[entry] then
            seen[entry] = true
            out[#out + 1] = entry
        end
    end
    return out[1] and table.concat(out, "\n") or nil
end

---@param xml string
---@return table
function M.parse(xml)
    local series = field(xml, "Series")
    local number = (field(xml, "Number") or field(xml, "Volume") or ""):match("^%d+%.?%d*$")
    return {
        title = field(xml, "Title"),
        authors = lines(field(xml, "Writer") or field(xml, "Penciller")),
        -- Document:getProps splits "Name #N" back into series and series_index.
        series = series and number and (series .. " #" .. number) or series,
        language = field(xml, "LanguageISO"),
        keywords = lines(field(xml, "Genre"), field(xml, "Tags")),
        description = field(xml, "Summary"),
    }
end

---@param file string
---@return table?
function M.read(file)
    local ok_archiver, Archiver = pcall(require, "ffi/archiver")
    if not ok_archiver then return nil end
    local reader = Archiver.Reader:new()
    if not reader:open(file) then return nil end
    local ok, xml = pcall(function()
        for entry in reader:iterate() do
            if entry.mode == "file" and entry.path:lower():match("[^/]*$") == "comicinfo.xml"
                    and tonumber(entry.size) <= MAX_XML_BYTES then
                return reader:extractToMemory(entry.index)
            end
        end
    end)
    pcall(reader.close, reader)
    return ok and xml and M.parse(xml) or nil
end

-- Cached comics keep the metadata they were read with; drop them so they re-index.
---@return boolean
function M.resetCache()
    return pcall(function()
        local manager = require("bookinfomanager")
        require("common/data/docprops_cache").withDB(function(db)
            db:exec("DELETE FROM doc_props_cache WHERE cache_key LIKE '%.cbz%'")
        end)
        local FileChooser = package.loaded["ui/widget/filechooser"]
        if FileChooser and FileChooser._zen_clear_item_table_cache then
            local FileManager = package.loaded["apps/filemanager/filemanager"]
            local fm = FileManager and FileManager.instance
            FileChooser._zen_clear_item_table_cache(fm and fm.file_chooser or FileChooser)
        end
        manager:terminateBackgroundJobs() -- a running batch still has the old setting
        manager:openDbConnection()
        -- has_meta can't narrow this: KOReader sets it on every indexed book.
        manager.db_conn:exec("DELETE FROM bookinfo WHERE filename LIKE '%.cbz'")
    end)
end

---@param plugin ZenPlugin
function M.install(plugin)
    require("common/core/on_require").whenLoaded("document/pdfdocument", function()
        local PdfDocument = require("document/pdfdocument")
        if PdfDocument._zen_comic_info then return end
        PdfDocument._zen_comic_info = true
        -- Subclasses with their own getDocumentProps (Rakuyomi) keep it.
        local orig_getDocumentProps = PdfDocument.getDocumentProps
        function PdfDocument:getDocumentProps()
            local props = orig_getDocumentProps(self)
            if type(self.file) == "string" and self.file:lower():sub(-4) == ".cbz"
                    and plugin.config.metadata.comic_info ~= false then
                for key, value in pairs(M.read(self.file) or {}) do props[key] = value end
            end
            return props
        end
    end)

    -- Comics cached before ComicInfo support hold no metadata.
    local meta = plugin and plugin.config and plugin.config._meta
    if not meta or meta.comic_info_cache_migrated then return end
    if M.resetCache() then
        meta.comic_info_cache_migrated = true
        plugin:saveConfig()
    end
end

return M
