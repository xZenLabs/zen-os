-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

local _ = require("gettext")

local M = {}

local ROOT_TITLES = {
    filemanager_settings = _("File browser"),
    main = _("Main menu"),
    navi = _("Navigation"),
    search = _("Search"),
    setting = _("Settings"),
    tools = _("Tools"),
    typeset = _("Typesetting"),
}

local TOUCHMENU_STUB = {
    closeMenu = function() end,
    onClose = function() end,
    updateItems = function() end,
    handleEvent = function() return false end,
}

local trim = require("common/core/utils").trim

local function item_title(item)
    if type(item) ~= "table" then return nil end
    if type(item.text_func) == "function" then
        local ok, title = pcall(item.text_func)
        if ok then
            title = trim(title)
            if title and title ~= "" then return title end
        end
    end
    local title = trim(item.text)
    if title and title ~= "" then return title end
    return ROOT_TITLES[item.id]
end

local function fallback_title(id)
    local title = type(id) == "string" and id:gsub("_", " ") or ""
    return title:gsub("^%l", string.upper)
end

local function menu_kind(menu)
    local ok_reader, ReaderUI = pcall(require, "apps/reader/readerui")
    if ok_reader and ReaderUI.instance and ReaderUI.instance.menu == menu then
        return "reader"
    end
    return "filemanager"
end

local APPS = { reader = "apps/reader/readerui", filemanager = "apps/filemanager/filemanager" }

local function app_menu(kind)
    local ok, app = pcall(require, APPS[kind])
    local ui = ok and app.instance or nil
    return ui and ui.menu or nil
end

-- "active": the reader's menu inside a book, the file manager's otherwise.
-- borrow: a named scope falls back to the other app's menu.
local function live_menu(scope, borrow)
    if scope == "filemanager" then
        return app_menu("filemanager") or borrow and app_menu("reader") or nil
    end
    return app_menu("reader") or (scope ~= "reader" or borrow) and app_menu("filemanager") or nil
end

local function ensure_item_table(menu)
    if not menu then return nil end
    if type(menu.tab_item_table) ~= "table"
            and type(menu.setUpdateItemTable) == "function" then
        pcall(menu.setUpdateItemTable, menu)
    end
    return type(menu.tab_item_table) == "table" and menu.tab_item_table or nil
end

