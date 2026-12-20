-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

local Background = require("common/ui/background")
local Scale = require("common/ui/scale")
local DateFormat = require("common/core/date_format")
local Blitbuffer = require("ffi/blitbuffer")
local Geom = require("ui/geometry")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local VerticalGroup = require("ui/widget/verticalgroup")
local LineWidget = require("ui/widget/linewidget")
local TextWidget = require("ui/widget/textwidget")
local IconWidget = require("ui/widget/iconwidget")
local CenterContainer = require("ui/widget/container/centercontainer")
local FrameContainer = require("ui/widget/container/framecontainer")
local Device = require("device")
local Font = require("ui/font")
local icon_utils = require("common/ui/icons/icon_utils")
local WidgetResources = require("common/ui/widget_resources")
local _ = require("gettext")

local _icons_dir = icon_utils.pluginDir()

local calendar_icon_path = icon_utils.resolveIcon(_icons_dir, "calendar")
local tbr_icon_path = icon_utils.resolveIcon(_icons_dir, "tab_to_be_read")
local timer_icon_path = icon_utils.resolveIcon(_icons_dir, "timer")
local check_icon_path = icon_utils.resolveIcon(_icons_dir, "settings_check")
local page_icon_path = icon_utils.resolveIcon(_icons_dir, "page")
local stat_icon_paths = {
    book_days = calendar_icon_path,
    book_duration = tbr_icon_path,
    book_page_minutes = icon_utils.resolveIcon(_icons_dir, "book.opened"),
    book_daily_minutes = calendar_icon_path,
    streak = icon_utils.resolveIcon(_icons_dir, "flame"),
    library_books = icon_utils.resolveIcon(_icons_dir, "tab_books"),
    library_authors = icon_utils.resolveIcon(_icons_dir, "tab_authors"),
    library_series = icon_utils.resolveIcon(_icons_dir, "tab_series"),
    library_collections = icon_utils.resolveIcon(_icons_dir, "tab_collections"),
    search = icon_utils.resolveIcon(_icons_dir, "quick_search"),
    library_tbr = tbr_icon_path,
    today_pages = page_icon_path,
    week_pages = page_icon_path,
    month_pages = page_icon_path,
    year_pages = page_icon_path,
    lifetime_pages = page_icon_path,
    today_duration = timer_icon_path,
    week_duration = timer_icon_path,
    month_duration = timer_icon_path,
    year_duration = timer_icon_path,
    lifetime_duration = timer_icon_path,
    finished_this_month = check_icon_path,
    finished_this_year = check_icon_path,
    finished_total = check_icon_path,
}
local ICON_GAP = Device.screen:scaleBySize(5)
local MIN_FONT_SIZE = 8
local STAT_FIELDS = { today_pages = true, today_duration = true, week_pages = true, week_duration = true, streak = true }
local MAX_FONT_SIZE = 64
local DEFAULT_FONT_SIZE = 16
local DEFAULT_MAX_FONT_SIZE = 18
local DEFAULT_LABEL_SCALE = 0.6
local TIGHT_LABEL_SCALE = 0.7

local function count(key) return function(s) return tostring(s[key] or 0) end end
local function duration(key) return function(s) return DateFormat.duration(s[key] or 0) end end

