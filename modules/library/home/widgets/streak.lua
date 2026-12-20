-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Streak: the days read in a row and the last seven days as dots.
local _ = require("gettext")

local VALUE_MAX, VALUE_MIN = 20, 8
local LABEL_SIZE = 7
local DAYS = 7

local function build(ctx)
    local Background = require("common/ui/background")
    local Blitbuffer = require("ffi/blitbuffer")
    local ChartInk = require("common/ui/chart_ink")
    local Device = require("device")
    local Font = require("ui/font")
    local Geom = require("ui/geometry")
    local IconWidget = require("ui/widget/iconwidget")
    local Scale = require("common/ui/scale")
    local TextWidget = require("ui/widget/textwidget")
    local WidgetResources = require("common/ui/widget_resources")
    local icon_utils = require("common/ui/icons/icon_utils")
    local T = require("ffi/util").template

    local function S(v) return Device.screen:scaleBySize(v) end
    local width, height = ctx.width, ctx.height
    local stats = type(ctx.data) == "table" and ctx.data.stats or {}
    local series = require("modules/library/home/day_series").get(stats)
    local streak = tonumber(stats.streak) or 0
    local pad, gap = S(8), S(4)
    local inner_w, inner_h = math.max(1, width - pad * 2), math.max(1, height - pad * 2)

    local resources = {}
    local function text(str, size, bold)
        local w = TextWidget:new{ text = str, bold = bold, padding = 0, fgcolor = Blitbuffer.COLOR_BLACK,
            face = Font:getFace("smallinfofont", Scale.font(size)) }
        resources[#resources + 1] = w
        local dimen = w:getSize()
        return { widget = w, w = dimen.w or 0, h = dimen.h or 0 }
    end
    local flame_file = icon_utils.resolveIcon(icon_utils.pluginDir(), "flame")
    local function flame(size)
        if not flame_file then return nil end
        local w = IconWidget:new{ file = flame_file, width = size, height = size, alpha = true }
        resources[#resources + 1] = w
        return { widget = w, w = size, h = size }
    end

    local growth = Scale.growth(height)
    local label = text(_("Streak"), math.floor(LABEL_SIZE * growth), true)
    local dot = math.max(S(4), math.min(math.floor(label.h * 0.8), math.floor(inner_w / (DAYS * 1.5 - 0.5))))
    local dot_gap = math.floor(dot / 2)
    local dots_w = DAYS * dot + (DAYS - 1) * dot_gap

    -- The count as large as the room allows, down to `min_size`; nil when it does not fit.
    local count = streak == 1 and _("1 day") or T(_("%1 days"), streak)
    local function fitted_value(room_w, room_h, min_size, with_icon)
        for size = math.floor(VALUE_MAX * growth), min_size, -1 do
            local value = text(count, size, true)
            local icon_w = with_icon and flame_file and math.floor(value.h * 0.62) or 0
            if value.h <= room_h and value.w + (icon_w > 0 and icon_w + gap or 0) <= room_w then return value, icon_w end
            WidgetResources.free(table.remove(resources))
        end
    end
    -- Tall: a label, the count, the dots along the bottom. Short: the count beside the dots, or over
    -- them when narrow.
    local value, icon_w = fitted_value(inner_w, inner_h - label.h - dot - gap * 2, 12)
    local header, beside = value ~= nil, false
    if not header then
        WidgetResources.free(table.remove(resources))
        value, icon_w = fitted_value(inner_w - dots_w - gap * 3, inner_h, 12, true)
        beside = value ~= nil
        if not beside then value, icon_w = fitted_value(inner_w, inner_h - dot - gap, VALUE_MIN, true) end
        if not value then value, icon_w = text(count, VALUE_MIN, true), 0 end
    end
    local icon = flame(header and math.floor(label.h * 0.8) or icon_w)
    local row_w = value.w + (not header and icon and icon.w + gap or 0)

    local fill = ChartInk.tint(1) or Blitbuffer.COLOR_BLACK
    local days, n = series.days, #series.days
    local value_x, dots_x = pad, pad
    local value_y, dots_y
    if header then
        dots_y = height - pad - dot
        value_y = pad + label.h + math.floor((dots_y - pad - label.h - value.h) / 2)
    elseif beside then
        value_y = pad + math.floor((inner_h - value.h) / 2)
        dots_x, dots_y = pad + inner_w - dots_w, pad + math.floor((inner_h - dot) / 2)
    else
        -- Centred, like a Stat beside it.
        value_x = pad + math.floor((inner_w - row_w) / 2)
        value_y = pad + math.floor((inner_h - value.h - gap - dot) / 2)
        dots_y = value_y + value.h + gap
        dots_x = pad + math.floor((inner_w - dots_w) / 2)
    end

    local content = WidgetResources.managedPaintWidget{
        dimen = Geom:new{ w = width, h = height },
        resources = resources,
        paintTo = function(_self, bb, x, y)
            local vx = x + value_x
            if header then
                if icon then icon.widget:paintTo(bb, x + pad, y + pad + math.floor((label.h - icon.h) / 2)) end
                label.widget:paintTo(bb, x + pad + (icon and icon.w + gap or 0), y + pad)
            elseif icon then
                icon.widget:paintTo(bb, vx, y + value_y + math.floor((value.h - icon.h) / 2))
                vx = vx + icon.w + gap
            end
            value.widget:paintTo(bb, vx, y + value_y)
            for i = 1, DAYS do
                local day = days[n - DAYS + i]
                local dx = x + dots_x + (i - 1) * (dot + dot_gap)
                if day and day.minutes > 0 then
                    ChartInk.dot(bb, dx, y + dots_y, dot, fill)
                else
                    ChartInk.border(bb, dx, y + dots_y, dot, dot, math.max(1, S(1)), Blitbuffer.COLOR_BLACK,
                        math.floor(dot / 2))
                end
            end
        end,
    }
    return require("ui/widget/container/framecontainer"):new{
        zen_id = "streak", width = width, height = height, padding = 0, bordersize = 0,
        background = Background.tile_bg(Blitbuffer.COLOR_WHITE),
        content,
    }
end

return {
    id = "streak",
    label = _("Streak"),
    size = "xs",
    min_units = 1,
    widths = { 2, 3, 6 },
    date_dependent = true,
    -- today_duration moves the day series when today's reading does.
    stats_fields = function() return { "streak", "today_duration" } end,
    build = build,
}
