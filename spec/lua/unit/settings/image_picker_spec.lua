-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

describe("image picker", function()
    local Picker, shown, reason

    before_each(function()
        shown, reason = nil, nil
        ZenSpec.fake("gettext")
        ZenSpec.replace("ui/uimanager", { show = function(_self, widget) shown = widget end })
        ZenSpec.replace("ui/widget/infomessage", { new = function(_class, options) return options end })
        ZenSpec.replace("common/ui/background", { validateImage = function() return reason == nil, reason end })
        ZenSpec.replace("modules/settings/utils", { newImagePathChooser = function(options) return options end })
        ZenSpec.unload("modules/settings/image_picker")
        Picker = require("modules/settings/image_picker")
    end)

    after_each(function() ZenSpec.unload("modules/settings/image_picker") end)

    it("opens beside the current image, or in the home folder without one", function()
        Picker.show("/pictures/a.png", "/home", function() end)
        assert.are.equal("/pictures/", shown.path)
        Picker.show("", "/home", function() end)
        assert.are.equal("/home", shown.path)
        local gone
        assert.is_true(shown.goHome({ changeToPath = function(_self, path) gone = path end }))
        assert.are.equal("/home", gone)
    end)

    it("hands over only a usable image and explains the rest", function()
        local picked
        Picker.show("", "/home", function(path) picked = path end)
        local chooser = shown
        reason = "unsupported"
        chooser.onConfirm("/a.epub")
        assert.is_nil(picked)
        assert.are.equal("Background image could not be loaded. It may be corrupt or unsupported.", shown.text)
        reason = nil
        chooser.onConfirm("/a.png")
        assert.are.equal("/a.png", picked)
    end)

    it("names an image by its file", function()
        assert.are.equal("Image: a.png", Picker.name("/pictures/a.png"))
    end)
end)