-- `library` fields come from the data provider's library counts, the others from its stats. `label` names
-- the stat in menus; `text` replaces it on the widget, `short` when that doesn't fit. `open` is the navbar
-- view a Stat widget opens on a tap.
local FIELD_MAP = {
    book_days = { id = "book_days", label = _("Days"), get = function(s) return s.book_days or "—" end },
    book_duration = { id = "book_duration", label = _("Total time"), get = function(s) return s.book_duration or "—" end },
    book_page_minutes = { id = "book_page_minutes", label = _("Per page"), get = function(s) return s.book_page_minutes or "—" end },
    book_daily_minutes = { id = "book_daily_minutes", label = _("Per day"), get = function(s) return s.book_daily_minutes or "—" end },
    today_pages = { id = "today_pages", label = _("Pages today"), short = _("Today"), get = count("today_pages") },
    today_duration = { id = "today_duration", label = _("Read today"), short = _("Today"),
        get = duration("today_duration") },
    streak = { id = "streak", label = _("Day streak"), short = _("Streak"), get = count("streak") },
    week_pages = { id = "week_pages", label = _("Pages this week"), short = _("Week"), get = count("week_pages") },
    week_duration = { id = "week_duration", label = _("Time this week"), short = _("Week"),
        get = duration("week_duration") },
    month_pages = { id = "month_pages", label = _("Pages this month"), short = _("Month"), get = count("month_pages") },
    month_duration = { id = "month_duration", label = _("Time this month"), short = _("Month"),
        get = duration("month_duration") },
    year_pages = { id = "year_pages", label = _("Pages this year"), short = _("Year"), get = count("year_pages") },
    year_duration = { id = "year_duration", label = _("Time this year"), short = _("Year"),
        get = duration("year_duration") },
    lifetime_pages = { id = "lifetime_pages", label = _("Pages read"), short = _("Total"), get = count("lifetime_pages") },
    lifetime_duration = { id = "lifetime_duration", label = _("Time read"), short = _("Total"),
        get = duration("lifetime_duration") },
    finished_this_month = { id = "finished_this_month", label = _("Finished this month"), text = _("This month"),
        short = _("Month"), get = count("finished_this_month") },
    finished_this_year = { id = "finished_this_year", label = _("Finished this year"), text = _("This year"),
        short = _("Year"), get = count("finished_this_year") },
    finished_total = { id = "finished_total", label = _("Books finished"), text = _("All time"),
        short = _("Total"), get = count("finished_total") },
    reading_books = { id = "reading_books", label = _("Reading now"), short = _("Reading"), get = count("reading_books") },
    library_books = { id = "library_books", label = _("Books"), get = count("library_books"), open = "books" },
    library_authors = { id = "library_authors", label = _("Authors"), get = count("library_authors"), library = true,
        open = "authors" },
    library_series = { id = "library_series", label = _("Series"), get = count("library_series"), library = true,
        open = "series" },
    library_collections = { id = "library_collections", label = _("Collections"), get = count("library_collections"),
        library = true, open = "collections" },
    library_tbr = { id = "library_tbr", label = _("To be read"), short = _("TBR"), get = count("library_tbr"),
        library = true, open = "to_be_read" },
    -- A shortcut without a number.
    search = { id = "search", label = _("Search"), get = function() return "" end, library = true, open = "search" },
}

-- Line-box space above the digits and below the label's descenders, which a tight fit leaves out.
local function blank_edges(value_text, label)
    local above = (value_text:getBaseline() or 0) - math.floor(value_text.face.size * 0.74)
    local below = (label:getSize().h or 0) - (label:getBaseline() or 0) - math.floor(label.face.size * 0.24)
    return math.max(0, above), math.max(0, below)
end

-- The label, shrunk to the width on its own so a long one doesn't shrink the value, and the height of
-- its unshrunk line and (given value_text, for a tight fit) blank below it, which it keeps so values
-- line up across stats. A `short` text, given, replaces one that doesn't fit at min_size (default: size).
local function fitted_label(text, size, width, value_text, short, min_size)
    local full_size = size
    min_size = min_size or size
    local slot_h, slot_below
    while true do
        local label = TextWidget:new{ text = text, face = Font:getFace("smallinfofont", size),
            fgcolor = Blitbuffer.COLOR_BLACK }
        local w = label:getSize().w or 0
        if not slot_h then
            slot_h = label:getSize().h
            slot_below = value_text and select(2, blank_edges(value_text, label))
        end
        if w <= width or size <= 1 then return label, slot_h, slot_below end
        WidgetResources.free(label)
        if short and size <= min_size then
            text, short, size = short, nil, full_size
        else
            size = math.max(short and min_size or 1, math.min(size - 1, math.floor(size * width / w)))
        end
    end
