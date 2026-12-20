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
    "library_books", "library_authors", "library_series", "library_tbr",
}

local function field_of(mcfg)
    return FIELDS[mcfg.field] or FIELDS[DEFAULT_FIELD]
end

-- The triplet's ctx with a larger font size cap unless one is set; none is stored for a fresh install.
local function stat_ctx(ctx)
    local mcfg = type(ctx.module_cfg) == "table" and ctx.module_cfg or {}
    return setmetatable({ module_cfg = setmetatable(
        { max_font_size = mcfg.max_font_size or DEFAULT_MAX_FONT_SIZE }, { __index = mcfg }) }, { __index = ctx })
end

return {
    id = "stat",
    label = _("Stat"),
    size = "xs",
    min_units = 1,
    widths = { 1, 2, 3, 6 },
    multiple = true,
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
        return Triplet.buildStats(ctx, { field_of(ctx.module_cfg) }, true)
    end,
}
