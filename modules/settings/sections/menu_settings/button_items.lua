-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Controls settings part: each button's own rows, labels and icon picker.
return function(pctx, ctx)
    local _ = require("gettext")
    local T = require("ffi/util").template
    local UIManager = require("ui/uimanager")
    local icons = require("common/ui/icons/inline_icon_map")
    local IconItem = require("common/ui/icon_menu_item")
    local ActionFilter = require("modules/interface/app_launcher/action_filter")
    local DispatcherMenu = require("common/core/dispatcher_menu")
    local icon_utils = require("common/ui/icons/icon_utils")
    local zen_utils = require("common/core/utils")
    local Destination = require("common/ui/library_destination")
    local ok_disp, Dispatcher, is_draft_button = pctx.ok_disp, pctx.Dispatcher, pctx.is_draft_button
    local save_and_apply_quick_settings = pctx.save_and_apply_quick_settings
    local choosePluginButton, chooseKoreaderMenuButton = pctx.choosePluginButton, pctx.chooseKoreaderMenuButton
    local quick_button_label_by_id = pctx.quick_button_label_by_id
    local wrap_dispatch_callbacks = pctx.wrap_dispatch_callbacks
    local quick_button_custom_by_id, quick_button_key_set = pctx.quick_button_custom_by_id, pctx.quick_button_key_set
    local buildRotateButtonSubItems = pctx.buildRotateButtonSubItems
    local buildScreenshotButtonSubItems = pctx.buildScreenshotButtonSubItems
    local buildTailscaleButtonSubItems, tab_buttons = pctx.buildTailscaleButtonSubItems, pctx.tab_buttons
    local tabButtonToggle, getControlIcon = pctx.tabButtonToggle, pctx.getControlIcon
    local getZenSettingsLabel, getLauncherLabel = pctx.getZenSettingsLabel, pctx.getLauncherLabel
    local getAutorotateLabel = pctx.getAutorotateLabel
    local config, zen_plugin = ctx.config, ctx.plugin

    local build_cb_sub_items
    local build_control_sub_items
    local get_cb_label
    local sync_cb_action_label

    -- Icon list: plugin icons + KOReader user/built-in icons.
    local CUSTOM_BUTTON_ICONS
    local function getCustomButtonIcons()
        if CUSTOM_BUTTON_ICONS then return CUSTOM_BUTTON_ICONS end
        CUSTOM_BUTTON_ICONS = icon_utils.getIconPickerList(icon_utils.PICKER_EXCLUDED)
        return CUSTOM_BUTTON_ICONS
    end

    local _icon_picker = require("modules/settings/zen_icon_picker")
    local function showIconPickerDialog(cb, on_select)
        _icon_picker(getCustomButtonIcons(), cb.icon, on_select)
    end

    get_cb_label = function(cb)
        if cb.label and cb.label ~= "" then return cb.label end
        if cb.type == "plugin" then
            return cb.plugin_title or _("Plugin")
        end
        if cb.type == "folder" then
            return Destination.folderLabel(cb.folder)
        end
        if cb.type == "tag" then
            return cb.tag or _("Tag")
        end
        if cb.type == "koreader_menu" then
            return cb.koreader_menu and cb.koreader_menu.title or _("KOReader menu")
        end
        if ok_disp and cb.action and next(cb.action) then
            local t = Dispatcher:menuTextFunc(cb.action)
            if t ~= _("Nothing") then return zen_utils.stripZenPrefix(t) end
        end
        return _("Custom")
    end

    sync_cb_action_label = function(cb)
        if cb.type ~= "action" then return end
        local current = cb.label or ""
        local custom_prefix = _("Custom") .. " "
        local is_legacy_auto_label = current == _("Custom")
            or current == _("Action")
            or (current:sub(1, #custom_prefix) == custom_prefix
                and tonumber(current:sub(#custom_prefix + 1)) ~= nil)
        if cb.label_auto == true or current == "" or is_legacy_auto_label then
            cb.label = get_cb_label({
                type = cb.type,
                action = cb.action,
                label = nil,
            })
            cb.label_auto = true
        end
        if cb.icon == "lightning" then
            cb.icon = icon_utils.suggestIcon(cb.label, true)
        end
    end

    local function readerActionItem(id, cb)
        local function isReaderAction()
            if cb then return ActionFilter.is_reader_entry(Dispatcher, cb) end
            return (config.quick_settings.reader_actions or {})[id] == true
        end
        return IconItem.decorate({
            text = _("Reader action"),
            help_text = _("When enabled, this action is hidden in the library."),
            checked_func = isReaderAction,
            callback = function(touch_menu)
                local reader_action = not isReaderAction()
                if cb then
                    cb.reader_action = reader_action
                else
                    config.quick_settings.reader_actions = config.quick_settings.reader_actions or {}
                    config.quick_settings.reader_actions[id] = reader_action
                end
                if not is_draft_button(cb) then save_and_apply_quick_settings() end
                if touch_menu and touch_menu.updateItems then touch_menu:updateItems(1) end
            end,
        }, icons.settings_reader)
    end

    build_cb_sub_items = function(cb)
        local items = {}

        if cb.type == "plugin" then
            table.insert(items, IconItem.decorate({
                text_func = function()
                    return _("Plugin") .. ": " .. (cb.plugin_title or cb.label or _("(none)"))
                end,
                keep_menu_open = true,
                callback = function(touch_menu)
                    choosePluginButton(cb, touch_menu, false)
                end,
            }, icons.plugin))
        elseif cb.type == "koreader_menu" then
            table.insert(items, IconItem.decorate({
                text_func = function()
                    local target = cb.koreader_menu
                    return _("KOReader menu") .. ": "
                        .. (type(target) == "table" and target.title or cb.label or _("(none)"))
                end,
                keep_menu_open = true,
                callback = function(touch_menu)
                    chooseKoreaderMenuButton(cb, touch_menu, false)
                end,
            }, icons.open_menu))
        elseif cb.type == "folder" then
            table.insert(items, IconItem.decorate({
                text_func = function()
                    return _("Folder") .. ": " .. Destination.folderLabel(cb.folder)
                end,
                keep_menu_open = true,
                callback = function(touch_menu)
                    Destination.chooseFolder(function(path)
                        local old_label = Destination.folderLabel(cb.folder)
                        cb.folder = path
                        if cb.label_auto == true or not cb.label or cb.label == ""
                                or cb.label == old_label then
                            cb.label = Destination.folderLabel(path)
                            cb.label_auto = true
                        end
                        quick_button_label_by_id[cb.id] = get_cb_label(cb)
                        save_and_apply_quick_settings()
                        if touch_menu then touch_menu:updateItems(1) end
                    end, { path = cb.folder })
                end,
            }, icons.settings_folders))
        elseif cb.type == "tag" then
            table.insert(items, IconItem.decorate({
                text_func = function()
                    return _("Tag") .. ": " .. (cb.tag or _("(none)"))
                end,
                keep_menu_open = true,
                callback = function(touch_menu)
                    Destination.chooseTag(function(tag)
                        local old_tag = cb.tag
                        cb.tag = tag
                        if cb.label_auto == true or not cb.label or cb.label == ""
                                or cb.label == old_tag then
                            cb.label = tag
                            cb.label_auto = true
                        end
                        quick_button_label_by_id[cb.id] = get_cb_label(cb)
                        save_and_apply_quick_settings()
                        if touch_menu then touch_menu:updateItems(1) end
                    end)
                end,
            }, icons.keywords))
        elseif ok_disp then
            -- Action picker via Dispatcher submenu
            local dispatch_items = {}
            local caller = {}
            DispatcherMenu.addSubMenu(Dispatcher, caller, dispatch_items, cb, "action")
            wrap_dispatch_callbacks(dispatch_items, caller, function(touch_menu)
                sync_cb_action_label(cb)
                if is_draft_button(cb) then
                    cb._zen_draft_commit()
                else
                    quick_button_label_by_id[cb.id] = get_cb_label(cb)
                    save_and_apply_quick_settings()
                end
                if touch_menu and touch_menu.updateItems then
                    touch_menu:updateItems()
                end
            end)
            table.insert(items, IconItem.decorate({
                zen_id = "action",
                text_func = function()
                    if cb.action and next(cb.action) then
                        return _("Action") .. ": " .. Dispatcher:menuTextFunc(cb.action)
                    end
                    return _("Action") .. ": " .. _("(none)")
                end,
                keep_menu_open = true,
                sub_item_table = dispatch_items,
            }, icons.action))
        end

        -- Icon picker
        table.insert(items, IconItem.decorate({
            text_func = function()
                return T(_("Icon: %1"),
                    icon_utils.getIconDisplayName(cb.icon or "zen_ui"))
            end,
            keep_menu_open = true,
            callback = function(tm)
                showIconPickerDialog(cb, function(name)
                    cb.icon = name
                    if not is_draft_button(cb) then
                        save_and_apply_quick_settings()
                    end
                    -- Refresh the submenu so text_func re-reads cb.icon.
                    if tm and tm.updateItems then tm:updateItems(1) end
                end)
            end,
        }, icons.icon))

        -- Optional label override
        table.insert(items, IconItem.decorate({
            text_func = function()
                local lbl = (cb.label and cb.label ~= "") and cb.label or _("(auto)")
                return _("Label") .. ": " .. lbl
            end,
            keep_menu_open = true,
            callback = function(touch_menu)
                local InputDialog = require("ui/widget/inputdialog")
                local dialog
                dialog = InputDialog:new{
                    title = _("Custom button label"),
                    input = cb.label or "",
                    input_hint = cb.type == "action"
                        and _("Leave empty to use action title") or nil,
                    buttons = {{
                        { text = _("Cancel"), callback = function() UIManager:close(dialog) end },
                        {
                            text = _("Set"),
                            is_enter_default = true,
                            callback = function()
                                local txt = dialog:getInputText()
                                if txt and txt ~= "" then
                                    cb.label = txt
                                    cb.label_auto = false
                                else
                                    cb.label = cb.type == "folder"
                                        and Destination.folderLabel(cb.folder)
                                        or cb.type == "tag" and cb.tag or nil
                                    cb.label_auto = true
                                    sync_cb_action_label(cb)
                                end
                                UIManager:close(dialog)
                                if not is_draft_button(cb) then
                                    quick_button_label_by_id[cb.id] = get_cb_label(cb)
                                    save_and_apply_quick_settings()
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

        table.insert(items, readerActionItem(cb.id, cb))

        -- Delete button
        table.insert(items, IconItem.decorate({
            text = _("Delete"),
            separator = true,
            keep_menu_open = true,
            callback = function(touch_menu)
                if is_draft_button(cb) then
                    if touch_menu then touch_menu:backToUpperMenu() end
                    return
                end
                local ConfirmBox = require("ui/widget/confirmbox")
                local function remove()
                    local cbs = config.quick_settings.custom_buttons
                    for i, item in ipairs(cbs) do
                        if item.id == cb.id then
                            table.remove(cbs, i)
                            break
                        end
                    end
                    quick_button_custom_by_id[cb.id] = nil
                    quick_button_label_by_id[cb.id] = nil
                    quick_button_key_set[cb.id] = nil
                    config.quick_settings.show_buttons[cb.id] = nil
                    local new_order = {}
                    for _i, id in ipairs(config.quick_settings.button_order) do
                        if id ~= cb.id then table.insert(new_order, id) end
                    end
                    config.quick_settings.button_order = new_order
                    save_and_apply_quick_settings()
                    if touch_menu then touch_menu:backToUpperMenu() end
                end
                UIManager:show(ConfirmBox:new{
                    text = _("Delete this button?"),
                    ok_text = _("Delete"),
                    ok_callback = remove,
                })
            end,
        }, icons.delete))

        return items
    end

    build_control_sub_items = function(id)
        local items = id == "rotate" and buildRotateButtonSubItems()
            or id == "screenshot" and buildScreenshotButtonSubItems()
            or id == "incognito" and require("modules/system/incognito_mode").timeoutMenuItems(zen_plugin)
            or id == "tailscale" and buildTailscaleButtonSubItems()
            or tab_buttons[id] and { tabButtonToggle(id) }
            or {}
        items[#items + 1] = IconItem.decorate({
            text_func = function()
                local icon = getControlIcon(id)
                return T(_("Icon: %1"), icon and icon_utils.getIconDisplayName(icon) or _("Default"))
            end,
            keep_menu_open = true,
            callback = function(touch_menu)
                showIconPickerDialog({ icon = getControlIcon(id) }, function(name)
                    config.quick_settings[id .. "_icon"] = name
                    save_and_apply_quick_settings()
                    if touch_menu and touch_menu.updateItems then touch_menu:updateItems(1) end
                end)
            end,
        }, icons.icon)
        if id == "gyro" or id == "zen_settings" or id == "launcher" then
            local is_zen_settings = id == "zen_settings"
            local is_launcher = id == "launcher"
            local get_label = is_zen_settings and getZenSettingsLabel
                or is_launcher and getLauncherLabel or getAutorotateLabel
            local label_key = id .. "_label"
            items[#items + 1] = IconItem.decorate({
                text_func = function()
                    return _("Label") .. ": " .. get_label()
                end,
                keep_menu_open = true,
                callback = function(touch_menu)
                    local InputDialog = require("ui/widget/inputdialog")
                    local dialog
                    dialog = InputDialog:new{
                        title = is_zen_settings and _("Settings")
                            or is_launcher and _("Launcher") or _("Autorotate"),
                        input = config.quick_settings[label_key] or "",
                        buttons = {{
                            { text = _("Cancel"), callback = function() UIManager:close(dialog) end },
                            {
                                text = _("Set"),
                                is_enter_default = true,
                                callback = function()
                                    local label = dialog:getInputText()
                                    config.quick_settings[label_key] = label or ""
                                    quick_button_label_by_id[id] = get_label()
                                    UIManager:close(dialog)
                                    save_and_apply_quick_settings()
                                    if touch_menu and touch_menu.updateItems then
                                        touch_menu:updateItems(1)
                                    end
                                end,
                            },
                        }},
                    }
                    UIManager:show(dialog)
                end,
            }, icons.label)
        end
        items[#items + 1] = readerActionItem(id)
        if id ~= "zen_settings" then
            items[#items + 1] = IconItem.decorate({
                text = _("Delete"),
                separator = true,
                callback = function(touch_menu)
                    local ConfirmBox = require("ui/widget/confirmbox")
                    UIManager:show(ConfirmBox:new{
                        text = _("Delete this control?"),
                        ok_text = _("Delete"),
                        ok_callback = function()
                            local new_order = {}
                            for _i, saved_id in ipairs(config.quick_settings.button_order) do
                                if saved_id ~= id then
                                    new_order[#new_order + 1] = saved_id
                                end
                            end
                            config.quick_settings.button_order = new_order
                            config.quick_settings.show_buttons[id] = false
                            save_and_apply_quick_settings()
                            if touch_menu then touch_menu:backToUpperMenu() end
                        end,
                    })
                end,
            }, icons.delete)
        end
        return items
    end

    pctx.build_cb_sub_items, pctx.build_control_sub_items = build_cb_sub_items, build_control_sub_items
    pctx.get_cb_label = get_cb_label
end
