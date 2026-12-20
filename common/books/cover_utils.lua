-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

local BD = require("ui/bidi")
local _ = require("gettext")
local DecodeCache = require("common/data/cover_decode_cache")
local RenderCache = require("common/data/cover_render_cache")
local FolderCoverFiles = require("common/books/folder_cover_files")
local lfs = require("libs/libkoreader-lfs")
local now = require("common/core/zen_logger").now

---@class ZenCoverUtils
local CoverUtils = {}
do
    local ok, Device = pcall(require, "device")
    local screen = ok and Device and Device.screen
    local scaled = screen and type(screen.scaleBySize) == "function"
        and screen:scaleBySize(1)
    CoverUtils.BORDER_SIZE = scaled or 2
end

-- Max list items per page that still render legible covers, enforced wherever the setting was changed
-- (ZenOS, KOReader's CoverBrowser, legacy saves).
CoverUtils.MAX_FILES_PER_PAGE = 12

-- Stack folder covers: at most 3 books, each this share of the preview box.
CoverUtils.STACK_MAX = 3
CoverUtils.STACK_SCALE = 0.8

-- Read files_per_page, clamp to MAX, and self-heal the persisted setting
-- if it was saved too high (e.g. by KOReader's own spinner). Returns the
-- clamped value, or nil if unset (let ListMenu compute its default).
---@return number?
function CoverUtils.getFilesPerPage()
    local ok, BookInfoManager = pcall(require, "bookinfomanager")
    if not ok then return nil end
    local v = BookInfoManager:getSetting("files_per_page")
    if not v then return nil end
    if v > CoverUtils.MAX_FILES_PER_PAGE then
        v = CoverUtils.MAX_FILES_PER_PAGE
        BookInfoManager:saveSetting("files_per_page", v)
        local ok_fc, FileChooser = pcall(require, "ui/widget/filechooser")
        if ok_fc and FileChooser then FileChooser.files_per_page = v end
        -- Also clamp the live file_chooser instance if one already exists,
        -- so an in-flight render uses the capped value (not its own stale field).
        local ok_fm, FM = pcall(require, "apps/filemanager/filemanager")
        local fm = ok_fm and FM and FM.instance
        if fm and fm.file_chooser then fm.file_chooser.files_per_page = v end
    end
    return v
end

---@param fn function
---@param name string
---@return any
function CoverUtils.getUpvalue(fn, name)
    if type(fn) ~= "function" then return nil end
    for i = 1, 64 do
        local upname, value = debug.getupvalue(fn, i)
        if not upname then break end
        if upname == name then return value end
    end
end

-- Cover mode (gallery / stack / normal).
---@return string
---@return integer
---@return boolean
function CoverUtils.getMode()
    local cfg = require("config/manager").get()
    local fbc = type(cfg) == "table" and cfg.browser_folder_cover or nil
    local mode = type(fbc) == "table" and fbc.cover_mode or "normal"
    if mode == "gallery" then
        return "gallery", 4, true
    elseif mode == "stack" then
        return "stack", CoverUtils.STACK_MAX, true
    elseif mode == "none" then
        return "none", 0, false
    else
        return "normal", 1, false
    end
end

---@return number
function CoverUtils.getRatio()
    local cfg = require("config/manager").get()
    local ratio_str = type(cfg) == "table" and cfg.uniform_cover_ratio or "2:3"
    local num, den = ratio_str:match("(%d+):(%d+)")
    return (tonumber(num) or 2) / (tonumber(den) or 3)
end

---@param max_w number
---@param max_h number
---@return number
---@return number
function CoverUtils.calcDims(max_w, max_h)
    local ratio = CoverUtils.getRatio()
    if max_h * ratio <= max_w then
        return math.floor(max_h * ratio), max_h
    else
        return max_w, math.floor(max_w / ratio)
    end
end

---@param mode string
---@param max_w? number
---@param max_h? number
---@param cover_count? number
---@param slot? number
---@return number?
---@return number?
function CoverUtils.getFolderPreviewBounds(mode, max_w, max_h, cover_count, slot)
    max_w, max_h = tonumber(max_w), tonumber(max_h)
    if not max_w or max_w < 1 or not max_h or max_h < 1 then return nil end
    local portrait_w, portrait_h = CoverUtils.calcDims(max_w, max_h)
    if mode == "gallery" and (tonumber(cover_count) or 0) > 1 then
        slot = tonumber(slot) or 1
        local left_w = math.floor((portrait_w - 1) / 2)
        local top_h = math.floor((portrait_h - 1) / 2)
        local cell_w = (slot == 2 or slot == 4) and portrait_w - 1 - left_w or left_w
        local cell_h = slot > 2 and portrait_h - 1 - top_h or top_h
        return math.max(1, cell_w), math.max(1, cell_h)
    end
    if mode == "stack" and (tonumber(cover_count) or 0) > 1 then
        local book_w = math.max(1, math.floor(portrait_w * CoverUtils.STACK_SCALE))
        local book_h = math.max(1, math.floor(book_w * portrait_h / portrait_w))
        return book_w, book_h
    end
    return portrait_w, portrait_h
end

---@param max_w number
---@param max_h number
---@param source_w? number
---@param source_h? number
---@return number
---@return number
function CoverUtils.fitDims(max_w, max_h, source_w, source_h)
    source_w, source_h = tonumber(source_w), tonumber(source_h)
    if not source_w or source_w <= 0 or not source_h or source_h <= 0 then
        return CoverUtils.calcDims(max_w, max_h)
    end
    local scale = math.min(max_w / source_w, max_h / source_h)
    return math.max(1, math.floor(source_w * scale + 0.5)),
        math.max(1, math.floor(source_h * scale + 0.5))
end

---@param source? string
---@return string
function CoverUtils.getEmptyPlaceholderText(source)
    if source == "recently_read" then
        return _("Start reading a book to fill this space.")
    elseif source == "to_be_read" then
        return _("No TBR books found")
    elseif source == "custom_featured" or source == "custom_strip" then
        return _("No books found in the selected folder")
    end
    return _("No books found")
end

---@param path string
---@param max_w? number
---@param max_h? number
---@return table?
function CoverUtils.loadExplicitCover(path, max_w, max_h)
    max_w, max_h = tonumber(max_w), tonumber(max_h)
    if not max_w or max_w < 1 or not max_h or max_h < 1 then
        max_w, max_h = nil, nil
    end
    local ok_attr, attr = pcall(lfs.attributes, path)
    local signature = ok_attr and type(attr) == "table" and attr.mode == "file"
        and table.concat({
            tostring(attr.modification), tostring(attr.change), tostring(attr.size),
        }, "\31") or nil
    local key = table.concat({
        "zen-explicit", tostring(path), tostring(max_w), tostring(max_h),
    }, "\31")
    local bb = signature and type(DecodeCache.get) == "function"
        and DecodeCache:get(key, signature) or nil
    if not bb then
        local RenderImage = require("ui/renderimage")
        local ok, decoded = pcall(function()
            return RenderImage:renderImageFile(path, false)
        end)
        if not ok or not decoded then return nil end
        bb = decoded
        if max_w and max_h then
            local width, height = bb:getWidth(), bb:getHeight()
            local scale = math.min(1, math.max(max_w / width, max_h / height))
            if scale < 1 then
                local ok_scale, scaled = pcall(RenderImage.scaleBlitBuffer,
                    RenderImage, bb, math.ceil(width * scale), math.ceil(height * scale))
                if ok_scale and scaled then bb = scaled end
            end
        end
        if signature and type(DecodeCache.put) == "function" then
            DecodeCache:put(key, signature, bb)
        end
    end
    return {
        data = bb,
        w = bb:getWidth(),
        h = bb:getHeight(),
        alpha = true,
    }
end

---@param path string
---@param mode? string
---@param max_w? number
---@param max_h? number
---@return table[]?
---@return boolean found
function CoverUtils.loadExplicitCovers(path, mode, max_w, max_h)
    local files = FolderCoverFiles.find(path, mode)
    if not next(files) then return nil, false end

    local result = {}
    for i = 1, 4 do
        if files[i] then
            local cover = CoverUtils.loadExplicitCover(files[i], max_w, max_h)
            if cover then table.insert(result, cover) end
        end
    end
    return #result > 0 and result or nil, true
end

-- A folder's book entries without a listing from the caller: the file chooser's own, else a plain scan.
local function folder_entries(dir_path, chooser, max_covers)
    if not chooser then return nil end
    -- Reuse the browser pipeline so cover order matches the opened folder.
    if type(chooser.genItemTableFromPath) == "function" then
        local was_collecting = chooser._zen_folder_cover_collect
        chooser._zen_folder_cover_collect = true
        local ok, item_table = pcall(chooser.genItemTableFromPath, chooser, dir_path)
        chooser._zen_folder_cover_collect = was_collecting
        if ok and type(item_table) == "table" then
            return item_table
        end
    end

    local G = rawget(_G, "G_reader_settings")
    local collate = G and G:readSetting("collate") or "strcoll"
    local ok, iter, dir_obj = pcall(lfs.dir, dir_path)
    if not ok then return nil end
    local doc_exts = { epub=1, pdf=1, djvu=1, cbz=1, cbr=1, mobi=1, azw3=1, fb2=1, txt=1, rtf=1, html=1, chm=1, zip=1, kpub=1, epub3=1 }
    local files = {}
    for f in iter, dir_obj do
        if f:sub(1,1) ~= "." then
            local ext = (f:match("%.([^%.]+)$") or ""):lower()
            if doc_exts[ext] then
                table.insert(files, { name = f, path = dir_path .. "/" .. f })
            end
        end
    end

    if collate == "access" or collate == "modification" or collate == "creation" then
        local time_field = collate
        if time_field == "creation" then time_field = "modification" end -- lfs doesn't have creation, fallback to mod
        for _i, item in ipairs(files) do
            local fattr = lfs.attributes(item.path)
            item.time = fattr and fattr[time_field] or 0
        end
        local rev = G:isTrue("reverse_collate")
        table.sort(files, function(a, b)
            if a.time == b.time then return a.name:lower() < b.name:lower() end
            if rev then return a.time < b.time else return a.time > b.time end
        end)
    else
        local rev = G:isTrue("reverse_collate")
        table.sort(files, function(a, b)
            if rev then return a.name:lower() > b.name:lower() else return a.name:lower() < b.name:lower() end
        end)
    end

    local entries = {}
    for i = 1, math.min(#files, max_covers * 2) do
        table.insert(entries, { is_file = true, file = files[i].path })
    end
    return entries
end

---@param dir_path? string
---@param chooser? table
---@param max_covers number
---@param _need_copy? boolean
---@param entries? table[]
---@param cover_specs? table
---@param cover_offset? number
---@param cached_only? boolean
---@return table[]
---@return boolean? needs_hydration
function CoverUtils.collect(dir_path, chooser, max_covers, _need_copy, entries, cover_specs,
        cover_offset, cached_only)
    local covers = {}
    local needs_hydration = false

    if not entries then
        entries = folder_entries(dir_path, chooser, max_covers)
    end

    if not entries then return covers end

    local ok, BookInfoManager = pcall(require, "bookinfomanager")
    if not ok then return covers end

    local mode = CoverUtils.getMode()
    cover_offset = tonumber(cover_offset) or 0
    local expected_count = cover_offset + math.min(max_covers, #entries)
    local function enabled(value)
        return value == true or value == "Y" or value == 1
    end
    local function has_real_cover(info)
        return type(info) == "table" and enabled(info.cover_fetched)
            and enabled(info.has_cover) and not enabled(info.ignore_cover)
    end

    for entry_index, entry in ipairs(entries) do
        if (entry.is_file or entry.file) and #covers < max_covers then
            local fpath = entry.path or entry.file
            local _fname = (fpath:match("([^/]+)$") or ""):lower()
            if not FolderCoverFiles.isManaged(_fname) then
                local preview_w, preview_h
                if type(cover_specs) == "table" then
                    preview_w, preview_h = CoverUtils.getFolderPreviewBounds(
                        mode, cover_specs.max_cover_w, cover_specs.max_cover_h,
                        expected_count, cover_offset + entry_index)
                end
                local preview_specs = preview_w and preview_h and {
                    max_cover_w = preview_w,
                    max_cover_h = preview_h,
                } or cover_specs
                local cached_cover
                if cached_only and mode == "normal" and preview_w and preview_h
                        and type(cover_specs) == "table" and cover_specs.uniform ~= false then
                    cached_cover = RenderCache:get(fpath, preview_w, preview_h)
                    if cached_cover then
                        table.insert(covers, {
                            data = cached_cover,
                            w = preview_w,
                            h = preview_h,
                        })
                    end
                end
                local bookinfo
                local invalid = false
                if not cached_cover then
                    bookinfo = type(DecodeCache.getFreshMetadata) == "function"
                        and DecodeCache:getFreshMetadata(fpath, now(), 30) or nil
                    invalid = has_real_cover(bookinfo) and type(preview_specs) == "table"
                        and type(BookInfoManager.isCachedCoverInvalid) == "function"
                        and BookInfoManager.isCachedCoverInvalid(bookinfo, preview_specs)
                    if has_real_cover(bookinfo) and not invalid and preview_w and preview_h then
                        local cached_w, cached_h
                        if cover_specs.uniform == false then
                            cached_w, cached_h = CoverUtils.fitDims(
                                preview_w, preview_h, bookinfo.cover_w, bookinfo.cover_h)
                        elseif mode == "normal" then
                            cached_w, cached_h = preview_w, preview_h
                        else
                            cached_w, cached_h = CoverUtils.calcDims(preview_w, preview_h)
                        end
                        cached_cover = RenderCache:get(fpath, cached_w, cached_h)
                        if cached_cover then
                            table.insert(covers, {
                                data = cached_cover,
                                w = cached_w,
                                h = cached_h,
                            })
                        end
                    end
                end
                if not cached_cover and cached_only then
                    if bookinfo and not invalid and enabled(bookinfo.cover_fetched)
                            and not has_real_cover(bookinfo) then
                        local metadata = bookinfo or entry.doc_props
                        local cover_bb, pw, ph = CoverUtils.getCachedGeneratedCover(
                            fpath, preview_w or 200, preview_h or 300, nil, metadata)
                        if cover_bb then
                            table.insert(covers, { data = cover_bb, w = pw, h = ph })
                        else
                            needs_hydration = true
                            break
                        end
                    else
                        needs_hydration = true
                        break
                    end
                elseif not cached_cover then
                    if not bookinfo or invalid or has_real_cover(bookinfo)
                            or not enabled(bookinfo.cover_fetched) then
                        bookinfo = BookInfoManager:getBookInfo(fpath, true)
                    end
                end
                if not cached_only and not cached_cover and bookinfo and bookinfo.cover_bb
                        and has_real_cover(bookinfo) then
                    local cover_bb = bookinfo.cover_bb
                    bookinfo.cover_bb = nil
                    table.insert(covers, {
                        data = cover_bb,
                        w = bookinfo.cover_w,
                        h = bookinfo.cover_h,
                        cache_key = fpath,
                    })
                elseif not cached_only and not cached_cover and bookinfo then
                    if bookinfo and bookinfo.cover_bb then bookinfo.cover_bb:free() end
                    local metadata = bookinfo or entry.doc_props
                    local cover_bb, pw, ph = CoverUtils.genCover(
                        fpath, preview_w or 200, preview_h or 300, nil, metadata)
                    if cover_bb then
                        table.insert(covers, { data = cover_bb, w = pw, h = ph })
                    end
                end
            end
        end
    end

    return covers, needs_hydration
end

---@param path string
---@param chooser? table
---@param options? table
---@return ZenBlitbuffer|table
---@return number|string
---@return number|string
---@return string|table|nil
---@return string?
function CoverUtils.makeCover(path, chooser, options)
    options = options or {}

    if not options.is_folder then
        local ok, BookInfoManager = pcall(require, "bookinfomanager")

        local target_w = options.width or 200
        local target_h = options.height or 300

        local final_w, final_h = CoverUtils.calcDims(target_w, target_h)

        if ok then
            local bookinfo = BookInfoManager:getBookInfo(path, true)

                if bookinfo and bookinfo.cover_bb and bookinfo.has_cover
                        and bookinfo.cover_fetched and not bookinfo.ignore_cover then
                local scaled_bb = CoverUtils.scaleCover(
                    bookinfo.cover_bb, bookinfo.cover_w, bookinfo.cover_h,
                    final_w, final_h, path)
                if scaled_bb then
                    return scaled_bb, final_w, final_h, "single", "real_cover"
                end
            end
        end

        local cover_bb = CoverUtils.genCover(path, final_w, final_h)
        return cover_bb, final_w, final_h, "single", "placeholder"
    end

    local mode, max_covers, need_copy = CoverUtils.getMode()
    if options.max_covers then max_covers = options.max_covers end

    -- "none" mode: skip cover collection, show name-only placeholder immediately
    if mode == "none" then
        local fname = options.folder_name or (path:match("([^/]+)/?$") or path):gsub("/$", "")
        fname = BD.directory(fname)
        local border = CoverUtils.BORDER_SIZE
        local portrait_w, portrait_h = CoverUtils.calcDims(options.max_w or 200, options.max_h or 300)
        return CoverUtils.drawNoImage(fname, portrait_w, portrait_h, border), mode, "empty_folder", nil
    end

    local covers = options.covers_data
    local has_explicit = false
    if not covers or #covers == 0 then
        -- Auto-detect explicit cover image files (cover.jpg, cover1.jpg, etc.)
        covers, has_explicit = CoverUtils.loadExplicitCovers(
            path, mode, options.max_w or 200, options.max_h or 300)
    end
    if not has_explicit and (not covers or #covers == 0) then
        covers = CoverUtils.collect(path, chooser, max_covers, need_copy)
    end
    covers = covers or {}

    local folder_name = options.folder_name or (path:match("([^/]+)/?$") or path):gsub("/$", "")
    folder_name = BD.directory(folder_name)

    local border = CoverUtils.BORDER_SIZE
    local max_w = options.max_w or 200
    local max_h = options.max_h or 300

    local portrait_w, portrait_h = CoverUtils.calcDims(max_w, max_h)

    local cover_widget

    if #covers > 0 then
        if #covers == 1 then
            cover_widget = CoverUtils.drawSingle(
                covers[1], portrait_w, portrait_h, border, options.uniform)
        elseif mode == "gallery" then
            cover_widget = CoverUtils.drawGallery(
                covers, portrait_w, portrait_h, border, nil, options.uniform)
        elseif mode == "stack" then
            cover_widget = CoverUtils.drawStack(
                covers, portrait_w, portrait_h, border, nil, options.uniform)
        else
            cover_widget = CoverUtils.drawSingle(
                covers[1], portrait_w, portrait_h, border, options.uniform)
        end
        return cover_widget, mode, "folder_covers", covers
    end

    cover_widget = CoverUtils.drawNoImage(folder_name, portrait_w, portrait_h, border)
    return cover_widget, mode, "empty_folder", nil
end

local PARTS = "common/books/cover_utils/"
require(PARTS .. "generated")(CoverUtils)
require(PARTS .. "folder_art")(CoverUtils)

return CoverUtils
