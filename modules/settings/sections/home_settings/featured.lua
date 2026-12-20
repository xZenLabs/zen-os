-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Home settings part: the Featured book widget's settings.
return function(pctx, ctx)
    local _ = require("gettext")
    local Items = require("modules/settings/items")
    local M = pctx.M
    local FEATURED_TEXT_STYLE_DEFAULTS = pctx.H.FEATURED_TEXT_STYLE_DEFAULTS
    local ensure_featured_text_style = pctx.H.ensure_featured_text_style
    local ensure_featured_cfg = pctx.H.ensure_featured_cfg
    local font_label = pctx.H.font_label
    local save_home, reinit = pctx.save_home, pctx.reinit
    local interactive_item = pctx.interactive_item
    local path_label = pctx.path_label
    local choose_book = pctx.choose_book
    local refresh_widget_items = pctx.refresh_widget_items

    local featured_defaults = ctx.featured_text_style_defaults or FEATURED_TEXT_STYLE_DEFAULTS
    local function featured_style(mcfg, key)
        return ensure_featured_text_style(mcfg, key, featured_defaults[key])
    end

    local progress_label_options = {
        { "off", _("Off") },
        { "percent", _("Percent") },
        { "time_left", _("Time to book end") },
        { "current_total", _("Current/total pages") },
        { "total_pages", _("Total pages") },
    }

    local function progress_label(metric)
        for _i, opt in ipairs(progress_label_options) do
            if opt[1] == metric then return opt[2] end
        end
        return _("Off")
    end

    local function build_progress_meta_items(mcfg)
        if type(mcfg.progress_meta) ~= "table" then mcfg.progress_meta = {} end
        local function progress_meta() return mcfg.progress_meta end
        local function side_items(side)
            return Items.radios{
                cfg = progress_meta, key = side, default = "off", on_change = reinit,
                options = progress_label_options,
            }
        end
        return {
            {
                text_func = function()
                    return _("Left") .. ": " .. progress_label(mcfg.progress_meta.left)
                end,
                sub_item_table = side_items("left"),
            },
            {
                text_func = function()
                    return _("Right") .. ": " .. progress_label(mcfg.progress_meta.right)
                end,
                sub_item_table = side_items("right"),
            },
        }
    end

    local function featured_text_style_summary(mcfg, key)
        local style = featured_style(mcfg, key)
        local weight = style.bold and _("bold") or _("regular")
        return string.format("%s, %s, %s", font_label(style.font_face), tostring(style.font_size), weight)
    end

    local function build_featured_text_style_items(mcfg, key, label)
        return M.buildTextStyleItems(mcfg, key, label, featured_defaults[key], reinit)
    end

    local function featured_text_style_item(mcfg, key, label, show_key)
        local item = {
            sub_title = label, zen_id = key,
            _zen_search_text = label,
            text_func = function()
                return label .. ": " .. featured_text_style_summary(mcfg, key)
            end,
            sub_item_table = build_featured_text_style_items(mcfg, key, label),
        }
        if not show_key then return item end
        item.cfg, item.key, item.default_on, item.checkmark, item.on_change = mcfg, show_key, true, true, reinit
        return Items.toggle(item)
    end

    local function build_featured_text_styles_items(mcfg)
        local items = {
            needs_refresh = true,
            refresh_func = function()
                return build_featured_text_styles_items(mcfg)
            end,
        }
        items[#items + 1] = featured_text_style_item(mcfg, "title", _("Title"))
        items[#items + 1] = featured_text_style_item(mcfg, "author", _("Author"), "show_author")
        items[#items + 1] = featured_text_style_item(mcfg, "series", _("Series"), "show_series")
        if not ctx.widget_config then
            items[#items + 1] = featured_text_style_item(
                mcfg, "description", _("Description"), "show_description")
        end
        items[#items + 1] = featured_text_style_item(
            mcfg, "progress", _("Progress labels"))
        if ctx.widget_config then
            items[#items + 1] = featured_text_style_item(mcfg, "status", _("Book status"))
            items[#items + 1] = featured_text_style_item(mcfg, "navigation", _("Button labels"), "show_navigation_labels")
        end
        return items
    end

    local function featured_text_styles_item(mcfg)
        return {
            text = _("Text styles"), zen_id = "text_styles",
            sub_item_table_func = function()
                return build_featured_text_styles_items(mcfg)
            end,
        }
    end

    local function featured_status_bar_options(mcfg)
        return {
            Items.toggle{
                text = _("Show bottom border"),
                cfg = mcfg, key = "status_bar_show_bottom_border", default_on = true, on_change = reinit,
            },
            Items.toggle{
                text = _("Bold text"), cfg = mcfg, key = "status_bar_bold_text", default_on = true, on_change = reinit,
            },
        }
    end

    local function featured_source_label(source)
        local kind = type(source) == "table" and source.kind or "recent"
        if kind == "custom" then return _("Custom") end
        if kind == "to_be_read" then return _("To Be Read") end
        return _("Recently read")
    end

    local build_featured_widget_items

    local function build_featured_source_items(mcfg, on_change)
        local function source_item(kind, label)
            return {
                text = label,
                radio = true,
                checked_func = function()
                    return mcfg.default_source.kind == kind
                end,
                callback = function()
                    if kind == "custom" and not mcfg.path then
                        choose_book(function(path)
                            mcfg.path = path
                            mcfg.default_source = { kind = kind }
                            save_home("reinit")
                            if on_change then on_change() end
                        end)
                        return
                    end
                    mcfg.default_source = { kind = kind }
                    save_home("reinit")
                    if on_change then on_change() end
                end,
            }
        end
        return {
            source_item("recent", _("Recently read")),
            source_item("to_be_read", _("To Be Read")),
            source_item("custom", _("Custom")),
        }
    end

    build_featured_widget_items = function()
        local mcfg = ensure_featured_cfg(pctx.dcfg, "featured")
        local items = {
            {
                text_func = function()
                    return _("Content: ")
                        .. featured_source_label(mcfg.default_source)
                end,
                sub_item_table_func = function(touchmenu_instance)
                    return build_featured_source_items(mcfg, function()
                        refresh_widget_items(touchmenu_instance, build_featured_widget_items)
                    end)
                end,
            },
            interactive_item(mcfg),
            Items.toggle{
                text = _("Top status bar"), zen_id = "top_status_bar",
                cfg = mcfg, key = "show_status_bar", checkmark = true,
                on_change = function()
                    -- One top bar at a time: the widget's replaces Home's.
                    if mcfg.show_status_bar and pctx.dcfg.show_status_bar ~= false then
                        pctx.dcfg.show_status_bar = false
                    end
                    save_home("reinit")
                end,
                sub_item_table = featured_status_bar_options(mcfg),
            },
            featured_text_styles_item(mcfg),
            Items.toggle{
                text = _("Progress"), zen_id = "progress",
                cfg = mcfg, key = "show_progress", default_on = true, checkmark = true, on_change = reinit,
                sub_item_table = build_progress_meta_items(mcfg),
            },
        }
        if ctx.widget_config then
            table.remove(items, 1); table.remove(items, 1); table.remove(items, 1)
        else
            table.insert(items, 2, Items.toggle{
                text = _("Title"), help_text = _("Shown above the book where the widget has room for it."),
                cfg = mcfg, key = "show_title", default_on = true, on_change = reinit,
            })
            table.insert(items, 3, Items.toggle{
                text = _("Dark banner"),
                help_text = _("Set one or two steps high, the widget is a banner with a play button. This draws it white on black."),
                cfg = mcfg, key = "banner_dark", default_on = true, on_change = reinit,
            })
        end
        if not ctx.widget_config and mcfg.default_source.kind == "custom" then
            items[#items + 1] = {
                text_func = function()
                    return _("Book") .. ": " .. path_label(mcfg.path)
                end,
                keep_menu_open = true,
                callback = function(touchmenu_instance)
                    choose_book(function(path)
                        mcfg.path = path
                        mcfg.default_source = { kind = "custom" }
                        save_home("reinit")
                        if touchmenu_instance then touchmenu_instance:updateItems() end
                    end)
                end,
            }
            items[#items + 1] = {
                text = _("Clear book"),
                enabled_func = function()
                    return type(mcfg.path) == "string" and mcfg.path ~= ""
                end,
                callback = function()
                    mcfg.path = nil
                    save_home("reinit")
                end,
            }
        end
        return items
    end

    pctx.build_featured_widget_items = build_featured_widget_items
end
