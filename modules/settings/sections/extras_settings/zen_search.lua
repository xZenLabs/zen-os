-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Extras settings part: the Zen Search row.
return function(ctx)
    local _ = require("gettext")
    local icons = require("common/ui/icons/inline_icon_map")
    local config = ctx.config
    local plugin = ctx.plugin
    local settings_apply = ctx.settings_apply

    local search_item = {
        icon_glyph = icons.search,
        text = _("Zen Search"), zen_id = "zen_search",
        help_text = _("Use Zen Search in the file browser and reader. Disable to use KOReader's default search."),
        checked_func = function()
            return type(config.features) ~= "table"
                or config.features.search ~= false
        end,
        callback = function(touchmenu_instance)
            if type(config.features) ~= "table" then config.features = {} end
            config.features.search = config.features.search == false
            plugin:saveConfig()
            if touchmenu_instance then touchmenu_instance:updateItems() end
            settings_apply.prompt_restart()
        end,
        sub_item_table = {
            {
                text = _("Match whole words"),
                help_text = _("When enabled, search matches whole words only. When disabled, substring matching is used (e.g., 'fish' matches 'fishing')."),
                enabled_func = function()
                    return type(config.features) ~= "table"
                        or config.features.search ~= false
                end,
                checked_func = function()
                    return type(config.search) == "table" and config.search.substring == false
                end,
                callback = function()
                    if type(config.search) ~= "table" then config.search = {} end
                    config.search.substring = config.search.substring == false
                    plugin:saveConfig()
                end,
            },
        },
    }
    search_item.checkmark_callback = search_item.callback
    return search_item
end
