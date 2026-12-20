-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Quickstart commands.
local H = require("zen_test_commands/helpers")
local get_zen_plugin, open_quickstart, quickstart_action = H.get_zen_plugin, H.open_quickstart, H.quickstart_action

return {
    open_quickstart = function(params)
        local ok, err = open_quickstart()
        return { ok = ok == true, error = err }
    end,
    quickstart = function(params)
        return quickstart_action(params)
    end,
    auto_font_sizes = function(params)
        local PresetStore = require("config/preset_store")
        local StatsSettings = require("modules/library/stats/settings")
        local config = get_zen_plugin().config
        local function snapshot()
            return { config = require("util").tableDeepCopy(config), home = PresetStore.getSettings("home"),
                stats = StatsSettings.load() }
        end
        local changes = {}
        local function diff(before, after, path)
            for key, value in pairs(before) do
                local key_path = path .. "." .. tostring(key)
                if type(value) == "table" and type(after[key]) == "table" then
                    diff(value, after[key], key_path)
                elseif value ~= after[key] then
                    changes[#changes + 1] = key_path .. ": " .. tostring(value) .. " -> " .. tostring(after[key])
                end
            end
        end
        local before = snapshot()
        local changed = require("modules/onboarding/pages/auto_font_sizes").apply(config)
        diff(before, snapshot(), "")
        return { ok = true, changed = changed, changes = changes }
    end,
}
