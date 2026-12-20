-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

describe("Sleep settings", function()
    local module_names = {
        "gettext",
        "ui/uimanager",
        "device",
        "datastorage",
        "ui/widget/confirmbox",
        "common/core/restart",
        "config/preset_store",
        "modules/settings/utils",
        "common/ui/icons/inline_icon_map",
        "common/ui/icon_menu_item",
        "common/core/plugin_root",
        "libs/libkoreader-lfs",
        "ui/screensaver",
        "ui/widget/pathchooser",
        "document/documentregistry",
        "util",
        "apps/reader/readerui",
        "apps/filemanager/filemanager",
    }
    local originals
    local original_dofile

    before_each(function()
        originals = {}
        for _i, name in ipairs(module_names) do originals[name] = package.loaded[name] end
        original_dofile = dofile

        ZenSpec.fake("gettext")
        ZenSpec.replace("ui/uimanager", {})
        ZenSpec.replace("device", {})
        ZenSpec.replace("datastorage", {
            getFullDataDir = function() return "/koreader" end,
        })
        ZenSpec.replace("ui/widget/confirmbox", {})
        ZenSpec.replace("common/core/restart", {})
        ZenSpec.replace("config/preset_store", {})
        ZenSpec.replace("modules/settings/utils", {
            newImagePathChooser = function(options)
                options._image_layout = true
                return options
            end,
        })
        ZenSpec.replace("common/ui/icons/inline_icon_map", {})
        ZenSpec.replace("common/ui/icon_menu_item", {})
        ZenSpec.replace("common/core/plugin_root", "/missing")
        ZenSpec.replace("libs/libkoreader-lfs", {
            attributes = function() return nil end,
        })
        ZenSpec.replace("apps/reader/readerui", {})
        ZenSpec.replace("apps/filemanager/filemanager", {})
        G_reader_settings:reset()
        ZenSpec.unload("modules/settings/sections/general_settings/sleep")
    end)

    after_each(function()
        ZenSpec.unload("modules/settings/sections/general_settings/sleep")
        for _i, name in ipairs(module_names) do package.loaded[name] = originals[name] end
        _G.dofile = original_dofile
        G_reader_settings:reset()
    end)

    it("uses the screensavers directory as the custom image default and Home", function()
        local chooser
        local home_path
        local stock_callback = function() end
        ZenSpec.replace("ui/screensaver", { chooseFile = stock_callback })
        ZenSpec.replace("ui/widget/pathchooser", {
            new = function(_self, values) return values end,
        })
        ZenSpec.replace("document/documentregistry", {
            hasProvider = function(_, filename) return filename:sub(-4) == ".png" end,
        })
        ZenSpec.replace("util", {
            splitFilePathName = function(path) return path:match("(.*/)(.*)") end,
        })
        package.loaded["ui/uimanager"].show = function(_, widget) chooser = widget end
        _G.dofile = function()
            return {{
                sub_item_table = {{
                    sub_item_table = {{ callback = stock_callback }},
                }},
            }}
        end

        local sleep = require("modules/settings/sections/general_settings/sleep")()
        assert.are.equal("Sleep", sleep.text)
        local sleep_items = sleep.sub_item_table_func()
        local custom_image = sleep_items[1].sub_item_table[1].sub_item_table[1]
        assert.are_not.equal(stock_callback, custom_image.callback)

        custom_image.callback()
        assert.are.equal("/koreader/resources/screensavers", chooser.path)
        assert.is_true(chooser._image_layout)
        assert.is_true(chooser.file_filter("cover.png"))
        assert.is_false(chooser.file_filter("cover.txt"))
        assert.is_true(chooser.goHome({
            changeToPath = function(_, path) home_path = path end,
        }))
        assert.are.equal("/koreader/resources/screensavers", home_path)
        chooser.onConfirm("/koreader/resources/screensavers/cover.png")
        assert.are.equal("/koreader/resources/screensavers/cover.png",
            G_reader_settings:readSetting("screensaver_document_cover"))
    end)

    it("deselects a sleep preset when its settings change and uses radio buttons", function()
        local preset_name = "Book cover - Black Fill"
        local active = preset_name
        local expected = {
            name = preset_name,
            builtin = true,
            screensaver_type = "cover",
            screensaver_show_message = false,
            screensaver_img_background = "black",
            screensaver_stretch_images = false,
            screensaver_stretch_limit_percentage = 8,
        }
        ZenSpec.replace("config/preset_store", {
            list = function() return {{ name = preset_name, builtin = true }} end,
            getSettings = function() return expected end,
            getActivePreset = function() return active end,
            setActivePreset = function(_, name) active = name end,
        })
        ZenSpec.replace("ui/screensaver", { chooseFile = function() end })
        _G.dofile = function() return {} end
        G_reader_settings:reset({
            screensaver_type = "cover",
            screensaver_show_message = false,
            screensaver_img_background = "black",
            screensaver_stretch_images = false,
            screensaver_stretch_limit_percentage = 8,
        })

        local sleep = require("modules/settings/sections/general_settings/sleep")()
        assert.are.equal("Sleep", sleep.text)
        local sleep_items = sleep.sub_item_table_func()
        local presets = sleep_items[#sleep_items].sub_item_table_func()
        assert.is_true(presets[2].radio)
        assert.are.equal(preset_name, presets[2].text)
        assert.is_true(presets[2].checked_func())

        G_reader_settings:saveSetting("screensaver_img_background", "white")
        presets = sleep_items[#sleep_items].sub_item_table_func()
        assert.is_nil(active)
        assert.is_false(presets[2].checked_func())
    end)
end)
