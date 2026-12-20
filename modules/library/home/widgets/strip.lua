-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

local shared = require("modules/library/home/widgets/strip_common")
local _ = require("gettext")

return {
    id = "strip",
    label = _("Book strip"),
    size = shared.SIZE,
    preferredHeight = function(ctx)
        return shared.preferred_height(ctx.width, ctx.module_cfg)
    end,
    build = function(ctx)
        return shared.build_strip(ctx)
    end,
}
