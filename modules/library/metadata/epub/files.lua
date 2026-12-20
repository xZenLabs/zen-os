-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Filesystem primitives for the EPUB transaction: durable writes, copies, renames and JSON state.
local ffi = require("ffi")
local ffiutil = require("ffi/util")
local json = require("json")
local lfs = require("libs/libkoreader-lfs")

local NATIVE_WINDOWS = ffi.os == "Windows"
local HAS_CHMOD = not NATIVE_WINDOWS

if HAS_CHMOD then
    pcall(ffi.cdef, "int chmod(const char *path, mode_t mode);")
else
    pcall(ffi.cdef, [[
        int MultiByteToWideChar(unsigned int code_page, unsigned long flags,
            const char *source, int source_length, wchar_t *destination,
            int destination_length);
        int MoveFileExW(const wchar_t *existing, const wchar_t *replacement,
            unsigned long flags);
    ]])
end

local SPACE_MARGIN = 1024 * 1024

local function exists(path)
    return lfs.symlinkattributes(path) ~= nil
end

local function regular_file(path)
    local attr = lfs.symlinkattributes(path)
    return attr and attr.mode == "file", attr
end

local function permission_mode(permissions)
    if type(permissions) ~= "string" or #permissions < 9 then return nil end
    local mode = 0
    local ordinary = {
        [1] = { "r", 256 }, [2] = { "w", 128 },
        [4] = { "r", 32 }, [5] = { "w", 16 },
        [7] = { "r", 4 }, [8] = { "w", 2 },
    }
    for position, entry in pairs(ordinary) do
        if permissions:sub(position, position) == entry[1] then mode = mode + entry[2] end
    end
    local owner_exec = permissions:sub(3, 3)
    local group_exec = permissions:sub(6, 6)
    local other_exec = permissions:sub(9, 9)
    if owner_exec == "x" or owner_exec == "s" then mode = mode + 64 end
    if group_exec == "x" or group_exec == "s" then mode = mode + 8 end
    if other_exec == "x" or other_exec == "t" then mode = mode + 1 end
    if owner_exec == "s" or owner_exec == "S" then mode = mode + 2048 end
    if group_exec == "s" or group_exec == "S" then mode = mode + 1024 end
    if other_exec == "t" or other_exec == "T" then mode = mode + 512 end
    return mode
end

local function preserve_permissions(source, destination)
    if ffi.os == "Windows" then return true end
    local mode = permission_mode(lfs.attributes(source, "permissions"))
    if not mode or ffi.C.chmod(destination, mode) == 0 then return true end
    return nil, "could not preserve EPUB file permissions"
end

local function ensure_writable(path)
    local permissions = lfs.attributes(path, "permissions")
    if type(permissions) == "string"
            and permissions:sub(2, 2) ~= "w"
            and permissions:sub(5, 5) ~= "w"
            and permissions:sub(8, 8) ~= "w" then
        return nil, "EPUB path is not writable"
    end
    local file, err = io.open(path, "r+b")
    if not file then return nil, err or "EPUB path is not writable" end
    file:close()
    return true
end

local function remove_file(path)
    if not exists(path) then return true end
    local ok, err = os.remove(path)
    return ok ~= nil, err
end

local function move_file(source, destination)
    local ok, err = os.rename(source, destination)
    if not ok then return nil, err end
    return true
end

local function atomic_replace_file(source, destination)
    if ffi.os ~= "Windows" then return move_file(source, destination) end
    if not NATIVE_WINDOWS then
        local ok, err = remove_file(destination)
        if not ok then return nil, err end
        return move_file(source, destination)
    end
    local function wide(value)
        local size = ffi.C.MultiByteToWideChar(65001, 0, value, -1, nil, 0)
        if size <= 0 then return end
        local buffer = ffi.new("wchar_t[?]", size)
        if ffi.C.MultiByteToWideChar(65001, 0, value, -1, buffer, size) <= 0 then
            return
        end
        return buffer
    end
    local source_w, destination_w = wide(source), wide(destination)
    if not source_w or not destination_w then return nil, "invalid EPUB path" end
    local called, replaced = pcall(function()
        return ffi.C.MoveFileExW(source_w, destination_w, 0x1 + 0x8)
    end)
    if not called or replaced == 0 then return nil, "atomic EPUB replacement failed" end
    return true
