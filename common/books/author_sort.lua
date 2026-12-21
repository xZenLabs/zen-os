-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

local sort_key = require("common/books/sort_key")
local key_cache = require("common/data/sort_key_cache")
local icons = require("common/ui/icons/inline_icon_map")
---@class ZenAuthorSort
local M = {}

local HTML_SPACES = {
    ["&nbsp;"] = " ",
    ["&#32;"] = " ",
    ["&#x20;"] = " ",
    ["&#X20;"] = " ",
}

local VALID = {
    authors = true,
    authors_last = true,
    count = true,
}

-- Common first family names in unmarked double surnames.
local FAMILY_NAMES = {
    castro = true, cruz = true, diaz = true, flores = true, garcia = true,
    herrera = true, moreno = true, ortega = true, rios = true,
    rivera = true, rodrigo = true, romero = true, ruiz = true, santos = true,
    silva = true, torres = true, vargas = true,
}
local SUFFIXES = { jr = true, sr = true, ii = true, iii = true, iv = true }

-- KOReader uses newlines. In First Last libraries a comma also starts another author.
---@param authors? string
---@return string
function M.lines(authors)
    if not authors or not authors:find(",", 1, true) then return authors or "" end
    local manager = package.loaded["config/manager"]
    local config = manager and manager.get and manager.get()
    if config and config.metadata and config.metadata.author_surname_first == true then return authors end
    return (authors:gsub(",[ \t]*([^,\r\n]*)", function(name)
        local suffix = name:match("^(%a+)%.?%s*$")
        if suffix and SUFFIXES[suffix:lower()] then return ", " .. name end
        return "\n" .. name
    end))
end

local function last_name(text)
    local prefix, last = text:match("^(.*%S)%s+(%S+)$")
    if not last then return text end
    local previous = prefix:match("%s+(%S+)$")
    if not previous then return last end
    local key = sort_key(previous)
    if key == "la" or key == "las" or key == "los" then
        local compound = text:match("%s+([Dd][Ee]%s+%S+%s+%S+)$")
        if compound then return compound end
    end
    if key == "le" or key == "la" or FAMILY_NAMES[key] or key:match("...ez$") then
        return previous .. " " .. last
    end
    return last
end

---@param mode? string
---@return string
function M.normalize(mode)
    return VALID[mode] and mode or "authors"
end

---@param mode? string
---@return boolean
function M.isMode(mode)
    return VALID[mode] == true
end

---@param name? string
---@param mode? string
---@return string
function M.key(name, mode)
    local text = M.lines(tostring(name or "")):gsub("&[#%w]+;", HTML_SPACES)
    text = (text:match("[^\r\n]+") or ""):match("^%s*(.-)%s*$")
    local sort_text = text:gsub("%s+%b()$", "")
    local base, suffix = sort_text:match("^(.-),?%s+(%a+)%.?$")
    if suffix and SUFFIXES[suffix:lower()] then sort_text = base end
    local surname, given = sort_text:match("^(.-),%s*(.+)$")
    if mode == "authors_last" then
        if surname then return surname:match("^%s*(.-)%s*$") end
        return last_name(sort_text)
    end
    if given then sort_text = given end
    return sort_text:match("^([^%s,]+)") or sort_text
end

local function less(a, b, ak, bk, full_key)
    if ak ~= bk then return ak < bk end
    return full_key(a) < full_key(b)
end

---@param a string
---@param b string
---@param mode? string
---@return boolean
function M.less(a, b, mode)
    return less(a, b, sort_key(M.key(a, mode)), sort_key(M.key(b, mode)), sort_key)
end

---@param mode? string
---@return fun(a: string, b: string): boolean
function M.comparator(mode)
    local key = key_cache(function(value) return sort_key(M.key(value, mode)) end)
    local full_key = key_cache(sort_key)
    return function(a, b)
        return less(a, b, key(a), key(b), full_key)
    end
end

-- Most books first; ties fall back to name_less.
---@param count_a number
---@param count_b number
---@param name_less fun(): boolean
---@return boolean
function M.countLess(count_a, count_b, name_less)
    if count_a ~= count_b then return count_a > count_b end
    return name_less()
end

---@param gettext table|fun(text: string): string
---@return table[]
function M.options(gettext)
    return {
        { key = "authors", text = gettext("First name"), icon = icons.title },
        { key = "authors_last", text = gettext("Last name"), icon = icons.title },
        { key = "count", text = gettext("Book count"), icon = icons.sort_numeric },
    }
end

---@param mode? string
---@param gettext table|fun(text: string): string
---@param on_select fun(key: string)
---@return table[][]
function M.modeButtons(mode, gettext, on_select)
    mode = M.normalize(mode)
    local buttons = {}
    for _i, option in ipairs(M.options(gettext)) do
        local key = option.key
        local active = mode == key
        buttons[#buttons + 1] = {{
            text = option.icon .. "  " .. option.text .. (active and "  " .. icons.check or ""),
            align = "left",
            enabled = not active,
            callback = function() on_select(key) end,
        }}
    end
    return buttons
end

return M
