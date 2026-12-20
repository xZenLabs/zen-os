-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

local Accent = require("common/ui/accent")
local Background = require("common/ui/background")
local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Geom = require("ui/geometry")
local Scale = require("common/ui/scale")
local CenterContainer = require("ui/widget/container/centercontainer")
local FrameContainer = require("ui/widget/container/framecontainer")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local IconPacks = require("common/ui/icons/icon_packs")
local IconWidget = require("ui/widget/iconwidget")
local TextBoxWidget = require("ui/widget/textboxwidget")
local TextWidget = require("ui/widget/textwidget")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")
local Weather = require("common/data/weather")
local WidgetResources = require("common/ui/widget_resources")
local icon_utils = require("common/ui/icons/icon_utils")
local library_font = require("common/ui/fonts/library_font")
local T = require("ffi/util").template
local _ = require("gettext")

local MAX_SIZE = 44
local MIN_SIZE = { row = 20, stack = 20, tall_days = 20, main = 18, tall = 18, line = 16, compact = 4 } -- smallest temperature size per layout

-- Dark mode inverts the screen: paints a colored icon so its colors come out as drawn.
local function paint_true_colors(self, bb, x, y)
    if not Device.screen.night_mode then return IconWidget.paintTo(self, bb, x, y) end
    local size, inverse = self:getSize(), bb:getInverse() == 1
    if inverse then bb:setInverse(0) else bb:invertRect(x, y, size.w, size.h) end
    IconWidget.paintTo(self, bb, x, y)
    if inverse then bb:setInverse(1) else bb:invertRect(x, y, size.w, size.h) end
end

-- In color on a color screen, unless a custom icon replaces it.
local icon_paths = {}
local function icon(name, size)
    if icon_paths[name] == nil then
        icon_paths[name] = icon_utils.resolveIcon(icon_utils.pluginDir(), name) or false
    end
    local path = icon_paths[name] or nil
    local colored = path and Accent.isSupported() and not IconPacks.isPackIcon(path)
        and icon_utils.resolveLocalIcon(icon_utils.pluginDir() .. "color/", name)
    return IconWidget:new{ file = colored or path, width = size, height = size, alpha = true,
        paintTo = colored and paint_true_colors or nil }
end

local function face(size)
    return library_font.getStyleFace("default", Scale.font(size))
end

local function text(value, size, bold)
    return TextWidget:new{ text = value, face = face(size), bold = bold }
end

local function degrees(celsius, unit)
    local value = unit == "f" and celsius * 9 / 5 + 32 or celsius
    return string.format("%d°", math.floor(value + 0.5))
end

local function weekday(date)
    local y, m, d = date:match("^(%d+)-(%d+)-(%d+)$")
    if not y then return date end
    local function int(value) return math.floor(tonumber(value) or 0) end
    local wday = os.date("*t", os.time{ year = int(y), month = int(m), day = int(d), hour = 12 }).wday
    local datetime = require("datetime")
    local short = datetime.weekDays[wday]
    return datetime.shortDayOfWeekTranslation and datetime.shortDayOfWeekTranslation[short] or short
end

local function age_text(age)
    if age < 3600 then return T(_("%1 min ago"), math.max(1, math.floor(age / 60))) end
    if age < 86400 then return T(_("%1 h ago"), math.floor(age / 3600)) end
    return T(_("%1 d ago"), math.floor(age / 86400))
end

local function location_of(cfg)
    if Weather.validLocation(cfg) then return { lat = tonumber(cfg.lat), lon = tonumber(cfg.lon) } end
end

