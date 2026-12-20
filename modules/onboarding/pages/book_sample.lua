-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Preview prose for the setup guide: the most recently read EPUB, else lorem ipsum.
local M = {}

M.FALLBACK = "Lorem ipsum dolor sit amet, consectetur adipiscing elit, sed do eiusmod tempor "
    .. "incididunt ut labore et dolore magna aliqua. Ut enim ad minim veniam, quis nostrud "
    .. "exercitation ullamco laboris nisi ut aliquip ex ea commodo consequat.\n"
    .. "Duis aute irure dolor in reprehenderit in voluptate velit esse cillum dolore eu fugiat "
    .. "nulla pariatur. Excepteur sint occaecat cupidatat non proident, sunt in culpa qui officia "
    .. "deserunt mollit anim id est laborum.\n"
    .. "Sed ut perspiciatis unde omnis iste natus error sit voluptatem accusantium doloremque "
    .. "laudantium, totam rem aperiam, eaque ipsa quae ab illo inventore veritatis et quasi "
    .. "architecto beatae vitae dicta sunt explicabo."

local MAX_BOOKS, MAX_ENTRIES = 3, 6 -- bounds the work done before the page paints
local MIN_ENTRY_BYTES, MAX_ENTRY_BYTES = 4096, 1024 * 1024 -- skips cover/title pages and huge single-file books
local MIN_PARAGRAPH, MIN_SAMPLE, MAX_SAMPLE = 80, 400, 1500 -- bytes

-- Cuts at a word where there is one, never inside a UTF-8 sequence.
local function clip(text, limit)
    if #text <= limit then return text end
    while limit > 0 and text:byte(limit + 1) >= 0x80 and text:byte(limit + 1) < 0xC0 do limit = limit - 1 end
    text = text:sub(1, limit)
    return text:match("^(.*%S)%s") or text
end

--- Prose paragraphs of an XHTML chapter, or nil when it holds too little running text.
function M.fromHtml(html)
    local util = require("util")
    local body = html:match("<body.->(.*)") or html
    local parts, length = {}, 0
    for paragraph in body:gmatch("<p[%s>].-</p>") do
        local text = util.htmlEntitiesToUtf8(paragraph:gsub("<[^>]*>", "")):gsub("%s+", " ")
            :gsub("^ ", ""):gsub(" $", "")
        if #text >= MIN_PARAGRAPH then
            parts[#parts + 1] = clip(text, MAX_SAMPLE - length)
            length = length + #parts[#parts]
            if length >= MAX_SAMPLE - MIN_PARAGRAPH then break end
        end
    end
    if length < MIN_SAMPLE then return nil end
    return table.concat(parts, "\n")
end

local function from_epub(Archiver, file)
    local reader = Archiver.Reader:new()
    if not reader:open(file) then return nil end
    local ok, text = pcall(function()
        local tried = 0
        for entry in reader:iterate() do
            local size = tonumber(entry.size) or 0
            if entry.mode == "file" and entry.path:lower():match("%.x?html?$")
                    and size >= MIN_ENTRY_BYTES and size <= MAX_ENTRY_BYTES then
                tried = tried + 1
                local html = reader:extractToMemory(entry.index)
                local sample = html and M.fromHtml(html)
                if sample or tried >= MAX_ENTRIES then return sample end
            end
        end
    end)
    pcall(reader.close, reader)
    return ok and text or nil
end

function M.get()
    local ok_archiver, Archiver = pcall(require, "ffi/archiver")
    local ok_history, ReadHistory = pcall(require, "readhistory")
    if ok_archiver and ok_history and type(ReadHistory.hist) == "table" then
        local tried = 0
        for _i, item in ipairs(ReadHistory.hist) do
            if type(item.file) == "string" and item.file:lower():match("%.epub$") and not item.dim then
                tried = tried + 1
                local text = from_epub(Archiver, item.file)
                if text then return text end
                if tried >= MAX_BOOKS then break end
            end
        end
    end
    return M.FALLBACK
end

return M
