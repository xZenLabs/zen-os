-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Receives ctx: { plugin, config, settings_apply }

local _ = require("gettext")
local Rakuyomi = require("modules/library/integrations/rakuyomi")
local stats_settings = require("modules/settings/sections/stats_settings")
local zenpm_installer = require("modules/settings/zenpm_installer")
local icons = require("common/ui/icons/inline_icon_map")
local IconItem = require("common/ui/icon_menu_item")

local M = {}

-- Zen OPDS turns itself off at startup while KOReader's OPDS plugin is disabled.
local function enable_koreader_opds()
    local disabled = G_reader_settings:readSetting("plugins_disabled")
    if type(disabled) ~= "table" or not disabled.opds then return end
    disabled.opds = nil
    G_reader_settings:saveSetting("plugins_disabled", disabled)
    G_reader_settings:flush()
end

function M.build(ctx)
    local config = ctx.config
    local plugin = ctx.plugin
    local settings_apply = ctx.settings_apply
    local items = {}

    local zenpm_item = zenpm_installer.build_item(plugin)
    if zenpm_item then
        zenpm_item.icon_name = "zenpm"
        table.insert(items, zenpm_item)
    end

    do
        if type(config.opds) ~= "table" then
            config.opds = {}
        end
        if config.opds.display_mode ~= "list" and config.opds.display_mode ~= "classic" then
            config.opds.display_mode = "mosaic"
        end

        local display_modes = {
            { text = _("Mosaic"),  mode = "mosaic"  },
            { text = _("List"),    mode = "list"    },
            { text = _("Classic"), mode = "classic" },
        }
        local display_mode_items = {}
        for _i, entry in ipairs(display_modes) do
            table.insert(display_mode_items, {
                text = entry.text,
                radio = true,
                checked_func = function()
                    return config.opds.display_mode == entry.mode
                end,
                callback = function(touchmenu_instance)
                    if config.opds.display_mode == entry.mode then return end
                    config.opds.display_mode = entry.mode
                    plugin:saveConfig()
                    if touchmenu_instance then touchmenu_instance:updateItems() end
                end,
            })
        end

        local opds_display_item = IconItem.decorate({
            text = _("Display mode"),
            sub_item_table = display_mode_items,
        }, icons.settings_layout)

        local opds_cover_pref = IconItem.decorate({
            text = _("Prefer large covers"),
            enabled_func = function()
                return config.opds.display_mode == "mosaic"
            end,
            checked_func = function()
                return config.opds.large_covers
            end,
            callback = function(touchmenu_instance)
                config.opds.large_covers = config.opds.large_covers == false
                plugin:saveConfig()
                if touchmenu_instance then touchmenu_instance:updateItems() end
            end,
        })
        opds_cover_pref.checkmark_callback = opds_cover_pref.callback
        local opds_item = {
            text = _("Zen OPDS"), zen_id = "zen_opds",
            help_text = _("Enable ZenOS enhancements to the OPDS browser: cover art, list view, hold menu, and navigation improvements."),
            checked_func = function()
                return config.features.zen_opds ~= false
            end,
            callback = function(touchmenu_instance)
                config.features.zen_opds = config.features.zen_opds == false
                if config.features.zen_opds then enable_koreader_opds() end
                plugin:saveConfig()
                if touchmenu_instance then touchmenu_instance:updateItems() end
                settings_apply.prompt_restart()
            end,
            sub_item_table = { opds_display_item, opds_cover_pref },
        }
        opds_item.checkmark_callback = opds_item.callback
        table.insert(items, IconItem.decorate(opds_item, icons.settings_opds))
    end

    table.insert(items, require("modules/settings/sections/extras_settings/zen_search")(ctx))
    table.insert(items, require("modules/settings/sections/extras_settings/zen_keyboard")(ctx))
    table.insert(items, stats_settings.build(ctx))

    if Rakuyomi.is_available() then
        if type(config.rakuyomi) ~= "table" then
            config.rakuyomi = {}
        end
        local migrated_rakuyomi = false
        if config.rakuyomi.return_to_chapter_list_on_exit == nil then
            if config.rakuyomi.return_to_chapter_list_on_reader_exit ~= nil then
                config.rakuyomi.return_to_chapter_list_on_exit =
                    config.rakuyomi.return_to_chapter_list_on_reader_exit
                migrated_rakuyomi = true
            else
                config.rakuyomi.return_to_chapter_list_on_exit = true
            end
        end
        if config.rakuyomi.return_to_chapter_list_on_reader_exit ~= nil then
            config.rakuyomi.return_to_chapter_list_on_reader_exit = nil
            migrated_rakuyomi = true
        end
        if config.rakuyomi.return_to_chapter_on_reader_exit ~= nil then
            config.rakuyomi.return_to_chapter_on_reader_exit = nil
            migrated_rakuyomi = true
        end
        if migrated_rakuyomi then
            plugin:saveConfig()
        end
        table.insert(items, {
            text = _("Rakuyomi"),
            icon_name = "tab_manga",
            sub_item_table = {
                {
                    text = _("Exclude from Home"),
                    checked_func = function()
                        return config.rakuyomi.exclude_from_home == true
                    end,
                    callback = function(touchmenu_instance)
                        config.rakuyomi.exclude_from_home =
                            config.rakuyomi.exclude_from_home ~= true
                        plugin:saveConfig()
                        local home = settings_apply.get_shared(plugin, "home")
                        if home and home.rebuildActive then home.rebuildActive() end
                        if touchmenu_instance then touchmenu_instance:updateItems() end
                    end,
                },
                {
                    text = _("Open Rakuyomi on manga exit"),
                    checked_func = function()
                        return config.rakuyomi.open_on_manga_exit == true
                    end,
                    callback = function(touchmenu_instance)
                        config.rakuyomi.open_on_manga_exit =
                            config.rakuyomi.open_on_manga_exit ~= true
                        plugin:saveConfig()
                        if touchmenu_instance then touchmenu_instance:updateItems() end
                    end,
                },
                {
                    text = _("Return to chapter list on exit"),
                    enabled_func = function()
                        return config.rakuyomi.open_on_manga_exit == true
                    end,
                    checked_func = function()
                        return config.rakuyomi.return_to_chapter_list_on_exit ~= false
                    end,
                    callback = function(touchmenu_instance)
                        config.rakuyomi.return_to_chapter_list_on_exit =
                            config.rakuyomi.return_to_chapter_list_on_exit == false
                        plugin:saveConfig()
                        if touchmenu_instance then touchmenu_instance:updateItems() end
                    end,
                },
            },
        })
    end

    table.insert(items, {
        icon_glyph = icons.settings_stats,
        text = _("Reading Wrapped"), zen_id = "reading_wrapped",
        callback = function()
            require("common/books/reading_wrapped").show()
        end,
    })
    if config.pin and require("modules/system/lockdown_mode/pin").supported() then
        table.insert(items, require("modules/settings/sections/extras_settings/pin")(ctx))
    end
    table.insert(items, require("modules/settings/sections/extras_settings/lockdown")(ctx))
    return items
end

return M
