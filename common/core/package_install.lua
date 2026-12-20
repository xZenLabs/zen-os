-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Downloads, verifies, unpacks and swaps in a plugin package: the ZenOS updater and the ZenPM installer.
-- Loaded on demand; ffi/archiver too.
local Files = require("common/core/files")
local logger = require("common/core/zen_logger").new("package_install")

---@class ZenPackageInstall
local M = {}

M.USER_AGENT = "zenos.koplugin"

local REDIRECTS = { [301] = true, [302] = true, [307] = true, [308] = true }

-- scheme and host lowercased; the path keeps its query, "/" when empty.
---@param url? string
---@return string? scheme
---@return string? host
---@return string? path
function M.parse_url(url)
    if type(url) ~= "string" then return nil end
    local scheme, host, path = url:match("^(https?)://([^/%?#]+)([^#]*)$")
    if not scheme or not host then return nil end
    if path == "" then path = "/" end
    return scheme:lower(), host:lower(), path
end

---@param base_url string
---@param location? string
---@return string?
function M.resolve_redirect(base_url, location)
    if type(location) ~= "string" or location == "" then return nil end
    if location:match("^https?://") then return location end
    local scheme, host, base_path = M.parse_url(base_url)
    if not scheme then return nil end
    if location:sub(1, 1) == "/" then return scheme .. "://" .. host .. location end
    local base_dir = base_path:match("^(.*)/") or "/"
    if base_dir == "" then base_dir = "/" end
    return scheme .. "://" .. host .. base_dir .. location
end

---@param sha? string
---@return boolean
function M.is_sha256(sha)
    return type(sha) == "string" and #sha == 64 and sha:match("^[0-9a-fA-F]+$") ~= nil
end

---@param path string
---@return string?
function M.sha256(path)
    local ok_sha, sha2 = pcall(require, "ffi/sha2")
    if not ok_sha or not sha2 or not sha2.sha256 then return nil end
    local file = io.open(path, "rb")
    if not file then return nil end
    local append = sha2.sha256()
    while true do
        local chunk = file:read(64 * 1024)
        if not chunk then break end
        append(chunk)
    end
    file:close()
    local ok, digest = pcall(append)
    return ok and type(digest) == "string" and digest:lower() or nil
end

-- Fetches url into dest once HEAD requests have followed its redirects, each hop checked by trusted(url).
-- true, or false + the HTTP status or LuaSocket error of a failed transfer, or false, nil + why it was
-- refused ("write" also returns the open error).
---@param url string
---@param dest string
---@param expected_sha256 string
---@param trusted fun(url: string): boolean
---@return boolean
---@return (number|string)?
---@return string?
---@return string?
function M.download(url, dest, expected_sha256, trusted)
    if not trusted(url) then return false, nil, "untrusted origin url" end
    if not M.is_sha256(expected_sha256) then return false, nil, "missing sha256 digest" end
    local ok_ssl, https = pcall(require, "ssl.https")
    local ok_ltn, ltn12 = pcall(require, "ltn12")
    if not ok_ssl or not ok_ltn then return false, nil, "ssl.https not available" end

    -- HEAD first, so nothing partial is written for a redirect.
    local resolved = url
    for _hop = 1, 5 do
        local _body, code, headers = https.request{
            url = resolved,
            method = "HEAD",
            headers = { ["User-Agent"] = M.USER_AGENT },
            sink = ltn12.sink.null(),
        }
        if not (REDIRECTS[code] and headers and headers.location) then break end
        local next_url = M.resolve_redirect(resolved, headers.location)
        if not next_url or not trusted(next_url) then return false, nil, "untrusted redirect origin" end
        resolved = next_url
    end
    if not trusted(resolved) then return false, nil, "untrusted download origin" end

    local file, open_err = io.open(dest, "wb")
    if not file then
        logger.warn("download target not writable:", open_err)
        return false, nil, "write", open_err
    end
    local _body, code = https.request{
        url = resolved,
        headers = { ["User-Agent"] = M.USER_AGENT },
        sink = ltn12.sink.file(file),
    }
    pcall(file.close, file) -- the sink closes it at EOF
    if code ~= 200 then
        os.remove(dest)
        return false, code or "no response"
    end
    local actual = M.sha256(dest)
    if actual ~= expected_sha256:lower() then
        os.remove(dest)
        return false, nil, actual and "sha256 mismatch" or "sha256 tool unavailable"
    end
    return true
end

