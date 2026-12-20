-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

local Features = require("common/core/features")
local _ = require("gettext")
local OptionalProvider = require("common/core/optional_provider")
local State = require("common/core/state")

---@class ZenDispatch
local M = {}
local zen_action_active

local function save_config(plugin)
    if plugin and type(plugin.saveConfig) == "function" then
        plugin:saveConfig()
    end
end

local function get_reader()
    local ok, ReaderUI = pcall(require, "apps/reader/readerui")
    return ok and ReaderUI and ReaderUI.instance or nil
end

local function refresh_reader()
    local reader = get_reader()
    if reader then
        require("ui/uimanager"):setDirty(reader, "ui")
    end
end

local function refresh_incognito_indicators()
    local ok_fm, FileManager = pcall(require, "apps/filemanager/filemanager")
    local file_manager = ok_fm and FileManager and FileManager.instance
    local UIManager = require("ui/uimanager")
    local refreshed = false
    local stack = UIManager._window_stack
    for i = type(stack) == "table" and #stack or 0, 1, -1 do
        local widget = stack[i] and stack[i].widget
        if widget and type(widget._zen_status_refresh) == "function" then
            pcall(widget._zen_status_refresh, widget)
            refreshed = true
            break
        elseif widget and type(widget._zen_home_refresh_clock_widgets) == "function" then
            pcall(widget._zen_home_refresh_clock_widgets, widget)
            refreshed = true
            break
        elseif widget == file_manager and type(file_manager._updateStatusBar) == "function" then
            pcall(file_manager._updateStatusBar, file_manager)
            refreshed = true
            break
        end
    end
    if not refreshed and file_manager and type(file_manager._updateStatusBar) == "function" then
        pcall(file_manager._updateStatusBar, file_manager)
    end
    refresh_reader()
end

local function open_navbar_tab(tab_id)
    local open = State.navbar_open_tab
    if type(open) ~= "function" then return false end
    return open(tab_id) ~= false
end

local group_view_show = {
    authors = "showAuthorsView",
    series = "showSeriesView",
    tags = "showTagsView",
}

local function tab_fallback(plugin, tab_id)
    local SharedState = require("common/core/shared_state")
    if tab_id == "home" then
        local home = SharedState.get(plugin, "home")
        if home and type(home.showHomeView) == "function" then
            home.showHomeView()
            return true
        end
        return false
    end
    local fn_name = group_view_show[tab_id]
    if not fn_name then return false end
    local gv = SharedState.get(plugin, "group_view")
    if not (gv and type(gv[fn_name]) == "function") then return false end
    gv[fn_name](nil)
    return true
end

local function show_tab_from_filemanager(plugin, tab_id)
    -- Already on Home: its next page.
    if tab_id == "home" and State.home_advance and State.home_advance() then return true end
    local ok_fm, FileManager = pcall(require, "apps/filemanager/filemanager")
    local fm = ok_fm and FileManager and FileManager.instance
    if fm then
        require("common/core/utils").closeWidgetsAbove(fm)
    end
    if open_navbar_tab(tab_id) then return true end
    return tab_fallback(plugin, tab_id)
end

local function show_zen_tab(plugin, tab_id, opts)
    opts = opts or {}
    if not opts.open_home then opts.target_tab = tab_id end
    local reader = get_reader()
    if reader and reader.document then
        return require("common/reader/library_navigation").showFromReader(reader, plugin, opts)
    end
    return show_tab_from_filemanager(plugin, tab_id)
end

local function show_library_from_filemanager()
    local ok_fm, FileManager = pcall(require, "apps/filemanager/filemanager")
    local fm = ok_fm and FileManager and FileManager.instance
    if fm then require("common/core/utils").closeWidgetsAbove(fm) end

    local open_default = State.navbar_open_default_tab
    if type(open_default) == "function" then
        open_default()
        return true
    end

    local home_dir = require("common/core/paths").getHomeDir()
    if fm and fm.file_chooser and home_dir then
        fm.file_chooser.path_items[home_dir] = nil
        fm.file_chooser:changeToPath(home_dir)
        return true
    end
    return false
end

local function show_library(plugin)
    local reader = get_reader()
    if reader and reader.document then
        return require("common/reader/library_navigation").showFromReader(reader, plugin)
    end
    return show_library_from_filemanager()
