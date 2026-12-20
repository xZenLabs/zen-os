-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

local function apply_add_sort_title_natural()
    local BookList = require("ui/widget/booklist")
    local title_sort = require("common/books/title_sort")
    local key_cache = require("common/data/sort_key_cache")
    local author_sort = require("common/books/author_sort")
    local _ = require("gettext")

    local title_collate = BookList.collates.title
    if title_collate and not title_collate._zen_article_sort_patched then
        local orig_init_sort_func = title_collate.init_sort_func
        title_collate.init_sort_func = function(...)
            local fallback = type(orig_init_sort_func) == "function"
                and orig_init_sort_func(...) or nil
            local title_key = key_cache(title_sort.sortKey)
            return function(a, b)
                local ad = a and a.doc_props or {}
                local bd = b and b.doc_props or {}
                local at = ad.display_title or ad.title
                    or (a and (a.text or a.path or a.file)) or ""
                local bt = bd.display_title or bd.title
                    or (b and (b.text or b.path or b.file)) or ""
                local ak = title_key(at)
                local bk = title_key(bt)
                if ak == bk and fallback then return fallback(a, b) end
                return ak < bk
            end
        end
        title_collate._zen_article_sort_patched = true
    end

    -- Author collates sort by first or last name; ties fall to the (patched) title sort.
    local authors_collate = BookList.collates.authors
    if authors_collate and title_collate and not authors_collate._zen_name_sort_patched then
        local NO_AUTHOR = "\u{FFFF}"
        local function author_sort_func(mode)
            return function()
                local compare = author_sort.comparator(mode)
                local title_less = title_collate.init_sort_func()
                return function(a, b)
                    local aa = a.doc_props.authors or NO_AUTHOR
                    local ba = b.doc_props.authors or NO_AUTHOR
                    if aa ~= ba then
                        if aa == NO_AUTHOR then return false end
                        if ba == NO_AUTHOR then return true end
                        if compare(aa, ba) then return true end
                        if compare(ba, aa) then return false end
                    end
                    return title_less(a, b)
                end
            end
        end
        authors_collate.init_sort_func = author_sort_func("authors")
        authors_collate._zen_name_sort_patched = true
        BookList.collates.authors_last = {
            text = _("Authors") .. ": " .. _("Last name"),
            menu_order = (authors_collate.menu_order or 110) + 1,
            item_func = authors_collate.item_func,
            init_sort_func = author_sort_func("authors_last"),
        }
    end

    BookList.collates.title_natural = {
        text = _("Title natural"),
        menu_order = 100,
        item_func = function(item, ui)
            local doc_props = ui.bookinfo:getDocProps(item.path or item.file)
            item.doc_props = doc_props
        end,
        init_sort_func = function()
            local compare = title_sort.comparator(true)
            return function(a, b)
                local at = a and a.doc_props and a.doc_props.display_title or ""
                local bt = b and b.doc_props and b.doc_props.display_title or ""
                return compare(at, bt)
            end
        end,
    }
end

return { apply = apply_add_sort_title_natural }
