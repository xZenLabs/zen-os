-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- ZenOS and native settings page commands.
local H = require("zen_test_commands/helpers")
local Event = require("ui/event")
local UIManager = require("ui/uimanager")
local state_field = require("zen_state")
local dimen_bounds, find_descendant = H.dimen_bounds, H.find_descendant
local find_settings_row_style, focus_position = H.find_settings_row_style, H.focus_position
local get_zen_plugin, has_focus_feedback = H.get_zen_plugin, H.has_focus_feedback
local is_arrange_widget, settings_row_alignment = H.is_arrange_widget, H.settings_row_alignment
local settings_row_standard, widget_height, widget_y = H.settings_row_standard, H.widget_height, H.widget_y
local unknown = H.unknown

local function select_row(params)
    local page = state_field("settings_page")
    if not page then return { ok = false, error = "settings page unavailable" } end
    for index, item in ipairs(page.item_table or {}) do
        local label = item._zen_display_text or item.text or ""
        -- By id where the row has one; a label only for rows KOReader owns, which carry none.
        if (params.id ~= nil and item.zen_id == params.id) or label == params.label or index == params.index then
            local pos
            if params.control then
                local bounds = item._zen_settings_control_bounds
                if not bounds then return { ok = false, error = "settings control unavailable" } end
                pos = { x = (bounds.left + bounds.right) / 2 }
            end
            local ok_select, err = pcall(page.onMenuSelect, page, item, pos)
            return { ok = ok_select, error = ok_select and nil or tostring(err) }
        end
    end
    return { ok = false, error = "settings item unavailable" }
end

