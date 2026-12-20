-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

local _ = require("gettext")

---@class ZenUtils
local M = {}

---@param value number
---@param minimum number
---@param maximum number
---@return number
function M.clamp(value, minimum, maximum)
    return math.max(minimum, math.min(maximum, value))
end

-- Text without surrounding whitespace: a number as its text, anything else but a string as "".
---@param value any
---@return string
function M.trim(value)
    if type(value) == "number" then value = tostring(value) end
    if type(value) ~= "string" then return "" end
    return (value:match("^%s*(.-)%s*$"))
end

local function utf8_char_count(text)
    local count = 0
    for _pos in tostring(text):gmatch("()[%z\1-\127\194-\244][\128-\191]*") do
        count = count + 1
    end
    return count
end

local function utf8_prefix(text, max_chars)
    if max_chars <= 0 then return "" end
    local count = 0
    for pos in tostring(text):gmatch("()[%z\1-\127\194-\244][\128-\191]*") do
        count = count + 1
        if count > max_chars then
            return text:sub(1, pos - 1)
        end
    end
    return text
end

-- Finds a table upvalue by name, following up to 3 levels of wrapper functions.
---@param fn? function
---@param name string
---@param depth? integer
---@param seen? table<function, true>
---@return table?
function M.findUpvalueTable(fn, name, depth, seen)
    depth, seen = depth or 0, seen or {}
    if type(fn) ~= "function" or seen[fn] then return nil end
    seen[fn] = true
    for i = 1, 64 do
        local upname, value = debug.getupvalue(fn, i)
        if not upname then break end
        if upname == name and type(value) == "table" then return value end
        if depth < 3 and type(value) == "function" then
            local found = M.findUpvalueTable(value, name, depth + 1, seen)
            if found then return found end
        end
    end
end

--- Truncate by UTF-8 codepoint count without splitting a multibyte character.
--- max_chars includes the ellipsis length.
---@generic T
---@param text T
---@param max_chars number
---@param ellipsis? string
---@return T
function M.truncateUtf8(text, max_chars, ellipsis)
    if type(text) ~= "string" then return text end
    max_chars = math.floor(tonumber(max_chars) or 0)
    if max_chars <= 0 then return "" end
    ellipsis = ellipsis or "..."
    if utf8_char_count(text) <= max_chars then return text end
    local keep = max_chars - utf8_char_count(ellipsis)
    if keep <= 0 then return utf8_prefix(ellipsis, max_chars) end
    return utf8_prefix(text, keep) .. ellipsis
end

local function is_utf8_continuation(byte)
    return byte and byte >= 0x80 and byte <= 0xBF
end

--- Truncate to a byte budget while keeping valid UTF-8 boundaries.
--- suffix is included in max_bytes.
---@generic T
---@param text T
---@param max_bytes number
---@param suffix? string
---@return T
function M.truncateUtf8Bytes(text, max_bytes, suffix)
    if type(text) ~= "string" then return text end
    max_bytes = math.floor(tonumber(max_bytes) or 0)
    if max_bytes <= 0 then return "" end
    suffix = suffix or ""
    if #text <= max_bytes then return text end
    local keep = max_bytes - #suffix
    if keep <= 0 then return suffix:sub(1, max_bytes) end
    while keep > 0 and is_utf8_continuation(text:byte(keep + 1)) do
        keep = keep - 1
    end
    return text:sub(1, keep) .. suffix
end

--- Return a suffix within max_bytes without starting inside a UTF-8 sequence.
---@generic T
---@param text T
---@param max_bytes number
---@return T
function M.utf8SafeSuffix(text, max_bytes)
    if type(text) ~= "string" then return text end
    max_bytes = math.floor(tonumber(max_bytes) or 0)
    if max_bytes <= 0 then return "" end
    if #text <= max_bytes then return text end
    local start = #text - max_bytes + 1
    while start <= #text and is_utf8_continuation(text:byte(start)) do
        start = start + 1
    end
    return text:sub(start)
end

---@generic T
---@param value T
---@return T
function M.deepcopy(value)
    if type(value) ~= "table" then
        return value
    end

    local result = {}
    for k, v in pairs(value) do
        result[M.deepcopy(k)] = M.deepcopy(v)
    end
    return result
