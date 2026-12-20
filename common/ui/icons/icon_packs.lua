-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

local Archiver
local DataStorage = require("datastorage")
local json = require("json")
local lfs = require("libs/libkoreader-lfs")
local logger = require("common/core/zen_logger").new("icon_packs")
local remove_tree = require("common/core/files").remove_tree

---@class ZenIconPacks
local M = {}

local SCHEMA_VERSION = 1
local MAX_ZIP_SIZE = 25 * 1024 * 1024
local MAX_ENTRY_COUNT = 512
local MAX_ENTRY_SIZE = 5 * 1024 * 1024
local MAX_TOTAL_SIZE = 50 * 1024 * 1024
local MAX_JSON_SIZE = 64 * 1024

local resolved_icons = {}
local custom_icon_paths = {}
local dark_icon_cache = setmetatable({}, { __mode = "k" })
local active_config
local active_pack_dir
-- The pack this session's icons come from (picked when the map was built;
-- picking another applies after a restart), or nil.
local session_pack_id
local last_scan = { packs = {}, errors = {}, installed = {}, activated = {} }
local scanned = false
local activation_listeners = {} -- key -> function(activated), see onPacksActivated
local test_icons_root
local rename_path = os.rename
-- Bounded memo of icon lookups (resolve misses included; dirs are static until restart).
local LOOKUP_MAX = 256
local lookup_cache, lookup_count = {}, 0

local function remember(key, value)
    if lookup_count >= LOOKUP_MAX then lookup_cache, lookup_count = {}, 0 end
    lookup_cache[key] = value
    lookup_count = lookup_count + 1
    return value
end

local function is_safe_id(value)
    return type(value) == "string"
        and value:match("^[%w][%w._-]*$") ~= nil
        and #value <= 128
end

local function file_mode(path)
    return lfs.attributes(path, "mode")
end

local function direct_mode(path)
    if lfs.symlinkattributes then return lfs.symlinkattributes(path, "mode") end
    return file_mode(path)
end

local function file_size(path)
    return tonumber(lfs.attributes(path, "size"))
end

local function resolve_local_icon(dir, name)
    if type(dir) ~= "string" or type(name) ~= "string" or not is_safe_id(name) then
        return nil
    end
    dir = dir:gsub("/+$", "") .. "/"
    local stem, ext = name:match("^(.*)(%.[Ss][Vv][Gg])$")
    if not stem then stem, ext = name:match("^(.*)(%.[Pp][Nn][Gg])$") end
    if stem and is_safe_id(stem) then
        local path = dir .. stem .. ext:lower()
        if file_mode(path) == "file" then return path end
    end
    for _i, suffix in ipairs({ ".svg", ".png" }) do
        local path = dir .. name .. suffix
        if file_mode(path) == "file" then return path end
    end
end

local function read_file(path, max_size)
    local size = file_size(path)
    if not size or size < 0 or (max_size and size > max_size) then return nil end
    local file = io.open(path, "rb")
    if not file then return nil end
    local content = file:read("*a")
    file:close()
    return content
end

local function decode_json(content)
    if type(content) ~= "string" or content == "" then return nil, "empty document" end
    local ok, value = pcall(json.decode, content)
    if not ok then return nil, value end
    if type(value) ~= "table" then return nil, "expected a JSON object" end
    return value
end

local function icons_root()
    if test_icons_root then return test_icons_root end
    return DataStorage:getFullDataDir() .. "/icons"
end

local function packs_root()
    return icons_root() .. "/zen"
end

local function make_path(path)
    if file_mode(path) == "directory" then return true end
    local current = path:sub(1, 1) == "/" and "/" or ""
    for component in path:gmatch("[^/]+") do
        current = current .. component .. "/"
        local mode = file_mode(current)
        if mode == nil then
            local ok = lfs.mkdir(current)
            if not ok then return false end
        elseif mode ~= "directory" then
            return false
        end
    end
    return true
end

