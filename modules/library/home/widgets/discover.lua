local _ = require("gettext")

return require("modules/library/home/widgets/shelf_widget").new{
    id = "discover", size = { units = 3 }, min_units = 2, layout = "mosaic",
    spec = {
        kind = "discover", title = _("Discover"), empty = _("No unread books to discover"),
        -- Another shuffle than the day's.
        action = { icon = "shuffle", run = function(ctx)
            ctx.data:reshuffleDiscover()
            ctx.rebuildItem()
        end },
    },
}