end

local function show_folder_from_filemanager(folder)
    if type(folder) ~= "string" or folder == "" then return false end
    local lfs = require("libs/libkoreader-lfs")
    if lfs.attributes(folder, "mode") ~= "directory" then
        require("ui/uimanager"):show(require("ui/widget/infomessage"):new{
            text = _("ZenOS: folder not found: ") .. folder,
        })
        return false
    end
    local ok_fm, FileManager = pcall(require, "apps/filemanager/filemanager")
    local fm = ok_fm and FileManager and FileManager.instance
    if not fm or not fm.file_chooser then return false end
    local open_folder = State.navbar_open_folder
    if type(open_folder) == "function" then return open_folder(folder) == true end
    require("common/core/utils").closeWidgetsAbove(fm)
    local paths = require("common/core/paths")
    local direct_archive = paths.isArchiveRoot(folder)
    fm.file_chooser._zen_direct_archive_root = direct_archive and paths.getArchiveDir() or nil
    fm.file_chooser._zen_opening_archive_root = direct_archive or nil
    fm.file_chooser:changeToPath(folder)
    return true
end

local function show_zen_folder(plugin, folder)
    if type(folder) ~= "string" or folder == "" then
        require("ui/uimanager"):show(require("ui/widget/infomessage"):new{
            text = _("ZenOS: no folder set for this action."),
        })
        return false
    end
    local reader = get_reader()
    if reader and reader.document then
        return require("common/reader/library_navigation").showFromReader(reader, plugin, { target_folder = folder })
    end
    return show_folder_from_filemanager(folder)
end

local function show_tag_from_filemanager(plugin, tag)
    if type(tag) ~= "string" or tag == "" then return false end
    local ok_fm, FileManager = pcall(require, "apps/filemanager/filemanager")
    local fm = ok_fm and FileManager and FileManager.instance
    if fm then require("common/core/utils").closeWidgetsAbove(fm) end
    local open_tag = State.navbar_open_tag
    if type(open_tag) == "function" then return open_tag(tag) == true end
    local GroupView = require("common/core/shared_state").get(plugin, "group_view")
    if GroupView and type(GroupView.showTagDetail) == "function" then
        GroupView.showTagDetail(tag)
        return true
    end
    return false
end

local function show_zen_tag(plugin, tag)
    if type(tag) ~= "string" or tag == "" then return false end
    local reader = get_reader()
    if reader and reader.document then
        return require("common/reader/library_navigation").showFromReader(
            reader, plugin, { target_tag = tag })
    end
    return show_tag_from_filemanager(plugin, tag)
end

local function apply_top_status_bar(plugin, enabled)
    OptionalProvider.get("settings_apply").apply_feature_toggle(plugin, "reader_top_status_bar", enabled)
end

local function is_top_status_bar_enabled(plugin)
    return Features.enabled(plugin, "reader_top_status_bar")
end

local function set_top_status_bar(plugin, enabled)
    local features = plugin and plugin.config and plugin.config.features
    if type(features) ~= "table" then return false end
    if features.reader_top_status_bar == enabled then
        refresh_reader()
        return true
    end
    features.reader_top_status_bar = enabled
    save_config(plugin)
    apply_top_status_bar(plugin, enabled)
    return true
end

local function get_footer()
    local reader = get_reader()
    return reader and reader.view and reader.view.footer or nil
end

-- Zen setting only; KOReader's tap-to-cycle "off" mode is not a disable.
---@param plugin? ZenPlugin
---@return boolean
local function is_bottom_status_bar_enabled(plugin)
    local plugin_config = plugin and plugin.config
    if type(plugin_config) ~= "table" then return false end
    local reader_footer = plugin_config.reader_footer
    return type(reader_footer) ~= "table" or reader_footer.status_bar_enabled ~= false
end

local function fallback_footer_mode(footer)
    if not footer or type(footer.mode_list) ~= "table" then return 1 end
    return footer.mode_list.page_progress or 1
end

