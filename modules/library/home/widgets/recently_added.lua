local _ = require("gettext")

return require("modules/library/home/widgets/shelf_widget").new{
    id = "recently_added", size = { units = 3 }, min_units = 2, layout = "mosaic",
    spec = { kind = "recently_added", title = _("Recently added"), empty = _("No books in the library") },
}
