-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Context menu: book dialogs, cover flashes and sort order.
describe("folder cover context-menu integration", function()
    local ctx = require("fixtures/context_menu")()

    it("shows an updated finished book as New in Read status and allows acknowledging it", function()
        local shown = {}
        local cfg = { group_view = { file_updates_as_new = true } }
        local values = { summary = { status = "complete" }, percent_finished = 1, zen_new_mtime = 100 }
        local doc = {
            data = { doc_path = "/books/book.epub" },
            readSetting = function(_self, key) return values[key] end,
            saveSetting = function(_self, key, value) values[key] = value end,
        }
        local chooser = { name = "filemanager", path = "/books", refreshPath = function() end }
        local fm = { file_chooser = chooser }
        local FileManager = { instance = fm, setupLayout = function() end, moveFile = function() end }
        ctx.install_stubs({
            FileChooser = { show_filter = {}, show_file = function() return true end },
            FileManager = FileManager,
            Files = { isManaged = function() return false end },
            ConfigManager = { get = function() return cfg end },
            UIManager = {
                show = function(_self, widget) shown[#shown + 1] = widget end,
                close = function() end,
                nextTick = function(_self, callback) callback() end,
            },
            Cover = {
                BORDER_SIZE = 1,
                getRatio = function() return 2 / 3 end,
                makeCover = function() return {}, 80, 120 end,
            },
            BookInfoManager = { getBookInfo = function() return { title = "Book" } end },
            lfs = {
                attributes = function(_path, attribute)
                    return attribute and 200 or { mode = "file", modification = 200 }
                end,
            },
            paths = {
                getHomeDir = function() return "/books" end,
                isInHomeDir = function() return true end,
                isHomeRoot = function() return false end,
                isPrimaryHomeRoot = function() return false end,
            },
        })
        ctx.replace("common/books/book_status", nil)
        ctx.replace("docsettings", { open = function() return doc end })
        ctx.replace("ui/widget/booklist", { setBookInfoCacheProperty = function() end })
        ctx.replace("apps/filemanager/filemanagerutil", { saveSummary = function() end })
        ctx.replace("common/books/tbr_index", {
            isExplicit = function() return false end,
            setExplicit = function() end,
            refreshPath = function() end,
        })
        ctx.replace("common/ui/icons/inline_icon_map", {
            arrow_right = ">", read_status = "status", status = "unread", reading = "reading",
            tbr = "tbr", on_hold = "on hold", finished = "finished", details = "details", edit = "edit",
        })
        ctx.apply_patch()
        FileManager.setupLayout(fm)
        local item = { path = "/books/book.epub", is_file = true }
        local function open_status()
            chooser:showFileDialog(item)
            assert(ctx.find_button(shown[#shown], "Read status")).callback()
            return shown[#shown]
        end

        local dialog = open_status()
        assert.matches("New  \u{2713}", assert(ctx.find_button(dialog, "New")).text, 1, true)
        assert.is_false(ctx.find_button(dialog, "New").enabled)
        assert.is_true(ctx.find_button(dialog, "Finished").enabled)
        assert.are.equal("complete", values.summary.status)
        assert.are.equal(100, values.zen_new_mtime)

        cfg.group_view.file_updates_as_new = false
        dialog = open_status()
        assert.matches("Finished  \u{2713}", ctx.find_button(dialog, "Finished").text, 1, true)
        assert.is_false(ctx.find_button(dialog, "Finished").enabled)

        cfg.group_view.file_updates_as_new = true
        dialog = open_status()
        ctx.find_button(dialog, "Finished").callback()
        assert.are.equal(200, values.zen_new_mtime)
        assert.are.equal("complete", values.summary.status)
        assert.is_false(ctx.find_button(open_status(), "Finished").enabled)

        values.summary.status = nil
        values.percent_finished = nil
        assert.is_false(ctx.find_button(open_status(), "Unread").enabled)
    end)

    it("flashes only the painted context-menu cover and skips closed dialogs", function()
        local scheduled, flashes = {}, {}
        local top_widget
        local opening_calls = 0
        local ButtonDialog = ctx.widget_class()
        function ButtonDialog:new(options)
            options.onShow = function() opening_calls = opening_calls + 1 end
            return options
        end
        local FileManager = { setupLayout = function() end, moveFile = function() end }
        local chooser = { path = "/library", showFileDialog = function() end }
        local fm = { file_chooser = chooser }
        FileManager.instance = fm
        ctx.install_stubs({
            ButtonDialog = ButtonDialog,
            FileChooser = { show_filter = {}, show_file = function() return true end },
            FileManager = FileManager,
            Files = { isManaged = function() return false end },
            UIManager = {
                show = function(_self, widget)
                    top_widget = widget
                    widget:onShow()
                end,
                tickAfterNext = function(_self, callback) scheduled[#scheduled + 1] = callback end,
                getTopmostVisibleWidget = function() return top_widget end,
                setDirty = function(_self, widget, mode, region, dither)
                    flashes[#flashes + 1] = {
                        widget = widget, mode = mode, region = region, dither = dither,
                    }
                end,
            },
            Cover = {
                BORDER_SIZE = 1,
                getRatio = function() return 2 / 3 end,
                makeCover = function() return { paintTo = function() end }, 80, 120 end,
            },
            BookInfoManager = { getBookInfo = function() return { title = "Book", pages = 100 } end },
            paths = {
                getHomeDir = function() return "/library" end,
                isInHomeDir = function() return true end,
                isHomeRoot = function() return false end,
                isPrimaryHomeRoot = function() return false end,
            },
        })
        ctx.apply_patch()
        FileManager.setupLayout(fm)

        local items = {
            { path = "/library/book.epub", is_file = true, _zen_collection_name = "Test" },
            { path = "/library/folder", is_file = false },
            { _zen_group_files = { "/library/book.epub" }, _zen_group_name = "Group" },
        }
        for index, item in ipairs(items) do
            chooser:showFileDialog(item)
            assert.are.equal(index, opening_calls)
            assert.are.equal(index, #scheduled)
            assert.are.equal(index - 1, #flashes)
            local cover = top_widget._added_widgets[1][1][1]
            cover.dimen = { x = 100, y = 200, w = 80, h = 120 }
            scheduled[index]()
            assert.are.same({ mode = "full", region = cover.dimen, dither = true }, flashes[index])
        end

        top_widget:onShow()
        top_widget = nil
        scheduled[#scheduled]()
        assert.are.equal(3, #flashes)
        chooser:showSortOrderDialog({ title = "Sort order" })
        assert.are.equal(4, #scheduled)

        ctx.color_screen = false
        ctx.apply_patch()
        FileManager.setupLayout(fm)
        local shown = opening_calls
        chooser:showFileDialog(items[1])
        assert.are.equal(shown + 1, opening_calls)
        assert.are.equal(4, #scheduled) -- mono panels skip the cover flash
    end)

    it("scales the sort order dialog with the library font", function()
        local shown
        local ButtonDialog = ctx.widget_class()
        function ButtonDialog:new(options) return options end
        local chooser = { path = "/library", showFileDialog = function() end }
        local fm = { file_chooser = chooser }
        local FileManager = { instance = fm, setupLayout = function() end, moveFile = function() end }
        ctx.install_stubs({
            ButtonDialog = ButtonDialog,
            FileChooser = { show_filter = {}, show_file = function() return true end },
            FileManager = FileManager,
            Files = { isManaged = function() return false end },
            UIManager = { show = function(_self, widget) shown = widget end },
        })
        ctx.replace("common/ui/fonts/library_font", {
            scaleValue = function(value) return value * 2 end,
            getFontName = function() return "library" end,
        })
        ctx.apply_patch()
        FileManager.setupLayout(fm)

        chooser:showSortOrderDialog({ on_select = function() end })

        assert.are.equal(2, #shown.buttons)
        for _i, row in ipairs(shown.buttons) do
            assert.are.equal(40, row[1].font_size)
            assert.are.equal("library", row[1].font_face)
        end
    end)

    it("shows a Home manga context menu with chapter metadata and fullscreen series artwork", function()
        local shown, details_file, details_options = {}, nil, nil
        local cover = {}
        local chooser = { name = "filemanager", path = "/library", showFileDialog = function() return "stock" end }
        local fm = { file_chooser = chooser }
        local FileManager = { instance = fm, moveFile = function() end, setupLayout = function() end }
        _G.ZEN_SPEC_PLUGIN = { config = { context_menu = { show_archive = true, show_plugin_actions = true } } }
        FileManager.file_dialog_added_buttons = { function() error("chapter file actions must stay hidden") end }
        ctx.install_stubs({
            FileChooser = { show_filter = {}, show_file = function() return true end },
            FileManager = FileManager,
            Files = { isManaged = function() return false end },
            UIManager = { show = function(_self, widget) shown[#shown + 1] = widget end, close = function() end },
            Cover = { BORDER_SIZE = 1, getRatio = function() return 2 / 3 end,
                makeCover = function() return cover, 80, 120 end },
            BookInfoManager = { getBookInfo = function()
                return { title = "Manga title", authors = "Manga author", series = "Manga title", series_index = 12.5,
                    chapter_label = 'Ch. 12.5 "Chapter title"', keywords = "Action; Fantasy", pages = 20,
                    cover_bb = cover, has_cover = "Y" }
            end },
            BookDetails = { showFile = function(file, options) details_file, details_options = file, options end },
            paths = { getHomeDir = function() return "/library" end,
                isInHomeDir = function() return true end, isHomeRoot = function() return false end,
                isPrimaryHomeRoot = function() return false end },
        })
        ctx.replace("ui/widget/imageviewer", ctx.widget_class())
        ctx.apply_patch()
        FileManager.setupLayout(fm)
        local file = "/data/rakuyomi/tmpfs/missing.cbz"
        assert.is_true(chooser:showFileDialog({ path = file, is_file = true, _zen_home_context = true,
            _zen_rakuyomi_book = true, _zen_hide_edit = true }))
        local dialog = shown[#shown]
        for _i, text in ipairs({ "Manga title", "Manga author", 'Ch. 12.5 "Chapter title"', "Action, Fantasy" }) do
            assert.is_true(ctx.has_widget_text(dialog._added_widgets[1], text))
        end
        assert.equals(1, #dialog.buttons)
        assert(ctx.find_button(dialog, "Details")).callback()
        assert.equals(file, details_file)
        assert.is_true(details_options.home_context)
        local tap = dialog._added_widgets[1][1][1]
        tap.dimen.contains = function() return true end
        assert.is_true(tap:onTapCover(nil, { pos = { x = 1, y = 1 } }))
        local viewer = shown[#shown]
        assert.equals(cover, viewer.image)
        assert.is_true(viewer.fullscreen)
        assert.is_false(viewer.image_disposable)
    end)

    it("shows a book source's menu wherever its book is long-pressed", function()
        local asked = {}
        local chooser = { name = "filemanager", path = "/library", showFileDialog = function() return "stock" end }
        local fm = { file_chooser = chooser }
        local FileManager = { instance = fm, moveFile = function() end, setupLayout = function() end }
        ctx.install_stubs({
            FileChooser = { show_filter = {}, show_file = function() return true end },
            FileManager = FileManager,
            Files = { isManaged = function() return false end },
        })
        -- ZenOS's own dialog (tested above): only whether it's asked for.
        local dialogs = {}
        ctx.replace("modules/library/context_menu/file_dialog", function(_ctx, _fc, item)
            dialogs[#dialogs + 1] = item.path
        end)
        ctx.replace("common/books/book_sources", {
            showContextMenu = function(menu, item)
                asked[#asked + 1] = { menu = menu, item = item }
                if item.path == "/library/broken.epub" then error("boom") end
                return item.path == "/library/cloud-1.epub"
            end,
        })
        ctx.apply_patch()
        FileManager.setupLayout(fm)

        local item = { path = "/library/cloud-1.epub", is_file = true, _zen_is_history = true }
        assert.is_nil(chooser:showFileDialog(item))
        assert.are.equal(0, #dialogs)
        assert.are.equal(chooser, asked[1].menu)
        assert.are.equal(item, asked[1].item)

        -- Not a source's book, or its source failed: ZenOS's own dialog.
        chooser:showFileDialog({ path = "/library/book.epub", is_file = true })
        chooser:showFileDialog({ path = "/library/broken.epub", is_file = true })
        assert.are.same({ "/library/book.epub", "/library/broken.epub" }, dialogs)

        -- Folders, "..", the current folder and a dialog the Kindle library
        -- asked for itself never go to the sources.
        local before = #asked
        chooser:showFileDialog({ path = "/library/sub", is_file = false })
        chooser:showFileDialog({ path = "/", is_go_up = true })
        chooser:showFileDialog({ path = "/library", is_file = false, _is_current_dir = true })
        chooser:showFileDialog({ path = "/library/cloud-1.epub", is_file = true, _zen_kindle_book = true })
        assert.are.equal(before, #asked)
    end)
end)
