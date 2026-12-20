-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Updater commands.
local UIManager = require("ui/uimanager")
local get_zen_plugin = require("zen_test_commands/helpers").get_zen_plugin

local function top_zen_screen()
    for index = #UIManager._window_stack, 1, -1 do
        local widget = UIManager._window_stack[index].widget
        if type(widget) == "table" and widget._activateButton and widget._computeLayout then return widget end
    end
end

return {
    -- Updates > Update ZenOS, as a tap.
    check_for_update = function()
        local plugin = get_zen_plugin()
        if not plugin then return { ok = false, error = "ZenOS plugin unavailable" } end
        require("modules/settings/zen_updater").build_update_now_item(plugin).callback()
        return { ok = true }
    end,
    -- The ZenScreen on top; params.press = "later" or "primary" taps that button first.
    zen_screen = function(params)
        local screen = top_zen_screen()
        if screen and (params.press == "later" or params.press == "primary") then
            screen:_activateButton(params.press)
            screen = top_zen_screen()
        end
        if not screen then return { ok = true, open = false } end
        return {
            ok = true,
            open = true,
            title = screen.title,
            subtitle = screen.subtitle,
            button = screen.button,
            later_button = screen.later_button,
            text = type(screen.scroll_text) == "string" and screen.scroll_text or nil,
        }
    end,
}
