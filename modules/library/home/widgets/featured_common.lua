-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

local Background = require("common/ui/background")
local Blitbuffer = require("ffi/blitbuffer")
local Geom = require("ui/geometry")
local Scale = require("common/ui/scale")
local DateFormat = require("common/core/date_format")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local LineWidget = require("ui/widget/linewidget")
local TextBoxWidget = require("ui/widget/textboxwidget")
local TextWidget = require("ui/widget/textwidget")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")
local CenterContainer = require("ui/widget/container/centercontainer")
local FrameContainer = require("ui/widget/container/framecontainer")
local InputContainer = require("ui/widget/container/inputcontainer")
local TopContainer = require("ui/widget/container/topcontainer")
local GestureRange = require("ui/gesturerange")
local Device = require("device")
local util = require("util")
local zen_utils = require("common/core/utils")
local WidgetResources = require("common/ui/widget_resources")
local BookOpenTap = require("common/ui/book_open_tap")
local BookProgress = require("common/ui/book_progress")
local ChartInk = require("common/ui/chart_ink")
local cover_common = require("modules/library/cover_art/cover_common")
local HomePresets = require("modules/library/home/presets")
local library_font = require("common/ui/fonts/library_font")
local _ = require("gettext")
local State = require("common/core/state")

local M = {}
M.SIZE = { units = 3.5 }

local COVER_WIDTH_SHARE = 0.40
-- Tiles under this share of the screen width drop the description, size text to the details width
-- and give the cover more room.
local NARROW_SHARE = 0.6
local MIN_DESC_LINES = 2 -- a lone line reads as clutter
local NARROW_COVER_SHARE = 0.46
local DETAILS_REF_W = 400 -- reference px of details width at full text size
local HEADERS = { recently_read = _("Currently reading"), to_be_read = _("To be read"), custom_featured = _("Featured book") }
M.HEADERS = HEADERS

---@param outer_width number
---@return boolean
local function is_narrow(outer_width)
    return outer_width < Device.screen:getWidth() * NARROW_SHARE
end

---@param outer_width number
---@return number
local function cover_share(outer_width)
    return is_narrow(outer_width) and NARROW_COVER_SHARE or COVER_WIDTH_SHARE
end

function M.preferred_height(outer_width, module_cfg, data)
    module_cfg = type(module_cfg) == "table" and module_cfg or {}
    if module_cfg.wrap_description_text == true
            and module_cfg.show_description ~= false then
        if not (data and type(data.getFeaturedBook) == "function") then return nil end
        local source = HomePresets.featuredSourceKey(module_cfg.default_source)
        local book = data:getFeaturedBook(source, "default", true)
        local description = type(book) == "table" and type(book.description) == "string"
            and util.htmlToPlainTextIfHtml(book.description) or ""
        if description:gsub("^%s+", ""):gsub("%s+$", "") ~= "" then return nil end
    end
    local Screen = Device.screen
    outer_width = math.max(1, tonumber(outer_width) or Screen:getWidth())
    local padding = Screen:scaleBySize(8)
    local width = math.max(1, outer_width - padding * 2)
    local gap = math.max(4, math.floor(width * 0.025))
    local cover_w = math.max(1,
        math.floor(math.max(1, width - gap) * cover_share(outer_width)))
    local cover_h = cover_common.uniform_height_for_width(cover_w)
    local base_h = math.max(1, Screen:scaleBySize(4)) + cover_h
    local bottom_pad = math.max(3, math.floor(base_h * 0.02))
    bottom_pad = math.max(3, math.floor((base_h + bottom_pad) * 0.02))
    return padding * 2 + base_h + bottom_pad
end

local DEFAULT_TEXT_STYLES = {
    title = { font_face = "default", font_size = 11, bold = true },
    author = { font_face = "default", font_size = 9, bold = false },
    series = { font_face = "default", font_size = 7, bold = false },
    description = { font_face = "default", font_size = 16, bold = false },
    progress = { font_face = "default", font_size = 7, bold = false },
    status = { font_face = "default", font_size = 9, bold = true },
}

local clamp = require("common/core/utils").clamp

local function text_style(module_cfg, key)
    local defaults = DEFAULT_TEXT_STYLES[key]
    local styles = type(module_cfg.text_styles) == "table" and module_cfg.text_styles or {}
    local style = type(styles[key]) == "table" and styles[key] or {}
    local size = tonumber(style.font_size) or defaults.font_size
    return {
        font_face = type(style.font_face) == "string" and style.font_face ~= "" and style.font_face or defaults.font_face,
        font_size = clamp(math.floor(size + 0.5), 6, 40),
        bold = style.bold == nil and defaults.bold or style.bold == true,
    }
end

local function get_text_face(style, size, default_font_name)
    return library_font.getStyleFace(style.font_face, size, default_font_name)
end

local function set_opening_banner_cover(cover)
    local set_cover = State.set_opening_banner_cover
    if type(set_cover) == "function" then set_cover(cover) end
end

local function fmt_duration(secs)
    if math.floor(tonumber(secs) or 0) <= 0 then return "" end
    return DateFormat.duration(secs, true)
end

local function format_series(book)
    if book.chapter_label then return book.chapter_label end
    local series = type(book.series) == "string" and book.series:gsub("^%s*(.-)%s*$", "%1") or ""
    if series == "" then return "" end
    local index = tonumber(book.series_index)
    if not index then return series end
    local index_text = index == math.floor(index)
        and tostring(math.floor(index)) or string.format("%.10g", index)
    return series .. " #" .. index_text
end

