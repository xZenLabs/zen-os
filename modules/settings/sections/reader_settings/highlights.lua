-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Reader settings part: the Highlight and Lookup rows, with highlight colours.
return function(pctx, ctx)
    local _ = require("gettext")
    local T = require("ffi/util").template
    local UIManager = require("ui/uimanager")
    local getFullRefreshMode = require("common/ui/refresh")
    local ReaderThemes = require("common/reader/themes")
    local HighlightColors = require("modules/reader/highlights/names/colors")
    local ColorGrid = require("modules/reader/highlights/names/color_grid")
    local Screen = require("device").screen
    local icons = require("common/ui/icons/inline_icon_map")
    local Items = require("modules/settings/items")
    local config, plugin = ctx.config, ctx.plugin
    local make_enable_feature_item = pctx.make_enable_feature_item
    local lookup_cfg = Items.field(config, "highlight_lookup")
    local function save_config() plugin:saveConfig() end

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

    local function make_plugin_item(cfg, slot, setting, text, help_text)
        return Items.toggle{
            text = text,
            help_text = help_text,
            show_func = function() return hasPlugin(slot) end,
            cfg = cfg, key = setting, default_on = true, on_change = save_config,
        }
    end

    local function make_other_items_item(section, help_text)
        return Items.toggle{
            text = _("Show other items"),
            help_text = help_text,
            cfg = Items.field(config, section), key = "allow_unknown_items", on_change = save_config,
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
        require("modules/reader/highlights/names").apply(plugin)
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
            orig_item = color_name,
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

    local function build_color_items()
        local settings = highlight_settings()
        local color_items = {}
        for _i, color_name in ipairs(HighlightColors.keys(settings)) do
            color_items[#color_items + 1] = color_slot_item(color_name)
        end
        color_items[#color_items + 1] = {
            text = _("Reset colors and names"),
            arrange_pinned_last = true,
            enabled_func = function()
                if settings.color_slots ~= nil then return true end
                for _i, color in ipairs(HighlightColors.builtin()) do
                    if settings.color_names[color.key] or settings.color_codes[color.key] then
                        return true
                    end
                end
                return false
            end,
            callback = function()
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
            end,
        }
        return color_items
    end

    local function show_colors()
        require("common/ui/zen_arrange_list").show{
            title = _("Colors"), plugin = plugin, item_table = build_color_items(),
            refresh_func = build_color_items,
            add_callback = function(menu_proxy)
                show_color_dialog(_("New highlight color"), "#ffff33", function(hex)
                    HighlightColors.add(highlight_settings(), hex)
                    save_highlights()
                end, menu_proxy)
            end,
            callback = function(sort_widget)
                local settings, order = highlight_settings(), {}
                for _i, item in ipairs(sort_widget.item_table) do
                    if item.orig_item then order[#order + 1] = item.orig_item end
                end
                local current = HighlightColors.keys(settings)
                if table.concat(order, ",") == table.concat(current, ",") then return end
                settings.color_slots = order
                save_highlights()
            end,
        }
    end

    local function make_highlight_items()
        local items = {
            {
                text = _("Menu items"), zen_id = "menu_items",
                _zen_settings_submenu = true,
                keep_menu_open = true,
                callback = function()
                    local MenuItems = require("modules/reader/selection/highlight_menu_items")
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
                    -- Fixed slot in the selection menu, so a toggle that can't be arranged.
                    sort_items[#sort_items + 1] = Items.toggle{
                        text = _("Wikipedia"), arrange_pinned_last = true,
                        cfg = settings, key = "show_wikipedia", on_change = save_config,
                    }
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
                text = _("Colors"), zen_id = "colors",
                _zen_settings_submenu = true,
                keep_menu_open = true,
                callback = show_colors,
            },
            {
                text_func = function()
                    return T(_("Color picker layout: %1 × %2"), ColorGrid.size(highlight_settings()))
                end,
                zen_id = "color_grid", keep_menu_open = true,
                callback = function(touchmenu_instance)
                    local settings = highlight_settings()
                    local hexes = {}
                    for i, key in ipairs(HighlightColors.keys(settings)) do
                        hexes[i] = settings.color_codes[key] or HighlightColors.defaultHex(key) or "#cccccc"
                    end
                    local columns, rows = ColorGrid.size(settings)
                    require("modules/settings/sections/reader_settings/color_grid_dialog").show(hexes, columns, rows,
                        function(new_columns, new_rows)
                            settings.color_columns, settings.color_rows = new_columns, new_rows
                            save_config()
                            touchmenu_instance:updateItems()
                        end)
                end,
            },
            Items.toggle{
                text = _("Choose color when highlighting"),
                cfg = highlight_settings, key = "choose_color", on_change = save_config,
            },
            Items.toggle{
                text = _("Show labels"),
                cfg = highlight_settings, key = "show_labels", on_change = save_config,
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
        }
        return items
    end

    -- Companion plugin buttons, toggled per menu. Highlight keeps Wikipedia in Menu items; AI Dictionary only adds highlight actions.
    local function with_plugin_items(items, cfg, highlight)
        if not highlight then
            items[#items + 1] = Items.toggle{
                text = _("Show Wikipedia"),
                cfg = cfg, key = "show_wikipedia", on_change = save_config,
            }
        end
        items[#items + 1] = make_plugin_item(cfg, "xray", "show_xray", _("Show X-Ray"))
        items[#items + 1] = make_plugin_item(cfg, "koassistant", "show_koassistant", _("Show KOAssistant"))
        if highlight then
            -- Slot is the folder name on newer KOReader, the plugin's own name on older.
            items[#items + 1] = make_plugin_item(cfg, { "AI_Dictionary", "benedict" }, "show_aidictionary",
                _("Show AI Dictionary"))
        end
        items[#items + 1] = make_plugin_item(cfg, "assistant", "show_ai_assistant", _("Show AI assistant"),
            _("Show a button for the Assistant plugin, if installed."))
        return items
    end

    function pctx.highlight_item()
        return {
            icon_glyph = icons.edit,
            text = _("Highlight"), zen_id = "highlight",
            sub_item_table_func = function()
                local items = make_highlight_items()
                table.insert(items, 1, make_enable_feature_item("highlight_lookup", _("Zen highlight menu")))
                return with_plugin_items(items, lookup_cfg, true)
            end,
        }
    end

    function pctx.lookup_item()
        local dict_cfg = Items.field(config, "dict_quick_lookup")
        return {
            icon_glyph = icons.search,
            text = _("Lookup"), zen_id = "lookup",
            sub_item_table = with_plugin_items({
                make_enable_feature_item("dict_quick_lookup", _("Zen quick lookup")),
                Items.toggle{
                    text = _("Show labels"),
                    cfg = dict_cfg, key = "show_labels", on_change = save_config,
                },
                Items.toggle{
                    text = _("Dock to bottom"),
                    cfg = dict_cfg, key = "bottom_sheet", default_on = true, on_change = save_config,
                },
                Items.toggle{
                    text = _("Swipe gesture to close"),
                    help_text = _("Swipe down on the title or buttons, or sideways when there is only one dictionary result, to close the popup."),
                    cfg = dict_cfg, key = "swipe_to_close", on_change = save_config,
                },
                make_other_items_item("dict_quick_lookup",
                    _("Show other KOReader quick lookup options alongside Zen buttons.")),
            }, dict_cfg),
        }
    end

    pctx.show_color_dialog = show_color_dialog
end
