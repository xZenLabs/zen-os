-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

local Features = require("common/core/features")
local State = require("common/core/state")
local KINDLE_PROVIDER = "modules/library/integrations/kindle_library"

---@param zen_plugin ZenPlugin
local function apply_navbar(zen_plugin)
    -- Bottom nav bar for the KOReader File Manager.

    local Blitbuffer = require("ffi/blitbuffer")
    local Device = require("device")
    local FileManager = require("apps/filemanager/filemanager")
    local FileChooser = require("ui/widget/filechooser")
    local Geom = require("ui/geometry")
    local ffiUtil = require("ffi/util")
    local UIManager = require("ui/uimanager")
    local getFullRefreshMode = require("common/ui/refresh")
    local VerticalGroup = require("ui/widget/verticalgroup")
    local library_font = require("common/ui/fonts/library_font")
    local utils = require("common/core/utils")
    local icon_utils = require("common/ui/icons/icon_utils")
    local paths = require("common/core/paths")
    local MemoryPolicy = require("common/data/memory_policy")
    local SharedState = require("common/core/shared_state")
    local OptionalProvider = require("common/core/optional_provider")
    local StandalonePage = require("modules/library/pages/standalone_page")
    local PluginScan = require("modules/interface/app_launcher/plugin_scan")
    local Screen = Device.screen
    local _ = require("gettext")
    local zen_logger = require("common/core/zen_logger")
    local logger = zen_logger.new("navbar")
    local now = zen_logger.now or os.clock

    -- Shared with the parts: each builder reads what it needs and adds what it defines.
    local ctx = {}
    local function getRakuyomi()
        return State.rakuyomi or {}
    end

    if not zen_plugin or type(zen_plugin.config) ~= "table" then
        return
    end

    local function get_shared(key)
        return SharedState.get(zen_plugin, key)
    end

    local _icons_dir = icon_utils.pluginDir()

    local function is_navbar_enabled()
        return Features.enabled(zen_plugin, "navbar")
    end

    local function is_restore_enabled()
        return Features.enabled(zen_plugin, "restore_library_view")
    end

    local function rakuyomi_return_to_chapter_list_on_exit_enabled()
        local rakuyomi = zen_plugin.config and zen_plugin.config.rakuyomi
        if type(rakuyomi) ~= "table" or rakuyomi.open_on_manga_exit ~= true then return false end
        if rakuyomi.return_to_chapter_list_on_exit ~= nil then
            return rakuyomi.return_to_chapter_list_on_exit ~= false
        end
        if rakuyomi.return_to_chapter_list_on_reader_exit ~= nil then
            return rakuyomi.return_to_chapter_list_on_reader_exit ~= false
        end
        return true
    end

    ctx.navbar_icon_size = Screen:scaleBySize(34)
    ctx.navbar_v_padding = Screen:scaleBySize(4)
    -- Dead zone at left/right edges to avoid stealing corner gesture taps
    local corner_dead_zone = math.floor(Screen:getWidth() / 20)
    local underline_thickness = Screen:scaleBySize(2)
    ctx.KINDLE_PROVIDER, ctx._icons_dir, ctx.corner_dead_zone = KINDLE_PROVIDER, _icons_dir, corner_dead_zone
    ctx.getRakuyomi, ctx.get_shared, ctx.is_navbar_enabled = getRakuyomi, get_shared, is_navbar_enabled
    ctx.is_restore_enabled, ctx.logger, ctx.now = is_restore_enabled, logger, now
    ctx.rakuyomi_return_to_chapter_list_on_exit_enabled = rakuyomi_return_to_chapter_list_on_exit_enabled
    ctx.underline_thickness, ctx.zen_plugin = underline_thickness, zen_plugin
    require("modules/interface/navbar/config")(ctx)
    local loadConfig = ctx.loadConfig

    ctx.config = loadConfig()

    local function getBooksLabel()
        return ctx.config.books_label ~= "" and ctx.config.books_label or _("Library")
    end

    local function getHomeLabel()
        return ctx.config.home_label ~= "" and ctx.config.home_label or _("Home")
    end

    local function getFolderLabel()
        return ctx.config.folder_label ~= "" and ctx.config.folder_label or _("Folder")
    end

    local function getFolderIcon()
        return type(ctx.config.folder_icon) == "string" and ctx.config.folder_icon ~= ""
            and ctx.config.folder_icon or "tab_folder"
    end

    ctx.getBooksLabel, ctx.getFolderIcon, ctx.getFolderLabel = getBooksLabel, getFolderIcon, getFolderLabel
    ctx.getHomeLabel = getHomeLabel
    require("modules/interface/navbar/tabs")(ctx)
    local tabs_by_id, getCustomTagTab = ctx.tabs_by_id, ctx.getCustomTagTab
    local getCustomStatusTab, getCustomFolderTab = ctx.getCustomStatusTab, ctx.getCustomFolderTab
    local skipTabState, getGroupViewTab = ctx.skipTabState, ctx.getGroupViewTab
    ctx.navbar_focused_idx = nil  -- keyboard-focused tab index (nil = file list has focus)
    ctx.last_menu_item = nil  -- tracks last long-held item for the menu tab

    local function syncActiveTabLabel(id)
        id = id or ctx.active_tab
        State.active_tab_id = id
        State.active_tab_label = tabs_by_id[id] and tabs_by_id[id].label or id
    end

    local function normalizeFolderPath(path)
        if type(path) ~= "string" or path == "" then return nil end
        if type(paths.normPath) == "function" then path = paths.normPath(path) end
        path = ffiUtil.realpath(path) or path
        if type(paths.normPath) == "function" then path = paths.normPath(path) end
        if path ~= "/" then path = path:gsub("/+$", "") end
        return path ~= "" and path or "/"
    end

    local function isInFolderPath(path, folder_path)
        path = normalizeFolderPath(path)
        folder_path = normalizeFolderPath(folder_path)
        if not path or not folder_path then return false end
        return path == folder_path
            or folder_path == "/"
            or path:sub(1, #folder_path + 1) == folder_path .. "/"
    end

    local function tabStaysInFileManager(id)
        local custom_folder = getCustomFolderTab(id)
        return id == "books"
            or (id == "archive" and paths.getArchiveDir() ~= nil)
            or (id == "folder" and normalizeFolderPath(ctx.config.folder_path) ~= nil)
            or (id == "manga" and ctx.config.manga_action == "folder" and ctx.config.manga_folder ~= "")
            or (id == "news" and ctx.config.news_action == "folder" and ctx.config.news_folder ~= "")
            or custom_folder ~= nil
    end

    local function setActiveTab(id)
        local fm = FileManager.instance
        local fc = fm and fm.file_chooser
        local defer_hidden_folder = fm and id ~= "books"
            and tabStaysInFileManager(id)
            and fm.invisible == true
            and fc and fc._zen_needs_full_listing == true
        if fm and id == "books" and ctx.active_tab == "home" then
            local stack = UIManager._window_stack
            local top = stack and stack[#stack]
            local top_widget = top and top.widget
            local returning_from_home = fm._zen_hidden_home_startup == true
                or (fc and fc._zen_home_retained_library ~= nil)
                or (top_widget and (top_widget.name == "home"
                    or top_widget._zen_navbar_tab_id == "home"))
            if returning_from_home then
                fm._zen_home_to_library_started_at = now()
            end
        end
        if fm and id == "home" and ctx.active_tab == "books" then
            -- Startup's internal books-to-Home sync is not a visible transition.
            if fm.invisible ~= true and fm._zen_hidden_home_startup ~= true then
                fm._zen_library_to_home_started_at = now()
            else
                fm._zen_library_to_home_started_at = nil
            end
        end
        if fm and id ~= "home" and not defer_hidden_folder
                and ctx.cancelHiddenLibraryWarm then
            ctx.cancelHiddenLibraryWarm(fm, id == "books")
        end
        ctx.active_tab = id
        syncActiveTabLabel()
        ctx.navbar_focused_idx = nil
        local stays_in_browser = tabStaysInFileManager(id)
        if fm and stays_in_browser and not defer_hidden_folder then
            ctx.injectNavbar(fm)
            UIManager:setDirty(fm, "ui")
        end
    end

    local _group_prewarm_pending = false
    local function scheduleGroupPrewarm()
        if _group_prewarm_pending or type(UIManager.scheduleIn) ~= "function" then return end
        if not MemoryPolicy.canPrewarmGroups() then return end
        local getters = {}
        if ctx.config.show_tabs.authors == true then getters[#getters + 1] = "getGroupedByAuthor" end
        if ctx.config.show_tabs.series == true then getters[#getters + 1] = "getGroupedBySeries" end
        if ctx.config.show_tabs.languages == true then
            getters[#getters + 1] = "getGroupedByLanguage"
        end
        local has_tag_tab = ctx.config.show_tabs.tags == true
        if type(ctx.config.custom_tabs) == "table" then
            for _i, tab in ipairs(ctx.config.custom_tabs) do
                if type(tab) == "table" and tab.type == "tag" and type(tab.id) == "string"
                        and ctx.config.show_tabs[tab.id] == true then
                    has_tag_tab = true
                    break
                end
            end
        end
        if has_tag_tab then getters[#getters + 1] = "getGroupedByTags" end
        if #getters == 0 then return end

        _group_prewarm_pending = true
        local index = 1
        local extraction_retries = 0
        local function step()
            if not MemoryPolicy.canPrewarmGroups() then
                _group_prewarm_pending = false
                return
            end
            local ok_bim, BookInfoManager = pcall(require, "bookinfomanager")
            if ok_bim and type(BookInfoManager.isExtractingInBackground) == "function"
                    and BookInfoManager:isExtractingInBackground() then
                extraction_retries = extraction_retries + 1
                if extraction_retries <= 10 then
                    UIManager:scheduleIn(0.4, step)
                    return
                end
                _group_prewarm_pending = false
                return
            end
            local getter = require("common/data/db_bookinfo")[getters[index]]
            if type(getter) == "function" then pcall(getter) end
            index = index + 1
            if index <= #getters then
                UIManager:scheduleIn(0.05, step)
            else
                _group_prewarm_pending = false
            end
        end
        UIManager:scheduleIn(0.75, step)
    end

    local function withCoversSuppressed(fn)
        local old = State.suppress_filemanager_covers
        State.suppress_filemanager_covers = true
        local ok, result = pcall(fn)
        if old == nil then
            State.suppress_filemanager_covers = nil
        else
            State.suppress_filemanager_covers = old
        end
        if not ok then error(result) end
        return result
    end

    local function withHiddenHomeBootstrap(path, fn)
        local old_hidden = State.hidden_home_bootstrap
        local old_listing = State.defer_filemanager_listing
        State.hidden_home_bootstrap = true
        State.defer_filemanager_listing = { path = path }
        local ok, result = pcall(withCoversSuppressed, fn)
        State.hidden_home_bootstrap = old_hidden
        State.defer_filemanager_listing = old_listing
        if not ok then error(result) end
        return result
    end


    ctx.normalizeFolderPath, ctx.scheduleGroupPrewarm = normalizeFolderPath, scheduleGroupPrewarm
    ctx.setActiveTab, ctx.syncActiveTabLabel = setActiveTab, syncActiveTabLabel
    ctx.withCoversSuppressed, ctx.withHiddenHomeBootstrap = withCoversSuppressed, withHiddenHomeBootstrap
    require("modules/interface/navbar/hidden_library")(ctx)

    require("modules/interface/navbar/tab_actions")(ctx)
    local openFileManagerFolder, openTag, tab_callbacks = ctx.openFileManagerFolder, ctx.openTag, ctx.tab_callbacks

    local default_tab_whitelist = {
        books = true,
        archive = true,
        folder = true,
        kindle = true,
        manga = true,
        news = true,
        history = true,
        favorites = true,
        collections = true,
        authors = true,
        series = true,
        languages = true,
        tags = true,
        to_be_read = true,
        home = true,
    }

    local active_tab_whitelist = {
        books = true,
        archive = true,
        folder = true,
        kindle = true,
        manga = true,
        news = true,
        authors = true,
        series = true,
        languages = true,
        tags = true,
        to_be_read = true,
        home = true,
        history = true,
        favorites = true,
        collections = true,
    }

    local function shouldTrackActiveTab(tab_id)
        return active_tab_whitelist[tab_id] == true
            or getCustomTagTab(tab_id) ~= nil
            or getCustomStatusTab(tab_id) ~= nil
            or getCustomFolderTab(tab_id) ~= nil
    end

    local function is_tab_enabled(tab_id)
        return ctx.config.show_tabs[tab_id] == true
            and (tab_id ~= "archive" or paths.getArchiveDir() ~= nil)
            and (tab_id ~= "kindle" or OptionalProvider.call(KINDLE_PROVIDER, "isAvailable") == true)
    end

    local function first_enabled_default_tab()
        local fallback
        for _i, id in ipairs(ctx.config.tab_order) do
            if tab_callbacks[id] and is_tab_enabled(id) then
                if default_tab_whitelist[id] or id:sub(1, 3) == "ct_" then
                    return id
                end
                fallback = fallback or id
            end
        end
        return fallback or "books"
    end

    local function resolve_default_tab()
        ctx.config = loadConfig()
        local tab_id = ctx.config.default_tab
        if type(tab_id) ~= "string" or tab_id == "" then
            return first_enabled_default_tab()
        end
        if tab_id:sub(1, 3) == "ct_" then
            if tab_callbacks[tab_id] then
                return tab_id
            end
            return first_enabled_default_tab()
        end
        if not default_tab_whitelist[tab_id] then
            return first_enabled_default_tab()
        end
        if tab_callbacks[tab_id] then
            return tab_id
        end
        return first_enabled_default_tab()
    end

    -- One full-screen refresh merged with the page's own in this tick. "partial" lets
    -- KOReader flash every full_refresh_count switches, as stock does.
    local function refreshAfterNavbarPageSwitch()
        UIManager:setDirty(nil, G_reader_settings:isTrue("avoid_flashing_ui") and "ui" or "partial")
    end

    local function runTabCallback(tab_id, source_tab_id)
        local cb = tab_callbacks[tab_id]
        if not cb then return end
        local stack = UIManager._window_stack
        local top = stack and stack[#stack]
        local top_widget = top and top.widget
        local source = source_tab_id or (top_widget and top_widget._zen_navbar_tab_id)
        local same_page = source == tab_id
        if tab_id ~= "home" and same_page then
            if tab_id == "books" then cb() end
            return
        end
        if shouldTrackActiveTab(tab_id) then
            cb()
            if not same_page then refreshAfterNavbarPageSwitch() end
            return
        end
        local saved_active = ctx.active_tab
        cb()
        if tab_id == "stats" then refreshAfterNavbarPageSwitch() end
        if ctx.active_tab ~= saved_active then
            ctx.active_tab = saved_active
            syncActiveTabLabel()
            local fm = FileManager.instance
            if fm then ctx.injectNavbar(fm); UIManager:setDirty(fm, "ui") end
        end
    end

    local function open_default_tab()
        local tab_id = resolve_default_tab()
        if shouldTrackActiveTab(tab_id) then
            setActiveTab(tab_id)
        end
        runTabCallback(tab_id)
        return tab_id
    end

    local function open_tab(tab_id)
        if not tab_callbacks[tab_id] then return false end
        if shouldTrackActiveTab(tab_id) then
            setActiveTab(tab_id)
        end
        runTabCallback(tab_id)
        return true
    end

    local function is_default_tab_active()
        local tab_id = resolve_default_tab()
        if ctx.active_tab ~= tab_id then return false end
        local stack = UIManager._window_stack
        local top = stack and stack[#stack]
        local widget = top and top.widget
        if widget and widget._zen_navbar_tab_id == tab_id then return true end
        local fm = FileManager.instance
        return tabStaysInFileManager(tab_id)
            and fm ~= nil
            and (widget == fm or widget == fm.show_parent)
    end

    do
        local default_tab = resolve_default_tab()
        ctx.active_tab = shouldTrackActiveTab(default_tab) and default_tab or "books"
    end
    syncActiveTabLabel()

    -- Custom tabs are synced dynamically in createNavBar() so they appear immediately
    -- after being added without needing a full patch re-apply.

    ctx.is_tab_enabled, ctx.open_default_tab, ctx.open_tab = is_tab_enabled, open_default_tab, open_tab
    ctx.refreshAfterNavbarPageSwitch, ctx.resolve_default_tab = refreshAfterNavbarPageSwitch, resolve_default_tab
    ctx.runTabCallback, ctx.shouldTrackActiveTab = runTabCallback, shouldTrackActiveTab
    require("modules/interface/navbar/tab_widget")(ctx)

    require("modules/interface/navbar/bar")(ctx)
    local navbar_layout_cache, prepareNavBar = ctx.navbar_layout_cache, ctx.prepareNavBar
    local createNavBar = ctx.createNavBar

    -- Hook Menu:init() to reduce height for FM and standalone views.

    local Menu = require("ui/widget/menu")

    -- Height only depends on these inputs; build a throwaway navbar only when they change.
    ctx.getNavbarHeight = function()
        local layout = prepareNavBar()
        local h = 0
        if layout then
            local cache = navbar_layout_cache
            local sig = table.concat({
                layout.screen_w, ctx.navbar_icon_size, ctx.navbar_v_padding, layout.shared_font_size,
                library_font.getFontName(), tostring(ctx.config.show_icons), tostring(ctx.config.show_labels),
                tostring(ctx.config.active_tab_filled), tostring(ctx.config.active_tab_outlined),
                tostring(ctx.config.show_top_border), tostring(Screen:isColorScreen()),
            }, "|")
            if sig ~= cache.height_sig then
                local nb = createNavBar(layout)
                cache.height_sig, cache.height = sig, nb:getSize().h
                nb:free()
            end
            h = cache.height
        end
        State.navbar_height = h
        return h
    end

    -- Standalone views (History, Favorites, Collections, Stats) that should get navbar
    local standalone_view_names = {
        history = true,
        collections = true,
        authors = true,
        series = true,
        languages = true,
        tags = true,
        to_be_read = true,
        home = true,
        authors_detail = true,
        series_detail = true,
        languages_detail = true,
        tags_detail = true,
        status_detail = true,
        stats = true,
    }

    local function isRakuyomiView(menu)
        local Rakuyomi = getRakuyomi()
        return OptionalProvider.call(Rakuyomi, "isLibraryView", menu) == true
    end

    local function closeStandaloneView(menu)
        if not menu then return end
        local Rakuyomi = getRakuyomi()
        local closed = OptionalProvider.call(Rakuyomi, "closeLibraryView", menu)
        if not closed then
            if menu.close_callback then
                menu.close_callback()
            elseif menu.onClose then
                menu:onClose()
            else
                UIManager:close(menu)
            end
        end
        if menu._zen_close_stack then menu._zen_close_stack() end
    end

    local function isStandaloneExitTarget(widget)
        if not widget then return false end
        local fm = FileManager.instance
        if fm and (widget == fm or widget == fm.show_parent) then return true end
        local ok_rui, RUI = pcall(require, "apps/reader/readerui")
        if ok_rui and RUI and RUI.instance
                and (widget == RUI.instance or widget == RUI.instance.show_parent) then
            return true
        end
        return standalone_view_names[widget.name] == true
            or OptionalProvider.call(KINDLE_PROVIDER, "isLibraryView", widget) == true
            or isRakuyomiView(widget)
            or widget._zen_standalone_navbar_injected == true
    end

    local function getStandaloneNextTickTabId(menu)
        if OptionalProvider.call(KINDLE_PROVIDER, "isLibraryView", menu) then return "kindle" end
        local Rakuyomi = getRakuyomi()
        return OptionalProvider.call(Rakuyomi, "getStandaloneTabId", menu)
    end

    local function shouldCloseStandaloneBeforeAction(menu, tab_id)
        local Rakuyomi = getRakuyomi()
        return OptionalProvider.call(Rakuyomi, "shouldCloseBeforeActionTab", menu, tab_id) == true
    end

    local function onStandaloneNavbarInjected(menu)
        local Rakuyomi = getRakuyomi()
        OptionalProvider.call(Rakuyomi, "onStandaloneNavbarInjected", menu, isStandaloneExitTarget)
    end

    local function refreshStandaloneAfterResize(menu)
        local Rakuyomi = getRakuyomi()
        return OptionalProvider.call(Rakuyomi, "refreshAfterResize", menu) or false
    end

    local function isStandaloneNavbarView(menu)
        if standalone_view_names[menu.name] then return true end
        if OptionalProvider.call(KINDLE_PROVIDER, "isLibraryView", menu) then return true end
        if isRakuyomiView(menu) then return true end
        -- Collections list has no name but has these flags. PathChooser also
        -- has them, so exclude its explicit selection contract.
        if not menu.name
                and menu.select_directory == nil and menu.select_file == nil
                and menu.covers_fullscreen and menu.is_borderless and menu.title_bar_fm_style then
            return true
        end
        return false
    end

    local function preventStandaloneSwipeClose(menu)
        if not menu or menu._zen_prevent_swipe_close then return end
        menu._zen_prevent_swipe_close = true

        menu.onMultiSwipe = function()
            return true
        end
    end

    -- Flag to skip navbar for nested views (e.g. collection opened from collections list)
    -- or selection-mode dialogs (e.g. "add to collection")
    local _skip_standalone_navbar = false

    -- Track the last long-held item so the menu tab can show its context dialog.
    local orig_fc_onMenuHold = FileChooser.onMenuHold
    FileChooser.onMenuHold = function(self, item)
        ctx.last_menu_item = item
        return orig_fc_onMenuHold and orig_fc_onMenuHold(self, item)
    end

    local orig_menu_init = Menu.init

    function Menu:init()
        local standalone = not _skip_standalone_navbar and isStandaloneNavbarView(self)
        if self.name == "filemanager" and not self.height then
            self.height = Screen:getHeight() - ctx.getNavbarHeight()
        elseif standalone then
            -- Override height even if already set (e.g. Rakuyomi sets height = screen_h)
            local reserve = ctx.getNavbarHeight()
            self.height = Screen:getHeight() - reserve
            -- Force borderless for plugin views that forgot to set it (e.g. Rakuyomi)
            if not self.is_borderless then
                self.is_borderless = true
            end
        end
        orig_menu_init(self)
        if standalone then
            preventStandaloneSwipeClose(self)
        end
        -- Plugin views no show function hooks get the navbar on the next tick; hide-pagination does not apply
        -- to them, so the order is safe.
        local nexttick_tab_id = getStandaloneNextTickTabId(self)
        if nexttick_tab_id and not self._zen_standalone_navbar_pending
                and not self._zen_standalone_navbar_injected then
            self._zen_standalone_navbar_pending = true
            local menu = self
            UIManager:nextTick(function()
                menu._zen_standalone_navbar_pending = nil
                ctx.injectStandaloneNavbar(menu, nexttick_tab_id)
                UIManager:setDirty(menu, "ui")
            end)
        end
    end

    -- Auto-switch the active tab on folder change.

    local function tabForFileManagerPath(path)
        if not path then return end

        local home_dir = paths.getHomeDir()
                         or require("apps/filemanager/filemanagerutil").getDefaultDir()
        if home_dir and normalizeFolderPath(path) == normalizeFolderPath(home_dir) then
            return "books"
        end
        if isInFolderPath(path, paths.getArchiveDir()) then return "archive" end

        local active_custom, active_folder = getCustomFolderTab(ctx.active_tab)
        if active_custom and isInFolderPath(path, active_folder) then
            return ctx.active_tab
        end

        if isInFolderPath(path, ctx.config.folder_path) then
            return "folder"
        end
        if ctx.config.manga_action == "folder" and ctx.config.manga_folder ~= ""
                and isInFolderPath(path, ctx.config.manga_folder) then
            return "manga"
        end
        if ctx.config.news_action == "folder" and ctx.config.news_folder ~= ""
                and isInFolderPath(path, ctx.config.news_folder) then
            return "news"
        end
        if type(ctx.config.custom_tabs) == "table" then
            for _i, tab in ipairs(ctx.config.custom_tabs) do
                local folder = type(tab) == "table"
                    and select(2, getCustomFolderTab(tab.id)) or nil
                if folder and isInFolderPath(path, folder) then return tab.id end
            end
        end

        if home_dir and paths.isInHomeDir(path) then return "books" end
    end

    local function syncFileManagerTabForPath(fm, path, repaint)
        local new_tab = tabForFileManagerPath(path)
        if not new_tab or new_tab == ctx.active_tab then return false end
        ctx.active_tab = new_tab
        syncActiveTabLabel()
        if repaint then
            ctx.injectNavbar(fm)
            UIManager:setDirty(fm, "ui")
        end
        return true
    end

    local orig_onPathChanged = FileManager.onPathChanged

    function FileManager:onPathChanged(path)
        if orig_onPathChanged then
            orig_onPathChanged(self, path)
        end

        syncFileManagerTabForPath(self, path, true)
    end

    -- Physical Home button: return to the default navbar tab.

    local orig_onHome = FileManager.onHome

    function FileManager:onHome()
        if is_navbar_enabled() then
            utils.closeWidgetsAbove(self)
            open_default_tab()
            return true
        end
        if orig_onHome then
            return orig_onHome(self)
        end
    end

    -- Inject navbar into FM after all plugins finish init.

    FileManager.onSetRotationMode = (function(original)
        return function(self, mode)
            local rotated = mode ~= nil and mode ~= Screen:getRotationMode()
            local result = original(self, mode)
            if rotated and FileManager.instance == self and is_navbar_enabled() then
                UIManager:setDirty(self, getFullRefreshMode())
            end
            return result
        end
    end)(FileManager.onSetRotationMode)

    local function resizeFileChooser(file_chooser, target_height)
        if not file_chooser or target_height <= 0 then
            return
        end
        if file_chooser.height == target_height then
            return
        end
        if not file_chooser.dimen or not file_chooser.inner_dimen then
            return  -- not yet laid out; skip to avoid crash
        end

        local chrome = file_chooser.dimen.h - file_chooser.inner_dimen.h
        file_chooser.height = target_height
        file_chooser.dimen.h = target_height
        file_chooser.inner_dimen.h = target_height - chrome
        file_chooser:updateItems()
    end

    ctx.closeStandaloneView, ctx.onStandaloneNavbarInjected = closeStandaloneView, onStandaloneNavbarInjected
    ctx.preventStandaloneSwipeClose = preventStandaloneSwipeClose
    ctx.refreshStandaloneAfterResize, ctx.resizeFileChooser = refreshStandaloneAfterResize, resizeFileChooser
    ctx.shouldCloseStandaloneBeforeAction = shouldCloseStandaloneBeforeAction
    ctx.tabForFileManagerPath = tabForFileManagerPath
    require("modules/interface/navbar/inject")(ctx)

    require("modules/interface/navbar/standalone")(ctx)

    local orig_fm_onClose = FileManager.onClose
    function FileManager:onClose(...)
        -- Poweroff/reboot keep their screensaver: an empty stack quits before the device halts.
        if not UIManager._entered_poweroff_stage then utils.closeWidgetsAbove(self) end
        return orig_fm_onClose(self, ...)
    end

    -- Save current library view state just before the reader takes over.
    -- The FM is about to be destroyed; we persist {tab, page} so that when
    -- showFileManager() recreates it we can scroll back to the right place.
    local orig_fm_onShowingReader = FileManager.onShowingReader
    function FileManager:onShowingReader()
        local started_at = os.clock()
        local gv = get_shared("group_view")
        local source_tab = State.library_source_tab or ctx.active_tab
        local force_source_restore = State.force_source_tab_restore == true
        local rakuyomi_return_file = State.rakuyomi_return_file
        if force_source_restore or rakuyomi_return_file then
            logger.dbg(
                "Rakuyomi return: onShowingReader capture:",
                "source_tab=", tostring(source_tab),
                "force=", tostring(force_source_restore),
                "file=", tostring(rakuyomi_return_file))
        end
        State.library_source_tab = nil
        State.force_source_tab_restore = nil
        State.rakuyomi_return_file = nil
        if (is_restore_enabled() or force_source_restore)
                and (force_source_restore or not skipTabState(source_tab)) then
            local page = 1
            -- Group views expose page via M.getActivePage
            if gv and gv.getActivePage then
                page = gv.getActivePage(getGroupViewTab(source_tab)) or 1
            end
            local home = get_shared("home")
            if home and source_tab == "home" and home.getActivePage then
                page = home.getActivePage() or 1
            end
            -- Standalone views: history / favorites / collections
            local fm = FileManager.instance
            if fm and source_tab == "history"
                    and fm.history and fm.history.booklist_menu then
                page = fm.history.booklist_menu.page or 1
            elseif fm and (source_tab == "favorites" or source_tab == "collections")
                    and fm.collections and fm.collections.booklist_menu then
                page = fm.collections.booklist_menu.page or 1
            end
            -- If a detail view (author/series book list) was open, save which one
            local detail_group, detail_page
            if gv and gv.getActiveDetail then
                local detail = gv.getActiveDetail()
                if detail then
                    detail_group = detail.group_name
                    detail_page  = detail.page
                end
            end
            State.library_state = {
                tab          = source_tab,
                page         = page,
                detail_group = detail_group,
                detail_page  = detail_page,
                force_restore = force_source_restore,
                rakuyomi_return_file = rakuyomi_return_file,
            }
        else
            State.library_state = nil
        end
        local home = get_shared("home")
        if gv and gv.closeAll then gv.closeAll() end
        if home and not (home.park and home.park()) and home.closeAll then home.closeAll() end
        local fm = FileManager.instance
        if fm then
            if fm.history and fm.history.booklist_menu then
                UIManager:close(fm.history.booklist_menu)
                fm.history.booklist_menu = nil
            end
            if fm.collections then
                if fm.collections.booklist_menu then
                    UIManager:close(fm.collections.booklist_menu)
                    fm.collections.booklist_menu = nil
                end
                if fm.collections.coll_list then
                    UIManager:close(fm.collections.coll_list)
                    fm.collections.coll_list = nil
                end
            end
        end
        if orig_fm_onShowingReader then orig_fm_onShowingReader(self) end
        logger.perf("Library state captured for reader", (os.clock() - started_at) * 1000,
            "tab=", tostring(source_tab))
    end

    local orig_setupLayout = FileManager.setupLayout

    local function should_defer_cold_default_home(fm)
        if FileManager.instance ~= nil or rawget(fm, "file_chooser") ~= nil then
            return false
        end
        if State.hidden_home_bootstrap == true
                or State.defer_filemanager_listing ~= nil
                or resolve_default_tab() ~= "home" then
            return false
        end
        if State.open_home_after_filemanager == true
                or State.open_target_tab ~= nil
                or State.open_target_folder ~= nil
                or State.open_target_tag ~= nil
                or State.keep_book_location == true
                or State.library_state ~= nil then
            return false
        end
        return not is_restore_enabled() or not fm.focused_file
    end

    function FileManager:setupLayout()
        local defer_default_home = should_defer_cold_default_home(self)
        if defer_default_home then
            local home_dir = paths.getHomeDir()
            if home_dir then self.root_path = home_dir end
            self.focused_file = nil
            self.invisible = true
            withHiddenHomeBootstrap(self.root_path, function()
                if orig_setupLayout then orig_setupLayout(self) end
            end)
            local fc = self.file_chooser
            self._zen_hidden_home_startup = true
            if fc then
                fc._zen_hidden_home_startup = true
                fc._zen_needs_full_listing = true
                fc._zen_needs_cover_refresh = nil
            end
            logger.measure("Cold Home setup deferred", 0,
                "path=", tostring(self.root_path),
                "listing_deferred=", true,
                "covers_suppressed=", true)
        elseif orig_setupLayout then
            orig_setupLayout(self)
        end
        self._navbar_injected = false
        if defer_default_home then
            withHiddenHomeBootstrap(self.root_path, function()
                ctx.injectNavbar(self)
            end)
        else
            ctx.injectNavbar(self)
        end
    end

    require("modules/interface/navbar/show_files")(ctx)
    local maybe_open_startup_default_tab = ctx.maybe_open_startup_default_tab

    -- Standalone views get the navbar right after UIManager:show(), so the first paint has it.

    local FileManagerHistory = require("apps/filemanager/filemanagerhistory")
    local orig_onShowHist = FileManagerHistory.onShowHist

    function FileManagerHistory:onShowHist(search_info)
        local result = orig_onShowHist(self, search_info)
        if self.booklist_menu then
            ctx.injectStandaloneNavbar(self.booklist_menu, "history")
            local state = State.library_state
            if state and state.tab == "history" and state.page and state.page > 1 then
                local menu = self.booklist_menu
                State.library_state = nil
                UIManager:nextTick(function()
                    if menu.onGotoPage then menu:onGotoPage(state.page) end
                end)
            end
        end
        return result
    end

    local FileManagerFileSearcher = require("apps/filemanager/filemanagerfilesearcher")
    local orig_onShowSearchResults = FileManagerFileSearcher.onShowSearchResults

    function FileManagerFileSearcher:onShowSearchResults(not_cached)
        local result = orig_onShowSearchResults(self, not_cached)
        if self.booklist_menu then
            ctx.injectStandaloneNavbar(self.booklist_menu, "search")
        end
        return result
    end

    local FileManagerCollection = require("apps/filemanager/filemanagercollection")
    local orig_onShowColl = FileManagerCollection.onShowColl

    function FileManagerCollection:onShowColl(collection_name)
        local from_coll_list = self.coll_list ~= nil
        local result = orig_onShowColl(self, collection_name)
        if self.booklist_menu then
            local inferred_tab = from_coll_list and "collections" or "favorites"
            self.booklist_menu._zen_collection_detail = from_coll_list or nil
            ctx.injectStandaloneNavbar(self.booklist_menu, inferred_tab)
            local state = State.library_state
            if state and state.tab == inferred_tab and state.page and state.page > 1 then
                local menu = self.booklist_menu
                State.library_state = nil
                UIManager:nextTick(function()
                    if menu.onGotoPage then menu:onGotoPage(state.page) end
                end)
            end
        end
        return result
    end

    local orig_onShowCollList = FileManagerCollection.onShowCollList

    function FileManagerCollection:onShowCollList(file_or_selected_collections, caller_callback, no_dialog)
        -- Skip navbar in selection mode (adding file to collection, filtering by collection)
        if file_or_selected_collections ~= nil then
            _skip_standalone_navbar = true
        end
        local result = orig_onShowCollList(self, file_or_selected_collections, caller_callback, no_dialog)
        _skip_standalone_navbar = false
        -- Only inject navbar in browse mode, not selection mode
        if self.coll_list and file_or_selected_collections == nil then
            ctx.injectStandaloneNavbar(self.coll_list, "collections")
            local state = State.library_state
            if state and state.tab == "collections" and state.page and state.page > 1 then
                local menu = self.coll_list
                State.library_state = nil
                UIManager:nextTick(function()
                    if menu.onGotoPage then menu:onGotoPage(state.page) end
                end)
            end
        end
        return result
    end

    -- QuickRSS feed view: it extends InputContainer, not Menu, so its init is hooked lazily.

    local _qrss_hooked = false

    ctx.hookQuickRSSInit = function()
        if _qrss_hooked then return end
        local QuickRSSUI_class = PluginScan.quickRSS()
        if not QuickRSSUI_class then return end
        _qrss_hooked = true

        local ok_ai, ArticleItemModule = pcall(require, "modules/ui/article_item")
        local QRSS_ITEM_HEIGHT = ok_ai and ArticleItemModule.ITEM_HEIGHT

        local orig_qrss_init = QuickRSSUI_class.init
        function QuickRSSUI_class:init()
            orig_qrss_init(self)
            self._zen_navbar_tab_id = "news"
            StandalonePage.enable_gesture_manager_dispatch(self)

            local navbar_h = ctx.getNavbarHeight()
            if navbar_h <= 0 then return end

            -- Reduce the outer FrameContainer height
            self[1].height = self[1].height - navbar_h

            -- Reduce the article list area and recalculate items per page
            self.list_h = self.list_h - navbar_h
            if QRSS_ITEM_HEIGHT then
                self.items_per_page = math.max(1, math.floor(self.list_h / QRSS_ITEM_HEIGHT))
            end

            -- Inject navbar below the QuickRSS view
            local saved_active = ctx.active_tab
            ctx.active_tab = "news"
            local navbar = createNavBar()
            ctx.active_tab = saved_active
            if not navbar then return end
            self._zen_navbar_height = navbar:getSize().h

            -- Override tap handler for standalone view context
            navbar.onTapNavBar = function(self_nb, _arg, ges)
                local tapped_id = self_nb:getTappedTabId(ges.pos)
                if not tapped_id then return false end
                if tapped_id == "news" then return true end
                if not shouldTrackActiveTab(tapped_id) then
                    runTabCallback(tapped_id, "news")
                    return true
                end
                self:onClose()
                if shouldTrackActiveTab(tapped_id) then
                    setActiveTab(tapped_id)
                end
                runTabCallback(tapped_id, "news")
                return true
            end

            -- Wrap with navbar below, opaque background to prevent bleed-through
            local FrameContainer = require("ui/widget/container/framecontainer")
            self[1] = FrameContainer:new{
                background = Blitbuffer.COLOR_WHITE,
                bordersize = 0,
                padding = 0,
                margin = 0,
                VerticalGroup:new{
                    align = "left",
                    self[1],
                    navbar,
                },
            }

            -- Set dimen to full screen for gesture handling and setDirty
            self.dimen = Geom:new{ w = Screen:getWidth(), h = Screen:getHeight() }

            -- Re-populate with corrected items_per_page
            if #self.articles > 0 then
                self:_populateItems()
            end
        end

        local orig_qrss_onClose = QuickRSSUI_class.onClose
        function QuickRSSUI_class:onClose()
            orig_qrss_onClose(self)
            -- Reset FM navbar to "books" when QuickRSS closes via its own close button
            setActiveTab("books")
        end
    end

    -- Hook QuickRSS init eagerly so navbar support is ready regardless
    -- of how QuickRSS is opened.
    ctx.hookQuickRSSInit()

    -- The first outer showFiles call starts before this patch is installed.
    -- Open its deferred default tab once FileManager reaches the window stack.
    local function reinject_initial_filemanager()
        local fm = FileManager.instance
        if fm then
            if fm._zen_hidden_home_startup then
                maybe_open_startup_default_tab(fm)
                return
            end
            if tabStaysInFileManager(ctx.active_tab) and fm.file_chooser then
                syncFileManagerTabForPath(fm, fm.file_chooser.path, false)
            end
            ctx.injectNavbar(fm)
            if maybe_open_startup_default_tab(fm) then return end
            UIManager:setDirty(fm, "ui")
        end
    end

    reinject_initial_filemanager()
    UIManager:nextTick(reinject_initial_filemanager)

    -- For callers outside the navbar: end of book, OPDS, Cloud storage, library navigation, dispatch.
    State.navbar_open_default_tab = open_default_tab
    State.navbar_open_tab = open_tab
    State.navbar_shows_tab = function(id)
        if not is_navbar_enabled() then return false end
        for _i, tab in ipairs(ctx.getVisibleTabs()) do
            if tab.id == id then return true end
        end
        return false
    end
    State.navbar_open_folder = function(path)
        local tab_id = tabForFileManagerPath(path) or "books"
        local opened = openFileManagerFolder(path, tab_id)
        return opened == true
    end
    State.navbar_open_tag = function(tag_name)
        return openTag(tag_name, "tags")
    end
    State.navbar_resolve_default_tab = resolve_default_tab
    State.navbar_is_default_tab_active = is_default_tab_active
    State.navbar_default_tab_icon = function()
        local tab = tabs_by_id[resolve_default_tab()]
        return tab and tab.icon
    end

    State.reinject_fm_navbar = function()
        local fm = FileManager.instance
        if fm then
            if tabStaysInFileManager(ctx.active_tab) and fm.file_chooser then
                syncFileManagerTabForPath(fm, fm.file_chooser.path, false)
            end
            ctx.injectNavbar(fm)
            UIManager:setDirty(fm, getFullRefreshMode())
        else
            UIManager:setDirty(nil, getFullRefreshMode())
        end
        UIManager:forceRePaint()
    end

    -- skip_fm: FM was just reinit (setupLayout already re-injected its navbar).
    State.reinject_navbars = function(skip_fm)
        local stack = UIManager._window_stack
        local top = stack and stack[#stack]
        local top_widget = top and top.widget
        local has_standalone_navbar = top_widget
            and type(top_widget._zen_reinject_navbar) == "function"
        local standalone_result
        if top_widget and type(top_widget._zen_reinject_navbar) == "function" then
            standalone_result = top_widget:_zen_reinject_navbar()
            if standalone_result ~= "reopened" then
                UIManager:forceRePaint()
            end
        end
        if has_standalone_navbar then
            if standalone_result == "reopened" then
                -- A same-tab parent exposed by the reopen is still stale.
                local prev = top_widget
                repeat
                    top = stack[#stack]
                    local widget = top and top.widget
                    if widget == prev
                        or not (widget and type(widget._zen_reinject_navbar) == "function")
                        or widget._zen_navbar_height == State.navbar_height then
                        break
                    end
                    prev = widget
                until widget:_zen_reinject_navbar() ~= "reopened"
                return
            end
            local fm = not skip_fm and FileManager.instance
            if fm then
                ctx.injectNavbar(fm)
            end
        elseif not skip_fm then
            State.reinject_fm_navbar()
        end
    end
end


return { apply = apply_navbar }
