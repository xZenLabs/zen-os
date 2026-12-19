local _ = require("gettext")

return require("modules/library/home/widgets/shelf_widget").new{
    id = "up_next", size = { units = 3 }, min_units = 2, layout = "covers",
    spec = { kind = "up_next", title = _("Up next in series"), empty = _("Finish a book in a series to see the next one") },
}
