-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Shared by the command areas; loading it pins the clock and wraps UIManager.setDirty.
local Event = require("ui/event")
local UIManager = require("ui/uimanager")
local zen_state = require("zen_state")

-- Where each text was last painted, so tests can check that widgets keep apart.
local painted_text_rects = {}
-- The same for a TextWidget with a `zen_id`, which keeps no dimen of its own.
local painted_id_rects = setmetatable({}, { __mode = "k" })
-- pcall: unit specs load the driver without a screen to build TextWidget on.
local has_text_widget, TextWidget = pcall(require, "ui/widget/textwidget")
if has_text_widget then
    local orig_paint = TextWidget.paintTo
    TextWidget.paintTo = function(self, bb, x, y)
        orig_paint(self, bb, x, y)
        if type(self.text) == "string" and self.text ~= "" then
            local size = self:getSize()
            painted_text_rects[self.text] = { x = x, y = y, w = size.w, h = size.h }
            if self.zen_id then painted_id_rects[self] = painted_text_rects[self.text] end
        end
    end
end

local showcase_originals
local showcase_timestamp
local showcase_quote
local showcase_picker
local showcase_picker_wrapped
local showcase_reset_seen
local metadata_showcase_editor
local switcher_showcase_restore
local controls_showcase_restore

local function get_zen_plugin()
    local PluginLoader = require("pluginloader")
    return PluginLoader:getPluginInstance("zenos")
        or PluginLoader:getPluginInstance("zen_ui")
end

local SHOWCASE_NAVBARS = {
    default = {
        tab_order = { "home" },
        show_icons = true,
        show_labels = false,
    },
    library_home_icons = {
        tab_order = { "books", "home" },
        show_icons = true,
        show_labels = false,
    },
    icon_pack_tabs = {
        tab_order = { "books", "authors", "tags", "history", "favorites", "series", "home" },
        show_icons = true,
        show_labels = false,
    },
    regular = {
        tab_order = { "books", "authors", "series", "stats", "to_be_read", "home" },
        show_icons = true,
        show_labels = true,
    },
    zen_home_icons = {
        tab_order = { "books", "authors", "series", "stats", "to_be_read", "home" },
        show_icons = true,
        show_labels = false,
    },
    navbar_settings = {
        tab_order = {
            "books", "home", "to_be_read", "authors", "tags", "ct_showcase_folder",
        },
        show_icons = true,
        show_labels = false,
    },
    library_home_text = {
        tab_order = { "books", "home" },
        show_icons = false,
        show_labels = true,
    },
    icons_only = {
        tab_order = { "books", "authors", "series", "stats", "to_be_read", "home" },
        show_icons = true,
        show_labels = false,
    },
    text_only = {
        tab_order = { "books", "authors", "series", "stats", "to_be_read", "home" },
        show_icons = false,
        show_labels = true,
    },
    few_items = {
        tab_order = { "books", "stats", "home" },
        show_icons = true,
        show_labels = true,
    },
}

for _i, style in ipairs({
    { "underline_above", false }, { "underline_below", true }, { "filled", true }, { "outlined", false },
}) do
    SHOWCASE_NAVBARS["navbar_" .. style[1]] = {
        tab_order = SHOWCASE_NAVBARS.icon_pack_tabs.tab_order,
        show_icons = true,
        show_labels = style[2],
        active_tab_use_accent = true,
        active_tab_underline = style[1] == "underline_above" or style[1] == "underline_below",
        underline_above = style[1] == "underline_above",
        active_tab_filled = style[1] == "filled",
        active_tab_outlined = style[1] == "outlined",
        filled_background_opacity = 100,
    }
end

-- Accent styles on the default icons: { icons, labels, style }.
for name, spec in pairs({
    accent_filled = { true, true, "filled" }, accent_underline = { true, false, "underline" },
    accent_text = { false, true, "filled" },
}) do
    SHOWCASE_NAVBARS[name] = {
        tab_order = SHOWCASE_NAVBARS.regular.tab_order,
        show_icons = spec[1],
        show_labels = spec[2],
        active_tab_use_accent = true,
        active_tab_underline = spec[3] == "underline",
        underline_above = false,
        active_tab_filled = spec[3] == "filled",
        active_tab_outlined = false,
        filled_background_opacity = 100,
    }
end

local function showcase_navbar_state(mode)
    local zen_plugin = get_zen_plugin()
    local navbar = zen_plugin and zen_plugin.config and zen_plugin.config.navbar or {}
    local state = {}
    for key in pairs(SHOWCASE_NAVBARS[mode] or SHOWCASE_NAVBARS.default) do
        state[key] = navbar[key]
    end
    return state
end

