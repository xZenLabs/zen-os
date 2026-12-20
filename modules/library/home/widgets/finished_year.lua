-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

local _ = require("gettext")

return require("modules/library/home/widgets/book_list").new{
    id = "finished_year", size = { units = 3 }, min_units = 2, layout = "mosaic",
    spec = { kind = "finished_year", title = _("Finished this year"), empty = _("No books finished this year") },
}
