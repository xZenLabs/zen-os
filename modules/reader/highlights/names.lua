-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

local Colors = require("modules/reader/highlights/names/colors")

local function lookup_of(ReaderHighlight)
    local plugin = rawget(ReaderHighlight, "_zen_ui_highlight_names_plugin")
    local lookup = plugin and plugin.config and plugin.config.highlight_lookup
    return type(lookup) == "table" and lookup or {}
end

local function configured_name(ReaderHighlight, color_name)
    local names = lookup_of(ReaderHighlight).color_names
    local name = type(names) == "table" and names[color_name]
    if type(name) == "string" and name:match("%S") then return name end
end

local function configured_color(ReaderHighlight, color_name)
    local colors = lookup_of(ReaderHighlight).color_codes
    local color = type(colors) == "table" and colors[color_name]
    if type(color) == "string" and color:match("^#%x%x%x%x%x%x$") then return color end
end

local function invert_color(color)
    local r, g, b = color:match("^#(%x%x)(%x%x)(%x%x)$")
    return string.format("#%02x%02x%02x",
        255 - tonumber(r, 16), 255 - tonumber(g, 16), 255 - tonumber(b, 16))
end

local function is_night_mode()
    local Device = require("device")
    return Device.screen and Device.screen.night_mode == true
end

---@param plugin ZenPlugin
local function apply(plugin)
    local ReaderHighlight = require("apps/reader/modules/readerhighlight")
    ReaderHighlight._zen_ui_highlight_names_plugin = plugin
    require("modules/reader/highlights/names/color_grid").apply(plugin)

    local original_names = rawget(ReaderHighlight, "_zen_ui_highlight_original_names")
    if type(original_names) ~= "table" then
        original_names = {}
        ReaderHighlight._zen_ui_highlight_original_names = original_names
    end

    local Blitbuffer = require("ffi/blitbuffer")
    local original_colors = rawget(ReaderHighlight, "_zen_ui_highlight_original_colors")
    if type(original_colors) ~= "table" then
        original_colors = {}
        ReaderHighlight._zen_ui_highlight_original_colors = original_colors
    end

    -- Stock palette, captured before the first rebuild.
    local stock = rawget(ReaderHighlight, "_zen_ui_highlight_stock_colors")
    if type(stock) ~= "table" then
        stock = {}
        for _i, color in ipairs(ReaderHighlight.highlight_colors or {}) do
            stock[#stock + 1] = { color[1], color[2] }
        end
        ReaderHighlight._zen_ui_highlight_stock_colors = stock
    end

    local settings = lookup_of(ReaderHighlight)
    local stock_keys = {}
    for _i, color in ipairs(stock) do
        local color_name = color[2]
        stock_keys[#stock_keys + 1] = color_name
        if original_names[color_name] == nil then original_names[color_name] = color[1] end
        if original_colors[color_name] == nil then
            original_colors[color_name] = Blitbuffer.HIGHLIGHT_COLORS[color_name] or false
        end
        Blitbuffer.HIGHLIGHT_COLORS[color_name] = configured_color(ReaderHighlight, color_name)
            or original_colors[color_name] or nil
    end

    -- Custom keys (even hidden ones) must resolve through the legacy color-name path.
    local custom_bb = rawget(ReaderHighlight, "_zen_ui_highlight_custom_bb") or {}
    ReaderHighlight._zen_ui_highlight_custom_bb = custom_bb
    for key in pairs(custom_bb) do
        if not configured_color(ReaderHighlight, key) then
            Blitbuffer.HIGHLIGHT_COLORS[key] = nil
            custom_bb[key] = nil
        end
    end
    for key in pairs(type(settings.color_codes) == "table" and settings.color_codes or {}) do
        local color = Colors.customNumber(key) and configured_color(ReaderHighlight, key)
        if color then
            Blitbuffer.HIGHLIGHT_COLORS[key] = color
            custom_bb[key] = true
        end
    end

    -- Rebuild in place so references to the list stay valid.
    local list = ReaderHighlight.highlight_colors
    if type(list) == "table" then
        for i = #list, 1, -1 do list[i] = nil end
        for _i, key in ipairs(Colors.keys(settings, stock_keys)) do
            list[#list + 1] = {
                configured_name(ReaderHighlight, key) or original_names[key] or Colors.defaultName(key),
                key,
            }
        end
    end

    if ReaderHighlight._zen_ui_highlight_names_patched then return end
    ReaderHighlight._zen_ui_highlight_names_patched = true

    local orig_get_string = ReaderHighlight.getHighlightColorString
    if type(orig_get_string) == "function" then
        ReaderHighlight.getHighlightColorString = function(self, color_name, force_orig, ...)
            if force_orig and original_names[color_name] then
                return original_names[color_name]
            end
            if not force_orig then
                local name = configured_name(ReaderHighlight, color_name)
                if name then return name end
                if Colors.customNumber(color_name) then return Colors.defaultName(color_name) end
            end
            return orig_get_string(self, color_name, force_orig, ...)
        end
    end

    local orig_get_list = ReaderHighlight.getHighlightColorList
    local orig_get_code = ReaderHighlight.getHighlightColorCode
    if type(orig_get_code) == "function" then
        ReaderHighlight.getHighlightColorCode = function(self, color_name, force_orig, honor_night_mode, ...)
            local color = not force_orig and configured_color(ReaderHighlight, color_name)
            if color then
                return honor_night_mode and is_night_mode() and invert_color(color) or color
            end
            return orig_get_code(self, color_name, force_orig, honor_night_mode, ...)
        end
    end

    local orig_get_color = ReaderHighlight.getHighlightColor
    if type(orig_get_color) == "function" then
        ReaderHighlight.getHighlightColor = function(self, color_name, force_orig, honor_night_mode, ...)
            local color = not force_orig and configured_color(ReaderHighlight, color_name)
            if color then
                if is_night_mode() and (honor_night_mode or not orig_get_code) then
                    color = invert_color(color)
                end
                return Blitbuffer.colorFromString(color)
            end
            return orig_get_color(self, color_name, force_orig, honor_night_mode, ...)
        end
    end

    if type(orig_get_list) == "function" then
        ReaderHighlight.getHighlightColorList = function(self, ...)
            local colors = orig_get_list(self, ...)
            for _i, color in ipairs(colors or {}) do
                if type(color) == "table" then
                    color[1] = configured_name(ReaderHighlight, color[2]) or color[1]
                    if configured_color(ReaderHighlight, color[2])
                        and type(self.getHighlightColor) == "function" then
                        color[3] = self:getHighlightColor(color[2], false, true)
                    end
                end
            end
            return colors
        end
    end
end

return { apply = apply }
