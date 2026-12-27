-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Menu tab, navbar and custom control commands.
local H = require("zen_test_commands/helpers")
local Event = require("ui/event")
local UIManager = require("ui/uimanager")
local state_field = require("zen_state")
local collect_texts, find_descendant, get_zen_plugin = H.collect_texts, H.find_descendant, H.get_zen_plugin
local is_keyboard_focused, navbar_state, tap_navbar_tab = H.is_keyboard_focused, H.navbar_state, H.tap_navbar_tab
local unknown = H.unknown

return {
    menu_tab_layout = function(params)
        local FileManager = require("apps/filemanager/filemanager")
        local ReaderUI = package.loaded["apps/reader/readerui"]
        local reader = ReaderUI and ReaderUI.instance
        local menu = reader and reader.menu or FileManager.instance and FileManager.instance.menu
        if not menu then return { ok = false, error = "menu unavailable" } end
        if menu.tab_item_table == nil and type(menu.setUpdateItemTable) == "function" then
            menu:setUpdateItemTable()
        end
        if not menu.menu_container and type(menu.onShowMenu) == "function" then menu:onShowMenu() end

        local touch_menu = menu.menu_container and menu.menu_container[1]
        local bar = touch_menu and touch_menu.bar
        local group = bar and bar.bar_icon_group
        local tabs = {}
        local tab_icons = {}
        local group_positions = {}
        local tab_segments = {}
        local group_offset = 0
        for group_index, widget in ipairs(group or {}) do
            for tab_index, icon in ipairs(bar.icon_widgets or {}) do
                if widget == icon then
                    group_positions[tab_index] = group_index
                    tab_segments[tab_index] = {
                        s = group_offset,
                        e = group_offset + widget:getSize().w,
                    }
                    break
                end
            end
            group_offset = group_offset + widget:getSize().w
        end
        for tab_index, tab in ipairs(menu.tab_item_table or {}) do
            tabs[tab_index] = tab.id
            tab_icons[tab.id] = tab.icon
        end
        local feedback_repaints = 0
        if type(params.tab_id) == "string" then
            for tab_index, tab_id in ipairs(tabs) do
                if tab_id == params.tab_id then
                    if params.tap == true then
                        local orig_force_repaint = UIManager.forceRePaint
                        UIManager.forceRePaint = function(manager)
                            feedback_repaints = feedback_repaints + 1
                            return orig_force_repaint(manager)
                        end
                        local ok, err = pcall(bar.icon_widgets[tab_index].onTapIconButton,
                            bar.icon_widgets[tab_index])
                        UIManager.forceRePaint = orig_force_repaint
                        if not ok then error(err) end
                    else
                        bar.icon_widgets[tab_index].callback()
                    end
                    break
                end
            end
        end

        if type(params.button_id) == "string" and touch_menu then
            for _i, button in ipairs(touch_menu._zen_panel_refs and touch_menu._zen_panel_refs.buttons or {}) do
                if button.id == params.button_id then
                    button.callback(touch_menu)
                    break
                end
            end
        end

        local active_tab = touch_menu and tabs[touch_menu.cur_tab]
        local tab_bar_visible = false
        for _i, widget in ipairs(touch_menu and touch_menu.item_group or {}) do
            tab_bar_visible = tab_bar_visible or widget == bar
        end
        local visible_texts = {}
        if touch_menu then collect_texts(touch_menu, visible_texts, {}, 0) end
        local button_ids = {}
        local button_icons = {}
        local button_active = {}
        local quick_settings = state_field("quick_settings")
        local refs = touch_menu and touch_menu._zen_panel_refs
        for _i, button in ipairs(refs and refs.buttons or {}) do
            if button.id then
                button_ids[#button_ids + 1] = button.id
                button_active[button.id] = quick_settings and quick_settings.isActive(button.id, "controls") == true
                local icon = find_descendant(button.widget, function(widget)
                    return type(widget.file) == "string"
                end)
                button_icons[button.id] = icon and icon.file
            end
        end
        local empty_segment = bar and bar.bar_sep and bar.bar_sep.empty_segments
            and bar.bar_sep.empty_segments[1]
        local solid_separator_positions = {}
        local icon_seps = bar and bar.icon_seps or {}
        local plugin = get_zen_plugin()
        local custom_icons = plugin and plugin.config and plugin.config.custom_icons or {}
        for group_index, widget in ipairs(group or {}) do
            for _i, sep in ipairs(icon_seps) do
                if widget == sep and sep.style == "solid" then
                    table.insert(solid_separator_positions, group_index)
                    break
                end
            end
        end
        return {
            ok = touch_menu ~= nil,
            tabs = tabs,
            tab_icons = tab_icons,
            group_positions = group_positions,
            tab_segments = tab_segments,
            active_tab = active_tab,
            panel_id = touch_menu and touch_menu.item_table and touch_menu.item_table.id,
            tab_bar_visible = tab_bar_visible,
            frame_width = touch_menu and touch_menu.menu_frame:getSize().w,
            screen_width = require("device").screen:getWidth(),
            feedback_repaints = feedback_repaints,
            visible_texts = visible_texts,
            button_ids = button_ids,
            button_icons = button_icons,
            button_active = button_active,
            invert_custom_icons = custom_icons.invert_with_dark_mode ~= false,
            unified_slider = refs and refs.fl_progress ~= nil
                and refs.fl_progress == refs.nl_progress or false,
            empty_segment = empty_segment,
            solid_separator_positions = solid_separator_positions,
        }
    end,
    custom_action_state = function(params)
        local settings_page = state_field("settings_page")
        local plugin = settings_page and settings_page.plugin
        if not plugin then
            local loader = require("pluginloader")
            local ok_plugin, loaded = pcall(loader.getPluginInstance, loader, "zenos")
            if ok_plugin then plugin = loaded end
        end
        local config = plugin and plugin.config or {}
        local buttons = config.quick_settings and config.quick_settings.custom_buttons or {}
        local actions = {}
        for _i, button in ipairs(buttons) do
            actions[#actions + 1] = {
                id = button.id,
                label = button.label,
                history = type(button.action) == "table" and button.action.history ~= nil,
                filebrowser = type(button.action) == "table"
                    and button.action.filemanager ~= nil,
            }
        end
        return { ok = true, actions = actions }
    end,
    native_menu_state = function(params)
        if type(params.id) ~= "string" then return unknown() end
        local scope = type(params.scope) == "string" and params.scope or "active"
        local NativeMenu = require("modules/interface/app_launcher/native_menu")
        local items = NativeMenu.scan(scope)
        local controls = state_field("quick_settings")
        local ids = {}
        for _i, item in ipairs(items) do ids[#ids + 1] = item.id end
        return {
            ok = true,
            exists = NativeMenu.exists(params.id, scope),
            ids = ids,
            control_present = controls and controls.has
                and controls.has(params.control_id or "") == true,
            control_disabled = controls and controls.isDisabled
                and controls.isDisabled(params.control_id or "") == true,
        }
    end,
    activate_custom_control = function(params)
        if type(params.id) ~= "string" then return unknown() end
        local controls = state_field("quick_settings")
        if not (controls and type(controls.activate) == "function") then
            return { ok = false, error = "controls unavailable" }
        end
        local host = {
            item_table = { panel = true },
            closeMenu = function() end,
            updateItems = function() end,
        }
        return { ok = controls.activate(params.id, host) == true }
    end,
    navbar_state = function(params)
        return { ok = true, navbar = navbar_state() }
    end,
    navbar_key = function(params)
        if type(params.key) ~= "string" then return unknown() end
        local stack = UIManager._window_stack
        local top = stack and stack[#stack]
        local target = top and top.widget
        local FileManager = require("apps/filemanager/filemanager")
        local chooser = FileManager.instance and FileManager.instance.file_chooser
        if not (target and target._zen_navbar_key_patched) then target = chooser end
        if not target then return { ok = false, error = "navbar owner unavailable" } end
        local Key = require("device/key")
        local count = math.max(1, math.min(math.floor(tonumber(params.count) or 1), 64))
        local handled = false
        for _i = 1, count do
            if target:handleEvent(Event:new("KeyPress", Key:new(params.key, {}))) then
                handled = true
            end
        end
        local fm_menu = FileManager.instance and FileManager.instance.menu
        local menu_open = fm_menu and fm_menu.menu_container ~= nil
        if menu_open and params.close_menu == true
                and type(fm_menu.onCloseFileManagerMenu) == "function" then
            fm_menu:onCloseFileManagerMenu()
        end
        local selected = target.selected
        local row = selected and target.layout and target.layout[selected.y]
        local focused_widget = row and row[selected.x]
        return {
            ok = handled,
            target = target == chooser and "file_chooser" or "standalone",
            menu_open = menu_open,
            home_focus_key = target._zen_home_focus_key,
            focus_x = selected and selected.x or nil,
            focus_y = selected and selected.y or nil,
            content_focused = is_keyboard_focused(focused_widget, {}, 0),
        }
    end,
    activate_navbar_tab = function(params)
        if type(params.id) ~= "string" then return unknown() end
        local allowed = {
            books = true, folder = true, home = true, authors = true, series = true,
            tags = true, to_be_read = true, stats = true,
        }
        local open_tab = state_field("navbar_open_tab")
        if not allowed[params.id] and params.id:sub(1, 3) ~= "ct_" then
            return { ok = false, error = "navbar tab is not allowed" }
        end
        if type(open_tab) ~= "function" then
            return { ok = false, error = "navbar callback unavailable" }
        end
        return { ok = open_tab(params.id) == true }
    end,
    tap_navbar_tab = function(params)
        if type(params.id) ~= "string" then return unknown() end
        local ok, err = tap_navbar_tab(
            params.id,
            tonumber(params.y_ratio),
            params.ges == "hold" and "hold" or nil
        )
        return { ok = ok == true, error = err }
    end,
}