local function split_text_for_box(text, face, bold, justified, width, height)
    if text == "" or height <= 0 then return "", text end
    local probe = TextBoxWidget:new{
        text = text,
        width = width,
        height = height,
        face = face,
        bold = bold,
        justified = justified,
        alignment = "left",
        alignment_strict = true,
    }
    local lines = probe.vertical_string_list
    local visible_lines = tonumber(probe.lines_per_page) or 0
    local next_line = type(lines) == "table" and lines[visible_lines + 1] or nil
    if not next_line or not next_line.offset then
        WidgetResources.free(probe)
        return text, ""
    end

    local last_line = lines[visible_lines]
    local upper_end = last_line and tonumber(last_line.end_offset) or 0
    local lower_start = tonumber(next_line.offset)
    local chars = util.splitToChars(text)
    WidgetResources.free(probe)
    if upper_end < 1 or not lower_start or lower_start > #chars then
        return "", text
    end
    return table.concat(chars, "", 1, upper_end),
        table.concat(chars, "", lower_start, #chars)
end

local function build_progress_text(book, pct, progress_meta)
    progress_meta = type(progress_meta) == "table" and progress_meta or {}
    local left = {}
    local right = {}
    local total_pages = tonumber(book.stable_pages) or tonumber(book.pages)
    local current_page = tonumber(book.stable_current_page) or tonumber(book.current_page)
    local stable_current_label = type(book.stable_current_label) == "string"
        and book.stable_current_label ~= "" and book.stable_current_label or nil
    local stable_last_label = type(book.stable_last_label) == "string"
        and book.stable_last_label ~= "" and book.stable_last_label or nil
    local current_label = stable_current_label or (current_page and tostring(current_page))
    local total_label = stable_last_label or (total_pages and tostring(total_pages))
    local time_left = fmt_duration(book.time_left_secs)
    local entries = {
        total_pages = total_pages and zen_utils.formatPageCount(total_pages) or "",
        current_total = total_label and current_label and (tostring(current_label) .. " / " .. tostring(total_label)) or "",
        percent = tostring(pct) .. "%",
        time_left = time_left ~= "" and string.format(_("%s left"), time_left) or "",
    }
    local order = { "total_pages", "current_total", "percent", "time_left" }
    for _i, key in ipairs(order) do
        local text = entries[key]
        if text and text ~= "" then
            if progress_meta.left == key then
                left[#left + 1] = text
            end
            if progress_meta.right == key then
                right[#right + 1] = text
            end
        end
    end
    return table.concat(left, "  \194\183  "), table.concat(right, "  \194\183  ")
end

-- Text styles and faces, scaled to the cover and fitted to the end screen.
local function fit_text_faces(layout, ctx)
    local Screen, book, col_h, cover_actual_h = layout.Screen, layout.book, layout.col_h, layout.cover_actual_h
    local module_cfg, show_status_bar, text_w = layout.module_cfg, layout.show_status_bar, layout.text_w

    -- Fonts
    local scale = math.max(1, cover_actual_h or col_h) / Scale.px(300)
    if layout.narrow then scale = math.min(scale, text_w / Scale.px(DETAILS_REF_W)) end
    scale = clamp(scale, 0.55, 1.28)
    local detail_scale = ctx.showBookStatus and scale * 2 or scale
    local title_style = text_style(module_cfg, "title")
    local author_style = text_style(module_cfg, "author")
    local series_style = text_style(module_cfg, "series")
    local description_style = text_style(module_cfg, "description")
    local progress_style = text_style(module_cfg, "progress")
    local status_style = text_style(module_cfg, "status")
    local total_pages = tonumber(book.stable_pages) or tonumber(book.pages)
    local function line_height(style, face)
        local probe = TextBoxWidget:new{ text = "Ag", width = text_w, face = face, bold = style.bold }
        local line_h = probe:getSize().h
        WidgetResources.free(probe)
        return line_h
    end
    local status_bar_h = show_status_bar and Screen:scaleBySize(14) or 0
    local navigation_budget, natural_h, end_text_h, avail_h
    if ctx.showBookStatus then
        local area_h = math.min(col_h, cover_actual_h or col_h)
        -- Reserve status/progress gaps and divider.
        avail_h = area_h * 0.88 - Screen:scaleBySize(8) - status_bar_h - math.floor(area_h * 0.06) - 3
        natural_h = 0
        for _i, entry in ipairs({
            { title_style, true, nil, true },
            { author_style, module_cfg.show_author ~= false and (book.authors or "") ~= "", nil, true },
            { series_style, module_cfg.show_series ~= false and format_series(book) ~= "", nil, true },
            { status_style, true, "smallinfofont" },
            { progress_style, total_pages and module_cfg.show_progress ~= false and book.status ~= "new" and book.status ~= "tbr", "smallinfofont" },
        }) do
            if entry[2] then
                local face = get_text_face(entry[1], Scale.font(math.floor(entry[1].font_size * detail_scale + 0.5)), entry[3])
                -- Title/author/series layout uses size * 1.05 per line.
                natural_h = natural_h + (entry[4] and math.floor(face.size * 1.05 + 0.5) or line_height(entry[1], face))
            end
        end
        -- Text keeps up to 65% of the column regardless of icon size; navigation gets the rest.
        end_text_h = math.min(natural_h, ctx.buildNavigationRow and avail_h * 0.65 or avail_h)
        navigation_budget = ctx.buildNavigationRow and math.max(0, avail_h - end_text_h)
    end
    layout.navigation_row = ctx.buildNavigationRow and ctx.buildNavigationRow(text_w, cover_actual_h or col_h, navigation_budget)
    layout.navigation_h = layout.navigation_row and layout.navigation_row:getSize().h or 0
    -- End screen shrinks all lines by one factor so title > author > status holds.
    local end_fit = natural_h and math.min(1, math.max(0.01,
        math.min(end_text_h, avail_h - layout.navigation_h) / math.max(1, natural_h)))
    local function fitting_face(style, size, default_font)
        if ctx.fitToBounds and end_fit then
            return get_text_face(style, math.max(1, math.floor(size * end_fit)), default_font)
        end
        local face = get_text_face(style, size, default_font)
        if ctx.fitToBounds then
            local budget = math.max(1, math.floor((col_h - Screen:scaleBySize(8) - status_bar_h) / 7))
            local line_h = line_height(style, face)
            if line_h > budget then face = get_text_face(style, math.max(1, math.floor(size * budget / line_h)), default_font) end
        end
        return face
    end
    local title_face = fitting_face(title_style, Scale.font(math.floor(title_style.font_size * detail_scale + 0.5)))
    local meta_face = fitting_face(author_style, Scale.font(math.floor(author_style.font_size * detail_scale + 0.5)))
    local series_face = fitting_face(series_style, Scale.font(math.floor(series_style.font_size * detail_scale + 0.5)))
    local stats_face = fitting_face(progress_style,
        Scale.font(math.floor(progress_style.font_size * detail_scale + 0.5)), "smallinfofont")
    local status_face = ctx.showBookStatus and fitting_face(status_style,
        Scale.font(math.floor(status_style.font_size * detail_scale + 0.5)), "smallinfofont")
    local desc_face = fitting_face(description_style, description_style.font_size)
    if ctx.fitToBounds then description_style.font_size = desc_face.orig_size or description_style.font_size end
    local raw_description = type(book.description) == "string" and book.description or ""
    local desc_text = util.htmlToPlainTextIfHtml(raw_description)
    -- Blank lines between paragraphs would leave a two-line box showing one.
    desc_text = desc_text:gsub("^%s+", ""):gsub("%s+$", ""):gsub("%s*\n%s*", "\n")
    local desc_line_h_probe = TextBoxWidget:new{
        text = "A\nA",
        width = text_w,
        face = desc_face,
        bold = description_style.bold == true,
    }
    local desc_line_h = math.max(1, math.ceil(desc_line_h_probe:getSize().h / 2))
    WidgetResources.free(desc_line_h_probe)
    local v_pad = math.max(2, math.floor(col_h * 0.02))

    layout.title_style, layout.author_style, layout.series_style = title_style, author_style, series_style
    layout.description_style, layout.progress_style = description_style, progress_style
    layout.status_style, layout.total_pages, layout.title_face = status_style, total_pages, title_face
    layout.meta_face, layout.series_face, layout.stats_face = meta_face, series_face, stats_face
    layout.status_face, layout.desc_face, layout.raw_description = status_face, desc_face, raw_description
    layout.desc_text, layout.desc_line_h, layout.v_pad = desc_text, desc_line_h, v_pad
end

-- The status bar and the progress row's metrics.
local function measure_progress(layout, ctx)
    local book, col_h, cover_actual_h = layout.book, layout.col_h, layout.cover_actual_h
    local module_cfg, progress_style = layout.module_cfg, layout.progress_style
    local show_status_bar, stats_face, text_w = layout.show_status_bar, layout.stats_face, layout.text_w
    local total_pages = layout.total_pages

    -- Optional status bar (top of right column)
    local status_opts = {
        padding = 0,
        font_name = "xx_smallinfofont",
        font_size_delta = -2,
        row_height = 14,
        bold_text = module_cfg.status_bar_bold_text ~= false,
        show_bottom_border = module_cfg.status_bar_show_bottom_border ~= false,
    }
    local function build_status_widget()
        return show_status_bar and ctx.buildStatusRow(text_w, status_opts) or nil
    end
    local status_widget = build_status_widget()
    local status_h = status_widget and (status_widget:getSize().h or 0) or 0
    local status_gap = status_h > 0 and math.max(1, math.floor(col_h * 0.015)) or 0

    -- Progress metrics; row width is chosen after overflow is measured.
    local is_tbr = book.status == "tbr"
    local show_progress = module_cfg.show_progress ~= false
    local progress_percent = (book.status == "new" or is_tbr) and 0 or book.percent
    local pct = math.floor((progress_percent or 0) * 100 + 0.5)
    local left_progress_text, right_progress_text = "", ""
    if book.status ~= "new" and not is_tbr then
        left_progress_text, right_progress_text =
            build_progress_text(book, pct, module_cfg.progress_meta)
    end
    local end_progress_text
    if ctx.showBookStatus and total_pages then
        end_progress_text = zen_utils.formatPageCount(total_pages)
    end
    local has_progress_text = end_progress_text ~= nil or left_progress_text ~= "" or right_progress_text ~= ""
    local cover_h = math.max(1, cover_actual_h or col_h)
    local progress_h = math.max(1, math.floor(cover_h * 0.03))
    local stats_text_h = 0
    if has_progress_text then
        local stats_probe = TextWidget:new{ text = "A", face = stats_face }
        stats_text_h = (stats_probe:getSize().h or 8)
        WidgetResources.free(stats_probe)
    end
    local bar_h = math.max(progress_h, stats_text_h)
    local has_progress = show_progress and bar_h > 0
        and book.status ~= "new" and not is_tbr
        -- Unknown progress isn't 0%; the end screen shows only the page count.
        and (ctx.showBookStatus or progress_percent ~= nil)
    layout.bottom_h = layout.navigation_h + (not ctx.showBookStatus and has_progress and bar_h or 0)

    local function build_progress_row(progress_w)
        if not has_progress then return nil end
        if end_progress_text then
            return TextBoxWidget:new{
                text = end_progress_text, face = stats_face, bold = progress_style.bold == true,
                width = progress_w, alignment = "left", alignment_strict = true, zen_id = "featured_progress",
            }
        end
        if has_progress_text then
            return BookProgress.build{
                ratio = progress_percent,
                width = progress_w,
                bar_height = progress_h,
                face = stats_face,
                bold = progress_style.bold == true,
                gap = math.max(4, math.floor(progress_w * 0.02)),
                left_text = left_progress_text,
                right_text = right_progress_text,
                fill = ChartInk.tint(1),
            }
        end
        return BookProgress.bar(progress_percent, progress_w, progress_h, ChartInk.tint(1))
    end

    layout.build_status_widget, layout.status_widget, layout.status_h = build_status_widget, status_widget, status_h
    layout.status_gap, layout.end_progress_text, layout.cover_h = status_gap, end_progress_text, cover_h
    layout.build_progress_row = build_progress_row
end

-- Status, title, author, series and book status, clamped to the cover height.
local function build_top_block(layout, ctx)
    local Screen, author_style, book = layout.Screen, layout.author_style, layout.book
    local build_progress_row, build_status_widget = layout.build_progress_row, layout.build_status_widget
    local cover_h, end_progress_text, meta_face = layout.cover_h, layout.end_progress_text, layout.meta_face
    local module_cfg, series_face, series_style = layout.module_cfg, layout.series_face, layout.series_style
    local status_face, status_gap, status_h = layout.status_face, layout.status_gap, layout.status_h
    local status_style, status_widget, text_w = layout.status_style, layout.status_widget, layout.text_w
    local title_face, title_style = layout.title_face, layout.title_style

    -- Title: up to 2 lines, 3 when narrow (1 on end screen), before truncating
    local title_line_h = math.max(1, math.floor((tonumber(title_face.size) or 12) * 1.05 + 0.5))
    local author_line_h = math.max(1, math.floor((tonumber(meta_face.size) or 10) * 1.05 + 0.5))
    local series_line_h = math.max(1, math.floor((tonumber(series_face.size) or 8) * 1.05 + 0.5))
    local title_lines = 1
    if not ctx.showBookStatus then
        local probe = TextBoxWidget:new{ text = book.title or "", width = text_w, face = title_face,
            bold = title_style.bold == true }
        title_lines = math.max(1, math.min(layout.title_lines, #probe.vertical_string_list))
        WidgetResources.free(probe)
    end
    local title_h = title_line_h * title_lines

    local author_text = (book.authors or ""):gsub("%s*\n%s*", ", "):gsub("%s+", " ")
    local has_author = module_cfg.show_author ~= false and author_text ~= ""
    local series_text = format_series(book)
    local has_series = module_cfg.show_series ~= false and series_text ~= ""
    local author_h = 0
    if has_author then
        local author_probe = TextWidget:new{ text = author_text, face = meta_face, bold = author_style.bold == true }
        local lines = not has_series and author_probe:getSize().w > text_w and 2 or 1
        WidgetResources.free(author_probe)
        author_h = author_line_h * lines
    end
    local series_h = has_series and series_line_h or 0
    local title_author_gap = (has_author or has_series) and math.max(1, Screen:scaleBySize(1)) or 0
    local author_series_gap = has_author and has_series and math.max(1, Screen:scaleBySize(1)) or 0

    -- Build top block widgets first so we can measure actual heights
    local top_items = {}
    local status_progress = end_progress_text and build_progress_row(text_w)
    local book_status_gap = math.max(1, math.floor(cover_h * 0.02))
    local progress_divider_gap = status_progress and book_status_gap or 0
    local top_budget = math.max(0, cover_h - layout.bottom_h
        - (status_progress and status_progress:getSize().h + progress_divider_gap + 1 or 0))
    local book_status, status_top_gap, status_bottom_gap
    local status_label = ctx.showBookStatus and require("common/ui/nav_button_model").statusLabel(book.status)
    if status_label then
        local icons = require("common/ui/icons/inline_icon_map")
        local icon_key = { new = "status", reading = "reading", tbr = "tbr", abandoned = "on_hold", complete = "finished" }
        local icon = TextWidget:new{ text = icons[icon_key[book.status]], face = status_face, padding = 0,
            zen_id = "featured_status_icon" }
        local icon_gap = math.max(2, math.floor(status_face.size * 0.4))
        book_status = HorizontalGroup:new{
            align = "center",
            TextWidget:new{ text = status_label, face = status_face, bold = status_style.bold == true, padding = 0,
                max_width = math.max(1, text_w - icon:getSize().w - icon_gap), zen_id = "featured_status" },
            HorizontalSpan:new{ width = icon_gap }, icon,
        }
        top_budget = math.max(0, top_budget - book_status:getSize().h - book_status_gap * 2 - 1)
    end

    if status_widget and status_h > 0 then
        if top_budget >= status_h then
            local status_slot = FrameContainer:new{
                width = text_w,
                height = status_h,
                padding = 0,
                bordersize = 0,
                background = Background.tile_bg(Blitbuffer.COLOR_WHITE),
                status_widget,
            }
            if type(ctx.registerClockRefresh) == "function" then
                ctx.registerClockRefresh(function()
                    local next_widget = build_status_widget()
                    if not next_widget then return false end
                    local refresh_regions
                    if type(ctx.statusRowRefreshRegions) == "function" then
                        refresh_regions = ctx.statusRowRefreshRegions(
                            status_slot[1], next_widget)
                        if #refresh_regions == 0 then
                            WidgetResources.free(next_widget)
                            return false
                        end
                    end
                    WidgetResources.replaceChild(status_slot, 1, next_widget)
                    return true, refresh_regions
                end, status_slot)
            end
            table.insert(top_items, status_slot)
            if status_gap > 0 then
                table.insert(top_items, VerticalSpan:new{ width = status_gap })
            end
            top_budget = top_budget - status_h - status_gap
        end
    end

    -- Clamp title and metadata to remaining budget
    if title_h + title_author_gap + author_h + author_series_gap + series_h > top_budget then
        if has_author and top_budget >= author_line_h then
            if top_budget < title_h + title_author_gap + author_h + author_series_gap + series_h then
                author_h = author_line_h
            end
            title_h = math.min(title_h, math.max(0,
                top_budget - title_author_gap - author_h - author_series_gap - series_h))
        else
            author_h = 0
            author_series_gap = 0
            title_h = math.min(title_h,
                math.max(0, top_budget - title_author_gap - series_h))
        end
    end
    if title_h + title_author_gap + author_h + author_series_gap + series_h > top_budget then
        series_h = 0
        author_series_gap = 0
        title_h = math.min(title_h, math.max(0, top_budget - title_author_gap - author_h))
    end
    if title_h <= 0 or (author_h <= 0 and series_h <= 0) then title_author_gap = 0 end

    if title_h > 0 then
        table.insert(top_items, TextBoxWidget:new{
            text = book.title or "",
            width = text_w,
            height = title_h,
            face = title_face,
            bold = title_style.bold == true,
            alignment = "left",
            alignment_strict = true,
            line_height = 0,
            height_overflow_show_ellipsis = true,
            zen_id = "featured_title",
        })
    end
    if title_author_gap > 0 then
        table.insert(top_items, VerticalSpan:new{ width = title_author_gap })
    end
    if has_author and author_h > 0 then
        table.insert(top_items, TextBoxWidget:new{
            text = author_text,
            width = text_w,
            height = author_h,
            face = meta_face,
            bold = author_style.bold == true,
            alignment = "left",
            alignment_strict = true,
            line_height = 0,
            fgcolor = Blitbuffer.COLOR_BLACK,
            height_overflow_show_ellipsis = true,
        })
    end
    if author_series_gap > 0 and series_h > 0 then
        table.insert(top_items, VerticalSpan:new{ width = author_series_gap })
    end
    if has_series and series_h > 0 then
        table.insert(top_items, TextBoxWidget:new{
            text = series_text,
            width = text_w,
            height = series_h,
            face = series_face,
            bold = series_style.bold == true,
            alignment = "left",
            alignment_strict = true,
            line_height = 0,
            fgcolor = Blitbuffer.COLOR_BLACK,
            height_overflow_show_ellipsis = true,
        })
    end
    if book_status then
        top_items[#top_items + 1] = VerticalSpan:new{ width = book_status_gap }
        top_items[#top_items + 1] = LineWidget:new{ dimen = Geom:new{ w = text_w, h = 1 }, background = Blitbuffer.COLOR_BLACK }
        status_top_gap = VerticalSpan:new{ width = book_status_gap }
        top_items[#top_items + 1] = status_top_gap
        top_items[#top_items + 1] = book_status
    end
    if status_progress then
        top_items[#top_items + 1] = status_progress
        status_bottom_gap = VerticalSpan:new{ width = progress_divider_gap }
        top_items[#top_items + 1] = status_bottom_gap
        top_items[#top_items + 1] = LineWidget:new{ dimen = Geom:new{ w = text_w, h = 1 }, background = Blitbuffer.COLOR_BLACK }
    end

    -- Measure actual rendered top height (TextBoxWidget snaps to line boundaries)
    local actual_top_h = 0
    for _i, w in ipairs(top_items) do
        actual_top_h = actual_top_h + w:getSize().h
    end
    if layout.navigation_row then
        while actual_top_h + layout.bottom_h > cover_h and #top_items > 0 do
            local item = table.remove(top_items)
            actual_top_h = actual_top_h - item:getSize().h
            WidgetResources.free(item)
        end
    end
    if layout.navigation_row and ctx.showBookStatus then
        local next_navigation = ctx.buildNavigationRow(text_w, cover_h, math.max(0, cover_h - actual_top_h))
        WidgetResources.free(layout.navigation_row)
        layout.navigation_row = next_navigation
        layout.bottom_h = layout.bottom_h - layout.navigation_h + layout.navigation_row:getSize().h
        layout.navigation_h = layout.navigation_row:getSize().h
    end

    layout.top_items, layout.status_top_gap, layout.status_bottom_gap = top_items, status_top_gap, status_bottom_gap
    layout.actual_top_h = actual_top_h
end

-- Space over and under the description below the cover.
local function wrap_gap() return math.max(4, Device.screen:scaleBySize(8)) end

-- Whether the description overflows into the row below the cover, and the spacer above the bottom rows.
local function plan_description_flow(layout, ctx)
    local actual_top_h, build_progress_row, col_h = layout.actual_top_h, layout.build_progress_row, layout.col_h
    local cover_h, desc_face, desc_line_h = layout.cover_h, layout.desc_face, layout.desc_line_h
    local desc_text, description_style = layout.desc_text, layout.description_style
    local format_description_html = layout.format_description_html
    local justify_description_text, module_cfg = layout.justify_description_text, layout.module_cfg
    local show_description, status_bottom_gap = layout.show_description, layout.status_bottom_gap
    local status_top_gap, text_w, top_items = layout.status_top_gap, layout.text_w, layout.top_items
    local v_pad, width = layout.v_pad, layout.width

    local flow_description = false
    local flow_upper_text, flow_lower_text = "", ""
    local side_desc_h = 0
    local lower_room = col_h - cover_h - layout.bottom_h
    -- Detect overflow in the compact layout, then reflow into the freed progress space.
    -- A tile much taller than its cover wraps without the setting; beside a narrow one's cover is no room.
    local tall_tile = layout.own_tile and lower_room >= desc_line_h * MIN_DESC_LINES + wrap_gap()
    if layout.narrow and show_description and desc_text ~= "" and tall_tile then
        flow_description, flow_lower_text = true, desc_text
    elseif not layout.narrow and (module_cfg.wrap_description_text == true or tall_tile)
            and show_description and desc_text ~= ""
            and lower_room >= desc_line_h then
        local compact_side_available = math.max(
            0, cover_h - actual_top_h - layout.bottom_h - v_pad * 2)
        local compact_side_desc_h =
            math.floor(compact_side_available / desc_line_h) * desc_line_h
        local overflow_text = desc_text
        if compact_side_desc_h > 0 then
            flow_upper_text, overflow_text = split_text_for_box(
                desc_text, desc_face, description_style.bold == true,
                justify_description_text, text_w, compact_side_desc_h)
        end
        flow_description = overflow_text:gsub("^%s+", "") ~= ""
        if flow_description then
            local side_available = math.max(
                0, cover_h - actual_top_h - layout.navigation_h - v_pad)
            side_desc_h = math.floor(side_available / desc_line_h) * desc_line_h
            if side_desc_h < desc_line_h * MIN_DESC_LINES then side_desc_h = 0 end
            if side_desc_h > 0 then
                flow_upper_text, flow_lower_text = split_text_for_box(
                    desc_text, desc_face, description_style.bold == true,
                    justify_description_text, text_w, side_desc_h)
            else
                flow_lower_text = desc_text
            end
            flow_lower_text = flow_lower_text:gsub("^%s+", "")
            if format_description_html then
                flow_upper_text, flow_lower_text, side_desc_h = "", desc_text, 0
            end
        end
    end
    local progress_w = flow_description and width or text_w
    local progress_row = not ctx.showBookStatus and build_progress_row(progress_w) or nil
    local actual_bottom_h = progress_row and progress_row:getSize().h or 0
    local detail_bottom_h = layout.navigation_h + (flow_description and 0 or actual_bottom_h)
    local spacer_h = math.max(0, cover_h - actual_top_h - detail_bottom_h)
    if status_top_gap and status_bottom_gap and top_items[#top_items - 1] == status_bottom_gap then
        status_top_gap.width = status_top_gap.width + math.floor(spacer_h / 2)
        status_bottom_gap.width = status_bottom_gap.width + math.ceil(spacer_h / 2)
        spacer_h = 0
    end

    layout.show_description = show_description and not layout.narrow
    layout.flow_description, layout.flow_upper_text = flow_description, flow_upper_text
    layout.flow_lower_text, layout.side_desc_h, layout.progress_row = flow_lower_text, side_desc_h, progress_row
    layout.actual_bottom_h, layout.spacer_h = actual_bottom_h, spacer_h
end

-- The cover beside its details, with the description wrapped below when it flows.
local function build_details_body(layout)
    local Screen, actual_bottom_h, col_h = layout.Screen, layout.actual_bottom_h, layout.col_h
    local cover_h, cover_widget, desc_face = layout.cover_h, layout.cover_widget, layout.desc_face
    local desc_line_h, desc_text, description_style = layout.desc_line_h, layout.desc_text, layout.description_style
    local flow_description, flow_lower_text = layout.flow_description, layout.flow_lower_text
    local flow_upper_text, format_description_html = layout.flow_upper_text, layout.format_description_html
    local gap, justify_description_text = layout.gap, layout.justify_description_text
    local progress_row, raw_description = layout.progress_row, layout.raw_description
    local show_description, side_desc_h, spacer_h = layout.show_description, layout.side_desc_h, layout.spacer_h
    local text_w, top_items, v_pad, width = layout.text_w, layout.top_items, layout.v_pad, layout.width

    local function description_widget(text, box_w, box_h, ellipsis)
        if format_description_html then
            local ok_html, HtmlBoxWidget = pcall(require, "ui/widget/htmlboxwidget")
            if ok_html then
                local html_widget = HtmlBoxWidget:new{
                    dimen = Geom:new{ w = box_w, h = box_h },
                }
                local align = justify_description_text and "justify" or "left"
                local bold = description_style.bold == true and "font-weight: bold;" or ""
                local font_file = library_font.resolveStyleFont(description_style.font_face)
                local page_css, font_root = "@page { margin: 0; }", nil
                if font_file:find("/", 1, true) then
                    font_root, font_file = zen_utils.htmlFontRoot(font_file)
                    font_file = font_file:gsub("'", "\\'")
                    page_css = string.format([[
@font-face { font-family: 'ZenDescription'; src: url('%s'); }
@page { margin: 0; font-family: 'ZenDescription'; }
]], font_file)
                end
                html_widget:setContent(raw_description, string.format([[
%s
body { margin: 0; padding: 0; color: #000; line-height: 1.3; text-align: %s !important; %s }
p { margin: 0; }
]], page_css, align, bold), Screen:scaleBySize(description_style.font_size), nil, nil, font_root)
                return html_widget
            end
        end
        return TextBoxWidget:new{
            text = text,
            width = box_w,
            height = box_h,
            face = desc_face,
            bold = description_style.bold == true,
            justified = justify_description_text,
            alignment = "left",
            alignment_strict = true,
            fgcolor = Blitbuffer.COLOR_BLACK,
            height_overflow_show_ellipsis = ellipsis,
        }
    end

    local body
    if flow_description then
        local upper_desc_h = side_desc_h
        local lower_slot_h = math.max(0, col_h - cover_h - actual_bottom_h)
        local desc_gap = wrap_gap()
        local min_desc_h = desc_line_h * MIN_DESC_LINES
        local lower_desc_h = math.max(0, math.min(lower_slot_h - desc_gap, math.max(min_desc_h, lower_slot_h - desc_gap * 2)))
        if lower_desc_h < min_desc_h then lower_desc_h = 0 end
        local upper_text, lower_text = flow_upper_text, flow_lower_text

        local side_children = { align = "left" }
        for _i, w in ipairs(top_items) do
            table.insert(side_children, w)
        end
        if upper_text ~= "" and upper_desc_h > 0 then
            local upper_desc = description_widget(
                upper_text, text_w, upper_desc_h, lower_desc_h <= 0)
            local after = math.max(0, spacer_h - v_pad - upper_desc:getSize().h)
            table.insert(side_children, VerticalSpan:new{ width = v_pad })
            table.insert(side_children, upper_desc)
            if after > 0 then
                table.insert(side_children, VerticalSpan:new{ width = after })
            end
        elseif spacer_h > 0 then
            table.insert(side_children, VerticalSpan:new{ width = spacer_h })
        end
        if layout.navigation_row then table.insert(side_children, layout.navigation_row) end

        local side_detail = FrameContainer:new{
            width = text_w,
            height = cover_h,
            padding = 0,
            bordersize = 0,
            background = Background.tile_bg(Blitbuffer.COLOR_WHITE),
            VerticalGroup:new(side_children),
        }
        local flow_children = {
            align = "left",
            HorizontalGroup:new{
                align = "top",
                cover_widget,
                HorizontalSpan:new{ width = gap },
                side_detail,
            },
        }
        if lower_text ~= "" and lower_desc_h > 0 then
            local lower_desc = description_widget(
                lower_text, width, lower_desc_h, true)
            local after = math.max(0,
                lower_slot_h - desc_gap - lower_desc:getSize().h)
            table.insert(flow_children, VerticalSpan:new{ width = desc_gap })
            table.insert(flow_children, lower_desc)
            if after > 0 then
                table.insert(flow_children, VerticalSpan:new{ width = after })
            end
        elseif lower_slot_h > 0 then
            table.insert(flow_children, VerticalSpan:new{ width = lower_slot_h })
        end
        if progress_row then table.insert(flow_children, progress_row) end
        body = VerticalGroup:new(flow_children)
    else
        local desc_available = math.max(0, spacer_h - v_pad * 2)
        local can_show_desc = show_description and desc_text ~= ""
            and desc_available >= desc_line_h * MIN_DESC_LINES
        local desc_h = can_show_desc
            and math.floor(desc_available / desc_line_h) * desc_line_h or 0
        local detail_children = { align = "left" }
        for _i, w in ipairs(top_items) do
            table.insert(detail_children, w)
        end
        if can_show_desc and desc_h > 0 then
            local desc_widget = description_widget(desc_text, text_w, desc_h, true)
            local after = math.max(0, spacer_h - v_pad - desc_widget:getSize().h)
            table.insert(detail_children, VerticalSpan:new{ width = v_pad })
            table.insert(detail_children, desc_widget)
            if after > 0 then
                table.insert(detail_children, VerticalSpan:new{ width = after })
            end
        elseif spacer_h > 0 then
            table.insert(detail_children, VerticalSpan:new{ width = spacer_h })
        end
        if layout.navigation_row then table.insert(detail_children, layout.navigation_row) end
        if progress_row then table.insert(detail_children, progress_row) end

        local detail = FrameContainer:new{
            width = text_w,
            height = cover_h,
            padding = 0,
            bordersize = 0,
            background = Background.tile_bg(Blitbuffer.COLOR_WHITE),
            VerticalGroup:new(detail_children),
        }
        body = HorizontalGroup:new{
            align = "top",
            cover_widget,
            HorizontalSpan:new{ width = gap },
            detail,
        }
    end

    layout.body = body
end

function M.build(ctx, source_key)
    local outer_width = ctx.width
    local outer_height = ctx.height
    local Screen = Device.screen
    local padding = Screen:scaleBySize(8)
    local width = math.max(1, outer_width - padding * 2)
    local height = math.max(1, outer_height - padding * 2)
    local module_cfg = type(ctx.module_cfg) == "table" and ctx.module_cfg or {}
    local interactive = module_cfg.interactive ~= false
    local source = source_key or HomePresets.featuredSourceKey(module_cfg.default_source)
    local col_top_pad = math.max(1, Screen:scaleBySize(4))
    local col_bottom_pad = math.max(3, math.floor(height * 0.02))
    local gap = math.max(4, math.floor(width * 0.025))
    -- The assigned height is an upper bound; normal details stop at cover height.
    local col_h = math.max(1, height - col_top_pad - col_bottom_pad)
    -- Reserve at least 60% of the usable row width for book details.
    local cover_max_w = math.max(1, math.floor(math.max(1, width - gap) * cover_share(outer_width)))
    -- Target size lets the provider skip decoding a cover RenderCache already holds.
    local target_w, target_h = cover_common.target_dims(nil, cover_max_w, col_h)
    -- A title above, where the cover leaves room for it.
    local BookList = require("modules/library/home/widgets/book_list")
    local title_top, header_gap = BookList.titleSpacing()
    local header
    local top = padding -- room above the content
    if module_cfg.show_title ~= false and not ctx.showBookStatus then
        header = BookList.header(HEADERS[source] or HEADERS.recently_read, width)
        -- A title sits at the top as on the book lists beside it, the padding above going to the cover.
        local need = math.max(header_gap, header:getSize().h + header_gap + title_top - padding - col_top_pad)
        if col_h - target_h >= need then
            col_h = col_h - need
            top, col_top_pad = 0, title_top
            height = math.max(1, outer_height - padding)
        else
            WidgetResources.free(header)
            header = nil
        end
    end
    local book = ctx.data:getFeaturedBook(source, "default", nil, { w = target_w, h = target_h })
    local show_description = module_cfg.show_description ~= false
    local format_description_html = module_cfg.format_description_html == true
    local justify_description_text = module_cfg.justify_description_text == true
    local show_status_bar = module_cfg.show_status_bar == true and type(ctx.buildStatusRow) == "function"
    local cover_widget, cover_w, cover_actual_h

    if not book then
        local empty_cover = cover_common.make_empty_cover_widget(
            source, width, height,
            { border = cover_common.BORDER_SIZE, background = Blitbuffer.COLOR_LIGHT_GRAY }
        )
        local empty_size = empty_cover:getSize()
        local empty_top = math.floor(math.max(0, outer_height - (empty_size.h or outer_height)) / 2)
        local visual_shift = 0
        local empty_container = CenterContainer:new{
            dimen = Geom:new{ w = outer_width, h = outer_height },
            empty_cover,
        }
        local original_empty_paint = empty_container.paintTo
        empty_container.paintTo = function(self, bb, x, y)
            return original_empty_paint(self, bb, x, y + visual_shift)
        end
        if type(ctx.setContentBounds) == "function" then
            ctx.setContentBounds{
                top = empty_top,
                bottom = empty_top + (empty_size.h or outer_height),
                min_shift = -empty_top,
                max_shift = outer_height - empty_top - (empty_size.h or outer_height),
                set_shift = function(shift) visual_shift = shift end,
            }
        end
        return FrameContainer:new{
            width = outer_width,
            height = outer_height,
            padding = 0,
            bordersize = 0,
            background = Background.tile_bg(Blitbuffer.COLOR_WHITE),
            empty_container,
        }
    end

    if type(ctx.setWidgetActions) == "function" then
        ctx.setWidgetActions{
            activate = function()
                if ctx.openCover then return ctx.openCover() end
                set_opening_banner_cover(cover_widget)
                ctx.openBook(book.path)
                return true
            end,
            context = function()
                if ctx.showBookMenu then return ctx.showBookMenu(book.path, source) end
                return false
            end,
        }
    end

    cover_widget, cover_w, cover_actual_h = cover_common.make_cover_widget(
        book, cover_max_w, col_h,
        { border = cover_common.BORDER_SIZE, background = Blitbuffer.COLOR_LIGHT_GRAY }
    )
    local cover_col_w = math.max(1, cover_w or cover_max_w)
    gap = math.min(gap, math.max(0, width - cover_col_w - 1))
    local text_w = math.max(1, width - cover_col_w - gap)

    -- Measurements the layout steps share.
    local layout = {}
    layout.Screen, layout.book, layout.col_h, layout.cover_actual_h = Screen, book, col_h, cover_actual_h
    layout.cover_widget, layout.format_description_html, layout.gap = cover_widget, format_description_html, gap
    layout.justify_description_text, layout.module_cfg = justify_description_text, module_cfg
    local narrow = is_narrow(outer_width)
    layout.show_description, layout.show_status_bar, layout.text_w = show_description, show_status_bar, text_w
    layout.narrow, layout.title_lines = narrow, narrow and 3 or 2
    layout.width = width
    layout.own_tile = not ctx.showBookStatus and type(ctx.setContentBounds) ~= "function" -- not a row Home shifts
    fit_text_faces(layout, ctx)

    measure_progress(layout, ctx)

    build_top_block(layout, ctx)
    plan_description_flow(layout, ctx)

    build_details_body(layout)
    local body = layout.body

    local visual_group = VerticalGroup:new{
        align = "center",
        VerticalSpan:new{ width = col_top_pad },
        header and VerticalGroup:new{ align = "left", header, VerticalSpan:new{ width = header_gap }, body } or body,
    }
    local visual_size = visual_group:getSize()
    local visual_shift = 0
    local content_container = TopContainer:new{
        dimen = Geom:new{ w = width, h = height },
        visual_group,
    }
    local original_content_paint = content_container.paintTo
    content_container.paintTo = function(self, bb, x, y)
        return original_content_paint(self, bb, x, y + visual_shift)
    end
    if type(ctx.setContentBounds) == "function" then
        local visual_top = top + col_top_pad
        local visual_bottom = top + (visual_size.h or height)
        ctx.setContentBounds{
            top = visual_top,
            bottom = visual_bottom,
            min_shift = -visual_top,
            max_shift = outer_height - visual_bottom,
            set_shift = function(shift) visual_shift = shift end,
        }
    end

    local frame = FrameContainer:new{
        width = outer_width,
        height = outer_height,
        padding = 0,
        padding_top = top,
        padding_left = math.floor((outer_width - width) / 2),
        bordersize = 0,
        background = Background.tile_bg(Blitbuffer.COLOR_WHITE),
        content_container,
    }

    if not Device:isTouchDevice() or not interactive and not ctx.openCover then
        return frame
    end
    local tap = InputContainer:new{
        dimen = Geom:new{ w = outer_width, h = outer_height },
        ges_events = {
            TapFeatured = {
                GestureRange:new{ ges = "tap", range = Geom:new{
                    x = 0, y = 0,
                    w = Screen:getWidth(), h = Screen:getHeight(),
                } },
            },
            HoldFeatured = {
                GestureRange:new{ ges = "hold", range = Geom:new{
                    x = 0, y = 0,
                    w = Screen:getWidth(), h = Screen:getHeight(),
                } },
            },
        },
    }
    tap.onTapFeatured = function(tap_self, _arg, ges)
        if not tap_self.dimen or not ges or not ges.pos then return false end
        if ctx.openTopMenu and ctx.openTopMenu(ges) then return true end
        if not tap_self.dimen:contains(ges.pos) then return false end
        if ctx.openCover then
            if cover_widget.dimen and cover_widget.dimen:contains(ges.pos) then return ctx.openCover() end
            return true
        end
        if ges.time ~= nil and not BookOpenTap.shouldOpen(book.path, ges.time, function()
            tap.onHoldFeatured(tap_self, nil, ges)
        end, function()
            tap.onTapFeatured(tap_self, nil, ges)
        end) then return true end
        set_opening_banner_cover(cover_widget)
        ctx.openBook(book.path)
        return true
    end
    tap.onHoldFeatured = function(tap_self, _arg, ges)
        if not tap_self.dimen or not ges or not ges.pos then return false end
        if not tap_self.dimen:contains(ges.pos) then return false end
        BookOpenTap.reset()
        if ctx.showBookMenu then return ctx.showBookMenu(book.path) end
        return false
    end
    tap[1] = frame
    WidgetResources.wrapFree(tap, BookOpenTap.reset)
    return tap
end

return M
