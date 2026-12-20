-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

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
local IconWidget = require("ui/widget/iconwidget")
local RightContainer = require("ui/widget/container/rightcontainer")
local TextBoxWidget = require("ui/widget/textboxwidget")
local TextWidget = require("ui/widget/textwidget")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")

local M = {}

local MAX_BOOKS = 12
local MAX_ROWS = 8

local function face(size) return Font:getFace("smallinfofont", Scale.font(size)) end

---@param ctx table
---@return table
local function options(ctx) return type(ctx.module_cfg) == "table" and ctx.module_cfg or {} end

local function text(value, size, width, bold)
    return TextWidget:new{ text = value, face = face(size), bold = bold, max_width = width,
        fgcolor = Blitbuffer.COLOR_BLACK, padding = 0 }
end

-- Opens the book under a tap and shows its menu on hold; `spots` are { widget, path } painted inside,
-- books first, or { widget, run } for a button. Without touch, the first book opens.
---@param ctx table
---@param frame table
---@param spots { widget: table, path?: string, run?: fun() }[]
---@param source string a getWidgetPaths kind, for the book menu
---@return table
function M.touchable(ctx, frame, spots, source)
    if spots[1] and spots[1].path and type(ctx.setWidgetActions) == "function" then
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
            TapListBook = { GestureRange:new{ ges = "tap", range = whole } },
            HoldListBook = { GestureRange:new{ ges = "hold", range = whole } },
        },
        frame,
    }
    local function spot_at(ges)
        if not (tap.dimen and ges and ges.pos and tap.dimen:contains(ges.pos)) then return nil end
        for _i, spot in ipairs(spots) do
            if spot.widget.dimen and spot.widget.dimen:contains(ges.pos) then return spot end
        end
        return false
    end
    function tap:onTapListBook(_arg, ges)
        if ctx.openTopMenu and ctx.openTopMenu(ges) then return true end
        local spot = spot_at(ges)
        if not spot then return spot ~= nil end
        if spot.run then
            spot.run()
            return true
        end
        local path = spot.path
        if ges.time ~= nil and not BookOpenTap.shouldOpen(path, ges.time,
                function() tap:onHoldListBook(nil, ges) end, function() tap:onTapListBook(nil, ges) end) then
            return true
        end
        ctx.openBook(path)
        return true
    end
    -- Blank space is left to Home, which opens the widget's settings.
    function tap:onHoldListBook(_arg, ges)
        local spot = spot_at(ges)
        local path = spot and spot.path
        if not (path and ctx.showBookMenu) then return false end
        BookOpenTap.reset()
        return ctx.showBookMenu(path, source)
    end
    return tap
end

-- A cover with its border inside w x h, and the size of the image in that border.
local function cover_size(w, h)
    local border = cover_common.BORDER_SIZE * 2
    return cover_common.target_dims(nil, math.max(1, w - border), math.max(1, h - border))
end

local function bordered_cover(book, w, h)
    local border = cover_common.BORDER_SIZE
    return cover_common.make_cover_widget(book, math.max(1, w - border * 2), math.max(1, h - border * 2),
        { border = border, background = Blitbuffer.COLOR_LIGHT_GRAY })
end

-- The gap before each column, and the left margin, of `cols` covers `w` wide: a row with no room for another
-- cover spreads over the width, so both sides match. nil for a row that is only part full.
local function spread(cols, w, inner_w, gap)
    local extra = inner_w - cols * w - (cols - 1) * gap
    if extra < 0 or extra >= w + gap then return nil end
    if cols == 1 then return {}, math.floor(extra / 2) end
    local gaps = {}
    for col = 2, cols do
        gaps[col] = gap + math.floor(extra * (col - 1) / (cols - 1)) - math.floor(extra * (col - 2) / (cols - 1))
    end
    return gaps, 0
end

local function framed(ctx, content)
    return FrameContainer:new{
        width = ctx.width, height = ctx.height, padding = 0, bordersize = 0,
        background = Background.tile_bg(Blitbuffer.COLOR_WHITE),
        content,
    }
