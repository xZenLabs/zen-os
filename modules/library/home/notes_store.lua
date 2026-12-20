-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Notes widget storage: one plain UTF-8 file per instance under <ZenOS settings>/notes/, editable over USB.
local lfs = require("libs/libkoreader-lfs")
local PresetStore = require("config/preset_store")

local M = {}

local function ensure_dir(path)
    if lfs.attributes(path, "mode") == "directory" then return true end
    return lfs.mkdir(path) == true or lfs.attributes(path, "mode") == "directory"
end

-- Byte position of the tick mark, the mark and the text after "]" when the line is a task.
local function task_mark(line)
    local pos, mark, rest = line:match("^%s*[-*+]%s+%[()([ xX])%](.*)$")
    if pos and (rest == "" or rest:find("^%s")) then return pos, mark, rest end
end

---@return string
function M.dir()
    return PresetStore.rootDir() .. "/notes"
end

---@param id? string
---@return string
function M.path(id)
    return M.dir() .. "/" .. tostring(id or "notes"):gsub("[^%w_%-]", "_") .. ".md"
end

---@param id? string
---@return string? nil when the file does not exist
function M.read(id)
    local f = io.open(M.path(id), "rb")
    if not f then return nil end
    local text = f:read("*a")
    f:close()
    return text
end

-- Written beside the file then renamed, so a failed write never truncates the note.
---@param id? string
---@param text string
---@return boolean
function M.write(id, text)
    if not ensure_dir(M.dir()) then return false end
    local path = M.path(id)
    local tmp = path .. ".tmp"
    local f = io.open(tmp, "wb")
    if not f then return false end
    local written = f:write(text) ~= nil
    local closed = f:close()
    if not (written and closed and os.rename(tmp, path)) then
        os.remove(tmp)
        return false
    end
    return true
end

-- Editor text (LF) saved with CRLF when the file already used it.
---@param id? string
---@param text string
---@return boolean
function M.save(id, text)
    local old = M.read(id)
    if old and old:find("\r\n", 1, true) then text = text:gsub("\r?\n", "\r\n") end
    return M.write(id, text)
end

---@param line string a line without its terminator
---@return boolean? checked nil when the line is not a task
---@return string? text
function M.parseTask(line)
    local pos, mark, rest = task_mark(line)
    if not pos then return nil end
    return mark ~= " ", (rest:gsub("^%s+", ""):gsub("%s+$", ""))
end

-- Flips line n's tick, leaving every other byte as is; nil when line n is no longer `expected`.
---@param text string
---@param n integer 1-based line number
---@param expected? string line n without "\r", as it was rendered
---@return string?
function M.toggleLine(text, n, expected)
    local start, i = 1, 1
    while i < n do
        local nl = text:find("\n", start, true)
        if not nl then return nil end
        start, i = nl + 1, i + 1
    end
    local stop = (text:find("\n", start, true) or #text + 1) - 1
    local line = text:sub(start, stop)
    if expected and line:gsub("\r$", "") ~= expected then return nil end
    local pos, mark = task_mark(line)
    if not pos then return nil end
    local at = start + pos - 1
    return text:sub(1, at - 1) .. (mark == " " and "x" or " ") .. text:sub(at + 1)
end

---@param id? string
---@param n integer
---@param expected? string
---@return boolean
function M.toggle(id, n, expected)
    local text = M.read(id)
    local toggled = text and M.toggleLine(text, n, expected)
    return toggled ~= nil and M.write(id, toggled)
end

return M
