local _ = require("gettext")

return require("modules/library/home/widgets/shelf_widget").new{
    id = "pick_back_up", size = { units = 2.5 }, min_units = 1.5, layout = "list",
    spec = { kind = "pick_back_up", title = _("Pick back up"),
        empty = _("No books in progress left unopened for two weeks") },
}
