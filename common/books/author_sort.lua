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
    local text = tostring(name or ""):gsub("&[#%w]+;", HTML_SPACES)
    text = (text:match("^[^\r\n]+") or text):match("^%s*(.-)%s*$")
    local sort_text = text:gsub("%s+%b()$", "")
    local surname, given = sort_text:match("^(.-),%s*(.+)$")
    if mode == "authors_last" then
        if surname then return surname:match("^%s*(.-)%s*$") end
        -- ponytail: Assume one given name; use "Surname, Given names" for ambiguous names.
        return sort_text:match("^%S+%s+(.+)$") or sort_text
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
