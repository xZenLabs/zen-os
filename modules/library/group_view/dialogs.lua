-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Display mode and sort dialogs, and how a group's books are sorted and filtered.
return function(ctx)
    local author_sort = require("common/books/author_sort")
    local book_status = require("common/books/book_status")
    local HistoryIndex = require("modules/library/sorting/history_index")
    local icons = require("common/ui/icons/inline_icon_map")
    local apply_button_group_font = require("common/ui/library_button_font")
    local submenu_arrow = icons.arrow_right
    local paths = require("common/core/paths")
    local title_sort = require("common/books/title_sort")
    local key_cache = require("common/data/sort_key_cache")
    local get_root_menu, load_zen_config, get_display_mode = ctx.get_root_menu, ctx.load_zen_config, ctx.get_display_mode
    local set_display_mode, get_detail_collate, set_detail_collate = ctx.set_display_mode, ctx.get_detail_collate, ctx.set_detail_collate
    local get_group_reverse, set_group_reverse, get_authors_collate = ctx.get_group_reverse, ctx.set_group_reverse, ctx.get_authors_collate
    local set_authors_collate, get_group_collate, set_group_collate = ctx.set_authors_collate, ctx.get_group_collate, ctx.set_group_collate
    local get_tags_global_collate, is_tags_global_reverse, get_detail_reverse = ctx.get_tags_global_collate, ctx.is_tags_global_reverse, ctx.get_detail_reverse
    local set_detail_reverse, should_show_up_folder, setup_display_mode = ctx.set_detail_reverse, ctx.should_show_up_folder, ctx.setup_display_mode
    local rebuild_root_menu = ctx.rebuild_root_menu

    -- menu: optional, refreshed after a mode change.
    local function showDisplayModeDialog(menu, tab_id, group_name)
        local _ = require("gettext")
        local ButtonDialog = require("ui/widget/buttondialog")
        local UIManager = require("ui/uimanager")

        local ok_fm, FM = pcall(require, "apps/filemanager/filemanager")
        local fm = ok_fm and FM and FM.instance
        local ok_bim, bim = pcall(require, "bookinfomanager")
        local cur_mode
        if tab_id then
            cur_mode = get_display_mode(tab_id, group_name, "list_image_meta")
        elseif ok_bim and bim then
            local ok3, m = pcall(function()
                return bim:getSetting("filemanager_display_mode")
            end)
            if ok3 then cur_mode = m end
        end

        local function apply_mode(mode)
            if tab_id then
                set_display_mode(tab_id, group_name, mode)
            else
                -- Use FM:onSetDisplayMode to update CoverBrowser state and save to BIM.
                local via_fm = false
                if fm and type(fm.onSetDisplayMode) == "function" then
                    via_fm = pcall(fm.onSetDisplayMode, fm, mode)
                end
                if not via_fm and ok_bim and bim then
                    pcall(bim.saveSetting, bim, "filemanager_display_mode", mode)
                end
            end

            -- Rebuild in-place: swap methods for the new mode, then redraw once.
            local function _rebuild_menu(m, is_group, t_id, detail_group)
                local new_mode_type = setup_display_mode(m, is_group, t_id, detail_group)
                if new_mode_type ~= "mosaic" and new_mode_type ~= "list" then
                    -- Classic mode: restore base Menu methods
                    local Menu_class = require("ui/widget/menu")
                    m.updateItems         = Menu_class.updateItems
                    m._updateItemsBuildUI = nil
                    m._recalculateDimen   = nil
                    m.display_mode_type   = nil
                end
                m:updateItems()
            end
            if menu and (not group_name or menu._zen_group_name == group_name) then
                _rebuild_menu(menu, menu._zen_group_view or false, tab_id, group_name)
            end
            -- Rebuild an open root menu when the change came from elsewhere.
            if tab_id and not group_name then
                local root_menu = get_root_menu(tab_id)
                if root_menu and root_menu ~= menu then
                    _rebuild_menu(root_menu, true, tab_id)
                end
            end
        end

        local view_dialog
        local function viewBtn(label, icon, mode)
            local active = cur_mode == mode
            return {{
                text     = icon .. "  " .. label .. (active and "  " .. icons.check or ""),
                align    = "left",
                enabled  = not active,
                callback = function()
                    UIManager:close(view_dialog)
                    apply_mode(mode)
                end,
            }}
        end

        view_dialog = ButtonDialog:new{
            title       = _("Display mode"),
            title_align = "center",
            buttons     = apply_button_group_font({
                viewBtn(_("Mosaic"),          icons.view_mosaic, "mosaic_image"),
                viewBtn(_("List (detailed)"), icons.view_list, "list_image_meta"),
                viewBtn(_("List (basic)"),    icons.view_basic, "list_image_filename"),
            }),
        }
        UIManager:show(view_dialog)
    end


    -- tab_id: authors, series, languages or tags; menu is refreshed after a sort change.
    local function showGroupSortDialog(tab_id, menu)
        local _ = require("gettext")
        local ButtonDialog = require("ui/widget/buttondialog")
        local UIManager = require("ui/uimanager")
        local ok_fm, FM = pcall(require, "apps/filemanager/filemanager")
        local fm = ok_fm and FM and FM.instance
        if not fm then return end

        local title = tab_id == "authors" and _("Sort authors")
            or tab_id == "languages" and _("Sort languages")
            or tab_id == "tags" and _("Tags") or _("Sort series")

        local function rebuild() rebuild_root_menu(tab_id, menu) end

        if tab_id == "authors" then
            local current = get_authors_collate()
            local current_reverse = get_group_reverse(tab_id)
            local sort_dialog
            local buttons = author_sort.modeButtons(current, _, function(collate)
                UIManager:close(sort_dialog)
                set_authors_collate(collate)
                rebuild()
            end)
            buttons[#buttons + 1] = {{
                text = icons.sort .. "  " .. _("Order") .. "  " .. submenu_arrow,
                align = "left",
                callback = function()
                    UIManager:close(sort_dialog)
                    fm.file_chooser:showSortOrderDialog({
                        title = title,
                        current_reverse = current_reverse,
                        on_select = function(reverse)
                            set_group_reverse(tab_id, reverse)
                            rebuild()
                        end,
                    })
                end,
            }}
            sort_dialog = ButtonDialog:new{
                title = title,
                title_align = "center",
                buttons = apply_button_group_font(buttons),
            }
            UIManager:show(sort_dialog)
            return
        end

        local current = get_group_collate(tab_id)
        local current_reverse = get_group_reverse(tab_id)
        local sort_dialog
        local buttons = {}
        local options = {
            { key = "title", text = icons.font .. "  " .. _("Title") },
            { key = "title_natural", text = icons.title .. "  " .. _("Title natural") },
            { key = "count", text = icons.sort_numeric .. "  " .. _("Book count") },
        }
        for _i, option in ipairs(options) do
            local active = current == option.key
            buttons[#buttons + 1] = {{
                text = option.text .. (active and "  " .. icons.check or ""),
                align = "left",
                enabled = not active,
                callback = function()
                    UIManager:close(sort_dialog)
                    set_group_collate(tab_id, option.key)
                    rebuild()
                end,
            }}
        end
        buttons[#buttons + 1] = {{
            text = icons.sort .. "  " .. _("Order") .. "  " .. submenu_arrow,
            align = "left",
            callback = function()
                UIManager:close(sort_dialog)
                fm.file_chooser:showSortOrderDialog({
                    title = title,
                    current_reverse = current_reverse,
                    on_select = function(reverse)
                        set_group_reverse(tab_id, reverse)
                        rebuild()
                    end,
                })
            end,
        }}
        sort_dialog = ButtonDialog:new{
            title = title,
            title_align = "center",
            buttons = apply_button_group_font(buttons),
        }
        UIManager:show(sort_dialog)
    end

    local function sortDetailFiles(files, collate, reverse)
        if not files or #files == 0 then return files end

        -- Batch-load the metadata for the whole library with one cached query
        -- (db_bookinfo.getLightMetadata) instead of issuing one SQL statement per
        -- file via BookInfoManager:getBookInfo.
        local meta_map
        if collate == "title" or collate == "title_natural"
            or collate == "series_index" or collate == "series" then
            meta_map = require("common/data/db_bookinfo").getLightMetadata()
        end

        local items = {}
        local normalize_path = paths.normPath
        local history = collate == "access" and HistoryIndex.load(normalize_path) or nil
        for _i, fpath in ipairs(files) do
            local meta = meta_map and (meta_map[fpath] or meta_map[normalize_path(fpath)])
            local sort_key

            if collate == "title" or collate == "title_natural" then
                sort_key = (meta and meta.title) or fpath:match("([^/]+)$") or fpath
            elseif collate == "series_index" then
                -- Numeric; books without an index sort last.
                sort_key = (meta and tonumber(meta.series_index)) or math.huge
            elseif collate == "series" then
                sort_key = (meta and meta.series) or ""
            elseif collate == "access" then
                local lfs = require("libs/libkoreader-lfs")
                sort_key = HistoryIndex.fileTime(history, fpath, normalize_path)
                    or lfs.attributes(fpath, "access") or 0
            else
                sort_key = fpath:match("([^/]+)$") or fpath
            end

            table.insert(items, { path = fpath, key = sort_key,
                doc_props = collate == "title_natural" and { display_title = sort_key } or nil })
        end

        if collate ~= "title_natural" then
            local title_key = key_cache(title_sort.sortKey)
            table.sort(items, function(a, b)
                if collate == "series_index" or collate == "access" then
                    -- Numeric comparison; for access higher = more recent so invert.
                    local a_n = type(a.key) == "number" and a.key or 0
                    local b_n = type(b.key) == "number" and b.key or 0
                    if collate == "access" then
                        if reverse then return a_n < b_n else return a_n > b_n end
                    else
                        if reverse then return a_n > b_n else return a_n < b_n end
                    end
                else
                    local a_key = collate == "title" and title_key(a.key) or tostring(a.key)
                    local b_key = collate == "title" and title_key(b.key) or tostring(b.key)
                    local a_lower = a_key:lower()
                    local b_lower = b_key:lower()
                    if reverse then return a_lower > b_lower else return a_lower < b_lower end
                end
            end)
        else
            local BookList = require("ui/widget/booklist")
            local sort_func = BookList.collates.title_natural.init_sort_func()

            table.sort(items, function(a, b)
                local first, second = a, b
                if reverse then first, second = second, first end
                return sort_func(first, second)
            end)
        end

        local sorted = {}
        for _i, item in ipairs(items) do
            table.insert(sorted, item.path)
        end

        return sorted
    end

    local function group_series_book_items(items, tab_id)
        local cfg = (tab_id == "tags" or tab_id == "authors") and load_zen_config()
        if not (cfg and cfg.features and cfg.features.automatic_series_grouping ~= false) then
            return items
        end
        local file_paths, by_path = {}, {}
        for _i, item in ipairs(items) do
            file_paths[#file_paths + 1] = item.path
            by_path[item.path] = item
        end
        local db = require("common/data/db_bookinfo")
        local grouped = db.groupPathsBySeries(file_paths, db.getLightMetadata(), tab_id == "authors")
        local result = {}
        for _i, entry in ipairs(grouped) do
            if type(entry) == "table" then
                result[#result + 1] = {
                    text = entry.series,
                    mandatory = tostring(#entry.files) .. " " .. icons.file_count,
                    _zen_files = entry.files,
                    is_series_group = true,
                }
            else
                result[#result + 1] = by_path[entry]
            end
        end
        return result
    end

    -- Status-scoped tabs already define their own filter.
    local function apply_status_filter(files, tab_id)
        if tab_id == "status" or tab_id == "to_be_read" then return files end
        local ok_fc, FileChooser = pcall(require, "ui/widget/filechooser")
        if not ok_fc then return files end
        local status_filter = FileChooser.show_filter and FileChooser.show_filter.status
        if not status_filter then return files end
        local filtered = {}
        local get_status = book_status.getDisplayStatusFromFile
            or book_status.getEffectiveStatusFromFile
        for _i, fpath in ipairs(files) do
            local display_status = get_status(fpath)
            if status_filter[display_status] then
                table.insert(filtered, fpath)
            end
        end
        return filtered
    end

    local function showDetailSortDialog(group_name, tab_id, menu, files, reload_files)
        local _ = require("gettext")
        local ButtonDialog = require("ui/widget/buttondialog")
        local UIManager = require("ui/uimanager")

        local default_collate
        if tab_id == "series" then
            default_collate = "series_index"
        elseif tab_id == "tags" then
            default_collate = get_tags_global_collate()
        else
            default_collate = "title"
        end
        local cur_collate = get_detail_collate(tab_id, group_name, default_collate)
        local reverse_fallback = tab_id == "tags" and is_tags_global_reverse() or false
        local cur_reverse = get_detail_reverse(tab_id, group_name, reverse_fallback)

        local SORT_OPTIONS = {
            { key = "series_index",  text = icons.series .. "  " .. _("Series number") },
            { key = "title",         text = icons.font .. "  " .. _("Title") },
            { key = "title_natural", text = icons.title .. "  " .. _("Title natural") },
            { key = "strcoll",       text = icons.filename .. "  " .. _("Filename") },
            { key = "access",        text = icons.calendar .. "  " .. _("Recently read") },
        }

        local function rebuildMenu(collate, reverse)
            if not (menu and files) then return end

            local sorted_files = reload_files and reload_files(collate, reverse)
                or sortDetailFiles(files, collate, reverse)
            sorted_files = apply_status_filter(sorted_files, tab_id)

            local lfs_mod  = require("libs/libkoreader-lfs")
            local util_mod = require("util")
            local book_items = {}
            for _i, fpath in ipairs(sorted_files) do
                local fname = fpath:match("([^/]+)$") or fpath
                local display = fname:gsub("%.[^%.]+$", "")
                local attr = lfs_mod.attributes(fpath)

                table.insert(book_items, {
                    text      = display,
                    path      = fpath,
                    filepath  = fpath,
                    is_file   = true,
                    mandatory = attr and util_mod.getFriendlySize(attr.size or 0) or "",
                })
            end

            book_items = group_series_book_items(book_items, tab_id)
            if should_show_up_folder() then
                table.insert(book_items, 1, { text = "\u{2B06} ..", is_go_up = true, mandatory = "" })
            end

            menu.item_table = book_items
            menu:updateItems()
        end

        local sort_dialog
        local sort_buttons = {}

        for _i, opt in ipairs(SORT_OPTIONS) do
            local is_active = cur_collate == opt.key
            table.insert(sort_buttons, {{
                text     = opt.text .. (is_active and "  " .. icons.check or ""),
                align    = "left",
                enabled  = not is_active,
                callback = function()
                    set_detail_collate(tab_id, group_name, opt.key)
                    UIManager:close(sort_dialog)
                    rebuildMenu(opt.key, cur_reverse)
                end,
            }})
        end

        -- Order submenu
        table.insert(sort_buttons, {{
            text     = icons.sort .. "  " .. _("Order") .. "  " .. submenu_arrow,
            align    = "left",
            callback = function()
                UIManager:close(sort_dialog)
                local order_dialog
                local order_buttons = {
                    {{
                        text     = icons.sort_asc .. "  " .. _("Ascending") .. (not cur_reverse and "  " .. icons.check or ""),
                        align    = "left",
                        enabled  = cur_reverse,
                        callback = function()
                            set_detail_reverse(tab_id, group_name, false)
                            UIManager:close(order_dialog)
                            rebuildMenu(cur_collate, false)
                        end,
                    }},
                    {{
                        text     = icons.sort_desc .. "  " .. _("Descending") .. (cur_reverse and "  " .. icons.check or ""),
                        align    = "left",
                        enabled  = not cur_reverse,
                        callback = function()
                            set_detail_reverse(tab_id, group_name, true)
                            UIManager:close(order_dialog)
                            rebuildMenu(cur_collate, true)
                        end,
                    }},
                }
                if tab_id == "to_be_read" then
                    order_buttons[#order_buttons + 1] = {{
                        text = icons.sort .. "  " .. _("Order TBR"),
                        align = "left",
                        callback = function()
                            UIManager:close(order_dialog)
                            require("common/books/tbr_index").showOrder({ plugin = ctx.zen_plugin })
                        end,
                    }}
                end
                order_dialog = ButtonDialog:new{
                    title       = _("Sort order"),
                    title_align = "center",
                    buttons     = apply_button_group_font(order_buttons),
                }
                UIManager:show(order_dialog)
            end,
        }})

        sort_dialog = ButtonDialog:new{
            title       = _("Sort books by"),
            title_align = "center",
            buttons     = apply_button_group_font(sort_buttons),
        }
        UIManager:show(sort_dialog)
    end

    ctx.showDisplayModeDialog, ctx.showGroupSortDialog, ctx.sortDetailFiles = showDisplayModeDialog, showGroupSortDialog, sortDetailFiles
    ctx.group_series_book_items, ctx.apply_status_filter, ctx.showDetailSortDialog = group_series_book_items, apply_status_filter, showDetailSortDialog
end