local function menu_tree(menu)
    local items = ensure_item_table(menu)
    local removed = menu and menu._zen_mode_removed_tabs
    if not items or type(removed) ~= "table" or #removed == 0 then return items end
    local out, seen = {}, {}
    for _i, item in ipairs(items) do
        out[#out + 1] = item
        seen[item] = true
    end
    for _i, entry in ipairs(removed) do
        local item = type(entry) == "table" and entry.tab or nil
        if type(item) == "table" and not seen[item] then
            local position = #out + 1
            for index, tab in ipairs(out) do
                if tab == entry.before then position = index; break end
            end
            table.insert(out, position, item)
            seen[item] = true
        end
    end
    return out
end

local function order_for(kind)
    local module_name = kind == "reader"
        and "ui/elements/reader_menu_order"
        or "ui/elements/filemanager_menu_order"
    local ok, order = pcall(require, module_name)
    return ok and type(order) == "table" and order or {}
end

local function allowed_ids(kind)
    local allowed = {}
    for key, entries in pairs(order_for(kind)) do
        if type(key) == "string" and key ~= "KOMenu:menu_buttons" then
            allowed[key] = true
        end
        if type(entries) == "table" then
            for _i, id in ipairs(entries) do
                if type(id) == "string" and id ~= "----------------------------" then
                    allowed[id] = true
                end
            end
        end
    end
    return allowed
end

local function submenu_items(item, evaluate_func)
    if type(item) ~= "table" then return nil end
    if type(item.sub_item_table) == "table" then
        return item.sub_item_table
    end
    if type(item.sub_item_table_func) == "function" then
        if not evaluate_func then return true end
        local ok, items = pcall(item.sub_item_table_func, TOUCHMENU_STUB)
        return ok and type(items) == "table" and items or nil
    end
    if #item > 0 then return item end
end

local function walk(items, allowed, depth, out, seen, visited)
    if type(items) ~= "table" or visited[items] then return end
    visited[items] = true
    for _i, item in ipairs(items) do
        if type(item) == "table" then
            local children = submenu_items(item, true)
            local title = item_title(item) or fallback_title(item.id)
            if type(item.id) == "string" and allowed[item.id]
                    and children and not seen[item.id] then
                seen[item.id] = true
                out[#out + 1] = {
                    id = item.id,
                    title = title,
                    text = title,
                    bold = depth == 0,
                    indent_level = depth,
                }
            end
            if type(children) == "table" then
                walk(children, allowed, depth + 1, out, seen, visited)
            end
        end
    end
end

local function find_by_id(items, id, visited)
    if type(items) ~= "table" or visited[items] then return nil end
    visited[items] = true
    for _i, item in ipairs(items) do
        if type(item) == "table" then
            if item.id == id then return item end
            local children = submenu_items(item, false)
            if type(children) == "table" then
                local found = find_by_id(children, id, visited)
                if found then return found end
            end
        end
    end
end

local function resolve_item(id, scope)
    local menu = live_menu(scope, false)
    local items = menu_tree(menu)
    if not items or not allowed_ids(menu_kind(menu))[id] then return nil end
    local item = find_by_id(items, id, {})
    return item and submenu_items(item, false) and item or nil
end

-- A scope whose app is not running lists the other app's menus that it shares, and its own
-- tabs whole: their submenus only exist while that app runs.
-- Second result: a hint for the picker when the reader's list is cut short that way.
function M.scan(scope)
    scope = scope or "active"
    local menu = live_menu(scope, true)
    local items = menu_tree(menu)
    if not items then return {} end
    local kind = scope == "active" and menu_kind(menu) or scope
    local out, seen = {}, {}
    walk(items, allowed_ids(kind), 0, out, seen, {})
    local borrowed = kind ~= menu_kind(menu)
    if borrowed then
        local own = 0
        for _i, id in ipairs(order_for(kind)["KOMenu:menu_buttons"] or {}) do
            if ROOT_TITLES[id] and not seen[id] then
                own = own + 1
                table.insert(out, own, {
                    id = id, title = ROOT_TITLES[id], text = ROOT_TITLES[id], bold = true, indent_level = 0,
                })
            end
        end
    end
    return out, borrowed and kind == "reader"
        and _("Open a book to see every reader menu, such as those under Typesetting and Navigation.") or nil
end

function M.exists(id, scope)
    return type(id) == "string" and resolve_item(id, scope or "active") ~= nil
end

function M.isSettingsOwner(menu)
    return menu ~= nil and live_menu("active", false) == menu
        and not (menu.ui and menu.ui.tearing_down)
end

-- Plugin tabs (Bookshelf, Ink Away) fall back to their own top-menu icon via KOReader's lookup.
local function tab_icon_file(name)
    if type(name) ~= "string" or name == "" then return nil end
    local ok, icon = pcall(function() return require("ui/widget/iconwidget"):new{ icon = name } end)
    local file = ok and type(icon) == "table" and icon.file
    if type(file) == "string" and not file:find("icon-not-found", 1, true) then return file end
end

-- Zen's own tabs, plus callback-only tabs that switch apps (reader = KOReader nightly "open last doc").
local INJECTED = { zen_ui = true, zen_library_home = true, quicksettings = true,
    app_launcher = true, filemanager = true, reader = true }

-- Title Settings lists a tab under; nil for injected and untitled tabs (e.g. Ink Away's icon-only shortcut).
local function settings_tab_title(tab)
    if INJECTED[tab.id] then return nil end
    local title = item_title(tab) or fallback_title(tab.id)
    if title ~= "" then return title end
end

-- Built submenus only: upstream builders (fonts, dictionaries, gesture actions) stay unrun.
local function static_children(item)
    if type(item.sub_item_table_func) == "function" then return nil end
    if type(item.sub_item_table) == "table" then return item.sub_item_table end
    if #item > 0 then return item end
end

local function find_child(page, key, value)
    for index, child in ipairs(page.item_table or {}) do
        if child[key] == value then return index, child end
    end
end

-- Walks the live Settings tree by upstream identity, so labels drifting since indexing don't matter.
local function open_search_item(page, item)
    page:backToRootMenu()
    local index, child = find_child(page, "_zen_settings_root", "koreader")
    for _i, original in ipairs(item._zen_search_path) do
        local sub_items = child and page:_resolveSubItems(child)
        if not (sub_items and page:_openSubmenu(child, sub_items, true)) then
            child = nil
            break
        end
        index, child = find_child(page, "_zen_native_source", original)
    end
    if child and (child.sub_item_table or child.sub_item_table_func) and not page._closed then
        local depth = #page.item_table_stack
        page:onMenuSelect(child)
        -- A disabled or empty submenu leaves the deferred path unpainted: focus its row instead.
        if #page.item_table_stack > depth then return end
    end
    if page._closed then return end
    if child then page.itemnumber, page.page = index, page:getPageNumber(index) end
    page:updateItems(1)
end

local function all_shown(show_funcs)
    return function()
        for _i, show in ipairs(show_funcs) do
            if not show() then return false end
        end
        return true
    end
end

local function index_item(original, title, children, path, crumbs, shows, out, visited, checked_func)
    path[#path + 1] = original
    local own_show = type(original.show_func) == "function"
    if own_show then shows[#shows + 1] = original.show_func end
    out[#out + 1] = {
        text = title,
        help_text = type(original.help_text) == "string" and original.help_text or nil,
        radio = original.radio,
        checked_func = checked_func(original),
        show_func = #shows > 0 and all_shown({ unpack(shows) }) or nil,
        _zen_settings_submenu = (children or original.sub_item_table_func) and true or false,
        _zen_search_breadcrumb = table.concat(crumbs, " › "),
        _zen_search_path = { unpack(path) },
        _zen_search_open = open_search_item,
    }
    if children and not visited[children] and #path < 12 then
        visited[children] = true
        crumbs[#crumbs + 1] = title
        for _i, child in ipairs(children) do
            local child_title = type(child) == "table" and item_title(child)
            if child_title then
                index_item(child, child_title, static_children(child), path, crumbs, shows, out, visited, checked_func)
            end
        end
        crumbs[#crumbs] = nil
    end
    if own_show then shows[#shows] = nil end
    path[#path] = nil
end

-- Search rows for every built native setting, kept on the menu until KOReader rebuilds its tabs.
function M.searchItems(root_title)
    local menu = live_menu("active", false)
    local tabs = ensure_item_table(menu)
    if not tabs then return {} end
    local cache = menu._zen_search_items
    if cache and cache.tabs == tabs then return cache.items end
    local items, visited = {}, {}
    local checked_func = require("modules/settings/koreader_settings").checkedFunc
    for _i, tab in ipairs(menu_tree(menu)) do
        local title = settings_tab_title(tab)
        if title then
            index_item(tab, title, static_children(tab), {}, { root_title }, {}, items, visited, checked_func)
        end
    end
    menu._zen_search_items = { tabs = tabs, items = items }
    return items
end

function M.settingsItems(scope, id)
    local menu = live_menu(scope or "active", false)
    local items = menu_tree(menu)
    if not items then return {} end
    local Settings = require("modules/settings/koreader_settings")
    Settings.install()
    if id then
        local item = resolve_item(id, scope or "active")
        return Settings.copyItems(item and { item } or {}, menu, true)
    end
    local roots = { _zen_native_owner = menu }
    local icons = require("common/ui/icons/inline_icon_map")
    local glyphs = {
        filemanager_settings = icons.koreader_file_browser,
        setting = icons.settings, tools = icons.settings_advanced,
        search = icons.search, main = icons.koreader_menu,
        navi = icons.koreader_navigation, typeset = icons.koreader_typesetting,
    }
    for _i, tab in ipairs(items) do
        local title = settings_tab_title(tab)
        if title then
            local setting = tab.id == "setting" or tab.id == "typeset"
                or tab.id == "filemanager_settings"
            local root = {}
            for key, value in pairs(tab) do
                if type(key) ~= "number" then root[key] = value end
            end
            root.text = title
            if tab.enabled_func then root.enabled = nil end
            root.icon_glyph = glyphs[tab.id]
            if not root.icon_glyph then root.icon_file = tab_icon_file(tab.icon) end
            root._zen_native_owner, root._zen_native_setting = menu, setting
            root._zen_native_source = tab
            if #tab > 0 or ROOT_TITLES[tab.id] or tab.sub_item_table or tab.sub_item_table_func then
                root.sub_item_table = nil
                root.sub_item_table_func = function(page)
                    local children = tab.sub_item_table_func and tab.sub_item_table_func(page)
                        or tab.sub_item_table or tab
                    return Settings.copyItems(children, menu, setting)
                end
            end
            roots[#roots + 1] = root
        end
    end
    return roots
end

function M.resolve(id, scope)
    scope = scope or "active"
    if type(id) ~= "string" or not resolve_item(id, scope) then return nil end
    return function()
        local item = resolve_item(id, scope)
        if not item then return false end
        local items = submenu_items(item, true)
        if type(items) ~= "table" then return false end
        require("modules/interface/app_launcher/menu_host").show{
            title = item_title(item) or fallback_title(id),
            item_table = items,
            refresh_func = type(item.sub_item_table_func) == "function" and function()
                return submenu_items(item, true)
            end or nil,
        }
        return true
    end
end

return M
