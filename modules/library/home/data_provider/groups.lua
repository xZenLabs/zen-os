-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Provider part: collections, folders and tag, author, series and language groups.
return function(pctx, ctx)
    local author_sort = require("common/books/author_sort")
    local title_sort = require("common/books/title_sort")
    local LanguageName = require("common/books/language_name")
    local OptionalProvider = require("common/core/optional_provider")
    local LibraryPaths = require("common/core/paths")
    local KINDLE_PROVIDER = "modules/library/integrations/kindle_library"
    local normalize_order = ctx.normalize_order
    local cfg, copy_paths, dataset, dcfg = pctx.cfg, pctx.copy_paths, pctx.dataset, pctx.dcfg
    local get_tbr_index, provider, reverse_copy = pctx.get_tbr_index, pctx.provider, pctx.reverse_copy
    local strip_offsets, strip_page_offset = pctx.strip_offsets, pctx.strip_page_offset

    local function collection_files(name)
        local ok_collection, ReadCollection = pcall(require, "readcollection")
        if not ok_collection or not ReadCollection or type(name) ~= "string" then return {} end
        local collection = ReadCollection.coll and ReadCollection.coll[name]
        if type(collection) ~= "table" then return {} end
        local entries = {}
        for _key, entry in pairs(collection) do
            if type(entry) == "table" and type(entry.file) == "string"
                    and entry.file ~= "" and LibraryPaths.isInHomeDir(entry.file) then
                entries[#entries + 1] = entry
            end
        end
        table.sort(entries, function(a, b)
            local ao = tonumber(a.order) or 0
            local bo = tonumber(b.order) or 0
            if ao == bo then return a.file < b.file end
            return ao < bo
        end)
        local files = {}
        for _i, entry in ipairs(entries) do files[#files + 1] = entry.file end
        return files
    end

    local function folder_items(path)
        if type(path) ~= "string" or path == "" then return {} end
        local ok_lfs, lfs = pcall(require, "libs/libkoreader-lfs")
        if not ok_lfs or lfs.attributes(path, "mode") ~= "directory" then return {} end
        local FileManager = require("apps/filemanager/filemanager")
        local chooser = FileManager.instance and FileManager.instance.file_chooser
        if not (chooser and type(chooser.genItemTableFromPath) == "function") then return {} end
        local ok_items, items = pcall(chooser.genItemTableFromPath, chooser, path)
        if not ok_items or type(items) ~= "table" then return {} end
        local DocumentRegistry = require("document/documentregistry")
        local entries = {}
        for _i, item in ipairs(items) do
            local item_path = item and (item.path or item.file)
            local is_directory = item and not item.is_go_up and (item.is_directory == true
                or type(item.attr) == "table" and item.attr.mode == "directory")
            local is_file = item and (item.is_file == true
                or type(item.attr) == "table" and item.attr.mode == "file")
            if is_directory and type(item_path) == "string" then
                local label = item.text or item.name
                    or item_path:gsub("/$", ""):match("([^/]+)$") or item_path
                entries[#entries + 1] = {
                    is_group = true,
                    is_folder = true,
                    group_kind = "folder",
                    group_label = tostring(label):gsub("/$", ""),
                    folder_path = item_path,
                }
            elseif is_file and type(item_path) == "string" then
                local ok_supported, supported = pcall(
                    DocumentRegistry.hasProvider, DocumentRegistry, item_path)
                if ok_supported and supported then entries[#entries + 1] = item_path end
            end
        end
        return entries
    end

    local function source_groups(kind)
        if kind == "collections" then
            local ok_collection, ReadCollection = pcall(require, "readcollection")
            local groups = {}
            if ok_collection and ReadCollection and type(ReadCollection.coll) == "table" then
                for name in pairs(ReadCollection.coll) do
                    local files = collection_files(name)
                    if #files > 0 then
                        groups[#groups + 1] = { label = name, files = files }
                    end
                end
                table.sort(groups, function(a, b) return a.label < b.label end)
            end
            return groups
        end
        local db = require("common/data/db_bookinfo")
        local raw_groups
        if kind == "authors" and type(db.getGroupedByAuthor) == "function" then
            raw_groups = db.getGroupedByAuthor()
        elseif kind == "series" and type(db.getGroupedBySeries) == "function" then
            raw_groups = db.getGroupedBySeries()
        elseif kind == "languages" and type(db.getGroupedByLanguage) == "function" then
            raw_groups = db.getGroupedByLanguage()
        elseif kind == "tags" and type(db.getGroupedByTags) == "function" then
            raw_groups = db.getGroupedByTags()
        end
        local groups = {}
        for _i, group in ipairs(raw_groups or {}) do
            local files = group.files
            if kind == "series" then
                files = {}
                for _j, item in ipairs(group.items or {}) do
                    if type(item.file) == "string" then files[#files + 1] = item.file end
                end
            end
            local label = group.author or group.series or group.language or group.tag
            if kind == "languages" then
                label = LanguageName.get(label)
            end
            if type(label) == "string" and type(files) == "table" and #files > 0 then
                groups[#groups + 1] = { label = label, files = files }
            end
        end
        local group_view = type(cfg.group_view) == "table" and cfg.group_view or {}
        if kind == "authors" and #groups > 1 then
            local collate = author_sort.normalize(group_view.authors_collate)
            local compare = author_sort.comparator(collate == "count" and "authors" or collate)
            table.sort(groups, function(a, b)
                if collate == "count" then
                    return author_sort.countLess(#a.files, #b.files,
                        function() return compare(a.label, b.label) end)
                end
                return compare(a.label, b.label)
            end)
            local reverse = type(group_view.group_reverse) == "table"
                and group_view.group_reverse.authors == true
            if reverse then groups = reverse_copy(groups) end
        elseif (kind == "series" or kind == "languages" or kind == "tags")
                and #groups > 1 then
            local collate = type(group_view.group_collate) == "table"
                and group_view.group_collate[kind] or "title"
            local natural = collate == "title_natural"
            local compare = title_sort.comparator(natural)
            table.sort(groups, function(a, b)
                if collate == "count" then
                    return author_sort.countLess(#a.files, #b.files,
                        function() return compare(a.label, b.label) end)
                end
                return compare(a.label, b.label)
            end)
            local reverse = type(group_view.group_reverse) == "table"
                and group_view.group_reverse[kind] == true
            if reverse then groups = reverse_copy(groups) end
        end
        return groups
    end

    local function group_tag_paths(paths, force)
        local features = type(cfg) == "table" and cfg.features
        if not force and not (features and features.automatic_series_grouping ~= false) then
            return paths
        end
        local db = require("common/data/db_bookinfo")
        return db.groupPathsBySeries(paths, db.getLightMetadata())
    end

    local function resolve_drill_files(request)
        local drill = type(request) == "table" and request.drill or nil
        if type(drill) ~= "table" then return nil end
        if type(drill.files) == "table" then return drill.files end
        if drill.series == true then
            local paths = {}
            if request.kind == "tag" then
                paths = require("common/data/db_bookinfo").getTagBooks(request.value) or {}
            elseif drill.parent then
                for _i, group in ipairs(source_groups(request.kind)) do
                    if group.label == drill.parent.label then paths = group.files; break end
                end
            end
            for _i, group in ipairs(group_tag_paths(paths, true)) do
                if type(group) == "table" and group.series == drill.label then
                    drill.files = group.files
                    return drill.files
                end
            end
            -- No group (e.g. a source report left one book, or only this
            -- series): match the remaining books by their series metadata.
            local files = {}
            local metadata = require("common/data/db_bookinfo").getLightMetadata() or {}
            for _i, file in ipairs(paths) do
                local info = metadata[file]
                if info and info.series == drill.label then files[#files + 1] = file end
            end
            table.sort(files, function(a, b)
                local a_index = tonumber(metadata[a].series_index) or 0
                local b_index = tonumber(metadata[b].series_index) or 0
                return a_index == b_index and a < b or a_index < b_index
            end)
            drill.files = files
            return drill.files
        end
        for _i, group in ipairs(source_groups(request.kind)) do
            if group.label == drill.label then
                drill.files = copy_paths(group.files)
                return drill.files
            end
        end
        drill.files = {}
        return drill.files
    end

    local function descriptor_key(request, order_key)
        local drill = type(request.drill) == "table"
            and (request.drill.path or request.drill.label) or ""
        return table.concat({
            "strip", tostring(request.kind), tostring(request.value or ""),
            tostring(drill), tostring(request.drill and request.drill.series or ""),
            normalize_order(order_key),
        }, ":")
    end

    local function paginate(values, request, count, order_key, component_id, page_delta)
        local n = math.max(1, tonumber(count) or 4)
        local key = tostring(component_id or "strip") .. ":" .. descriptor_key(request, order_key)
        local offset = strip_page_offset(#values, n, strip_offsets[key], page_delta)
        local page = {}
        for i = offset + 1, math.min(offset + n, #values) do
            page[#page + 1] = values[i]
        end
        return page, #values > n, key
    end

    local function descriptor_paths(request)
        if request.kind == "continue" then return provider:getContinuePaths() end
        if request.kind == "kindle" then
            if not dataset.kindle_paths then
                local paths = OptionalProvider.call(KINDLE_PROVIDER, "getBookPaths")
                dataset.kindle_paths = type(paths) == "table" and paths or {}
            end
            return copy_paths(dataset.kindle_paths)
        end
        if request.kind == "favorites" then
            local ok_collection, ReadCollection = pcall(require, "readcollection")
            return ok_collection and ReadCollection
                and collection_files(ReadCollection.default_collection_name) or {}
        end
        if request.kind == "tag" then
            return require("common/data/db_bookinfo").getTagBooks(request.value) or {}
        end
        if request.kind == "status" then
            if type(request.value) ~= "string" or request.value == "" then return {} end
            local index = get_tbr_index()
            return index and type(index.getByStatuses) == "function"
                and index.getByStatuses({ [request.value] = true }) or {}
        end
        if request.kind == "custom" then
            if type(request.paths) == "table" then return copy_paths(request.paths) end
            local strip = dcfg and dcfg.modules and dcfg.modules.strip or {}
            local sources = type(strip.sources) == "table" and strip.sources or {}
            local custom = type(sources.custom) == "table" and sources.custom or {}
            return copy_paths(custom.paths)
        end
    end


    pctx.folder_items, pctx.source_groups, pctx.group_tag_paths = folder_items, source_groups, group_tag_paths
    pctx.resolve_drill_files, pctx.descriptor_key, pctx.paginate = resolve_drill_files, descriptor_key, paginate
    pctx.descriptor_paths = descriptor_paths
end
