-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

describe("settings item builders", function()
    local Items

    local function keys(item)
        local list = {}
        for k in pairs(item) do list[#list + 1] = k end
        table.sort(list)
        return list
    end

    before_each(function()
        ZenSpec.unload("modules/settings/items")
        Items = require("modules/settings/items")
    end)

    it("builds a toggle with only the caller's keys plus checked_func and callback", function()
        local cfg, saved = {}, {}
        local item = Items.toggle{
            text = "Bold", help_text = "Help", cfg = cfg, key = "bold",
            on_change = function(touchmenu) saved[#saved + 1] = touchmenu end,
        }
        assert.are.same({ "callback", "checked_func", "help_text", "text", "zen_id" }, keys(item))
        assert.equals("bold", item.zen_id) -- the key names the row for tests
        assert.is_false(item.checked_func())
        item.callback("menu")
        assert.is_true(cfg.bold)
        assert.is_true(item.checked_func())
        item.callback()
        assert.is_false(cfg.bold)
        assert.are.same({ "menu" }, saved)
    end)

    it("reads default-on toggles as on until set to false", function()
        local cfg = {}
        local item = Items.toggle{ text = "Show", cfg = cfg, key = "show", default_on = true }
        assert.is_true(item.checked_func())
        item.callback()
        assert.is_false(cfg.show)
        assert.is_false(item.checked_func())
        item.callback()
        assert.is_true(cfg.show)
    end)

    it("writes checkmark_callback for rows that open a submenu", function()
        local cfg = {}
        local item = Items.toggle{ text = "Bar", cfg = cfg, key = "on", checkmark = true, sub_item_table = {} }
        assert.are.same({ "checked_func", "checkmark_callback", "sub_item_table", "text", "zen_id" }, keys(item))
        item.checkmark_callback()
        assert.is_true(cfg.on)
    end)

    it("creates a field table on the first write only", function()
        local config = {}
        local item = Items.toggle{ text = "Colored", cfg = Items.field(config, "bar"), key = "colored" }
        assert.is_false(item.checked_func())
        assert.is_nil(config.bar)
        item.callback()
        assert.are.same({ colored = true }, config.bar)
        config.bar = "corrupt"
        assert.is_false(item.checked_func())
        item.callback()
        assert.are.same({ colored = true }, config.bar)
    end)

    it("reads cfg functions at call time", function()
        local current = { a = true }
        local item = Items.toggle{ text = "A", cfg = function() return current end, key = "a" }
        assert.is_true(item.checked_func())
        current = {}
        assert.is_false(item.checked_func())
    end)

    it("builds radios with a default for unset values", function()
        local cfg, changes = {}, 0
        local items = Items.radios{
            cfg = cfg, key = "side", default = "off",
            on_change = function() changes = changes + 1 end,
            options = { { "off", "Off" }, { "left", "Left" } },
        }
        assert.are.equal(2, #items)
        assert.are.same({ "callback", "checked_func", "radio", "text", "zen_id" }, keys(items[1]))
        assert.are.same({ "side:off", "side:left" }, { items[1].zen_id, items[2].zen_id })
        assert.are.equal("Left", items[2].text)
        assert.is_true(items[1].checked_func())
        assert.is_false(items[2].checked_func())
        items[2].callback()
        assert.are.equal("left", cfg.side)
        assert.is_true(items[2].checked_func())
        assert.are.equal(1, changes)
    end)

    it("compares a radio without default against the raw value", function()
        local item = Items.radio{ text = "Full", cfg = Items.field({}, "footer"), key = "format", value = "full" }
        assert.is_false(item.checked_func())
        item.callback()
        assert.is_true(item.checked_func())
    end)

    it("opens a spin widget built on tap and applies its value", function()
        local shown, applied
        local originals = { package.loaded["ui/widget/spinwidget"], package.loaded["ui/uimanager"] }
        finally(function()
            package.loaded["ui/widget/spinwidget"], package.loaded["ui/uimanager"] = originals[1], originals[2]
        end)
        ZenSpec.replace("ui/widget/spinwidget", { new = function(_self, fields) return fields end })
        ZenSpec.fake("ui/uimanager", { show = function(_self, widget) shown = widget end })
        local value = 5
        local item = Items.spin{
            text_func = function() return "Size: " .. value end,
            keep_menu_open = true,
            spin = function()
                return { title_text = "Size", value = value, value_min = 1, value_max = 9 }, "state"
            end,
            on_set = function(new_value, touchmenu, state) applied = { new_value, touchmenu, state } end,
        }
        assert.are.same({ "callback", "keep_menu_open", "text_func" }, keys(item))
        item.callback("menu")
        assert.are.same({ "callback", "title_text", "value", "value_max", "value_min" }, keys(shown))
        assert.are.equal(5, shown.value)
        shown.callback({ value = 7 })
        assert.are.same({ 7, "menu", "state" }, applied)
    end)
end)
