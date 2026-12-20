-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

local State = require("common/core/state")
describe("filebrowser display mode by path patch", function()
    local BookInfoManager
    local FileChooser
    local FileManager
    local Menu
    local PathChooser
    local config
    local coverbrowser
    local persisted_mode
    local rendered_modes
    local mode_calls
    local save_count

    before_each(function()
        config = {}
        persisted_mode = "mosaic_image"
        rendered_modes = {}
        mode_calls = {}
        save_count = 0

        coverbrowser = {
            refreshFileManagerInstance = function() end,
            setDisplayMode = function(self, mode)
                table.insert(mode_calls, mode == nil and "classic" or mode)
                self.mode = mode
                persisted_mode = mode
            end,
        }
        FileManager = {
            instance = { coverbrowser = coverbrowser },
            onPathChanged = function(self, path) self.last_path = path end,
        }
        FileChooser = {
            changeToPath = function(self, path, focused_path)
                table.insert(rendered_modes,
                    coverbrowser.mode == nil and "classic" or coverbrowser.mode)
                if focused_path and self.focused_index then
                    self.page = math.ceil(self.focused_index / self.perpage)
                end
                self.path = path
                return "changed"
            end,
        }
        BookInfoManager = {
            getSetting = function(_, key)
                if key == "filemanager_display_mode" then return persisted_mode end
            end,
            saveSetting = function(_, key, value)
                if key == "filemanager_display_mode" then persisted_mode = value end
            end,
        }

        ZenSpec.replace("apps/filemanager/filemanager", FileManager)
        ZenSpec.replace("ui/widget/filechooser", FileChooser)
        ZenSpec.replace("bookinfomanager", BookInfoManager)
        Menu = {
            _recalculateDimen = function() end,
            updateItems = function(self) self.menu_rendered = true end,
        }
        PathChooser = { init = function(self) self.inited = true end }
        ZenSpec.replace("ui/widget/menu", Menu)
        ZenSpec.replace("ui/widget/pathchooser", PathChooser)
        ZenSpec.replace("config/manager", {
            get = function() return config end,
            load = function() return config end,
            save = function(value)
                config = value
                save_count = save_count + 1
            end,
        })
        ZenSpec.replace("ffi/util", {
            realpath = function(path)
                if path == "/library/.." then return "/" end
                return path
            end,
        })
        ZenSpec.replace("common/core/paths", {
            normPath = function(path) return path:gsub("//+", "/") end,
            isInThemedDir = function(path)
                return path == "/library" or path:sub(1, 9) == "/library/"
            end,
            isPrimaryHomeRoot = function(path) return path == "/library" end,
        })

        State.folder_display_mode = nil
        State.preferred_display_mode = nil
        ZenSpec.unload("modules/library/browser/display_mode_by_path")
        ZenSpec.applyFeature("modules/library/browser/display_mode_by_path")
    end)

    after_each(function()
        State.folder_display_mode = nil
        State.preferred_display_mode = nil
    end)

    it("persists only valid non-root folder overrides", function()
        local api = assert(State.folder_display_mode)

        api.set("/library/series///", "list_image_meta")
        assert.are.equal("list_image_meta", api.get("/library/series"))
        assert.are.equal(1, save_count)

        api.set("/library", "mosaic_image")
        api.set("/library/other", "classic")
        assert.is_nil(api.get("/library"))
        assert.is_nil(api.get("/library/other"))
        assert.are.equal(1, save_count)

        api.clear("/library/series")
        assert.is_nil(api.get("/library/series"))
        assert.are.equal(2, save_count)
        api.clear("/library/series")
        assert.are.equal(2, save_count)
    end)

    it("switches to classic before rendering outside home and restores before returning", function()
        local chooser = { name = "filemanager" }
        coverbrowser.mode = persisted_mode

        assert.are.equal("changed", FileChooser.changeToPath(chooser, "/outside"))
        assert.are.equal("classic", rendered_modes[1])
        assert.are.equal("mosaic_image", persisted_mode)
        assert.are.equal("mosaic_image", State.preferred_display_mode)

        FileChooser.changeToPath(chooser, "/library/books")
        assert.are.same({ "classic", "mosaic_image" }, mode_calls)
        assert.are.equal("mosaic_image", rendered_modes[2])
        assert.is_nil(State.preferred_display_mode)
        assert.are.equal("mosaic_image", State.folder_display_mode.current())
    end)

    it("applies a folder override without replacing the global preference", function()
        local api = assert(State.folder_display_mode)
        local chooser = { name = "filemanager" }
        api.set("/library/series", "list_image_filename")
        coverbrowser.mode = persisted_mode

        FileChooser.changeToPath(chooser, "/library/series")

        assert.are.equal("list_image_filename", rendered_modes[1])
        assert.are.equal("list_image_filename", coverbrowser.mode)
        assert.are.equal("mosaic_image", persisted_mode)
        assert.are.equal("list_image_filename", api.current())
    end)

    it("recalculates target layout before locating a folder on its parent page", function()
        local api = assert(State.folder_display_mode)
        local chooser = {
            name = "filemanager",
            page = 4,
            perpage = 9,
            focused_index = 32,
            _recalculateDimen = function(self)
                self.perpage = coverbrowser.mode == "mosaic_image" and 9 or 5
            end,
        }
        FileManager.instance.file_chooser = chooser
        api.set("/library/test1", "list_image_meta")
        coverbrowser.mode = persisted_mode

        FileChooser.changeToPath(chooser, "/library/test1")
        assert.are.equal(5, chooser.perpage)

        chooser.page = 1
        FileChooser.changeToPath(chooser, "/library", "/library/test1")

        assert.are.equal(9, chooser.perpage)
        assert.are.equal(4, chooser.page)
    end)

    it("resolves parent traversal before deciding whether a path is in home", function()
        local chooser = { name = "filemanager" }
        coverbrowser.mode = persisted_mode

        FileChooser.changeToPath(chooser, "/library/..")

        assert.are.equal("classic", rendered_modes[1])
        assert.are.equal("mosaic_image", State.preferred_display_mode)
    end)

    it("leaves non-filemanager choosers unchanged", function()
        coverbrowser.mode = "mosaic_image"

        FileChooser.changeToPath({ name = "move_chooser" }, "/outside")

        assert.are.equal("mosaic_image", rendered_modes[1])
        assert.is_nil(State.preferred_display_mode)
    end)

    it("shows folder pickers as a plain list unless they set their own layout", function()
        local cover_layout = function() end
        local folder_picker = { show_files = false, display_mode_type = "mosaic", path_items = {},
            path = "/library", page = 2, perpage = 10 }
        PathChooser.init(folder_picker)
        assert.is_true(folder_picker.inited)
        assert.is_false(folder_picker.display_mode_type)
        assert.are.equal(Menu._recalculateDimen, folder_picker._recalculateDimen)
        folder_picker:updateItems(3)
        assert.is_true(folder_picker.menu_rendered)
        assert.are.equal(13, folder_picker.path_items["/library"])

        local image_picker = { show_files = false, display_mode_type = "mosaic", _updateItemsBuildUI = cover_layout }
        local file_picker = { show_files = true, display_mode_type = "mosaic" }
        local classic_picker = { show_files = false }
        for _i, picker in ipairs({ image_picker, file_picker, classic_picker }) do
            PathChooser.init(picker)
            assert.is_true(picker.inited)
            assert.is_nil(picker.updateItems)
        end
        assert.are.equal("mosaic", image_picker.display_mode_type)
    end)
end)
