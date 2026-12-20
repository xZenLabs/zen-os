local _ = require("gettext")

return require("modules/library/home/widgets/shelf_widget").new{
    id = "tbr", size = { units = 3 }, min_units = 2, layout = "mosaic",
    spec = { kind = "to_be_read", title = _("To be read"), empty = _("No books to be read") },
}