local function zip_entries(zip_path)
    local reader = require("ffi/archiver").Reader:new()
    if not reader:open(zip_path) then
        logger.warn("archive open failed:", tostring(reader.err))
        return nil
    end
    local entries = {}
    for entry in reader:iterate() do entries[#entries + 1] = entry.path end
    local read_error = reader.err
    reader:close()
    if read_error then
        logger.warn("archive listing failed:", tostring(read_error))
        return nil
    end
    if #entries == 0 then
        logger.warn("archive contains no entries")
        return nil
    end
    return entries
end

local function unsafe_entry(entry)
    if entry == "" or entry:sub(1, 1) == "/" or entry:sub(1, 1) == "\\" then return true end
    for component in entry:gmatch("[^/\\]+") do
        if component == ".." then return true end
    end
    return false
end

-- Every entry sits inside one folder named root_name. Reasons: "zip list failed" (unreadable or
-- empty), "unsafe zip entry path", "unexpected zip root", "zip missing plugin root".
---@param zip_path string
---@param root_name string
---@return boolean
---@return string?
function M.validate_zip(zip_path, root_name)
    local entries = zip_entries(zip_path)
    if not entries then return false, "zip list failed" end
    local prefix, saw_root = root_name .. "/", false
    for _i, entry in ipairs(entries) do
        if unsafe_entry(entry) then
            logger.warn("unsafe zip entry:", entry)
            return false, "unsafe zip entry path"
        end
        if entry ~= root_name and entry:sub(1, #prefix) ~= prefix then
            logger.warn("unexpected zip root entry:", entry)
            return false, "unexpected zip root"
        end
        saw_root = true
    end
    if not saw_root then return false, "zip missing plugin root" end
    logger.dbg("zip layout ok root=", root_name, "entries=", #entries)
    return true
end

---@param zip_path string
---@param destination string
---@return boolean
---@return string?
function M.extract(zip_path, destination)
    local reader = require("ffi/archiver").Reader:new()
    if not reader:open(zip_path) then return false, reader.err or "archive open failed" end
    local extracted = 0
    for entry in reader:iterate() do
        if entry.mode ~= "file" and entry.mode ~= "directory" then
            reader:close()
            return false, "unsupported archive entry type: " .. tostring(entry.mode)
        end
        if not reader:extractToPath(entry.path, destination .. "/" .. entry.path) then
            local err = reader.err or ("failed to extract " .. entry.path)
            reader:close()
            return false, err
        end
        extracted = extracted + 1
    end
    local read_error = reader.err
    reader:close()
    if read_error then return false, read_error end
    if extracted == 0 then return false, "archive contains no entries" end
    return true
end

-- Frozen: installed updaters run this check on every future package, whatever its layout.
---@param root string
---@return boolean
---@return string?
function M.validate_tree(root)
    if not Files.is_dir(root) then
        logger.warn("plugin folder missing:", root)
        return false, "plugin folder missing"
    end
    for _i, rel in ipairs({ "_meta.lua", "main.lua" }) do
        if not Files.is_readable_file(root .. "/" .. rel) then
            logger.warn("plugin missing required file:", root .. "/" .. rel)
            return false, "missing " .. rel
        end
    end
    return true
end

local function rename(source, destination)
    local ok, err = os.rename(source, destination)
    if not ok then logger.warn("rename failed", source, "->", destination, tostring(err)) end
    return ok == true
end

-- Unpacks a validated zip into plugins_dir/stage_name, then swaps it in for plugins_dir/name, keeping
-- the old folder as name.backup until the new one checks out. opts.allow_fresh: no installed folder
-- needed. The zip is removed whatever happens. Returns true, or false + the step that failed:
-- "restore", "stage", "unpack", "staged", "active", "backup", "activate", "invalid", or "rollback"
-- (activate or invalid, and the backup could not be put back either).
---@param zip_path string
---@param plugins_dir string
---@param name string
---@param stage_name string
---@param opts? {allow_fresh?: boolean}
---@return boolean
---@return string?
function M.install(zip_path, plugins_dir, name, stage_name, opts)
    local active = plugins_dir .. "/" .. name
    local backup = active .. ".backup"
    local stage = plugins_dir .. "/" .. stage_name
    local staged = stage .. "/" .. name
    logger.dbg("install active=", active, "backup=", backup, "staged=", staged, "zip=", zip_path)

    local function fail(step, reason)
        logger.warn("install failed at", step, tostring(reason or ""))
        Files.remove_tree(stage)
        os.remove(zip_path)
        return false, step
    end
    local function rollback(step)
        logger.warn("rollback start from backup")
        Files.remove_tree(active)
        local restored = rename(backup, active)
        logger.warn("rollback done ok=", tostring(restored))
        return fail(restored and step or "rollback")
    end

    -- Leftovers of an interrupted install: an old swap may have stopped with only the backup in place.
    Files.remove_tree(stage)
    if not Files.exists(active) and Files.exists(backup) then
        logger.warn("active folder missing; restoring from backup before install")
        if not rename(backup, active) then return fail("restore") end
    end
    Files.remove_tree(backup)

    if not Files.make_dirs(stage) then return fail("stage") end
    local unpacked, unpack_err = M.extract(zip_path, stage)
    if not unpacked then return fail("unpack", unpack_err) end
    local staged_ok, staged_reason = M.validate_tree(staged)
    if not staged_ok then return fail("staged", "staged validation failed: " .. staged_reason) end

    local had_active = Files.exists(active)
    if not had_active and not (opts and opts.allow_fresh) then return fail("active", active) end
    if had_active and not rename(active, backup) then return fail("backup") end
    if not rename(staged, active) then
        if had_active then return rollback("activate") end
        return fail("activate")
    end
    Files.remove_tree(stage)

    local active_ok, active_reason = M.validate_tree(active)
    if not active_ok then
        logger.warn("post-swap validation failed:", active_reason)
        if had_active then return rollback("invalid") end
        Files.remove_tree(active)
        return fail("invalid")
    end
    Files.remove_tree(backup)
    os.remove(zip_path)
    return true
end

return M
