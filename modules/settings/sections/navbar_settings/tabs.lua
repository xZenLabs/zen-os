-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Navbar settings part: the tab list, tab lookups and limits, and the default tab choices.
return function(pctx, ctx)
    local _ = require("gettext")
    local UIManager = require("ui/uimanager")
    local paths = require("common/core/paths")
    local OptionalProvider = require("common/core/optional_provider")
    local Items = require("modules/settings/items")
    local config = ctx.config
    local save_and_defer_navbar_refresh = pctx.save_and_defer_navbar_refresh
    local save_and_apply_navbar = pctx.save_and_apply_navbar

    local function get_home_tab_label()
        local label = config.navbar.home_label
        if label == nil or label == "" then return _("Home") end
        return label
    end

    local function get_folder_tab_label()
        local label = config.navbar.folder_label
        if label == nil or label == "" then return _("Folder") end
        return label
    end

    local function get_folder_tab_icon()
        local icon = config.navbar.folder_icon
        if type(icon) ~= "string" or icon == "" then return "tab_folder" end
        return icon
    end

    local navbar_tab_items = {
        { id = "books",       text = _("Library")      },
        { id = "folder",      text_func = get_folder_tab_label },
        { id = "kindle",      text = _("Kindle Library") },
        { id = "manga",       text = _("Manga")         },
        { id = "news",        text = _("News")          },
        { id = "continue",    text = _("Continue Reading") },
        { id = "history",     text = _("History")       },
        { id = "favorites",   text = _("Favorites")     },
        { id = "collections", text = _("Collections")   },
        { id = "authors",     text = _("Authors")       },
        { id = "series",      text = _("Series")        },
        { id = "languages",   text = _("Languages")     },
        { id = "home",        text_func = get_home_tab_label  },
        { id = "tags",        text = _("Tags")          },
        { id = "to_be_read",  text = _("To Be Read")    },
        { id = "search",         text = _("Search")          },
        { id = "calibre_search", text = _("Calibre Search")  },
        { id = "stats",          text = _("Stats")            },
        { id = "exit",        text = _("Exit")          },
        { id = "page_left",   text = _("Previous page") },
        { id = "page_right",  text = _("Next page")     },
        { id = "menu",        text = _("Menu")          },
    }
    local archive_available = paths.getArchiveDir() ~= nil
    if archive_available then
        table.insert(navbar_tab_items, 2, {
            id = "archive",
            text = _("Archive"),
        })
    end

    if config.navbar.show_tabs.books == nil then
        config.navbar.show_tabs.books = true
    end

    local function get_tab_item_text(tab)
        if tab.text_func then return tab.text_func() end
        return tab.text
    end

    local tab_item_by_id = {}
    for i, tab in ipairs(navbar_tab_items) do
        tab_item_by_id[tab.id] = tab
    end

    local default_tab_ids = {
        "books", "folder", "kindle", "manga", "news", "history", "favorites",
        "collections", "authors", "series", "languages", "home", "tags", "to_be_read",
    }
    if archive_available then
        table.insert(default_tab_ids, 2, "archive")
    end

    local function get_builtin_tab_label(tab_id)
        local tab = tab_item_by_id[tab_id]
        if tab then return get_tab_item_text(tab) end
    end

    local function get_default_tab_label(tab_id)
        local label = get_builtin_tab_label(tab_id)
        if label then return label end
        if type(config.navbar.custom_tabs) == "table" then
            for i, ct in ipairs(config.navbar.custom_tabs) do
                if ct.id == tab_id then
                    if ct.label and ct.label ~= "" then return ct.label end
                    return _("Custom")
                end
            end
        end
        return _("Library")
    end

    local navbar_max_tabs = 7

    local function is_known_custom_tab(id)
        if type(config.navbar.custom_tabs) ~= "table" then return false end
        for _i, ct in ipairs(config.navbar.custom_tabs) do
            if ct.id == id then return true end
        end
        return false
    end

    local function is_known_tab(id)
        return tab_item_by_id[id] ~= nil or is_known_custom_tab(id)
    end

    local function is_tab_available(id)
        return id ~= "kindle" or OptionalProvider.call("modules/library/integrations/kindle_library", "isAvailable") == true
    end

    local function countEnabledTabs()
        local count = 0
        for _i, id in ipairs(config.navbar.tab_order) do
            if config.navbar.show_tabs[id] == true and is_known_tab(id)
                    and is_tab_available(id) then
                count = count + 1
            end
        end
        return count
    end

    local function showTabLimitMessage(text)
        local InfoMessage = require("ui/widget/infomessage")
        UIManager:show(InfoMessage:new{ text = text })
    end

    local function toggleNavbarTab(id)
        if config.navbar.show_tabs[id] == true then
            config.navbar.show_tabs[id] = false
            if countEnabledTabs() == 0 then
                showTabLimitMessage(_("Navbar hidden. Enable a tab to show it again."))
            end
        else
            if countEnabledTabs() >= navbar_max_tabs then
                showTabLimitMessage(_("Maximum 7 tabs allowed"))
                return false
            end
            config.navbar.show_tabs[id] = true
        end
        save_and_defer_navbar_refresh()
        return true
    end

    local function shouldDimTab(id)
        return config.navbar.show_tabs[id] ~= true
            and countEnabledTabs() >= navbar_max_tabs
    end

    local function getCustomTabById(id)
        if type(config.navbar.custom_tabs) ~= "table" then return nil end
        for _i, ct in ipairs(config.navbar.custom_tabs) do
            if ct.id == id then return ct end
        end
        return nil
    end

    local function navbar() return config.navbar end
    local function default_tab_item(tid)
        return Items.radio{
            text = get_default_tab_label(tid),
            cfg = navbar, key = "default_tab", value = tid, default = "books", on_change = save_and_apply_navbar,
        }
    end

    local function build_default_tab_items()
        local items = {}
        for _i, tab_id in ipairs(default_tab_ids) do
            if is_tab_available(tab_id) then
                items[#items + 1] = default_tab_item(tab_id)
            end
        end
        if type(config.navbar.custom_tabs) == "table" then
            for _i, ct in ipairs(config.navbar.custom_tabs) do
                items[#items + 1] = default_tab_item(ct.id)
            end
        end
        return items
    end

    pctx.get_folder_tab_label = get_folder_tab_label
    pctx.get_folder_tab_icon = get_folder_tab_icon
    pctx.navbar_tab_items = navbar_tab_items
    pctx.get_tab_item_text = get_tab_item_text
    pctx.tab_item_by_id = tab_item_by_id
    pctx.get_default_tab_label = get_default_tab_label
    pctx.navbar_max_tabs = navbar_max_tabs
    pctx.is_tab_available = is_tab_available
    pctx.countEnabledTabs = countEnabledTabs
    pctx.toggleNavbarTab = toggleNavbarTab
    pctx.shouldDimTab = shouldDimTab
    pctx.getCustomTabById = getCustomTabById
    pctx.build_default_tab_items = build_default_tab_items
end
