-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

local Background = require("common/ui/background")
local Blitbuffer = require("ffi/blitbuffer")
local DateFormat = require("common/core/date_format")
local Device = require("device")
local Geom = require("ui/geometry")
local Scale = require("common/ui/scale")
local FrameContainer = require("ui/widget/container/framecontainer")
local RenderText = require("ui/rendertext")
local TextWidget = require("ui/widget/textwidget")
local WidgetResources = require("common/ui/widget_resources")
local utils = require("common/core/utils")
local library_font = require("common/ui/fonts/library_font")
local _ = require("gettext")

local DEFAULT_MAX_TIME_SIZE = 36
local MAX_TIME_SIZE = 52
local DATE_RATIO = 0.36 -- date size to time size
-- A tile up to half the screen wide: a larger date under a time that leaves room at the sides.
local TILE_MAX_WIDTH = 0.6
local TILE_DATE_RATIO = 0.48
local TILE_TIME_WIDTH = 0.88

-- Rounded, and the minimum when the setting is not a number.
local function clamp(value, minimum, maximum)
    return utils.clamp(math.floor((tonumber(value) or minimum) + 0.5), minimum, maximum)
end

local function time_text()
    local gs = rawget(_G, "G_reader_settings")
    local twelve_hour = gs and gs:isTrue("twelve_hour_clock")
    local text = os.date(twelve_hour and "%I:%M" or "%H:%M") --[[@as string]] -- else the checker's guess between os.date's results varies by run
    if twelve_hour then
        text = text:gsub("^0(%d:)", "%1")
    end
    return text
end

local function clock_styles(module_cfg)
    local text_styles = type(module_cfg.text_styles) == "table"
        and module_cfg.text_styles or {}
    local time_style = type(text_styles.time) == "table" and text_styles.time or {}
    local date_style = type(text_styles.date) == "table" and text_styles.date or {}
    local time_font_name = type(time_style.font_face) == "string"
        and time_style.font_face ~= "" and time_style.font_face or "default"
    local date_font_name = type(date_style.font_face) == "string"
        and date_style.font_face ~= "" and date_style.font_face or "default"
    return time_style, date_style, time_font_name, date_font_name
end

local function fit_text(font_name, text, px, width)
    while true do
        local widget = TextWidget:new{
            text = text,
            face = library_font.getStyleFace(font_name, Scale.font(px)),
        }
        local w = widget:getSize().w or 0
        if w <= width or px <= 4 then return widget, px end
        WidgetResources.free(widget)
        px = math.max(4, math.min(px - 1, math.floor(px * width / w)))
    end
end

-- The date fits the width on its own, so a long one never holds the time back: a little smaller,
-- else with short names.
local function new_date_widget(fonts, px, width)
    local dw, fitted = fit_text(fonts.date_font, fonts.date_str, px, width)
    if fitted >= px * 0.8 then return dw end
    WidgetResources.free(dw)
    fonts.short_date_str = fonts.short_date_str or DateFormat.formatShortWithWeekday()
    return (fit_text(fonts.date_font, fonts.short_date_str, px, width))
end

-- Painted top and bottom of a line, without the font's blank room.
local function ink_bounds(widget)
    local baseline = widget:getBaseline()
    local metrics = RenderText:sizeUtf8Text(0, false, widget.face, widget.text, true, widget.bold)
    return baseline - metrics.y_top, baseline + metrics.y_bottom
end

local function new_clock_widgets(fonts, time_px, date_px, width, date_gap)
    local tw = TextWidget:new{
        text = fonts.time_str,
        face = library_font.getStyleFace(fonts.time_font, Scale.font(time_px)),
        bold = true,
    }
    local dw = new_date_widget(fonts, date_px or math.max(4, math.floor(time_px * fonts.date_ratio)), width)
    local ts, ds = tw:getSize(), dw:getSize()
    local th, dh = ts.h or 18, ds.h or 10
    local overlap = math.floor(th * 0.16)
    return { tw = tw, dw = dw, ts = ts, ds = ds, th = th, dh = dh, overlap = overlap,
        ch = th - overlap + date_gap + dh }
end

