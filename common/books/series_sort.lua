-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

local sort_key = require("common/books/sort_key")
local title_sort = require("common/books/title_sort")
local key_cache = require("common/data/sort_key_cache")

---@param files string[]
---@param reverse? boolean
---@return string[]
return function(files, reverse)
    local metadata = require("common/data/db_bookinfo").getLightMetadata()
    local normalize = require("common/core/paths").normPath
    local series_key = key_cache(function(name)
        return sort_key(name:match("^%s*(.-)%s*$"))
    end)
    local title_key = key_cache(title_sort.sortKey)
    local items = {}
    for i, path in ipairs(files) do
        local info = metadata[path] or metadata[normalize(path)] or {}
        items[i] = {
            path = path,
            series = series_key(info.series),
            index = tonumber(info.series_index) or math.huge,
            title = info.title ~= "" and info.title or path:match("([^/]+)$") or path,
        }
    end
    table.sort(items, function(a, b)
        if reverse then a, b = b, a end
        if a.series ~= b.series then
            if a.series == "" then return false end
            if b.series == "" then return true end
            return a.series < b.series
        end
        if a.index ~= b.index then return a.index < b.index end
        local at, bt = title_key(a.title), title_key(b.title)
        if at ~= bt then return at < bt end
        return a.path < b.path
    end)
    local sorted = {}
    for i, item in ipairs(items) do sorted[i] = item.path end
    return sorted
end