end

local function sync_directory(path)
    local called, synced, err = pcall(ffiutil.fsyncDirectory, ffiutil.dirname(path))
    if not called then return nil, synced end
    if synced ~= true then return nil, err or "could not sync metadata directory" end
    return true
end

local function make_path_durable(path)
    local missing = {}
    local current = path
    while current and current ~= "" and not exists(current) do
        missing[#missing + 1] = current
        local parent = ffiutil.dirname(current)
        if parent == current then break end
        current = parent
    end
    local ok, err = require("util").makePath(path)
    if not ok then return nil, err end
    for index = #missing, 1, -1 do
        ok, err = sync_directory(missing[index])
        if not ok then return nil, err end
    end
    return true
end

local function sync_file(path)
    local file, err = io.open(path, "r+b")
    if not file then return nil, err end
    local called, synced, sync_err = pcall(ffiutil.fsyncOpenedFile, file, true)
    local closed, close_err = file:close()
    if not called then return nil, synced end
    if synced ~= true or closed == nil then
        return nil, sync_err or close_err or "could not sync temporary EPUB"
    end
    return true
end

local function write_bytes(path, content)
    local file, err = io.open(path, "wb")
    if not file then return nil, err end
    local ok, write_err = file:write(content)
    if not ok then
        file:close()
        return nil, write_err
    end
    local flushed, flush_err = file:flush()
    if flushed == nil then
        file:close()
        remove_file(path)
        return nil, flush_err
    end
    local called, synced, sync_err = pcall(ffiutil.fsyncOpenedFile, file, true)
    local closed, close_err = file:close()
    if not called or synced ~= true or closed == nil then
        remove_file(path)
        return nil, called and (sync_err or close_err) or synced
    end
    local check, check_err = io.open(path, "rb")
    if not check then
        remove_file(path)
        return nil, check_err
    end
    local saved, read_err = check:read("*a")
    check:close()
    if saved ~= content then
        remove_file(path)
        return nil, read_err or "short metadata state write"
    end
    return true
end

local function read_bytes(path)
    local file, err = io.open(path, "rb")
    if not file then return nil, err end
    local content, read_err = file:read("*a")
    file:close()
    if content == nil then return nil, read_err end
    return content
end

local function copy_file(source_path, destination_path)
    local source, err = io.open(source_path, "rb")
    if not source then return nil, err end
    local destination, destination_err = io.open(destination_path, "wb")
    if not destination then
        source:close()
        return nil, destination_err
    end

    while true do
        local chunk = source:read(64 * 1024)
        if not chunk then break end
        local ok, write_err = destination:write(chunk)
        if not ok then
            source:close()
            destination:close()
            return nil, write_err
        end
    end
    source:close()
    local permissions_ok, permissions_err = preserve_permissions(
        source_path, destination_path)
    if not permissions_ok then
        destination:close()
        remove_file(destination_path)
        return nil, permissions_err
    end
    local flushed, flush_err = destination:flush()
    if flushed == nil then
        destination:close()
        remove_file(destination_path)
        return nil, flush_err
    end
    local called, synced, sync_err = pcall(ffiutil.fsyncOpenedFile, destination, true)
    local closed, close_err = destination:close()
    if not called or synced ~= true or closed == nil then
        remove_file(destination_path)
        return nil, called and (sync_err or close_err) or synced
    end

    local source_size = lfs.attributes(source_path, "size")
    local destination_size = lfs.attributes(destination_path, "size")
    if source_size == nil or destination_size ~= source_size then
        return nil, "short copy"
    end
    return true
end

local function files_equal(left_path, right_path)
    local left_size = lfs.attributes(left_path, "size")
    local right_size = lfs.attributes(right_path, "size")
    if left_size == nil or right_size == nil then return nil, "file is missing" end
    if left_size ~= right_size then return false end
    local left, err = io.open(left_path, "rb")
    if not left then return nil, err end
    local right, right_err = io.open(right_path, "rb")
    if not right then
        left:close()
        return nil, right_err
    end
    while true do
        local left_chunk, left_err = left:read(64 * 1024)
        local right_chunk, read_err = right:read(64 * 1024)
        if left_err or read_err then
            left:close()
            right:close()
            return nil, left_err or read_err
        end
        if left_chunk ~= right_chunk then
            left:close()
            right:close()
            return false
        end
        if not left_chunk then break end
    end
    left:close()
    right:close()
    return true
end

local function sync_directory_contents(path)
    local called, synced, err = pcall(ffiutil.fsyncDirectory, path)
    if not called then return nil, synced end
    if synced ~= true then return nil, err or "could not sync metadata directory" end
    return true
end

local function copy_tree(source, destination, skip)
    local attr = lfs.symlinkattributes(source)
    if not attr or attr.mode ~= "directory" then
        return nil, "hash sidecar directory is missing"
    end
    local made, make_err = lfs.mkdir(destination)
    if not made then return nil, make_err end
    local called, iterator, state = pcall(lfs.dir, source)
    if not called then return nil, iterator end
    for entry in iterator, state do
        if entry ~= "." and entry ~= ".." then
            local source_entry = source .. "/" .. entry
            if not skip or not skip[source_entry] then
                local destination_entry = destination .. "/" .. entry
                local entry_attr = lfs.symlinkattributes(source_entry)
                local ok, err
                if entry_attr and entry_attr.mode == "directory" then
                    ok, err = copy_tree(source_entry, destination_entry, skip)
                elseif entry_attr and entry_attr.mode == "file" then
                    ok, err = copy_file(source_entry, destination_entry)
                else
                    ok, err = nil, "unsupported entry in hash sidecar directory"
                end
                if not ok then return nil, err end
            end
        end
    end
    return sync_directory_contents(destination)
end

local function encode_json(value)
    local ok, encoded = pcall(json.encode, value)
    if not ok or type(encoded) ~= "string" then
        return nil, "could not serialize metadata backup state"
    end
    return encoded
end

local function read_json(path)
    local content, err = read_bytes(path)
    if not content then return nil, err end
    local ok, decoded = pcall(json.decode, content)
    if not ok or type(decoded) ~= "table" then
        return nil, "malformed metadata backup state"
    end
    return decoded
end

local function write_json(path, value)
    local encoded, err = encode_json(value)
    if not encoded then return nil, err end
    local ok
    ok, err = write_bytes(path, encoded)
    if not ok then return nil, err end
    local verified
    verified, err = read_json(path)
    if not verified then
        remove_file(path)
        return nil, err
    end
    return true
end

local function ensure_free_space(path, required)
    local ok, free = pcall(function()
        return select(2, ffiutil.df(ffiutil.dirname(path)))
    end)
    if ok and type(free) == "number" and free < required + SPACE_MARGIN then
        return nil, "not enough free space to update this EPUB safely"
    end
    return true
end

return {
    HAS_CHMOD = HAS_CHMOD, atomic_replace_file = atomic_replace_file, copy_file = copy_file,
    copy_tree = copy_tree, ensure_free_space = ensure_free_space, ensure_writable = ensure_writable,
    exists = exists, files_equal = files_equal, make_path_durable = make_path_durable, move_file = move_file,
    preserve_permissions = preserve_permissions, read_json = read_json, regular_file = regular_file,
    remove_file = remove_file, sync_directory = sync_directory,
    sync_directory_contents = sync_directory_contents, sync_file = sync_file, write_bytes = write_bytes,
    write_json = write_json,
}