-- The largest clock within width (and max_h when given); the caller frees its widgets.
local function fit_clock(module_cfg, width, max_h)
    local time_style, date_style, time_font, date_font = clock_styles(module_cfg)
    local tile = module_cfg.automatic_font_size ~= false
        and width <= Device.screen:getWidth() * TILE_MAX_WIDTH
    local fonts = { time_font = time_font, date_font = date_font,
        date_ratio = tile and TILE_DATE_RATIO or DATE_RATIO,
        time_str = time_text(), date_str = DateFormat.formatLongWithWeekday() }
    local date_gap = math.max(1, Device.screen:scaleBySize(2))
    width = math.max(1, width - Device.screen:scaleBySize(12)) -- a margin at the sides
    local time_width = tile and math.floor(width * TILE_TIME_WIDTH) or width
    local best
    local function keep_if_fits(time_px, date_px)
        local c = new_clock_widgets(fonts, time_px, date_px, width, date_gap)
        if (c.ts.w or 0) <= time_width and (not max_h or c.ch <= max_h) then
            if best then
                WidgetResources.free(best.tw)
                WidgetResources.free(best.dw)
            end
            best = c
            return true
        end
        WidgetResources.free(c.tw)
        WidgetResources.free(c.dw)
        return false
    end
    if module_cfg.automatic_font_size ~= false then
        local low = 4
        local own = tonumber(module_cfg.max_font_size)
        local high = own and clamp(own, 8, MAX_TIME_SIZE) or math.floor(DEFAULT_MAX_TIME_SIZE * Scale.growth(max_h))
        while low <= high do
            local time_px = math.floor((low + high) / 2)
            if keep_if_fits(time_px) then low = time_px + 1 else high = time_px - 1 end
        end
    else
        local time_px = clamp(time_style.font_size, 8, MAX_TIME_SIZE)
        local date_px = clamp(date_style.font_size, 6, 80)
        local scale = 1
        while scale >= 0.25 and not keep_if_fits(
                math.max(4, math.floor(time_px * scale + 0.5)),
                math.max(4, math.floor(date_px * scale + 0.5))) do
            scale = scale - 0.05
        end
    end
    return best or new_clock_widgets(fonts, 4, 4, width, date_gap), date_gap
end

local function preferred_height(ctx)
    ctx = type(ctx) == "table" and ctx or {}
    local Screen = Device.screen
    local clock = fit_clock(type(ctx.module_cfg) == "table" and ctx.module_cfg or {},
        math.max(1, tonumber(ctx.width) or Screen:getWidth()))
    WidgetResources.free(clock.tw)
    WidgetResources.free(clock.dw)
    return clock.ch + Screen:scaleBySize(2)
end

return {
    id = "datetime",
    label = _("Date/time"),
    size = "sm",
    clock = true,
    preferredHeight = preferred_height,
    build = function(ctx)
        local width = ctx.width
        local height = ctx.height
        local Screen = Device.screen
        local module_cfg = type(ctx.module_cfg) == "table" and ctx.module_cfg or {}
        local date_gap
        local max_content_h = math.max(1, height - Screen:scaleBySize(2))
        local time_widget
        local date_widget
        local time_size
        local date_size
        local time_h
        local date_h
        local content_h
        local time_date_overlap = 0
        local top = 0
        local visual_shift = 0
        local resources = {}

        local function rebuild_clock_widgets()
            WidgetResources.free(time_widget)
            WidgetResources.free(date_widget)
            resources[1] = nil
            resources[2] = nil
            local best
            best, date_gap = fit_clock(module_cfg, width, max_content_h)
            time_widget = best.tw
            date_widget = best.dw
            time_size = best.ts
            date_size = best.ds
            time_h = best.th
            date_h = best.dh
            content_h = best.ch
            time_date_overlap = best.overlap

            resources[1] = time_widget
            resources[2] = date_widget

            local ink_top = ink_bounds(time_widget)
            local _date_top, date_bottom = ink_bounds(date_widget)
            local ink_bottom = content_h - date_h + date_bottom
            top = math.floor((height - ink_top - ink_bottom) / 2)
        end

        rebuild_clock_widgets()
        if type(ctx.setContentBounds) == "function" then
            local date_top = math.min(
                height - date_h,
                top + time_h - time_date_overlap + date_gap
            )
            local visual_top = math.min(top, date_top)
            local visual_bottom = math.max(top + time_h, date_top + date_h)
            ctx.setContentBounds{
                top = visual_top,
                bottom = visual_bottom,
                min_shift = -visual_top,
                max_shift = height - visual_bottom,
                set_shift = function(shift) visual_shift = shift end,
            }
        end

        local content = WidgetResources.managedPaintWidget{
            dimen = Geom:new{ w = width, h = height },
            resources = resources,
            paintTo = function(_self, bb, x, y)
                local time_x = x + math.floor((width - (time_size.w or 0)) / 2)
                local date_x = x + math.floor((width - (date_size.w or 0)) / 2)
                local time_y = y + top + visual_shift
                local date_y = math.min(
                    y + height - date_h,
                    y + top + time_h - time_date_overlap + date_gap
                ) + visual_shift
                time_widget:paintTo(bb, time_x, time_y)
                date_widget:paintTo(bb, date_x, date_y)
            end,
            free = function()
                time_widget = nil
                date_widget = nil
            end,
        }

        local frame = FrameContainer:new{
            width = width,
            height = height,
            padding = 0,
            bordersize = 0,
            background = Background.tile_bg(Blitbuffer.COLOR_WHITE),
            content,
        }
        if type(ctx.registerClockRefresh) == "function" then
            ctx.registerClockRefresh(function()
                rebuild_clock_widgets()
                return true
            end, frame, { "time", "date" })
        end
        return frame
    end,
}
