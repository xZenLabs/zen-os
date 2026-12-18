-- Every feature, in the order it loads. Order is behaviour: features wrap the same KOReader
-- methods, so a row's position decides who wraps whom (ARCHITECTURE.md > Load order).
--
-- Row fields:
--   id             unique name; a flagged feature's key in config.features, and its name in the
--                  applied set
--   file           module returning { apply = function(plugin) ... end }
--   run            instead of file: function(plugin), setup that is not a feature but has to
--                  happen at this position
--   when           nil: always | "feature": config.features[id] is true | function(plugin) |
--                  "on_demand": never applied by the loader, its caller runs it
--   after_require  apply when KOReader first loads this module, or at once if it already has;
--                  `when` is then read at that moment, not at boot
--   track          record the feature in the applied set; "once" also skips it when settings
--                  applied it first
--   toggle         settings apply it on the spot when its switch turns on
--   safe           also loads in safe mode, after repeated crashes (ARCHITECTURE.md > Recovery says
--                  which rows and why)
local Features = require("common/core/features")

local READERUI = "apps/reader/readerui"
local RAKUYOMI = "modules/library/integrations/rakuyomi"

local function provider(module, method, ...)
    return require("common/core/optional_provider").call(module, method, ...)
end

local function unless_off(flag)
    return function(plugin) return Features.not_disabled(plugin, flag) end
end

-- nil is a failed scan: Rakuyomi may be there.
local function rakuyomi_may_be_installed()
    local ok, PluginScan = pcall(require, "modules/interface/app_launcher/plugin_scan")
    local installed = ok and type(PluginScan) == "table" and PluginScan.installed() or nil
    return not installed or installed.rakuyomi
end

local function koreader_opds_enabled()
    local settings = rawget(_G, "G_reader_settings")
    if type(settings) ~= "table" or type(settings.readSetting) ~= "function" then return true end
    local disabled_plugins = settings:readSetting("plugins_disabled")
    return type(disabled_plugins) ~= "table" or not disabled_plugins.opds
end

local function zen_opds_usable(plugin)
    return Features.not_disabled(plugin, "zen_opds") and koreader_opds_enabled()
end

local function zen_opds_unusable(plugin)
    return Features.not_disabled(plugin, "zen_opds") and not koreader_opds_enabled()
end

local function has_reader_controls(plugin)
    return plugin.config and type(plugin.config.reader_controls) == "table"
end

local function wants_reader_themes(plugin)
    local Device = require("device")
    return Features.enabled(plugin, "reader_themes")
        or Device.isKindle and Device:isKindle() and Device.hasColorScreen and Device:hasColorScreen()
        or has_reader_controls(plugin)
end

local function is_kobo()
    local Device = require("device")
    return Device.isKobo and Device:isKobo()
end

local function is_kobo_mtk()
    local Device = require("device")
    return is_kobo() and Device.isMTK and Device:isMTK()
end

