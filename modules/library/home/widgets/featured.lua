local shared = require("modules/library/home/widgets/featured_common")
local _ = require("gettext")

return {
    id = "featured",
    label = _("Featured book"),
    size = shared.SIZE,
    own_hold = true,
    clock = function(mcfg) return type(mcfg) == "table" and mcfg.show_status_bar == true end,
    preferredHeight = function(ctx)
        return shared.preferred_height(ctx.width, ctx.module_cfg, ctx.data)
    end,
    build = function(ctx)
        return shared.build(ctx)
    end,
}