-- Display strings: today from the location's daily dates (a cache read after midnight moves on a day).
local function view_of(result, age, cfg)
    local unit = cfg.unit
    local label, icon_name = Weather.condition(result.code, result.is_day)
    local view = { temp = degrees(result.temp, unit), label = label, icon = icon_name, days = {} }
    local today = result.offset and os.date("!%Y-%m-%d", os.time() + result.offset) or os.date("%Y-%m-%d")
    for _i, day in ipairs(result.days or {}) do
        if day.date == today then
            view.hilo = T(_("H %1 · L %2"), degrees(day.max, unit), degrees(day.min, unit))
        elseif day.date > today and #view.days < 3 then
            local _label, day_icon = Weather.condition(day.code)
            view.days[#view.days + 1] = {
                name = weekday(day.date), icon = day_icon,
                hilo = degrees(day.max, unit) .. "/" .. degrees(day.min, unit),
            }
        end
    end
    local meta = {}
    if type(cfg.name) == "string" and cfg.name ~= "" then meta[1] = cfg.name end
    if not Weather.isFresh(age) and age > 0 then meta[#meta + 1] = age_text(age) end
    view.meta = #meta > 0 and table.concat(meta, " · ") or nil
    if cfg.show_forecast == false then view.days = {} end
    return view
end

-- The icon and temperature, with the rest beside them: in three lines, or two with `line`.
local function main_block(view, size, with_text, line)
    local temp = text(view.temp, size, true)
    local temp_h = temp:getSize().h
    local gap = math.max(2, math.floor(temp_h * 0.12))
    local group = HorizontalGroup:new{ align = "center",
        icon(view.icon, math.floor(temp_h * 0.85)), HorizontalSpan:new{ width = gap }, temp }
    if not with_text then return group end
    local column = VerticalGroup:new{ align = "left", text(view.label, math.floor(size * 0.42), true) }
    if line then
        local rest = view.hilo and view.meta and view.hilo .. " · " .. view.meta or view.hilo or view.meta
        if rest then column[2] = text(rest, math.floor(size * 0.42)) end
    else
        if view.hilo then column[#column + 1] = text(view.hilo, math.floor(size * 0.42)) end
        if view.meta then column[#column + 1] = text(view.meta, math.floor(size * 0.36)) end
    end
    group[#group + 1] = HorizontalSpan:new{ width = gap * 2 }
    group[#group + 1] = column
    return group
end

local function forecast_block(view, size)
    local small = math.floor(size * 0.36)
    local row = HorizontalGroup:new{ align = "top" }
    for i, day in ipairs(view.days) do
        local name = text(day.name, small)
        local line_h = name:getSize().h
        if i > 1 then row[#row + 1] = HorizontalSpan:new{ width = line_h } end
        row[#row + 1] = VerticalGroup:new{ align = "center",
            name, icon(day.icon, math.floor(line_h * 1.3)), text(day.hilo, small) }
    end
    return row
end

-- All of it one under another, for a tile taller than it is wide.
local function tall_block(view, size, with_days)
    local main = main_block(view, size)
    local sep = math.floor(main:getSize().h * 0.3)
    local column = VerticalGroup:new{ align = "center", main, text(view.label, math.floor(size * 0.42), true) }
    if view.hilo then column[#column + 1] = text(view.hilo, math.floor(size * 0.42)) end
    if view.meta then column[#column + 1] = text(view.meta, math.floor(size * 0.36)) end
    if with_days then
        column[#column + 1] = VerticalSpan:new{ width = sep }
        column[#column + 1] = forecast_block(view, size)
    end
    return column
end

local function arrange(mode, view, size)
    if mode == "compact" or mode == "main" or mode == "line" then
        return main_block(view, size, mode ~= "compact", mode == "line")
    end
    if mode == "tall" or mode == "tall_days" then return tall_block(view, size, mode == "tall_days") end
    local main, forecast = main_block(view, size, true), forecast_block(view, size)
    local sep = math.floor(main:getSize().h * 0.3)
    if mode == "row" then
        return HorizontalGroup:new{ align = "center", main, HorizontalSpan:new{ width = sep * 2 }, forecast }
    end
    return VerticalGroup:new{ align = "center", main, VerticalSpan:new{ width = sep }, forecast }
end

-- Largest size of a layout that fits, or nil below its minimum.
local function fit(mode, view, w, h)
    local low, high, best, best_size = MIN_SIZE[mode], math.floor(MAX_SIZE * Scale.growth(h, 1.6)), nil, nil
    while low <= high do
        local size = math.floor((low + high) / 2)
        local widget = arrange(mode, view, size)
        local dimen = widget:getSize()
        if dimen.w <= w and dimen.h <= h then
            WidgetResources.free(best)
            best, best_size, low = widget, size, size + 1
        else
            WidgetResources.free(widget)
            high = size - 1
        end
    end
    return best, best_size
end

-- The first of `modes` that fits, unless a later one is over a fifth larger.
local function largest(modes, view, w, h)
    local best, best_size
    for _i, mode in ipairs(modes) do
        local widget, size = fit(mode, view, w, h)
        if widget and (not best or size > best_size * 1.2) then
            WidgetResources.free(best)
            best, best_size = widget, size
        else
            WidgetResources.free(widget)
        end
    end
    return best
end

local function layout(view, w, h, narrow)
    local days = #view.days > 0
    return days and largest(narrow and { "tall_days" } or { "row", "stack", "tall_days" }, view, w, h)
        or largest(narrow and { "tall" } or { "main", "tall" }, view, w, h)
        or not narrow and fit("line", view, w, h)
        or fit("compact", view, w, h) or arrange("compact", view, MIN_SIZE.compact)
end

local function message(value, w, h)
    for size = 14, 7, -1 do
        local box = TextBoxWidget:new{ text = value, face = face(size), width = w, alignment = "center" }
        if box:getSize().h <= h then return box end
        WidgetResources.free(box)
    end
    return TextBoxWidget:new{ text = value, face = face(7), width = w, height = h, alignment = "center",
        height_overflow_show_ellipsis = true }
end

local function settings_items(item)
    local UIManager = require("ui/uimanager")
    local InfoMessage = require("ui/widget/infomessage")
    local Items = require("modules/settings/items")
    local cfg = item.cfg
    local function changed(touchmenu_instance)
        item.save(true)
        if touchmenu_instance and touchmenu_instance.updateItems then touchmenu_instance:updateItems() end
    end
    local function info(value)
        UIManager:show(InfoMessage:new{ text = value })
    end
    local function set_location(lat, lon, name, touchmenu_instance)
        cfg.lat, cfg.lon, cfg.name = lat, lon, name
        changed(touchmenu_instance)
    end
    local function pick(places, touchmenu_instance)
        if not places then return info(_("Search failed. Try again later.")) end
        if #places == 0 then return info(_("No places found")) end
        local ButtonDialog = require("ui/widget/buttondialog")
        local dialog
        local buttons = {}
        for _i, place in ipairs(places) do
            buttons[#buttons + 1] = { { text = place.label, align = "left", callback = function()
                UIManager:close(dialog)
                set_location(place.lat, place.lon, place.name, touchmenu_instance)
            end } }
        end
        dialog = ButtonDialog:new{ title = _("Pick a location"), buttons = buttons }
        UIManager:show(dialog)
    end
    local function search(touchmenu_instance)
        if not Weather.isOnline() then return info(_("Connect to Wi-Fi to search")) end
        local dialog
        dialog = require("common/ui/zen_dialog"){
            title = _("Search city"),
            input_hint = _("City name"),
            button_text = _("Search"),
            button_callback = function()
                local query = dialog:getInputText()
                UIManager:close(dialog)
                local waiting = InfoMessage:new{ text = _("Searching…") }
                if Weather.search(query, function(places)
                    UIManager:close(waiting)
                    pick(places, touchmenu_instance)
                end) then
                    UIManager:show(waiting)
                elseif not Weather.isOnline() then
                    info(_("Connect to Wi-Fi to search"))
                end
            end,
        }
        UIManager:show(dialog)
        dialog:onShowKeyboard()
    end
    local function coordinates(touchmenu_instance)
        local dialog
        dialog = require("common/ui/zen_dialog"){
            title = _("Latitude, longitude"),
            input = Weather.validLocation(cfg) and string.format("%.4f, %.4f", cfg.lat, cfg.lon) or "",
            input_hint = "52.52, 13.41",
            button_text = _("Save"),
            button_callback = function()
                local lat, lon = dialog:getInputText():match("^%s*(%-?[%d.]+)%s*[,%s]%s*(%-?[%d.]+)%s*$")
                local location = { lat = tonumber(lat), lon = tonumber(lon) }
                if not Weather.validLocation(location) then
                    return info(_("Enter latitude (-90 to 90) and longitude (-180 to 180), like 52.52, 13.41"))
                end
                UIManager:close(dialog)
                set_location(location.lat, location.lon, string.format("%.2f, %.2f", location.lat, location.lon),
                    touchmenu_instance)
            end,
        }
        UIManager:show(dialog)
        dialog:onShowKeyboard()
    end
    local unit_options = { { "c", _("Celsius (°C)") }, { "f", _("Fahrenheit (°F)") } }
    return {
        {
            text_func = function()
                return T(_("Location: %1"), Weather.validLocation(cfg) and cfg.name or _("not set"))
            end,
            help_text = _("The location is sent to Open-Meteo to fetch the forecast."),
            sub_item_table = {
                { text = _("Search city"), keep_menu_open = true, callback = search },
                { text = _("Enter coordinates"), keep_menu_open = true, callback = coordinates },
            },
        },
        {
            text_func = function()
                return T(_("Units: %1"), cfg.unit == "f" and "°F" or "°C")
            end,
            sub_item_table = Items.radios{ cfg = cfg, key = "unit", options = unit_options, default = "c",
                on_change = changed },
        },
        Items.toggle{ text = _("Show forecast"), cfg = cfg, key = "show_forecast", default_on = true,
            on_change = changed },
        {
            text = _("Update now"),
            enabled_func = function() return Weather.validLocation(cfg) and Weather.isOnline() end,
            callback = function() Weather.refresh(location_of(cfg), nil, { force = true }) end,
        },
    }
end

return {
    id = "weather",
    label = _("Weather"),
    size = { units = 2 },
    min_units = 1,
    widths = { 2, 3, 4, 6 },
    multiple = true,
    date_dependent = true,
    defaults = function(mcfg)
        if mcfg.unit ~= "f" then mcfg.unit = "c" end
        if type(mcfg.show_forecast) ~= "boolean" then mcfg.show_forecast = true end
        if Weather.validLocation(mcfg) then
            mcfg.lat, mcfg.lon = tonumber(mcfg.lat), tonumber(mcfg.lon)
            if type(mcfg.name) ~= "string" then mcfg.name = nil end
        else
            mcfg.lat, mcfg.lon, mcfg.name = nil, nil, nil
        end
    end,
    settings = settings_items,
    build = function(ctx)
        local width, height = ctx.width, ctx.height
        local cfg = type(ctx.module_cfg) == "table" and ctx.module_cfg or {}
        local Screen = Device.screen
        local pad = Screen:scaleBySize(4)
        local w, h = math.max(1, width - pad * 2), math.max(1, height - pad)
        local location = location_of(cfg)
        local content, rebuild
        local owner = tostring(ctx.component_id or "weather")
        if not location then
            content = message(_("Set a location in widget settings"), w, h)
        else
            local result, age = Weather.get(location)
            rebuild = type(ctx.rebuildItem) == "function" and function() ctx.rebuildItem() end or nil
            Weather.refresh(location, rebuild, { owner = owner })
            content = result and layout(view_of(result, age, cfg), w, h, width < Screen:getWidth() * 0.4)
                or message(_("No weather yet: connects when Wi-Fi is on"), w, h)
        end
        local frame = FrameContainer:new{
            width = width,
            height = height,
            padding = 0,
            bordersize = 0,
            background = Background.tile_bg(Blitbuffer.COLOR_WHITE),
            CenterContainer:new{ dimen = Geom:new{ w = width, h = height }, content },
        }
        if rebuild then WidgetResources.wrapFree(frame, function() Weather.unwatch(owner, rebuild) end) end
        return frame
    end,
}
