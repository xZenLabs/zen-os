local _ = require("gettext")

local SPEC = { kind = "currently_reading", title = _("Currently reading"), empty = _("No other books in progress") }

return {
    id = "reading",
    label = _("Currently reading"),
    size = { units = 2.5 },
    min_units = 1.5,
    widths = { 2, 3, 4, 6 },
    own_hold = true,
    book_dependent = true,
    -- Loaded with the first build: it draws covers, which needs the screen.
    build = function(ctx)
        return require("modules/library/home/widgets/book_shelf").list(ctx, SPEC)
    end,
}