local function validate_pack_metadata(value, expected_id)
    if type(value) ~= "table" then
        return nil, "pack.json is malformed"
    end
    if value.schema_version ~= SCHEMA_VERSION then
        return nil, "unsupported or missing pack schema"
    end
    if not is_safe_id(value.id) or (expected_id and value.id ~= expected_id) then
        return nil, "pack id does not match its folder"
    end
    if type(value.name) ~= "string" or value.name == "" or #value.name > 160 then
        return nil, "pack name is missing or invalid"
    end
    if value.version ~= nil and type(value.version) ~= "string" then
        return nil, "pack version must be a string"
    end
    if value.author ~= nil and type(value.author) ~= "string" then
        return nil, "pack author must be a string"
    end
    if value.color ~= nil and type(value.color) ~= "boolean" then
        return nil, "pack color must be a boolean"
    end
    ---@class ZenIconPack
    ---@field id string
    ---@field name string
    ---@field version? string
    ---@field author? string
    ---@field color? boolean
    ---@field path? string
    ---@field icon_count? integer
    return {
        id = value.id,
        name = value.name,
        version = value.version,
        author = value.author,
        color = value.color,
    }
end

local function count_pack_icons(path)
    local count = 0
    local seen = {}
    local ok, iter, dir_obj = pcall(lfs.dir, path)
    if not ok then return 0 end
    for entry in iter, dir_obj do
        local stem = entry:match("^(.*)%.svg$") or entry:match("^(.*)%.png$")
        if stem and direct_mode(path .. "/" .. entry) == "file" then
            if not is_safe_id(stem) then return 0, "pack contains an unsafe icon filename" end
            if not seen[stem] then
                seen[stem] = true
                count = count + 1
            end
        end
    end
    return count
end

local function validate_pack_dir(path, expected_id)
    if direct_mode(path) ~= "directory" then return nil, "pack folder is missing" end
    if direct_mode(path .. "/pack.json") ~= "file" then return nil, "pack.json is missing" end
    local content = read_file(path .. "/pack.json", MAX_JSON_SIZE)
    local value, decode_error = decode_json(content)
    if not value then return nil, "pack.json is malformed: " .. tostring(decode_error) end
    local metadata, err = validate_pack_metadata(value, expected_id)
    if not metadata then return nil, err end
    metadata.path = path
    local icon_count, icon_error = count_pack_icons(path)
    if icon_error then return nil, icon_error end
    metadata.icon_count = icon_count
    if metadata.icon_count == 0 then return nil, "pack contains no root icons" end
    return metadata
end

-- Maps icon stems straight from one listing (.svg wins over .png); strict rejects unsafe names.
local function list_pack_icons(path, strict)
    local map, count = {}, 0
    local ok, iter, dir_obj = pcall(lfs.dir, path)
    if not ok then return map, 0 end
    for entry in iter, dir_obj do
        local stem, ext = entry:match("^(.*)%.(svg)$")
        if not stem then stem, ext = entry:match("^(.*)%.(png)$") end
        if stem then
            if not is_safe_id(stem) then
                if strict then return nil, 0 end
            elseif map[stem] == nil or ext == "svg" then
                if map[stem] == nil then count = count + 1 end
                map[stem] = path .. "/" .. entry
            end
        end
    end
    return map, count
end

-- Boot-time pack check: metadata only; the icon listing doubles as the content check.
local function load_active_pack(path, pack_id)
    if direct_mode(path) ~= "directory" then return nil end
    local value = decode_json(read_file(path .. "/pack.json", MAX_JSON_SIZE))
    if not (value and validate_pack_metadata(value, pack_id)) then return nil end
    local map, count = list_pack_icons(path, true)
    return count > 0 and map or nil
end