---@param plugin? ZenPlugin
---@param enabled boolean
---@return true
local function set_bottom_status_bar(plugin, enabled)
    local footer = get_footer()

    local plugin_config = plugin and plugin.config or nil
    local reader_footer
    if plugin_config then
        if type(plugin_config.reader_footer) ~= "table" then
            plugin_config.reader_footer = {}
        end
        reader_footer = plugin_config.reader_footer
        reader_footer.status_bar_enabled = enabled
    end
    local mode_list = footer and footer.mode_list or {}
    local off_mode = mode_list.off or 0
    if enabled then
        local last_mode = reader_footer and reader_footer.last_status_bar_mode
        if type(last_mode) ~= "number" or last_mode == off_mode then
            last_mode = G_reader_settings:readSetting("reader_footer_mode")
        end
        if type(last_mode) ~= "number" or last_mode == off_mode then
            last_mode = fallback_footer_mode(footer)
        end
        if footer then footer:applyFooterMode(last_mode) end
        G_reader_settings:saveSetting("reader_footer_mode", last_mode)
    else
        local mode = footer and footer.mode or G_reader_settings:readSetting("reader_footer_mode")
        if reader_footer and type(mode) == "number" and mode ~= off_mode then
            reader_footer.last_status_bar_mode = mode
        end
        if footer then footer:applyFooterMode(off_mode) end
        G_reader_settings:saveSetting("reader_footer_mode", off_mode)
    end
    if reader_footer then save_config(plugin) end

    if footer then
        footer:refreshFooter(true, true)
        if type(footer.rescheduleFooterAutoRefreshIfNeeded) == "function" then
            footer:rescheduleFooterAutoRefreshIfNeeded()
        end
    end
    return true
end

zen_action_active = {
    zen_ui_toggle_zen_mode = function(plugin)
        return Features.enabled(plugin, "zen_mode")
    end,
    zen_ui_toggle_lockdown_mode = function(plugin)
        return Features.enabled(plugin, "lockdown_mode")
    end,
    zen_ui_toggle_incognito_mode = function(plugin)
        return Features.enabled(plugin, "incognito_mode")
    end,
    zen_ui_toggle_pin_lock = function(plugin)
        return OptionalProvider.get("pin_lock").isEnabled(plugin.config.pin)
    end,
    zen_ui_toggle_next_lock = function(plugin)
        return OptionalProvider.get("pin_lock").asksNext(plugin.config.pin)
    end,
    zen_ui_toggle_reader_top_status_bar = function(plugin)
        return is_top_status_bar_enabled(plugin)
    end,
    zen_ui_toggle_reader_themes = function(plugin)
        return Features.enabled(plugin, "reader_themes")
    end,
    zen_ui_toggle_reader_bottom_status_bar = function(plugin)
        return is_bottom_status_bar_enabled(plugin)
    end,
    zen_ui_toggle_reader_status_bars = function(plugin)
        return is_top_status_bar_enabled(plugin) or is_bottom_status_bar_enabled(plugin)
    end,
}

-- KOReader's pull-then-push progress sync as one bindable action.
local function sync_reading_progress()
    local NetworkMgr = require("ui/network/manager")
    local UIManager = require("ui/uimanager")
    local Event = require("ui/event")
    NetworkMgr:runWhenOnline(function()
        UIManager:broadcastEvent(Event:new("KOSyncPullProgress"))
        -- Push after a short delay to let the pull complete first.
        UIManager:scheduleIn(1, function()
            UIManager:broadcastEvent(Event:new("KOSyncPushProgress"))
        end)
    end)
    return true
end

local function show_zen_toc(plugin)
    local reader = get_reader()
    if not (reader and reader.document and reader.toc) then return false end
    if type(reader.toc.toc) ~= "table" or #reader.toc.toc == 0 then
        require("ui/uimanager"):show(require("ui/widget/infomessage"):new{
            text = _("No table of contents available."),
        })
        return true
    end

    local ZenTocWidget = OptionalProvider.get("toc_widget")
    ZenTocWidget.set_plugin(plugin)

    require("ui/uimanager"):show(ZenTocWidget:new{
        ui = reader,
        font_size = OptionalProvider.get("toc_tree").fontSize(plugin, reader),
        show_page_counts = OptionalProvider.get("toc_tree").showsCounts(plugin),
        on_goto = function(page)
            if reader.link then
                reader.link:addCurrentLocationToStack()
            end
            reader:handleEvent(require("ui/event"):new("GotoPage", page))
        end,
    })
    return true