end

-- The title row, unless turned off, and the space left under it. A spec's `action` is a button at the
-- row's right, given back as a spot for touchable.
local function layout(ctx, spec)
    local Screen = Device.screen
    local BookList = require("modules/library/home/widgets/book_list")
    local pad = Screen:scaleBySize(6)
    local inner_w = math.max(1, ctx.width - pad * 2)
    local header = options(ctx).show_title ~= false and BookList.header(spec.title, inner_w) or nil
    local action_spot
    local icon = header and spec.action
        and require("common/ui/icons/icon_utils").resolveIcon(require("common/ui/icons/icon_utils").pluginDir(),
            spec.action.icon)
    if icon then
        -- A tap target wider than the icon, which is as tall as the title's capitals.
        local line_h = header:getSize().h
        local icon_px, box_w = math.floor(line_h * 0.8), math.min(Screen:scaleBySize(44), math.floor(inner_w / 3))
        WidgetResources.free(header)
        local title = BookList.header(spec.title, inner_w - box_w)
        local button = FrameContainer:new{
            zen_id = spec.kind .. "_action", width = box_w, height = line_h, padding = 0, bordersize = 0,
            RightContainer:new{ dimen = Geom:new{ w = box_w, h = line_h },
                IconWidget:new{ file = icon, width = icon_px, height = icon_px, alpha = true } },
        }
        header = HorizontalGroup:new{ align = "center", title,
            HorizontalSpan:new{ width = inner_w - box_w - title:getSize().w }, button }
        action_spot = { widget = button, run = function() spec.action.run(ctx) end }
    end
    local title_top, title_gap = BookList.titleSpacing()
    local top = header and title_top or pad
    local body_h = math.max(1, ctx.height - top - pad - (header and header:getSize().h + title_gap or 0))
    return { pad = pad, top = top, gap = Screen:scaleBySize(6), title_gap = title_gap, inner_w = inner_w,
        header = header, body_h = body_h, action_spot = action_spot }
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

---@class ZenHomeBookListSpec
---@field kind string a getWidgetPaths kind
---@field title string
---@field empty string shown without books
---@field action? { icon: string, run: fun(ctx: table) } a button at the title's right

