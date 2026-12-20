-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Home settings part: the Reading goals and Stats widgets' settings.
return function(pctx, ctx)
    local _ = require("gettext")
    local ReadingGoals = require("common/books/reading_goals")
    local Items = require("modules/settings/items")
    local MIN_GOALS_FONT_SIZE = pctx.H.MIN_GOALS_FONT_SIZE
    local DEFAULT_GOALS_FONT_SIZE = pctx.H.DEFAULT_GOALS_FONT_SIZE
    local MAX_GOALS_FONT_SIZE = pctx.H.MAX_GOALS_FONT_SIZE
    local DEFAULT_STATS_FONT_SIZE = pctx.H.DEFAULT_STATS_FONT_SIZE
    local DEFAULT_STATS_MAX_FONT_SIZE = pctx.H.DEFAULT_STATS_MAX_FONT_SIZE
    local MAX_STATS_FONT_SIZE = pctx.H.MAX_STATS_FONT_SIZE
    local ensure_module_cfg = pctx.H.ensure_module_cfg
    local save_home, reinit, reinit_refresh = pctx.save_home, pctx.reinit, pctx.reinit_refresh

    local function build_goals_items()
        local goals_cfg = ensure_module_cfg(pctx.dcfg, "reading_goals")
        local items = { Items.spin{
            text_func = function()
                return string.format("%s %s", _("Font size") .. ":",
                    tostring(goals_cfg.font_size or DEFAULT_GOALS_FONT_SIZE))
            end,
            keep_menu_open = true,
            spin = function()
                return {
                    title_text = _("Reading goals font size"),
                    value = goals_cfg.font_size or DEFAULT_GOALS_FONT_SIZE,
                    value_min = MIN_GOALS_FONT_SIZE,
                    value_max = MAX_GOALS_FONT_SIZE,
                    default_value = DEFAULT_GOALS_FONT_SIZE,
                }
            end,
            on_set = function(value, touchmenu_instance)
                goals_cfg.font_size = value
                goals_cfg.font_size_override = true
                reinit_refresh(touchmenu_instance)
            end,
        } }
        local shared_items = ReadingGoals.settingsItems(pctx.dcfg.goals, function()
            save_home("reinit")
        end)
        for _i, item in ipairs(shared_items) do items[#items + 1] = item end
        return items
    end

    local stats_field_options = {
        { "today_pages", _("Pages today") },
        { "today_duration", _("Time today") },
        { "streak", _("Day streak") },
        { "week_pages", _("Pages this week") },
        { "week_duration", _("Time this week") },
    }
    local stats_field_labels = {}
    for _i, option in ipairs(stats_field_options) do
        stats_field_labels[option[1]] = option[2]
    end
    local function triplet() return pctx.dcfg.middle_stats_triplet end

    local function stats_style_summary(stats_cfg)
        local size = stats_cfg.automatic_font_size ~= false
            and _("Automatic") or tostring(stats_cfg.font_size or DEFAULT_STATS_FONT_SIZE)
        return size
    end

    local function build_stats_triplet_items()
        local stats_cfg = ensure_module_cfg(pctx.dcfg, "stats_triplet")
        local items = {
            Items.toggle{
                text = _("Automatic font size"),
                cfg = stats_cfg, key = "automatic_font_size", default_on = true, on_change = reinit_refresh,
            },
            Items.spin{
                text_func = function()
                    return string.format("%s %s", _("Maximum font size:"),
                        tostring(stats_cfg.max_font_size or DEFAULT_STATS_MAX_FONT_SIZE))
                end,
                enabled_func = function()
                    return stats_cfg.automatic_font_size ~= false
                end,
                keep_menu_open = true,
                spin = function()
                    return {
                        title_text = _("Stats font size"),
                        value = stats_cfg.max_font_size or DEFAULT_STATS_MAX_FONT_SIZE,
                        value_min = 8,
                        value_max = MAX_STATS_FONT_SIZE,
                        default_value = DEFAULT_STATS_MAX_FONT_SIZE,
                    }
                end,
                on_set = function(value, touchmenu_instance)
                    stats_cfg.max_font_size = value
                    stats_cfg.automatic_font_size = false
                    reinit_refresh(touchmenu_instance)
                end,
            },
            Items.spin{
                text_func = function()
                    return string.format("%s %s", _("Font size") .. ":",
                        stats_style_summary(stats_cfg))
                end,
                enabled_func = function()
                    return stats_cfg.automatic_font_size == false
                end,
                keep_menu_open = true,
                spin = function()
                    return {
                        title_text = _("Stats font size"),
                        value = stats_cfg.font_size or DEFAULT_STATS_FONT_SIZE,
                        value_min = 8,
                        value_max = MAX_STATS_FONT_SIZE,
                        default_value = DEFAULT_STATS_FONT_SIZE,
                    }
                end,
                on_set = function(value, touchmenu_instance)
                    stats_cfg.font_size = value
                    stats_cfg.automatic_font_size = false
                    reinit_refresh(touchmenu_instance)
                end,
            },
            {
                text = _("Stat separators"),
                sub_item_table = {
                    {
                        text = _("Dividing lines"),
                        radio = true,
                        checked_func = function()
                            return stats_cfg.stat_style ~= "outline" and stats_cfg.stat_style ~= "none"
                        end,
                        callback = function()
                            stats_cfg.stat_style = "divider"
                            save_home("reinit")
                        end,
                    },
                    Items.radio{
                        text = _("Outlined boxes"), cfg = stats_cfg, key = "stat_style", value = "outline",
                        on_change = reinit,
                    },
                    Items.radio{
                        text = _("None"), cfg = stats_cfg, key = "stat_style", value = "none", on_change = reinit,
                    },
                },
            },
        }
        for slot = 1, 3 do
            items[#items + 1] = {
                text_func = function()
                    local cur = pctx.dcfg.middle_stats_triplet[slot] or "today_pages"
                    return _("Stat slot ") .. tostring(slot) .. ": "
                        .. (stats_field_labels[cur] or stats_field_labels.today_pages)
                end,
                sub_item_table = Items.radios{
                    cfg = triplet, key = slot, default = "today_pages", on_change = reinit,
                    options = stats_field_options,
                },
            }
        end
        return items
    end

    pctx.build_goals_items, pctx.build_stats_triplet_items = build_goals_items, build_stats_triplet_items
end
