local M = {}
local BookOpenTap = require("common/book_open_tap")
local Scale = require("common/ui/scale")
local BookStatus = require("common/book_status")
local icons = require("common/inline_icon_map")
local paths = require("common/paths")

local PagePlan = require("modules/menu/app_launcher/page_plan")
M.BOOK_COUNT = PagePlan.BOOK_COUNT
M.normalizeCount = PagePlan.normalizeCount
M.isEnabled = PagePlan.isEnabled

local function launcher_config(config)
    return type(config) == "table" and config or {}
end

function M.pagePosition(config, library_context, button_page_count)
    if not M.isEnabled(config, library_context) then return nil end
    local plan = PagePlan.build(button_page_count, config, library_context)
    for index, page in ipairs(plan) do
        if page.kind == "book_switcher" then return index end
    end
end

function M.rendererOptions(config)
    config = type(config) == "table" and config or {}
    local features = type(config.features) == "table" and config.features or {}
    local title_strip = type(config.mosaic_title_strip) == "table"
        and config.mosaic_title_strip or {}
    return {
        uniform = features.browser_cover_mosaic_uniform == true,
        show_title = title_strip.show_title == true,
        show_author = title_strip.show_author == true,
    }
end

function M.layout(opts)
    opts = opts or {}
    local Device = require("device")
    local TextWidget = require("ui/widget/textwidget")
    local cover_common = require("modules/filebrowser/patches/home/widgets/cover_common")
    local library_font = require("modules/filebrowser/patches/library_font")
    local Screen = Device.screen
    local width = math.max(1, tonumber(opts.width) or Screen:getWidth())
    local height = math.max(1, tonumber(opts.height) or Screen:getHeight())
    local padding = math.max(4, Screen:scaleBySize(8))
    local top_padding = padding + Screen:scaleBySize(8)
    local bottom_padding = opts.symmetric and top_padding or padding
    local gap = math.max(2, Screen:scaleBySize(opts.fill and 12 or 2))
    local inner_w = math.max(1, width - padding * 2)
    local max_content_h = math.max(1, height - top_padding - bottom_padding)
    local count = M.normalizeCount(opts.book_count)
    local columns = math.min(4, count)
    local render = M.rendererOptions(opts.config)
    local title_face = library_font.getFace(library_font.scaleValue(16))
    local author_face = library_font.getFace(library_font.scaleValue(13))
    local strip_padding = Screen:scaleBySize(3)
    local line_gap = Screen:scaleBySize(2)
    local strip_h = 0
    if render.show_title then
        local probe = TextWidget:new{
            text = "Ag", face = title_face, bold = true, padding = 0,
        }
        strip_h = strip_h + probe:getSize().h
        probe:free()
    end
    if render.show_title and render.show_author then strip_h = strip_h + line_gap end
    if render.show_author then
        local probe = TextWidget:new{ text = "Ag", face = author_face, padding = 0 }
        strip_h = strip_h + probe:getSize().h
        probe:free()
    end
    if strip_h > 0 then strip_h = strip_h + strip_padding * 2 end
    local function grid(cols)
        local rows = math.ceil(count / cols)
        local row_h = math.floor((max_content_h - gap * (rows - 1)) / rows)
        local cell_w = math.max(24, math.floor((inner_w - gap * (cols - 1)) / cols))
        return cell_w, math.max(1, row_h - strip_h)
    end
    local cell_w, cover_area_h
    if opts.fill then
        -- Pick the grid giving the largest 2:3 cover, uncapped
        local best_w = -1
        for cols = 1, count do
            local cw, ch = grid(cols)
            local cover_w = math.min(cw, ch * 2 / 3)
            if cover_w > best_w then
                best_w, columns, cell_w = cover_w, cols, cw
                cover_area_h = math.min(ch, math.floor(cover_w * 3 / 2))
            end
        end
    else
        cell_w, cover_area_h = grid(columns)
        cover_area_h = math.min(cover_area_h, Screen:scaleBySize(200))
    end
    local cover_border = cover_common.BORDER_SIZE
    return {
        width = width,
        height = height,
        padding = padding,
        top_padding = top_padding,
        bottom_padding = bottom_padding,
        gap = gap,
        columns = columns,
        inner_w = inner_w,
        cell_w = cell_w,
        cell_h = cover_area_h + strip_h,
        cover_area_h = cover_area_h,
        cover_border = cover_border,
        cover_max_w = math.max(18, cell_w - cover_border * 2),
        cover_max_h = math.max(28, cover_area_h - cover_border * 2),
        render = render,
        title_face = title_face,
        author_face = author_face,
        strip_padding = strip_padding,
        line_gap = line_gap,
        strip_h = strip_h,
    }
