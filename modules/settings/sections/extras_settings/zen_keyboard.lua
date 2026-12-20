-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Extras settings part: the Zen Keyboard row.
return function(ctx)
    local _ = require("gettext")
    local icons = require("common/ui/icons/inline_icon_map")
    local config = ctx.config
    local plugin = ctx.plugin
    local settings_apply = ctx.settings_apply
    return {
        icon_glyph = icons.keyboard,
        text = _("Zen Keyboard"), zen_id = "zen_keyboard",
        help_text = _("Enable ZenOS keyboard improvements."),
        checked_func = function()
            return type(config.features) ~= "table"
                or config.features.zen_keyboard ~= false
        end,
        callback = function(touchmenu_instance)
            if type(config.features) ~= "table" then config.features = {} end
            config.features.zen_keyboard = config.features.zen_keyboard == false
            plugin:saveConfig()
            if touchmenu_instance then touchmenu_instance:updateItems() end
            settings_apply.prompt_restart()
        end,
    }
end
