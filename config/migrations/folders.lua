-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Migrations part: folder paths and folder cover settings.
---@param ctx table
return function(ctx)
    local function migrate_folder_path_settings(cfg)
        if type(cfg) ~= "table" then return false end

        local changed = false
        if type(cfg.folder_sort) ~= "table" then
            cfg.folder_sort = {}
            changed = true
        end
        if type(cfg.folder_display_mode) ~= "table" then
            cfg.folder_display_mode = {}
            changed = true
        end
        if type(cfg.folder_cover_paths) ~= "table" then
            cfg.folder_cover_paths = {}
            changed = true
        end
        for folder, slots in pairs(cfg.folder_cover_paths) do
            if type(slots) == "table" then
                local was_empty = next(slots) == nil
                for slot, cover_path in pairs(slots) do
                    local extension = type(cover_path) == "string"
                        and cover_path:lower():match("%.([^./]+)$") or nil
                    if extension ~= "jpg" and extension ~= "jpeg" then
                        slots[slot] = nil
                        changed = true
                    end
                end
                if not was_empty and next(slots) == nil then
                    cfg.folder_cover_paths[folder] = nil
                end
            end
        end

        local g = rawget(_G, "G_reader_settings")
        if not g then return changed end

        local removed_legacy = false
        local valid_display_modes = {
            mosaic_image = true,
            list_image_meta = true,
            list_image_filename = true,
        }

        local legacy_sort = g:readSetting("zen_ui_folder_sort")
        if type(legacy_sort) == "table" then
            for path, entry in pairs(legacy_sort) do
                if type(path) == "string" and cfg.folder_sort[path] == nil then
                    if type(entry) == "string" then
                        cfg.folder_sort[path] = { collate = entry, reverse = false }
                        changed = true
                    elseif type(entry) == "table" and type(entry.collate) == "string" then
                        cfg.folder_sort[path] = {
                            collate = entry.collate,
                            reverse = entry.reverse == true,
                        }
                        changed = true
                    end
                end
            end
            g:delSetting("zen_ui_folder_sort")
            removed_legacy = true
        end

        local legacy_display = g:readSetting("zen_ui_folder_display_mode")
        if type(legacy_display) == "table" then
            for path, mode in pairs(legacy_display) do
                if type(path) == "string" and cfg.folder_display_mode[path] == nil
                        and valid_display_modes[mode] then
                    cfg.folder_display_mode[path] = mode
                    changed = true
                end
            end
            g:delSetting("zen_ui_folder_display_mode")
            removed_legacy = true
        end

        if removed_legacy then
            pcall(g.flush, g)
        end

        return changed or removed_legacy
    end

    local function migrate_folder_cover_keys(cfg)
        local g = rawget(_G, "G_reader_settings")
        if not g or type(cfg) ~= "table" then return false end

        if type(cfg.browser_folder_cover) ~= "table" then
            cfg.browser_folder_cover = {}
        end
        local fbc = cfg.browser_folder_cover
        local changed = false
        local removed_legacy = false

        -- Read legacy keys before deleting them.
        local gallery_val = g:readSetting("folder_gallery_mode")
        local stack_val   = g:isTrue("folder_stack_mode")
        local none_val    = g:isTrue("folder_none_mode")
        local has_legacy  = gallery_val ~= nil or stack_val or none_val

        if has_legacy then
            -- Existing user: override cover_mode from their legacy selection.
            -- merged_with_defaults already ran, so the legacy value must overwrite it.
            -- New installs never have these keys so defaults.lua applies cleanly.
            if none_val then
                fbc.cover_mode = "none"
            elseif stack_val then
                fbc.cover_mode = "stack"
            elseif gallery_val == false then
                fbc.cover_mode = "normal"
            else
                fbc.cover_mode = "gallery"
            end
            changed = true
        end

        for _i, key in ipairs({ "folder_gallery_mode", "folder_stack_mode", "folder_none_mode" }) do
            if g:readSetting(key) ~= nil then
                g:delSetting(key)
                removed_legacy = true
            end
        end

        if removed_legacy then pcall(g.flush, g) end
        return changed or removed_legacy
    end

    local function migrate_bim_folder_cover_keys(cfg)
        if type(cfg._meta) == "table" and cfg._meta.bim_fbc_migrated then
            return false
        end

        local ok, bim = pcall(require, "bookinfomanager")
        if not ok or not bim then return false end

        if type(cfg.browser_folder_cover) ~= "table" then
            cfg.browser_folder_cover = {}
        end
        local fbc = cfg.browser_folder_cover
        -- All BIM folder cover keys used BooleanSetting(default=true): get() = not BIM_value.
        -- Zen config stores the direct value, so: zen_value = BIM_value ~= true.
        local mappings = {
            { bim = "folder_name_centered",     cfg = "name_centered"     },
            { bim = "folder_name_show",         cfg = "show_folder_name"  },
            { bim = "folder_item_count_show",   cfg = "show_item_count"   },
            { bim = "folder_name_opaque",       cfg = "name_opaque"       },
            { bim = "folder_spine_lines_show",  cfg = "show_spine_lines"  },
        }
        -- This old CoverBrowser option never affected Zen's renderer.
        if bim:getSetting("folder_crop_custom_image") ~= nil then
            pcall(bim.saveSetting, bim, "folder_crop_custom_image", nil)
        end
        for _i, m in ipairs(mappings) do
            local bim_val = bim:getSetting(m.bim)
            if bim_val ~= nil then
                fbc[m.cfg] = bim_val ~= true
                pcall(bim.saveSetting, bim, m.bim, nil)
            end
        end

        -- Migrate display modes (plain strings, no inversion)
        if type(cfg.group_view) ~= "table" then cfg.group_view = {} end
        local gv = cfg.group_view
        if type(gv.display_mode) ~= "table" then gv.display_mode = {} end
        local dm = gv.display_mode
        local dm_mappings = {
            { bim = "collection_display_mode", key = "collections" },
            { bim = "history_display_mode",    key = "history"     },
        }
        for _i, m in ipairs(dm_mappings) do
            local bim_val = bim:getSetting(m.bim)
            if bim_val ~= nil then
                dm[m.key] = bim_val
                pcall(bim.saveSetting, bim, m.bim, nil)
            end
        end

        if type(cfg._meta) == "table" then
            cfg._meta.bim_fbc_migrated = true
        end
        return true  -- always save: marks migration as attempted
    end

    ctx.migrate_folder_path_settings, ctx.migrate_folder_cover_keys =
        migrate_folder_path_settings, migrate_folder_cover_keys
    ctx.migrate_bim_folder_cover_keys = migrate_bim_folder_cover_keys
end
