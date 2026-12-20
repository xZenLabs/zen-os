-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Shared folder/group cover provider for Zen's mosaic and list renderers.
local CoverUtils = require("common/books/cover_utils")
local FolderCoverFiles = require("common/books/folder_cover_files")
local CoverWidget = require("modules/library/cover_art/cover_common")
local BookStatus = require("common/books/book_status")
local lfs = require("libs/libkoreader-lfs")
local now = require("common/core/zen_logger").now

local M = {}
local count_entries

local ctx = { M = M }
for _i, part in ipairs({ "descriptor", "label", "decorations" }) do
    require("modules/library/cover_art/folder_cover/" .. part)(ctx)
end
local elapsed_ms, sources_key, scan_descriptor = ctx.elapsed_ms, ctx.sources_key, ctx.scan_descriptor
local mandatory_file_count, get_descriptor = ctx.mandatory_file_count, ctx.get_descriptor
local member_status, scan_all_finished = ctx.member_status, ctx.scan_all_finished

-- Queues a tile/row for cover_preload's chunked hydration (item:update with
-- _zen_folder_hydrating / _zen_cover_hydrating set).
function M.queueHydration(item, kind)
    if item._zen_cover_hydration_queued then return end
    local menu = item.menu
    if not menu then return end
    menu._zen_cover_hydration_items = menu._zen_cover_hydration_items or {}
    item._zen_cover_hydration_queued = true
    item._zen_cover_hydration_kind = kind or "book"
    menu._zen_cover_hydration_items[#menu._zen_cover_hydration_items + 1] = item
    if type(menu._zen_request_cover_hydration) == "function" then
        menu:_zen_request_cover_hydration()
    end
end

function M.isBook(entry)
    return type(entry) == "table" and (entry.is_file == true
        or type(entry.file) == "string"
        or (type(entry.attr) == "table" and entry.attr.mode == "file"))
end

local function is_directory(entry)
    return type(entry) == "table" and (entry.is_directory == true
        or entry.mode == "directory"
        or (type(entry.attr) == "table" and entry.attr.mode == "directory"))
end

local function is_virtual(entry, menu)
    return type(entry) == "table" and (entry.is_series_group
        or entry.is_kindle_library_folder
        or type(entry.series_items) == "table"
        or type(entry._zen_files) == "table"
        or (menu and menu._zen_coll_list and entry.name
            and type(menu._zen_get_collection_files) == "function"))
end

function M.isSupported(entry, menu)
    if M.isBook(entry) then return true end
    if type(entry) ~= "table" then return false end
    if entry.is_go_up or entry.is_series_group or entry.series_items
            or entry._zen_files or entry._zen_empty_placeholder then
        return true
    end
    if menu and menu._zen_coll_list and entry.name then return true end
    return is_directory(entry) and menu
        and (menu.name == "filemanager" or menu._zen_renderer == true)
end

function M.title(entry, menu_text, menu)
    if menu and menu._zen_coll_list and entry and entry.name
            and type(menu._zen_get_collection_title) == "function" then
        local ok, collection_title = pcall(menu._zen_get_collection_title, entry.name)
        if ok and collection_title then menu_text = collection_title end
    end
    local title = menu_text or (entry and (entry.text or entry.name)) or ""
    title = tostring(title):gsub("/$", "")
    if title == "" and entry and entry.path then
        title = entry.path:gsub("/$", ""):match("([^/]+)$") or entry.path
    end
    return title
end

local function paths_to_entries(paths, limit)
    local entries = {}
    for _i, value in ipairs(paths or {}) do
        if limit and #entries >= limit then break end
        if type(value) == "table" then
            entries[#entries + 1] = value
        elseif type(value) == "string" and value ~= "" then
            entries[#entries + 1] = { is_file = true, path = value }
        end
    end
    return entries
end

local function first_entries(entries, limit)
    if not limit or #entries <= limit then return entries end
    local result = {}
    for index = 1, limit do result[index] = entries[index] end
    return result
end

function M.entries(menu, entry, load_members, limit)
    if type(entry) ~= "table" then return nil, false end
    if type(entry.series_items) == "table" then
        if load_members == false then return nil, false, #entry.series_items end
        return first_entries(entry.series_items, limit), false, #entry.series_items
    end
    if type(entry._zen_files) == "table" then
        if load_members == false then return nil, false, #entry._zen_files end
        return paths_to_entries(entry._zen_files, limit), false, #entry._zen_files
    end
    if menu and menu._zen_coll_list and entry.name
            and type(menu._zen_get_collection_files) == "function" then
        if load_members == false then return nil, false end
        local ok, files = pcall(menu._zen_get_collection_files, entry.name)
        return ok and paths_to_entries(files, limit) or {}, false,
            ok and type(files) == "table" and #files or 0
    end
    if entry.is_kindle_library_folder then
        entry._zen_files = require(
            "modules/library/integrations/kindle_library").getBookPaths()
        if load_members == false then return nil, false, #entry._zen_files end
        return paths_to_entries(entry._zen_files, limit), false, #entry._zen_files
    end
    if entry.is_go_up or entry._zen_empty_placeholder then
        return {}, false
    end
    if is_directory(entry) then
        if load_members == false then return nil, true end
        local descriptor = scan_descriptor(menu, entry.path, limit or 4)
        return descriptor.entries, true, descriptor.count
    end
    return nil, false
end

local finished_cache = {} -- path -> { mtime, revision, sources, at, value }

function M.allBooksFinished(menu, entry, entries, count)
    count = tonumber(count) or 0
    if count < 1 then return false end
    if type(entries) ~= "table" or #entries < count then
        if is_directory(entry) and not is_virtual(entry, menu) and entry.path then
            -- Tiles repaint often; rescan only after a folder or status change (60 s cap for external edits).
            local mtime = lfs.attributes(entry.path, "modification")
            local revision = BookStatus.revision and BookStatus.revision() or 0
            local sources = sources_key(entry.path)
            local hit = finished_cache[entry.path]
            if hit and hit.mtime == mtime and hit.revision == revision and hit.sources == sources
                    and os.time() - hit.at < 60 then
                return hit.value
            end
            local value = scan_all_finished(menu, entry.path)
            finished_cache[entry.path] = { mtime = mtime, revision = revision, sources = sources,
                at = os.time(), value = value }
            return value
        end
        local loaded = { M.entries(menu, entry, true, count) }
        entries = loaded[1]
        count = tonumber(loaded[3]) or (type(entries) == "table" and #entries or 0)
    end
    if count < 1 or type(entries) ~= "table" or #entries < count then return false end
    for _i, member in ipairs(entries) do
        if member_status(member) ~= "complete" then return false end
    end
    return true
end

function M.previewEntries(menu, entry, limit, options)
    if type(entry) ~= "table" then return {}, false, 0 end
    if type(limit) ~= "number" then
        limit = select(2, CoverUtils.getMode())
    end
    limit = math.max(0, limit)
    if is_virtual(entry, menu) then
        local entries, physical, count = M.entries(menu, entry, true, limit)
        return entries or {}, physical, count or 0, false, 0, true
    end
    if is_directory(entry) and entry.path then
        local descriptor, cache_hit, enumeration_ms = get_descriptor(
            menu, entry, limit, options and options.allow_expensive == true)
        return descriptor and descriptor.entries or {}, true,
            descriptor and descriptor.count or 0, cache_hit, enumeration_ms,
            not descriptor or descriptor.exact ~= false
    end
    local entries, physical, count = M.entries(menu, entry, true, limit)
    return entries or {}, physical, count or 0, false, 0, true
end

count_entries = function(entries, mandatory)
    if type(entries) == "table" then
        local count = 0
        for _i, entry in ipairs(entries) do
            if not entry.is_go_up then count = count + 1 end
        end
        return count
    end
    return mandatory_file_count(mandatory) or 0
end

local function append_covers(target, source, limit)
    for _i, cover in ipairs(source or {}) do
        if #target >= limit then break end
        target[#target + 1] = cover
    end
end

local function gallery_identity(menu, entry, title)
    if type(entry) ~= "table" then return nil end
    local virtual_kind = (entry.is_series_group or entry.series_items) and "series"
        or (entry._zen_files and "metadata")
        or (menu and menu._zen_coll_list and "collection")
    if entry.path and not virtual_kind then
        return table.concat({
            "folder", tostring(entry.path),
            tostring(lfs.attributes(entry.path, "modification") or 0),
        }, "\30")
    end
    return table.concat({
        virtual_kind or "group",
        tostring(entry.path or entry.name or entry.text or title or ""),
    }, "\30")
end

function M.build(menu, entry, menu_text, max_w, max_h, options)
    options = options or {}
    local title = M.title(entry, menu_text, menu)
    local mode, max_covers, need_copy = CoverUtils.getMode()
    local load_covers = options.load_covers ~= false and mode ~= "none"
    local perf = {
        descriptor_cache_hit = false,
        candidate_count = 0,
        enumeration_ms = 0,
        explicit_ms = 0,
        collect_ms = 0,
        draw_ms = 0,
        composite_cache_hit = false,
        composite_built = false,
    }
    local entries, physical
    local count
    local descriptor_exact = options.descriptor_exact ~= false
    if load_covers and options.entries ~= nil then
        entries = options.entries
        physical = options.physical
        count = options.count
        perf.descriptor_cache_hit = options.descriptor_cache_hit == true
        perf.enumeration_ms = tonumber(options.enumeration_ms) or 0
    elseif load_covers then
        local cache_hit, enumeration_ms, exact
        entries, physical, count, cache_hit, enumeration_ms, exact =
            M.previewEntries(menu, entry, max_covers, options)
        descriptor_exact = exact ~= false
        perf.descriptor_cache_hit = cache_hit
        perf.enumeration_ms = enumeration_ms
    else
        entries, physical, count = M.entries(menu, entry, load_covers, max_covers)
    end
    local count_hint = entry and (entry.mandatory or entry.count)
    if not load_covers and entry then
        if type(entry.series_items) == "table" then count_hint = #entry.series_items end
        if type(entry._zen_files) == "table" then count_hint = #entry._zen_files end
    end
    count = count or count_entries(entries, count_hint)
    perf.candidate_count = type(entries) == "table" and #entries or 0
    local portrait_w, portrait_h = CoverUtils.calcDims(max_w, max_h)
    local border = CoverUtils.BORDER_SIZE
    local uniform = options.uniform ~= false
    local covers = {}
    local needs_hydration = not descriptor_exact
    local gallery_cache_key
    local frame
    local cover_count = 0
    local has_explicit = false

    if load_covers and physical and entry and entry.path
            and not (entry.is_go_up or entry._zen_empty_placeholder) then
        local explicit_started_at = now()
        local explicit_covers, explicit_found = CoverUtils.loadExplicitCovers(
            entry.path, mode, max_w, max_h)
        has_explicit = explicit_found == true
            or (type(explicit_covers) == "table" and #explicit_covers > 0)
        append_covers(covers, explicit_covers, max_covers)
        perf.explicit_ms = elapsed_ms(explicit_started_at)
    end

    if load_covers and not has_explicit and mode == "gallery"
            and type(entries) == "table" and #entries > 1
            and not (entry and (entry.is_go_up or entry._zen_empty_placeholder)) then
        gallery_cache_key = CoverUtils.galleryCacheKey(
            gallery_identity(menu, entry, title), entries,
            portrait_w, portrait_h, uniform)
        if gallery_cache_key then
            local cache_started_at = now()
            frame = CoverUtils.getCachedGallery(
                gallery_cache_key, portrait_w, portrait_h, border)
            perf.draw_ms = perf.draw_ms + elapsed_ms(cache_started_at)
            if frame then
                perf.composite_cache_hit = true
                cover_count = math.max(1, math.min(max_covers, #entries))
            end
        end
    end

    if not frame and load_covers
            and not (entry and (entry.is_go_up or entry._zen_empty_placeholder)) then
        if not has_explicit and #covers < max_covers then
            local collect_started_at = now()
            local collected, pending = CoverUtils.collect(
                physical and entry.path or nil,
                physical and menu or nil,
                max_covers - #covers,
                need_copy,
                entries,
                options.cover_specs,
                #covers,
                options.cached_only == true
            )
            append_covers(covers, collected, max_covers)
            needs_hydration = needs_hydration or pending == true
            perf.collect_ms = elapsed_ms(collect_started_at)
        end
    end

    local draw_started_at = now()
    if not frame and #covers == 1 then
        local preview_w = uniform and portrait_w or max_w
        local preview_h = uniform and portrait_h or max_h
        frame = CoverUtils.drawSingle(covers[1], preview_w, preview_h, border, uniform)
        cover_count = 1
    elseif not frame and mode == "gallery" and #covers > 0 then
        if not has_explicit and not gallery_cache_key then
            gallery_cache_key = CoverUtils.galleryCacheKey(
                gallery_identity(menu, entry, title), entries,
                portrait_w, portrait_h, uniform)
        end
        local cache_key = not has_explicit and not needs_hydration
            and gallery_cache_key or nil
        local cache_hit, composite_built
        frame, cache_hit, composite_built = CoverUtils.drawGallery(
            covers, portrait_w, portrait_h, border, nil, uniform, cache_key)
        perf.composite_cache_hit = cache_hit == true
        perf.composite_built = composite_built == true
        cover_count = #covers
    elseif mode == "stack" and #covers > 0 then
        local preview_w = not uniform and #covers == 1 and max_w or portrait_w
        local preview_h = not uniform and #covers == 1 and max_h or portrait_h
        frame = CoverUtils.drawStack(covers, preview_w, preview_h, border, nil, uniform)
        cover_count = #covers
    elseif #covers > 0 then
        local preview_w = uniform and portrait_w or max_w
        local preview_h = uniform and portrait_h or max_h
        frame = CoverUtils.drawSingle(covers[1], preview_w, preview_h, border, uniform)
        cover_count = #covers
    elseif not frame then
        frame = CoverUtils.drawNoImage(title, portrait_w, portrait_h, border)
    end
    perf.draw_ms = perf.draw_ms + elapsed_ms(draw_started_at)

    if options.decorate ~= false then CoverWidget.decorate_cover_frame(frame) end
    return {
        frame = frame,
        count = count,
        mode = mode,
        title = title,
        entries = entries,
        cover_count = cover_count,
        needs_hydration = needs_hydration,
        perf = perf,
    }
end

function M.isGalleryCached(menu, entry, menu_text, max_w, max_h, options)
    options = options or {}
    local mode, max_covers = CoverUtils.getMode()
    if mode ~= "gallery" then return false end
    if entry and entry.path and is_directory(entry) and not is_virtual(entry, menu)
            and FolderCoverFiles.has(entry.path, mode) then
        return false
    end
    local entries = options.entries
    if entries == nil then entries = M.previewEntries(menu, entry, max_covers) end
    if type(entries) ~= "table" or #entries < 2 then return false end
    local portrait_w, portrait_h = CoverUtils.calcDims(max_w, max_h)
    local cache_key = CoverUtils.galleryCacheKey(
        gallery_identity(menu, entry, M.title(entry, menu_text, menu)), entries,
        portrait_w, portrait_h, options.uniform ~= false)
    return type(CoverUtils.hasCachedGallery) == "function"
        and CoverUtils.hasCachedGallery(cache_key, portrait_w, portrait_h) == true
end

function M.warmGallery(menu, entry, menu_text, max_w, max_h, options)
    options = options or {}
    local mode, max_covers = CoverUtils.getMode()
    if mode ~= "gallery" then return false, false end
    if entry and entry.path and is_directory(entry) and not is_virtual(entry, menu)
            and FolderCoverFiles.has(entry.path, mode) then
        return false, false
    end
    local entries, physical, count, descriptor_cache_hit, enumeration_ms, descriptor_exact
    if options.entries ~= nil then
        entries = options.entries
        physical = options.physical
        count = options.count
        descriptor_cache_hit = options.descriptor_cache_hit
        enumeration_ms = options.enumeration_ms
        descriptor_exact = options.descriptor_exact
    else
        entries, physical, count, descriptor_cache_hit, enumeration_ms, descriptor_exact =
            M.previewEntries(menu, entry, max_covers, options)
    end
    if type(entries) ~= "table" or #entries < 2 then return false, false end
    local portrait_w, portrait_h = CoverUtils.calcDims(max_w, max_h)
    local cache_key = CoverUtils.galleryCacheKey(
        gallery_identity(menu, entry, M.title(entry, menu_text, menu)), entries,
        portrait_w, portrait_h, options.uniform ~= false)
    if type(CoverUtils.hasCachedGallery) == "function"
            and CoverUtils.hasCachedGallery(cache_key, portrait_w, portrait_h) then
        return false, true
    end
    local result = M.build(menu, entry, menu_text, max_w, max_h, {
        load_covers = true,
        cached_only = false,
        cover_specs = options.cover_specs,
        uniform = options.uniform,
        decorate = false,
        entries = entries,
        physical = physical,
        count = count,
        descriptor_cache_hit = descriptor_cache_hit,
        enumeration_ms = enumeration_ms,
        descriptor_exact = descriptor_exact,
    })
    local perf = result.perf or {}
    if result.frame and type(result.frame.free) == "function" then
        result.frame:free()
    end
    return perf.composite_built == true, perf.composite_cache_hit == true
end

function M.clear(path)
    if not path then
        ctx.descriptor_cache = { values = {}, order = {} }
        ctx.history_cache = nil
        finished_cache = {}
        return
    end
    finished_cache[path] = nil
    ctx.descriptor_cache.values[path] = nil
    for index = #ctx.descriptor_cache.order, 1, -1 do
        if ctx.descriptor_cache.order[index] == path then
            table.remove(ctx.descriptor_cache.order, index)
            break
        end
    end
end

return M
