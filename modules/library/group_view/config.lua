-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Group view settings: display mode, sort and order per tab and per group, read and saved through the plugin.
return function(ctx)
    local ConfigManager = require("config/manager")
    local author_sort = require("common/books/author_sort")
    local SharedState = require("common/core/shared_state")

    local function refresh_shared_state()
        if ctx.zen_plugin then
            ctx.zen_shared = SharedState.restore(ctx.zen_plugin) or ctx.zen_shared
        end
        return ctx.zen_shared
    end

    local function load_zen_config()
        if ctx.zen_plugin and type(ctx.zen_plugin.config) == "table" then
            return ctx.zen_plugin.config
        end
        local ok, cfg = pcall(ConfigManager.load)
        if ok and type(cfg) == "table" then
            return cfg
        end
    end

    local function save_zen_config(cfg)
        if type(cfg) ~= "table" then return end
        if ctx.zen_plugin and ctx.zen_plugin.config == cfg and type(ctx.zen_plugin.saveConfig) == "function" then
            ctx.zen_plugin:saveConfig()
            return
        end
        pcall(ConfigManager.save, cfg)
        if ctx.zen_plugin and type(ctx.zen_plugin.config) == "table" then
            ctx.zen_plugin.config = cfg
        end
    end

    local function rebuild_home()
        if not ctx.zen_plugin then return end
        local home = SharedState.get(ctx.zen_plugin, "home")
        if home and type(home.rebuildActive) == "function" then
            home.rebuildActive()
        end
    end

    local function get_display_mode(tab_id, group_name, fallback)
        local cfg = load_zen_config()
        local group_view = cfg and cfg.group_view
        local detail_display_mode = group_view and group_view.detail_display_mode
        local tab_detail = detail_display_mode and detail_display_mode[tab_id]
        local stored = group_name and tab_detail and tab_detail[group_name]
        if type(stored) == "string" and stored ~= "" then
            return stored
        end
        local display_mode = group_view and group_view.display_mode
        stored = display_mode and display_mode[tab_id]
        if type(stored) == "string" and stored ~= "" then
            return stored
        end
        return fallback
    end

    local function set_display_mode(tab_id, group_name, mode)
        if type(mode) ~= "string" or mode == "" then return end
        local cfg = load_zen_config()
        if type(cfg) ~= "table" then return end
        if type(cfg.group_view) ~= "table" then cfg.group_view = {} end
        if group_name then
            if type(cfg.group_view.detail_display_mode) ~= "table" then
                cfg.group_view.detail_display_mode = {}
            end
            if type(cfg.group_view.detail_display_mode[tab_id]) ~= "table" then
                cfg.group_view.detail_display_mode[tab_id] = {}
            end
            cfg.group_view.detail_display_mode[tab_id][group_name] = mode
        else
            if type(cfg.group_view.display_mode) ~= "table" then cfg.group_view.display_mode = {} end
            cfg.group_view.display_mode[tab_id] = mode
        end
        save_zen_config(cfg)
    end

    local function get_detail_collate(tab_id, group_name, fallback)
        local cfg = load_zen_config()
        local group_view = cfg and cfg.group_view
        local detail_collate = group_view and group_view.detail_collate
        local tab_collate = detail_collate and detail_collate[tab_id]
        local stored = tab_collate and tab_collate[group_name]
        if type(stored) == "string" and stored ~= "" then
            return stored
        end
        return fallback
    end

    local function set_detail_collate(tab_id, group_name, collate)
        if type(collate) ~= "string" or collate == "" then return end
        local cfg = load_zen_config()
        if type(cfg) ~= "table" then return end
        if type(cfg.group_view) ~= "table" then cfg.group_view = {} end
        if type(cfg.group_view.detail_collate) ~= "table" then cfg.group_view.detail_collate = {} end
        if type(cfg.group_view.detail_collate[tab_id]) ~= "table" then
            cfg.group_view.detail_collate[tab_id] = {}
        end
        cfg.group_view.detail_collate[tab_id][group_name] = collate
        save_zen_config(cfg)
    end

    local function get_group_reverse(tab_id)
        local cfg = load_zen_config()
        local group_view = cfg and cfg.group_view
        local group_reverse = group_view and group_view.group_reverse
        local stored = group_reverse and group_reverse[tab_id]
        if stored ~= nil then
            return stored == true
        end
        return false
    end

    local function set_group_reverse(tab_id, reverse)
        if tab_id ~= "authors" and tab_id ~= "series"
                and tab_id ~= "languages" and tab_id ~= "tags" then return end
        local cfg = load_zen_config()
        if type(cfg) ~= "table" then return end
        if type(cfg.group_view) ~= "table" then cfg.group_view = {} end
        if type(cfg.group_view.group_reverse) ~= "table" then
            cfg.group_view.group_reverse = {}
        end
        cfg.group_view.group_reverse[tab_id] = reverse == true
        save_zen_config(cfg)
        rebuild_home()
    end

    local function get_authors_collate()
        local cfg = load_zen_config()
        local stored = cfg and cfg.group_view and cfg.group_view.authors_collate
        return author_sort.normalize(stored)
    end

    local function set_authors_collate(collate)
        if not author_sort.isMode(collate) then return end
        local cfg = load_zen_config()
        if type(cfg) ~= "table" then return end
        if type(cfg.group_view) ~= "table" then cfg.group_view = {} end
        cfg.group_view.authors_collate = collate
        save_zen_config(cfg)
        rebuild_home()
    end

    local function get_group_collate(tab_id)
        local cfg = load_zen_config()
        local group_collate = cfg and cfg.group_view and cfg.group_view.group_collate
        local stored = group_collate and group_collate[tab_id]
        if stored == "title_natural" or stored == "count" then return stored end
        return "title"
    end

    local function set_group_collate(tab_id, collate)
        if tab_id ~= "series" and tab_id ~= "languages" and tab_id ~= "tags" then return end
        if collate ~= "title" and collate ~= "title_natural" and collate ~= "count" then return end
        local cfg = load_zen_config()
        if type(cfg) ~= "table" then return end
        if type(cfg.group_view) ~= "table" then cfg.group_view = {} end
        if type(cfg.group_view.group_collate) ~= "table" then
            cfg.group_view.group_collate = {}
        end
        cfg.group_view.group_collate[tab_id] = collate
        save_zen_config(cfg)
        rebuild_home()
    end

    local function get_tags_global_collate()
        local cfg = load_zen_config()
        local group_view = cfg and cfg.group_view
        local tags_global = group_view and group_view.tags_global
        local stored = tags_global and tags_global.collate
        if type(stored) == "string" and stored ~= "" then
            return stored
        end
        return "title"
    end

    local function is_tags_global_reverse()
        local cfg = load_zen_config()
        local group_view = cfg and cfg.group_view
        local tags_global = group_view and group_view.tags_global
        if tags_global and tags_global.reverse ~= nil then
            return tags_global.reverse == true
        end
        return false
    end

    local function get_detail_reverse(tab_id, group_name, fallback)
        local cfg = load_zen_config()
        local group_view = cfg and cfg.group_view
        local detail_reverse = group_view and group_view.detail_reverse
        local tab_reverse = detail_reverse and detail_reverse[tab_id]
        local stored = tab_reverse and tab_reverse[group_name]
        if stored ~= nil then
            return stored == true
        end
        return fallback == true
    end

    local function set_detail_reverse(tab_id, group_name, reverse)
        local cfg = load_zen_config()
        if type(cfg) ~= "table" then return end
        if type(cfg.group_view) ~= "table" then cfg.group_view = {} end
        if type(cfg.group_view.detail_reverse) ~= "table" then
            cfg.group_view.detail_reverse = {}
        end
        if type(cfg.group_view.detail_reverse[tab_id]) ~= "table" then
            cfg.group_view.detail_reverse[tab_id] = {}
        end
        if reverse then
            cfg.group_view.detail_reverse[tab_id][group_name] = true
        else
            cfg.group_view.detail_reverse[tab_id][group_name] = nil
        end
        save_zen_config(cfg)
    end

    -- True when up-folder items should be shown (mirrors browser_hide_up_folder config).
    local function should_show_up_folder()
        local p = ctx.zen_plugin
        if not p or type(p.config) ~= "table" then return true end
        local features = p.config.features
        -- Feature not enabled -> default KOReader behaviour: show up folder.
        if type(features) ~= "table" or not features.browser_hide_up_folder then return true end
        local cfg = p.config.browser_hide_up_folder
        -- Feature enabled; default is hide=true. Only show when explicitly set to false.
        return type(cfg) == "table" and cfg.hide_up_folder == false
    end

    ctx.refresh_shared_state, ctx.load_zen_config, ctx.get_display_mode = refresh_shared_state, load_zen_config, get_display_mode
    ctx.set_display_mode, ctx.get_detail_collate, ctx.set_detail_collate = set_display_mode, get_detail_collate, set_detail_collate
    ctx.get_group_reverse, ctx.set_group_reverse, ctx.get_authors_collate = get_group_reverse, set_group_reverse, get_authors_collate
    ctx.set_authors_collate, ctx.get_group_collate, ctx.set_group_collate = set_authors_collate, get_group_collate, set_group_collate
    ctx.get_tags_global_collate, ctx.is_tags_global_reverse, ctx.get_detail_reverse = get_tags_global_collate, is_tags_global_reverse, get_detail_reverse
    ctx.set_detail_reverse, ctx.should_show_up_folder = set_detail_reverse, should_show_up_folder
end
