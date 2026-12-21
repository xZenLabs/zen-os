-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Load order is behaviour: what the loaders require and apply, in order, and which features
-- they mark in State.runtime_patches. The expected timelines are recorded data.
-- Tokens: "id" = file loaded and applied on the spot; "require id" / "apply id" = only that;
-- "id.method" = setup call; "defer readerui" = work queued for the first ReaderUI load.
local READERUI = "apps/reader/readerui"
local PLUGIN_ROOTS = { "^modules/", "^common/", "^config/" }

-- Feature id -> file. A move changes the path and nothing else; the ids are today's file names.
local FILES = {
    add_sort_title_natural = "modules/library/add_sort_title_natural",
    automatic_series_grouping = "modules/library/automatic_series_grouping",
    book_double_tap = "modules/library/book_double_tap",
    browser_display_mode_by_path = "modules/library/browser/display_mode_by_path",
    browser_flat_view_compat = "modules/library/browser/flat_view_compat",
    browser_folder_sort = "modules/library/browser/folder_sort",
    browser_hide_underline = "modules/library/browser/hide_underline",
    browser_hide_up_folder = "modules/library/browser/hide_up_folder",
    browser_item_table_cache = "modules/library/browser/item_table_cache",
    browser_list_item_layout = "modules/library/browser/list_item_layout",
    browser_show_hidden = "modules/library/browser/show_hidden",
    cache_bookinfo_get_doc_props = "modules/library/cache_bookinfo_get_doc_props",
    collections = "modules/library/collections",
    context_menu = "modules/library/context_menu",
    cover_decode_cache = "modules/library/covers/cover_decode_cache",
    cover_preload = "modules/library/covers/cover_preload",
    coverbrowser_check = "modules/library/integrations/coverbrowser_check",
    coverbrowser_subprocess_compat = "modules/library/integrations/coverbrowser_subprocess_compat",
    disable_modal_drag = "modules/library/disable_modal_drag",
    empty_library = "modules/library/empty_library",
    favorites = "modules/library/favorites",
    group_view = "modules/library/group_view",
    history = "modules/library/history",
    home_page = "modules/library/home",
    kindle_virtual_library = "modules/library/integrations/kindle_library",
    library_background = "modules/library/library_background",
    menu_single_page_scroll_guard = "modules/library/menu_single_page_scroll_guard",
    metadata_editor = "modules/library/metadata_editor",
    navbar = "modules/interface/navbar",
    partial_page_repaint = "modules/library/partial_page_repaint",
    rakuyomi = "modules/library/integrations/rakuyomi",
    search = "modules/library/search",
    status_bar = "modules/library/status_bar",
    filebrowser_status_on_open = "modules/library/status_on_open",
    zen_renderer = "modules/library/zen_renderer",
    zen_scroll_bar = "modules/library/zen_scroll_bar",

    app_launcher = "modules/interface/app_launcher",
    quick_settings = "modules/interface/quick_settings",
    reader_controls = "modules/interface/reader_controls",
    top_menu_swipe_zones = "modules/interface/top_menu_swipe_zones",
    touch_menu_footer = "modules/interface/touch_menu_footer",
    zen_mode = "modules/interface/zen_mode",

    book_status = "modules/reader/book_status",
    bookmarks = "modules/reader/bookmarks",
    dict_quick_lookup = "modules/reader/dict_quick_lookup",
    end_book = "modules/reader/end_book",
    highlight_menu = "modules/reader/highlights/menu",
    highlight_names = "modules/reader/highlights/names",
    library_navigation = "modules/reader/library_navigation",
    margin_hold_guard = "modules/reader/margin_hold_guard",
    night_highlights = "modules/reader/highlights/night_highlights",
    opening_banner = "modules/reader/opening_banner",
    page_browser = "modules/reader/page_browser",
    reader_bar_refresh = "modules/reader/bar_refresh",
    reader_flash_cbz = "modules/reader/flash_cbz",
    reader_footer = "modules/reader/footer/layout",
    reader_footer_cbz_hide = "modules/reader/footer/cbz_hide",
    reader_footer_time_format = "modules/reader/footer/time_format",
    reader_references = "modules/reader/references",
    reader_status_on_open = "modules/reader/status_on_open",
    reader_themes = "modules/reader/themes",
    reader_top_status_bar = "modules/reader/status_bar",
    screensaver_cover = "modules/reader/screensaver_cover",
    stable_page_statistics = "modules/reader/stable_page_statistics",

    brightness_schedule = "modules/system/schedules/brightness_schedule",
    button_feedback = "modules/system/style/button_feedback",
    cloud_storage_home = "modules/system/cloud_storage_home",
    connection_alerts = "modules/system/wifi/connection_alerts",
    frontlight_bar = "modules/system/frontlight_bar",
    glyph_fallback = "modules/system/style/glyph_fallback",
    incognito_mode = "modules/system/incognito_mode",
    kindle_autosuspend_resume = "modules/system/kindle/autosuspend_resume",
    kindle_battery_capacity = "modules/system/kindle/battery_capacity",
    kindle_exit_message = "modules/system/kindle/exit_message",
    kindle_network_profile_guard = "modules/system/kindle/network_profile_guard",
    kindle_radio_chip = "modules/system/kindle/radio_chip",
    kindle_wakeup_recovery = "modules/system/kindle/wakeup_recovery",
    kobo_bluetooth_fix = "modules/system/kobo_bluetooth_fix",
    lockdown_mode = "modules/system/lockdown_mode",
    menu_font = "modules/system/style/menu_font",
    menu_top_swipe = "modules/system/menu_top_swipe",
    night_mode_reconcile = "modules/system/night_mode_reconcile",
    night_mode_schedule = "modules/system/schedules/night_mode_schedule",
    nonblocking_wifi = "modules/system/wifi/nonblocking_wifi",
    opds = "modules/system/opds",
    raw_rounded_fill = "modules/system/style/raw_rounded_fill",
    responsive_keyboard = "modules/system/keyboard",
    rounded_scrollbars = "modules/system/style/rounded_scrollbars",
    schedule_before_suspend = "modules/system/schedules/before_suspend",
    schedule_resume_reapply = "modules/system/schedules/resume_reapply",
    unified_title_style = "modules/system/style/unified_title_style",
    warmth_schedule = "modules/system/schedules/warmth_schedule",
}

