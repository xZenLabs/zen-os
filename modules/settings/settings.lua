local _ = require("gettext")
local UIManager = require("ui/uimanager")

local settings_apply = require("modules/settings/apply")
local updater        = require("modules/settings/zen_updater")
local icons          = require("common/ui/icons/inline_icon_map")
local plugin_root    = require("common/core/plugin_root")
local IconItem       = require("common/ui/icon_menu_item")
local shutdown       = require("common/core/shutdown")

local M = {}

IconItem.installMenuPatch()

function M.build(plugin)
    -- Initialize updater banner state; release metadata stays live-only.
    updater.init_banner()
    if settings_apply.set_plugin then
        settings_apply.set_plugin(plugin)
    end

    local config = plugin.config

    local function apply_feature(feature)
        local enabled = config.features[feature] == true
        settings_apply.apply_feature_toggle(plugin, feature, enabled)
    end

    local function save_and_apply(feature)
        plugin:saveConfig()
        apply_feature(feature)
    end

    local ctx = {
        plugin         = plugin,
        config         = config,
        save_and_apply = save_and_apply,
        apply_feature  = apply_feature,
        settings_apply = settings_apply,
    }

    -- Sections load and build on first entry (or the first search), and again after each return to
    -- the root, which used to rebuild the whole tree.
    local built = {}
    local function memo(key, build)
        return function()
            if built[key] == nil then built[key] = build() end
            return built[key]
        end
    end
    -- General and Interface take rows out of Extras, so the three build together, in this order.
    local shared = memo("shared", function()
        local extras_items = require("modules/settings/sections/extras_settings").build(ctx)
        local general_items = require("modules/settings/sections/general_settings").build(ctx, extras_items)
        extras_items = require("modules/settings/utils").order_items_by_text(extras_items, {
            _("Install ZenPM"),
            _("Open ZenPM"),
            _("Zen OPDS"),
            _("Zen Search"),
            _("Zen Keyboard"),
            _("Stats"),
            _("Rakuyomi"),
        })
        local interface_item = require("modules/settings/sections/interface_settings").build(ctx, extras_items)
        return { general = general_items, extras = extras_items, interface = interface_item.sub_item_table }
    end)
    local home = memo("home", function() return require("modules/settings/sections/library_settings/home_settings").build(ctx) end)
    local function lazy(item, glyph, build)
        item.sub_item_table_func = build
        item._zen_settings_section = true -- the search index builds it
        return IconItem.decorate(item, glyph)
    end

    local root_items = {
        lazy({
            text = _("Home"),
            _zen_search_items_func = function(page)
                local search_items = home()._zen_search_items_func
                return search_items and search_items(page)
            end,
        }, icons.settings_home, function() return home().sub_item_table end),
        lazy({ text = _("Library"), _zen_settings_root = "library" }, icons.settings_library,
            memo("library", function() return require("modules/settings/sections/library_settings").build(ctx) end)),
        lazy({ text = _("Reader") }, icons.settings_reader,
            memo("reader", function() return require("modules/settings/sections/reader_settings").build(ctx) end)),
        lazy({ text = _("Interface"), _zen_settings_root = "interface" }, icons.settings_global,
            function() return shared().interface end),
        lazy({ text = _("General") }, icons.settings, function() return shared().general end),
        lazy({ text = _("Extras") }, icons.fav_add, function() return shared().extras end),
        {
            text = _("KOReader"),
            icon_file = plugin_root .. "/icons/koreader.png",
            _zen_settings_root = "koreader",
            _zen_search_items_func = function()
                return require("modules/interface/app_launcher/native_menu").searchItems(_("KOReader"))
            end,
            sub_item_table_func = function()
                local items = require("modules/interface/app_launcher/native_menu").settingsItems("active")
                table.insert(items, IconItem.decorate({
                    text = _("Quit KOReader"),
                    icon_name = "close",
                    keep_menu_open = true,
                    callback = function()
                        UIManager:show(require("ui/widget/confirmbox"):new{
                            text = _("Are you sure you want to quit KOReader?"),
                            ok_text = _("Quit"),
                            ok_callback = function()
                                shutdown.broadcastExit(plugin)
                            end,
                        })
                    end,
                }, icons.delete))
                return items
            end,
        },
        lazy({ text = _("About") }, icons.settings_about,
            memo("about", function() return require("modules/settings/sections/about_settings").build(ctx) end)),
    }

    root_items._zen_header_action_func = function()
        return updater.build_update_available_action(plugin)
    end

    -- Back at the root (e.g. About after a manual check): sections rebuild on their next entry.
    root_items.needs_refresh = true
    root_items.refresh_func  = function()
        built = {}
        return root_items
    end

    return {
        text = _("ZenOS"),
        sub_item_table = root_items,
    }
end

return M
