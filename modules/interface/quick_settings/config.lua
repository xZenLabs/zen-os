-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Quick settings defaults, and the load that fills them in and migrates the legacy layout.
local filebrowser_slots = { "filebrowser", "FilebrowserPlus", "filebrowserplus" }

-- Fresh per load, as callers may keep and change nested tables.
local function defaults()
    return {
        button_order = { "wifi", "night", "rotate", "restart", "sleep" },
        show_buttons = {
            wifi = true,
            bluetooth = false,
            night = true,
            frontlight = false,
            gyro = false,
            rotate = true,
            zen = false,
            lockdown = false,
            incognito = false,
            pin_lock = false,
            pin_next = false,
            search = false,
            usb = false,
            quickrss = false,
            cloud = false,
            zlibrary = false,
            calibre = false,
            calibre_search = false,
            restart = true,
            exit = true,
            sleep = true,
            -- External plugin buttons (disabled by default; enable if plugin is installed)
            notion = false,
            streak = false,
            opds = false,
            airplanemode = false,
            zen_settings = false,
            library_home = false,
            launcher = false,
            filebrowser = false,
            tailscale = false,
            zenfm = false,
            zenpm = false,
            puzzle = false,
            crossword = false,
            connections = false,
            stats_progress = false,
            stats_calendar = false,
            battery_stats = false,
            annotations = false,
            kosync = false,
            chess = false,
            casualchess = false,
            localsend = false,
            screenshot = false,
        },
        show_labels = true,
        reader_actions = {},
        show_frontlight = true,
        show_warmth = true,
        unified_light_slider = true,
        gyro_label = "",
        gyro_icon = "quick_rotate",
        zen_settings_label = "",
        zen_settings_icon = "zen_ui",
        launcher_label = "",
        launcher_icon = "app_launcher",
        rotate_action = "cycle",
        screenshot_timer_seconds = 3,
        tailscale_toggle_wifi = false,
        custom_buttons = {},  -- array of { id, label, icon, action }
        next_custom_id = 0,
        layout_version = 2,
    }
end

local function load(zen_plugin)
    local utils = require("common/core/utils")
    local config_default = defaults()
    local config = zen_plugin.config.quick_settings or {}
    local legacy_layout = config.layout_version ~= 2
    for k, v in pairs(config_default) do
        if config[k] == nil then
            config[k] = utils.deepcopy(v)
        end
    end
    if type(config.show_buttons) == "table" then
        -- Track which buttons are being set for the first time (nil = never explicitly stored)
        local first_time = {}
        for k, v in pairs(config_default.show_buttons) do
            if config.show_buttons[k] == nil then
                first_time[k] = true
                config.show_buttons[k] = v
            end
        end
        -- Auto-enable plugin-dependent buttons on first run if the plugin is installed
        local function autoEnable(key, slots)
            if first_time[key] then
                local ok_fm, FileManager = pcall(require, "apps/filemanager/filemanager")
                local ok_ru, ReaderUI    = pcall(require, "apps/reader/readerui")
                local ui = (ok_fm and FileManager.instance) or (ok_ru and ReaderUI.instance)
                if ui then
                    for _i, slot in ipairs(slots) do
                        if ui[slot] then
                            config.show_buttons[key] = true
                            break
                        end
                    end
                end
            end
        end
        autoEnable("filebrowser", filebrowser_slots)
    else
        config.show_buttons = utils.deepcopy(config_default.show_buttons)
        -- Auto-enable plugin-dependent buttons on first ever config creation
        local ok_fm, FileManager = pcall(require, "apps/filemanager/filemanager")
        local ok_ru, ReaderUI    = pcall(require, "apps/reader/readerui")
        local ui = (ok_fm and FileManager.instance) or (ok_ru and ReaderUI.instance)
        if ui then
            for _i, slot in ipairs(filebrowser_slots) do
                if ui[slot] then
                    config.show_buttons.filebrowser = true
                    break
                end
            end
        end
    end
    if legacy_layout then
        local selected = {}
        local seen = {}
        local custom_ids = {}
        for _i, button in ipairs(config.custom_buttons or {}) do
            if type(button.id) == "string" then custom_ids[button.id] = true end
        end
        for _i, id in ipairs(config.button_order or {}) do
            if (config.show_buttons[id] == true or custom_ids[id]) and not seen[id] then
                selected[#selected + 1] = id
                seen[id] = true
            end
        end
        config.button_order = selected
        config.layout_version = 2
    elseif type(config.button_order) ~= "table" then
        config.button_order = utils.deepcopy(config_default.button_order)
    else
        local seen = {}
        local deduped = {}
        for _i, id in ipairs(config.button_order) do
            if not seen[id] then
                seen[id] = true
                table.insert(deduped, id)
            end
        end
        config.button_order = deduped
    end
    -- Sync custom button IDs into button_order and show_buttons
    if type(config.custom_buttons) ~= "table" then config.custom_buttons = {} end
    if type(config.next_custom_id) ~= "number" then config.next_custom_id = 0 end
    local cb_ids = {}
    for _i, cb in ipairs(config.custom_buttons) do
        if type(cb.id) == "string" then
            cb_ids[cb.id] = true
            if config.show_buttons[cb.id] == nil then
                config.show_buttons[cb.id] = true
            end
        end
    end
    -- Remove stale cb_ entries (deleted custom buttons) from button_order
    local clean_order = {}
    for _i, id in ipairs(config.button_order) do
        if id:sub(1, 3) ~= "cb_" or cb_ids[id] then
            table.insert(clean_order, id)
        end
    end
    config.button_order = clean_order
    -- Remove stale cb_ entries from show_buttons
    for key in pairs(config.show_buttons) do
        if key:sub(1, 3) == "cb_" and not cb_ids[key] then
            config.show_buttons[key] = nil
        end
    end
    zen_plugin.config.quick_settings = config
    if legacy_layout and type(zen_plugin.saveConfig) == "function" then
        zen_plugin:saveConfig()
    end
    return config, config_default
end

return { load = load, filebrowser_slots = filebrowser_slots }