local function build_resolved_map(config)
    active_config = config
    active_pack_dir = nil
    session_pack_id = nil
    resolved_icons = {}
    custom_icon_paths = {}
    lookup_cache, lookup_count = {}, 0

    local features = type(config) == "table" and config.features
    local enabled = type(features) == "table" and features.custom_icons_enabled == true
    local custom = type(config) == "table" and config.custom_icons
    local pack_id = type(custom) == "table" and custom.active_pack or ""
    if enabled and is_safe_id(pack_id) then
        session_pack_id = pack_id
        local path = packs_root() .. "/" .. pack_id
        local map = load_active_pack(path, pack_id)
        if map then active_pack_dir, resolved_icons = path, map end
    elseif enabled and (pack_id == "" or pack_id == nil) then
        resolved_icons = list_pack_icons(icons_root())
    end
    for _name, path in pairs(resolved_icons) do custom_icon_paths[path] = true end
    -- Cover badges drawn from the old icons are drawn again from the new.
    local BadgeIcon = package.loaded["common/ui/icons/badge_icon"]
    if type(BadgeIcon) == "table" and type(BadgeIcon.clear) == "function" then BadgeIcon.clear() end
end

local function install_icon_hook()
    local ok, IconWidget = pcall(require, "ui/widget/iconwidget")
    if not ok or not IconWidget or IconWidget.__zen_icon_pack_hook then return end
    IconWidget.__zen_icon_pack_hook = true
    local original_init = IconWidget.init
    function IconWidget:init(...)
        if not self.image and not self.file and type(self.icon) == "string" then
            local path = resolved_icons[self.icon]
            -- Plugin tabs name icons by path: absolute, or "../"-climbing without an extension.
            if not path and self.icon:find("/", 1, true) then
                local name = self.icon:match("([^/]+)%.svg$") or self.icon:match("([^/]+)%.png$")
                    or self.icon:match("([^/]+)$")
                path = name and resolved_icons[name]
                if not path and self.icon:sub(1, 1) == "/" then
                    -- Only hits are memoized: a missing file may appear later.
                    local key = "\0" .. self.icon
                    path = lookup_cache[key]
                    if not path and file_mode(self.icon) == "file" then path = remember(key, self.icon) end
                end
            end
            if path then self.file = path end
        end
        original_init(self, ...)
        -- Keep custom icons transparent instead of flattening them onto white.
        if custom_icon_paths[self.file] then self.alpha = true end
    end
    local Screen = require("device").screen
    local original_paint = IconWidget.paintTo
    function IconWidget:paintTo(bb, x, y)
        if self.hide or not Screen.night_mode or not custom_icon_paths[self.file] then
            return original_paint(self, bb, x, y)
        end
        local manager = package.loaded["config/manager"]
        local config = manager and manager.get and manager.get() or active_config
        local custom = config and config.custom_icons
        if type(custom) ~= "table" or custom.invert_with_dark_mode ~= false then
            return original_paint(self, bb, x, y)
        end
        local size = self:getSize()
        local image = self._bb
        local dark = dark_icon_cache[image]
        if dark == nil then
            dark = true
            for iy = 0, image:getHeight() - 1 do
                for ix = 0, image:getWidth() - 1 do
                    local color = image:getPixel(ix, iy):getColorRGB32()
                    -- Ignore transparent padding and allow premultiplied-alpha rounding.
                    local limit = self._is_straight_alpha and 64 or 64 * color.alpha / 255 + 0.5
                    if color.alpha > 0 and (color.r > limit or color.g > limit or color.b > limit) then
                        dark = false
                        break
                    end
                end
                if not dark then break end
            end
            dark_icon_cache[image] = dark
        end
        local inverse = bb:getInverse()
        if dark and inverse == 0 then return original_paint(self, bb, x, y) end
        -- Composite against the night background without inverting transparent pixels.
        if inverse == 1 then bb:setInverse(0) end
        if dark or inverse == 0 then
            bb:invertRect(x, y, size.w, size.h)
        end
        original_paint(self, bb, x, y)
        if dark or inverse == 0 then
            bb:invertRect(x, y, size.w, size.h)
        end
        if inverse == 1 then bb:setInverse(inverse) end
    end