end

local function show_reader_tab(kind)
    local reader = get_reader()
    if not (reader and reader.document and reader.thumbnail) then return false end
    return reader.thumbnail:onShowPageBrowser(kind)
end

local _folder_picker_patched = false

-- Dispatcher's menu builds only fixed radio lists for category="string", so wrap _addItem to add a
-- PathChooser entry for zen_ui_show_folder; the path is stored per gesture/profile.
local function patch_folder_picker_menu(Dispatcher)
    if _folder_picker_patched then return end
    _folder_picker_patched = true
    local util = require("util")
    local UIManager = require("ui/uimanager")
    local ACTION = "zen_ui_show_folder"

    local orig_addItem = Dispatcher._addItem
    Dispatcher._addItem = function(self, caller, menu, location, settings, section)
        orig_addItem(self, caller, menu, location, settings, section)
        if section ~= "general" then return end

        local function stored_folder()
            return location[settings] ~= nil and location[settings][ACTION] or nil
        end

        table.insert(menu, {
            text_func = function()
                local folder = stored_folder()
                if type(folder) == "string" and folder ~= "" then
                    local name = select(2, util.splitFilePathName(folder))
                    return _("ZenOS") .. ": " .. _("Open folder") .. ": " .. name
                end
                return _("ZenOS") .. ": " .. _("Open folder")
            end,
            checked_func = function()
                return stored_folder() ~= nil
            end,
            keep_menu_open = true,
            callback = function(touchmenu_instance)
                local PathChooser = require("ui/widget/pathchooser")
                local folder = stored_folder()
                local start_path = (type(folder) == "string" and folder ~= "") and folder
                    or G_reader_settings:readSetting("lastdir") or "/"
                UIManager:show(PathChooser:new{
                    select_file = false,
                    show_files = false,
                    path = start_path,
                    onConfirm = function(dir_path)
                        if location[settings] == nil then location[settings] = {} end
                        location[settings][ACTION] = dir_path
                        Dispatcher._addToOrder(location, settings, ACTION)
                        caller.updated = true
                        if touchmenu_instance then touchmenu_instance:updateItems() end
                    end,
                })
            end,
            hold_callback = function(touchmenu_instance)
                if location[settings] ~= nil and location[settings][ACTION] ~= nil then
                    location[settings][ACTION] = nil
                    Dispatcher._removeFromOrder(location, settings, ACTION)
                    caller.updated = true
                    if touchmenu_instance then touchmenu_instance:updateItems() end
                end
            end,
        })
    end
end

-- The PIN lock's actions: id -> event, title.
local PIN_ACTIONS = {
    { "zen_ui_lock_screen", "ZenUILockScreen", _("ZenOS: Lock screen") },
    { "zen_ui_unlock_screen", "ZenUIUnlockScreen", _("ZenOS: Unlock screen") },
    { "zen_ui_enable_pin_lock", "ZenUIEnablePinLock", _("ZenOS: Enable screen lock PIN") },
    { "zen_ui_disable_pin_lock", "ZenUIDisablePinLock", _("ZenOS: Disable screen lock PIN") },
    { "zen_ui_toggle_pin_lock", "ZenUITogglePinLock", _("ZenOS: Toggle screen lock PIN") },
    { "zen_ui_toggle_next_lock", "ZenUIToggleNextLock", _("ZenOS: Toggle PIN on next lock") },
}

