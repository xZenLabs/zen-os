-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Navbar settings part: the Tabs arrange list, single tab settings and their search entries.
return function(pctx, ctx)
    local _ = require("gettext")
    local plugin_root = require("common/core/plugin_root")
    local icons = require("common/ui/icons/inline_icon_map")
    local IconItem = require("common/ui/icon_menu_item")
    local config = ctx.config
    local save_and_defer_navbar_refresh = pctx.save_and_defer_navbar_refresh
    local tab_item_by_id = pctx.tab_item_by_id
    local get_tab_item_text = pctx.get_tab_item_text
    local shouldDimTab = pctx.shouldDimTab
    local toggleNavbarTab = pctx.toggleNavbarTab
    local getCustomTabById = pctx.getCustomTabById
    local get_ct_label = pctx.get_ct_label
    local build_ct_sub_items = pctx.build_ct_sub_items
    local build_builtin_tab_items = pctx.build_builtin_tab_items
    local addBuiltinTab = pctx.addBuiltinTab
    local addActionTab = pctx.addActionTab
    local addFolderTab = pctx.addFolderTab
    local addTagTab = pctx.addTagTab
    local addQuickSettingTab = pctx.addQuickSettingTab
    local addPluginTab = pctx.addPluginTab
    local addKoreaderMenuTab = pctx.addKoreaderMenuTab

    local function showTabsArrange()
        local ZenArrangeList = require("common/ui/zen_arrange_list")
        local sort_items

        local function updateDimStates()
            for _i, sort_item in ipairs(sort_items) do
                sort_item.dim = shouldDimTab(sort_item.orig_item)
            end
        end

        local function addTabItem(id)
            local tab = tab_item_by_id[id]
            local ct = getCustomTabById(id)
            if not tab and not ct then return false end
            local item = {
                text_func = function()
                    if ct then return get_ct_label(ct) end
                    return get_tab_item_text(tab)
                end,
                orig_item = id,
                dim = shouldDimTab(id),
                checked_func = function()
                    return config.navbar.show_tabs[id] == true
                end,
                callback = function()
                    if toggleNavbarTab(id) then
                        updateDimStates()
                    end
                end,
            }
            if ct then
                item.sub_title = get_ct_label(ct)
                item.sub_item_table_func = function()
                    return build_ct_sub_items(ct)
                end
            else
                item.sub_title = get_tab_item_text(tab)
                item.sub_item_table_func = function()
                    return build_builtin_tab_items(id)
                end
            end
            table.insert(sort_items, item)
            return true
        end

        local function build_sort_items()
            sort_items = {}
            local in_sort = {}
            for _i, id in ipairs(config.navbar.tab_order) do
                if not in_sort[id] and addTabItem(id) then
                    in_sort[id] = true
                end
            end
            return sort_items
        end
        sort_items = build_sort_items()

        local add_items = {
            IconItem.decorate({
                text = _("Tab"),
                keep_menu_open = true,
                callback = addBuiltinTab,
            }, icons.settings_navbar),
            IconItem.decorate({
                text = _("Action"),
                keep_menu_open = true,
                callback = addActionTab,
            }, icons.action),
            IconItem.decorate({
                text = _("Folder"),
                keep_menu_open = true,
                callback = addFolderTab,
            }, icons.settings_folders),
            IconItem.decorate({
                text = _("Specific tag"),
                keep_menu_open = true,
                callback = addTagTab,
            }, icons.keywords),
            IconItem.decorate({
                text = _("Control"),
                keep_menu_open = true,
                callback = addQuickSettingTab,
            }, icons.settings_quick),
            IconItem.decorate({
                text = _("Plugin Menu"),
                keep_menu_open = true,
                callback = addPluginTab,
            }, icons.plugin),
            {
                text = _("KOReader menu"),
                icon_file = plugin_root .. "/icons/koreader.png",
                keep_menu_open = true,
                callback = addKoreaderMenuTab,
            },
        }
        ZenArrangeList.show{
            title = _("Tabs"),
            item_table = sort_items,
            add_title = _("Add"),
            hide_footer_cancel = true,
            add_item_table = add_items,
            callback = function()
                local new_order = {}
                local ordered = {}
                for _i, item in ipairs(sort_items) do
                    new_order[#new_order + 1] = item.orig_item
                    ordered[item.orig_item] = true
                end
                for _i, id in ipairs(config.navbar.tab_order) do
                    if not ordered[id] then new_order[#new_order + 1] = id end
                end
                config.navbar.tab_order = new_order
                save_and_defer_navbar_refresh()
            end,
            refresh_func = build_sort_items,
        }
    end

    local function open_tab_settings(id)
        local ct = getCustomTabById(id)
        local tab = tab_item_by_id[id]
        if not ct and not tab then
            showTabsArrange()
            return true
        end
        local items = ct and build_ct_sub_items(ct) or build_builtin_tab_items(id)
        if type(items) ~= "table" or #items == 0 then
            showTabsArrange()
            return true
        end
        require("common/ui/zen_arrange_list").show{
            title = ct and get_ct_label(ct) or get_tab_item_text(tab),
            item_table = items,
            hide_footer_cancel = true,
        }
        return true
    end

    local function arrange_search_items()
        local items = {}
        local seen = {}
        for _i, id in ipairs(config.navbar.tab_order) do
            local ct = getCustomTabById(id)
            local tab = tab_item_by_id[id]
            if not seen[id] and (ct or tab) then
                seen[id] = true
                local tab_id = id
                items[#items + 1] = {
                    text = ct and get_ct_label(ct) or get_tab_item_text(tab),
                    _zen_search_open = function()
                        return open_tab_settings(tab_id)
                    end,
                }
            end
        end
        return items
    end

    pctx.showTabsArrange = showTabsArrange
    pctx.arrange_search_items = arrange_search_items
end
