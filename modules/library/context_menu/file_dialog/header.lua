-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- The dialog's header: cover beside title, authors, series, tags and pages (or a folder's book count).
return function(ctx)
    local BD = require("ui/bidi")
    local Blitbuffer = require("ffi/blitbuffer")
    local Cover = require("common/books/cover_utils")
    local Device = require("device")
    local FrameContainer = require("ui/widget/container/framecontainer")
    local Geom = require("ui/geometry")
    local HorizontalGroup = require("ui/widget/horizontalgroup")
    local HorizontalSpan = require("ui/widget/horizontalspan")
    local LeftContainer = require("ui/widget/container/leftcontainer")
    local TextWidget = require("ui/widget/textwidget")
    local UIManager = require("ui/uimanager")
    local VerticalGroup = require("ui/widget/verticalgroup")
    local VerticalSpan = require("ui/widget/verticalspan")
    local _ = require("gettext")
    local library_font = require("common/ui/fonts/library_font")
    local zen_plugin, item, is_file = ctx.zen_plugin, ctx.item, ctx.is_file
    local is_kindle_book, is_virtual_folder = ctx.is_kindle_book, ctx.is_virtual_folder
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
        local plug = zen_plugin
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
                face = library_font.getScaledFace(fs_title),
                bold = true,
                max_width = text_col_w,
            })
        end
        if authors_str then
            table.insert(vstack, VerticalSpan:new{ width = Screen:scaleBySize(2) })
            table.insert(vstack, TextWidget:new{
                text = authors_str,
                face = library_font.getScaledFace(fs_authors),
                max_width = text_col_w,
            })
        end
        if is_kindle_book then
            table.insert(vstack, VerticalSpan:new{ width = Screen:scaleBySize(2) })
            table.insert(vstack, TextWidget:new{
                text = _("Kindle Library"),
                face = library_font.getScaledFace(fs_tags),
                fgcolor = Blitbuffer.COLOR_GRAY_3,
                max_width = text_col_w,
            })
        end
        if series_str_arg then
            table.insert(vstack, VerticalSpan:new{ width = Screen:scaleBySize(2) })
            table.insert(vstack, TextWidget:new{
                text = series_str_arg,
                face = library_font.getScaledFace(fs_authors),
                fgcolor = Blitbuffer.COLOR_GRAY_3,
                max_width = text_col_w,
            })
        end
        if tags_str_arg and tags_str_arg ~= "" then
            table.insert(vstack, VerticalSpan:new{ width = Screen:scaleBySize(3) })
            table.insert(vstack, TextWidget:new{
                text = tags_str_arg,
                face = library_font.getScaledFace(fs_tags),
                fgcolor = Blitbuffer.COLOR_GRAY_3,
                max_width = text_col_w,
            })
        end
        if pages_str_arg then
            table.insert(vstack, VerticalSpan:new{ width = Screen:scaleBySize(3) })
            table.insert(vstack, TextWidget:new{
                text = pages_str_arg,
                face = library_font.getScaledFace(fs_tags),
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
            dimen = Geom:new{ w = avail_w, h = math.max(framed_h, vstack:getSize().h) },
            HorizontalGroup:new{
                align = "center",
                cover_component,
                HorizontalSpan:new{ width = gap },
                vstack,
            },
        }
    end

    local pages_str
    local function book_header()
        local ok, BookInfoManager = pcall(require, "bookinfomanager")
        local title_str, authors_str, tags_str_local, series_str_local
        if ok then
            local bookinfo = BookInfoManager:getBookInfo(ctx.file, true)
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
                                local ds = DocSettings:open(ctx.file)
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
                local cover_bb, w, h = Cover.makeCover(ctx.file, nil, {
                    is_folder = false,
                    width = cover_max_w,
                    height = cover_max_h,
                })

                if cover_bb then
                    -- cover_bb is already scaled to target dimensions, so sf = 1.0
                    dialog_cover_widget = makeSideBySide(
                        cover_bb, w, h, 1.0,
                        title_str or BD.filename(ctx.file:match("([^/]+)$")),
                        authors_str,
                        series_str_local,
                        tags_str_local,
                        pages_str,
                        function() showCoverFullscreen(ctx.file) end)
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
        dialog_title = text_str or BD.filename(ctx.file:match("([^/]+)$"))
    end

    local function folder_header()
        local is_series_group = is_virtual_folder
        local name = is_series_group
            and (item.text or item._zen_group_name or ctx.file)
            or (ctx.file:match("([^/]+)/?$") or ctx.file):gsub("/$", "")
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
            or ctx.file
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
                _cnt(ctx.file, 0)
                -- Library sources' books (a catalog's) in those folders; one
                -- that is also a file counted above isn't counted again.
                local ok_n, books = pcall(require("common/books/book_sources").booksWithoutFile,
                    counted_dirs, present)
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
                face = library_font.getScaledFace(20),
                bold = true,
                max_width = text_col_w,
            })
            if folder_count_str then
                table.insert(vstack, VerticalSpan:new{ width = Screen:scaleBySize(2) })
                table.insert(vstack, TextWidget:new{
                    text = folder_count_str,
                    face = library_font.getScaledFace(17),
                    max_width = text_col_w,
                })
            end
            if virtual_folder_str then
                table.insert(vstack, VerticalSpan:new{ width = Screen:scaleBySize(2) })
                table.insert(vstack, TextWidget:new{
                    text = virtual_folder_str,
                    face = library_font.getScaledFace(14),
                    fgcolor = Blitbuffer.COLOR_GRAY_3,
                    max_width = text_col_w,
                })
            end

            dialog_cover_widget = LeftContainer:new{
                dimen = Geom:new{ w = avail_w, h = math.max(framed_h, vstack:getSize().h) },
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
    local function placeholder_header()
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

        local final_bb = Cover.genCover(ctx.file, ph_w, ph_h)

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
            local plug = zen_plugin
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
                face = library_font.getScaledFace(20),
                bold = true,
                max_width = text_col_w,
            })
        end
        if sub_line then
            table.insert(vstack, VerticalSpan2:new{ width = Screen:scaleBySize(2) })
            table.insert(vstack, TextWidget2:new{
                text = sub_line,
                face = library_font.getScaledFace(17),
                max_width = text_col_w,
            })
        end
        if is_kindle_book then
            table.insert(vstack, VerticalSpan2:new{ width = Screen:scaleBySize(2) })
            table.insert(vstack, TextWidget2:new{
                text = _("Kindle Library"),
                face = library_font.getScaledFace(14),
                fgcolor = Blitbuffer2.COLOR_GRAY_3,
                max_width = text_col_w,
            })
        end
        if kindle_series_str then
            table.insert(vstack, VerticalSpan2:new{ width = Screen:scaleBySize(2) })
            table.insert(vstack, TextWidget2:new{
                text = kindle_series_str,
                face = library_font.getScaledFace(17),
                fgcolor = Blitbuffer2.COLOR_GRAY_3,
                max_width = text_col_w,
            })
        end
        if pages_str then
            table.insert(vstack, VerticalSpan2:new{ width = Screen:scaleBySize(3) })
            table.insert(vstack, TextWidget2:new{
                text = pages_str,
                face = library_font.getScaledFace(14),
                fgcolor = Blitbuffer2.COLOR_GRAY_3,
                max_width = text_col_w,
            })
        end

        dialog_cover_widget = LeftContainer2:new{
            dimen = Geom2:new{ w = avail_w, h = math.max(framed_h, vstack:getSize().h) },
            HorizontalGroup2:new{
                align = "center",
                ph_frame,
                HorizontalSpan2:new{ width = gap },
                vstack,
            },
        }
    end

    if is_file then book_header() else folder_header() end
    if not dialog_cover_widget then placeholder_header() end
    ctx.dialog_title, ctx.dialog_cover_widget, ctx.book_props = dialog_title, dialog_cover_widget, book_props
end
