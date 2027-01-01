-- settings/sections/reader.lua
-- Reader settings items for ZenOS.
-- Receives ctx: { plugin, config, save_and_apply }

local _ = require("gettext")
local T = require("ffi/util").template
local UIManager = require("ui/uimanager")
local getFullRefreshMode = require("common/ui/refresh")
local dispatch_action = require("common/dispatch_action")
local utils = require("modules/settings/zen_settings_utils")
local constants = require("common/constants")
local PresetStore = require("config/preset_store")
local ReaderThemes = require("common/reader_themes")
local HighlightColors = require("modules/reader/highlight_colors")
local ThemePreview = require("common/ui/theme_preview")
local Blitbuffer = require("ffi/blitbuffer")
local CenterContainer = require("ui/widget/container/centercontainer")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local Font = require("ui/font")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local LeftContainer = require("ui/widget/container/leftcontainer")
local LineWidget = require("ui/widget/linewidget")
local OverlapGroup = require("ui/widget/overlapgroup")
local RightContainer = require("ui/widget/container/rightcontainer")
local icons = require("common/inline_icon_map")
local IconItem = require("common/ui/icon_menu_item")
local Screen = require("device").screen
local Size = require("ui/size")
local ColorTextWidget = require("common/ui/color_text_widget")
local TextWidget = require("ui/widget/textwidget")
local Bluetooth = require("modules/menu/bluetooth/bluetooth")
local BottomSwipe = require("common/reader_bottom_swipe")

local M = {}