return {
    pin_event = function(params)
        local plugin = get_zen_plugin()
        local Device = require("device")
        if params.event == "sleep" then
            G_reader_settings:saveSetting("screensaver_type", "document_cover")
            G_reader_settings:saveSetting("screensaver_document_cover", params.image)
            G_reader_settings:saveSetting("screensaver_delay", params.delay)
            Device:simulateSuspend()
        elseif params.event == "wake" then Device:simulateResume()
        elseif params.event == "resume" then UIManager:broadcastEvent(Event:new("Resume"))
        elseif params.event == "suspend" then UIManager:broadcastEvent(Event:new("Suspend"))
        elseif params.event == "lockdown" then plugin:onToggleLockdownMode()
        elseif params.event == "hotkey" then
            -- Through KOReader's input handling, as a keyboard sends it.
            local Key = require("device/key")
            UIManager:handleInputEvent(Event:new("KeyPress", Key:new("L", { Ctrl = true, Alt = true, Shift = false })))
        elseif params.event == "config" then
            for key, value in pairs(params.pin or {}) do plugin.config.pin[key] = value end
            if params.twelve ~= nil then G_reader_settings:saveSetting("twelve_hour_clock", params.twelve) end
        end
        local cfg = plugin.config
        local Lock = require("modules/system/lockdown_mode/pin_lock")
        return { ok = true, lockdown = cfg.features.lockdown_mode, wake = Lock.isEnabled(cfg.pin), guard = cfg.pin.lockdown,
            next = Lock.asksNext(cfg.pin), locked = Lock.isLocked(),
            pin_image = { custom = cfg.pin.custom_image, path = cfg.pin.image },
            screensaver = Device.screen_saver_mode == true }
    end,
    pin_keys = function(params)
        local Key = require("device/key")
        if params.no_touch then require("device").isTouchDevice = function() return false end end
        for _i, name in ipairs(params.keys or {}) do
            UIManager:sendEvent(Event:new("KeyPress", Key:new(name, {})))
            UIManager:sendEvent(Event:new("KeyRelease", Key:new(name, {})))
        end
        return { ok = true }
    end,
    open_settings_page = function(params)
        -- direct: as the Zen Settings control does, when a Controls button replaces the tab
        if params.direct then
            require("modules/settings/page").show(get_zen_plugin())
            return { ok = true }
        end
        local FileManager = require("apps/filemanager/filemanager")
        local ReaderUI = require("apps/reader/readerui")
        local ui = ReaderUI.instance or FileManager.instance
        local menu = ui and ui.menu
        if not menu then return { ok = false, error = "active menu unavailable" } end
        local item = menu._zen_tab_item
        if not item and type(menu.setUpdateItemTable) == "function" then
            menu:setUpdateItemTable()
            item = menu._zen_tab_item
        end
        if not (item and type(item.callback) == "function") then
            return { ok = false, error = "Zen settings tab unavailable" }
        end
        if not menu.menu_container and type(menu.onShowMenu) == "function" then
            menu:onShowMenu()
        end
        local touch_menu = menu.menu_container and menu.menu_container[1]
        local tab_index
        for i, tab in ipairs(menu.tab_item_table or {}) do
            if tab == item then
                tab_index = i
                break
            end
        end
        if touch_menu and tab_index and type(touch_menu.switchMenuTab) == "function" then
            touch_menu:switchMenuTab(tab_index)
        else
            item.callback()
        end
        return { ok = true }
    end,
    native_settings_state = function(params)
        local reader = require("apps/reader/readerui").instance
        if not reader then return { ok = false, error = "reader unavailable" } end
        local config = reader.config
        local values, defaults = {}, {}
        for _i, key in ipairs(params.keys or {}) do
            values[key] = config.configurable[key]
            defaults[key] = G_reader_settings:readSetting(config.options.prefix .. "_" .. key)
        end
        local font = reader.rolling and require("common/reader/font").getInfo(reader)
        return { ok = true, prefix = config.options.prefix, values = values, defaults = defaults,
            font = font, margins = reader.rolling and reader.document:getPageMargins() }
    end,
    mosaic_layout_dialog = function(params)
        local Geom = require("ui/geometry")
        local dialog = UIManager:getTopmostVisibleWidget()
        if not (dialog and dialog._sliders and dialog._preview) then
            return { ok = false, error = "mosaic layout dialog unavailable" }
        end
        local slider = dialog._sliders[params.field]
        if slider and type(params.value) == "number" then
            local old_x = slider.dimen.x + slider:_valueToX(slider:getValue())
            local new_x = slider.dimen.x + slider:_valueToX(params.value)
            for _i, step in ipairs({ { "pan", old_x }, { "pan", new_x }, { "pan_release", new_x } }) do
                dialog:handleEvent(Event:new("Gesture", {
                    ges = step[1], direction = "east",
                    pos = Geom:new{ x = step[2], y = slider.dimen.y + slider.dimen.h / 2, w = 0, h = 0 },
                    relative = { x = step[2] - old_x, y = 0 },
                }))
            end
        end
        if type(params.button) == "string" then
            local button = dialog:getButtonById(params.button)
            if not button then return { ok = false, error = "mosaic button unavailable" } end
            button.callback()
        end
        return { ok = true,
            columns = dialog._sliders.columns:getValue(), rows = dialog._sliders.rows:getValue(),
            preview_columns = dialog._preview.columns, preview_rows = dialog._preview.rows,
            preview_width = dialog._preview.dimen.w, preview_height = dialog._preview.dimen.h,
        }
    end,
    settings_page_state = function(params)
        local page = state_field("settings_page")
        if not page then return { ok = false, error = "settings page unavailable" } end
        local first_row = page.item_group and page.item_group[1]
        local focus_frame = first_row and first_row.item_frame
        local left_zone = page._zones and page._zones.zen_pn_left_tap
        local right_zone = page._zones and page._zones.zen_pn_right_tap
        local left_range = left_zone and left_zone.gs_range and left_zone.gs_range.range
        local right_range = right_zone and right_zone.gs_range and right_zone.gs_range.range
        local labels, ids = {}, {} -- ids[i] is false for a row without one
        local items = {}
        for _i, item in ipairs(page.item_table or {}) do
            local label = item._zen_display_text or item.text or ""
            local icon, row_bounds
            for _j, row in ipairs(page.item_group or {}) do
                if row.entry == item then
                    row_bounds = dimen_bounds(row._underline_container and row._underline_container.dimen)
                    icon = find_descendant(row, function(widget)
                        return widget.dimen and type(widget.file) == "string"
                            and not widget.file:find("chevron", 1, true)
                    end)
                    break
                end
            end
            local checked
            if type(item.checked_func) == "function" then
                local ok_checked, value = pcall(item.checked_func)
                if ok_checked then checked = value == true end
            end
            labels[#labels + 1] = label
            ids[#ids + 1] = item.zen_id or false
            items[#items + 1] = {
                id = item.zen_id,
                label = label,
                sub_title = item.sub_title,
                breadcrumb = item._zen_settings_breadcrumb,
                submenu = item._zen_has_submenu == true,
                radio = item.radio == true,
                checked = checked,
                enabled = item.enabled ~= false and (not item.enabled_func or item.enabled_func() == true),
                icon_glyph = item.icon_glyph,
                icon_name = item.icon_name,
                icon_file = icon and icon.file,
                icon_bounds = dimen_bounds(icon and icon.dimen),
                row_bounds = row_bounds,
            }
        end
        local path = {}
        for _i, step in ipairs(page._resume_path or {}) do path[#path + 1] = step.text end
        return {
            ok = true,
            settings = {
                title = page.title_bar and page.title_bar.title,
                depth = #(page.item_table_stack or {}),
                path = path,
                selected = page.itemnumber or page.prev_itemnumber, -- Menu consumes itemnumber on draw
                standalone = page._zen_standalone == true,
                back_visible = page.title_bar and page.title_bar.back_visible == true,
                status_visible = page.title_bar and page.title_bar.status_widget ~= nil,
                status_height = widget_height(page.title_bar and page.title_bar.status_widget),
                status_spacer_height = widget_height(page.title_bar and page.title_bar._vertical_group
                    and page.title_bar._vertical_group[3]),
                status_y = widget_y(page.title_bar and page.title_bar.status_widget),
                status_identity = tostring(page.title_bar and page.title_bar.status_widget),
                page = page.page,
                page_count = page.page_num,
                pager_x = left_range and left_range.x,
                pager_y = right_range and right_range.y,
                pager_width = left_range and right_range
                    and right_range.x + right_range.w - left_range.x,
                screen_width = page.width,
                title_font_size = page.title_bar and page.title_bar.title_widget
                    and page.title_bar.title_widget.face.orig_size or nil,
                title_bold = page.title_bar and page.title_bar.title_widget
                    and page.title_bar.title_widget.bold == true or false,
                search_active = page._search_active == true,
                has_search_input = page.title_bar and page.title_bar.search_input ~= nil,
                has_search_button = page.title_bar and page.title_bar.search_button ~= nil,
                has_more = page.title_bar and page.title_bar.more_button ~= nil,
                search_text = page.title_bar and page.title_bar.search_input
                    and page.title_bar.search_input:getText() or "",
                search_focused = page.title_bar and page.title_bar.search_input
                    and page.title_bar.search_input.focused == true or false,
                search_keyboard_visible = page.title_bar and page.title_bar.search_input
                    and page.title_bar.search_input:isKeyboardVisible() or false,
                search_text_inset = page.title_bar and page.title_bar.search_frame
                    and page.title_bar.search_frame.dimen
                    and page.title_bar.search_input.dimen
                    and page.title_bar.search_input.dimen.x
                        + page.title_bar.search_input.padding
                        - page.title_bar.search_frame.dimen.x or 0,
                search_radius = page.title_bar and page.title_bar.search_frame
                    and page.title_bar.search_frame.radius or 0,
                shortcuts_enabled = page.is_enable_shortcut == true
                    or page.key_events and page.key_events.SelectByShortCut ~= nil,
                row_focusable = focus_frame and focus_frame.focusable == true,
                row_focus_border_size = focus_frame and focus_frame.focus_border_size,
                row_focus_inner_border = focus_frame and focus_frame.focus_inner_border == true,
                row_focus_feedback = has_focus_feedback(focus_frame),
                row_style = find_settings_row_style(page.item_group),
                row_alignment = settings_row_alignment(page.item_group),
                standard_style = settings_row_standard(),
                icon_gap = require("common/ui/icon_menu_item").getSettingsIconGap(),
                labels = labels,
                ids = ids,
                items = items,
            },
        }
    end,
    settings_page_footer_tap = function(params)
        local page = state_field("settings_page")
        if not page then return { ok = false, error = "settings page unavailable" } end
        local pager = require("common/ui/zen_pager")
        local Screen = require("device").screen
        local Geom = require("ui/geometry")
        local width = Screen:getWidth()
        local height = Screen:getHeight()
        local bar_width = math.floor(width * 0.92)
        local bar_x = math.floor((width - bar_width) / 2)
        local zone = params.zone or "right"
        local x = bar_x + math.floor(bar_width / 2)
        if zone == "left" then
            x = bar_x + math.floor(pager.CHEV_W / 2)
        elseif zone == "right" then
            x = bar_x + bar_width - math.floor(pager.CHEV_W / 2)
        end
        local footer_height = pager.getFooterHeight()
        local pager_zone = page._zones and page._zones["zen_pn_" .. zone .. "_tap"]
        local pager_range = pager_zone and pager_zone.gs_range and pager_zone.gs_range.range
        local gesture = {
            ges = "tap",
            pos = Geom:new{
                x = x,
                y = pager_range
                    and pager_range.y + math.floor(pager_range.h / 2)
                    or height - math.floor(footer_height / 2),
                w = 0,
                h = 0,
            },
        }
        local handled = page:handleEvent(Event:new("Gesture", gesture))
        return {
            ok = handled == true,
            page = page.page,
            page_count = page.page_num,
        }
    end,
    settings_page_titlebar_tap = function(params)
        local page = state_field("settings_page")
        local button = page and page.title_bar
            and page.title_bar[(params.button or "search") .. "_button"]
        if not (page and button and button.dimen) then
            return { ok = false, error = "settings titlebar button unavailable" }
        end
        local Geom = require("ui/geometry")
        local dimen = button.dimen
        local handled = page:handleEvent(Event:new("Gesture", {
            ges = "tap",
            pos = Geom:new{
                x = dimen.x + math.floor(dimen.w / 2),
                y = dimen.y + math.floor(dimen.h / 2),
                w = 0,
                h = 0,
            },
        }))
        return { ok = handled == true }
    end,
    settings_modal_enter_behavior = function(params)
        if not state_field("settings_page") then
            return { ok = false, error = "settings page unavailable" }
        end
        local InputDialog = require("ui/widget/inputdialog")
        local submitted = false
        local dialog = InputDialog:new{
            title = "Keyboard test",
            buttons = {{
                {
                    text = "Set",
                    is_enter_default = true,
                    callback = function() submitted = true end,
                },
            }},
        }
        local input = dialog._input_widget
        local keyboard_closed = false
        local unfocused = false
        input.isKeyboardVisible = function() return true end
        input.onCloseKeyboard = function() keyboard_closed = true end
        input.unfocus = function() unfocused = true end
        local ok_enter, err = pcall(input.enter_callback)
        input:onCloseWidget()
        return {
            ok = ok_enter,
            error = ok_enter and nil or tostring(err),
            dismissed = keyboard_closed and unfocused,
            submitted = submitted,
        }
    end,
    settings_page_select = select_row,
    native_settings_confirm = function(params)
        local ConfirmBox = require("ui/widget/confirmbox")
        local MultiConfirmBox = require("ui/widget/multiconfirmbox")
        for index = #UIManager._window_stack, 1, -1 do
            local widget = UIManager._window_stack[index].widget
            if getmetatable(widget) == ConfirmBox or getmetatable(widget) == MultiConfirmBox then
                if params.accept ~= false then (widget.ok_callback or widget.choice1_callback)() end
                UIManager:close(widget)
                return { ok = true }
            end
        end
        return { ok = false, error = "confirmation unavailable" }
    end,
    native_settings_input = function(params)
        local InputDialog = require("ui/widget/inputdialog")
        for index = #UIManager._window_stack, 1, -1 do
            local widget = UIManager._window_stack[index].widget
            if getmetatable(widget) == InputDialog then
                if params.text then widget:setInputText(params.text) end
                -- submit: the button Enter presses. button_id: a button's `id`. button: its text, for
                -- dialogs KOReader owns.
                if params.button or params.button_id or params.submit then
                    for _i, row in ipairs(widget.buttons or {}) do
                        for _j, button in ipairs(row) do
                            if (params.button ~= nil and button.text == params.button)
                                    or (params.button_id ~= nil and button.id == params.button_id)
                                    or (params.submit and button.is_enter_default) then
                                button.callback()
                            end
                        end
                    end
                end
                local open = false
                for _i, entry in ipairs(UIManager._window_stack) do
                    if entry.widget == widget then open = true end
                end
                return { ok = true, open = open }
            end
        end
        return { ok = false, error = "input unavailable" }
    end,
    settings_page_back = function(params)
        local page = state_field("settings_page")
        if not page then return { ok = false, error = "settings page unavailable" } end
        local ok_back, err = pcall(page.backToUpperMenu, page, true)
        return { ok = ok_back, error = ok_back and nil or tostring(err) }
    end,
    settings_page_search = function(params)
        if type(params.query) ~= "string" then return unknown() end
        local page = state_field("settings_page")
        if not page then return { ok = false, error = "settings page unavailable" } end
        local ok_search, err = pcall(page._onSearchChanged, page, params.query)
        return { ok = ok_search, error = ok_search and nil or tostring(err) }
    end,
    settings_page_type_search = function(params)
        if type(params.text) ~= "string" then return unknown() end
        local page = state_field("settings_page")
        local title_bar = page and page.title_bar
        local input = title_bar and title_bar.search_input
        if not input and title_bar and type(title_bar.openSearch) == "function" then
            title_bar:openSearch()
            input = title_bar.search_input
        end
        if not input then return { ok = false, error = "settings search unavailable" } end
        local ok_type, err = pcall(function()
            local dimen = title_bar.search_frame and title_bar.search_frame.dimen
            if title_bar.onTapSearch and dimen then
                title_bar:onTapSearch(nil, {
                    pos = {
                        x = dimen.x + math.floor(dimen.w / 2),
                        y = dimen.y + math.floor(dimen.h / 2),
                    },
                })
            else
                input:focus()
            end
            for character in params.text:gmatch(".") do
                UIManager:sendEvent(Event:new("TextInput", character))
            end
        end)
        return { ok = ok_type, error = ok_type and nil or tostring(err) }
    end,
    settings_page_submit_search = function(params)
        local page = state_field("settings_page")
        local input = page and page.title_bar and page.title_bar.search_input
        if not input then return { ok = false, error = "settings search unavailable" } end
        local ok_submit, err = pcall(input.onTextInput, input, "\n")
        return { ok = ok_submit, error = ok_submit and nil or tostring(err) }
    end,
    settings_page_non_touch_search = function(params)
        local page = state_field("settings_page")
        local title_bar = page and page.title_bar
        local search_button = title_bar and title_bar.search_button
        local button_x, button_y = focus_position(page, search_button)
        local initial_close_x, initial_close_y = focus_position(page, title_bar and title_bar.close_button)
        if not (title_bar and button_x and button_y and initial_close_x and initial_close_y) then
            return { ok = false, error = "settings search button unavailable" }
        end
        page.selected = { x = button_x, y = button_y }
        local search_button_focused = page.selected.x == button_x and page.selected.y == button_y
        page:onZenSettingsFocusRight()
        local close_focused_from_search = page.selected.x == initial_close_x
            and page.selected.y == initial_close_y
        page:onZenSettingsFocusLeft()
        local search_focused_from_close = page.selected.x == button_x and page.selected.y == button_y
        title_bar:openSearch()
        local input = title_bar.search_input
        local input_x, input_y = focus_position(page, input)
        local close_x, close_y = focus_position(page, title_bar.close_button)
        if not (input and input_x and input_y and close_x and close_y) then
            return { ok = false, error = "settings search input unavailable" }
        end
        local search_input_focused = input_x == page.selected.x and input_y == page.selected.y
        input.focused = true
        input.charpos = #(input.charlist or {}) + 1
        local exited = input:onKeyPress({ Right = true })
        local close_focused = page.selected.x == close_x and page.selected.y == close_y
        title_bar:setQuery("term")
        page:_onSearchChanged("term")
        title_bar.close_button.callback()
        local collapsed_search_x, collapsed_search_y = focus_position(page, title_bar.search_button)
        return {
            ok = true,
            search_button_focused = search_button_focused,
            close_focused_from_search = close_focused_from_search,
            search_focused_from_close = search_focused_from_close,
            search_input_focused = search_input_focused,
            exited = exited == true,
            close_focused = close_focused,
            search_input_focused_after_exit = input.focused == true,
            search_closed = title_bar.search_input == nil and title_bar.query == ""
                and page._search_active == false,
            search_button_focused_after_close = page.selected.x == collapsed_search_x
                and page.selected.y == collapsed_search_y,
        }
    end,
    -- Real key input: each key goes through UIManager to the top window, as on a keyboard Kindle.
    settings_page_keys = function(params)
        local Key = require("device/key")
        for _i, name in ipairs(params.keys or {}) do
            UIManager:sendEvent(Event:new("KeyPress", Key:new(name, {})))
            UIManager:sendEvent(Event:new("KeyRelease", Key:new(name, {})))
        end
        -- Typed text arrives as TextInput, as from SDL's keyboard.
        for character in (params.text or ""):gmatch(".") do
            UIManager:sendEvent(Event:new("TextInput", character))
        end
        local page = state_field("settings_page")
        if not page then return { ok = false, error = "settings page unavailable" } end
        local focused = page.getFocusItem and page:getFocusItem()
        local entry = focused and focused.entry
        local title_bar = page.title_bar
        local control
        for _i, name in ipairs({ "back_button", "search_button", "close_button", "search_input" }) do
            if title_bar and focused and title_bar[name] == focused then control = name end
        end
        return {
            ok = true,
            focused_id = entry and entry.zen_id,
            focused = entry and (entry._zen_display_text or entry.text) or nil,
            control = control,
            title = title_bar and title_bar.title,
            depth = #(page.item_table_stack or {}),
            page = page.page,
            page_count = page.page_num,
            rows = #(page.item_group or {}),
        }
    end,
    close_settings_page = function(params)
        local page = state_field("settings_page")
        if not page then return { ok = false, error = "settings page unavailable" } end
        page:closeMenu()
        return { ok = true }
    end,
    -- What a row opened over the Zen Settings page (a stacked settings page counts); close = true closes it.
    settings_page_overlays = function(params)
        local base = state_field("settings_page")
        while base and base._zen_parent_page do base = base._zen_parent_page end
        if not base then return { ok = false, error = "settings page unavailable" } end
        local stack, above = UIManager._window_stack, {}
        for index = #stack, 1, -1 do
            local widget = stack[index].widget
            if widget == base then break end
            if not widget.toast then
                local title = widget.title_bar and widget.title_bar.title or widget.title
                above[#above + 1] = { widget = widget, title = type(title) == "string" and title or nil,
                    name = widget.name, arrange = is_arrange_widget(widget) }
            end
        end
        local function shown(widget)
            for _i, window in ipairs(stack) do
                if window.widget == widget then return true end
            end
            return false
        end
        if params.close then
            UIManager:broadcastEvent(Event:new("CloseZenSettingsSubpages"))
            for _i, entry in ipairs(above) do
                local widget = entry.widget
                if shown(widget) then -- else it closed with the one above it
                    if entry.arrange then widget:_zen_arrange_close_all()
                    elseif widget.closeMenu and widget._zen_parent_page then widget:closeMenu()
                    else UIManager:close(widget) end
                end
            end
        end
        local open = shown(base)
        for _i, entry in ipairs(above) do entry.widget = nil end
        return { ok = true, overlays = above, settings_open = open and not base._closed,
            on_top = state_field("settings_page") == base }
    end,
    -- The emulator has no colour panel: a Kindle one writing to a scratch file, so Vivid colors shows.
    fake_vivid_backend = function(params)
        if type(params.param) ~= "string" then return unknown() end
        local ColorStyle = require("common/device/color_style")
        local get_backend = H.find_upvalue(ColorStyle.isSupported, "get_backend")
        for index = 1, 16 do
            local name = debug.getupvalue(get_backend, index)
            if name == "backend" then
                debug.setupvalue(get_backend, index, { param = params.param, vivid = "vivid" })
            elseif name == "group" then
                debug.setupvalue(get_backend, index, "kindle")
            end
        end
        return { ok = ColorStyle.isSupported() }
    end,
    zen_settings_stack_state = function(params)
        local arrange_count = 0
        for index = #UIManager._window_stack, 1, -1 do
            local widget = UIManager._window_stack[index].widget
            if is_arrange_widget(widget) then
                arrange_count = arrange_count + 1
            end
        end
        return {
            ok = true,
            settings_open = state_field("settings_page") ~= nil,
            arrange_count = arrange_count,
        }
    end,
    open_home_pages = function(params)
        local ok_call, opened = pcall(function()
            return require("modules/settings/sections/home_settings").showPages(get_zen_plugin())
        end)
        return { ok = ok_call and opened == true, error = ok_call and nil or tostring(opened) }
    end,
    open_widget_settings = function(params)
        if type(params.id) ~= "string" then return unknown() end
        local module_name = params.page == "stats"
            and "modules/settings/sections/stats_settings"
            or "modules/settings/sections/home_settings"
        local ok_call, opened = pcall(function()
            return require(module_name).openWidgetSettings(
                params.id, params.page ~= "stats" and get_zen_plugin() or nil)
        end)
        return {
            ok = ok_call and opened == true,
            opened = ok_call and opened == true,
            error = ok_call and nil or tostring(opened),
        }
    end,
}
