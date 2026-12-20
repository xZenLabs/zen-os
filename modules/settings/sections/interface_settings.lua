-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

local _ = require("gettext")
local Accent = require("common/ui/accent")
local ColorStyle = require("common/device/color_style")
local UIManager = require("ui/uimanager")
local getFullRefreshMode = require("common/ui/refresh")
local DataStorage = require("datastorage")
local SharedState = require("common/core/shared_state")
local icons = require("common/ui/icons/inline_icon_map")
local IconItem = require("common/ui/icon_menu_item")
local defaults = require("config/defaults")
local LibraryFontPath = require("common/ui/fonts/library_font_path")
local status_bar_section = require("modules/settings/sections/status_bar_settings")
local settings_apply = require("modules/settings/apply")
local zen_settings_utils = require("modules/settings/utils")
local State = require("common/core/state")
local M = {}
local DEFAULT_LIBRARY_FONT = defaults.library_font.font_face
local LIBRARY_WALLPAPERS_DIR = DataStorage:getFullDataDir() .. "/resources/wallpapers"

local resolved_library_font = LibraryFontPath.resolveConfigured
local font_name_text = LibraryFontPath.nameText
local find_registered_font_file = LibraryFontPath.findRegistered
local picker_default = LibraryFontPath.pickerDefault
local ensure_library_font_cfg = LibraryFontPath.ensureConfig

local function schedule_home_rebuild_on_menu_close(plugin)
    if not plugin or not settings_apply.defer_until_settings_close then return end
    settings_apply.defer_until_settings_close("home_rebuild", function()
        local home = SharedState.get(plugin, "home")
        if home and home.rebuildActive then
            home.rebuildActive()
        end
    end)
end

local function refresh_background_surfaces(plugin)
    local home = SharedState.get(plugin, "home")
    if home and type(home.invalidateNavbar) == "function" then
        home.invalidateNavbar()
    end
    if home and home.rebuildActive then
        home.rebuildActive()
    end

    local stack = UIManager._window_stack
    if type(stack) == "table" then
        for _i, entry in ipairs(stack) do
            local widget = entry and entry.widget
            if widget and widget._zen_bg_applied and type(widget.updateItems) == "function" then
                pcall(widget.updateItems, widget)
                UIManager:setDirty(widget, getFullRefreshMode())
            end
        end
    end

    local reinject_navbars = State.reinject_navbars
    if type(reinject_navbars) == "function" then
        reinject_navbars()
    else
        UIManager:setDirty(nil, getFullRefreshMode())
        UIManager:forceRePaint()
    end
end

local function schedule_background_surface_refresh(plugin)
    if not plugin or not settings_apply.defer_until_settings_close then return end
    settings_apply.defer_until_settings_close("background_surfaces", function()
        refresh_background_surfaces(plugin)
    end)
end

local function save_library_font(config, plugin, touchmenu_instance, prompt_restart)
    _G.__ZEN_UI_LIBRARY_FONT_CFG = config.library_font
    plugin:saveConfig()
    settings_apply.reinit_filemanager()
    schedule_home_rebuild_on_menu_close(plugin)
    local strip_cfg = type(config.mosaic_title_strip) == "table" and config.mosaic_title_strip or nil
    if prompt_restart or (strip_cfg and (strip_cfg.show_title == true or strip_cfg.show_author == true)) then
        settings_apply.prompt_restart()
    end
    if touchmenu_instance then
        touchmenu_instance:updateItems()
    end
end
M.saveLibraryFont = save_library_font -- setup guide

