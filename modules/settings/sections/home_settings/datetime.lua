-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Home settings part: the Date and time widget's settings.
return function(pctx, ctx)
    local _ = require("gettext")
    local UIManager = require("ui/uimanager")
    local Items = require("modules/settings/items")
    local DEFAULT_DATETIME_FONT_SIZES = pctx.H.DEFAULT_DATETIME_FONT_SIZES
    local DEFAULT_DATETIME_MAX_FONT_SIZE = pctx.H.DEFAULT_DATETIME_MAX_FONT_SIZE
    local MAX_DATETIME_FONT_SIZE = pctx.H.MAX_DATETIME_FONT_SIZE
    local ensure_datetime_cfg = pctx.H.ensure_datetime_cfg
    local ensure_datetime_text_style = pctx.H.ensure_datetime_text_style
    local font_label = pctx.H.font_label
    local chooser_default_font = pctx.H.chooser_default_font
    local reinit_refresh = pctx.reinit_refresh

    local function datetime_style_summary(mcfg, key)
        local style = ensure_datetime_text_style(mcfg, key)
        local size = mcfg.automatic_font_size ~= false
            and _("Automatic") or tostring(style.font_size)
        return font_label(style.font_face) .. ", " .. size
    end

    local function build_datetime_text_style_items(mcfg, key, label)
        return {
            Items.spin{
                text_func = function()
                    local style = ensure_datetime_text_style(mcfg, key)
                    return string.format("%s %s", _("Font size") .. ":", tostring(style.font_size))
                end,
                keep_menu_open = true,
                spin = function()
                    local style = ensure_datetime_text_style(mcfg, key)
                    return {
                        title_text = string.format("%s %s", label, _("font size")),
                        value = style.font_size,
                        value_min = key == "time" and 8 or 6,
                        value_max = key == "time" and 160 or 80,
                        default_value = DEFAULT_DATETIME_FONT_SIZES[key],
                    }, style
                end,
                on_set = function(value, touchmenu_instance, style)
                    style.font_size = value
                    mcfg.automatic_font_size = false
                    reinit_refresh(touchmenu_instance)
                end,
            },
            {
                _zen_search_text = _("Font"),
                text_func = function()
                    return string.format("%s %s", _("Font") .. ":",
                        font_label(ensure_datetime_text_style(mcfg, key).font_face))
                end,
                keep_menu_open = true,
                callback = function(touchmenu_instance)
                    local ok_fc, FontChooser = pcall(require, "ui/widget/fontchooser")
                    if not ok_fc then return end
                    local style = ensure_datetime_text_style(mcfg, key)
                    local default_font = chooser_default_font()
                    local display_face = style.font_face == "default"
                        and default_font or style.font_face
                    UIManager:show(FontChooser:new{
                        title = string.format("%s %s", label, _("font")),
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
                    local style = ensure_datetime_text_style(mcfg, key)
                    if style.font_face ~= "default" then
                        style.font_face = "default"
                        reinit_refresh(touchmenu_instance)
                    end
                end,
            },
            {
                text = _("Use default style"),
                callback = function(touchmenu_instance)
                    mcfg.text_styles[key] = {
                        font_face = "default",
                        font_size = DEFAULT_DATETIME_FONT_SIZES[key],
                    }
                    reinit_refresh(touchmenu_instance)
                end,
            },
        }
    end

    local function build_datetime_items()
        local mcfg = ensure_datetime_cfg(pctx.dcfg)
        return {
            Items.toggle{
                text = _("Automatic font size"),
                cfg = mcfg, key = "automatic_font_size", default_on = true, on_change = reinit_refresh,
            },
            Items.spin{
                text_func = function()
                    return string.format("%s %s", _("Maximum font size:"),
                        tostring(mcfg.max_font_size))
                end,
                enabled_func = function() return mcfg.automatic_font_size ~= false end,
                keep_menu_open = true,
                spin = function()
                    return {
                        title_text = _("Time") .. " " .. _("font size"),
                        value = mcfg.max_font_size,
                        value_min = 8,
                        value_max = MAX_DATETIME_FONT_SIZE,
                        default_value = DEFAULT_DATETIME_MAX_FONT_SIZE,
                    }
                end,
                on_set = function(value, touchmenu_instance)
                    mcfg.max_font_size = value
                    reinit_refresh(touchmenu_instance)
                end,
            },
            {
                _zen_search_text = _("Time"),
                text_func = function()
                    return _("Time") .. ": " .. datetime_style_summary(mcfg, "time")
                end,
                sub_item_table = build_datetime_text_style_items(mcfg, "time", _("Time")),
            },
            {
                _zen_search_text = _("Date"),
                text_func = function()
                    return _("Date") .. ": " .. datetime_style_summary(mcfg, "date")
                end,
                sub_item_table = build_datetime_text_style_items(mcfg, "date", _("Date")),
            },
        }
    end

    pctx.build_datetime_items = build_datetime_items
end
