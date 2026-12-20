-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Rakuyomi part: a chapter's series cover and its comic metadata.
return function(M, ctx)
    local find_recent_series, get_storage_path = ctx.find_recent_series, ctx.get_storage_path
    local read_zip_comment = ctx.read_zip_comment
    local P = {}

    local metadata_cache = {}
    local series_cover_paths = {}

    function P.getSeriesCoverPath(path)
        local recent = find_recent_series(path)
        if recent then
            local cover = recent.manga.manga_cover
            if type(cover) == "string" and cover:sub(1, 7) == "file://" then
                cover = cover:sub(8):gsub("%%(%x%x)", function(hex) return string.char(tonumber(hex, 16)) end)
            else
                cover = recent.cover_path
            end
            if cover and require("libs/libkoreader-lfs").attributes(cover, "mode") == "file" then return cover end
        end
        if series_cover_paths[path] == nil then
            series_cover_paths[path] = false
            local comment = read_zip_comment(path)
            if not comment then return nil end
            local ok, origin = pcall(require("rapidjson").decode, comment)
            if not ok or type(origin) ~= "table" or type(origin.chapter_id) ~= "string"
                    or type(origin.source_id) ~= "string" or type(origin.manga_id) ~= "string" then
                return nil
            end
            local sha = require("ffi/sha2")
            local name = sha.bin_to_base64(sha.hex_to_bin(sha.sha256(origin.source_id .. origin.manga_id)))
                :gsub("%+", "-"):gsub("/", "_"):gsub("=+$", "")
            series_cover_paths[path] = get_storage_path() .. "/.posters/" .. name .. ".jpg"
        end
        local cover = series_cover_paths[path]
        if cover and require("libs/libkoreader-lfs").attributes(cover, "mode") == "file" then
            return cover
        end
    end

    function P.getMetadata(path, CbzDocument)
        local ok_lfs, lfs = pcall(require, "libs/libkoreader-lfs")
        local size = ok_lfs and lfs.attributes(path, "size") or 0
        local modification = ok_lfs and lfs.attributes(path, "modification") or 0
        local cache_key = tostring(size or 0) .. ":" .. tostring(modification or 0)
        local cached = metadata_cache[path]
        if cached and cached.key == cache_key then
            return cached.props or nil
        end

        local reader = setmetatable({ file = path }, { __index = CbzDocument })
        local read_json = reader._getComicBookInfoJSONFromBinary
        local parse_json = reader._parseMetadata
        if type(read_json) ~= "function" or type(parse_json) ~= "function" then
            metadata_cache[path] = { key = cache_key, props = false }
            return nil
        end

        local ok_json, json = pcall(read_json, reader)
        local ok_parse, raw = false, nil
        if ok_json and json then
            ok_parse, raw = pcall(parse_json, reader, json)
        end
        if not ok_parse or type(raw) ~= "table" then
            metadata_cache[path] = { key = cache_key, props = false }
            return nil
        end

        local props = {
            title = raw.title,
            authors = raw.authors or raw.author,
            series = raw.series,
            series_index = tonumber(raw.series_index),
            language = raw.language,
            keywords = raw.keywords,
            description = raw.description or raw.notes,
        }
        if not next(props) then props = false end
        metadata_cache[path] = { key = cache_key, props = props }
        return props or nil
    end

    return P
end
