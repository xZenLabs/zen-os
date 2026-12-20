-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- The featured book as a banner, which it is when set one or two steps high: cover, title, progress
-- and a round play button, white on black with the dark banner on.
local _ = require("gettext")

local M = {}

local MAX_UNITS = 2
local TALL = 110 -- dp from which the banner has room for the author and a bar of its own
local MIN_TEXT_W = 60 -- dp of text the cover and button leave, or they go
local EMPTY = { to_be_read = _("No books to be read"), custom_featured = _("No book chosen") }

-- Whether a featured widget with these settings shows as a banner: a height set by hand, not one the
-- page shrank it to.
---@param mcfg table?
---@return boolean
function M.is_banner(mcfg)
    local height = tonumber(type(mcfg) == "table" and mcfg.height)
    return height ~= nil and height <= MAX_UNITS
end

---@param mcfg table?
---@return boolean
function M.is_dark(mcfg)
    return type(mcfg) == "table" and mcfg.banner_dark == true
end

---@param ctx table
---@return table
function M.build(ctx)
    -- Loaded with the first build: drawing needs the screen.
    local Background = require("common/ui/background")
    local BookProgress = require("common/ui/book_progress")
    local ChartInk = require("common/ui/chart_ink")
    local DateFormat = require("common/core/date_format")
    local Scale = require("common/ui/scale")
    local SolidCircle = require("common/ui/zen_solid_circle")
    local WidgetResources = require("common/ui/widget_resources")
    local cover_common = require("modules/library/cover_art/cover_common")
    local icon_utils = require("common/ui/icons/icon_utils")
    local Blitbuffer = require("ffi/blitbuffer")
    local Device = require("device")
    local Font = require("ui/font")
    local Geom = require("ui/geometry")
    local CenterContainer = require("ui/widget/container/centercontainer")
    local FrameContainer = require("ui/widget/container/framecontainer")
    local HorizontalGroup = require("ui/widget/horizontalgroup")
    local HorizontalSpan = require("ui/widget/horizontalspan")
    local IconWidget = require("ui/widget/iconwidget")
    local TextBoxWidget = require("ui/widget/textboxwidget")
    local TextWidget = require("ui/widget/textwidget")
    local VerticalGroup = require("ui/widget/verticalgroup")
    local VerticalSpan = require("ui/widget/verticalspan")
    local T = require("ffi/util").template
    local Screen = Device.screen
    local mcfg = type(ctx.module_cfg) == "table" and ctx.module_cfg or {}
    local dark = M.is_dark(mcfg)
    local source = require("modules/library/home/presets").featuredSourceKey(mcfg.default_source)
    local fg = dark and Blitbuffer.COLOR_WHITE or Blitbuffer.COLOR_BLACK
    local bg = dark and Blitbuffer.COLOR_BLACK or Background.tile_bg(Blitbuffer.COLOR_WHITE)
    local w, h = ctx.width, ctx.height
    local tall = h >= Screen:scaleBySize(TALL)
    local pad = Screen:scaleBySize(tall and 10 or 8)
    local gap = Screen:scaleBySize(tall and 12 or 10)
    local inner_w, inner_h = math.max(1, w - pad * 2), math.max(1, h - pad * 2)

    local function face(size) return Font:getFace("smallinfofont", Scale.font(size)) end
    local function text(value, size, width, bold, id)
        return TextWidget:new{ zen_id = id, text = value, face = face(size), bold = bold, max_width = width,
            fgcolor = fg, padding = 0 }
    end
    local function framed(content)
        return FrameContainer:new{
            zen_id = "featured_banner", width = w, height = h, padding = 0, bordersize = 0, background = bg,
            radius = dark and Screen:scaleBySize(require("common/ui/zen_card").RADIUS) or nil,
            CenterContainer:new{ dimen = Geom:new{ w = w, h = h }, content },
        }
    end

    local cover_max_w = math.floor(inner_w * 0.3)
    local target_w, target_h = cover_common.target_dims(nil, cover_max_w, inner_h)
    local book = ctx.data:getFeaturedBook(source, "default", nil, { w = target_w, h = target_h })
    if not book then
        return framed(TextBoxWidget:new{ text = EMPTY[source] or _("No book in progress"), face = face(8),
            width = inner_w, alignment = "center", fgcolor = fg, bgcolor = bg })
    end

    local button_d = math.min(inner_h, Screen:scaleBySize(tall and 48 or 40))
    local cover, cover_w = cover_common.make_cover_widget(book, cover_max_w, inner_h,
        { border = cover_common.BORDER_SIZE, background = Blitbuffer.COLOR_LIGHT_GRAY })
    cover_w = cover_w or target_w
    local text_w = inner_w - cover_w - button_d - gap * 2
    -- A narrow tile keeps the title and the button; the cover goes first.
    if text_w < Screen:scaleBySize(MIN_TEXT_W) then
        WidgetResources.free(cover)
        cover, text_w = nil, inner_w - button_d - gap
    end
    text_w = math.max(1, text_w)

    local percent = string.format("%d%%", math.floor((book.percent or 0) * 100 + 0.5))
    local secs = math.floor(tonumber(book.time_left_secs) or 0)
    local left = secs > 0 and T(_("%1 left"), DateFormat.duration(secs, true)) or nil
    local bar_h = math.max(3, Screen:scaleBySize(tall and 6 or 5))
    local function bar(width)
        if dark then return BookProgress.bar(book.percent, width, bar_h, Blitbuffer.COLOR_WHITE, Blitbuffer.COLOR_GRAY_5) end
        return BookProgress.bar(book.percent, width, bar_h, ChartInk.tint(1))
    end
    -- The percentage, with the time left while it leaves the bar `room`.
    local function meta(room)
        local full = left and text(percent .. " \194\183 " .. left, 7)
        if full and full:getSize().w <= room then return full end
        WidgetResources.free(full)
        return text(percent, 7, nil, true)
    end

    local column = VerticalGroup:new{ align = "left" }
    -- The widget's title, with its place among the books in progress when it is the latest of several.
    local HEADERS = require("modules/library/home/widgets/featured_common").HEADERS
    local label = HEADERS[source] or HEADERS.recently_read
    local paths = source == "recently_read" and ctx.data:getContinuePaths() or {}
    local label_widget
    if mcfg.show_title ~= false then
        label_widget = text(#paths > 1 and paths[1] == book.path
            and T(_("%1 \194\183 %2 of %3"), label, 1, #paths) or label, 7, nil, true)
        if label_widget:getSize().w > text_w then
            WidgetResources.free(label_widget)
            label_widget = text(label, 7, text_w, true)
        end
    end
    local span = Screen:scaleBySize(2)
    local progress
    if mcfg.show_progress == false then
        progress = VerticalSpan:new{ width = 0 }
    elseif tall then
        progress = VerticalGroup:new{ align = "left", bar(text_w), VerticalSpan:new{ width = span * 2 }, meta(text_w) }
    else
        local m = meta(math.floor(text_w * 0.65))
        progress = HorizontalGroup:new{ align = "center",
            bar(math.max(1, text_w - m:getSize().w - gap)), HorizontalSpan:new{ width = gap }, m }
    end
    local title_face = face(tall and 11 or 10)
    local title = TextWidget:new{ zen_id = "featured_banner_title", text = book.title, face = title_face, bold = true,
        fgcolor = fg, padding = 0 }
    -- The title and progress come first; the label, then the author, take the room they leave.
    local used = title:getSize().h + span * 2 + progress:getSize().h
    local function fitted(widget)
        if not widget then return nil end
        local need = widget:getSize().h + span
        if used + need > inner_h then
            WidgetResources.free(widget)
            return nil
        end
        used = used + need
        return widget
    end
    label_widget = fitted(label_widget)
    local author = fitted(tall and book.authors ~= "" and text(book.authors, 8, text_w))
    if title:getSize().w > text_w then
        local line_h = title:getSize().h
        local lines = math.min(tall and 3 or 2, 1 + math.floor((inner_h - used) / line_h))
        WidgetResources.free(title)
        if lines > 1 then
            title = TextBoxWidget:new{ zen_id = "featured_banner_title", text = book.title, face = title_face, bold = true,
                width = text_w, height = lines * line_h, height_adjust = true, height_overflow_show_ellipsis = true,
                fgcolor = fg, bgcolor = bg }
        else
            -- One line: a little smaller before it is cut.
            local size, fits = tall and 11 or 10, false
            while size > 8 and not fits do
                size = size - 1
                local probe = text(book.title, size, nil, true)
                fits = probe:getSize().w <= text_w
                WidgetResources.free(probe)
            end
            title = TextWidget:new{ zen_id = "featured_banner_title", text = book.title, face = face(size), bold = true,
                max_width = text_w, fgcolor = fg, padding = 0 }
        end
    end
    if label_widget then
        column[#column + 1] = label_widget
        column[#column + 1] = VerticalSpan:new{ width = span }
    end
    column[#column + 1] = title
    if author then
        column[#column + 1] = VerticalSpan:new{ width = span }
        column[#column + 1] = author
    end
    column[#column + 1] = VerticalSpan:new{ width = span * 2 }
    column[#column + 1] = progress

    local glyph = math.floor(button_d * 0.5)
    local button = SolidCircle:new{
        zen_id = "featured_banner_play", width = button_d, height = button_d,
        background = Blitbuffer.COLOR_WHITE, bordersize = dark and 0 or require("ui/size").border.thick,
        _zen_keep_background = true, -- Home clears white fills
    }
    local border = button.bordersize
    button[1] = CenterContainer:new{
        dimen = Geom:new{ w = button_d - border * 2, h = button_d - border * 2 },
        IconWidget:new{ file = icon_utils.resolveIcon(icon_utils.pluginDir(), "settings_play"),
            width = glyph, height = glyph, alpha = true },
    }

    local row = HorizontalGroup:new{ align = "center" }
    if cover then
        row[#row + 1] = cover
        row[#row + 1] = HorizontalSpan:new{ width = gap }
    end
    row[#row + 1] = FrameContainer:new{ width = text_w, padding = 0, bordersize = 0, column }
    row[#row + 1] = HorizontalSpan:new{ width = gap }
    row[#row + 1] = button
    local frame = framed(row)
    if mcfg.interactive == false then return frame end
    return require("modules/library/home/widgets/book_list_view").touchable(ctx, frame,
        { { widget = frame, path = book.path } }, source)
end

return M