end

local function fallback_title(path)
    local filename = (path or ""):match("([^/\\]+)$") or path or ""
    return filename:gsub("%.[^%.]+$", "")
end

local function metadata_without_cover(info)
    if type(info) ~= "table" then return false end
    local copy = {}
    for key, value in pairs(info) do
        if key ~= "cover_bb" then copy[key] = value end
    end
    return copy
end

local function rakuyomi_metadata(path)
    local ok_rakuyomi, Rakuyomi = pcall(require, "modules/filebrowser/patches/rakuyomi")
    if not ok_rakuyomi or type(Rakuyomi.getMetadata) ~= "function" then return nil end
    local ok_metadata, metadata = pcall(Rakuyomi.getMetadata, path)
    return ok_metadata and metadata or nil
end

local function load_book(path, BookInfoManager)
    local info
    if BookInfoManager and type(BookInfoManager.getBookInfo) == "function" then
        local ok_info, loaded = pcall(BookInfoManager.getBookInfo, BookInfoManager, path, true)
        if ok_info then info = loaded end
    end

    local metadata = metadata_without_cover(info)
    local title = info and not info.ignore_meta and info.title or nil
    local authors = info and not info.ignore_meta and info.authors or nil
    local external = rakuyomi_metadata(path)
    if external then
        if metadata == false then metadata = {} end
        title = external.title or title
        authors = external.authors or authors
        for key, value in pairs(external) do
            if key ~= "cover_bb" and value ~= nil then metadata[key] = value end
        end
    end

    local has_real_cover = info and info.cover_fetched and info.has_cover
        and not info.ignore_cover or false
    local cover_bb
    if info and info.cover_bb then
        if has_real_cover and type(info.cover_bb.copy) == "function" then
            cover_bb = info.cover_bb:copy()
        end
        if type(info.cover_bb.free) == "function" then info.cover_bb:free() end
        info.cover_bb = nil
    end

    return {
        path = path,
        title = title and title ~= "" and title or fallback_title(path),
        authors = authors or "",
        cover_bb = cover_bb,
        cover_w = info and tonumber(info.cover_w) or nil,
        cover_h = info and tonumber(info.cover_h) or nil,
        has_real_cover = has_real_cover,
        bookinfo = metadata,
    }
end