function M.onDispatcherRegisterActions()
    local Dispatcher = require("dispatcher")
    for _i, action in ipairs(PIN_ACTIONS) do
        Dispatcher:registerAction(action[1], { category = "none", event = action[2], title = action[3],
            general = true, active_func = zen_action_active[action[1]] })
    end
    Dispatcher:registerAction("zen_ui_toggle_zen_mode", {
        category = "none",
        event = "ToggleZenMode",
        title = _("ZenOS: Toggle Zen Mode"),
        general = true,
        active_func = zen_action_active.zen_ui_toggle_zen_mode,
    })
    Dispatcher:registerAction("zen_ui_toggle_lockdown_mode", {
        category = "none",
        event = "ToggleLockdownMode",
        title = _("ZenOS: Toggle Lockdown Mode"),
        general = true,
        active_func = zen_action_active.zen_ui_toggle_lockdown_mode,
    })
    Dispatcher:registerAction("zen_ui_toggle_incognito_mode", {
        category = "none",
        event = "ToggleIncognitoMode",
        title = _("ZenOS: Toggle Incognito Mode"),
        general = true,
        active_func = zen_action_active.zen_ui_toggle_incognito_mode,
    })
    Dispatcher:registerAction("zen_ui_toggle_reader_top_status_bar", {
        category = "none",
        event = "ToggleReaderTopStatusBar",
        title = _("ZenOS: Toggle top reader status bar"),
        reader = true,
        active_func = zen_action_active.zen_ui_toggle_reader_top_status_bar,
    })
    Dispatcher:registerAction("zen_ui_toggle_reader_themes", {
        category = "none",
        event = "ToggleReaderThemes",
        title = _("ZenOS: Toggle reader themes"),
        reader = true,
        active_func = zen_action_active.zen_ui_toggle_reader_themes,
    })
    Dispatcher:registerAction("zen_ui_toggle_reader_bottom_status_bar", {
        category = "none",
        event = "ToggleReaderBottomStatusBar",
        title = _("ZenOS: Toggle bottom reader status bar"),
        reader = true,
        active_func = zen_action_active.zen_ui_toggle_reader_bottom_status_bar,
    })
    Dispatcher:registerAction("zen_ui_toggle_reader_status_bars", {
        category = "none",
        event = "ToggleReaderStatusBars",
        title = _("ZenOS: Toggle reader status bars"),
        reader = true,
        active_func = zen_action_active.zen_ui_toggle_reader_status_bars,
    })
    Dispatcher:registerAction("zen_ui_show_toc", {
        category = "none",
        event = "ShowZenUIToc",
        title = _("ZenOS") .. ": " .. _("Table of contents"),
        reader = true,
    })
    Dispatcher:registerAction("zen_ui_show_page_browser", {
        category = "none",
        event = "ShowZenUIPageBrowser",
        title = _("ZenOS") .. ": " .. _("Page browser"),
        reader = true,
    })
    Dispatcher:registerAction("zen_ui_show_reader_controls", {
        category = "none",
        event = "ShowReaderControls", -- handled by the patched ReaderMenu
        title = _("ZenOS") .. ": " .. _("Reader controls"),
        reader = true,
    })
    Dispatcher:registerAction("zen_ui_show_annotation_viewer", {
        category = "none",
        event = "ShowZenUIAnnotationViewer",
        title = _("ZenOS") .. ": " .. _("Annotation viewer"),
        general = true,
    })
    Dispatcher:registerAction("zen_ui_show_annotations", {
        category = "none",
        event = "ShowZenUIAnnotations",
        title = _("ZenOS") .. ": " .. _("Annotations"),
        reader = true,
    })
    Dispatcher:registerAction("zen_ui_show_bookmarks", {
        category = "none",
        event = "ShowZenUIBookmarks",
        title = _("ZenOS") .. ": " .. _("Bookmarks"),
        reader = true,
    })
    Dispatcher:registerAction("zen_ui_show_highlights", {
        category = "none",
        event = "ShowZenUIHighlights",
        title = _("ZenOS") .. ": " .. _("Highlights"),
        reader = true,
    })
    Dispatcher:registerAction("zen_ui_show_pinned_pages", {
        category = "none",
        event = "ShowZenUIPinnedPages",
        title = _("ZenOS") .. ": " .. _("Pinned pages"),
        reader = true,
    })
    Dispatcher:registerAction("zen_ui_show_book_switcher", {
        category = "none",
        event = "ShowZenUIBookSwitcher",
        title = _("ZenOS") .. ": " .. _("Book switcher"),
        reader = true,
    })
    Dispatcher:registerAction("zen_ui_show_home", {
        category = "none",
        event = "ShowZenUIHome",
        title = _("ZenOS") .. ": " .. _("Home"),
        general = true,
    })
    Dispatcher:registerAction("zen_ui_show_library", {
        category = "none",
        event = "ShowZenUILibrary",
        title = _("ZenOS") .. ": " .. _("Library"),
        general = true,
    })
    Dispatcher:registerAction("zen_ui_show_authors", {
        category = "none",
        event = "ShowZenUIAuthors",
        title = _("ZenOS") .. ": " .. _("Authors"),
        general = true,
    })
    Dispatcher:registerAction("zen_ui_show_series", {
        category = "none",
        event = "ShowZenUISeries",
        title = _("ZenOS") .. ": " .. _("Series"),
        general = true,
    })
    Dispatcher:registerAction("zen_ui_show_tags", {
        category = "none",
        event = "ShowZenUITags",
        title = _("ZenOS") .. ": " .. _("Tags"),
        general = true,
    })
    Dispatcher:registerAction("zen_ui_show_stats", {
        category = "none",
        event = "ShowZenUIStats",
        title = _("ZenOS") .. ": " .. _("Stats"),
        general = true,
    })
    Dispatcher:registerAction("zen_ui_show_battery_stats", {
        category = "none",
        event = "ShowZenUIBatteryStats",
        title = "ZenOS: " .. _("Battery Stats"),
        general = true,
    })
    -- Path stored per gesture (category="string" passes it to the event). No section flag: the menu skips it
    -- and the _addItem wrap draws a PathChooser instead; the action still fires in the reader and the library.
    Dispatcher:registerAction("zen_ui_show_folder", {
        category = "string",
        event = "ShowZenUIFolder",
        title = _("ZenOS") .. ": " .. _("Open folder"),
        args = {},
        toggle = {},
        zen_folder_picker = true,
    })
    Dispatcher:registerAction("zen_ui_kosync_sync", {
        category = "none",
        event = "ZenUIKOSyncSync",
        title = _("ZenOS: Sync progress (pull + push)"),
        general = true,
    })
    patch_folder_picker_menu(Dispatcher)
