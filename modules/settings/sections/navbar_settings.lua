-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Returns a single menu-item table: { text = _("Navbar"), sub_item_table = {...} }
-- Receives ctx: { config, save_and_apply, settings_apply }

local _ = require("gettext")
local UIManager = require("ui/uimanager")
local getFullRefreshMode = require("common/ui/refresh")
local icon_utils = require("common/ui/icons/icon_utils")
local icons = require("common/ui/icons/inline_icon_map")
local IconItem = require("common/ui/icon_menu_item")
local Accent = require("common/ui/accent")
local State = require("common/core/state")
local Items = require("modules/settings/items")

local PARTS = "modules/settings/sections/navbar_settings/"

local M = {}

function M.build(ctx)
    local config        = ctx.config
    local save_and_apply = ctx.save_and_apply
    local settings_apply = ctx.settings_apply

    local function sync_default_tab_icon()
        icon_utils.copyDefaultCustomTabIcon(icon_utils.pluginDir(), config.navbar)
    end

    local function queue_deferred_navbar_refresh()
        if settings_apply and settings_apply.refresh_navbar_on_menu_close then
            settings_apply.refresh_navbar_on_menu_close()
            return
        end
        local reinject = State.reinject_navbars
            or State.reinject_fm_navbar
        if type(reinject) == "function" then
            UIManager:scheduleIn(0, reinject)
        else
            save_and_apply("navbar")
        end
    end

    local function save_and_defer_navbar_refresh()
        sync_default_tab_icon()
        ctx.plugin:saveConfig()
        queue_deferred_navbar_refresh()
    end

    local save_and_apply_navbar = save_and_defer_navbar_refresh

    local function save_and_reinit_navbar()
        save_and_defer_navbar_refresh()
    end

    local function save_and_reflow_navbar()
        ctx.plugin:saveConfig()
        if settings_apply and settings_apply.reinit_filemanager_on_menu_close then
            settings_apply.reinit_filemanager_on_menu_close()
        else
            save_and_reinit_navbar()
        end
        queue_deferred_navbar_refresh()
    end

    if type(config.navbar.default_tab) ~= "string" or config.navbar.default_tab == "" then
        config.navbar.default_tab = "books"
    end

    local navbar_icon_size_default = 34
    local navbar_label_size_default = 20
    local navbar_icon_size_min, navbar_icon_size_max = 24, 48
    local navbar_label_size_min, navbar_label_size_max = 10, 28

    local function clamp_navbar_size(value, min_value, max_value, default_value)
        value = math.floor((tonumber(value) or default_value) + 0.5)
        return math.max(min_value, math.min(max_value, value))
    end

    local function ensure_navbar_sizes()
        config.navbar.icon_size = clamp_navbar_size(
            config.navbar.icon_size,
            navbar_icon_size_min,
            navbar_icon_size_max,
            navbar_icon_size_default)
        config.navbar.label_size = clamp_navbar_size(
            config.navbar.label_size,
            navbar_label_size_min,
            navbar_label_size_max,
            navbar_label_size_default)
    end

    ensure_navbar_sizes()

    -- Color helpers

    local function navbar_color_item(label, key, default, enabled_func, opacity_key)
        local function color_hex()
            local c = type(config.navbar[key]) == "table" and config.navbar[key] or default
            if not Accent.isSupported() then c = Accent.navbarColor(config, key, default) end
            return string.format("#%02X%02X%02X",
                math.max(0, math.min(255, tonumber(c[1]) or default[1])),
                math.max(0, math.min(255, tonumber(c[2]) or default[2])),
                math.max(0, math.min(255, tonumber(c[3]) or default[3])))
        end
        return {
            text_func = function() return label .. ": " .. color_hex() end,
            enabled_func = enabled_func,
            keep_menu_open = true,
            callback = function(touchmenu_instance)
                local ColorWheelWidget = require("common/ui/color_wheel_widget")
                UIManager:show(ColorWheelWidget:new{
                    title_text = label,
                    hex = color_hex(),
                    opacity = opacity_key and (config.navbar[opacity_key] or 60) or nil,
                    callback = function(hex, opacity)
                        config.navbar[key] = {
                            tonumber(hex:sub(2, 3), 16),
                            tonumber(hex:sub(4, 5), 16),
                            tonumber(hex:sub(6, 7), 16),
                        }
                        if opacity_key then config.navbar[opacity_key] = opacity end
                        save_and_defer_navbar_refresh()
                        if touchmenu_instance then touchmenu_instance:updateItems() end
                    end,
                }, getFullRefreshMode())
            end,
        }
    end

    local pctx = {
        save_and_defer_navbar_refresh = save_and_defer_navbar_refresh,
        save_and_apply_navbar = save_and_apply_navbar,
        save_and_reflow_navbar = save_and_reflow_navbar,
    }
    require(PARTS .. "tabs")(pctx, ctx)
    require(PARTS .. "custom_tabs")(pctx, ctx)
    require(PARTS .. "builtin_tabs")(pctx, ctx)
    require(PARTS .. "arrange")(pctx, ctx)
    local get_default_tab_label, build_default_tab_items = pctx.get_default_tab_label, pctx.build_default_tab_items
    local showTabsArrange, arrange_search_items = pctx.showTabsArrange, pctx.arrange_search_items
    local function navbar() return config.navbar end

    return IconItem.decorate({
        text = _("Navbar"),
        _zen_search_items_func = arrange_search_items,
        sub_item_table = {
            IconItem.decorate({
                zen_id = "tabs", text = _("Tabs") .. " \u{25B8}",
                keep_menu_open = true,
                callback = showTabsArrange,
            }, icons.navbar_tabs),
            IconItem.decorate({
                text = _("Styling"), zen_id = "styling",
                sub_item_table = {
                    {
                        text = _("Labels"),
                        sub_item_table = {
                            {
                                text = _("Show labels"),
                                checked_func = function() return config.navbar.show_labels == true end,
                                enabled_func = function()
                                    return config.navbar.show_labels ~= true
                                        or config.navbar.show_icons ~= false
                                end,
                                callback = function()
                                    if config.navbar.show_labels == true
                                            and config.navbar.show_icons == false then
                                        return
                                    end
                                    config.navbar.show_labels = config.navbar.show_labels ~= true
                                    save_and_reflow_navbar()
                                end,
                            },
                            Items.spin{
                                text_func = function()
                                    ensure_navbar_sizes()
                                    return string.format("%s %s", _("Label size:"), tostring(config.navbar.label_size))
                                end,
                                keep_menu_open = true,
                                enabled_func = function()
                                    return config.navbar.show_labels == true
                                        or config.navbar.show_icons == false
                                end,
                                spin = function()
                                    ensure_navbar_sizes()
                                    return {
                                        title_text = _("Navbar label size"),
                                        value = config.navbar.label_size,
                                        value_min = navbar_label_size_min,
                                        value_max = navbar_label_size_max,
                                        default_value = navbar_label_size_default,
                                    }
                                end,
                                on_set = function(value, touchmenu_instance)
                                    config.navbar.label_size = clamp_navbar_size(value, navbar_label_size_min, navbar_label_size_max, navbar_label_size_default)
                                    save_and_reflow_navbar()
                                    if touchmenu_instance then touchmenu_instance:updateItems() end
                                end,
                            },
                        },
                    },
                    {
                        text = _("Icons"),
                        sub_item_table = {
                            {
                                text = _("Show icons"),
                                checked_func = function() return config.navbar.show_icons ~= false end,
                                enabled_func = function()
                                    return config.navbar.show_icons == false
                                        or config.navbar.show_labels == true
                                end,
                                callback = function()
                                    if config.navbar.show_icons ~= false
                                            and config.navbar.show_labels ~= true then
                                        return
                                    end
                                    config.navbar.show_icons = config.navbar.show_icons == false
                                    save_and_reflow_navbar()
                                end,
                            },
                            Items.spin{
                                text_func = function()
                                    ensure_navbar_sizes()
                                    return string.format("%s %s", _("Icon size:"), tostring(config.navbar.icon_size))
                                end,
                                keep_menu_open = true,
                                enabled_func = function() return config.navbar.show_icons ~= false end,
                                spin = function()
                                    ensure_navbar_sizes()
                                    return {
                                        title_text = _("Navbar icon size"),
                                        value = config.navbar.icon_size,
                                        value_min = navbar_icon_size_min,
                                        value_max = navbar_icon_size_max,
                                        default_value = navbar_icon_size_default,
                                    }
                                end,
                                on_set = function(value, touchmenu_instance)
                                    config.navbar.icon_size = clamp_navbar_size(value, navbar_icon_size_min, navbar_icon_size_max, navbar_icon_size_default)
                                    save_and_reflow_navbar()
                                    if touchmenu_instance then touchmenu_instance:updateItems() end
                                end,
                            },
                        },
                    },
                    {
                        text = _("Active tab"), zen_id = "active_tab",
                        sub_item_table = {
                            {
                                text = _("Underline"), zen_id = "underline",
                                radio = true,
                                checked_func = function()
                                    return config.navbar.active_tab_underline ~= false
                                        and config.navbar.active_tab_filled ~= true
                                        and config.navbar.active_tab_outlined ~= true
                                end,
                                checkmark_callback = function()
                                    config.navbar.active_tab_underline = true
                                    config.navbar.active_tab_filled = false
                                    config.navbar.active_tab_outlined = false
                                    save_and_apply_navbar()
                                end,
                                sub_item_table = {
                                    navbar_color_item(_("Outline color"), "active_tab_color", {0, 0, 0}),
                                },
                            },
                            Items.toggle{
                                text = _("Underline above icon"),
                                enabled_func = function()
                                    return config.navbar.active_tab_underline ~= false
                                        and config.navbar.active_tab_filled ~= true
                                        and config.navbar.active_tab_outlined ~= true
                                end,
                                cfg = navbar, key = "underline_above", on_change = save_and_apply_navbar,
                            },
                            {
                                text = _("Filled"), zen_id = "filled",
                                radio = true,
                                checked_func = function() return config.navbar.active_tab_filled == true end,
                                checkmark_callback = function()
                                    config.navbar.active_tab_filled = true
                                    config.navbar.active_tab_underline = false
                                    config.navbar.active_tab_outlined = false
                                    save_and_apply_navbar()
                                end,
                                sub_item_table = {
                                    navbar_color_item(_("Outline color"), "filled_outline_color", {0xFF, 0xFF, 0xFF}),
                                    navbar_color_item(_("Fill color"), "filled_background_color", {0x4F, 0x6F, 0x8F},
                                        nil, "filled_background_opacity"),
                                },
                            },
                            {
                                text = _("Outlined"), zen_id = "outlined",
                                radio = true,
                                checked_func = function()
                                    return config.navbar.active_tab_outlined == true
                                        and config.navbar.active_tab_filled ~= true
                                end,
                                checkmark_callback = function()
                                    config.navbar.active_tab_outlined = true
                                    config.navbar.active_tab_underline = false
                                    config.navbar.active_tab_filled = false
                                    save_and_apply_navbar()
                                end,
                                sub_item_table = {
                                    navbar_color_item(_("Outline color"), "outlined_color", {0x4F, 0x6F, 0x8F}),
                                },
                            },
                            Items.toggle{
                                text = _("Use accent color"),
                                show_func = Accent.isSupported,
                                separator = true,
                                cfg = navbar, key = "active_tab_use_accent", default_on = true,
                                on_change = save_and_apply_navbar,
                            },
                        },
                    },
                    Items.toggle{
                        text = _("Show top border"),
                        cfg = navbar, key = "show_top_border", on_change = save_and_reflow_navbar,
                    },
                },
            }, icons.navbar_styling),
            IconItem.decorate({
                text_func = function()
                    local current = config.navbar.default_tab or "books"
                    return _("Default tab: ") .. get_default_tab_label(current)
                end,
                keep_menu_open = true,
                sub_item_table_func = build_default_tab_items,
            }, icons.settings_home),
        },
    }, icons.settings_navbar)
end

return M