end

local function metric_content(width, height, value_widget, label_widget, shift_state, edges, label_slot_h)
    local value_size = value_widget:getSize()
    local label_size = label_widget:getSize()
    local value_h = value_size.h or 1
    local label_h = math.max(label_size.h or 1, label_slot_h or 0)
    local label_drop = math.floor((label_h - (label_size.h or 1)) / 2)
    local overlap = math.floor(value_h * 0.18)
    local gap = 1
    local above, below = 0, 0
    if edges then above, below = edges[1], edges[2] end
    local content_h = value_h - overlap + gap + label_h - above - below
    local top = math.floor(math.max(0, height - content_h) / 2) - above

    local content = WidgetResources.managedPaintWidget{
        dimen = Geom:new{ w = width, h = height },
        resources = { value_widget, label_widget },
        paintTo = function(_self, bb, x, y)
            local value_x = x + math.floor((width - (value_size.w or 0)) / 2)
            local value_y = y + top + shift_state.value
            local label_x = x + math.floor((width - (label_size.w or 0)) / 2)
            local label_y = value_y + value_h - overlap + gap + label_drop
            value_widget:paintTo(bb, value_x, value_y)
            label_widget:paintTo(bb, label_x, label_y)
        end,
        free = function()
            value_widget = nil
            label_widget = nil
        end,
    }
    return content, top + above, content_h
end

local function configured_font_size(ctx)
    local module_cfg = type(ctx.module_cfg) == "table" and ctx.module_cfg or {}
    return math.max(MIN_FONT_SIZE, math.min(MAX_FONT_SIZE,
        tonumber(module_cfg.font_size) or DEFAULT_FONT_SIZE))
end

local function configured_max_font_size(ctx)
    local module_cfg = type(ctx.module_cfg) == "table" and ctx.module_cfg or {}
    local size = tonumber(module_cfg.max_font_size) or DEFAULT_MAX_FONT_SIZE
    if size == DEFAULT_MAX_FONT_SIZE then size = math.floor(size * Scale.growth(ctx.height, 1.4)) end
    return math.max(MIN_FONT_SIZE, math.min(MAX_FONT_SIZE, size))
end

-- The getFace size of the label under a number of font_size.
local function label_face_size(module_cfg, font_size)
    return Scale.font(math.max(module_cfg.automatic_font_size ~= false and 1 or 6,
        math.floor(font_size * (tonumber(module_cfg.label_scale) or DEFAULT_LABEL_SCALE))))
end

-- Sizes the icon, number and label of every stat in a box this size, so they match across stats.
local REFERENCE_VALUE = "000"
local REFERENCE_LABEL = "Read today"

local function icon_size(value_h) return math.max(8, math.floor(value_h * 0.62)) end

local function text_width(text, size)
    local probe = TextWidget:new{ text = text, face = Font:getFace("smallinfofont", size) }
    local w = probe:getSize().w or 0
    WidgetResources.free(probe)
    return w
end

local function font_size_fits(candidate, inner_w, inner_h, show_icons, label_size, tight)
    local value_probe = TextWidget:new{ text = REFERENCE_VALUE, bold = true,
        face = Font:getFace("smallinfofont", Scale.font(candidate)) }
    local label_probe = TextWidget:new{ text = "A",
        face = Font:getFace("smallinfofont", label_size) }
    local value_w = value_probe:getSize().w or 0
    local value_h = value_probe:getSize().h or 1
    if show_icons then value_w = value_w + icon_size(value_h) + ICON_GAP end
    local content_h = value_h - math.floor(value_h * 0.18) + 1 + (label_probe:getSize().h or 1)
    if tight then
        local above, below = blank_edges(value_probe, label_probe)
        content_h = content_h - above - below
    end
    WidgetResources.free(value_probe)
    WidgetResources.free(label_probe)
    return value_w <= inner_w and content_h <= inner_h
