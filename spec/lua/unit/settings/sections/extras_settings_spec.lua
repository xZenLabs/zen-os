-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

describe("Extras settings", function()
    it("toggles Zen OPDS and custom icons on their parent rows", function()
        local originals = {}
        local function replace(name, module)
            originals[name] = { value = package.loaded[name] }
            ZenSpec.replace(name, module)
        end
        replace("gettext", function(text) return text end)
        replace("device", {})
        replace("ffi/util", {})
        local scan = { packs = {
            { id = "one", name = "Zen CoLoR", color = false },
            { id = "two", name = "Zen COLOUR" },
            { id = "three", name = "Illustrated", color = true },
            { id = "plain", name = "Monochrome" },
            { id = "color-id-only", name = "Standard", color = false },
        } }
        replace("common/ui/icons/icon_packs", {
            scan = function() return scan end,
            getLastScan = function() return scan end,
        })
        replace("modules/library/integrations/rakuyomi", { is_available = function() return true end })
        for _i, part in ipairs({ { "zen_search", "Zen Search" }, { "zen_keyboard", "Zen Keyboard" },
                { "lockdown", "Lockdown mode" } }) do
            replace("modules/settings/sections/extras_settings/" .. part[1], function() return { text = part[2] } end)
        end
        replace("modules/settings/sections/stats_settings", { build = function() return { text = "Stats" } end })
        replace("modules/settings/zenpm_installer", { build_item = function() return nil end })
        replace("common/ui/icons/inline_icon_map", { settings_opds = "opds-icon", custom_icons = "custom-icons" })
        replace("common/ui/icon_menu_item", {
            decorate = function(item, glyph)
                item.icon_glyph = glyph
                return item
            end,
        })
        local repaints = 0
        replace("ui/uimanager", { setDirty = function() repaints = repaints + 1 end })
        replace("modules/settings/sections/extras_settings", false)
        local original_settings = _G.G_reader_settings
        local settings = ZenSpec.memorySettings({ plugins_disabled = { opds = "plugins/opds.koplugin/", other = true } })
        local flushes = 0
        settings.flush = function() flushes = flushes + 1 end
        _G.G_reader_settings = settings
        local ok, err = pcall(function()
            local saved, updates, restart_prompts = 0, 0, 0
            local config = { features = {}, opds = { large_covers = true } }
            local ctx = {
                config = config,
                plugin = { saveConfig = function() saved = saved + 1 end },
                settings_apply = { prompt_restart = function() restart_prompts = restart_prompts + 1 end },
            }
            local items = require("modules/settings/sections/extras_settings").build(ctx)
            local labels = {}
            for _i, item in ipairs(items) do labels[#labels + 1] = item.text end
            assert.are.same({ "Zen OPDS", "Zen Search", "Zen Keyboard", "Stats", "Rakuyomi", "Reading Wrapped",
                "Lockdown mode" }, labels)
            local opds = items[1]
            local rakuyomi = items[5]
            assert.are.equal("Rakuyomi", rakuyomi.text)
            assert.are.equal("tab_manga", rakuyomi.icon_name)
            assert.is_nil(rakuyomi.icon_glyph)
            assert.are.equal("Zen OPDS", opds.text)
            assert.are.equal("opds-icon", opds.icon_glyph)
            assert.are.equal(opds.callback, opds.checkmark_callback)
            assert.is_true(opds.checked_func())
            assert.are.equal(2, #opds.sub_item_table)
            local display_modes = opds.sub_item_table[1]
            assert.are.equal("Display mode", display_modes.text)
            assert.are.equal(3, #display_modes.sub_item_table)
            local large_covers = opds.sub_item_table[2]
            assert.are.equal("Prefer large covers", large_covers.text)
            assert.are.equal(large_covers.callback, large_covers.checkmark_callback)
            assert.is_true(large_covers.checked_func())

            local menu = { updateItems = function() updates = updates + 1 end }
            opds.checkmark_callback(menu)
            assert.is_false(config.features.zen_opds)
            assert.is_false(opds.checked_func())
            assert.is_truthy(settings.data.plugins_disabled.opds)
            assert.are.equal(0, flushes)
            opds.checkmark_callback(menu)
            assert.is_true(config.features.zen_opds)
            assert.is_true(opds.checked_func())
            assert.are.same({ other = true }, settings.data.plugins_disabled)
            assert.are.equal(1, flushes)
            assert.are.equal(2, saved)
            assert.are.equal(2, updates)
            assert.are.equal(2, restart_prompts)

            local classic = display_modes.sub_item_table[3]
            assert.are.equal("Classic", classic.text)
            classic.callback(menu)
            assert.are.equal("classic", config.opds.display_mode)
            assert.is_true(classic.checked_func())
            assert.are.equal(3, saved)
            assert.are.equal(3, updates)
            assert.are.equal(2, restart_prompts)

            local custom_icons = require("modules/settings/sections/interface_settings/custom_icons")(ctx)
            assert.are.equal("Custom icons", custom_icons.text)
            assert.are.equal("custom-icons", custom_icons.icon_glyph)
            assert.are.equal(custom_icons.callback, custom_icons.checkmark_callback)
            assert.is_false(custom_icons.checked_func())
            assert.are.equal(2, #custom_icons.sub_item_table)
            local pack = custom_icons.sub_item_table[1]
            assert.are.equal(custom_icons.icon_glyph, pack.icon_glyph)
            assert.is_function(pack.text_func)
            assert.is_function(pack.sub_item_table_func)
            assert.is_false(pack.enabled_func())
            local inversion = custom_icons.sub_item_table[2]
            assert.are.equal("Invert with dark mode", inversion.text)
            assert.is_true(inversion.checked_func())
            assert.is_false(inversion.enabled_func())

            custom_icons.checkmark_callback(menu)
            assert.is_true(config.features.custom_icons_enabled)
            assert.is_true(custom_icons.checked_func())
            assert.is_true(pack.enabled_func())
            assert.is_true(inversion.enabled_func())
            inversion.callback(menu)
            assert.is_false(config.custom_icons.invert_with_dark_mode)
            assert.is_false(inversion.checked_func())
            inversion.callback(menu)
            assert.is_true(config.custom_icons.invert_with_dark_mode)
            assert.is_true(inversion.checked_func())
            custom_icons.checkmark_callback(menu)
            assert.is_false(config.features.custom_icons_enabled)
            assert.is_false(custom_icons.checked_func())
            assert.is_false(pack.enabled_func())
            assert.is_false(inversion.enabled_func())
            assert.are.equal(7, saved)
            assert.are.equal(7, updates)
            assert.are.equal(4, restart_prompts)
            assert.are.equal(2, repaints)

            local packs = pack.sub_item_table_func()
            for _i, color_pack in ipairs({ packs[2], packs[3], packs[4] }) do
                config.features.custom_icons_enabled = true
                config.custom_icons.invert_with_dark_mode = true
                color_pack.callback(menu)
                assert.is_false(config.custom_icons.invert_with_dark_mode)
                assert.is_false(inversion.checked_func())

                config.features.custom_icons_enabled = false
                config.custom_icons.invert_with_dark_mode = true
                custom_icons.checkmark_callback(menu)
                assert.is_false(config.custom_icons.invert_with_dark_mode)
            end
            packs[5].callback(menu)
            assert.is_false(config.custom_icons.invert_with_dark_mode)
            inversion.callback(menu)
            assert.is_true(config.custom_icons.invert_with_dark_mode)
            packs[6].callback(menu)
            assert.is_true(config.custom_icons.invert_with_dark_mode)

            local open_on_exit = rakuyomi.sub_item_table[2]
            local chapter_list = rakuyomi.sub_item_table[3]
            assert.are.equal("Open Rakuyomi on manga exit", open_on_exit.text)
            assert.is_false(open_on_exit.checked_func())
            assert.is_false(chapter_list.enabled_func())
            local chapter_preference = chapter_list.checked_func()
            local saved_before, updates_before = saved, updates
            open_on_exit.callback(menu)
            assert.is_true(config.rakuyomi.open_on_manga_exit)
            assert.is_true(open_on_exit.checked_func())
            assert.is_true(chapter_list.enabled_func())
            open_on_exit.callback(menu)
            assert.is_false(config.rakuyomi.open_on_manga_exit)
            assert.is_false(open_on_exit.checked_func())
            assert.is_false(chapter_list.enabled_func())
            assert.are.equal(chapter_preference, chapter_list.checked_func())
            assert.are.equal(saved_before + 2, saved)
            assert.are.equal(updates_before + 2, updates)
        end)
        for name, original in pairs(originals) do package.loaded[name] = original.value end
        _G.G_reader_settings = original_settings
        assert.is_true(ok, err)
    end)
end)
