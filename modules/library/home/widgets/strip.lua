local shared = require("modules/library/home/widgets/strip_common")
local _ = require("gettext")

return {
    id = "strip",
    label = _("Book strip"),
    size = shared.SIZE,
    own_hold = true,
    preferredHeight = function(ctx)
        return shared.preferred_height(ctx.width, ctx.module_cfg)
    end,
    build = function(ctx)
        return shared.build_strip(ctx)
    end,
}