end

---@param config? ZenConfig
---@param id string
---@return boolean
function M.controlReplacesMenuTab(config, id)
    local features = config and config.features
    local controls = config and config.quick_settings
    local buttons = type(controls) == "table" and controls.show_buttons
    local tour_pending = config and config._meta
        and config._meta.quickstart_menu_tour_pending == true
    return not tour_pending and type(features) == "table" and features.quick_settings == true
        and type(buttons) == "table" and buttons[id] == true
end

-- Returns true when t is a sequential array (no holes, integer keys from 1).
local function _is_array(t)
    local n = 0
    for _k in pairs(t) do n = n + 1 end
    return n > 0 and n == #t
end

---@param dst table
---@param src table
---@return table
function M.deepmerge(dst, src)
    if type(dst) ~= "table" or type(src) ~= "table" then
        return src
    end

    -- Never merge into an existing array: arrays are treated as opaque values.
    -- An empty table inherits src's shape because Lua cannot identify it alone.
    if _is_array(dst) or (next(dst) == nil and _is_array(src)) then
        return dst
    end

    for k, v in pairs(src) do
        if type(v) == "table" and type(dst[k]) == "table" then
            M.deepmerge(dst[k], v)
        elseif dst[k] == nil then
            dst[k] = M.deepcopy(v)
        end
    end

    return dst
end

--- Localised page-count label (abbreviated or full word form).
---@param pages number
---@param long? boolean "pages" rather than "p."
---@return string
function M.formatPageCount(pages, long)
    local label = long and _("pages") or _("p.")
    return tostring(pages) .. "\u{00A0}" .. label
end

--- Resolve the stable page count, optionally reusing metadata already read by
--- the caller. context fields: doc_settings, sidecar_checked, book_info, and
--- book_info_checked.
---@param filepath? string
---@param fallback? number
---@param context? table
---@return number?
function M.getStablePageCount(filepath, fallback, context)
    if type(filepath) ~= "string" or filepath == "" then
        return fallback
    end

    context = type(context) == "table" and context or {}
    local trace = type(context.trace) == "table" and context.trace or nil
    local function trace_read(key)
        if trace then trace[key] = (tonumber(trace[key]) or 0) + 1 end
    end
    local doc = context.doc_settings
    if not doc and context.sidecar_checked ~= true then
        local ok_ds, DocSettings = pcall(require, "docsettings")
        if ok_ds and DocSettings and DocSettings:hasSidecarFile(filepath) then
            trace_read("sidecar_opens")
            local ok_doc, opened_doc = pcall(DocSettings.open, DocSettings, filepath)
            if ok_doc then doc = opened_doc end
        end
    end
    local function read_doc_number(key)
        if not (doc and type(doc.readSetting) == "function") then return nil end
        local value = tonumber(doc:readSetting(key))
        return value and value > 0 and value or nil
    end

    if doc and doc:readSetting("pagemap_use_page_labels") == true then
        local pages = read_doc_number("pagemap_doc_pages")
            or read_doc_number("pagemap_last_page_label")
        if pages and pages > 0 then return pages end
    end

    local pages = read_doc_number("doc_pages")
    if not pages and doc and type(doc.readSetting) == "function" then
        local stats = doc:readSetting("stats")
        pages = type(stats) == "table" and tonumber(stats.pages) or nil
    end
    if pages and pages > 0 then return pages end

    local book = context.book_info
    pages = type(book) == "table" and tonumber(book.pages) or nil
    if pages and pages > 0 then return pages end

    fallback = tonumber(fallback)
    if fallback and fallback > 0 then return fallback end

    if type(book) ~= "table" and context.book_info_checked ~= true then
        local ok_bl, BookList = pcall(require, "ui/widget/booklist")
        if ok_bl and BookList then
            trace_read("booklist_reads")
            local ok_book, loaded_book = pcall(BookList.getBookInfo, filepath)
            if ok_book then book = loaded_book end
        end
    end
    pages = book and tonumber(book.pages)
    if pages and pages > 0 then return pages end
    return nil
end


