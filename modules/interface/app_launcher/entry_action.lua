-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

local UIManager = require("ui/uimanager")
local SettingsTransition = require("common/ui/settings_transition")
local _ = require("gettext")
local State = require("common/core/state")

return function(entry, touch_menu, plugin, scope)
    if entry.enabled == false then return false end
    if entry.type == "quick_setting" then
        local controls = State.quick_settings
        -- Without a menu it's a gesture or a key, which plugin buttons aren't offered for.
        local surface = touch_menu and (scope == "reader" and "reader_controls" or "launcher") or nil
        if controls and controls.activate
                and controls.activate(entry.quick_setting_id, touch_menu, surface) then return true end
    else
        local launch
        if entry.type == "action" and type(entry.action) == "table" and next(entry.action) then
            launch = function() require("dispatcher"):execute(entry.action) end
        elseif entry.type == "plugin" and entry.plugin then
            launch = require("modules/interface/app_launcher/plugin_scan").resolve(entry.plugin.key, entry.plugin.method)
        elseif entry.type == "koreader_menu" and entry.koreader_menu then
            launch = require("modules/interface/app_launcher/native_menu").resolve(entry.koreader_menu.id, scope or "active")
        elseif entry.type == "folder_shortcut" or entry.type == "tag" then
            launch = function() require("common/ui/nav_button_model").execute(entry, plugin) end
        end
        if launch then
            if touch_menu then touch_menu:closeMenu() end
            SettingsTransition.close()
            UIManager:nextTick(function()
                local ok = pcall(launch)
                if not ok then
                    UIManager:show(require("ui/widget/infomessage"):new{ text = _("This action is not available.") })
                end
            end)
            return true
        end
    end
    UIManager:show(require("ui/widget/infomessage"):new{ text = _("This action is not available.") })
    return false
end
