-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Hands text sizing back to Zen: size overrides return to their shipped values (unset where Zen
-- sizes the text itself) and automatic sizing is switched on. Font faces and weights are kept.
local M = {}

local MAIN_SECTIONS = { "library_font", "book_details", "browser_cover_badges", "opening_banner",
    "navbar", "reader_top_status_bar", "page_browser", "end_book" }

local function is_size_key(key)
    return key == "label_size" or key == "font_scale"
        or type(key) == "string" and key:find("font_size", 1, true) ~= nil
end

local function reset(node, shipped)
    if type(shipped) ~= "table" then shipped = {} end
    local changed = false
    for key, value in pairs(node) do
        local target = value
        if type(value) == "table" then
            changed = reset(value, shipped[key]) or changed
        elseif key == "automatic_font_size" then
            target = true
        elseif key == "font_size_override" then -- marks a kept size; goes when the size does
            if shipped.font_size == nil then target = nil end
        elseif is_size_key(key) then
            target = shipped[key]
        end
        if target ~= value then
            node[key] = target
            changed = true
        end
    end
    return changed
end

local function reset_home()
    local PresetStore = require("config/preset_store")
    local home = PresetStore.getSettings("home")
    if next(home) == nil then return false end
    local Presets = require("modules/library/home/presets")
    local shipped, active = Presets.defaultHomePage(), PresetStore.getActivePreset("home")
    for _i, preset in ipairs(Presets.getBuiltinPresets()) do
        if preset.name == active then shipped = preset.home_page end
    end
    local changed = reset(home, shipped)
    local quotes = home.quotes
    if type(quotes) == "table" and quotes.automatic_font_size ~= true then
        quotes.automatic_font_size, changed = true, true -- unset reads as off
    end
    if changed then PresetStore.saveSettings("home", home) end
    return changed
end

local function reset_stats()
    local StatsSettings = require("modules/library/stats/settings")
    local stats = StatsSettings.load()
    local changed = reset(stats, StatsSettings.defaultSettings())
    if changed then StatsSettings.save(stats) end
    return changed
end

--- Resets `config` in place (the caller saves it) plus the Home and Stats stores.
--- Returns true when any size changed.
function M.apply(config)
    local defaults = require("config/defaults")
    local changed = false
    for _i, section in ipairs(MAIN_SECTIONS) do
        local shipped = defaults[section]
        if section == "end_book" then -- its Featured styles ship outside the defaults
            shipped = require("common/core/utils").deepcopy(defaults.end_book)
            shipped.modules.featured.text_styles = require("modules/reader/end_book/data").FEATURED_TEXT_STYLES
        end
        if type(config[section]) == "table" then changed = reset(config[section], shipped) or changed end
    end
    changed = reset_home() or changed
    return reset_stats() or changed
end

return M
