-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- What each tab does when tapped.
return function(ctx)
    local FileManager = require("apps/filemanager/filemanager")
    local Event = require("ui/event")
    local ffiUtil = require("ffi/util")
    local UIManager = require("ui/uimanager")
    local utils = require("common/core/utils")
    local paths = require("common/core/paths")
    local ButtonModel = require("common/ui/nav_button_model")
    local OptionalProvider = require("common/core/optional_provider")
    local PluginScan = require("modules/interface/app_launcher/plugin_scan")
    local _ = require("gettext")
    local lfs = require("libs/libkoreader-lfs")
    local State = require("common/core/state")
    local KINDLE_PROVIDER, LIB_SNAPSHOT_DEPTH = ctx.KINDLE_PROVIDER, ctx.LIB_SNAPSHOT_DEPTH
    local _build_dir_mtime_snapshot = ctx._build_dir_mtime_snapshot
    local _library_retained_descriptor = ctx._library_retained_descriptor
    local _refresh_library_path, _retained_library_valid = ctx._refresh_library_path, ctx._retained_library_valid
    local _schedule_library_validation = ctx._schedule_library_validation
    local fileManagerIsHidden, getRakuyomi, get_shared = ctx.fileManagerIsHidden, ctx.getRakuyomi, ctx.get_shared
    local is_restore_enabled, logger = ctx.is_restore_enabled, ctx.logger
    local normalizeFolderPath, now = ctx.normalizeFolderPath, ctx.now
    local refreshLibraryStatusBar = ctx.refreshLibraryStatusBar
    local refreshSuppressedCoversNow = ctx.refreshSuppressedCoversNow
    local retainHomeBelowFileManager, revealFileManager = ctx.retainHomeBelowFileManager, ctx.revealFileManager
    local scheduleGroupPrewarm, scheduleHiddenLibraryWarm = ctx.scheduleGroupPrewarm, ctx.scheduleHiddenLibraryWarm
    local setActiveTab, skipTabState, zen_plugin = ctx.setActiveTab, ctx.skipTabState, ctx.zen_plugin

    local function onTabBooks()
        local fm = FileManager.instance
        local home_dir = paths.getHomeDir()
                         or require("apps/filemanager/filemanagerutil").getDefaultDir()
        if not (fm and fm.file_chooser) then return false end
        local fc = fm.file_chooser
        local from_home, fm_stack_widget = retainHomeBelowFileManager(fm)
        -- A reinit under Home replaces FileChooser but preserves FileManager.invisible.
        local reveal_hidden_filemanager = revealFileManager(fm, fc)
        utils.closeWidgetsAbove(fm_stack_widget or fm)
        if reveal_hidden_filemanager then
            UIManager:setDirty(fm_stack_widget or fm, "ui")
        end
        local idle_materialized = fc._zen_idle_materialized_library
        if idle_materialized and _retained_library_valid(fc, idle_materialized, home_dir) then
            fc._zen_needs_full_listing = nil
            fc._zen_needs_cover_refresh = nil
            fc._zen_idle_materialized_library = nil
            UIManager:setDirty(fm_stack_widget or fm, "ui")
            local cover_work_resumed = type(fc._zen_resume_visible_cover_work) == "function"
                and fc:_zen_resume_visible_cover_work() == true
            _schedule_library_validation(fm, fc, home_dir, {
                mode = "idle_materialized",
                retained = idle_materialized,
                cover_work_resumed = cover_work_resumed,
            })
            return
        elseif idle_materialized then
            fc._zen_idle_materialized_library = nil
            fc._zen_home_retained_library = nil
        end
        if fc._zen_needs_full_listing then
            fc._zen_needs_full_listing = nil
            fc._zen_needs_cover_refresh = nil
            _refresh_library_path(fc, home_dir)
            refreshLibraryStatusBar(fm)
            _schedule_library_validation(fm, fc, home_dir, {
                already_refreshed = true,
                mode = "deferred_listing",
            })
            return
        end
        -- If inside a virtual series folder, exit it first. path is unchanged in
        -- series view, so without this the home-root branch below would refreshPath
        -- and immediately re-open the series group, trapping the user.
        local series_exit = State.series_exit
        if fc.item_table and fc.item_table.is_in_series_view and series_exit then
            series_exit(fc)
            fc.path_items[home_dir] = 1
            fc._zen_lib_mtime_snapshot, fc._zen_lib_mtime_subdirs =
                _build_dir_mtime_snapshot(home_dir, LIB_SNAPSHOT_DEPTH)
            fc._zen_lib_mtime_snapshot_at = now()
            fc:changeToPath(home_dir)
            refreshLibraryStatusBar(fm)
            return
        end
        if fc.path == home_dir then
            -- Home overlays the live FileManager. Keep its current widget tree so
            -- closing Home only exposes an already-built page; validate after paint.
            local retained = fc._zen_home_retained_library
            local retained_valid = _retained_library_valid(fc, retained, home_dir)
            if not retained_valid then
                fc.path_items[home_dir] = 1
                if retained then
                    _refresh_library_path(fc, home_dir)
                elseif not from_home and not reveal_hidden_filemanager then
                    fc._zen_needs_cover_refresh = nil
                    -- Keeps the listing cache; it checks the folder itself. Folder
                    -- dates are keyed on the folder's timestamp, which an
                    -- overwritten book leaves unchanged, so rebuild them on rescan.
                    fc._zen_folder_aggregate_cache = nil
                    _refresh_library_path(fc, home_dir)
                elseif not refreshSuppressedCoversNow(fm)
                        and type(fc.onGotoPage) == "function" then
                    fc:onGotoPage(1)
                end
            end
            local cover_work_resumed = retained_valid
                and type(fc._zen_resume_visible_cover_work) == "function"
                and fc:_zen_resume_visible_cover_work() == true
            _schedule_library_validation(fm, fc, home_dir, {
                already_refreshed = retained ~= nil and not retained_valid,
                mode = retained_valid and "retained" or "rebuilt",
                retained = retained,
                cover_work_resumed = cover_work_resumed,
            })
            if retained_valid and fm._zen_home_to_library_started_at then return end
        else
            fc.path_items[home_dir] = nil
            fc._zen_lib_mtime_snapshot, fc._zen_lib_mtime_subdirs =
                _build_dir_mtime_snapshot(home_dir, LIB_SNAPSHOT_DEPTH)
            fc._zen_lib_mtime_snapshot_at = now()
            fc:changeToPath(home_dir)
        end
        refreshLibraryStatusBar(fm)
    end

    local function openFileManagerFolder(path, tab_id)
        local fm = FileManager.instance
        local fc = fm and fm.file_chooser
        local folder_path = normalizeFolderPath(path)
        if not (fc and folder_path
                and lfs.attributes(folder_path, "mode") == "directory") then
            return false, folder_path
        end

        local listing_deferred = fc._zen_needs_full_listing == true
        if listing_deferred and ctx.cancelHiddenLibraryWarm then
            ctx.cancelHiddenLibraryWarm(fm)
        end

        local fm_stack_widget = select(2, retainHomeBelowFileManager(fm))
        local was_hidden = fileManagerIsHidden(fm, fc)
        local function buildFolder()
            fc._zen_needs_full_listing = nil
            fc._zen_needs_cover_refresh = nil
            local archive_root = normalizeFolderPath(paths.getArchiveDir())
            local direct_archive = tab_id == "archive" and paths.isArchiveRoot(folder_path)
            fc._zen_direct_archive_root = direct_archive and archive_root or nil
            local current_path = normalizeFolderPath(fc.path)
            local archive_dirty = tab_id == "archive"
                and State.archive_listing_dirty == true
            if current_path == folder_path then
                if (listing_deferred or archive_dirty)
                        and type(fc.refreshPath) == "function" then
                    fc:refreshPath()
                elseif type(fc.onGotoPage) == "function" then
                    fc:onGotoPage(1)
                end
            else
                fc.path_items[folder_path] = nil
                fc._zen_opening_archive_root = direct_archive or nil
                fc:changeToPath(folder_path)
            end
            if tab_id == "archive" then State.archive_listing_dirty = nil end
        end
        if was_hidden then
            local original_set_dirty = UIManager.setDirty
            UIManager.setDirty = function() end
            local ok, error_message = pcall(buildFolder)
            UIManager.setDirty = original_set_dirty
            if not ok then error(error_message) end
        else
            buildFolder()
        end

        local revealed = revealFileManager(fm, fc)
        utils.closeWidgetsAbove(fm_stack_widget or fm)
        if revealed then
            if type(fc._zen_resume_visible_cover_work) == "function" then
                fc:_zen_resume_visible_cover_work()
            end
        end
        setActiveTab(tab_id)
        return true, folder_path
    end

    local function fallbackToLibrary()
        setActiveTab("books")
        onTabBooks()
    end

    local function onTabArchive()
        local archive_dir = paths.getArchiveDir()
        if not archive_dir then return false end
        local opened, folder_path = openFileManagerFolder(archive_dir, "archive")
        if not opened then
            fallbackToLibrary()
            local InfoMessage = require("ui/widget/infomessage")
            UIManager:show(InfoMessage:new{
                text = ffiUtil.template(_("Archive folder not found: %1"), folder_path),
            })
        end
        return opened
    end

    local function onTabKindle()
        return OptionalProvider.call(KINDLE_PROVIDER, "open") or false
    end

    local function onTabManga()
        if ctx.config.manga_action == "folder" and ctx.config.manga_folder ~= "" then
            local opened, folder_path = openFileManagerFolder(ctx.config.manga_folder, "manga")
            if not opened then
                fallbackToLibrary()
                local InfoMessage = require("ui/widget/infomessage")
                UIManager:show(InfoMessage:new{
                    text = _("Manga folder not found: ") .. (folder_path or ctx.config.manga_folder),
                })
            end
            return opened
        end

        local Rakuyomi = getRakuyomi()
        OptionalProvider.call(Rakuyomi, "openLibraryView", { hideTopClose = true, forceLibraryView = true })
    end

    local function onTabFolder()
        local opened, folder_path = openFileManagerFolder(ctx.config.folder_path, "folder")
        if not opened then
            fallbackToLibrary()
            local InfoMessage = require("ui/widget/infomessage")
            UIManager:show(InfoMessage:new{
                text = folder_path and _("ZenOS: folder not found: ") .. folder_path
                    or _("ZenOS: no folder set for this action."),
            })
            return false
        end
        return true
    end

    local function onCustomFolderTab(path, tab_id)
        local opened, folder_path = openFileManagerFolder(path, tab_id)
        if not opened then
            fallbackToLibrary()
            local InfoMessage = require("ui/widget/infomessage")
            UIManager:show(InfoMessage:new{
                text = folder_path and _("ZenOS: folder not found: ") .. folder_path
                    or _("ZenOS: no folder set for this action."),
            })
        end
        return opened
    end

    local function openTag(tag_name, tab_id)
        if type(tag_name) ~= "string" or tag_name == "" then return false end
        local GroupView = get_shared("group_view")
        if not (GroupView and type(GroupView.showTagDetail) == "function") then
            return false
        end
        setActiveTab(tab_id or "tags")
        GroupView.showTagDetail(tag_name, ctx.injectStandaloneNavbar, tab_id or "tags")
        return true
    end

    local function openStatus(status, label, tab_id)
        local GroupView = get_shared("group_view")
        if not (ButtonModel.statusLabel(status) and GroupView
                and type(GroupView.showStatusView) == "function") then
            return false
        end
        setActiveTab(tab_id)
        GroupView.showStatusView(status, label, ctx.injectStandaloneNavbar, tab_id)
        return true
    end

    local function onTabNews()
        local fm = FileManager.instance
        if not fm then return end

        if ctx.config.news_action == "folder" and ctx.config.news_folder ~= "" then
            local opened, folder_path = openFileManagerFolder(ctx.config.news_folder, "news")
            if not opened then
                fallbackToLibrary()
                local InfoMessage = require("ui/widget/infomessage")
                UIManager:show(InfoMessage:new{
                    text = _("News folder not found: ") .. (folder_path or ctx.config.news_folder),
                })
            end
            return opened
        end

        if ctx.config.news_action == "rssreader" then
            local rssreader = fm.rssreader
            if rssreader then
                rssreader:openAccountList()
            else
                local InfoMessage = require("ui/widget/infomessage")
                UIManager:show(InfoMessage:new{
                    text = _("RSS Reader plugin is not installed."),
                })
            end
            return
        end

        -- Default: open QuickRSS
        ctx.hookQuickRSSInit()
        local QuickRSSUI = PluginScan.quickRSS()
        if QuickRSSUI then
            UIManager:show(QuickRSSUI:new{})
        else
            local InfoMessage = require("ui/widget/infomessage")
            UIManager:show(InfoMessage:new{
                text = _("QuickRSS plugin is not installed."),
            })
        end
    end

    local function onTabContinue()
        local last_file = G_reader_settings:readSetting("lastfile")
        if not last_file or lfs.attributes(last_file, "mode") ~= "file" then
            local InfoMessage = require("ui/widget/infomessage")
            UIManager:show(InfoMessage:new{
                text = _("Cannot open last document"),
            })
            return
        end
        State.force_source_tab_restore = nil
        State.rakuyomi_return_file = nil
        if is_restore_enabled() and not skipTabState(ctx.active_tab) then
            State.library_source_tab = ctx.active_tab
        else
            State.library_source_tab = nil
        end
        local ReaderUI = require("apps/reader/readerui")
        ReaderUI:showReader(last_file)
    end

    local function onTabHistory()
        local fm = FileManager.instance
        if fm and fm.history then
            fm.history:onShowHist()
        end
    end

    local function onTabFavorites()
        local fm = FileManager.instance
        if fm and fm.collections then
            fm.collections:onShowColl()
        end
    end

    local function onTabCollections()
        local fm = FileManager.instance
        if fm and fm.collections then
            fm.collections:onShowCollList()
        end
    end

    local function onTabAuthors()
        local GroupView = get_shared("group_view")
        if GroupView then GroupView.showAuthorsView(ctx.injectStandaloneNavbar) end
    end

    local function onTabSeries()
        local GroupView = get_shared("group_view")
        if GroupView then GroupView.showSeriesView(ctx.injectStandaloneNavbar) end
    end

    local function onTabLanguages()
        local GroupView = get_shared("group_view")
        if GroupView then GroupView.showLanguagesView(ctx.injectStandaloneNavbar) end
    end

    local function onTabTBR()
        local GroupView = get_shared("group_view")
        if GroupView then GroupView.showTBRView(ctx.injectStandaloneNavbar) end
    end

    local function onTabTags()
        local GroupView = get_shared("group_view")
        if GroupView then GroupView.showTagsView(ctx.injectStandaloneNavbar) end
    end

    local function resetHomeStripPages()
        local Home = get_shared("home")
        if Home and Home.isActiveOnTop and Home.isActiveOnTop()
                and Home.resetStripPages then
            Home.resetStripPages()
            return true
        end
        return false
    end

    local function raiseStandaloneWidgets(widgets, defer_repaint)
        if type(widgets) ~= "table" or #widgets == 0 then return false end
        local stack = UIManager._window_stack
        if type(stack) ~= "table" then return false end
        for _i, widget in ipairs(widgets) do
            local found
            for index, entry in ipairs(stack) do
                if entry and entry.widget == widget then
                    found = index
                    break
                end
            end
            if not found then return false end
            table.insert(stack, table.remove(stack, found))
        end
        if not defer_repaint then
            local top = widgets[#widgets]
            UIManager:setDirty(top, function()
                return "ui", top.dimen
            end)
        end
        return true
    end

    local function measureLibraryToHomeReveal(fm, mode, view_reused)
        local started_at = fm and fm._zen_library_to_home_started_at
        if not started_at then return end
        local schedule = UIManager.tickAfterNext or UIManager.nextTick
        schedule(UIManager, function()
            if fm._zen_library_to_home_started_at ~= started_at then return end
            fm._zen_library_to_home_started_at = nil
            logger.measure("Library to Home first reveal", (now() - started_at) * 1000,
                "mode=", mode,
                "view_reused=", tostring(view_reused == true))
        end)
    end

    local function onTabHome()
        if resetHomeStripPages() then return end
        local Home = get_shared("home")
        if not Home then return end
        local fm = FileManager.instance
        local fc = fm and fm.file_chooser
        local home_dir = paths.getHomeDir()
        if fc and home_dir and fc.path == home_dir
                and not fc._zen_needs_full_listing
                and not fc._zen_needs_cover_refresh
                and type(fc.item_table) == "table" then
            fc._zen_home_retained_library = _library_retained_descriptor(fc, home_dir)
        elseif fc then
            fc._zen_home_retained_library = nil
        end
        local widgets = type(Home.getActiveWidgets) == "function"
            and Home.getActiveWidgets() or nil
        local can_resume = type(Home.resumeActive) == "function"
        if raiseStandaloneWidgets(widgets, can_resume) then
            local strips_reset = type(Home.resetStripPages) == "function"
                and Home.resetStripPages() == true
            local resumed, resume_mode = true, "reused"
            if can_resume then resumed, resume_mode = Home.resumeActive() end
            if not resumed then
                if type(Home.closeAll) == "function" then Home.closeAll() end
                Home.showHomeView(ctx.injectStandaloneNavbar)
                measureLibraryToHomeReveal(fm, "rebuilt", false)
            else
                local rebuilt = resume_mode == "rebuilt" or strips_reset
                measureLibraryToHomeReveal(fm, rebuilt and "rebuilt" or "retained", true)
            end
            if not scheduleHiddenLibraryWarm(fm) then scheduleGroupPrewarm() end
            return
        end
        Home.showHomeView(ctx.injectStandaloneNavbar)
        measureLibraryToHomeReveal(fm, "rebuilt", false)
        if not scheduleHiddenLibraryWarm(fm) then scheduleGroupPrewarm() end
    end

    local function onTabSearch()
        local fm = FileManager.instance
        if fm and fm.filesearcher then
            fm.filesearcher:onShowFileSearch()
        end
    end

    local function onTabCalibreSearch()
        local fm = FileManager.instance
        if not fm or not fm.calibre then
            local InfoMessage = require("ui/widget/infomessage")
            UIManager:show(InfoMessage:new{
                text = _("Calibre plugin is not installed."),
            })
            return
        end
        UIManager:broadcastEvent(Event:new("CalibreSearch"))
    end

    local function onTabStats()
        local StatsPage = require("modules/library/stats")
        local _createStatusRow = get_shared("createStatusRow")
        local _repaintTitleBar = get_shared("repaintTitleBar")
        local stats_page, is_new = StatsPage.create(
            _createStatusRow, _repaintTitleBar, zen_plugin)
        if not is_new then return end
        ctx.injectStandaloneNavbar(stats_page, "stats")
        UIManager:show(stats_page)
    end

    local function onTabExit()
        local fm = FileManager.instance
        if fm then
            fm:onClose()
        end
    end

    local function onTabPageLeft()
        local fm = FileManager.instance
        if fm and fm.file_chooser then
            fm.file_chooser:onPrevPage()
        end
    end

    local function onTabPageRight()
        local fm = FileManager.instance
        if fm and fm.file_chooser then
            fm.file_chooser:onNextPage()
        end
    end

    local function onTabMenu()
        local stack = UIManager._window_stack
        local top = type(stack) == "table" and stack[#stack]
        if OptionalProvider.call(KINDLE_PROVIDER, "showContextMenu", top and top.widget) then return end
        local fm = FileManager.instance
        if not fm or not fm.file_chooser then return end
        local fc = fm.file_chooser
        -- Prefer the last touch-held item, then the d-pad focused item,
        -- then fall back to the current directory.
        local item = ctx.last_menu_item
        if not item and fc.itemnumber and fc.itemnumber > 0 then
            item = fc.item_table and fc.item_table[fc.itemnumber]
        end
        if not item then
            item = {
                path = fc.path,
                is_file = false,
                is_go_up = false,
                text = fc.path:match("([^/]+)/?$") or fc.path,
            }
        end
        fc:showFileDialog(item)
    end

    local tab_callbacks = {
        books = onTabBooks,
        archive = onTabArchive,
        folder = onTabFolder,
        kindle = onTabKindle,
        manga = onTabManga,
        news = onTabNews,
        continue = onTabContinue,
        history = onTabHistory,
        favorites = onTabFavorites,
        collections = onTabCollections,
        authors = onTabAuthors,
        series = onTabSeries,
        languages = onTabLanguages,
        tags = onTabTags,
        to_be_read = onTabTBR,
        home = onTabHome,
        search = onTabSearch,
        calibre_search = onTabCalibreSearch,
        stats = onTabStats,
        exit = onTabExit,
        page_left = onTabPageLeft,
        page_right = onTabPageRight,
        menu = onTabMenu,
    }

    ctx.openFileManagerFolder, ctx.onCustomFolderTab = openFileManagerFolder, onCustomFolderTab
    ctx.openTag, ctx.openStatus, ctx.resetHomeStripPages = openTag, openStatus, resetHomeStripPages
    ctx.tab_callbacks = tab_callbacks
end
