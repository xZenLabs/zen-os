-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

local SharedState = require("common/core/shared_state")

local M = {}

-- Shared with the parts: each builder reads what it needs and adds what it defines.
local ctx = {
    M = M,
    -- Active group view menus (so we can refresh them)
    authors_menu = nil,
    series_menu = nil,
    languages_menu = nil,
    tbr_menu = nil,
    tags_menu = nil,
    -- Detail view menus layered on top of the group menu
    detail_menus = {},
    -- Set during apply
    zen_shared = nil,
    zen_plugin = nil,
}

local function get_root_menu(tab_id)
    if tab_id == "authors" then return ctx.authors_menu end
    if tab_id == "series" then return ctx.series_menu end
    if tab_id == "languages" then return ctx.languages_menu end
    if tab_id == "tags" then return ctx.tags_menu end
    if tab_id == "to_be_read" then return ctx.tbr_menu end
end

local function clear_root_menu(tab_id, menu)
    if tab_id == "authors" and ctx.authors_menu == menu then
        ctx.authors_menu = nil
    elseif tab_id == "series" and ctx.series_menu == menu then
        ctx.series_menu = nil
    elseif tab_id == "languages" and ctx.languages_menu == menu then
        ctx.languages_menu = nil
    elseif tab_id == "tags" and ctx.tags_menu == menu then
        ctx.tags_menu = nil
    elseif tab_id == "to_be_read" and ctx.tbr_menu == menu then
        ctx.tbr_menu = nil
    end
end

local root_show_methods = {
    authors = "showAuthorsView",
    series = "showSeriesView",
    languages = "showLanguagesView",
    tags = "showTagsView",
    to_be_read = "showTBRView",
}

local function reopen_root_view(tab_id, injectNavbar)
    local fn = M[root_show_methods[tab_id]]
    return type(fn) == "function" and fn(injectNavbar) ~= nil
end

local function is_detail_open(menu)
    for _i, open_menu in ipairs(ctx.detail_menus) do
        if open_menu == menu then return true end
    end
    return false
end

local function remove_detail_menu(menu)
    for i = #ctx.detail_menus, 1, -1 do
        if ctx.detail_menus[i] == menu then
            table.remove(ctx.detail_menus, i)
            return
        end
    end
end

ctx.get_root_menu, ctx.clear_root_menu, ctx.reopen_root_view = get_root_menu, clear_root_menu, reopen_root_view
ctx.is_detail_open, ctx.remove_detail_menu = is_detail_open, remove_detail_menu

require("modules/library/group_view/config")(ctx)
require("modules/library/group_view/display")(ctx)
require("modules/library/group_view/dialogs")(ctx)
require("modules/library/group_view/files")(ctx)
require("modules/library/group_view/detail")(ctx)
require("modules/library/group_view/root")(ctx)
require("modules/library/group_view/tbr")(ctx)
local refresh_shared_state, sources_changed = ctx.refresh_shared_state, ctx.sources_changed

-- Open a detail view synchronously by group name (used by navbar.showFiles post-hook).
-- Called after showGroupView so the root group menu is already set.
function M.restoreDetail(group_name, tab_id, injectNavbar_fn)
    refresh_shared_state()
    local menu
    if tab_id == "authors" then
        menu = ctx.authors_menu
    elseif tab_id == "languages" then
        menu = ctx.languages_menu
    elseif tab_id == "tags" then
        menu = ctx.tags_menu
    else
        menu = ctx.series_menu
    end
    if not menu or not menu.item_table then return end
    for _i, item in ipairs(menu.item_table) do
        if item.text == group_name and item._zen_files then
            return ctx.showDetailView(item, injectNavbar_fn, tab_id)
        end
    end
end

-- Return the top-most open detail view info (group name, tab, page)
function M.getActiveDetail()
    if #ctx.detail_menus > 0 then
        local m = ctx.detail_menus[#ctx.detail_menus]
        if m._zen_restore_parent then
            return {
                group_name = m._zen_restore_parent.group_name,
                tab_id = m._zen_restore_parent.tab_id,
                page = m._zen_restore_parent.page or 1,
            }
        end
        return { group_name = m._zen_group_name, tab_id = m._zen_tab_id, page = m.page or 1 }
    end
end

-- Return the current page of a group menu (for state save on reader open)
function M.getActivePage(tab_id)
    if tab_id == "authors" and ctx.authors_menu then
        return ctx.authors_menu.page
    elseif tab_id == "series" and ctx.series_menu then
        return ctx.series_menu.page
    elseif tab_id == "languages" and ctx.languages_menu then
        return ctx.languages_menu.page
    elseif tab_id == "to_be_read" and ctx.tbr_menu then
        return ctx.tbr_menu.page
    elseif tab_id == "tags" and ctx.tags_menu then
        return ctx.tags_menu.page
    end
end

-- Close all open group/detail menus to prevent UIManager stack pollution
function M.closeAll()
    local UIManager2 = require("ui/uimanager")
    for index = #ctx.detail_menus, 1, -1 do
        UIManager2:close(ctx.detail_menus[index])
    end
    ctx.detail_menus = {}
    if ctx.authors_menu then UIManager2:close(ctx.authors_menu); ctx.authors_menu = nil end
    if ctx.series_menu  then UIManager2:close(ctx.series_menu);  ctx.series_menu  = nil end
    if ctx.languages_menu then UIManager2:close(ctx.languages_menu); ctx.languages_menu = nil end
    if ctx.tbr_menu     then UIManager2:close(ctx.tbr_menu);     ctx.tbr_menu     = nil end
    if ctx.tags_menu    then UIManager2:close(ctx.tags_menu);    ctx.tags_menu    = nil end
end

local function register_group_view_api(zen_plugin)
    if not zen_plugin or type(zen_plugin.config) ~= "table" then return end
    ctx.zen_shared  = SharedState.register(zen_plugin, { group_view = M })
    ctx.zen_plugin  = zen_plugin
end

SharedState.registerLoader("group_view", register_group_view_api)

require("common/books/book_sources").onChanged(sources_changed)

---@param plugin ZenPlugin
return { apply = function(plugin)
    register_group_view_api(plugin)
end }