-- Setup the loaders run between features; every call is recorded as "id.method".
local STEPS = {
    book_sources = "common/books/book_sources",
    color_style = "common/device/color_style",
    comic_info = "common/books/comic_info",
    kobo_network = "modules/interface/network/adapters/kobo",
    reader_controls_profiles = "modules/interface/reader_controls/profiles",
}

-- Loaded for real: the code under test, and the defaults the configs are built from.
local REAL = {
    loader = "common/core/loader",
    manifest = "modules/manifest",
    features = "common/core/features",
    settings_apply = "modules/settings/apply",
    on_require = "common/core/on_require",
    optional_provider = "common/core/optional_provider",
    defaults = "config/defaults",
    font_language = "common/ui/fonts/font_language",
    library_font_path = "common/ui/fonts/library_font_path",
    plugin_root = "common/core/plugin_root",
    state = "common/core/state",
}

-- Faked: what the loaders touch besides features. Any other plugin file lands in the timeline.
local LOGGER, PLUGIN_SCAN = "common/core/zen_logger", "modules/interface/app_launcher/plugin_scan"
local INERT = {
    "common/reader/status_bar", "common/reader/themes", "common/core/restart", "common/core/shared_state",
    "common/ui/refresh", "modules/reader/references/api",
}

local IDS, STEP_IDS, IS_REAL = {}, {}, {}
for id, path in pairs(FILES) do
    assert(not IDS[path], "two feature ids share " .. path)
    IDS[path] = id
end
for id, path in pairs(STEPS) do STEP_IDS[path] = id end
for _id, path in pairs(REAL) do IS_REAL[path] = true end

-- The one place a require path becomes a feature id.
local function feature_id(path) return IDS[path] end

local function noop() end

local function permissive(fields)
    return setmetatable(fields or {}, { __index = function() return noop end, __call = noop })
end

local function copy(value)
    if type(value) ~= "table" then return value end
    local out = {}
    for key, item in pairs(value) do out[key] = copy(item) end
    return out
end

local function in_plugin(name)
    for _i, root in ipairs(PLUGIN_ROOTS) do
        if name:find(root) then return true end
    end
    return false
end

local function entry(world, id)
    return {
        apply = function(plugin)
            world.log("apply " .. id .. (plugin == world.plugin and "" or " without plugin"))
            if id == world.case.failing then error("failed " .. id) end
        end,
        -- Rakuyomi's own probes: the loader asks the file whether the plugin is there.
        is_available = function() return world.case.rakuyomi == true end,
        installMetadataIntegration = function() world.log(id .. ".installMetadataIntegration") end,
    }
end