end

local function fitting_font_size(inner_w, inner_h, max_font_size, show_icons, module_cfg, tight)
    local low, high = 1, max_font_size
    local best = 1
    while low <= high do
        local candidate = math.floor((low + high) / 2)
        if font_size_fits(candidate, inner_w, inner_h, show_icons, label_face_size(module_cfg, candidate), tight) then
            best = candidate
            low = candidate + 1
        else
            high = candidate - 1
        end
    end
    return best
end

-- The number at `size`, shrunk to the width when it has more digits than the reference.
local function fitted_value(text, size, width)
    while true do
        local value = TextWidget:new{ text = text, bold = true, fgcolor = Blitbuffer.COLOR_BLACK,
            face = Font:getFace("smallinfofont", Scale.font(size)) }
        local w = value:getSize().w or 0
        if w <= width or size <= 1 then return value end
        WidgetResources.free(value)
        size = math.max(1, math.min(size - 1, math.floor(size * width / w)))
    end
end

local function preferred_height(ctx)
    ctx = type(ctx) == "table" and ctx or {}
    local module_cfg = type(ctx.module_cfg) == "table" and ctx.module_cfg or {}
    local font_size = module_cfg.automatic_font_size ~= false
        and configured_max_font_size(ctx) or configured_font_size(ctx)
    local value_probe = TextWidget:new{
        text = "A",
        face = Font:getFace("smallinfofont", Scale.font(font_size)),
        bold = true,
    }
    local label_probe = TextWidget:new{
        text = "A",
        face = Font:getFace("smallinfofont", label_face_size(module_cfg, font_size)),
    }
    local value_h = value_probe:getSize().h or 1
    local label_h = label_probe:getSize().h or 1
    WidgetResources.free(value_probe)
    WidgetResources.free(label_probe)
    local content_h = value_h - math.floor(value_h * 0.18) + 1 + label_h
    local border_size = ctx.module_cfg and ctx.module_cfg.stat_style == "outline" and 2 or 0
    return math.max(20, content_h + 12 + border_size * 2)
end

