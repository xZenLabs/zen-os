-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Settings page part: the search index, its results and opening one. Loads with the first search.
---@param ctx table
return function(ctx)
    local UIManager = require("ui/uimanager")
    local Utf8Proc = require("ffi/utf8proc")
    local util = require("util")
    local _ = require("gettext")
    local Page = ctx.Page
    local copy_array, has_declared_submenu = ctx.copy_array, ctx.has_declared_submenu
    local result_has_submenu, resume_selector = ctx.result_has_submenu, ctx.resume_selector
    local search_item_text, visible = ctx.search_item_text, ctx.visible

    local function normalized(text)
        text = type(text) == "string" and text or ""
        return Utf8Proc.lowercase(util.fixUtf8(text, "?"))
    end

    function Page:_buildSearchIndex()
        if self._search_index then return self._search_index end
        local index = {}
        local seen = {}

        local function add_virtual_items(provider, levels, owner_title)
            if type(provider) ~= "function" then return end
            local ok, items = pcall(provider, self)
            if not ok or type(items) ~= "table" then return end
            for _i, item in ipairs(items) do
                local label = search_item_text(item)
                if visible(item) and label ~= ""
                        and type(item._zen_search_open) == "function" then
                    local breadcrumb = item._zen_search_breadcrumb
                    if not breadcrumb then
                        local crumbs = {}
                        for i = 2, #levels do crumbs[#crumbs + 1] = levels[i].title end
                        if owner_title and owner_title ~= "" then crumbs[#crumbs + 1] = owner_title end
                        breadcrumb = table.concat(crumbs, " › ")
                    end
                    local help_text = item.help_text
                    -- Kept on the item: cached providers (KOReader's menus) skip re-normalizing.
                    item._zen_search_haystack = item._zen_search_haystack or normalized(table.concat({
                        label,
                        breadcrumb,
                        type(help_text) == "string" and help_text or "",
                    }, " "))
                    index[#index + 1] = {
                        item = item,
                        label = label,
                        breadcrumb = breadcrumb,
                        open_callback = item._zen_search_open,
                        haystack = item._zen_search_haystack,
                    }
                end
            end
        end

        -- Guards only the current path: a table shared by two menus (both Hold to skip) is indexed under each.
        local function walk(items, levels, depth)
            if depth > 12 or seen[items] then return end
            seen[items] = true
            for item_index, item in ipairs(items or {}) do
                if type(item) == "table" then
                    local label = search_item_text(item)
                    if label ~= "" then
                        local crumbs = {}
                        for i = 2, #levels do crumbs[#crumbs + 1] = levels[i].title end
                        local breadcrumb = table.concat(crumbs, " › ")
                        local help_text = item.help_text
                        -- Dynamic children stay unindexed, except Zen Settings' own sections, built on entry.
                        local sub_items = (item._zen_settings_section or type(item.sub_item_table_func) ~= "function")
                            and self:_resolveSubItems(item) or nil
                        index[#index + 1] = {
                            item = item,
                            index = item_index,
                            label = label,
                            breadcrumb = breadcrumb,
                            levels = copy_array(levels),
                            sub_items = sub_items,
                            haystack = normalized(table.concat({
                                label,
                                breadcrumb,
                                type(help_text) == "string" and help_text or "",
                            }, " ")),
                        }
                        if sub_items and #sub_items > 0 then
                            sub_items._zen_title = item.sub_title or label
                            local child_levels = copy_array(levels)
                            child_levels[#child_levels + 1] = {
                                title = sub_items._zen_title,
                                items = sub_items,
                                selector = resume_selector(items, item, label, search_item_text),
                            }
                            walk(sub_items, child_levels, depth + 1)
                        end
                        add_virtual_items(item._zen_search_items_func, levels, label)
                    end
                end
            end
            seen[items] = nil
        end

        walk(self._root_items, {{ title = _("Settings"), items = self._root_items }}, 1)
        self._search_index = index
        return index
    end

    function Page:_searchResults(query)
        local results = { _zen_title = self:_currentTitle(), _zen_search_results = true }
        local needle = normalized(query)
        for _i, entry in ipairs(self:_buildSearchIndex()) do
            if entry.haystack:find(needle, 1, true) then
                local source = entry.item
                results[#results + 1] = {
                    text = entry.label,
                    icon_glyph = source.icon_glyph,
                    icon_name = source.icon_name,
                    icon_file = source.icon_file,
                    icon_width = source.icon_width,
                    radio = source.radio,
                    checked = source.checked,
                    checked_func = source.checked_func,
                    enabled = source.enabled,
                    enabled_func = source.enabled_func,
                    zen_id = source.zen_id,
                    _zen_settings_row = true,
                    _zen_display_text = entry.label,
                    _zen_settings_breadcrumb = entry.breadcrumb,
                    _zen_settings_submenu = has_declared_submenu(source, entry.label),
                    _zen_has_submenu = result_has_submenu(entry),
                    _zen_search_result = entry,
                }
            end
        end
        return results
    end

    function Page:_onSearchChanged(query)
        query = type(query) == "string" and query:match("^%s*(.-)%s*$") or ""
        if query == "" then
            self:_leaveSearch(true)
            return
        end
        if not self._search_active then
            self._search_active = true
            self._search_snapshot = {
                item_table = self.item_table,
                item_table_stack = copy_array(self.item_table_stack),
            }
        end
        self.item_table = self:_searchResults(query)
        self:updateItems(1)
        self:_focusSearchInput()
    end

    function Page:_setPath(levels, current_items)
        self.item_table_stack = {}
        self._resume_path = {}
        for i = 1, #levels - 1 do
            self.item_table_stack[#self.item_table_stack + 1] = levels[i].items
        end
        for i = 2, #levels do
            if levels[i].selector then
                self._resume_path[#self._resume_path + 1] = levels[i].selector
            end
        end
        self.item_table = current_items
        self.parent_id = nil
    end

    function Page:_openSearchResult(entry)
        if type(entry.open_callback) == "function" then
            self:_leaveSearch(true)
            if self.title_bar and self.title_bar.collapseSearch then
                self.title_bar:collapseSearch()
            end
            entry.open_callback(self, entry.item)
            return
        end
        self:_leaveNativeViews()
        self:_leaveSearch(false)
        if self.title_bar and self.title_bar.collapseSearch then
            self.title_bar:collapseSearch()
        end
        local levels = entry.levels
        local sub_items = entry.sub_items
        if sub_items and #sub_items > 0 then
            self:_setPath(levels, levels[#levels].items)
            table.insert(self.item_table_stack, self.item_table)
            self._resume_path[#self._resume_path + 1] = self:_resumeSelector(entry.item)
            self.item_table = sub_items
            self:updateItems(1)
            return
        end

        self:_setPath(levels, levels[#levels].items)
        self.itemnumber = entry.index
        self.page = self:getPageNumber(entry.index)
        self:updateItems(1)
        if has_declared_submenu(entry.item, entry.label) then
            UIManager:nextTick(function()
                if not self._closed then self:onMenuSelect(entry.item) end
            end)
        end
    end
end
