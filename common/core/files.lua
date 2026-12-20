-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- File-system steps on lfs, so callers never spawn a shell for them.
local lfs = require("libs/libkoreader-lfs")

---@class ZenFiles
local M = {}

-- Mode without following a symlink: a link to a folder is removed, never walked into.
---@param path string
---@return string?
function M.mode(path)
    local attr = lfs.symlinkattributes(path)
    return attr and attr.mode or nil
end

---@param path string
---@return boolean
function M.exists(path)
    return M.mode(path) ~= nil
end

---@param path string
---@return boolean
function M.is_dir(path)
    return lfs.attributes(path, "mode") == "directory"
end

-- A readable regular file, as `test -r` on a file.
---@param path string
---@return boolean
function M.is_readable_file(path)
    if lfs.attributes(path, "mode") ~= "file" then return false end
    local handle = io.open(path, "rb")
    if handle then handle:close() end
    return handle ~= nil
end

-- `mkdir -p`: true when the folder exists afterwards.
---@param path string
---@return true?
---@return string?
function M.make_dirs(path)
    local current = path:sub(1, 1) == "/" and "" or nil
    for part in path:gmatch("[^/]+") do
        current = current and current .. "/" .. part or part
        if not M.is_dir(current) then
            local ok, err = lfs.mkdir(current)
            if not ok and not M.is_dir(current) then return nil, err end
        end
    end
    return true
end

-- `rm -rf`: true when nothing is left, a missing path included; nil, err at the first failure.
---@param path string
---@return true?
---@return string?
function M.remove_tree(path)
    local mode = M.mode(path)
    if not mode then return true end
    if mode ~= "directory" then
        local ok, err = os.remove(path)
        if not ok then return nil, err end
        return true
    end
    local called, iterator, state = pcall(lfs.dir, path)
    if not called then return nil, iterator end
    for entry in iterator, state do
        if entry ~= "." and entry ~= ".." then
            local ok, err = M.remove_tree(path .. "/" .. entry)
            if not ok then return nil, err end
        end
    end
    local ok, err = lfs.rmdir(path)
    if not ok then return nil, err end
    return true
end

return M
