-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- FileManager.showFiles: the startup default tab, and the path's tab on every listing.
return function(ctx)
    local Device = require("device")
    local FileManager = require("apps/filemanager/filemanager")
    local UIManager = require("ui/uimanager")
    local OptionalProvider = require("common/core/optional_provider")
    local lfs = require("libs/libkoreader-lfs")
    local State = require("common/core/state")
    local getCustomStatusTab, getCustomTagTab = ctx.getCustomStatusTab, ctx.getCustomTagTab
    local getRakuyomi, get_shared, is_restore_enabled = ctx.getRakuyomi, ctx.get_shared, ctx.is_restore_enabled
    local logger, normalizeFolderPath = ctx.logger, ctx.normalizeFolderPath
    local openFileManagerFolder, openTag = ctx.openFileManagerFolder, ctx.openTag
    local open_default_tab, open_tab = ctx.open_default_tab, ctx.open_tab
    local rakuyomi_return_to_chapter_list_on_exit_enabled = ctx.rakuyomi_return_to_chapter_list_on_exit_enabled
    local refreshSuppressedCoversNow, resolve_default_tab = ctx.refreshSuppressedCoversNow, ctx.resolve_default_tab
    local setActiveTab, syncActiveTabLabel = ctx.setActiveTab, ctx.syncActiveTabLabel
    local tabForFileManagerPath, tab_callbacks = ctx.tabForFileManagerPath, ctx.tab_callbacks
    local withCoversSuppressed, withHiddenHomeBootstrap = ctx.withCoversSuppressed, ctx.withHiddenHomeBootstrap
    local zen_plugin = ctx.zen_plugin

    -- Restore in showFiles, not setupLayout: showFiles shows fm after setupLayout, so an overlay shown here
    -- lands above fm and the books view is never painted (no flash).
    local orig_showFiles = FileManager.showFiles

    local function filemanager_stack_index(fm)
        local stack = UIManager._window_stack
        if type(stack) ~= "table" then return end
        for index = 1, #stack do
            local widget = stack[index] and stack[index].widget
            if widget == fm or (widget and widget == fm.show_parent) then
                return index
            end
        end
    end

    local function open_default_tab_below_startup_widgets(fm, anchor_index)
        local stack = UIManager._window_stack
        local upper_windows = {}
        local upper_set = {}
        local protect_input = false
        for index = anchor_index + 1, #stack do
            local window = stack[index]
            upper_windows[#upper_windows + 1] = window
            upper_set[window] = true
            if window.widget and not window.widget.toast then
                protect_input = true
            end
        end

        local input = Device.input
        local input_state = protect_input and {
            disable_double_tap = input and input.disable_double_tap,
            tap_interval_override = input and input.tap_interval_override,
            gestures_disabled = UIManager._input_gestures_disabled == true,
        } or nil

        open_default_tab()

        local new_windows = {}
        if #upper_windows > 0 then
            anchor_index = filemanager_stack_index(fm)
            if anchor_index then
                local retained_upper = {}
                for index = anchor_index + 1, #stack do
                    local window = stack[index]
                    if upper_set[window] then
                        retained_upper[window] = true
                    else
                        new_windows[#new_windows + 1] = window
                    end
                end
                while #stack > anchor_index do table.remove(stack) end
                for _i, window in ipairs(new_windows) do
                    stack[#stack + 1] = window
                end
                for _i, window in ipairs(upper_windows) do
                    if retained_upper[window] then stack[#stack + 1] = window end
                end
            end
        end
        if input_state and input then
            input.disable_double_tap = input_state.disable_double_tap
            input.tap_interval_override = input_state.tap_interval_override
        end
        if input_state and input_state.gestures_disabled
                and not UIManager._input_gestures_disabled then
            UIManager:setIgnoreTouchInput(true)
            for _i, window in ipairs(new_windows) do
                if window.widget then window.widget._restored_input_gestures = nil end
            end
        end
    end

    local function maybe_open_startup_default_tab(fm)
        if not fm or fm._zen_default_tab_bootstrapped
                or FileManager.instance ~= fm then
            return false
        end
        if resolve_default_tab() == "books" and ctx.active_tab == "books" then
            fm._zen_default_tab_bootstrapped = true
            return false
        end
        local anchor_index = filemanager_stack_index(fm)
        if not anchor_index then return false end
        fm._zen_default_tab_bootstrapped = true
        if FileManager.instance == fm then
            -- Preserve every widget another plugin already placed above FileManager.
            open_default_tab_below_startup_widgets(fm, anchor_index)
            return true
        end
        return false
    end

    -- Reads the one-shot open requests and picks the listing path and hidden bootstrap mode.
    local function plan_show(fm, path, focused_file)
        local started_at = os.clock()
        local chapter_handoff_pending = getRakuyomi()._chapter_handoff_pending == true
        local open_home_after_filemanager = State.open_home_after_filemanager == true
        local open_target_tab = State.open_target_tab
        local open_target_folder = State.open_target_folder
        local open_target_tag = State.open_target_tag
        local keep_book_location_requested = State.keep_book_location == true
        local restore_enabled = is_restore_enabled()
        local state_before_show = State.library_state
        local open_rakuyomi_on_exit = (zen_plugin.config.rakuyomi or {}).open_on_manga_exit == true
        if state_before_show and state_before_show.tab == "manga" and not open_rakuyomi_on_exit then
            State.library_state = nil
            state_before_show = nil
        end
        local force_source_restore = state_before_show and state_before_show.force_restore == true
        local hide_rakuyomi_filemanager = force_source_restore
            and state_before_show.tab == "manga"
            and rakuyomi_return_to_chapter_list_on_exit_enabled()
            and not chapter_handoff_pending
        local keep_book_location = keep_book_location_requested and not force_source_restore
        if force_source_restore then
            logger.dbg(
                "Rakuyomi return: showFiles restore state:",
                "path=", tostring(path),
                "focused_file=", tostring(focused_file),
                "file=", tostring(state_before_show.rakuyomi_return_file),
                "keep_requested=", tostring(keep_book_location_requested),
                "open_home=", tostring(open_home_after_filemanager),
                "open_target_tab=", tostring(open_target_tab),
                "open_target_folder=", tostring(open_target_folder),
                "open_target_tag=", tostring(open_target_tag))
        end
        if force_source_restore then
            State.force_default_library_tab = nil
        end
        local forced_default_tab = not force_source_restore
            and not open_home_after_filemanager
            and State.force_default_library_tab == true
            and resolve_default_tab() or nil
        local default_tab = forced_default_tab or resolve_default_tab()
        local startup_default_home = default_tab == "home"
            and not force_source_restore
            and not open_home_after_filemanager
            and not open_target_tab
            and not open_target_folder
            and not open_target_tag
            and not keep_book_location_requested
            and not (state_before_show and state_before_show.tab)
            and (not restore_enabled or not focused_file)
        local target_folder_path = normalizeFolderPath(open_target_folder)
        if target_folder_path
                and lfs.attributes(target_folder_path, "mode") ~= "directory" then
            target_folder_path = nil
        end
        -- When restore is disabled, open at library root immediately (no double render).
        local effective_focused = not startup_default_home and not forced_default_tab
            and (restore_enabled or keep_book_location) and focused_file or nil
        if target_folder_path then
            path = target_folder_path
            effective_focused = nil
        elseif startup_default_home or forced_default_tab
                or (not restore_enabled and not keep_book_location) then
            local home_dir = require("common/core/paths").getHomeDir()
            if home_dir then
                path = home_dir
                if default_tab ~= "books" and fm.file_chooser and fm.file_chooser.path_items then
                    fm.file_chooser.path_items[home_dir] = nil
                end
            end
        end
        local hidden_bootstrap = forced_default_tab ~= nil
            or startup_default_home
            or open_home_after_filemanager
            or open_target_tab
            or open_target_folder
            or open_target_tag
            or (state_before_show and state_before_show.force_restore)
            or (not restore_enabled
                and not keep_book_location
                and default_tab ~= "books")
            or (restore_enabled
                and state_before_show
                and state_before_show.tab
                and state_before_show.tab ~= "books")
        local defer_hidden_home_listing = startup_default_home
            or open_home_after_filemanager
            or open_target_tab == "home"
            or forced_default_tab == "home"
            or (restore_enabled
                and state_before_show
                and state_before_show.tab == "home")
        return {
            started_at = started_at,
            path = path,
            effective_focused = effective_focused,
            chapter_handoff_pending = chapter_handoff_pending,
            open_home_after_filemanager = open_home_after_filemanager,
            open_target_tab = open_target_tab,
            open_target_folder = open_target_folder,
            open_target_tag = open_target_tag,
            target_folder_path = target_folder_path,
            keep_book_location_requested = keep_book_location_requested,
            keep_book_location = keep_book_location,
            restore_enabled = restore_enabled,
            state_before_show = state_before_show,
            hide_rakuyomi_filemanager = hide_rakuyomi_filemanager,
            forced_default_tab = forced_default_tab,
            default_tab = default_tab,
            startup_default_home = startup_default_home,
            defer_hidden_home_listing = defer_hidden_home_listing,
            suppress_initial_covers = hidden_bootstrap,
        }
    end

    -- Hides fm for hidden Home or a Rakuyomi return and flags the deferred listing.
    local function mark_hidden_listing(p, focused_file, filemanager)
        local state_before_show = p.state_before_show
        -- Android may restore a focused book after setupLayout already chose hidden Home.
        if not p.startup_default_home
                and p.default_tab == "home"
                and p.restore_enabled
                and focused_file
                and not p.forced_default_tab
                and not p.open_home_after_filemanager
                and not p.open_target_tab
                and not p.open_target_folder
                and not p.open_target_tag
                and not p.keep_book_location_requested
                and not (state_before_show and state_before_show.tab)
                and filemanager
                and filemanager._zen_hidden_home_startup == true then
            p.startup_default_home = true
            p.defer_hidden_home_listing = true
        end
        local defer_hidden_home_listing = p.defer_hidden_home_listing
        if p.hide_rakuyomi_filemanager and filemanager then
            filemanager.invisible = true
            UIManager._dirty[filemanager] = nil
        end
        logger.perf("File manager base restore completed", (os.clock() - p.started_at) * 1000,
            "restore_tab=", tostring(state_before_show and state_before_show.tab),
            "path=", tostring(p.path),
            "hidden_home_startup=", tostring(defer_hidden_home_listing),
            "listing_deferred=", tostring(defer_hidden_home_listing))
        if p.suppress_initial_covers and not defer_hidden_home_listing
                and filemanager and filemanager.file_chooser then
            filemanager.file_chooser._zen_needs_cover_refresh = true
        end
        if defer_hidden_home_listing and filemanager and filemanager.file_chooser then
            filemanager.invisible = true
            filemanager._zen_hidden_home_startup = true
            filemanager.file_chooser._zen_hidden_home_startup = true
            filemanager.file_chooser._zen_needs_full_listing = true
            if UIManager._dirty then UIManager._dirty[filemanager] = nil end
        end
    end

    -- Opens the startup default or a one-shot requested tab; true when one was handled.
    local function open_requested_tab(p, filemanager)
        local open_target_tab, open_target_folder, open_target_tag = p.open_target_tab, p.open_target_folder, p.open_target_tag
        if p.startup_default_home and filemanager and filemanager.file_chooser then
            filemanager._zen_default_tab_bootstrapped = true
            State.library_state = nil
            local anchor_index = filemanager_stack_index(filemanager)
            if anchor_index then
                open_default_tab_below_startup_widgets(filemanager, anchor_index)
            else
                open_tab("home")
            end
            return true
        end
        if p.open_home_after_filemanager then
            State.force_default_library_tab = nil
            State.library_state = nil
            open_tab("home")
            return true
        end
        if open_target_tab then
            State.force_default_library_tab = nil
            State.library_state = nil
            if open_target_tab == "books" and not p.effective_focused
                    and p.path == require("common/core/paths").getHomeDir() then
                -- Already listed at the library root.
                setActiveTab("books")
                refreshSuppressedCoversNow(filemanager)
                return true
            end
            open_tab(open_target_tab)
            return true
        end
        if open_target_folder then
            State.force_default_library_tab = nil
            State.library_state = nil
            local target_folder_path = p.target_folder_path
            local tab_id = tabForFileManagerPath(target_folder_path) or "books"
            local opened = target_folder_path
                and openFileManagerFolder(target_folder_path, tab_id)
            if opened then
                refreshSuppressedCoversNow(FileManager.instance)
            end
            return true
        end
        if open_target_tag then
            State.force_default_library_tab = nil
            State.library_state = nil
            openTag(open_target_tag, "tags")
            return true
        end
        if State.force_default_library_tab then
            State.force_default_library_tab = nil
            State.library_state = nil
            if p.forced_default_tab == "books" then
                setActiveTab("books")
                refreshSuppressedCoversNow(filemanager)
                return true
            end
            open_default_tab()
            return true
        end
        if p.keep_book_location then
            State.library_state = nil
            return true
        end
        return false
    end

    -- Reopens the saved tab, then its detail view, synchronously above fm.
    local function restore_saved_tab(state, focused_file, filemanager)
        local gv = get_shared("group_view")
        -- onPathChanged inside orig_setupLayout may have reset active_tab to "books";
        -- restore it now so onShowingReader saves the right tab on the next book open.
        ctx.active_tab = state.tab
        syncActiveTabLabel()
        -- Open group/standalone view synchronously (stack: [fm, group_menu])
        local function restoreSavedTab()
            local Rakuyomi = getRakuyomi()
            local return_enabled = rakuyomi_return_to_chapter_list_on_exit_enabled()
            local return_file = return_enabled and state.rakuyomi_return_file or nil
            if not return_enabled then
                state.rakuyomi_return_file = nil
            end
            if state.tab == "manga" and not return_enabled then
                local MangaReader = package.loaded.MangaReader
                if MangaReader and MangaReader._zen_rakuyomi_return_pending then return end
                local opened_library = OptionalProvider.call(Rakuyomi, "openLibraryView", { hideTopClose = true })
                logger.dbg(
                    "Rakuyomi return: restore library:",
                    "opened_library=", tostring(opened_library),
                    "manga_action=", tostring(ctx.config.manga_action),
                    "manga_destination=", tostring(ctx.config.manga_action == "folder"
                        and ctx.config.manga_folder or ctx.config.manga_action))
                return
            end
            if not return_file and state.tab == "manga" and return_enabled
                    and type(focused_file) == "string" then
                return_file = focused_file
                state.rakuyomi_return_file = return_file
            end
            local has_file_opener = return_enabled
                and type(Rakuyomi.openChapterListingFromFile) == "function"
            local opened_chapters = return_file and has_file_opener
                and OptionalProvider.call(Rakuyomi, "openChapterListingFromFile", return_file, true)
            if opened_chapters then
                State.rakuyomi_chapter_list_restored = true
            end
            logger.dbg(
                "Rakuyomi return: restore dispatch:",
                "has_file=", tostring(return_file ~= nil),
                "has_file_opener=", tostring(has_file_opener),
                "opened_chapters=", tostring(opened_chapters),
                "fallback_tab=", tostring(state.tab),
                "manga_action=", tostring(ctx.config.manga_action),
                "manga_destination=", tostring(ctx.config.manga_action == "folder"
                    and ctx.config.manga_folder or ctx.config.manga_action))
            if not opened_chapters then
                tab_callbacks[state.tab]()
            end
        end
        restoreSavedTab()
        if filemanager and not filemanager._zen_hidden_home_startup then
            filemanager.invisible = nil
        end
        -- If a detail view was open, open it synchronously too (stack: [fm, group_menu, detail_menu]).
        -- _repaint will then start from detail_menu and never show the intermediate views.
        if state.detail_group and gv and gv.restoreDetail
                and not getCustomTagTab(state.tab)
                and not getCustomStatusTab(state.tab) then
            gv.restoreDetail(state.detail_group, state.tab, ctx.injectStandaloneNavbar)
        end
    end

    function FileManager:showFiles(path, focused_file, selected_files)
        local p = plan_show(self, path, focused_file)
        path = p.path
        local effective_focused = p.effective_focused
        if p.defer_hidden_home_listing then
            withHiddenHomeBootstrap(path, function()
                orig_showFiles(self, path, effective_focused, selected_files)
            end)
        elseif p.suppress_initial_covers then
            withCoversSuppressed(function()
                orig_showFiles(self, path, effective_focused, selected_files)
            end)
        else
            orig_showFiles(self, path, effective_focused, selected_files)
        end
        State.open_home_after_filemanager = nil
        State.open_target_tab = nil
        State.open_target_folder = nil
        State.open_target_tag = nil
        State.keep_book_location = nil
        local filemanager = FileManager.instance
        if p.chapter_handoff_pending then return end
        mark_hidden_listing(p, focused_file, filemanager)
        if open_requested_tab(p, filemanager) then return end
        local keep_book_location = p.keep_book_location
        local state = State.library_state
        if not p.restore_enabled and not (state and state.force_restore) then
            State.library_state = nil
            if not keep_book_location then
                maybe_open_startup_default_tab(self)
            end
            return
        end
        if not state or not state.tab or not tab_callbacks[state.tab] then
            if not focused_file and not keep_book_location then
                maybe_open_startup_default_tab(self)
            end
            return
        end
        restore_saved_tab(state, focused_file, filemanager)
    end

    ctx.maybe_open_startup_default_tab = maybe_open_startup_default_tab
end
