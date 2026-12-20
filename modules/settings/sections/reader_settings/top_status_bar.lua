-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Reader settings part: the Top status bar row and its slot, font and border settings.
return function(pctx, ctx)
    local _ = require("gettext")
    local UIManager = require("ui/uimanager")
    local constants = require("common/core/constants")
    local icons = require("common/ui/icons/inline_icon_map")
    local Bluetooth = require("modules/interface/bluetooth/bluetooth")
    local Items = require("modules/settings/items")
    local config, save_and_apply = ctx.config, ctx.save_and_apply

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
    local function save_clock_refresh(touchmenu_instance)
        save_clock()
        if touchmenu_instance then touchmenu_instance:updateItems() end
    end
    local bar_cfg = Items.field(config, "reader_top_status_bar")
    local function features() return config.features end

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
            Items.toggle{ text = text, cfg = bar_cfg, key = setting, on_change = save_clock },
        }
    end

    local function make_page_options(setting, default, choices)
        return Items.radios{
            cfg = bar_cfg, key = setting, default = default, options = choices, on_change = save_clock_refresh,
        }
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
            Items.toggle{
                text = _("Show separator"),
                keep_menu_open = true,
                cfg = bar_cfg, key = slot_name .. "_show_separator", on_change = save_clock_refresh,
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


    return Items.toggle{
        icon_glyph = icons.settings_status,
        text = _("Top status bar"),
        cfg = features, key = "reader_top_status_bar", checkmark = true, on_change = save_clock,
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
                    Items.spin{
                        text_func = function()
                            local size = type(config.reader_top_status_bar) == "table" and config.reader_top_status_bar.font_size or 14
                            return string.format("%s %s", _("Font size") .. ":", size)
                        end,
                        keep_menu_open = true,
                        spin = function()
                            return {
                                title_text = _("Font size"),
                                value = type(config.reader_top_status_bar) == "table" and config.reader_top_status_bar.font_size or 14,
                                value_min = 8,
                                value_max = 36,
                                default_value = 14,
                            }
                        end,
                        on_set = function(value, touchmenu_instance)
                            bar_cfg(true).font_size = value
                            save_clock_refresh(touchmenu_instance)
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
                    Items.toggle{ text = _("Bold"), cfg = bar_cfg, key = "bold", on_change = save_clock },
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
                        -- lint: allow gettext-literal label is data from SEPARATOR_PRESETS
                        if s.key == key then return _(s.label) end
                    end
                    return key
                end
                local sub = {}
                for _i, sep in ipairs(constants.SEPARATOR_PRESETS) do
                    if sep.key ~= "custom" then  -- custom not yet wired to reader top bar
                        local key = sep.key
                        table.insert(sub, {
                            text = _(sep.label), -- lint: allow gettext-literal label is data from SEPARATOR_PRESETS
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
            -- Turning on a border style turns on the border it draws on.
            Items.toggle{
                text = _("Use border as progress bar"),
                cfg = bar_cfg, key = "bottom_border_progress",
                on_change = function()
                    local bar = config.reader_top_status_bar
                    if bar.bottom_border_progress then bar.show_bottom_border = true end
                    save_clock()
                end,
            },
            Items.toggle{
                text = _("Chapter marks"),
                cfg = bar_cfg, key = "show_chapter_marks",
                on_change = function()
                    local bar = config.reader_top_status_bar
                    if bar.show_chapter_marks then
                        bar.show_bottom_border = true
                        bar.bottom_border_progress = true
                    end
                    save_clock()
                end,
            },
            Items.toggle{ text = _("Colored status icons"), cfg = bar_cfg, key = "colored", on_change = save_clock },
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
    }
end
