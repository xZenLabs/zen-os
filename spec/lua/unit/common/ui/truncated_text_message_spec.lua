-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

describe("truncated text message", function()
    local saved_modules
    local shown
    local module_names = {
        "ui/widget/infomessage",
        "ui/size",
        "ui/uimanager",
        "common/ui/truncated_text_message",
    }

    before_each(function()
        saved_modules = {}
        for _i, name in ipairs(module_names) do
            saved_modules[name] = package.loaded[name] or false
        end
        shown = nil
        ZenSpec.replace("ui/widget/infomessage", {
            new = function(_self, options)
                options.movable = {}
                return options
            end,
        })
        ZenSpec.replace("ui/size", { padding = { small = 4 } })
        ZenSpec.fake("ui/uimanager", {
            show = function(_self, message) shown = message end,
        })
        ZenSpec.unload("common/ui/truncated_text_message")
    end)

    after_each(function()
        ZenSpec.unload("common/ui/truncated_text_message")
        for _i, name in ipairs(module_names) do
            package.loaded[name] = saved_modules[name] or nil
        end
    end)

    it("keeps InfoMessage styling and anchors it above the row", function()
        local message = require("common/ui/truncated_text_message").show(
            "Full label",
            { y = 300, h = 64 }
        )

        assert.are.equal(message, shown)
        assert.are.equal("Full label", message.text)
        assert.is_false(message.show_icon)
        assert.are.same({ y = 296, h = 72 }, message.movable.anchor)
    end)

    it("left-aligns metadata and anchors it to the full row bounds", function()
        local message = require("common/ui/truncated_text_message").showMetadata(
            "Full metadata",
            { x = 120, y = 300, w = 360, h = 24 }
        )

        assert.are.equal(message, shown)
        assert.are.equal("left", message.alignment)
        assert.are.same({ x = 120, y = 296, w = 360, h = 32 },
            message.movable.anchor)
    end)
end)
