-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

local icons = require("common/ui/icons/inline_icon_map")
local State = require("common/core/state")
local FILE_COUNT = "(%d+)%s*" .. icons.file_count
local FOLDER_COUNT = "(%d+)%s*" .. icons.folder_count
---@param zen_plugin ZenPlugin
local function apply_browser_list_item_layout(zen_plugin)
    local _plugin_ref = zen_plugin
    local Cover = require("common/books/cover_utils")
    local FileManager = require("apps/filemanager/filemanager")
    local RenderCache = require("common/data/cover_render_cache")
    local DecodeCache = require("common/data/cover_decode_cache")
    local now = require("common/core/zen_logger").now
    local METADATA_TTL_S = 30

    local BD = require("ui/bidi")
    local Blitbuffer = require("ffi/blitbuffer")
    local CenterContainer = require("ui/widget/container/centercontainer")
    local Device = require("device")
    local FrameContainer = require("ui/widget/container/framecontainer")
    local HorizontalGroup = require("ui/widget/horizontalgroup")
    local HorizontalSpan = require("ui/widget/horizontalspan")
    local IconWidget = require("ui/widget/iconwidget")
    local ImageWidget = require("ui/widget/imagewidget")
    local LeftContainer = require("ui/widget/container/leftcontainer")
    local OverlapGroup = require("ui/widget/overlapgroup")
    local ReadCollection = require("readcollection")
    local RightContainer = require("ui/widget/container/rightcontainer")
    local TextBoxWidget = require("ui/widget/textboxwidget")
    local TextWidget = require("ui/widget/textwidget")
    local VerticalGroup = require("ui/widget/verticalgroup")
    local VerticalSpan = require("ui/widget/verticalspan")
    local filemanagerutil = require("apps/filemanager/filemanagerutil")
    local ListFields = require("common/ui/library_list_fields")
    local book_status = require("common/books/book_status")
    local BookProgress = require("common/ui/book_progress")
    local FolderCover = require("modules/library/cover_art/folder_cover")
    local CoverWidget = require("modules/library/cover_art/cover_common")
    local library_font = require("common/ui/fonts/library_font")
    local util = require("util")
    local zen_utils = require("common/core/utils")
    local _ = require("gettext")

    local Screen = Device.screen
    local scale_by_size = Screen:scaleBySize(1000000) * (1 / 1000000)

    local function covers_suppressed(menu)
        return (menu and menu.no_refresh_covers == true)
            or State.suppress_filemanager_covers == true
    end

    local function is_selected(entry)
        local selected = FileManager.instance and FileManager.instance.selected_files
        return entry and entry.path and selected and selected[entry.path] == true
    end

    local function patchListMenu()
        local ListMenu = require("listmenu")
        local ListMenuItem = Cover.getUpvalue(ListMenu._updateItemsBuildUI, "ListMenuItem")
        if not ListMenuItem then return end
        if ListMenuItem._zen_bll_patched then return end

        local ok_bim, BookInfoManager = pcall(require, "bookinfomanager")
        if not ok_bim then return end

        local original_update = ListMenuItem.update

        local function update_original(item)
            if not is_selected(item.entry) then return original_update(item) end
            item.entry.dim = nil
            local ok, result = pcall(original_update, item)
            item.entry.dim = true
            if not ok then error(result) end
            return result
        end

        -- List mode folder row: the stock row, its name capped at two lines.
        local function update_list_folder(self, is_dir)
            local original_text = self.text
            if is_dir and not self.entry.is_go_up then
                self.text = FolderCover.title(self.entry, self.text, self.menu)
            end
            update_original(self)
            self.text = original_text
            if is_dir then
                -- Fix folder name widget (TextBoxWidget) overflowing to 3+ lines in list mode
                pcall(function()
                    local widget = self[1] and self[1][1] and self[1][1][2]
                    local wleft = widget and widget[1] and widget[1][1] and widget[1][1][2]
                    if wleft and wleft.height_adjust and wleft.getLineHeight then
                        local scale = library_font.getScale(18)
                        local dimen_h = self.height - 2
                        local fs = math.floor(20 * dimen_h * (1 / 64) / scale_by_size * scale + 0.5)
                        local max_scaled = math.max(1, math.floor(24 * scale + 0.5))
                        if fs > max_scaled then fs = max_scaled end

                        wleft:free(true)
                        wleft.face = library_font.getFace(fs)
                        wleft.fgcolor = Blitbuffer.COLOR_BLACK
                        -- TextBoxWidget:init's line height, without an extra layout pass.
                        local lh = math.floor((1 + (wleft.line_height or 0.3)) * wleft.face.size + 0.5)
                        wleft.height_adjust = false -- CRITICAL: prevent it from expanding
                        wleft.height = lh * 2
                        wleft:init() -- re-measure limited to max 2 lines
                    end
                end)
            end
        end

        -- Folder row in cover mode, up-folder included: icon or folder cover, name and counts.
        local function update_folder_row(self)
            local is_go_up = self.entry.is_go_up
            local underline_h = 1
            local dimen_h     = self.height - 2 * underline_h
            local text_safe_pad_top = math.max(2, Screen:scaleBySize(4))
            local text_safe_pad_bottom = math.max(2, Screen:scaleBySize(3))
            local content_h = math.max(1, dimen_h - text_safe_pad_top - text_safe_pad_bottom)
            local border_size = Cover.BORDER_SIZE
            local cover_v_pad = Screen:scaleBySize(4)
            local cover_zone_w = dimen_h
            local max_img  = dimen_h - 2 * border_size - 2 * cover_v_pad
            local ratio = Cover.getRatio()
            local cover_w = math.floor(max_img * ratio)

            local function _fontSize(nominal, max_size)
                local scale = library_font.getScale(18)
                local fs = math.floor(nominal * dimen_h * (1 / 64) / scale_by_size * scale + 0.5)
                if max_size then
                    local max_scaled = math.max(1, math.floor(max_size * scale + 0.5))
                    if fs >= max_scaled then return max_scaled end
                end
                return fs
            end

            -- Folder icon: open for up-folder, outline for regular directories
            local folder_icon = is_go_up and icons.folder_up or icons.settings_folders
            local cover_frame = FrameContainer:new{
                width = cover_w + 2 * border_size,
                height = max_img + 2 * border_size,
                margin = 0, padding = 0, bordersize = border_size,
                CenterContainer:new{
                    dimen = { w = cover_w, h = max_img },
                    TextWidget:new{
                        text = folder_icon,
                        face = library_font.getFace(_fontSize(20)),
                    },
                },
            }
            if not is_go_up and self.do_cover_image then
                -- Cached-only first paint; the shared hydration queue decodes later.
                local hydrating = self._zen_folder_hydrating == true
                local wants_preview = not covers_suppressed(self.menu)
                local deferred = wants_preview and not hydrating
                    and type(self.menu._zen_request_cover_hydration) == "function"
                local folder_result = FolderCover.build(
                    self.menu, self.entry, self.text, cover_w, max_img, {
                        load_covers = wants_preview,
                        cached_only = deferred,
                        allow_expensive = hydrating,
                        cover_specs = {
                            max_cover_w = cover_w,
                            max_cover_h = max_img,
                            uniform = true,
                        },
                    })
                if deferred and folder_result.needs_hydration then
                    FolderCover.queueHydration(self, "folder")
                end
                cover_frame = folder_result.frame
                self._zen_folder_count = folder_result.count > 0 and folder_result.count or nil
                self._foldercover_processed = true
                self._has_cover_image = folder_result.cover_count > 0
                if self._has_cover_image then self.menu._has_cover_images = true end
            end
            CoverWidget.decorate_cover_frame(cover_frame)
            local wleft = CenterContainer:new{
                dimen = { w = cover_zone_w, h = dimen_h },
                cover_frame,
            }
            self._cover_frame = cover_frame

            local pad_left = Screen:scaleBySize(6)
            local pad_right = Screen:scaleBySize(10)
            local left_offset = cover_zone_w + pad_left
            local fs_title = _fontSize(18, 21)
            fs_title = math.min(fs_title, math.max(9, math.floor(content_h * 0.45)))
            local title_text = is_go_up
                and (BD.mirroredUILayout() and BD.ltr("../ " .. icons.arrow_up) or icons.arrow_up .. "  ../")
                or BD.directory(FolderCover.title(self.entry, self.text, self.menu))

            local right_widgets = {}
            local right_w = 0
            local synthetic_count = (self.entry._zen_files or self.entry.series_items
                or (self.menu._zen_coll_list and self.entry.name))
                and self._zen_folder_count or nil
            if not is_go_up and (self.mandatory or synthetic_count) then
                local mandatory = self.mandatory
                local file_count = type(mandatory) == "number" and mandatory or 0
                local dir_count = 0
                if type(mandatory) == "string" then
                    file_count = tonumber(mandatory:match(FILE_COUNT)) or 0
                    dir_count = tonumber(mandatory:match(FOLDER_COUNT)) or 0
                end
                if synthetic_count then file_count = synthetic_count end
                local fs_right = _fontSize(16, 20)
                fs_right = math.min(fs_right, math.max(8, math.floor(content_h * 0.34)))
                if dir_count > 0 then
                    table.insert(right_widgets, TextWidget:new{
                        text = tostring(dir_count) .. " " .. (dir_count == 1 and _("Folder") or _("Folders")),
                        face = library_font.getFace(fs_right),
                        padding = 0,
                    })
                end
                table.insert(right_widgets, TextWidget:new{
                    text = tostring(file_count) .. " " .. (file_count == 1 and _("Book") or _("Books")),
                    face = library_font.getFace(fs_right),
                    padding = 0,
                })
                for _i, widget in ipairs(right_widgets) do
                    right_w = math.max(right_w, widget:getWidth())
                end
                local right_available = math.max(0, self.width - left_offset - 2 * pad_right)
                right_w = math.min(right_w, math.floor(right_available * 0.45))
            end

            local main_w = math.max(1, self.width - left_offset - right_w - 2 * pad_right)
            local line_probe = TextWidget:new{
                text = "Ag",
                face = library_font.getFace(fs_title),
                bold = true,
                padding = 0,
            }
            local title_h = math.min(content_h, line_probe:getSize().h * 2)
            line_probe:free()
            local wtitle = TextBoxWidget:new{
                text = title_text,
                face = library_font.getFace(fs_title),
                width = main_w,
                height = title_h,
                height_adjust = true,
                height_overflow_show_ellipsis = true,
                alignment = "left",
                bold = true,
                fgcolor = Blitbuffer.COLOR_BLACK,
            }
            local row_dimen = { w = self.width, h = dimen_h }
            local widget = OverlapGroup:new{
                dimen = row_dimen,
                LeftContainer:new{
                    dimen = { w = self.width, h = dimen_h },
                    HorizontalGroup:new{
                        wleft,
                        HorizontalSpan:new{ width = pad_left },
                        LeftContainer:new{
                            dimen = { w = main_w, h = dimen_h },
                            VerticalGroup:new{
                                VerticalSpan:new{ width = text_safe_pad_top },
                                wtitle,
                            },
                        },
                    },
                },
            }
            if #right_widgets > 0 then
                local right_stack = VerticalGroup:new{ align = "right" }
                table.insert(right_stack, VerticalSpan:new{ width = text_safe_pad_top })
                for _i, right_widget in ipairs(right_widgets) do
                    table.insert(right_stack, right_widget)
                end
                table.insert(widget, RightContainer:new{
                    dimen = row_dimen,
                    HorizontalGroup:new{
                        right_stack,
                        HorizontalSpan:new{ width = pad_right },
                    },
                })
            end
            if self._underline_container[1] then
                self._underline_container[1]:free()
            end
            self._underline_container[1] = VerticalGroup:new{
                VerticalSpan:new{ width = underline_h },
                widget,
            }
            self.bookinfo_found = true
            self.init_done = true
        end

        -- Book row geometry: a squared cover zone as in stock list mode.
        local function book_geometry(self)
            local L = {}
            local underline_h = 1 -- matches self.underline_h in ListMenuItem:init()
            local dimen_h = self.height - 2 * underline_h
            local border_size = Cover.BORDER_SIZE
            local cover_v_pad = Screen:scaleBySize(4)  -- top+bottom breathing room
            local cover_zone_w = dimen_h  -- squared, identical to stock list mode
            local max_img = dimen_h - 2 * border_size - 2 * cover_v_pad
            local ratio = Cover.getRatio()
            local cover_w = math.floor(max_img * ratio)

            -- Font sizing identical to listmenu.lua's internal _fontSize closure.
            local function _fontSize(nominal, max_size)
                local scale = library_font.getScale(18)
                local fs = math.floor(nominal * dimen_h * (1 / 64) / scale_by_size * scale + 0.5)
                if max_size then
                    local max_scaled = math.max(1, math.floor(max_size * scale + 0.5))
                    if fs >= max_scaled then return max_scaled end
                end
                return fs
            end
            L.underline_h, L.dimen_h, L.border_size = underline_h, dimen_h, border_size
            L.cover_zone_w, L.max_img, L.cover_w = cover_zone_w, max_img, cover_w
            L._fontSize = _fontSize
            return L
        end

        -- Text colour, dimmed for a deleted file, and the cover.
        local function build_book_cover(self, filepath, L)
            local real_cover, full, cover_w = L.real_cover, L.full, L.cover_w
            local max_img, border_size, cover_zone_w = L.max_img, L.border_size, L.cover_zone_w
            local dimen_h, bookinfo = L.dimen_h, L.bookinfo
            local file_deleted = self.entry.dim and not is_selected(self.entry)
            local fgcolor = file_deleted and Blitbuffer.COLOR_DARK_GRAY or Blitbuffer.COLOR_BLACK

            -- Cover image (left zone).
            local wleft

            if self.do_cover_image then
                -- Same final-render cache as mosaic: lease the exact bitmap, and
                -- read the cover BLOB only when no reusable render exists.
                local cover_bb, cache_owned, cache_key
                if real_cover and not full then
                    cover_bb = RenderCache:getShared(filepath, cover_w, max_img)
                    cache_owned = cover_bb ~= nil
                    if not cover_bb and RenderCache:hasReusable(filepath, cover_w, max_img) then
                        cover_bb = RenderCache:get(filepath, cover_w, max_img)
                    end
                    if not cover_bb then full = BookInfoManager:getBookInfo(filepath, true) end
                end
                if real_cover and not cover_bb and full and full.cover_bb then
                    cover_bb, cache_owned = RenderCache:renderShared(
                        filepath, full.cover_bb, cover_w, max_img)
                    full.cover_bb = nil
                end
                cache_key = cache_owned and filepath or nil
                if not cover_bb then
                    -- No cover or not yet fetched - use unified placeholder generator
                    local generated = { Cover.genCoverShared(
                        filepath, cover_w, max_img, nil, bookinfo) }
                    cover_bb, cache_owned, cache_key = generated[1], generated[4], generated[5]
                end
                local wimage = ImageWidget:new{
                    image = cover_bb,
                    image_disposable = not cache_owned,
                    width = cover_w,
                    height = max_img,
                    scale_factor = 1,
                }
                if cache_owned then RenderCache:releaseOnFree(wimage, cache_key, cover_bb) end
                wimage:_render()
                local cover_frame = FrameContainer:new{
                    width = cover_w + 2 * border_size,
                    height = max_img + 2 * border_size,
                    margin = 0, padding = 0, bordersize = border_size,
                    dim = file_deleted,
                    CenterContainer:new{
                        dimen = { w = cover_w, h = max_img },
                        wimage,
                    },
                }
                CoverWidget.decorate_cover_frame(cover_frame)
                wleft = CenterContainer:new{
                    dimen = { w = cover_zone_w, h = dimen_h },
                    cover_frame,
                }
                self._cover_frame = cover_frame
                self.menu._has_cover_images = true
                self._has_cover_image = true
            end
            L.fgcolor, L.wleft = fgcolor, wleft
        end

        -- Enabled fields, title, authors and series, read status and progress, and tags.
        local function read_book_fields(self, filepath, L)
            local bookinfo = L.bookinfo
            local book_info = self.menu.getBookInfo(filepath)
            self.been_opened = book_info.been_opened

            local plugin = _plugin_ref
            local list_cfg = plugin and plugin.config and plugin.config.browser_list_item_layout
            local field_order = ListFields.order(list_cfg)
            local show = {}
            for _i, id in ipairs(field_order) do show[id] = ListFields.enabled(list_cfg, id) end
            local filename = select(2, util.splitFilePathName(filepath))
            local filename_without_suffix, filetype = filemanagerutil.splitFileNameType(filename)

            local title   = (not self.do_filename_only and not bookinfo.ignore_meta and bookinfo.title) or filename_without_suffix
            local authors = (not bookinfo.ignore_meta and bookinfo.authors)
            local series  = (not bookinfo.ignore_meta and bookinfo.series)
            local series_index = (not bookinfo.ignore_meta and bookinfo.series_index)

            title   = title   and BD.auto(title)   or BD.filename(filename_without_suffix)
            title = zen_utils.truncateUtf8(title, 61, "…")
            authors = authors and BD.auto(authors)

            local series_str
            if series then
                series = BD.auto(series)
                series_index = tonumber(series_index)
                series_str = series_index and string.format("#%.4g – %s", series_index, series) or series
            end

            -- Progress / right widget.
            local status_data = book_status.getFileStatusData(filepath, book_info)
            local percent_finished = status_data.percent_finished
            -- Reuse the status lookup's sidecar; avoids a DocSettings parse per row per redraw.
            local pages = show.pages and zen_utils.getStablePageCount(filepath, book_info.pages or bookinfo.pages, {
                doc_settings = status_data.doc_settings,
                sidecar_checked = status_data.sidecar_checked,
                book_info = status_data.book_info,
                book_info_checked = status_data.book_info ~= nil or status_data.doc_settings ~= nil,
            })
            local display_status = status_data.display_status or status_data.effective_status
            local is_new = display_status == "new"
            self._zen_effective_status = display_status

            local status_label, progress_str, progress_ratio
            if is_new then
                status_label = _("New")
            elseif display_status == "tbr" then
                status_label = _("To Be Read")
                progress_str = icons.tbr
            elseif display_status == "complete" then
                status_label = _("Finished")
                progress_str = icons.finished
            elseif display_status == "abandoned" then
                status_label = _("On hold")
                progress_str = icons.on_hold
            elseif percent_finished and list_cfg and list_cfg.show_progress_bar == false then
                status_label = string.format(_("%d%% Read"), math.floor(100 * percent_finished))
            elseif percent_finished then
                progress_ratio = percent_finished
                status_label = string.format("%d%%", math.floor(100 * percent_finished))
            else
                status_label = _("Reading")
            end

            if not show.read_status then status_label, progress_str = nil, nil end

            -- Book tags (Calibre keywords), only in "list with metadata" mode.
            local tags_str
            if show.tags and not self.do_filename_only
                and not bookinfo.ignore_meta and bookinfo.keywords
                and bookinfo.keywords ~= "" then
                -- Normalize any separator (newline, semicolon, " · ") to ", "
                tags_str = bookinfo.keywords
                    :gsub("%s*[\n;]%s*", ", ")
                    :gsub("%s+·%s+", ", ")
                    :gsub("^,%s*", ""):gsub(",%s*$", "")
            end
            L.list_cfg, L.field_order, L.show = list_cfg, field_order, show
            L.filename, L.filetype, L.title = filename, filetype, title
            L.authors, L.series_str, L.status_label = authors, series_str, status_label
            L.progress_str, L.progress_ratio, L.pages = progress_str, progress_ratio, pages
            L.tags_str = tags_str
        end

        -- Font sizes, and the right column (status, pages, file type) clamped to its share of the row.
        local function build_right_column(self, L)
            local dimen_h, _fontSize, cover_zone_w = L.dimen_h, L._fontSize, L.cover_zone_w
            local status_label, progress_str, progress_ratio = L.status_label, L.progress_str, L.progress_ratio
            local fgcolor, show, pages = L.fgcolor, L.show, L.pages
            local filetype = L.filetype
            local pad_left  = self.do_cover_image and Screen:scaleBySize(6) or Screen:scaleBySize(10)
            local pad_right = Screen:scaleBySize(10)
            local fs_title   = _fontSize(18, 21)
            local fs_meta    = _fontSize(14, 18)
            local fs_right   = _fontSize(14, 18)
            local text_safe_pad_top = math.max(2, Screen:scaleBySize(4))
            local text_safe_pad_bottom = math.max(2, Screen:scaleBySize(3))
            local content_h = math.max(1, dimen_h - text_safe_pad_top - text_safe_pad_bottom)

            -- Keep text readable but bounded to the usable content height.
            fs_title = math.min(fs_title, math.max(9, math.floor(content_h * 0.45)))
            fs_meta = math.min(fs_meta, math.max(8, math.floor(content_h * 0.34)))
            fs_right = math.min(fs_right, math.max(8, math.floor(content_h * 0.34)))

            local left_offset = self.do_cover_image and (cover_zone_w + pad_left) or pad_left

            -- Step 1: natural widths of the right column.
            local status_nat_w, pages_nat_w = 0, 0
            local fs_pages = math.max(7, fs_right - 2)
            local pages_str
            -- Status = optional lead (icon or progress bar) + label.
            local status_text = status_label and (progress_str and " " .. status_label or status_label)
            local bar_w, bar_h, bar_gap = Screen:scaleBySize(130), math.max(3, Screen:scaleBySize(8)), Screen:scaleBySize(6)
            local lead_nat_w, label_nat_w = 0, 0
            if status_label then
                if progress_str then
                    local icon_probe = TextWidget:new{
                        text    = progress_str,
                        face    = library_font.getFace(fs_right),
                        fgcolor = fgcolor,
                        padding = 0,
                    }
                    lead_nat_w = icon_probe:getWidth()
                    icon_probe:free()
                elseif progress_ratio then
                    lead_nat_w = bar_w + bar_gap
                end
                local label_probe = TextWidget:new{
                    text    = status_text,
                    face    = library_font.getFace(fs_right),
                    fgcolor = fgcolor,
                    padding = 0,
                }
                label_nat_w = label_probe:getWidth()
                label_probe:free()
                status_nat_w = lead_nat_w + label_nat_w
            end
            if show.pages and pages and pages > 0 and not self.do_filename_only then
                pages_str = zen_utils.formatPageCount(pages, true)
                local pages_probe = TextWidget:new{
                    text    = pages_str,
                    face    = library_font.getFace(fs_pages),
                    padding = 0,
                }
                pages_nat_w = pages_probe:getWidth()
                pages_probe:free()
            end

            local wright_filetype
            if show.filetype and not self.do_filename_only and filetype ~= "" then
                wright_filetype = TextWidget:new{
                    text    = filetype:upper(),
                    face    = library_font.getFace(fs_pages),
                    fgcolor = fgcolor,
                    padding = 0,
                }
            end

            -- Clamp right-column width so oversized fonts do not push content outside row.
            local right_available = math.max(0, self.width - left_offset - 2 * pad_right)
            local max_right_w = math.floor(right_available * 0.45)
            local wright_w = math.max(status_nat_w, pages_nat_w,
                wright_filetype and wright_filetype:getWidth() or 0)
            if max_right_w > 0 then
                wright_w = math.min(wright_w, max_right_w)
            end
            if wright_filetype then wright_filetype:setMaxWidth(math.max(1, wright_w)) end

            -- Step 2: right-column widgets at the clamped width.
            local wright_status, wright_pages
            if status_label and wright_w > 0 then
                local lead, lead_w = nil, lead_nat_w
                if progress_str then
                    lead = TextWidget:new{
                        text    = progress_str,
                        face    = library_font.getFace(fs_right),
                        fgcolor = fgcolor,
                        padding = 0,
                    }
                elseif progress_ratio then
                    -- Bar shrinks first so the percentage stays readable.
                    local fit_w = math.max(1, math.min(bar_w, wright_w - label_nat_w - bar_gap))
                    lead_w = fit_w + bar_gap
                    lead = HorizontalGroup:new{
                        BookProgress.bar(progress_ratio, fit_w, bar_h),
                        HorizontalSpan:new{ width = bar_gap },
                    }
                end
                local label = TextWidget:new{
                    text      = status_text,
                    face      = library_font.getFace(fs_right),
                    fgcolor   = fgcolor,
                    padding   = 0,
                    max_width = math.max(1, wright_w - lead_w),
                }
                wright_status = lead and HorizontalGroup:new{ lead, label } or label
            end
            if pages_str and wright_w > 0 then
                wright_pages = TextWidget:new{
                    text      = pages_str,
                    face      = library_font.getFace(fs_pages),
                    fgcolor   = fgcolor,
                    padding   = 0,
                    max_width = math.max(1, wright_w),
                }
            end

            local main_w = math.max(1, self.width - left_offset - wright_w - 2 * pad_right)
            L.pad_right, L.fs_title, L.fs_meta = pad_right, fs_title, fs_meta
            L.text_safe_pad_top, L.content_h, L.left_offset = text_safe_pad_top, content_h, left_offset
            L.wright_filetype, L.wright_status, L.wright_pages = wright_filetype, wright_status, wright_pages
            L.main_w = main_w
        end

        -- Title and the enabled metadata that fit under it, in their saved order.
        local function build_text_column(self, L)
            local fs_title, fs_meta, main_w = L.fs_title, L.fs_meta, L.main_w
            local content_h, fgcolor, show = L.content_h, L.fgcolor, L.show
            local title, authors, tags_str = L.title, L.authors, L.tags_str
            local series_str, filename, bookinfo = L.series_str, L.filename, L.bookinfo
            local field_order, text_safe_pad_top, dimen_h = L.field_order, L.text_safe_pad_top, L.dimen_h
            local left_offset = L.left_offset
            local function make_text_line(text, bold_flag)
                return TextBoxWidget:new{
                    text = text,
                    face = bold_flag and library_font.getFace(fs_title) or library_font.getFace(fs_meta),
                    width = main_w,
                    height = content_h,          -- will shrink via height_adjust
                    height_adjust = true,
                    height_overflow_show_ellipsis = true,
                    alignment = "left",
                    bold = bold_flag or false,
                    fgcolor = fgcolor,
                }
            end

            local wtitle = show.title and make_text_line(title, true) or nil

            -- Authors: single line, truncated with ellipsis
            local wauthors
            if show.authors and authors and not self.do_filename_only then
                wauthors = TextWidget:new{
                    text      = authors:gsub("\n", ", "),
                    face      = library_font.getFace(fs_meta),
                    max_width = main_w,
                    fgcolor   = fgcolor,
                    padding   = 0,
                }
            end

            -- Tags: single line under author, left column
            local wtags_left
            if show.tags and tags_str then
                wtags_left = TextWidget:new{
                    text      = tags_str,
                    face      = library_font.getFace(math.max(7, fs_meta - 2)),
                    max_width = main_w,
                    fgcolor   = fgcolor,
                    padding   = 0,
                }
            end

            local wseries
            if show.series and series_str and not self.do_filename_only then
                wseries = TextWidget:new{
                    text      = series_str,
                    face      = library_font.getFace(fs_meta),
                    max_width = main_w,
                    fgcolor   = fgcolor,
                    padding   = 0,
                }
            end

            local text_widgets = { title = wtitle, authors = wauthors, series = wseries, tags = wtags_left }
            local extra_text = {
                filename = show.filename and BD.filename(filename) or nil,
                language = show.language and not bookinfo.ignore_meta and bookinfo.language or nil,
                file_size = show.file_size and util.getFriendlySize(self.entry.attr and self.entry.attr.size or bookinfo.filesize) or nil,
            }
            for id, text in pairs(extra_text) do
                if show[id] and text and text ~= "" then
                    text_widgets[id] = TextWidget:new{
                        text = text, face = library_font.getFace(fs_meta), max_width = main_w,
                        fgcolor = fgcolor, padding = 0,
                    }
                end
            end

            -- Reserve the title, then fit the enabled metadata in its saved order.
            local title_min_h = wtitle and math.min(content_h, wtitle:getSize().h) or 0
            local optional_budget = math.max(0, content_h - title_min_h)
            local used_optional_h = 0
            for _i, id in ipairs(field_order) do
                local widget = id ~= "title" and text_widgets[id]
                if widget then
                    local h = widget:getSize().h
                    if used_optional_h + h <= optional_budget then
                        used_optional_h = used_optional_h + h
                    else
                        widget:free()
                        text_widgets[id] = nil
                    end
                end
            end
            if wtitle then
                wtitle.height = math.max(1, content_h - used_optional_h)
                wtitle:free(true)
                wtitle:init()
            end
            local text_stack = VerticalGroup:new{ align = "left" }
            for _i, id in ipairs(field_order) do
                if text_widgets[id] then table.insert(text_stack, text_widgets[id]) end
            end
            if #text_stack == 0 then
                table.insert(text_stack, VerticalSpan:new{ width = 0 })
            end

            local text_stack_container = VerticalGroup:new{ align = "left" }
            table.insert(text_stack_container, VerticalSpan:new{ width = text_safe_pad_top })
            table.insert(text_stack_container, text_stack)

            local wmain = LeftContainer:new{
                dimen = { w = self.width, h = dimen_h },
                HorizontalGroup:new{
                    HorizontalSpan:new{ width = left_offset },
                    LeftContainer:new{
                        dimen = { w = main_w, h = dimen_h },
                        text_stack_container,
                    },
                },
            }
            L.wmain = wmain
        end

        -- Cover, text and right column in one row, with the favorite star, under the underline.
        local function compose_book_row(self, filepath, L)
            local dimen_h, wmain, wleft = L.dimen_h, L.wmain, L.wleft
            local wright_status, wright_pages, wright_filetype = L.wright_status, L.wright_pages, L.wright_filetype
            local text_safe_pad_top, field_order, content_h = L.text_safe_pad_top, L.field_order, L.content_h
            local pad_right, underline_h = L.pad_right, L.underline_h
            local row_dimen = { w = self.width, h = dimen_h }
            local widget = OverlapGroup:new{
                dimen = row_dimen,
                wmain,
            }

            if wleft then
                table.insert(widget, 1, wleft)
            end

            local right_widgets = {
                read_status = wright_status, pages = wright_pages,
                filetype = wright_filetype,
            }
            local right_stack = VerticalGroup:new{ align = "right" }
            table.insert(right_stack, VerticalSpan:new{ width = text_safe_pad_top })
            local right_h = 0
            for _i, id in ipairs(field_order) do
                local right_widget = right_widgets[id]
                if right_widget then
                    local h = right_widget:getSize().h
                    if right_h + h <= content_h then
                        table.insert(right_stack, right_widget)
                        right_h = right_h + h
                    else
                        right_widget:free()
                    end
                end
            end
            if #right_stack > 1 then
                table.insert(widget, RightContainer:new{
                    dimen = row_dimen,
                    HorizontalGroup:new{
                        right_stack,
                        HorizontalSpan:new{ width = pad_right },
                    },
                })
            end

            -- Favorite star, top-right corner.
            local favorites = ReadCollection.default_collection_name or "favorites"
            if self.menu.name ~= "collections"
                and ReadCollection:isFileInCollection(filepath, favorites) then
                local star_pad = Screen:scaleBySize(3)
                -- Scale star to ~40% of row height (capped at 22) so it shrinks on
                -- short rows (12 items/page) instead of overflowing.
                local star_sz = math.max(1, math.min(Screen:scaleBySize(22), math.floor(dimen_h * 0.4)))
                local star_icon = IconWidget:new{
                    icon = "star.empty",
                    width = star_sz,
                    height = star_sz,
                    alpha = true,
                    overlap_align = "right",
                }
                -- overlap_align on the child positions it at the right edge of the parent OverlapGroup.
                table.insert(widget, OverlapGroup:new{
                    dimen = { w = row_dimen.w - star_pad, h = star_sz },
                    allow_mirroring = false,
                    star_icon,
                })
            end

            if self._underline_container[1] then
                self._underline_container[1]:free()
            end
            self._underline_container[1] = VerticalGroup:new{
                VerticalSpan:new{ width = underline_h },
                widget,
            }

            self.bookinfo_found = true
            self.init_done = true
        end

        function ListMenuItem:update()
            local is_dir = not (self.entry.is_file or self.entry.file)
            -- Intercept list mode (no covers) to fix directory text wrapping
            if not self.do_cover_image and is_dir then
                update_list_folder(self, is_dir)
                return
            end

            if is_dir then
                -- Render all directory rows (up-folder and regular folders) with the
                -- same padded layout so long names never overlap the top separator.
                update_folder_row(self)
                return
            end

            -- filepath set in ListMenuItem:init()
            local filepath = self.filepath
            if not filepath then
                return update_original(self)
            end

            local L = book_geometry(self)
            local cover_w, max_img = L.cover_w, L.max_img

            -- Attempt to get bookinfo (without cover) first to check availability.
            local bookinfo = DecodeCache:getFreshMetadata(filepath, now(), METADATA_TTL_S)
                or BookInfoManager:getBookInfo(filepath, false)

            -- If not yet indexed fall back to the original renderer so the
            -- loading hint ("…") is shown and the item queues for extraction.
            if not bookinfo then
                return update_original(self)
            end

            -- Set cover_specs early so that when we fall through to original_update
            -- (below), extraction is queued with our portrait specs rather than the
            -- stock square ones.
            local cover_specs
            if self.do_cover_image then
                cover_specs = {
                    max_cover_w = cover_w,
                    max_cover_h = max_img,
                }
                self.menu.cover_specs = cover_specs
            end

            -- Mirror stock CoverBrowser: if cover hasn't been fetched yet, defer so
            -- the item is added to items_to_update and extraction is queued.
            if self.do_cover_image and not bookinfo.cover_fetched then
                return update_original(self)
            end

            local want_cover = self.do_cover_image and not covers_suppressed(self.menu)
            local real_cover = want_cover and bookinfo.has_cover and not bookinfo.ignore_cover

            -- Mirror stock: if the cached thumbnail is too small for our specs
            -- (e.g. first extracted in mosaic mode at a smaller size), fall through
            -- so KOReader queues a re-extraction at the correct cover_specs.
            -- Providers may only fill cover dimensions on a full read, so confirm there.
            local full
            if real_cover and BookInfoManager.isCachedCoverInvalid(bookinfo, cover_specs) then
                full = BookInfoManager:getBookInfo(filepath, true)
                if full and full.cover_bb
                        and BookInfoManager.isCachedCoverInvalid(full, cover_specs) then
                    full.cover_bb:free()
                    RenderCache:drop(filepath)
                    return update_original(self)
                end
            end
            L.bookinfo, L.real_cover, L.full = bookinfo, real_cover, full
            build_book_cover(self, filepath, L)
            read_book_fields(self, filepath, L)
            build_right_column(self, L)
            build_text_column(self, L)
            compose_book_row(self, filepath, L)
        end

        -- Suppress stock hints and apply the configured finished-book dimming.
        local orig_paintTo = ListMenuItem.paintTo
        if orig_paintTo then
            function ListMenuItem:paintTo(bb, x, y)
                local plug = _plugin_ref
                local entry = self.entry
                local config = plug and type(plug.config) == "table" and plug.config or {}
                local effective_status = (entry and entry._zen_effective_status)
                    or self._zen_effective_status
                    or book_status.getEffectiveStatus(
                        self.status or (entry and entry.status),
                        self.percent_finished or (entry and entry.percent_finished))
                local badges = config.browser_cover_badges
                local dim_finished = type(badges) == "table"
                    and badges.dim_finished_books == true
                    and effective_status == "complete"
                CoverWidget.set_dimmed_border(self._cover_frame, dim_finished)
                local saved_do_hint, saved_has_desc = self.do_hint_opened, self.has_description
                self.do_hint_opened, self.has_description = false, false
                orig_paintTo(self, bb, x, y)
                self.do_hint_opened, self.has_description = saved_do_hint, saved_has_desc

                local folder = config.browser_folder_cover or {}
                if self.do_cover_image and folder.show_spine_lines == true
                        and entry and not entry.is_go_up
                        and not FolderCover.isBook(entry) and self._cover_frame then
                    local features = config.features or {}
                    FolderCover.paintSpines(bb, self._cover_frame, x, y, {
                        orientation = "left",
                        rounded = features.browser_cover_rounded_corners == true,
                    })
                end
                local frame = self._cover_frame
                if dim_finished and frame and frame.dimen then
                    local border = frame.bordersize or 0
                    local width = frame.dimen.w - 2 * border
                    local height = frame.dimen.h - 2 * border
                    if width > 0 and height > 0 then
                        bb:lightenRect(frame.dimen.x + border, frame.dimen.y + border,
                            width, height, 0.4)
                    end
                end
                if is_selected(entry) then
                    local border = math.max(3, Screen:scaleBySize(3))
                    local inset = math.max(border, Screen:scaleBySize(4))
                    local radius = CoverWidget.rounded_enabled() and Screen:scaleBySize(8) or 0
                    bb:paintBorder(x + inset, y + inset,
                        self.width - 2 * inset, self.height - 2 * inset,
                        border, Blitbuffer.COLOR_BLACK, radius)
                end
            end
        end
        ListMenuItem._zen_bll_patched = true
    end

    -- CoverMenu's _updateItemsBuildUI inserts shared LineWidgets around items: always strip the first and last,
    -- all with hide_list_borders. Wrapped on the CoverMenu prototype so get_upvalue() chains elsewhere stay intact.

    local function isHideAllBorders()
        local p = _plugin_ref
        return p
            and type(p.config) == "table"
            and type(p.config.browser_list_item_layout) == "table"
            and p.config.browser_list_item_layout.hide_list_borders == true
    end

    local function stripListBorders(menu)
        local ig = menu.item_group
        if not ig or #ig == 0 then return end

        if isHideAllBorders() then
            for i = #ig, 1, -1 do
                if ig[i] and ig[i].background then
                    table.remove(ig, i)
                end
            end
        else
            -- Remove only the first and last LineWidgets (top/bottom borders)
            if ig[#ig] and ig[#ig].background then
                table.remove(ig, #ig)
            end
            if ig[1] and ig[1].background then
                table.remove(ig, 1)
            end
        end
    end

    -- Required here so the setupLayout closure can reference it for dynamic dispatch.
    local FileChooser = require("ui/widget/filechooser")

    local ok_cm, CoverMenu = pcall(require, "covermenu")
    if ok_cm and CoverMenu and not CoverMenu._zen_strip_list_borders_patched then
        CoverMenu._zen_strip_list_borders_patched = true
        local orig_cm_updateItems = CoverMenu.updateItems
        function CoverMenu:updateItems(...)
            orig_cm_updateItems(self, ...)
            stripListBorders(self)
        end
        -- No class-level FileChooser.updateItems wrap: CoverBrowser replaces it on
        -- every mode switch (CoverMenu.updateItems <-> _FileChooser_updateItems_orig),
        -- so any captured static reference goes stale. Dynamic dispatch (below) handles it.
    end

    -- Apply immediately: at plugin init time listmenu may already be loaded by CoverBrowser.
    -- This ensures BLL is active before History/Collections views are first shown,
    -- and avoids the fragile FileManager.setupLayout timing race.
    patchListMenu()

    -- Hook FileManager:setupLayout as a safety-net fallback (e.g., listmenu loads later
    -- or we return from the reader and layout is re-run). patchListMenu() is idempotent.
    local orig_fm_setupLayout = FileManager.setupLayout

    FileManager.setupLayout = function(self)
        orig_fm_setupLayout(self)
        patchListMenu()
        -- Instance wrapper that looks FileChooser.updateItems up at call time: CoverBrowser swaps it on every
        -- classic<->cover toggle, and a stale CoverMenu.updateItems on a classic instance crashes KOReader.
        local fc = self.file_chooser
        if fc and fc.updateItems then
            if fc._zen_strip_list_borders_fn ~= fc.updateItems then
                local function zen_fc_updateItems(s, ...)
                    FileChooser.updateItems(s, ...)
                    stripListBorders(s)
                end
                fc._zen_strip_list_borders_fn = zen_fc_updateItems
                fc.updateItems = zen_fc_updateItems
            end
            -- setupLayout already called updateItems before our wrapper was installed,
            -- so strip the current item_group now (covers return-from-reader).
            stripListBorders(fc)
        end
    end

    -- Restart fix: FileManager may already be on screen before the plugin loaded.
    -- Strip borders from the existing item_group immediately.
    local fm = FileManager.instance
    if fm and fm.file_chooser then
        local UIManager = require("ui/uimanager")
        stripListBorders(fm.file_chooser)
        UIManager:setDirty(fm.file_chooser, "ui")
    end
end

return { apply = apply_browser_list_item_layout }
