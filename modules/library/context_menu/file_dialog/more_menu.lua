-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- More submenu: other plugins' file actions and the archive row.
return function(ctx)
    local FileManager = require("apps/filemanager/filemanager")
    local UIManager = require("ui/uimanager")
    local zen_plugin, file_manager = ctx.zen_plugin, ctx.file_manager
    local archive_context_row = ctx.archive_context_row
    local apply_button_group_font = ctx.apply_button_group_font
    local new_context_menu_dialog, self_fc = ctx.new_context_menu_dialog, ctx.self_fc
    local is_file, is_rakuyomi_book = ctx.is_file, ctx.is_rakuyomi_book
    local is_virtual_folder, book_props = ctx.is_virtual_folder, ctx.book_props
    local close_dialog = ctx.close_dialog

    local plugin_action_rows
    local added_plugin_buttons = file_manager.file_dialog_added_buttons
        or FileManager.file_dialog_added_buttons
    local context_menu_config = zen_plugin
        and type(zen_plugin.config) == "table"
        and type(zen_plugin.config.context_menu) == "table"
        and zen_plugin.config.context_menu
    if context_menu_config and context_menu_config.show_plugin_actions == true
            and not is_virtual_folder and not is_rakuyomi_book
            and type(added_plugin_buttons) == "table" then
        local rows = {}
        local hidden_index = added_plugin_buttons.index
            and added_plugin_buttons.index.coverbrowser_2
        for _i = 1, #added_plugin_buttons do
            local ok, row
            if _i ~= hidden_index then
                ok, row = pcall(added_plugin_buttons[_i], ctx.file, is_file, book_props)
            end
            if ok and type(row) == "table" and #row > 0 then
                for _j, button in ipairs(row) do
                    if type(button) == "table" then
                        local clean_button = {}
                        for key, value in pairs(button) do clean_button[key] = value end
                        clean_button.align = "left"
                        clean_button.icon = nil
                        clean_button.icon_func = nil
                        if type(clean_button.callback) == "function" and FileManager.instance ~= file_manager then
                            local callback = clean_button.callback
                            clean_button.callback = function(...)
                                local get_menu_instance = FileManager.getMenuInstance
                                FileManager.getMenuInstance = function() return self_fc end
                                local ok_callback, result = pcall(callback, ...)
                                FileManager.getMenuInstance = get_menu_instance
                                if not ok_callback then error(result, 0) end
                                return result
                            end
                        end
                        table.insert(rows, { clean_button })
                    end
                end
            end
        end
        if #rows > 0 then plugin_action_rows = rows end
    end

    local archive_row = not is_rakuyomi_book and archive_context_row(
        file_manager, ctx.file, is_file)
    if archive_row then
        plugin_action_rows = plugin_action_rows or {}
        table.insert(plugin_action_rows, archive_row)
    end

    local function showPluginActionsSubmenu()
        close_dialog()
        self_fc.file_dialog = new_context_menu_dialog{
            buttons = apply_button_group_font(plugin_action_rows),
        }
        UIManager:show(self_fc.file_dialog)
    end
    ctx.plugin_action_rows = plugin_action_rows
    ctx.showPluginActionsSubmenu = showPluginActionsSubmenu
end
