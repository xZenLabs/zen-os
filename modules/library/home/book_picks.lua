-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Picks for Home's Discover, Recently added and Pick back up book lists, from lists the data provider
-- hands in. `keep` is asked only about the books a list would show, since it reads the file system.
local M = {}

-- The first `count` of `files` that pass `keep`, in order, or with a `seed` in a shuffle that is the
-- same for the same seed and files.
---@param files string[]
---@param count integer
---@param keep fun(path: string): boolean?
---@param seed? integer
---@return string[]
function M.pick(files, count, keep, seed)
    local out, n = {}, #files
    local order, state = files, nil
    if seed then
        order = {}
        for i = 1, n do order[i] = files[i] end
        state = seed % 2147483646 + 1
    end
    for i = 1, n do
        if state then
            -- Fisher-Yates a step at a time, on a Lehmer generator: math.random is shared.
            state = state * 48271 % 2147483647
            local j = i + state % (n - i + 1)
            order[i], order[j] = order[j], order[i]
        end
        if keep(order[i]) then
            out[#out + 1] = order[i]
            if #out >= count then break end
        end
    end
    return out
end

-- Books last opened before `before`, most recent first, that pass `keep`; at most `scan` are asked.
---@param hist { file: string, time: number }[] ReadHistory.hist, most recent first
---@param before number
---@param count integer
---@param keep fun(path: string): boolean?
---@param scan integer
---@return string[]
function M.stale(hist, before, count, keep, scan)
    local out, seen, asked = {}, {}, 0
    for _i, entry in ipairs(hist) do
        local file = entry.file
        if type(file) == "string" and not seen[file] then
            seen[file] = true
            if (tonumber(entry.time) or 0) < before then
                asked = asked + 1
                if keep(file) then
                    out[#out + 1] = file
                    if #out >= count then break end
                end
                if asked >= scan then break end
            end
        end
    end
    return out
end

return M
