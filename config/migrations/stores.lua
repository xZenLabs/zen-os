-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Migrations part: the preset stores and the reader settings kept in them.
---@param ctx table
return function(ctx)
    local PresetStore = require("config/preset_store")
    local HardcoverToken = require("config/hardcover_token")
    local GoogleBooksKey = require("config/google_books_key")

    local function capture_screensaver_settings()
        local g = rawget(_G, "G_reader_settings")
        if not g then return {} end
        return {
            screensaver_type = g:readSetting("screensaver_type"),
            screensaver_message = g:readSetting("screensaver_message"),
            screensaver_show_message = g:isTrue("screensaver_show_message"),
            screensaver_img_background = g:readSetting("screensaver_img_background"),
            screensaver_document_cover = g:readSetting("screensaver_document_cover"),
            screensaver_stretch_images = g:isTrue("screensaver_stretch_images"),
            screensaver_stretch_limit_percentage = g:readSetting("screensaver_stretch_limit_percentage"),
        }
    end

    local function capture_reader_footer_settings()
        local g = rawget(_G, "G_reader_settings")
        if not g then return {} end
        local util = require("util")
        local footer = g:readSetting("footer")
        return {
            footer = type(footer) == "table" and util.tableDeepCopy(footer) or {},
            reader_footer_mode = g:readSetting("reader_footer_mode") or 1,
            reader_footer_custom_text = g:readSetting("reader_footer_custom_text") or "KOReader",
            reader_footer_custom_text_repetitions = g:readSetting("reader_footer_custom_text_repetitions") or 1,
        }
    end

    local function load_reader_theme_settings(cfg, reader_store)
        if type(cfg) ~= "table" then return end
        if type(reader_store.reader_themes) == "table" then
            cfg.reader_themes = reader_store.reader_themes
        end
    end

    local function migrate_reader_preset_zen_settings(store)
        local changed = false

        local function migrate(preset)
            if type(preset) ~= "table" then return end
            local zen = preset.zen
            if type(zen) == "table" then
                if preset.verbose_chapter_time == nil and zen.verbose_chapter_time ~= nil then
                    preset.verbose_chapter_time = zen.verbose_chapter_time
                    changed = true
                end
                if zen.verbose_chapter_time ~= nil then changed = true end
                zen.verbose_chapter_time = nil
                if next(zen) == nil then
                    preset.zen = nil
                    changed = true
                end
            end
            if preset.verbose_chapter_time ~= nil then
                if preset.chapter_time_format == nil then
                    preset.chapter_time_format = preset.verbose_chapter_time == true
                        and "full" or "number"
                end
                preset.verbose_chapter_time = nil
                changed = true
            end
            local format = preset.chapter_time_format
            if format ~= nil and format ~= "full" and format ~= "compact" and format ~= "number"
                    and format ~= "koreader" then
                preset.chapter_time_format = "number"
                changed = true
            end
        end

        migrate(store.settings)
        for _name, preset in pairs(store.presets) do
            migrate(preset)
        end
        return changed and PresetStore.saveStore("reader", store)
    end

    local function migrate_reader_footer_backup(cfg)
        if type(cfg) ~= "table" or type(cfg.reader_footer) ~= "table" then
            return false
        end
        local backup = cfg.reader_footer.backup_preset
        if type(backup) ~= "table" then return false end
        if type(backup.name) ~= "string" or backup.name == "" then
            backup.name = "Backup of Original"
        end
        backup.builtin = true
        PresetStore.save("reader", backup.name, backup)
        PresetStore.saveSettings("reader", capture_reader_footer_settings())
        cfg.reader_footer.backup_preset = nil
        return true
    end

    local function migrate_page_browser_layout(cfg, store)
        if type(cfg) ~= "table" then return false end

        local function valid_layout(layout)
            return layout == "single" or layout == "carousel" or layout == "grid"
        end

        if type(store) ~= "table" then return false end
        if type(store.settings) ~= "table" then store.settings = {} end

        local changed = false
        local layout = store.settings.page_browser_layout
        if not valid_layout(layout) then
            local legacy_config = type(cfg.reader_page_browser) == "table"
                and cfg.reader_page_browser.layout
            local g = rawget(_G, "G_reader_settings")
            local legacy_global = g and g:readSetting("zen_page_browser_layout")
            if valid_layout(legacy_config) then
                layout = legacy_config
            elseif valid_layout(legacy_global) then
                layout = legacy_global
            end
            if valid_layout(layout) then
                store.settings.page_browser_layout = layout
                PresetStore.saveStore("reader", store)
                changed = true
            end
        end

        if cfg.reader_page_browser ~= nil then
            cfg.reader_page_browser = nil
            changed = true
        end

        local g = rawget(_G, "G_reader_settings")
        if g and g:readSetting("zen_page_browser_layout") ~= nil then
            g:delSetting("zen_page_browser_layout")
            pcall(g.flush, g)
            changed = true
        end

        return changed
    end

    -- Stores are created with their initial settings only when missing; Home creates its own.
    local function ensure_stores()
        local changed = PresetStore.ensureStore("stats")
        changed = PresetStore.ensureStore("reader", capture_reader_footer_settings) or changed
        changed = PresetStore.ensureStore("screensaver", capture_screensaver_settings) or changed
        changed = HardcoverToken.ensureFile() or changed
        return GoogleBooksKey.ensureFile() or changed
    end

    -- KOReader's half of reader_status_bar_space_migrated (changed_defaults), before the stores step
    -- so a new reader store copies the fixed footer.
    local function reclaim_status_bar_space(cfg)
        if cfg._meta.reader_status_bar_space_migrated == true then return false end
        local g = rawget(_G, "G_reader_settings")
        local footer = g and g:readSetting("footer")
        if type(footer) ~= "table" then return false end
        footer.reclaim_height = false
        g:saveSetting("footer", footer)
        return false
    end

    ctx.load_reader_theme_settings, ctx.migrate_reader_preset_zen_settings =
        load_reader_theme_settings, migrate_reader_preset_zen_settings
    ctx.migrate_reader_footer_backup, ctx.migrate_page_browser_layout =
        migrate_reader_footer_backup, migrate_page_browser_layout
    ctx.ensure_stores, ctx.reclaim_status_bar_space = ensure_stores, reclaim_status_bar_space
end
