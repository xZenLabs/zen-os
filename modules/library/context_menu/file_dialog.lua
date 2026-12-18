-- Long-press file/folder dialog for context_menu.lua; loaded on first hold
-- so its ~2k lines aren't compiled at boot.
local State = require("common/core/state")
return function(ctx, self_fc, item)
    local BD           = require("ui/bidi")
    local Blitbuffer   = require("ffi/blitbuffer")
    local CenterContainer = require("ui/widget/container/centercontainer")
    local ConfigManager = require("config/manager")
    local Cover        = require("common/books/cover_utils")
    local Device       = require("device")
    local FileChooser  = require("ui/widget/filechooser")
    local FileManager  = require("apps/filemanager/filemanager")
    local FolderCoverFiles = require("common/books/folder_cover_files")
    local FolderCoverPicker = require("modules/library/context_menu/folder_cover_picker")
    local FrameContainer  = require("ui/widget/container/framecontainer")
    local Geom            = require("ui/geometry")
    local HorizontalGroup = require("ui/widget/horizontalgroup")
    local HorizontalSpan  = require("ui/widget/horizontalspan")
    local LeftContainer   = require("ui/widget/container/leftcontainer")
    local PathChooser  = require("ui/widget/pathchooser")
    local SharedState  = require("common/core/shared_state")
    local TextWidget      = require("ui/widget/textwidget")
    local UIManager    = require("ui/uimanager")
    local VerticalGroup   = require("ui/widget/verticalgroup")
    local VerticalSpan    = require("ui/widget/verticalspan")
    local _            = require("gettext")
    local C_           = _.pgettext
    local book_status  = require("common/books/book_status")
    local getFullRefreshMode = require("common/ui/refresh")
    local icons        = require("common/ui/icons/inline_icon_map")
    local library_font = require("common/ui/fonts/library_font")
    local paths        = require("common/core/paths")
    local submenu_arrow = icons.arrow_right
    local zen_plugin, logger = ctx.zen_plugin, ctx.logger
    local file_chooser, file_manager = ctx.file_chooser, ctx.file_manager
    local orig_showFileDialog, MoveChooser = ctx.orig_showFileDialog, ctx.MoveChooser
    local show_collection_picker = ctx.show_collection_picker
    local archive_context_row = ctx.archive_context_row
    local apply_button_group_font = ctx.apply_button_group_font
    local new_context_menu_dialog = ctx.new_context_menu_dialog
    if item.is_go_up then return end

    if zen_plugin then
        local features = zen_plugin.config and zen_plugin.config.features
        local lc = zen_plugin.config and zen_plugin.config.lockdown
        if type(features) == "table" and features.lockdown_mode == true
                and type(lc) == "table" and lc.disable_context_menu == true then
            return  -- suppress context menu entirely in lockdown
        end
    end

    -- True when the held item is the folder currently being viewed
    -- (blank-hold), false when holding a sub-folder from its parent list.
    -- Captured before the series-view reassignment below overwrites item.
    local is_current_view = item._is_current_dir == true
    if item._is_current_dir
            and self_fc.item_table
            and self_fc.item_table.is_in_series_view
            and self_fc.item_table._zen_series_group_item then
        item = self_fc.item_table._zen_series_group_item
    end
    local is_virtual_folder = item.is_series_group == true

    -- Group context menu (authors/series views)
    if item._zen_group_files then
        local group_files = item._zen_group_files
        local group_name  = item._zen_group_name or ""
        local sort_cb     = item._zen_sort_cb
        local display_cb  = item._zen_display_cb
        local Screen   = Device.screen
        local SizeR    = require("ui/size")
        local border   = Cover.BORDER_SIZE
        local gap      = Screen:scaleBySize(8)
        local dlg_w    = math.floor(math.min(Screen:getWidth(), Screen:getHeight()) * 0.9)
        local avail_w  = dlg_w - 2 * (SizeR.border.window + SizeR.padding.button)
                                - 2 * (SizeR.padding.default + SizeR.margin.default)

        -- Calculate cover dimensions respecting uniform_cover_ratio
        local ratio = Cover.getRatio()
        local cover_max_h = Screen:scaleBySize(140)
        local cover_max_w = math.floor(cover_max_h * ratio)

        -- Build fake chooser for group files
        local fake_chooser = {
            genItemTableFromPath = function()
                local entries = {}
                for _i, fpath in ipairs(group_files) do
                    table.insert(entries, { path = fpath, is_file = true })
                end
                return entries
            end
        }

        -- Use unified makeCover for folder (gallery mode)
        local cover_widget = Cover.makeCover(group_name, fake_chooser, {
            is_folder = true,
            max_w = cover_max_w,
            max_h = cover_max_h,
            folder_name = group_name,
        })

        local framed_gallery = cover_widget or FrameContainer:new{
            padding    = 0,
            bordersize = border,
            width      = cover_max_w + 2 * border,
            height     = cover_max_h + 2 * border,
            background = Blitbuffer.COLOR_LIGHT_GRAY,
            CenterContainer:new{
                dimen = Geom:new{ w = cover_max_w, h = cover_max_h },
                VerticalSpan:new{ width = 1 },
            },
        }

        -- Apply rounded corners
        local plug = zen_plugin or rawget(_G, "__ZEN_UI_PLUGIN")
        if plug and type(plug.config) == "table"
            and type(plug.config.features) == "table"
            and plug.config.features.browser_cover_rounded_corners == true then
            local r = Screen:scaleBySize(6)
            local r_inner = r - border
            local orig_pt = framed_gallery.paintTo
            framed_gallery.paintTo = function(frame_self, bb, x, y)
                orig_pt(frame_self, bb, x, y)
                if not (frame_self.dimen and frame_self.dimen.x) then return end
                local tx, ty = frame_self.dimen.x, frame_self.dimen.y
                local tw, th = frame_self.dimen.w, frame_self.dimen.h
                local wh = Blitbuffer.COLOR_WHITE
                local blk = Blitbuffer.COLOR_BLACK
                for j = 0, r - 1 do
                    local inner = math.sqrt(r * r - (r - j) * (r - j))
                    local cut = math.ceil(r - inner)
                    if cut > 0 then
                        bb:paintRect(tx, ty + j, cut, 1, wh)
                        bb:paintRect(tx + tw - cut, ty + j, cut, 1, wh)
                        bb:paintRect(tx, ty + th - 1 - j, cut, 1, wh)
                        bb:paintRect(tx + tw - cut, ty + th - 1 - j, cut, 1, wh)
                    end
                end
                for j = 0, r - 1 do
                    for c = 0, r - 1 do
                        local dx, dy = r - c - 0.5, r - j - 0.5
                        local dist = math.sqrt(dx * dx + dy * dy)
                        if dist >= r_inner and dist <= r then
                            bb:paintRect(tx + c, ty + j, 1, 1, blk)
                            bb:paintRect(tx + tw - 1 - c, ty + j, 1, 1, blk)
                            bb:paintRect(tx + c, ty + th - 1 - j, 1, 1, blk)
                            bb:paintRect(tx + tw - 1 - c, ty + th - 1 - j, 1, 1, blk)
                        end
                    end
                end
            end
        end

        local framed_h = cover_max_h + 2 * border
        local text_col_w = math.max(avail_w - cover_max_w - 2 * border - gap, Screen:scaleBySize(60))
        local n_files = #group_files
        local subtitle = item._zen_group_subtitle
            or (n_files == 1 and _("1 book") or (tostring(n_files) .. " " .. _("books")))
        local vstack = VerticalGroup:new{ align = "left" }
        table.insert(vstack, TextWidget:new{
            text = BD.auto(group_name),
            face = library_font.getFace(20),
            bold = true,
            max_width = text_col_w,
        })
        table.insert(vstack, VerticalSpan:new{ width = Screen:scaleBySize(2) })
        table.insert(vstack, TextWidget:new{
            text = subtitle,
            face = library_font.getFace(17),
            max_width = text_col_w,
        })

        local header_widget = LeftContainer:new{
            dimen = Geom:new{ w = avail_w, h = framed_h },
            HorizontalGroup:new{
                align = "center",
                framed_gallery,
                HorizontalSpan:new{ width = gap },
                vstack,
            },
        }

        local buttons = {}
        if item._zen_prepend_buttons then
            for _i, row in ipairs(item._zen_prepend_buttons) do
                table.insert(buttons, row)
            end
        end
        if display_cb then
            table.insert(buttons, {{
                text = icons.display .. "  " .. _("Display") .. "  " .. submenu_arrow,
                align = "left",
                callback = function()
                    UIManager:close(self_fc.file_dialog)
                    display_cb()
                end,
            }})
        end
        if sort_cb then
            table.insert(buttons, {{
                text = icons.sort .. "  " .. _("Sort") .. "  " .. submenu_arrow,
                align = "left",
                callback = function()
                    UIManager:close(self_fc.file_dialog)
                    sort_cb()
                end,
            }})
        end

        local function showGroupFilterDialog()
            local cur_st = FileChooser.show_filter and FileChooser.show_filter.status
            local is_all = cur_st == nil
            local filter_dialog
            local function setGlobalFilter(new_status)
                if not FileChooser.show_filter then FileChooser.show_filter = {} end
                FileChooser.show_filter.status = new_status
                local gs = rawget(_G, "G_reader_settings")
                if gs then
                    gs:saveSetting("show_filter", FileChooser.show_filter)
                    pcall(gs.flush, gs)
                end
                self_fc:refreshPath()
                if item._zen_filter_refresh_cb then item._zen_filter_refresh_cb() end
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
                    setGlobalFilter(nil)
                end,
            }})
            for _i, st in ipairs(STATUS_OPTS) do
                local is_active = cur_st and cur_st[st.key] == true
                table.insert(fbts, {{
                    text = st.icon .. "  " .. st.label
                        .. (is_active and "  " .. icons.check or ""),
                    align = "left",
                    callback = function()
                        UIManager:close(filter_dialog)
                        local new_st = {}
                        if cur_st then
                            for _k, v in pairs(cur_st) do new_st[_k] = v end
                        end
                        if new_st[st.key] then new_st[st.key] = nil
                        else new_st[st.key] = true end
                        local n = 0
                        for _k, v in pairs(new_st) do if v then n = n + 1 end end
                        if n == 0 or n == #STATUS_OPTS then setGlobalFilter(nil)
                        else setGlobalFilter(new_st) end
                        UIManager:nextTick(showGroupFilterDialog)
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

        if item._zen_is_folder_view then
            local n_gf = 0
            if FileChooser.show_filter and FileChooser.show_filter.status then
                for _k, v in pairs(FileChooser.show_filter.status) do
                    if v then n_gf = n_gf + 1 end
                end
            end
            table.insert(buttons, {{
                text = icons.filter .. "  " .. _("Filter")
                    .. (n_gf > 0 and " (" .. n_gf .. ")" or "")
                    .. "  " .. submenu_arrow,
                align = "left",
                callback = function()
                    UIManager:close(self_fc.file_dialog)
                    UIManager:nextTick(showGroupFilterDialog)
                end,
            }})
        end

        local archive_row = archive_context_row(
            file_manager, item.path, item.is_file)
        if archive_row then table.insert(buttons, archive_row) end

        if item._zen_extra_buttons then
            for _i, row in ipairs(item._zen_extra_buttons) do
                table.insert(buttons, row)
            end
        end

        self_fc.file_dialog = new_context_menu_dialog{
            buttons = apply_button_group_font(buttons),
            _added_widgets = { header_widget },
            _zen_cover_widget = framed_gallery,
        }
        UIManager:show(self_fc.file_dialog)
        return true
    end

    local home_dir = paths.getHomeDir()
    local cur_path = self_fc.path or ""
    if home_dir and not item._zen_collection_name and not item._zen_home_context then
        if not paths.isInThemedDir(cur_path) then
            return orig_showFileDialog(self_fc, item)
        end
    end

    local file               = item.path
    local is_file            = item.is_file
    local is_kindle_book     = item._zen_kindle_book == true
    local is_kindle_processed = item._zen_kindle_processed == true
    local is_rakuyomi_book = item._zen_rakuyomi_book == true
    local is_not_parent_folder = not item.is_go_up
    local is_home_dir = (not is_file) and paths.isHomeRoot(file)
    -- Only the primary library root uses global sort/display; additional
    -- home dirs behave like ordinary folders with per-folder overrides.
    local is_primary_home = (not is_file) and paths.isPrimaryHomeRoot(file)

    local function close_dialog()
        UIManager:close(self_fc.file_dialog)
    end

    local function refresh()
        UIManager:nextTick(function()
            self_fc:refreshPath()
        end)
    end

    local function invalidate_home_book()
        local home = zen_plugin and SharedState.get(zen_plugin, "home")
        if home and type(home.invalidateBookCache) == "function" then
            home.invalidateBookCache(file)
        end
        if home and type(home.rebuildActive) == "function" then
            home.rebuildActive()
        end
    end

    local function refresh_book_info()
        local ok_bim, BookInfoManager = pcall(require, "bookinfomanager")
        if not ok_bim then return end
        BookInfoManager:deleteBookInfo(file)
        invalidate_home_book()
        if self_fc.filemanager_menu then
            self_fc.filemanager_menu.files_updated = true
        end
        refresh()
    end

    local function refresh_after_sort_change(folder_path)
        if not folder_path then
            if self_fc._zen_clear_item_table_cache then
                self_fc:_zen_clear_item_table_cache()
            end
            if self_fc.clearSortingCache then self_fc:clearSortingCache() end
            self_fc:refreshPath()
            return
        end

        if is_virtual_folder
                and type(self_fc._zen_resort_series_group) == "function"
                and self_fc:_zen_resort_series_group(item, is_current_view) then
            if not is_current_view and type(self_fc.updateItems) == "function" then
                self_fc:updateItems()
            end
            return
        end

        if self_fc._zen_invalidate_item_table_path then
            self_fc:_zen_invalidate_item_table_path(folder_path)
        else
            local ok_folder, FolderCover = pcall(
                require, "modules/library/cover_art/folder_cover")
            if ok_folder and type(FolderCover.clear) == "function" then
                FolderCover.clear(folder_path)
            end
        end
        if self_fc.clearSortingCache then self_fc:clearSortingCache() end
        if is_current_view then
            self_fc:refreshPath()
        elseif type(self_fc.updateItems) == "function" then
            self_fc:updateItems()
        end
    end

    local function refresh_after_folder_cover_change(folder_path)
        UIManager:nextTick(function()
            refresh_after_sort_change(folder_path)
            local plug = zen_plugin or rawget(_G, "__ZEN_UI_PLUGIN")
            local home = plug and SharedState.get(plug, "home")
            if home and type(home.invalidateLibraryCache) == "function" then
                home.invalidateLibraryCache()
            end
            if home and type(home.rebuildActive) == "function" then
                home.rebuildActive()
            end
        end)
    end

    local dialog_title, dialog_cover_widget, book_props, kindle_series_str

    local function showCoverFullscreen(cover_path)
        local ok2, bim2 = pcall(require, "bookinfomanager")
        if not ok2 then return end
        local bi2 = bim2:getBookInfo(cover_path, true)
        if not bi2 or not bi2.cover_bb or not bi2.has_cover
            or bi2.ignore_cover then return end
        local ImageViewer = require("ui/widget/imageviewer")
        local iv = ImageViewer:new{
            image = bi2.cover_bb,
            image_disposable = false,
            fullscreen = true,
            with_title_bar = false,
        }
        iv.onTap = function(iv_self)
            iv_self:onClose()
            return true
        end
        UIManager:show(iv)
    end

    do
        local Screen = Device.screen
        local SizeR = require("ui/size")
        local border = Cover.BORDER_SIZE
        local gap = Screen:scaleBySize(8)
        local dlg_w = math.floor(math.min(Screen:getWidth(), Screen:getHeight()) * 0.9)
        local avail_w = dlg_w - 2 * (SizeR.border.window + SizeR.padding.button)
                               - 2 * (SizeR.padding.default + SizeR.margin.default)

        -- Calculate cover dimensions respecting uniform_cover_ratio
        local ratio = Cover.getRatio()
        local cover_max_h = Screen:scaleBySize(140)
        local cover_max_w = math.floor(cover_max_h * ratio)

        local function _zen_apply_rounded_cover(frame_widget, bsz)
            local plug = zen_plugin or rawget(_G, "__ZEN_UI_PLUGIN")
            if not (plug
                and type(plug.config) == "table"
                and type(plug.config.features) == "table"
                and plug.config.features.browser_cover_rounded_corners == true)
            then
                return
            end
            local r = Screen:scaleBySize(6)
            local r_inner = r - bsz
            local orig_pt = frame_widget.paintTo
            frame_widget.paintTo = function(frame_self, bb, x, y)
                orig_pt(frame_self, bb, x, y)
                if not (frame_self.dimen and frame_self.dimen.x) then return end
                local tx, ty = frame_self.dimen.x, frame_self.dimen.y
                local tw, th = frame_self.dimen.w, frame_self.dimen.h
                local Blitbuffer_rc = require("ffi/blitbuffer")
                local wh = Blitbuffer_rc.COLOR_WHITE
                local blk = Blitbuffer_rc.COLOR_BLACK
                for j = 0, r - 1 do
                    local inner = math.sqrt(r * r - (r - j) * (r - j))
                    local cut = math.ceil(r - inner)
                    if cut > 0 then
                        bb:paintRect(tx, ty + j, cut, 1, wh)
                        bb:paintRect(tx + tw - cut, ty + j, cut, 1, wh)
                        bb:paintRect(tx, ty + th - 1 - j, cut, 1, wh)
                        bb:paintRect(tx + tw - cut, ty + th - 1 - j, cut, 1, wh)
                    end
                end
                for j = 0, r - 1 do
                    for c = 0, r - 1 do
                        local dx = r - c - 0.5
                        local dy = r - j - 0.5
                        local dist = math.sqrt(dx * dx + dy * dy)
                        if dist >= r_inner and dist <= r then
                            bb:paintRect(tx + c, ty + j, 1, 1, blk)
                            bb:paintRect(tx + tw - 1 - c, ty + j, 1, 1, blk)
                            bb:paintRect(tx + c, ty + th - 1 - j, 1, 1, blk)
                            bb:paintRect(tx + tw - 1 - c, ty + th - 1 - j, 1, 1, blk)
                        end
                    end
                end
            end
        end

        local function makeSideBySide(cover_bb, src_w, src_h, sf, title_str, authors_str, series_str_arg, tags_str_arg, pages_str_arg, on_cover_tap)
            local rendered_w = math.floor(src_w * sf)
            local rendered_h = math.floor(src_h * sf)
            local framed_h = rendered_h + 2 * border
            local text_col_w = math.max(avail_w - rendered_w - 2 * border - gap,
                                         Screen:scaleBySize(60))
            local ImageWidget = require("ui/widget/imagewidget")
            local fs_title = 20
            local fs_authors = 17
            local fs_tags = 14
            local vstack = VerticalGroup:new{ align = "left" }
            if title_str then
                table.insert(vstack, TextWidget:new{
                    text = title_str,
                    face = library_font.getFace(fs_title),
                    bold = true,
                    max_width = text_col_w,
                })
            end
            if authors_str then
                table.insert(vstack, VerticalSpan:new{ width = Screen:scaleBySize(2) })
                table.insert(vstack, TextWidget:new{
                    text = authors_str,
                    face = library_font.getFace(fs_authors),
                    max_width = text_col_w,
                })
            end
            if is_kindle_book then
                table.insert(vstack, VerticalSpan:new{ width = Screen:scaleBySize(2) })
                table.insert(vstack, TextWidget:new{
                    text = _("Kindle Library"),
                    face = library_font.getFace(fs_tags),
                    fgcolor = Blitbuffer.COLOR_GRAY_3,
                    max_width = text_col_w,
                })
            end
            if series_str_arg then
                table.insert(vstack, VerticalSpan:new{ width = Screen:scaleBySize(2) })
                table.insert(vstack, TextWidget:new{
                    text = series_str_arg,
                    face = library_font.getFace(fs_authors),
                    fgcolor = Blitbuffer.COLOR_GRAY_3,
                    max_width = text_col_w,
                })
            end
            if tags_str_arg and tags_str_arg ~= "" then
                table.insert(vstack, VerticalSpan:new{ width = Screen:scaleBySize(3) })
                table.insert(vstack, TextWidget:new{
                    text = tags_str_arg,
                    face = library_font.getFace(fs_tags),
                    fgcolor = Blitbuffer.COLOR_GRAY_3,
                    max_width = text_col_w,
                })
            end
            if pages_str_arg then
                table.insert(vstack, VerticalSpan:new{ width = Screen:scaleBySize(3) })
                table.insert(vstack, TextWidget:new{
                    text = pages_str_arg,
                    face = library_font.getFace(fs_tags),
                    fgcolor = Blitbuffer.COLOR_GRAY_3,
                    max_width = text_col_w,
                })
            end
            local cover_frame = FrameContainer:new{
                padding = 0,
                bordersize = border,
                ImageWidget:new{
                    image = cover_bb,
                    image_disposable = true,
                    scale_factor = sf,
                },
            }
            _zen_apply_rounded_cover(cover_frame, border)
            local cover_component
            if on_cover_tap then
                local InputContainer2 = require("ui/widget/container/inputcontainer")
                local GestureRange2 = require("ui/gesturerange")
                local cw = rendered_w + 2 * border
                local wrapper = InputContainer2:new{
                    dimen = Geom:new{ w = cw, h = framed_h },
                    ges_events = {
                        TapCover = {
                            GestureRange2:new{
                                ges = "tap",
                                range = Geom:new{
                                    x = 0, y = 0,
                                    w = Screen:getWidth(),
                                    h = Screen:getHeight(),
                                },
                            },
                        },
                    },
                }
                wrapper.onTapCover = function(wrapper_self, _arg, ges)
                    if not wrapper_self.dimen or not ges or not ges.pos then
                        return false
                    end
                    if not wrapper_self.dimen:contains(ges.pos) then
                        return false
                    end
                    on_cover_tap()
                    return true
                end
                wrapper[1] = cover_frame
                cover_component = wrapper
            else
                cover_component = cover_frame
            end
            return LeftContainer:new{
                dimen = Geom:new{ w = avail_w, h = framed_h },
                HorizontalGroup:new{
                    align = "center",
                    cover_component,
                    HorizontalSpan:new{ width = gap },
                    vstack,
                },
            }
        end

        local pages_str
        if is_file then
            local ok, BookInfoManager = pcall(require, "bookinfomanager")
            local title_str, authors_str, tags_str_local, series_str_local
            if ok then
                local bookinfo = BookInfoManager:getBookInfo(file, true)
                book_props = bookinfo
                if bookinfo then
                    if not bookinfo.ignore_meta then
                        if bookinfo.title then
                            title_str = BD.auto(bookinfo.title)
                            authors_str = bookinfo.authors and BD.auto(bookinfo.authors:gsub("\n", ", ")) or nil
                        end
                        if bookinfo.series then
                            local s = BD.auto(bookinfo.series)
                            local index = tonumber(bookinfo.series_index)
                            series_str_local = index and string.format("%s #%.4g", s, index) or s
                        end
                        series_str_local = bookinfo.chapter_label or series_str_local
                        if bookinfo.keywords and bookinfo.keywords ~= "" then
                            tags_str_local = bookinfo.keywords
                                :gsub("%s*[\n;]%s*", ", ")
                                :gsub("%s+\xC2\xB7%s+", ", ")
                                :gsub("^,%s*", ""):gsub(",%s*$", "")
                        end
                        local n_pages = tonumber(bookinfo.pages)
                        if not (n_pages and n_pages > 0) then
                            local ok_ds, DocSettings = pcall(require, "docsettings")
                            if ok_ds then
                                pcall(function()
                                    local ds = DocSettings:open(file)
                                    local p = tonumber(ds:readSetting("doc_pages"))
                                    if p and p > 0 then n_pages = p end
                                end)
                            end
                        end
                        if n_pages and n_pages > 0 then
                            pages_str = n_pages .. " " .. _("pages")
                        end
                    end
                    -- Use unified makeCover for single book (with proper scaling)
                    local cover_bb, w, h = Cover.makeCover(file, nil, {
                        is_folder = false,
                        width = cover_max_w,
                        height = cover_max_h,
                    })

                    if cover_bb then
                        -- cover_bb is already scaled to target dimensions, so sf = 1.0
                        dialog_cover_widget = makeSideBySide(
                            cover_bb, w, h, 1.0,
                            title_str or BD.filename(file:match("([^/]+)$")),
                            authors_str,
                            series_str_local,
                            tags_str_local,
                            pages_str,
                            function() showCoverFullscreen(file) end)
                    end
                end
            end
            local text_str
            if title_str then
                text_str = title_str
                if authors_str then text_str = text_str .. "\n" .. authors_str end
                if is_kindle_book then
                    kindle_series_str = series_str_local
                elseif series_str_local then
                    text_str = text_str .. "\n" .. series_str_local
                end
            end
            dialog_title = text_str or BD.filename(file:match("([^/]+)$"))
        else
            -- folder
            local is_series_group = is_virtual_folder
            local name = is_series_group
                and (item.text or item._zen_group_name or file)
                or (file:match("([^/]+)/?$") or file):gsub("/$", "")
            local folder_name_str = BD.directory(name)
            local lfs = require("libs/libkoreader-lfs")
            local DocReg = require("document/documentregistry")

            -- Use real FileChooser so cover order/scope matches the browser
            local _fm = require("apps/filemanager/filemanager")
            local _cover_chooser
            if is_series_group then
                _cover_chooser = {
                    genItemTableFromPath = function()
                        local entries = {}
                        for _i, series_item in ipairs(item.series_items or {}) do
                            local series_path = series_item and (series_item.path or series_item.file)
                            if series_path and not series_item.is_go_up then
                                table.insert(entries, {
                                    path = series_path,
                                    is_file = true,
                                })
                            end
                        end
                        return entries
                    end
                }
            else
                _cover_chooser = _fm.instance and _fm.instance.file_chooser
            end
            if not _cover_chooser then
                -- Fallback: non-recursive immediate-dir listing
                _cover_chooser = {
                    genItemTableFromPath = function(_self, dir)
                        local entries = {}
                        local ok_d, it, obj = pcall(lfs.dir, dir)
                        if ok_d then
                            for fname in it, obj do
                                if fname ~= "." and fname ~= ".." then
                                    local fpath = dir .. "/" .. fname
                                    if lfs.attributes(fpath, "mode") == "file"
                                            and DocReg:hasProvider(fpath) then
                                        table.insert(entries, { path = fpath, is_file = true })
                                    end
                                end
                            end
                        end
                        table.sort(entries, function(a, b) return (a.path or "") < (b.path or "") end)
                        return entries
                    end
                }
            end

            -- Use unified makeCover for folder, including virtual series folders.
            local cover_path = is_series_group
                and ("zen-series://" .. folder_name_str)
                or file
            local cover_widget = Cover.makeCover(cover_path, _cover_chooser, {
                is_folder = true,
                max_w = cover_max_w,
                max_h = cover_max_h,
                folder_name = folder_name_str,
            })

            -- Apply rounded corners
            if cover_widget and _zen_apply_rounded_cover then
                _zen_apply_rounded_cover(cover_widget, border)
            end

            if cover_widget then
                -- Count books recursively for the display label
                local n_books = 0
                if is_series_group then
                    for _i, series_item in ipairs(item.series_items or {}) do
                        if series_item and not series_item.is_go_up
                                and (series_item.is_file or series_item.path or series_item.file) then
                            n_books = n_books + 1
                        end
                    end
                else
                    local counted_dirs, present = {}, {}
                    local function _cnt(dir, depth)
                        if depth > 5 then return end
                        local ok_d, it, obj = pcall(lfs.dir, dir)
                        if not ok_d then return end
                        counted_dirs[dir] = true
                        for fname in it, obj do
                            if fname ~= "." and fname ~= ".." and not fname:match("^%.") then
                                local fpath = dir .. "/" .. fname
                                local fmode = lfs.attributes(fpath, "mode")
                                if fmode == "file" then present[fpath] = true end
                                if fmode == "file" and DocReg:hasProvider(fpath) then
                                    n_books = n_books + 1
                                elseif fmode == "directory" then
                                    _cnt(fpath, depth + 1)
                                end
                            end
                        end
                    end
                    _cnt(file, 0)
                    -- Library sources' books (a catalog's) in those folders; one
                    -- that is also a file counted above isn't counted again.
                    local ok_bs, BookSources = pcall(require, "common/books/book_sources")
                    if ok_bs and type(BookSources) == "table"
                            and type(BookSources.booksWithoutFile) == "function" then
                        local ok_n, books = pcall(BookSources.booksWithoutFile, counted_dirs, present)
                        if ok_n and type(books) == "table" then
                            -- The same filters as the files counted above.
                            for _i, book in ipairs(books) do
                                if type(book.name) == "string" and not book.name:match("^%.")
                                        and DocReg:hasProvider(book.file) then
                                    n_books = n_books + 1
                                end
                            end
                        end
                    end
                end
                local folder_count_str = n_books > 0
                    and (n_books == 1 and _("1 book") or (tostring(n_books) .. " " .. _("books")))
                    or nil
                local virtual_folder_str = is_series_group and _("Virtual folder") or nil
                dialog_title = folder_name_str
                if folder_count_str then
                    dialog_title = dialog_title .. "\n" .. folder_count_str
                end
                if virtual_folder_str then
                    dialog_title = dialog_title .. "\n" .. virtual_folder_str
                end

                local framed_h = cover_max_h + 2 * border
                local text_col_w = math.max(avail_w - cover_max_w - 2 * border - gap, Screen:scaleBySize(60))
                local vstack = VerticalGroup:new{ align = "left" }
                table.insert(vstack, TextWidget:new{
                    text = folder_name_str,
                    face = library_font.getFace(20),
                    bold = true,
                    max_width = text_col_w,
                })
                if folder_count_str then
                    table.insert(vstack, VerticalSpan:new{ width = Screen:scaleBySize(2) })
                    table.insert(vstack, TextWidget:new{
                        text = folder_count_str,
                        face = library_font.getFace(17),
                        max_width = text_col_w,
                    })
                end
                if virtual_folder_str then
                    table.insert(vstack, VerticalSpan:new{ width = Screen:scaleBySize(2) })
                    table.insert(vstack, TextWidget:new{
                        text = virtual_folder_str,
                        face = library_font.getFace(14),
                        fgcolor = Blitbuffer.COLOR_GRAY_3,
                        max_width = text_col_w,
                    })
                end

                dialog_cover_widget = LeftContainer:new{
                    dimen = Geom:new{ w = avail_w, h = framed_h },
                    HorizontalGroup:new{
                        align = "center",
                        cover_widget,
                        HorizontalSpan:new{ width = gap },
                        vstack,
                    },
                }
            end
        end

        -- Placeholder cover (when no cover widget yet)
        if not dialog_cover_widget then
            local Blitbuffer2 = require("ffi/blitbuffer")
            local CenterContainer2 = require("ui/widget/container/centercontainer")
            local FrameContainer2 = require("ui/widget/container/framecontainer")
            local Geom2 = require("ui/geometry")
            local HorizontalGroup2 = require("ui/widget/horizontalgroup")
            local HorizontalSpan2 = require("ui/widget/horizontalspan")
            local LeftContainer2 = require("ui/widget/container/leftcontainer")
            local ImageWidget2 = require("ui/widget/imagewidget")
            local TextWidget2 = require("ui/widget/textwidget")
            local VerticalGroup2 = require("ui/widget/verticalgroup")
            local VerticalSpan2 = require("ui/widget/verticalspan")

            local ph_w = cover_max_w
            local ph_h = math.floor(ph_w / ratio)  -- Respect ratio
            local framed_h = ph_h + 2 * border

            local final_bb = Cover.genCover(file, ph_w, ph_h)

            local cover_img = ImageWidget2:new{
                image = final_bb,
                width = ph_w,
                height = ph_h,
            }

            local ph_frame = FrameContainer2:new{
                padding = 0,
                bordersize = border,
                width = ph_w + 2 * border,
                height = ph_h + 2 * border,
                background = Blitbuffer2.COLOR_WHITE,
                CenterContainer2:new{
                    dimen = Geom2:new{ w = ph_w, h = ph_h },
                    cover_img,
                },
            }

            local function apply_rounded(widget, bsz)
                local plug = zen_plugin or rawget(_G, "__ZEN_UI_PLUGIN")
                if not (plug and type(plug.config) == "table"
                    and type(plug.config.features) == "table"
                    and plug.config.features.browser_cover_rounded_corners == true)
                then
                    return
                end
                local r = Screen:scaleBySize(6)
                local r_inner = r - bsz
                local orig_pt = widget.paintTo
                widget.paintTo = function(widget_self, bb, x, y)
                    orig_pt(widget_self, bb, x, y)
                    if not (widget_self.dimen and widget_self.dimen.x) then return end
                    local tx, ty = widget_self.dimen.x, widget_self.dimen.y
                    local tw, th = widget_self.dimen.w, widget_self.dimen.h
                    local wh = Blitbuffer2.COLOR_WHITE
                    local blk = Blitbuffer2.COLOR_BLACK
                    for j = 0, r - 1 do
                        local inner = math.sqrt(r * r - (r - j) * (r - j))
                        local cut = math.ceil(r - inner)
                        if cut > 0 then
                            bb:paintRect(tx, ty + j, cut, 1, wh)
                            bb:paintRect(tx + tw - cut, ty + j, cut, 1, wh)
                            bb:paintRect(tx, ty + th - 1 - j, cut, 1, wh)
                            bb:paintRect(tx + tw - cut, ty + th - 1 - j, cut, 1, wh)
                        end
                    end
                    for j = 0, r - 1 do
                        for c = 0, r - 1 do
                            local dx = r - c - 0.5
                            local dy = r - j - 0.5
                            local dist = math.sqrt(dx * dx + dy * dy)
                            if dist >= r_inner and dist <= r then
                                bb:paintRect(tx + c, ty + j, 1, 1, blk)
                                bb:paintRect(tx + tw - 1 - c, ty + j, 1, 1, blk)
                                bb:paintRect(tx + c, ty + th - 1 - j, 1, 1, blk)
                                bb:paintRect(tx + tw - 1 - c, ty + th - 1 - j, 1, 1, blk)
                            end
                        end
                    end
                end
            end
            apply_rounded(ph_frame, border)

            local text_col_w = math.max(
                avail_w - ph_w - 2 * border - gap,
                Screen:scaleBySize(60))
            local vstack = VerticalGroup2:new{ align = "left" }

            local title_line, sub_line = dialog_title, nil
            if dialog_title then
                local nl = dialog_title:find("\n")
                if nl then
                    title_line = dialog_title:sub(1, nl - 1)
                    sub_line = dialog_title:sub(nl + 1)
                end
            end

            if title_line then
                table.insert(vstack, TextWidget2:new{
                    text = title_line,
                    face = library_font.getFace(20),
                    bold = true,
                    max_width = text_col_w,
                })
            end
            if sub_line then
                table.insert(vstack, VerticalSpan2:new{ width = Screen:scaleBySize(2) })
                table.insert(vstack, TextWidget2:new{
                    text = sub_line,
                    face = library_font.getFace(17),
                    max_width = text_col_w,
                })
            end
            if is_kindle_book then
                table.insert(vstack, VerticalSpan2:new{ width = Screen:scaleBySize(2) })
                table.insert(vstack, TextWidget2:new{
                    text = _("Kindle Library"),
                    face = library_font.getFace(14),
                    fgcolor = Blitbuffer2.COLOR_GRAY_3,
                    max_width = text_col_w,
                })
            end
            if kindle_series_str then
                table.insert(vstack, VerticalSpan2:new{ width = Screen:scaleBySize(2) })
                table.insert(vstack, TextWidget2:new{
                    text = kindle_series_str,
                    face = library_font.getFace(17),
                    fgcolor = Blitbuffer2.COLOR_GRAY_3,
                    max_width = text_col_w,
                })
            end
            if pages_str then
                table.insert(vstack, VerticalSpan2:new{ width = Screen:scaleBySize(3) })
                table.insert(vstack, TextWidget2:new{
                    text = pages_str,
                    face = library_font.getFace(14),
                    fgcolor = Blitbuffer2.COLOR_GRAY_3,
                    max_width = text_col_w,
                })
            end

            dialog_cover_widget = LeftContainer2:new{
                dimen = Geom2:new{ w = avail_w, h = framed_h },
                HorizontalGroup2:new{
                    align = "center",
                    ph_frame,
                    HorizontalSpan2:new{ width = gap },
                    vstack,
                },
            }
        end
    end

    -- Edit submenu
    local function showEditSubmenu()
        if is_virtual_folder then return end
        close_dialog()
        local edit_dialog
        local function paste()
            UIManager:close(edit_dialog)
            if file_manager._zen_selected_clipboard then
                file_manager:pasteSelectedFilesFromZenClipboard(file)
            elseif file_manager.clipboard then
                file_manager:pasteFileFromClipboard(file)
            end
        end

        local function showFolderCoverDialog()
            UIManager:close(edit_dialog)
            local mode = Cover.getMode()
            local slot_count = FolderCoverFiles.slotCount(mode)
            if slot_count < 1 then return end

            local existing = FolderCoverFiles.find(file, mode) or {}
            local DocumentRegistry = require("document/documentregistry")
            local active_config = zen_plugin and zen_plugin.config
                or ConfigManager.get() or {}
            local features = type(active_config.features) == "table"
                and active_config.features or {}
            local mosaic_specs
            if self_fc.display_mode_type == "mosaic" then
                mosaic_specs = self_fc._zen_file_cover_specs
                if type(mosaic_specs) ~= "table" then
                    mosaic_specs = self_fc.cover_specs
                end
                if type(mosaic_specs) ~= "table" then mosaic_specs = nil end
            end
            local mosaic_uniform = features.browser_cover_mosaic_uniform == true
            if mosaic_specs and type(mosaic_specs.uniform) == "boolean" then
                mosaic_uniform = mosaic_specs.uniform
            end
            local mosaic_portrait
            if mosaic_specs then
                mosaic_portrait = Device.screen:getWidth()
                    <= Device.screen:getHeight()
            end
            FolderCoverPicker.show{
                title = _("Set folder cover"),
                path = file,
                slot_count = slot_count,
                covers = existing,
                cover_ratio = Cover.getRatio(),
                border = Cover.BORDER_SIZE,
                uniform = mosaic_uniform,
                mosaic_cover_width = mosaic_specs
                    and mosaic_specs.max_cover_w or nil,
                mosaic_cover_height = mosaic_specs
                    and mosaic_specs.max_cover_h or nil,
                mosaic_portrait = mosaic_portrait,
                mosaic_cols_portrait = self_fc.nb_cols_portrait,
                mosaic_rows_portrait = self_fc.nb_rows_portrait,
                mosaic_cols_landscape = self_fc.nb_cols_landscape,
                mosaic_rows_landscape = self_fc.nb_rows_landscape,
                on_select = function(slot, update_preview)
                    UIManager:show(PathChooser:new{
                        select_directory = false,
                        select_file = true,
                        show_files = true,
                        path = file,
                        file_filter = function(filename)
                            return FolderCoverFiles.isSupportedImage(filename)
                                and DocumentRegistry:isImageFile(filename)
                        end,
                        onConfirm = function(source)
                            local selected_path, err = FolderCoverFiles.set(
                                file, mode, slot, source)
                            if not selected_path then
                                logger.warn("Failed to set folder cover",
                                    "folder=", file, "slot=", slot,
                                    "error=", tostring(err or "unknown"))
                                local InfoMessage = require("ui/widget/infomessage")
                                UIManager:show(InfoMessage:new{
                                    text = _("Failed to set folder cover."),
                                })
                                return
                            end
                            update_preview(selected_path)
                            refresh_after_folder_cover_change(file)
                        end,
                    }, getFullRefreshMode())
                end,
                on_clear = function(slot, update_preview)
                    local cleared, err = FolderCoverFiles.clear(
                        file, mode, slot)
                    if not cleared then
                        logger.warn("Failed to clear folder cover",
                            "folder=", file, "slot=", slot,
                            "error=", tostring(err or "unknown"))
                        local InfoMessage = require("ui/widget/infomessage")
                        UIManager:show(InfoMessage:new{
                            text = _("Failed to clear folder cover."),
                        })
                        return
                    end
                    update_preview(nil)
                    refresh_after_folder_cover_change(file)
                end,
            }
        end

        if is_home_dir then
            edit_dialog = new_context_menu_dialog{
                buttons = apply_button_group_font({
                    {{
                        text = icons.paste .. "  " .. C_("File", "Paste"),
                        align = "left",
                        enabled = (file_manager.clipboard or file_manager._zen_selected_clipboard) and true or false,
                        callback = paste,
                    }},
                }),
            }
            UIManager:show(edit_dialog)
            return
        end

        local edit_buttons = {
            {
                {
                    text = icons.cut .. "  " .. _("Cut"),
                    align = "left",
                    enabled = is_not_parent_folder,
                    callback = function()
                        UIManager:close(edit_dialog)
                        file_manager:cutFile(file)
                    end,
                },
            },
            {
                {
                    text = icons.copy .. "  " .. C_("File", "Copy"),
                    align = "left",
                    enabled = is_not_parent_folder,
                    callback = function()
                        UIManager:close(edit_dialog)
                        file_manager:copyFile(file)
                    end,
                },
            },
            {
                {
                    text = icons.paste .. "  " .. C_("File", "Paste"),
                    align = "left",
                    enabled = (file_manager.clipboard or file_manager._zen_selected_clipboard) and true or false,
                    callback = paste,
                },
            },
        }
        if is_file and is_not_parent_folder and not item._zen_home_context then
            table.insert(edit_buttons, 1, {
                {
                    text = icons.move .. "  " .. _("Move"),
                    align = "left",
                    callback = function()
                        UIManager:close(edit_dialog)
                        local ffiUtil = require("ffi/util")
                        local DocSettings = require("docsettings")
                        local ReadHistory = require("readhistory")
                        local ReadCollection = require("readcollection")
                        local lfs = require("libs/libkoreader-lfs")
                        local src = ffiUtil.realpath(file)
                        if not src then return end
                        local move_home_dir = paths.getHomeDir()
                            or file_chooser.path
                        if not move_home_dir then return end
                        local src_dir = ffiUtil.realpath(ffiUtil.dirname(src))
                        local _zen_cfg = require("config/manager").get()
                        local _extra = type(_zen_cfg) == "table"
                            and type(_zen_cfg.additional_home_dirs) == "table"
                            and _zen_cfg.additional_home_dirs or nil
                        local chooser = MoveChooser:new{
                            select_directory = true,
                            select_file = false,
                            show_files = true,
                            title = _("Move to…"),
                            path = move_home_dir,
                            home_root = move_home_dir,
                            src_dir = src_dir,
                            extra_roots = _extra,
                            onConfirm = function(dest_dir_real)
                                local name = ffiUtil.basename(src)
                                local dest_file = ffiUtil.joinPath(dest_dir_real, name)
                                if lfs.attributes(dest_file) then
                                    local InfoMessage = require("ui/widget/infomessage")
                                    UIManager:show(InfoMessage:new{
                                        text = _("An item with that name already exists."),
                                        icon = "notice-warning",
                                    })
                                    return
                                end
                                if file_manager:moveFile(src, dest_dir_real) then
                                    if is_file then
                                        DocSettings.updateLocation(src, dest_file)
                                        ReadHistory:updateItem(src, dest_file)
                                        ReadCollection:updateItem(src, dest_file)
                                        local ok_bim2, bim2 = pcall(require, "bookinfomanager")
                                        if ok_bim2 and bim2 then
                                            local new_dir = ffiUtil.realpath(dest_dir_real)
                                            if new_dir then
                                                pcall(bim2.setBookInfoProperties, bim2, src,
                                                    { directory = new_dir .. "/" })
                                            end
                                        end
                                    else
                                        ReadHistory:updateItemsByPath(src, dest_file)
                                        ReadCollection:updateItemsByPath(src, dest_file)
                                    end
                                    local real_cur = ffiUtil.realpath(file_chooser.path)
                                    local real_home = ffiUtil.realpath(home_dir)
                                    local at_home = real_cur == real_home
                                    local n = 0
                                    if not at_home then
                                        local ok3, iter3, dir3 = pcall(lfs.dir, file_chooser.path)
                                        if ok3 then
                                            for f3 in iter3, dir3 do
                                                if f3 ~= "." and f3 ~= ".." then n = n + 1 end
                                            end
                                        end
                                    end
                                    if not at_home and n == 0 then
                                        UIManager:nextTick(function()
                                            file_chooser:changeToPath(home_dir)
                                        end)
                                    else
                                        refresh()
                                    end
                                else
                                    local InfoMessage = require("ui/widget/infomessage")
                                    UIManager:show(InfoMessage:new{
                                        text = _("Move failed."),
                                        icon = "notice-warning",
                                    })
                                end
                            end,
                        }
                        UIManager:show(chooser)
                    end,
                },
            })
        end

        if is_kindle_processed then edit_buttons = {} end
        if not is_kindle_processed and not item._zen_collection_name
                and not item._zen_disable_select then
            table.insert(edit_buttons, 1, {
                {
                    text = icons.select .. "  " .. _("Select"),
                    align = "left",
                    callback = function()
                        UIManager:close(edit_dialog)
                        file_manager:onToggleSelectMode()
                        if type(item._zen_select_cb) == "function" then
                            item._zen_select_cb()
                        elseif is_file and type(self_fc.onFileSelect) == "function" then
                            self_fc:onFileSelect(item)
                        end
                    end,
                },
            })
        end
        if is_file then
            table.insert(edit_buttons, {
                {
                    text = icons.refresh .. "  " .. _("Refresh"),
                    align = "left",
                    callback = function()
                        UIManager:close(edit_dialog)
                        refresh_book_info()
                    end,
                },
            })
        else
            local mode = Cover.getMode()
            if FolderCoverFiles.slotCount(mode) > 0 then
                table.insert(edit_buttons, {
                    {
                        text = icons.settings_covers .. "  " .. _("Set folder cover")
                            .. "  " .. submenu_arrow,
                        align = "left",
                        callback = showFolderCoverDialog,
                    },
                })
            end
        end

        -- Not for a book source's book with no file here (e.g. a catalog
        -- book): there is nothing to keep the edits with.
        if is_file and not require("common/books/book_sources").ownsWithoutFile(file) then
            table.insert(edit_buttons, {
                {
                    text = icons.edit .. "  " .. _("Edit metadata"),
                    align = "left",
                    callback = function()
                        UIManager:close(edit_dialog)
                        local bookinfo = file_manager.bookinfo
                        if not bookinfo.showFromBookDetails then
                            bookinfo:show(file)
                            return
                        end
                        local function refresh_metadata(updated_file)
                            file = updated_file or file
                            require("modules/library/metadata/service")
                                .refreshLibrary(file_manager, file)
                        end
                        bookinfo:showFromBookDetails(file, nil, {
                            on_renamed = refresh_metadata,
                            on_saved = refresh_metadata,
                            on_restored = refresh_metadata,
                        })
                    end,
                },
            })
        end

        local allow_delete = zen_plugin
            and type(zen_plugin.config) == "table"
            and type(zen_plugin.config.context_menu) == "table"
            and zen_plugin.config.context_menu.allow_delete == true
        if allow_delete and not is_kindle_processed then
            table.insert(edit_buttons, {
                {
                    text = icons.delete .. "  " .. _("Delete"),
                    align = "left",
                    enabled = is_not_parent_folder,
                    callback = function()
                        UIManager:close(edit_dialog)
                        file_manager:showDeleteFileDialog(file, refresh)
                    end,
                },
            })
        end

        edit_dialog = new_context_menu_dialog{
            buttons = apply_button_group_font(edit_buttons),
        }
        UIManager:show(edit_dialog)
    end

    local plugin_action_rows
    local added_plugin_buttons = file_manager.file_dialog_added_buttons
        or FileManager.file_dialog_added_buttons
    local context_menu_config = zen_plugin
        and type(zen_plugin.config) == "table"
        and type(zen_plugin.config.context_menu) == "table"
        and zen_plugin.config.context_menu
    if context_menu_config and context_menu_config.show_plugin_actions == true
            and not is_virtual_folder and not is_rakuyomi_book
            and type(added_plugin_buttons) == "table" then
        local rows = {}
        local hidden_index = added_plugin_buttons.index
            and added_plugin_buttons.index.coverbrowser_2
        for _i = 1, #added_plugin_buttons do
            local ok, row
            if _i ~= hidden_index then
                ok, row = pcall(added_plugin_buttons[_i], file, is_file, book_props)
            end
            if ok and type(row) == "table" and #row > 0 then
                for _j, button in ipairs(row) do
                    if type(button) == "table" then
                        local clean_button = {}
                        for key, value in pairs(button) do clean_button[key] = value end
                        clean_button.align = "left"
                        clean_button.icon = nil
                        clean_button.icon_func = nil
                        if type(clean_button.callback) == "function" and FileManager.instance ~= file_manager then
                            local callback = clean_button.callback
                            clean_button.callback = function(...)
                                local get_menu_instance = FileManager.getMenuInstance
                                FileManager.getMenuInstance = function() return self_fc end
                                local ok_callback, result = pcall(callback, ...)
                                FileManager.getMenuInstance = get_menu_instance
                                if not ok_callback then error(result, 0) end
                                return result
                            end
                        end
                        table.insert(rows, { clean_button })
                    end
                end
            end
        end
        if #rows > 0 then plugin_action_rows = rows end
    end

    local archive_row = not is_rakuyomi_book and archive_context_row(
        file_manager, file, is_file)
    if archive_row then
        plugin_action_rows = plugin_action_rows or {}
        table.insert(plugin_action_rows, archive_row)
    end

    local function showPluginActionsSubmenu()
        close_dialog()
        self_fc.file_dialog = new_context_menu_dialog{
            buttons = apply_button_group_font(plugin_action_rows),
        }
        UIManager:show(self_fc.file_dialog)
    end

    -- Main dialog buttons
    local buttons = {}

    if is_file and is_not_parent_folder then
        table.insert(buttons, {
            {
                text = icons.details .. "  " .. _("Details"),
                align = "left",
                callback = function()
                    close_dialog()
                    require("modules/reader/book_details/book_details").showFile(file, {
                        config = zen_plugin and zen_plugin.config,
                        plugin = zen_plugin,
                        home_context = item._zen_home_context == true,
                    })
                end,
            },
        })
    end

    if not is_file and is_not_parent_folder and not is_home_dir and not is_virtual_folder then
        table.insert(buttons, {
            {
                text = icons.rename .. "  " .. _("Rename"),
                align = "left",
                callback = function()
                    close_dialog()
                    file_manager:showRenameFileDialog(file, is_file)
                end,
            },
        })
    end

    if item._is_current_dir then
        table.insert(buttons, {
            {
                text = icons.new_folder .. "  " .. _("New folder"),
                align = "left",
                callback = function()
                    close_dialog()
                    file_manager:createFolder()
                end,
            },
        })
    end

    if is_file and not is_rakuyomi_book then
        local ReadCollection = require("readcollection")

        if item._zen_collection_name then
            local coll_name = item._zen_collection_name
            table.insert(buttons, {
                {
                    text = icons.fav_remove .. "  " .. _("Remove from collection"),
                    align = "left",
                    callback = function()
                        close_dialog()
                        ReadCollection:removeItem(file, coll_name)
                        ReadCollection:write({ [coll_name] = true })
                        pcall(function()
                            require("common/books/tbr_index").collectionChanged(coll_name)
                        end)
                        invalidate_home_book()
                        if item._zen_collection_refresh then
                            UIManager:nextTick(item._zen_collection_refresh)
                        end
                    end,
                },
            })
        end

        if not item._zen_collection_name then
            table.insert(buttons, {
                {
                    text = icons.fav_add .. "  " .. _("Add to collection") .. "  " .. submenu_arrow,
                    align = "left",
                    callback = function()
                        close_dialog()
                        show_collection_picker({ [file] = true }, function()
                            if item._zen_collection_refresh then
                                UIManager:nextTick(item._zen_collection_refresh)
                            end
                            UIManager:nextTick(invalidate_home_book)
                        end)
                    end,
                },
            })
        end
    end

    if is_file and is_not_parent_folder and not is_rakuyomi_book then
        table.insert(buttons, {
            {
                text = icons.read_status .. "  " .. _("Read status") .. "  " .. submenu_arrow,
                align = "left",
                callback = function()
                    close_dialog()
                    local filemanagerutil = require("apps/filemanager/filemanagerutil")
                    local BookList = require("ui/widget/booklist")
                    local DocSettings = require("docsettings")
                    local doc_settings = DocSettings:open(file)
                    local summary = doc_settings:readSetting("summary") or {}
                    local percent_finished = doc_settings:readSetting("percent_finished")
                    local current_status = book_status.getComputedStatus(
                        file, summary.status, percent_finished, doc_settings)
                    local is_unread = current_status == "new"
                    local unread_label = is_unread
                        and not book_status.isNewStatus(summary.status, percent_finished)
                        and _("New") or _("Unread")
                    local status_dialog
                    local is_explicit_tbr = false
                    pcall(function()
                        is_explicit_tbr = require("common/books/tbr_index").isExplicit(file)
                    end)

                    local function removeFromTBR()
                        pcall(function()
                            require("common/books/tbr_index").setExplicit(file, false)
                        end)
                    end

                    local function setStatus(to_status)
                        book_status.acknowledgeNewVersion(doc_settings)
                        removeFromTBR()
                        if to_status == nil then
                            summary.status = nil
                            doc_settings:delSetting("percent_finished")
                            doc_settings:delSetting("last_page")
                            doc_settings:delSetting("last_xpointer")
                        else
                            summary.status = to_status
                        end
                        filemanagerutil.saveSummary(doc_settings, summary)
                        BookList.setBookInfoCacheProperty(file, "status", to_status)
                        book_status.invalidate(file)
                        pcall(function()
                            require("common/books/tbr_index").refreshPath(file, doc_settings)
                        end)
                        if to_status == nil then
                            -- Snapshot pages before reset: setBookInfoCacheProperty("been_opened", false)
                            -- replaces the whole cache entry with {been_opened=false}, losing pages.
                            local saved_pages = BookList.book_info_cache
                                and BookList.book_info_cache[file]
                                and BookList.book_info_cache[file].pages
                            BookList.setBookInfoCacheProperty(file, "been_opened", false)
                            if saved_pages then
                                BookList.book_info_cache[file].pages = saved_pages
                            end
                        end
                        UIManager:close(status_dialog)
                        if type(item._zen_after_status_change) == "function" then
                            UIManager:nextTick(function()
                                item._zen_after_status_change(file)
                            end)
                        else
                            refresh()
                        end
                    end

                    local function setTBR()
                        pcall(function()
                            require("common/books/tbr_index").setExplicit(file, true)
                        end)
                        UIManager:close(status_dialog)
                        if type(item._zen_after_status_change) == "function" then
                            UIManager:nextTick(function()
                                item._zen_after_status_change(file)
                            end)
                        else
                            refresh()
                        end
                    end

                    local function statusBtn(icon, label, to_status)
                        local is_cur = (to_status == "tbr" and is_explicit_tbr)
                            or (not is_explicit_tbr and ((to_status == nil and is_unread)
                                or (to_status ~= nil and current_status == to_status)))
                        return {{
                            text = icon .. "  " .. label .. (is_cur and "  " .. icons.check or ""),
                            align = "left",
                            enabled = not is_cur,
                            callback = function()
                                if to_status == "tbr" then setTBR()
                                else setStatus(to_status) end
                            end,
                        }}
                    end

                    status_dialog = new_context_menu_dialog{
                        title = _("Read status"),
                        title_align = "center",
                        buttons = apply_button_group_font({
                            statusBtn(icons.status, unread_label, nil),
                            statusBtn(icons.reading, _("Reading"), "reading"),
                            statusBtn(icons.tbr, _("To Be Read"), "tbr"),
                            statusBtn(icons.on_hold, _("On hold"), "abandoned"),
                            statusBtn(icons.finished, _("Finished"), "complete"),
                        }),
                    }
                    UIManager:show(status_dialog)
                end,
            },
        })
    end

    if is_virtual_folder or (not is_file and is_not_parent_folder) then
        local function showViewSubmenu()
            close_dialog()
            local ok_fm, FM = pcall(require, "apps/filemanager/filemanager")
            local fm = ok_fm and FM and FM.instance
            local ok_bim, bim = pcall(require, "bookinfomanager")
            local fdm_api = State.folder_display_mode
            local ffiUtil_view = require("ffi/util")
            local display_folder = (is_virtual_folder and item._zen_sort_key) or file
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
                    or ffiUtil_fsd.realpath(file)
                    or file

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

    if not item._zen_hide_edit and not is_virtual_folder and (not is_kindle_book or is_kindle_processed) then
        table.insert(buttons, {
            {
                text = icons.edit .. "  " .. _("Edit") .. "  " .. submenu_arrow,
                align = "left",
                callback = showEditSubmenu,
            },
        })
    end

    if plugin_action_rows then
        table.insert(buttons, {
            {
                text = icons.more .. "  " .. _("More") .. "  " .. submenu_arrow,
                align = "left",
                callback = showPluginActionsSubmenu,
            },
        })
    end

    if item._zen_extra_buttons then
        for _i, row in ipairs(item._zen_extra_buttons) do
            table.insert(buttons, row)
        end
    end

    if is_file and item._zen_is_history then
        table.insert(buttons, {
            {
                text = icons.delete .. "  " .. _("Remove from history"),
                align = "left",
                callback = function()
                    close_dialog()
                    local ConfirmBox = require("ui/widget/confirmbox")
                    UIManager:show(ConfirmBox:new{
                        text = _("Remove this book from history?"),
                        ok_text = _("Remove"),
                        ok_callback = function()
                            local ReadHistory = require("readhistory")
                            local history_path = item._zen_history_path or file
                            ReadHistory:removeItemByPath(history_path)
                            -- Also hide it if a book source (read elsewhere) lists it.
                            require("common/books/book_sources").dismissHistory(history_path)
                            local plug = zen_plugin or rawget(_G, "__ZEN_UI_PLUGIN")
                            local home = plug and SharedState.get(plug, "home")
                            if home and home.rebuildActive then
                                UIManager:nextTick(function()
                                    if type(home.invalidateBookCache) == "function" then
                                        home.invalidateBookCache(history_path, true)
                                    end
                                    home.rebuildActive()
                                end)
                            end
                            if item._zen_after_history_change then
                                UIManager:nextTick(item._zen_after_history_change)
                            end
                        end,
                    })
                end,
            },
        })
    end

    local dlg_title = dialog_cover_widget and "" or dialog_title
    if type(item._zen_widget_settings) == "function" then
        table.insert(buttons, {
            {
                text = icons.settings .. "  " .. _("Widget settings"),
                align = "left",
                callback = function()
                    close_dialog()
                    UIManager:nextTick(item._zen_widget_settings)
                end,
            },
        })
    end
    self_fc.file_dialog = new_context_menu_dialog{
        title = dlg_title ~= "" and dlg_title or nil,
        title_align = "center",
        buttons = apply_button_group_font(buttons),
        _added_widgets = dialog_cover_widget and { dialog_cover_widget } or nil,
        _zen_cover_widget = dialog_cover_widget and dialog_cover_widget[1][1],
    }
    UIManager:show(self_fc.file_dialog)
    return true
end
