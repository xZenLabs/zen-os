-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

local Banner = require("modules/library/home/widgets/featured_banner")
local shared = require("modules/library/home/widgets/featured_common")
local _ = require("gettext")

return {
    id = "featured",
    label = _("Featured book"),
    size = shared.SIZE,
    min_height = 1, -- set one or two steps high it is a banner
    -- The dark banner is its own box.
    no_box = function(mcfg) return Banner.is_banner(mcfg) and Banner.is_dark(mcfg) end,
    clock = function(mcfg) return type(mcfg) == "table" and mcfg.show_status_bar == true end,
    preferredHeight = function(ctx)
        return shared.preferred_height(ctx.width, ctx.module_cfg, ctx.data)
    end,
    build = function(ctx)
        if Banner.is_banner(ctx.module_cfg) then return Banner.build(ctx) end
        return shared.build(ctx)
    end,
}
