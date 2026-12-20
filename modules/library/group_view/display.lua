-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Display mode and status row for every group menu, and the root group lists' items.
return function(ctx)
    local author_sort = require("common/books/author_sort")
    local book_status = require("common/books/book_status")
    local icons = require("common/ui/icons/inline_icon_map")
    local LanguageName = require("common/books/language_name")
    local StandalonePage = require("modules/library/pages/standalone_page")
    local title_sort = require("common/books/title_sort")
    local zen_utils = require("common/core/utils")
    local M, get_root_menu, get_display_mode = ctx.M, ctx.get_root_menu, ctx.get_display_mode
    local get_group_reverse, get_authors_collate, get_group_collate = ctx.get_group_reverse, ctx.get_authors_collate, ctx.get_group_collate

    -- Mirrors the file browser's CoverMenu/MosaicMenu/ListMenu onto menu; returns "mosaic", "list" or "classic".
    local function setup_display_mode(menu, is_group_view, tab_id, group_name)
        local ok_bim, BookInfoManager = pcall(require, "bookinfomanager")
        if not ok_bim then
            menu.display_mode_type = "classic"
            return "classic"
        end
        local display_mode
        if tab_id then
            display_mode = get_display_mode(tab_id, group_name, "list_image_meta")
        else
            display_mode = BookInfoManager:getSetting("filemanager_display_mode")
        end
        if is_group_view then
            menu._zen_group_view = true
        end

        if not display_mode then
            menu.display_mode_type = "classic"
            return "classic"
        end

        local ok_cm, CoverMenu = pcall(require, "covermenu")
        if not ok_cm then
            menu.display_mode_type = "classic"
            return "classic"
        end

        local display_mode_type = display_mode:gsub("_.*", "")  -- "mosaic" or "list"

        menu.updateItems   = CoverMenu.updateItems
        menu.onCloseWidget = rawget(menu, "onCloseWidget") or CoverMenu.onCloseWidget

        menu.nb_cols_portrait  = BookInfoManager:getSetting("nb_cols_portrait")  or 3
        menu.nb_rows_portrait  = BookInfoManager:getSetting("nb_rows_portrait")  or 3
        menu.nb_cols_landscape = BookInfoManager:getSetting("nb_cols_landscape") or 4
        menu.nb_rows_landscape = BookInfoManager:getSetting("nb_rows_landscape") or 2
        menu.files_per_page    = require("common/books/cover_utils").getFilesPerPage()
        menu.display_mode_type = display_mode_type

        if display_mode_type == "mosaic" then
            local ok_mm, MosaicMenu = pcall(require, "mosaicmenu")
            if not ok_mm then return false end
            menu._recalculateDimen    = MosaicMenu._recalculateDimen
            menu._updateItemsBuildUI  = MosaicMenu._updateItemsBuildUI
            menu._do_cover_images     = display_mode ~= "mosaic_text"
            menu._do_center_partial_rows = false
            menu._do_hint_opened      = false
        elseif display_mode_type == "list" then
            local ok_lm, ListMenu = pcall(require, "listmenu")
            if not ok_lm then return false end
            menu._recalculateDimen    = ListMenu._recalculateDimen
            menu._updateItemsBuildUI  = ListMenu._updateItemsBuildUI
            menu._do_cover_images     = display_mode ~= "list_only_meta"
            menu._do_filename_only    = display_mode == "list_image_filename"
        end

        -- Provide proper getBookInfo for badge support
        if not menu.getBookInfo then
            if is_group_view then
                menu.getBookInfo = function() return {} end
            else
                -- Return reading status (percent_finished, status, been_opened) from sidecar.
                -- Called as menu.getBookInfo(filepath) — dot syntax, ONE arg only.
                menu.getBookInfo = function(file_path)
                    if not file_path then return {} end
                    -- Cached status lookup shares its sidecar with the page count.
                    local data = book_status.getFileStatusData(file_path)
                    local pages = zen_utils.getStablePageCount(file_path, nil, {
                        doc_settings = data.doc_settings,
                        sidecar_checked = data.sidecar_checked,
                        book_info = data.book_info,
                        book_info_checked = data.book_info ~= nil or data.doc_settings ~= nil,
                    })
                    if not data.doc_settings then return { pages = pages } end
                    return {
                        been_opened      = true,
                        percent_finished = data.percent_finished,
                        status           = data.status,
                        pages            = pages,
                    }
                end
            end
        end
        if not menu.resetBookInfoCache then
            menu.resetBookInfoCache = function() end
        end

        return display_mode_type
    end

    M.setupDisplayMode = setup_display_mode

    -- Suppresses the back arrow, injects the status bar row, sets the display mode. back_callback: optional,
    -- for the status bar back chevron.
    local function clean_nav(menu, tab_label, back_callback)
        if not menu then return end

        menu._do_center_partial_rows = false
        StandalonePage.hide_page_arrow(menu)
        StandalonePage.suppress_page_info_tap(menu)

        local createStatusRow = ctx.zen_shared and ctx.zen_shared.createStatusRow
        local createStatusRowCB = ctx.zen_shared and ctx.zen_shared.createStatusRowCustomBack
        local repaintTitleBar = ctx.zen_shared and ctx.zen_shared.repaintTitleBar
        StandalonePage.apply_status_row(menu, {
            createStatusRow = createStatusRow,
            createStatusRowCustomBack = createStatusRowCB,
            repaintTitleBar = repaintTitleBar,
            label = tab_label,
            back_callback = back_callback,
        })
    end

    local function group_empty_message(data_type)
        local _ = require("gettext")
        return ({
            authors = _("No books with author metadata found"),
            series = _("No books with series metadata found"),
            languages = _("No books with language metadata found"),
            tags = _("No books with tags metadata found"),
            to_be_read = _("No TBR books found"),
        })[data_type] or _("No books found")
    end

    local function build_group_item_table(groups, data_type)
        local empty_message = group_empty_message(data_type)
        local items = {}
        for _i, group in ipairs(groups) do
            local files
            if data_type == "authors" or data_type == "languages" or data_type == "tags" then
                files = group.files
            else
                -- series items: extract file paths in order
                files = {}
                for _j, item in ipairs(group.items) do
                    table.insert(files, item.file)
                end
            end
            local display = group.author or group.series or group.language or group.tag or "?"
            if data_type == "languages" then display = LanguageName.get(display) end
            display = tostring(display):gsub("\n", ", ")
            local count = #files
            table.insert(items, {
                text        = display,
                mandatory   = tostring(count) .. " " .. icons.file_count,
                _zen_files  = files,
                _zen_type   = data_type,
                _zen_author = group.author,
                _zen_group  = (data_type == "series") and group or nil,
            })
        end

        if #items > 1 then
            if data_type == "authors" then
                local collate = get_authors_collate()
                if collate == "count" then
                    local compare = author_sort.comparator("authors")
                    table.sort(items, function(a, b)
                        return author_sort.countLess(#a._zen_files, #b._zen_files,
                            function() return compare(a._zen_author, b._zen_author) end)
                    end)
                else
                    local compare = author_sort.comparator(collate)
                    table.sort(items, function(a, b)
                        return compare(a._zen_author, b._zen_author)
                    end)
                end
            elseif data_type == "series" or data_type == "languages" or data_type == "tags" then
                local collate = get_group_collate(data_type)
                local compare = title_sort.comparator(collate == "title_natural")
                table.sort(items, function(a, b)
                    if collate == "count" then
                        return author_sort.countLess(#a._zen_files, #b._zen_files,
                            function() return compare(a.text, b.text) end)
                    end
                    return compare(a.text, b.text)
                end)
            end
        end
        if #items == 0 then
            table.insert(items, {
                text                    = empty_message,
                dim                     = true,
                callback                = function() end,
                _zen_empty_placeholder  = true,
            })
        end

        if (data_type == "authors" or data_type == "series"
                or data_type == "languages" or data_type == "tags")
                and get_group_reverse(data_type) and #items > 0 then
            -- Reverse the array (skip the placeholder)
            if items[1].text ~= empty_message then
                local reversed = {}
                for i = #items, 1, -1 do
                    table.insert(reversed, items[i])
                end
                items = reversed
            end
        end

        return items
    end

    local group_getters = {
        authors = "getGroupedByAuthor",
        series = "getGroupedBySeries",
        languages = "getGroupedByLanguage",
        tags = "getGroupedByTags",
    }

    local function rebuild_root_menu(tab_id, menu)
        if not menu then return end
        local db = require("common/data/db_bookinfo")
        menu.item_table = build_group_item_table(db[group_getters[tab_id]](), tab_id)
        menu:updateItems()
    end

    local function any_root_open()
        return (ctx.authors_menu or ctx.series_menu or ctx.languages_menu or ctx.tags_menu) ~= nil
    end

    local function rebuild_open_roots()
        for tab_id in pairs(group_getters) do
            rebuild_root_menu(tab_id, get_root_menu(tab_id))
        end
    end

    ctx.setup_display_mode, ctx.clean_nav, ctx.group_empty_message = setup_display_mode, clean_nav, group_empty_message
    ctx.build_group_item_table, ctx.group_getters, ctx.rebuild_root_menu = build_group_item_table, group_getters, rebuild_root_menu
    ctx.any_root_open, ctx.rebuild_open_roots = any_root_open, rebuild_open_roots
end