local function build_gestures_item(config, plugin)
    local targets = { { id = "quicksettings", text = _("Controls") }, { id = "app_launcher", text = _("Launcher") } }
    local function save(touchmenu_instance)
        plugin:saveConfig()
        if touchmenu_instance then touchmenu_instance:updateItems() end
    end
    local function swipe_target_item(label, key)
        local sub_items = {}
        for _i, target in ipairs(targets) do
            sub_items[#sub_items + 1] = {
                text = target.text,
                radio = true,
                keep_menu_open = true,
                checked_func = function() return config.gestures[key] == target.id end,
                callback = function(touchmenu_instance)
                    config.gestures[key] = target.id
                    save(touchmenu_instance)
                end,
            }
        end
        return {
            enabled_func = function() return config.gestures.top_swipe_split == true end,
            text_func = function()
                local current = ""
                for _i, target in ipairs(targets) do
                    if target.id == config.gestures[key] then current = target.text end
                end
                return require("ffi/util").template(label, current)
            end,
            sub_item_table = sub_items,
        }
    end
    return {
        text = _("Gestures"), zen_id = "gestures",
        sub_item_table = {
            {
                text = _("Split swipe down"),
                keep_menu_open = true,
                checked_func = function() return config.gestures.top_swipe_split == true end,
                callback = function(touchmenu_instance)
                    config.gestures.top_swipe_split = config.gestures.top_swipe_split ~= true
                    save(touchmenu_instance)
                end,
            },
            swipe_target_item(_("Swipe down on left half: %1"), "top_swipe_left"),
            swipe_target_item(_("Swipe down on right half: %1"), "top_swipe_right"),
            {
                text = _("Swipe right to go back"),
                keep_menu_open = true,
                checked_func = function() return config.gestures.back_swipe ~= false end,
                callback = function(touchmenu_instance)
                    config.gestures.back_swipe = config.gestures.back_swipe == false
                    save(touchmenu_instance)
                end,
            },
        },
    }
end

