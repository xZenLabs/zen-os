-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- One stat in its own box: a count from the library or reading time and pages over a period.
local Triplet = require("modules/library/home/widgets/stats_triplet")
local _ = require("gettext")

local FIELDS = Triplet.FIELDS
local DEFAULT_FIELD = "today_duration"
local DEFAULT_MAX_FONT_SIZE = 28

-- In settings order.
local CHOICES = {
    "today_duration", "today_pages", "week_duration", "week_pages", "month_duration", "month_pages",
    "year_duration", "year_pages", "lifetime_duration", "lifetime_pages", "streak",
    "reading_books", "finished_this_month", "finished_this_year", "finished_total",
    "library_books", "library_authors", "library_series", "library_collections", "library_tbr", "search",
}

local function field_of(mcfg)
    return FIELDS[mcfg.field] or FIELDS[DEFAULT_FIELD]
end

-- The triplet's ctx with a larger font size cap unless one is set; none is stored for a fresh install.
local function stat_ctx(ctx)
    local mcfg = type(ctx.module_cfg) == "table" and ctx.module_cfg or {}
    local Scale = require("common/ui/scale")
    return setmetatable({ module_cfg = setmetatable(
        { max_font_size = mcfg.max_font_size or math.floor(DEFAULT_MAX_FONT_SIZE * Scale.growth(ctx.height)) }, { __index = mcfg }) }, { __index = ctx })
end

-- A library count or shortcut opens its view on a tap.
---@param ctx table
---@param widget table
---@param view string a navbar view id
---@return table
local function tappable(ctx, widget, view)
    local function open() return type(ctx.executeControl) == "function" and ctx.executeControl({ id = view }) == true end
    if type(ctx.setWidgetActions) == "function" then ctx.setWidgetActions{ activate = open } end
    local Device = require("device")
    if not Device:isTouchDevice() then return widget end
    local Geom = require("ui/geometry")
    local tap = require("ui/widget/container/inputcontainer"):new{
        dimen = Geom:new{ w = ctx.width, h = ctx.height },
        ges_events = { TapStat = { require("ui/gesturerange"):new{ ges = "tap",
            range = Geom:new{ x = 0, y = 0, w = Device.screen:getWidth(), h = Device.screen:getHeight() } } } },
        widget,
    }
    function tap:onTapStat(_arg, ges)
        if ctx.openTopMenu and ctx.openTopMenu(ges) then return true end
        if not (self.dimen and ges and ges.pos and self.dimen:contains(ges.pos)) then return false end
        return open()
    end
    return tap
end

return {
    id = "stat",
    label = _("Stat"),
    size = "xs",
    min_units = 1,
    widths = { 1, 2, 3, 6 },
    multiple = true,
    card_inset = 0.5, -- of the box padding: its centered text needs less
    date_dependent = true,
    defaults = function(mcfg)
        if not FIELDS[mcfg.field] then mcfg.field = DEFAULT_FIELD end
        if mcfg.stat_style == nil then mcfg.stat_style = "none" end
    end,
    title = function(mcfg) return _("Stat") .. ": " .. field_of(mcfg).label end,
    stats_fields = function(mcfg)
        local field = field_of(type(mcfg) == "table" and mcfg or {})
        return field.library and {} or { field.id }
    end,
    settings = function(o)
        local options = {}
        for _i, id in ipairs(CHOICES) do options[#options + 1] = { id, FIELDS[id].label } end
        return require("modules/settings/items").radios{
            cfg = o.cfg, key = "field", options = options, default = DEFAULT_FIELD,
            on_change = function(touchmenu_instance)
                o.save()
                if touchmenu_instance then touchmenu_instance:updateItems() end
            end,
        }
    end,
    preferredHeight = function(ctx) return Triplet.preferredHeight(stat_ctx(ctx)) end,
    build = function(ctx)
        ctx = stat_ctx(ctx)
        local field = field_of(ctx.module_cfg)
        local widget = Triplet.buildStats(ctx, { field }, true)
        return field.open and tappable(ctx, widget, field.open) or widget
    end,
}
