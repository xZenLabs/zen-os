-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

local _ = require("gettext")
local T = require("ffi/util").template
local UIManager = require("ui/uimanager")

local HomePresets = require("modules/library/home/presets")
local author_sort = require("common/books/author_sort")
local PresetStore = require("config/preset_store")
local Registry = require("modules/library/home/components/registry")
local icons = require("common/ui/icons/inline_icon_map")
local Destination = require("common/ui/library_destination")
local Items = require("modules/settings/items")
local Pages = require("modules/library/home/pages")

local PARTS = "modules/settings/sections/home_settings/"
local M = {}
local H = {}
require(PARTS .. "config")(H)
local ensure_cfg, ensure_featured_text_style = H.ensure_cfg, H.ensure_featured_text_style
local font_label, chooser_default_font = H.font_label, H.chooser_default_font
local DEFAULT_ORDER, DEFAULT_ENABLED = H.DEFAULT_ORDER, H.DEFAULT_ENABLED
local open_widget_settings, show_pages, save_edited

local function ensure_built(plugin)
    if type(open_widget_settings) ~= "function" and plugin and type(plugin.config) == "table" then
        M.build({
            plugin = plugin,
            config = plugin.config,
            settings_apply = require("modules/settings/apply"),
        })
    end
end

-- A widget's settings on a page, by default the one Home shows.
function M.openWidgetSettings(id, plugin, page)
    ensure_built(plugin)
    if type(open_widget_settings) == "function" then
        return open_widget_settings(id, plugin, page)
    end
    return false
end

-- Saves Home's settings as Home edit mode changed a page, a built-in preset as a custom copy.
function M.saveEdited(plugin, dcfg, page)
    ensure_built(plugin)
    if type(save_edited) ~= "function" then return false end
    save_edited(dcfg, page)
    return true
end

-- Home > Pages on its own.
function M.showPages(plugin)
    ensure_built(plugin)
    if type(show_pages) ~= "function" then return false end
    show_pages()
    return true
end

function M.buildTextStyleItems(mcfg, key, label, defaults, save)
    local function get_style()
        return ensure_featured_text_style(mcfg, key, defaults)
    end
    local function save_style(touchmenu)
        save()
        if touchmenu then touchmenu:updateItems() end
    end
    local items = {
        Items.spin{
            zen_id = "font_size",
            text_func = function()
                local style = get_style()
                return string.format("%s %s", _("Font size") .. ":", tostring(style.font_size))
            end,
            keep_menu_open = true,
            spin = function()
                local style = get_style()
                return {
                    title_text = string.format("%s %s", label, _("font size")),
                    value = style.font_size,
                    value_min = 6,
                    value_max = 40,
                    default_value = defaults.font_size,
                }, style
            end,
            on_set = function(value, touchmenu_instance, style)
                style.font_size = math.max(6, math.min(40, value))
                save_style(touchmenu_instance)
            end,
        },
        {
            _zen_search_text = _("Font"), zen_id = "font",
            text_func = function()
                local style = get_style()
                return string.format("%s %s", _("Font") .. ":", font_label(style.font_face))
            end,
            keep_menu_open = true,
            callback = function(touchmenu_instance)
                local ok_fc, FontChooser = pcall(require, "ui/widget/fontchooser")
                if not ok_fc then return end
                local style = get_style()
                local default_font = chooser_default_font()
                local display_face = style.font_face == "default" and default_font or style.font_face
                UIManager:show(FontChooser:new{
                    title = string.format("%s %s", label, _("font")),
                    font_file = display_face,
                    default_font_file = default_font,
                    callback = function(file)
                        if style.font_face ~= file then
                            style.font_face = file
                            save_style(touchmenu_instance)
                        end
                    end,
                })
            end,
            hold_callback = function(touchmenu_instance)
                local style = get_style()
                if style.font_face ~= "default" then
                    style.font_face = "default"
                    save_style(touchmenu_instance)
                end
            end,
        },
        Items.toggle{ text = _("Bold"), cfg = get_style, key = "bold", on_change = save_style },
    }
    if key == "description" then
        local function changed() save() end
        items[#items + 1] = Items.toggle{
            text = _("Wrap description text"), cfg = mcfg, key = "wrap_description_text", on_change = changed,
        }
        items[#items + 1] = Items.toggle{
            text = _("Justify text"), cfg = mcfg, key = "justify_description_text", on_change = changed,
        }
        items[#items + 1] = Items.toggle{
            text = _("HTML"), cfg = mcfg, key = "format_description_html", on_change = changed,
        }
    end
    items[#items + 1] = {
        text = _("Use default style"), zen_id = "default_style",
        callback = function(touchmenu_instance)
            mcfg.text_styles[key] = {
                font_face = defaults.font_face,
                font_size = defaults.font_size,
                bold = defaults.bold,
            }
            save_style(touchmenu_instance)
        end,
    }
    return items
