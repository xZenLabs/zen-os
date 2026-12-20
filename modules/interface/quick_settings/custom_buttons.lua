-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Built-in icon and label overrides, and the user's custom buttons, merged into the button table.
return function(ctx)
    local UIManager = require("ui/uimanager")
    local Event = require("ui/event")
    local SettingsTransition = require("common/ui/settings_transition")
    local LibraryNavigation = require("common/reader/library_navigation")
    local _ = require("gettext")
    local Dispatcher = require("dispatcher")
    local DispatchAction = require("common/core/dispatch")
    local ButtonModel = require("common/ui/nav_button_model")
    local NativeMenu = require("modules/interface/app_launcher/native_menu")
    local PluginScan = require("modules/interface/app_launcher/plugin_scan")
    local ActionFilter = require("modules/interface/app_launcher/action_filter")
    local zen_plugin, config, config_default, button_defs = ctx.plugin, ctx.config, ctx.config_default, ctx.button_defs
    local resolveConfiguredIcon, showUnavailable = ctx.resolveConfiguredIcon, ctx.showUnavailable

    -- Built-in icons, overridable per control by config[id .. "_icon"].
    local default_icons, builtin_ids, icon_keys = {}, {}, {}
    for id, def in pairs(button_defs) do
        default_icons[id] = def.icon or config_default[id .. "_icon"]
        builtin_ids[#builtin_ids + 1] = id
    end
    table.sort(builtin_ids)
    for i, id in ipairs(builtin_ids) do icon_keys[i] = id .. "_icon" end

    -- Rebuilds only when inputs change (icons, Dispatcher labels and filters are costly).
    local function append_signature(value, out)
        if type(value) ~= "table" then
            out[#out + 1] = type(value) .. ":" .. tostring(value)
            return
        end
        local keys = {}
        for key in pairs(value) do keys[#keys + 1] = key end
        table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
        out[#out + 1] = "{"
        for _i, key in ipairs(keys) do
            out[#out + 1] = tostring(key) .. "="
            append_signature(value[key], out)
        end
        out[#out + 1] = "}"
    end

    local custom_defs_signature
    local function install_custom_button_defs()
        local parts = { LibraryNavigation.defaultTabIcon() }
        for _i, key in ipairs({ "gyro_label", "zen_settings_label", "launcher_label",
                "rotate_action", "rotate_direction" }) do
            append_signature(config[key], parts)
        end
        for _i, key in ipairs(icon_keys) do
            append_signature(config[key], parts)
        end
        append_signature(config.custom_buttons, parts)
        local signature = table.concat(parts, "\0")
        if signature == custom_defs_signature then return end
        custom_defs_signature = signature

        default_icons.rotate = ctx.rotateIcon()
        default_icons.library_home = resolveConfiguredIcon(
            LibraryNavigation.defaultTabIcon(), "library")
        for i, id in ipairs(builtin_ids) do
            local icon = config[icon_keys[i]]
            button_defs[id].icon = type(icon) == "string" and icon ~= ""
                and resolveConfiguredIcon(icon) or default_icons[id]
        end
        for id, default_label in pairs({
            gyro = _("Autorotate"), zen_settings = _("Settings"), launcher = _("Launcher"),
        }) do
            local label = config[id .. "_label"]
            button_defs[id].label = type(label) == "string" and label ~= "" and label or default_label
        end
        if type(config.custom_buttons) ~= "table" then return end
        for _i, cb in ipairs(config.custom_buttons) do
            if cb.type == "koreader_menu" and type(cb.koreader_menu) == "table" then
                local target = cb.koreader_menu
                button_defs[cb.id] = {
                    icon = cb.icon or "lightning",
                    label = (cb.label and cb.label ~= "") and cb.label
                        or target.title
                        or _("KOReader menu"),
                    disabled_func = function()
                        return not NativeMenu.exists(target.id, "active")
                    end,
                    callback = function(tm)
                        local launch = NativeMenu.resolve(target.id, "active")
                        if not launch then
                            showUnavailable()
                            return
                        end
                        tm:closeMenu()
                        SettingsTransition.close()
                        UIManager:nextTick(function()
                            pcall(launch)
                        end)
                    end,
                }
            elseif cb.type == "plugin" and type(cb.plugin) == "table" then
                local plugin = cb.plugin
                button_defs[cb.id] = {
                    icon = cb.icon or "lightning",
                    label = (cb.label and cb.label ~= "") and cb.label
                        or cb.plugin_title
                        or _("Plugin"),
                    visible_func = function()
                        return PluginScan.exists(plugin.key, plugin.method)
                    end,
                    callback = function(tm)
                        local launch = PluginScan.resolve(plugin.key, plugin.method)
                        if not launch then
                            showUnavailable()
                            return
                        end
                        tm:closeMenu()
                        SettingsTransition.close()
                        UIManager:nextTick(function()
                            pcall(launch)
                        end)
                    end,
                    hold_callback = function(tm) return PluginScan.hold(plugin, tm) end,
                }
            elseif cb.type == "folder" or cb.type == "tag" then
                button_defs[cb.id] = {
                    icon = cb.icon or "lightning",
                    label = (cb.label and cb.label ~= "") and cb.label
                        or ButtonModel.label(nil, cb),
                    callback = function(tm)
                        tm:closeMenu()
                        SettingsTransition.close()
                        UIManager:nextTick(function()
                            ButtonModel.execute(cb, zen_plugin)
                        end)
                    end,
                }
            else
                local cb_action = cb.action
                button_defs[cb.id] = {
                    icon = cb.icon or "lightning",
                    label = (cb.label and cb.label ~= "") and cb.label
                        or (cb_action and next(cb_action) and Dispatcher:menuTextFunc(cb_action))
                        or _("Custom"),
                    active_func = function()
                        return DispatchAction.isActionActive(cb_action, zen_plugin)
                    end,
                    callback = function(tm)
                        tm:closeMenu()
                        SettingsTransition.close()
                        -- The reader's touch menu sits above ConfigDialog, and Dispatcher's "none" events reach
                        -- only the topmost window: close the dialog first, or ReaderUI never gets the event.
                        UIManager:broadcastEvent(Event:new("CloseConfigMenu"))
                        UIManager:nextTick(function()
                            if type(cb_action) == "table" and next(cb_action) then
                                Dispatcher:execute(cb_action)
                            end
                        end)
                    end,
                }
            end
            button_defs[cb.id].reader_action = ActionFilter.is_reader_entry(Dispatcher, cb)
        end
    end

    ctx.default_icons, ctx.install_custom_button_defs = default_icons, install_custom_button_defs
    ctx.reset_custom_button_defs = function() custom_defs_signature = nil end
end
