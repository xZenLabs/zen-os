-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Context menu: hidden files, path choosers and folder cover slots.
describe("folder cover context-menu integration", function()
    local ctx = require("fixtures/context_menu")()

    it("hides managed cover files only from the file manager", function()
        local stock_calls = {}
        local FileChooser = {
            show_filter = {},
            show_file = function(self, filename, fullpath)
                stock_calls[#stock_calls + 1] = {
                    name = self.name,
                    filename = filename,
                    fullpath = fullpath,
                }
                return "stock"
            end,
        }
        local FileManager = {
            moveFile = function() return true end,
            setupLayout = function() end,
        }

        ctx.install_stubs({
            FileChooser = FileChooser,
            FileManager = FileManager,
            Files = {
                isManaged = function(filename)
                    return filename == "cover.jpg" or filename == "COVER4.JPG"
                end,
            },
        })
        ctx.apply_patch()

        assert.is_false(FileChooser.show_file(
            { name = "filemanager" }, "cover.jpg", "/library/cover.jpg"))
        assert.is_false(FileChooser.show_file(
            { name = "filemanager" }, "COVER4.JPG", "/library/COVER4.JPG"))
        for _i, name in ipairs({
            "cover.jpeg", "cover1.png", "cover2.webp", "cover3.gif",
        }) do
            assert.are.equal("stock", FileChooser.show_file(
                { name = "filemanager" }, name, "/library/" .. name))
        end
        assert.are.equal("stock", FileChooser.show_file(
            { name = "filemanager" }, "book.epub", "/library/book.epub"))
        assert.are.equal("stock", FileChooser.show_file(
            { name = "pathchooser" }, "cover.jpg", "/library/cover.jpg"))

        assert.are.equal(6, #stock_calls)
        assert.are.equal("cover.jpeg", stock_calls[1].filename)
        assert.are.equal("book.epub", stock_calls[5].filename)
        assert.are.equal("pathchooser", stock_calls[6].name)
    end)

    it("hides regular folders without books matching the status filter", function()
        local empty = { mandatory = "2 \u{F114} 0 \u{F016}" }
        local matching = { mandatory = "1 \u{F016}" }
        local FileChooser = {
            show_filter = { status = { complete = true } },
            show_file = function() return true end,
            getList = function()
                return { empty, matching }, { "finished.epub" }
            end,
        }
        local FileManager = {
            moveFile = function() return true end,
            setupLayout = function() end,
        }

        ctx.install_stubs({
            FileChooser = FileChooser,
            FileManager = FileManager,
            Files = { isManaged = function() return false end },
        })
        ctx.apply_patch()

        local dirs, files = FileChooser.getList({ name = "filemanager" }, "/library", {})
        assert.are.same({ matching }, dirs)
        assert.are.same({ "finished.epub" }, files)

        dirs = FileChooser.getList({ name = "pathchooser" }, "/library", {})
        assert.are.same({ empty, matching }, dirs)
    end)

    it("keeps every path chooser traversable without changing its title bar", function()
        local PathChooser = ctx.widget_class()
        function PathChooser:init()
            self.title_bar_left_icon = "home"
            self.title_bar = {
                has_left_icon = true,
                left_icon = "home",
                left_button = { icon = "home" },
                right_icon = "close",
                right_button = { icon = "close" },
                clear = function() end,
                init = function(title_bar)
                    title_bar.has_left_icon = title_bar.left_icon ~= nil
                    title_bar.left_button = title_bar.has_left_icon
                        and { icon = title_bar.left_icon } or nil
                    title_bar.right_button = { icon = title_bar.right_icon }
                end,
            }
        end
        function PathChooser:genItemTableFromPath()
            return self.stock_items or {}
        end

        local FileChooser = {
            show_filter = {},
            show_file = function() return true end,
        }
        local FileManager = {
            moveFile = function() return true end,
            setupLayout = function() end,
        }
        ctx.install_stubs({
            FileChooser = FileChooser,
            FileManager = FileManager,
            PathChooser = PathChooser,
            Files = { isManaged = function() return false end },
            ffiUtil = {
                realpath = function(path) return path end,
                dirname = function(path)
                    if path == "/" then return path end
                    return path:match("^(.*)/[^/]+$") or "."
                end,
            },
        })
        ctx.apply_patch()

        local chooser = { show_current_dir_for_hold = false }
        PathChooser.init(chooser)
        assert.are.equal("home", chooser.title_bar_left_icon)
        assert.is_true(chooser.title_bar.has_left_icon)
        assert.are.equal("home", chooser.title_bar.left_button.icon)
        assert.are.equal("close", chooser.title_bar.right_button.icon)

        local items = PathChooser.genItemTableFromPath(chooser, "/library")
        assert.is_true(items[1].is_go_up)
        assert.are.equal("/library/..", items[1].path)

        chooser.show_current_dir_for_hold = true
        chooser.stock_items = { { path = "/library/." } }
        items = PathChooser.genItemTableFromPath(chooser, "/library")
        assert.are.equal("/library/.", items[1].path)
        assert.is_true(items[2].is_go_up)

        chooser.stock_items = { { is_go_up = true, path = "/library/.." } }
        items = PathChooser.genItemTableFromPath(chooser, "/library")
        assert.are.equal(1, #items)
        chooser.stock_items = {}
        assert.are.equal(0, #PathChooser.genItemTableFromPath(chooser, "/"))
    end)

    it("keeps a configured cover reference aligned when its image moves", function()
        local migrations = {}
        local FileChooser = {
            show_filter = {},
            show_file = function() return true end,
        }
        local FileManager = {
            moveFile = function() return true end,
            setupLayout = function() end,
        }

        ctx.install_stubs({
            FileChooser = FileChooser,
            FileManager = FileManager,
            Files = { isManaged = function() return false end },
            ConfigManager = {
                movePathSettings = function(from, to)
                    migrations[#migrations + 1] = { from, to }
                end,
            },
            UIManager = {
                nextTick = function(_self, callback) callback() end,
            },
            SharedState = { get = function() end },
            ffiUtil = {
                realpath = function(path) return path end,
                basename = function(path) return path:match("([^/]+)$") end,
                joinPath = function(parent, name) return parent .. "/" .. name end,
            },
            lfs = {
                dir = function() return function() end end,
                attributes = function(path, field)
                    if path == "/artwork" and field == "mode" then
                        return "directory"
                    end
                end,
            },
        })
        ctx.apply_patch()

        assert.is_true(FileManager.moveFile(
            {}, "/images/cover3.jpg", "/artwork"))
        assert.are.same({
            { "/images/cover3.jpg", "/artwork/cover3.jpg" },
        }, migrations)
    end)

    it("builds mode-aware slots and refreshes a folder after selection", function()
        local current_mode = "normal"
        local shown = {}
        local shown_modes = {}
        local closed = {}
        local chooser_specs = {}
        local picker_specs = {}
        local set_calls = {}
        local clear_calls = {}
        local invalidated = {}
        local sorting_clears = 0
        local updates = 0
        local refreshes = 0
        local library_invalidations = 0
        local home_rebuilds = 0

        local FileChooser = {
            show_filter = {},
            show_file = function() return true end,
        }
        local file_chooser = {
            name = "filemanager",
            path = "/library",
            display_mode_type = "mosaic",
            _zen_file_cover_specs = {
                max_cover_w = 118,
                max_cover_h = 176,
                uniform = false,
            },
            nb_cols_portrait = 3,
            nb_rows_portrait = 3,
            nb_cols_landscape = 4,
            nb_rows_landscape = 2,
            showFileDialog = function() return "stock" end,
            _zen_invalidate_item_table_path = function(_self, path)
                invalidated[#invalidated + 1] = path
            end,
            clearSortingCache = function()
                sorting_clears = sorting_clears + 1
            end,
            updateItems = function()
                updates = updates + 1
            end,
            refreshPath = function()
                refreshes = refreshes + 1
            end,
        }
        local FileManager = {
            moveFile = function() return true end,
            setupLayout = function() end,
        }
        local file_manager = {
            file_chooser = file_chooser,
            cutFile = function() end,
            copyFile = function() end,
            onToggleSelectMode = function() end,
        }
        FileManager.instance = file_manager

        local PathChooser = ctx.widget_class()
        function PathChooser:new(values)
            chooser_specs[#chooser_specs + 1] = values
            return values
        end

        local UIManager = {
            show = function(_self, widget, mode)
                shown[#shown + 1] = widget
                shown_modes[#shown_modes + 1] = mode
            end,
            close = function(_self, widget)
                closed[#closed + 1] = widget
            end,
            nextTick = function(_self, callback) callback() end,
        }
        local home = {
            invalidateLibraryCache = function()
                library_invalidations = library_invalidations + 1
            end,
            rebuildActive = function()
                home_rebuilds = home_rebuilds + 1
            end,
        }
        local Files = {
            isManaged = function() return false end,
            isSupportedImage = function(filename)
                return filename:lower():match("%.jpg$") ~= nil
            end,
            slotCount = function(mode)
                if mode == "gallery" or mode == "stack" then return 4 end
                if mode == "none" then return 0 end
                return 1
            end,
            find = function(_folder, mode)
                if mode == "gallery" or mode == "stack" then
                    return {
                        [1] = "/images/first.jpg",
                        [3] = "/images/third.jpg",
                    }
                end
                return { [1] = "/images/first.jpg" }
            end,
            set = function(folder, mode, slot, source)
                set_calls[#set_calls + 1] = {
                    folder = folder,
                    mode = mode,
                    slot = slot,
                    source = source,
                }
                return source
            end,
            clear = function(folder, mode, slot)
                clear_calls[#clear_calls + 1] = {
                    folder = folder,
                    mode = mode,
                    slot = slot,
                }
                return true
            end,
        }
        local Cover = {
            BORDER_SIZE = 1,
            getMode = function() return current_mode end,
            getRatio = function() return 2 / 3 end,
            makeCover = function()
                return { dimen = { w = 90, h = 140 }, paintTo = function() end }
            end,
        }
        local DocumentRegistry = {
            hasProvider = function() return false end,
            isImageFile = function(_self, filename)
                return filename:lower():match("%.jpg$") ~= nil
            end,
        }
        local FolderCoverPicker = {
            show = function(options)
                picker_specs[#picker_specs + 1] = options
                return options
            end,
        }

        _G.ZEN_SPEC_PLUGIN = {
            config = {
                features = { browser_cover_mosaic_uniform = true },
                context_menu = { allow_delete = false },
            },
        }
        ctx.install_stubs({
            FileChooser = FileChooser,
            FileManager = FileManager,
            PathChooser = PathChooser,
            UIManager = UIManager,
            Files = Files,
            FolderCoverPicker = FolderCoverPicker,
            Cover = Cover,
            DocumentRegistry = DocumentRegistry,
            paths = {
                getHomeDir = function() return "/library" end,
                isInHomeDir = function() return true end,
                isHomeRoot = function() return false end,
                isPrimaryHomeRoot = function() return false end,
            },
            SharedState = {
                get = function() return home end,
            },
        })
        ctx.apply_patch()
        FileManager.setupLayout(file_manager)

        current_mode = "none"
        file_chooser:showFileDialog({
            path = "/library/series",
            is_file = false,
            text = "Series",
        })
        assert(ctx.find_button(shown[#shown], "Edit")).callback()
        assert.is_nil(ctx.find_button(shown[#shown], "Set folder cover"))

        local cases = {
            { mode = "normal", slots = 1 },
            { mode = "gallery", slots = 4 },
            { mode = "stack", slots = 4 },
        }
        for _i, case in ipairs(cases) do
            current_mode = case.mode
            shown = {}
            shown_modes = {}
            closed = {}
            chooser_specs = {}

            file_chooser:showFileDialog({
                path = "/library/series",
                is_file = false,
                text = "Series",
            })
            local edit = assert(ctx.find_button(shown[#shown], "Edit"))
            edit.callback()
            local set_cover = assert(ctx.find_button(shown[#shown], "Set folder cover"))
            set_cover.callback()

            local picker = picker_specs[#picker_specs]
            assert.are.equal("Set folder cover", picker.title)
            assert.are.equal("/library/series", picker.path)
            assert.are.equal(case.slots, picker.slot_count)
            assert.are.equal(2 / 3, picker.cover_ratio)
            assert.are.equal(1, picker.border)
            assert.is_false(picker.uniform)
            assert.are.equal(118, picker.mosaic_cover_width)
            assert.are.equal(176, picker.mosaic_cover_height)
            assert.is_true(picker.mosaic_portrait)
            assert.are.equal(3, picker.mosaic_cols_portrait)
            assert.are.equal(3, picker.mosaic_rows_portrait)
            assert.are.equal(4, picker.mosaic_cols_landscape)
            assert.are.equal(2, picker.mosaic_rows_landscape)
            assert.are.equal("/images/first.jpg", picker.covers[1])
            if case.slots == 4 then
                assert.is_nil(picker.covers[2])
                assert.are.equal("/images/third.jpg", picker.covers[3])
            end

            local preview_updates = {}
            local closes_before_chooser = #closed
            picker.on_select(case.slots, function(path)
                preview_updates[#preview_updates + 1] = { path = path }
            end)
            local chooser = chooser_specs[#chooser_specs]
            assert.is_table(chooser)
            assert.are.equal(closes_before_chooser, #closed)
            assert.are.equal("full", shown_modes[#shown_modes])
            assert.is_false(chooser.select_directory)
            assert.is_true(chooser.select_file)
            assert.is_true(chooser.show_files)
            assert.are.equal("/library/series", chooser.path)
            assert.is_true(chooser.file_filter("poster.jpg"))
            assert.is_true(chooser.file_filter("poster.JPG"))
            assert.is_false(chooser.file_filter("poster.jpeg"))
            assert.is_false(chooser.file_filter("poster.png"))
            assert.is_false(chooser.file_filter("poster.webp"))
            assert.is_false(chooser.file_filter("poster.gif"))
            assert.is_false(chooser.file_filter("poster.svg"))
            assert.is_false(chooser.file_filter("book.epub"))

            chooser.onConfirm("/images/chosen.jpg")
            local call = set_calls[#set_calls]
            assert.are.same({
                folder = "/library/series",
                mode = case.mode,
                slot = case.slots,
                source = "/images/chosen.jpg",
            }, call)
            assert.are.same({ { path = "/images/chosen.jpg" } }, preview_updates)
            assert.are.equal("/library/series", invalidated[#invalidated])

            local chooser_count = #chooser_specs
            local clear_updates = {}
            picker.on_clear(1, function(path)
                clear_updates[#clear_updates + 1] = { path = path }
            end)
            assert.are.equal(chooser_count, #chooser_specs)
            assert.are.same({ { path = nil } }, clear_updates)
            assert.are.same({
                folder = "/library/series",
                mode = case.mode,
                slot = 1,
            }, clear_calls[#clear_calls])
            assert.are.equal("/library/series", invalidated[#invalidated])
        end

        assert.are.equal(6, sorting_clears)
        assert.are.equal(6, updates)
        assert.are.equal(0, refreshes)
        assert.are.equal(6, library_invalidations)
        assert.are.equal(6, home_rebuilds)
    end)
end)
