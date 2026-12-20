-- Small book widgets: a title over a mosaic of covers, or over a list of books with their progress.
local Background = require("common/ui/background")
local BookOpenTap = require("common/ui/book_open_tap")
local BookProgress = require("common/ui/book_progress")
local ChartInk = require("common/ui/chart_ink")
local Scale = require("common/ui/scale")
local WidgetResources = require("common/ui/widget_resources")
local cover_common = require("modules/library/cover_art/cover_common")
local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local CenterContainer = require("ui/widget/container/centercontainer")
local FrameContainer = require("ui/widget/container/framecontainer")
local InputContainer = require("ui/widget/container/inputcontainer")
local LeftContainer = require("ui/widget/container/leftcontainer")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local TextBoxWidget = require("ui/widget/textboxwidget")
local TextWidget = require("ui/widget/textwidget")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")

local M = {}

local MAX_BOOKS = 40 -- paged through
local MAX_PER_PAGE = 12
local MAX_ROWS = 4

-- The page each widget shows, kept across rebuilds.
local pages = {}

local function face(size) return Font:getFace("smallinfofont", Scale.font(size)) end

---@param ctx table
---@return table
local function options(ctx) return type(ctx.module_cfg) == "table" and ctx.module_cfg or {} end

local function text(value, size, width, bold)
    return TextWidget:new{ text = value, face = face(size), bold = bold, max_width = width,
        fgcolor = Blitbuffer.COLOR_BLACK, padding = 0 }
end

