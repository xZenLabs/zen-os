-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Home's part of config load (config/migrations): its store, the quotes file and one-time fixes.
local HomePresets = require("modules/library/home/presets")
local HomeQuotes = require("modules/library/home/quotes")
local PresetStore = require("config/preset_store")

local function migrate_home_quote_font_size(store)
    local changed = false

    local function migrate(page)
        if type(page) ~= "table" then return end
        if page.font_size ~= nil then
            page.font_size = nil
            changed = true
        end
        if page.font_size_override ~= nil then
            page.font_size_override = nil
            changed = true
        end
        if type(page.quotes) ~= "table" then
            page.quotes = {}
            changed = true
        end
        local quotes = page.quotes
        if type(quotes.sources) ~= "table" then
            quotes.sources = { default = true }
            changed = true
        end
        if quotes.rotation ~= "daily" and quotes.rotation ~= "refresh" then
            quotes.rotation = "daily"
            changed = true
        end
        if quotes.automatic_font_size ~= true and quotes.automatic_font_size ~= false then
            quotes.automatic_font_size = true
            changed = true
        end
        local max_font_size = tonumber(quotes.max_font_size)
        local normalized_max_font_size = math.max(
            4, math.min(32, math.floor((max_font_size or 14) + 0.5))
        )
        if quotes.max_font_size ~= normalized_max_font_size then
            quotes.max_font_size = normalized_max_font_size
            changed = true
        end
        if quotes.day_seed ~= nil then
            quotes.day_seed = nil
            changed = true
        end
        if quotes.manual_index ~= nil then
            quotes.manual_index = nil
            changed = true
        end
        local font_size = tonumber(quotes.font_size)
        if font_size == nil or (font_size == 18 and quotes.font_size_override ~= true) then
            quotes.font_size = 12
            quotes.font_size_override = nil
            changed = true
        end
        if quotes.use_home_font_size ~= nil then
            quotes.use_home_font_size = nil
            changed = true
        end
    end

    migrate(store.settings)
    for _name, preset in pairs(store.presets) do
        local page = type(preset) == "table" and (preset.home_page or preset)
        migrate(page)
    end
    return changed
end

local function migrate_home_strip_config(store)
    if type(HomePresets.normalizeStripConfig) ~= "function" then return false end
    local changed = HomePresets.normalizeStripConfig(store.settings)
    local active_preset = type(store.settings) == "table"
        and store.settings.active_preset or nil
    if type(active_preset) ~= "string" or active_preset == "" then
        active_preset = store.active_preset
    end
    local strip = type(store.settings) == "table"
        and type(store.settings.modules) == "table"
        and store.settings.modules.strip or nil
    if (active_preset == HomePresets.DEFAULT_PRESET_NAME
                or active_preset == HomePresets.BOOKSHELF_PRESET_NAME)
            and type(strip) == "table"
            and type(strip.controls) == "table"
            and strip.controls.enabled ~= true then
        strip.controls.enabled = true
        changed = true
    end
    for _name, preset in pairs(store.presets) do
        local page = type(preset) == "table" and (preset.home_page or preset)
        if HomePresets.normalizeStripConfig(page) then changed = true end
    end
    return changed
end

local function migrate_home_featured_config(store)
    if type(HomePresets.normalizeFeaturedConfig) ~= "function" then return false end
    local changed = HomePresets.normalizeFeaturedConfig(store.settings)
    for _name, preset in pairs(store.presets) do
        local page = type(preset) == "table" and (preset.home_page or preset)
        if HomePresets.normalizeFeaturedConfig(page) then changed = true end
    end
    return changed
end

local function migrate_home_layout_grid(store)
    if type(HomePresets.normalizeLayoutGrid) ~= "function" then return false end
    local changed = HomePresets.normalizeLayoutGrid(store.settings)
    for _name, preset in pairs(store.presets) do
        local page = type(preset) == "table" and (preset.home_page or preset)
        if HomePresets.normalizeLayoutGrid(page) then changed = true end
    end
    return changed
end

local function ensure_files()
    local changed = PresetStore.ensureStore("home", HomePresets.defaultHomePage)
    return HomeQuotes.ensureFile() or changed
end

-- The presets share one private copy and save once.
local function migrate_presets()
    local home = PresetStore.loadStore("home")
    local changed = migrate_home_quote_font_size(home)
    changed = migrate_home_featured_config(home) or changed
    changed = migrate_home_strip_config(home) or changed
    changed = migrate_home_layout_grid(home) or changed
    return changed and PresetStore.saveStore("home", home) or false
end

-- One-time seed of home strip book titles from the mosaic "Show title below
-- cover" setting. After this runs once, strip titles are user-owned and the
-- mosaic setting no longer overrides them.
local function seed_strip_titles(cfg)
    if cfg._meta.home_strip_titles_seeded == true then return false end
    local show = type(cfg.mosaic_title_strip) == "table"
        and cfg.mosaic_title_strip.show_title == true
    if show then
        local dcfg = PresetStore.getSettings("home")
        if type(dcfg) == "table" and next(dcfg) ~= nil then
            HomePresets.applyMosaicTitlesToStrips(dcfg, true)
            PresetStore.saveSettings("home", dcfg)
        end
    end
    cfg._meta.home_strip_titles_seeded = true
    return true
end

return {
    config_steps = {
        { id = "home_files", run = ensure_files },
        { id = "home_presets", version = 2, run = migrate_presets },
        { id = "home_strip_titles", run = seed_strip_titles },
    },
}
