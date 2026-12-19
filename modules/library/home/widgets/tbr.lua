local _ = require("gettext")

local SPEC = { kind = "to_be_read", title = _("To be read"), empty = _("No books to be read") }

return {
    id = "tbr",
    label = _("To be read"),
    size = { units = 3 },
    min_units = 2,
    widths = { 2, 3, 4, 6 },
    own_hold = true,
    book_dependent = true,
    -- Loaded with the first build: it draws covers, which needs the screen.
    build = function(ctx)
        return require("modules/library/home/widgets/book_shelf").covers(ctx, SPEC)
    end,
}