function M.build(ctx)
    local config = ctx.config
    local plugin = ctx.plugin
    local save_and_apply = ctx.save_and_apply

    local function make_enable_feature_item(feature, text)
        return utils.make_enable_feature_item(feature, text, config, save_and_apply)
    end

    -- Returns true if a plugin is loaded in the active UI or PluginLoader; a list matches any slot.
    local function hasPlugin(slot)
        if type(slot) == "table" then
            for _i, name in ipairs(slot) do
                if hasPlugin(name) then return true end
            end
            return false
        end
        local ok_f, FM = pcall(require, "apps/filemanager/filemanager")
        local ok_r, RU = pcall(require, "apps/reader/readerui")
        local ui = (ok_f and FM.instance) or (ok_r and RU.instance)
        if ui and ui[slot] ~= nil then return true end
        local ok_l, loader = pcall(require, "pluginloader")
        return ok_l and type(loader.loaded_plugins) == "table"
            and loader.loaded_plugins[slot] ~= nil
    end

    local function make_lookup_plugin_item(slot, setting, text, help_text)
        return {
            text = text,
            help_text = help_text,
            show_func = function() return hasPlugin(slot) end,
            checked_func = function()
                return type(config.highlight_lookup) == "table"
                    and config.highlight_lookup[setting] ~= false
            end,
            callback = function()
                if type(config.highlight_lookup) ~= "table" then
                    config.highlight_lookup = {}
                end
                config.highlight_lookup[setting] =
                    config.highlight_lookup[setting] == false
                plugin:saveConfig()
            end,
        }
    end

    local function make_other_items_item(section, help_text)
        return {
            text = _("Show other items"),
            help_text = help_text,
            checked_func = function()
                return type(config[section]) == "table" and config[section].allow_unknown_items == true
            end,
            callback = function()
                if type(config[section]) ~= "table" then config[section] = {} end
                config[section].allow_unknown_items = config[section].allow_unknown_items ~= true
                plugin:saveConfig()
            end,
        }
    end

    local function highlight_settings()
        if type(config.highlight_lookup) ~= "table" then config.highlight_lookup = {} end
        if type(config.highlight_lookup.color_names) ~= "table" then
            config.highlight_lookup.color_names = {}
        end
        if type(config.highlight_lookup.color_codes) ~= "table" then
            config.highlight_lookup.color_codes = {}
        end
        return config.highlight_lookup
    end

    local function save_highlights()
        plugin:saveConfig()
        require("modules/reader/patches/highlight_names")(plugin)
        local ok, ReaderUI = pcall(require, "apps/reader/readerui")
        local reader = ok and ReaderUI.instance
        if reader and reader.view and type(reader.view.resetHighlightBoxesCache) == "function" then
            reader.view:resetHighlightBoxesCache()
            UIManager:setDirty(reader, "ui")
        end
    end

    local function show_color_dialog(title, color, callback, touchmenu_instance)
        local ColorWheelWidget = require("common/ui/color_wheel_widget")
        UIManager:show(ColorWheelWidget:new{
            title_text = title,
            hex = color,
            invert_in_night_mode = true,
            callback = function(hex)
                hex = ReaderThemes.normalizeColor(hex)
                if not hex then return end
                callback(hex)
                if touchmenu_instance then touchmenu_instance:updateItems() end
                UIManager:setDirty(nil, "ui")
            end,
            cancel_callback = function() UIManager:setDirty(nil, "ui") end,
        }, getFullRefreshMode())
    end

    local function default_color()
        return G_reader_settings:readSetting("highlight_color")
            or (Screen:isColorEnabled() and "yellow" or "gray")
    end

    local function set_default_color(color_name)
        G_reader_settings:saveSetting("highlight_color", color_name)
        local reader = require("apps/reader/readerui").instance
        if reader and reader.highlight then
            reader.view.highlight.saved_color = color_name
            if reader.highlight.setSelectionColor then reader.highlight:setSelectionColor() end
        end
    end

    local build_color_items

    -- Swap the open Colors list for a rebuilt one.
    local function refresh_colors(touchmenu_instance)
        local current = touchmenu_instance.item_table
        local fresh = build_color_items()
        fresh._zen_title, fresh._zen_page = current._zen_title, current._zen_page
        touchmenu_instance.item_table = fresh
    end

    local function color_slot_item(color_name)
        local default_name = HighlightColors.defaultName(color_name)
        local default_hex = HighlightColors.defaultHex(color_name)
        local function display_name()
            return highlight_settings().color_names[color_name] or default_name
        end
        local function display_color()
            return highlight_settings().color_codes[color_name] or default_hex
        end
        return {
            text_func = display_name,
            sub_item_table = {
                {
                    text_func = function() return _("Name") .. ": " .. display_name() end,
                    keep_menu_open = true,
                    callback = function(touchmenu_instance)
                        local InputDialog = require("ui/widget/inputdialog")
                        local dlg
                        dlg = InputDialog:new{
                            title = default_name,
                            input = highlight_settings().color_names[color_name] or "",
                            input_hint = default_name,
                            buttons = {{
                                {
                                    text = _("Cancel"),
                                    id = "close",
                                    callback = function() UIManager:close(dlg) end,
                                },
                                {
                                    text = _("Set"),
                                    is_enter_default = true,
                                    callback = function()
                                        local name = dlg:getInputText()
                                        name = type(name) == "string"
                                            and name:match("^%s*(.-)%s*$") or ""
                                        if name == "" or name == default_name then name = nil end
                                        local names = highlight_settings().color_names
                                        if names[color_name] == name then
                                            UIManager:close(dlg)
                                            return
                                        end
                                        names[color_name] = name
                                        UIManager:close(dlg)
                                        save_highlights()
                                        if touchmenu_instance then touchmenu_instance:updateItems() end
                                    end,
                                },
                            }},
                        }
                        UIManager:show(dlg)
                        dlg:onShowKeyboard()
                    end,
                },
                {
                    text_func = function() return _("Color") .. ": " .. display_color() end,
                    keep_menu_open = true,
                    callback = function(touchmenu_instance)
                        show_color_dialog(T(_("Highlight color: %1"), display_name()), display_color(),
                            function(hex)
                                local codes = highlight_settings().color_codes
                                local custom = hex == default_hex and nil or hex
                                if codes[color_name] == custom then return end
                                codes[color_name] = custom
                                save_highlights()
                            end, touchmenu_instance)
                    end,
                },
                {
                    text = _("Set as default"),
                    radio = true,
                    checked_func = function() return color_name == default_color() end,
                    callback = function() set_default_color(color_name) end,
                },
                {
                    text = _("Delete"),
                    keep_menu_open = true,
                    enabled_func = function()
                        return #HighlightColors.keys(highlight_settings()) > 1
                    end,
                    callback = function(touchmenu_instance)
                        local ConfirmBox = require("ui/widget/confirmbox")
                        UIManager:show(ConfirmBox:new{
                            text = T(_("Delete highlight color %1?"), display_name()),
                            ok_text = _("Delete"),
                            ok_callback = function()
                                local settings = highlight_settings()
                                if not HighlightColors.remove(settings, color_name) then return end
                                if default_color() == color_name then
                                    set_default_color(HighlightColors.keys(settings)[1])
                                end
                                save_highlights()
                                touchmenu_instance:backToUpperMenu()
                            end,
                        })
                    end,
                },
            },
        }
    end

    function build_color_items()
        local settings = highlight_settings()
        local color_items = { needs_refresh = true, refresh_func = build_color_items }
        for _i, color_name in ipairs(HighlightColors.keys(settings)) do
            color_items[#color_items + 1] = color_slot_item(color_name)
        end
        color_items[#color_items + 1] = {
            text = _("Add color"),
            keep_menu_open = true,
            callback = function(touchmenu_instance)
                show_color_dialog(_("New highlight color"), "#ffff33", function(hex)
                    HighlightColors.add(highlight_settings(), hex)
                    save_highlights()
                    refresh_colors(touchmenu_instance)
                end, touchmenu_instance)
            end,
        }
        color_items[#color_items + 1] = {
            text = _("Reset colors and names"),
            keep_menu_open = true,
            enabled_func = function()
                if settings.color_slots ~= nil then return true end
                for _i, color in ipairs(HighlightColors.builtin()) do
                    if settings.color_names[color.key] or settings.color_codes[color.key] then
                        return true
                    end
                end
                return false
            end,
            callback = function(touchmenu_instance)
                settings.color_slots = nil
                for _i, color in ipairs(HighlightColors.builtin()) do
                    settings.color_names[color.key] = nil
                    settings.color_codes[color.key] = nil
                end
                -- Custom slots are hidden now; don't leave the default on one.
                if HighlightColors.customNumber(default_color()) then
                    set_default_color(Screen:isColorEnabled() and "yellow" or "gray")
                end
                save_highlights()
                if touchmenu_instance then
                    refresh_colors(touchmenu_instance)
                    touchmenu_instance:updateItems()
                end
            end,
        }
        return color_items
    end

    local function make_highlight_items()
        local items = {
            {
                text = _("Menu items"),
                _zen_settings_submenu = true,
                keep_menu_open = true,
                callback = function()
                    local MenuItems = require("modules/reader/highlight_menu_items")
                    local settings = highlight_settings()
                    settings.submenu_enabled = settings.submenu_enabled or {}
                    local labels, sort_items = MenuItems.labels(), {}
                    for _i, id in ipairs(MenuItems.getOrder(settings)) do
                        local item_id = id
                        sort_items[#sort_items + 1] = {
                            text = labels[item_id], orig_item = item_id,
                            checked_func = function() return MenuItems.isEnabled(settings, item_id) end,
                            callback = function()
                                settings.submenu_enabled[item_id] = not MenuItems.isEnabled(settings, item_id)
                                plugin:saveConfig()
                            end,
                        }
                    end
                    require("common/ui/zen_arrange_list").show{
                        title = _("Highlight menu"), plugin = plugin, item_table = sort_items,
                        callback = function()
                            local order = {}
                            for _i, item in ipairs(sort_items) do order[#order + 1] = item.orig_item end
                            settings.submenu_order = order
                            plugin:saveConfig()
                        end,
                    }
                end,
            },
            {
                text = _("Show labels"),
                checked_func = function() return highlight_settings().show_labels == true end,
                callback = function()
                    local settings = highlight_settings()
                    settings.show_labels = settings.show_labels ~= true
                    plugin:saveConfig()
                end,
            },
            make_other_items_item("highlight_lookup",
                _("Show other KOReader and plugin highlight menu options behind the More button.")),
            {
                text = _("Invert colors in night mode"),
                checked_func = function()
                    return G_reader_settings:isTrue("highlight_selection_invert_highlight_color")
                end,
                callback = function()
                    local key = "highlight_selection_invert_highlight_color"
                    G_reader_settings:saveSetting(key, not G_reader_settings:isTrue(key))
                    save_highlights()
                end,
            },
            {
                text = _("Choose color when highlighting"),
                checked_func = function() return highlight_settings().choose_color == true end,
                callback = function()
                    local settings = highlight_settings()
                    settings.choose_color = settings.choose_color ~= true
                    plugin:saveConfig()
                end,
            },
            {
                text = _("Colors"),
                sub_item_table_func = build_color_items,
            },
        }
        return items
    end

    local items, appearance_items = {}, {}
    items[#items + 1] = IconItem.decorate({
        text = _("Appearance"),
        sub_item_table = appearance_items,
    }, icons.navbar_styling)

    -- -------------------------------------------------------------------------
    -- Top status bar
    -- -------------------------------------------------------------------------

    -- Items available in each slot (excludes dynamic fillers / external content)
    local header_all_items = {
        { key = "time",        text = _("Time")          },
        { key = "battery",     text = _("Battery")       },
        { key = "battery_icon", text = _("Battery icon") },
        { key = "battery_percent", text = _("Battery percentage") },
        { key = "incognito",   text = _("Incognito")     },
        { key = "wifi",        text = _("Wi-Fi")         },
        { key = "bluetooth",   text = _("Bluetooth"), available = Bluetooth.isAvailable },
        { key = "frontlight",  text = _("Brightness")    },
        { key = "ram",         text = _("RAM usage")     },
        { key = "disk",        text = _("Disk space")    },
        { key = "custom_text", text = _("Custom text")   },
        { key = "book_title",  text = _("Book title")    },
        { key = "author",      text = _("Author")        },
        { key = "chapter",     text = _("Chapter")       },
        { key = "progress_percent", text = _("Progress %") },
        { key = "current_page",     text = _("Current page") },
        { key = "total_pages",      text = _("Total pages") },
        { key = "page_progress",    text = _("Current / total pages") },
        { key = "pin",              text = _("Pin") },
    }
    do
        local available = {}
        for _i, item in ipairs(header_all_items) do
            if not item.available or item.available() then table.insert(available, item) end
        end
        header_all_items = available
    end

    local HEADER_CANONICAL = {
        left   = { "time", "custom_text" },
        center = { "time" },
        right  = {
            "progress_percent", "current_page", "total_pages", "page_progress",
            "custom_text", "frontlight", "incognito", "bluetooth", "wifi", "battery",
            "battery_icon", "battery_percent", "pin",
        },
    }

    local function save_clock() save_and_apply("reader_top_status_bar") end

    local function make_custom_text_items()
        return {
            {
                text_func = function()
                    local name = type(config.reader_top_status_bar) == "table"
                        and config.reader_top_status_bar.custom_text or ""
                    local Device = require("device")
                    if name == nil or name == "" then name = Device.model or "" end
                    return _("Custom text") .. ": " .. name
                end,
                keep_menu_open = true,
                callback = function(touchmenu_instance)
                    local InputDialog = require("ui/widget/inputdialog")
                    local Device = require("device")
                    local dlg
                    dlg = InputDialog:new{
                        title = _("Custom text"),
                        input = type(config.reader_top_status_bar) == "table"
                            and config.reader_top_status_bar.custom_text or "",
                        hint = Device.model or "",
                        buttons = {{
                            {
                                text = _("Cancel"),
                                id = "close",
                                callback = function() UIManager:close(dlg) end,
                            },
                            {
                                text = _("Set"),
                                is_enter_default = true,
                                callback = function()
                                    if type(config.reader_top_status_bar) ~= "table" then
                                        config.reader_top_status_bar = {}
                                    end
                                    config.reader_top_status_bar.custom_text = dlg:getInputText()
                                    UIManager:close(dlg)
                                    save_clock()
                                    if touchmenu_instance then touchmenu_instance:updateItems() end
                                end,
                            },
                        }},
                    }
                    UIManager:show(dlg)
                    dlg:onShowKeyboard()
                end,
            },
        }
    end

    local function make_header_toggle_items(text, setting)
        return {
            {
                text = text,
                checked_func = function()
                    return type(config.reader_top_status_bar) == "table"
                        and config.reader_top_status_bar[setting] == true
                end,
                callback = function()
                    if type(config.reader_top_status_bar) ~= "table" then
                        config.reader_top_status_bar = {}
                    end
                    config.reader_top_status_bar[setting] = config.reader_top_status_bar[setting] ~= true
                    save_clock()
                end,
            },
        }
    end

    local function make_page_options(setting, default, choices)
        local sub = {}
        for _i, choice in ipairs(choices) do
            local value = choice[1]
            table.insert(sub, {
                text = choice[2],
                radio = true,
                checked_func = function()
                    local cfg = config.reader_top_status_bar
                    return ((type(cfg) == "table" and cfg[setting]) or default) == value
                end,
                callback = function(touchmenu_instance)
                    if type(config.reader_top_status_bar) ~= "table" then config.reader_top_status_bar = {} end
                    config.reader_top_status_bar[setting] = value
                    save_clock()
                    if touchmenu_instance then touchmenu_instance:updateItems() end
                end,
            })
        end
        return sub
    end

    local function make_header_slot_items(slot_name, arrange_title)
        local order_key = slot_name .. "_order"
        local canonical = HEADER_CANONICAL[slot_name] or {}
        local canon_pos = {}
        for idx, k in ipairs(canonical) do canon_pos[k] = idx end
        local other_slots = {}
        for _i, s in ipairs({ "left", "center", "right" }) do
            if s ~= slot_name then table.insert(other_slots, s .. "_order") end
        end

        local t = {
            {
                text = _("Show separator"),
                keep_menu_open = true,
                checked_func = function()
                    if type(config.reader_top_status_bar) ~= "table" then return false end
                    return config.reader_top_status_bar[slot_name .. "_show_separator"] == true
                end,
                callback = function(touchmenu_instance)
                    if type(config.reader_top_status_bar) ~= "table" then config.reader_top_status_bar = {} end
                    local key = slot_name .. "_show_separator"
                    config.reader_top_status_bar[key] = config.reader_top_status_bar[key] ~= true
                    save_clock()
                    if touchmenu_instance then touchmenu_instance:updateItems() end
                end,
            },
            {
                text = _("Arrange"),
                keep_menu_open = true,
                separator = true,
                callback = function()
                    local SortWidget = require("ui/widget/sortwidget")
                    local lbl = {}
                    for _i, d in ipairs(header_all_items) do lbl[d.key] = d.text end
                    if type(config.reader_top_status_bar) ~= "table" then config.reader_top_status_bar = {} end
                    local cur = config.reader_top_status_bar[order_key] or {}
                    local sort_items = {}
                    for _i, key in ipairs(cur) do
                        if lbl[key] then table.insert(sort_items, { text = lbl[key], orig_item = key }) end
                    end
                    UIManager:show(SortWidget:new{
                        title = arrange_title,
                        item_table = sort_items,
                        callback = function()
                            local new_order = {}
                            for _i, item in ipairs(sort_items) do
                                table.insert(new_order, item.orig_item)
                            end
                            config.reader_top_status_bar[order_key] = new_order
                            save_clock()
                        end,
                    })
                end,
            },
        }

        for _i, def in ipairs(header_all_items) do
            local key = def.key
            local item = {
                text = def.text,
                keep_menu_open = true,
                enabled_func = function()
                    -- Disable if the key is active in another slot.
                    if type(config.reader_top_status_bar) ~= "table" then return true end
                    for _j, other in ipairs(other_slots) do
                        for _k, k in ipairs(config.reader_top_status_bar[other] or {}) do
                            if k == key then return false end
                        end
                    end
                    return true
                end,
                checked_func = function()
                    if type(config.reader_top_status_bar) ~= "table" then return false end
                    for _j, k in ipairs(config.reader_top_status_bar[order_key] or {}) do
                        if k == key then return true end
                    end
                    return false
                end,
                callback = function(touchmenu_instance)
                    if type(config.reader_top_status_bar) ~= "table" then config.reader_top_status_bar = {} end
                    local this_order = config.reader_top_status_bar[order_key] or {}
                    local found = false
                    local new_this = {}
                    for _j, k in ipairs(this_order) do
                        if k == key then found = true else table.insert(new_this, k) end
                    end
                    if found then
                        config.reader_top_status_bar[order_key] = new_this
                    else
                        -- Remove from any other slot first.
                        for _j, other in ipairs(other_slots) do
                            local new_other = {}
                            for _k, k in ipairs(config.reader_top_status_bar[other] or {}) do
                                if k ~= key then table.insert(new_other, k) end
                            end
                            config.reader_top_status_bar[other] = new_other
                        end
                        -- Insert at canonical position.
                        local new_key_pos = canon_pos[key] or math.huge
                        local insert_at = #this_order + 1
                        for idx, k in ipairs(this_order) do
                            if (canon_pos[k] or math.huge) > new_key_pos then
                                insert_at = idx
                                break
                            end
                        end
                        table.insert(this_order, insert_at, key)
                        config.reader_top_status_bar[order_key] = this_order
                    end
                    if touchmenu_instance then touchmenu_instance:updateItems() end
                    save_clock()
                end,
            }
            if key == "custom_text" then
                item.checkmark_callback = item.callback
                item.callback = nil
                item.sub_item_table = make_custom_text_items()
            elseif key == "wifi" then
                item.checkmark_callback = item.callback
                item.callback = nil
                item.sub_item_table = make_header_toggle_items(_("Hide when off"), "wifi_hide_when_off")
            elseif key == "battery" then
                item.checkmark_callback = item.callback
                item.callback = nil
                item.sub_item_table = make_header_toggle_items(_("Hide percentage"), "battery_hide_percent")
            elseif key == "page_progress" then
                item.checkmark_callback = item.callback
                item.callback = nil
                item.sub_item_table = {
                    {
                        text = _("Separator"),
                        sub_item_table = make_page_options("page_separator", "slash", {
                            { "slash", "/" }, { "of", _("of") },
                        }),
                    },
                    {
                        text = _("Total"),
                        sub_item_table = make_page_options("page_count_scope", "book", {
                            { "book", _("Book") }, { "chapter", _("Chapter") },
                        }),
                    },
                }
            end
            table.insert(t, item)
        end
        return t
    end

    table.insert(appearance_items, {
        icon_glyph = icons.settings_status,
        text = _("Top status bar"),
        checked_func = function()
            return config.features["reader_top_status_bar"] == true
        end,
        checkmark_callback = function()
            config.features["reader_top_status_bar"] =
                config.features["reader_top_status_bar"] ~= true
            save_and_apply("reader_top_status_bar")
        end,
        sub_item_table = {
            {
                text = _("Left items"),
                sub_item_table = make_header_slot_items("left", _("Arrange left items")),
            },
            {
                text = _("Center items"),
                sub_item_table = make_header_slot_items("center", _("Arrange center items")),
            },
            {
                text = _("Right items"),
                sub_item_table = make_header_slot_items("right", _("Arrange right items")),
            },
            {
                _zen_search_text = _("Font"),
                text_func = function()
                    local ok_fc, FontChooser = pcall(require, "ui/widget/fontchooser")
                    local face = type(config.reader_top_status_bar) == "table" and config.reader_top_status_bar.font_face
                    local text = (not face or face == "default") and _("default")
                        or (ok_fc and FontChooser.getFontNameText(face) or face)
                    local size = type(config.reader_top_status_bar) == "table" and config.reader_top_status_bar.font_size or 14
                    return string.format("%s %s, %s", _("Font") .. ":", text, size)
                end,
                sub_item_table = {
                    {
                        text_func = function()
                            local size = type(config.reader_top_status_bar) == "table" and config.reader_top_status_bar.font_size or 14
                            return string.format("%s %s", _("Font size") .. ":", size)
                        end,
                        keep_menu_open = true,
                        callback = function(touchmenu_instance)
                            local SpinWidget = require("ui/widget/spinwidget")
                            UIManager:show(SpinWidget:new{
                                title_text = _("Font size"),
                                value = type(config.reader_top_status_bar) == "table" and config.reader_top_status_bar.font_size or 14,
                                value_min = 8,
                                value_max = 36,
                                default_value = 14,
                                callback = function(spin)
                                    if type(config.reader_top_status_bar) ~= "table" then config.reader_top_status_bar = {} end
                                    config.reader_top_status_bar.font_size = spin.value
                                    save_clock()
                                    if touchmenu_instance then touchmenu_instance:updateItems() end
                                end,
                            })
                        end,
                    },
                    {
                        _zen_search_text = _("Font"),
                        text_func = function()
                            local ok_fc, FontChooser = pcall(require, "ui/widget/fontchooser")
                            local face = type(config.reader_top_status_bar) == "table" and config.reader_top_status_bar.font_face
                            local text = (not face or face == "default") and _("default")
                                or (ok_fc and FontChooser.getFontNameText(face) or face)
                            return string.format("%s %s", _("Font") .. ":", text)
                        end,
                        keep_menu_open = true,
                        callback = function(touchmenu_instance)
                            local ok_fc, FontChooser = pcall(require, "ui/widget/fontchooser")
                            if not ok_fc then return end
                            local footer_settings = G_reader_settings:readSetting("footer") or {}
                            local footer_font = footer_settings.text_font_face or "NotoSans-Regular.ttf"
                            local current_face = type(config.reader_top_status_bar) == "table" and config.reader_top_status_bar.font_face
                            local display_face = (not current_face or current_face == "default")
                                and footer_font or current_face
                            UIManager:show(FontChooser:new{
                                title = _("Top bar font"),
                                font_file = display_face,
                                default_font_file = footer_font,
                                callback = function(file)
                                    if type(config.reader_top_status_bar) ~= "table" then config.reader_top_status_bar = {} end
                                    if config.reader_top_status_bar.font_face ~= file then
                                        config.reader_top_status_bar.font_face = file
                                        save_clock()
                                        if touchmenu_instance then touchmenu_instance:updateItems() end
                                    end
                                end,
                            })
                        end,
                        hold_callback = function(touchmenu_instance)
                            if type(config.reader_top_status_bar) ~= "table" then config.reader_top_status_bar = {} end
                            if config.reader_top_status_bar.font_face ~= "default" then
                                config.reader_top_status_bar.font_face = "default"
                                save_clock()
                                if touchmenu_instance then touchmenu_instance:updateItems() end
                            end
                        end,
                    },
                    {
                        text = _("Bold"),
                        checked_func = function()
                            return type(config.reader_top_status_bar) == "table" and config.reader_top_status_bar.bold == true
                        end,
                        callback = function()
                            if type(config.reader_top_status_bar) ~= "table" then config.reader_top_status_bar = {} end
                            config.reader_top_status_bar.bold = config.reader_top_status_bar.bold ~= true
                            save_clock()
                        end,
                    },
                    {
                        text = _("Use default font"),
                        callback = function(touchmenu_instance)
                            if type(config.reader_top_status_bar) ~= "table" then config.reader_top_status_bar = {} end
                            config.reader_top_status_bar.font_face = "default"
                            save_clock()
                            if touchmenu_instance then touchmenu_instance:updateItems() end
                        end,
                    },
                },
            },
            (function()
                local function cur_sep_key()
                    return type(config.reader_top_status_bar) == "table"
                        and config.reader_top_status_bar.separator_key or "small-space"
                end
                local function cur_sep_label()
                    local key = cur_sep_key()
                    for _i, s in ipairs(constants.SEPARATOR_PRESETS) do
                        if s.key == key then return _(s.label) end
                    end
                    return key
                end
                local sub = {}
                for _i, sep in ipairs(constants.SEPARATOR_PRESETS) do
                    if sep.key ~= "custom" then  -- custom not yet wired to reader top bar
                        local key = sep.key
                        table.insert(sub, {
                            text = _(sep.label),
                            checked_func = function() return cur_sep_key() == key end,
                            callback = function(touchmenu_instance)
                                if type(config.reader_top_status_bar) ~= "table" then config.reader_top_status_bar = {} end
                                config.reader_top_status_bar.separator_key = key
                                save_clock()
                                if touchmenu_instance then touchmenu_instance:updateItems() end
                            end,
                        })
                    end
                end
                return {
                    text_func = function()
                        return string.format("%s: %s", _("Separator"), cur_sep_label())
                    end,
                    sub_item_table = sub,
                }
            end)(),
            {
                text = _("Show bottom border"),
                checked_func = function()
                    return type(config.reader_top_status_bar) == "table"
                        and config.reader_top_status_bar.show_bottom_border == true
                end,
                callback = function()
                    if type(config.reader_top_status_bar) ~= "table" then config.reader_top_status_bar = {} end
                    config.reader_top_status_bar.show_bottom_border = not config.reader_top_status_bar.show_bottom_border
                    save_clock()
                end,
            },
            {
                text = _("Use border as progress bar"),
                checked_func = function()
                    return type(config.reader_top_status_bar) == "table"
                        and config.reader_top_status_bar.bottom_border_progress == true
                end,
                callback = function()
                    if type(config.reader_top_status_bar) ~= "table" then config.reader_top_status_bar = {} end
                    local enabled = config.reader_top_status_bar.bottom_border_progress ~= true
                    config.reader_top_status_bar.bottom_border_progress = enabled
                    if enabled then
                        config.reader_top_status_bar.show_bottom_border = true
                    end
                    save_clock()
                end,
            },
            {
                text = _("Chapter marks"),
                checked_func = function()
                    return type(config.reader_top_status_bar) == "table"
                        and config.reader_top_status_bar.show_chapter_marks == true
                end,
                callback = function()
                    if type(config.reader_top_status_bar) ~= "table" then config.reader_top_status_bar = {} end
                    local enabled = config.reader_top_status_bar.show_chapter_marks ~= true
                    config.reader_top_status_bar.show_chapter_marks = enabled
                    if enabled then
                        config.reader_top_status_bar.show_bottom_border = true
                        config.reader_top_status_bar.bottom_border_progress = true
                    end
                    save_clock()
                end,
            },
            {
                text = _("Colored status icons"),
                checked_func = function()
                    return type(config.reader_top_status_bar) == "table"
                        and config.reader_top_status_bar.colored == true
                end,
                callback = function()
                    if type(config.reader_top_status_bar) ~= "table" then config.reader_top_status_bar = {} end
                    config.reader_top_status_bar.colored = config.reader_top_status_bar.colored ~= true
                    save_clock()
                end,
            },
            {
                text = _("Hide in CBZ/PDF files"),
                checked_func = function()
                    return type(config.reader_top_status_bar) == "table"
                        and config.reader_top_status_bar.hide_in_cbz == true
                end,
                callback = function()
                    if type(config.reader_top_status_bar) ~= "table" then config.reader_top_status_bar = {} end
                    config.reader_top_status_bar.hide_in_cbz = not config.reader_top_status_bar.hide_in_cbz
                    save_clock()
                end,
            },
        },
    })

    local builtin_themes = ReaderThemes.builtinList()

    local function theme_settings()
        if type(config.reader_themes) ~= "table" then config.reader_themes = {} end
        if type(config.reader_themes.custom) ~= "table" then config.reader_themes.custom = {} end
        return config.reader_themes
    end

    local function save_themes()
        ReaderThemes.saveConfig(plugin)
        if config.features.reader_themes == true then ctx.apply_feature("reader_themes") end
    end

    local function get_theme(mode)
        local settings = config.reader_themes
        local default = mode == "dark_mode" and "dark_warm_gray" or "default"
        return type(settings) == "table" and settings[mode] or default
    end

    local function theme_name(key)
        for _i, theme in ipairs(builtin_themes) do
            if theme.key == key then return theme.text end
        end
        local custom = type(config.reader_themes) == "table" and config.reader_themes.custom
        local theme = type(custom) == "table" and custom[key]
        return type(theme) == "table" and type(theme.name) == "string"
            and theme.name or _("Default")
    end

    local function theme_preview_content(key, label, theme_override)
        return function(width, height, face, enabled)
            local preview_width = Screen:scaleBySize(136)
            local preview = ThemePreview.new{
                plugin = plugin, key = key, theme = theme_override, face = face,
                width = preview_width,
                height = math.max(1, height - 2 * Screen:scaleBySize(10)),
            }
            if not preview then return nil end

            local left_padding = IconItem.getSettingsLeftPadding()
            local icon_width = IconItem.SETTINGS_ICON_WIDTH + IconItem.getSettingsIconGap()
            local gap = Screen:scaleBySize(10)
            local preview_label = type(label) == "function" and label() or label
            local name_width = math.max(1,
                width - left_padding - icon_width - preview_width - gap)
            local centered_preview = CenterContainer:new{
                dimen = Geom:new{ w = preview_width, h = height },
                preview,
            }
            return OverlapGroup:new{
                dimen = Geom:new{ w = width, h = height },
                LeftContainer:new{
                    dimen = Geom:new{ w = width, h = height },
                    HorizontalGroup:new{
                        align = "center",
                        HorizontalSpan:new{ width = left_padding + icon_width },
                        TextWidget:new{
                            text = preview_label,
                            max_width = name_width,
                            face = face,
                            fgcolor = enabled and Blitbuffer.COLOR_BLACK or Blitbuffer.COLOR_DARK_GRAY,
                        },
                    },
                },
                RightContainer:new{
                    dimen = Geom:new{ w = width, h = height },
                    HorizontalGroup:new{
                        centered_preview,
                        HorizontalSpan:new{ width = gap },
                    },
                },
            }
        end
    end

    local function make_theme_mode_item(mode, label)
        return {
            text_func = function()
                return label .. ": " .. theme_name(get_theme(mode))
            end,
            sub_item_table_func = function()
                local theme_items = {}
                for _i, theme in ipairs(builtin_themes) do
                    local key = theme.key
                    table.insert(theme_items, {
                        text = theme.text,
                        _zen_settings_content_func = theme_preview_content(key, theme.text),
                        checked_func = function() return get_theme(mode) == key end,
                        callback = function(touchmenu_instance)
                            theme_settings()[mode] = key
                            save_themes()
                            if touchmenu_instance then touchmenu_instance:updateItems() end
                        end,
                    })
                end
                local custom = theme_settings().custom
                for key, theme in pairs(custom) do
                    if type(theme) == "table" then
                        local custom_name = type(theme.name) == "string"
                            and theme.name or _("Custom theme")
                        table.insert(theme_items, {
                            text = custom_name,
                            _zen_settings_content_func = theme_preview_content(key, custom_name),
                            checked_func = function() return get_theme(mode) == key end,
                            callback = function(touchmenu_instance)
                                theme_settings()[mode] = key
                                save_themes()
                                if touchmenu_instance then touchmenu_instance:updateItems() end
                            end,
                        })
                    end
                end
                return theme_items
            end,
        }
    end

    local function show_theme_text_dialog(theme, field, title, touchmenu_instance, on_change)
        local InputDialog = require("ui/widget/inputdialog")
        local dlg
        dlg = InputDialog:new{
            title = title,
            input = theme[field] or "",
            buttons = {{
                {
                    text = _("Cancel"),
                    id = "close",
                    callback = function() UIManager:close(dlg) end,
                },
                {
                    text = _("Set"),
                    is_enter_default = true,
                    callback = function()
                        local value = dlg:getInputText()
                        if value and not value:match("^%s*$") then
                            if value == theme[field] then
                                UIManager:close(dlg)
                                return
                            end
                            UIManager:close(dlg)
                            on_change(value)
                            if touchmenu_instance then touchmenu_instance:updateItems() end
                        end
                    end,
                },
            }},
        }
        UIManager:show(dlg)
        dlg:onShowKeyboard()
    end

    local function unique_custom_theme_name(base_key)
        local custom = theme_settings().custom
        local base_name = base_key and (_("Custom") .. " " .. theme_name(base_key)) or _("Custom theme")
        local name = base_name
        local number = 2
        local in_use = true
        while in_use do
            in_use = false
            for _key, existing in pairs(custom) do
                if type(existing) == "table" and existing.name == name then
                    in_use = true
                    name = base_name .. " " .. number
                    number = number + 1
                    break
                end
            end
        end
        return name
    end

    local function create_custom_theme(theme, base_key, name)
        local custom = theme_settings().custom
        local number = 1
        local key = "custom_" .. number
        while custom[key] do
            number = number + 1
            key = "custom_" .. number
        end
        local new_theme = {
            name = name or unique_custom_theme_name(base_key),
            text = theme.text,
            background = theme.background,
            font_face = theme.font_face or "default",
        }
        custom[key] = new_theme
        return key, new_theme
    end

    local build_custom_theme_items

    local function make_theme_edit_item(key, theme, base_key)
        local editable_theme = theme
        local editable_key = key
        local function save_change(field, value)
            if editable_theme[field] == value then return end
            if not editable_key then
                editable_key, editable_theme = create_custom_theme(theme, base_key)
            end
            editable_theme[field] = value
            save_themes()
        end

        local function copy_theme(touchmenu_instance)
            local InputDialog = require("ui/widget/inputdialog")
            local dlg
            dlg = InputDialog:new{
                title = _("Copy theme"),
                input = "",
                input_hint = _("Theme name"),
                buttons = {{
                    {
                        text = _("Cancel"),
                        id = "close",
                        callback = function() UIManager:close(dlg) end,
                    },
                    {
                        text = _("Set"),
                        is_enter_default = true,
                        callback = function()
                            local name = dlg:getInputText()
                            name = type(name) == "string" and name:match("^%s*(.-)%s*$") or ""
                            if name == "" then return end
                            UIManager:close(dlg)
                            local new_key = create_custom_theme(editable_theme, nil, name)
                            save_themes()
                            if touchmenu_instance then
                                local parent_items, edit_item = build_custom_theme_items(new_key)
                                local stack = touchmenu_instance.item_table_stack
                                if type(stack) == "table" and #stack > 0 then
                                    table.remove(stack)
                                end
                                touchmenu_instance.item_table = parent_items
                                touchmenu_instance:onMenuSelect(edit_item)
                            end
                        end,
                    },
                }},
            }
            UIManager:show(dlg)
            dlg:onShowKeyboard()
        end

        local edit_items = {}
        if editable_key then
            table.insert(edit_items, {
                text_func = function() return _("Theme name") .. ": " .. (editable_theme.name or "") end,
                keep_menu_open = true,
                callback = function(touchmenu_instance)
                    show_theme_text_dialog(editable_theme, "name", _("Theme name"), touchmenu_instance,
                        function(value) save_change("name", value) end)
                end,
            })
        end
        table.insert(edit_items, {
            text_func = function() return _("Background color") .. ": " .. editable_theme.background end,
            keep_menu_open = true,
            callback = function(touchmenu_instance)
                show_color_dialog(_("Background color"), editable_theme.background,
                    function(value) save_change("background", value) end, touchmenu_instance)
            end,
        })
        table.insert(edit_items, {
            text_func = function() return _("Text color") .. ": " .. editable_theme.text end,
            keep_menu_open = true,
            callback = function(touchmenu_instance)
                show_color_dialog(_("Text color"), editable_theme.text,
                    function(value) save_change("text", value) end, touchmenu_instance)
            end,
        })
        table.insert(edit_items, {
            _zen_search_text = _("Theme font"),
            text_func = function()
                local ok, FontChooser = pcall(require, "ui/widget/fontchooser")
                local face = editable_theme.font_face
                local name = (not face or face == "default") and _("default")
                    or (ok and FontChooser.getFontNameText(face) or face)
                return _("Theme font") .. ": " .. name
            end,
            keep_menu_open = true,
            callback = function(touchmenu_instance)
                local ok, FontChooser = pcall(require, "ui/widget/fontchooser")
                if not ok then return end
                local face = editable_theme.font_face
                UIManager:show(FontChooser:new{
                    title = _("Theme font"),
                    font_file = (not face or face == "default") and "NotoSerif-Regular.ttf" or face,
                    default_font_file = "NotoSerif-Regular.ttf",
                    callback = function(file)
                        save_change("font_face", file)
                        if touchmenu_instance then touchmenu_instance:updateItems() end
                    end,
                })
            end,
            hold_callback = function(touchmenu_instance)
                save_change("font_face", "default")
                if touchmenu_instance then touchmenu_instance:updateItems() end
            end,
        })
        table.insert(edit_items, {
            text = _("Copy theme"),
            keep_menu_open = true,
            callback = copy_theme,
        })
        if editable_key then
            table.insert(edit_items, {
                text = _("Delete theme"),
                keep_menu_open = true,
                callback = function(touchmenu_instance)
                    local ConfirmBox = require("ui/widget/confirmbox")
                    UIManager:show(ConfirmBox:new{
                        text = _("Delete this custom theme?") .. "\n\n" .. (editable_theme.name or ""),
                        ok_text = _("Delete"),
                        ok_callback = function()
                            local settings = theme_settings()
                            settings.custom[editable_key] = nil
                            if settings.dark_mode == editable_key then settings.dark_mode = "dark_warm_gray" end
                            if settings.light_mode == editable_key then settings.light_mode = "default" end
                            save_themes()
                            if touchmenu_instance then
                                local refreshed_items = build_custom_theme_items()
                                local stack = touchmenu_instance.item_table_stack
                                if type(stack) == "table" and #stack > 0 then
                                    stack[#stack] = refreshed_items
                                    touchmenu_instance:backToUpperMenu()
                                else
                                    touchmenu_instance.item_table = refreshed_items
                                    touchmenu_instance:updateItems()
                                end
                            end
                        end,
                    })
                end,
            })
        end
        local preview_lines = {
            "Aa Bb Cc Dd",
            "The quick brown fox jumps over the lazy dog.",
            "0123456789",
        }
        for index, line in ipairs(preview_lines) do
            local sample_line = line
            table.insert(edit_items, {
                text = _("Theme preview"),
                _zen_settings_content_func = function(width, height, face)
                    local text_color, background_color =
                        ReaderThemes.getPreviewColors(plugin, editable_key, editable_theme)
                    if not (text_color and background_color) then return nil end
                    local font_size = face.orig_size or IconItem.getSettingsFontSize()
                    local preview_face = editable_theme.font_face
                        and editable_theme.font_face ~= "default"
                        and Font:getFace(editable_theme.font_face, font_size) or face
                    local padding = Screen:scaleBySize(12)
                    local preview = FrameContainer:new{
                        width = width,
                        height = height,
                        padding = padding,
                        margin = 0,
                        bordersize = 0,
                        background = background_color,
                        LeftContainer:new{
                            dimen = Geom:new{
                                w = math.max(1, width - 2 * padding),
                                h = height,
                            },
                            ColorTextWidget:new{
                                text = sample_line,
                                max_width = math.max(1, width - 2 * padding),
                                face = preview_face,
                                fgcolor = text_color,
                            },
                        },
                    }
                    if index == 1 then
                        return OverlapGroup:new{
                            dimen = Geom:new{ w = width, h = height },
                            preview,
                            LineWidget:new{
                                dimen = Geom:new{ w = width, h = Size.line.thin },
                                background = Blitbuffer.COLOR_LIGHT_GRAY,
                            },
                        }
                    end
                    return preview
                end,
            })
        end

        local function editable_name()
            return editable_theme.name or theme_name(base_key)
        end
        return {
            text_func = editable_name,
            _zen_settings_content_func = theme_preview_content(
                editable_key, editable_name, editable_theme),
            sub_item_table = edit_items,
        }
    end

    build_custom_theme_items = function(target_key)
        local custom_items = {
            {
                text = _("New custom theme"),
                keep_menu_open = true,
                callback = function(touchmenu_instance)
                    local new_key = create_custom_theme({
                        text = "#000000",
                        background = "#ffffff",
                        font_face = "default",
                    })
                    save_themes()
                    if touchmenu_instance then
                        local parent_items, edit_item = build_custom_theme_items(new_key)
                        touchmenu_instance.item_table = parent_items
                        touchmenu_instance:onMenuSelect(edit_item)
                    end
                end,
            },
        }
        local target_item
        for _i, builtin in ipairs(builtin_themes) do
            if builtin.key ~= "default" then
                table.insert(custom_items,
                    make_theme_edit_item(nil, ReaderThemes.BUILTIN_THEMES[builtin.key], builtin.key))
            end
        end
        for key, theme in pairs(theme_settings().custom) do
            if type(theme) == "table" then
                local item = make_theme_edit_item(key, theme)
                table.insert(custom_items, item)
                if key == target_key then target_item = item end
            end
        end
        return custom_items, target_item
    end

    local function make_custom_themes_item()
        return {
            text = _("Custom themes"),
            sub_item_table_func = build_custom_theme_items,
        }
    end

    table.insert(appearance_items, {
        icon_glyph = icons.reader_themes,
        text = _("Reader themes"),
        checked_func = function()
            return config.features["reader_themes"] == true
        end,
        checkmark_callback = function()
            config.features["reader_themes"] = config.features["reader_themes"] ~= true
            save_and_apply("reader_themes")
        end,
        sub_item_table = {
            make_theme_mode_item("dark_mode", _("Dark mode")),
            make_theme_mode_item("light_mode", _("Light mode")),
            make_custom_themes_item(),
        },
    })

    -- -------------------------------------------------------------------------
    -- Footer presets
    -- -------------------------------------------------------------------------

    local function build_footer_presets_item(footer)
        return {
            text = _("Zen Presets"),
            sub_item_table_func = function()
                footer = footer or require("common/reader_status_bar").getFooterForSettings()
                local function resolve_preset_font(preset)
                    if not (preset.footer and preset.footer.text_font_face) then return preset end
                    local ok_fc, FontChooser = pcall(require, "ui/widget/fontchooser")
                    if not ok_fc then return preset end
                    local face = preset.footer.text_font_face
                    if FontChooser.isFontRegistered(face) then return preset end
                    -- bare filename: search fontinfo for a matching full path
                    local FontList = require("fontlist")
                    FontList:getFontList()
                    local suffix = "/" .. face
                    for path in pairs(FontList.fontinfo) do
                        if path:sub(-#suffix) == suffix then
                            local util = require("util")
                            local copy = util.tableDeepCopy(preset)
                            copy.footer.text_font_face = path
                            return copy
                        end
                    end
                    return preset
                end

                local function capture_footer_state()
                    local util = require("util")
                    local footer_settings = footer.settings
                        or G_reader_settings:readSetting("footer")
                        or {}
                    return {
                        footer = util.tableDeepCopy(footer_settings),
                        reader_footer_mode = G_reader_settings:readSetting("reader_footer_mode") or 1,
                        reader_footer_custom_text = G_reader_settings:readSetting("reader_footer_custom_text") or "KOReader",
                        reader_footer_custom_text_repetitions =
                            G_reader_settings:readSetting("reader_footer_custom_text_repetitions") or 1,
                        chapter_time_format = type(config.reader_footer) == "table"
                            and config.reader_footer.chapter_time_format or "number",
                        book_time_format = type(config.reader_footer) == "table"
                            and config.reader_footer.book_time_format or "koreader",
                    }
                end

                local function apply_footer_preset(preset)
                    footer:loadPreset(resolve_preset_font(preset))
                    config.features["reader_top_status_bar"] = true
                    save_and_apply("reader_top_status_bar")
                    local chapter_time_format = preset.chapter_time_format
                    local verbose_chapter_time = preset.verbose_chapter_time
                    if verbose_chapter_time == nil and type(preset.zen) == "table" then
                        verbose_chapter_time = preset.zen.verbose_chapter_time
                    end
                    if chapter_time_format == nil and verbose_chapter_time ~= nil then
                        chapter_time_format = verbose_chapter_time == true and "full" or "number"
                    end
                    local valid_formats = { full = true, compact = true, number = true, koreader = true }
                    local formats = {
                        chapter_time_format = chapter_time_format,
                        book_time_format = preset.book_time_format,
                    }
                    local changed = false
                    for key, format in pairs(formats) do
                        if valid_formats[format] then
                            if type(config.reader_footer) ~= "table" then config.reader_footer = {} end
                            config.reader_footer[key] = format
                            changed = true
                        end
                    end
                    if changed then plugin:saveConfig() end
                    PresetStore.saveSettings("reader", capture_footer_state())
                    PresetStore.setActivePreset("reader", preset.name)
                end

                local presets_items = {}
                local function refresh_preset_menu(touchmenu_instance)
                    if touchmenu_instance then
                        local presets_item = build_footer_presets_item(footer)
                        touchmenu_instance.item_table = presets_item.sub_item_table_func()
                        touchmenu_instance:updateItems()
                    end
                end

                local user_presets = PresetStore.list("reader")
                for _i, preset in ipairs(user_presets) do
                    local preset_name = preset.name
                    local is_builtin = preset.builtin == true
                    table.insert(presets_items, {
                        text = preset_name or _("Unnamed preset"),
                        radio = true,
                        checked_func = function()
                            return PresetStore.getActivePreset("reader") == preset_name
                        end,
                        callback = function(touchmenu_instance)
                            apply_footer_preset(preset)
                            if touchmenu_instance then touchmenu_instance:updateItems() end
                        end,
                        hold_callback = not is_builtin and function(touchmenu_instance)
                            local ConfirmBox = require("ui/widget/confirmbox")
                            UIManager:show(ConfirmBox:new{
                                text = _("Delete preset?") .. "\n\n" .. (preset_name or ""),
                                ok_text = _("Delete"),
                                ok_callback = function()
                                    PresetStore.delete("reader", preset_name)
                                    if PresetStore.getActivePreset("reader") == preset_name then
                                        PresetStore.setActivePreset("reader", nil)
                                    end
                                    refresh_preset_menu(touchmenu_instance)
                                end,
                            })
                        end or nil,
                        separator = _i == #user_presets,
                    })
                end

                local footer_presets = require("modules/reader/patches/reader_footer_presets")
                for _i, preset in ipairs(footer_presets) do
                    table.insert(presets_items, {
                        text = _(preset.name),
                        radio = true,
                        checked_func = function()
                            return PresetStore.getActivePreset("reader") == preset.name
                        end,
                        callback = function(touchmenu_instance)
                            apply_footer_preset(preset)
                            if touchmenu_instance then touchmenu_instance:updateItems() end
                        end,
                    })
                end
                table.insert(presets_items, {
                    text = _("Save current settings as preset"),
                    keep_menu_open = true,
                    callback = function(touchmenu_instance)
                        local InputDialog = require("ui/widget/inputdialog")
                        local dlg
                        dlg = InputDialog:new{
                            title = _("Preset name"),
                            input = "",
                            buttons = {{
                                {
                                    text = _("Cancel"),
                                    id = "close",
                                    callback = function() UIManager:close(dlg) end,
                                },
                                {
                                    text = _("Save"),
                                    is_enter_default = true,
                                    callback = function()
                                        local name = dlg:getInputText()
                                        if not name or name:match("^%s*$") then return end
                                        name = name:match("^%s*(.-)%s*$")
                                        UIManager:close(dlg)
                                        local state = capture_footer_state()
                                        PresetStore.save("reader", name, state)
                                        PresetStore.saveSettings("reader", state)
                                        PresetStore.setActivePreset("reader", name)
                                        refresh_preset_menu(touchmenu_instance)
                                    end,
                                },
                            }},
                        }
                        UIManager:show(dlg)
                        dlg:onShowKeyboard()
                    end,
                })

                return presets_items
            end,
        }
    end

    -- -------------------------------------------------------------------------
    -- Highlight / Lookup
    -- -------------------------------------------------------------------------

    table.insert(items, {
        icon_glyph = icons.search,
        text = _("Highlight / Lookup"),
        sub_item_table = {
            make_enable_feature_item("dict_quick_lookup", _("Zen quick lookup")),
            make_enable_feature_item("highlight_lookup", _("Zen highlight menu")),
            {
                text = _("Highlight"),
                sub_item_table_func = make_highlight_items,
            },
            {
                text = _("Lookup"),
                sub_item_table = {{
                    text = _("Show labels"),
                    checked_func = function()
                        return type(config.dict_quick_lookup) == "table" and config.dict_quick_lookup.show_labels == true
                    end,
                    callback = function()
                        config.dict_quick_lookup = config.dict_quick_lookup or {}
                        config.dict_quick_lookup.show_labels = config.dict_quick_lookup.show_labels ~= true
                        plugin:saveConfig()
                    end,
                }, {
                    text = _("Dock to bottom"),
                    checked_func = function()
                        return type(config.dict_quick_lookup) ~= "table" or config.dict_quick_lookup.bottom_sheet ~= false
                    end,
                    callback = function()
                        config.dict_quick_lookup = config.dict_quick_lookup or {}
                        config.dict_quick_lookup.bottom_sheet = config.dict_quick_lookup.bottom_sheet == false
                        plugin:saveConfig()
                    end,
                }, {
                    text = _("Swipe gesture to close"),
                    help_text = _("Swipe down on the title or buttons, or sideways when there is only one dictionary result, to close the popup."),
                    checked_func = function()
                        return type(config.dict_quick_lookup) == "table" and config.dict_quick_lookup.swipe_to_close == true
                    end,
                    callback = function()
                        config.dict_quick_lookup = config.dict_quick_lookup or {}
                        config.dict_quick_lookup.swipe_to_close = config.dict_quick_lookup.swipe_to_close ~= true
                        plugin:saveConfig()
                    end,
                }, make_other_items_item("dict_quick_lookup",
                    _("Show other KOReader quick lookup options alongside Zen buttons."))},
            },
            {
                text = _("Show Wikipedia"),
                checked_func = function()
                    return type(config.highlight_lookup) == "table"
                        and config.highlight_lookup.show_wikipedia == true
                end,
                callback = function()
                    if type(config.highlight_lookup) ~= "table" then
                        config.highlight_lookup = {}
                    end
                    config.highlight_lookup.show_wikipedia =
                        config.highlight_lookup.show_wikipedia ~= true
                    plugin:saveConfig()
                end,
            },
            make_lookup_plugin_item("xray", "show_xray", _("Show X-Ray")),
            make_lookup_plugin_item("koassistant", "show_koassistant", _("Show KOAssistant")),
            -- Slot is the folder name on newer KOReader, the plugin's own name on older.
            make_lookup_plugin_item({ "AI_Dictionary", "benedict" }, "show_aidictionary", _("Show AI Dictionary")),
            make_lookup_plugin_item(
                "assistant",
                "show_ai_assistant",
                _("Show AI assistant"),
                _("Show a button for the Assistant plugin, if installed.")
            ),
        },
    })

    local function make_time_format_item(title, key, choices)
        local format_items = {}
        for _i, entry in ipairs(choices) do
            local format = entry.value
            format_items[#format_items + 1] = {
                text = entry.text,
                radio = true,
                checked_func = function()
                    return type(config.reader_footer) == "table"
                        and config.reader_footer[key] == format
                end,
                callback = function()
                    if type(config.reader_footer) ~= "table" then
                        config.reader_footer = {}
                    end
                    config.reader_footer[key] = format
                    plugin:saveConfig()
                end,
            }
        end
        return IconItem.decorate({ text = title, sub_item_table = format_items }, icons.chapter_time_format)
    end
    local time_format_items = {
        chapter_time_to_read = make_time_format_item(_("Time until chapter end"), "chapter_time_format", {
            { value = "full", text = T(_("%1 min left in chapter"), "5") },
            { value = "compact", text = T(_("%1 min left"), "5") },
            { value = "number", text = T(_("%1m"), 5) },
            { value = "koreader", text = "hh:mm" },
        }),
        book_time_to_read = make_time_format_item(_("Time until book end"), "book_time_format", {
            { value = "full", text = T(_("%1 left in book"), T(_("%1h %2m"), 4, 30)) },
            { value = "compact", text = T(_("%1 left"), T(_("%1h %2m"), 4, 30)) },
            { value = "number", text = T(_("%1h %2m"), 4, 30) },
            { value = "koreader", text = "hh:mm" },
        }),
    }

    -- -------------------------------------------------------------------------
    -- Feature toggles
    -- -------------------------------------------------------------------------

    local function swipe_config()
        if type(config.reader_bottom_swipe) ~= "table" then
            config.reader_bottom_swipe = { entries = {}, next_id = 0 }
        end
        return config.reader_bottom_swipe
    end

    local function set_swipe_mode(mode)
        swipe_config().mode = mode
        config.features.page_browser = mode == "page_browser"
        config.features.reader_bottom_menu = mode == "koreader" or mode == "custom"
        if mode == "reader_controls" then return save_and_apply("reader_controls") end
        plugin:saveConfig()
    end

    local swipe_items = {}
    for _i, choice in ipairs({
        { "koreader", _("KOReader reader menu") },
        { "reader_controls", _("Reader controls") },
        { "page_browser", _("Zen page browser") },
        { "none", _("None") },
    }) do
        local mode = choice[1]
        swipe_items[#swipe_items + 1] = {
            text = choice[2],
            radio = true,
            checked_func = function() return BottomSwipe.getMode(config) == mode end,
            callback = function() set_swipe_mode(mode) end,
        }
    end
    swipe_items[#swipe_items + 1] = {
        text = _("Custom"),
        sub_title = _("Bottom swipe gesture"),
        radio = true,
        checked_func = function() return BottomSwipe.getMode(config) == "custom" end,
        keep_menu_open = true,
        sub_item_table_func = function()
            local editor_ctx = {}
            for key, value in pairs(ctx) do editor_ctx[key] = value end
            editor_ctx.button_config = swipe_config()
            editor_ctx.button_scope = "reader"
            editor_ctx.button_single = true
            editor_ctx.save_buttons = function()
                if BottomSwipe.hasTarget(config) then
                    set_swipe_mode("custom")
                elseif swipe_config().mode == "custom" then
                    set_swipe_mode("none")
                else
                    plugin:saveConfig()
                end
            end
            return require("modules/settings/sections/app_launcher_settings").build(editor_ctx).sub_item_table
        end,
    }
    table.insert(items, IconItem.decorate({
        text = _("Bottom swipe gesture"),
        sub_item_table = swipe_items,
    }, icons.bottom_swipe))

    table.insert(items, IconItem.decorate({
        text = _("Page Browser"),
        sub_item_table = {{
            text = _("Top status bar"),
            enabled_func = function()
                return config.features.status_bar == true
                    and require("common/status_bar_registry").hasItems(config.status_bar)
            end,
            checked_func = function()
                return not config.page_browser or config.page_browser.show_status_bar ~= false
            end,
            callback = function()
                config.page_browser = config.page_browser or {}
                config.page_browser.show_status_bar = config.page_browser.show_status_bar == false
                plugin:saveConfig()
            end,
        }, {
            text = _("Tabs"),
            _zen_settings_submenu = true,
            keep_menu_open = true,
            callback = function()
                require("modules/reader/page_browser_tabs").show(config, plugin,
                    require("apps/reader/readerui").instance)
            end,
        }, {
            text = _("Edit hidden flows"),
            help_text = _("Long-press a page to start a hidden flow or restart the regular flow. Hidden pages stay visible while editing. Needs Custom hidden flows and its Edit mode enabled for the book."),
            checked_func = function()
                return config.page_browser ~= nil and config.page_browser.edit_hidden_flows == true
            end,
            callback = function()
                config.page_browser = config.page_browser or {}
                config.page_browser.edit_hidden_flows = not config.page_browser.edit_hidden_flows
                plugin:saveConfig()
            end,
        }},
    }, icons.page_browser))

    table.insert(items, {
        text = _("Table of contents"),
        icon_name = "toc", -- Same icon as the page browser tab.
        sub_item_table = {
            {
                text = _("Show chapter page counts"),
                checked_func = function()
                    return config.page_browser ~= nil and config.page_browser.toc_show_page_counts == true
                end,
                callback = function()
                    config.page_browser = config.page_browser or {}
                    config.page_browser.toc_show_page_counts = not config.page_browser.toc_show_page_counts
                    plugin:saveConfig()
                end,
            },
            {
                text = _("Chapter markers on Page Browser slider"),
                sub_item_table = (function()
                    local function make_depth_item(label, value)
                        return {
                            text = label,
                            radio = true,
                            checked_func = function()
                                local cur = config.page_browser and config.page_browser.toc_marker_depth or "top"
                                return cur == value
                            end,
                            callback = function()
                                config.page_browser = config.page_browser or {}
                                config.page_browser.toc_marker_depth = value
                                plugin:saveConfig()
                            end,
                        }
                    end
                    return {
                        make_depth_item(_("Top level only"), "top"),
                        make_depth_item(_("Sub-chapters"), "sub"),
                        make_depth_item(_("All levels"), "all"),
                    }
                end)(),
            },
        },
    })

    local function reference_settings_reader()
        local reader = require("apps/reader/readerui").instance
        if reader then return reader end
        -- Reuse popup menus with global font defaults when no book is open.
        return {
            rolling = {},
            document = { configurable = {
                font_size = G_reader_settings:readSetting("copt_font_size")
                    or G_defaults:readSetting("DCREREADER_CONFIG_DEFAULT_FONT_SIZE"),
            } },
        }
    end

    table.insert(items, {
        text = _("Footnotes and pinned pages"),
        icon_name = "pin",
        sub_item_table = {
            make_enable_feature_item("reader_references", _("Reference drawer")),
            {
                text = _("Pinned page options"),
                sub_item_table_func = function()
                    local reader = reference_settings_reader()
                    return require("modules/reader/pin_settings").items(reader, plugin, function()
                        local state = reader._zen_references
                        if state and state.drawer and not state.drawer.footnote then state.drawer:reload() end
                    end)
                end,
            },
            {
                text = _("Footnote options"),
                enabled_func = function()
                    local reader = require("apps/reader/readerui").instance
                    return not reader or reader.rolling ~= nil
                end,
                sub_item_table_func = function()
                    local reader = reference_settings_reader()
                    local link = reader.link or require("apps/reader/modules/readerlink")
                    local native_items = link.getFootnoteSettingsMenuTable(reader.link or { document = reader.document })
                    local footnote_items = {}
                    for _i, item in ipairs(native_items) do
                        for _j, option in ipairs(item.sub_item_table or { item }) do
                            footnote_items[#footnote_items + 1] = option
                        end
                    end
                    return footnote_items
                end,
            },
        },
    })

    table.insert(items, require("modules/settings/sections/annotation_settings").build(ctx))

    table.insert(items, IconItem.decorate({
        text = _("Restore library location on exit"),
        checked_func = function()
            return config.features["restore_library_view"] == true
        end,
        callback = function()
            config.features["restore_library_view"] = config.features["restore_library_view"] ~= true
            save_and_apply("restore_library_view")
        end,
    }, icons.restore_library_location))

    -- -------------------------------------------------------------------------
    -- Bottom status bar (passthrough to KOReader's footer menu)
    -- -------------------------------------------------------------------------

    table.insert(appearance_items, 2, {
        icon_glyph = icons.settings_status,
        text = _("Bottom status bar"),
        checked_func = function()
            return dispatch_action.isBottomStatusBarEnabled(plugin)
        end,
        checkmark_callback = function()
            dispatch_action.setBottomStatusBar(plugin,
                not dispatch_action.isBottomStatusBarEnabled(plugin))
        end,
        sub_item_table_func = function()
            local footer = require("common/reader_status_bar").getFooterForSettings()

            local ok_fc, FontChooser = pcall(require, "ui/widget/fontchooser")
            if not ok_fc then FontChooser = nil end

            local font_sub_items = {
                {
                    text_func = function()
                        local footer_settings = G_reader_settings:readSetting("footer") or {}
                        local size = footer_settings.text_font_size or 14
                        return string.format("%s %s", _("Font size") .. ":", size)
                    end,
                    keep_menu_open = true,
                    callback = function(touchmenu_instance)
                        local SpinWidget = require("ui/widget/spinwidget")
                        local footer_settings = G_reader_settings:readSetting("footer") or {}
                        UIManager:show(SpinWidget:new{
                            title_text = _("Font size"),
                            value = footer_settings.text_font_size or 14,
                            value_min = 8,
                            value_max = 36,
                            default_value = 14,
                            callback = function(spin)
                                footer.settings.text_font_size = spin.value
                                footer:updateFooterFont()
                                footer:refreshFooter(true, true)
                                if touchmenu_instance then touchmenu_instance:updateItems() end
                            end,
                        })
                    end,
                },
            }
            if FontChooser then
                table.insert(font_sub_items, {
                    text_func = function()
                        local footer_settings = G_reader_settings:readSetting("footer") or {}
                        local face = footer_settings.text_font_face
                        local text = (not face or face == "NotoSans-Regular.ttf")
                            and _("default") or FontChooser.getFontNameText(face)
                        return string.format("%s %s", _("Font") .. ":", text)
                    end,
                    keep_menu_open = true,
                    callback = function(touchmenu_instance)
                        local footer_settings = G_reader_settings:readSetting("footer") or {}
                        UIManager:show(FontChooser:new{
                            title = _("Font"),
                            font_file = footer_settings.text_font_face or "NotoSans-Regular.ttf",
                            default_font_file = "NotoSans-Regular.ttf",
                            callback = function(file)
                                footer.settings.text_font_face = file
                                footer:updateFooterFont()
                                footer:refreshFooter(true, true)
                                if touchmenu_instance then touchmenu_instance:updateItems() end
                            end,
                        })
                    end,
                })
            end
            table.insert(font_sub_items, {
                text = _("Bold"),
                checked_func = function()
                    local footer_settings = G_reader_settings:readSetting("footer") or {}
                    return footer_settings.text_font_bold == true
                end,
                callback = function()
                    footer.settings.text_font_bold = not footer.settings.text_font_bold
                    footer:updateFooterFont()
                    footer:refreshFooter(true, true)
                end,
            })
            local ok_fc_default = pcall(require, "ui/widget/fontchooser")
            if ok_fc_default then
                table.insert(font_sub_items, {
                    text = _("Use default font"),
                    callback = function(touchmenu_instance)
                        footer.settings.text_font_face = "NotoSans-Regular.ttf"
                        footer.settings.text_font_size = 14
                        footer.settings.text_font_bold = false
                        footer:updateFooterFont()
                        footer:refreshFooter(true, true)
                        if touchmenu_instance then touchmenu_instance:updateItems() end
                    end,
                })
            end
            local font_submenu = {
                text = _("Font"),
                sub_item_table = font_sub_items,
            }

            local mock = {}
            footer:addToMainMenu(mock)
            local result = {}
            table.insert(result, build_footer_presets_item(footer))
            table.insert(result, font_submenu)
            table.insert(result, {
                text = _("Hide in CBZ/PDF files"),
                checked_func = function()
                    return type(config.reader_footer) == "table"
                        and config.reader_footer.hide_in_cbz == true
                end,
                callback = function()
                    if type(config.reader_footer) ~= "table" then
                        config.reader_footer = {}
                    end
                    config.reader_footer.hide_in_cbz =
                        config.reader_footer.hide_in_cbz ~= true
                    plugin:saveConfig()
                    footer:applyFooterMode()
                    footer:refreshFooter(true, true)
                end,
            })
            local ReaderStatusBar = require("common/reader_status_bar")
            local tap_hide_options = {
                { false, _("Off") },
                { "bottom", _("Bottom") },
                { "top", _("Top") },
                { "both", _("Top + bottom") },
            }
            local tap_hide_items = {}
            for _i, opt in ipairs(tap_hide_options) do
                tap_hide_items[#tap_hide_items + 1] = {
                    text = opt[2],
                    radio = true,
                    checked_func = function()
                        return ReaderStatusBar.getTapHide(plugin, footer) == opt[1]
                    end,
                    callback = function()
                        footer.settings.lock_tap = not opt[1]
                        if opt[1] then config.reader_footer.tap_hide = opt[1] end
                        plugin:saveConfig()
                        -- Reveal anything a previous mode hid.
                        ReaderStatusBar.resetTopBarTapHidden()
                        if footer.mode == footer.mode_list.off
                                and dispatch_action.isBottomStatusBarEnabled(plugin) then
                            ReaderStatusBar.toggleFooter(footer)
                        end
                        footer:refreshFooter(true, true)
                        local reader = require("apps/reader/readerui").instance
                        if reader then UIManager:setDirty(reader, "ui") end
                    end,
                }
            end
            table.insert(result, {
                text_func = function()
                    local value = ReaderStatusBar.getTapHide(plugin, footer)
                    for _i, opt in ipairs(tap_hide_options) do
                        if opt[1] == value then
                            return string.format("%s %s", _("Hide on tap") .. ":", opt[2])
                        end
                    end
                end,
                sub_item_table = tap_hide_items,
            })
            if mock.status_bar and mock.status_bar.sub_item_table then
                for _i, item in ipairs(mock.status_bar.sub_item_table) do
                    if item.text == _("Status bar items") then
                        local format_items = {}
                        for name, format_item in pairs(time_format_items) do
                            format_items[footer:textOptionTitles(name)] = format_item
                        end
                        for _j, footer_item in ipairs(item.sub_item_table or {}) do
                            local format_item = footer_item.text_func
                                and format_items[footer_item.text_func()]
                            if format_item then
                                footer_item.checkmark_callback = footer_item.callback
                                footer_item.callback = nil
                                footer_item.sub_item_table = { format_item }
                            end
                        end
                    end
                    table.insert(result, item)
                end
            end
            return result
        end,
    })

    table.insert(appearance_items, IconItem.decorate({
        text = _("Flash on every CBZ page turn"),
        checked_func = function()
            return config.features.reader_flash_cbz == true
        end,
        callback = function()
            config.features.reader_flash_cbz = config.features.reader_flash_cbz ~= true
            plugin:saveConfig()
        end,
    }, icons.reader_flash_cbz))

    table.insert(appearance_items, 3, IconItem.decorate({
        text = _("Align status bars with book margins"),
        checked_func = function()
            return config.features.reader_status_bar_margins == true
        end,
        callback = function()
            config.features.reader_status_bar_margins = config.features.reader_status_bar_margins ~= true
            plugin:saveConfig()
            local ok, ReaderUI = pcall(require, "apps/reader/readerui")
            local reader = ok and ReaderUI.instance
            if reader then
                local footer = reader.view and reader.view.footer
                if footer then footer:refreshFooter(true, true) end
                UIManager:setDirty(reader, "ui")
            end
        end,
    }, icons.reader_status_bar_margins))

    items[#items + 1] = require("modules/settings/sections/reader_controls_settings").build(ctx)
    items[#items + 1] = IconItem.decorate({
        text = _("End of book"),
        sub_item_table_func = function()
            return require("modules/settings/sections/end_book_settings").build(ctx)
        end,
    }, icons.end_book)

    return items
end

return M
