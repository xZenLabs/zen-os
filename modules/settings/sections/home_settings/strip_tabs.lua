-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Home settings part: the book strip's Controls tabs, their arrange list and add menu.
return function(pctx, ctx)
    local _ = require("gettext")
    local UIManager = require("ui/uimanager")
    local HomePresets = require("modules/library/home/presets")
    local author_sort = require("common/books/author_sort")
    local icons = require("common/ui/icons/inline_icon_map")
    local plugin_root = require("common/core/plugin_root")
    local IconItem = require("common/ui/icon_menu_item")
    local ButtonModel = require("common/ui/nav_button_model")
    local DispatcherMenu = require("common/core/dispatcher_menu")
    local NativeMenu = require("modules/interface/app_launcher/native_menu")
    local PluginScan = require("modules/interface/app_launcher/plugin_scan")
    local OptionalProvider = require("common/core/optional_provider")
    local State = require("common/core/state")
    local Items = require("modules/settings/items")
    local config = ctx.config
    local save_home = pctx.save_home
    local set_authors_collate = pctx.set_authors_collate
    local path_label = pctx.path_label
    local choose_tag = pctx.choose_tag
    local choose_folder = pctx.choose_folder

    local function tbr_order_item()
        return IconItem.decorate({
            text = _("Order"),
            _zen_settings_submenu = true,
            keep_menu_open = true,
            callback = function(touchmenu_instance)
                require("common/books/tbr_index").showOrder({
                    plugin = ctx.plugin,
                    settings_resume = touchmenu_instance
                        and touchmenu_instance._zen_settings_resume,
                    on_change = ctx.settings_apply
                        and ctx.settings_apply.refresh_tbr_on_menu_close,
                })
            end,
        }, icons.sort)
    end

    local function authors_sort_item()
        local items = {}
        for _i, option in ipairs(author_sort.options(_)) do
            local collate = option.key
            items[#items + 1] = {
                text = option.text,
                radio = true,
                checked_func = function()
                    local group_view = type(config.group_view) == "table"
                        and config.group_view or {}
                    return author_sort.normalize(group_view.authors_collate) == collate
                end,
                callback = function() set_authors_collate(collate) end,
            }
        end
        return {
            text_func = function()
                local group_view = type(config.group_view) == "table"
                    and config.group_view or {}
                local mode = author_sort.normalize(group_view.authors_collate)
                local label = mode == "authors_last" and _("Last name")
                    or mode == "count" and _("Book count") or _("First name")
                return _("Sort by") .. ": " .. label
            end,
            sub_item_table = items,
        }
    end

    local function edit_strip_label(controls, entry, touchmenu_instance)
        local InputDialog = require("ui/widget/inputdialog")
        local dialog
        dialog = InputDialog:new{
            title = _("Custom tab label"),
            input = ButtonModel.label(controls, entry),
            buttons = {{
                { text = _("Cancel"), callback = function() UIManager:close(dialog) end },
                {
                    text = _("Set"),
                    is_enter_default = true,
                    callback = function()
                        local label = dialog:getInputText()
                        if entry.id:sub(1, 3) == "hs_" then
                            entry.label, entry.label_auto = label, nil
                        else
                            controls.labels[entry.id] = label
                        end
                        UIManager:close(dialog)
                        save_home("reinit")
                        if touchmenu_instance then touchmenu_instance:updateItems() end
                    end,
                },
            }},
        }
        UIManager:show(dialog)
    end

    local function count_strip_buttons(controls)
        local count = 0
        for _i, id in ipairs(controls.order) do
            if controls.show_buttons[id] == true then count = count + 1 end
        end
        return count
    end

    local function clear_strip_memory_for_control(id)
        local memory = type(pctx.dcfg.strip_memory) == "table" and pctx.dcfg.strip_memory or nil
        if memory and memory.active_id == id then pctx.dcfg.strip_memory = nil end
    end

    local function kindle_folder_item()
        return Items.toggle{
            text = _("Hide Kindle Library folder"),
            cfg = Items.field(config, "kindle"), key = "hide_library_folder",
            on_change = function()
                local plugin = ctx.plugin
                if plugin and type(plugin.saveConfig) == "function" then
                    plugin:saveConfig()
                end
                if ctx.settings_apply
                        and ctx.settings_apply.reinit_filemanager_on_menu_close then
                    ctx.settings_apply.reinit_filemanager_on_menu_close()
                end
            end,
        }
    end

    local function remove_strip_button(controls, id)
        for i, entry in ipairs(controls.custom_buttons) do
            if entry.id == id then table.remove(controls.custom_buttons, i); break end
        end
        controls.show_buttons[id] = nil
        local order = {}
        for _i, ordered_id in ipairs(controls.order) do
            if ordered_id ~= id then order[#order + 1] = ordered_id end
        end
        controls.order = order
        clear_strip_memory_for_control(id)
    end

    local function reset_strip_tabs(mcfg)
        local defaults = ctx.strip_controls_defaults
            and require("common/core/utils").deepcopy(ctx.strip_controls_defaults)
            or HomePresets.defaultHomePage().modules.strip.controls
        local controls = mcfg.controls
        for _i, entry in ipairs(controls.custom_buttons) do
            if type(entry) == "table" and type(entry.id) == "string"
                    and entry.id ~= "" and defaults.show_buttons[entry.id] == nil then
                defaults.order[#defaults.order + 1] = entry.id
                defaults.show_buttons[entry.id] = false
            end
        end
        controls.labels = defaults.labels
        controls.order = defaults.order
        controls.show_buttons = defaults.show_buttons
        pctx.dcfg.strip_memory = nil
        save_home("reinit")
    end

    local commit_strip_button

    local function add_strip_builtin(controls, touchmenu_instance)
        if count_strip_buttons(controls) >= 7 then
            local InfoMessage = require("ui/widget/infomessage")
            UIManager:show(InfoMessage:new{ text = _("Maximum 7 tabs allowed") })
            return
        end
        local selected = {}
        for _i, id in ipairs(controls.order) do selected[id] = true end
        local items = {}
        for _i, entry in ipairs(ButtonModel.builtins()) do
            if not selected[entry.id]
                    and (type(ButtonModel.isAvailable) ~= "function"
                        or ButtonModel.isAvailable(entry)) then
                items[#items + 1] = {
                    text = entry.id == "tags" and _("All tags") or entry.label,
                    entry = entry,
                }
            end
        end
        for _i, entry in ipairs(ctx.strip_controls_defaults and ctx.strip_controls_defaults.custom_buttons or {}) do
            if not selected[entry.id] then
                items[#items + 1] = { text = entry.label, entry = entry }
            end
        end
        local selected_status = {}
        for _i, entry in ipairs(controls.custom_buttons) do
            if selected[entry.id] and entry.type == "status" then
                selected_status[entry.status] = true
            end
        end
        for _i, status in ipairs(ButtonModel.statuses()) do
            if not selected_status[status.key] then
                items[#items + 1] = { text = status.label, status = status }
            end
        end
        table.sort(items, function(a, b) return a.text < b.text end)
        if #items == 0 then return end
        require("common/ui/zen_menu_picker"){
            title = _("Choose tab"),
            items = items,
            on_select = function(item)
                if item and item.status then
                    if commit_strip_button(controls, {
                        type = "status",
                        status = item.status.key,
                        label = item.status.label,
                    }) and touchmenu_instance and touchmenu_instance.backToUpperMenu then
                        touchmenu_instance:backToUpperMenu()
                    end
                    return
                end
                local entry = item and item.entry
                if not entry or count_strip_buttons(controls) >= 7 then return end
                if entry.type == "custom_source" and not ButtonModel.find(controls, entry.id) then
                    controls.custom_buttons[#controls.custom_buttons + 1] = require("common/core/utils").deepcopy(entry)
                end
                controls.order[#controls.order + 1] = entry.id
                controls.show_buttons[entry.id] = true
                save_home("reinit")
                if touchmenu_instance and touchmenu_instance.backToUpperMenu then
                    touchmenu_instance:backToUpperMenu()
                end
            end,
        }
    end

    commit_strip_button = function(controls, entry)
        if count_strip_buttons(controls) >= 7 then
            local InfoMessage = require("ui/widget/infomessage")
            UIManager:show(InfoMessage:new{ text = _("Maximum 7 tabs allowed") })
            return false
        end
        controls.next_custom_id = (tonumber(controls.next_custom_id) or 0) + 1
        entry.id = "hs_" .. controls.next_custom_id
        controls.custom_buttons[#controls.custom_buttons + 1] = entry
        controls.order[#controls.order + 1] = entry.id
        controls.show_buttons[entry.id] = true
        save_home("reinit")
        return true
    end

    local function add_strip_plugin(controls)
        local plugins = PluginScan.scan()
        local items = {}
        for _i, plugin in ipairs(plugins) do
            items[#items + 1] = { text = plugin.title, plugin = plugin }
        end
        require("common/ui/zen_menu_picker"){
            title = _("Choose plugin menu"),
            items = items,
            on_select = function(item)
                local plugin = item and item.plugin
                if plugin then
                    commit_strip_button(controls, {
                        type = "plugin", label = plugin.title,
                        plugin_title = plugin.title,
                        plugin = { key = plugin.key, method = plugin.method },
                    })
                end
            end,
        }
    end

    local function add_strip_menu(controls)
        local found = NativeMenu.scan("filemanager")
        local items = {}
        for _i, item in ipairs(found) do
            items[#items + 1] = { text = item.title, target = item }
        end
        require("common/ui/zen_menu_picker"){
            title = _("Choose KOReader menu"),
            items = items,
            on_select = function(item)
                local target = item and item.target
                if target then
                    commit_strip_button(controls, {
                        type = "koreader_menu", label = target.title,
                        koreader_menu = { id = target.id, title = target.title },
                    })
                end
            end,
        }
    end

    local function add_strip_control(controls)
        local quick = State.quick_settings
        local items = quick and type(quick.getItems) == "function" and quick.getItems(
            not ctx.strip_controls_defaults and "home_strip" or nil) or {}
        require("common/ui/zen_menu_picker"){
            title = _("Choose control"),
            items = items,
            on_select = function(item)
                if item then
                    commit_strip_button(controls, {
                        type = "quick_setting", label = item.label,
                        label_auto = item.plugin_action, quick_setting_id = item.id,
                    })
                end
            end,
        }
    end

    local function add_strip_action(controls, touchmenu_instance)
        local ok_dispatcher, Dispatcher = pcall(require, "dispatcher")
        if not ok_dispatcher or not Dispatcher then return end
        local entry = { type = "action", action = {} }
        local items, caller = {}, {}
        DispatcherMenu.addSubMenu(Dispatcher, caller, items, entry, "action")
        DispatcherMenu.wrap(items, caller, function()
            if entry.action and next(entry.action) then
                local label = Dispatcher:menuTextFunc(entry.action)
                entry.label = label ~= _("Nothing") and label or _("Action")
                if commit_strip_button(controls, entry) and touchmenu_instance then
                    touchmenu_instance:backToUpperMenu()
                end
            end
        end, "_zen_strip_dispatch")
        return items
    end

    local function build_add_strip_button_items(mcfg)
        local controls = mcfg.controls
        local items = {
            IconItem.decorate({
                text = _("Tab"),
                keep_menu_open = true,
                callback = function(touchmenu_instance)
                    add_strip_builtin(controls, touchmenu_instance)
                end,
            }, icons.settings_navbar),
            IconItem.decorate({
                text = _("Specific tag"),
                keep_menu_open = true,
                callback = function()
                    choose_tag(function(tag)
                        commit_strip_button(controls,
                            { type = "tag", tag = tag, label = tag })
                    end)
                end,
            }, icons.keywords),
            IconItem.decorate({
                text = _("Folder"),
                keep_menu_open = true,
                callback = function()
                    choose_folder(function(path)
                        commit_strip_button(controls, {
                            type = "folder", folder = path, label = path_label(path),
                        })
                    end)
                end,
            }, icons.settings_folders),
            IconItem.decorate({
                text = _("Action"),
                keep_menu_open = true,
                sub_item_table_func = function(touchmenu_instance)
                    return add_strip_action(controls, touchmenu_instance)
                end,
            }, icons.action),
            IconItem.decorate({
                text = _("Control"),
                keep_menu_open = true,
                callback = function() add_strip_control(controls) end,
            }, icons.settings_quick),
            IconItem.decorate({
                text = _("Plugin"),
                keep_menu_open = true,
                callback = function() add_strip_plugin(controls) end,
            }, icons.plugin),
            {
                text = _("KOReader menu"),
                icon_file = plugin_root .. "/icons/koreader.png",
                keep_menu_open = true,
                callback = function() add_strip_menu(controls) end,
            },
        }
        return items
    end

    local function show_strip_buttons(mcfg, parent_touchmenu)
        local ZenArrangeList = require("common/ui/zen_arrange_list")
        local controls = mcfg.controls
        local settings_page = require("modules/settings/page")
        local settings_resume = parent_touchmenu
            and parent_touchmenu._zen_settings_resume or nil
        if type(settings_resume) == "table" then
            local path = {}
            for _i, key in ipairs(settings_resume.path or {}) do path[#path + 1] = key end
            path[#path + 1] = _("Tabs")
            settings_resume = {
                opener = settings_resume.opener,
                path = path,
                deferred_parent = settings_resume.deferred_parent,
            }
        else
            local tabs = { "strip", _("Controls"), _("Tabs") }
            if ctx.widget_config then
                settings_resume = select(2, settings_page.rememberStandaloneArrangeRoute({
                    { text = _("Reader"), occurrence = 1 }, { text = _("End of book") },
                }, _("Widgets"), tabs))
            else
                table.insert(tabs, 1, "page:" .. pctx.page)
                table.insert(tabs, 2, "widgets")
                settings_resume = select(2, settings_page.rememberStandaloneArrangeRoute({
                    { text = _("Home"), occurrence = 1 },
                }, _("Pages"), tabs))
            end
        end
        local sort_items
        local function build_sort_items()
            sort_items = {}
            for _i, id in ipairs(controls.order) do
                local entry = ButtonModel.find(controls, id)
                if entry then
                    local button_id = id
                    local button_entry = entry
                    local sort_item = {
                        text_func = function()
                            return ButtonModel.label(controls, button_entry)
                        end,
                        orig_item = button_id,
                        checked_func = function()
                            return controls.show_buttons[button_id] == true
                        end,
                        callback = function()
                            if controls.show_buttons[button_id] == true then
                                if count_strip_buttons(controls) <= 1 then return end
                                controls.show_buttons[button_id] = false
                                clear_strip_memory_for_control(button_id)
                            elseif count_strip_buttons(controls) < 7 then
                                controls.show_buttons[button_id] = true
                            end
                            save_home("reinit")
                        end,
                        sub_item_table = {
                            {
                                text = _("Label"),
                                callback = function(touchmenu_instance)
                                    edit_strip_label(
                                        controls, button_entry, touchmenu_instance)
                                end,
                            },
                            {
                                text = _("Delete"),
                                enabled_func = function()
                                    return controls.show_buttons[button_id] ~= true
                                        or count_strip_buttons(controls) > 1
                                end,
                                callback = function(touchmenu_instance)
                                    if controls.show_buttons[button_id] == true
                                            and count_strip_buttons(controls) <= 1 then
                                        return
                                    end
                                    local ConfirmBox = require("ui/widget/confirmbox")
                                    UIManager:show(ConfirmBox:new{
                                        text = _("Delete this tab?"),
                                        ok_text = _("Delete"),
                                        ok_callback = function()
                                            remove_strip_button(controls, button_id)
                                            save_home("reinit")
                                            if touchmenu_instance then
                                                touchmenu_instance:backToUpperMenu()
                                            end
                                        end,
                                    })
                                end,
                            },
                        },
                    }
                    if button_entry.type == "quick_setting" then
                        local quick = State.quick_settings
                        local settings_items = quick and quick.getSettingsItems
                            and quick.getSettingsItems(button_entry.quick_setting_id)
                        if settings_items and #settings_items > 0 then
                            table.insert(sort_item.sub_item_table, 2, {
                                text = _("Control settings"),
                                sub_item_table = settings_items,
                            })
                        end
                    end
                    if button_id == "to_be_read" then
                        table.insert(sort_item.sub_item_table, 2, tbr_order_item())
                    elseif button_id == "authors" then
                        table.insert(sort_item.sub_item_table, 2, authors_sort_item())
                    elseif button_id == "kindle" and OptionalProvider.call(
                            "modules/library/integrations/kindle_library", "isAvailable") then
                        table.insert(sort_item.sub_item_table, 2, kindle_folder_item())
                    end
                    sort_items[#sort_items + 1] = sort_item
                end
            end
            return sort_items
        end
        sort_items = build_sort_items()
        ZenArrangeList.show{
            title = _("Tabs"),
            item_table = sort_items,
            add_title = _("Add"),
            add_item_table = build_add_strip_button_items(mcfg),
            hide_footer_cancel = true,
            settings_resume = settings_resume,
            callback = function()
                local order = {}
                for _i, item in ipairs(sort_items) do
                    if item.orig_item then order[#order + 1] = item.orig_item end
                end
                controls.order = order
                save_home("reinit")
            end,
            refresh_func = build_sort_items,
        }
    end

    pctx.tbr_order_item, pctx.show_strip_buttons = tbr_order_item, show_strip_buttons
    pctx.reset_strip_tabs = reset_strip_tabs
end
