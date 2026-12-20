-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Navbar settings part: the settings of each built-in tab.
return function(pctx, ctx)
    local _ = require("gettext")
    local T = require("ffi/util").template
    local UIManager = require("ui/uimanager")
    local utils = require("modules/settings/utils")
    local icon_utils = require("common/ui/icons/icon_utils")
    local paths = require("common/core/paths")
    local icons = require("common/ui/icons/inline_icon_map")
    local IconItem = require("common/ui/icon_menu_item")
    local Items = require("modules/settings/items")
    local config, settings_apply = ctx.config, ctx.settings_apply
    local save_and_defer_navbar_refresh = pctx.save_and_defer_navbar_refresh
    local save_and_apply_navbar = pctx.save_and_apply_navbar
    local save_and_reflow_navbar = pctx.save_and_reflow_navbar
    local get_folder_tab_label = pctx.get_folder_tab_label
    local get_folder_tab_icon = pctx.get_folder_tab_icon
    local showTabIconPicker = pctx.showTabIconPicker

    local function build_home_tab_items()
        return {
            {
                text_func = function()
                    local label = config.navbar.home_label
                    if label == nil or label == "" then label = "Home" end
                    return _("Label") .. ": " .. label
                end,
                keep_menu_open = true,
                callback = function(touch_menu)
                    local InputDialog = require("ui/widget/inputdialog")
                    local dialog
                    dialog = InputDialog:new{
                        title = _("Home tab label"),
                        input = config.navbar.home_label or "Home",
                        input_hint = _("Default") .. ": " .. _("Home"),
                        buttons = {{
                            { text = _("Cancel"), callback = function() UIManager:close(dialog) end },
                            {
                                text = _("Set"),
                                is_enter_default = true,
                                callback = function()
                                    local text = dialog:getInputText()
                                    config.navbar.home_label = (text and text ~= "") and text or ""
                                    UIManager:close(dialog)
                                    save_and_apply_navbar()
                                    if touch_menu and touch_menu.updateItems then touch_menu:updateItems() end
                                end,
                            },
                        }},
                    }
                    UIManager:show(dialog)
                end,
            },
        }
    end

    local function build_books_label_items()
        local presets = { [""] = true, Books = true, Home = true, Library = true }
        local function navbar() return config.navbar end
        return {
            Items.radio{
                text = _("Books"), cfg = navbar, key = "books_label", value = "Books", on_change = save_and_apply_navbar,
            },
            Items.radio{
                text = _("Home"), cfg = navbar, key = "books_label", value = "Home", on_change = save_and_apply_navbar,
            },
            {
                text = _("Library"),
                radio = true,
                checked_func = function()
                    local label = config.navbar.books_label
                    return label == nil or label == "" or label == "Library"
                end,
                callback = function()
                    config.navbar.books_label = ""
                    save_and_apply_navbar()
                end,
            },
            {
                text_func = function()
                    local label = config.navbar.books_label or ""
                    if presets[label] then return _("Custom") end
                    return _("Custom") .. ": " .. label
                end,
                radio = true,
                checked_func = function()
                    return not presets[config.navbar.books_label or ""]
                end,
                keep_menu_open = true,
                callback = function(touch_menu)
                    local InputDialog = require("ui/widget/inputdialog")
                    local dialog
                    dialog = InputDialog:new{
                        title = _("Books tab label"),
                        input = config.navbar.books_label or "",
                        buttons = {{
                            { text = _("Cancel"), callback = function() UIManager:close(dialog) end },
                            {
                                text = _("Set"),
                                is_enter_default = true,
                                callback = function()
                                    local text = dialog:getInputText()
                                    config.navbar.books_label = text ~= "" and text or "Books"
                                    UIManager:close(dialog)
                                    save_and_apply_navbar()
                                    if touch_menu and touch_menu.updateItems then touch_menu:updateItems() end
                                end,
                            },
                        }},
                    }
                    UIManager:show(dialog)
                    dialog:onShowKeyboard()
                end,
            },
        }
    end

    local function build_books_tab_items()
        return {
            {
                text = _("Label"),
                sub_item_table = build_books_label_items(),
            },
        }
    end

    local function folder_label(path, fallback)
        if path and path ~= "" then
            local util = require("util")
            local folder_name = select(2, util.splitFilePathName(path))
            return fallback .. ": " .. folder_name
        end
        return fallback
    end

    local function build_folder_presets(action_key, folder_key)
        local function set_folder(dir_path)
            if action_key then config.navbar[action_key] = "folder" end
            config.navbar[folder_key] = dir_path
            save_and_apply_navbar()
        end

        return {
            text = _("Folder presets"),
            sub_item_table = {
                {
                    text = _("Use home folder"),
                    callback = function()
                        set_folder(paths.getHomeDir())
                    end,
                },
                {
                    text = _("Use last folder"),
                    callback = function()
                        set_folder(utils.get_last_dir())
                    end,
                },
                {
                    text = _("Use current folder"),
                    callback = function()
                        set_folder(utils.get_current_dir())
                    end,
                },
            },
        }
    end

    local function build_folder_action_item(action_key, folder_key)
        return {
            text_func = function()
                if not action_key or config.navbar[action_key] == "folder" then
                    return folder_label(config.navbar[folder_key], _("Open folder"))
                end
                return _("Open folder")
            end,
            checked_func = function()
                if action_key then return config.navbar[action_key] == "folder" end
                return config.navbar[folder_key] ~= nil and config.navbar[folder_key] ~= ""
            end,
            keep_menu_open = true,
            callback = function(touch_menu)
                local PathChooser = require("ui/widget/pathchooser")
                local start_path = config.navbar[folder_key] ~= "" and config.navbar[folder_key]
                    or G_reader_settings:readSetting("lastdir") or "/"
                UIManager:show(PathChooser:new{
                    select_file = false,
                    show_files = false,
                    path = start_path,
                    onConfirm = function(dir_path)
                        if action_key then config.navbar[action_key] = "folder" end
                        config.navbar[folder_key] = dir_path
                        save_and_apply_navbar()
                        if touch_menu and touch_menu.updateItems then touch_menu:updateItems() end
                    end,
                })
            end,
        }
    end

    local function build_folder_tab_items()
        return {
            build_folder_action_item(nil, "folder_path"),
            build_folder_presets(nil, "folder_path"),
            IconItem.decorate({
                text_func = function()
                    return T(_("Icon: %1"), icon_utils.getIconDisplayName(
                        get_folder_tab_icon()))
                end,
                keep_menu_open = true,
                callback = function(touch_menu)
                    showTabIconPicker({ icon = get_folder_tab_icon() },
                        function(name)
                            config.navbar.folder_icon = name
                            save_and_defer_navbar_refresh()
                            if touch_menu and touch_menu.updateItems then
                                touch_menu:updateItems(1)
                            end
                        end)
                end,
            }, icons.icon),
            IconItem.decorate({
                text_func = function()
                    return _("Label") .. ": " .. get_folder_tab_label()
                end,
                keep_menu_open = true,
                callback = function(touch_menu)
                    local InputDialog = require("ui/widget/inputdialog")
                    local dialog
                    dialog = InputDialog:new{
                        title = _("Label"),
                        input = config.navbar.folder_label or "",
                        buttons = {{
                            { text = _("Cancel"), callback = function() UIManager:close(dialog) end },
                            {
                                text = _("Set"),
                                is_enter_default = true,
                                callback = function()
                                    local text = dialog:getInputText()
                                    config.navbar.folder_label = text and text ~= "" and text or ""
                                    UIManager:close(dialog)
                                    save_and_defer_navbar_refresh()
                                    if touch_menu and touch_menu.updateItems then
                                        touch_menu:updateItems(1)
                                    end
                                end,
                            },
                        }},
                    }
                    UIManager:show(dialog)
                end,
            }, icons.label),
        }
    end

    local function build_manga_tab_items()
        return {
            {
                text = _("Open Rakuyomi"),
                checked_func = function() return config.navbar.manga_action ~= "folder" end,
                callback = function()
                    config.navbar.manga_action = "rakuyomi"
                    save_and_apply_navbar()
                end,
            },
            build_folder_action_item("manga_action", "manga_folder"),
            build_folder_presets("manga_action", "manga_folder"),
        }
    end

    local function build_kindle_tab_items()
        return {Items.toggle{
            text = _("Hide Kindle Library folder"),
            cfg = Items.field(config, "kindle"), key = "hide_library_folder", on_change = save_and_reflow_navbar,
        }}
    end

    local function build_news_tab_items()
        return {
            {
                text = _("Open QuickRSS"),
                checked_func = function()
                    return config.navbar.news_action ~= "folder"
                        and config.navbar.news_action ~= "rssreader"
                end,
                callback = function()
                    config.navbar.news_action = "quickrss"
                    save_and_apply_navbar()
                end,
            },
            {
                text = _("Open RSS Reader"),
                checked_func = function() return config.navbar.news_action == "rssreader" end,
                callback = function()
                    config.navbar.news_action = "rssreader"
                    save_and_apply_navbar()
                end,
            },
            build_folder_action_item("news_action", "news_folder"),
            build_folder_presets("news_action", "news_folder"),
        }
    end

    local function build_tbr_tab_items()
        return { IconItem.decorate({
            text = _("Order"),
            _zen_settings_submenu = true,
            keep_menu_open = true,
            callback = function(touchmenu_instance)
                require("common/books/tbr_index").showOrder({
                    plugin = ctx.plugin,
                    settings_resume = touchmenu_instance
                        and touchmenu_instance._zen_settings_resume,
                    on_change = settings_apply
                        and settings_apply.refresh_tbr_on_menu_close,
                })
            end,
        }, icons.sort) }
    end

    local function build_builtin_tab_items(id)
        local items = {}
        if id == "home" then
            items = build_home_tab_items()
        elseif id == "books" then
            items = build_books_tab_items()
        elseif id == "folder" then
            items = build_folder_tab_items()
        elseif id == "kindle" then
            items = build_kindle_tab_items()
        elseif id == "manga" then
            items = build_manga_tab_items()
        elseif id == "news" then
            items = build_news_tab_items()
        elseif id == "to_be_read" then
            items = build_tbr_tab_items()
        end
        items[#items + 1] = IconItem.decorate({
            text = _("Delete"),
            separator = true,
            callback = function(touch_menu)
                local ConfirmBox = require("ui/widget/confirmbox")
                UIManager:show(ConfirmBox:new{
                    text = _("Delete this tab?"),
                    ok_text = _("Delete"),
                    ok_callback = function()
                        local new_order = {}
                        for _i, saved_id in ipairs(config.navbar.tab_order) do
                            if saved_id ~= id then
                                new_order[#new_order + 1] = saved_id
                            end
                        end
                        config.navbar.tab_order = new_order
                        config.navbar.show_tabs[id] = false
                        save_and_defer_navbar_refresh()
                        if touch_menu then touch_menu:backToUpperMenu() end
                    end,
                })
            end,
        }, icons.delete)
        return items
    end

    pctx.build_builtin_tab_items = build_builtin_tab_items
end
