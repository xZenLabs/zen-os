-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Edit submenu: select, move, cut, copy, paste, refresh, folder cover, metadata, delete.
return function(ctx)
    local ConfigManager = require("config/manager")
    local Cover = require("common/books/cover_utils")
    local Device = require("device")
    local FolderCoverFiles = require("common/books/folder_cover_files")
    local FolderCoverPicker = require("modules/library/context_menu/folder_cover_picker")
    local PathChooser = require("ui/widget/pathchooser")
    local UIManager = require("ui/uimanager")
    local _ = require("gettext")
    local C_ = _.pgettext
    local getFullRefreshMode = require("common/ui/refresh")
    local icons = require("common/ui/icons/inline_icon_map")
    local paths = require("common/core/paths")
    local submenu_arrow = icons.arrow_right
    local zen_plugin, logger, file_chooser = ctx.zen_plugin, ctx.logger, ctx.file_chooser
    local file_manager, MoveChooser = ctx.file_manager, ctx.MoveChooser
    local apply_button_group_font = ctx.apply_button_group_font
    local new_context_menu_dialog, self_fc, item = ctx.new_context_menu_dialog, ctx.self_fc, ctx.item
    local home_dir, is_file, is_home_dir = ctx.home_dir, ctx.is_file, ctx.is_home_dir
    local is_kindle_processed = ctx.is_kindle_processed
    local is_not_parent_folder, is_virtual_folder = ctx.is_not_parent_folder, ctx.is_virtual_folder
    local close_dialog, refresh = ctx.close_dialog, ctx.refresh
    local refresh_after_folder_cover_change = ctx.refresh_after_folder_cover_change
    local refresh_book_info = ctx.refresh_book_info

    local function showEditSubmenu()
        if is_virtual_folder then return end
        close_dialog()
        local edit_dialog
        local function paste()
            UIManager:close(edit_dialog)
            if file_manager._zen_selected_clipboard then
                file_manager:pasteSelectedFilesFromZenClipboard(ctx.file)
            elseif file_manager.clipboard then
                file_manager:pasteFileFromClipboard(ctx.file)
            end
        end

        local function showFolderCoverDialog()
            UIManager:close(edit_dialog)
            local mode = Cover.getMode()
            local slot_count = FolderCoverFiles.slotCount(mode)
            if slot_count < 1 then return end

            local existing = FolderCoverFiles.find(ctx.file, mode) or {}
            local DocumentRegistry = require("document/documentregistry")
            local active_config = zen_plugin and zen_plugin.config
                or ConfigManager.get() or {}
            local features = type(active_config.features) == "table"
                and active_config.features or {}
            local mosaic_specs
            if self_fc.display_mode_type == "mosaic" then
                mosaic_specs = self_fc._zen_file_cover_specs
                if type(mosaic_specs) ~= "table" then
                    mosaic_specs = self_fc.cover_specs
                end
                if type(mosaic_specs) ~= "table" then mosaic_specs = nil end
            end
            local mosaic_uniform = features.browser_cover_mosaic_uniform == true
            if mosaic_specs and type(mosaic_specs.uniform) == "boolean" then
                mosaic_uniform = mosaic_specs.uniform
            end
            local mosaic_portrait
            if mosaic_specs then
                mosaic_portrait = Device.screen:getWidth()
                    <= Device.screen:getHeight()
            end
            FolderCoverPicker.show{
                title = _("Set folder cover"),
                path = ctx.file,
                slot_count = slot_count,
                covers = existing,
                cover_ratio = Cover.getRatio(),
                border = Cover.BORDER_SIZE,
                uniform = mosaic_uniform,
                mosaic_cover_width = mosaic_specs
                    and mosaic_specs.max_cover_w or nil,
                mosaic_cover_height = mosaic_specs
                    and mosaic_specs.max_cover_h or nil,
                mosaic_portrait = mosaic_portrait,
                mosaic_cols_portrait = self_fc.nb_cols_portrait,
                mosaic_rows_portrait = self_fc.nb_rows_portrait,
                mosaic_cols_landscape = self_fc.nb_cols_landscape,
                mosaic_rows_landscape = self_fc.nb_rows_landscape,
                on_select = function(slot, update_preview)
                    UIManager:show(PathChooser:new{
                        select_directory = false,
                        select_file = true,
                        show_files = true,
                        path = ctx.file,
                        file_filter = function(filename)
                            return FolderCoverFiles.isSupportedImage(filename)
                                and DocumentRegistry:isImageFile(filename)
                        end,
                        onConfirm = function(source)
                            local selected_path, err = FolderCoverFiles.set(
                                ctx.file, mode, slot, source)
                            if not selected_path then
                                logger.warn("Failed to set folder cover",
                                    "folder=", ctx.file, "slot=", slot,
                                    "error=", tostring(err or "unknown"))
                                local InfoMessage = require("ui/widget/infomessage")
                                UIManager:show(InfoMessage:new{
                                    text = _("Failed to set folder cover."),
                                })
                                return
                            end
                            update_preview(selected_path)
                            refresh_after_folder_cover_change(ctx.file)
                        end,
                    }, getFullRefreshMode())
                end,
                on_clear = function(slot, update_preview)
                    local cleared, err = FolderCoverFiles.clear(
                        ctx.file, mode, slot)
                    if not cleared then
                        logger.warn("Failed to clear folder cover",
                            "folder=", ctx.file, "slot=", slot,
                            "error=", tostring(err or "unknown"))
                        local InfoMessage = require("ui/widget/infomessage")
                        UIManager:show(InfoMessage:new{
                            text = _("Failed to clear folder cover."),
                        })
                        return
                    end
                    update_preview(nil)
                    refresh_after_folder_cover_change(ctx.file)
                end,
            }
        end

        if is_home_dir then
            edit_dialog = new_context_menu_dialog{
                buttons = apply_button_group_font({
                    {{
                        text = icons.paste .. "  " .. C_("File", "Paste"),
                        align = "left",
                        enabled = (file_manager.clipboard or file_manager._zen_selected_clipboard) and true or false,
                        callback = paste,
                    }},
                }),
            }
            UIManager:show(edit_dialog)
            return
        end

        local edit_buttons = {
            {
                {
                    text = icons.cut .. "  " .. _("Cut"),
                    align = "left",
                    enabled = is_not_parent_folder,
                    callback = function()
                        UIManager:close(edit_dialog)
                        file_manager:cutFile(ctx.file)
                    end,
                },
            },
            {
                {
                    text = icons.copy .. "  " .. C_("File", "Copy"),
                    align = "left",
                    enabled = is_not_parent_folder,
                    callback = function()
                        UIManager:close(edit_dialog)
                        file_manager:copyFile(ctx.file)
                    end,
                },
            },
            {
                {
                    text = icons.paste .. "  " .. C_("File", "Paste"),
                    align = "left",
                    enabled = (file_manager.clipboard or file_manager._zen_selected_clipboard) and true or false,
                    callback = paste,
                },
            },
        }
        if is_file and is_not_parent_folder and not item._zen_home_context then
            table.insert(edit_buttons, 1, {
                {
                    text = icons.move .. "  " .. _("Move"),
                    align = "left",
                    callback = function()
                        UIManager:close(edit_dialog)
                        local ffiUtil = require("ffi/util")
                        local DocSettings = require("docsettings")
                        local ReadHistory = require("readhistory")
                        local ReadCollection = require("readcollection")
                        local lfs = require("libs/libkoreader-lfs")
                        local src = ffiUtil.realpath(ctx.file)
                        if not src then return end
                        local move_home_dir = paths.getHomeDir()
                            or file_chooser.path
                        if not move_home_dir then return end
                        local src_dir = ffiUtil.realpath(ffiUtil.dirname(src))
                        local _zen_cfg = require("config/manager").get()
                        local _extra = type(_zen_cfg) == "table"
                            and type(_zen_cfg.additional_home_dirs) == "table"
                            and _zen_cfg.additional_home_dirs or nil
                        local chooser = MoveChooser:new{
                            select_directory = true,
                            select_file = false,
                            show_files = true,
                            title = _("Move to…"),
                            path = move_home_dir,
                            home_root = move_home_dir,
                            src_dir = src_dir,
                            extra_roots = _extra,
                            onConfirm = function(dest_dir_real)
                                local name = ffiUtil.basename(src)
                                local dest_file = ffiUtil.joinPath(dest_dir_real, name)
                                if lfs.attributes(dest_file) then
                                    local InfoMessage = require("ui/widget/infomessage")
                                    UIManager:show(InfoMessage:new{
                                        text = _("An item with that name already exists."),
                                        icon = "notice-warning",
                                    })
                                    return
                                end
                                if file_manager:moveFile(src, dest_dir_real) then
                                    if is_file then
                                        DocSettings.updateLocation(src, dest_file)
                                        ReadHistory:updateItem(src, dest_file)
                                        ReadCollection:updateItem(src, dest_file)
                                        local ok_bim2, bim2 = pcall(require, "bookinfomanager")
                                        if ok_bim2 and bim2 then
                                            local new_dir = ffiUtil.realpath(dest_dir_real)
                                            if new_dir then
                                                pcall(bim2.setBookInfoProperties, bim2, src,
                                                    { directory = new_dir .. "/" })
                                            end
                                        end
                                    else
                                        ReadHistory:updateItemsByPath(src, dest_file)
                                        ReadCollection:updateItemsByPath(src, dest_file)
                                    end
                                    local real_cur = ffiUtil.realpath(file_chooser.path)
                                    local real_home = ffiUtil.realpath(home_dir)
                                    local at_home = real_cur == real_home
                                    local n = 0
                                    if not at_home then
                                        local ok3, iter3, dir3 = pcall(lfs.dir, file_chooser.path)
                                        if ok3 then
                                            for f3 in iter3, dir3 do
                                                if f3 ~= "." and f3 ~= ".." then n = n + 1 end
                                            end
                                        end
                                    end
                                    if not at_home and n == 0 then
                                        UIManager:nextTick(function()
                                            file_chooser:changeToPath(home_dir)
                                        end)
                                    else
                                        refresh()
                                    end
                                else
                                    local InfoMessage = require("ui/widget/infomessage")
                                    UIManager:show(InfoMessage:new{
                                        text = _("Move failed."),
                                        icon = "notice-warning",
                                    })
                                end
                            end,
                        }
                        UIManager:show(chooser)
                    end,
                },
            })
        end

        if is_kindle_processed then edit_buttons = {} end
        if not is_kindle_processed and not item._zen_collection_name
                and not item._zen_disable_select then
            table.insert(edit_buttons, 1, {
                {
                    text = icons.select .. "  " .. _("Select"),
                    align = "left",
                    callback = function()
                        UIManager:close(edit_dialog)
                        file_manager:onToggleSelectMode()
                        if type(item._zen_select_cb) == "function" then
                            item._zen_select_cb()
                        elseif is_file and type(self_fc.onFileSelect) == "function" then
                            self_fc:onFileSelect(item)
                        end
                    end,
                },
            })
        end
        if is_file then
            table.insert(edit_buttons, {
                {
                    id = "refresh", text = icons.refresh .. "  " .. _("Refresh"),
                    align = "left",
                    callback = function()
                        UIManager:close(edit_dialog)
                        refresh_book_info()
                    end,
                },
            })
        else
            local mode = Cover.getMode()
            if FolderCoverFiles.slotCount(mode) > 0 then
                table.insert(edit_buttons, {
                    {
                        text = icons.settings_covers .. "  " .. _("Set folder cover")
                            .. "  " .. submenu_arrow,
                        align = "left",
                        callback = showFolderCoverDialog,
                    },
                })
            end
        end

        -- Not for a book source's book with no file here (e.g. a catalog
        -- book): there is nothing to keep the edits with.
        if is_file and not require("common/books/book_sources").ownsWithoutFile(ctx.file) then
            table.insert(edit_buttons, {
                {
                    text = icons.edit .. "  " .. _("Edit metadata"),
                    align = "left",
                    callback = function()
                        UIManager:close(edit_dialog)
                        local bookinfo = file_manager.bookinfo
                        if not bookinfo.showFromBookDetails then
                            bookinfo:show(ctx.file)
                            return
                        end
                        local function refresh_metadata(updated_file)
                            ctx.file = updated_file or ctx.file
                            require("modules/library/metadata/service")
                                .refreshLibrary(file_manager, ctx.file)
                        end
                        bookinfo:showFromBookDetails(ctx.file, nil, {
                            on_renamed = refresh_metadata,
                            on_saved = refresh_metadata,
                            on_restored = refresh_metadata,
                        })
                    end,
                },
            })
        end

        local allow_delete = zen_plugin
            and type(zen_plugin.config) == "table"
            and type(zen_plugin.config.context_menu) == "table"
            and zen_plugin.config.context_menu.allow_delete == true
        if allow_delete and not is_kindle_processed then
            table.insert(edit_buttons, {
                {
                    text = icons.delete .. "  " .. _("Delete"),
                    align = "left",
                    enabled = is_not_parent_folder,
                    callback = function()
                        UIManager:close(edit_dialog)
                        file_manager:showDeleteFileDialog(ctx.file, refresh)
                    end,
                },
            })
        end

        edit_dialog = new_context_menu_dialog{
            buttons = apply_button_group_font(edit_buttons),
        }
        UIManager:show(edit_dialog)
    end
    ctx.showEditSubmenu = showEditSubmenu
end
