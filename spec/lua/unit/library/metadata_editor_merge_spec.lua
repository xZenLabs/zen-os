-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

describe("metadata editor Hardcover merge", function()
    local Editor
    local uniform_covers
    local cover_ratio
    local rounded_covers

    before_each(function()
        uniform_covers = true
        cover_ratio = 2 / 3
        rounded_covers = true
        local function widget_stub()
            return { new = function(_self, options)
                options = options or {}
                options.getSize = options.getSize or function(self)
                    return { w = self.width or 0, h = self.height or 0 }
                end
                return options
            end }
        end
        local Menu = {}
        function Menu:extend()
            local class = {}
            setmetatable(class, { __index = self })
            return class
        end
        local InputContainer = {}
        function InputContainer:extend(definition)
            definition = definition or {}
            setmetatable(definition, { __index = self })
            function definition:new(options)
                options = options or {}
                setmetatable(options, { __index = self })
                if options.init then options:init() end
                return options
            end
            return definition
        end
        ZenSpec.replace("ui/bidi", { mirroredUILayout = function() return false end })
        ZenSpec.replace("ffi/blitbuffer", {
            COLOR_WHITE = 0,
            COLOR_BLACK = 1,
            COLOR_DARK_GRAY = 2,
            COLOR_LIGHT_GRAY = 3,
        })
        ZenSpec.fake("device", {
            isTouchDevice = function() return true end,
        })
        ZenSpec.replace("ui/font", { getFace = function() return {} end })
        ZenSpec.replace("ui/geometry", { new = function(_self, value) return value end })
        ZenSpec.replace("ui/gesturerange", { new = function(_self, value) return value end })
        ZenSpec.replace("ui/size", {
            border = { thin = 1 },
            line = { thin = 1 },
        })
        ZenSpec.replace("ui/widget/menu", Menu)
        ZenSpec.replace("ui/widget/container/inputcontainer", InputContainer)
        ZenSpec.replace("common/ui/zen_solid_circle", {
            new = function(_self, options)
                options.getSize = function(self)
                    return { w = self.width or 0, h = self.height or 0 }
                end
                options.paintTo = function() end
                return options
            end,
        })
        ZenSpec.replace("common/ui/zen_button", {
            paintFilled = function() end,
            paintOutlined = function() end,
        })
        for _i, name in ipairs({
            "ui/widget/button",
            "ui/widget/confirmbox",
            "ui/widget/container/centercontainer",
            "ui/widget/container/framecontainer",
            "ui/widget/container/leftcontainer",
            "ui/widget/horizontalgroup",
            "ui/widget/horizontalspan",
            "ui/widget/iconwidget",
            "ui/widget/imagewidget",
            "ui/widget/infomessage",
            "ui/widget/inputdialog",
            "ui/widget/multiconfirmbox",
            "ui/widget/multiinputdialog",
            "ui/widget/textboxwidget",
            "ui/widget/textwidget",
            "ui/widget/verticalgroup",
            "ui/widget/verticalspan",
            "common/ui/zen_modal_close",
            "common/ui/zen_settings_titlebar",
        }) do
            ZenSpec.replace(name, widget_stub())
        end
        ZenSpec.fake("ui/uimanager", {
            setDirty = function(_self, widget) widget.dirtied = true end,
        })
        ZenSpec.replace("ffi/util", {
            template = function(text) return text end,
        })
        ZenSpec.replace("config/manager", {
            get = function()
                return { features = { browser_cover_mosaic_uniform = uniform_covers } }
            end,
        })
        local CoverUtils = { BORDER_SIZE = 1 }
        CoverUtils.getRatio = function() return cover_ratio end
        CoverUtils.calcDims = function(max_w, max_h)
            if max_h * cover_ratio <= max_w then
                return math.floor(max_h * cover_ratio), max_h
            end
            return max_w, math.floor(max_w / cover_ratio)
        end
        CoverUtils.fitDims = function(max_w, max_h, source_w, source_h)
            local scale = math.min(max_w / source_w, max_h / source_h)
            return math.floor(source_w * scale + 0.5),
                math.floor(source_h * scale + 0.5)
        end
        CoverUtils.loadExplicitCover = function(path)
            return { data = { file = path }, w = 100, h = 100 }
        end
        CoverUtils.drawSingle = function(cover, max_w, max_h, border, uniform)
            local width, height
            if uniform then
                width, height = CoverUtils.calcDims(max_w, max_h)
            else
                width, height = CoverUtils.fitDims(max_w, max_h, cover.w, cover.h)
            end
            return {
                cover = cover,
                uniform = uniform,
                width = width + 2 * border,
                height = height + 2 * border,
            }
        end
        ZenSpec.replace("common/books/cover_utils", CoverUtils)
        ZenSpec.replace("modules/library/cover_art/cover_common", {
            rounded_enabled = function() return rounded_covers end,
            decorate_cover_frame = function(frame)
                frame.decorated = true
                frame.getSize = function(self)
                    return { w = self.width or 0, h = self.height or 0 }
                end
                frame.paintTo = function() end
                return frame
            end,
        })
        ZenSpec.fake("gettext")
        ZenSpec.replace("common/ui/icon_menu_item", {
            getSettingsFontSize = function() return 20 end,
            getSettingsRowHeight = function() return 60 end,
            getSettingsLeftPadding = function() return 16 end,
            installMenuPatch = function() end,
        })
        ZenSpec.unload("modules/library/metadata_editor/screen")
        Editor = require("modules/library/metadata_editor/screen")
    end)

    after_each(function()
        ZenSpec.unload("modules/library/metadata_editor/screen")
    end)

    local function editor(metadata)
        local instance = {
            draft = Editor.normalizeDraft(metadata),
            original = Editor.normalizeDraft(metadata),
            manual_fields = {},
            edits_embedded = true,
            edition_summary = "",
            _refresh = function(self) self.refreshes = (self.refreshes or 0) + 1 end,
        }
        return setmetatable(instance, { __index = Editor.Widget })
    end

    it("protects manual fields while applying nonempty Hardcover metadata", function()
        local widget = editor({
            title = "Original",
            authors = { "Original author" },
            series_name = "Original series",
            series_index = "1",
            language = "en",
        })
        widget:_applyField("title", "Manual title")
        widget:_applyField("series", { "Manual series", "3" })

        local skipped = widget:applyHardcover({
            title = "Remote title",
            authors = { "Remote author" },
            series_name = "Remote series",
            series_index = "4",
            language = "",
            publisher = "Remote publisher",
        }, "2024 · E-book")

        assert.are.equal(2, skipped)
        assert.are.equal("Manual title", widget.draft.title)
        assert.are.equal("Manual series", widget.draft.series_name)
        assert.are.equal("3", widget.draft.series_index)
        assert.are.same({ "Remote author" }, widget.draft.authors)
        assert.are.equal("en", widget.draft.language)
        assert.are.equal("Remote publisher", widget.draft.publisher)
        assert.are.equal("2024 · E-book", widget.edition_summary)
    end)

    it("replaces only the field that requested metadata", function()
        local widget = editor({
            title = "Original",
            authors = { "Original author" },
            series_name = "Original series",
            series_index = "3",
            language = "en",
            publisher = "Original publisher",
        })
        widget:_applyField("title", "Pending title")
        widget:_applyField("authors", "Pending author")

        widget:applyHardcover({
            title = "Remote title",
            authors = { "Remote author" },
            language = "fr",
            publisher = "Remote publisher",
        }, "2024 · E-book", "open_library", "Open Library", "title")

        assert.are.equal("Remote title", widget.draft.title)
        assert.are.same({ "Pending author" }, widget.draft.authors)
        assert.are.equal("Original series", widget.draft.series_name)
        assert.are.equal("3", widget.draft.series_index)
        assert.are.equal("en", widget.draft.language)
        assert.are.equal("Original publisher", widget.draft.publisher)
        assert.is_nil(widget.manual_fields.title)

        widget:applyHardcover({ series_name = "Remote series" },
            nil, "open_library", "Open Library", "series")
        assert.are.equal("Remote series", widget.draft.series_name)
        assert.are.equal("", widget.draft.series_index)
        assert.are.equal("Remote title", widget.draft.title)
    end)

    it("treats a staged cover as dirty without changing metadata", function()
        local widget = editor({ title = "Book" })
        widget.pending_cover = { path = "/tmp/cover.jpg" }

        assert.is_false(widget:isMetadataDirty())
        assert.is_true(widget:isDirty())
    end)

    it("updates the Hardcover action without a preview strip", function()
        local widget = editor({ title = "Changed", authors = { "New author" } })
        widget.edition_summary = "Paperback, 2024"
        local text
        widget._hardcover_button = {
            enabled = true,
            width = 200,
            setText = function(_self, value) text = value end,
        }

        widget:_updateMetadataHeader()

        assert.are.equal("%1 · %2", text)
        assert.is_nil(widget._strip_title)
    end)

    it("keeps filename inside the bookshelf details card", function()
        local widget = editor({ title = "Book" })
        widget.file = "/books/example.epub"
        widget.has_custom_cover = true
        widget.can_restore = true

        local items = widget:_buildItems()

        assert.are.equal("Book details", items[1].text)
        assert.is_function(items[1]._zen_settings_content_func)
        assert.is_true(items[1]._zen_focus_border_only)
        assert.is_false(items[1]._zen_has_submenu == true)
        assert.are.equal("Description", items[2].text)
        assert.is_function(items[2]._zen_settings_content_func)
        assert.is_true(items[2]._zen_focus_border_only)
        assert.are.equal(2, #items)
    end)

    it("places Restore directly beside the metadata footer actions", function()
        local restores = 0
        local widget = editor({ title = "Book" })
        widget.width = 600
        widget.can_restore = true
        widget.on_open_with = function() end
        widget.on_hardcover = function() end
        widget.on_restore = function() end
        widget._requestRestore = function() restores = restores + 1 end

        widget:_makeMetadataHeader()

        assert.are.equal(3, #widget._action_buttons)
        assert.are.equal("Open with…", widget._action_buttons[1].text)
        assert.are.equal("Find metadata", widget._action_buttons[2].text)
        assert.are.equal("Restore", widget._action_buttons[3].text)
        local focus_rects = 0
        local button = widget._action_buttons[1]
        button.dimen = { w = button.width, h = button.height }
        button:onFocus()
        button:paintTo({ invertRect = function() focus_rects = focus_rects + 1 end }, 0, 0)
        assert.are.equal(4, focus_rects)
        widget._restore_button.callback()
        assert.are.equal(1, restores)
    end)

    it("styles the dirty Save action as a larger filled Zen button", function()
        local action
        local widget = editor({ title = "Book" })
        widget.draft.title = "Changed"
        widget.title_bar = {
            setAction = function(_self, value) action = value end,
        }

        widget:_syncTitleAction()

        assert.is_true(action.zen_button)
        assert.is_true(action.filled)
        assert.are.equal(36, action.height)
        assert.are.equal(16, action.padding_h)
        assert.are.equal(22, action.text_font_size)
    end)

    it("opens rounded field modals from the bookshelf details card", function()
        local cover_taps = 0
        local edits = {}
        local widget = editor({
            title = "Book",
            authors = { "First Author" },
            series_name = "Series",
            series_index = "1",
            genres = { "Fantasy" },
            language = "en",
            publisher = "Orbit",
        })
        widget.on_cover = function() cover_taps = cover_taps + 1 end
        widget.file = "/books/example.epub"
        widget._editField = function(_self, key) edits[#edits + 1] = key end
        widget._editFilename = function() edits[#edits + 1] = "filename" end
        local content = widget:_bookDetailsContent(600, 330, {}, true)
        local details = content[1][4]
        local title = details[2][3]
        local authors = details[4][3]
        local series = details[6][3]
        local filename = details[14][3]
        local cover = content[1][2]
        local focus_rects = 0
        local focus_bounds
        local focus_radius
        local focus_border_width
        local bb = {
            invertRect = function(_self, x, y, width, height)
                focus_rects = focus_rects + 1
                focus_bounds = focus_bounds or { x = x, y = y, w = width, h = height }
            end,
            paintBorder = function(_self, _x, _y, _width, _height,
                    line, _color, radius)
                focus_border_width = line
                focus_radius = radius
            end,
        }

        assert.are.equal(7, #widget._field_focus_rows)
        assert.are.equal(7, title[1].radius)
        assert.are.equal(1, title[1].bordersize)
        assert.are.equal("Book", title[1][1][1][2].text)
        widget.getFocusItem = function() return {} end
        assert.is_false(title:onFocus())
        assert.is_false(title.focused == true)
        widget.getFocusItem = function() return title end
        assert.is_true(title:onFocus())
        assert.is_true(title.focused)
        title:paintTo(bb, 0, 0)
        assert.are.equal(4, focus_rects)
        assert.are.same({ x = -2, y = -2, w = title.dimen.w + 4, h = 2 }, focus_bounds)
        widget.getFocusItem = function() return cover end
        assert.is_true(cover:onFocus())
        cover:paintTo(bb, 0, 0)
        assert.are.equal(4, focus_rects)
        assert.are.equal(10, focus_radius)
        assert.are.equal(2, focus_border_width)
        rounded_covers = false
        cover:paintTo(bb, 0, 0)
        assert.are.equal(8, focus_rects)
        title:onTapField()
        authors:onTapField()
        series:onTapField()
        filename:onTapField()
        cover:onTapCover()

        assert.are.same({ "title", "authors", "series", "filename" }, edits)
        assert.are.equal(1, cover_taps)
    end)

    it("focuses every editor control on touch-capable D-pad runtimes", function()
        local widget = editor({ title = "Book" })
        local back, close = {}, {}
        local details = {
            entry = { _metadata_key = "details" },
            onUnfocus = function(self) self.unfocused = true end,
        }
        local description = { entry = { _metadata_key = "description" } }
        local cover = { onFocus = function(self) self.focused = true end }
        local title = { _metadata_key = "title", onFocus = function() end }
        local authors = { _metadata_key = "authors", onFocus = function(self)
            self.focused = true
        end }
        local open_with, find_metadata = { enabled = true }, { enabled = true }
        widget.layout = { { details }, { description } }
        widget.selected = { x = 1, y = 1 }
        widget.title_bar = {
            installFocusLayout = function(_self, owner)
                table.insert(owner.layout, 1, { back, close })
                owner.selected.y = owner.selected.y + 1
            end,
        }
        widget._cover_focus = cover
        widget._field_focus_rows = { { title }, { authors } }
        widget._action_buttons = { open_with, find_metadata }
        widget._metadata_focus_key = "authors"

        widget:mergeTitleBarIntoLayout()

        assert.are.same({ back, close }, widget.layout[1])
        assert.are.equal(cover, widget.layout[2][1])
        assert.are.equal(title, widget.layout[3][1])
        assert.are.equal(authors, widget.layout[4][1])
        assert.are.equal(description, widget.layout[5][1])
        assert.are.same({ open_with, find_metadata }, widget.layout[6])
        assert.are.same({ x = 1, y = 4 }, widget.selected)
        assert.is_true(details.unfocused)
        assert.is_true(authors.focused)

        widget.getFocusItem = function(self)
            return self.layout[self.selected.y][self.selected.x]
        end
        widget.getFocusableWidgetXY = function(self, target)
            for y, row in ipairs(self.layout) do
                for x, item in ipairs(row) do
                    if item == target then return x, y end
                end
            end
        end
        widget.moveFocusTo = function(self, x, y)
            self.selected.x, self.selected.y = x, y
            return true
        end
        assert.is_true(widget:onFocusMove({ -1, 0 }))
        assert.are.same({ x = 1, y = 2 }, widget.selected)
        assert.is_true(widget:onFocusMove({ 1, 0 }))
        assert.are.same({ x = 1, y = 4 }, widget.selected)
    end)

    it("opens current and staged covers fullscreen", function()
        local shown_viewer
        package.loaded["ui/uimanager"].show = function(_self, viewer)
            shown_viewer = viewer
        end
        ZenSpec.replace("ui/widget/imageviewer", {
            new = function(_self, options)
                options.onClose = function(self) self.closed = true end
                return options
            end,
        })
        local current = { old = true }
        local widget = editor({ title = "Book" })
        widget.current_cover = current
        widget.pending_cover = { path = "/tmp/new-cover.jpg" }

        assert.are.equal(360, widget:getCoverComparisonHeight())
        local comparison = widget:_coverComparisonContent(600, 360)[1]
        assert.is_false(comparison.allow_mirroring)
        assert.are.equal(215, comparison[1].dimen.w)
        assert.is_true(comparison[1][1][1].bold)
        assert.are.equal(20, comparison[2].width)
        assert.are.equal(215, comparison[3].dimen.w)
        assert.is_true(comparison[3][1][1].bold)
        assert.is_true(widget:showCoverFullscreen(100, 600))
        assert.are.equal(current, shown_viewer.image)
        assert.is_false(shown_viewer.image_disposable)
        assert.is_true(shown_viewer.fullscreen)
        assert.is_false(shown_viewer.with_title_bar)
        assert.is_true(shown_viewer:onTap())
        assert.is_true(shown_viewer.closed)

        assert.is_true(widget:showCoverFullscreen(500, 600))
        assert.are.equal("/tmp/new-cover.jpg", shown_viewer.file)
    end)

    it("uses only Hardcover and Save actions in the description editor", function()
        local dialog_options
        package.loaded["ui/widget/inputdialog"].new = function(_self, options)
            dialog_options = options
            options.getInputText = function() return "Updated description" end
            options.onShowKeyboard = function() end
            return options
        end
        package.loaded["common/ui/zen_modal_close"].installDialog = function() end
        local UIManager = package.loaded["ui/uimanager"]
        UIManager.show = function() end
        UIManager.close = function() end
        UIManager.nextTick = function(_self, callback) callback() end
        local hardcover_field
        local widget = editor({ title = "Book", description = "Old description" })
        widget.on_hardcover = function(_draft, _editor, only_key)
            hardcover_field = only_key
        end

        widget:_editField("description")

        assert.is_false(dialog_options.add_nav_bar)
        assert.are.equal(2, #dialog_options.buttons[1])
        assert.are.equal("Find metadata", dialog_options.buttons[1][1].text)
        assert.are.equal("Save", dialog_options.buttons[1][2].text)
        dialog_options.buttons[1][1].callback()
        assert.are.equal("description", hardcover_field)
        dialog_options.buttons[1][2].callback()
        assert.are.equal("Updated description", widget.draft.description)
    end)

    it("shows the staged cover in the bookshelf card", function()
        local widget = editor({ title = "Book" })
        widget.current_cover = { old = true }
        widget._cover_picker = {}
        widget:setPendingCover("/tmp/new-cover.jpg", false, "hardcover")

        local content = widget:_bookDetailsContent(400, 300, {}, true)
        local cover = content[1][2][1]

        assert.are.equal("/tmp/new-cover.jpg", cover.cover.data.file)
        assert.is_true(cover.uniform)
        assert.is_true(cover.decorated)
        assert.is_true(widget._cover_picker.dirtied)
    end)

    it("preserves a square staged cover when uniform covers are disabled", function()
        uniform_covers = false
        local widget = editor({ title = "Book" })
        widget.pending_cover = { path = "/tmp/square-cover.jpg" }

        local content = widget:_bookDetailsContent(400, 300, {}, true)
        local cover = content[1][2][1]

        assert.is_false(cover.uniform)
        assert.are.equal(120, cover.width)
        assert.are.equal(120, cover.height)
        assert.is_true(cover.decorated)
    end)

    it("preserves pagination across rotation", function()
        local widget = editor({ title = "Book" })
        widget.page = 2
        widget.init = function(self)
            self.page = 1
            self.page_num = 3
            self.item_table = { {}, {}, {} }
        end
        local selected, no_recalculate
        widget.updateItems = function(_self, value, no_recalc)
            selected, no_recalculate = value, no_recalc
        end

        assert.is_false(Editor.Widget.onScreenResize(widget))
        assert.are.equal(2, widget.page)
        assert.are.equal(1, selected)
        assert.is_true(no_recalculate)
    end)

    it("moves between horizontal actions in physical RTL direction", function()
        local widget = editor({ title = "Book" })
        local move
        widget.layout = { { "open", "save" } }
        widget.selected = { x = 2, y = 1 }
        widget.onFocusMove = function(_self, delta)
            move = delta
            return true
        end
        package.loaded["ui/bidi"].mirroredUILayout = function() return true end

        assert.is_true(widget:onZenMetadataFocusLeft())
        assert.are.same({ -1, 0 }, move)
        assert.is_true(widget:onZenMetadataFocusRight())
        assert.are.same({ 1, 0 }, move)
    end)
end)
