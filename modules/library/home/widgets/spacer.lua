-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Empty room on a Home page; outlined only in edit mode so it can be found and moved.
local _ = require("gettext")

return {
    id = "spacer",
    label = _("Spacer"),
    size = "xs",
    min_units = 1,
    widths = { 1, 2, 3, 4, 6 },
    multiple = true,
    no_box = true,
    build = function(ctx)
        local Geom = require("ui/geometry")
        local w, h = ctx.width, ctx.height
        if not (ctx.menu and ctx.menu._zen_home_editing) then
            return require("ui/widget/widget"):new{ dimen = Geom:new{ w = w, h = h } }
        end
        local Blitbuffer = require("ffi/blitbuffer")
        local CenterContainer = require("ui/widget/container/centercontainer")
        local FrameContainer = require("ui/widget/container/framecontainer")
        local TextWidget = require("ui/widget/textwidget")
        local Screen = require("device").screen
        local border = Screen:scaleBySize(1)
        return FrameContainer:new{
            width = w, height = h, padding = 0, bordersize = border,
            color = Blitbuffer.COLOR_LIGHT_GRAY, radius = Screen:scaleBySize(8),
            CenterContainer:new{
                dimen = Geom:new{ w = math.max(1, w - border * 2), h = math.max(1, h - border * 2) },
                TextWidget:new{ zen_id = "spacer_label", text = _("Spacer"),
                    face = require("ui/font"):getFace("cfont", 14), max_width = math.max(1, w - border * 4) },
            },
        }
    end,
}