-- One cell per field, side by side, sized to ctx.
---@param ctx table
---@param fields table[] FIELD_MAP entries
---@param tight? boolean fit the visible glyphs for a stat alone in its box
---@return table widget
local function build_stats(ctx, fields, tight)
    local outer_width = ctx.width
    local height = ctx.height
    local stats = ctx.data.stats or {}
    for _i, field in ipairs(fields) do
        if field.library and type(ctx.data.getLibraryCount) == "function" then
            stats = setmetatable({ [field.id] = ctx.data:getLibraryCount(field.id) }, { __index = stats })
        end
    end
    local n = #fields
    local module_cfg = ctx.module_cfg or {}
    local show_icons = module_cfg.show_icons ~= false
    local stat_style = module_cfg.stat_style == "outline" and "outline"
        or module_cfg.stat_style == "none" and "none"
        or "divider"
    local horizontal_padding = stat_style == "outline"
        and Device.screen:scaleBySize(8) or 0
    local width = math.max(1, outer_width - horizontal_padding * 2)

    local gap_w = stat_style == "outline" and math.max(10, math.floor(width * 0.045))
        or stat_style == "divider" and 8
        or 6
    local cell_w = math.max(20, math.floor((width - gap_w * (n - 1)) / n))
    local card_h = math.max(20, height)
    local border_size = stat_style == "outline" and 2 or 0
    local inner_w = math.max(1, cell_w - border_size * 2)
    local fit_w = math.max(1, inner_w - Device.screen:scaleBySize(tight and 2 or 12)) -- clear of the dividers
    local inner_h = math.max(1, card_h - border_size * 2)
    local Screen = Device.screen
    local shift_state = { value = 0 }
    -- A manual size is kept when it fits and stepped down when it would spill out of the row.
    local font_size = fitting_font_size(fit_w, inner_h,
        module_cfg.automatic_font_size ~= false and configured_max_font_size(ctx)
            or configured_font_size(ctx), show_icons, module_cfg, tight)
    local min_label_size = label_face_size(module_cfg, font_size)
    local label_size = min_label_size
    if tight then
        -- The label grows into the room the number leaves, up to a size most labels fit at.
        label_size = math.max(min_label_size, Scale.font(font_size * TIGHT_LABEL_SCALE))
        while label_size > min_label_size
                and not (text_width(REFERENCE_LABEL, label_size) <= fit_w
                    and font_size_fits(font_size, fit_w, inner_h, show_icons, label_size, tight)) do
            label_size = label_size - 1
        end
    end
    local base_value = TextWidget:new{ text = REFERENCE_VALUE, bold = true,
        face = Font:getFace("smallinfofont", Scale.font(font_size)) }
    local base_h = base_value:getSize().h or 1
    local icon_px = icon_size(base_h)
    local row = HorizontalGroup:new{ align = "center" }
    local visual_top
    local visual_bottom
    local divider_visual_top
    local divider_visual_bottom

    for _i, field in ipairs(fields) do
        local icon = show_icons and stat_icon_paths[field.id]
        local value_widget = fitted_value(field.get(stats), font_size,
            fit_w - (icon and icon_px + ICON_GAP or 0))
        local label_widget, label_slot_h, slot_below = fitted_label(field.text or field.label, label_size, fit_w,
            tight and base_value or nil, field.short, min_label_size)
        local edges = tight and { (blank_edges(base_value, label_widget)), slot_below } or nil
        if icon then
            value_widget = HorizontalGroup:new{
                align = "center",
                IconWidget:new{ file = icon, width = icon_px, height = icon_px, alpha = true },
                HorizontalSpan:new{ width = ICON_GAP },
                value_widget,
            }
        end
        -- A shrunk number keeps the full-size line, so labels line up.
        value_widget = CenterContainer:new{
            dimen = Geom:new{ w = value_widget:getSize().w, h = math.max(base_h, value_widget:getSize().h) },
            value_widget,
        }
        local content, metric_top, metric_h = metric_content(
            inner_w, inner_h, value_widget, label_widget, shift_state, edges, label_slot_h)
        visual_top = math.min(visual_top or metric_top, metric_top)
        visual_bottom = math.max(visual_bottom or metric_top + metric_h,
            metric_top + metric_h)
        local card = FrameContainer:new{
            width = cell_w,
            height = card_h,
            padding = 0,
            bordersize = border_size,
            color = Blitbuffer.COLOR_DARK_GRAY,
            radius = stat_style == "outline" and 8 or 0,
            background = Background.tile_bg(Blitbuffer.COLOR_WHITE),
            CenterContainer:new{
                dimen = Geom:new{ w = inner_w, h = inner_h },
                content,
            },
        }
        table.insert(row, card)
        if _i < n then
            if stat_style == "outline" then
                table.insert(row, HorizontalSpan:new{ width = gap_w })
            elseif stat_style == "divider" then
                local divider_trim = math.min(
                    math.max(0, metric_h - 1),
                    math.max(1, Screen:scaleBySize(4))
                )
                local divider_h = math.min(card_h, math.max(1, metric_h - divider_trim))
                local divider_bottom = metric_top + metric_h
                local divider_top = divider_bottom - divider_h
                divider_visual_top = math.min(
                    divider_visual_top or divider_top, divider_top)
                divider_visual_bottom = math.max(
                    divider_visual_bottom or divider_bottom, divider_bottom)
                local divider_shift = divider_top - math.floor((card_h - divider_h) / 2)
                local divider_container = CenterContainer:new{
                    dimen = Geom:new{ w = gap_w, h = card_h },
                    LineWidget:new{
                        dimen = Geom:new{ w = 2, h = divider_h },
                        background = Blitbuffer.COLOR_DARK_GRAY,
                    },
                }
                local original_divider_paint = divider_container.paintTo
                divider_container.paintTo = function(self, bb, x, y)
                    return original_divider_paint(
                        self, bb, x, y + divider_shift + shift_state.value)
                end
                table.insert(row, divider_container)
            else
                table.insert(row, HorizontalSpan:new{ width = gap_w })
            end
        end
    end
    WidgetResources.free(base_value)

    local row_container = CenterContainer:new{
        dimen = Geom:new{ w = outer_width, h = height },
        row,
    }
    if type(ctx.setContentBounds) == "function" then
        local fixed = stat_style == "outline"
        local top = fixed and 0 or divider_visual_top or visual_top or 0
        local bottom = fixed and height or divider_visual_bottom or visual_bottom or height
        ctx.setContentBounds{
            top = top,
            bottom = bottom,
            min_shift = fixed and 0 or -top,
            max_shift = fixed and 0 or height - bottom,
            set_shift = function(shift)
                if not fixed then shift_state.value = shift end
            end,
        }
    end

    return FrameContainer:new{
        width = outer_width,
        height = height,
        padding = 0,
        bordersize = 0,
        background = Background.tile_bg(Blitbuffer.COLOR_WHITE),
        row_container,
    }