end

local function is_unsafe_archive_path(path)
    if type(path) ~= "string" or path == "" or path:find("\\", 1, true)
            or path:find("//", 1, true) or path:sub(1, 1) == "/" then
        return true
    end
    for component in path:gmatch("[^/]+") do
        if component == ".." or component == "." or component == "" then return true end
    end
    return false
end

local function get_archiver()
    if Archiver then return Archiver end
    local ok, module = pcall(require, "ffi/archiver")
    if ok then Archiver = module end
    return Archiver
end

local function inspect_zip(zip_path)
    local size = file_size(zip_path)
    if not size or size <= 0 or size > MAX_ZIP_SIZE then
        return nil, "archive exceeds the 25 MiB limit"
    end
    local archiver = get_archiver()
    if not archiver or not archiver.Reader then return nil, "archive support is unavailable" end

    local reader = archiver.Reader:new()
    if not reader:open(zip_path) then return nil, reader.err or "archive open failed" end
    local root_id
    local pack_json
    local entry_count = 0
    local total_size = 0
    local seen_paths = {}
    for entry in reader:iterate() do
        entry_count = entry_count + 1
        if entry_count > MAX_ENTRY_COUNT then
            reader:close()
            return nil, "archive contains more than 512 entries"
        end
        local path = entry.path
        if is_unsafe_archive_path(path) or (entry.mode ~= "file" and entry.mode ~= "directory") then
            reader:close()
            return nil, "archive contains an unsafe entry"
        end
        local path_key = path:lower()
        if seen_paths[path_key] then
            reader:close()
            return nil, "archive contains duplicate or conflicting paths"
        end
        seen_paths[path_key] = true
        local entry_root = path:match("^([^/]+)")
        if not is_safe_id(entry_root) or (root_id and entry_root ~= root_id) then
            reader:close()
            return nil, "archive must contain exactly one pack folder"
        end
        root_id = entry_root
        if entry.mode == "file" then
            local entry_size = tonumber(entry.size) or -1
            if entry_size < 0 or entry_size > MAX_ENTRY_SIZE then
                reader:close()
                return nil, "archive entry exceeds the 5 MiB limit"
            end
            total_size = total_size + entry_size
            if total_size > MAX_TOTAL_SIZE then
                reader:close()
                return nil, "archive exceeds the 50 MiB expanded limit"
            end
            local prefix = root_id .. "/"
            local relative = path:sub(1, #prefix) == prefix and path:sub(#prefix + 1) or ""
            local icon_stem = not relative:find("/", 1, true)
                and (relative:match("^(.*)%.svg$") or relative:match("^(.*)%.png$"))
            if icon_stem and not is_safe_id(icon_stem) then
                reader:close()
                return nil, "archive contains an unsafe icon filename"
            end
            if path == root_id .. "/pack.json" then
                if entry_size > MAX_JSON_SIZE then
                    reader:close()
                    return nil, "pack.json exceeds the 64 KiB limit"
                end
                pack_json = reader:extractToMemory(path)
                if not pack_json then
                    local err = reader.err or "could not read pack.json"
                    reader:close()
                    return nil, err
                end
            end
        end
    end
    local iterate_error = reader.err
    if iterate_error or not root_id or not pack_json then
        reader:close()
        return nil, iterate_error or "archive is missing pack.json"
    end
    reader:close()
    local value, decode_error = decode_json(pack_json)
    if not value then return nil, "pack.json is malformed: " .. tostring(decode_error) end
    local metadata, err = validate_pack_metadata(value, root_id)
    if not metadata then return nil, err end
    return metadata
end

local function extract_zip(zip_path, destination, expected_id)
    local zip_size = file_size(zip_path)
    if not zip_size or zip_size <= 0 or zip_size > MAX_ZIP_SIZE then
        return false, "archive exceeds the 25 MiB limit"
    end
    local archiver = get_archiver()
    local reader = archiver and archiver.Reader and archiver.Reader:new()
    if not reader or not reader:open(zip_path) then
        return false, reader and reader.err or "archive open failed"
    end
    local extracted = 0
    local total_size = 0
    local seen_paths = {}
    for entry in reader:iterate() do
        extracted = extracted + 1
        local path = entry.path
        local entry_root = type(path) == "string" and path:match("^([^/]+)") or nil
        if extracted > MAX_ENTRY_COUNT or is_unsafe_archive_path(path)
                or entry_root ~= expected_id
                or (entry.mode ~= "file" and entry.mode ~= "directory") then
            reader:close()
            return false, "archive changed after validation"
        end
        local path_key = path:lower()
        if seen_paths[path_key] then
            reader:close()
            return false, "archive changed after validation"
        end
        seen_paths[path_key] = true
        if entry.mode == "file" then
            local entry_size = tonumber(entry.size) or -1
            total_size = total_size + math.max(entry_size, 0)
            if entry_size < 0 or entry_size > MAX_ENTRY_SIZE or total_size > MAX_TOTAL_SIZE then
                reader:close()
                return false, "archive changed after validation"
            end
        end
        if not reader:extractToPath(path, destination .. "/" .. path) then
            local err = reader.err or "archive extraction failed"
            reader:close()
            return false, err
        end
    end
    local err = reader.err
    reader:close()
    return extracted > 0 and not err, err or (extracted == 0 and "archive is empty" or nil)
end

local function recover_transactions()
    local root = packs_root()
    local ok, iter, dir_obj = pcall(lfs.dir, root)
    if not ok then return end
    for entry in iter, dir_obj do
        local stage_id = entry:match("^%.zen%-stage%-(.+)$")
        local backup_id = entry:match("^%.zen%-backup%-(.+)$")
        local path = root .. "/" .. entry
        if stage_id and is_safe_id(stage_id) then
            remove_tree(path)
        elseif backup_id and is_safe_id(backup_id) then
            local destination = root .. "/" .. backup_id
            if file_mode(destination) == nil then
                if not rename_path(path, destination) then
                    logger.warn("Could not restore interrupted icon pack", backup_id)
                end
            else
                remove_tree(path)
            end
        end
    end
end

local function install_zip(zip_path)
    local metadata, inspect_error = inspect_zip(zip_path)
    if not metadata then return nil, inspect_error end

    local root = packs_root()
    local stage = root .. "/.zen-stage-" .. metadata.id
    local staged_pack = stage .. "/" .. metadata.id
    local destination = root .. "/" .. metadata.id
    local backup = root .. "/.zen-backup-" .. metadata.id
    remove_tree(stage)
    if not lfs.mkdir(stage) then return nil, "could not create extraction staging folder" end

    local extracted, extract_error = extract_zip(zip_path, stage, metadata.id)
    if not extracted then
        remove_tree(stage)
        return nil, extract_error
    end
    local valid, validation_error = validate_pack_dir(staged_pack, metadata.id)
    if not valid then
        remove_tree(stage)
        return nil, validation_error
    end

    remove_tree(backup)
    local had_destination = file_mode(destination) == "directory"
    if had_destination and not rename_path(destination, backup) then
        remove_tree(stage)
        return nil, "could not back up the installed pack"
    end
    if not rename_path(staged_pack, destination) then
        if had_destination then rename_path(backup, destination) end
        remove_tree(stage)
        return nil, "could not activate the extracted pack"
    end
    valid.path = destination
    remove_tree(stage)
    if had_destination and not remove_tree(backup) then
        return nil, "pack installed but its backup could not be removed", valid
    end
    if not os.remove(zip_path) then
        return nil, "pack installed but its ZIP could not be removed", valid
    end
    return valid
end

local function scan_pack_folders(errors)
    local packs = {}
    local root = packs_root()
    local ok, iter, dir_obj = pcall(lfs.dir, root)
    if not ok then return packs end
    for entry in iter, dir_obj do
        if entry:sub(1, 1) ~= "." and is_safe_id(entry) then
            local path = root .. "/" .. entry
            if file_mode(path) == "directory" then
                local pack, err = validate_pack_dir(path, entry)
                if pack then
                    packs[#packs + 1] = pack
                elseif file_mode(path .. "/pack.json") == "file" then
                    errors[#errors + 1] = { file = entry, message = err }
                end
            end
        end
    end
    table.sort(packs, function(a, b)
        local an, bn = a.name:lower(), b.name:lower()
        return an == bn and a.id < b.id or an < bn
    end)
    return packs
end

---@return ZenIconPackScan
function M.scan()
    scanned = true
    -- activated: packs whose folder was replaced, installed included (a
    -- failed cleanup afterwards leaves it out of installed, not activated).
    ---@class ZenIconPackScan
    ---@field packs ZenIconPack[]
    ---@field errors {file: string, message: string}[]
    ---@field installed ZenIconPack[]
    ---@field activated ZenIconPack[]
    local result = { packs = {}, errors = {}, installed = {}, activated = {} }
    if not make_path(packs_root()) then
        result.errors[1] = { file = packs_root(), message = "could not create icon pack folder" }
        last_scan = result
        return result
    end
    recover_transactions()

    local zip_names = {}
    local ok, iter, dir_obj = pcall(lfs.dir, packs_root())
    if ok then
        for entry in iter, dir_obj do
            if entry:sub(1, 1) ~= "." and entry:lower():sub(-4) == ".zip"
                    and direct_mode(packs_root() .. "/" .. entry) == "file" then
                zip_names[#zip_names + 1] = entry
            end
        end
    end
    table.sort(zip_names)
    for _i, name in ipairs(zip_names) do
        local installed, err, activated = install_zip(packs_root() .. "/" .. name)
        if installed or activated then
            result.activated[#result.activated + 1] = installed or activated
        end
        if installed then
            result.installed[#result.installed + 1] = installed
            logger.info("Installed icon pack", installed.id, "from", name)
        else
            result.errors[#result.errors + 1] = { file = name, message = err or "install failed" }
            logger.warn("Could not install icon pack", name, err or "install failed")
        end
    end
    result.packs = scan_pack_folders(result.errors)
    last_scan = result
    -- The session's pack replaced: map its icons again (names added or
    -- gone), still from that pack whatever is picked now.
    for _i, pack in ipairs(result.activated) do
        if session_pack_id and pack.id == session_pack_id then
            local path = packs_root() .. "/" .. session_pack_id
            local map = load_active_pack(path, session_pack_id)
            if map then
                active_pack_dir, resolved_icons = path, map
                custom_icon_paths = {}
                for _name, icon in pairs(map) do custom_icon_paths[icon] = true end
                lookup_cache, lookup_count = {}, 0
            end
            break
        end
    end
    if #result.activated > 0 then
        for key, listener in pairs(activation_listeners) do
            local called, listener_err = pcall(listener, result.activated)
            if not called then logger.warn("icon pack activation listener failed", key, listener_err) end
        end
    end
    return result
end

--- listener(activated) runs after any scan that installed or replaced packs (as scan().activated): icons may
-- have changed at the same paths, so drop drawn-icon caches. One listener per key; nil removes it.
---@param key string
---@param listener? fun(activated: ZenIconPack[])
function M.onPacksActivated(key, listener)
    activation_listeners[key] = type(listener) == "function" and listener or nil
end

-- Full scans only run at boot for pending ZIPs or interrupted installs.
local function scan_needed()
    if not make_path(packs_root()) then return true end
    local ok, iter, dir_obj = pcall(lfs.dir, packs_root())
    if not ok then return true end
    for entry in iter, dir_obj do
        if entry:sub(1, 5) == ".zen-" or entry:sub(1, 1) ~= "." and entry:lower():sub(-4) == ".zip" then
            return true
        end
    end
    return false
end

---@param config? ZenConfig
---@return ZenIconPackScan
function M.initialize(config)
    -- Pack validation is deferred to getLastScan(); boot only lists the packs folder.
    local features = type(config) == "table" and config.features
    local result = type(features) == "table" and features.custom_icons_enabled == true
        and scan_needed() and M.scan() or last_scan
    build_resolved_map(config)
    install_icon_hook()
    return result
end

local function resolve_uncached(name, plugin_icons_dir)
    local path = resolve_local_icon(plugin_icons_dir, name)
    if path then return path end
    for _i, dir in ipairs({ "resources/icons/mdlight", "resources/icons", "resources" }) do
        path = resolve_local_icon(lfs.currentdir() .. "/" .. dir, name)
        if path then return path end
    end
end

---@param name string
---@param plugin_icons_dir? string
---@return string?
function M.resolve(name, plugin_icons_dir)
    if type(name) ~= "string" then return nil end
    local path = resolved_icons[name]
    if path then return path end
    local key = tostring(plugin_icons_dir) .. "\0" .. name
    path = lookup_cache[key]
    if path == nil then path = remember(key, resolve_uncached(name, plugin_icons_dir) or false) end
    return path or nil
end

---@param plugin_root_path? string
---@return string[]
function M.getPickerDirectories(plugin_root_path)
    local dirs = {}
    if active_pack_dir then dirs[#dirs + 1] = active_pack_dir end
    if plugin_root_path then dirs[#dirs + 1] = plugin_root_path .. "/icons" end
    dirs[#dirs + 1] = icons_root()
    dirs[#dirs + 1] = lfs.currentdir() .. "/resources/icons/mdlight"
    return dirs
end

--- The custom icon for name: from the active pack, or from the custom icons
-- folder when no pack is picked. Nil when custom icons are off or none has
-- that name. Unlike resolve(), never falls back to ZenOS's or KOReader's
-- own icons.
---@param name string
---@return string?
function M.custom(name)
    if not is_safe_id(name) then return nil end
    return resolved_icons[name]
end

---@param path? string
---@return boolean
function M.isPackIcon(path)
    return custom_icon_paths[path] == true
end

---@return string?
function M.getActivePackDirectory()
    return active_pack_dir
end

---@param name string
---@return boolean
function M.isPackPickerIconAllowed(name)
    return is_safe_id(name)
end

---@return ZenIconPackScan
function M.getLastScan()
    if not scanned then M.scan() end
    return last_scan
end

---@return string
function M.getPacksRoot()
    return packs_root()
end

---@param value any
---@return boolean
function M.isSafeId(value)
    return is_safe_id(value)
end

---@param path string
---@return ZenIconPack?
---@return string? error
function M._inspectZip(path)
    return inspect_zip(path)
end

---@param path? string
function M._setIconsRootForTests(path)
    test_icons_root = path
    active_pack_dir = nil
    last_scan = { packs = {}, errors = {}, installed = {}, activated = {} }
end

---@param rename? fun(old: string, new: string): boolean?, string?
function M._setRenameForTests(rename)
    rename_path = rename or os.rename
end

---@param archiver? table
function M._setArchiverForTests(archiver)
    Archiver = archiver
end

---@param name string
---@return string?
function M._getResolvedPathForTests(name)
    return resolved_icons[name]
end

function M._resetForTests()
    resolved_icons = {}
    custom_icon_paths = {}
    lookup_cache, lookup_count = {}, 0
    dark_icon_cache = setmetatable({}, { __mode = "k" })
    active_config = nil
    scanned = false
    active_pack_dir = nil
    session_pack_id = nil
    last_scan = { packs = {}, errors = {}, installed = {}, activated = {} }
    test_icons_root = nil
    rename_path = os.rename
    Archiver = nil
end

-- ZenPM reads this module from package.loaded by its pre-5.0 name.
package.loaded["common/icon_packs"] = M

return M
