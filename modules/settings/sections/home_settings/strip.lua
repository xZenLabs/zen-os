-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Home settings part: the book strip widget's settings.
return function(pctx, ctx)
    local _ = require("gettext")
    local UIManager = require("ui/uimanager")
    local icons = require("common/ui/icons/inline_icon_map")
    local IconItem = require("common/ui/icon_menu_item")
    local ButtonModel = require("common/ui/nav_button_model")
    local Items = require("modules/settings/items")
    local DEFAULT_STRIP_CONTROL_TEXT_STYLE = pctx.H.DEFAULT_STRIP_CONTROL_TEXT_STYLE
    local ensure_strip_cfg = pctx.H.ensure_strip_cfg
    local custom_strip_max_books = pctx.H.custom_strip_max_books
    local responsive_strip_max_books = pctx.H.responsive_strip_max_books
    local font_label = pctx.H.font_label
    local chooser_default_font = pctx.H.chooser_default_font
    local save_home, reinit, reinit_refresh = pctx.save_home, pctx.reinit, pctx.reinit_refresh
    local interactive_item = pctx.interactive_item
    local path_label = pctx.path_label
    local choose_book = pctx.choose_book
    local choose_tag = pctx.choose_tag
    local choose_folder = pctx.choose_folder
    local refresh_widget_items = pctx.refresh_widget_items
    local toggle_strip_rows = pctx.toggle_strip_rows
    local tbr_order_item = pctx.tbr_order_item
    local show_strip_buttons = pctx.show_strip_buttons
    local reset_strip_tabs = pctx.reset_strip_tabs

    local function filter_status_item(mcfg, key, text)
        return Items.toggle{ text = text, cfg = mcfg, key = key, on_change = reinit }
    end

    local build_strip_widget_items

    local function source_label(source)
        source = type(source) == "table" and source or { kind = "recent" }
        local labels = {
            recent = _("Recent"), favorites = _("Favorites"),
            to_be_read = _("To Be Read"), authors = _("Authors"),
            series = _("Series"), languages = _("Languages"), tags = _("Tags"),
            collections = _("Collections"), custom = _("Custom books"), continue = _("Continue"),
        }
        if source.kind == "tag" then return source.value or _("Specific tag") end
        if source.kind == "status" then
            return ButtonModel.statusLabel(source.value) or _("Recent")
        end
        if source.kind == "folder" then return path_label(source.value) end
        return labels[source.kind] or _("Recent")
    end

    local function build_default_source_items(mcfg, on_change)
        local items = {}
        local function set_default_source(source)
            mcfg.default_source = source
            pctx.dcfg.strip_memory = nil
        end
        for _i, entry in ipairs(ButtonModel.builtins()) do
            if entry.source == true then
                local kind = entry.id
                items[#items + 1] = {
                    text = entry.label,
                    radio = true,
                    checked_func = function()
                        return mcfg.default_source.kind == kind
                    end,
                    callback = function()
                        set_default_source({ kind = kind })
                        save_home("reinit")
                        if on_change then on_change() end
                    end,
                }
            end
        end
        items[#items + 1] = {
            text = _("Specific tag"),
            radio = true,
            checked_func = function() return mcfg.default_source.kind == "tag" end,
            callback = function()
                choose_tag(function(tag)
                    set_default_source({ kind = "tag", value = tag })
                    mcfg.sources.tag.tag = tag
                    save_home("reinit")
                    if on_change then on_change() end
                end)
            end,
        }
        items[#items + 1] = {
            text = _("Folder"),
            radio = true,
            checked_func = function() return mcfg.default_source.kind == "folder" end,
            callback = function()
                choose_folder(function(path)
                    set_default_source({ kind = "folder", value = path })
                    save_home("reinit")
                    if on_change then on_change() end
                end)
            end,
        }
        items[#items + 1] = {
            text = _("Custom books"),
            radio = true,
            checked_func = function() return mcfg.default_source.kind == "custom" end,
            callback = function()
                set_default_source({ kind = "custom" })
                save_home("reinit")
                if on_change then on_change() end
            end,
        }
        return items
    end

    local function strip_default_source(mcfg)
        if mcfg.controls.enabled == true then
            local source = ButtonModel.firstVisibleSource(mcfg.controls)
            if source then return source end
        end
        return mcfg.default_source
    end

    local function build_custom_books_items(mcfg)
        local custom = mcfg.sources.custom
        local items = {{
            text = _("Add book"),
            enabled_func = function() return #custom.paths < custom_strip_max_books end,
            callback = function()
                choose_book(function(path)
                    for _i, existing in ipairs(custom.paths) do
                        if existing == path then return end
                    end
                    custom.paths[#custom.paths + 1] = path
                    save_home("reinit")
                end)
            end,
        }}
        for i, path in ipairs(custom.paths) do
            items[#items + 1] = {
                text = _("Remove") .. ": " .. path_label(path),
                callback = function()
                    table.remove(custom.paths, i)
                    save_home("reinit")
                end,
            }
        end
        return items
    end

    local function strip_control_style_summary(mcfg)
        local style = ensure_strip_cfg(pctx.dcfg).controls.text_style
        local weight = style.bold and _("bold") or _("regular")
        return string.format("%s, %s, %s",
            font_label(style.font_face), tostring(style.font_size), weight)
    end

    local function control_text_style() return ensure_strip_cfg(pctx.dcfg).controls.text_style end

    local function build_strip_control_font_items(mcfg)
        return {
            Items.spin{
                text_func = function()
                    local style = ensure_strip_cfg(pctx.dcfg).controls.text_style
                    return string.format("%s %s", _("Font size") .. ":", tostring(style.font_size))
                end,
                keep_menu_open = true,
                spin = function()
                    local style = ensure_strip_cfg(pctx.dcfg).controls.text_style
                    return {
                        title_text = string.format("%s %s", _("Controls"), _("font size")),
                        value = style.font_size,
                        value_min = 6,
                        value_max = 24,
                        default_value = DEFAULT_STRIP_CONTROL_TEXT_STYLE.font_size,
                    }, style
                end,
                on_set = function(value, touchmenu_instance, style)
                    style.font_size = value
                    reinit_refresh(touchmenu_instance)
                end,
            },
            {
                _zen_search_text = _("Font"), zen_id = "font",
                text_func = function()
                    local style = ensure_strip_cfg(pctx.dcfg).controls.text_style
                    return string.format("%s %s", _("Font") .. ":", font_label(style.font_face))
                end,
                keep_menu_open = true,
                callback = function(touchmenu_instance)
                    local ok_fc, FontChooser = pcall(require, "ui/widget/fontchooser")
                    if not ok_fc then return end
                    local style = ensure_strip_cfg(pctx.dcfg).controls.text_style
                    local default_font = chooser_default_font()
                    local display_face = style.font_face == "default"
                        and default_font or style.font_face
                    UIManager:show(FontChooser:new{
                        title = string.format("%s %s", _("Controls"), _("font")),
                        font_file = display_face,
                        default_font_file = default_font,
                        callback = function(file)
                            if style.font_face ~= file then
                                style.font_face = file
                                reinit_refresh(touchmenu_instance)
                            end
                        end,
                    })
                end,
                hold_callback = function(touchmenu_instance)
                    local style = ensure_strip_cfg(pctx.dcfg).controls.text_style
                    if style.font_face ~= "default" then
                        style.font_face = "default"
                        reinit_refresh(touchmenu_instance)
                    end
                end,
            },
            Items.toggle{
                text = _("Bold"), cfg = control_text_style, key = "bold", on_change = reinit_refresh,
            },
            {
                text = _("Use default style"),
                callback = function(touchmenu_instance)
                    mcfg.controls.text_style = {
                        font_face = DEFAULT_STRIP_CONTROL_TEXT_STYLE.font_face,
                        font_size = DEFAULT_STRIP_CONTROL_TEXT_STYLE.font_size,
                        bold = DEFAULT_STRIP_CONTROL_TEXT_STYLE.bold,
                    }
                    reinit_refresh(touchmenu_instance)
                end,
            },
        }
    end

    build_strip_widget_items = function()
        local mcfg = ensure_strip_cfg(pctx.dcfg)
        local recent = mcfg.sources.recent
        local items = {
            Items.toggle{
                text = _("Controls"), zen_id = "controls",
                cfg = function() return mcfg.controls end, key = "enabled", checkmark = true, on_change = reinit,
                sub_item_table_func = function()
                    return {
                        IconItem.decorate({
                            text = _("Tabs"), zen_id = "tabs",
                            _zen_settings_submenu = true,
                            keep_menu_open = true,
                            callback = function(touchmenu_instance)
                                show_strip_buttons(mcfg, touchmenu_instance)
                            end,
                        }, icons.navbar_tabs),
                        IconItem.decorate({
                            _zen_search_text = _("Font"), zen_id = "font",
                            text_func = function()
                                return _("Font") .. ": " .. strip_control_style_summary(mcfg)
                            end,
                            sub_item_table_func = function()
                                return build_strip_control_font_items(mcfg)
                            end,
                        }, icons.title),
                        IconItem.decorate({
                            text = _("Reset to defaults"),
                            separator = true,
                            keep_menu_open = true,
                            callback = function(touchmenu_instance)
                                local ConfirmBox = require("ui/widget/confirmbox")
                                UIManager:show(ConfirmBox:new{
                                    text = _("Reset Controls to defaults?"),
                                    ok_text = _("Reset"),
                                    ok_callback = function()
                                        reset_strip_tabs(mcfg)
                                        if touchmenu_instance
                                                and touchmenu_instance.updateItems then
                                            touchmenu_instance:updateItems()
                                        end
                                    end,
                                })
                            end,
                        }, icons.restart),
                    }
                end,
            },
            Items.toggle{ text = _("Show book titles"), cfg = mcfg, key = "show_strip_titles", on_change = reinit },
            Items.toggle{ text = _("Show badges"), cfg = mcfg, key = "show_badges", on_change = reinit },
            Items.toggle{
                text = _("Show page dots"), cfg = mcfg, key = "show_page_indicator", default_on = true, on_change = reinit,
            },
            Items.toggle{ text = _("Center books"), cfg = mcfg, key = "center_books", on_change = reinit },
            interactive_item(mcfg),
            {
                text = _("Two rows"), zen_id = "two_rows",
                checked_func = function() return mcfg.two_rows == true end,
                callback = function() toggle_strip_rows("strip", mcfg) end,
            },
            Items.spin{
                text_func = function()
                    return _("Max books shown") .. ": " .. tostring(mcfg.count or 4)
                end,
                keep_menu_open = true,
                spin = function()
                    local is_two = mcfg.two_rows == true
                    local responsive_max = responsive_strip_max_books(is_two)
                    local configured_count = mcfg.count or (is_two and 8 or 4)
                    return {
                        title_text = _("Max books shown"),
                        value = math.min(configured_count, responsive_max),
                        value_min = is_two and 2 or 3,
                        value_max = responsive_max,
                        ok_always_enabled = configured_count > responsive_max,
                    }
                end,
                on_set = function(value, touchmenu_instance)
                    mcfg.count = value
                    reinit_refresh(touchmenu_instance)
                end,
            },
        }
        if ctx.widget_config then return items end
        if mcfg.controls.enabled ~= true then
            table.insert(items, 1, {
                text_func = function()
                    return _("Content: ") .. source_label(mcfg.default_source)
                end,
                sub_item_table_func = function(touchmenu_instance)
                    return build_default_source_items(mcfg, function()
                        refresh_widget_items(touchmenu_instance, build_strip_widget_items)
                    end)
                end,
            })
        end
        local source = strip_default_source(mcfg)
        if mcfg.controls.enabled ~= true and source.kind == "to_be_read" then
            table.insert(items, 2, tbr_order_item())
        elseif source.kind == "recent" then
            table.insert(items, 2, {
                text = _("Recent filters"),
                sub_item_table = {
                    filter_status_item(recent, "filter_unread", _("Hide unread books")),
                    filter_status_item(recent, "filter_tbr", _("Hide on-hold books")),
                    filter_status_item(recent, "filter_finished", _("Hide finished books")),
                },
            })
        elseif source.kind == "custom" and source.paths == nil then
            table.insert(items, 2, {
                text = _("Custom books"),
                sub_item_table_func = function() return build_custom_books_items(mcfg) end,
            })
        end
        return items
    end

    pctx.build_strip_widget_items = build_strip_widget_items
end
