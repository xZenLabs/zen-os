-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Home settings part: the Quotes widget's settings.
return function(pctx, ctx)
    local _ = require("gettext")
    local T = require("ffi/util").template
    local HomeQuotes = require("modules/library/home/quotes")
    local Items = require("modules/settings/items")
    local save_home, reinit, reinit_refresh = pctx.save_home, pctx.reinit, pctx.reinit_refresh
    local function quotes() return pctx.dcfg.quotes end

    local function build_quotes_items()
        local function quote_sources()
            if type(pctx.dcfg.quotes.sources) ~= "table" then
                pctx.dcfg.quotes.sources = { default = true }
            end
            return pctx.dcfg.quotes.sources
        end
        local function source_item(label, key)
            return Items.toggle{
                text = label,
                keep_menu_open = true,
                cfg = quote_sources, key = key,
                on_change = function()
                    local sources = quote_sources()
                    if not sources.default and not sources.custom and not sources.annotations then
                        sources.default = true
                    end
                    save_home("reinit")
                end,
            }
        end
        local function quote_font_size()
            return pctx.dcfg.quotes.font_size or 12
        end
        local sources = quote_sources()
        if type(pctx.dcfg.quotes.custom_files) ~= "table" then
            if sources.custom == true then
                pctx.dcfg.quotes.custom_files = { ["quotes.lua"] = true }
            else
                pctx.dcfg.quotes.custom_files = {}
            end
        elseif sources.custom ~= true then
            pctx.dcfg.quotes.custom_files = {}
        end
        local function custom_quote_files()
            return pctx.dcfg.quotes.custom_files
        end
        local function has_selected_custom_file()
            for filename, selected in pairs(custom_quote_files()) do
                if filename and selected == true then return true end
            end
            return false
        end
        local function custom_quote_items()
            local items = {}
            for _i, filename in ipairs(HomeQuotes.listFiles(pctx.dcfg.quotes)) do
                local quote_file = filename
                items[#items + 1] = {
                    text = quote_file:sub(1, -5),
                    keep_menu_open = true,
                    checked_func = function()
                        return custom_quote_files()[quote_file] == true
                    end,
                    callback = function()
                        local files = custom_quote_files()
                        if files[quote_file] == true then
                            files[quote_file] = nil
                        else
                            files[quote_file] = true
                        end
                        local selected = has_selected_custom_file()
                        sources.custom = selected
                        if not selected and not sources.default and not sources.annotations then
                            sources.default = true
                        end
                        save_home("reinit")
                    end,
                }
            end
            return items
        end
        sources.custom = has_selected_custom_file()
        if not sources.custom and not sources.default and not sources.annotations then
            sources.default = true
        end
        local source_items = {
            source_item(_("Default quotes"), "default"),
            {
                text = _("Custom quotes"),
                sub_item_table_func = custom_quote_items,
            },
        }
        source_items[#source_items + 1] =
            source_item(_("Annotations"), "annotations")
        local items = {
            {
                text = _("Quote sources"),
                sub_item_table = source_items,
            },
            {
                text = _("New quote"),
                sub_item_table = {
                    {
                        text = _("Daily"),
                        checked_func = function()
                            return pctx.dcfg.quotes.rotation ~= "refresh"
                        end,
                        callback = function()
                            pctx.dcfg.quotes.rotation = "daily"
                            save_home("reinit")
                        end,
                    },
                    {
                        text = _("On Home refresh"),
                        checked_func = function()
                            return pctx.dcfg.quotes.rotation == "refresh"
                        end,
                        callback = function()
                            pctx.dcfg.quotes.rotation = "refresh"
                            save_home("reinit")
                        end,
                    },
                },
            },
            Items.toggle{
                text = _("Automatic font size"), cfg = quotes, key = "automatic_font_size", on_change = reinit_refresh,
            },
        }

        items[#items + 1] = Items.spin{
            text_func = function()
                return string.format("%s %s", _("Maximum font size:"),
                    tostring(pctx.dcfg.quotes.max_font_size or 14))
            end,
            enabled_func = function()
                return pctx.dcfg.quotes.automatic_font_size == true
            end,
            keep_menu_open = true,
            spin = function()
                return {
                    title_text = _("Maximum quote font size"),
                    value = pctx.dcfg.quotes.max_font_size or 14,
                    value_min = 4,
                    value_max = 32,
                    default_value = 14,
                }
            end,
            on_set = function(value, touchmenu_instance)
                pctx.dcfg.quotes.max_font_size = value
                reinit_refresh(touchmenu_instance)
            end,
        }
        items[#items + 1] = Items.spin{
            text_func = function()
                return string.format("%s %s", _("Font size") .. ":", tostring(quote_font_size()))
            end,
            enabled_func = function()
                return pctx.dcfg.quotes.automatic_font_size ~= true
            end,
            keep_menu_open = true,
            spin = function()
                return {
                    title_text = _("Quote font size"),
                    value = quote_font_size(),
                    value_min = 4,
                    value_max = 32,
                    default_value = 12,
                }
            end,
            on_set = function(value, touchmenu_instance)
                pctx.dcfg.quotes.font_size = value
                pctx.dcfg.quotes.font_size_override = true
                reinit_refresh(touchmenu_instance)
            end,
        }

        -- Card: a label, the quote from the left and its book under it, for a tile beside others.
        local styles = { { "centered", _("Centered") }, { "card", _("Card") } }
        table.insert(items, 1, {
            text_func = function()
                return T(_("Style: %1"), pctx.dcfg.quotes.style == "card" and styles[2][2] or styles[1][2])
            end,
            sub_item_table = Items.radios{ cfg = quotes, key = "style", options = styles, default = "centered",
                on_change = reinit_refresh },
        })
        items[#items + 1] = Items.toggle{
            text = _("Show author"), cfg = quotes, key = "show_author", default_on = true, on_change = reinit,
        }
        items[#items + 1] = Items.toggle{
            text = _("Show title"), cfg = quotes, key = "show_title", default_on = true, on_change = reinit,
        }
        return items
    end

    pctx.build_quotes_items = build_quotes_items
end
