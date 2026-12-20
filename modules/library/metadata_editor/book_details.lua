-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Metadata editor part: opening the editor from Book details, with its cover, rename, save and restore actions.
return function(ctx)
    local Editor = require("modules/library/metadata_editor/screen")
    local Service = require("modules/library/metadata/service")
    local DocSettings = require("docsettings")
    local ffiUtil = require("ffi/util")
    local lfs = require("libs/libkoreader-lfs")
    local InfoMessage = require("ui/widget/infomessage")
    local UIManager = require("ui/uimanager")
    local _ = require("gettext")
    local icon_utils = require("common/ui/icons/icon_utils")
    local close_icon = icon_utils.resolveLocalIcon(icon_utils.stockDir(), "close")
    local logger, call_service = ctx.logger, ctx.call_service
    local resolve_file, show_error = ctx.resolve_file, ctx.show_error
    local error_text, metadata_config, usable_cover = ctx.error_text, ctx.metadata_config, ctx.usable_cover
    local start_hardcover_search, native_hardcover = ctx.start_hardcover_search, ctx.native_hardcover

    local function showFromBookDetails(self, doc_settings_or_file, book_props, options)
        options = type(options) == "table" and options or {}
        local file = resolve_file(doc_settings_or_file)
        local draft, load_err = call_service("load", file)
        if not draft then
            show_error(load_err)
            return false
        end

        -- Edits go into the file only for EPUBs no book source describes.
        local edits_embedded = Service.editsEmbedded(file) == true
        local can_restore = false
        if edits_embedded then
            local ok_restore, available = pcall(Service.canRestore, file)
            can_restore = ok_restore and available == true
        end
        local current_cover
        if type(self.getCoverImage) == "function" then
            local ok_cover, cover = pcall(self.getCoverImage, self, nil, file)
            if ok_cover then current_cover = cover end
        end

        return Editor.show{
            file = file,
            metadata = draft,
            edits_embedded = edits_embedded,
            can_restore = can_restore,
            has_custom_cover = DocSettings:findCustomCoverFile(file) ~= nil,
            current_cover = current_cover,
            edition_summary = options.edition_summary,
            on_hardcover = options.on_hardcover or native_hardcover,
            on_open_with = self.ui and type(self.ui.showOpenWithDialog) == "function"
                and function(editor)
                    self.ui:showOpenWithDialog(editor.file)
                end or nil,
            on_cover = function(editor)
                local show_picker
                local function refresh_picker()
                    local current = editor._cover_picker
                    if current and type(current.onCancelOrClose) == "function" then
                        current:onCancelOrClose()
                    end
                    UIManager:nextTick(show_picker)
                end
                show_picker = function()
                    local footer_buttons = {
                        {
                            text = _("Choose image"),
                            action = "image",
                            keep_open = true,
                            filled = false,
                        },
                        {
                            text = _("Find metadata"),
                            action = "hardcover",
                            keep_open = true,
                            filled = true,
                        },
                    }
                    if editor:getPendingCover() then
                        footer_buttons[#footer_buttons + 1] = {
                            text = _("Clear"),
                            action = "discard",
                            filled = false,
                        }
                    end
                    local cover_picker
                    cover_picker = require("common/ui/zen_menu_picker"){
                        title = _("Cover"),
                        items = {},
                        footer_buttons = footer_buttons,
                        footer_buttons_under_header = true,
                        hide_header_divider = true,
                        title_action_icon = close_icon,
                        title_action_callback = function()
                            if type(editor._requestClose) == "function" then
                                editor:_requestClose(true)
                            end
                        end,
                        header_height = type(editor.getCoverComparisonHeight) == "function"
                            and editor:getCoverComparisonHeight() or nil,
                        paint_header = type(editor.paintCoverComparison) == "function"
                            and function(bb, x, y, width, height)
                                editor:paintCoverComparison(bb, x, y, width, height)
                            end or nil,
                        on_header_tap = type(editor.showCoverFullscreen) == "function"
                            and function(x, _y, width)
                                return editor:showCoverFullscreen(x, width)
                            end or nil,
                        back_hold_callback = function() return true end,
                        on_close = function()
                            if editor._cover_picker == cover_picker then
                                editor._cover_picker = nil
                                editor._refreshCoverPicker = nil
                            end
                        end,
                        on_select = function(item)
                            if item.action == "hardcover" then
                                start_hardcover_search(editor, editor:getDraft(), nil, true)
                            elseif item.action == "discard" then
                                editor:clearPendingCover()
                                refresh_picker()
                            else
                                local PathChooser = require("ui/widget/pathchooser")
                                local DocumentRegistry = require("document/documentregistry")
                                UIManager:show(PathChooser:new{
                                    select_directory = false,
                                    file_filter = function(filename)
                                        return DocumentRegistry:isImageFile(filename)
                                    end,
                                    onConfirm = function(image_file)
                                        if not usable_cover(image_file) then
                                            editor:showError(_("The cover image could not be saved."))
                                            return
                                        end
                                        editor:setPendingCover(image_file, false, "manual")
                                        refresh_picker()
                                    end,
                                })
                            end
                        end,
                    }
                    editor._cover_picker = cover_picker
                    editor._refreshCoverPicker = refresh_picker
                end
                show_picker()
            end,
            on_rename = self.ui and type(self.ui.renameFile) == "function"
                and function(basename, editor)
                    local source = editor.file
                    local destination = ffiUtil.joinPath(ffiUtil.dirname(source), basename)
                    if lfs.symlinkattributes(destination) then
                        return nil, _("A file with this name already exists.")
                    end
                    local backup_ok, moved_backup = Service.moveEpubBackup(
                        source, destination)
                    if not backup_ok then
                        return nil, _("The EPUB backup could not be moved.")
                    end
                    local called = pcall(self.ui.renameFile,
                        self.ui, source, basename, true)
                    local renamed = called
                        and not lfs.symlinkattributes(source)
                        and lfs.attributes(destination, "mode") == "file"
                    if not renamed then
                        if moved_backup then
                            Service.moveEpubBackup(destination, source)
                        end
                        return nil, _("Renaming the file failed.")
                    end
                    if type(options.on_renamed) == "function" then
                        options.on_renamed(destination, editor)
                    end
                    return destination
                end or nil,
            on_save = function(next_draft, editor)
                local target = editor.file
                local metadata_dirty = editor:isMetadataDirty()
                local keep_backup = metadata_config().epub_backup == true
                logger.dbg("metadata save requested file=", tostring(target),
                    " metadata_dirty=", tostring(metadata_dirty),
                    " cover_dirty=", tostring(editor:getPendingCover() ~= nil))
                local function save_all()
                    if metadata_dirty then
                        local saved, save_err = call_service("save", target, next_draft, {
                            keep_backup = keep_backup,
                        })
                        if not saved then
                            return nil, error_text(save_err,
                                _("Metadata could not be saved."))
                        end
                    end
                    local cover_file = editor:getPendingCover()
                    if cover_file then
                        local cover_ok, cover_err = pcall(self.setCustomCoverFromImage,
                            self, target, cover_file)
                        if not cover_ok or not DocSettings:findCustomCoverFile(target) then
                            logger.warn("cover update failed file=", tostring(target),
                                " error=", tostring(cover_err))
                            if metadata_dirty then editor:markMetadataSaved() end
                            return nil, metadata_dirty
                                and _("Metadata was saved, but the cover image could not be saved.")
                                or _("The cover image could not be saved.")
                        end
                        if type(options.on_cover_changed) == "function" then
                            options.on_cover_changed(target, editor)
                        end
                        logger.dbg("cover update complete file=", tostring(target))
                    end
                    if type(options.on_saved) == "function" then
                        options.on_saved(target, next_draft, editor)
                    end
                    logger.dbg("metadata save complete file=", tostring(target))
                    return true
                end
                if metadata_dirty and Service.editsEmbedded(target) == true then
                    local ConfirmBox = require("ui/widget/confirmbox")
                    UIManager:show(ConfirmBox:new{
                        text = keep_backup
                            and _("Save these changes inside the EPUB? ZenOS will keep one restorable backup.")
                            or _("Save these changes inside the EPUB?"),
                        cancel_text = _("Cancel"),
                        ok_text = _("Save EPUB"),
                        flush_events_on_show = true,
                        cancel_callback = function() editor:cancelSave() end,
                        ok_callback = function()
                            local overlay = InfoMessage:new{
                                text = _("Saving metadata…"),
                                dismissable = false,
                            }
                            UIManager:show(overlay)
                            if UIManager.forceRePaint then UIManager:forceRePaint() end
                            UIManager:nextTick(function()
                                local saved, save_err = save_all()
                                UIManager:close(overlay)
                                if saved then
                                    editor:setRestoreAvailable(keep_backup)
                                end
                                editor:completeSave(saved, save_err)
                            end)
                        end,
                    })
                    return
                end
                return save_all()
            end,
            on_restore = function(editor)
                local target = editor.file
                local restored, restore_err = call_service("restore", target)
                if restored and type(options.on_restored) == "function" then
                    options.on_restored(target, editor)
                end
                return restored, error_text(restore_err, _("Metadata could not be restored."))
            end,
            on_back = options.back_callback,
            on_close_all = options.close_parent_callback,
        }
    end

    ctx.showFromBookDetails = showFromBookDetails
end
