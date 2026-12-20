-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Item table cache part: folder signatures that tell when a cached listing is out of date.
---@param ctx table
return function(ctx)
    local lfs = require("libs/libkoreader-lfs")
    local now = ctx.now
    local PERSISTED_TREE_DEPTH = 2
    local PERSISTED_TREE_DIR_MAX = 256
    local PERSISTED_TREE_ENTRY_MAX = 4096
    local build_tree_signature, directory_signature

    local function attr_signature(attr)
        return table.concat({
            tostring(attr.modification or 0), tostring(attr.change or 0),
            tostring(attr.size or 0), tostring(attr.ino or 0),
        }, ":")
    end

    directory_signature = function(path)
        local attr = lfs.attributes(path)
        if type(attr) == "table" then return attr_signature(attr) end
        return tostring(lfs.attributes(path, "modification") or 0)
    end

    -- Timestamps are whole seconds and FAT32 keeps 2 s steps, so a folder changed just after a scan can keep the
    -- scan's timestamp: one in that window counts as changed. Later ones (a fast-clocked computer) do not.
    local function changed_near_scan(modification, value)
        local started = value and value.scanned_at
        if type(started) ~= "number" or type(modification) ~= "number" then return false end
        local finished = value.scanned_until
        return modification >= started - 1
            and (type(finished) ~= "number" or modification <= finished + 1)
    end

    -- Calibre rewrites metadata.calibre in the library root after every send, update and delete. Folder timestamps
    -- miss some (overwritten books, deep Author/ folders): listings in or above a Calibre library record its signature.
    local CALIBRE_METADATA_FILES = { "metadata.calibre", ".metadata.calibre" }

    local function strip_trailing_slashes(path)
        return (path:gsub("(.)/+$", "%1"))
    end

    -- True when the paths are equal or one contains the other.
    local function paths_related(a, b)
        if a == b then return true end
        local inside, outside = a, b
        if #a < #b then inside, outside = b, a end
        if outside == "/" then return inside:sub(1, 1) == "/" end
        return inside:sub(1, #outside + 1) == outside .. "/"
    end

    -- Returns the book list's signature ("missing" when absent) and timestamp.
    local function calibre_signature(root)
        local prefix = root == "/" and "" or root
        for _i, name in ipairs(CALIBRE_METADATA_FILES) do
            local attr = lfs.attributes(prefix .. "/" .. name)
            if type(attr) == "table" and attr.mode == "file" then
                return attr_signature(attr), attr.modification
            end
        end
        return "missing"
    end

    -- Wireless always writes into inbox_dir, recorded even before Calibre
    -- has created its book list there so that the first send is noticed.
    -- Other libraries (e.g. written over USB) are found above the listing.
    -- Runs only on a full scan, which already reads the whole folder.
    local function calibre_signatures(path)
        if type(path) ~= "string" or path == "" then return nil end
        path = strip_trailing_slashes(path)
        local signatures
        local inbox = G_reader_settings and G_reader_settings:readSetting("inbox_dir")
        if type(inbox) == "string" and inbox ~= "" then
            inbox = strip_trailing_slashes(inbox)
            if paths_related(path, inbox) then
                signatures = { [inbox] = calibre_signature(inbox) }
            end
        end
        local dir = path
        while dir and dir ~= "" and dir ~= "/" do
            local signature = calibre_signature(dir)
            if signature ~= "missing" then
                signatures = signatures or {}
                signatures[dir] = signature
            end
            dir = dir:match("^(.+)/[^/]*$")
        end
        return signatures
    end

    local function calibre_unchanged(value)
        for root, expected in pairs(value.calibre_signatures or {}) do
            local current, modification = calibre_signature(root)
            if current ~= expected or changed_near_scan(modification, value) then
                return false
            end
        end
        return true
    end

    -- Also reports whether any child directory changed near the value's scan.
    local function child_directory_signatures(item_table, value)
        local signatures = {}
        local near_scan = false
        for _i, item in ipairs(item_table or {}) do
            if item.attr and item.attr.mode == "directory" and type(item.path) == "string" then
                local attr = lfs.attributes(item.path)
                if type(attr) == "table" then
                    signatures[item.path] = attr_signature(attr)
                    near_scan = near_scan or changed_near_scan(attr.modification, value)
                else
                    signatures[item.path] = directory_signature(item.path)
                end
            end
        end
        return signatures, near_scan
    end

    -- True when the freshly scanned map matches the stored one, in both
    -- directions: a child removed from the listing invalidates the stored map.
    local function signatures_match(stored, fresh)
        if type(stored) ~= "table" then return false end
        for path, signature in pairs(fresh) do
            if stored[path] ~= signature then return false end
        end
        for path in pairs(stored) do
            if not fresh[path] then return false end
        end
        return true
    end

    -- Validates the cached listing's child directories (one lfs.attributes each). Repeat lookups skip the scan for
    -- CHILD_VALIDATION_TTL_S, and the scanned map stays on the value so repopulating callers don't scan again.
    local CHILD_VALIDATION_TTL_S = 5
    local function validate_children(value, path)
        if type(path) == "string"
                and changed_near_scan(lfs.attributes(path, "modification"), value) then
            return false
        end
        if not calibre_unchanged(value) then return false end
        if value.recursive then
            local signatures = value.child_directory_signatures
            if type(signatures) ~= "table" or next(signatures) == nil then return false end
            for dir, signature in pairs(signatures) do
                if type(dir) ~= "string" then return false end
                local attributes = lfs.attributes(dir)
                if not attributes or attr_signature(attributes) ~= signature
                        or not value.scanned_at
                        or changed_near_scan(attributes.modification, value) then
                    return false
                end
            end
            return true
        end
        if value.last_children_check and value.last_children_ok
                and now() - value.last_children_check < CHILD_VALIDATION_TTL_S then
            return true
        end
        local fresh, near_scan = child_directory_signatures(value.table, value)
        local ok = not near_scan and signatures_match(value.child_directory_signatures, fresh)
        value.child_directory_signatures = fresh
        value.last_children_check = now()
        value.last_children_ok = ok
        return ok
    end

    build_tree_signature = function(root, full_tree)
        if not full_tree then
            local attr = lfs.attributes(root)
            if type(attr) ~= "table" or attr.mode ~= "directory" then
                return nil, "failed", "root_unavailable"
            end
            return { [root] = attr_signature(attr) }, "root"
        end
        local signature = {}
        local directory_count = 0
        local entry_count = 0
        local failure_reason

        local function walk(path, depth)
            local attr = lfs.attributes(path)
            if type(attr) ~= "table" or attr.mode ~= "directory" then
                failure_reason = "not_directory"
                return false
            end
            directory_count = directory_count + 1
            if directory_count > PERSISTED_TREE_DIR_MAX then
                failure_reason = "directory_limit"
                return false
            end
            signature[path] = attr_signature(attr)
            if depth >= PERSISTED_TREE_DEPTH then return true end

            local ok_dir, iterator, directory = pcall(lfs.dir, path)
            if not ok_dir or type(iterator) ~= "function" then
                failure_reason = "directory_open"
                return false
            end
            while true do
                local ok_next, child = pcall(iterator, directory)
                if not ok_next then
                    failure_reason = "directory_read"
                    return false
                end
                if child == nil then break end
                if child ~= "." and child ~= ".." and child:sub(1, 1) ~= "."
                        and child:sub(-4) ~= ".sdr" then
                    entry_count = entry_count + 1
                    if entry_count > PERSISTED_TREE_ENTRY_MAX then
                        failure_reason = "entry_limit"
                        return false
                    end
                    local child_path = path .. "/" .. child
                    if lfs.attributes(child_path, "mode") == "directory"
                            and not walk(child_path, depth + 1) then return false end
                end
            end
            return true
        end

        if walk(root, 0) then return signature, "full" end

        -- A persisted listing is still useful with the same root-directory
        -- validation used by the in-memory cache. Large or partly unreadable
        -- trees should not silently discard the entire snapshot.
        local root_attr = lfs.attributes(root)
        if type(root_attr) ~= "table" or root_attr.mode ~= "directory" then
            return nil, "failed", failure_reason or "root_unavailable"
        end
        return { [root] = attr_signature(root_attr) }, "root",
            failure_reason or "tree_unavailable"
    end

    local function tree_signature_matches(signature)
        if type(signature) ~= "table" then return false end
        local count = 0
        for path, expected in pairs(signature) do
            count = count + 1
            if count > PERSISTED_TREE_DIR_MAX or type(path) ~= "string"
                    or type(expected) ~= "string"
                    or directory_signature(path) ~= expected then return false end
        end
        return count > 0
    end

    ctx.attr_signature, ctx.directory_signature = attr_signature, directory_signature
    ctx.build_tree_signature = build_tree_signature
    ctx.calibre_signatures, ctx.calibre_unchanged = calibre_signatures, calibre_unchanged
    ctx.child_directory_signatures, ctx.validate_children = child_directory_signatures, validate_children
    ctx.tree_signature_matches, ctx.strip_trailing_slashes = tree_signature_matches, strip_trailing_slashes
end
