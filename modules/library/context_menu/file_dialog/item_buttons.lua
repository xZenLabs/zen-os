-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Rows for the held item: details, rename, new folder, collections, read status.
return function(ctx)
    local UIManager = require("ui/uimanager")
    local _ = require("gettext")
    local book_status = require("common/books/book_status")
    local icons = require("common/ui/icons/inline_icon_map")
    local submenu_arrow = icons.arrow_right
    local zen_plugin, file_manager = ctx.zen_plugin, ctx.file_manager
    local show_collection_picker = ctx.show_collection_picker
    local apply_button_group_font = ctx.apply_button_group_font
    local new_context_menu_dialog, item, is_file = ctx.new_context_menu_dialog, ctx.item, ctx.is_file
    local is_home_dir, is_not_parent_folder = ctx.is_home_dir, ctx.is_not_parent_folder
    local is_rakuyomi_book, is_virtual_folder = ctx.is_rakuyomi_book, ctx.is_virtual_folder
    local buttons, close_dialog = ctx.buttons, ctx.close_dialog
    local invalidate_home_book, refresh = ctx.invalidate_home_book, ctx.refresh

    if is_file and is_not_parent_folder then
        table.insert(buttons, {
            {
                id = "details", text = icons.details .. "  " .. _("Details"),
                align = "left",
                callback = function()
                    close_dialog()
                    require("modules/reader/book_details/book_details").showFile(ctx.file, {
                        config = zen_plugin and zen_plugin.config,
                        plugin = zen_plugin,
                        home_context = item._zen_home_context == true,
                    })
                end,
            },
        })
    end

    if not is_file and is_not_parent_folder and not is_home_dir and not is_virtual_folder then
        table.insert(buttons, {
            {
                text = icons.rename .. "  " .. _("Rename"),
                align = "left",
                callback = function()
                    close_dialog()
                    file_manager:showRenameFileDialog(ctx.file, is_file)
                end,
            },
        })
    end

    if item._is_current_dir then
        table.insert(buttons, {
            {
                text = icons.new_folder .. "  " .. _("New folder"),
                align = "left",
                callback = function()
                    close_dialog()
                    file_manager:createFolder()
                end,
            },
        })
    end

    if is_file and not is_rakuyomi_book then
        local ReadCollection = require("readcollection")

        if item._zen_collection_name then
            local coll_name = item._zen_collection_name
            table.insert(buttons, {
                {
                    text = icons.fav_remove .. "  " .. _("Remove from collection"),
                    align = "left",
                    callback = function()
                        close_dialog()
                        ReadCollection:removeItem(ctx.file, coll_name)
                        ReadCollection:write({ [coll_name] = true })
                        pcall(function()
                            require("common/books/tbr_index").collectionChanged(coll_name)
                        end)
                        invalidate_home_book()
                        if item._zen_collection_refresh then
                            UIManager:nextTick(item._zen_collection_refresh)
                        end
                    end,
                },
            })
        end

        if not item._zen_collection_name then
            table.insert(buttons, {
                {
                    id = "add_to_collection", text = icons.fav_add .. "  " .. _("Add to collection") .. "  " .. submenu_arrow,
                    align = "left",
                    callback = function()
                        close_dialog()
                        show_collection_picker({ [ctx.file] = true }, function()
                            if item._zen_collection_refresh then
                                UIManager:nextTick(item._zen_collection_refresh)
                            end
                            UIManager:nextTick(invalidate_home_book)
                        end)
                    end,
                },
            })
        end
    end

    if is_file and is_not_parent_folder and not is_rakuyomi_book then
        table.insert(buttons, {
            {
                id = "read_status", text = icons.read_status .. "  " .. _("Read status") .. "  " .. submenu_arrow,
                align = "left",
                callback = function()
                    close_dialog()
                    local filemanagerutil = require("apps/filemanager/filemanagerutil")
                    local BookList = require("ui/widget/booklist")
                    local DocSettings = require("docsettings")
                    local doc_settings = DocSettings:open(ctx.file)
                    local summary = doc_settings:readSetting("summary") or {}
                    local percent_finished = doc_settings:readSetting("percent_finished")
                    local current_status = book_status.getComputedStatus(
                        ctx.file, summary.status, percent_finished, doc_settings)
                    local is_unread = current_status == "new"
                    local unread_label = is_unread
                        and not book_status.isNewStatus(summary.status, percent_finished)
                        and _("New") or _("Unread")
                    local status_dialog
                    local is_explicit_tbr = false
                    pcall(function()
                        is_explicit_tbr = require("common/books/tbr_index").isExplicit(ctx.file)
                    end)

                    local function removeFromTBR()
                        pcall(function()
                            require("common/books/tbr_index").setExplicit(ctx.file, false)
                        end)
                    end

                    local function setStatus(to_status)
                        book_status.acknowledgeNewVersion(doc_settings)
                        removeFromTBR()
                        if to_status == nil then
                            summary.status = nil
                            doc_settings:delSetting("percent_finished")
                            doc_settings:delSetting("last_page")
                            doc_settings:delSetting("last_xpointer")
                        else
                            summary.status = to_status
                        end
                        filemanagerutil.saveSummary(doc_settings, summary)
                        BookList.setBookInfoCacheProperty(ctx.file, "status", to_status)
                        book_status.invalidate(ctx.file)
                        pcall(function()
                            require("common/books/tbr_index").refreshPath(ctx.file, doc_settings)
                        end)
                        if to_status == nil then
                            -- Snapshot pages before reset: setBookInfoCacheProperty("been_opened", false)
                            -- replaces the whole cache entry with {been_opened=false}, losing pages.
                            local saved_pages = BookList.book_info_cache
                                and BookList.book_info_cache[ctx.file]
                                and BookList.book_info_cache[ctx.file].pages
                            BookList.setBookInfoCacheProperty(ctx.file, "been_opened", false)
                            if saved_pages then
                                BookList.book_info_cache[ctx.file].pages = saved_pages
                            end
                        end
                        UIManager:close(status_dialog)
                        if type(item._zen_after_status_change) == "function" then
                            UIManager:nextTick(function()
                                item._zen_after_status_change(ctx.file)
                            end)
                        else
                            refresh()
                        end
                    end

                    local function setTBR()
                        pcall(function()
                            require("common/books/tbr_index").setExplicit(ctx.file, true)
                        end)
                        UIManager:close(status_dialog)
                        if type(item._zen_after_status_change) == "function" then
                            UIManager:nextTick(function()
                                item._zen_after_status_change(ctx.file)
                            end)
                        else
                            refresh()
                        end
                    end

                    local function statusBtn(icon, label, to_status)
                        local is_cur = (to_status == "tbr" and is_explicit_tbr)
                            or (not is_explicit_tbr and ((to_status == nil and is_unread)
                                or (to_status ~= nil and current_status == to_status)))
                        return {{
                            text = icon .. "  " .. label .. (is_cur and "  " .. icons.check or ""),
                            align = "left",
                            enabled = not is_cur,
                            callback = function()
                                if to_status == "tbr" then setTBR()
                                else setStatus(to_status) end
                            end,
                        }}
                    end

                    status_dialog = new_context_menu_dialog{
                        title = _("Read status"),
                        title_align = "center",
                        buttons = apply_button_group_font({
                            statusBtn(icons.status, unread_label, nil),
                            statusBtn(icons.reading, _("Reading"), "reading"),
                            statusBtn(icons.tbr, _("To Be Read"), "tbr"),
                            statusBtn(icons.on_hold, _("On hold"), "abandoned"),
                            statusBtn(icons.finished, _("Finished"), "complete"),
                        }),
                    }
                    UIManager:show(status_dialog)
                end,
            },
        })
    end
end
