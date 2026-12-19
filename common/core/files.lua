-- File-system steps on lfs, so callers never spawn a shell for them.
local lfs = require("libs/libkoreader-lfs")

local M = {}

-- Mode without following a symlink: a link to a folder is removed, never walked into.
function M.mode(path)
    local attr = lfs.symlinkattributes(path)
    return attr and attr.mode or nil
end

function M.exists(path)
    return M.mode(path) ~= nil
end

function M.is_dir(path)
    return lfs.attributes(path, "mode") == "directory"
end

-- A readable regular file, as `test -r` on a file.
function M.is_readable_file(path)
    if lfs.attributes(path, "mode") ~= "file" then return false end
    local handle = io.open(path, "rb")
    if handle then handle:close() end
    return handle ~= nil
end

-- `mkdir -p`: true when the folder exists afterwards.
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
