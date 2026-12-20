-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Folder rows: display mode, sort and status filter submenus.
return function(ctx)
    local State = require("common/core/state")
    local FileChooser = require("ui/widget/filechooser")
    local UIManager = require("ui/uimanager")
    local _ = require("gettext")
    local icons = require("common/ui/icons/inline_icon_map")
    local submenu_arrow = icons.arrow_right
    local apply_button_group_font = ctx.apply_button_group_font
    local new_context_menu_dialog, self_fc, item = ctx.new_context_menu_dialog, ctx.self_fc, ctx.item
    local is_current_view, is_file = ctx.is_current_view, ctx.is_file
    local is_not_parent_folder, is_primary_home = ctx.is_not_parent_folder, ctx.is_primary_home
    local is_virtual_folder, buttons, close_dialog = ctx.is_virtual_folder, ctx.buttons, ctx.close_dialog
    local refresh, refresh_after_sort_change = ctx.refresh, ctx.refresh_after_sort_change

    if is_virtual_folder or (not is_file and is_not_parent_folder) then
        local function showViewSubmenu()
            close_dialog()
            local ok_fm, FM = pcall(require, "apps/filemanager/filemanager")
            local fm = ok_fm and FM and FM.instance
            local ok_bim, bim = pcall(require, "bookinfomanager")
            local fdm_api = State.folder_display_mode
            local ffiUtil_view = require("ffi/util")
            local display_folder = (is_virtual_folder and item._zen_sort_key) or ctx.file
            local real_folder = ffiUtil_view.realpath(display_folder) or display_folder
            local folder_override = (not is_primary_home) and fdm_api
                and fdm_api.get(real_folder) or nil
            local cur_mode
            if folder_override then
                cur_mode = folder_override
            elseif is_virtual_folder and fdm_api
                    and type(fdm_api.current) == "function" then
                cur_mode = fdm_api.current()
            end
            if not cur_mode and ok_bim and bim then
                local ok3, m = pcall(function()
                    return bim:getSetting("filemanager_display_mode")
                end)
                if ok3 then cur_mode = m end
            end
            local function apply_mode(mode)
                if not is_primary_home and fdm_api then
                    fdm_api.set(real_folder, mode)
                    -- Only re-render the live view when the override is for
                    -- the folder currently open. Holding a sub-folder from
                    -- its parent stores the override; it applies on entry.
                    if is_current_view and type(fdm_api.apply) == "function" then
                        fdm_api.apply(real_folder)
                        refresh()
                    end
                elseif fm and type(fm.onSetDisplayMode) == "function" then
                    pcall(fm.onSetDisplayMode, fm, mode)
                elseif ok_bim and bim then
                    pcall(bim.saveSetting, bim, "filemanager_display_mode", mode)
                end
            end
            local view_dialog
            local function viewBtn(label, icon, mode)
                local active = cur_mode == mode
                return {{
                    text = icon .. "  " .. label .. (active and "  " .. icons.check or ""),
                    align = "left",
                    enabled = not active,
                    callback = function()
                        UIManager:close(view_dialog)
                        apply_mode(mode)
                    end,
                }}
            end
            view_dialog = new_context_menu_dialog{
                title = _("Display mode"),
                title_align = "center",
                buttons = apply_button_group_font({
                    viewBtn(_("Mosaic"), icons.view_mosaic, "mosaic_image"),
                    viewBtn(_("List (detailed)"), icons.view_list, "list_image_meta"),
                    viewBtn(_("List (basic)"), icons.view_basic, "list_image_filename"),
                }),
            }
            UIManager:show(view_dialog)
        end

        table.insert(buttons, {
            {
                text = icons.display .. "  " .. _("Display") .. "  " .. submenu_arrow,
                align = "left",
                callback = showViewSubmenu,
            },
        })
    end

    if not is_file and is_not_parent_folder then
        local SORT_OPTIONS = {
            { key = "title", text = icons.font .. "  " .. _("Title") },
            { key = "title_natural", text = icons.title .. "  " .. _("Title natural") },
            { key = "strcoll", text = icons.filename .. "  " .. _("Filename") },
            { key = "authors", text = icons.authors .. "  " .. _("Authors") .. ": " .. _("First name") },
            { key = "authors_last", text = icons.authors .. "  " .. _("Authors") .. ": " .. _("Last name") },
            { key = "series", text = icons.series .. "  " .. _("Series") },
            { key = "access", text = icons.history .. "  " .. _("Recently read") },
            { key = "date_added", text = icons.calendar .. "  " .. _("Date added") },
            -- KOReader's percent_natural: in progress (highest first), on hold, unopened, finished.
            { key = "percent_natural", text = icons.reading .. "  " .. _("Progress") },
        }

        if is_primary_home then
            local g_sort = rawget(_G, "G_reader_settings")
            if g_sort then
                table.insert(buttons, {
                    {
                        text = icons.sort .. "  " .. _("Sort library") .. "  " .. submenu_arrow,
                        align = "left",
                        callback = function()
                            close_dialog()
                            local sort_dialog
                            local sort_buttons = {}
                            local cur = g_sort:readSetting("collate", "strcoll")
                            local cur_reverse = g_sort:isTrue("reverse_collate")
                            for _i, opt in ipairs(SORT_OPTIONS) do
                                local is_active = cur == opt.key
                                table.insert(sort_buttons, {{
                                    text = opt.text .. (is_active and "  " .. icons.check or ""),
                                    align = "left",
                                    enabled = not is_active,
                                    callback = function()
                                        g_sort:saveSetting("collate", opt.key)
                                        UIManager:close(sort_dialog)
                                        refresh_after_sort_change()
                                    end,
                                }})
                            end
                            table.insert(sort_buttons, {{
                                text = icons.sort .. "  " .. _("Order") .. "  " .. submenu_arrow,
                                align = "left",
                                callback = function()
                                    UIManager:close(sort_dialog)
                                    self_fc:showSortOrderDialog({
                                        current_reverse = cur_reverse,
                                        on_select = function(reverse)
                                            if reverse then
                                                g_sort:saveSetting("reverse_collate", true)
                                            else
                                                g_sort:delSetting("reverse_collate")
                                            end
                                            refresh_after_sort_change()
                                        end,
                                    })
                                end,
                            }})
                            sort_dialog = new_context_menu_dialog{
                                title = _("Sort library by"),
                                title_align = "center",
                                buttons = apply_button_group_font(sort_buttons),
                            }
                            UIManager:show(sort_dialog)
                        end,
                    },
                })
            end
        else
            local fsd_api = State.folder_sort
            if fsd_api then
                local ffiUtil_fsd = require("ffi/util")
                local real_folder = (is_virtual_folder and item._zen_sort_key)
                    or ffiUtil_fsd.realpath(ctx.file)
                    or ctx.file

                table.insert(buttons, {
                    {
                        text = icons.sort .. "  " .. _("Sort folder") .. "  " .. submenu_arrow,
                        align = "left",
                        callback = function()
                            close_dialog()
                            local sort_dialog
                            local sort_buttons = {}
                            local current_override = fsd_api.get(real_folder)
                            local cur_collate = current_override and current_override.collate
                            local cur_reverse = current_override and current_override.reverse or false
                            for _i, opt in ipairs(SORT_OPTIONS) do
                                local is_active = cur_collate == opt.key
                                table.insert(sort_buttons, {{
                                    text = opt.text .. (is_active and "  " .. icons.check or ""),
                                    align = "left",
                                    enabled = not is_active,
                                    callback = function()
                                        fsd_api.set(real_folder, opt.key, cur_reverse)
                                        UIManager:close(sort_dialog)
                                        refresh_after_sort_change(real_folder)
                                    end,
                                }})
                            end
                            table.insert(sort_buttons, {{
                                text = icons.sort .. "  " .. _("Order") .. "  " .. submenu_arrow,
                                align = "left",
                                callback = function()
                                    UIManager:close(sort_dialog)
                                    self_fc:showSortOrderDialog({
                                        current_reverse = cur_reverse,
                                        on_select = function(reverse)
                                            if cur_collate then
                                                fsd_api.set(real_folder, cur_collate, reverse)
                                                refresh_after_sort_change(real_folder)
                                            end
                                        end,
                                    })
                                end,
                            }})
                            if current_override then
                                table.insert(sort_buttons, {})
                                table.insert(sort_buttons, {{
                                    text = icons.clear .. "  " .. _("Clear"),
                                    align = "left",
                                    callback = function()
                                        fsd_api.clear(real_folder)
                                        UIManager:close(sort_dialog)
                                        refresh_after_sort_change(real_folder)
                                    end,
                                }})
                            end
                            sort_dialog = new_context_menu_dialog{
                                title = _("Sort folder by"),
                                title_align = "center",
                                buttons = apply_button_group_font(sort_buttons),
                            }
                            UIManager:show(sort_dialog)
                        end,
                    },
                })
            end
        end
    end

    if item._is_current_dir then
        local function showFilterDialog()
            local cur_st = FileChooser.show_filter and FileChooser.show_filter.status
            local is_all = cur_st == nil
            local filter_dialog

            local function setFilter(new_status)
                FileChooser.show_filter.status = new_status
                local gs = rawget(_G, "G_reader_settings")
                if gs then
                    gs:saveSetting("show_filter", FileChooser.show_filter)
                    pcall(gs.flush, gs)
                end
                self_fc:refreshPath()
            end

            local STATUS_OPTS = {
                { key = "new", icon = icons.status, label = _("Unread") },
                { key = "reading", icon = icons.reading, label = _("Reading") },
                { key = "tbr", icon = icons.tbr, label = _("To Be Read") },
                { key = "abandoned", icon = icons.on_hold, label = _("On hold") },
                { key = "complete", icon = icons.finished, label = _("Finished") },
            }

            local fbts = {}
            table.insert(fbts, {{
                text = _("All") .. (is_all and "  " .. icons.check or ""),
                align = "left",
                enabled = not is_all,
                callback = function()
                    UIManager:close(filter_dialog)
                    setFilter(nil)
                end,
            }})
            for _i, st in ipairs(STATUS_OPTS) do
                local is_active = cur_st and cur_st[st.key] == true
                table.insert(fbts, {{
                    text = st.icon .. "  " .. st.label .. (is_active and "  " .. icons.check or ""),
                    align = "left",
                    callback = function()
                        UIManager:close(filter_dialog)
                        local new_st = {}
                        if cur_st then
                            for k, v in pairs(cur_st) do new_st[k] = v end
                        end
                        if new_st[st.key] then
                            new_st[st.key] = nil
                        else
                            new_st[st.key] = true
                        end
                        local n = 0
                        for _k, v in pairs(new_st) do if v then n = n + 1 end end
                        if n == 0 or n == #STATUS_OPTS then setFilter(nil)
                        else setFilter(new_st) end
                        UIManager:nextTick(showFilterDialog)
                    end,
                }})
            end

            filter_dialog = new_context_menu_dialog{
                title = _("Filter by status"),
                title_align = "center",
                buttons = apply_button_group_font(fbts),
            }
            UIManager:show(filter_dialog)
        end

        local n_active = 0
        if FileChooser.show_filter and FileChooser.show_filter.status then
            for _k, v in pairs(FileChooser.show_filter.status) do
                if v then n_active = n_active + 1 end
            end
        end
        table.insert(buttons, {
            {
                text = icons.filter .. "  " .. _("Filter")
                    .. (n_active > 0 and " (" .. n_active .. ")" or "")
                    .. "  " .. submenu_arrow,
                align = "left",
                callback = function()
                    close_dialog()
                    UIManager:nextTick(showFilterDialog)
                end,
            },
        })
    end
end
