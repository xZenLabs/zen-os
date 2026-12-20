-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- The EPUB as a ZIP: container lookup, safe scans, inspection, and the repack that swaps in a new OPF.
local Archiver = require("ffi/archiver")
local ffi = require("ffi")
local lfs = require("libs/libkoreader-lfs")
local XML = require("modules/library/metadata/vendor/slaxdom")
local Files = require("modules/library/metadata/epub/files")
local Opf = require("modules/library/metadata/epub/opf")
local HAS_CHMOD, preserve_permissions = Files.HAS_CHMOD, Files.preserve_permissions
local regular_file, remove_file, sync_file = Files.regular_file, Files.remove_file, Files.sync_file
local attr_get, child_elements, expected_matches = Opf.attr_get, Opf.child_elements, Opf.expected_matches
local metadata_from_dom, parse_opf = Opf.metadata_from_dom, Opf.parse_opf

local MIMETYPE = "application/epub+zip"

local function parse_container(xml)
    local ok, document = pcall(XML.dom, XML, xml)
    if not ok or not document or not document.root or document.root.name ~= "container" then
        return nil, "could not parse META-INF/container.xml"
    end
    local rootfiles = {}
    local function visit(node)
        for _i, child in ipairs(child_elements(node)) do
            if child.name == "rootfile" and attr_get(child, "full-path") then
                rootfiles[#rootfiles + 1] = attr_get(child, "full-path")
            end
            visit(child)
        end
    end
    visit(document.root)
    if #rootfiles ~= 1 then
        return nil, "EPUBs with anything other than one package document are not supported"
    end
    local path = rootfiles[1]
    if path == "" or path:sub(1, 1) == "/" or path:find("\\", 1, true)
            or path:find("%z") then
        return nil, "the EPUB package path is unsafe"
    end
    for segment in path:gmatch("[^/]+") do
        if segment == "." or segment == ".." then
            return nil, "the EPUB package path is unsafe"
        end
    end
    return path
end

local function validate_zip_header(path, require_mimetype)
    local file, err = io.open(path, "rb")
    if not file then return nil, err end
    local header = file:read(30)
    if not header or #header ~= 30 or header:sub(1, 4) ~= "PK\003\004" then
        file:close()
        return nil, "the EPUB does not start with a ZIP file entry"
    end
    -- Only repacked output needs a first, uncompressed mimetype entry.
    if not require_mimetype then
        file:close()
        return true
    end
    local function uint16(offset)
        local low, high = header:byte(offset, offset + 1)
        return low + high * 256
    end
    local method = uint16(9)
    local name_length = uint16(27)
    local name = file:read(name_length)
    file:close()
    if name ~= "mimetype" then return nil, "the EPUB mimetype entry is not first" end
    if method ~= 0 then return nil, "the EPUB mimetype entry is compressed" end
    return true
end

local function open_reader(path)
    local reader = Archiver.Reader:new()
    if not reader:open(path) then return nil, reader.err or "could not open EPUB archive" end
    return reader
end

local function archive_path_is_safe(path)
    if type(path) ~= "string" or path == "" or path:sub(1, 1) == "/"
            or path:match("^%a:/") or path:find("\\", 1, true)
            or path:find("%z") then
        return false
    end
    local checked = path:sub(-1) == "/" and path:sub(1, -2) or path
    if checked == "" or checked:find("//", 1, true) then return false end
    for segment in checked:gmatch("[^/]+") do
        if segment == "." or segment == ".." then return false end
    end
    return true
end

local function scan_archive(path, capture, verify_all, scratch_path)
    local reader, err = open_reader(path)
    if not reader then return nil, err end
    if verify_all then
        scratch_path = scratch_path or path .. ".zen-metadata.entry"
        local removed
        removed, err = remove_file(scratch_path)
        if not removed then
            reader:close()
            return nil, err
        end
    end
    local function abort(message)
        reader:close()
        if scratch_path then remove_file(scratch_path) end
        return nil, message
    end
    local result = { paths = {}, contents = {} }
    local seen = {}
    for entry in reader:iterate() do
        if not archive_path_is_safe(entry.path) then
            return abort("the EPUB contains an unsafe archive entry path")
        end
        if seen[entry.path] then
            return abort("the EPUB contains duplicate archive entries")
        end
        seen[entry.path] = true
        if entry.mode == "file" then
            result.paths[#result.paths + 1] = entry.path
            if capture[entry.path] then
                local content = reader:extractToMemory(entry.path)
                if content == nil then
                    err = reader.err or ("could not read EPUB entry " .. entry.path)
                    return abort(err)
                end
                result.contents[entry.path] = content
            elseif verify_all then
                local extracted, extract_err = reader:extractToPath(
                    entry.path, scratch_path)
                if not extracted
                        or lfs.attributes(scratch_path, "size") ~= entry.size then
                    return abort(extract_err or reader.err
                        or ("could not read EPUB entry " .. entry.path))
                end
                local removed, remove_err = remove_file(scratch_path)
                if not removed then return abort(remove_err) end
            end
        elseif entry.mode ~= "directory" then
            return abort("the EPUB contains an unsupported non-file archive entry")
        end
    end
    err = reader.err
    reader:close()
    if scratch_path then
        local removed, remove_err = remove_file(scratch_path)
        if not removed then return nil, remove_err end
    end
    if err then return nil, err end
    return result
end

local function inspect_epub(path, verify_all, scratch_path)
    local regular = regular_file(path)
    if not regular then return nil, "EPUB path is not a regular file" end
    local ok, err = validate_zip_header(path)
    if not ok then return nil, err end
    local first
    first, err = scan_archive(path, {
        ["mimetype"] = true,
        ["META-INF/container.xml"] = true,
    }, verify_all, scratch_path)
    if not first then return nil, err end
    if first.contents.mimetype ~= MIMETYPE then
        return nil, "invalid EPUB mimetype entry"
    end
    local container = first.contents["META-INF/container.xml"]
    if not container then return nil, "EPUB is missing META-INF/container.xml" end
    local opf_path
    opf_path, err = parse_container(container)
    if not opf_path then return nil, err end
    local second
    second, err = scan_archive(path, { [opf_path] = true }, false)
    if not second then return nil, err end
    local opf_xml = second.contents[opf_path]
    if not opf_xml then return nil, "EPUB package document was not found in the archive" end
    local document, metadata
    document, metadata, err = parse_opf(opf_xml)
    if not document then return nil, err end
    return {
        paths = first.paths,
        opf_path = opf_path,
        opf_xml = opf_xml,
        metadata = metadata_from_dom(metadata),
    }
end

local function same_paths(left, right)
    if #left ~= #right then return false end
    local counts = {}
    for _i, path in ipairs(left) do counts[path] = (counts[path] or 0) + 1 end
    for _i, path in ipairs(right) do
        if not counts[path] then return false end
        counts[path] = counts[path] - 1
        if counts[path] == 0 then counts[path] = nil end
    end
    return next(counts) == nil
end

local function repack(source_path, stage_path, opf_path, edited_opf, scratch_path)
    remove_file(stage_path)
    local scratch_ok, scratch_err = remove_file(scratch_path)
    if not scratch_ok then return nil, scratch_err end
    local reader, err = open_reader(source_path)
    if not reader then return nil, err end
    local writer = Archiver.Writer:new()
    if not writer:open(stage_path, "epub") then
        reader:close()
        return nil, writer.err or "could not create temporary EPUB"
    end

    local failure
    if not writer:setZipCompression("store")
            or not writer:addFileFromMemory("mimetype", MIMETYPE, 0)
            or not writer:setZipCompression("deflate") then
        failure = writer.err or "could not write EPUB mimetype entry"
    end
    local wrote_opf = false
    if not failure then
        for entry in reader:iterate() do
            if entry.mode == "file" then
                if entry.path ~= "mimetype" then
                    if entry.path == opf_path then
                        wrote_opf = true
                        if not writer:addFileFromMemory(entry.path, edited_opf, 0) then
                            failure = writer.err
                                or ("could not write EPUB entry " .. entry.path)
                            break
                        end
                    else
                        local extracted, extract_err = reader:extractToPath(
                            entry.path, scratch_path)
                        if not extracted
                                or lfs.attributes(scratch_path, "size") ~= entry.size then
                            failure = extract_err or reader.err
                                or ("could not read EPUB entry " .. entry.path)
                            break
                        end
                        if HAS_CHMOD and ffi.C.chmod(scratch_path, 384) ~= 0 then
                            failure = "could not make temporary EPUB entry readable"
                            break
                        end
                        -- KOReader closes but retains this reader after addPath.
                        writer.archive_read_disk = nil
                        writer:addPath(entry.path, scratch_path, false, 0)
                        -- addPath returns false at EOF in supported KOReader releases.
                        if writer.err then
                            failure = writer.err
                                or ("could not write EPUB entry " .. entry.path)
                            break
                        end
                        local removed, remove_err = remove_file(scratch_path)
                        if not removed then
                            failure = remove_err
                            break
                        end
                    end
                end
            elseif entry.mode ~= "directory" then
                failure = "the EPUB contains an unsupported non-file archive entry"
                break
            end
        end
    end
    failure = failure or reader.err
    writer:close()
    reader:close()
    local removed, remove_err = remove_file(scratch_path)
    if not removed and not failure then failure = remove_err end
    if not wrote_opf and not failure then failure = "EPUB package entry disappeared while rewriting" end
    if failure then
        remove_file(stage_path)
        return nil, failure
    end
    local ok
    ok, err = preserve_permissions(source_path, stage_path)
    if ok then ok, err = sync_file(stage_path) end
    if not ok then remove_file(stage_path) end
    return ok, err
end

local function validate_stage(path, source, values, present, scratch_path, expected_opf)
    local ok, err = validate_zip_header(path, true)
    if not ok then return nil, err end
    local stage
    stage, err = inspect_epub(path, true, scratch_path)
    if not stage then return nil, err end
    if stage.opf_path ~= source.opf_path or not same_paths(stage.paths, source.paths) then
        return nil, "rewritten EPUB does not contain the same files as the original"
    end
    if expected_opf and stage.opf_xml ~= expected_opf then
        return nil, "rewritten EPUB package document did not match the edited metadata"
    end
    if not expected_matches(stage.metadata, values, present, true) then
        return nil, "rewritten EPUB metadata did not match the requested values"
    end
    return stage
end

return {
    inspect_epub = inspect_epub, repack = repack, same_paths = same_paths, validate_stage = validate_stage,
}
