-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Library settings part: Appearance > Layout, list and mosaic density, and the scroll bar.
return function(pctx, ctx)
    local _ = require("gettext")
    local UIManager = require("ui/uimanager")
    local getFullRefreshMode = require("common/ui/refresh")
    local icons = require("common/ui/icons/inline_icon_map")
    local IconItem = require("common/ui/icon_menu_item")
    local settings_apply = require("modules/settings/apply")
    local config, plugin, save_and_apply = ctx.config, ctx.plugin, ctx.save_and_apply
    local rebuild_filechooser, appearance_items = pctx.rebuild_filechooser, pctx.appearance_items

    -- Layout density

    local function get_bim()
        local ok, bim = pcall(require, "bookinfomanager")
        return ok and bim or nil
    end
    local function get_fc()
        local ok, FM = pcall(require, "apps/filemanager/filemanager")
        local fm = ok and FM and FM.instance
        return fm and fm.file_chooser or nil
    end
    local function layout_value(key, default)
        local bim, fc = get_bim(), get_fc()
        return (fc and fc[key]) or (bim and bim:getSetting(key)) or default
    end
    local function save_layout(values, touchmenu_instance)
        local bim = get_bim()
        if not bim then return end
        local fc = get_fc()
        local ok, fc_class = pcall(require, "ui/widget/filechooser")
        for key, value in pairs(values) do
            bim:saveSetting(key, value)
            if fc then fc[key] = value end
            if ok then fc_class[key] = value end
        end
        if fc then fc:updateItems() end
        if touchmenu_instance then touchmenu_instance:updateItems() end
    end
    local mosaic_items = {}
    for _i, orientation in ipairs({ "portrait", "landscape" }) do
        local portrait = orientation == "portrait"
        local cols_key, rows_key = "nb_cols_" .. orientation, "nb_rows_" .. orientation
        local default_cols, default_rows = portrait and 3 or 4, 2
        mosaic_items[#mosaic_items + 1] = {
            text = portrait and _("Portrait") or _("Landscape"), zen_id = orientation,
            text_func = function()
                return (portrait and _("Portrait") or _("Landscape")) .. ": "
                    .. layout_value(cols_key, default_cols) .. " × " .. layout_value(rows_key, default_rows)
            end,
            keep_menu_open = true,
            callback = function(touchmenu_instance)
                UIManager:show(require("modules/settings/sections/library_settings/mosaic_layout_dialog").new{
                    title = portrait and _("Portrait mosaic mode") or _("Landscape mosaic mode"),
                    portrait = portrait,
                    columns = layout_value(cols_key, default_cols), rows = layout_value(rows_key, default_rows),
                    callback = function(columns, rows)
                        save_layout({ [cols_key] = columns, [rows_key] = rows }, touchmenu_instance)
                    end,
                })
            end,
        }
    end
    mosaic_items[#mosaic_items + 1] = {
        text = _("Reset to default"), zen_id = "reset",
        keep_menu_open = true,
        callback = function(touchmenu_instance)
            save_layout({ nb_cols_portrait = 3, nb_rows_portrait = 2,
                nb_cols_landscape = 4, nb_rows_landscape = 2 }, touchmenu_instance)
        end,
    }
    local list_items = {
        {
            text = _("Items per page"), zen_id = "files_per_page",
            text_func = function()
                return _("Items per page") .. ": " .. math.min(layout_value("files_per_page", 5),
                    require("common/books/cover_utils").MAX_FILES_PER_PAGE)
            end,
            keep_menu_open = true,
            callback = function(touchmenu_instance)
                local max_fpp = require("common/books/cover_utils").MAX_FILES_PER_PAGE
                UIManager:show(require("ui/widget/spinwidget"):new{
                    title_text = _("Items per page"), zen_id = "files_per_page", value = math.min(layout_value("files_per_page", 5), max_fpp),
                    value_min = 4, value_max = max_fpp, default_value = 5,
                    callback = function(spin) save_layout({ files_per_page = spin.value }, touchmenu_instance) end,
                })
            end,
        },
    }
    local ListFields = require("common/ui/library_list_fields")
    local list_labels = {
        title = _("Title"), filename = _("Filename"), authors = _("Authors"), series = _("Series"),
        tags = _("Tags"), pages = _("Pages"), filetype = _("File type"), read_status = _("Read status"),
        language = _("Language"), file_size = _("File size"),
    }
    local function show_detailed_items()
        if type(config.browser_list_item_layout) ~= "table" then config.browser_list_item_layout = {} end
        local cfg = config.browser_list_item_layout
        if type(cfg.show) ~= "table" then cfg.show = {} end
        local sort_items = {}
        for _i, id in ipairs(ListFields.order(cfg)) do
            sort_items[#sort_items + 1] = {
                text = list_labels[id], orig_item = id,
                checked_func = function() return ListFields.enabled(cfg, id) end,
                callback = function()
                    cfg.show[id] = not ListFields.enabled(cfg, id)
                    plugin:saveConfig()
                    rebuild_filechooser()
                end,
            }
        end
        require("common/ui/zen_arrange_list").show{
            title = _("Detailed list items"), item_table = sort_items, plugin = plugin,
            callback = function()
                local order = {}
                for _i, item in ipairs(sort_items) do order[#order + 1] = item.orig_item end
                cfg.order = order
                plugin:saveConfig()
                rebuild_filechooser()
            end,
        }
    end
    list_items[#list_items + 1] = IconItem.decorate({
        text = _("Detailed list items"), zen_id = "detailed_list_items", _zen_settings_submenu = true, keep_menu_open = true,
        _zen_search_items_func = function()
            local search_items = {}
            for _i, id in ipairs(ListFields.order()) do
                search_items[#search_items + 1] = { text = list_labels[id], _zen_search_open = show_detailed_items }
            end
            return search_items
        end,
        callback = show_detailed_items,
    }, icons.details)
    list_items[#list_items + 1] = {
        text = _("Show progress bar"), zen_id = "show_progress_bar",
        checked_func = function()
            local cfg = config.browser_list_item_layout
            return not (type(cfg) == "table" and cfg.show_progress_bar == false)
        end,
        callback = function()
            if type(config.browser_list_item_layout) ~= "table" then config.browser_list_item_layout = {} end
            local cfg = config.browser_list_item_layout
            cfg.show_progress_bar = cfg.show_progress_bar == false
            plugin:saveConfig()
            rebuild_filechooser()
        end,
    }
    pctx.refresh_filechooser = function(clear_cache)
        local ok, FileManager = pcall(require, "apps/filemanager/filemanager")
        local fm = ok and FileManager and FileManager.instance
        if fm and fm.file_chooser and type(fm.file_chooser.refreshPath) == "function" then
            if clear_cache and fm.file_chooser._zen_clear_item_table_cache then
                fm.file_chooser:_zen_clear_item_table_cache()
            end
            pcall(fm.file_chooser.refreshPath, fm.file_chooser)
        end
    end

    -- Scroll bar style

    local scroll_bar_styles = {
        { text = _("Bar"),         style = "bar"         },
        { text = _("Dots"),        style = "dots"        },
        { text = _("Page number"), style = "page_number" },
    }

    local function get_scroll_bar_style()
        return (type(config.zen_scroll_bar) == "table" and config.zen_scroll_bar.style) or "page_number"
    end

    local scroll_bar_sub_items = {}
    for _i, entry in ipairs(scroll_bar_styles) do
        table.insert(scroll_bar_sub_items, {
            text = entry.text, zen_id = entry.style,
            checked_func = function() return get_scroll_bar_style() == entry.style end,
            radio = true,
            callback = function()
                if type(config.zen_scroll_bar) ~= "table" then config.zen_scroll_bar = {} end
                config.zen_scroll_bar.style = entry.style
                plugin:saveConfig()
                UIManager:setDirty(nil, "ui")
                -- Footer height differs between page_number and other styles;
                -- reinit rebuilds the menu with the correct height and touch zones.
                settings_apply.reinit_filemanager()
            end,
        })
    end

    local page_number_item = scroll_bar_sub_items[3]
    page_number_item.checkmark_callback = page_number_item.callback

    -- Page number format
    local pn_formats = {
        { text = _("Current only"), fmt = "current" },
        { text = _("Page x / y"),   fmt = "total"   },
    }
    local function get_pn_format()
        return (type(config.zen_scroll_bar) == "table"
            and config.zen_scroll_bar.page_number_format) or "total"
    end
    local pn_format_sub_items = {}
    for _i, entry in ipairs(pn_formats) do
        table.insert(pn_format_sub_items, {
            text = entry.text, zen_id = entry.fmt,
            checked_func = function() return get_pn_format() == entry.fmt end,
            radio = true,
            callback = function()
                if type(config.zen_scroll_bar) ~= "table" then config.zen_scroll_bar = {} end
                config.zen_scroll_bar.page_number_format = entry.fmt
                plugin:saveConfig()
                UIManager:setDirty(nil, "ui")
            end,
        })
    end
    -- Hold to skip
    local hold_skip_opts = {
        { text = _("Skip 10 pages"),   skip = "10"   },
        { text = _("Skip 20 pages"),   skip = "20"   },
        { text = _("Beginning / End"), skip = "ends" },
    }
    local function get_hold_skip()
        return (type(config.zen_scroll_bar) == "table"
            and config.zen_scroll_bar.hold_skip) or "ends"
    end
    local hold_skip_sub_items = {}
    for _i, entry in ipairs(hold_skip_opts) do
        table.insert(hold_skip_sub_items, {
            text = entry.text, zen_id = entry.skip,
            checked_func = function() return get_hold_skip() == entry.skip end,
            radio = true,
            callback = function()
                if type(config.zen_scroll_bar) ~= "table" then config.zen_scroll_bar = {} end
                config.zen_scroll_bar.hold_skip = entry.skip
                plugin:saveConfig()
                UIManager:setDirty(nil, "ui")
            end,
        })
    end
    page_number_item.sub_item_table = {
        { text = _("Page number format"), zen_id = "page_number_format", sub_item_table = pn_format_sub_items },
        { text = _("Hold to skip"), zen_id = "hold_skip", sub_item_table = hold_skip_sub_items },
    }

    -- Page number always has chevrons; this adds them to bar and dots.
    local function toggle_page_buttons()
        if type(config.zen_scroll_bar) ~= "table" then config.zen_scroll_bar = {} end
        config.zen_scroll_bar.page_buttons = not config.zen_scroll_bar.page_buttons
        plugin:saveConfig()
        settings_apply.reinit_filemanager()
    end
    scroll_bar_sub_items[#scroll_bar_sub_items].separator = true
    table.insert(scroll_bar_sub_items, {
        text = _("Page buttons"), zen_id = "page_buttons",
        enabled_func = function() return get_scroll_bar_style() ~= "page_number" end,
        checked_func = function()
            return type(config.zen_scroll_bar) == "table" and config.zen_scroll_bar.page_buttons == true
        end,
        checkmark_callback = toggle_page_buttons,
        sub_item_table = {
            { text = _("Hold to skip"), zen_id = "hold_skip", sub_item_table = hold_skip_sub_items },
        },
    })

    table.insert(appearance_items, {
        icon_glyph = icons.settings_scroll,
        text = _("Scroll bar"), zen_id = "scroll_bar",
        sub_item_table = scroll_bar_sub_items,
    })

    -- Layout

    local layout_items = {
        IconItem.decorate({ text = _("Mosaic"), zen_id = "mosaic", sub_item_table = mosaic_items }, icons.view_mosaic),
        IconItem.decorate({ text = _("List"), zen_id = "list", sub_item_table = list_items }, icons.view_list),
    }
    table.insert(layout_items, IconItem.decorate({
        text = _("Show item underline"),
        checked_func = function()
            return config.features.browser_hide_underline ~= true
        end,
        callback = function()
            config.features.browser_hide_underline = config.features.browser_hide_underline ~= true
            save_and_apply("browser_hide_underline")
        end,
    }, icons.settings_underline))
    table.insert(list_items, {
        text = _("Hide list borders"), zen_id = "hide_list_borders",
        checked_func = function()
            return type(config.browser_list_item_layout) == "table"
                and config.browser_list_item_layout.hide_list_borders == true
        end,
        callback = function()
            if type(config.browser_list_item_layout) ~= "table" then
                config.browser_list_item_layout = {}
            end
            config.browser_list_item_layout.hide_list_borders =
                config.browser_list_item_layout.hide_list_borders ~= true
            plugin:saveConfig()
            -- updateItems rebuilds item_group so stripListBorders takes effect immediately.
            local ok_fm, FM = pcall(require, "apps/filemanager/filemanager")
            local fm = ok_fm and FM and FM.instance
            if fm and fm.file_chooser and fm.file_chooser.updateItems then
                fm.file_chooser:updateItems()
                UIManager:setDirty(fm, "ui")
            else
                UIManager:setDirty(nil, getFullRefreshMode())
            end
        end,
    })

    table.insert(appearance_items, 1, {
        icon_glyph = icons.settings_layout,
        text = _("Layout"), zen_id = "layout",
        sub_item_table = layout_items,
    })
end
