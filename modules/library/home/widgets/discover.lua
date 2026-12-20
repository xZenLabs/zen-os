-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

local _ = require("gettext")

return require("modules/library/home/widgets/book_list").new{
    id = "discover", size = { units = 3 }, min_units = 2, layout = "mosaic",
    spec = {
        kind = "discover", title = _("Discover"), empty = _("No unread books to discover"),
        -- Another shuffle than the day's.
        action = { icon = "shuffle", run = function(ctx)
            ctx.data:reshuffleDiscover()
            ctx.rebuildItem()
        end },
    },
}
