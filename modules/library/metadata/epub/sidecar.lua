-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Sidecar metadata that moves with the EPUB: staged custom_metadata.lua and hash sidecar copies.
local ffi = require("ffi")
local ffiutil = require("ffi/util")
local lfs = require("libs/libkoreader-lfs")
local remove_tree = require("common/core/files").remove_tree
local Files = require("modules/library/metadata/epub/files")
local copy_file, copy_tree, exists = Files.copy_file, Files.copy_tree, Files.exists
local make_path_durable, move_file = Files.make_path_durable, Files.move_file
local regular_file, remove_file, sync_directory = Files.regular_file, Files.remove_file, Files.sync_directory
local sync_directory_contents, write_bytes = Files.sync_directory_contents, Files.write_bytes

local SIDECAR_NAME = "/custom_metadata.lua"
local SIDECAR_NEW_SUFFIX = ".zen-metadata.new"
local SIDECAR_OLD_SUFFIX = ".zen-metadata.old"

local function canonical_sidecar_target(path)
    if type(path) ~= "string" or path:sub(-#SIDECAR_NAME) ~= SIDECAR_NAME then
        return nil
    end
    local absolute = path:sub(1, 1) == "/"
        or ffi.os == "Windows" and (path:match("^%a:[/\\]") or path:match("^[/\\][/\\]"))
    if not absolute then return nil end
    local parent = ffiutil.realpath(ffiutil.dirname(path))
    if not parent then return nil end
    local separator = parent:match("[/\\]$") and "" or "/"
    local canonical = parent .. separator .. SIDECAR_NAME:sub(2)
    return ffi.os == "Windows" and canonical:lower() or canonical
end

local function canonical_sidecar_directory(path)
    if type(path) ~= "string" or path:sub(-4) ~= ".sdr" then return nil end
    local absolute = path:sub(1, 1) == "/"
        or ffi.os == "Windows" and (path:match("^%a:[/\\]") or path:match("^[/\\][/\\]"))
    if not absolute then return nil end
    local parent = ffiutil.realpath(ffiutil.dirname(path))
    if not parent then return nil end
    local name = path:match("([^/\\]+)$")
    if not name then return nil end
    local separator = parent:match("[/\\]$") and "" or "/"
    local canonical = parent .. separator .. name
    return ffi.os == "Windows" and canonical:lower() or canonical
end

local function direct_hash_sidecar_directory(book_path)
    if not regular_file(book_path) then return nil end
    local hash = require("util").partialMD5(book_path)
    if type(hash) ~= "string" or #hash < 2 then return nil end
    local loaded, DocSettings = pcall(require, "docsettings")
    if not loaded or type(DocSettings.getSidecarStorage) ~= "function" then return nil end
    local storage = DocSettings.getSidecarStorage("hash")
    if type(storage) ~= "string" or storage == "" then return nil end
    return storage .. "/" .. hash:sub(1, 2) .. "/" .. hash .. ".sdr"
end

local function sidecar_directory_fingerprint(directory)
    local attr = lfs.symlinkattributes(directory)
    if not attr then return nil end
    if attr.mode ~= "directory" then return nil, "invalid hash sidecar directory" end
    local update = require("ffi/sha2").md5()
    local function walk(path, relative)
        local called, iterator, state = pcall(lfs.dir, path)
        if not called then return nil, iterator end
        local entries = {}
        for entry in iterator, state do
            if entry ~= "." and entry ~= ".." then entries[#entries + 1] = entry end
        end
        table.sort(entries)
        for _i, entry in ipairs(entries) do
            local entry_path = path .. "/" .. entry
            local entry_relative = relative == "" and entry or relative .. "/" .. entry
            local entry_attr = lfs.symlinkattributes(entry_path)
            if not entry_attr then return nil, "hash sidecar entry disappeared" end
            if entry_attr.mode == "directory" then
                update("D\0" .. entry_relative .. "\0")
                local ok, err = walk(entry_path, entry_relative)
                if not ok then return nil, err end
            elseif entry_attr.mode == "file" then
                update("F\0" .. entry_relative .. "\0" .. tostring(entry_attr.size) .. "\0")
                local file, err = io.open(entry_path, "rb")
                if not file then return nil, err end
                local read = 0
                while true do
                    local chunk = file:read(64 * 1024)
                    if not chunk then break end
                    read = read + #chunk
                    update(chunk)
                end
                file:close()
                if read ~= entry_attr.size then return nil, "short hash sidecar read" end
            else
                return nil, "unsupported entry in hash sidecar directory"
            end
        end
        return true
    end
    local ok, err = walk(directory, "")
    if not ok then return nil, err end
    return update()
end

local function current_hash_sidecar_fingerprint(book_path)
    local directory = direct_hash_sidecar_directory(book_path)
    if not directory then return nil end
    return sidecar_directory_fingerprint(directory)
end

local function hash_sidecar_artifacts(target, book_path)
    local owner = require("ffi/sha2").md5(ffiutil.realpath(book_path) or book_path)
    local prefix = target .. ".zen-metadata." .. owner
    return prefix .. ".new", prefix .. ".old"
end

local function sidecar_belongs_to_book(target, book_path, candidates, directory_target)
    local canonicalize = directory_target
        and canonical_sidecar_directory or canonical_sidecar_target
    local canonical = canonicalize(target)
    if not canonical then return false end
    local loaded, DocSettings = pcall(require, "docsettings")
    if not loaded or type(DocSettings.getSidecarDir) ~= "function" then return false end
    if not directory_target then
        for _i, location in ipairs({ "doc", "dir" }) do
            local called, directory = pcall(DocSettings.getSidecarDir,
                DocSettings, book_path, location)
            if called and type(directory) == "string" then
                if canonicalize(directory .. SIDECAR_NAME) == canonical then return true end
            end
        end
    end
    for _i, candidate in ipairs(candidates or { book_path }) do
        local directory = direct_hash_sidecar_directory(candidate)
        local expected = directory_target and directory
            or directory and directory .. SIDECAR_NAME
        if expected and canonicalize(expected) == canonical then return true end
    end
    return false
end

local function validate_sidecar_update(update, initial, book_path, candidates)
    if update == nil then return true end
    if update.kind == "group" then
        if type(update.updates) ~= "table" or #update.updates < 1
                or #update.updates > 2 then
            return nil, "invalid grouped sidecar transaction"
        end
        for _i, child in ipairs(update.updates) do
            if type(child) ~= "table" or child.kind == "group" then
                return nil, "invalid grouped sidecar transaction"
            end
            local ok, err = validate_sidecar_update(
                child, initial, book_path, candidates)
            if not ok then return nil, err end
        end
        return true
    end
    if update.kind == "directory" then
        local expected_stage, expected_old = hash_sidecar_artifacts(
            update.target, book_path)
        if type(update.source) ~= "string"
                or type(update.target) ~= "string"
                or type(update.stage) ~= "string"
                or type(update.old) ~= "string"
                or type(update.had_target) ~= "boolean"
                or update.source == update.target
                or update.stage ~= expected_stage
                or update.old ~= expected_old then
            return nil, "invalid hash sidecar transaction"
        end
        local source_matches = sidecar_belongs_to_book(
            update.source, book_path, candidates, true)
        local target_matches = sidecar_belongs_to_book(
            update.target, book_path, candidates, true)
        if not source_matches or not target_matches then
            return nil, "hash sidecar transaction does not belong to this EPUB"
        end
        if initial then
            if lfs.symlinkattributes(update.source, "mode") ~= "directory"
                    or lfs.symlinkattributes(update.stage, "mode") ~= "directory"
                    or exists(update.old)
                    or exists(update.target) ~= update.had_target then
                return nil, "hash sidecar changed before EPUB replacement"
            end
        end
        return true
    end
    if type(update) ~= "table"
            or type(update.target) ~= "string"
            or type(update.stage) ~= "string"
            or type(update.old) ~= "string"
            or type(update.delete) ~= "boolean"
            or type(update.had_target) ~= "boolean"
            or update.target:sub(-#SIDECAR_NAME) ~= SIDECAR_NAME
            or update.stage ~= update.target .. SIDECAR_NEW_SUFFIX
            or update.old ~= update.target .. SIDECAR_OLD_SUFFIX then
        return nil, "invalid sidecar transaction"
    end
    if not sidecar_belongs_to_book(update.target, book_path, candidates, false) then
        return nil, "sidecar transaction does not belong to this EPUB"
    end
    if initial then
        if exists(update.old) or exists(update.target) ~= update.had_target then
            return nil, "sidecar changed before EPUB replacement"
        end
        if update.delete then
            if not update.had_target or exists(update.stage) then
                return nil, "invalid sidecar deletion transaction"
            end
        elseif not regular_file(update.stage) then
            return nil, "staged sidecar metadata is missing"
        end
    end
    return true
end

local function rollback_sidecar(update)
    if not update then return true end
    if update.kind == "group" then
        for index = #update.updates, 1, -1 do
            local ok, err = rollback_sidecar(update.updates[index])
            if not ok then return nil, err end
        end
        return true
    end
    local remove = update.kind == "directory" and remove_tree or remove_file
    if exists(update.old) then
        local ok, err = remove(update.target)
        if not ok then return nil, err end
        ok, err = move_file(update.old, update.target)
        if not ok then return nil, err end
    elseif not update.had_target then
        local ok, err = remove(update.target)
        if not ok then return nil, err end
    end
    local ok, err = remove(update.stage)
    if not ok then return nil, err end
    return sync_directory(update.target)
end

local function commit_sidecar(update)
    if not update then return true end
    if update.kind == "group" then
        for _i, child in ipairs(update.updates) do
            local ok, err = commit_sidecar(child)
            if not ok then return nil, err end
        end
        return true
    end
    local ok, err
    if update.had_target then
        ok, err = move_file(update.target, update.old)
        if not ok then return nil, err end
        ok, err = sync_directory(update.target)
        if not ok then return nil, err end
    end
    if not update.delete then
        ok, err = move_file(update.stage, update.target)
        if not ok then return nil, err end
        ok, err = sync_directory(update.target)
        if not ok then return nil, err end
    end
    return true
end

local function finish_sidecar(update, committed)
    if not update then return true end
    if update.kind == "group" then
        local start, stop, step = 1, #update.updates, 1
        if not committed then start, stop, step = #update.updates, 1, -1 end
        for index = start, stop, step do
            local ok, err = finish_sidecar(update.updates[index], committed)
            if not ok then return nil, err end
        end
        return true
    end
    if not committed then return rollback_sidecar(update) end
    local remove = update.kind == "directory" and remove_tree or remove_file
    local ok, err = remove(update.old)
    if not ok then return nil, err end
    ok, err = remove(update.stage)
    if not ok then return nil, err end
    return sync_directory(update.target)
end

local function recover_hash_sidecar_target(target, book_path)
    local stage, old = hash_sidecar_artifacts(target, book_path)
    local ok, err = remove_tree(stage)
    if not ok then return nil, err end
    if exists(target) then
        ok, err = remove_tree(old)
    elseif exists(old) then
        ok, err = move_file(old, target)
    end
    if not ok then return nil, err end
    return sync_directory(target)
end

local function update_staged_hash_identity(directory, book_path, staged_book)
    local DocSettings = require("docsettings")
    local filename = type(DocSettings.getSidecarFilename) == "function"
        and DocSettings.getSidecarFilename(book_path)
        or "metadata." .. (book_path:match(".*%.(.+)") or "_") .. ".lua"
    local sidecar = directory .. "/" .. filename
    if not regular_file(sidecar) then return true end
    local loader, load_err = loadfile(sidecar)
    local called, data
    if loader then called, data = pcall(loader) end
    if not loader or not called or type(data) ~= "table" then
        return nil, load_err or data or "invalid hash sidecar settings"
    end
    local hash = require("util").partialMD5(staged_book)
    if type(hash) ~= "string" then return nil, "could not hash staged EPUB" end
    data.partial_md5_checksum = hash
    data.doc_path = book_path
    local content = "return " .. require("dump")(data, nil, true) .. "\n"
    local ok, err = write_bytes(sidecar, content)
    if not ok then return nil, err end
    loader, load_err = loadfile(sidecar)
    if loader then called, data = pcall(loader) end
    if not loader or not called or type(data) ~= "table"
            or data.partial_md5_checksum ~= hash or data.doc_path ~= book_path then
        return nil, load_err or data or "invalid rewritten hash sidecar settings"
    end
    return true
end

local function prepare_hash_sidecar(path, staged_book, update, allowed_existing_hash,
        allowed_sidecar_fingerprint)
    local source = direct_hash_sidecar_directory(path)
    local target = direct_hash_sidecar_directory(staged_book)
    if not source or not target or source == target then return true, update end
    local source_mode = lfs.symlinkattributes(source, "mode")
    if not source_mode then return true, update end
    if source_mode ~= "directory" then return nil, "invalid hash sidecar directory" end
    local folds_custom = update and canonical_sidecar_target(update.target)
        == canonical_sidecar_target(source .. SIDECAR_NAME)

    local ok, err = make_path_durable(ffiutil.dirname(target))
    if not ok then return nil, err end
    local staged_hash = require("util").partialMD5(staged_book)
    if exists(target) then
        local fingerprint, fingerprint_err = sidecar_directory_fingerprint(target)
        if staged_hash ~= allowed_existing_hash
                or not allowed_sidecar_fingerprint
                or fingerprint ~= allowed_sidecar_fingerprint then
            return nil, fingerprint_err
                or "the destination hash sidecar changed or belongs to another book"
        end
    end
    ok, err = recover_hash_sidecar_target(target, path)
    if not ok then return nil, err end

    local stage, old = hash_sidecar_artifacts(target, path)
    local skip = folds_custom and {
        [update.stage] = true,
        [update.old] = true,
    } or nil
    ok, err = copy_tree(source, stage, skip)
    if not ok then
        remove_tree(stage)
        return nil, err
    end

    if folds_custom then
        local staged_custom = stage .. SIDECAR_NAME
        if update.delete then
            ok, err = remove_file(staged_custom)
        else
            ok, err = copy_file(update.stage, staged_custom)
        end
        if ok then ok, err = sync_directory_contents(stage) end
        local removed, remove_err = remove_file(update.stage)
        if ok and not removed then ok, err = nil, remove_err end
        if not ok then
            remove_tree(stage)
            return nil, err
        end
    end
    ok, err = update_staged_hash_identity(stage, path, staged_book)
    if not ok then
        remove_tree(stage)
        return nil, err
    end
    ok, err = sync_directory(stage)
    if not ok then
        remove_tree(stage)
        return nil, err
    end
    local directory_update = {
        kind = "directory",
        source = source,
        target = target,
        stage = stage,
        old = old,
        had_target = exists(target),
    }
    if update and not folds_custom then
        return true, { kind = "group", updates = { update, directory_update } }
    end
    return true, directory_update
end

local function prepare_sidecar(path, callback, metadata, callback_value, staged_book,
        allowed_existing_hash, allowed_sidecar_fingerprint)
    local update
    if callback then
        local called, accepted, update_or_err = pcall(callback, metadata, callback_value)
        if not called then return nil, accepted end
        if accepted ~= true then return nil, update_or_err or "sidecar preparation failed" end
        local ok, err = validate_sidecar_update(update_or_err, true, path, {
            path,
            staged_book,
        })
        if not ok then return nil, err end
        update = update_or_err
    end
    local ok, update_or_err = prepare_hash_sidecar(
        path, staged_book, update, allowed_existing_hash,
        allowed_sidecar_fingerprint)
    if not ok then
        rollback_sidecar(update)
        return nil, update_or_err
    end
    local valid, err = validate_sidecar_update(update_or_err, true, path, {
        path,
        staged_book,
    })
    if not valid then
        rollback_sidecar(update_or_err)
        return nil, err
    end
    return true, update_or_err
end

return {
    commit_sidecar = commit_sidecar, current_hash_sidecar_fingerprint = current_hash_sidecar_fingerprint,
    finish_sidecar = finish_sidecar, prepare_sidecar = prepare_sidecar, rollback_sidecar = rollback_sidecar,
    validate_sidecar_update = validate_sidecar_update,
}
