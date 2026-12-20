-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Up next in series: per series in the reading history, most recent first, the first unread book
-- after the last one finished or in progress.
local normPath = require("common/core/paths").normPath

local M = {}

local DONE = { complete = true, reading = true }
local SKIP = { complete = true, reading = true, abandoned = true }

---@param history string[] most recent first
---@param groups { items: { file: string }[] }[] series, each in series order
---@param status fun(path: string): string? a book's effective status
---@param limit integer
---@return string[]
function M.paths(history, groups, status, limit)
    local group_of = {}
    for _i, group in ipairs(groups) do
        for _j, item in ipairs(group.items) do group_of[normPath(item.file)] = group end
    end
    local out, seen = {}, {}
    for _i, path in ipairs(history) do
        local group = group_of[normPath(path)]
        if group and not seen[group] then
            seen[group] = true
            local items, last = group.items, nil
            for index, item in ipairs(items) do
                if DONE[status(item.file)] then last = index end
            end
            for index = (last or #items) + 1, #items do
                if not SKIP[status(items[index].file)] then
                    out[#out + 1] = items[index].file
                    break
                end
            end
            if #out >= limit then break end
        end
    end
    return out
end

return M