return {
    -- Library and Home.
    { id = "book_sources_metadata", run = function()
        provider("common/books/book_sources", "installMetadataIntegration")
    end },
    { id = "book_sources_selection_guard", run = function()
        provider("common/books/book_sources", "installSelectionGuard")
    end },
    { id = "comic_info", run = function(plugin) provider("common/books/comic_info", "install", plugin) end },
    -- The BookInfo/BookInfoManager wrappers go in first, and only where Rakuyomi can be.
    { id = "rakuyomi_metadata", when = rakuyomi_may_be_installed, run = function()
        provider(RAKUYOMI, "installMetadataIntegration")
    end },
    { id = "add_sort_title_natural", file = "modules/library/add_sort_title_natural", safe = true },
    { id = "coverbrowser_check", file = "modules/library/integrations/coverbrowser_check" },
    { id = "coverbrowser_subprocess_compat", file = "modules/library/integrations/coverbrowser_subprocess_compat",
        safe = true },
    { id = "cover_decode_cache", file = "modules/library/covers/cover_decode_cache" },
    { id = "disable_modal_drag", file = "modules/library/disable_modal_drag" },
    { id = "browser_flat_view_compat", file = "modules/library/browser/flat_view_compat" },
    { id = "menu_single_page_scroll_guard", file = "modules/library/menu_single_page_scroll_guard" },
    -- Before context_menu, which needs __ZEN_FOLDER_SORT.
    { id = "browser_folder_sort", file = "modules/library/browser/folder_sort", safe = true },
    { id = "browser_item_table_cache", file = "modules/library/browser/item_table_cache" },
    { id = "kindle_library", file = "modules/library/integrations/kindle_library" },
    { id = "metadata_editor", file = "modules/library/metadata_editor" },
    { id = "context_menu", file = "modules/library/context_menu" },
    { id = "browser_list_item_layout", file = "modules/library/browser/list_item_layout" },
    { id = "browser_display_mode_by_path", file = "modules/library/browser/display_mode_by_path" },
    { id = "browser_show_hidden", file = "modules/library/browser/show_hidden" },
    { id = "cache_bookinfo_get_doc_props", file = "modules/library/cache_bookinfo_get_doc_props" },
    -- Untracked, so its switch applies it a second time (it guards itself).
    { id = "automatic_series_grouping", file = "modules/library/automatic_series_grouping", toggle = true },
    { id = "group_view", file = "modules/library/group_view" },
    { id = "home_page", file = "modules/library/home" },
    { id = "status_on_open", file = "modules/library/status_on_open" },
    { id = "library_background", file = "modules/library/library_background" }, -- off while no image is set
    { id = "empty_library", file = "modules/library/empty_library" },
    { id = "rakuyomi", file = "modules/library/integrations/rakuyomi", track = true,
        when = function() return provider(RAKUYOMI, "is_available") end },
    { id = "zen_scroll_bar", file = "modules/library/zen_scroll_bar" },
    { id = "navbar", file = "modules/interface/navbar", when = "feature", track = true, toggle = true },
    { id = "status_bar", file = "modules/library/status_bar", track = true, toggle = true },
    -- Switching it on needs a restart, so no toggle.
    { id = "browser_hide_underline", file = "modules/library/browser/hide_underline", when = "feature", track = true },
    { id = "browser_hide_up_folder", file = "modules/library/browser/hide_up_folder", track = true, toggle = true },
    { id = "favorites", file = "modules/library/favorites", when = "feature", track = true },
    { id = "collections", file = "modules/library/collections", when = "feature", track = true },
    { id = "history", file = "modules/library/history", when = "feature", track = true },
    { id = "search", file = "modules/library/search", when = "feature", track = true },
    { id = "partial_page_repaint", file = "modules/library/partial_page_repaint", track = true },
    { id = "zen_renderer", file = "modules/library/zen_renderer" },
    -- After all three book-item renderers expose their item classes.
    { id = "book_double_tap", file = "modules/library/book_double_tap" },
    -- Last in the library, so its measurements wrap the final CoverMenu.
    { id = "cover_preload", file = "modules/library/covers/cover_preload" },

    -- Menus and controls.
    -- Always: its button definitions back Launcher, navbar and Home entries even with the tab off.
    { id = "quick_settings", file = "modules/interface/quick_settings", track = true, toggle = true },
    { id = "app_launcher", file = "modules/interface/app_launcher", when = "feature", track = true, toggle = true },
    { id = "zen_mode", file = "modules/interface/zen_mode", when = "feature", track = true, toggle = true },
    -- Always: swipe zones pick the opening tab; the footer moves pagination left.
    { id = "top_menu_swipe_zones", file = "modules/interface/top_menu_swipe_zones", track = true },
    { id = "touch_menu_footer", file = "modules/interface/touch_menu_footer", track = true },
    -- ReaderMenu only. Applied again here after its switch already did (it guards itself).
    { id = "reader_controls", file = "modules/interface/reader_controls", after_require = READERUI,
        track = true, toggle = true },

    -- Reader. These six also patch library-side UI (statistics, banner tap hooks, book status,
    -- end-of-book menu, screensaver, dictionary), so they apply at boot.
    { id = "stable_page_statistics", file = "modules/reader/stable_page_statistics" },
    { id = "opening_banner", file = "modules/reader/opening_banner" },
    { id = "book_status", file = "modules/reader/book_status" },
    { id = "end_book", file = "modules/reader/end_book" },
    { id = "screensaver_cover", file = "modules/reader/screensaver_cover" },
    { id = "dict_quick_lookup", file = "modules/reader/dict_quick_lookup" },
    { id = "reader_references", file = "modules/reader/references", after_require = READERUI },
    -- KOReader's File browser gesture takes the same transition as ZenOS.
    { id = "library_navigation", file = "modules/reader/library_navigation", after_require = READERUI },
    { id = "page_browser", file = "modules/reader/page_browser", after_require = READERUI },
    { id = "reader_status_on_open", file = "modules/reader/status_on_open", after_require = READERUI },
    { id = "reader_footer", file = "modules/reader/footer/layout", after_require = READERUI },
    { id = "reader_footer_time_format", file = "modules/reader/footer/time_format", after_require = READERUI },
    { id = "reader_footer_cbz_hide", file = "modules/reader/footer/cbz_hide", after_require = READERUI },
    { id = "reader_flash_cbz", file = "modules/reader/flash_cbz", after_require = READERUI },
    { id = "reader_bar_refresh", file = "modules/reader/bar_refresh", after_require = READERUI },
    { id = "margin_hold_guard", file = "modules/reader/margin_hold_guard", after_require = READERUI },
    { id = "bookmarks", file = "modules/reader/bookmarks", after_require = READERUI },
    { id = "highlight_names", file = "modules/reader/highlights/names", after_require = READERUI },
    { id = "night_highlights", file = "modules/reader/highlights/night_highlights", after_require = READERUI },
    { id = "highlight_menu", file = "modules/reader/highlights/menu", after_require = READERUI },
    { id = "reader_top_status_bar", file = "modules/reader/status_bar", when = "feature", after_require = READERUI,
        track = "once", toggle = true },
    { id = "reader_controls_profiles", when = has_reader_controls, after_require = READERUI, run = function(plugin)
        require("modules/interface/reader_controls/profiles").install(plugin)
    end },
    { id = "reader_themes", file = "modules/reader/themes", when = wants_reader_themes, after_require = READERUI,
        track = "once", toggle = true },

    -- Device and background behaviour. Every kindle feature loads on every device and checks
    -- the device itself.
    { id = "responsive_keyboard", file = "modules/system/keyboard", when = unless_off("zen_keyboard") },
    { id = "night_mode_schedule", file = "modules/system/schedules/night_mode_schedule" },
    { id = "warmth_schedule", file = "modules/system/schedules/warmth_schedule" },
    { id = "brightness_schedule", file = "modules/system/schedules/brightness_schedule" },
    { id = "menu_top_swipe", file = "modules/system/menu_top_swipe" },
    { id = "frontlight_bar", file = "modules/system/frontlight_bar" },
    -- Zen OPDS builds on KOReader's OPDS plugin: with that one disabled, switch ours off for good.
    { id = "zen_opds_off", when = zen_opds_unusable, run = function(plugin)
        plugin.config.features.zen_opds = false
        if type(plugin.saveConfig) == "function" then plugin:saveConfig() end
        require("common/core/zen_logger").new("modules/manifest").info(
            "Zen OPDS disabled because KOReader OPDS is disabled")
    end },
    { id = "opds", file = "modules/system/opds", when = zen_opds_usable },
    { id = "cloud_storage_home", file = "modules/system/cloud_storage_home" },
    { id = "kindle_autosuspend_resume", file = "modules/system/kindle/autosuspend_resume", safe = true },
    { id = "kindle_battery_capacity", file = "modules/system/kindle/battery_capacity", safe = true },
    { id = "kindle_exit_message", file = "modules/system/kindle/exit_message" },
    { id = "kindle_wakeup_recovery", file = "modules/system/kindle/wakeup_recovery", safe = true },
    { id = "kindle_network_profile_guard", file = "modules/system/kindle/network_profile_guard", safe = true },
    { id = "color_style", run = function(plugin) require("common/device/color_style").init(plugin.config) end },
    -- Wraps the reader features (margin_hold_guard) only when KOReader started in a book;
    -- started in the library they load later and wrap it.
    { id = "lockdown_mode", file = "modules/system/lockdown_mode" },
    -- Always installed: the wrappers do nothing until the incognito_mode flag is on.
    { id = "incognito_mode", file = "modules/system/incognito_mode", safe = true },
    { id = "menu_font", file = "modules/system/style/menu_font" },
    { id = "unified_title_style", file = "modules/system/style/unified_title_style" },
    { id = "button_feedback", file = "modules/system/style/button_feedback" },
    { id = "rounded_scrollbars", file = "modules/system/style/rounded_scrollbars" },
    { id = "raw_rounded_fill", file = "modules/system/style/raw_rounded_fill" },
    { id = "glyph_fallback", file = "modules/system/style/glyph_fallback", safe = true },
    { id = "kobo_network", when = is_kobo, run = function()
        require("modules/interface/network/adapters/kobo").install(require("ui/network/manager"))
    end },
    { id = "kobo_bluetooth_fix", file = "modules/system/kobo_bluetooth_fix", when = is_kobo_mtk, safe = true },
    { id = "connection_alerts", file = "modules/system/wifi/connection_alerts" },
    { id = "nonblocking_wifi", file = "modules/system/wifi/nonblocking_wifi" },
    { id = "schedule_resume_reapply", file = "modules/system/schedules/resume_reapply" },
    { id = "schedule_before_suspend", file = "modules/system/schedules/before_suspend" },
    { id = "night_mode_reconcile", file = "modules/system/night_mode_reconcile", safe = true },

    -- Run by their callers. main.lua runs the check before any other ZenOS module loads;
    -- the navbar and the stats settings open the stats page.
    { id = "incompatible_plugins_check", file = "modules/library/integrations/incompatible_plugins_check",
        when = "on_demand" },
    { id = "stats", file = "modules/library/stats", when = "on_demand" },
}