-- A mosaic: one row of large covers with their titles below, two in a tall widget.
---@param ctx table
---@param spec ZenHomeBookListSpec
---@return table
function M.mosaic(ctx, spec)
    local l = layout(ctx, spec)
    local paths = ctx.data:getWidgetPaths(spec.kind, MAX_BOOKS)
    if #paths == 0 then return empty(ctx, l, spec.empty) end
    local Screen, gap, opts = Device.screen, l.gap, options(ctx)
    local show_titles = opts.show_book_titles ~= false
    local title_h = 0
    if show_titles then
        local probe = text("A", 7, nil, true)
        title_h = probe:getSize().h + Screen:scaleBySize(2)
        WidgetResources.free(probe)
    end
    -- Two rows from covers 96dp wide, about 144dp tall.
    local g = require("modules/library/home/widgets/book_list").mosaic(#paths, l.inner_w, l.body_h, gap,
        title_h, Screen:scaleBySize(96), function(w, ch) return cover_size(w, ch) + cover_common.BORDER_SIZE * 2 end)
    local target_w, target_h = cover_size(g.cell_w, g.cell_h)
    local mosaic, row, spots = VerticalGroup:new{ align = "left" }, nil, {}
    local gaps, margin
    for i = 1, g.n do
        local book = ctx.data:getBook(paths[i], false, { w = target_w, h = target_h })
        if book then
            local cover = bordered_cover(book, g.cell_w, g.cell_h)
            local col = #spots % g.cols + 1
            if not row then gaps, margin = spread(g.cols, cover:getSize().w, l.inner_w, gap) end
            if col == 1 then
                if row then mosaic[#mosaic + 1] = VerticalSpan:new{ width = gap } end
                row = HorizontalGroup:new{ align = "top", HorizontalSpan:new{ width = margin or 0 } }
                mosaic[#mosaic + 1] = row
            else
                row[#row + 1] = HorizontalSpan:new{ width = gaps and gaps[col] or gap }
            end
            row[#row + 1] = show_titles and VerticalGroup:new{ align = "center", cover, text(book.title, 7, target_w, true) }
                or cover
            spots[#spots + 1] = { widget = cover, path = book.path }
        end
    end
    local body = opts.align == "center" and not gaps
        and CenterContainer:new{ dimen = Geom:new{ w = l.inner_w, h = mosaic:getSize().h }, mosaic } or mosaic
    spots[#spots + 1] = l.action_spot
    return M.touchable(ctx, compose(ctx, l, body), spots, spec.kind)
end

local function text_width(value, size)
    local probe = text(value, size, nil, true)
    local w = probe:getSize().w
    WidgetResources.free(probe)
    return w
end

-- A title on one line, or on two when it needs them and the row has room; smaller rather than broken mid-word.
local function list_title(title, width, line_h, two_lines)
    if not two_lines or text_width(title, 10) <= width then return text(title, 10, width, true) end
    local size = 10
    for word in title:gmatch("%S+") do
        while size > 8 and text_width(word, size) > width do size = size - 1 end
    end
    return TextBoxWidget:new{ text = title, face = face(size), bold = true, width = width, height = line_h * 2,
        height_adjust = true, height_overflow_show_ellipsis = true, line_height = 0,
        fgcolor = Blitbuffer.COLOR_BLACK }
end

-- Books one per row: a small cover, the title and a progress bar with the percentage.
---@param ctx table
---@param spec ZenHomeBookListSpec
---@return table
function M.list(ctx, spec)
    local Screen = Device.screen
    local l = layout(ctx, spec)
    local line_gap = Screen:scaleBySize(4)
    local title_probe, percent_probe = text("A", 10, nil, true), text("0%", 7)
    local title_h, percent_h = title_probe:getSize().h, percent_probe:getSize().h
    WidgetResources.free(title_probe)
    WidgetResources.free(percent_probe)
    -- A row's lines keep clear of the next one's; their own line spacing is the gap.
    local min_row_h = math.max(Screen:scaleBySize(40), title_h + line_gap + percent_h)
    local rows = math.max(1, math.min(MAX_ROWS, math.floor(l.body_h / min_row_h)))
    local paths = ctx.data:getWidgetPaths(spec.kind, rows)
    if #paths == 0 then return empty(ctx, l, spec.empty) end
    local row_h = math.min(Screen:scaleBySize(88), math.floor(l.body_h / #paths))
    local two_lines = row_h >= title_h * 2 + line_gap + percent_h
    local thumb_h = math.max(1, row_h - Screen:scaleBySize(6))
    local thumb_w, target_h = cover_size(l.inner_w, thumb_h)
    local info_w = math.max(1, l.inner_w - thumb_w - cover_common.BORDER_SIZE * 2 - l.gap)
    local bar_h = math.max(3, Screen:scaleBySize(6))
    local list, spots = VerticalGroup:new{ align = "left" }, {}
    for _i, path in ipairs(paths) do
        local book = ctx.data:getBook(path, false, { w = thumb_w, h = target_h })
        if book then
            local cover = bordered_cover(book, l.inner_w, thumb_h)
            local percent = text(string.format("%d%%", math.floor((book.percent or 0) * 100 + 0.5)), 7)
            local bar_w = math.max(1, info_w - percent:getSize().w - l.gap)
            local row = HorizontalGroup:new{
                align = "center",
                cover,
                HorizontalSpan:new{ width = l.gap },
                VerticalGroup:new{
                    align = "left",
                    list_title(book.title, info_w, title_h, two_lines),
                    VerticalSpan:new{ width = line_gap },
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
    spots[#spots + 1] = l.action_spot
    return M.touchable(ctx, compose(ctx, l, list), spots, spec.kind)
end

return M
