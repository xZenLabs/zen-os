local _ = require("gettext")

return require("modules/library/home/widgets/shelf_widget").new{
    id = "reading", size = { units = 2.5 }, min_units = 1.5, layout = "list",
    spec = { kind = "currently_reading", title = _("Currently reading"), empty = _("No other books in progress") },
}
