-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Navbar settings part: adding custom tabs, their pickers and each custom tab's settings.
return function(pctx, ctx)
    local _ = require("gettext")
    local T = require("ffi/util").template
    local UIManager = require("ui/uimanager")
    local icon_utils = require("common/ui/icons/icon_utils")
    local zen_utils = require("common/core/utils")
    local icons = require("common/ui/icons/inline_icon_map")
    local IconItem = require("common/ui/icon_menu_item")
    local NativeMenu = require("modules/interface/app_launcher/native_menu")
    local PluginScan = require("modules/interface/app_launcher/plugin_scan")
    local DispatcherMenu = require("common/core/dispatcher_menu")
    local ButtonModel = require("common/ui/nav_button_model")
    local Destination = require("common/ui/library_destination")
    local State = require("common/core/state")
    local config = ctx.config
    local save_and_defer_navbar_refresh = pctx.save_and_defer_navbar_refresh
    local navbar_tab_items = pctx.navbar_tab_items
    local get_tab_item_text = pctx.get_tab_item_text
    local is_tab_available = pctx.is_tab_available
    local countEnabledTabs = pctx.countEnabledTabs
    local navbar_max_tabs = pctx.navbar_max_tabs

    local ok_disp, Dispatcher = pcall(require, "dispatcher")
    local build_ct_sub_items
    local addTagTab
    local addStatusTab

    local function is_draft_tab(ct)
        return type(ct) == "table" and type(ct._zen_draft_commit) == "function"
    end

    local function get_ct_label(ct)
        if ct.label and ct.label ~= "" then return ct.label end
        if ct.type == "tag" then
            return ct.tag or _("Tag")
        end
        if ct.type == "status" then
            return ButtonModel.statusLabel(ct.status) or _("Custom")
        end
        if ct.type == "folder" then
            return Destination.folderLabel(ct.folder)
        end
        if ct.type == "plugin" then
            return ct.plugin_title or _("Plugin")
        end
        if ct.type == "koreader_menu" then
            return ct.koreader_menu and ct.koreader_menu.title or _("KOReader menu")
        end
        if ok_disp and ct.action and next(ct.action) then
            local t = Dispatcher:menuTextFunc(ct.action)
            if t ~= _("Nothing") then return zen_utils.stripZenPrefix(t) end
        end
        return _("Custom")
    end

    local function sync_ct_action_label(ct)
        if ct.type ~= "action" then return end
        local current = ct.label or ""
        local custom_prefix = _("Custom") .. " "
        local is_legacy_auto_label = current == _("Custom")
            or current == _("Action")
            or (current:sub(1, #custom_prefix) == custom_prefix
                and tonumber(current:sub(#custom_prefix + 1)) ~= nil)
        if ct.label_auto == true or current == "" or is_legacy_auto_label then
            ct.label = get_ct_label({
                type = ct.type,
                action = ct.action,
                label = nil,
            })
            ct.label_auto = true
        end
        if ct.icon == "lightning" then
            local preferred = ButtonModel.getFolderActionPath(ct.action)
                and "tab_folder" or nil
            ct.icon = icon_utils.suggestIcon(ct.label, true, preferred)
        end
    end

    local function ensureTabOrder(id)
        for _i, ordered_id in ipairs(config.navbar.tab_order) do
            if ordered_id == id then return end
        end
        local inserted = false
        for i, ordered_id in ipairs(config.navbar.tab_order) do
            if ordered_id == "page_right" or ordered_id == "menu" then
                table.insert(config.navbar.tab_order, i, id)
                inserted = true
                break
            end
        end
        if not inserted then
            table.insert(config.navbar.tab_order, id)
        end
    end

    local function addBuiltinTab(touch_menu)
        local selected = {}
        for _i, id in ipairs(config.navbar.tab_order) do
            selected[id] = true
        end
        local picker_items = {}
        for _i, tab in ipairs(navbar_tab_items) do
            if not selected[tab.id] and is_tab_available(tab.id) then
                picker_items[#picker_items + 1] = {
                    id = tab.id,
                    text = tab.id == "tags" and _("All tags") or get_tab_item_text(tab),
                }
            end
        end
        local selected_status = {}
        for _i, tab in ipairs(config.navbar.custom_tabs or {}) do
            if selected[tab.id] and tab.type == "status" then
                selected_status[tab.status] = true
            end
        end
        for _i, status in ipairs(ButtonModel.statuses()) do
            if not selected_status[status.key] then
                picker_items[#picker_items + 1] = {
                    text = status.label,
                    status = status,
                }
            end
        end
        table.sort(picker_items, function(a, b) return a.text < b.text end)
        if #picker_items == 0 then return end
        require("common/ui/zen_menu_picker"){
            title = _("Choose tab"),
            items = picker_items,
            back_hold_callback = touch_menu and touch_menu.backToSettingsRoot,
            on_select = function(item)
                if item.status then
                    addStatusTab(touch_menu, item.status)
                    return
                end
                ensureTabOrder(item.id)
                config.navbar.show_tabs[item.id] = countEnabledTabs() < navbar_max_tabs
                save_and_defer_navbar_refresh()
                if touch_menu and touch_menu.backToUpperMenu then
                    touch_menu:backToUpperMenu()
                end
            end,
        }
    end

    local function commitCustomTab(ct)
        if type(config.navbar.custom_tabs) ~= "table" then
            config.navbar.custom_tabs = {}
        end
        config.navbar.next_custom_id = (config.navbar.next_custom_id or 0) + 1
        ct.id = "ct_" .. config.navbar.next_custom_id
        ct._zen_draft_commit = nil
        table.insert(config.navbar.custom_tabs, ct)
        config.navbar.show_tabs[ct.id] = countEnabledTabs() < navbar_max_tabs
        ensureTabOrder(ct.id)
        save_and_defer_navbar_refresh()
    end

    local function openCustomTabSettings(touch_menu, ct)
        if not (touch_menu and type(touch_menu.updateItems) == "function" and ct) then
            return
        end
        table.insert(touch_menu.item_table_stack, touch_menu.item_table)
        touch_menu.parent_id = nil
        touch_menu.item_table = build_ct_sub_items(ct)
        touch_menu:updateItems(1)
    end

    local function wrap_dispatch_callbacks(items, caller, on_update)
        DispatcherMenu.wrap(items, caller, on_update, "_zen_nav_dispatch")
    end

    local function showPluginPicker(on_select, touch_menu)
        local found = PluginScan.scan()
        if #found == 0 then
            local InfoMessage = require("ui/widget/infomessage")
            UIManager:show(InfoMessage:new{ text = _("No launchable plugin menus found") })
            return
        end
        local picker_items = {}
        for _i, plugin in ipairs(found) do
            picker_items[#picker_items + 1] = {
                text = plugin.title,
                plugin = plugin,
            }
        end
        require("common/ui/zen_menu_picker"){
            title = _("Choose plugin menu"),
            items = picker_items,
            back_hold_callback = touch_menu and touch_menu.backToSettingsRoot,
            on_select = on_select,
        }
    end

    local function showKoreaderMenuPicker(on_select, touch_menu)
        local found = NativeMenu.scan("filemanager")
        if #found == 0 then
            local InfoMessage = require("ui/widget/infomessage")
            UIManager:show(InfoMessage:new{ text = _("No KOReader submenus found") })
            return
        end
        require("common/ui/zen_menu_picker"){
            title = _("Choose KOReader menu"),
            items = found,
            back_hold_callback = touch_menu and touch_menu.backToSettingsRoot,
            on_select = on_select,
        }
    end

    local function showTagPicker(on_select, touch_menu)
        Destination.chooseTag(function(tag)
            on_select({ tag = tag })
        end, {
            back_hold_callback = touch_menu and touch_menu.backToSettingsRoot,
        })
    end

    local function choosePluginTab(ct, touch_menu)
        showPluginPicker(function(item)
            local plugin = item.plugin
            if not plugin then return end
            ct.type = "plugin"
            ct.plugin_title = plugin.title
            ct.plugin = { key = plugin.key, method = plugin.method }
            if not ct.label or ct.label == "" or ct.label == _("Plugin") then
                ct.label = plugin.title
            end
            if not ct.icon or ct.icon == "zen_ui" or ct.icon == "lightning" then
                ct.icon = icon_utils.suggestIcon(plugin.title)
            end
            if not is_draft_tab(ct) then
                save_and_defer_navbar_refresh()
            end
            if touch_menu and touch_menu.updateItems then
                touch_menu:updateItems(1)
            end
        end, touch_menu)
    end

    local function addActionTab(touch_menu)
        if not ok_disp then return end
        local taken = {}
        if type(config.navbar.custom_tabs) == "table" then
            for _i, ct in ipairs(config.navbar.custom_tabs) do
                local lbl = (ct.label and ct.label ~= "") and ct.label or _("Custom")
                taken[lbl] = true
            end
        end
        local default_label
        if taken[_("Custom")] then
            local n = 2
            while taken[_("Custom") .. " " .. n] do n = n + 1 end
            default_label = _("Custom") .. " " .. n
        end
        local new_ct = {
            type = "action",
            label = default_label,
            label_auto = true,
            icon = "lightning",
            action = {},
        }
        local committed = false
        new_ct._zen_draft_commit = function()
            if committed or not (new_ct.action and next(new_ct.action)) then return end
            sync_ct_action_label(new_ct)
            commitCustomTab(new_ct)
            committed = true
        end
        openCustomTabSettings(touch_menu, new_ct)
    end

    local function addPluginTab(touch_menu)
        showPluginPicker(function(item)
            local plugin = item.plugin
            if not plugin then return end
            local new_ct = {
                type = "plugin",
                label = plugin.title,
                plugin_title = plugin.title,
                icon = icon_utils.suggestIcon(plugin.title),
                plugin = { key = plugin.key, method = plugin.method },
            }
            commitCustomTab(new_ct)
            openCustomTabSettings(touch_menu, new_ct)
        end, touch_menu)
    end

    local function chooseKoreaderMenuTab(ct, touch_menu)
        showKoreaderMenuPicker(function(item)
            ct.type = "koreader_menu"
            ct.koreader_menu = { id = item.id, title = item.title }
            if not ct.label or ct.label == "" or ct.label == _("KOReader menu") then
                ct.label = item.title
            end
            if not ct.icon or ct.icon == "zen_ui" or ct.icon == "lightning" then
                ct.icon = icon_utils.suggestIcon(item.title)
            end
            if not is_draft_tab(ct) then
                save_and_defer_navbar_refresh()
            end
            if touch_menu and touch_menu.updateItems then
                touch_menu:updateItems(1)
            end
        end, touch_menu)
    end

    local function addKoreaderMenuTab(touch_menu)
        showKoreaderMenuPicker(function(item)
            local new_ct = {
                type = "koreader_menu",
                label = item.title,
                icon = icon_utils.suggestIcon(item.title),
                koreader_menu = { id = item.id, title = item.title },
            }
            commitCustomTab(new_ct)
            openCustomTabSettings(touch_menu, new_ct)
        end, touch_menu)
    end

    addTagTab = function(touch_menu)
        showTagPicker(function(item)
            local ct = {
                type = "tag",
                tag = item.tag,
                label = item.tag,
                label_auto = true,
                icon = "tab_tags",
            }
            commitCustomTab(ct)
            openCustomTabSettings(touch_menu, ct)
        end, touch_menu)
    end

    addStatusTab = function(touch_menu, item)
        if not item then return end
        local ct = {
            type = "status",
            status = item.key,
            label = item.label,
            label_auto = true,
            icon = "library",
        }
        commitCustomTab(ct)
        openCustomTabSettings(touch_menu, ct)
    end

    local function addFolderTab(touch_menu)
        Destination.chooseFolder(function(path)
            local ct = {
                type = "folder",
                folder = path,
                label = Destination.folderLabel(path),
                label_auto = true,
                icon = "tab_folder",
            }
            commitCustomTab(ct)
            openCustomTabSettings(touch_menu, ct)
        end, {
            back_hold_callback = touch_menu and touch_menu.backToSettingsRoot,
        })
    end

    local function chooseFolderTab(ct, touch_menu)
        Destination.chooseFolder(function(path)
            local old_label = Destination.folderLabel(ct.folder)
            ct.folder = path
            if ct.label_auto == true or not ct.label or ct.label == ""
                    or ct.label == old_label then
                ct.label = Destination.folderLabel(path)
                ct.label_auto = true
            end
            save_and_defer_navbar_refresh()
            if touch_menu and touch_menu.updateItems then touch_menu:updateItems(1) end
        end, { path = ct.folder })
    end

    local function chooseTagTab(ct, touch_menu)
        showTagPicker(function(item)
            local old_tag = ct.tag
            ct.tag = item.tag
            if ct.label_auto == true or not ct.label or ct.label == "" or ct.label == old_tag then
                ct.label = item.tag
                ct.label_auto = true
            end
            if not is_draft_tab(ct) then
                save_and_defer_navbar_refresh()
            end
            if touch_menu and touch_menu.updateItems then
                touch_menu:updateItems(1)
            end
        end, touch_menu)
    end

    local function addQuickSettingTab(touch_menu)
        local controls = State.quick_settings
        if not controls or type(controls.getItems) ~= "function" then return end
        local picker_items = controls.getItems()
        if #picker_items == 0 then return end
        require("common/ui/zen_menu_picker"){
            title = _("Choose control"),
            items = picker_items,
            back_hold_callback = touch_menu and touch_menu.backToSettingsRoot,
            on_select = function(item)
                local ct = {
                    type = "quick_setting",
                    label = item.label,
                    icon = icon_utils.suggestIcon(item.label, nil, item.icon),
                    quick_setting_id = item.id,
                }
                commitCustomTab(ct)
                openCustomTabSettings(touch_menu, ct)
            end,
        }
    end

    local function chooseQuickSettingTab(ct, touch_menu)
        local controls = State.quick_settings
        if not controls or type(controls.getItems) ~= "function" then return end
        local picker_items = controls.getItems()
        if #picker_items == 0 then return end
        require("common/ui/zen_menu_picker"){
            title = _("Choose control"),
            items = picker_items,
            back_hold_callback = touch_menu and touch_menu.backToSettingsRoot,
            on_select = function(item)
                ct.quick_setting_id = item.id
                ct.label = item.label
                ct.icon = icon_utils.suggestIcon(item.label, nil, item.icon)
                save_and_defer_navbar_refresh()
                if touch_menu and touch_menu.updateItems then
                    touch_menu:updateItems(1)
                end
            end,
        }
    end

    local CUSTOM_TAB_ICONS
    local function getCustomTabIcons()
        if CUSTOM_TAB_ICONS then return CUSTOM_TAB_ICONS end
        CUSTOM_TAB_ICONS = icon_utils.getIconPickerList(icon_utils.PICKER_EXCLUDED)
        return CUSTOM_TAB_ICONS
    end

    local _icon_picker = require("modules/settings/zen_icon_picker")
    local function showTabIconPicker(ct, on_select)
        _icon_picker(getCustomTabIcons(), ct.icon, on_select)
    end

    build_ct_sub_items = function(ct)
        local items = {}

        if ct.type == "tag" then
            table.insert(items, IconItem.decorate({
                text_func = function()
                    return _("Tag") .. ": " .. (ct.tag or _("(none)"))
                end,
                keep_menu_open = true,
                callback = function(touch_menu)
                    chooseTagTab(ct, touch_menu)
                end,
            }, icons.keywords))
        elseif ct.type == "folder" then
            table.insert(items, IconItem.decorate({
                text_func = function()
                    return _("Folder") .. ": " .. Destination.folderLabel(ct.folder)
                end,
                keep_menu_open = true,
                callback = function(touch_menu)
                    chooseFolderTab(ct, touch_menu)
                end,
            }, icons.settings_folders))
        elseif ct.type == "quick_setting" then
            table.insert(items, IconItem.decorate({
                text_func = function()
                    return _("Control") .. ": " .. (ct.label or _("(none)"))
                end,
                keep_menu_open = true,
                callback = function(touch_menu)
                    chooseQuickSettingTab(ct, touch_menu)
                end,
            }, icons.settings_quick))
            local controls = State.quick_settings
            local settings_items = controls and controls.getSettingsItems
                and controls.getSettingsItems(ct.quick_setting_id)
            if settings_items and #settings_items > 0 then
                table.insert(items, IconItem.decorate({
                    text = _("Control settings"),
                    keep_menu_open = true,
                    sub_item_table = settings_items,
                }, icons.settings_quick))
            end
        elseif ct.type == "plugin" then
            table.insert(items, IconItem.decorate({
                text_func = function()
                    return _("Plugin") .. ": " .. (ct.plugin_title or ct.label or _("(none)"))
                end,
                keep_menu_open = true,
                callback = function(touch_menu)
                    choosePluginTab(ct, touch_menu)
                end,
            }, icons.plugin))
        elseif ct.type == "koreader_menu" then
            table.insert(items, IconItem.decorate({
                text_func = function()
                    local target = ct.koreader_menu
                    return _("KOReader menu") .. ": "
                        .. (type(target) == "table" and target.title or ct.label or _("(none)"))
                end,
                keep_menu_open = true,
                callback = function(touch_menu)
                    chooseKoreaderMenuTab(ct, touch_menu)
                end,
            }, icons.open_menu))
        elseif ct.type == "action" and ok_disp then
            local dispatch_items = {}
            local caller = {}
            DispatcherMenu.addSubMenu(Dispatcher, caller, dispatch_items, ct, "action")
            wrap_dispatch_callbacks(dispatch_items, caller, function(touch_menu)
                sync_ct_action_label(ct)
                if is_draft_tab(ct) then
                    ct._zen_draft_commit()
                else
                    save_and_defer_navbar_refresh()
                end
                if touch_menu and touch_menu.updateItems then
                    touch_menu:updateItems()
                end
            end)
            table.insert(items, IconItem.decorate({
                text_func = function()
                    if ct.action and next(ct.action) then
                        return _("Action") .. ": " .. Dispatcher:menuTextFunc(ct.action)
                    end
                    return _("Action") .. ": " .. _("(none)")
                end,
                keep_menu_open = true,
                sub_item_table = dispatch_items,
            }, icons.action))
        end

        table.insert(items, IconItem.decorate({
            text_func = function()
                return T(_("Icon: %1"),
                    icon_utils.getIconDisplayName(ct.icon or "zen_ui"))
            end,
            keep_menu_open = true,
            callback = function(tm)
                showTabIconPicker(ct, function(name)
                    ct.icon = name
                    if not is_draft_tab(ct) then
                        save_and_defer_navbar_refresh()
                    end
                    if tm and tm.updateItems then tm:updateItems(1) end
                end)
            end,
        }, icons.icon))

        table.insert(items, IconItem.decorate({
            text_func = function()
                local lbl = (ct.label and ct.label ~= "") and ct.label or _("(auto)")
                return _("Label") .. ": " .. lbl
            end,
            keep_menu_open = true,
            callback = function(touch_menu)
                local InputDialog = require("ui/widget/inputdialog")
                local dialog
                dialog = InputDialog:new{
                    title = _("Custom tab label"),
                    input = ct.label or "",
                    input_hint = ct.type == "action"
                        and _("Leave empty to use action title") or nil,
                    buttons = {{
                        { text = _("Cancel"), callback = function() UIManager:close(dialog) end },
                        {
                            text = _("Set"),
                            is_enter_default = true,
                            callback = function()
                                local txt = dialog:getInputText()
                                if txt and txt ~= "" then
                                    ct.label = txt
                                    ct.label_auto = false
                                elseif ct.type == "tag" or ct.type == "status"
                                        or ct.type == "folder" then
                                    ct.label = ct.type == "tag" and ct.tag
                                        or ct.type == "status"
                                            and ButtonModel.statusLabel(ct.status)
                                        or Destination.folderLabel(ct.folder)
                                    ct.label_auto = true
                                else
                                    ct.label = nil
                                    ct.label_auto = true
                                    sync_ct_action_label(ct)
                                end
                                UIManager:close(dialog)
                                if not is_draft_tab(ct) then
                                    save_and_defer_navbar_refresh()
                                end
                                if touch_menu and touch_menu.updateItems then
                                    touch_menu:updateItems(1)
                                end
                            end,
                        },
                    }},
                }
                UIManager:show(dialog)
            end,
        }, icons.label))

        table.insert(items, IconItem.decorate({
            text = _("Delete"),
            separator = true,
            keep_menu_open = true,
            callback = function(touch_menu)
                if is_draft_tab(ct) then
                    if touch_menu then touch_menu:backToUpperMenu() end
                    return
                end
                local ConfirmBox = require("ui/widget/confirmbox")
                local function remove()
                    local cts = config.navbar.custom_tabs
                    for i, item in ipairs(cts) do
                        if item.id == ct.id then
                            table.remove(cts, i)
                            break
                        end
                    end
                    config.navbar.show_tabs[ct.id] = nil
                    local new_order = {}
                    for _i, id in ipairs(config.navbar.tab_order) do
                        if id ~= ct.id then new_order[#new_order + 1] = id end
                    end
                    config.navbar.tab_order = new_order
                    save_and_defer_navbar_refresh()
                    if touch_menu then touch_menu:backToUpperMenu() end
                end
                UIManager:show(ConfirmBox:new{
                    text = _("Delete this tab?"),
                    ok_text = _("Delete"),
                    ok_callback = remove,
                })
            end,
        }, icons.delete))

        return items
    end

    pctx.get_ct_label = get_ct_label
    pctx.build_ct_sub_items = build_ct_sub_items
    pctx.showTabIconPicker = showTabIconPicker
    pctx.addBuiltinTab = addBuiltinTab
    pctx.addActionTab = addActionTab
    pctx.addFolderTab = addFolderTab
    pctx.addTagTab = addTagTab
    pctx.addQuickSettingTab = addQuickSettingTab
    pctx.addPluginTab = addPluginTab
    pctx.addKoreaderMenuTab = addKoreaderMenuTab
end