-- Clears the plugin's modules, serves fakes through one searcher, and puts everything back.
local function sandbox(case)
    local world = { case = case, timeline = {}, warnings = {} }

    function world.log(token)
        local timeline = world.timeline
        local last = timeline[#timeline]
        local applied = token:match("^apply ([%w_]+)$")
        if applied and last == "require " .. applied then
            timeline[#timeline] = applied
        elseif token ~= last or not token:find("^defer ") then -- back-to-back deferrals act as one
            timeline[#timeline + 1] = token
        end
    end

    local device = {}
    for _i, predicate in ipairs(case.device or {}) do device[predicate] = function() return true end end
    local logger = permissive({ warn = function(...) world.warnings[#world.warnings + 1] = { ... } end })
    local installed = { rakuyomi = case.rakuyomi == true, kindle = case.kindle_plugin == true }
    local fakes = {
        ["gettext"] = function(text) return text end,
        ["device"] = permissive(device),
        ["ui/uimanager"] = permissive({ show = function() world.log("restart prompt") end }),
        ["ui/network/manager"] = {},
        ["ui/widget/confirmbox"] = permissive(),
        ["ui/widget/touchmenu"] = {},
        ["apps/filemanager/filemanager"] = {},
        [LOGGER] = { new = function() return logger end },
        -- nil is a failed scan, which the loader treats as "may be installed".
        [PLUGIN_SCAN] = {
            installed = function() return case.rakuyomi ~= "scan failed" and installed or nil end,
            quickRSS = function() end,
        },
    }
    for _i, path in ipairs(INERT) do fakes[path] = permissive() end

    local function managed(name) return in_plugin(name) or fakes[name] ~= nil or name == READERUI end

    local function searcher(name)
        if IS_REAL[name] then return end
        local id, step = feature_id(name), STEP_IDS[name]
        if name == READERUI then
            return function()
                world.log("load readerui")
                return {}
            end
        elseif id then
            return function()
                world.log("require " .. id)
                return entry(world, id)
            end
        elseif step then
            return function()
                return setmetatable({}, { __index = function(_steps, method)
                    return function() world.log(step .. "." .. method) end
                end })
            end
        elseif fakes[name] ~= nil then
            return function() return fakes[name] end
        elseif in_plugin(name) then
            return function()
                world.log("require " .. name)
                return permissive()
            end
        end
    end

    local loaded, preload = {}, package.preload[READERUI]
    local globals = { "G_reader_settings" }
    local saved = {}
    for _i, name in ipairs(globals) do saved[name] = rawget(_G, name) end
    for name, module in pairs(package.loaded) do
        if managed(name) then
            loaded[name] = module
            package.loaded[name] = nil
        end
    end
    package.preload[READERUI] = nil
    table.insert(package.loaders, 2, searcher)
    _G.G_reader_settings = ZenSpec.memorySettings(
        case.opds_disabled and { plugins_disabled = { opds = true } } or nil)
    if case.reader_open then package.loaded[READERUI] = {} end
    -- Loaded by another plugin before any book (Rakuyomi): the patches wait for the first showReader.
    if case.readerui_loaded then
        package.loaded[READERUI] = { showReader = function() world.log("show reader") end }
    end

    function world.leave()
        table.remove(package.loaders, 2)
        for name in pairs(package.loaded) do
            if managed(name) then package.loaded[name] = nil end
        end
        for name, module in pairs(loaded) do package.loaded[name] = module end
        package.preload[READERUI] = preload
        for _i, name in ipairs(globals) do _G[name] = saved[name] end
    end

    return world
end

local function record_deferrals(world)
    local OnRequire = require(REAL.on_require)
    local when_loaded = OnRequire.whenLoaded
    function OnRequire.whenLoaded(name, fn)
        world.log("defer " .. (name == READERUI and "readerui" or name))
        return when_loaded(name, fn)
    end
end

-- main.lua and modules/lifecycle over inert stubs, for its module driver. A new driver changes only this.
local function boot_plugin(world)
    local stubs = {
        ["common/core/brand_migration"] = { detectStartup = function() return {} end },
        ["common/core/recovery"] = {
            safe_mode = world.case.safe_mode == true, startBoot = function() end, notify = function() end,
        },
        ["ui/widget/container/widgetcontainer"] = { extend = function(_self, class) return class end },
        ["fontlist"] = false,
    }
    local env = { _G = { __zen_ui_uimgr_guard = true } }
    function env.require(name)
        if IS_REAL[name] or name == LOGGER then return require(name) end
        if stubs[name] ~= nil then return stubs[name] end
        -- main.lua's start order and handlers, over the same stubs.
        if name == "modules/lifecycle" then
            return setfenv(assert(loadfile(ZenSpec.root .. "/modules/lifecycle.lua")), env)()
        end
        return permissive()
    end
    local plugin = setfenv(assert(loadfile(ZenSpec.root .. "/main.lua")), setmetatable(env, { __index = _G }))()

    local config = copy(require(REAL.defaults))
    local features = world.case.features
    if features == "missing" then
        config.features = {}
    elseif features ~= nil then
        for key in pairs(config.features) do config.features[key] = features end
    end
    for _i, flag in ipairs(world.case.on or {}) do config.features[flag] = true end
    plugin.config = config
    plugin.saveConfig = function() world.log("plugin.saveConfig") end
    -- Started in a book, the first instance is the reader's.
    if world.case.reader_open then plugin.ui = { document = {} } end
    world.plugin = plugin
end

local RUN = {
    boot = function(world) world.plugin:_initModules() end,
    readerui = function() require(READERUI) end,
    show = function() require(READERUI):showReader() end,
    -- A reader's plugin instance, for a book opened without showReader.
    reader_instance = function(world)
        world.plugin.ui = { document = {} }
        world.plugin:_initModules()
    end,
    set = function(world, step)
        for index = 2, #step do world.plugin.config.features[step[index]] = true end
    end,
    toggle = function(world, step)
        local Apply = require(REAL.settings_apply)
        for index = 2, #step do
            world.plugin.config.features[step[index]] = true
            world.log("toggle " .. step[index])
            Apply.apply_feature_toggle(world.plugin, step[index], true)
        end
    end,
}

local function flat(segments, sorted)
    local tokens = {}
    for _i, segment in ipairs(segments or {}) do
        for _j, token in ipairs(segment) do tokens[#tokens + 1] = token end
    end
    if sorted then table.sort(tokens) end
    return tokens
end

local function marked()
    local ids = {}
    -- The case's own State: plugin modules, this one included, load afresh for every case.
    for id in pairs(require(REAL.state).runtime_patches or {}) do ids[#ids + 1] = id end
    table.sort(ids)
    return ids
end

local function literal(tokens)
    local lines, line = {}, "   "
    for _i, token in ipairs(tokens) do
        local item = (" %q,"):format(token)
        if #line + #item > 100 then
            lines[#lines + 1] = line
            line = "   "
        end
        line = line .. item
    end
    lines[#lines + 1] = line
    return "{\n" .. table.concat(lines, "\n") .. "\n}"
end

local function around(tokens, index)
    local shown = {}
    for at = math.max(1, index - 3), index + 3 do
        local token = tokens[at] or (at == index and "(end)")
        if token then shown[#shown + 1] = at == index and ">> " .. token .. " <<" or token end
    end
    return table.concat(shown, ", ")
end

-- nil when equal; otherwise where the lists part, plus the actual list ready to paste.
local function difference(label, expected, actual)
    for index = 1, math.max(#expected, #actual) do
        if expected[index] ~= actual[index] then
            return ("%s differs at #%d\n  expected: %s\n  actual:   %s\nactual in full:\n%s"):format(
                label, index, around(expected, index), around(actual, index), literal(actual))
        end
    end
end

-- Recorded per loader. A step's timeline is its segments end to end.
local LIBRARY = {
    "book_sources.installMetadataIntegration", "book_sources.installSelectionGuard",
    "comic_info.install", "add_sort_title_natural", "coverbrowser_check",
    "coverbrowser_subprocess_compat", "cover_decode_cache", "disable_modal_drag",
    "browser_flat_view_compat", "menu_single_page_scroll_guard", "browser_folder_sort",
    "browser_item_table_cache", "metadata_editor", "context_menu", "browser_list_item_layout",
    "browser_display_mode_by_path", "browser_show_hidden", "cache_bookinfo_get_doc_props",
    "automatic_series_grouping", "group_view", "home_page", "filebrowser_status_on_open",
    "library_background", "empty_library", "require rakuyomi", "zen_scroll_bar", "navbar", "status_bar",
    "browser_hide_underline", "browser_hide_up_folder", "favorites", "collections", "history", "search",
    "partial_page_repaint", "zen_renderer", "book_double_tap", "cover_preload",
}
local LIBRARY_FLAGS_OFF = {
    "book_sources.installMetadataIntegration", "book_sources.installSelectionGuard",
    "comic_info.install", "add_sort_title_natural", "coverbrowser_check",
    "coverbrowser_subprocess_compat", "cover_decode_cache", "disable_modal_drag",
    "browser_flat_view_compat", "menu_single_page_scroll_guard", "browser_folder_sort",
    "browser_item_table_cache", "metadata_editor", "context_menu", "browser_list_item_layout",
    "browser_display_mode_by_path", "browser_show_hidden", "cache_bookinfo_get_doc_props",
    "automatic_series_grouping", "group_view", "home_page", "filebrowser_status_on_open",
    "library_background", "empty_library", "require rakuyomi", "zen_scroll_bar", "status_bar",
    "browser_hide_up_folder", "partial_page_repaint", "zen_renderer", "book_double_tap",
    "cover_preload",
}
local LIBRARY_RAKUYOMI = {
    "book_sources.installMetadataIntegration", "book_sources.installSelectionGuard",
    "comic_info.install", "require rakuyomi", "rakuyomi.installMetadataIntegration",
    "add_sort_title_natural", "coverbrowser_check", "coverbrowser_subprocess_compat",
    "cover_decode_cache", "disable_modal_drag", "browser_flat_view_compat",
    "menu_single_page_scroll_guard", "browser_folder_sort", "browser_item_table_cache",
    "metadata_editor", "context_menu", "browser_list_item_layout", "browser_display_mode_by_path",
    "browser_show_hidden", "cache_bookinfo_get_doc_props", "automatic_series_grouping", "group_view",
    "home_page", "filebrowser_status_on_open", "library_background", "empty_library", "apply rakuyomi",
    "zen_scroll_bar", "navbar", "status_bar", "browser_hide_underline", "browser_hide_up_folder",
    "favorites", "collections", "history", "search", "partial_page_repaint", "zen_renderer",
    "book_double_tap", "cover_preload",
}
local LIBRARY_SCAN_FAILED = {
    "book_sources.installMetadataIntegration", "book_sources.installSelectionGuard",
    "comic_info.install", "require rakuyomi", "rakuyomi.installMetadataIntegration",
    "add_sort_title_natural", "coverbrowser_check", "coverbrowser_subprocess_compat",
    "cover_decode_cache", "disable_modal_drag", "browser_flat_view_compat",
    "menu_single_page_scroll_guard", "browser_folder_sort", "browser_item_table_cache",
    "kindle_virtual_library", "metadata_editor", "context_menu", "browser_list_item_layout",
    "browser_display_mode_by_path", "browser_show_hidden", "cache_bookinfo_get_doc_props",
    "automatic_series_grouping", "group_view", "home_page", "filebrowser_status_on_open",
    "library_background", "empty_library", "zen_scroll_bar", "navbar", "status_bar",
    "browser_hide_underline", "browser_hide_up_folder", "favorites", "collections", "history", "search",
    "partial_page_repaint", "zen_renderer", "book_double_tap", "cover_preload",
}

local INTERFACE = {
    "quick_settings", "app_launcher", "zen_mode", "top_menu_swipe_zones", "touch_menu_footer",
    "defer readerui",
}
local INTERFACE_FLAGS_OFF = {
    "quick_settings", "top_menu_swipe_zones", "touch_menu_footer", "defer readerui",
}

local READER = {
    "stable_page_statistics", "opening_banner", "book_status", "end_book", "screensaver_cover",
    "dict_quick_lookup", "defer readerui",
}

local SYSTEM = {
    "responsive_keyboard", "night_mode_schedule", "warmth_schedule", "brightness_schedule",
    "menu_top_swipe", "frontlight_bar", "opds", "cloud_storage_home", "color_style.init",
    "lockdown_mode", "incognito_mode", "menu_font", "unified_title_style", "button_feedback",
    "rounded_scrollbars", "raw_rounded_fill", "glyph_fallback", "connection_alerts", "nonblocking_wifi",
    "schedule_resume_reapply", "schedule_before_suspend", "night_mode_reconcile",
}
local SYSTEM_FLAGS_OFF = {
    "night_mode_schedule", "warmth_schedule", "brightness_schedule", "menu_top_swipe", "frontlight_bar",
    "cloud_storage_home", "color_style.init", "lockdown_mode", "incognito_mode", "menu_font",
    "unified_title_style", "button_feedback", "rounded_scrollbars", "raw_rounded_fill",
    "glyph_fallback", "connection_alerts", "nonblocking_wifi", "schedule_resume_reapply",
    "schedule_before_suspend", "night_mode_reconcile",
}
local SYSTEM_KOBO = {
    "responsive_keyboard", "night_mode_schedule", "warmth_schedule", "brightness_schedule",
    "menu_top_swipe", "frontlight_bar", "opds", "cloud_storage_home", "color_style.init",
    "lockdown_mode", "incognito_mode", "menu_font", "unified_title_style", "button_feedback",
    "rounded_scrollbars", "raw_rounded_fill", "glyph_fallback", "kobo_network.install",
    "connection_alerts", "nonblocking_wifi", "schedule_resume_reapply", "schedule_before_suspend",
    "night_mode_reconcile",
}
local SYSTEM_KOBO_MTK = {
    "responsive_keyboard", "night_mode_schedule", "warmth_schedule", "brightness_schedule",
    "menu_top_swipe", "frontlight_bar", "opds", "cloud_storage_home", "color_style.init",
    "lockdown_mode", "incognito_mode", "menu_font", "unified_title_style", "button_feedback",
    "rounded_scrollbars", "raw_rounded_fill", "glyph_fallback", "kobo_network.install",
    "kobo_bluetooth_fix", "connection_alerts", "nonblocking_wifi", "schedule_resume_reapply",
    "schedule_before_suspend", "night_mode_reconcile",
}
local SYSTEM_OPDS_DISABLED = {
    "responsive_keyboard", "night_mode_schedule", "warmth_schedule", "brightness_schedule",
    "menu_top_swipe", "frontlight_bar", "plugin.saveConfig", "cloud_storage_home", "color_style.init",
    "lockdown_mode", "incognito_mode", "menu_font", "unified_title_style", "button_feedback",
    "rounded_scrollbars", "raw_rounded_fill", "glyph_fallback", "connection_alerts", "nonblocking_wifi",
    "schedule_resume_reapply", "schedule_before_suspend", "night_mode_reconcile",
}

-- On a Kindle: its library row after the item table cache, its fixes after cloud storage.
local KINDLE_FIXES = {
    "kindle_autosuspend_resume", "kindle_battery_capacity", "kindle_exit_message", "kindle_wakeup_recovery",
    "kindle_radio_chip", "kindle_network_profile_guard",
}
local function with(list, after, tokens)
    local result = {}
    for _i, token in ipairs(list) do
        result[#result + 1] = token
        if token == after then
            for _j, added in ipairs(tokens) do result[#result + 1] = added end
        end
    end
    return result
end
local LIBRARY_KINDLE = with(LIBRARY, "browser_item_table_cache", { "kindle_virtual_library" })
local SYSTEM_KINDLE = with(SYSTEM, "cloud_storage_home", KINDLE_FIXES)

-- What the two deferrals run when ReaderUI first loads: interface's, then reader's.
local OPENED = { "load readerui", "reader_controls" }
local READER_LAZY = {
    "reader_references", "library_navigation", "page_browser", "reader_status_on_open",
    "reader_footer", "reader_footer_time_format", "reader_footer_cbz_hide", "reader_flash_cbz",
    "reader_bar_refresh", "margin_hold_guard", "bookmarks", "highlight_names", "night_highlights",
    "highlight_menu",
}
local STATUS_BAR = { "reader_top_status_bar" }
local THEMES = { "reader_controls_profiles.install", "reader_themes" }

local MARKED = {
    "automatic_series_grouping", "browser_hide_up_folder", "partial_page_repaint", "quick_settings", "status_bar",
    "top_menu_swipe_zones", "touch_menu_footer",
}
local MARKED_FLAGS = {
    "app_launcher", "browser_hide_underline", "collections", "favorites", "history", "navbar",
    "search", "zen_mode",
}
local MARKED_LAZY = { "reader_controls", "reader_themes", "reader_top_status_bar" }

local BOOT = { "boot", expect = { LIBRARY, INTERFACE, READER, SYSTEM }, marked = { MARKED, MARKED_FLAGS } }
local BOOT_FLAGS_OFF = {
    "boot", expect = { LIBRARY_FLAGS_OFF, INTERFACE_FLAGS_OFF, READER, SYSTEM_FLAGS_OFF }, marked = { MARKED },
}
local OPEN = {
    "readerui", expect = { OPENED, READER_LAZY, STATUS_BAR, THEMES },
    marked = { MARKED, MARKED_FLAGS, MARKED_LAZY },
}
local NOTHING_NEW = { "readerui", marked = { MARKED, MARKED_FLAGS, MARKED_LAZY } }

local CASES = {
    { name = "default config", steps = {
        BOOT,
        { "boot", marked = { MARKED, MARKED_FLAGS } }, -- a second plugin instance
        OPEN,
    } },
    { name = "every feature on", features = true, steps = { BOOT, OPEN } },
    { name = "every feature off", features = false, steps = {
        BOOT_FLAGS_OFF,
        { "readerui", expect = { OPENED, READER_LAZY, THEMES },
            marked = { MARKED, { "reader_controls", "reader_themes" } } },
    } },
    -- `== true` flags stay off, `~= false` ones (keyboard, OPDS) stay on.
    { name = "feature flags missing", features = "missing", steps = {
        { "boot", expect = { LIBRARY_FLAGS_OFF, INTERFACE_FLAGS_OFF, READER, SYSTEM }, marked = { MARKED } },
        { "readerui", expect = { OPENED, READER_LAZY, THEMES },
            marked = { MARKED, { "reader_controls", "reader_themes" } } },
    } },
    -- The lazy flags are read when ReaderUI loads, not at boot.
    { name = "flag switched on after boot", features = false, steps = {
        BOOT_FLAGS_OFF,
        { "set", "reader_top_status_bar", marked = { MARKED } },
        { "readerui", expect = { OPENED, READER_LAZY, STATUS_BAR, THEMES }, marked = { MARKED, MARKED_LAZY } },
    } },
    -- ReaderUI is already loaded, so both deferrals run on the spot, ahead of the system loader.
    { name = "started in a book", reader_open = true, steps = {
        { "boot",
            expect = { LIBRARY, INTERFACE, { "reader_controls" }, READER, READER_LAZY, STATUS_BAR, THEMES, SYSTEM },
            marked = { MARKED, MARKED_FLAGS, MARKED_LAZY } },
    } },
    { name = "features toggled at runtime", features = false, steps = {
        BOOT_FLAGS_OFF,
        { "toggle", "navbar", "quick_settings", "app_launcher", "zen_mode", "status_bar",
            "browser_hide_underline", "browser_hide_up_folder", "automatic_series_grouping",
            "reader_controls", "reader_themes",
            expect = { {
                "toggle navbar", "navbar", "toggle quick_settings", "toggle app_launcher", "app_launcher",
                "toggle zen_mode", "zen_mode", "toggle status_bar", "toggle browser_hide_underline",
                "restart prompt", "toggle browser_hide_up_folder", "toggle automatic_series_grouping",
                "toggle reader_controls", "reader_controls",
                "toggle reader_themes", "reader_themes",
            } },
            marked = { MARKED, {
                "app_launcher", "navbar", "reader_controls", "reader_themes", "zen_mode",
            } } },
        { "readerui",
            expect = { { "load readerui" }, READER_LAZY, { "reader_controls_profiles.install" } },
            marked = { MARKED, {
                "app_launcher", "navbar", "reader_controls", "reader_themes", "zen_mode",
            } } },
    } },
    -- The toggle's own refresh requires ReaderUI, which runs both deferrals from the library.
    { name = "reader status bar toggled in the library", features = false, steps = {
        BOOT_FLAGS_OFF,
        { "toggle", "reader_top_status_bar",
            expect = { { "toggle reader_top_status_bar", "reader_top_status_bar" }, OPENED, READER_LAZY, THEMES },
            marked = { MARKED, MARKED_LAZY } },
        { "readerui", marked = { MARKED, MARKED_LAZY } },
    } },
    { name = "references toggled in the library", steps = {
        BOOT,
        { "toggle", "reader_references",
            expect = { { "toggle reader_references" }, OPENED, READER_LAZY, STATUS_BAR, THEMES },
            marked = { MARKED, MARKED_FLAGS, MARKED_LAZY } },
        NOTHING_NEW,
    } },
    { name = "kobo", device = { "isKobo" }, steps = {
        { "boot", expect = { LIBRARY, INTERFACE, READER, SYSTEM_KOBO }, marked = { MARKED, MARKED_FLAGS } },
        OPEN,
    } },
    { name = "kobo mtk", device = { "isKobo", "isMTK" }, steps = {
        { "boot", expect = { LIBRARY, INTERFACE, READER, SYSTEM_KOBO_MTK }, marked = { MARKED, MARKED_FLAGS } },
        OPEN,
    } },
    -- Kindle rows load on a Kindle only; themes load on any device, whatever their flag says.
    { name = "kindle", device = { "isKindle" }, steps = {
        { "boot", expect = { LIBRARY_KINDLE, INTERFACE, READER, SYSTEM_KINDLE }, marked = { MARKED, MARKED_FLAGS } },
        OPEN,
    } },
    { name = "colour kindle", device = { "isKindle", "hasColorScreen" }, steps = {
        { "boot", expect = { LIBRARY_KINDLE, INTERFACE, READER, SYSTEM_KINDLE }, marked = { MARKED, MARKED_FLAGS } },
        OPEN,
    } },
    { name = "kindle library plugin off kindle", kindle_plugin = true, steps = {
        { "boot", expect = { LIBRARY_KINDLE, INTERFACE, READER, SYSTEM }, marked = { MARKED, MARKED_FLAGS } },
        OPEN,
    } },
    { name = "rakuyomi installed", rakuyomi = true, steps = {
        { "boot", expect = { LIBRARY_RAKUYOMI, INTERFACE, READER, SYSTEM },
            marked = { MARKED, MARKED_FLAGS, { "rakuyomi" } } },
        { "readerui", expect = { OPENED, READER_LAZY, STATUS_BAR, THEMES },
            marked = { MARKED, MARKED_FLAGS, MARKED_LAZY, { "rakuyomi" } } },
    } },
    -- Rakuyomi loads ReaderUI as plugins load: the patches still wait for the first book, in the same order.
    { name = "rakuyomi loads readerui first", rakuyomi = true, readerui_loaded = true, steps = {
        { "boot", expect = { LIBRARY_RAKUYOMI, INTERFACE, READER, SYSTEM },
            marked = { MARKED, MARKED_FLAGS, { "rakuyomi" } } },
        { "show", expect = { { "reader_controls" }, READER_LAZY, STATUS_BAR, THEMES, { "show reader" } },
            marked = { MARKED, MARKED_FLAGS, MARKED_LAZY, { "rakuyomi" } } },
        { "show", expect = { { "show reader" } }, marked = { MARKED, MARKED_FLAGS, MARKED_LAZY, { "rakuyomi" } } },
    } },
    { name = "rakuyomi loads readerui, book opened without showReader", rakuyomi = true, readerui_loaded = true,
        steps = {
            { "boot", expect = { LIBRARY_RAKUYOMI, INTERFACE, READER, SYSTEM },
                marked = { MARKED, MARKED_FLAGS, { "rakuyomi" } } },
            { "reader_instance", expect = { { "reader_controls" }, READER_LAZY, STATUS_BAR, THEMES },
                marked = { MARKED, MARKED_FLAGS, MARKED_LAZY, { "rakuyomi" } } },
            { "show", expect = { { "show reader" } },
                marked = { MARKED, MARKED_FLAGS, MARKED_LAZY, { "rakuyomi" } } },
        } },
    { name = "plugin scan failed", rakuyomi = "scan failed", steps = {
        { "boot", expect = { LIBRARY_SCAN_FAILED, INTERFACE, READER, SYSTEM }, marked = { MARKED, MARKED_FLAGS } },
        OPEN,
    } },
    { name = "koreader opds disabled", opds_disabled = true, flags = { zen_opds = false }, steps = {
        { "boot", expect = { LIBRARY, INTERFACE, READER, SYSTEM_OPDS_DISABLED }, marked = { MARKED, MARKED_FLAGS } },
        OPEN,
    } },
    { name = "themes flag alone", features = false, on = { "reader_themes" }, steps = {
        BOOT_FLAGS_OFF,
        { "readerui", expect = { OPENED, READER_LAZY, THEMES },
            marked = { MARKED, { "reader_controls", "reader_themes" } } },
    } },
    -- A failed apply is not marked, and nothing after it is skipped.
    { name = "a feature that fails to apply", failing = "navbar", warnings = 1, steps = {
        { "boot", expect = { LIBRARY, INTERFACE, READER, SYSTEM }, marked = { MARKED, {
            "app_launcher", "browser_hide_underline", "collections", "favorites", "history", "search",
            "zen_mode",
        } } },
        { "readerui", expect = { OPENED, READER_LAZY, STATUS_BAR, THEMES }, marked = { MARKED, MARKED_LAZY, {
            "app_launcher", "browser_hide_underline", "collections", "favorites", "history", "search",
            "zen_mode",
        } } },
    } },
}

-- Safe mode, after repeated crashes: only rows marked `safe`, in manifest order, and nothing
-- waits for ReaderUI.
local SAFE = {
    "add_sort_title_natural", "coverbrowser_subprocess_compat", "browser_folder_sort", "incognito_mode",
    "glyph_fallback", "night_mode_reconcile",
}
local SAFE_KOBO_MTK = {
    "add_sort_title_natural", "coverbrowser_subprocess_compat", "browser_folder_sort", "incognito_mode",
    "glyph_fallback", "kobo_bluetooth_fix", "night_mode_reconcile",
}
local SAFE_KINDLE = with(SAFE, "browser_folder_sort", {
    "kindle_autosuspend_resume", "kindle_battery_capacity", "kindle_wakeup_recovery", "kindle_radio_chip",
    "kindle_network_profile_guard",
})
local SAFE_OPENED = { "readerui", expect = { { "load readerui" } }, marked = {} }
for _i, case in ipairs({
    { name = "safe mode", steps = { { "boot", expect = { SAFE }, marked = {} }, SAFE_OPENED } },
    { name = "safe mode, every feature on", features = true, steps = {
        { "boot", expect = { SAFE }, marked = {} }, SAFE_OPENED,
    } },
    { name = "safe mode, started in a book", reader_open = true, steps = {
        { "boot", expect = { SAFE }, marked = {} },
    } },
    { name = "safe mode, kindle", device = { "isKindle" }, steps = {
        { "boot", expect = { SAFE_KINDLE }, marked = {} }, SAFE_OPENED,
    } },
    { name = "safe mode, kobo mtk", device = { "isKobo", "isMTK" }, steps = {
        { "boot", expect = { SAFE_KOBO_MTK }, marked = {} }, SAFE_OPENED,
    } },
}) do
    case.safe_mode = true
    CASES[#CASES + 1] = case
end

-- Each boot flag gates its own feature and no other: flag, feature id.
local GATES = {
    { "navbar", "navbar" }, { "browser_hide_underline", "browser_hide_underline" },
    { "favorites", "favorites" }, { "collections", "collections" }, { "history", "history" },
    { "search", "search" }, { "app_launcher", "app_launcher" }, { "zen_mode", "zen_mode" },
    { "zen_keyboard", "responsive_keyboard" }, { "zen_opds", "opds" },
}
for _i, gate in ipairs(GATES) do
    local flag, id = gate[1], gate[2]
    local expect, mark = {}, {}
    for _j, token in ipairs(flat(BOOT.expect)) do
        local gated = false
        for _k, other in ipairs(GATES) do gated = gated or (token == other[2] and token ~= id) end
        if not gated then expect[#expect + 1] = token end
    end
    for _j, marked_id in ipairs(MARKED_FLAGS) do
        if marked_id == id then mark[1] = id end
    end
    CASES[#CASES + 1] = { name = "only " .. flag .. " on", features = false, on = { flag }, steps = {
        { "boot", expect = { expect }, marked = { MARKED, mark } },
        { "readerui", expect = { OPENED, READER_LAZY, THEMES },
            marked = { MARKED, mark, { "reader_controls", "reader_themes" } } },
    } }
end

describe("feature load order", function()
    it("names real files", function()
        local paths = { LOGGER, PLUGIN_SCAN }
        for _i, group in ipairs({ FILES, STEPS, REAL, INERT }) do
            for _key, path in pairs(group) do paths[#paths + 1] = path end
        end
        for _i, path in ipairs(paths) do
            local file = io.open(ZenSpec.root .. "/" .. path .. ".lua")
            assert.is_truthy(file, "no file at " .. path)
            file:close()
        end
    end)

    for _i, case in ipairs(CASES) do
        it(case.name, function()
            local world = sandbox(case)
            finally(world.leave)
            record_deferrals(world)
            boot_plugin(world)

            for index, step in ipairs(case.steps) do
                world.timeline = {}
                RUN[step[1]](world, step)
                local label = ("%s, step %d (%s)"):format(case.name, index, step[1])
                local problem = difference(label, flat(step.expect), world.timeline)
                    or difference(label .. ", marked", flat(step.marked, true), marked())
                assert.is_true(not problem, problem)
            end
            for flag, value in pairs(case.flags or {}) do
                assert.are.equal(value, world.plugin.config.features[flag], flag)
            end
            assert.are.equal(case.warnings or 0, #world.warnings)
        end)
    end
end)
