-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Library settings part: the Folders row and its cover options.
return function(pctx, ctx)
    local _ = require("gettext")
    local icons = require("common/ui/icons/inline_icon_map")
    local IconItem = require("common/ui/icon_menu_item")
    local fbc, save_fbc_and_update = pctx.fbc, pctx.save_fbc_and_update
    local save_and_refresh_series_grouping = pctx.save_and_refresh_series_grouping
    local config = ctx.config

    local folders_item = {
        text = _("Folders"), zen_id = "folders",
        sub_item_table = {
            -- Cover mode subsection
            IconItem.decorate({
                text = _("Covers"), zen_id = "covers",
                sub_item_table = {
                    {
                        text = _("Gallery"), zen_id = "gallery",
                        radio = true,
                        checked_func = function() return fbc().cover_mode == "gallery" end,
                        callback = function()
                            fbc().cover_mode = "gallery"
                            save_fbc_and_update()
                        end,
                    },
                    {
                        text = _("First cover image"), zen_id = "normal",
                        radio = true,
                        checked_func = function() return fbc().cover_mode == "normal" end,
                        callback = function()
                            fbc().cover_mode = "normal"
                            save_fbc_and_update()
                        end,
                    },
                    {
                        text = _("Stack"), zen_id = "stack",
                        radio = true,
                        checked_func = function() return fbc().cover_mode == "stack" end,
                        callback = function()
                            fbc().cover_mode = "stack"
                            save_fbc_and_update()
                        end,
                    },
                    {
                        text = _("None (folder name only)"), zen_id = "none",
                        radio = true,
                        checked_func = function() return fbc().cover_mode == "none" end,
                        callback = function()
                            fbc().cover_mode = "none"
                            save_fbc_and_update()
                        end,
                    },
                    {
                        text = _("Show spine lines"),
                        checked_func = function() return fbc().show_spine_lines ~= false end,
                        callback = function()
                            fbc().show_spine_lines = fbc().show_spine_lines == false
                            save_fbc_and_update()
                        end,
                    },
                    {
                        text = _("Show item count"),
                        checked_func = function() return fbc().show_item_count ~= false end,
                        callback = function()
                            fbc().show_item_count = fbc().show_item_count == false
                            save_fbc_and_update()
                        end,
                    },
                },
            }, icons.settings_covers),
            IconItem.decorate({
                text = _("Group book series into folders"),
                checked_func = function()
                    return config.features.automatic_series_grouping ~= false
                end,
                callback = function()
                    config.features.automatic_series_grouping =
                        config.features.automatic_series_grouping == false
                    save_and_refresh_series_grouping()
                end,
            }, icons.series),
            IconItem.decorate({
                text = _("Hide grouped series"),
                enabled_func = function()
                    return config.features.automatic_series_grouping ~= false
                end,
                checked_func = function()
                    return config.features.hide_grouped_series == true
                end,
                callback = function()
                    config.features.hide_grouped_series =
                        config.features.hide_grouped_series ~= true
                    save_and_refresh_series_grouping()
                end,
            }, icons.hide_reader_actions),
            -- Folder name subsection
            IconItem.decorate({
                text = _("Folder name"),
                sub_item_table = {
                    {
                        text = _("Opaque background"),
                        checked_func = function() return fbc().name_opaque == true end,
                        callback = function()
                            fbc().name_opaque = fbc().name_opaque ~= true
                            save_fbc_and_update()
                        end,
                    },
                    {
                        text = _("Folder name position"),
                        sub_item_table = {
                            {
                                text = _("Center"),
                                radio = true,
                                checked_func = function() return fbc().name_centered == true end,
                                callback = function()
                                    fbc().name_centered = true
                                    save_fbc_and_update()
                                end,
                            },
                            {
                                text = _("Bottom"),
                                radio = true,
                                checked_func = function() return fbc().name_centered ~= true end,
                                callback = function()
                                    fbc().name_centered = false
                                    save_fbc_and_update()
                                end,
                            },
                        },
                    },
                    {
                        text = _("Show folder name"),
                        checked_func = function() return fbc().show_folder_name ~= false end,
                        callback = function()
                            fbc().show_folder_name = fbc().show_folder_name == false
                            save_fbc_and_update()
                        end,
                    },
                },
            }, icons.settings_folder_name),
        },
    }

    pctx.folders_item = folders_item
end
