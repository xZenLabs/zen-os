-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Navbar settings: defaults, and the load that fills them in and migrates old keys.
return function(ctx)
    local utils = require("common/core/utils")
    local zen_plugin = ctx.zen_plugin

    local navbar_icon_size_min, navbar_icon_size_max = 24, 48
    local navbar_label_size_min, navbar_label_size_max = 10, 28

    local function clampNavbarSize(value, min_value, max_value, default_value)
        value = math.floor((tonumber(value) or default_value) + 0.5)
        return math.max(min_value, math.min(max_value, value))
    end

    local config_default = {
        show_tabs = {
            books = true,
            archive = false,
            folder = false,
            kindle = false,
            manga = true,
            news = true,
            continue = true,
            history = false,
            favorites = false,
            collections = false,
            authors = false,
            series = false,
            languages = false,
            tags = false,
            to_be_read = false,
            home = true,
            search = false,
            calibre_search = false,
            stats = false,
            exit = false,
            page_left = false,
            page_right = false,
            menu = false,
        },
        tab_order = { "books", "manga", "news", "continue", "home" },
        show_icons = true,
        show_labels = true,
        icon_size = 34,
        label_size = 20,
        books_label = "",  -- empty = auto-translated "Library"
        home_label = "",   -- empty = auto-translated "Home"
        default_tab = "books",
        folder_path = "",
        folder_label = "",
        folder_icon = "tab_folder",
        manga_action = "rakuyomi",
        manga_folder = "",
        news_action = "quickrss",
        news_folder = "",
        active_tab_color = {0, 0, 0},
        active_tab_use_accent = true,
        active_tab_underline = true,
        active_tab_filled = false,
        active_tab_outlined = false,
        outlined_color = {0x4F, 0x6F, 0x8F},
        filled_outline_color = {0xFF, 0xFF, 0xFF},
        filled_background_color = {0x4F, 0x6F, 0x8F},
        filled_background_opacity = 60,
        underline_above = false,
        show_top_border = false,
        layout_version = 2,
    }

    local function loadConfig()
        local config = zen_plugin.config.navbar or {}
        local legacy_layout = config.layout_version ~= 2
        for k, v in pairs(config_default) do
            if config[k] == nil then
                config[k] = utils.deepcopy(v)
            end
        end
        if type(config.show_tabs) == "table" then
            for k, v in pairs(config_default.show_tabs) do
                if config.show_tabs[k] == nil then
                    config.show_tabs[k] = v
                end
            end
        else
            config.show_tabs = config_default.show_tabs
        end
        if legacy_layout then
            local selected = {}
            local seen = {}
            local custom_ids = {}
            for _i, tab in ipairs(config.custom_tabs or {}) do
                if type(tab.id) == "string" then custom_ids[tab.id] = true end
            end
            for _i, id in ipairs(config.tab_order or {}) do
                if (config.show_tabs[id] == true or custom_ids[id]) and not seen[id] then
                    selected[#selected + 1] = id
                    seen[id] = true
                end
            end
            config.tab_order = selected
            config.layout_version = 2
        elseif type(config.tab_order) ~= "table" then
            config.tab_order = config_default.tab_order
        else
            local order_set = {}
            local deduped = {}
            for _i, id in ipairs(config.tab_order) do
                if not order_set[id] then
                    order_set[id] = true
                    deduped[#deduped + 1] = id
                end
            end
            config.tab_order = deduped
        end
        config.icon_size = clampNavbarSize(
            config.icon_size,
            navbar_icon_size_min,
            navbar_icon_size_max,
            config_default.icon_size)
        config.label_size = clampNavbarSize(
            config.label_size,
            navbar_label_size_min,
            navbar_label_size_max,
            config_default.label_size)
        -- migrate old hard-coded English default
        if config.books_label == "Library" then config.books_label = "" end
        if config.home_label == "Home" then config.home_label = "" end
        zen_plugin.config.navbar = config
        if legacy_layout and type(zen_plugin.saveConfig) == "function" then
            zen_plugin:saveConfig()
        end
        return config
    end

    ctx.config_default, ctx.loadConfig = config_default, loadConfig
end
