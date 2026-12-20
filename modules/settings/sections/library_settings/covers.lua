-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Library settings part: Appearance > Covers.
return function(pctx, ctx)
    local _ = require("gettext")
    local UIManager = require("ui/uimanager")
    local getFullRefreshMode = require("common/ui/refresh")
    local icons = require("common/ui/icons/inline_icon_map")
    local Accent = require("common/ui/accent")
    local Badges = require("common/ui/badges")
    local IconItem = require("common/ui/icon_menu_item")
    local settings_apply = require("modules/settings/apply")
    local appearance_items, rebuild_filechooser = pctx.appearance_items, pctx.rebuild_filechooser
    local schedule_home_rebuild_on_menu_close = pctx.schedule_home_rebuild_on_menu_close
    local config, plugin = ctx.config, ctx.plugin

    local badge_sizes = {
        { label = _("Compact"),     value = "compact"     },
        { label = _("Normal"),      value = "normal"      },
        { label = _("Large"),       value = "large"       },
        { label = _("Extra large"), value = "extra_large" },
    }
    local placeholder_styles = {
        { label = _("Ornate"),        value = "ornate"        },
        { label = _("Dark leather"),  value = "leather_dark"  },
        { label = _("Light leather"), value = "leather_light" },
        { label = _("Blank"),         value = "blank"         },
    }
    local function placeholder_style_label()
        for _i, option in ipairs(placeholder_styles) do
            if option.value == config.placeholder_cover_style then return option.label end
        end
        return placeholder_styles[1].label
    end
    local function placeholder_preview_content(option)
        return function(width, height, face, enabled)
            local Size = require("ui/size")
            local CoverUtils = require("common/books/cover_utils")
            local preview_h = math.max(1, height - 2 * (Size.padding.small + Size.border.thin))
            local bb, preview_w = CoverUtils.genStylePreview(option.value, nil, preview_h)
            if not bb then return nil end
            local preview = require("ui/widget/container/framecontainer"):new{
                padding = 0, bordersize = Size.border.thin,
                require("ui/widget/imagewidget"):new{
                    image = bb, image_disposable = true,
                    width = preview_w, height = preview_h, scale_factor = 1,
                },
            }
            return IconItem.labelWithPreview(option.label, preview,
                preview_w + 2 * Size.border.thin, width, height, face, enabled)
        end
    end
    local placeholder_style_items = {}
    for _i, option in ipairs(placeholder_styles) do
        table.insert(placeholder_style_items, {
            text = option.label, zen_id = option.value,
            radio = true,
            _zen_settings_content_func = placeholder_preview_content(option),
            checked_func = function() return placeholder_style_label() == option.label end,
            callback = function()
                config.placeholder_cover_style = option.value
                plugin:saveConfig()
                rebuild_filechooser()
                schedule_home_rebuild_on_menu_close(plugin)
            end,
        })
    end
    table.insert(appearance_items, {
        icon_glyph = icons.settings_covers,
        text = _("Covers"), zen_id = "covers",
        sub_item_table = {
            {
                text = _("Badges"),
                sub_item_table = {
                    {
                        text = _("Badge size"),
                        text_func = function()
                            local size = type(config.browser_cover_badges) == "table"
                                and config.browser_cover_badges.badge_size or "normal"
                            for _i, option in ipairs(badge_sizes) do
                                if option.value == size then return _("Badge size") .. ": " .. option.label end
                            end
                            return _("Badge size") .. ": " .. _("Normal")
                        end,
                        sub_item_table = (function()
                            local badge_size_items = {}
                            for _i, sz in ipairs(badge_sizes) do
                                local v = sz.value
                                table.insert(badge_size_items, {
                                    text = sz.label,
                                    radio = true,
                                    checked_func = function()
                                        local cur = type(config.browser_cover_badges) == "table"
                                            and config.browser_cover_badges.badge_size
                                        return (cur or "normal") == v
                                    end,
                                    callback = function()
                                        if type(config.browser_cover_badges) ~= "table" then
                                            config.browser_cover_badges = {}
                                        end
                                        config.browser_cover_badges.badge_size = v
                                        plugin:saveConfig()
                                        UIManager:setDirty(nil, getFullRefreshMode())
                                    end,
                                })
                            end
                            return badge_size_items
                        end)(),
                    },
                    {
                        text_func = function()
                            local c = type(config.browser_cover_badges) == "table"
                                and config.browser_cover_badges.badge_color
                            return _("Badge color") .. ": " .. (type(c) == "table"
                                and string.format("%d,%d,%d", c[1], c[2], c[3]) or _("Accent color"))
                        end,
                        keep_menu_open = true,
                        callback = function(touchmenu_instance)
                            local badges = type(config.browser_cover_badges) == "table"
                                and config.browser_cover_badges or {}
                            local c = badges.badge_color
                            local function save_color(color, opacity)
                                config.browser_cover_badges = badges
                                badges.badge_color = color
                                badges.badge_opacity = opacity
                                plugin:saveConfig()
                                UIManager:setDirty(nil, getFullRefreshMode())
                                if touchmenu_instance then touchmenu_instance:updateItems() end
                            end
                            UIManager:show(require("common/ui/color_wheel_widget"):new{
                                title_text = _("Badge color"),
                                back_button = true,
                                hex = type(c) == "table" and string.format("#%02X%02X%02X", c[1], c[2], c[3])
                                    or Accent.hex(config),
                                opacity = type(c) == "table" and (badges.badge_opacity or 100)
                                    or Accent.opacity(config),
                                callback = function(hex, opacity)
                                    save_color({ tonumber(hex:sub(2, 3), 16), tonumber(hex:sub(4, 5), 16),
                                        tonumber(hex:sub(6, 7), 16) }, opacity)
                                end,
                                reset_text = _("Accent color"),
                                reset_callback = function() save_color(nil, nil) end,
                            }, getFullRefreshMode())
                        end,
                    },
                    {
                        text = _("Text size"),
                        keep_menu_open = true,
                        callback = function()
                            local Screen = require("device").screen
                            local badge_scale = Badges.getBadgeScale(config)
                            -- Seed from a tile at the shipped mosaic column count:
                            -- no real tile is as narrow as the scaleBySize(20)
                            -- floor, and confirming must not shrink badges that
                            -- already render larger than that floor.
                            local columns = Screen:getWidth() > Screen:getHeight() and 4 or 3
                            local tile_w = math.floor(Screen:getWidth() / columns)
                            local box = math.max(Screen:scaleBySize(20),
                                math.floor(tile_w * 0.14))
                            UIManager:show(require("ui/widget/spinwidget"):new{
                                title_text = _("Text size"),
                                value = Badges.getBadgeFontSize(config,
                                    math.floor(box * badge_scale), 0.24, 7),
                                value_min = 6, value_max = 24, value_step = 1,
                                callback = function(spin)
                                    if type(config.browser_cover_badges) ~= "table" then
                                        config.browser_cover_badges = {}
                                    end
                                    config.browser_cover_badges.badge_font_size = spin.value
                                    plugin:saveConfig()
                                    UIManager:setDirty(nil, getFullRefreshMode())
                                end,
                            })
                        end,
                    },
                    {
                        text = _("Opening banner text size"),
                        keep_menu_open = true,
                        callback = function()
                            -- Same expression the opening banner derives today, so
                            -- confirming without moving the dial changes nothing.
                            local Screen = require("device").screen
                            local seed = math.ceil(Screen:scaleBySize(7)
                                * Badges.getBadgeScale(config))
                            local configured = type(config.opening_banner) == "table"
                                and tonumber(config.opening_banner.font_size)
                            UIManager:show(require("ui/widget/spinwidget"):new{
                                title_text = _("Opening banner text size"),
                                value = configured and math.ceil(configured) or seed,
                                value_min = 6, value_max = 24, value_step = 1,
                                callback = function(spin)
                                    if type(config.opening_banner) ~= "table" then
                                        config.opening_banner = {}
                                    end
                                    config.opening_banner.font_size = spin.value
                                    plugin:saveConfig()
                                end,
                            })
                        end,
                    },
                    {
                        text = _("Show page count"),
                        checked_func = function()
                            return type(config.browser_page_count) == "table"
                                and config.browser_page_count.show_page_count == true
                        end,
                        callback = function()
                            if type(config.browser_page_count) ~= "table" then
                                config.browser_page_count = {}
                            end
                            config.browser_page_count.show_page_count =
                                config.browser_page_count.show_page_count ~= true
                            plugin:saveConfig()
                            rebuild_filechooser()
                        end,
                    },
                    {
                        text = _("Show series number on covers"),
                        checked_func = function()
                            return type(config.browser_series_badge) == "table"
                                and config.browser_series_badge.show_series_badge == true
                        end,
                        callback = function()
                            if type(config.browser_series_badge) ~= "table" then
                                config.browser_series_badge = {}
                            end
                            config.browser_series_badge.show_series_badge =
                                config.browser_series_badge.show_series_badge ~= true
                            plugin:saveConfig()
                            rebuild_filechooser()
                        end,
                    },
                    {
                        text = _("Show favorite badge"),
                        checked_func = function()
                            return type(config.browser_cover_badges) == "table"
                                and config.browser_cover_badges.show_favorite_badge == true
                        end,
                        callback = function()
                            if type(config.browser_cover_badges) ~= "table" then
                                config.browser_cover_badges = {}
                            end
                            config.browser_cover_badges.show_favorite_badge =
                                config.browser_cover_badges.show_favorite_badge ~= true
                            plugin:saveConfig()
                            rebuild_filechooser()
                        end,
                    },
                    {
                        text = _("Show new banner"),
                        checked_func = function()
                            return type(config.browser_cover_badges) == "table"
                                and config.browser_cover_badges.show_new_banner == true
                        end,
                        callback = function()
                            if type(config.browser_cover_badges) ~= "table" then
                                config.browser_cover_badges = {}
                            end
                            config.browser_cover_badges.show_new_banner =
                                config.browser_cover_badges.show_new_banner ~= true
                            plugin:saveConfig()
                            UIManager:setDirty(nil, getFullRefreshMode())
                        end,
                    },
                    {
                        text = _("Show progress bar"),
                        checked_func = function()
                            return type(config.browser_cover_badges) == "table"
                                and config.browser_cover_badges.show_native_progress_bar == true
                        end,
                        callback = function()
                            if type(config.browser_cover_badges) ~= "table" then
                                config.browser_cover_badges = {}
                            end
                            config.browser_cover_badges.show_native_progress_bar =
                                config.browser_cover_badges.show_native_progress_bar ~= true
                            plugin:saveConfig()
                            UIManager:setDirty(nil, getFullRefreshMode())
                        end,
                    },
                    {
                        text = _("Show reading progress"),
                        checked_func = function()
                            return type(config.browser_cover_badges) == "table"
                                and config.browser_cover_badges.show_mosaic_progress == true
                        end,
                        callback = function()
                            if type(config.browser_cover_badges) ~= "table" then
                                config.browser_cover_badges = {}
                            end
                            config.browser_cover_badges.show_mosaic_progress =
                                config.browser_cover_badges.show_mosaic_progress ~= true
                            plugin:saveConfig()
                            UIManager:setDirty(nil, getFullRefreshMode())
                        end,
                    },
                },
            },
            {
                text = _("Uniform covers"),
                checked_func = function()
                    return type(config.features) == "table"
                        and config.features.browser_cover_mosaic_uniform == true
                end,
                checkmark_callback = function()
                    if type(config.features) ~= "table" then config.features = {} end
                    config.features.browser_cover_mosaic_uniform =
                        config.features.browser_cover_mosaic_uniform ~= true
                    plugin:saveConfig()
                    settings_apply.prompt_restart()
                end,
                sub_item_table = {
                    {
                        text = "2:3 " .. _("(standard)"),
                        radio = true,
                        checked_func = function()
                            return config.uniform_cover_ratio ~= "3:4"
                        end,
                        callback = function()
                            config.uniform_cover_ratio = "2:3"
                            plugin:saveConfig()
                            local ui = require("apps/filemanager/filemanager").instance
                            if ui and ui.file_chooser then ui.file_chooser:updateItems() end
                        end,
                    },
                    {
                        text = "3:4 " .. _("(Kindle)"),
                        radio = true,
                        checked_func = function()
                            return config.uniform_cover_ratio == "3:4"
                        end,
                        callback = function()
                            config.uniform_cover_ratio = "3:4"
                            plugin:saveConfig()
                            local ui = require("apps/filemanager/filemanager").instance
                            if ui and ui.file_chooser then ui.file_chooser:updateItems() end
                        end,
                    },
                },
            },
            {
                text = _("Dim finished books"),
                checked_func = function()
                    return type(config.browser_cover_badges) == "table"
                        and config.browser_cover_badges.dim_finished_books == true
                end,
                callback = function()
                    if type(config.browser_cover_badges) ~= "table" then
                        config.browser_cover_badges = {}
                    end
                    config.browser_cover_badges.dim_finished_books =
                        config.browser_cover_badges.dim_finished_books ~= true
                    plugin:saveConfig()
                    local ui = require("apps/filemanager/filemanager").instance
                    if ui and ui.file_chooser then ui.file_chooser:updateItems() end
                    UIManager:setDirty(nil, getFullRefreshMode())
                end,
            },
            {
                text = _("Rounded cover corners"),
                checked_func = function()
                    return type(config.features) == "table"
                        and config.features.browser_cover_rounded_corners == true
                end,
                callback = function()
                    if type(config.features) ~= "table" then config.features = {} end
                    config.features.browser_cover_rounded_corners =
                        config.features.browser_cover_rounded_corners ~= true
                    plugin:saveConfig()
                    rebuild_filechooser()
                    schedule_home_rebuild_on_menu_close(plugin)
                end,
            },
            {
                text = _("Placeholder covers"), zen_id = "placeholder_covers",
                text_func = function()
                    return _("Placeholder covers") .. ": " .. placeholder_style_label()
                end,
                sub_item_table = placeholder_style_items,
            },
            {
                text = _("Show title below cover (mosaic)"),
                checked_func = function()
                    return type(config.mosaic_title_strip) == "table"
                        and config.mosaic_title_strip.show_title == true
                end,
                callback = function()
                    if type(config.mosaic_title_strip) ~= "table" then
                        config.mosaic_title_strip = {}
                    end
                    config.mosaic_title_strip.show_title =
                        config.mosaic_title_strip.show_title ~= true
                    plugin:saveConfig()
                    rebuild_filechooser()
                end,
            },
            {
                text = _("Show author below cover (mosaic)"),
                checked_func = function()
                    return type(config.mosaic_title_strip) == "table"
                        and config.mosaic_title_strip.show_author == true
                end,
                callback = function()
                    if type(config.mosaic_title_strip) ~= "table" then
                        config.mosaic_title_strip = {}
                    end
                    config.mosaic_title_strip.show_author =
                        config.mosaic_title_strip.show_author ~= true
                    plugin:saveConfig()
                    rebuild_filechooser()
                end,
            },
        },
    })
end
