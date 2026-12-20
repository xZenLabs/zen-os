-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Last rows (edit, more, extra, history, widget settings), then the dialog itself.
return function(ctx)
    local SharedState = require("common/core/shared_state")
    local UIManager = require("ui/uimanager")
    local _ = require("gettext")
    local icons = require("common/ui/icons/inline_icon_map")
    local submenu_arrow = icons.arrow_right
    local zen_plugin, apply_button_group_font = ctx.zen_plugin, ctx.apply_button_group_font
    local new_context_menu_dialog, self_fc, item = ctx.new_context_menu_dialog, ctx.self_fc, ctx.item
    local is_file, is_kindle_book = ctx.is_file, ctx.is_kindle_book
    local is_kindle_processed, is_virtual_folder = ctx.is_kindle_processed, ctx.is_virtual_folder
    local buttons, close_dialog, dialog_title = ctx.buttons, ctx.close_dialog, ctx.dialog_title
    local dialog_cover_widget, plugin_action_rows = ctx.dialog_cover_widget, ctx.plugin_action_rows
    local showEditSubmenu = ctx.showEditSubmenu
    local showPluginActionsSubmenu = ctx.showPluginActionsSubmenu

    if not item._zen_hide_edit and not is_virtual_folder and (not is_kindle_book or is_kindle_processed) then
        table.insert(buttons, {
            {
                id = "edit", text = icons.edit .. "  " .. _("Edit") .. "  " .. submenu_arrow,
                align = "left",
                callback = showEditSubmenu,
            },
        })
    end

    if plugin_action_rows then
        table.insert(buttons, {
            {
                text = icons.more .. "  " .. _("More") .. "  " .. submenu_arrow,
                align = "left",
                callback = showPluginActionsSubmenu,
            },
        })
    end

    if item._zen_extra_buttons then
        for _i, row in ipairs(item._zen_extra_buttons) do
            table.insert(buttons, row)
        end
    end

    if is_file and item._zen_is_history then
        table.insert(buttons, {
            {
                text = icons.delete .. "  " .. _("Remove from history"),
                align = "left",
                callback = function()
                    close_dialog()
                    local ConfirmBox = require("ui/widget/confirmbox")
                    UIManager:show(ConfirmBox:new{
                        text = _("Remove this book from history?"),
                        ok_text = _("Remove"),
                        ok_callback = function()
                            local ReadHistory = require("readhistory")
                            local history_path = item._zen_history_path or ctx.file
                            ReadHistory:removeItemByPath(history_path)
                            -- Also hide it if a book source (read elsewhere) lists it.
                            require("common/books/book_sources").dismissHistory(history_path)
                            local plug = zen_plugin
                            local home = plug and SharedState.get(plug, "home")
                            if home and home.rebuildActive then
                                UIManager:nextTick(function()
                                    if type(home.invalidateBookCache) == "function" then
                                        home.invalidateBookCache(history_path, true)
                                    end
                                    home.rebuildActive()
                                end)
                            end
                            if item._zen_after_history_change then
                                UIManager:nextTick(item._zen_after_history_change)
                            end
                        end,
                    })
                end,
            },
        })
    end

    local dlg_title = dialog_cover_widget and "" or dialog_title
    if type(item._zen_widget_settings) == "function" then
        table.insert(buttons, {
            {
                id = "widget_settings", text = icons.settings .. "  " .. _("Widget settings"),
                align = "left",
                callback = function()
                    close_dialog()
                    UIManager:nextTick(item._zen_widget_settings)
                end,
            },
        })
    end
    if type(item._zen_edit_layout) == "function" then
        table.insert(buttons, {
            {
                text = icons.move .. "  " .. _("Edit layout"),
                align = "left",
                callback = function()
                    close_dialog()
                    UIManager:nextTick(item._zen_edit_layout)
                end,
            },
        })
    end
    self_fc.file_dialog = new_context_menu_dialog{
        title = dlg_title ~= "" and dlg_title or nil,
        title_align = "center",
        buttons = apply_button_group_font(buttons),
        _added_widgets = dialog_cover_widget and { dialog_cover_widget } or nil,
        _zen_cover_widget = dialog_cover_widget and dialog_cover_widget[1][1],
    }
    UIManager:show(self_fc.file_dialog)
    return true
end