-- This widget's page of `paths`, `per_page` at a time.
local function page_of(ctx, kind, paths, per_page)
    local key = tostring(ctx.component_id or kind)
    local total = math.max(1, math.ceil(#paths / per_page))
    local page = math.max(1, math.min(total, pages[key] or 1))
    pages[key] = page
    local out = {}
    for i = (page - 1) * per_page + 1, math.min(#paths, page * per_page) do out[#out + 1] = paths[i] end
    return out, { key = key, page = page, total = total }
end

-- Small page dots, and the height they take under the books.
local function dots_height() return Device.screen:scaleBySize(5 + 8) end
local function page_dots(width, pager)
    local Screen = Device.screen
    local diam, h = Screen:scaleBySize(5), dots_height()
    return {
        dimen = Geom:new{ w = width, h = h },
        getSize = function(self) return self.dimen end,
        handleEvent = function() return false end,
        free = function() end,
        paintTo = function(_self, bb, x, y)
            require("modules/library/home/widgets/strip_common/paint").paint_page_dots(bb, x, y + h - diam, width,
                diam, Screen:scaleBySize(6), { total_pages = pager.total, current_page = pager.page })
        end,
    }
end

-- The books over the page dots at the bottom, when there are several pages.
local function with_dots(l, body, pager)
    if pager.total < 2 then return body end
    return VerticalGroup:new{
        align = "left",
        body,
        VerticalSpan:new{ width = math.max(0, l.body_h - body:getSize().h - dots_height()) },
        page_dots(l.inner_w, pager),
    }
end

-- Opens the book under a tap, shows its menu on hold and turns pages on a swipe; `spots` are
-- { widget, path } painted inside. Without touch, the first book opens.
local function touchable(ctx, frame, spots, source, pager)
    if spots[1] and type(ctx.setWidgetActions) == "function" then
        ctx.setWidgetActions{
            activate = function() ctx.openBook(spots[1].path) return true end,
            context = function() return ctx.showBookMenu and ctx.showBookMenu(spots[1].path, source) end,
        }
    end
    if not Device:isTouchDevice() then return frame end
    local whole = Geom:new{ x = 0, y = 0, w = Device.screen:getWidth(), h = Device.screen:getHeight() }
    local tap = InputContainer:new{
        dimen = frame:getSize():copy(),
        ges_events = {
            TapShelfBook = { GestureRange:new{ ges = "tap", range = whole } },
            HoldShelfBook = { GestureRange:new{ ges = "hold", range = whole } },
            SwipeShelfBook = { GestureRange:new{ ges = "swipe", range = whole } },
        },
        frame,
    }
    local function path_at(ges)
        if not (tap.dimen and ges and ges.pos and tap.dimen:contains(ges.pos)) then return nil end
        for _i, spot in ipairs(spots) do
            if spot.widget.dimen and spot.widget.dimen:contains(ges.pos) then return spot.path end
        end
        return false
    end
    function tap:onTapShelfBook(_arg, ges)
        if ctx.openTopMenu and ctx.openTopMenu(ges) then return true end
        local path = path_at(ges)
        if not path then return path ~= nil end
        if ges.time ~= nil and not BookOpenTap.shouldOpen(path, ges.time,
                function() tap:onHoldShelfBook(nil, ges) end, function() tap:onTapShelfBook(nil, ges) end) then
            return true
        end
        ctx.openBook(path)
        return true
    end
    -- Blank space is left to Home, which opens the widget's settings.
    function tap:onHoldShelfBook(_arg, ges)
        local path = path_at(ges)
        if not (path and ctx.showBookMenu) then return false end
        BookOpenTap.reset()
        return ctx.showBookMenu(path, source)
    end
    function tap:onSwipeShelfBook(_arg, ges)
        local dir = ges and ges.direction
        if not (pager and pager.total > 1 and (dir == "west" or dir == "east") and path_at(ges) ~= nil
                and type(ctx.rebuildItem) == "function") then
            return false
        end
        pages[pager.key] = ((pages[pager.key] or pager.page) + (dir == "west" and 0 or -2)) % pager.total + 1
        ctx.rebuildItem()
        return true
    end
    return tap
end

local function framed(ctx, content)
    return FrameContainer:new{
        width = ctx.width, height = ctx.height, padding = 0, bordersize = 0,
        background = Background.tile_bg(Blitbuffer.COLOR_WHITE),
        content,
    }
end

-- The title row, unless turned off, and the space left under it.
local function layout(ctx, title)
    local Screen = Device.screen
    local Shelf = require("modules/library/home/widgets/shelf_widget")
    local pad = Screen:scaleBySize(6)
    local inner_w = math.max(1, ctx.width - pad * 2)
    local header = options(ctx).show_title ~= false and Shelf.header(title, inner_w) or nil
    local title_top, title_gap = Shelf.titleSpacing()
    local top = header and title_top or pad
    local body_h = math.max(1, ctx.height - top - pad - (header and header:getSize().h + title_gap or 0))
    return { pad = pad, top = top, gap = Screen:scaleBySize(6), title_gap = title_gap, inner_w = inner_w,
        header = header, body_h = body_h }
end

local function compose(ctx, l, body)
    return framed(ctx, HorizontalGroup:new{
        align = "top",
        HorizontalSpan:new{ width = l.pad },
        l.header and VerticalGroup:new{
            align = "left",
            VerticalSpan:new{ width = l.top },
            l.header,
            VerticalSpan:new{ width = l.title_gap },
            body,
        } or VerticalGroup:new{ align = "left", VerticalSpan:new{ width = l.top }, body },
    })
end

local function empty(ctx, l, message)
    return compose(ctx, l, CenterContainer:new{
        dimen = Geom:new{ w = l.inner_w, h = l.body_h },
        TextBoxWidget:new{ text = message, face = face(8), width = l.inner_w, alignment = "center" },
    })
end

---@class ZenHomeShelfSpec
---@field kind string a getWidgetPaths kind
---@field title string
---@field empty string shown without books

-- A mosaic: covers with their titles below, in the rows and columns that show them largest.
---@param ctx table
---@param spec ZenHomeShelfSpec
---@return table
function M.mosaic(ctx, spec)
    local l = layout(ctx, spec.title)
    local paths = ctx.data:getWidgetPaths(spec.kind, MAX_BOOKS)
    if #paths == 0 then return empty(ctx, l, spec.empty) end
    local Screen, gap, opts = Device.screen, l.gap, options(ctx)
    local show_titles = opts.show_book_titles ~= false
    local title_h = 0
    if show_titles then
        local probe = text("A", 7)
        title_h = probe:getSize().h + Screen:scaleBySize(2)
        WidgetResources.free(probe)
    end
    -- As many books a page as keep covers at least 24dp wide, the rest on further pages over the dots.
    local function mosaic_in(h)
        return require("modules/library/home/widgets/shelf_widget").mosaic(math.min(#paths, MAX_PER_PAGE),
            l.inner_w, h, gap, title_h, Screen:scaleBySize(24),
            function(w, ch) return (cover_common.target_dims(nil, w, ch)) end)
    end
    local g = mosaic_in(l.body_h)
    if g.n < #paths then g = mosaic_in(math.max(1, l.body_h - dots_height())) end
    local shown, pager = page_of(ctx, spec.kind, paths, g.n)
    local target_w, target_h = cover_common.target_dims(nil, g.cell_w, g.cell_h)
    local mosaic, row, spots = VerticalGroup:new{ align = "left" }, nil, {}
    for _i, path in ipairs(shown) do
        local book = ctx.data:getBook(path, false, { w = target_w, h = target_h })
        if book then
            local cover = cover_common.make_cover_widget(book, g.cell_w, g.cell_h,
                { border = cover_common.BORDER_SIZE, background = Blitbuffer.COLOR_LIGHT_GRAY })
            if not row or #spots % g.cols == 0 then
                if row then mosaic[#mosaic + 1] = VerticalSpan:new{ width = gap } end
                row = HorizontalGroup:new{ align = "top" }
                mosaic[#mosaic + 1] = row
            else
                row[#row + 1] = HorizontalSpan:new{ width = gap }
            end
            row[#row + 1] = show_titles and VerticalGroup:new{ align = "left", cover, text(book.title, 7, target_w) }
                or cover
            spots[#spots + 1] = { widget = cover, path = book.path }
        end
    end
    local body = opts.align == "center"
        and CenterContainer:new{ dimen = Geom:new{ w = l.inner_w, h = mosaic:getSize().h }, mosaic } or mosaic
    return touchable(ctx, compose(ctx, l, with_dots(l, body, pager)), spots, spec.kind, pager)
end

-- Books one per row: a small cover, the title and a progress bar with the percentage.
---@param ctx table
---@param spec ZenHomeShelfSpec
---@return table
function M.list(ctx, spec)
    local Screen = Device.screen
    local l = layout(ctx, spec.title)
    local min_row_h = Screen:scaleBySize(40)
    local paths = ctx.data:getWidgetPaths(spec.kind, MAX_BOOKS)
    if #paths == 0 then return empty(ctx, l, spec.empty) end
    local function rows_in(h) return math.max(1, math.min(MAX_ROWS, math.floor(h / min_row_h))) end
    local list_h = l.body_h
    if #paths > rows_in(list_h) then list_h = math.max(1, list_h - dots_height()) end
    local per_page = rows_in(list_h)
    local shown, pager = page_of(ctx, spec.kind, paths, per_page)
    local row_h = math.min(Screen:scaleBySize(64), math.floor(list_h / (pager.total > 1 and per_page or #shown)))
    local thumb_h = math.max(1, row_h - Screen:scaleBySize(6))
    local thumb_w, target_h = cover_common.target_dims(nil, l.inner_w, thumb_h)
    local info_w = math.max(1, l.inner_w - thumb_w - l.gap)
    local bar_h = math.max(3, Screen:scaleBySize(6))
    local list, spots = VerticalGroup:new{ align = "left" }, {}
    for _i, path in ipairs(shown) do
        local book = ctx.data:getBook(path, false, { w = thumb_w, h = target_h })
        if book then
            local cover = cover_common.make_cover_widget(book, thumb_w, thumb_h,
                { border = cover_common.BORDER_SIZE, background = Blitbuffer.COLOR_LIGHT_GRAY })
            local percent = text(string.format("%d%%", math.floor((book.percent or 0) * 100 + 0.5)), 7)
            local bar_w = math.max(1, info_w - percent:getSize().w - l.gap)
            local row = HorizontalGroup:new{
                align = "center",
                cover,
                HorizontalSpan:new{ width = l.gap },
                VerticalGroup:new{
                    align = "left",
                    text(book.title, 8, info_w, true),
                    VerticalSpan:new{ width = Screen:scaleBySize(4) },
                    HorizontalGroup:new{
                        align = "center",
                        BookProgress.bar(book.percent, bar_w, bar_h, ChartInk.tint(1)),
                        HorizontalSpan:new{ width = l.gap },
                        percent,
                    },
                },
            }
            list[#list + 1] = FrameContainer:new{
                width = l.inner_w, height = row_h, padding = 0, bordersize = 0,
                LeftContainer:new{ dimen = Geom:new{ w = l.inner_w, h = row_h }, row },
            }
            spots[#spots + 1] = { widget = list[#list], path = book.path }
        end
    end
    return touchable(ctx, compose(ctx, l, with_dots(l, list, pager)), spots, spec.kind, pager)
end

return M
