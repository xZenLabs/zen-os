-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Context menu: plugin actions, Edit order and moving selected files.
describe("folder cover context-menu integration", function()
    local ctx = require("fixtures/context_menu")()

    it("keeps inline icons in plugin actions and preserves Edit ordering", function()
        local shown = {}
        local closed = {}
        local details_options
        local editor_options
        local editor_file
        local plugin_args
        local plugin_action_called = false
        local plugin_action_error
        local refresh_action_built = false
        local refreshed = {}
        local deleted_bookinfo
        local FileChooser = {
            show_filter = {},
            show_file = function() return true end,
        }
        local file_chooser = {
            name = "filemanager",
            path = "/library",
            showFileDialog = function() return "stock" end,
            refreshPath = function() end,
        }
        local FileManager = {
            moveFile = function() return true end,
            setupLayout = function() end,
            file_dialog_added_buttons = {
                function()
                    refresh_action_built = true
                    return {{ text = "Refresh cached book information" }}
                end,
                function(file, is_file, book_props)
                    plugin_args = { file, is_file, book_props }
                    return {
                        {
                            text = "\u{ECF8}  Incognito",
                            icon = "plugin.svg",
                            callback = function()
                                assert.are.equal(file_chooser,
                                    require("apps/filemanager/filemanager").getMenuInstance())
                                if plugin_action_error then error(plugin_action_error) end
                                plugin_action_called = true
                                return "plugin action"
                            end,
                        },
                        {
                            text_func = function() return "\u{EDD3}  Dynamic action" end,
                        },
                        { text = "\u{EB89}  ZenFM Send" },
                    }
                end,
                function() error("broken plugin") end,
                index = { coverbrowser_2 = 1 },
            },
        }
        function FileManager.getMenuInstance() return FileManager.instance.file_chooser end
        local bookinfo = {
            showFromBookDetails = function(_self, file, _props, options)
                editor_file = file
                editor_options = options
            end,
        }
        local file_manager = {
            file_chooser = file_chooser,
            bookinfo = bookinfo,
        }
        FileManager.instance = file_manager
        local context_menu_config = { allow_delete = true }
        _G.ZEN_SPEC_PLUGIN = {
            config = { context_menu = context_menu_config },
        }

        local ButtonDialog = ctx.widget_class()
        function ButtonDialog:new(options)
            options.buttontable = { buttons_layout = options.buttons }
            for _i, row in ipairs(options.buttons) do
                for _j, button in ipairs(row) do
                    button.text = button.text_func and button.text_func() or button.text
                    button.label_widget = { face = {}, free = function() end }
                    button.label_container = { dimen = { w = 400, h = 40 } }
                end
            end
            self.init(options)
            return options
        end
        function ButtonDialog.init() end

        ctx.install_stubs({
            ButtonDialog = ButtonDialog,
            FileChooser = FileChooser,
            FileManager = FileManager,
            Files = { isManaged = function() return false end },
            UIManager = {
                show = function(_self, widget) shown[#shown + 1] = widget end,
                close = function(_self, widget) closed[#closed + 1] = widget end,
                nextTick = function(_self, callback) callback() end,
            },
            ConfigManager = { get = function() return {} end },
            ffiUtil = {
                realpath = function(path) return path end,
                dirname = function(path) return path:match("^(.*)/") end,
            },
            Cover = {
                BORDER_SIZE = 1,
                getRatio = function() return 2 / 3 end,
                makeCover = function()
                    return { free = function() end }, 80, 120
                end,
            },
            BookInfoManager = {
                getBookInfo = function()
                    return { title = "Book", authors = "Author" }
                end,
                deleteBookInfo = function(_, file) deleted_bookinfo = file end,
            },
            BookDetails = {
                showFile = function(_file, options) details_options = options end,
            },
            MetadataService = {
                refreshLibrary = function(_file_manager, file)
                    refreshed[#refreshed + 1] = file
                end,
            },
            SharedState = { get = function() end },
            ArchiveActions = {
                contextRow = function()
                    return {{ text = "\u{F19C}  Archive" }}
                end,
            },
            paths = {
                getHomeDir = function() return "/library" end,
                isInHomeDir = function() return true end,
                isHomeRoot = function() return false end,
                isPrimaryHomeRoot = function() return false end,
            },
        })
        require("common/ui/glyph_icons").install()
        ctx.apply_patch()
        FileManager.setupLayout(file_manager)

        file_chooser:showFileDialog({
            path = "/library/book.epub",
            is_file = true,
            _zen_collection_name = "Test",
        })
        local dialog = shown[#shown]
        assert.is_nil(ctx.find_button(dialog, "Archive"))
        assert.is_nil(ctx.find_button(dialog, "More"))
        assert.is_nil(ctx.find_button(dialog, "Move"))
        assert.is_nil(plugin_args)

        context_menu_config.show_archive = true
        file_chooser:showFileDialog({ path = "/library/book.epub", is_file = true })
        dialog = shown[#shown]
        assert.is_nil(ctx.find_button(dialog, "Archive"))
        assert(ctx.find_button(dialog, "More")).callback()
        assert.are.equal(1, #shown[#shown].buttons)
        assert.is_not_nil(ctx.find_button(shown[#shown], "Archive"))
        assert.is_nil(plugin_args)

        context_menu_config.show_plugin_actions = true
        file_chooser:showFileDialog({
            path = "/library/book.epub",
            is_file = true,
            _zen_collection_name = "Test",
        })
        dialog = shown[#shown]
        assert.is_nil(ctx.find_button(dialog, "Archive"))
        local more = assert(ctx.find_button(dialog, "More"))
        assert.matches("more-icon", more.text, 1, true)
        more.callback()
        local more_dialog = shown[#shown]
        assert.is_false(refresh_action_built)
        assert.is_nil(ctx.find_button(more_dialog, "Refresh cached book information"))
        assert.are.equal("/library/book.epub", plugin_args[1])
        assert.is_true(plugin_args[2])
        assert.are.equal("Book", plugin_args[3].title)
        assert.are.equal(4, #more_dialog.buttons)
        assert.matches("\u{F19C}", assert(ctx.find_button(more_dialog, "Archive")).text, 1, true)
        assert.are.equal(1, #more_dialog.buttons[1])
        assert.are.equal(1, #more_dialog.buttons[2])
        assert.are.equal("\u{ECF8}  Incognito", more_dialog.buttons[1][1].text)
        assert.are.equal("Incognito", more_dialog.buttons[1][1].label_widget.text)
        assert.is_true(ctx.has_widget_text(more_dialog.buttons[1][1].label_container, "\u{ECF8}"))
        assert.is_nil(more_dialog.buttons[1][1].icon)
        assert.are.equal("left", more_dialog.buttons[1][1].align)
        assert.are.equal("\u{EDD3}  Dynamic action", more_dialog.buttons[2][1].text_func())
        assert.are.equal("Dynamic action", more_dialog.buttons[2][1].label_widget.text)
        assert.is_true(ctx.has_widget_text(more_dialog.buttons[2][1].label_container, "\u{EDD3}"))
        assert.are.equal("ZenFM Send", more_dialog.buttons[3][1].label_widget.text)
        assert.is_true(ctx.has_widget_text(more_dialog.buttons[3][1].label_container, "\u{EB89}"))
        assert(ctx.find_button(more_dialog, "Incognito")).callback()
        assert.is_true(plugin_action_called)

        context_menu_config.show_archive = false
        file_chooser:showFileDialog({ path = "/library/book.epub", is_file = true })
        assert(ctx.find_button(shown[#shown], "More")).callback()
        assert.are.equal(3, #shown[#shown].buttons)
        assert.is_nil(ctx.find_button(shown[#shown], "Archive"))

        FileManager.instance = nil
        local get_menu_instance = FileManager.getMenuInstance
        file_chooser:showFileDialog({ path = "/library/book.epub", is_file = true, _zen_home_context = true })
        assert(ctx.find_button(shown[#shown], "More")).callback()
        local plugin_callback = assert(ctx.find_button(shown[#shown], "Incognito")).callback
        assert.are.equal("plugin action", plugin_callback())
        assert.is_nil(FileManager.instance)
        assert.are.equal(get_menu_instance, FileManager.getMenuInstance)
        plugin_action_error = "plugin callback failed"
        local ok, err = pcall(plugin_callback)
        assert.is_false(ok)
        assert.matches(plugin_action_error, err, 1, true)
        assert.is_nil(FileManager.instance)
        assert.are.equal(get_menu_instance, FileManager.getMenuInstance)
        plugin_action_error = nil
        FileManager.instance = file_manager

        FileManager.file_dialog_added_buttons = nil
        context_menu_config.show_archive = true
        file_chooser:showFileDialog({ path = "/library/book.epub", is_file = true })
        assert(ctx.find_button(shown[#shown], "More")).callback()
        assert.are.equal(1, #shown[#shown].buttons)
        assert.is_not_nil(ctx.find_button(shown[#shown], "Archive"))

        file_chooser:showFileDialog({
            path = "/library/book.epub",
            is_file = true,
            _zen_collection_name = "Test",
        })
        dialog = shown[#shown]
        assert(ctx.find_button(dialog, "Details")).callback()
        assert.is_nil(details_options.edit_callback)
        assert.is_false(details_options.home_context)
        assert.are.equal(_G.ZEN_SPEC_PLUGIN, details_options.plugin)
        assert.is_nil(ctx.find_button(dialog, "Edit metadata"))

        assert(ctx.find_button(dialog, "Edit")).callback()
        local edit_dialog = shown[#shown]
        assert.matches("Move", edit_dialog.buttons[1][1].text, 1, true)
        assert.is_nil(ctx.find_button(edit_dialog, "Archive"))
        ctx.replace("docsettings", {})
        ctx.replace("readhistory", {})
        assert(ctx.find_button(edit_dialog, "Move")).callback()
        assert.are.equal(edit_dialog, closed[#closed])
        assert.are.equal("Move to…", shown[#shown].title)
        assert.are.equal("/library", shown[#shown].path)
        assert.are.equal("/library", shown[#shown].src_dir)
        assert.matches("Edit metadata", edit_dialog.buttons[#edit_dialog.buttons - 1][1].text,
            1, true)
        assert.matches("Delete", edit_dialog.buttons[#edit_dialog.buttons][1].text, 1, true)
        assert(ctx.find_button(edit_dialog, "Edit metadata")).callback()
        assert.are.equal("/library/book.epub", editor_file)
        assert.is_table(editor_options)
        editor_options.on_renamed("/library/renamed.epub")
        editor_options.on_saved("/library/renamed.epub")
        editor_options.on_restored("/library/renamed.epub")
        assert.are.same({
            "/library/renamed.epub",
            "/library/renamed.epub",
            "/library/renamed.epub",
        }, refreshed)

        file_chooser:showFileDialog({
            path = "/library/book.epub", is_file = true,
            _zen_home_context = true, _zen_disable_select = true,
        })
        local home_dialog = shown[#shown]
        assert.is_nil(ctx.find_button(home_dialog, "Refresh"))
        assert(ctx.find_button(home_dialog, "Edit")).callback()
        assert.is_nil(ctx.find_button(shown[#shown], "Move"))
        assert(ctx.find_button(shown[#shown], "Refresh")).callback()
        assert.are.equal("/library/book.epub", deleted_bookinfo)

        file_chooser:showFileDialog({
            path = "/library/book.epub", is_file = true,
            _zen_home_context = true, _zen_hide_edit = true,
            _zen_widget_settings = function() end,
        })
        assert.is_nil(ctx.find_button(shown[#shown], "Edit"))
        assert.is_table(ctx.find_button(shown[#shown], "Widget settings"))
        assert.is_nil(ctx.find_button(shown[#shown], "Edit layout"))

        file_chooser:showFileDialog({
            path = "/library/book.epub", is_file = true, _zen_home_context = true,
            _zen_widget_settings = function() end, _zen_edit_layout = function() end,
        })
        local layout_buttons = shown[#shown].buttons
        local settings_row, layout_row
        for i, row in ipairs(layout_buttons) do
            local text = row[1] and row[1].text or ""
            if text:find("Widget settings", 1, true) then settings_row = i end
            if text:find("Edit layout", 1, true) then layout_row = i end
        end
        assert.are.equal(settings_row + 1, layout_row)

        local kindle_refreshes = 0
        file_chooser:showFileDialog({
            path = "/mnt/us/documents/kindle.kfx",
            is_file = true,
            _zen_home_context = true,
            _zen_kindle_book = true,
        })
        assert.is_nil(ctx.find_button(shown[#shown], "Refresh"))
        assert.is_nil(ctx.find_button(shown[#shown], "Edit"))

        file_chooser:showFileDialog({
            path = "/cache/kindle.epub",
            is_file = true,
            _zen_home_context = true,
            _zen_kindle_book = true,
            _zen_kindle_processed = true,
            _zen_refresh = function() kindle_refreshes = kindle_refreshes + 1 end,
            _zen_extra_buttons = { {{ text = "Clear cache" }} },
        })
        local kindle_dialog = shown[#shown]
        assert.is_nil(ctx.find_button(kindle_dialog, "Refresh"))
        assert.is_true(ctx.has_widget_text(kindle_dialog._added_widgets[1], "Kindle Library"))
        assert.is_truthy(ctx.find_button(kindle_dialog, "Details"))
        assert.is_truthy(ctx.find_button(kindle_dialog, "Read status"))
        assert.is_truthy(ctx.find_button(kindle_dialog, "Clear cache"))
        assert.is_truthy(ctx.find_button(kindle_dialog, "Add to collection"))
        assert(ctx.find_button(kindle_dialog, "Edit")).callback()
        local kindle_edit_dialog = shown[#shown]
        assert.are.equal(2, #kindle_edit_dialog.buttons)
        assert.is_nil(ctx.find_button(kindle_edit_dialog, "Cut"))
        assert.is_nil(ctx.find_button(kindle_edit_dialog, "Copy"))
        assert.is_nil(ctx.find_button(kindle_edit_dialog, "Paste"))
        assert.is_nil(ctx.find_button(kindle_edit_dialog, "Delete"))
        assert(ctx.find_button(kindle_edit_dialog, "Refresh")).callback()
        assert.are.equal("/cache/kindle.epub", deleted_bookinfo)
        assert(ctx.find_button(kindle_edit_dialog, "Edit metadata")).callback()
        assert.are.equal("/cache/kindle.epub", editor_file)
        assert.is_table(editor_options)
        editor_options.on_saved("/cache/kindle.epub")
        assert.are.equal("/cache/kindle.epub", refreshed[#refreshed])
        assert.are.equal(0, kindle_refreshes)
    end)

    it("keeps selected copy pending and moves selected files through the directory chooser", function()
        local shown, pasted = {}, {}
        local tree = {
            ["/"] = { "home", "etc", "proc", "mnt", "library" },
            ["/home"] = { "user" }, ["/home/user"] = {},
            ["/etc"] = {}, ["/proc"] = {},
            ["/mnt"] = { "us" }, ["/mnt/us"] = {},
            ["/library"] = { "home", "proc", "notes.sdr", "outside_link", "target" },
            ["/library/home"] = {}, ["/library/proc"] = {},
            ["/library/notes.sdr"] = {}, ["/library/target"] = {},
            ["/library/outside_link"] = {},
            ["/library/extra"] = {},
            ["/external/books"] = { "novels" }, ["/external/books/novels"] = {},
        }
        local preview, preview_entries, preview_options = {}, nil, nil
        local decorated_cover
        local skip_second = false
        local summaries, added = {}, {}
        local chooser = {
            path = "/library",
            showFileDialog = function() end,
            refreshPath = function() end,
            changeToPath = function(self, path) self.path = path end,
            onFileSelect = function() error("unexpected selection fallback") end,
        }
        local FileChooser = { show_filter = {}, show_file = function() return true end }
        local PathChooser = ctx.widget_class()
        function PathChooser:new(values)
            return setmetatable(values, { __index = self })
        end
        function PathChooser:getMenuItemMandatory() end
        function PathChooser:show_dir() return true end
        function PathChooser:changeToPath(path) self.path = path end
        local FileManager = {
            setupLayout = function() end,
            moveFile = function() return true end,
            copyFile = function(self, file) self.clipboard = file end,
            cutFile = function(self, file) self.clipboard = file end,
        }
        local fm = setmetatable({ file_chooser = chooser }, { __index = FileManager })
        FileManager.instance = fm
        function fm:onToggleSelectMode()
            if self.selected_files then self.selected_files = nil
            else self.selected_files = {} end
        end
        function fm:pasteSelectedFiles(overwrite, folder)
            pasted[#pasted + 1] = {
                files = {
                    ["/library/a.epub"] = self.selected_files["/library/a.epub"],
                    ["/library/b.epub"] = self.selected_files["/library/b.epub"],
                },
                cut = self.cutfile,
                overwrite = overwrite,
                folder = folder,
            }
            if skip_second then
                self.selected_files["/library/a.epub"] = nil
            else
                for file in pairs(self.selected_files) do self.selected_files[file] = nil end
                self:onToggleSelectMode()
            end
        end
        ctx.install_stubs({
            FileChooser = FileChooser,
            FileManager = FileManager,
            PathChooser = PathChooser,
            Files = { isManaged = function() return false end, slotCount = function() return 0 end },
            Cover = {
                BORDER_SIZE = 1,
                getMode = function() return "none" end,
                getRatio = function() return 3 / 4 end,
                makeCover = function(path, fake_chooser, options)
                    preview_entries = fake_chooser:genItemTableFromPath(path)
                    preview_options = options
                    return preview
                end,
            },
            paths = {
                getHomeDir = function() return "/library" end,
                isInThemedDir = function() return true end,
                isHomeRoot = function() return false end,
                isPrimaryHomeRoot = function() return false end,
            },
            ConfigManager = { get = function()
                return { additional_home_dirs = { "/library/extra", "/external/books" } }
            end },
            ffiUtil = {
                realpath = function(path)
                    if path == "/library/outside_link" then return "/etc" end
                    return path
                end,
                basename = function(path) return path:match("([^/]+)$") end,
                dirname = function(path)
                    local parent = path:match("^(.*)/[^/]+$")
                    return parent and parent ~= "" and parent or "/"
                end,
                strcoll = function(a, b) return a < b end,
                template = function(str, value) return str:gsub("%%1", tostring(value)) end,
            },
            UIManager = {
                show = function(_self, widget) shown[#shown + 1] = widget end,
                close = function() end,
                setDirty = function() end,
            },
            SharedState = { get = function() end },
            lfs = {
                dir = function(path)
                    local entries, index = tree[path] or {}, 0
                    return function()
                        index = index + 1
                        return entries[index]
                    end
                end,
                attributes = function(path, field)
                    if tree[path] and field == "mode" then
                        return "directory"
                    end
                end,
            },
            BookStatus = { acknowledgeNewVersion = function() end, invalidate = function() end },
            ReadCollection = {
                coll = { Favorites = {} },
                default_collection_name = "Favorites",
                isFileInCollection = function() return false end,
                addItemsMultiple = function(_self, files)
                    for file in pairs(files) do added[file] = true end
                end,
                write = function() end,
            },
        })
        ctx.replace("common/ui/icons/icon_utils", { resolveLocalIcon = function(_dir, name) return name end,
        })
        ctx.replace("modules/library/cover_art/cover_common", {
            decorate_cover_frame = function(frame)
                decorated_cover = frame
                return frame
            end,
        })
        ctx.replace("common/ui/icons/inline_icon_map", {
            copy = "copy", move = "move", delete = "delete", clear = "clear",
            read_status = "status", status = "unread", reading = "reading",
            tbr = "tbr", on_hold = "on hold", finished = "finished",
            arrow_right = ">",
        })
        local BookList = ctx.widget_class()
        BookList.setBookInfoCacheProperty = function() end
        ctx.replace("ui/widget/booklist", BookList)
        ctx.replace("ui/widget/menu", ctx.widget_class())
        ctx.replace("ui/widget/titlebar", ctx.widget_class())
        ctx.replace("docsettings", {
            open = function(_self, file)
                return {
                    file = file,
                    readSetting = function() return {} end,
                    delSetting = function() end,
                }
            end,
        })
        ctx.replace("apps/filemanager/filemanagerutil", {
            saveSummary = function(doc, summary) summaries[doc.file] = summary.status end,
        })
        ctx.replace("common/books/tbr_index", {
            collectionName = function() return "To Be Read" end,
            setExplicit = function() end,
            refreshPath = function() end,
            collectionChanged = function() end,
        })
        ctx.replace("modules/library/pages/standalone_page", {
            apply_background = function() end,
        })
        ctx.replace("ui/widget/confirmbox", {
            new = function(_class, spec)
                spec.addWidget = function() end
                return spec
            end,
        })
        ctx.replace("ui/widget/checkbutton", ctx.widget_class())
        _G.ZEN_SPEC_PLUGIN = {
            config = {
                context_menu = { allow_delete = true },
                features = { browser_cover_rounded_corners = true },
                uniform_cover_ratio = "3:4",
            },
        }
        ctx.apply_patch()
        fm:setupLayout()

        local selected_item = { path = "/library/a.epub", is_file = true }
        local cover = {}
        local widget = {
            entry = selected_item, _zen_cover_frame = cover, dimen = {},
            update = function() error("mosaic selection rebuilt the cover") end,
        }
        chooser.layout = { { widget } }
        fm.selected_files = {}
        assert.is_true(chooser:onFileSelect(selected_item))
        assert.is_nil(cover.dim)
        assert.are.equal(cover, widget._zen_cover_frame)
        assert.is_true(chooser:onFileSelect(selected_item))
        assert.is_nil(cover.dim)

        do
            fm.selected_files = { ["/library/a.epub"] = true, ["/library/b.epub"] = true }
            fm:onShowPlusMenu()
            local header_row = shown[#shown]._added_widgets[1][1]
            assert.is_nil(shown[#shown].title)
            assert.is_nil(shown[#shown].item_table)
            assert.are.equal(preview, header_row[1])
            assert.are.equal("2 files", header_row[3][1].text)
            assert.is_true(preview_options.is_folder)
            assert.are.equal(105, preview_options.max_w)
            assert.are.equal(preview, decorated_cover)
            assert.are.same({ "/library/a.epub", "/library/b.epub" },
                { preview_entries[1].path, preview_entries[2].path })
            assert.is_true(ctx.find_button(shown[#shown], "Delete").enabled)
            assert.is_truthy(ctx.find_button(shown[#shown], "Read status"))
            assert.is_truthy(ctx.find_button(shown[#shown], "Add to collection"))
            assert.is_truthy(ctx.find_button(shown[#shown], "Exit select mode"))
            assert(ctx.find_button(shown[#shown], "Copy")).callback()
            assert.is_nil(fm.selected_files)
            assert.is_true(fm._zen_selected_clipboard.files["/library/a.epub"])
            chooser:changeToPath("/library/target")
            fm:pasteSelectedFilesFromZenClipboard(chooser.path)
            shown[#shown].ok_callback()
            assert.are.same({
                files = { ["/library/a.epub"] = true, ["/library/b.epub"] = true },
                cut = false,
                overwrite = false,
                folder = "/library/target",
            }, pasted[#pasted])
            assert.is_nil(fm._zen_selected_clipboard)
        end

        fm.selected_files = {}
        assert.is_true(chooser:onFileSelect(selected_item))
        fm.selected_files["/library/b.epub"] = true
        fm:onShowPlusMenu()
        assert(ctx.find_button(shown[#shown], "Move")).callback()
        local destination_chooser = shown[#shown]
        assert.is_true(destination_chooser.select_directory)
        assert.are.equal("/library", destination_chooser.path)
        assert.are.same({ "/library/extra", "/external/books" }, destination_chooser.extra_roots)
        assert.are.equal("/library", destination_chooser.home_root)
        table.insert(destination_chooser.extra_roots, "")
        assert.is_true(fm.selected_files["/library/a.epub"])
        assert.is_nil(cover.dim)
        assert.are.equal(cover, widget._zen_cover_frame)
        assert.is_nil(fm._zen_selected_clipboard)
        assert.are.equal(1, #pasted)
        local destinations = destination_chooser:genItemTableFromPath("/library")
        assert.is_nil(destinations[1].is_go_up)
        assert.are.equal("/library", destinations[1].path)
        local listed = {}
        for _i, entry in ipairs(destinations) do listed[entry.path] = true end
        assert.is_true(listed["/library/home"])
        assert.is_true(listed["/external/books"])
        assert.is_true(listed["/external/books/novels"])
        assert.is_nil(listed["/library/proc"])
        assert.is_nil(listed["/library/notes.sdr"])
        assert.is_nil(listed["/library/outside_link"])
        assert.are.same({}, destination_chooser:genItemTableFromPath("/"))
        assert.are.same({}, destination_chooser:genItemTableFromPath("/home"))
        destination_chooser:onMenuSelect({ path = "/" })
        destination_chooser:onMenuSelect({ path = "/library/outside_link" })
        destination_chooser:changeToPath("/")
        assert.are.equal("/library", destination_chooser.path)
        destination_chooser:onMenuHold({ path = "/external/books" })
        assert.are.equal("/external/books", destination_chooser.path)
        local external = destination_chooser:genItemTableFromPath("/external/books")
        assert.is_nil(external[1].is_go_up)
        listed = {}
        for _i, entry in ipairs(external) do listed[entry.path] = entry end
        assert.is_true(listed["/library"].is_go_up)
        destination_chooser:onMenuHold({ path = "/external/books/novels" })
        assert.are.equal("/external/books/novels", destination_chooser.path)
        destination_chooser:onMenuSelect(listed["/library"])
        assert.are.equal("/library", destination_chooser.path)
        destination_chooser:onMenuHold({ path = "/library/target" })
        local target_items = destination_chooser:genItemTableFromPath("/library/target")
        assert.is_true(target_items[1].is_go_up)
        assert.are.equal("/library", target_items[1].path)
        destination_chooser:onMenuSelect(target_items[1])
        assert.are.equal("/library", destination_chooser.path)
        assert.are.equal(1, #pasted)
        assert.is_true(fm.selected_files["/library/a.epub"])
        destination_chooser:onMenuSelect({ path = "/library/target" })
        assert.are.same({
            files = { ["/library/a.epub"] = true, ["/library/b.epub"] = true },
            cut = true, overwrite = false, folder = "/library/target",
        }, pasted[#pasted])
        assert.is_nil(fm.selected_files)

        fm.selected_files = { ["/library/a.epub"] = true, ["/library/b.epub"] = true }
        fm:onShowPlusMenu()
        assert(ctx.find_button(shown[#shown], "Copy")).callback()
        skip_second = true
        fm:pasteSelectedFilesFromZenClipboard("/library/target")
        shown[#shown].ok_callback()
        assert.is_nil(fm.selected_files)
        assert.are.same({ ["/library/b.epub"] = true }, fm._zen_selected_clipboard.files)
        skip_second = false
        fm:pasteSelectedFilesFromZenClipboard("/library/target")
        shown[#shown].ok_callback()
        assert.are.same({ ["/library/b.epub"] = true }, pasted[#pasted].files)
        assert.is_nil(fm._zen_selected_clipboard)

        fm.selected_files = { ["/library/a.epub"] = true, ["/library/b.epub"] = true }
        fm:onShowPlusMenu()
        assert(ctx.find_button(shown[#shown], "Read status")).callback()
        assert(ctx.find_button(shown[#shown], "Finished")).callback()
        assert.are.same({ ["/library/a.epub"] = "complete", ["/library/b.epub"] = "complete" }, summaries)

        fm:onShowPlusMenu()
        assert(ctx.find_button(shown[#shown], "Add to collection")).callback()
        local picker = shown[#shown]
        picker.onMenuSelect(picker, picker.item_table[1])
        assert.are.same({ ["/library/a.epub"] = true, ["/library/b.epub"] = true }, added)

        fm.selected_files = { ["/library/a.epub"] = true }
        fm:onShowPlusMenu()
        assert.are.equal("1 file", shown[#shown]._added_widgets[1][1][3][1].text)
        assert(ctx.find_button(shown[#shown], "Exit select mode")).callback()
        assert.is_nil(fm.selected_files)
    end)
end)
