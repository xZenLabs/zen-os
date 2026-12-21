-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Receives ctx: { plugin, config, save_and_apply }

local _ = require("gettext")
local UIManager = require("ui/uimanager")
local utils = require("modules/settings/utils")
local icons = require("common/ui/icons/inline_icon_map")
local IconItem = require("common/ui/icon_menu_item")
local BottomSwipe = require("common/reader/bottom_swipe")
local Items = require("modules/settings/items")

local PARTS = "modules/settings/sections/reader_settings/"

local M = {}

function M.build(ctx)
    local config = ctx.config
    local plugin = ctx.plugin
    local save_and_apply = ctx.save_and_apply

    local function make_enable_feature_item(feature, text)
        return utils.make_enable_feature_item(feature, text, config, save_and_apply)
    end

    local pctx = { make_enable_feature_item = make_enable_feature_item }
    require(PARTS .. "highlights")(pctx, ctx)

    local items, appearance_items, navigation_items = {}, {}, {}
    items[#items + 1] = IconItem.decorate({
        text = _("Appearance"), zen_id = "appearance",
        sub_item_table = appearance_items,
    }, icons.navbar_styling)

    table.insert(appearance_items, require(PARTS .. "top_status_bar")(pctx, ctx))
    table.insert(appearance_items, require(PARTS .. "themes")(pctx, ctx))
    table.insert(items, pctx.highlight_item())
    table.insert(items, pctx.lookup_item())
    table.insert(items, IconItem.decorate({
        text = _("Navigation"), zen_id = "navigation",
        sub_item_table = navigation_items,
    }, icons.koreader_navigation))

    -- Feature toggles

    local function swipe_config()
        if type(config.reader_bottom_swipe) ~= "table" then
            config.reader_bottom_swipe = { entries = {}, next_id = 0 }
        end
        return config.reader_bottom_swipe
    end

    local function set_swipe_mode(mode)
        swipe_config().mode = mode
        config.features.page_browser = mode == "page_browser"
        config.features.reader_bottom_menu = mode == "koreader" or mode == "custom"
        if mode == "reader_controls" then return save_and_apply("reader_controls") end
        plugin:saveConfig()
    end

    local swipe_items = {}
    for _i, choice in ipairs({
        { "koreader", _("KOReader reader menu") },
        { "reader_controls", _("Reader controls") },
        { "page_browser", _("Zen page browser") },
        { "none", _("None") },
    }) do
        local mode = choice[1]
        swipe_items[#swipe_items + 1] = {
            text = choice[2], zen_id = mode,
            radio = true,
            checked_func = function() return BottomSwipe.getMode(config) == mode end,
            callback = function() set_swipe_mode(mode) end,
        }
    end
    swipe_items[#swipe_items + 1] = {
        text = _("Custom"), zen_id = "custom",
        sub_title = _("Bottom swipe gesture"),
        radio = true,
        checked_func = function() return BottomSwipe.getMode(config) == "custom" end,
        keep_menu_open = true,
        sub_item_table_func = function()
            local editor_ctx = {}
            for key, value in pairs(ctx) do editor_ctx[key] = value end
            editor_ctx.button_config = swipe_config()
            editor_ctx.button_scope = "reader"
            editor_ctx.button_single = true
            editor_ctx.save_buttons = function()
                if BottomSwipe.hasTarget(config) then
                    set_swipe_mode("custom")
                elseif swipe_config().mode == "custom" then
                    set_swipe_mode("none")
                else
                    plugin:saveConfig()
                end
            end
            return require("modules/settings/sections/app_launcher_settings").build(editor_ctx).sub_item_table
        end,
    }
    table.insert(navigation_items, IconItem.decorate({
        text = _("Bottom swipe gesture"), zen_id = "bottom_swipe",
        sub_item_table = swipe_items,
    }, icons.bottom_swipe))

    local function save_config() plugin:saveConfig() end
    local page_browser = Items.field(config, "page_browser")
    table.insert(navigation_items, IconItem.decorate({
        text = _("Page Browser"), zen_id = "page_browser",
        sub_item_table = {{
            text = _("Top status bar"), zen_id = "top_status_bar",
            enabled_func = function()
                return config.features.status_bar == true
                    and require("common/ui/status_bar_registry").hasItems(config.status_bar)
            end,
            checked_func = function()
                return not config.page_browser or config.page_browser.show_status_bar ~= false
            end,
            callback = function()
                config.page_browser = config.page_browser or {}
                config.page_browser.show_status_bar = config.page_browser.show_status_bar == false
                plugin:saveConfig()
            end,
        }, {
            text = _("Tabs"), zen_id = "tabs",
            _zen_settings_submenu = true,
            keep_menu_open = true,
            callback = function()
                require("modules/reader/page_browser/tabs").show(config, plugin,
                    require("apps/reader/readerui").instance)
            end,
        }, Items.toggle{
            text = _("Edit hidden flows"),
            help_text = _("Long-press a page to start a hidden flow or restart the regular flow. Hidden pages stay visible while editing. Needs Custom hidden flows and its Edit mode enabled for the book."),
            cfg = page_browser, key = "edit_hidden_flows", on_change = save_config,
        }, Items.toggle{
            text = _("Edit custom TOC chapters"),
            help_text = _("Long-press a page to add, edit or remove a chapter. Needs Custom table of contents and its Edit mode enabled for the book."),
            cfg = page_browser, key = "edit_custom_toc", on_change = save_config,
        }},
    }, icons.page_browser))
    navigation_items[#navigation_items + 1] = require("modules/settings/sections/reader_controls_settings").build(ctx)

    table.insert(navigation_items, {
        text = _("Show chapter page counts"), zen_id = "chapter_counts",
        icon_name = "toc", -- Same icon as the page browser tab.
        checked_func = function()
            return config.page_browser ~= nil and config.page_browser.toc_show_page_counts == true
        end,
        callback = function()
            config.page_browser = config.page_browser or {}
            config.page_browser.toc_show_page_counts = not config.page_browser.toc_show_page_counts
            plugin:saveConfig()
        end,
    })

    local function reference_settings_reader()
        local reader = require("apps/reader/readerui").instance
        if reader then return reader end
        -- Reuse popup menus with global font defaults when no book is open.
        return {
            rolling = {},
            document = { configurable = {
                font_size = G_reader_settings:readSetting("copt_font_size")
                    or G_defaults:readSetting("DCREREADER_CONFIG_DEFAULT_FONT_SIZE"),
            } },
        }
    end

    table.insert(items, {
        text = _("Footnotes and pinned pages"), zen_id = "footnotes",
        icon_name = "pin",
        sub_item_table = {
            make_enable_feature_item("reader_references", _("Reference drawer")),
            {
                text = _("Pinned page options"),
                sub_item_table_func = function()
                    local reader = reference_settings_reader()
                    return require("modules/reader/references/pin_settings").items(reader, plugin, function()
                        local state = reader._zen_references
                        if state and state.drawer and not state.drawer.footnote then state.drawer:reload() end
                    end)
                end,
            },
            {
                text = _("Footnote options"),
                enabled_func = function()
                    local reader = require("apps/reader/readerui").instance
                    return not reader or reader.rolling ~= nil
                end,
                sub_item_table_func = function()
                    local reader = reference_settings_reader()
                    local link = reader.link or require("apps/reader/modules/readerlink")
                    local native_items = link.getFootnoteSettingsMenuTable(reader.link or { document = reader.document })
                    local footnote_items = {}
                    for _i, item in ipairs(native_items) do
                        for _j, option in ipairs(item.sub_item_table or { item }) do
                            footnote_items[#footnote_items + 1] = option
                        end
                    end
                    return footnote_items
                end,
            },
        },
    })

    table.insert(items, require("modules/settings/sections/annotation_settings").build(ctx))

    local function features() return config.features end

    table.insert(navigation_items, IconItem.decorate(Items.toggle{
        text = _("Restore library location on exit"),
        cfg = features, key = "restore_library_view",
        on_change = function() save_and_apply("restore_library_view") end,
    }, icons.restore_library_location))

    table.insert(appearance_items, 2, require(PARTS .. "bottom_status_bar")(pctx, ctx))

    table.insert(appearance_items, IconItem.decorate(Items.toggle{
        text = _("Flash on every CBZ page turn"),
        cfg = features, key = "reader_flash_cbz", on_change = save_config,
    }, icons.reader_flash_cbz))

    if require("device"):hasFrontlight() then
        table.insert(appearance_items, IconItem.decorate(Items.toggle{
            text = _("Show brightness and warmth slider"),
            help_text = _("The slider at the top of the page when a gesture changes the light."),
            cfg = features, key = "reader_light_slider", default_on = true, on_change = save_config,
        }, icons.schedule_brightness))
    end

    table.insert(appearance_items, 3, IconItem.decorate(Items.toggle{
        text = _("Align status bars with book margins"),
        cfg = features, key = "reader_status_bar_margins",
        on_change = function()
            plugin:saveConfig()
            local ok, ReaderUI = pcall(require, "apps/reader/readerui")
            local reader = ok and ReaderUI.instance
            if reader then
                local footer = reader.view and reader.view.footer
                if footer then footer:refreshFooter(true, true) end
                UIManager:setDirty(reader, "ui")
            end
        end,
    }, icons.reader_status_bar_margins))

    items[#items + 1] = IconItem.decorate({
        text = _("End of book"), zen_id = "end_book",
        sub_item_table_func = function()
            return require("modules/settings/sections/end_book_settings").build(ctx)
        end,
    }, icons.end_book)

    return items
end

return M
