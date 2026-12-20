-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Library settings part: the Books rows and the context menu row.
return function(pctx, ctx)
    local _ = require("gettext")
    local UIManager = require("ui/uimanager")
    local paths = require("common/core/paths")
    local SharedState = require("common/core/shared_state")
    local icons = require("common/ui/icons/inline_icon_map")
    local IconItem = require("common/ui/icon_menu_item")
    local metadata_section = require("modules/settings/sections/library_settings/metadata_settings")
    local settings_apply = require("modules/settings/apply")
    local config, plugin = ctx.config, ctx.plugin
    local book_details_editor, book_items = pctx.book_details_editor, pctx.book_items
    local refresh_filechooser = pctx.refresh_filechooser

    local allow_delete_item = {
        text = _("Allow delete"),
        checked_func = function()
            return type(config.context_menu) == "table"
                and config.context_menu.allow_delete == true
        end,
        callback = function()
            if type(config.context_menu) ~= "table" then config.context_menu = {} end
            config.context_menu.allow_delete = config.context_menu.allow_delete ~= true
            plugin:saveConfig()
        end,
    }

    local show_book_details, detail_search_items = book_details_editor(config, plugin)

    table.insert(book_items, IconItem.decorate({
        text = _("Book details"),
        _zen_settings_submenu = true,
        _zen_search_items_func = detail_search_items,
        keep_menu_open = true,
        callback = show_book_details,
    }, icons.details))

    local BookOpenTap = require("common/ui/book_open_tap")
    local function developer()
        if type(config.developer) ~= "table" then config.developer = {} end
        return config.developer
    end
    local function double_tap_enabled() return developer().double_tap == true end
    local function single_tap() return (BookOpenTap.tapActions(config.developer)) end
    local function double_tap() return select(2, BookOpenTap.tapActions(config.developer)) end
    local tap_action_text = { open = _("Open book"), menu = _("Open context menu"), none = _("Nothing") }
    -- Pickers store only the single-tap action; double tap is derived so a book stays openable.
    local function tap_picker(label, current, choices, to_single)
        local sub_items = {}
        for _i, choice in ipairs(choices) do
            sub_items[#sub_items + 1] = {
                text = tap_action_text[choice],
                radio = true,
                checked_func = function() return current() == choice end,
                callback = function()
                    developer().single_tap_action = to_single(choice)
                    plugin:saveConfig()
                end,
            }
        end
        return {
            text = label,
            text_func = function() return label .. ": " .. tap_action_text[current()] end,
            enabled_func = double_tap_enabled,
            sub_item_table = sub_items,
        }
    end

    local double_tap_item = {
        text = _("Double tap"),
        help_text = _("When enabled, choose what a single and a double tap on a book do. Keyboard controls are unchanged."),
        checked_func = double_tap_enabled,
        callback = function()
            developer().double_tap = not double_tap_enabled()
            plugin:saveConfig()
        end,
        sub_item_table = {
            tap_picker(_("Single tap"), single_tap, { "open", "menu", "none" },
                function(choice) return choice end),
            tap_picker(_("Double tap"), double_tap, { "open", "menu" }, function(choice)
                if choice == "menu" then return "open" end
                return single_tap() == "open" and "menu" or single_tap()
            end),
        },
    }
    double_tap_item.checkmark_callback = double_tap_item.callback
    table.insert(book_items, IconItem.decorate(double_tap_item, icons.double_tap))

    local context_item = IconItem.decorate({
        text = _("Context menu"), zen_id = "context_menu",
        sub_item_table = {
            IconItem.decorate({
                text = _("Archive"),
                checked_func = function()
                    return type(config.context_menu) == "table"
                        and config.context_menu.show_archive == true
                end,
                callback = function()
                    if type(config.context_menu) ~= "table" then config.context_menu = {} end
                    config.context_menu.show_archive =
                        config.context_menu.show_archive ~= true
                    if config.context_menu.show_archive then
                        config.context_menu.show_plugin_actions = true
                    end
                    plugin:saveConfig()
                end,
            }, icons.archive),
            IconItem.decorate({
                text = _("Plugin actions"),
                checked_func = function()
                    return type(config.context_menu) == "table"
                        and config.context_menu.show_plugin_actions == true
                end,
                callback = function()
                    if type(config.context_menu) ~= "table" then config.context_menu = {} end
                    config.context_menu.show_plugin_actions =
                        config.context_menu.show_plugin_actions ~= true
                    plugin:saveConfig()
                end,
            }, icons.action),
        },
    }, icons.more_vertical)
    table.insert(context_item.sub_item_table, IconItem.decorate(allow_delete_item, icons.delete))

    table.insert(book_items, IconItem.decorate({
        text = _("Include new books in TBR"),
        help_text = _("New includes unread books and books modified since they were last opened."),
        checked_func = function()
            return type(config.group_view) == "table"
                and config.group_view.include_new_in_tbr == true
        end,
        callback = function(touchmenu_instance)
            if type(config.group_view) ~= "table" then config.group_view = {} end
            config.group_view.include_new_in_tbr =
                config.group_view.include_new_in_tbr ~= true
            plugin:saveConfig()
            local home = SharedState.get(plugin, "home")
            if home and home.rebuildActive then
                home.rebuildActive()
            end
            if touchmenu_instance then touchmenu_instance:updateItems() end
        end,
    }, icons.tbr))

    table.insert(book_items, IconItem.decorate({
        text = _("Treat file updates as New"),
        help_text = _("Show modified books as New until they are opened or their read status is changed."),
        checked_func = function()
            return config.group_view and config.group_view.file_updates_as_new == true or false
        end,
        callback = function(touchmenu_instance)
            if type(config.group_view) ~= "table" then config.group_view = {} end
            config.group_view.file_updates_as_new = config.group_view.file_updates_as_new ~= true
            plugin:saveConfig()
            require("common/books/book_status").clearCache()
            require("common/books/tbr_index").invalidateStatusCache()
            local home = SharedState.get(plugin, "home")
            if home then
                home.rebuildActive()
            end
            refresh_filechooser(true)
            if touchmenu_instance then touchmenu_instance:updateItems() end
        end,
    }, icons.refresh))

    table.insert(book_items, 2, metadata_section.build(ctx))
    table.insert(book_items, IconItem.decorate({
        text = _("Show all files from subfolders"),
        checked_func = function()
            return type(config.browser_flat_view) == "table"
                and config.browser_flat_view.enabled == true
                and not paths.hasUnsafeFlatViewHomeRoot()
        end,
        callback = function()
            if type(config.browser_flat_view) ~= "table" then
                config.browser_flat_view = {}
            end
            local v = config.browser_flat_view.enabled ~= true
            if v and paths.hasUnsafeFlatViewHomeRoot() then
                local InfoMessage = require("ui/widget/infomessage")
                UIManager:show(InfoMessage:new{
                    text = _("This option is disabled when a home folder is the device storage root. Set home folders to narrower books folders first."),
                })
                return
            end
            config.browser_flat_view.enabled = v
            if v then
                G_reader_settings:saveSetting("show_flat_view", false)
            end
            plugin:saveConfig()
            settings_apply.prompt_restart()
        end,
    }, icons.settings_subfolders))

    return context_item
end
