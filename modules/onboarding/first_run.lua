-- One-time defaults and backups of the user's own KOReader settings, flagged in config._meta.
local M = {}

function M.apply(plugin)
    local meta = plugin.config._meta

    -- Backup user's original screensaver settings as a preset.
    if not meta.screensaver_backup_created then
        local PresetStore = require("config/preset_store")
        local backup = {
            name = "backup",
            screensaver_type = G_reader_settings:readSetting("screensaver_type"),
            screensaver_message = G_reader_settings:readSetting("screensaver_message"),
            screensaver_show_message = G_reader_settings:isTrue("screensaver_show_message"),
            screensaver_img_background = G_reader_settings:readSetting("screensaver_img_background"),
            screensaver_document_cover = G_reader_settings:readSetting("screensaver_document_cover"),
            screensaver_stretch_images = G_reader_settings:isTrue("screensaver_stretch_images"),
            screensaver_stretch_limit_percentage = G_reader_settings:readSetting("screensaver_stretch_limit_percentage"),
        }
        PresetStore.save("screensaver", backup.name, backup)
        PresetStore.saveSettings("screensaver", backup)
        PresetStore.setActivePreset("screensaver", backup.name)
        meta.screensaver_backup_created = true
        plugin:saveConfig()
    end

    -- Backup user's original footer settings as a preset, once they exist.
    if not meta.footer_backup_created then
        local footer_settings = G_reader_settings:readSetting("footer")
        if footer_settings then
            local PresetStore = require("config/preset_store")
            local util = require("util")
            if type(plugin.config.reader_footer) ~= "table" then
                plugin.config.reader_footer = {}
            end
            local backup = {
                name = "Backup of Original",
                builtin = true,
                footer = util.tableDeepCopy(footer_settings),
                reader_footer_mode = G_reader_settings:readSetting("reader_footer_mode") or 1,
                reader_footer_custom_text = G_reader_settings:readSetting("reader_footer_custom_text") or "KOReader",
                reader_footer_custom_text_repetitions = G_reader_settings:readSetting("reader_footer_custom_text_repetitions") or 1,
            }
            PresetStore.save("reader", backup.name, backup)
            PresetStore.saveSettings("reader", backup)
            PresetStore.setActivePreset("reader", backup.name)
            meta.footer_backup_created = true
            plugin:saveConfig()
        end
    end

    -- Default sort to recently read, mix files and folders.
    -- Always override: KOReader ships "title" as its own default, so guarding
    -- on readSetting() would silently skip this on a fresh install.
    if not meta.sort_defaults_applied then
        G_reader_settings:saveSetting("collate", "access")
        G_reader_settings:saveSetting("collate_mixed", true)
        meta.sort_defaults_applied = true
        plugin:saveConfig()
    end

    -- Default portrait list mode to 5 items per page; fresh installs also get a 3×2 portrait mosaic.
    if not meta.files_per_page_defaulted then
        local ok_bim, BookInfoManager = pcall(require, "bookinfomanager")
        if ok_bim then
            local defaults = { files_per_page = 5 }
            if meta.quickstart_shown_for_version == false then
                defaults.nb_cols_portrait, defaults.nb_rows_portrait = 3, 2
            end
            local ok_fc, FileChooser = pcall(require, "ui/widget/filechooser")
            for key, value in pairs(defaults) do
                BookInfoManager:saveSetting(key, value)
                if ok_fc then FileChooser[key] = value end
            end
        end
        meta.files_per_page_defaulted = true
        plugin:saveConfig()
    end
end

return M
