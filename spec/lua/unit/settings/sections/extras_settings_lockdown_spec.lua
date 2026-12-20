-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

describe("Lockdown mode settings", function()
    before_each(function()
        ZenSpec.fake("gettext")
        ZenSpec.replace("common/ui/icons/inline_icon_map", { settings_lockdown = "lockdown-icon" })
        ZenSpec.unload("modules/settings/sections/extras_settings/lockdown")
    end)

    after_each(function()
        ZenSpec.unload("modules/settings/sections/extras_settings/lockdown")
    end)

    it("lists every lock in one menu and saves each under its own key", function()
        local saves = 0
        local config = {}
        local row = require("modules/settings/sections/extras_settings/lockdown")({
            config = config,
            plugin = { saveConfig = function() saves = saves + 1 end },
        })
        assert.are.equal("Lockdown mode", row.text)
        assert.are.equal("lockdown-icon", row.icon_glyph)
        local expected = {
            { "Magnify UI", "magnify_ui" },
            { "Disable library context menu", "disable_context_menu" },
            { "Require hold to toggle Controls buttons", "require_hold_in_qs" },
            { "Disable Zen Settings", "disable_settings_panel" },
            { "Disable bottom menu swipe", "disable_bottom_menu_swipe" },
            { "Disable multi-word selection", "disable_word_selection" },
            { "Disable word search on hold", "disable_hold_search" },
        }
        assert.are.equal(#expected, #row.sub_item_table)
        for i, pair in ipairs(expected) do
            local item = row.sub_item_table[i]
            assert.are.equal(pair[1], item.text)
            assert.is_nil(item.sub_item_table)
            assert.is_false(item.checked_func())
            item.callback()
            assert.is_true(config.lockdown[pair[2]])
            assert.is_true(item.checked_func())
            item.callback()
            assert.is_false(config.lockdown[pair[2]])
        end
        assert.are.equal(2 * #expected, saves)
    end)
end)
