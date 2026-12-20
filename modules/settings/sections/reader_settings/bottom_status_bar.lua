-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Reader settings part: the Bottom status bar row, footer presets and time formats.
return function(pctx, ctx)
    local _ = require("gettext")
    local T = require("ffi/util").template
    local UIManager = require("ui/uimanager")
    local dispatch_action = require("common/core/dispatch")
    local PresetStore = require("config/preset_store")
    local icons = require("common/ui/icons/inline_icon_map")
    local IconItem = require("common/ui/icon_menu_item")
    local Items = require("modules/settings/items")
    local config, plugin, save_and_apply = ctx.config, ctx.plugin, ctx.save_and_apply

    local function build_footer_presets_item(footer)
        return {
            text = _("Zen Presets"),
            sub_item_table_func = function()
                footer = footer or require("common/reader/status_bar").getFooterForSettings()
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

                local footer_presets = require("common/reader/footer_presets")
                for _i, preset in ipairs(footer_presets) do
                    table.insert(presets_items, {
                        text = _(preset.name), -- lint: allow gettext-literal name is data from reader_footer_presets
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

    local footer_cfg = Items.field(config, "reader_footer")
    local function make_time_format_item(title, key, choices)
        local format_items = Items.radios{
            cfg = footer_cfg, key = key, options = choices, on_change = function() plugin:saveConfig() end,
        }
        return IconItem.decorate({ text = title, zen_id = key, sub_item_table = format_items }, icons.chapter_time_format)
    end
    local time_format_items = {
        chapter_time_to_read = make_time_format_item(_("Time until chapter end"), "chapter_time_format", {
            { "full", T(_("%1 min left in chapter"), "5") },
            { "compact", T(_("%1 min left"), "5") },
            { "number", T(_("%1m"), 5) },
            { "koreader", "hh:mm" },
        }),
        book_time_to_read = make_time_format_item(_("Time until book end"), "book_time_format", {
            { "full", T(_("%1 left in book"), T(_("%1h %2m"), 4, 30)) },
            { "compact", T(_("%1 left"), T(_("%1h %2m"), 4, 30)) },
            { "number", T(_("%1h %2m"), 4, 30) },
            { "koreader", "hh:mm" },
        }),
    }

    return {
        icon_glyph = icons.settings_status,
        text = _("Bottom status bar"), zen_id = "bottom_status_bar",
        checked_func = function()
            return dispatch_action.isBottomStatusBarEnabled(plugin)
        end,
        checkmark_callback = function()
            dispatch_action.setBottomStatusBar(plugin,
                not dispatch_action.isBottomStatusBarEnabled(plugin))
        end,
        sub_item_table_func = function()
            local footer = require("common/reader/status_bar").getFooterForSettings()

            local ok_fc, FontChooser = pcall(require, "ui/widget/fontchooser")
            if not ok_fc then FontChooser = nil end

            local font_sub_items = {
                Items.spin{
                    text_func = function()
                        local footer_settings = G_reader_settings:readSetting("footer") or {}
                        local size = footer_settings.text_font_size or 14
                        return string.format("%s %s", _("Font size") .. ":", size)
                    end,
                    keep_menu_open = true,
                    spin = function()
                        local footer_settings = G_reader_settings:readSetting("footer") or {}
                        return {
                            title_text = _("Font size"),
                            value = footer_settings.text_font_size or 14,
                            value_min = 8,
                            value_max = 36,
                            default_value = 14,
                        }
                    end,
                    on_set = function(value, touchmenu_instance)
                        footer.settings.text_font_size = value
                        footer:updateFooterFont()
                        footer:refreshFooter(true, true)
                        if touchmenu_instance then touchmenu_instance:updateItems() end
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
            table.insert(result, Items.toggle{
                text = _("Hide in CBZ/PDF files"),
                cfg = footer_cfg, key = "hide_in_cbz",
                on_change = function()
                    plugin:saveConfig()
                    footer:applyFooterMode()
                    footer:refreshFooter(true, true)
                end,
            })
            local ReaderStatusBar = require("common/reader/status_bar")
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
                        item.zen_id = "status_bar_items"
                        local format_items = {}
                        for name, format_item in pairs(time_format_items) do
                            format_items[footer:textOptionTitles(name)] = format_item
                        end
                        for _j, footer_item in ipairs(item.sub_item_table or {}) do
                            local format_item = footer_item.text_func
                                and format_items[footer_item.text_func()]
                            if format_item then
                                footer_item.zen_id = format_item.zen_id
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
    }
end
