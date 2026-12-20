-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Extras settings part: the Lockdown mode row.
return function(ctx)
    local _ = require("gettext")
    local icons = require("common/ui/icons/inline_icon_map")
    local Items = require("modules/settings/items")
    local plugin = ctx.plugin
    local lockdown = Items.field(ctx.config, "lockdown")
    local function save() plugin:saveConfig() end
    local function toggle(text, key)
        return Items.toggle{ text = text, cfg = lockdown, key = key, on_change = save }
    end
    return {
        icon_glyph = icons.settings_lockdown,
        text = _("Lockdown mode"), zen_id = "lockdown",
        sub_item_table = {
            toggle(_("Magnify UI"), "magnify_ui"),
            toggle(_("Disable library context menu"), "disable_context_menu"),
            toggle(_("Require hold to toggle Controls buttons"), "require_hold_in_qs"),
            toggle(_("Disable Zen Settings"), "disable_settings_panel"),
            toggle(_("Disable bottom menu swipe"), "disable_bottom_menu_swipe"),
            toggle(_("Disable multi-word selection"), "disable_word_selection"),
            toggle(_("Disable word search on hold"), "disable_hold_search"),
        },
    }
end
