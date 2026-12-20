local _ = require("gettext")

return require("modules/library/home/widgets/shelf_widget").new{
    id = "finished_year", size = { units = 3 }, min_units = 2, layout = "mosaic",
    spec = { kind = "finished_year", title = _("Finished this year"), empty = _("No books finished this year") },
}