end

---@param plugin ZenPlugin
---@return boolean
function M.onToggleZenMode(plugin)
    local features = plugin and plugin.config and plugin.config.features
    if type(features) ~= "table" then return false end
    if features.lockdown_mode == true and features.zen_mode == true then
        return true
    end
    features.zen_mode = not features.zen_mode
    save_config(plugin)
    OptionalProvider.get("settings_apply").apply_feature_toggle(
        plugin, "zen_mode", features.zen_mode)
    require("ui/uimanager"):show(require("ui/widget/infomessage"):new{
        text = features.zen_mode and _("Zen Mode: Enabled") or _("Zen Mode: Disabled"),
        timeout = 2,
    })
    return true
end

---@param actions? table
---@param plugin? ZenPlugin
---@return boolean
function M.isActionActive(actions, plugin)
    if type(actions) ~= "table" then return false end
    local action_name
    for key, value in pairs(actions) do
        if key ~= "settings" then
            local name = type(key) == "number" and value or key
            if type(name) == "string" then
                if action_name then return false end
                action_name = name
            end
        end
    end
    local active_func = action_name and zen_action_active[action_name]
    if type(active_func) ~= "function" then return false end
    local ok, active = pcall(active_func, plugin)
    return ok and active == true
end

---@param plugin ZenPlugin
---@return boolean
function M.onToggleLockdownMode(plugin)
    local features = plugin and plugin.config and plugin.config.features
    if type(features) ~= "table" then return false end
    local enabling = not features.lockdown_mode
    local function toggle()
        features.lockdown_mode = enabling
        if enabling then features.zen_mode = true end
        OptionalProvider.get("lockdown_mode").apply_magnify_layout(plugin, enabling)
        save_config(plugin)
        OptionalProvider.get("settings_apply").prompt_restart()
    end
    local pin = plugin.config.pin
    if pin and pin.lockdown and not enabling then
        OptionalProvider.get("pin").verify(pin, toggle)
    else
        toggle()
    end
    return true
end