end

function M.build(ctx)
    local config = ctx.config
    local pctx = { H = H, M = M, page = 1 }
    -- pctx.home: all of Home's settings; pctx.dcfg: the page being edited's view of them.
    function pctx.set_page(page)
        pctx.page = ctx.widget_config and 1 or Pages.clamp(pctx.home, page)
        pctx.dcfg = Pages.view(pctx.home, pctx.page)
    end
    -- Reloads instead of saving an older Home snapshot.
    function pctx.reload(page)
        pctx.home = ctx.widget_config or ensure_cfg(config)
        pctx.set_page(page or pctx.page)
    end
    pctx.reload()
    local capacity_units = type(Registry.capacityUnits) == "function"
        and Registry.capacityUnits() or Registry.CAPACITY_UNITS
    local schedule_home_rebuild_on_menu_close

    local function unique_user_preset_name(base)
        if not PresetStore.find("home", base) then return base end
        local i = 2
        while PresetStore.find("home", base .. " " .. i) do
            i = i + 1
        end
        return base .. " " .. i
    end

    local function editable_name_for_builtin(preset_name)
        if preset_name == HomePresets.DEFAULT_PRESET_NAME then
            return HomePresets.CUSTOM_PRESET_NAME
        end
        return tostring(preset_name or HomePresets.CUSTOM_PRESET_NAME) .. " custom"
    end

    local function copy_builtin_for_editing(preset_name)
        local name = unique_user_preset_name(editable_name_for_builtin(preset_name))
        pctx.dcfg.active_preset = name
        local state = HomePresets.capturePage(pctx.dcfg)
        state.title = name
        PresetStore.save("home", name, state)
        if pctx.page == 1 then PresetStore.setActivePreset("home", name) end
        return name
    end

    local function make_builtin_editable()
        if not HomePresets.isBuiltinPresetName(pctx.dcfg.active_preset) then return end
        copy_builtin_for_editing(pctx.dcfg.active_preset)
    end

    local function save_home(_mode, opts)
        if ctx.save_widget_config then ctx.save_widget_config(); return end
        if not (type(opts) == "table" and opts.make_builtin_editable == false) then
            make_builtin_editable()
        end
        PresetStore.saveSettings("home", pctx.home)
        schedule_home_rebuild_on_menu_close()
    end

    local function reinit() save_home("reinit") end
    local function reinit_refresh(touchmenu_instance)
        save_home("reinit")
        if touchmenu_instance and touchmenu_instance.updateItems then
            touchmenu_instance:updateItems()
        end
    end

    local function set_authors_collate(collate)
        if not author_sort.isMode(collate) then return end
        if type(config.group_view) ~= "table" then config.group_view = {} end
        config.group_view.authors_collate = collate
        if ctx.plugin and type(ctx.plugin.saveConfig) == "function" then
            ctx.plugin:saveConfig()
        end
        schedule_home_rebuild_on_menu_close()
    end

    schedule_home_rebuild_on_menu_close = function()
        local settings_apply = ctx.settings_apply
        if not (settings_apply and settings_apply.defer_until_settings_close) then return end
        settings_apply.defer_until_settings_close("home_rebuild", function()
            local plugin = ctx.plugin
            local home = settings_apply
                and settings_apply.get_shared
                and settings_apply.get_shared(plugin, "home")
            if home and home.rebuildActive then
                home.rebuildActive()
            end
        end)
    end

    local function component_label(id)
        return Registry.label(id, type(pctx.dcfg.modules) == "table" and pctx.dcfg.modules[id] or nil)
            or tostring(id) .. " (" .. _("Unavailable") .. ")"
    end

    -- The widgets of the page being edited, as this screen shows them; the end-of-book screen has one set.
    function pctx.rows()
        if ctx.widget_config then return pctx.dcfg.rows end
        return Pages.layout(pctx.dcfg, pctx.page)
    end
    function pctx.shown_page()
        local apply = ctx.settings_apply
        local home = apply and apply.get_shared and apply.get_shared(ctx.plugin, "home")
        return home and home.shownPage and home.shownPage() or 1
    end

    local function used_home_units(rows)
        local enabled = (rows or pctx.rows()).enabled
        if ctx.used_widget_units then return ctx.used_widget_units(enabled, pctx.dcfg.modules) end
        return Registry.totalUnits(enabled, pctx.dcfg.modules)
    end

    local function enabled_widget_count()
        local count = 0
        for _id, value in pairs(pctx.rows().enabled) do
            if value == true then count = count + 1 end
        end
        return count
    end

    local function component_units(id, module_cfg)
        local comp = Registry.get(id)
        return comp and Registry.sizeUnits(comp, module_cfg or pctx.dcfg.modules[id]) or 0
    end

    local function show_capacity_message(used, needed)
        local InfoMessage = require("ui/widget/infomessage")
        UIManager:show(InfoMessage:new{
            text = T(
                ctx.widget_config and _("Not enough space: %1/%2 units used; this widget needs %3.")
                    or _("Not enough Home space: %1/%2 units used; this widget needs %3."),
                used,
                capacity_units,
                needed
            ),
        })
    end

    local function toggle_strip_rows(module_id, mcfg)
        local enable_two_rows = mcfg.two_rows ~= true
        local rows = pctx.rows()
        if enable_two_rows and rows.enabled[module_id] == true then
            local used = used_home_units(rows)
            local current_units = component_units(module_id, mcfg)
            local next_units = component_units(module_id, { two_rows = true })
            if used - current_units + next_units > capacity_units then
                show_capacity_message(used - current_units, next_units)
                return false
            end
        end
        mcfg.two_rows = enable_two_rows
        mcfg.count = enable_two_rows and 8 or 4
        save_home("reinit")
        return true
    end

    local function interactive_item(mcfg)
        return Items.toggle{
            text = _("Interactive"),
            help_text = _("When disabled, widget is read only and does not respond to taps, holds, or swipes"),
            cfg = mcfg, key = "interactive", default_on = true, on_change = reinit,
        }
    end

    local function path_label(path)
        if type(path) ~= "string" or path == "" then
            return _("None")
        end
        local ok_bim, BookInfoManager = pcall(require, "bookinfomanager")
        if ok_bim and BookInfoManager then
            local bi = BookInfoManager:getBookInfo(path, false)
            if bi and type(bi.title) == "string" and bi.title ~= "" then
                return bi.title
            end
        end
        return (path:match("([^/]+)$") or path):gsub("%.[^%.]+$", "")
    end

    local function choose_book(callback)
        local PathChooser = require("ui/widget/pathchooser")
        local paths = require("common/core/paths")
        local start_path = paths.getHomeDir() or G_reader_settings:readSetting("lastdir") or "/"
        UIManager:show(PathChooser:new{
            select_directory = false,
            select_file = true,
            show_files = true,
            path = start_path,
            onConfirm = function(file_path)
                local lfs = require("libs/libkoreader-lfs")
                if type(file_path) == "string" and lfs.attributes(file_path, "mode") == "file" then
                    callback(file_path)
                end
            end,
        })
    end

    local function choose_tag(callback)
        return Destination.chooseTag(callback)
    end

    local function choose_folder(callback)
        return Destination.chooseFolder(callback)
    end

    local function refresh_widget_items(touchmenu_instance, builder)
        if touchmenu_instance and type(builder) == "function" then
            touchmenu_instance.item_table = builder()
            touchmenu_instance:updateItems()
        end
    end

    pctx.capacity_units, pctx.save_home, pctx.set_authors_collate = capacity_units, save_home, set_authors_collate
    pctx.reinit, pctx.reinit_refresh = reinit, reinit_refresh
    pctx.unique_user_preset_name, pctx.toggle_strip_rows = unique_user_preset_name, toggle_strip_rows
    pctx.component_label, pctx.component_units, pctx.used_home_units = component_label, component_units, used_home_units
    pctx.enabled_widget_count, pctx.show_capacity_message = enabled_widget_count, show_capacity_message
    pctx.interactive_item, pctx.path_label, pctx.refresh_widget_items = interactive_item, path_label, refresh_widget_items
    pctx.choose_book, pctx.choose_tag, pctx.choose_folder = choose_book, choose_tag, choose_folder
    require(PARTS .. "datetime")(pctx, ctx)
    require(PARTS .. "featured")(pctx, ctx)
    require(PARTS .. "strip_tabs")(pctx, ctx)
    require(PARTS .. "strip")(pctx, ctx)
    require(PARTS .. "box")(pctx, ctx)

    local widget_ids_with_settings = {
        datetime = true,
        featured = true,
        stats_triplet = true,
        reading_goals = true,
        strip = true,
        quotes = true,
    }
    for _i, comp in ipairs(Registry.list()) do
        if type(comp.settings) == "function" then widget_ids_with_settings[comp.id] = true end
    end

    local function arrange_search_items()
        Pages.normalize(pctx.home, DEFAULT_ORDER, DEFAULT_ENABLED)
        local items = {}
        for _i, id in ipairs(pctx.home.rows.order) do
            if widget_ids_with_settings[id] then
                local widget_id = id
                items[#items + 1] = {
                    text = component_label(widget_id),
                    _zen_search_breadcrumb = _("Home"),
                    _zen_search_open = function()
                        return open_widget_settings(widget_id, ctx.plugin, 1)
                    end,
                }
            end
        end
        return items
    end

    pctx.widget_ids_with_settings = widget_ids_with_settings
    require(PARTS .. "widgets")(pctx, ctx)
    require(PARTS .. "pages")(pctx, ctx)
    require(PARTS .. "presets")(pctx, ctx)
    require(PARTS .. "goals_stats")(pctx, ctx)
    require(PARTS .. "quotes")(pctx, ctx)

    local function build_widget_settings_items(id)
        local items
        if id == "datetime" then
            items = pctx.build_datetime_items()
        elseif id == "featured" then
            items = pctx.build_featured_widget_items()
        elseif id == "strip" then
            items = pctx.build_strip_widget_items()
        elseif id == "reading_goals" then
            items = pctx.build_goals_items()
        elseif id == "stats_triplet" then
            items = pctx.build_stats_triplet_items()
        elseif id == "quotes" then
            items = pctx.build_quotes_items()
        else
            local comp = Registry.get(id)
            if comp and type(comp.settings) == "function" then
                if type(pctx.dcfg.modules) ~= "table" then pctx.dcfg.modules = {} end
                local modules = pctx.dcfg.modules
                if type(modules[id]) ~= "table" then modules[id] = {} end
                if type(comp.defaults) == "function" then comp.defaults(modules[id]) end
                items = comp.settings({ id = id, cfg = modules[id], save = reinit, plugin = ctx.plugin })
            end
        end
        return items
    end

    pctx.build_widget_settings_items = build_widget_settings_items

    -- A Home widget's own settings, then its width and height.
    local function build_home_widget_items(id)
        local items = build_widget_settings_items(id) or {}
        if #items > 0 then items[#items].separator = true end
        items[#items + 1] = pctx.build_width_item(id)
        items[#items + 1] = pctx.build_height_item(id)
        return items
    end
    pctx.build_home_widget_items = build_home_widget_items

    if ctx.widget_id then return build_widget_settings_items(ctx.widget_id) end

    show_pages = function()
        pctx.reload()
        pctx.show_pages()
    end

    save_edited = function(dcfg, page)
        pctx.home = Pages.root(dcfg)
        pctx.set_page(page)
        make_builtin_editable()
        PresetStore.saveSettings("home", pctx.home)
    end

    -- Opens Home > Pages > the page > Widgets > the widget, so back walks up that route.
    open_widget_settings = function(id, owning_plugin, page)
        pctx.reload(page or pctx.shown_page())
        local plugin = owning_plugin or ctx.plugin
        local settings_page = require("modules/settings/page")
        local home_path = { { text = _("Home"), occurrence = 1 } }
        local route = { "page:" .. pctx.page, "widgets", id }
        local standalone, settings_resume = settings_page.rememberStandaloneArrangeRoute(home_path, _("Pages"), route)
        pctx.show_pages{
            plugin = plugin,
            settings_resume = settings_resume or { opener = { text = _("Pages"), occurrence = 1 }, path = route },
            back_callback = standalone and function()
                UIManager:nextTick(function() settings_page.show(plugin, { path = home_path }) end)
                return true
            end or nil,
        }
        return true
    end

    local function home_cfg() return pctx.home end
    -- Home-wide settings keep each page's preset as it is.
    local function save_home_wide() save_home("reinit", { make_builtin_editable = false }) end
    local edit_layout = {
        icon_glyph = icons.move,
        text = _("Edit layout"), zen_id = "edit_layout",
        help_text = _("Move, resize and remove widgets on Home. Tap a widget to select it."),
        callback = function()
            local apply = ctx.settings_apply
            local home = apply and apply.get_shared and apply.get_shared(ctx.plugin, "home")
            if not (home and home.edit) then return end
            require("modules/settings/page").closeActive()
            UIManager:nextTick(home.edit)
        end,
    }
    -- Widgets, box and preset are each page's, under Pages.
    local home_items = {
        {
            icon_glyph = icons.copy,
            text = _("Pages") .. " \u{25B8}", zen_id = "pages",
            keep_menu_open = true,
            callback = function() pctx.show_pages() end,
        },
        Items.toggle{
            icon_glyph = icons.edit,
            text = _("Edit mode"),
            help_text = _("Hold a widget for Edit layout, where tapping it opens its settings"),
            cfg = home_cfg, key = "edit_mode", on_change = save_home_wide,
        },
        Items.toggle{
            icon_glyph = icons.settings_status,
            text = _("Show top status bar"),
            cfg = home_cfg, key = "show_status_bar", default_on = true,
            on_change = function()
                -- One top bar at a time: Home's replaces the featured widget's, on every page.
                if pctx.home.show_status_bar then
                    Pages.each(pctx.home, function(view)
                        if type(view.modules.featured) == "table" then view.modules.featured.show_status_bar = false end
                    end)
                end
                save_home_wide()
            end,
        },
    }

    -- Edit layout has no key navigation yet.
    if require("device"):isTouchDevice() then table.insert(home_items, 2, edit_layout) end

    return {
        text = _("Home"),
        sub_item_table = home_items,
        _zen_search_items_func = arrange_search_items,
    }
end

return M
