-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

describe("home spacer widget", function()
    local Spacer

    local function class(kind)
        return { new = function(_self, o) o = o or {}; o.kind = kind; return o end }
    end

    before_each(function()
        for _i, kind in ipairs({ "ui/widget/widget", "ui/widget/container/centercontainer",
            "ui/widget/container/framecontainer", "ui/widget/textwidget", "ui/geometry" }) do
            ZenSpec.replace(kind, class(kind))
        end
        ZenSpec.replace("ffi/blitbuffer", { COLOR_LIGHT_GRAY = "lightgray", COLOR_DARK_GRAY = "darkgray" })
        ZenSpec.replace("ui/font", { getFace = function() return "face" end })
        ZenSpec.replace("device", { screen = { scaleBySize = function(_self, v) return v end } })
        ZenSpec.unload("modules/library/home/widgets/spacer")
        Spacer = require("modules/library/home/widgets/spacer")
    end)

    it("can be added more than once and stays out of the page box", function()
        assert.is_true(Spacer.multiple)
        assert.is_true(Spacer.no_box)
    end)

    it("is empty room outside edit mode", function()
        local widget = Spacer.build({ width = 120, height = 40, menu = {} })
        assert.equals("ui/widget/widget", widget.kind)
        assert.same({ kind = "ui/geometry", w = 120, h = 40 }, widget.dimen)
    end)

    it("is outlined and labelled in edit mode", function()
        local widget = Spacer.build({ width = 120, height = 40, menu = { _zen_home_editing = { id = "spacer" } } })
        assert.equals("ui/widget/container/framecontainer", widget.kind)
        assert.equals("Spacer", widget[1][1].text)
    end)
end)
