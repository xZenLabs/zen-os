describe("global search settings", function()
    local module_names = {
        "gettext",
        "ui/uimanager",
        "device",
        "ui/widget/confirmbox",
        "common/core/restart",
        "config/preset_store",
        "modules/settings/utils",
        "common/ui/icons/inline_icon_map",
        "common/ui/icon_menu_item",
        "common/core/plugin_root",
        "libs/libkoreader-lfs",
    }
    local originals

    before_each(function()
        originals = {}
        for _i, name in ipairs(module_names) do originals[name] = package.loaded[name] end

        ZenSpec.replace("gettext", function(text) return text end)
        ZenSpec.replace("ui/uimanager", {})
        ZenSpec.replace("device", {})
        ZenSpec.replace("ui/widget/confirmbox", {})
        ZenSpec.replace("common/core/restart", {})
        ZenSpec.replace("config/preset_store", {})
        ZenSpec.replace("modules/settings/utils", {})
        ZenSpec.replace("common/ui/icons/inline_icon_map", { keyboard = "keyboard-icon" })
        ZenSpec.replace("common/ui/icon_menu_item", {
            decorate = function(item, glyph)
                item.icon_glyph = glyph
                return item
            end,
        })
        ZenSpec.replace("common/core/plugin_root", "/missing")
        ZenSpec.replace("libs/libkoreader-lfs", {
            attributes = function() return nil end,
        })
        ZenSpec.unload("modules/settings/sections/global_settings")
    end)

    after_each(function()
        ZenSpec.unload("modules/settings/sections/global_settings")
        for _i, name in ipairs(module_names) do package.loaded[name] = originals[name] end
    end)

    it("defaults Zen Search on and prompts for restart when toggled", function()
        local saved, restart_prompts, updates = 0, 0, 0
        local config = { features = {} }
        local items = require("modules/settings/sections/global_settings").build_extras_items({
            config = config,
            plugin = { saveConfig = function() saved = saved + 1 end },
            settings_apply = {
                prompt_restart = function() restart_prompts = restart_prompts + 1 end,
            },
        })
        local search_toggle = items[1]

        assert.are.equal("Zen Search", search_toggle.text)
        assert.are.equal(search_toggle.callback, search_toggle.checkmark_callback)
        assert.are.equal(1, #search_toggle.sub_item_table)
        assert.are.equal("Match whole words", search_toggle.sub_item_table[1].text)
        assert.is_true(search_toggle.checked_func())
        local touch_menu = { updateItems = function() updates = updates + 1 end }
        search_toggle.checkmark_callback(touch_menu)
        assert.is_false(search_toggle.checked_func())
        assert.is_false(search_toggle.sub_item_table[1].enabled_func())
        assert.are.equal(1, saved)
        assert.are.equal(1, restart_prompts)
        assert.are.equal(1, updates)

        search_toggle.checkmark_callback(touch_menu)
        assert.is_true(search_toggle.checked_func())
        assert.is_true(search_toggle.sub_item_table[1].enabled_func())
        search_toggle.sub_item_table[1].callback()
        assert.is_true(search_toggle.sub_item_table[1].checked_func())
        assert.are.equal(3, saved)
        assert.are.equal(2, restart_prompts)
    end)

    it("defaults Zen Keyboard on and prompts for restart when toggled", function()
        local saved, restart_prompts = 0, 0
        local config = { features = {} }
        local items = require("modules/settings/sections/global_settings").build_extras_items({
            config = config,
            plugin = { saveConfig = function() saved = saved + 1 end },
            settings_apply = {
                prompt_restart = function() restart_prompts = restart_prompts + 1 end,
            },
        })
        local keyboard_toggle
        for _i, item in ipairs(items) do
            if item.text == "Zen Keyboard" then keyboard_toggle = item end
        end

        assert.is_not_nil(keyboard_toggle)
        assert.are.equal("keyboard-icon", keyboard_toggle.icon_glyph)
        assert.is_true(keyboard_toggle.checked_func())
        keyboard_toggle.callback()
        assert.is_false(keyboard_toggle.checked_func())
        assert.are.equal(1, saved)
        assert.are.equal(1, restart_prompts)
    end)
end)
