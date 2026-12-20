-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

local _ = require("gettext")

return require("modules/library/home/widgets/book_list").new{
    id = "pick_back_up", size = { units = 2.5 }, min_units = 1.5, layout = "list",
    spec = { kind = "pick_back_up", title = _("Pick back up"),
        empty = _("No books in progress left unopened for two weeks") },
}
