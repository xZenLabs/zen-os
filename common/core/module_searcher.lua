-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Finds ZenOS's own modules in its folder before package.path is searched. Once plugins have
-- loaded, KOReader appends every plugin folder to package.path, so a ZenOS require otherwise
-- misses through all the folders ahead of ours first (about 4 ms a module on a Kindle).

-- The folder this file loaded from, spelled as KOReader spelled it, so chunk names stay the same.
local root = (debug.getinfo(1, "S").source or ""):match("^@(.*)/common/core/[^/]+$")
local NAMESPACES = { common = true, config = true, modules = true }

---@class ZenModuleSearcher
local M = {}

-- A package.loaders searcher: the module's chunk, or why it is not here.
---@param name string
---@return function|string?
function M.search(name)
    if not (root and NAMESPACES[name:match("^(%a+)/")]) then return nil end
    local path = root .. "/" .. name .. ".lua"
    local file = io.open(path, "rb")
    if not file then return "\n\tno file '" .. path .. "'" end
    file:close()
    local chunk, err = loadfile(path)
    if not chunk then
        error(string.format("error loading module '%s' from file '%s':\n\t%s", name, path, err), 0)
    end
    return chunk
end

-- Once per process, ahead of the package.path searcher.
function M.install()
    local loaders = package.loaders
    for _i, searcher in ipairs(loaders) do
        if searcher == M.search then return end
    end
    table.insert(loaders, 2, M.search)
end

return M