---@param plugin ZenPlugin
---@param enabled boolean
---@param opts? {timed_out?: boolean}
---@return boolean
function M.setIncognitoMode(plugin, enabled, opts)
    local features = plugin and plugin.config and plugin.config.features
    if type(features) ~= "table" then return false end
    enabled = enabled == true
    if features.incognito_mode == enabled then return true end
    local guard = OptionalProvider.get("incognito_mode")
    if enabled then guard.beforeEnable(plugin) end
    features.incognito_mode = enabled
    if enabled then
        guard.afterEnable(plugin)
    else
        guard.afterDisable(plugin)
    end
    save_config(plugin)
    refresh_incognito_indicators()
    opts = type(opts) == "table" and opts or {}
    require("ui/uimanager"):show(require("ui/widget/infomessage"):new{
        text = opts.timed_out and _("Incognito mode timed out")
            or enabled and _("Incognito mode enabled") or _("Incognito mode disabled"),
        timeout = 3,
    })
    return true
end

---@param plugin ZenPlugin
---@return boolean
function M.onToggleIncognitoMode(plugin)
    local features = plugin and plugin.config and plugin.config.features
    if type(features) ~= "table" then return false end
    return M.setIncognitoMode(plugin, features.incognito_mode ~= true)
end

---@param plugin ZenPlugin
---@return boolean
function M.onToggleReaderTopStatusBar(plugin)
    return set_top_status_bar(plugin, not is_top_status_bar_enabled(plugin))
end

---@param plugin ZenPlugin
---@return boolean
function M.onToggleReaderThemes(plugin)
    local features = plugin and plugin.config and plugin.config.features
    if type(features) ~= "table" then return false end
    features.reader_themes = features.reader_themes ~= true
    save_config(plugin)
    OptionalProvider.get("settings_apply").apply_feature_toggle(plugin, "reader_themes", features.reader_themes)
    return true
end

M.isBottomStatusBarEnabled = is_bottom_status_bar_enabled
M.setBottomStatusBar = set_bottom_status_bar

---@param plugin ZenPlugin
---@return boolean
function M.onToggleReaderBottomStatusBar(plugin)
    return set_bottom_status_bar(plugin, not is_bottom_status_bar_enabled(plugin))
end

---@param plugin ZenPlugin
---@return boolean
function M.onToggleReaderStatusBars(plugin)
    local enable = not (is_top_status_bar_enabled(plugin)
        or is_bottom_status_bar_enabled(plugin))
    local top_ok = set_top_status_bar(plugin, enable)
    local bottom_ok = set_bottom_status_bar(plugin, enable)
    return top_ok or bottom_ok
end

---@param plugin ZenPlugin
---@return boolean
function M.onShowZenUIHome(plugin)
    return show_zen_tab(plugin, "home", { open_home = true })
end

---@param plugin ZenPlugin
---@return boolean
function M.onShowZenUILibrary(plugin)
    return show_library(plugin)
end

---@param plugin ZenPlugin
---@return boolean
function M.onShowZenUIAuthors(plugin)
    return show_zen_tab(plugin, "authors")
end

---@param plugin ZenPlugin
---@return boolean
function M.onShowZenUISeries(plugin)
    return show_zen_tab(plugin, "series")
end

---@param plugin ZenPlugin
---@return boolean
function M.onShowZenUITags(plugin)
    return show_zen_tab(plugin, "tags")
end

---@param plugin? ZenPlugin
---@param tag? string
---@return boolean
function M.onShowZenUITag(plugin, tag)
    return show_zen_tag(plugin, tag)
end

---@param plugin ZenPlugin
---@return boolean
function M.onShowZenUIStats(plugin)
    return show_zen_tab(plugin, "stats")
end

---@param plugin ZenPlugin
---@return table
function M.onShowZenUIBatteryStats(plugin)
    return OptionalProvider.get("battery_stats_menu").open(plugin)
end

---@param plugin? ZenPlugin
---@param folder? string
---@return boolean
function M.onShowZenUIFolder(plugin, folder)
    -- category="string": Dispatcher passes the per-action stored folder path as arg.
    return show_zen_folder(plugin, folder)
end

---@return boolean
function M.onZenUIKOSyncSync()
    return sync_reading_progress()
end

---@param plugin ZenPlugin
---@return boolean
function M.onShowZenUIToc(plugin)
    return show_zen_toc(plugin)
end

---@param plugin ZenPlugin
---@return boolean
function M.onShowZenUIAnnotationViewer(plugin)
    OptionalProvider.get("annotation_viewer").show(plugin, get_reader())
    return true
end

