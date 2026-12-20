-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Controls settings part: adding folder, tag, action, control, plugin and menu buttons.
return function(pctx, ctx)
    local _ = require("gettext")
    local UIManager = require("ui/uimanager")
    local NativeMenu = require("modules/interface/app_launcher/native_menu")
    local PluginScan = require("modules/interface/app_launcher/plugin_scan")
    local DispatcherMenu = require("common/core/dispatcher_menu")
    local icon_utils = require("common/ui/icons/icon_utils")
    local Destination = require("common/ui/library_destination")
    local config = ctx.config
    local quick_button_custom_by_id = pctx.quick_button_custom_by_id
    local quick_button_label_by_id, quick_button_key_set = pctx.quick_button_label_by_id, pctx.quick_button_key_set
    local countEnabledButtons, quick_buttons_max = pctx.countEnabledButtons, pctx.quick_buttons_max
    local ensureButtonOrder = pctx.ensureButtonOrder
    local save_and_apply_quick_settings, ok_disp = pctx.save_and_apply_quick_settings, pctx.ok_disp
    local quick_button_items = pctx.quick_button_items

    local function wrap_dispatch_callbacks(items, caller, on_update)
        DispatcherMenu.wrap(items, caller, on_update, "_zen_qs_dispatch")
    end

    local function commitDestinationButton(cb, touch_menu)
        local cbs = config.quick_settings.custom_buttons
        if type(cbs) ~= "table" then
            config.quick_settings.custom_buttons = {}
            cbs = config.quick_settings.custom_buttons
        end
        config.quick_settings.next_custom_id =
            (config.quick_settings.next_custom_id or 0) + 1
        cb.id = "cb_" .. config.quick_settings.next_custom_id
        table.insert(cbs, cb)
        quick_button_custom_by_id[cb.id] = cb
        quick_button_label_by_id[cb.id] = pctx.get_cb_label(cb)
        quick_button_key_set[cb.id] = true
        config.quick_settings.show_buttons[cb.id] = countEnabledButtons() < quick_buttons_max
        ensureButtonOrder(cb.id)
        save_and_apply_quick_settings()
        if touch_menu and pctx.build_cb_sub_items then
            table.insert(touch_menu.item_table_stack, touch_menu.item_table)
            touch_menu.parent_id = nil
            touch_menu.item_table = pctx.build_cb_sub_items(cb)
            touch_menu:updateItems(1)
        end
    end

    local function addFolderButton(touch_menu)
        Destination.chooseFolder(function(path)
            local label = Destination.folderLabel(path)
            commitDestinationButton({
                type = "folder",
                folder = path,
                label = label,
                label_auto = true,
                icon = icon_utils.suggestIcon(label, nil, "folder"),
            }, touch_menu)
        end)
    end

    local function addTagButton(touch_menu)
        Destination.chooseTag(function(tag)
            commitDestinationButton({
                type = "tag",
                tag = tag,
                label = tag,
                label_auto = true,
                icon = icon_utils.suggestIcon(tag, nil, "tab_tags"),
            }, touch_menu)
        end)
    end

    local function addActionButton(touch_menu)
        if not ok_disp then return end
        local cbs = config.quick_settings.custom_buttons
        if type(cbs) ~= "table" then
            config.quick_settings.custom_buttons = {}
            cbs = config.quick_settings.custom_buttons
        end
        local taken = {}
        for _i, b in ipairs(cbs) do
            local lbl = (b.label and b.label ~= "") and b.label or _("Custom")
            taken[lbl] = true
        end
        local default_label
        if taken[_("Custom")] then
            local n = 2
            while taken[_("Custom") .. " " .. n] do n = n + 1 end
            default_label = _("Custom") .. " " .. n
        end
        local new_cb = {
            type   = "action",
            label  = default_label,
            label_auto = true,
            icon   = "lightning",
            action = {},
        }
        local committed = false
        local function commit()
            if committed or not (new_cb.action and next(new_cb.action)) then return end
            config.quick_settings.next_custom_id =
                (config.quick_settings.next_custom_id or 0) + 1
            new_cb.id = "cb_" .. config.quick_settings.next_custom_id
            new_cb._zen_draft_commit = nil
            table.insert(cbs, new_cb)
            quick_button_custom_by_id[new_cb.id] = new_cb
            quick_button_label_by_id[new_cb.id] = pctx.get_cb_label(new_cb)
            quick_button_key_set[new_cb.id] = true
            config.quick_settings.show_buttons[new_cb.id] = countEnabledButtons() < quick_buttons_max
            ensureButtonOrder(new_cb.id)
            save_and_apply_quick_settings()
            committed = true
        end
        new_cb._zen_draft_commit = commit
        if touch_menu then
            table.insert(touch_menu.item_table_stack, touch_menu.item_table)
            touch_menu.parent_id = nil
            touch_menu.item_table = pctx.build_cb_sub_items(new_cb)
            touch_menu:updateItems(1)
        end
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
        local show_menu_picker = require("common/ui/zen_menu_picker")
        show_menu_picker{
            title = _("Choose plugin menu"),
            items = picker_items,
            on_select = on_select,
            back_hold_callback = touch_menu and touch_menu.backToSettingsRoot,
        }
    end

    local function showKoreaderMenuPicker(on_select, touch_menu)
        local found = NativeMenu.scan("active")
        if #found == 0 then
            local InfoMessage = require("ui/widget/infomessage")
            UIManager:show(InfoMessage:new{ text = _("No KOReader submenus found") })
            return
        end
        require("common/ui/zen_menu_picker"){
            title = _("Choose KOReader menu"),
            items = found,
            on_select = on_select,
            back_hold_callback = touch_menu and touch_menu.backToSettingsRoot,
        }
    end

    local function addControlButton(touch_menu)
        local selected = {}
        for _i, id in ipairs(config.quick_settings.button_order) do
            selected[id] = true
        end
        local picker_items = {}
        for _i, item in ipairs(quick_button_items) do
            if not selected[item.key] then
                picker_items[#picker_items + 1] = { id = item.key, text = item.text }
            end
        end
        if #picker_items == 0 then return end
        require("common/ui/zen_menu_picker"){
            title = _("Choose control"),
            items = picker_items,
            back_hold_callback = touch_menu and touch_menu.backToSettingsRoot,
            on_select = function(item)
                ensureButtonOrder(item.id)
                config.quick_settings.show_buttons[item.id] = countEnabledButtons() < quick_buttons_max
                save_and_apply_quick_settings()
                if touch_menu and touch_menu.backToUpperMenu then
                    touch_menu:backToUpperMenu()
                end
            end,
        }
    end

    local function choosePluginButton(cb, touch_menu, open_settings)
        showPluginPicker(function(item)
            local plugin = item.plugin
            if not plugin then return end
            cb.type = "plugin"
            cb.plugin_title = plugin.title
            cb.plugin = { key = plugin.key, method = plugin.method }
            if not cb.label or cb.label == "" or cb.label == _("Plugin") then
                cb.label = plugin.title
            end
            quick_button_label_by_id[cb.id] = pctx.get_cb_label(cb)
            save_and_apply_quick_settings()
            if touch_menu and pctx.build_cb_sub_items and open_settings then
                local sub_items = pctx.build_cb_sub_items(cb)
                if #sub_items > 0 then
                    table.insert(touch_menu.item_table_stack, touch_menu.item_table)
                    touch_menu.parent_id = nil
                    touch_menu.item_table = sub_items
                    touch_menu:updateItems(1)
                end
            elseif touch_menu and touch_menu.updateItems then
                touch_menu:updateItems(1)
            end
        end, touch_menu)
    end

    local function addPluginButton(touch_menu)
        showPluginPicker(function(item)
            local plugin = item.plugin
            if not plugin then return end
            local cbs = config.quick_settings.custom_buttons
            if type(cbs) ~= "table" then
                config.quick_settings.custom_buttons = {}
                cbs = config.quick_settings.custom_buttons
            end
            config.quick_settings.next_custom_id =
                (config.quick_settings.next_custom_id or 0) + 1
            local new_cb = {
                id           = "cb_" .. config.quick_settings.next_custom_id,
                type         = "plugin",
                label        = plugin.title,
                plugin_title = plugin.title,
                icon         = icon_utils.suggestIcon(plugin.title),
                plugin       = { key = plugin.key, method = plugin.method },
            }
            table.insert(cbs, new_cb)
            quick_button_custom_by_id[new_cb.id] = new_cb
            quick_button_label_by_id[new_cb.id] = pctx.get_cb_label(new_cb)
            quick_button_key_set[new_cb.id] = true
            config.quick_settings.show_buttons[new_cb.id] = countEnabledButtons() < quick_buttons_max
            ensureButtonOrder(new_cb.id)
            save_and_apply_quick_settings()
            if touch_menu and pctx.build_cb_sub_items then
                local sub_items = pctx.build_cb_sub_items(new_cb)
                if #sub_items > 0 then
                    table.insert(touch_menu.item_table_stack, touch_menu.item_table)
                    touch_menu.parent_id = nil
                    touch_menu.item_table = sub_items
                    touch_menu:updateItems(1)
                end
            end
        end, touch_menu)
    end

    local function chooseKoreaderMenuButton(cb, touch_menu, open_settings)
        showKoreaderMenuPicker(function(item)
            cb.type = "koreader_menu"
            cb.koreader_menu = { id = item.id, title = item.title }
            if not cb.label or cb.label == "" or cb.label == _("KOReader menu") then
                cb.label = item.title
            end
            cb.icon = icon_utils.suggestIcon(item.title)
            quick_button_label_by_id[cb.id] = pctx.get_cb_label(cb)
            save_and_apply_quick_settings()
            if touch_menu and pctx.build_cb_sub_items and open_settings then
                local sub_items = pctx.build_cb_sub_items(cb)
                if #sub_items > 0 then
                    table.insert(touch_menu.item_table_stack, touch_menu.item_table)
                    touch_menu.parent_id = nil
                    touch_menu.item_table = sub_items
                    touch_menu:updateItems(1)
                end
            elseif touch_menu and touch_menu.updateItems then
                touch_menu:updateItems(1)
            end
        end, touch_menu)
    end

    local function addKoreaderMenuButton(touch_menu)
        showKoreaderMenuPicker(function(item)
            local cbs = config.quick_settings.custom_buttons
            if type(cbs) ~= "table" then
                config.quick_settings.custom_buttons = {}
                cbs = config.quick_settings.custom_buttons
            end
            config.quick_settings.next_custom_id =
                (config.quick_settings.next_custom_id or 0) + 1
            local new_cb = {
                id = "cb_" .. config.quick_settings.next_custom_id,
                type = "koreader_menu",
                label = item.title,
                icon = icon_utils.suggestIcon(item.title),
                koreader_menu = { id = item.id, title = item.title },
            }
            table.insert(cbs, new_cb)
            quick_button_custom_by_id[new_cb.id] = new_cb
            quick_button_label_by_id[new_cb.id] = pctx.get_cb_label(new_cb)
            quick_button_key_set[new_cb.id] = true
            config.quick_settings.show_buttons[new_cb.id] = countEnabledButtons() < quick_buttons_max
            ensureButtonOrder(new_cb.id)
            save_and_apply_quick_settings()
            if touch_menu and pctx.build_cb_sub_items then
                local sub_items = pctx.build_cb_sub_items(new_cb)
                if #sub_items > 0 then
                    table.insert(touch_menu.item_table_stack, touch_menu.item_table)
                    touch_menu.parent_id = nil
                    touch_menu.item_table = sub_items
                    touch_menu:updateItems(1)
                end
            end
        end, touch_menu)
    end

    pctx.wrap_dispatch_callbacks, pctx.addFolderButton = wrap_dispatch_callbacks, addFolderButton
    pctx.addTagButton, pctx.addActionButton, pctx.addControlButton = addTagButton, addActionButton, addControlButton
    pctx.choosePluginButton, pctx.addPluginButton = choosePluginButton, addPluginButton
    pctx.chooseKoreaderMenuButton, pctx.addKoreaderMenuButton = chooseKoreaderMenuButton, addKoreaderMenuButton
end
