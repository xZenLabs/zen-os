-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Home strip part: cover sizes, rows per width and the strip's layout metrics.
return function(M)
    local TextBoxWidget = require("ui/widget/textboxwidget")
    local CoverUtils = require("common/books/cover_utils")
    local library_font = require("common/ui/fonts/library_font")
    local Device = require("device")
    local WidgetResources = require("common/ui/widget_resources")
    local State = require("common/core/state")
    local MIN_RESPONSIVE_COVER_W = 100

    local function cover_height_for_width(width)
        local ratio = type(CoverUtils.getRatio) == "function"
            and tonumber(CoverUtils.getRatio()) or 2 / 3
        return math.max(1, math.floor(width / math.max(0.1, ratio)))
    end

    local function responsive_per_row(width)
        local Screen = Device.screen
        local min_gap = math.max(6, math.min(
            Screen:scaleBySize(14), math.floor(width * 0.018)))
        local target_cover_w = math.max(24, Screen:scaleBySize(MIN_RESPONSIVE_COVER_W))
        return math.max(3, math.min(5,
            math.floor((width + min_gap) / (target_cover_w + min_gap))))
    end

    function M.max_books_for_width(outer_width, two_rows)
        local Screen = Device.screen
        outer_width = math.max(1, math.floor(tonumber(outer_width) or 1))
        local width = math.max(1, outer_width - Screen:scaleBySize(8) * 2)
        return responsive_per_row(width) * (two_rows == true and 2 or 1)
    end

    local function strip_layout_metrics(outer_width, module_cfg)
        outer_width = math.max(1, math.floor(tonumber(outer_width) or 1))
        module_cfg = type(module_cfg) == "table" and module_cfg or {}
        local Screen = Device.screen
        local controls = type(module_cfg.controls) == "table" and module_cfg.controls or {}
        local controls_enabled = controls.enabled == true
        local controls_height = controls_enabled and Screen:scaleBySize(M.CONTROLS_HEIGHT) or 0
        local controls_gap = controls_enabled and math.max(12, Screen:scaleBySize(18)) or 0
        local controls_top_gap = controls_gap
        local padding = Screen:scaleBySize(8)
        local width = math.max(1, outer_width - padding * 2)
        local two_rows = module_cfg.two_rows == true
        local vertical_padding = two_rows and 0 or math.max(2, Screen:scaleBySize(4))
        local count = tonumber(module_cfg.count) or (two_rows and 8 or 4)
        if two_rows then
            if count < 2 then count = 2 end
            if count > 10 then count = 10 end
        else
            if count < 3 then count = 3 end
            if count > 5 then count = 5 end
        end
        local rows = two_rows and 2 or 1
        count = math.min(count, responsive_per_row(width) * rows)
        local per_row = two_rows and math.ceil(count / 2) or count
        local strip_title_face = library_font.getFace(16)
        local title_h = 0
        local title_gap = 0
        if module_cfg.show_strip_titles == true then
            local probe = TextBoxWidget:new{
                text = "Ag",
                width = width,
                face = strip_title_face,
                bold = true,
            }
            title_h = probe:getSize().h
            WidgetResources.free(probe)
            if title_h < 1 then title_h = math.max(14, Screen:scaleBySize(12)) end
            title_gap = math.max(1, Screen:scaleBySize(2))
        end
        local row_gap = two_rows and math.max(3, Screen:scaleBySize(10)) or 0
        -- Page dots band under the covers. Reserved whenever the indicator is
        -- enabled (whether or not the current source has more than one page), so
        -- the row keeps one height on every source and the dots always have room.
        -- Use the Library pager's dot spacing, with smaller dots below the covers.
        local show_page_dots = module_cfg.show_page_indicator ~= false
        local dot_diam = show_page_dots and math.max(6, Screen:scaleBySize(8)) or 0
        local dot_gap = show_page_dots and math.max(6, Screen:scaleBySize(12)) or 0
        local dot_gap_above = show_page_dots and math.max(4, Screen:scaleBySize(12)) or 0
        local dot_gap_below = show_page_dots and math.max(2, Screen:scaleBySize(2)) or 0
        local screen_w = tonumber(Screen:getWidth()) or outer_width
        local screen_h = tonumber(Screen:getHeight()) or outer_width
        local short_side = math.max(1, math.min(screen_w, screen_h))
        local phone_shaped = math.max(screen_w, screen_h) / short_side >= 1.6
        return {
            controls_enabled = controls_enabled,
            controls_height = controls_height,
            controls_gap = controls_gap,
            controls_top_gap = controls_top_gap,
            padding = padding,
            vertical_padding = vertical_padding,
            width = width,
            two_rows = two_rows,
            count = count,
            rows = rows,
            per_row = per_row,
            row_gap = row_gap,
            row_top_pad = two_rows and 0 or math.max(4, Screen:scaleBySize(4)),
            row_bottom_pad = two_rows and 0 or math.max(4, Screen:scaleBySize(4)),
            row_inner_bottom_pad = two_rows and math.max(2, Screen:scaleBySize(4)) or 0,
            strip_title_face = strip_title_face,
            title_h = title_h,
            title_gap = title_gap,
            phone_shaped = phone_shaped,
            dot_diam = dot_diam,
            dot_gap = dot_gap,
            dot_gap_above = dot_gap_above,
            dots_h = dot_gap_above + dot_diam + dot_gap_below,
        }
    end

    function M.preferred_height(outer_width, module_cfg)
        local metrics = strip_layout_metrics(outer_width, module_cfg)
        local Screen = Device.screen
        local min_gap = math.max(6, math.min(
            Screen:scaleBySize(14), math.floor(metrics.width * 0.018)))
        local cover_w = math.max(24, math.floor(
            (metrics.width - min_gap * (metrics.per_row - 1)) / metrics.per_row))
        local cover_h = math.max(28, cover_height_for_width(cover_w))
        return metrics.controls_top_gap + metrics.controls_height + metrics.controls_gap
            + metrics.vertical_padding * 2
            + metrics.row_top_pad + metrics.row_bottom_pad
            + metrics.rows * (cover_h + metrics.title_gap + metrics.title_h)
            + math.max(0, metrics.rows - 1)
                * (metrics.row_gap + metrics.row_inner_bottom_pad)
            + metrics.dots_h
    end

    local function set_opening_banner_cover(cover)
        local set_cover = State.set_opening_banner_cover
        if type(set_cover) == "function" then set_cover(cover) end
    end

    -- Strip badge helpers.

    local function get_zen_config(plugin)
        if plugin and type(plugin.config) == "table" then
            return plugin.config
        end
        return require("config/manager").get()
    end

    return {
        cover_height_for_width = cover_height_for_width,
        strip_layout_metrics = strip_layout_metrics,
        set_opening_banner_cover = set_opening_banner_cover,
        get_zen_config = get_zen_config,
    }
end
