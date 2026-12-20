-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

local _ = require("gettext")

return require("modules/library/home/widgets/book_list").new{
    id = "reading", size = { units = 2.5 }, min_units = 1.5, layout = "list",
    spec = { kind = "currently_reading", title = _("Continue reading"), empty = _("No other books in progress") },
}
