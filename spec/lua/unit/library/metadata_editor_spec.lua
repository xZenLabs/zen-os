-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

describe("metadata editor from Book Details", function()
    local BookInfo
    local Editor
    local Service
    local shown
    local messages
    local saved
    local restored
    local confirmation
    local custom_cover
    local cover_chooser
    local cover_picker
    local previous_plugin

    before_each(function()
        shown = nil
        messages = {}
        saved = nil
        restored = nil
        confirmation = nil
        custom_cover = nil
        cover_chooser = nil
        cover_picker = nil
        previous_plugin = rawget(_G, "ZEN_SPEC_PLUGIN")
        _G.ZEN_SPEC_PLUGIN = { config = { metadata = {
            hardcover_enabled = true,
            google_books_enabled = false,
            open_library_enabled = false,
            hardcover_auto_match = false,
            epub_backup = false,
        } } }

        BookInfo = {
            show = function() return "stock details" end,
            ui = {
                showOpenWithDialog = function(_self, file)
                    assert.are.equal("/books/test.epub", file)
                end,
                renameFile = function(_self, file, basename)
                    local ffiUtil = require("ffi/util")
                    os.rename(file, ffiUtil.joinPath(ffiUtil.dirname(file), basename))
                end,
            },
            setCustomCoverFromImage = function(_self, file, image)
                assert.are.equal("/books/test.epub", file)
                custom_cover = image
            end,
        }
        Editor = {
            show = function(options)
                shown = options
                return { editor = true }
            end,
        }
        Service = {
            load = function(file)
                assert.are.equal("/books/test.epub", file)
                return {
                    title = "Test title",
                    authors = { "Test author" },
                    series_name = "Test series",
                    series_index = "2",
                }
            end,
            save = function(file, draft, options)
                saved = { file = file, draft = draft, options = options }
                return true
            end,
            restore = function(file)
                restored = file
                return true
            end,
            isEpub = function(file) return file:sub(-5) == ".epub" end,
            editsEmbedded = function(file) return file:sub(-5) == ".epub" end,
            canRestore = function() return true end,
            moveEpubBackup = function() return true, false end,
        }

        ZenSpec.fake("gettext")
        ZenSpec.replace("apps/filemanager/filemanagerbookinfo", BookInfo)
        ZenSpec.replace("modules/library/metadata_editor/screen", Editor)
        ZenSpec.replace("modules/library/metadata/service", Service)
        ZenSpec.replace("config/hardcover_token", { get = function() return "" end })
        ZenSpec.replace("docsettings", {
            findCustomCoverFile = function()
                return custom_cover and "/covers/cover.jpg" or nil
            end,
        })
        ZenSpec.replace("ui/widget/infomessage", {
            new = function(_self, options) return options end,
        })
        ZenSpec.replace("ui/widget/confirmbox", {
            new = function(_self, options)
                confirmation = options
                return options
            end,
        })
        ZenSpec.replace("ui/widget/pathchooser", {
            new = function(_self, options)
                cover_chooser = options
                return options
            end,
        })
        ZenSpec.replace("common/ui/zen_menu_picker", function(options)
            cover_picker = options
            return options
        end)
        ZenSpec.replace("document/documentregistry", {
            isImageFile = function(_self, filename)
                return filename:sub(-4) == ".jpg"
            end,
            openDocument = function()
                return {
                    getCoverPageImage = function()
                        return { free = function() end }
                    end,
                    close = function() end,
                }
            end,
        })
        ZenSpec.replace("ui/renderimage", {
            renderImageFile = function()
                return { free = function() end }
            end,
        })
        ZenSpec.fake("ui/uimanager", {
            show = function(_self, widget) messages[#messages + 1] = widget.text end,
            nextTick = function(_self, callback) callback() end,
        })
        ZenSpec.unload("modules/library/metadata_editor")
        ZenSpec.applyFeature("modules/library/metadata_editor")
    end)

    after_each(function()
        _G.ZEN_SPEC_PLUGIN = previous_plugin
        ZenSpec.unload("modules/library/metadata_editor")
    end)

    it("opens the dedicated editor without changing stock BookInfo.show", function()
        local saved_callback = 0
        local restored_callback = 0
        local hardcover_callback = function() end
        local close_parent_callback = function() end
        local result = BookInfo:showFromBookDetails({
            readSetting = function(_self, key)
                assert.are.equal("doc_path", key)
                return "/books/test.epub"
            end,
        }, nil, {
            on_hardcover = hardcover_callback,
            close_parent_callback = close_parent_callback,
            on_saved = function(file, draft)
                assert.are.equal("/books/test.epub", file)
                assert.are.equal("Changed", draft.title)
                saved_callback = saved_callback + 1
            end,
            on_restored = function(file)
                assert.are.equal("/books/test.epub", file)
                restored_callback = restored_callback + 1
            end,
        })

        assert.is_true(result.editor)
        assert.are.equal("stock details", BookInfo:show("/books/test.epub"))
        assert.are.equal("/books/test.epub", shown.file)
        assert.are.equal("Test title", shown.metadata.title)
        assert.are.equal("Test series", shown.metadata.series_name)
        assert.is_true(shown.edits_embedded)
        assert.is_true(shown.can_restore)
        assert.is_false(shown.has_custom_cover)
        assert.are.equal(hardcover_callback, shown.on_hardcover)
        assert.are.equal(close_parent_callback, shown.on_close_all)
        assert.is_function(shown.on_open_with)
        assert.is_function(shown.on_cover)
        assert.is_function(shown.on_rename)

        local draft = { title = "Changed" }
        local completed
        local restore_available
        local editor = {
            file = "/books/test.epub",
            cancelSave = function() end,
            isMetadataDirty = function() return true end,
            getPendingCover = function() end,
            setRestoreAvailable = function(_self, available)
                restore_available = available
            end,
            completeSave = function(_self, ok, err) completed = { ok, err } end,
        }
        assert.is_nil(shown.on_save(draft, editor))
        assert.is_table(confirmation)
        confirmation.ok_callback()
        assert.are.same({
            file = "/books/test.epub",
            draft = draft,
            options = { keep_backup = false },
        }, saved)
        assert.is_true(completed[1])
        assert.is_false(restore_available)
        assert.are.equal("Save these changes inside the EPUB?", confirmation.text)
        assert.are.equal(1, saved_callback)
        assert.is_true(shown.on_restore({ file = "/books/test.epub" }))
        assert.are.equal("/books/test.epub", restored)
        assert.are.equal(1, restored_callback)
    end)

    it("uses KOReader's provider, rename, and custom-cover paths", function()
        BookInfo:showFromBookDetails("/books/test.epub")
        local fullscreen
        local close_all
        local editor = {
            file = "/books/test.epub",
            getDraft = function() return shown.metadata end,
            getPendingCover = function(self) return self.pending_cover end,
            setPendingCover = function(self, path) self.pending_cover = path end,
            clearPendingCover = function(self) self.pending_cover = nil end,
            getCoverComparisonHeight = function() return 150 end,
            paintCoverComparison = function() end,
            showCoverFullscreen = function(_self, x, width)
                fullscreen = { x, width }
            end,
            _requestClose = function(_self, value) close_all = value end,
            isMetadataDirty = function() return false end,
            showError = function(_self, err) error(err) end,
        }
        shown.on_open_with(editor)
        shown.on_cover(editor)
        assert.are.equal("Cover", cover_picker.title)
        assert.are.equal(150, cover_picker.header_height)
        assert.is_true(cover_picker.footer_buttons_under_header)
        assert.is_true(cover_picker.hide_header_divider)
        assert.matches("resources/icons/mdlight/close.svg$",
            cover_picker.title_action_icon)
        cover_picker.title_action_callback()
        assert.is_true(close_all)
        assert.is_function(cover_picker.paint_header)
        assert.is_function(cover_picker.on_header_tap)
        cover_picker.on_header_tap(400, 20, 600, 150)
        assert.are.same({ 400, 600 }, fullscreen)
        assert.is_true(cover_picker.footer_buttons[1].keep_open)
        assert.is_true(cover_picker.footer_buttons[2].keep_open)
        assert.is_false(cover_picker.footer_buttons[1].filled == true)
        assert.is_true(cover_picker.footer_buttons[2].filled)
        assert.are.equal(cover_picker, editor._cover_picker)
        cover_picker.on_select(cover_picker.footer_buttons[1])
        assert.is_table(cover_chooser)
        assert.is_true(cover_chooser.file_filter("cover.jpg"))
        cover_chooser.onConfirm("/images/cover.jpg")
        assert.are.equal("/images/cover.jpg", editor.pending_cover)
        assert.are.equal("Clear", cover_picker.footer_buttons[3].text)
        assert.is_false(cover_picker.footer_buttons[3].filled == true)
        assert.is_nil(custom_cover)
        assert.is_true(shown.on_save(shown.metadata, editor))
        assert.are.equal("/images/cover.jpg", custom_cover)
        cover_picker.on_select(cover_picker.footer_buttons[3])
        assert.is_nil(editor.pending_cover)

        local source = os.tmpname() .. ".epub"
        local handle = assert(io.open(source, "wb"))
        assert(handle:write("fixture"))
        handle:close()
        editor.file = source
        local basename = require("ffi/util").basename(source) .. ".renamed.epub"
        local destination = assert(shown.on_rename(basename, editor))
        assert.are.equal("file",
            require("libs/libkoreader-lfs").attributes(destination, "mode"))
        os.remove(destination)
    end)

    it("shows a friendly error when metadata cannot be loaded", function()
        Service.load = function() return nil, "open_book" end

        assert.is_false(BookInfo:showFromBookDetails("/books/test.epub"))
        assert.are.same({ "Close this book before editing its metadata." }, messages)
        assert.is_nil(shown)
    end)

    it("keeps only the cover dirty when it fails after metadata is saved", function()
        BookInfo.setCustomCoverFromImage = function() error("write failed") end
        BookInfo:showFromBookDetails("/books/test.epub")
        local marked = false
        local completed
        local editor = {
            file = "/books/test.epub",
            isMetadataDirty = function() return true end,
            getPendingCover = function() return "/images/cover.jpg" end,
            markMetadataSaved = function() marked = true end,
            cancelSave = function() end,
            setRestoreAvailable = function() end,
            completeSave = function(_self, ok, err) completed = { ok, err } end,
        }

        shown.on_save({ title = "Changed" }, editor)
        confirmation.ok_callback()

        assert.is_true(marked)
        assert.is_nil(completed[1])
        assert.matches("Metadata was saved", completed[2], 1, true)
    end)

    it("retains EPUB backups when enabled in metadata settings", function()
        _G.ZEN_SPEC_PLUGIN.config.metadata.epub_backup = true
        BookInfo:showFromBookDetails("/books/test.epub")
        local restore_available
        local editor = {
            file = "/books/test.epub",
            isMetadataDirty = function() return true end,
            getPendingCover = function() end,
            cancelSave = function() end,
            setRestoreAvailable = function(_self, available)
                restore_available = available
            end,
            completeSave = function() end,
        }

        shown.on_save({ title = "Changed" }, editor)
        assert.matches("restorable backup", confirmation.text, 1, true)
        confirmation.ok_callback()

        assert.is_true(saved.options.keep_backup)
        assert.is_true(restore_available)
    end)
end)
