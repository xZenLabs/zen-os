local _ = require("gettext")

local SPEC = {
    kind = "up_next", title = _("Up next in series"), empty = _("Finish a book in a series to see the next one"),
}

return {
    id = "up_next",
    label = _("Up next in series"),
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
