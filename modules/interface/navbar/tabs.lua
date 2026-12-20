-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- The built-in tabs, and the custom folder, tag and status tabs.
return function(ctx)
    local Event = require("ui/event")
    local icon_utils = require("common/ui/icons/icon_utils")
    local ButtonModel = require("common/ui/nav_button_model")
    local _ = require("gettext")
    local _icons_dir, getBooksLabel, getFolderIcon = ctx._icons_dir, ctx.getBooksLabel, ctx.getFolderIcon
    local getFolderLabel, getHomeLabel = ctx.getFolderLabel, ctx.getHomeLabel

    local tabs = {
        {
            id = "books",
            label = getBooksLabel(),
            icon = "library",
        },
        {
            id = "archive",
            label = _("Archive"),
            icon = icon_utils.resolveLocalIcon(_icons_dir, "archive"),
        },
        {
            id = "folder",
            label = getFolderLabel(),
            icon = getFolderIcon(),
        },
        {
            id = "kindle",
            label = _("Kindle Library"),
            icon = icon_utils.resolveLocalIcon(_icons_dir, "library"),
        },
        {
            id = "manga",
            label = _("Manga"),
            icon = "tab_manga",
        },
        {
            id = "news",
            label = _("News"),
            icon = "tab_news",
        },
        {
            id = "continue",
            label = _("Continue"),
            icon = icon_utils.resolveIcon(_icons_dir, "tab_continue") or icon_utils.resolveLocalIcon(_icons_dir, "tab_continue"),
        },
        {
            id = "history",
            label = _("History"),
            icon = "tab_history",
        },
        {
            id = "favorites",
            label = _("Favorites"),
            icon = icon_utils.resolveIcon(_icons_dir, "tab_favorites") or icon_utils.resolveLocalIcon(_icons_dir, "tab_favorites"),
        },
        {
            id = "collections",
            label = _("Collections"),
            icon = "tab_collections",
        },
        {
            id = "authors",
            label = _("Authors"),
            icon = "tab_authors",
        },
        {
            id = "series",
            label = _("Series"),
            icon = "tab_series",
        },
        {
            id = "languages",
            label = _("Languages"),
            icon = "tab_translate",
        },
        {
            id = "tags",
            label = _("Tags"),
            icon = "tab_tags",
        },
        {
            id = "to_be_read",
            label = _("To Be Read"),
            icon = "tab_to_be_read",
        },
        {
            id = "home",
            label = getHomeLabel(),
            icon = "home",
        },
        {
            id = "search",
            label = _("Search"),
            icon = "appbar.search",
        },
        {
            id = "calibre_search",
            label = _("Search"),
            icon = "appbar.search",
        },
        {
            id = "stats",
            label = _("Stats"),
            icon = "tab_stats",
        },
        {
            id = "exit",
            label = _("Exit"),
            icon = "tab_exit",
        },
        {
            id = "page_left",
            label = _("Prev"),
            icon = "tab_left",
        },
        {
            id = "page_right",
            label = _("Next"),
            icon = "tab_right",
        },
        {
            id = "menu",
            label = _("Menu"),
            icon = "appbar.menu",
        },
    }

    local tabs_by_id = {}
    for _i, tab in ipairs(tabs) do
        tabs_by_id[tab.id] = tab
    end


    local function setSelectedWidgetFocus(owner, focused)
        local selected = owner and owner.selected
        local row = selected and owner.layout and owner.layout[selected.y]
        local widget = row and row[selected.x]
        if not (widget and type(widget.handleEvent) == "function") then return false end
        widget:handleEvent(Event:new(focused and "Focus" or "Unfocus"))
        return true
    end

    local skip_tabs_for_state = {
        books = true, kindle = true, manga = true, news = true,
        folder = true, continue = true, search = true, stats = true, exit = true,
    }
    local group_view_tabs = {
        authors = true, series = true, languages = true, tags = true, to_be_read = true,
    }

    local function getCustomTagTab(tab_id)
        if type(ctx.config.custom_tabs) ~= "table" then return nil end
        for _i, tab in ipairs(ctx.config.custom_tabs) do
            if type(tab) == "table" and tab.id == tab_id and tab.type == "tag"
                    and type(tab.tag) == "string"
                    and tab.tag ~= "" then
                return tab
            end
        end
    end

    local function getCustomStatusTab(tab_id)
        if type(ctx.config.custom_tabs) ~= "table" then return nil end
        for _i, tab in ipairs(ctx.config.custom_tabs) do
            if type(tab) == "table" and tab.id == tab_id and tab.type == "status"
                    and ButtonModel.statusLabel(tab.status) then
                return tab
            end
        end
    end

    local function getCustomFolderTab(tab_id)
        if type(ctx.config.custom_tabs) ~= "table" then return nil end
        for _i, tab in ipairs(ctx.config.custom_tabs) do
            if type(tab) == "table" and tab.id == tab_id then
                if tab.type == "folder" and type(tab.folder) == "string"
                        and tab.folder ~= "" then
                    return tab, tab.folder
                end
                if tab.type == "action" then
                    local folder = ButtonModel.getFolderActionPath(tab.action)
                    if folder then return tab, folder end
                end
            end
        end
    end

    local function skipTabState(tab_id)
        return skip_tabs_for_state[tab_id] == true
            or getCustomFolderTab(tab_id) ~= nil
    end

    local function isGroupViewTab(tab_id)
        return group_view_tabs[tab_id] == true or getCustomTagTab(tab_id) ~= nil
            or getCustomStatusTab(tab_id) ~= nil
    end

    local function getGroupViewTab(tab_id)
        if getCustomTagTab(tab_id) then return "tags" end
        if getCustomStatusTab(tab_id) then return "status" end
        return tab_id
    end


    ctx.tabs, ctx.tabs_by_id, ctx.setSelectedWidgetFocus = tabs, tabs_by_id, setSelectedWidgetFocus
    ctx.getCustomTagTab, ctx.getCustomStatusTab = getCustomTagTab, getCustomStatusTab
    ctx.getCustomFolderTab, ctx.skipTabState, ctx.isGroupViewTab = getCustomFolderTab, skipTabState, isGroupViewTab
    ctx.getGroupViewTab = getGroupViewTab
end