function M.build(ctx)
    local config = ctx.config
    local plugin = ctx.plugin
    local quick_settings_item = require("modules/settings/sections/menu_settings").build(ctx)
    local app_launcher_item = require("modules/settings/sections/app_launcher_settings").build(ctx)
    local navbar_item = require("modules/settings/sections/navbar_settings").build(ctx)

    quick_settings_item.text = _("Controls")
    quick_settings_item.zen_id = "controls"
    IconItem.decorate(quick_settings_item, icons.settings_quick)
    app_launcher_item.text = _("Launcher")
    app_launcher_item.zen_id = "launcher"
    IconItem.decorate(app_launcher_item, icons.settings_launcher)
    app_launcher_item._zen_settings_root = "launcher"
    navbar_item.text = _("Navbar")
    navbar_item.zen_id = "navbar"
    local status_bar_item = status_bar_section.build(ctx)
    local items = {
        quick_settings_item,
        app_launcher_item,
        IconItem.decorate(navbar_item, icons.settings_navbar),
        IconItem.decorate(status_bar_item, icons.settings_status),
        IconItem.decorate(build_gestures_item(config, plugin), icons.open_menu),
    }
    local appearance_items = {}
    local function refresh_accent(touchmenu_instance)
        plugin:saveConfig()
        schedule_background_surface_refresh(plugin)
        if touchmenu_instance then touchmenu_instance:updateItems() end
    end
    local function accent_picker(night_mode)
        local title = night_mode and _("Night mode accent") or _("Accent color")
        local prefix = night_mode and "accent_night_" or "accent_"
        return {
            text_func = function() return title .. ": " .. Accent.hex(config, night_mode) end,
            enabled_func = Accent.isSupported,
            keep_menu_open = true,
            checked_func = night_mode and function() return config.accent_night_enabled == true end or nil,
            checkmark_callback = night_mode and function(touchmenu_instance)
                if not Accent.isSupported() then return end
                config.accent_night_enabled = config.accent_night_enabled ~= true
                refresh_accent(touchmenu_instance)
            end or nil,
            callback = function(touchmenu_instance)
                if not Accent.isSupported() then return end
                local current_hex = Accent.hex(config, night_mode)
                UIManager:show(require("common/ui/color_wheel_widget"):new{
                    title_text = title,
                    hex = current_hex == "#000000" and "#3399FF" or current_hex,
                    opacity = Accent.opacity(config, night_mode),
                    callback = function(hex, opacity)
                        config[prefix .. "color"] = hex
                        config[prefix .. "opacity"] = opacity
                        if night_mode then config.accent_night_enabled = true end
                        refresh_accent(touchmenu_instance)
                    end,
                }, getFullRefreshMode())
            end,
        }
    end
    table.insert(appearance_items, {
        text = _("Accent color"), zen_id = "accent",
        show_func = Accent.isSupported,
        enabled_func = Accent.isSupported,
        checked_func = function() return config.accent_enabled ~= false end,
        checkmark_callback = function(touchmenu_instance)
            if not Accent.isSupported() then return end
            config.accent_enabled = config.accent_enabled == false
            refresh_accent(touchmenu_instance)
        end,
        sub_item_table = {
            accent_picker(false),
            {
                text = _("Reset accent color"),
                enabled_func = Accent.isSupported,
                keep_menu_open = true,
                callback = function(touchmenu_instance)
                    if not Accent.isSupported() then return end
                    config.accent_color = defaults.accent_color
                    config.accent_opacity = defaults.accent_opacity
                    refresh_accent(touchmenu_instance)
                end,
            },
            accent_picker(true),
        },
    })
    IconItem.decorate(appearance_items[#appearance_items], icons.settings_accent)
    if ColorStyle.isSupported() then
        table.insert(appearance_items, IconItem.decorate({
            text = _("Vivid colors"), zen_id = "vivid_colors",
            help_text = _("Makes colors more saturated using the screen's built-in vivid mode."),
            checked_func = function() return ColorStyle.isVivid(config) end,
            callback = function()
                if ColorStyle.setVivid(config, not ColorStyle.isVivid(config)) then plugin:saveConfig() end
            end,
        }, icons.navbar_styling))
    end
    table.insert(appearance_items, {
        text = _("Font"), zen_id = "font",
        text_func = function()
            local cfg = ensure_library_font_cfg(config)
            local ok_fc, FontChooser = pcall(require, "ui/widget/fontchooser")
            local face_text = (cfg.font_face == "default") and _("default")
                or (ok_fc and font_name_text(cfg, FontChooser) or cfg.font_face)
            return string.format("%s %s, %s", _("Font") .. ":", face_text, tostring(cfg.font_size))
        end,
        sub_item_table = {
            {
                zen_id = "font_size",
                text_func = function()
                    local cfg = ensure_library_font_cfg(config)
                    return string.format("%s %s", _("Font size") .. ":", tostring(cfg.font_size))
                end,
                keep_menu_open = true,
                callback = function(touchmenu_instance)
                    local SpinWidget = require("ui/widget/spinwidget")
                    local cfg = ensure_library_font_cfg(config)
                    UIManager:show(SpinWidget:new{
                        title_text = _("Font size"),
                        value = cfg.font_size,
                        value_min = 10,
                        value_max = 40,
                        default_value = 18,
                        callback = function(spin)
                            cfg.font_size = math.max(10, math.min(40, spin.value))
                            save_library_font(config, plugin, touchmenu_instance)
                        end,
                    })
                end,
            },
            {
                _zen_search_text = _("Font"), zen_id = "font_face",
                text_func = function()
                    local cfg = ensure_library_font_cfg(config)
                    local ok_fc, FontChooser = pcall(require, "ui/widget/fontchooser")
                    local face_text = (cfg.font_face == "default") and _("default")
                        or (ok_fc and font_name_text(cfg, FontChooser) or cfg.font_face)
                    return string.format("%s %s", _("Font") .. ":", face_text)
                end,
                keep_menu_open = true,
                _zen_search_skip_children = true,
                sub_item_table_func = function(touchmenu_instance)
                    local ok_fc, FontChooser = pcall(require, "ui/widget/fontchooser")
                    if not ok_fc then return {} end
                    local cfg = ensure_library_font_cfg(config)
                    local default_config, default_file = picker_default(FontChooser)
                    local display_face = cfg.font_face == "default"
                        and default_file or resolved_library_font(cfg.font_face)
                    if type(FontChooser.isFontRegistered) == "function"
                            and not FontChooser.isFontRegistered(display_face) then
                        local registered_face = find_registered_font_file(display_face)
                        if registered_face then
                            display_face = registered_face
                        else
                            cfg.font_face = default_config
                            display_face = default_file
                            save_library_font(config, plugin, touchmenu_instance)
                        end
                    end
                    if not display_face then return {} end
                    local FontList = require("fontlist")
                    local Font = require("ui/font")
                    local font_items = {
                        open_on_menu_item_id_func = function() return display_face end,
                    }
                    for file in pairs(FontList.fontinfo) do
                        local name_text, name = FontChooser.getFontNameText(file)
                        font_items[#font_items + 1] = {
                            text = (name_text or file) .. (file == default_file and "  ★" or ""),
                            font_name = name or name_text or file,
                            menu_item_id = file,
                            radio = true,
                            checked_func = function() return display_face == file end,
                            font_func = function(size) return Font:getFace(file, size) end,
                            keep_menu_open = true,
                            callback = function()
                                local portable_file = LibraryFontPath.toConfig(file)
                                if cfg.font_face ~= portable_file then
                                    cfg.font_face = portable_file
                                    display_face = file
                                    save_library_font(config, plugin, touchmenu_instance, true)
                                end
                            end,
                            hold_callback = function()
                                local InfoMessage = require("ui/widget/infomessage")
                                UIManager:show(InfoMessage:new{ text = file, show_icon = false })
                            end,
                        }
                    end
                    local ffiUtil = require("ffi/util")
                    ---@param a {font_name: string, text: string}
                    ---@param b {font_name: string, text: string}
                    ---@return boolean
                    local function by_name(a, b)
                        if a.font_name ~= b.font_name then
                            return ffiUtil.strcoll(a.font_name, b.font_name)
                        end
                        return ffiUtil.strcoll(a.text, b.text)
                    end
                    table.sort(font_items, by_name)
                    return font_items
                end,
                hold_callback = function()
                    local cfg = ensure_library_font_cfg(config)
                    local font_file = resolved_library_font(cfg.font_face)
                    local InfoMessage = require("ui/widget/infomessage")
                    UIManager:show(InfoMessage:new{ text = font_file, show_icon = false })
                end,
            },
            {
                text = _("Reset font"), zen_id = "reset_font",
                keep_menu_open = true,
                callback = function(touchmenu_instance)
                    local ConfirmBox = require("ui/widget/confirmbox")
                    UIManager:show(ConfirmBox:new{
                        text = _("Reset font family and size to default?"),
                        ok_text = _("Reset"),
                        ok_callback = function()
                            local cfg = ensure_library_font_cfg(config)
                            local changed = cfg.font_face ~= DEFAULT_LIBRARY_FONT or cfg.font_size ~= 18
                            if changed then
                                cfg.font_face = DEFAULT_LIBRARY_FONT
                                cfg.font_size = 18
                                save_library_font(config, plugin, touchmenu_instance, true)
                            end
                        end,
                    })
                end,
            },
        },
    })

    IconItem.decorate(appearance_items[#appearance_items], icons.title)

    local function ensure_lib_bg()
        if type(config.library_background) ~= "table" then config.library_background = {} end
        if config.library_background.enabled == nil then
            config.library_background.enabled = false
        end
        if type(config.library_background.path) ~= "string" then
            config.library_background.path = ""
        end
        local opacity = tonumber(config.library_background.opacity)
        if not opacity then
            config.library_background.opacity = 100
        else
            config.library_background.opacity = math.max(0,
                math.min(100, math.floor(opacity + 0.5)))
        end
        return config.library_background
    end
    local function lib_bg_path()
        return ensure_lib_bg().path
    end
    local function save_lib_bg()
        plugin:saveConfig()
        require("common/ui/background").clearCache()
        settings_apply.reinit_filemanager_on_menu_close()
        schedule_background_surface_refresh(plugin)
    end
    local function set_lib_bg(path)
        ensure_lib_bg().path = path or ""
        save_lib_bg()
    end
    local function lib_bg_error_text(code)
        if code == "missing" then
            return _("Background image file not found.")
        elseif code == "no_decoder" then
            return _("Image support is unavailable on this device.")
        elseif code == "unsupported" or code == "decode_failed" then
            return _("Background image could not be loaded. It may be corrupt or unsupported.")
        end
        return _("No background image selected.")
    end
    local function lib_bg_start_path()
        local path = lib_bg_path()
        if path ~= "" then
            local util = require("util")
            local dir = select(1, util.splitFilePathName(path))
            if type(dir) == "string" and dir ~= "" then
                return dir
            end
        end
        return LIBRARY_WALLPAPERS_DIR
    end

    table.insert(appearance_items, {
        text = _("Wallpaper"), zen_id = "wallpaper",
        checked_func = function()
            return ensure_lib_bg().enabled == true
        end,
        checkmark_callback = function(touchmenu_instance)
            local bg = ensure_lib_bg()
            if bg.enabled ~= true then
                -- Enabling: only allow if the image actually works.
                local bg_mod = require("common/ui/background")
                local ok_img, reason = bg_mod.validateImage(bg.path)
                if not ok_img then
                    bg.enabled = false
                    local InfoMessage = require("ui/widget/infomessage")
                    UIManager:show(InfoMessage:new{
                        text = lib_bg_error_text(reason),
                    })
                    if touchmenu_instance then touchmenu_instance:updateItems() end
                    return
                end
                bg.enabled = true
            else
                bg.enabled = false
            end
            save_lib_bg()
            if touchmenu_instance then touchmenu_instance:updateItems() end
        end,
        sub_item_table = {
            {
                text_func = function()
                    local path = lib_bg_path()
                    if path == "" then return _("Image: none") end
                    local util = require("util")
                    local name = select(2, util.splitFilePathName(path))
                    return _("Image: ") .. (name ~= "" and name or path)
                end,
                keep_menu_open = true,
                callback = function(touchmenu_instance)
                    UIManager:show(zen_settings_utils.newImagePathChooser{
                        select_file = true,
                        select_directory = false,
                        show_files = true,
                        path = lib_bg_start_path(),
                        goHome = function(chooser)
                            chooser:changeToPath(LIBRARY_WALLPAPERS_DIR)
                            return true
                        end,
                        onConfirm = function(file_path)
                            local bg_mod = require("common/ui/background")
                            local ok_img, reason = bg_mod.validateImage(file_path)
                            if not ok_img then
                                local InfoMessage = require("ui/widget/infomessage")
                                UIManager:show(InfoMessage:new{
                                    text = lib_bg_error_text(reason),
                                })
                                return
                            end
                            set_lib_bg(file_path)
                            if touchmenu_instance then touchmenu_instance:updateItems() end
                        end,
                    })
                end,
                hold_callback = function(touchmenu_instance)
                    if lib_bg_path() ~= "" then
                        set_lib_bg("")
                        if touchmenu_instance then touchmenu_instance:updateItems() end
                    end
                end,
            },
            {
                text_func = function()
                    return string.format("%s: %d%%", _("Opacity"),
                        ensure_lib_bg().opacity)
                end,
                enabled_func = function()
                    return ensure_lib_bg().enabled == true
                end,
                keep_menu_open = true,
                callback = function(touchmenu_instance)
                    local bg = ensure_lib_bg()
                    zen_settings_utils.show_value_picker(
                        _("Wallpaper") .. " - " .. _("Opacity"), bg.opacity,
                        function(value)
                            bg.opacity = math.max(0,
                                math.min(100, math.floor(value + 0.5)))
                            save_lib_bg()
                            if touchmenu_instance then touchmenu_instance:updateItems() end
                        end, 0, 100)
                end,
            },
            {
                text = _("Invert with dark mode"),
                checked_func = function()
                    return ensure_lib_bg().invert_with_dark_mode ~= false
                end,
                callback = function()
                    local bg = ensure_lib_bg()
                    bg.invert_with_dark_mode = bg.invert_with_dark_mode == false
                    save_lib_bg()
                end,
            },
        },
    })

    IconItem.decorate(appearance_items[#appearance_items], icons.settings_background)
    table.insert(appearance_items, require("modules/settings/sections/interface_settings/custom_icons")(ctx))
    table.insert(appearance_items, IconItem.decorate({
        text = _("Blur menu background"), zen_id = "blur",
        checked_func = function()
            return config.quick_settings.background_hatching == true
        end,
        callback = function()
            config.quick_settings.background_hatching = config.quick_settings.background_hatching ~= true
            ctx.save_and_apply("quick_settings")
        end,
    }, icons.settings_menu_blur))
    table.insert(items, IconItem.decorate({ text = _("Appearance"), zen_id = "appearance", sub_item_table = appearance_items },
        icons.navbar_styling))
    table.insert(items, {
        text = _("Zen mode"), zen_id = "zen_mode",
        icon_name = "quick_zen",
        checked_func = function() return config.features.zen_mode == true end,
        enabled_func = function() return config.features.lockdown_mode ~= true end,
        callback = function() plugin:onToggleZenMode() end,
    })
    return IconItem.decorate({
        text = _("Interface"),
        sub_item_table = items,
        _zen_settings_root = "interface",
    }, icons.settings_global)
end

return M