function M.loadBooks(limit, exclude_path, config)
    local count = M.normalizeCount(limit)
    local cfg = launcher_config(config)
    local hidden = type(cfg.book_switcher_hidden) == "table" and cfg.book_switcher_hidden or {}
    local ok_history, ReadHistory = pcall(require, "readhistory")
    if not ok_history or not ReadHistory then return {} end
    if type(ReadHistory.reload) == "function" then
        pcall(ReadHistory.reload, ReadHistory, false)
    end

    local ok_lfs, lfs = pcall(require, "libs/libkoreader-lfs")
    local ok_bim, BookInfoManager = pcall(require, "bookinfomanager")
    if not ok_bim then BookInfoManager = nil end
    local BookSources = require("common/book_sources")
    local books = {}
    local seen = {}
    -- With books read elsewhere, from book sources.
    for _i, entry in ipairs(BookSources.mergeHistory(ReadHistory.hist)) do
        local path = entry and entry.file
        local is_book = type(path) == "string" and path ~= ""
            and not BookStatus.isImageFile(path)
        local is_file = is_book and paths.isInHomeDir(path)
            and (not ok_lfs or lfs.attributes(path, "mode") == "file")
        -- Books from a book source (Kindle, a plugin's catalog) have no file.
        if is_book and not is_file then is_file = BookSources.owns(path) end
        if is_file and path ~= exclude_path and not hidden[path] and not seen[path] then
            seen[path] = true
            if cfg.book_switcher_hide_finished == false
                    or BookStatus.getEffectiveStatusFromFile(path) ~= "complete" then
                books[#books + 1] = load_book(path, BookInfoManager)
                if #books >= count then break end
            end
        end
    end
    return books
end

function M.buildReader(opts)
    local Model = require("modules/menu/app_launcher/model")
    local UIManager = require("ui/uimanager")
    local cfg = Model.ensure()
    local panel, refs = M.build{
        width = opts.width, height = opts.height, config = opts.plugin.config,
        launcher_config = cfg, fill = opts.fill, symmetric = true, exclude_path = opts.ui.document.file,
        open_book = function(path, _cover, release_cover)
            release_cover()
            opts.close()
            require("common/settings_transition").close()
            UIManager:nextTick(function()
                if require("common/book_sources").open(path, opts.ui) then return end
                require("apps/filemanager/filemanagerutil").openFile(opts.ui, path)
            end)
        end,
        remove_book = function(path)
            cfg.book_switcher_hidden[path] = true
            Model.save(cfg)
            opts.refresh()
        end,
    }
    panel.layout = refs.layout_rows
    return panel, refs
end

function M.build(opts)
    opts = opts or {}
    local Blitbuffer = require("ffi/blitbuffer")
    local CenterContainer = require("ui/widget/container/centercontainer")
    local Device = require("device")
    local Font = require("ui/font")
    local Geom = require("ui/geometry")
    local GestureRange = require("ui/gesturerange")
    local HorizontalGroup = require("ui/widget/horizontalgroup")
    local HorizontalSpan = require("ui/widget/horizontalspan")
    local InputContainer = require("ui/widget/container/inputcontainer")
    local TextBoxWidget = require("ui/widget/textboxwidget")
    local TextWidget = require("ui/widget/textwidget")
    local UIManager = require("ui/uimanager")
    local VerticalGroup = require("ui/widget/verticalgroup")
    local VerticalSpan = require("ui/widget/verticalspan")
    local _ = require("gettext")
    local cover_common = require("modules/filebrowser/patches/home/widgets/cover_common")
    local SourceBadge = require("common/source_badge")

    local Screen = Device.screen
    local width = math.max(1, tonumber(opts.width) or Screen:getWidth())
    local height = math.max(1, tonumber(opts.height) or Screen:getHeight())
    local cfg = launcher_config(opts.launcher_config)
    local count = M.normalizeCount(cfg.book_switcher_count)
    local books = type(opts.books) == "table" and opts.books
        or M.loadBooks(count, opts.exclude_path, cfg)
    local layout = M.layout{
        width = width, height = height, config = opts.config,
        book_count = math.min(count, math.max(1, #books)), fill = opts.fill,
        symmetric = opts.symmetric,
    }
    local padding = layout.padding
    local top_padding = layout.top_padding
    local gap = layout.gap
    local inner_w = layout.inner_w
    local cell_w = layout.cell_w
    local render = layout.render
    local refs = { buttons = {}, layout_rows = {} }

    if #books == 0 then
        local message = TextBoxWidget:new{
            text = _("No books to switch to"),
            face = Font:getFace("smallinfofont", Scale.font(18)),
            width = math.max(1, inner_w - padding * 2),
            alignment = "center",
            alignment_strict = true,
            height_adjust = true,
        }
        local message_h = math.max(Screen:scaleBySize(56), message:getSize().h)
        return VerticalGroup:new{
            align = "center",
            VerticalSpan:new{ width = padding },
            CenterContainer:new{ dimen = Geom:new{ w = width, h = message_h }, message },
            VerticalSpan:new{ width = padding },
        }, refs
    end

    local title_face = layout.title_face
    local author_face = layout.author_face
    local strip_h = layout.strip_h
    local cover_area_h = layout.cover_area_h
    local cover_border = layout.cover_border
    local cover_max_w = layout.cover_max_w
    local cover_max_h = layout.cover_max_h
    local cell_h = layout.cell_h

    local BookCell = InputContainer:extend{}

    function BookCell:init()
        self.dimen = self.dimen or Geom:new{ w = self.width, h = self.height }
        self.ges_events = {
            TapSelect = { GestureRange:new{ ges = "tap", range = self.dimen } },
            HoldSelect = { GestureRange:new{ ges = "hold", range = self.dimen } },
        }
    end

    function BookCell:paintTo(bb, x, y)
        self.dimen.x = x
        self.dimen.y = y
        self[1]:paintTo(bb, x, y)
        if self.focused then
            local line = math.max(1, Screen:scaleBySize(2))
            bb:paintRect(x, y + self.height - line, self.width, line, Blitbuffer.COLOR_BLACK)
        end
    end

    function BookCell:onTapSelect(_arg, ges)
        if ges and ges.time ~= nil
                and not BookOpenTap.shouldOpen(self.book_path, ges.time) then return true end
        if self.callback then self.callback() end
        return true
    end

    function BookCell:onHoldSelect()
        if self.hold_callback then self.hold_callback() end
        return true
    end

    function BookCell:onFocus()
        self.focused = true
        UIManager:setDirty(nil, "fast", self.dimen)
        return true
    end

    function BookCell:onUnfocus()
        self.focused = false
        UIManager:setDirty(nil, "fast", self.dimen)
        return true
    end

    local panel = VerticalGroup:new{
        align = "center",
        VerticalSpan:new{ width = top_padding },
    }
    local row
    local layout_row
    for index, book in ipairs(books) do
        if index > count then break end
        if (index - 1) % layout.columns == 0 then
            if row then panel[#panel + 1] = VerticalSpan:new{ width = gap } end
            row = HorizontalGroup:new{ align = "center" }
            layout_row = {}
            refs.layout_rows[#refs.layout_rows + 1] = layout_row
            panel[#panel + 1] = CenterContainer:new{
                dimen = Geom:new{ w = width, h = cell_h }, row,
            }
        else
            row[#row + 1] = HorizontalSpan:new{ width = gap }
        end
        local cover = cover_common.make_cover_widget(
            book, cover_max_w, cover_max_h, {
                border = cover_border,
                background = Blitbuffer.COLOR_LIGHT_GRAY,
                uniform = render.uniform,
                -- A book source's badge, asked for at each paint (the
                -- switcher shows none of ZenOS's own).
                decorate = function(frame)
                    SourceBadge.decorate(frame, book.path, opts.config)
                end,
            })
        local lines = VerticalGroup:new{ align = "center" }
        if render.show_title then
            lines[#lines + 1] = TextWidget:new{
                text = book.title or fallback_title(book.path),
                face = title_face,
                bold = true,
                max_width = math.max(1, cell_w - Screen:scaleBySize(12)),
                truncate_with_ellipsis = true,
                padding = 0,
            }
        end
        if render.show_author and book.authors and book.authors ~= "" then
            lines[#lines + 1] = TextWidget:new{
                text = book.authors:match("^[^\n]+") or book.authors,
                face = author_face,
                max_width = math.max(1, cell_w - Screen:scaleBySize(12)),
                truncate_with_ellipsis = true,
                padding = 0,
            }
        end
        local content = VerticalGroup:new{
            align = "center",
            CenterContainer:new{
                dimen = Geom:new{ w = cell_w, h = cover_area_h },
                cover,
            },
        }
        if strip_h > 0 then
            content[#content + 1] = CenterContainer:new{
                dimen = Geom:new{ w = cell_w, h = strip_h },
                lines,
            }
        end
        local callback = function()
            local set_cover = rawget(_G, "__ZEN_UI_SET_OPENING_BANNER_COVER")
            local banner_prepared = type(set_cover) == "function" and set_cover(cover) == true
            if type(opts.open_book) == "function" then
                opts.open_book(book.path, cover, function()
                    if banner_prepared then
                        local cancel_banner = rawget(_G, "__ZEN_UI_CANCEL_OPENING_BANNER")
                        if type(cancel_banner) == "function" then cancel_banner(true) end
                    end
                end)
            end
        end
        local hold_callback = function()
            if type(opts.remove_book) ~= "function" then return end
            local ButtonDialog = require("ui/widget/buttondialog")
            local dialog
            dialog = ButtonDialog:new{
                buttons = require("common/ui/library_button_font")({{
                    {
                        text = icons.delete .. "  " .. _("Remove"),
                        align = "left",
                        callback = function()
                            UIManager:close(dialog)
                            opts.remove_book(book.path)
                        end,
                    },
                }}),
            }
            UIManager:show(dialog)
        end
        local cell = BookCell:new{
            width = cell_w,
            height = cell_h,
            dimen = Geom:new{ w = cell_w, h = cell_h },
            callback = callback,
            hold_callback = hold_callback,
            book_path = book.path,
            content,
        }
        cell._zen_book_switcher_cover = cover
        row[#row + 1] = cell
        layout_row[#layout_row + 1] = cell
        refs.buttons[#refs.buttons + 1] = {
            widget = cell, callback = callback, hold_callback = hold_callback,
        }
    end
    panel[#panel + 1] = VerticalSpan:new{ width = layout.bottom_padding }
    return panel, refs
end

return M