end

-- The stats one under another, for a tile about as tall as it is wide.
local function build_stacked(ctx, fields)
    local n = #fields
    local divider = (ctx.module_cfg or {}).stat_style ~= "outline" and (ctx.module_cfg or {}).stat_style ~= "none"
    local gap = Device.screen:scaleBySize(8)
    local cell_h = math.floor((ctx.height - gap * (n - 1)) / n)
    local cell_ctx = setmetatable({ height = cell_h }, { __index = ctx })
    local column = VerticalGroup:new{ align = "center" }
    for i, field in ipairs(fields) do
        if i > 1 then
            column[#column + 1] = CenterContainer:new{
                dimen = Geom:new{ w = ctx.width, h = gap },
                LineWidget:new{
                    dimen = Geom:new{ w = divider and math.floor(ctx.width / 3) or 0, h = divider and 2 or 0 },
                    background = Blitbuffer.COLOR_DARK_GRAY,
                },
            }
        end
        column[#column + 1] = build_stats(cell_ctx, { field })
    end
    return FrameContainer:new{
        width = ctx.width, height = ctx.height, padding = 0, bordersize = 0,
        background = Background.tile_bg(Blitbuffer.COLOR_WHITE),
        column,
    }
end

local function triplet_fields(config)
    local fields = {}
    for _i, fid in ipairs(config.middle_stats_triplet or { "today_pages", "today_duration", "streak" }) do
        fields[#fields + 1] = FIELD_MAP[fid] or FIELD_MAP.today_pages
        if #fields >= 3 then break end
    end
    while #fields < 3 do fields[#fields + 1] = FIELD_MAP.today_pages end
    return fields
end

return {
    id = "stats_triplet",
    label = _("Reading stats"),
    size = "xs",
    date_dependent = true,
    stats_fields = function(_mcfg, dcfg)
        local fields = {}
        for _i, field in ipairs(dcfg and dcfg.middle_stats_triplet or { "today_pages", "today_duration", "streak" }) do
            fields[#fields + 1] = STAT_FIELDS[field] and field or "today_pages"
        end
        if #fields == 0 then fields[1] = "today_pages" end
        return fields
    end,
    preferredHeight = preferred_height,
    build = function(ctx)
        -- A row that Home shifts stays a row.
        local stacked = not ctx.setContentBounds and ctx.height * 1.35 >= ctx.width
        return (stacked and build_stacked or build_stats)(ctx, triplet_fields(ctx.config))
    end,
    -- Shared with the single stat widget.
    FIELDS = FIELD_MAP,
    buildStats = build_stats,
}
