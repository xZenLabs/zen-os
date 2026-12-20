-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- General settings part: the Schedules row (brightness, night mode and warmth by time of day).
return function(ctx)
    local _ = require("gettext")
    local UIManager = require("ui/uimanager")
    local Device = require("device")
    local ConfirmBox = require("ui/widget/confirmbox")
    local restart = require("common/core/restart")
    local utils = require("modules/settings/utils")
    local icons = require("common/ui/icons/inline_icon_map")
    local State = require("common/core/state")
    local config = ctx.config
    local plugin = ctx.plugin

    -- Disables the built-in autowarmth plugin if it's running, then prompts restart.
    -- Uses the same dialog style as incompatible_plugins_check.
    local function disable_autowarmth()
        if not package.loaded["suntime"] then return end
        if not G_reader_settings then return end
        local disabled_list = G_reader_settings:readSetting("plugins_disabled")
        if type(disabled_list) ~= "table" then disabled_list = {} end
        if disabled_list["autowarmth"] ~= nil then return end  -- already disabled
        -- Resolve plugin dir from the sentinel module's source path.
        local dir
        local mod = package.loaded["suntime"]
        if type(mod) == "table" then
            for _k, v in pairs(mod) do
                if type(v) == "function" then
                    local info = debug.getinfo(v, "S")
                    local src = info and info.source
                    if src and src:sub(1, 1) == "@" then
                        local d = src:sub(2):match("^(.*)/[^/]+%.lua$")
                        if d then dir = d .. "/" end
                    end
                    break
                end
            end
        end
        disabled_list["autowarmth"] = dir or "autowarmth"
        G_reader_settings:saveSetting("plugins_disabled", disabled_list)
        G_reader_settings:flush()
        UIManager:scheduleIn(0.5, function()
            UIManager:show(ConfirmBox:new{
                text         = _("Incompatible plugins have been disabled:") .. "\nAuto warmth and night mode",
                dismissable  = false,
                no_ok_button = true,
                cancel_text  = _("Restart now"),
                cancel_callback = function()
                    restart.request()
                end,
            })
        end)
    end

    local function mode_value_label(mode, setting)
        return mode .. " " .. setting:lower()
    end

    local function mode_pair_label(setting)
        return _("Light mode") .. " / " .. _("Dark mode") .. " " .. setting:lower()
    end

    -- Schedule helpers

    local function get_night_schedule_config()
        if type(config.night_mode_schedule) ~= "table" then
            config.night_mode_schedule = {}
        end
        local cfg = config.night_mode_schedule
        return {
            night_on_h  = tonumber(cfg.night_on_h)  or 22,
            night_on_m  = tonumber(cfg.night_on_m)  or 0,
            night_off_h = tonumber(cfg.night_off_h) or 7,
            night_off_m = tonumber(cfg.night_off_m) or 0,
        }
    end

    local function trigger_night_schedule_reschedule()
        local sched = State.night_schedule
        if sched and type(sched.reschedule) == "function" then
            sched.reschedule()
        end
    end

    local function get_warmth_schedule_config()
        if type(config.warmth_schedule) ~= "table" then
            config.warmth_schedule = {}
        end
        local cfg = config.warmth_schedule
        return {
            day_h       = tonumber(cfg.day_h)       or 7,
            day_m       = tonumber(cfg.day_m)       or 0,
            day_value   = tonumber(cfg.day_value)   or 3,
            night_h     = tonumber(cfg.night_h)     or 20,
            night_m     = tonumber(cfg.night_m)     or 0,
            night_value = tonumber(cfg.night_value) or 8,
            use_mode_values = cfg.use_mode_values == true,
        }
    end

    local function trigger_warmth_schedule_reschedule()
        local sched = State.warmth_schedule
        if sched and type(sched.reschedule) == "function" then
            sched.reschedule()
        end
    end

    local function get_brightness_schedule_config()
        if type(config.brightness_schedule) ~= "table" then
            config.brightness_schedule = {}
        end
        local cfg = config.brightness_schedule
        return {
            day_h       = tonumber(cfg.day_h)       or 7,
            day_m       = tonumber(cfg.day_m)       or 0,
            day_value   = tonumber(cfg.day_value)   or 20,
            night_h     = tonumber(cfg.night_h)     or 20,
            night_m     = tonumber(cfg.night_m)     or 0,
            night_value = tonumber(cfg.night_value) or 8,
            use_mode_values = cfg.use_mode_values == true,
        }
    end

    local function trigger_brightness_schedule_reschedule()
        local sched = State.brightness_schedule
        if sched and type(sched.reschedule) == "function" then
            sched.reschedule()
        end
    end

    local brightness_item = {
        icon_glyph = icons.schedule_brightness,
        text = _("Brightness"),
        sub_item_table = {
            {
                text = _("Enable brightness schedule"),
                checked_func = function()
                    return config.features.brightness_schedule == true
                end,
                callback = function()
                    config.features.brightness_schedule =
                        config.features.brightness_schedule ~= true
                    get_brightness_schedule_config()
                    config.brightness_schedule.use_mode_values = false
                    plugin:saveConfig()
                    trigger_brightness_schedule_reschedule()
                    if config.features.brightness_schedule then
                        disable_autowarmth()
                    end
                end,
            },
            {
                text = mode_pair_label(_("Brightness")),
                checked_func = function()
                    return get_brightness_schedule_config().use_mode_values
                end,
                callback = function()
                    local cfg = get_brightness_schedule_config()
                    config.brightness_schedule.use_mode_values = not cfg.use_mode_values
                    if config.brightness_schedule.use_mode_values then
                        config.features.brightness_schedule = false
                    end
                    plugin:saveConfig()
                    trigger_brightness_schedule_reschedule()
                    if config.brightness_schedule.use_mode_values then
                        disable_autowarmth()
                    end
                end,
            },
            {
                text_func = function()
                    local cfg = get_brightness_schedule_config()
                    return _("Day brightness time") .. ": " .. utils.fmt_time(cfg.day_h, cfg.day_m)
                end,
                enabled_func = function()
                    return config.features.brightness_schedule == true
                end,
                keep_menu_open = true,
                callback = function(touchmenu_instance)
                    local cfg = get_brightness_schedule_config()
                    utils.show_time_picker(_("Day brightness time"), cfg.day_h, cfg.day_m,
                        function(h, m)
                            if type(config.brightness_schedule) ~= "table" then
                                config.brightness_schedule = {}
                            end
                            config.brightness_schedule.day_h = h
                            config.brightness_schedule.day_m = m
                            plugin:saveConfig()
                            trigger_brightness_schedule_reschedule()
                            if touchmenu_instance then touchmenu_instance:updateItems() end
                        end)
                end,
            },
            {
                text_func = function()
                    local cfg = get_brightness_schedule_config()
                    if config.features.brightness_schedule == true then
                        return _("Day brightness") .. ": " .. cfg.day_value
                    end
                    return mode_value_label(_("Light mode"), _("Brightness"))
                        .. ": " .. cfg.day_value
                end,
                enabled_func = function()
                    local cfg = get_brightness_schedule_config()
                    return config.features.brightness_schedule == true or cfg.use_mode_values
                end,
                keep_menu_open = true,
                callback = function(touchmenu_instance)
                    local cfg = get_brightness_schedule_config()
                    local powerd = Device.powerd
                    local title = config.features.brightness_schedule == true
                        and _("Day brightness")
                        or mode_value_label(_("Light mode"), _("Brightness"))
                    utils.show_value_picker(title, cfg.day_value,
                        function(v)
                            if type(config.brightness_schedule) ~= "table" then
                                config.brightness_schedule = {}
                            end
                            config.brightness_schedule.day_value = v
                            plugin:saveConfig()
                            trigger_brightness_schedule_reschedule()
                            if touchmenu_instance then touchmenu_instance:updateItems() end
                        end, 0, powerd.fl_max)
                end,
            },
            {
                text_func = function()
                    local cfg = get_brightness_schedule_config()
                    return _("Night brightness time") .. ": " .. utils.fmt_time(cfg.night_h, cfg.night_m)
                end,
                enabled_func = function()
                    return config.features.brightness_schedule == true
                end,
                keep_menu_open = true,
                callback = function(touchmenu_instance)
                    local cfg = get_brightness_schedule_config()
                    utils.show_time_picker(_("Night brightness time"), cfg.night_h, cfg.night_m,
                        function(h, m)
                            if type(config.brightness_schedule) ~= "table" then
                                config.brightness_schedule = {}
                            end
                            config.brightness_schedule.night_h = h
                            config.brightness_schedule.night_m = m
                            plugin:saveConfig()
                            trigger_brightness_schedule_reschedule()
                            if touchmenu_instance then touchmenu_instance:updateItems() end
                        end)
                end,
            },
            {
                text_func = function()
                    local cfg = get_brightness_schedule_config()
                    if config.features.brightness_schedule == true then
                        return _("Night brightness") .. ": " .. cfg.night_value
                    end
                    return mode_value_label(_("Dark mode"), _("Brightness"))
                        .. ": " .. cfg.night_value
                end,
                enabled_func = function()
                    local cfg = get_brightness_schedule_config()
                    return config.features.brightness_schedule == true or cfg.use_mode_values
                end,
                keep_menu_open = true,
                callback = function(touchmenu_instance)
                    local cfg = get_brightness_schedule_config()
                    local powerd = Device.powerd
                    local title = config.features.brightness_schedule == true
                        and _("Night brightness")
                        or mode_value_label(_("Dark mode"), _("Brightness"))
                    utils.show_value_picker(title, cfg.night_value,
                        function(v)
                            if type(config.brightness_schedule) ~= "table" then
                                config.brightness_schedule = {}
                            end
                            config.brightness_schedule.night_value = v
                            plugin:saveConfig()
                            trigger_brightness_schedule_reschedule()
                            if touchmenu_instance then touchmenu_instance:updateItems() end
                        end, 0, powerd.fl_max)
                end,
            },
        },
    }

    local night_item = {
        icon_glyph = icons.schedule_night,
        text = _("Night mode schedule"),
        sub_item_table = {
            {
                text = _("Enable night mode schedule"),
                checked_func = function()
                    return config.features.night_mode_schedule == true
                end,
                callback = function()
                    config.features.night_mode_schedule =
                        config.features.night_mode_schedule ~= true
                    plugin:saveConfig()
                    trigger_night_schedule_reschedule()
                    if config.features.night_mode_schedule then
                        disable_autowarmth()
                    end
                end,
            },
            {
                text_func = function()
                    local cfg = get_night_schedule_config()
                    return _("Night mode on: ") .. utils.fmt_time(cfg.night_on_h, cfg.night_on_m)
                end,
                enabled_func = function()
                    return config.features.night_mode_schedule == true
                end,
                keep_menu_open = true,
                callback = function(touchmenu_instance)
                    local cfg = get_night_schedule_config()
                    utils.show_time_picker(_("Night mode on time"),
                        cfg.night_on_h, cfg.night_on_m,
                        function(h, m)
                            if type(config.night_mode_schedule) ~= "table" then
                                config.night_mode_schedule = {}
                            end
                            config.night_mode_schedule.night_on_h = h
                            config.night_mode_schedule.night_on_m = m
                            plugin:saveConfig()
                            trigger_night_schedule_reschedule()
                            if touchmenu_instance then touchmenu_instance:updateItems() end
                        end)
                end,
            },
            {
                text_func = function()
                    local cfg = get_night_schedule_config()
                    return _("Night mode off: ") .. utils.fmt_time(cfg.night_off_h, cfg.night_off_m)
                end,
                enabled_func = function()
                    return config.features.night_mode_schedule == true
                end,
                keep_menu_open = true,
                callback = function(touchmenu_instance)
                    local cfg = get_night_schedule_config()
                    utils.show_time_picker(_("Night mode off time"),
                        cfg.night_off_h, cfg.night_off_m,
                        function(h, m)
                            if type(config.night_mode_schedule) ~= "table" then
                                config.night_mode_schedule = {}
                            end
                            config.night_mode_schedule.night_off_h = h
                            config.night_mode_schedule.night_off_m = m
                            plugin:saveConfig()
                            trigger_night_schedule_reschedule()
                            if touchmenu_instance then touchmenu_instance:updateItems() end
                        end)
                end,
            },
        },
    }

    local warmth_item = {
        icon_glyph = icons.schedule_warmth,
        text = _("Warmth"),
        enabled_func = function() return Device:hasNaturalLight() end,
        sub_item_table = {
            {
                text = _("Enable warmth schedule"),
                checked_func = function()
                    return config.features.warmth_schedule == true
                end,
                callback = function()
                    config.features.warmth_schedule = config.features.warmth_schedule ~= true
                    get_warmth_schedule_config()
                    config.warmth_schedule.use_mode_values = false
                    plugin:saveConfig()
                    trigger_warmth_schedule_reschedule()
                    if config.features.warmth_schedule then
                        disable_autowarmth()
                    end
                end,
            },
            {
                text = mode_pair_label(_("Warmth")),
                checked_func = function()
                    return get_warmth_schedule_config().use_mode_values
                end,
                callback = function()
                    local cfg = get_warmth_schedule_config()
                    config.warmth_schedule.use_mode_values = not cfg.use_mode_values
                    if config.warmth_schedule.use_mode_values then
                        config.features.warmth_schedule = false
                    end
                    plugin:saveConfig()
                    trigger_warmth_schedule_reschedule()
                    if config.warmth_schedule.use_mode_values then
                        disable_autowarmth()
                    end
                end,
            },
            {
                text_func = function()
                    local cfg = get_warmth_schedule_config()
                    return _("Day warmth time") .. ": " .. utils.fmt_time(cfg.day_h, cfg.day_m)
                end,
                enabled_func = function()
                    return config.features.warmth_schedule == true
                end,
                keep_menu_open = true,
                callback = function(touchmenu_instance)
                    local cfg = get_warmth_schedule_config()
                    utils.show_time_picker(_("Day warmth time"), cfg.day_h, cfg.day_m,
                        function(h, m)
                            if type(config.warmth_schedule) ~= "table" then
                                config.warmth_schedule = {}
                            end
                            config.warmth_schedule.day_h = h
                            config.warmth_schedule.day_m = m
                            plugin:saveConfig()
                            trigger_warmth_schedule_reschedule()
                            if touchmenu_instance then touchmenu_instance:updateItems() end
                        end)
                end,
            },
            {
                text_func = function()
                    local cfg = get_warmth_schedule_config()
                    if config.features.warmth_schedule == true then
                        return _("Day warmth") .. ": " .. cfg.day_value
                    end
                    return mode_value_label(_("Light mode"), _("Warmth"))
                        .. ": " .. cfg.day_value
                end,
                enabled_func = function()
                    local cfg = get_warmth_schedule_config()
                    return config.features.warmth_schedule == true or cfg.use_mode_values
                end,
                keep_menu_open = true,
                callback = function(touchmenu_instance)
                    local cfg = get_warmth_schedule_config()
                    local powerd = Device.powerd
                    local title = config.features.warmth_schedule == true
                        and _("Day warmth")
                        or mode_value_label(_("Light mode"), _("Warmth"))
                    utils.show_value_picker(title, cfg.day_value,
                        function(v)
                            if type(config.warmth_schedule) ~= "table" then
                                config.warmth_schedule = {}
                            end
                            config.warmth_schedule.day_value = v
                            plugin:saveConfig()
                            trigger_warmth_schedule_reschedule()
                            if touchmenu_instance then touchmenu_instance:updateItems() end
                        end, powerd.fl_warmth_min, powerd.fl_warmth_max)
                end,
            },
            {
                text_func = function()
                    local cfg = get_warmth_schedule_config()
                    return _("Night warmth time") .. ": " .. utils.fmt_time(cfg.night_h, cfg.night_m)
                end,
                enabled_func = function()
                    return config.features.warmth_schedule == true
                end,
                keep_menu_open = true,
                callback = function(touchmenu_instance)
                    local cfg = get_warmth_schedule_config()
                    utils.show_time_picker(_("Night warmth time"), cfg.night_h, cfg.night_m,
                        function(h, m)
                            if type(config.warmth_schedule) ~= "table" then
                                config.warmth_schedule = {}
                            end
                            config.warmth_schedule.night_h = h
                            config.warmth_schedule.night_m = m
                            plugin:saveConfig()
                            trigger_warmth_schedule_reschedule()
                            if touchmenu_instance then touchmenu_instance:updateItems() end
                        end)
                end,
            },
            {
                text_func = function()
                    local cfg = get_warmth_schedule_config()
                    if config.features.warmth_schedule == true then
                        return _("Night warmth") .. ": " .. cfg.night_value
                    end
                    return mode_value_label(_("Dark mode"), _("Warmth"))
                        .. ": " .. cfg.night_value
                end,
                enabled_func = function()
                    local cfg = get_warmth_schedule_config()
                    return config.features.warmth_schedule == true or cfg.use_mode_values
                end,
                keep_menu_open = true,
                callback = function(touchmenu_instance)
                    local cfg = get_warmth_schedule_config()
                    local powerd = Device.powerd
                    local title = config.features.warmth_schedule == true
                        and _("Night warmth")
                        or mode_value_label(_("Dark mode"), _("Warmth"))
                    utils.show_value_picker(title, cfg.night_value,
                        function(v)
                            if type(config.warmth_schedule) ~= "table" then
                                config.warmth_schedule = {}
                            end
                            config.warmth_schedule.night_value = v
                            plugin:saveConfig()
                            trigger_warmth_schedule_reschedule()
                            if touchmenu_instance then touchmenu_instance:updateItems() end
                        end, powerd.fl_warmth_min, powerd.fl_warmth_max)
                end,
            },
        },
    }

    return {
        icon_glyph = icons.tbr,
        text = _("Schedules"), zen_id = "schedules",
        sub_item_table = { brightness_item, night_item, warmth_item },
    }
end
