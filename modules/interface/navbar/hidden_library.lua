-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Keeping the library warm and current while Home covers it, and revealing it again.
return function(ctx)
    local FileManager = require("apps/filemanager/filemanager")
    local FileChooser = require("ui/widget/filechooser")
    local UIManager = require("ui/uimanager")
    local paths = require("common/core/paths")
    local MemoryPolicy = require("common/data/memory_policy")
    local lfs = require("libs/libkoreader-lfs")
    local State = require("common/core/state")
    local Screen = require("device").screen
    local get_shared, logger, now = ctx.get_shared, ctx.logger, ctx.now
    local scheduleGroupPrewarm, zen_plugin = ctx.scheduleGroupPrewarm, ctx.zen_plugin

    local HIDDEN_LIBRARY_WARM_DELAY_S = 0.9
    local HIDDEN_LIBRARY_WARM_RETRY_S = 0.5
    local HIDDEN_LIBRARY_WARM_MAX_RETRIES = 5

    ctx.cancelHiddenLibraryWarm = function(fm, preserve_listing)
        local fc = fm and fm.file_chooser
        if fc and type(fc._zen_cancel_warm_cover_page) == "function" then
            fc:_zen_cancel_warm_cover_page("left_home")
        end
        if fc and type(fc._zen_cancel_hidden_folder_prewarm) == "function" then
            local mode = preserve_listing and "preserve" or "discard"
            local reason = preserve_listing and "library_reveal" or "left_home"
            fc:_zen_cancel_hidden_folder_prewarm(reason, mode)
        end
        if fc and not preserve_listing then
            if type(fc._zen_discard_prepared_item_table) == "function" then
                fc:_zen_discard_prepared_item_table()
            end
            fc._zen_idle_materialized_library = nil
            fc._zen_home_retained_library = nil
        end
        local pending = fm and fm._zen_hidden_library_warm_fn
        if not pending then return end
        fm._zen_hidden_library_warm_fn = nil
        if type(UIManager.unschedule) == "function" then
            UIManager:unschedule(pending)
        end
    end

    local function scheduleHiddenLibraryWarm(fm)
        local fc = fm and fm.file_chooser
        local home_dir = paths.getHomeDir()
        if not (fc and fc._zen_needs_full_listing and home_dir
                and type(fc._zen_warm_item_table) == "function"
                and MemoryPolicy.canPrewarmGroups()) then
            return false
        end
        ctx.cancelHiddenLibraryWarm(fm)
        local retry_count = 0
        local warm
        warm = function()
            if fm._zen_hidden_library_warm_fn ~= warm then return end
            local Home = get_shared("home")
            local stop_reason
            if FileManager.instance ~= fm then
                stop_reason = "filemanager_changed"
            elseif fm.file_chooser ~= fc then
                stop_reason = "filechooser_changed"
            elseif ctx.active_tab ~= "home" then
                stop_reason = "left_home"
            elseif not fc._zen_needs_full_listing then
                stop_reason = "listing_ready"
            elseif not MemoryPolicy.canPrewarmGroups() then
                stop_reason = "memory_pressure"
            end
            if stop_reason then
                fm._zen_hidden_library_warm_fn = nil
                logger.measure("Hidden Library listing warm skipped", 0,
                    "reason=", stop_reason,
                    "retries=", retry_count)
                return
            end
            local home_block_reason
            if not (Home and type(Home.isActiveOnTop) == "function") then
                home_block_reason = "home_unavailable"
            elseif not Home.isActiveOnTop() then
                home_block_reason = "home_not_top"
            end
            if home_block_reason then
                if retry_count < HIDDEN_LIBRARY_WARM_MAX_RETRIES then
                    retry_count = retry_count + 1
                    logger.measure("Hidden Library listing warm deferred", 0,
                        "reason=", home_block_reason,
                        "retry=", retry_count,
                        "max_retries=", HIDDEN_LIBRARY_WARM_MAX_RETRIES)
                    UIManager:scheduleIn(HIDDEN_LIBRARY_WARM_RETRY_S, warm)
                else
                    fm._zen_hidden_library_warm_fn = nil
                    logger.measure("Hidden Library listing warm skipped", 0,
                        "reason=", home_block_reason,
                        "retries=", retry_count)
                end
                return
            end
            fm._zen_hidden_library_warm_fn = nil
            local started_at = now()
            local items, detail = fc:_zen_warm_item_table(home_dir)
            detail = type(detail) == "table" and detail or {}
            local listing_prepared = type(items) == "table"
                and type(fc._zen_prepare_item_table) == "function"
                and fc:_zen_prepare_item_table(home_dir, items) == true
            local cover_page_warm, cover_page_warm_reason
            if type(items) == "table" and type(fc._zen_warm_cover_page) == "function" then
                cover_page_warm, cover_page_warm_reason = fc:_zen_warm_cover_page(
                    items, 1, function()
                        ctx.materializeHiddenLibrary(fm, fc, home_dir, items, detail)
                    end)
            else
                cover_page_warm_reason = type(items) == "table"
                    and "unsupported" or "listing_unavailable"
            end
            if listing_prepared and not cover_page_warm
                    and (cover_page_warm_reason == "no_files"
                        or cover_page_warm_reason == "unsupported") then
                ctx.materializeHiddenLibrary(fm, fc, home_dir, items, detail)
            end
            logger.measure("Hidden Library listing warmed", (now() - started_at) * 1000,
                "cache=", tostring(detail.cache or "unknown"),
                "items=", tostring(detail.items or 0),
                "prepared=", tostring(listing_prepared),
                "cover_page_warm=", tostring(cover_page_warm == true),
                "cover_page_warm_reason=", tostring(cover_page_warm_reason or "scheduled"),
                "retries=", retry_count)
            scheduleGroupPrewarm()
        end
        fm._zen_hidden_library_warm_fn = warm
        UIManager:scheduleIn(HIDDEN_LIBRARY_WARM_DELAY_S, warm)
        return true
    end

    local function refreshSuppressedCoversNow(fm)
        local fc = fm and fm.file_chooser
        if not (fc and type(fc.updateItems) == "function") then return false end
        if not fc._zen_needs_cover_refresh then return false end
        fc._zen_needs_cover_refresh = nil
        fc:updateItems()
        return true
    end

    local function refreshLibraryStatusBar(fm)
        if not (fm and type(fm._updateStatusBar) == "function") then return end
        -- Update synchronously so the titlebar's setDirty joins this tick's repaint: its own nextTick would flash
        -- a separate partial refresh on color devices.
        if FileManager.instance == fm then
            fm:_updateStatusBar()
        end
    end

    local function fileManagerStackAnchor(fm)
        local stack = UIManager._window_stack
        if not (fm and type(stack) == "table") then return fm end
        for index, entry in ipairs(stack) do
            local widget = entry and entry.widget
            if widget == fm or widget == fm.show_parent then
                return widget, index
            end
        end
        return fm
    end

    local function retainHomeBelowFileManager(fm, menu)
        local fm_stack_widget, fm_index = fileManagerStackAnchor(fm)
        if not fm or not MemoryPolicy.canPrewarmGroups() then
            return false, fm_stack_widget
        end
        local Home = get_shared("home")
        if not (Home and type(Home.suspendActive) == "function") then
            return false, fm_stack_widget
        end
        local widgets = type(Home.getActiveWidgets) == "function"
            and Home.getActiveWidgets() or nil
        local home_widget = menu and menu.name == "home" and menu
            or (type(widgets) == "table" and widgets[#widgets])
        local stack = UIManager._window_stack
        if not (home_widget and type(stack) == "table") then
            return false, fm_stack_widget
        end
        if not menu then
            local top = stack[#stack]
            if not top or top.widget ~= home_widget then return false, fm_stack_widget end
        end
        local home_found
        for index, entry in ipairs(stack) do
            local widget = entry and entry.widget
            if widget == home_widget then home_found = true end
        end
        if not (fm_index and home_found and Home.suspendActive()) then
            return false, fm_stack_widget
        end
        table.insert(stack, table.remove(stack, fm_index))
        return true, fm_stack_widget
    end

    -- {dir_path = mtime} snapshot down to LIB_SNAPSHOT_DEPTH: adding or removing a book bumps its folder's
    -- mtime, which the item-table cache key (root mtime only) misses in subfolders.
    local LIB_SNAPSHOT_DEPTH = 2
    local LIB_VALIDATION_INTERVAL_S = 30

    local function _build_dir_mtime_snapshot(root, max_depth)
        local snap = {}
        local subdirs = {}
        local function walk(dir, depth)
            local m = lfs.attributes(dir, "modification")
            if m then snap[dir] = m end
            if depth >= max_depth then return end
            local ok, iter, dir_obj = pcall(lfs.dir, dir)
            if not ok then return end
            for f in iter, dir_obj do
                if f ~= "." and f ~= ".." and f:sub(1, 1) ~= "."
                        and f:sub(-4) ~= ".sdr" then
                    local sub = dir .. "/" .. f
                    if lfs.attributes(sub, "mode") == "directory" then
                        subdirs[#subdirs + 1] = sub
                        walk(sub, depth + 1)
                    end
                end
            end
        end
        walk(root, 0)
        return snap, subdirs
    end

    local function _snapshot_differs(old, new)
        if type(old) ~= "table" then return true end
        for path, m in pairs(new) do
            if old[path] ~= m then return true end
        end
        for path in pairs(old) do
            if new[path] == nil then return true end
        end
        return false
    end

    local function _library_sort_signature(fc, path)
        local folder_collate, folder_reverse = "", ""
        local folder_sort = State.folder_sort
        if folder_sort and type(folder_sort.get) == "function" then
            local ok, override = pcall(folder_sort.get, path)
            if ok and type(override) == "table" then
                folder_collate = tostring(override.collate or "")
                folder_reverse = tostring(override.reverse == true)
            end
        end
        local filter = fc.show_filter or FileChooser.show_filter
        local show_hidden = fc.show_hidden
        if show_hidden == nil then show_hidden = FileChooser.show_hidden end
        return table.concat({
            tostring(G_reader_settings:readSetting("collate", "strcoll")),
            tostring(G_reader_settings:isTrue("collate_mixed")),
            tostring(G_reader_settings:isTrue("reverse_collate")),
            tostring(show_hidden),
            tostring(type(filter) == "table" and filter.status or filter),
            folder_collate,
            folder_reverse,
        }, "\31")
    end

    local function _library_layout_signature(fc)
        local dimen = fc.dimen or {}
        local inner = fc.inner_dimen or {}
        return table.concat({
            tostring(Screen:getWidth()), tostring(Screen:getHeight()),
            tostring(fc.display_mode_type or ""), tostring(fc.perpage or ""),
            tostring(fc.item_width or ""), tostring(fc.item_height or ""),
            tostring(dimen.w or ""), tostring(dimen.h or ""),
            tostring(inner.w or ""), tostring(inner.h or ""),
        }, "\31")
    end

    local function _library_retained_descriptor(fc, home_dir)
        return {
            path = fc.path,
            page = fc.page,
            item_table = fc.item_table,
            sort_signature = _library_sort_signature(fc, home_dir),
            layout_signature = _library_layout_signature(fc),
            root_mtime = lfs.attributes(home_dir, "modification"),
        }
    end

    local function _retained_library_valid(fc, retained, home_dir)
        return retained ~= nil
            and retained.path == home_dir
            and retained.item_table == fc.item_table
            and retained.page == fc.page
            and retained.sort_signature == _library_sort_signature(fc, home_dir)
            and retained.layout_signature == _library_layout_signature(fc)
            and retained.root_mtime == lfs.attributes(home_dir, "modification")
            -- Calibre can overwrite books without touching any folder timestamp.
            and not (type(fc._zen_item_table_calibre_changed) == "function"
                and fc:_zen_item_table_calibre_changed(home_dir))
    end

    ctx.materializeHiddenLibrary = function(fm, fc, home_dir, items, detail)
        local Home = get_shared("home")
        if FileManager.instance ~= fm or ctx.active_tab ~= "home"
                or fm.file_chooser ~= fc or fc._zen_needs_full_listing ~= true
                or fc.path ~= home_dir or fc._zen_idle_materialized_library
                or type(items) ~= "table" or type(fc.refreshPath) ~= "function"
                or not MemoryPolicy.canPrewarmGroups()
                or not (Home and type(Home.isActiveOnTop) == "function"
                    and Home.isActiveOnTop()) then
            return false
        end

        local started_at = now()
        fc.path_items = fc.path_items or {}
        fc.path_items[home_dir] = 1
        local original_set_dirty = UIManager.setDirty
        local suppressed_dirty = 0
        UIManager.setDirty = function()
            suppressed_dirty = suppressed_dirty + 1
        end
        local ok, error_message = pcall(fc.refreshPath, fc)
        UIManager.setDirty = original_set_dirty
        if not ok then
            logger.warn("Hidden Library page materialization failed:",
                tostring(error_message))
            return false
        end
        refreshLibraryStatusBar(fm)
        fc._zen_lib_mtime_snapshot, fc._zen_lib_mtime_subdirs =
            _build_dir_mtime_snapshot(home_dir, LIB_SNAPSHOT_DEPTH)
        fc._zen_lib_mtime_snapshot_at = now()
        local retained = _library_retained_descriptor(fc, home_dir)
        fc._zen_idle_materialized_library = retained
        fc._zen_home_retained_library = retained
        local folder_prewarm, folder_prewarm_detail = false, "unsupported"
        if type(fc._zen_start_hidden_folder_prewarm) == "function" then
            folder_prewarm, folder_prewarm_detail = fc:_zen_start_hidden_folder_prewarm(
                function()
                    return FileManager.instance == fm and fm.file_chooser == fc
                        and ctx.active_tab == "home" and fm.invisible == true
                        and fc._zen_hidden_home_startup == true
                        and Home.isActiveOnTop()
                end)
        end
        logger.measure("Hidden Library page materialized", (now() - started_at) * 1000,
            "cache=", tostring(type(detail) == "table" and detail.cache or "unknown"),
            "items=", tostring(#items),
            "page=", tostring(fc.page or 1),
            "folder_prewarm=", tostring(folder_prewarm == true),
            "folder_prewarm_detail=", tostring(folder_prewarm_detail),
            "suppressed_dirty=", suppressed_dirty,
            "listing_cache=", tostring(fc._zen_last_item_table_cache_result
                and fc._zen_last_item_table_cache_result.cache or "unknown"))
        return true
    end

    local function _refresh_library_path(fc, home_dir, invalidate_nested)
        if invalidate_nested and fc._zen_invalidate_item_table_path then
            fc:_zen_invalidate_item_table_path(home_dir)
        end
        fc.path_items[home_dir] = 1
        if fc.path == home_dir and type(fc.refreshPath) == "function" then
            fc:refreshPath()
        else
            fc:changeToPath(home_dir)
        end
    end

    local function _schedule_library_validation(fm, fc, home_dir, options)
        options = options or {}
        local transition_started_at = fm._zen_home_to_library_started_at
        local retained = options.retained
        local schedule = UIManager.tickAfterNext or UIManager.nextTick
        schedule(UIManager, function()
            if FileManager.instance ~= fm or ctx.active_tab ~= "books" or fc.path ~= home_dir then
                if fm._zen_home_to_library_started_at == transition_started_at then
                    fm._zen_home_to_library_started_at = nil
                end
                return
            end

            if transition_started_at then
                logger.measure("Home to Library first reveal",
                    (now() - transition_started_at) * 1000,
                    "mode=", options.mode or "current",
                    "cover_work_resumed=", tostring(options.cover_work_resumed == true))
            end

            local validation_started_at = now()
            local sort_changed = retained ~= nil
                and retained.sort_signature ~= _library_sort_signature(fc, home_dir)
            local tree_changed = retained ~= nil
                and retained.item_table ~= fc.item_table
            local baseline_missing = retained ~= nil
                and fc._zen_lib_mtime_snapshot == nil
            local root_changed = retained ~= nil
                and retained.root_mtime ~= lfs.attributes(home_dir, "modification")
            local show_flat_view = fc.show_flat_view
            if show_flat_view == nil then show_flat_view = FileChooser.show_flat_view end
            local validation_due = fc._zen_lib_mtime_snapshot == nil
                or fc._zen_lib_mtime_snapshot_at == nil
                or now() - fc._zen_lib_mtime_snapshot_at >= LIB_VALIDATION_INTERVAL_S
                or root_changed
                or show_flat_view == true
            local listing_changed = false
            local validation_mode = "cached"
            if validation_due then
                local root_mtime = lfs.attributes(home_dir, "modification")
                -- Root mtime untouched since the last scan: no folder was created, removed or renamed at any depth,
                -- so re-stat the known subdirs instead of re-listing the tree.
                local incremental = fc._zen_lib_mtime_subdirs ~= nil
                    and fc._zen_lib_mtime_snapshot ~= nil
                    and fc._zen_lib_mtime_snapshot[home_dir] == root_mtime
                local snapshot
                local subdirs
                if incremental then
                    snapshot = {}
                    for _i, sub in ipairs(fc._zen_lib_mtime_subdirs) do
                        local m = lfs.attributes(sub, "modification")
                        if m then snapshot[sub] = m end
                    end
                    snapshot[home_dir] = root_mtime
                    subdirs = fc._zen_lib_mtime_subdirs
                    validation_mode = "incremental"
                else
                    snapshot, subdirs = _build_dir_mtime_snapshot(
                        home_dir, LIB_SNAPSHOT_DEPTH)
                    validation_mode = "scan"
                end
                listing_changed = fc._zen_lib_mtime_snapshot ~= nil
                    and _snapshot_differs(fc._zen_lib_mtime_snapshot, snapshot)
                fc._zen_lib_mtime_snapshot = snapshot
                fc._zen_lib_mtime_subdirs = subdirs
                fc._zen_lib_mtime_snapshot_at = now()
            end
            local flat_config = zen_plugin.config and zen_plugin.config.browser_flat_view
            local warmed_items, warmed_detail
            if flat_config and flat_config.enabled and fc._zen_warm_item_table then
                warmed_items, warmed_detail = fc:_zen_warm_item_table(home_dir)
                listing_changed = listing_changed
                    or (warmed_items ~= nil and warmed_detail and warmed_detail.cache == "miss")
            end
            local refresh_needed = not options.already_refreshed
                and (sort_changed or tree_changed or listing_changed)

            if refresh_needed then
                refreshLibraryStatusBar(fm)
                _refresh_library_path(fc, home_dir, listing_changed and not warmed_items)
            end
            fc._zen_home_retained_library = nil

            if transition_started_at then
                local finished_at = now()
                logger.measure("Home to Library validation completed",
                    (finished_at - transition_started_at) * 1000,
                    "validation_ms=",
                    math.floor((finished_at - validation_started_at) * 1000 + 0.5),
                    "refreshed=", tostring(refresh_needed),
                    "sort_changed=", tostring(sort_changed),
                    "listing_changed=", tostring(listing_changed),
                    "baseline_missing=", tostring(baseline_missing),
                    "validation=", validation_mode,
                    "recursive_validation=",
                        validation_mode == "scan" and "scanned"
                            or validation_mode == "incremental" and "re-statted"
                            or "skipped")
                if fm._zen_home_to_library_started_at == transition_started_at then
                    fm._zen_home_to_library_started_at = nil
                end
            end
        end)
    end

    local function fileManagerIsHidden(fm, fc)
        local fm_parent = fm and fm.show_parent
        local fc_parent = fc and fc.show_parent
        return fm and fm.invisible == true
            or fc and fc.invisible == true
            or fm_parent and fm_parent.invisible == true
            or fc_parent and fc_parent.invisible == true
    end

    local function revealFileManager(fm, fc)
        local revealed = fileManagerIsHidden(fm, fc)
            or fm and fm._zen_hidden_home_startup == true
            or fc and fc._zen_hidden_home_startup == true
        local fm_parent = fm and fm.show_parent
        local fc_parent = fc and fc.show_parent
        local function reveal(widget)
            if widget then
                widget.invisible = nil
                widget._zen_hidden_home_startup = nil
            end
        end
        reveal(fm)
        reveal(fc)
        reveal(fm_parent)
        reveal(fc_parent)
        return revealed
    end


    ctx.scheduleHiddenLibraryWarm = scheduleHiddenLibraryWarm
    ctx.refreshSuppressedCoversNow = refreshSuppressedCoversNow
    ctx.refreshLibraryStatusBar = refreshLibraryStatusBar
    ctx.retainHomeBelowFileManager, ctx.LIB_SNAPSHOT_DEPTH = retainHomeBelowFileManager, LIB_SNAPSHOT_DEPTH
    ctx._build_dir_mtime_snapshot = _build_dir_mtime_snapshot
    ctx._library_retained_descriptor = _library_retained_descriptor
    ctx._retained_library_valid, ctx._refresh_library_path = _retained_library_valid, _refresh_library_path
    ctx._schedule_library_validation, ctx.fileManagerIsHidden = _schedule_library_validation, fileManagerIsHidden
    ctx.revealFileManager = revealFileManager
end