---@generic T
---@param text T
---@return T
---@return integer?
function M.stripZenPrefix(text)
    if type(text) ~= "string" then return text end
    text = text:gsub("^ZenOS%s*[:%-]%s*", "")
    return text:gsub("^Zen UI%s*[:%-]%s*", "")
end


-- Close all UIManager window-stack entries above `anchor_widget`.
-- Collects first to avoid mutating the stack during iteration.
---@param anchor_widget? table
function M.closeWidgetsAbove(anchor_widget)
    local UIManager = require("ui/uimanager")
    local stack = UIManager._window_stack
    if not stack or not anchor_widget then return end
    local to_close = {}
    for i = #stack, 1, -1 do
        local entry = stack[i]
        if not entry or entry.widget == anchor_widget then break end
        table.insert(to_close, entry.widget)
    end
    for _i, w in ipairs(to_close) do UIManager:close(w) end
end

-- Free space on the library mount (df -h "Avail"); cached 5 min, failures too, to limit shell spawns.
local disk_free_text, disk_free_at
---@return string?
function M.getDiskFreeText()
    local now = os.time()
    if disk_free_at and now - disk_free_at < 300 then return disk_free_text end
    disk_free_at, disk_free_text = now, nil
    local lfs = require("libs/libkoreader-lfs")
    local util = require("util")
    local dirs = { require("common/core/paths").getHomeDir(), "/mnt/us", "/mnt/onboard", "/sdcard", "/" }
    for i = 1, 5 do
        local dir = dirs[i]
        if type(dir) == "string" and dir ~= "" and lfs.attributes(dir, "mode") == "directory" then
            -- lint: allow shell-out free space: df is the only source, LuaJIT has no statvfs
            local pipe = io.popen("df -h " .. util.shell_escape({ dir }) .. " 2>/dev/null")
            if pipe then
                for line in pipe:lines() do
                    local avail = line:match("%S+%s+%S+%s+%S+%s+(%S+)")
                    if avail and avail:match("^%d") then disk_free_text = avail; break end
                end
                pipe:close()
                if disk_free_text then return disk_free_text end
            end
        end
    end
    return nil
end

local function listable(dir)
    local ok, _iter, handle = pcall(require("libs/libkoreader-lfs").dir, dir)
    if ok then handle:close() end
    return ok
end

-- MuPDF 1.28+ loads @font-face files only through the document archive; returns the archive root and the
-- font's url inside it, reusing `root` when given. MuPDF segfaults on roots it cannot list (Android denies "/"),
-- so those fonts root at their own directory.
---@param path string
---@param root? string
---@return string?
---@return string
function M.htmlFontRoot(path, root)
    if not root then
        root = path:sub(1, 1) == "/" and "/" or "."
        if not listable(root) then
            root = path:match("^(.+)/[^/]+$")
            if not (root and listable(root)) then return nil, path end
        end
    end
    if #root > 1 and path:sub(1, #root + 1) == root .. "/" then path = path:sub(#root + 2) end
    return root, path
end

--- Run fn without powerd's FrontlightStateChanged broadcast. Mid-drag it makes ReaderFooter
--- repaint the dithered ReaderUI, which dithers (and flashes) every other refresh that frame.
---@param powerd table
---@param fn function
function M.withoutFrontlightBroadcast(powerd, fn)
    local state_changed = rawget(powerd, "stateChanged")
    powerd.stateChanged = function() end
    local ok, err = pcall(fn)
    powerd.stateChanged = state_changed
    if not ok then error(err, 0) end
end

--- Set brightness; 0 turns the light off. Keeps the resume state in sync.
---@param powerd table
---@param value number
function M.setFrontlightIntensity(powerd, value)
    if value <= 0 and type(powerd.turnOffFrontlight) == "function" then
        powerd:turnOffFrontlight()
    else
        powerd:setIntensity(value)
        if type(powerd.isFrontlightOff) == "function"
                and powerd:isFrontlightOff()
                and type(powerd.turnOnFrontlight) == "function" then
            powerd:turnOnFrontlight()
        end
    end
    if type(powerd.updateResumeFrontlightState) == "function" then
        powerd:updateResumeFrontlightState()
    end
end

return M
