-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

local _ = require("gettext")

return require("modules/library/home/widgets/book_list").new{
    id = "up_next", size = { units = 3 }, min_units = 2, layout = "mosaic",
    spec = { kind = "up_next", title = _("Up next in series"), empty = _("Finish a book in a series to see the next one") },
}
