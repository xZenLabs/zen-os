-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Library settings part: Folders > Additional home folders, Home folder and Hide up folder.
return function(pctx, ctx)
    local _ = require("gettext")
    local UIManager = require("ui/uimanager")
    local paths = require("common/core/paths")
    local icons = require("common/ui/icons/inline_icon_map")
    local IconItem = require("common/ui/icon_menu_item")
    local config, plugin, save_and_apply = ctx.config, ctx.plugin, ctx.save_and_apply
    local folders_item, get_home_lock_mode = pctx.folders_item, pctx.get_home_lock_mode
    local set_home_lock_mode = pctx.set_home_lock_mode

    local function build_additional_home_items()
        local dirs = type(config.additional_home_dirs) == "table"
            and config.additional_home_dirs or {}
        local sub = {}
        local function refresh(touchmenu_instance)
            if touchmenu_instance then
                touchmenu_instance.item_table = build_additional_home_items()
                touchmenu_instance:updateItems()
            end
        end
        table.insert(sub, {
            text = _("Add folder…"),
            keep_menu_open = true,
            callback = function(touchmenu_instance)
                local PathChooser = require("ui/widget/pathchooser")
                local start_path = paths.getHomeDir()
                    or G_reader_settings:readSetting("lastdir") or "/"
                UIManager:show(PathChooser:new{
                    select_file = false,
                    show_files  = false,
                    path        = start_path,
                    onConfirm   = function(dir_path)
                        if paths.isUnsafeFlatViewRoot(dir_path) then
                            local InfoMessage = require("ui/widget/infomessage")
                            UIManager:show(InfoMessage:new{
                                text = _("Use a narrower books folder instead of the device storage root."),
                            })
                            return
                        end
                        if type(config.additional_home_dirs) ~= "table" then
                            config.additional_home_dirs = {}
                        end
                        for _i, existing in ipairs(config.additional_home_dirs) do
                            if existing == dir_path then return end
                        end
                        table.insert(config.additional_home_dirs, dir_path)
                        plugin:saveConfig()
                        refresh(touchmenu_instance)
                    end,
                })
            end,
        })
        for i, dir in ipairs(dirs) do
            local util = require("util")
            local name = select(2, util.splitFilePathName(dir))
            table.insert(sub, {
                text = name ~= "" and name or dir,
                keep_menu_open = true,
                callback = function(touchmenu_instance)
                    local ConfirmBox = require("ui/widget/confirmbox")
                    UIManager:show(ConfirmBox:new{
                        text = _("Remove this folder from additional home folders?") .. "\n" .. dir,
                        ok_text = _("Remove"),
                        ok_callback = function()
                            table.remove(config.additional_home_dirs, i)
                            plugin:saveConfig()
                            refresh(touchmenu_instance)
                        end,
                    })
                end,
            })
        end
        return sub
    end

    table.insert(folders_item.sub_item_table, IconItem.decorate({
        text = _("Home folder"),
        sub_item_table = {
            {
                text = _("Set home folder"),
                callback = function()
                    local filemanagerutil = require("apps/filemanager/filemanagerutil")
                    local title_header = _("Current home folder:")
                    local current_path = paths.getHomeDir()
                    local default_path = filemanagerutil.getDefaultDir()
                    filemanagerutil.showChooseDialog(title_header, function(path)
                        G_reader_settings:saveSetting("home_dir", path)
                        if paths.isUnsafeFlatViewRoot(path)
                                and type(config.browser_flat_view) == "table"
                                and config.browser_flat_view.enabled == true then
                            config.browser_flat_view.enabled = false
                            plugin:saveConfig()
                            local InfoMessage = require("ui/widget/infomessage")
                            UIManager:show(InfoMessage:new{
                                text = _("Subfolder flat view was disabled because the home folder is the device storage root."),
                            })
                        end
                        local ok, FM = pcall(require, "apps/filemanager/filemanager")
                        local fm = ok and FM and FM.instance
                        if fm and type(fm.updateTitleBarPath) == "function" then
                            pcall(fm.updateTitleBarPath, fm)
                        end
                    end, current_path, default_path)
                end,
                keep_menu_open = true,
            },
            {
                text = _("Lock home folder"),
                enabled_func = function()
                    return G_reader_settings:has("home_dir")
                end,
                sub_item_table = {
                    {
                        text = _("Off"),
                        radio = true,
                        checked_func = function() return get_home_lock_mode() == "off" end,
                        callback = function() set_home_lock_mode("off") end,
                    },
                    {
                        text = _("Only in Zen mode"),
                        radio = true,
                        checked_func = function() return get_home_lock_mode() == "zen" end,
                        callback = function() set_home_lock_mode("zen") end,
                    },
                    {
                        text = _("On"),
                        radio = true,
                        checked_func = function() return get_home_lock_mode() == "on" end,
                        callback = function() set_home_lock_mode("on") end,
                    },
                },
            },
            {
                text = _("Additional home folders"),
                sub_item_table_func = build_additional_home_items,
            },
        },
    }, icons.settings_home_folder))
    table.insert(folders_item.sub_item_table, IconItem.decorate({
        text = _("Hide up folder"),
        checked_func = function() return config.browser_hide_up_folder.hide_up_folder == true end,
        callback = function()
            config.browser_hide_up_folder.hide_up_folder =
                config.browser_hide_up_folder.hide_up_folder ~= true
            save_and_apply("browser_hide_up_folder")
        end,
    }, icons.hide_reader_actions))
end
