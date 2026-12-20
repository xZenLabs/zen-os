-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Migrations part: keys renamed or dropped by earlier releases.
---@param ctx table
return function(ctx)
    local function normalize_renamed_keys(cfg)
        if type(cfg) ~= "table" then
            return false
        end

        cfg.features = cfg.features or {}
        local changed = false

        if cfg.features.browser_hide_up_folder == nil
           and cfg.features.browser_up_folder ~= nil then
            cfg.features.browser_hide_up_folder = cfg.features.browser_up_folder
            changed = true
        end

        if cfg.features.status_bar == false then
            cfg.features.status_bar = true
            cfg.status_bar = type(cfg.status_bar) == "table" and cfg.status_bar or {}
            cfg.status_bar.left_order, cfg.status_bar.center_order, cfg.status_bar.right_order = {}, {}, {}
            changed = true
        end

        if cfg.browser_hide_up_folder == nil and cfg.browser_up_folder ~= nil then
            cfg.browser_hide_up_folder = cfg.browser_up_folder
            changed = true
        end
        if type(cfg.browser_hide_up_folder) ~= "table" then
            cfg.browser_hide_up_folder = {}
            changed = true
        end
        local lock_mode = cfg.browser_hide_up_folder.lock_home_folder
        if lock_mode == true then
            cfg.browser_hide_up_folder.lock_home_folder = "on"
            changed = true
        elseif lock_mode == false then
            cfg.browser_hide_up_folder.lock_home_folder = "off"
            changed = true
        elseif lock_mode ~= "off" and lock_mode ~= "zen" and lock_mode ~= "on" then
            cfg.browser_hide_up_folder.lock_home_folder = "zen"
            changed = true
        end

        -- Folder covers are always on and no longer need a persisted feature flag.
        if cfg.features.browser_folder_cover ~= nil then
            cfg.features.browser_folder_cover = nil
            changed = true
        end
        if type(cfg.browser_folder_cover) == "table"
                and cfg.browser_folder_cover.crop_to_fit ~= nil then
            cfg.browser_folder_cover.crop_to_fit = nil
            changed = true
        end
        if type(cfg._meta) == "table" and cfg._meta.gallery_mode_defaulted ~= nil then
            cfg._meta.gallery_mode_defaulted = nil
            changed = true
        end

        if type(cfg.navbar) == "table" and cfg.navbar.active_tab_bold ~= nil then
            cfg.navbar.active_tab_bold = nil
            changed = true
        end
        if type(cfg.navbar) == "table" and cfg.navbar.active_tab_styling ~= nil then
            cfg.navbar.active_tab_styling = nil
            changed = true
        end
        -- Reader actions are now always hidden in the library.
        if type(cfg.quick_settings) == "table"
                and cfg.quick_settings.hide_reader_actions_in_library ~= nil then
            cfg.quick_settings.hide_reader_actions_in_library = nil
            changed = true
        end

        if type(cfg.group_view) == "table"
                and cfg.group_view.mark_new_as_tbr ~= nil then
            cfg.group_view.include_new_in_tbr = cfg.group_view.mark_new_as_tbr == true
            cfg.group_view.mark_new_as_tbr = nil
            changed = true
        end

        if cfg.features.reader_color_presets ~= nil then
            cfg.features.reader_themes = cfg.features.reader_color_presets
            changed = true
        end
        if cfg.features.reader_color_presets ~= nil then
            cfg.features.reader_color_presets = nil
            changed = true
        end

        if type(cfg.reader_color_presets) == "table" then
            cfg.reader_themes = cfg.reader_color_presets
            cfg.reader_color_presets = nil
            changed = true
        end

        local reader_themes = cfg.reader_themes
        if type(reader_themes) == "table" and reader_themes.preset ~= nil then
            reader_themes.dark_mode = reader_themes.preset
            reader_themes.light_mode = reader_themes.preset
            reader_themes.preset = nil
            changed = true
        end

        local reader_footer = cfg.reader_footer
        if type(reader_footer) == "table" then
            if reader_footer.verbose_chapter_time ~= nil then
                reader_footer.chapter_time_format = reader_footer.verbose_chapter_time == true
                    and "full" or "number"
                reader_footer.verbose_chapter_time = nil
                changed = true
            end
            for key, fallback in pairs({ chapter_time_format = "number", book_time_format = "koreader" }) do
                local format = reader_footer[key]
                if format ~= "full" and format ~= "compact" and format ~= "number"
                        and format ~= "koreader" then
                    reader_footer[key] = fallback
                    changed = true
                end
            end
        end

        if type(cfg.end_book) == "table" and cfg.end_book.strip_source ~= nil then
            cfg.end_book.strip_source = nil
            changed = true
        end

        local developer = cfg.developer
        if type(developer) == "table" and developer.double_tap_to_open_books ~= nil then
            developer.double_tap = developer.double_tap_to_open_books == true
            developer.double_tap_to_open_books = nil
            changed = true
        end
        if type(developer) == "table" and developer.single_tap_to_open_context_menu ~= nil then
            if developer.single_tap_to_open_context_menu == true then
                developer.single_tap_action = "menu"
            end
            developer.single_tap_to_open_context_menu = nil
            changed = true
        end

        return changed
    end

    local function migrate_legacy_rakuyomi_keys(cfg)
        local rakuyomi = type(cfg) == "table" and cfg.rakuyomi
        if type(rakuyomi) ~= "table" then
            return false
        end

        local changed = false
        if rakuyomi.return_to_chapter_list_on_exit == nil
                and rakuyomi.return_to_chapter_list_on_reader_exit ~= nil then
            rakuyomi.return_to_chapter_list_on_exit =
                rakuyomi.return_to_chapter_list_on_reader_exit
            changed = true
        end
        if rakuyomi.return_to_chapter_list_on_reader_exit ~= nil then
            rakuyomi.return_to_chapter_list_on_reader_exit = nil
            changed = true
        end
        if rakuyomi.return_to_chapter_on_reader_exit ~= nil then
            rakuyomi.return_to_chapter_on_reader_exit = nil
            changed = true
        end
        if rakuyomi.reverse_page_scrolling ~= nil then
            rakuyomi.reverse_page_scrolling = nil
            changed = true
        end

        return changed
    end

    local function collect_setting_keys(g_settings)
        local keys = {}

        if type(g_settings.pairs) == "function" then
            local ok_pairs, iterator, state, first_key = pcall(g_settings.pairs, g_settings)
            if ok_pairs and type(iterator) == "function" then
                local key_name = first_key
                while true do
                    local next_key = iterator(state, key_name)
                    if next_key == nil then break end
                    if type(next_key) == "string" then
                        keys[next_key] = true
                    end
                    key_name = next_key
                end
            end
        end

        local tables_to_scan = {
            rawget(g_settings, "data"),
            rawget(g_settings, "settings"),
            rawget(g_settings, "_data"),
        }

        for i = 1, #tables_to_scan do
            local tbl = tables_to_scan[i]
            if type(tbl) == "table" then
                for key_name in pairs(tbl) do
                    if type(key_name) == "string" then
                        keys[key_name] = true
                    end
                end
            end
        end

        if type(g_settings) == "table" then
            for key_name in pairs(g_settings) do
                if type(key_name) == "string" then
                    keys[key_name] = true
                end
            end
        end

        return keys
    end

    local function migrate_legacy_group_view_keys(cfg)
        local g = rawget(_G, "G_reader_settings")
        if not g or type(cfg) ~= "table" then
            return false
        end

        local changed = false
        local removed_legacy = false

        local function ensure_group_view()
            if type(cfg.group_view) ~= "table" then
                cfg.group_view = {}
                changed = true
            end
            return cfg.group_view
        end

        local function ensure_display_mode()
            local group_view = ensure_group_view()
            if type(group_view.display_mode) ~= "table" then
                group_view.display_mode = {}
                changed = true
            end
            return group_view.display_mode
        end

        local function ensure_detail_collate(tab_id)
            local group_view = ensure_group_view()
            if type(group_view.detail_collate) ~= "table" then
                group_view.detail_collate = {}
                changed = true
            end
            local detail_collate = group_view.detail_collate
            if type(detail_collate[tab_id]) ~= "table" then
                detail_collate[tab_id] = {}
                changed = true
            end
            return detail_collate[tab_id]
        end

        local function ensure_group_reverse()
            local group_view = ensure_group_view()
            if type(group_view.group_reverse) ~= "table" then
                group_view.group_reverse = {}
                changed = true
            end
            return group_view.group_reverse
        end

        local function ensure_detail_reverse(tab_id)
            local group_view = ensure_group_view()
            if type(group_view.detail_reverse) ~= "table" then
                group_view.detail_reverse = {}
                changed = true
            end
            local detail_reverse = group_view.detail_reverse
            if type(detail_reverse[tab_id]) ~= "table" then
                detail_reverse[tab_id] = {}
                changed = true
            end
            return detail_reverse[tab_id]
        end

        local function ensure_tags_global()
            local group_view = ensure_group_view()
            if type(group_view.tags_global) ~= "table" then
                group_view.tags_global = {}
                changed = true
            end
            return group_view.tags_global
        end

        local setting_keys = collect_setting_keys(g)

        for key_name in pairs(setting_keys) do
            local display_tab = key_name:match("^zen_(.+)_display_mode$")
            if display_tab then
                local legacy_value = g:readSetting(key_name)
                if legacy_value ~= nil then
                    local display_mode = ensure_display_mode()
                    if display_mode[display_tab] == nil then
                        display_mode[display_tab] = legacy_value
                        changed = true
                    end
                    g:delSetting(key_name)
                    removed_legacy = true
                end
            else
                local detail_tab, group_name = key_name:match("^zen_(.+)_detail_collate_(.+)$")
                if detail_tab and group_name then
                    local legacy_value = g:readSetting(key_name)
                    if legacy_value ~= nil then
                        local detail_collate = ensure_detail_collate(detail_tab)
                        if detail_collate[group_name] == nil then
                            detail_collate[group_name] = legacy_value
                            changed = true
                        end
                        g:delSetting(key_name)
                        removed_legacy = true
                    end
                else
                    local reverse_tab, reverse_group = key_name:match("^zen_(.+)_detail_reverse_(.+)$")
                    if reverse_tab and reverse_group then
                        local legacy_value = g:readSetting(key_name)
                        if legacy_value ~= nil then
                            local detail_reverse = ensure_detail_reverse(reverse_tab)
                            if detail_reverse[reverse_group] == nil then
                                if legacy_value == true then
                                    detail_reverse[reverse_group] = true
                                end
                                changed = true
                            end
                            g:delSetting(key_name)
                            removed_legacy = true
                        end
                    end
                end
            end
        end

        local tags_global_collate = g:readSetting("zen_tags_global_collate")
        if tags_global_collate ~= nil then
            local tags_global = ensure_tags_global()
            if type(tags_global.collate) ~= "string" or tags_global.collate == "" then
                tags_global.collate = type(tags_global_collate) == "string"
                    and tags_global_collate or "title"
                changed = true
            end
            g:delSetting("zen_tags_global_collate")
            removed_legacy = true
        end

        local tags_global_reverse = g:readSetting("zen_tags_global_reverse")
        if tags_global_reverse ~= nil then
            local tags_global = ensure_tags_global()
            if tags_global.reverse == nil then
                tags_global.reverse = tags_global_reverse == true
                changed = true
            end
            g:delSetting("zen_tags_global_reverse")
            removed_legacy = true
        end

        local authors_reverse = g:readSetting("zen_authors_reverse")
        if authors_reverse ~= nil then
            local group_reverse = ensure_group_reverse()
            if group_reverse.authors == nil then
                group_reverse.authors = authors_reverse == true
                changed = true
            end
            g:delSetting("zen_authors_reverse")
            removed_legacy = true
        end

        local series_reverse = g:readSetting("zen_series_reverse")
        if series_reverse ~= nil then
            local group_reverse = ensure_group_reverse()
            if group_reverse.series == nil then
                group_reverse.series = series_reverse == true
                changed = true
            end
            g:delSetting("zen_series_reverse")
            removed_legacy = true
        end

        if removed_legacy then
            pcall(g.flush, g)
        end

        return changed or removed_legacy
    end

    local function migrate_legacy_owned_keys(cfg)
        local g = rawget(_G, "G_reader_settings")
        if not g or type(cfg) ~= "table" then return false end

        local changed = false
        local removed_legacy = false
        local ratio = g:readSetting("uniform_cover_ratio")
        if ratio ~= nil then
            if cfg.uniform_cover_ratio == nil and type(ratio) == "string" and ratio ~= "" then
                cfg.uniform_cover_ratio = ratio
                changed = true
            end
            g:delSetting("uniform_cover_ratio")
            removed_legacy = true
        end

        local default_url = g:readSetting("opds_default_url")
        if default_url ~= nil then
            if type(cfg.opds) ~= "table" then cfg.opds = {} end
            if cfg.opds.default_url == nil and type(default_url) == "string" and default_url ~= "" then
                cfg.opds.default_url = default_url
                changed = true
            end
            g:delSetting("opds_default_url")
            removed_legacy = true
        end

        if removed_legacy then pcall(g.flush, g) end
        return changed or removed_legacy
    end

    local function migrate_legacy_substring_search(cfg)
        local g = rawget(_G, "G_reader_settings")
        if not g or type(cfg) ~= "table" then return false end

        local legacy = g:readSetting("substring_search")
        if legacy == nil then return false end

        if type(cfg.search) ~= "table" then cfg.search = {} end
        cfg.search.substring = legacy ~= false
        g:delSetting("substring_search")
        pcall(g.flush, g)
        return true
    end

    local function migrate_legacy_updater_keys(cfg)
        local g = rawget(_G, "G_reader_settings")
        if not g or type(cfg) ~= "table" then
            return false
        end

        if type(cfg.updater) ~= "table" then
            cfg.updater = {}
        end
        local updater = cfg.updater
        local changed = false
        local removed_legacy = false

        for _i, key_name in ipairs({
            "latest_version",
            "update_dl_url",
            "update_sha256",
        }) do
            if updater[key_name] ~= nil then
                updater[key_name] = nil
                changed = true
            end
        end

        local function del_legacy(key_name)
            g:delSetting(key_name)
            removed_legacy = true
        end

        local just_updated = g:readSetting("zen_ui_just_updated")
        if just_updated ~= nil then
            if type(just_updated) == "string" and updater.just_updated_version ~= just_updated then
                updater.just_updated_version = just_updated
                changed = true
            end
            del_legacy("zen_ui_just_updated")
        end

        local last_check = g:readSetting("zen_ui_last_update_check")
        if last_check ~= nil then
            local normalized = type(last_check) == "number" and last_check or 0
            if updater.last_update_check ~= normalized then
                updater.last_update_check = normalized
                changed = true
            end
            del_legacy("zen_ui_last_update_check")
        end

        local update_available = g:readSetting("zen_ui_update_available")
        if update_available ~= nil then
            local normalized = update_available == true
            if updater.update_available ~= normalized then
                updater.update_available = normalized
                changed = true
            end
            del_legacy("zen_ui_update_available")
        end

        local latest_version = g:readSetting("zen_ui_latest_version")
        if latest_version ~= nil then
            del_legacy("zen_ui_latest_version")
        end

        local update_dl_url = g:readSetting("zen_ui_update_dl_url")
        if update_dl_url ~= nil then
            del_legacy("zen_ui_update_dl_url")
        end

        local update_sha256 = g:readSetting("zen_ui_update_sha256")
        if update_sha256 ~= nil then
            del_legacy("zen_ui_update_sha256")
        end

        local update_channel = g:readSetting("zen_ui_update_channel")
        if update_channel ~= nil then
            local normalized = update_channel == "beta" and "beta" or "stable"
            if updater.update_channel ~= normalized then
                updater.update_channel = normalized
                changed = true
            end
            del_legacy("zen_ui_update_channel")
        end

        local update_auto_check = g:readSetting("zen_ui_update_auto_check")
        if update_auto_check ~= nil then
            local normalized = update_auto_check ~= false
            if updater.update_auto_check ~= normalized then
                updater.update_auto_check = normalized
                changed = true
            end
            del_legacy("zen_ui_update_auto_check")
        end

        if removed_legacy then
            pcall(g.flush, g)
        end

        return changed
    end

    ctx.normalize_renamed_keys, ctx.migrate_legacy_rakuyomi_keys = normalize_renamed_keys, migrate_legacy_rakuyomi_keys
    ctx.migrate_legacy_group_view_keys, ctx.migrate_legacy_owned_keys =
        migrate_legacy_group_view_keys, migrate_legacy_owned_keys
    ctx.migrate_legacy_substring_search, ctx.migrate_legacy_updater_keys =
        migrate_legacy_substring_search, migrate_legacy_updater_keys
end