local function configure_showcase_navbar(mode)
    local preset = SHOWCASE_NAVBARS[mode]
    if not preset then return false, "unknown showcase navbar: " .. tostring(mode) end
    local zen_plugin = get_zen_plugin()
    local navbar = zen_plugin and zen_plugin.config and zen_plugin.config.navbar
    if type(navbar) ~= "table" then return false, "navbar config unavailable" end
    if type(navbar.show_tabs) ~= "table" then navbar.show_tabs = {} end
    navbar.tab_order = {}
    for _i, id in ipairs(preset.tab_order) do
        navbar.tab_order[#navbar.tab_order + 1] = id
        navbar.show_tabs[id] = true
    end
    if mode == "navbar_settings" then
        navbar.custom_tabs = {{
            id = "ct_showcase_folder",
            type = "action",
            label = "Sci-Fi folder",
            label_auto = false,
            icon = "folder_open",
            action = {
                zen_ui_show_folder = G_reader_settings:readSetting("home_dir"),
            },
        }}
        navbar.show_tabs.authors = false
        navbar.show_tabs.tags = false
        navbar.show_tabs.ct_showcase_folder = false
    end
    for key, value in pairs(preset) do
        if key ~= "tab_order" then navbar[key] = value end
    end
    local reinject = zen_state("reinject_fm_navbar")
    if type(reinject) == "function" then reinject() end
    UIManager:setDirty(nil, "ui")
    return true
end

local function install_showcase_picker_tracker()
    if showcase_picker_wrapped then return true end
    local ok_picker, original_picker = pcall(require, "common/ui/zen_menu_picker")
    if not ok_picker then return false end
    showcase_picker_wrapped = true
    package.loaded["common/ui/zen_menu_picker"] = function(opts)
        local labels = {}
        local secondary_labels = {}
        for _i, item in ipairs(type(opts) == "table" and opts.items or {}) do
            labels[#labels + 1] = item.text
            secondary_labels[#secondary_labels + 1] = item.secondary_text or ""
        end
        showcase_picker = {
            title = type(opts) == "table" and opts.title or nil,
            labels = labels,
            secondary_labels = secondary_labels,
        }
        return original_picker(opts)
    end
    return true
end

local function pin_clock_and_battery(timestamp, battery)
    if not showcase_originals then
        showcase_originals = {
            os_time = os.time,
            os_date = os.date,
        }
        rawset(os, "time", function(value)
            if value ~= nil then return showcase_originals.os_time(value) end
            return showcase_timestamp or showcase_originals.os_time()
        end)
        rawset(os, "date", function(format, value)
            if value == nil then value = showcase_timestamp end
            return showcase_originals.os_date(format, value)
        end)
    end
    showcase_timestamp = timestamp or showcase_timestamp
    local ok_device, Device = pcall(require, "device")
    local powerd = ok_device and Device.getPowerDevice and Device:getPowerDevice()
    if powerd then
        powerd.getCapacity = function() return battery end
        powerd.getCapacityHW = function() return battery end
        powerd.isCharging = function() return false end
        powerd.isCharged = function() return false end
    end
end

local function configure_showcase(params)
    params = type(params) == "table" and params or {}
    pin_clock_and_battery(
        tonumber(params.timestamp) or tonumber(os.getenv("ZEN_UI_SHOWCASE_TIMESTAMP")),
        tonumber(params.battery) or tonumber(os.getenv("ZEN_UI_SHOWCASE_BATTERY")) or 82)
    install_showcase_picker_tracker()

    if params.quote ~= nil then
        if type(params.quote) ~= "string" or params.quote == "" then
            return false, "showcase quote must be a non-empty string"
        end
        showcase_quote = nil
        for _i, quote in ipairs(require("modules/library/home/quote_list")) do
            if quote.text == params.quote then
                showcase_quote = quote
                break
            end
        end
        if not showcase_quote then
            return false, "showcase quote was not found in the default quote list"
        end
        local HomeQuotes = require("modules/library/home/quotes")
        if not HomeQuotes._zen_showcase_select_quote then
            HomeQuotes._zen_showcase_select_quote = HomeQuotes.selectQuote
            HomeQuotes.selectQuote = function(config, rotation)
                if showcase_quote then return showcase_quote end
                return HomeQuotes._zen_showcase_select_quote(config, rotation)
            end
        end
    end

    local ok_device, Device = pcall(require, "device")
    if ok_device and Device then
        Device.hasKeyboard = function() return false end
        Device.hasDPad = function() return false end
    end
    local ok_filemanager, FileManager = pcall(require, "apps/filemanager/filemanager")
    local file_chooser = ok_filemanager and FileManager.instance and FileManager.instance.file_chooser
    if file_chooser then file_chooser.is_enable_shortcut = false end
    local ok_network, NetworkMgr = pcall(require, "ui/network/manager")
    if ok_network and NetworkMgr then
        NetworkMgr.isWifiOn = function() return params.wifi ~= false end
        NetworkMgr.isConnected = function() return params.wifi ~= false end
    end
    -- Reader controls keep the default tabs: no KOReader menu tab from the inherited baseline.
    local zen_plugin = get_zen_plugin()
    local reader_controls = zen_plugin and zen_plugin.config and zen_plugin.config.reader_controls
    for _i, entry in ipairs(type(reader_controls) == "table" and reader_controls.entries or {}) do
        if entry.control == "koreader_menu" then entry.enabled = false end
    end
    return true
end

local function show_lockdown_control()
    local PluginLoader = require("pluginloader")
    local plugin = PluginLoader:getPluginInstance("zenos")
        or PluginLoader:getPluginInstance("zen_ui")
    local quick_settings = plugin and plugin.config and plugin.config.quick_settings
    if type(quick_settings) ~= "table" then return false, "quick settings unavailable" end
    if type(quick_settings.show_buttons) ~= "table" then quick_settings.show_buttons = {} end
    quick_settings.show_buttons.lockdown = true
    if type(quick_settings.button_order) ~= "table" then quick_settings.button_order = {} end
    for _i, id in ipairs(quick_settings.button_order) do
        if id == "lockdown" then return true end
    end
    local order = {}
    for _i, id in ipairs(quick_settings.button_order) do
        order[#order + 1] = id
        if id == "zen" then order[#order + 1] = "lockdown" end
    end
    quick_settings.button_order = order
    return true
end

local function show_minimal_controls()
    local plugin = get_zen_plugin()
    local config = plugin and plugin.config and plugin.config.quick_settings
    local features = plugin and plugin.config and plugin.config.features
    if type(config) ~= "table" or type(features) ~= "table" then
        return false, "quick settings unavailable"
    end
    local launcher_enabled = features.app_launcher
    local original = {
        button_order = config.button_order,
        show_buttons = config.show_buttons,
        show_labels = config.show_labels,
        show_frontlight = config.show_frontlight,
        show_warmth = config.show_warmth,
        unified_light_slider = config.unified_light_slider,
    }
    local restore
    restore = function()
        for key, value in pairs(original) do config[key] = value end
        features.app_launcher = launcher_enabled
        if controls_showcase_restore == restore then controls_showcase_restore = nil end
    end
    controls_showcase_restore = restore
    config.button_order = { "wifi", "night", "screenshot", "zen_settings", "launcher", "library_home" }
    config.show_buttons = {
        wifi = true, night = true, screenshot = true,
        zen_settings = true, launcher = true, library_home = true,
    }
    features.app_launcher = false
    config.show_labels = true
    config.show_frontlight = true
    config.show_warmth = true
    config.unified_light_slider = true
    return true
end

-- Separate brightness and warmth sliders; the next reset restores the setting.
local function show_split_light_sliders()
    local plugin = get_zen_plugin()
    local config = plugin and plugin.config and plugin.config.quick_settings
    if type(config) ~= "table" then return false, "quick settings unavailable" end
    local original = config.unified_light_slider
    local restore
    restore = function()
        config.unified_light_slider = original
        if controls_showcase_restore == restore then controls_showcase_restore = nil end
    end
    controls_showcase_restore = restore
    config.unified_light_slider = false
    return true
end

-- KOReader's own top menu, for a session with ZenOS disabled.
local function show_stock_menu()
    local fm = require("apps/filemanager/filemanager").instance
    if not (fm and fm.menu) then return false, "file manager unavailable" end
    -- Keyboard item shortcuts were painted before configure_showcase turned them off.
    fm.file_chooser.is_enable_shortcut = false
    fm.file_chooser:updateItems()
    fm.menu:onShowMenu(1)
    return true
end

-- Zen mode off shows KOReader's full top menu; the next reset turns it back on.
local function show_full_koreader_menu()
    local plugin = get_zen_plugin()
    local features = plugin and plugin.config and plugin.config.features
    if type(features) ~= "table" then return false, "features unavailable" end
    local Apply = require("modules/settings/apply")
    local restore
    restore = function()
        features.zen_mode = true
        Apply.apply_feature_toggle(plugin, "zen_mode", true)
        if controls_showcase_restore == restore then controls_showcase_restore = nil end
    end
    controls_showcase_restore = restore
    features.zen_mode = false
    Apply.apply_feature_toggle(plugin, "zen_mode", false)
    return true
end

-- Screenshot net (ZEN_UI_GOLDEN_DIR): fixed clock, battery and random picks (the Home quote),
-- Reading Wrapped already seen.
if os.getenv("ZEN_UI_TEST_CLOCK") then
    pin_clock_and_battery(tonumber(os.getenv("ZEN_UI_TEST_CLOCK")), 82)
    math.randomseed(82)
    UIManager:nextTick(function()
        local zen_plugin = get_zen_plugin()
        local meta = zen_plugin and zen_plugin.config and zen_plugin.config._meta
        if meta then meta.wrapped_shown_for = os.date("%Y") end
    end)
end
if os.getenv("ZEN_UI_SHOWCASE_TIMESTAMP") then
    configure_showcase({ wifi = true })
    -- Home warms the hidden Library's covers 0.9 s after startup, which later covers are then
    -- rescaled from: held back until the first reset, so the two cannot race.
    UIManager:nextTick(function()
        local ok_policy, MemoryPolicy = pcall(require, "common/data/memory_policy")
        if not ok_policy then return end -- ZenOS disabled
        local can_prewarm = MemoryPolicy.canPrewarmGroups
        MemoryPolicy.canPrewarmGroups = function(...)
            return showcase_reset_seen == true and can_prewarm(...)
        end
    end)
end

local original_set_dirty = UIManager.setDirty
UIManager.setDirty = function(self, widget, refresh_type, ...)
    if type(widget) == "table" and widget._zen_test_capture_refresh_modes
            and type(refresh_type) == "string" then
        local modes = widget._zen_test_refresh_modes or {}
        modes[#modes + 1] = refresh_type
        widget._zen_test_refresh_modes = modes
    end
    return original_set_dirty(self, widget, refresh_type, ...)
end

local function find_settings_row_style(widget, seen)
    if type(widget) ~= "table" then return nil end
    seen = seen or {}
    if seen[widget] then return nil end
    seen[widget] = true
    if type(widget._zen_settings_style) == "table" then
        return widget._zen_settings_style
    end
    for _i, child in ipairs(widget) do
        local style = find_settings_row_style(child, seen)
        if style then return style end
    end
end

local function find_descendant(widget, predicate, seen)
    if type(widget) ~= "table" then return nil end
    seen = seen or {}
    if seen[widget] then return nil end
    seen[widget] = true
    if predicate(widget) then return widget end
    for _i, child in ipairs(widget) do
        local found = find_descendant(child, predicate, seen)
        if found then return found end
    end
end

-- Widgets by id under `widget`, into `out`: a module's `zen_id`, or the `id` of a ButtonTable button
-- (KOReader's own handle for dialog buttons). Ids are stable where text changes with copy and locale.
local function id_bounds(widget)
    local dimen = widget.dimen
    if dimen and tonumber(dimen.x) and tonumber(dimen.y) and tonumber(dimen.w) and tonumber(dimen.h) then
        return { x = dimen.x, y = dimen.y, w = dimen.w, h = dimen.h }
    end
    return painted_id_rects[widget]
end

local function collect_ids(widget, out, seen)
    if type(widget) ~= "table" or seen[widget] then return out end
    seen[widget] = true
    local function add(id, found)
        -- The first one painted wins over a copy built only to measure.
        if type(id) == "string" and (not out[id] or not id_bounds(out[id]) and id_bounds(found)) then out[id] = found end
    end
    add(widget.zen_id, widget)
    if type(widget.button_by_id) == "table" then
        for id, button in pairs(widget.button_by_id) do add(id, button) end
    end
    for _i, child in ipairs(widget) do collect_ids(child, out, seen) end
    return out
end

local function find_by_id(widget, id)
    return collect_ids(widget, {}, {})[id]
end

-- Every id on screen, the topmost window's first.
local function screen_ids()
    local out, seen = {}, {}
    local stack = require("ui/uimanager")._window_stack
    for index = #stack, 1, -1 do collect_ids(stack[index].widget, out, seen) end
    return out
end

local function settings_row_alignment(rows)
    local alignment = {}
    local IconItem = require("common/ui/icon_menu_item")
    local Size = require("ui/size")
    for _i, row in ipairs(rows or {}) do
        local entry = row.entry or row.item
        if entry then
            local toggle = find_descendant(row, function(widget)
                return widget.dimen and widget._knob_r ~= nil and widget._border ~= nil
            end)
            local caret = find_descendant(row, function(widget)
                return widget.dimen and (widget.icon == "chevron.right"
                    or widget.icon == "chevron.left")
            end)
            if alignment.text_x == nil then
                local handle = row._zen_arrange_handle
                if handle and handle.dimen then
                    alignment.text_x = handle.dimen.x + handle.dimen.w
                        + Size.padding.default
                elseif row.entry then
                    alignment.text_x = Size.padding.large + Size.padding.fullscreen
                        + IconItem.SETTINGS_ICON_WIDTH + Size.padding.default
                end
            end
            if toggle and alignment.toggle_x == nil then
                alignment.toggle_x = toggle.dimen.x
                alignment.toggle_right = toggle.dimen.x + toggle.dimen.w
            end
            if caret and alignment.caret_x == nil then
                alignment.caret_x = caret.dimen.x
                alignment.caret_right = caret.dimen.x + caret.dimen.w
            end
        end
    end
    return alignment
end

local function settings_row_standard()
    local IconItem = require("common/ui/icon_menu_item")
    return {
        row_height = IconItem.getSettingsRowHeight(),
        font_size = IconItem.getSettingsFontSize(),
        icon_width = IconItem.SETTINGS_ICON_WIDTH,
        toggle_width = IconItem.SETTINGS_TOGGLE_WIDTH,
        toggle_height = IconItem.SETTINGS_TOGGLE_HEIGHT,
        caret_size = IconItem.SETTINGS_CARET_SIZE,
    }
end

local function is_arrange_widget(widget)
    return widget
        and type(widget._zen_menu_proxy) == "table"
        and type(widget._zen_arrange_close_all) == "function"
        and widget.title_bar ~= nil
end

local function active_arrange_widget()
    for index = #UIManager._window_stack, 1, -1 do
        local window = UIManager._window_stack[index]
        local widget = window and window.widget
        if is_arrange_widget(widget) then return widget end
    end
end

local function widget_height(widget)
    local size = widget and widget.getSize and widget:getSize()
    return size and size.h or 0
end

local function widget_y(widget)
    return widget and widget.dimen and widget.dimen.y or 0
end

local function filemanager_status_height()
    local FileManager = require("apps/filemanager/filemanager")
    local title_group = FileManager.instance and FileManager.instance.title_bar
        and FileManager.instance.title_bar.title_group
    return widget_height(title_group and title_group[2])
end

local function filemanager_status_y()
    local FileManager = require("apps/filemanager/filemanager")
    local title_bar = FileManager.instance and FileManager.instance.title_bar
    local title_group = title_bar and title_bar.title_group
    if not (title_group and title_group[2]) then return 0 end
    -- OverlapGroup does not track its painted origin.
    return widget_y(title_bar) + widget_height(title_group[1])
end

local function focus_position(widget, target)
    if not (widget and target) then return nil end
    for row_i, row in ipairs(widget.layout or {}) do
        for column_i, control in ipairs(row) do
            if control == target then return column_i, row_i end
        end
    end
    return nil
end

local function is_focus_target(widget, target)
    return focus_position(widget, target) ~= nil
end

local function has_focus_feedback(control)
    if not (control and control.handleEvent) then return false end
    control:handleEvent(Event:new("Focus"))
    local focused = control.invert == true
        or control._focused == true
        or (control.inner_bordersize or 0) > 0
        or control.image and control.image.invert == true
        or control.frame and control.frame.invert == true
    control:handleEvent(Event:new("Unfocus"))
    return focused
end

local function is_keyboard_focused(widget, seen, depth)
    if type(widget) ~= "table" or depth > 32 then return false end
    seen = seen or {}
    if seen[widget] then return false end
    seen[widget] = true
    local underline = widget._underline_container
    if underline then
        local Blitbuffer = require("ffi/blitbuffer")
        if underline.focused == true or underline.color == Blitbuffer.COLOR_BLACK then
            return true
        end
    end
    for _i, child in ipairs(widget) do
        if is_keyboard_focused(child, seen, depth + 1) then return true end
    end
    return false
end

local function widget_summary(widget, depth)
    if type(widget) ~= "table" or depth > 6 then return nil end
    local summary = { type = tostring(widget), children = {} }
    local size = widget.dimen
    if not size and type(widget.getSize) == "function" then
        local ok, value = pcall(widget.getSize, widget)
        if ok then size = value end
    end
    if type(size) == "table" then
        summary.x = size.x or 0
        summary.y = size.y or 0
        summary.width = size.w or size.width or 0
        summary.height = size.h or size.height or 0
    end
    if type(widget.text) == "string" then summary.text = widget.text end
    if type(widget.icon) == "string" then summary.icon = widget.icon end
    if type(widget.file) == "string" then summary.file = widget.file end
    for index, child in ipairs(widget) do
        if index > 64 then break end
        local described = widget_summary(child, depth + 1)
        if described then summary.children[#summary.children + 1] = described end
    end
    return summary
end

local function visible_ui()
    local windows = {}
    for index = #UIManager._window_stack, 1, -1 do
        local window = UIManager._window_stack[index]
        if window and window.widget then
            windows[#windows + 1] = widget_summary(window.widget, 0)
            if window.widget.covers_fullscreen then break end
        end
    end
    return { windows = windows }
end

local function collect_texts(widget, texts, seen, depth)
    if type(widget) ~= "table" or seen[widget] or depth > 64 then return end
    seen[widget] = true
    if type(widget.text) == "string" then texts[#texts + 1] = widget.text end
    local strip = widget._zen_strip_data
    if type(strip) == "table" then
        if type(strip.title) == "string" then texts[#texts + 1] = strip.title end
        if type(strip.authors) == "string" then texts[#texts + 1] = strip.authors end
    end
    for _i, child in ipairs(widget) do
        collect_texts(child, texts, seen, depth + 1)
    end
end

local count_image_widgets

local function collect_folder_widgets(widget, states, seen, depth)
    if type(widget) ~= "table" or seen[widget] or depth > 64 then return end
    seen[widget] = true
    local entry = widget.entry
    if type(entry) == "table" and not (entry.is_file or entry.file) and entry.path then
        states[#states + 1] = {
            path = entry.path,
            processed = widget._foldercover_processed == true,
            has_cover_frame = widget._cover_frame ~= nil,
        }
    end
    for _i, child in ipairs(widget) do
        collect_folder_widgets(child, states, seen, depth + 1)
    end
end

local function collect_visible_item_widgets(widget, states, seen, depth)
    if type(widget) ~= "table" or seen[widget] or depth > 64 then return end
    seen[widget] = true
    local entry = widget.entry
    local dimen = widget.dimen
    local path = type(entry) == "table" and (entry.path or entry.file)
    if type(path) == "string" and type(dimen) == "table"
            and dimen.x ~= nil and dimen.y ~= nil and dimen.w and dimen.h then
        local underline = widget._underline_container
        states[#states + 1] = {
            path = path,
            x = dimen.x,
            y = dimen.y,
            width = dimen.w,
            height = dimen.h,
            double_tap_patched = widget._zen_book_double_tap_patched == true,
            underline_visible = underline ~= nil
                and underline.color == require("ffi/blitbuffer").COLOR_BLACK,
        }
    end
    for _i, child in ipairs(widget) do
        collect_visible_item_widgets(child, states, seen, depth + 1)
    end
end

local function file_chooser_items()
    local FileManager = require("apps/filemanager/filemanager")
    local file_chooser = FileManager.instance and FileManager.instance.file_chooser
    if not file_chooser then return nil end
    local PluginLoader = require("pluginloader")
    local plugin = PluginLoader:getPluginInstance("zenos")
        or PluginLoader:getPluginInstance("zen_ui")
    local config = plugin and plugin.config or {}
    local status_bar = type(config.status_bar) == "table" and config.status_bar or {}
    local title_strip = type(config.mosaic_title_strip) == "table"
        and config.mosaic_title_strip or {}

    local items = {}
    for _i, item in ipairs(file_chooser.item_table or {}) do
        local props = type(item.doc_props) == "table" and item.doc_props or {}
        items[#items + 1] = {
            text = item.text,
            path = item.path or item.file,
            is_file = item.is_file == true,
            is_directory = item.is_directory == true
                or item.mode == "directory"
                or type(item.attr) == "table" and item.attr.mode == "directory",
            mandatory = item.mandatory,
            dim = item.dim,
            title = props.title or props.display_title,
            authors = props.authors,
            series = props.series,
            pages = props.pages,
        }
    end
    local visible_texts = {}
    collect_texts(file_chooser.item_group or file_chooser, visible_texts, {}, 0)
    local page_badges = {}
    for _row_i, row in ipairs(file_chooser.layout or {}) do
        for _column_i, widget in ipairs(row) do
            if type(widget._zen_page_label) == "string" then
                page_badges[#page_badges + 1] = widget._zen_page_label
            end
        end
    end
    local folder_widgets = {}
    collect_folder_widgets(file_chooser.item_group or file_chooser, folder_widgets, {}, 0)
    local visible_items = {}
    collect_visible_item_widgets(file_chooser.item_group or file_chooser, visible_items, {}, 0)
    local focused_item
    local focused_index = file_chooser.itemnumber or file_chooser.prev_itemnumber
    if focused_index and file_chooser.item_table then
        focused_item = file_chooser.item_table[focused_index]
    end
    local library_state = zen_state("library_state")
    return {
        path = file_chooser.path,
        display_mode_type = file_chooser.display_mode_type or file_chooser.display_mode,
        page = file_chooser.page,
        page_count = file_chooser.page_num,
        items_per_page = file_chooser.perpage,
        itemnumber = file_chooser.itemnumber,
        previous_itemnumber = file_chooser.prev_itemnumber,
        focused_path = focused_item and (focused_item.path or focused_item.file),
        active_tab_id = zen_state("active_tab_id"),
        active_tab_label = zen_state("active_tab_label"),
        saved_tab = type(library_state) == "table" and library_state.tab or nil,
        image_widget_count = count_image_widgets
            and count_image_widgets(file_chooser.item_group or file_chooser, {}, 0) or 0,
        item_widget_count = type(file_chooser.item_group) == "table" and #file_chooser.item_group or 0,
        items = items,
        page_badges = page_badges,
        folder_widgets = folder_widgets,
        visible_items = visible_items,
        visible_texts = visible_texts,
        status_bar = {
            center_item_count = type(status_bar.center_order) == "table"
                and #status_bar.center_order or 0,
            custom_height = filemanager_status_height(),
            custom_y = filemanager_status_y(),
            hide_browser_bar = status_bar.hide_browser_bar == true,
        },
        mosaic_title_strip = {
            show_title = title_strip.show_title == true,
            show_author = title_strip.show_author == true,
        },
    }
end

local function tap_file_chooser_item(path)
    local FileManager = require("apps/filemanager/filemanager")
    local file_chooser = FileManager.instance and FileManager.instance.file_chooser
    if not file_chooser then return false, "file chooser unavailable" end
    local item = find_descendant(file_chooser.item_group or file_chooser, function(widget)
        local entry = widget.entry
        return type(entry) == "table" and (entry.path or entry.file) == path
            and type(widget.dimen) == "table" and widget.dimen.x ~= nil
            and type(widget.onTapSelect) == "function"
    end)
    if not item then return false, "visible item unavailable: " .. path end
    local dimen = item.dimen
    item:onTapSelect(nil, {
        pos = require("ui/geometry"):new{
            x = dimen.x + math.floor(dimen.w / 2),
            y = dimen.y + math.floor(dimen.h / 2),
            w = 0,
            h = 0,
        },
        time = require("ui/time").now(),
    })
    return true
end

local function file_chooser_cover_state()
    local FileManager = require("apps/filemanager/filemanager")
    local chooser = FileManager.instance and FileManager.instance.file_chooser
    if not chooser then return nil end
    local BookInfoManager = require("bookinfomanager")
    local files = 0
    local fetched = 0
    for _i, item in ipairs(chooser.item_table or {}) do
        local path = item.path or item.file
        if path and (item.is_file or item.file) then
            files = files + 1
            local info = BookInfoManager:getBookInfo(path, false)
            if info and info.cover_fetched then fetched = fetched + 1 end
        end
    end
    return { files = files, fetched = fetched }
end

local function open_book(path)
    local FileManager = require("apps/filemanager/filemanager")
    local file_chooser = FileManager.instance and FileManager.instance.file_chooser
    if not file_chooser or type(file_chooser.onFileSelect) ~= "function" then
        return false, "file chooser unavailable"
    end
    local parent = path:match("^(.*)/[^/]+$")
    if parent and file_chooser.path ~= parent then
        file_chooser:changeToPath(parent)
    end
    local items = file_chooser.item_table or {}
    if parent and type(file_chooser.genItemTableFromPath) == "function" then
        items = file_chooser:genItemTableFromPath(parent)
    end
    for _i, item in ipairs(items) do
        if item.path == path and item.is_file == true then
            file_chooser:onFileSelect(item)
            return true
        end
    end
    local paths = {}
    for _i, item in ipairs(items) do
        if type(item.path) == "string" then paths[#paths + 1] = item.path end
    end
    return false, "book not found in file chooser: " .. table.concat(paths, ", ")
end

local function reader_state()
    local ReaderUI = require("apps/reader/readerui")
    local reader = ReaderUI.instance
    if not reader or not reader.document then return { open = false } end
    local page
    if type(reader.getCurrentPage) == "function" then
        local ok, value = pcall(reader.getCurrentPage, reader)
        if ok then page = value end
    end
    local visible_texts = {}
    collect_texts(reader, visible_texts, {}, 0)
    local library_state = zen_state("library_state")
    local footer = reader.view and reader.view.footer
    local footer_settings = footer and footer.settings
    local margins = reader.typeset and reader.typeset.unscaled_margins
    local screen = require("device").screen
    local PluginLoader = require("pluginloader")
    local plugin = PluginLoader:getPluginInstance("zenos")
        or PluginLoader:getPluginInstance("zen_ui")
    local meta = plugin and plugin.config and plugin.config._meta
    local active_preset
    local ok_store, PresetStore = pcall(require, "config/preset_store")
    if ok_store and type(PresetStore.getActivePreset) == "function" then
        active_preset = PresetStore.getActivePreset("reader")
    end
    return {
        open = true,
        file = reader.document.file,
        page = page,
        active_preset = active_preset,
        saved_tab = type(library_state) == "table" and library_state.tab or nil,
        saved_page = type(library_state) == "table" and library_state.page or nil,
        active_tab_id = zen_state("active_tab_id"),
        active_tab_label = zen_state("active_tab_label"),
        footer_text = footer and footer.footer_text and footer.footer_text.text or nil,
        page_margins = reader.rolling and reader.document:getPageMargins(),
        user_top_margin = margins and screen:scaleBySize(margins[2]),
        user_bottom_margin = margins and screen:scaleBySize(margins[4]),
        header_height = reader.view._zen_header_dimen and reader.view._zen_header_dimen.h,
        footer_height = footer and footer:getHeight(),
        footer_time = footer_settings and footer_settings.time == true,
        footer_chapter_time = footer_settings
            and footer_settings.chapter_time_to_read == true,
        footer_book_title = footer_settings and footer_settings.book_title == true,
        footer_order_first = footer_settings and footer_settings.order
            and footer_settings.order[1] or nil,
        footer_order_second = footer_settings and footer_settings.order
            and footer_settings.order[2] or nil,
        reader_defaults_pending = type(meta) == "table"
            and meta.reader_defaults_apply_on_next_open == true,
        dom_stale = reader.rolling ~= nil and reader.document:isBuiltDomStale(),
        embedded_css = reader.document.configurable and reader.document.configurable.embedded_css,
        font_face = reader.font and reader.font.font_face,
        visible_texts = visible_texts,
    }
end

local function customize_reader_footer()
    local ReaderUI = require("apps/reader/readerui")
    local reader = ReaderUI.instance
    local footer = reader and reader.view and reader.view.footer
    if not (footer and type(footer.settings) == "table") then
        return false, "reader footer unavailable"
    end

    footer.settings.time = true
    footer.settings.chapter_time_to_read = false
    footer.settings.book_title = true
    footer.settings.order = { [0] = "off", "book_title", "time" }
    return true
end

local READER_STATUS_PRESETS = {
    default = {
        index = 5,
        name = "(ZenOS) L/C/R: Chapter Time | Page | %",
    },
    pages_bar_percent = {
        index = 6,
        name = "(ZenOS) Pages | Bar | %",
    },
}

local function ensure_reader_status_fonts(preset_key)
    local preset_spec = READER_STATUS_PRESETS[preset_key or "default"]
    if not preset_spec then
        return false, "unknown reader showcase preset: " .. tostring(preset_key)
    end
    local PluginLoader = require("pluginloader")
    local plugin = PluginLoader:getPluginInstance("zenos")
        or PluginLoader:getPluginInstance("zen_ui")
    if not (plugin and type(plugin.path) == "string" and type(plugin.config) == "table") then
        return false, "ZenOS plugin unavailable"
    end
    local ReaderUI = require("apps/reader/readerui")
    local reader = ReaderUI.instance
    -- Shots want every default live: drop the book's CSS here, which apply leaves to a reopen.
    local document = reader and reader.rolling and reader.document
    if document and document.configurable then
        document.configurable.embedded_css = 0
        document:setEmbeddedStyleSheet(0)
    end
    local applied = require("common/reader/defaults").apply(G_reader_settings, plugin.config)
    if applied ~= true then return false, "reader defaults unavailable" end
    local footer = reader and reader.view and reader.view.footer
    if not footer then return false, "reader footer unavailable" end
    local expected = require("common/ui/fonts/library_font_path").resolve("fonts/hyperreadable/Hyperreadable-SemiBold.ttf")
    local preset = require("util").tableDeepCopy(
        require("common/reader/footer_presets")[preset_spec.index])
    if type(preset) ~= "table"
            or preset.name ~= preset_spec.name then
        return false, "reader showcase preset unavailable"
    end
    preset.footer.text_font_face = expected
    preset.footer.text_font_bold = false
    footer:loadPreset(preset)

    local top_config = plugin.config.reader_top_status_bar
    top_config.left_order = { "book_title" }
    top_config.center_order = {}
    top_config.right_order = { "chapter" }
    if type(plugin.config.reader_footer) ~= "table" then plugin.config.reader_footer = {} end
    plugin.config.reader_footer.chapter_time_format = "full"
    require("config/preset_store").setActivePreset("reader", preset.name)

    local top = plugin.config.reader_top_status_bar and plugin.config.reader_top_status_bar.font_face
    local bottom = footer and footer.settings and footer.settings.text_font_face
    if top ~= expected or bottom ~= expected then
        return false, string.format("reader status fonts did not apply (top=%s bottom=%s expected=%s)",
            tostring(top), tostring(bottom), expected)
    end
    UIManager:setDirty(reader, "ui")
    return true
end

local function ensure_reader_chapter_time()
    local ReaderUI = require("apps/reader/readerui")
    local reader = ReaderUI.instance
    local footer = reader and reader.view and reader.view.footer
    if not (reader and footer) then return false, "reader footer unavailable" end

    local stats = reader.statistics
    if type(stats) ~= "table" then
        stats = {}
        reader.statistics = stats
    end
    if type(stats.settings) ~= "table" then stats.settings = {} end
    stats.settings.is_enabled = true
    stats.avg_time = 60

    if type(footer.updateFooterTextGenerator) == "function" then
        footer:updateFooterTextGenerator()
    end
    if type(footer.refreshFooter) == "function" then footer:refreshFooter(true, true) end

    local text = footer.footer_text and footer.footer_text.text or ""
    if not text:find("chapter", 1, true) then
        return false, string.format("chapter ETA did not render (footer=%s)", text)
    end
    return true
end

local function goto_reader_page(page)
    local ReaderUI = require("apps/reader/readerui")
    local reader = ReaderUI.instance
    page = math.max(1, math.floor(tonumber(page) or 1))
    if not reader or not reader.document then return false, "reader unavailable" end
    local ok, handled = pcall(reader.handleEvent, reader, Event:new("GotoPage", page))
    if not ok then return false, handled end
    return handled ~= false
end

local function find_upvalue(fn, wanted)
    if type(fn) ~= "function" then return nil end
    for index = 1, 128 do
        local name, value = debug.getupvalue(fn, index)
        if not name then return nil end
        if name == wanted then return value end
    end
end

count_image_widgets = function(widget, seen, depth)
    if type(widget) ~= "table" or seen[widget] or depth > 64 then return 0 end
    seen[widget] = true
    local kind = tostring(widget):lower()
    local count = (widget.image ~= nil or kind:find("imagewidget", 1, true)) and 1 or 0
    for _i, child in ipairs(widget) do
        count = count + count_image_widgets(child, seen, depth + 1)
    end
    return count
end

-- Home covers still drawn as the placeholder its deferred cover hydration replaces.
local function count_pending_covers(widget, seen, depth)
    if type(widget) ~= "table" or seen[widget] or depth > 64 then return 0 end
    seen[widget] = true
    local key = widget.image ~= nil and find_upvalue(widget.free, "cache_key")
    local count = type(key) == "string" and key:find("zen-cover-pending", 1, true) == 1 and 1 or 0
    for _i, child in ipairs(widget) do
        count = count + count_pending_covers(child, seen, depth + 1)
    end
    return count
end

local function active_home_menu()
    local plugin = get_zen_plugin()
    local Home = plugin and require("common/core/shared_state").get(plugin, "home")
    local menu = Home and Home.getActiveWidgets()[1] or nil
    return Home, menu
end

local function find_quote_content_bounds(widget, seen, depth)
    if type(widget) ~= "table" or seen[widget] or depth > 64 then return nil end
    seen[widget] = true
    if type(widget.paintTo) == "function" then
        local quote_widget = find_upvalue(widget.paintTo, "quote_widget")
        local author_widget = find_upvalue(widget.paintTo, "author_widget")
        local quote_dimen = type(quote_widget) == "table" and quote_widget.dimen or nil
        if quote_dimen and type(quote_dimen.y) == "number"
                and type(quote_dimen.h) == "number" then
            local top = quote_dimen.y
            local bottom = quote_dimen.y + quote_dimen.h
            local author_dimen = type(author_widget) == "table" and author_widget.dimen or nil
            if author_dimen and type(author_dimen.y) == "number"
                    and type(author_dimen.h) == "number" then
                top = math.min(top, author_dimen.y)
                bottom = math.max(bottom, author_dimen.y + author_dimen.h)
            end
            return {
                top = top,
                bottom = bottom,
                text = quote_widget.text,
                author = type(author_widget) == "table" and author_widget.text or nil,
            }
        end
    end
    for _i, child in ipairs(widget) do
        local bounds = find_quote_content_bounds(child, seen, depth + 1)
        if bounds then return bounds end
    end
end

local function dimen_bounds(dimen)
    if not (dimen and tonumber(dimen.x) and tonumber(dimen.y)
            and tonumber(dimen.w) and tonumber(dimen.h)) then return nil end
    return { x = dimen.x, y = dimen.y, w = dimen.w, h = dimen.h }
end

local function home_state()
    local Home, menu = active_home_menu()
    local visible_texts = {}
    if menu then collect_texts(menu, visible_texts, {}, 0) end
    local widget_ids = {}
    local widget_heights = {}
    local widget_rects = {}
    local quote_content_bounds
    local book_paths = {}
    local strip_covers = {}
    local strip_control_top
    local strip_control_count = 0
    for _i, target in ipairs(menu and menu._zen_home_focus_targets or {}) do
        local key = type(target.key) == "string" and target.key or ""
        local widget_id = key:match("^widget:(.+)$")
        local book_path = key:match("^book:(.+)$")
        if key:match("^strip%-control:") then
            strip_control_count = strip_control_count + 1
        end
        if widget_id then
            widget_ids[#widget_ids + 1] = widget_id
            widget_heights[widget_id] = target.height
            widget_rects[widget_id] = dimen_bounds(target.widget and target.widget.dimen)
            if widget_id == "quotes" then
                quote_content_bounds = find_quote_content_bounds(target.widget, {}, 0)
                local row_dimen = target.widget and target.widget.dimen
                local row_top = row_dimen and tonumber(row_dimen.y)
                local row_h = row_dimen and tonumber(row_dimen.h)
                local row_unpainted = #widget_ids > 1 and row_top == 0
                if quote_content_bounds and (not row_top or not row_h
                        or row_unpainted
                        or quote_content_bounds.bottom < row_top
                        or quote_content_bounds.top > row_top + row_h) then
                    quote_content_bounds = nil
                end
            end
        end
        if book_path then book_paths[#book_paths + 1] = book_path end
        if book_path and target.component_id == "strip" then
            local cover = find_descendant(target.widget, function(widget)
                return type(widget.onTapCover) == "function"
            end)
            if cover then strip_covers[#strip_covers + 1] = dimen_bounds(cover.dimen) end
        end
        local dimen = target.component_id == "strip"
            and target.widget and target.widget.dimen or nil
        if dimen and type(dimen.y) == "number" and type(dimen.h) == "number" then
            if key:match("^strip%-control:") then
                strip_control_top = math.min(strip_control_top or dimen.y, dimen.y)
            end
        end
    end
    return {
        active = Home and Home.hasActive() or false,
        on_top = Home and Home.isActiveOnTop() or false,
        page = Home and Home.getActivePage() or nil,
        active_tab_id = zen_state("active_tab_id"),
        active_tab_label = zen_state("active_tab_label"),
        menu_name = menu and menu.name or nil,
        editing = menu and menu._zen_home_editing and menu._zen_home_editing.id or nil,
        edit_mode = menu and menu._zen_home_editing ~= nil or false,
        home_page = Home and type(Home.shownPage) == "function" and Home.shownPage() or nil,
        widget_ids = widget_ids,
        widget_heights = widget_heights,
        widget_rects = widget_rects,
        text_rects = painted_text_rects,
        quote_content_bounds = quote_content_bounds,
        book_paths = book_paths,
        strip_covers = strip_covers,
        page_padding = menu and menu._zen_home_page_padding or 0,
        row_gap = menu and menu._zen_home_row_gap or 0,
        body_height = menu and menu.height or 0,
        top_visual_inset = menu and menu._zen_home_top_visual_inset or 0,
        bottom_visual_inset = menu and menu._zen_home_bottom_visual_inset or nil,
        strip_control_top = strip_control_top,
        strip_control_count = strip_control_count,
        visual_gaps = menu and menu._zen_home_visual_gaps or {},
        clock_refreshers = #(menu and menu._zen_home_clock_refreshers or {}),
        visible_texts = visible_texts,
        image_widget_count = menu and count_image_widgets(menu, {}, 0) or 0,
        pending_covers = menu and count_pending_covers(menu, {}, 0) or 0,
        navbar = showcase_navbar_state(),
    }
end

local function activate_home_target(key, action)
    local menu = select(2, active_home_menu())
    for _i, target in ipairs(menu and menu._zen_home_focus_targets or {}) do
        local callback = action == "context" and target.context or target.activate
        if target.key == key and type(callback) == "function" then
            local ok, activated = pcall(callback)
            return ok and activated == true, ok and nil or tostring(activated)
        end
    end
    return false, "home target unavailable"
end

local function navbar_state()
    local FileManager = require("apps/filemanager/filemanager")
    local chooser = FileManager.instance and FileManager.instance.file_chooser
    local stack = UIManager._window_stack
    local top = stack and stack[#stack]
    local widget = top and top.widget
    local stack_names = {}
    for _i, entry in ipairs(stack or {}) do
        local name = entry.widget and entry.widget.name
        if name then stack_names[#stack_names + 1] = name end
    end
    local visible_texts = {}
    if widget then collect_texts(widget, visible_texts, {}, 0) end
    return {
        active_tab_id = zen_state("active_tab_id"),
        active_tab_label = zen_state("active_tab_label"),
        path = chooser and chooser.path or nil,
        display_mode_type = chooser and (chooser.display_mode_type or chooser.display_mode) or nil,
        top_name = widget and widget.name or nil,
        top_tab_id = widget and widget._zen_tab_id or nil,
        stack_names = stack_names,
        visible_texts = visible_texts,
        navbar = showcase_navbar_state(),
    }
end

-- `ges`: the gesture sent, a tap by default.
local function tap_navbar_tab(tab_id, y_ratio, ges)
    local stack = UIManager._window_stack
    if not (stack and stack[#stack] and stack[#stack].widget) then
        return false, "top widget unavailable"
    end

    local navbar
    local event_target
    local function find_navbar(widget, seen, depth)
        if type(widget) ~= "table" or seen[widget] or depth > 64 then return end
        seen[widget] = true
        if type(widget.onTapNavBar) == "function" then
            navbar = widget
            return
        end
        for _i, child in ipairs(widget) do
            find_navbar(child, seen, depth + 1)
            if navbar then return end
        end
    end
    for index = #stack, 1, -1 do
        local widget = stack[index].widget
        find_navbar(widget, {}, 0)
        if navbar then
            event_target = widget
            break
        end
    end
    if not navbar then return false, "navbar tab unavailable: " .. tostring(tab_id) end

    local dimen = navbar.dimen
    if not tab_id or not dimen then
        return false, "navbar label geometry unavailable"
    end
    local probe_y = (dimen.y or 0) + math.floor((dimen.h or 1) / 2)
    local x
    for sample = 1, 64 do
        local probe_x = (dimen.x or 0)
            + math.floor((dimen.w or 1) * (sample - 0.5) / 64)
        if navbar:getTappedTabId(require("ui/geometry"):new{
            x = probe_x, y = probe_y, w = 0, h = 0,
        }) == tab_id then
            x = probe_x
            break
        end
    end
    if not x then return false, "navbar tab geometry unavailable: " .. tostring(tab_id) end
    local pos = {
        x = x,
        y = y_ratio and math.floor(require("device").screen:getHeight() * y_ratio)
            or (dimen.y or 0) + math.floor((dimen.h or 1) / 2),
        w = 0,
        h = 0,
    }
    return event_target:handleEvent(Event:new("Gesture", {
        ges = ges or "tap",
        pos = require("ui/geometry"):new(pos),
    })) == true
end

local function cover_cache_comparison()
    local FileManager = require("apps/filemanager/filemanager")
    local chooser = FileManager.instance and FileManager.instance.file_chooser
    if not chooser then
        return nil, "file chooser unavailable"
    end
    local cache = require("common/data/cover_decode_cache")
    local path
    for _i, item in ipairs(chooser.item_table or {}) do
        local candidate = item.path or item.file
        if candidate and cache:has(candidate) then
            path = candidate
            break
        end
    end
    if not path then return nil, "no visible cached cover" end
    local BookInfoManager = require("bookinfomanager")
    local now = require("common/core/zen_logger").now
    local function delta(after, before)
        local result = {}
        for key, value in pairs(after) do
            if type(value) == "number" then
                result[key] = value - (before[key] or 0)
            end
        end
        return result
    end

    cache:drop(path)
    local before_cold = cache:stats()
    local cold_started_at = now()
    local info = BookInfoManager:getBookInfo(path, true)
    local cold_elapsed_ms = (now() - cold_started_at) * 1000
    if info and info.cover_bb then info.cover_bb:free() end
    local after_cold = cache:stats()

    local warm_started_at = now()
    info = BookInfoManager:getBookInfo(path, true)
    local warm_elapsed_ms = (now() - warm_started_at) * 1000
    if info and info.cover_bb then info.cover_bb:free() end
    local after_warm = cache:stats()
    return {
        path = path,
        cold = {
            elapsed_ms = cold_elapsed_ms,
            delta = delta(after_cold, before_cold),
        },
        warm = {
            elapsed_ms = warm_elapsed_ms,
            delta = delta(after_warm, after_cold),
        },
        total = after_warm,
    }
end

local function find_disabled_plugin(name)
    local PluginLoader = require("pluginloader")
    local disabled = select(2, PluginLoader:loadPlugins())
    for _i, plugin in ipairs(disabled or {}) do
        if plugin.name == name then return plugin end
    end
end

local function find_plugin_manager_item(plugin)
    local function find(items)
        for _i, item in ipairs(items or {}) do
            if item.text == plugin.fullname and type(item.checked_func) == "function"
                    and item.checked_func() == false then return item end
            if type(item.sub_item_table) == "table" then
                local nested = find(item.sub_item_table)
                if nested then return nested end
            end
        end
    end
    return find(require("pluginloader"):genPluginManagerSubItem())
end

local function legacy_plugin_manager_state()
    local plugin = find_disabled_plugin("zen_ui")
    if not plugin then
        return { ok = false, error = "disabled legacy plugin was not discovered" }
    end
    return {
        ok = true,
        name = plugin.name,
        fullname = plugin.fullname,
        path = plugin.path,
    }
end

local function enable_legacy_plugin()
    local plugin = find_disabled_plugin("zen_ui")
    if not plugin then
        return { ok = false, error = "disabled legacy plugin was not discovered" }
    end
    local item = find_plugin_manager_item(plugin)
    if not item then
        return { ok = false, error = "legacy plugin manager item was not found" }
    end

    local enable_label
    local enable_path
    if type(item.hold_callback) == "function" then
        item.hold_callback({ updateItems = function() end })
        local stack = UIManager._window_stack or {}
        local dialog = stack[#stack] and stack[#stack].widget
        local enable_button = dialog and dialog.buttons and dialog.buttons[1]
            and dialog.buttons[1][1]
        -- lint: allow gettext-import resolved per call: the driver can load before ZenOS wraps gettext
        local expected_label = require("gettext")("Enable plugin")
        if not enable_button or enable_button.text ~= expected_label
                or type(enable_button.callback) ~= "function" then
            return { ok = false, error = "real Enable plugin callback was not found" }
        end
        enable_label = enable_button.text
        enable_path = "dialog"
        enable_button.callback()
    elseif type(item.callback) == "function" then
        enable_path = "toggle"
        item.callback()
    else
        return { ok = false, error = "legacy plugin manager callback was not found" }
    end

    local disabled = G_reader_settings:readSetting("plugins_disabled") or {}
    UIManager:scheduleIn(0.25, function()
        local windows = UIManager._window_stack or {}
        local prompt = windows[#windows] and windows[#windows].widget
        if prompt and type(prompt.ok_callback) == "function" then
            prompt.ok_callback()
        end
    end)
    return {
        ok = true,
        name = plugin.name,
        fullname = plugin.fullname,
        enable_label = enable_label,
        enable_path = enable_path,
        legacy_disabled_present = disabled.zen_ui ~= nil,
        legacy_disabled = disabled.zen_ui == true,
    }
end

local function brand_migration_state()
    local PluginLoader = require("pluginloader")
    local plugin = PluginLoader:getPluginInstance("zenos")
    local legacy_alias = PluginLoader:getPluginInstance("zen_ui")
    if not plugin then
        return { ok = false, error = "canonical ZenOS plugin is not loaded" }
    end
    local config = plugin.config or {}
    local settings_root = require("datastorage"):getSettingsDir() .. "/ZenOS"
    local ok_reader, reader = pcall(dofile, settings_root .. "/reader.lua")
    local ok_home, home = pcall(dofile, settings_root .. "/home.lua")
    if not ok_reader or type(reader) ~= "table"
            or not ok_home or type(home) ~= "table" then
        return { ok = false, error = "migrated setting files could not be loaded" }
    end
    local disabled = G_reader_settings:readSetting("plugins_disabled") or {}
    local footer = G_reader_settings:readSetting("footer") or {}
    local buttons = config.quick_settings and config.quick_settings.custom_buttons or {}
    local builtin = reader.presets and reader.presets["(ZenOS) Chapter Time + %"] or {}
    local custom = reader.presets and reader.presets.custom or {}
    return {
        ok = true,
        plugin_alias_same = legacy_alias == plugin,
        plugin_root = plugin.path,
        settings_root = settings_root,
        marker = config._meta and config._meta.zenos_brand_migration_v1 == true,
        fixture = config.migration_fixture,
        update_channel = config.updater and config.updater.update_channel,
        library_font = config.library_font and config.library_font.font_face,
        custom_button_label = buttons[1] and buttons[1].label,
        custom_button_icon = buttons[1] and buttons[1].icon,
        reader_active_preset = reader.active_preset,
        reader_has_legacy_preset = reader.presets
            and reader.presets["(Zen UI) Chapter Time + %"] ~= nil,
        reader_has_canonical_preset = reader.presets
            and reader.presets["(ZenOS) Chapter Time + %"] ~= nil,
        reader_builtin_footer = builtin.reader_footer_custom_text,
        reader_custom_footer = custom.reader_footer_custom_text,
        reader_footer_font = reader.settings and reader.settings.footer
            and reader.settings.footer.text_font_face,
        home_fixture = home.migration_fixture,
        home_path = home.fixture_path,
        global_footer_font = footer.text_font_face,
        global_reader_footer = G_reader_settings:readSetting("reader_footer_custom_text"),
        legacy_disabled_present = disabled.zen_ui ~= nil,
        canonical_disabled_present = disabled.zenos ~= nil,
        canonical_disabled = disabled.zenos == true,
        canonical_effectively_enabled = disabled.zenos ~= true,
    }
end

local function reset_showcase_ui(session)
    showcase_reset_seen = true
    showcase_picker = nil
    if switcher_showcase_restore then switcher_showcase_restore() end
    if controls_showcase_restore then controls_showcase_restore() end
    local settings_page = zen_state("settings_page")
    if settings_page and type(settings_page.onClose) == "function" then
        pcall(settings_page.onClose, settings_page)
    end
    pcall(function() require("modules/library/stats").closeAll() end)
    local Home = select(1, active_home_menu())
    if Home and type(Home.closeAll) == "function" then pcall(Home.closeAll) end

    local FileManager = require("apps/filemanager/filemanager")
    local fm = FileManager.instance
    local menu = fm and fm.menu
    local touch_menu = menu and menu.menu_container and menu.menu_container[1]
    if touch_menu and type(touch_menu.closeMenu) == "function" then
        pcall(touch_menu.closeMenu, touch_menu)
    end

    local ok_reader, ReaderUI = pcall(require, "apps/reader/readerui")
    local reader = ok_reader and ReaderUI.instance or nil
    local base = session == "reader" and reader or fm
    for _i = 1, 24 do
        local stack = UIManager._window_stack or {}
        local top = stack[#stack] and stack[#stack].widget
        if not top or top == base then break end
        UIManager:close(top)
    end

    if session ~= "reader" then
        local open_tab = zen_state("navbar_open_tab")
        if type(open_tab) == "function" then pcall(open_tab, "books") end
    end
    metadata_showcase_editor = nil
    return true
end

local function showcase_home(preset_name, simple)
    local HomePresets = require("modules/library/home/presets")
    local PresetStore = require("config/preset_store")
    local settings = HomePresets.defaultHomePage()
    local active_preset
    if simple == true then
        settings.title = "Simple"
        settings.rows.order = { "datetime", "featured", "stats_triplet", "strip" }
        settings.rows.enabled = {
            datetime = true,
            featured = true,
            stats_triplet = true,
            strip = true,
        }
        settings.modules.featured.show_description = true
        settings.modules.featured.show_status_bar = false
        settings.modules.strip.count = 4
        settings.modules.strip.two_rows = false
        settings.modules.strip.default_source = { kind = "recent" }
        settings.modules.strip.controls.enabled = true
    else
        for _i, preset in ipairs(HomePresets.getBuiltinPresets()) do
            if preset.name == preset_name then
                HomePresets.applyHomePagePreset(settings, preset)
                active_preset = preset.name
                break
            end
        end
        if not active_preset then return false, "unknown Home preset: " .. tostring(preset_name) end
    end
    settings.active_preset = active_preset
    PresetStore.saveSettings("home", settings)
    PresetStore.setActivePreset("home", active_preset)
    local Home = select(1, active_home_menu())
    if Home and type(Home.closeAll) == "function" then Home.closeAll() end
    local open_tab = zen_state("navbar_open_tab")
    if type(open_tab) ~= "function" or open_tab("home") ~= true then
        return false, "Home navbar callback unavailable"
    end
    return true
end

local function set_library_display_mode(mode)
    local allowed = {
        mosaic_image = true,
        list_image_meta = true,
    }
    if not allowed[mode] then return false, "unsupported display mode" end
    local FileManager = require("apps/filemanager/filemanager")
    local fm = FileManager.instance
    if not (fm and type(fm.onSetDisplayMode) == "function") then
        return false, "file manager display mode callback unavailable"
    end
    local ok, err = pcall(fm.onSetDisplayMode, fm, mode)
    if not ok then return false, tostring(err) end
    local open_tab = zen_state("navbar_open_tab")
    if type(open_tab) == "function" then pcall(open_tab, "books") end
    return true
end

local function set_showcase_library_order(paths)
    if type(paths) ~= "table" or #paths == 0 then
        return false, "showcase library order is empty"
    end
    local FileManager = require("apps/filemanager/filemanager")
    local chooser = FileManager.instance and FileManager.instance.file_chooser
    if not (chooser and type(chooser.switchItemTable) == "function") then
        return false, "file chooser item callback unavailable"
    end
    local items_by_path = {}
    for _i, item in ipairs(chooser.item_table or {}) do
        local path = item.path or item.file
        if path then items_by_path[path] = item end
    end
    local ordered = {}
    local included = {}
    for _i, path in ipairs(paths) do
        if type(path) ~= "string" or path == "" then
            return false, "invalid showcase library path"
        end
        local item = items_by_path[path]
        if not item then return false, "showcase library item unavailable: " .. path end
        ordered[#ordered + 1] = item
        included[path] = true
    end
    for _i, item in ipairs(chooser.item_table or {}) do
        local path = item.path or item.file
        if not included[path] then ordered[#ordered + 1] = item end
    end
    chooser:switchItemTable(nil, ordered, 1)
    return true
end

local function open_file_context(path)
    local FileManager = require("apps/filemanager/filemanager")
    local chooser = FileManager.instance and FileManager.instance.file_chooser
    if not (chooser and type(chooser.showFileDialog) == "function") then
        return false, "file chooser context callback unavailable"
    end
    for _i, item in ipairs(chooser.item_table or {}) do
        if (item.path or item.file) == path then
            chooser:showFileDialog(item)
            return true
        end
    end
    return false, "context book is not in the current file chooser"
end

local function set_showcase_orientation(orientation)
    if orientation ~= "portrait" and orientation ~= "landscape" then
        return false, "unsupported showcase orientation"
    end
    local Screen = require("device").screen
    local want_landscape = orientation == "landscape"
    if (Screen:getWidth() > Screen:getHeight()) ~= want_landscape then
        local current = tonumber(Screen:getRotationMode()) or Screen.DEVICE_ROTATED_UPRIGHT
        local target = current % 2 == 0
            and Screen.DEVICE_ROTATED_CLOCKWISE or Screen.DEVICE_ROTATED_UPRIGHT
        local FileManager = require("apps/filemanager/filemanager")
        local fm = FileManager.instance
        if fm and type(fm.onSetRotationMode) == "function" then
            fm:onSetRotationMode(target)
        else
            Screen:setRotationMode(target)
            UIManager:onRotation()
        end
    end
    if (Screen:getWidth() > Screen:getHeight()) ~= want_landscape then
        return false, "showcase orientation did not change"
    end
    return true
end

local function metadata_showcase_state()
    local editor = metadata_showcase_editor
    if not editor then return nil end
    local fields = {}
    for _i, item in ipairs(editor.item_table or {}) do
        fields[#fields + 1] = item.text
    end
    local Screen = require("device").screen
    return {
        file = editor.file,
        dirty = editor:isDirty(),
        title = editor.draft and editor.draft.title,
        authors = editor.draft and editor.draft.authors,
        edition_summary = editor.edition_summary,
        hardcover_text = editor:_hardcoverText(),
        open_with_text = editor._open_with_button and editor._open_with_button.text,
        restore_text = editor._restore_button and editor._restore_button.text,
        hardcover_filled = editor._hardcover_button
            and editor._hardcover_button._zen_filled == true,
        has_current_cover = editor.current_cover ~= nil,
        has_pending_cover = editor:getPendingCover() ~= nil,
        title_action = editor.title_bar and editor.title_bar.action
            and editor.title_bar.action.text or nil,
        title_action_zen = editor.title_bar and editor.title_bar.action
            and editor.title_bar.action.zen_button == true,
        title_action_font_size = editor.title_bar and editor.title_bar.action
            and editor.title_bar.action.text_font_size or nil,
        fields = fields,
        page_count = editor.page_num,
        width = Screen:getWidth(),
        height = Screen:getHeight(),
    }
end

-- spec/fixtures; zen_driver.launch sets the path.
local function fixture(name)
    return os.getenv("ZEN_UI_FIXTURES") .. "/" .. name
end

local function show_metadata_editor_fixture(options)
    if type(options) ~= "table" then options = { orientation = options } end
    reset_showcase_ui("general")
    local ok_orientation, err = set_showcase_orientation(options.orientation)
    if not ok_orientation then return false, err end
    local file = options.file or "/fixture/The Strength of the Few.epub"
    local metadata, current_cover
    if options.file then
        metadata, err = require("modules/library/metadata/service").load(file)
        if not metadata then return false, err end
        local info = require("bookinfomanager"):getBookInfo(file, true)
        current_cover = info and info.cover_bb
    else
        metadata = {
            title = "The Strength of the Few",
            authors = { "James Islington" },
            language = "en",
            isbn = "9781982141197",
        }
        current_cover = require("ui/renderimage"):renderImageFile(
            fixture("library_covers.png"), false)
    end
    metadata_showcase_editor = require("modules/library/metadata_editor/screen").show{
        file = file,
        edits_embedded = true,
        can_restore = options.file == nil,
        current_cover = current_cover,
        metadata = metadata,
        on_hardcover = function() end,
        on_open_with = function() end,
        on_cover = function(editor)
            require("common/ui/zen_menu_picker"){
                title = "Cover",
                items = {
                    { text = "Discard" },
                },
                footer_buttons = {
                    { text = "Choose image" },
                    { text = "Find metadata", filled = true },
                },
                footer_buttons_under_header = true,
                hide_header_divider = true,
                header_height = editor:getCoverComparisonHeight(),
                paint_header = function(bb, x, y, width, height)
                    editor:paintCoverComparison(bb, x, y, width, height)
                end,
                on_select = function() end,
            }
        end,
        on_rename = function() end,
        on_save = function() end,
        on_restore = function() end,
    }
    if not options.file then
        metadata_showcase_editor:applyHardcover({
            title = "The Strength of the Few",
            authors = { "James Islington" },
            series_name = "Hierarchy",
            series_index = "2",
            genres = { "Fantasy", "Epic fantasy" },
            language = "en",
            publisher = "Orbit",
            description = "The hierarchy is changing, and the cost of power has never been higher.",
        }, "Paperback, 2024 · Orbit")
        metadata_showcase_editor:setPendingCover(
            fixture("library_list_full.png"), false)
    end
    metadata_showcase_editor.page = 1
    metadata_showcase_editor.itemnumber = 1
    metadata_showcase_editor:updateItems(nil, false)
    if metadata_showcase_editor._cover_focus then
        metadata_showcase_editor._cover_focus:onUnfocus()
    end
    UIManager:forceRePaint()
    return true
end

local function show_metadata_cover_fixture()
    local ok, err = show_metadata_editor_fixture("portrait")
    if not ok then return false, err end
    metadata_showcase_editor:_editCover()
    UIManager:forceRePaint()
    return true
end

local function show_metadata_picker_fixture()
    reset_showcase_ui("general")
    local ok_orientation, err = set_showcase_orientation("portrait")
    if not ok_orientation then return false, err end
    if not install_showcase_picker_tracker() then
        return false, "showcase picker unavailable"
    end
    require("common/ui/zen_menu_picker"){
        title = "Choose an edition",
        rows_per_page = 5,
        items = {
            {
                text = "Search again",
                secondary_text = "The Strength of the Few · James Islington",
            },
            {
                text = "Hardcover, 2025",
                secondary_text = "Orbit · English · 720 pages",
                image_file = fixture("library_covers.png"),
            },
            {
                text = "Paperback, 2026",
                secondary_text = "Orbit · English · 736 pages",
                image_file = fixture("library_list_full.png"),
            },
        },
        on_select = function() end,
    }
    UIManager:forceRePaint()
    return true
end

local quickstart_screen

local function open_quickstart()
    local PluginLoader = require("pluginloader")
    local plugin = PluginLoader:getPluginInstance("zenos")
        or PluginLoader:getPluginInstance("zen_ui")
    if not plugin then return false, "ZenOS plugin unavailable" end
    local ok_screen, QuickstartScreen = pcall(
        require, "modules/onboarding/screen")
    local ok_pages, QuickstartPages = pcall(
        require, "modules/onboarding/pages")
    if not ok_screen or not ok_pages then return false, "Quickstart modules unavailable" end
    quickstart_screen = QuickstartScreen:new{
        pages = QuickstartPages.build_install_pages({
            plugin = plugin,
            config = plugin.config,
        }),
        on_close = function() quickstart_screen = nil end,
    }
    UIManager:show(quickstart_screen)
    return true
end

-- The guide a fresh install opens on its own.
local function shown_quickstart()
    for index = #UIManager._window_stack, 1, -1 do
        local widget = UIManager._window_stack[index].widget
        if type(widget) == "table" and widget.pages and widget._nextPage then return widget end
    end
end

-- Drives the open setup guide and reports its current page and embedded font controls.
local function quickstart_action(params)
    local screen = quickstart_screen or shown_quickstart()
    if not screen then return { ok = false, error = "quickstart not open" } end
    local Geom = require("ui/geometry")
    local embedded = screen[1]
    local function gesture(kind, x, direction)
        local slider = embedded.slider.dimen
        return screen:handleEvent(Event:new("Gesture", { ges = kind, direction = direction,
            pos = Geom:new{ x = slider.x + x, y = slider.y + math.floor(slider.h / 2), w = 0, h = 0 } }))
    end
    local action = params.action
    local menu, spin_range
    local function top_widget()
        return UIManager._window_stack[#UIManager._window_stack].widget
    end
    if action == "page" then
        for index, page in ipairs(screen.pages) do
            if page.title == params.title then screen:setPage(index) end
        end
    elseif action == "more" then
        (params.row == "family" and embedded.family_more or embedded.size_more).callback()
        local dialog = top_widget()
        menu = {}
        for _i, row in ipairs(dialog.buttons) do menu[#menu + 1] = row[1].text end
        for _i, row in ipairs(dialog.buttons) do
            if row[1].text == params.item then
                row[1].callback()
                break
            end
        end
        if params.value then
            local spin = top_widget()
            spin_range = { min = spin.value_min, max = spin.value_max, step = spin.value_step }
            spin.value = params.value
            spin:callback()
            UIManager:close(spin)
        end
    elseif action == "choose" then
        screen._selections[screen._page_idx] = { [params.id] = true }
    elseif action == "next" then
        screen:_nextPage()
    elseif action == "step" then
        for _i = 1, math.abs(params.count) do embedded:step(params.count > 0 and 1 or -1) end
    elseif action == "tap_slider" then
        gesture("tap", math.floor(embedded.slider.dimen.w * params.fraction))
    elseif action == "drag_slider" then
        local knob = embedded.slider:_knobAbsX() - embedded.slider.dimen.x
        gesture("pan", knob, "east")
        gesture("pan", math.floor(embedded.slider.dimen.w * params.fraction), "east")
        if params.release ~= false then
            gesture("pan_release", math.floor(embedded.slider.dimen.w * params.fraction))
        end
    elseif action == "family" then
        embedded.family_button.callback()
        for _i, row in ipairs(top_widget().buttons) do
            if row[1].text:gsub("^✓ ", "") == params.name then
                row[1].callback()
                break
            end
        end
    elseif action == "close" then
        screen:onClose()
        return { ok = true }
    end
    UIManager:forceRePaint()
    if not (quickstart_screen or shown_quickstart()) then return { ok = true, closed = true } end
    local page = screen.pages[screen._page_idx]
    local result = { ok = true, title = page.title, selection = screen._selections[screen._page_idx], menu = menu,
        spin = spin_range,
        screen = { x = 0, y = 0, w = require("device").screen:getWidth(), h = require("device").screen:getHeight() } }
    embedded = screen[1]
    if embedded and embedded.size then
        local preview = embedded[1][1][1][1][1]
        local label = preview.text and preview or preview[1][1]
        local box, slider = embedded[1][1].dimen, embedded.slider.dimen
        result.size, result.number = embedded.size.value, embedded.number.text
        result.family = embedded.family and embedded.family.value
        result.preview_text, result.preview_px = label.text, label.face.size
        result.preview_font = label.face.realname
        result.preview_rows = preview.text and preview.lines_per_page or #preview
        result.box = { x = box.x, y = box.y, w = box.w, h = box.h }
        result.slider = { x = slider.x, y = slider.y, w = slider.w, h = slider.h }
        result.bounds = { x = embedded.dimen.x, y = embedded.dimen.y, w = embedded.dimen.w, h = embedded.dimen.h }
        result.pending = embedded._pending == true
    end
    return result
end

local function show_network_switcher_fixture(names)
    if type(names) ~= "table" or #names < 2 then
        return false, "network switcher fixture needs Wi-Fi names"
    end
    local Device = require("device")
    local NetworkMgr = require("ui/network/manager")
    local networks = {}
    local states = {
        { connected = true, password = "fixture-password", flags = "WPA2", signal_quality = 96 },
        { password = "fixture-password", flags = "WPA2", signal_quality = 86 },
        { flags = "WPA2", signal_quality = 76 },
        { flags = "", signal_quality = 64 },
        { flags = "WPA2", signal_quality = 52 },
        { flags = "SAE", signal_quality = 41 },
    }
    for index, name in ipairs(names) do
        if type(name) ~= "string" or name == "" then
            return false, "network switcher fixture has an invalid Wi-Fi name"
        end
        local state = states[index] or states[#states]
        networks[#networks + 1] = {
            connected = state.connected,
            flags = state.flags,
            password = state.password,
            signal_quality = state.signal_quality,
            ssid = name,
        }
    end

    local original_has_wifi_manager = Device.hasWifiManager
    local original_get_network_list = NetworkMgr.getNetworkList
    local original_is_wifi_on = NetworkMgr.isWifiOn
    local original_is_connected = NetworkMgr.isConnected
    local restore
    restore = function()
        Device.hasWifiManager = original_has_wifi_manager
        NetworkMgr.getNetworkList = original_get_network_list
        NetworkMgr.isWifiOn = original_is_wifi_on
        NetworkMgr.isConnected = original_is_connected
        if switcher_showcase_restore == restore then switcher_showcase_restore = nil end
    end
    switcher_showcase_restore = restore
    Device.hasWifiManager = function() return true end
    NetworkMgr.isWifiOn = function() return true end
    NetworkMgr.isConnected = function() return false end
    NetworkMgr.getNetworkList = function()
        restore()
        return networks
    end

    local ok_open, opened = pcall(function()
        return require("modules/interface/network/switcher").open(nil, false, get_zen_plugin())
    end)
    if not ok_open or opened ~= true then
        restore()
        return false, tostring(opened)
    end
    return true
end

local function show_bluetooth_switcher_fixture(names)
    if type(names) ~= "table" or #names < 2 then
        return false, "Bluetooth switcher fixture needs device names"
    end
    local states = {
        { connected = true, paired = true, rssi = -38 },
        { paired = true, rssi = -49 },
        { paired = true, rssi = -60 },
        { rssi = -68 },
        { rssi = -75 },
        { rssi = -84 },
    }
    local devices = {}
    for index, name in ipairs(names) do
        if type(name) ~= "string" or name == "" then
            return false, "Bluetooth switcher fixture has an invalid device name"
        end
        local state = states[index] or states[#states]
        devices[#devices + 1] = {
            address = string.format("02:00:00:00:00:%02X", index),
            name = name, connected = state.connected, paired = state.paired,
            rssi = state.rssi,
        }
    end

    local Kindle = require("modules/interface/bluetooth/adapters/kindle")
    local Bluetooth = require("modules/interface/bluetooth/bluetooth")
    local original_is_supported = Kindle.isSupported
    local original_new = Kindle.new
    local original_is_enabled = Bluetooth.isEnabled
    local restore
    restore = function()
        Kindle.isSupported = original_is_supported
        Kindle.new = original_new
        Bluetooth.isEnabled = original_is_enabled
        if switcher_showcase_restore == restore then switcher_showcase_restore = nil end
    end
    switcher_showcase_restore = restore
    Kindle.isSupported = function() return true end
    Kindle.new = function()
        return {
            id = "kindle",
            getDeviceList = function() return devices end,
            scan = function(done) restore(); done(true) end,
            close = function() end,
        }
    end
    Bluetooth.isEnabled = function() return true end

    local ok_open, opened = pcall(function()
        return require("modules/interface/bluetooth/switcher").open(nil, false, get_zen_plugin())
    end)
    if not ok_open or opened ~= true then
        restore()
        return false, tostring(opened)
    end
    return true
end

local function switcher_fixture_state(name)
    local stack = UIManager._window_stack or {}
    for index = #stack, 1, -1 do
        local menu = stack[index] and stack[index].widget
        if menu and menu.name == name then
            local labels = {}
            for _i, item in ipairs(menu.item_table or {}) do
                labels[#labels + 1] = item.text
            end
            return {
                labels = labels,
                open = true,
                status_visible = menu.title_bar and menu.title_bar.status_widget ~= nil,
            }
        end
    end
    return { labels = {}, open = false, status_visible = false }
end

local function union_bounds(first, second)
    if not first then return second end
    if not second then return first end
    local x = math.min(first.x, second.x)
    local y = math.min(first.y, second.y)
    local right = math.max(first.x + first.w, second.x + second.w)
    local bottom = math.max(first.y + first.h, second.y + second.h)
    return { x = x, y = y, w = right - x, h = bottom - y }
end

local function showcase_bounds(target, label)
    if target == "navbar" then
        local stack = UIManager._window_stack or {}
        for index = #stack, 1, -1 do
            local navbar = find_descendant(stack[index].widget, function(widget)
                return type(widget.onTapNavBar) == "function" and widget.dimen ~= nil
            end)
            if navbar then return dimen_bounds(navbar.dimen) end
        end
        return nil, "navbar bounds unavailable"
    end
    if target == "panel_button" then
        local FileManager = require("apps/filemanager/filemanager")
        local menu = FileManager.instance and FileManager.instance.menu
        local touch_menu = menu and menu.menu_container and menu.menu_container[1]
        local refs = touch_menu and touch_menu._zen_panel_refs
        local wanted_id = label == "Zen" and "zen"
            or label == "Lockdown" and "lockdown" or nil
        for _i, button in ipairs(refs and refs.buttons or {}) do
            if button.id == wanted_id then
                local bounds = dimen_bounds(button.widget and button.widget.dimen)
                local label_widget = find_descendant(touch_menu, function(widget)
                    return widget.text == label and widget.dimen ~= nil
                end)
                return union_bounds(bounds, dimen_bounds(label_widget and label_widget.dimen))
            end
        end
        return nil, "panel button bounds unavailable"
    end
    return nil, "unknown showcase bounds target"
end

local function screenshot(output)
    local ok, Device = pcall(require, "device")
    local screen = ok and Device and Device.screen
    if not (screen and screen.shot) then return { ok = false, error = "screen capture unavailable" } end
    if not screen.night_mode then return { ok = (pcall(screen.shot, screen, output)) } end
    -- KOReader's own shot inverts night mode only after v2026.03; this is the same code.
    local inverted = screen.bb:copy():invert()
    local saved = pcall(inverted.writePNG, inverted, output, screen.device:hasBGRFrameBuffer())
    inverted:free()
    return { ok = saved }
end

return {
    activate_home_target = activate_home_target,
    active_arrange_widget = active_arrange_widget,
    brand_migration_state = brand_migration_state,
    collect_texts = collect_texts,
    configure_showcase = configure_showcase,
    configure_showcase_navbar = configure_showcase_navbar,
    cover_cache_comparison = cover_cache_comparison,
    customize_reader_footer = customize_reader_footer,
    dimen_bounds = dimen_bounds,
    enable_legacy_plugin = enable_legacy_plugin,
    ensure_reader_chapter_time = ensure_reader_chapter_time,
    ensure_reader_status_fonts = ensure_reader_status_fonts,
    file_chooser_cover_state = file_chooser_cover_state,
    file_chooser_items = file_chooser_items,
    filemanager_status_height = filemanager_status_height,
    filemanager_status_y = filemanager_status_y,
    find_descendant = find_descendant,
    find_by_id = find_by_id,
    collect_ids = collect_ids,
    id_bounds = id_bounds,
    screen_ids = screen_ids,
    find_settings_row_style = find_settings_row_style,
    find_upvalue = find_upvalue,
    focus_position = focus_position,
    get_zen_plugin = get_zen_plugin,
    goto_reader_page = goto_reader_page,
    has_focus_feedback = has_focus_feedback,
    home_state = home_state,
    reset_text_rects = function()
        for text in pairs(painted_text_rects) do painted_text_rects[text] = nil end
    end,
    is_arrange_widget = is_arrange_widget,
    is_focus_target = is_focus_target,
    is_keyboard_focused = is_keyboard_focused,
    legacy_plugin_manager_state = legacy_plugin_manager_state,
    metadata_showcase_state = metadata_showcase_state,
    navbar_state = navbar_state,
    open_book = open_book,
    open_file_context = open_file_context,
    open_quickstart = open_quickstart,
    quickstart_action = quickstart_action,
    reader_state = reader_state,
    reset_showcase_ui = reset_showcase_ui,
    screenshot = screenshot,
    set_library_display_mode = set_library_display_mode,
    set_showcase_library_order = set_showcase_library_order,
    settings_row_alignment = settings_row_alignment,
    settings_row_standard = settings_row_standard,
    show_bluetooth_switcher_fixture = show_bluetooth_switcher_fixture,
    show_lockdown_control = show_lockdown_control,
    show_metadata_cover_fixture = show_metadata_cover_fixture,
    show_metadata_editor_fixture = show_metadata_editor_fixture,
    show_metadata_picker_fixture = show_metadata_picker_fixture,
    show_minimal_controls = show_minimal_controls,
    show_split_light_sliders = show_split_light_sliders,
    show_stock_menu = show_stock_menu,
    show_full_koreader_menu = show_full_koreader_menu,
    show_network_switcher_fixture = show_network_switcher_fixture,
    showcase_bounds = showcase_bounds,
    showcase_home = showcase_home,
    showcase_navbar_state = showcase_navbar_state,
    switcher_fixture_state = switcher_fixture_state,
    tap_file_chooser_item = tap_file_chooser_item,
    tap_navbar_tab = tap_navbar_tab,
    visible_ui = visible_ui,
    widget_height = widget_height,
    widget_y = widget_y,
    showcase_picker = function() return showcase_picker end, -- reassigned, so read it live
    unknown = function() return { ok = false, error = "unknown command" } end,
}