---@return boolean
function M.onShowZenUIPageBrowser()
    return show_reader_tab(nil)
end

---@return boolean
function M.onShowZenUIAnnotations()
    return show_reader_tab("annotations")
end

---@return boolean
function M.onShowZenUIBookmarks()
    return show_reader_tab("bookmarks")
end

---@return boolean
function M.onShowZenUIHighlights()
    return show_reader_tab("highlights")
end

---@return boolean
function M.onShowZenUIBookSwitcher()
    return show_reader_tab("book_switcher")
end

---@return boolean
function M.onShowZenUIPinnedPages()
    local reader = get_reader()
    if not (reader and reader.document) then return false end
    return OptionalProvider.get("references_api").openPinned(reader) == true
end

---@param plugin ZenPlugin
---@return boolean
function M.onZenUILockScreen(plugin)
    OptionalProvider.get("pin_lock").lockNow(plugin)
    return true
end

---@return boolean
function M.onZenUIUnlockScreen()
    OptionalProvider.get("pin_lock").unlock()
    return true
end

---@param plugin ZenPlugin
---@return boolean
function M.onZenUIEnablePinLock(plugin)
    OptionalProvider.get("pin_lock").toggle(plugin, true)
    return true
end

---@param plugin ZenPlugin
---@return boolean
function M.onZenUIDisablePinLock(plugin)
    OptionalProvider.get("pin_lock").toggle(plugin, false)
    return true
end

---@param plugin ZenPlugin
---@return boolean
function M.onZenUITogglePinLock(plugin)
    OptionalProvider.get("pin_lock").toggle(plugin)
    return true
end

---@param plugin ZenPlugin
---@return boolean
function M.onZenUIToggleNextLock(plugin)
    OptionalProvider.get("pin_lock").toggleNext(plugin)
    return true
end

---@param target ZenPlugin
function M.install(target)
    target.onZenUILockScreen = M.onZenUILockScreen
    target.onZenUIUnlockScreen = M.onZenUIUnlockScreen
    target.onZenUIEnablePinLock = M.onZenUIEnablePinLock
    target.onZenUIDisablePinLock = M.onZenUIDisablePinLock
    target.onZenUITogglePinLock = M.onZenUITogglePinLock
    target.onZenUIToggleNextLock = M.onZenUIToggleNextLock
    target.onDispatcherRegisterActions = M.onDispatcherRegisterActions
    target.onToggleZenMode = M.onToggleZenMode
    target.onToggleLockdownMode = M.onToggleLockdownMode
    target.onToggleIncognitoMode = M.onToggleIncognitoMode
    target.onToggleReaderTopStatusBar = M.onToggleReaderTopStatusBar
    target.onToggleReaderThemes = M.onToggleReaderThemes
    target.onToggleReaderBottomStatusBar = M.onToggleReaderBottomStatusBar
    target.onToggleReaderStatusBars = M.onToggleReaderStatusBars
    target.onShowZenUIHome = M.onShowZenUIHome
    target.onShowZenUILibrary = M.onShowZenUILibrary
    target.onShowZenUIAuthors = M.onShowZenUIAuthors
    target.onShowZenUISeries = M.onShowZenUISeries
    target.onShowZenUITags = M.onShowZenUITags
    target.onShowZenUITag = M.onShowZenUITag
    target.onShowZenUIStats = M.onShowZenUIStats
    target.onShowZenUIBatteryStats = M.onShowZenUIBatteryStats
    target.onShowZenUIFolder = M.onShowZenUIFolder
    target.onZenUIKOSyncSync = M.onZenUIKOSyncSync
    target.onShowZenUIToc = M.onShowZenUIToc
    target.onShowZenUIAnnotationViewer = M.onShowZenUIAnnotationViewer
    target.onShowZenUIPageBrowser = M.onShowZenUIPageBrowser
    target.onShowZenUIAnnotations = M.onShowZenUIAnnotations
    target.onShowZenUIBookmarks = M.onShowZenUIBookmarks
    target.onShowZenUIHighlights = M.onShowZenUIHighlights
    target.onShowZenUIBookSwitcher = M.onShowZenUIBookSwitcher
    target.onShowZenUIPinnedPages = M.onShowZenUIPinnedPages
end

return M
