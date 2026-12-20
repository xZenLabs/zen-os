-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Bar fonts, the item fetchers, and the group that draws an ordered list of items.
return function(ctx)
    local BatteryIcon = require("common/ui/battery_icon")
    local Device = require("device")
    local Font = require("ui/font")
    local HorizontalGroup = require("ui/widget/horizontalgroup")
    local WifiState = require("common/device/wifi_state")
    local TextWidget = require("ui/widget/textwidget")
    local ColorTextWidget = require("common/ui/color_text_widget")
    local Screen = Device.screen
    local Blitbuffer = require("ffi/blitbuffer")
    local DateFormat = require("common/core/date_format")
    local library_font = require("common/ui/fonts/library_font")
    local utils = require("common/core/utils")
    local Bluetooth = require("modules/interface/bluetooth/bluetooth")
    local inline_icons = require("common/ui/icons/inline_icon_map")
    local _ = require("gettext")
    local zen_plugin, config = ctx.plugin, ctx.config
    local SEP_VALUES, getRegistryFetcher = ctx.SEP_VALUES, ctx.getRegistryFetcher

    local function getSeparator()
        if config.separator_key == "custom" then
            return config.custom_separator or "  "
        end
        return SEP_VALUES[config.separator_key] or "  \xC2\xB7  "
    end

    local function isUIMagnified()
        local ft = zen_plugin.config and zen_plugin.config.features
        local lc = zen_plugin.config and zen_plugin.config.lockdown
        return type(ft) == "table" and ft.lockdown_mode == true
            and type(lc) == "table" and lc.magnify_ui == true
    end

    local function getBarFont()
        local base = Font.sizemap and Font.sizemap["xx_smallinfofont"] or 18
        local size = isUIMagnified() and math.floor(base * 1.25 + 0.5) or nil
        if size then
            return library_font.getFace(size)
        end
        return library_font.getFace(base)
    end

    -- Bold TextWidget that shrinks through shrink_steps before truncating. Memoized: the title changes only
    -- with the path, and each probe is a Harfbuzz shape of the full title.
    local _fit_text_key = nil
    local _fit_text_widget = nil
    local function fitTextWidget(text, max_width)
        local base_face = getBarFont()
        local key = text .. "\0" .. max_width .. "\0" .. (base_face.orig_size or base_face.size)
        if _fit_text_key == key and _fit_text_widget then
            return _fit_text_widget
        end
        local base_size = base_face.orig_size or base_face.size or 14
        local min_size  = math.max(10, base_size - 4)
        local size = base_size
        local widget
        while size >= min_size do
            local face  = library_font.getFace(size)
            local probe = TextWidget:new{ text = text, face = face, bold = true }
            local w = probe:getSize().w
            probe:free()
            if w <= max_width then
                widget = TextWidget:new{ text = text, face = face, bold = true }
                break
            end
            size = size - 1
        end
        -- Still too wide at minimum size: truncate.
        if not widget then
            widget = TextWidget:new{
                text = text,
                face = library_font.getFace(min_size),
                bold = true,
                max_width = max_width,
            }
        end
        _fit_text_key = key
        _fit_text_widget = widget
        return widget
    end
    local h_padding = Screen:scaleBySize(10)

    -- RAM usage cache
    local cached_ram_text = nil
    local cached_ram_time = 0

    local colors = {
        wifi_on = Blitbuffer.ColorRGB32(0x33, 0x99, 0xFF, 0xFF),     -- blue
        wifi_searching = Blitbuffer.COLOR_DARK_GRAY,
        wifi_off = Blitbuffer.ColorRGB32(0xDD, 0x33, 0x33, 0xFF),   -- red
        disk = Blitbuffer.ColorRGB32(0x33, 0xAA, 0x55, 0xFF),       -- green
        ram = Blitbuffer.ColorRGB32(0x33, 0xAA, 0x55, 0xFF),        -- green
        frontlight = Blitbuffer.ColorRGB32(0xFF, 0xAA, 0x00, 0xFF), -- amber
        battery_high = Blitbuffer.ColorRGB32(0x33, 0xAA, 0x55, 0xFF),   -- green
        battery_mid = Blitbuffer.ColorRGB32(0xFF, 0xAA, 0x00, 0xFF),    -- yellow/amber
        battery_low = Blitbuffer.ColorRGB32(0xDD, 0x33, 0x33, 0xFF),    -- red
    }

    -- Data fetchers return icon, label, color.

    local function getDeviceName()
        if config.custom_text and config.custom_text ~= "" then
            return config.custom_text
        end
        return Device.model or "KOReader"
    end

    local function getWifiInfo()
        local state = WifiState.get()
        if state == "searching" then
            return inline_icons.wifi_on, nil, colors.wifi_searching, nil, true
        end
        if state == "on" then
            return inline_icons.wifi_on, nil, colors.wifi_on
        elseif not config.wifi_hide_when_off then
            return inline_icons.wifi_off, nil, colors.wifi_off
        end
        return nil
    end

    local function getBluetoothInfo()
        if Bluetooth.isChanging and Bluetooth.isChanging() then
            return inline_icons.bluetooth_on, nil, colors.wifi_searching, nil, true
        end
        local get_state = Bluetooth.getCachedState or Bluetooth.getState
        local enabled = get_state()
        if enabled == nil then return nil end
        if enabled then
            return inline_icons.bluetooth_on, nil, colors.wifi_on
        end
        return nil
    end

    local function getIncognitoInfo()
        local features = zen_plugin.config and zen_plugin.config.features
        if type(features) == "table" and features.incognito_mode == true then
            return inline_icons.incognito
        end
        return nil
    end

    local function getRamInfo()
        local now = os.time()
        if cached_ram_text and (now - cached_ram_time) < 30 then
            return inline_icons.settings_ram, " " .. cached_ram_text, colors.ram
        end
        local statm = io.open("/proc/self/statm", "r")
        if statm then
            local _size, rss = statm:read("*number", "*number")
            statm:close()
            if rss then
                cached_ram_text = string.format("%dM", math.floor(rss / 256))
                cached_ram_time = now
                return inline_icons.settings_ram, " " .. cached_ram_text, colors.ram
            end
        end
        return inline_icons.settings_ram, " ?M", colors.ram
    end

    local function getDiskInfo()
        return inline_icons.settings_storage, " " .. (utils.getDiskFreeText() or "?"), colors.disk
    end

    local function getFrontlightInfo()
        local powerd = Device:getPowerDevice()
        if powerd:isFrontlightOn() then
            return "☼", string.format(" %d", powerd:frontlightIntensity()), colors.frontlight
        else
            return "☼", " " .. _("Off"), colors.frontlight
        end
    end

    -- Icon is BatteryIcon's state key; _buildGroup draws the icon.
    local function getBatteryInfo()
        local key = BatteryIcon.stateKey()
        if key then
            local batt_lvl = Device:getPowerDevice():getCapacity()
            local color
            if batt_lvl >= 50 then
                color = colors.battery_high
            elseif batt_lvl >= 20 then
                color = colors.battery_mid
            else
                color = colors.battery_low
            end
            return key, not config.battery_hide_percent and batt_lvl .. "%" or nil, color
        end
        return nil
    end

    local function getTimeInfo()
        local twelve_hour = G_reader_settings:isTrue("twelve_hour_clock")
        local fmt = twelve_hour and "%I:%M %p" or "%H:%M"
        local time_str = os.date(fmt) --[[@as string]] -- else the checker's guess between os.date's results varies by run
        if twelve_hour then
            time_str = time_str:gsub("^0(%d:)", "%1")
        end
        return time_str, nil, nil
    end

    local function getDateInfo()
        return DateFormat.format(config.date_format), nil, nil
    end

    local function getCustomTextInfo()
        local text = (config.custom_text ~= nil and config.custom_text ~= "")
                     and config.custom_text or getDeviceName()
        return (text ~= "") and text or nil, nil, nil
    end

    local item_fetchers = {
        bluetooth   = getBluetoothInfo,
        incognito   = getIncognitoInfo,
        wifi        = getWifiInfo,
        disk        = getDiskInfo,
        ram         = getRamInfo,
        frontlight  = getFrontlightInfo,
        battery     = getBatteryInfo,
        time        = getTimeInfo,
        date        = getDateInfo,
        custom_text = getCustomTextInfo,
    }

    -- Item keys, in order, as a HorizontalGroup; face defaults to getBarFont().
    local function _buildGroup(order, face, bold_override)
        local group     = HorizontalGroup:new{}
        local item_regions = {}
        local item_values = {}
        local group_width = 0
        local sep       = getSeparator()
        local use_color = config.colored
        local bold      = bold_override ~= nil and bold_override or config.bold_text or false
        local first     = true
        local function append(widget)
            table.insert(group, widget)
            local size = widget and widget.getSize and widget:getSize() or nil
            group_width = group_width + (size and size.w or tonumber(widget and widget.width) or 0)
        end
        local function f() return face or getBarFont() end
        local function iconFace()
            local text_face = f()
            local size = text_face.orig_size or text_face.size or 14
            return Font:getFace("nerdfonts/symbols.ttf", size) or text_face
        end
        for _i, key in ipairs(order) do
            local builtin = item_fetchers[key]
            local fn = builtin or getRegistryFetcher(key)
            if fn then
                local icon, label, color, icon_image, force_color
                if builtin then
                    icon, label, color, icon_image, force_color = fn()
                else
                    -- External fetchers are untrusted; a throw must not break the bar.
                    local ok, a, b, c, d = pcall(fn)
                    if ok then icon, label, color, icon_image = a, b, c, d end
                end
                local effective_color = color and (use_color or force_color) and color or nil
                local has_icon = icon ~= nil and icon ~= ""
                local has_label = label ~= nil and label ~= ""
                if has_icon or has_label then
                    local item_x = group_width
                    if not first and sep ~= "" then
                        append(TextWidget:new{ text = sep, face = f(), bold = bold })
                    end
                    if builtin and key == "battery" then
                        append(BatteryIcon:new{ face = f(), fill_color = effective_color, label_after = has_label })
                        if has_label then
                            append(TextWidget:new{ text = label, face = f(), bold = bold })
                        end
                    elseif not builtin and has_icon then
                        local widget_class = effective_color and ColorTextWidget or TextWidget
                        local icon_opts = {
                            text = icon, face = iconFace(), bold = bold,
                        }
                        if effective_color then icon_opts.fgcolor = effective_color end

                        local ImageWidget = require("ui/widget/imagewidget")
                        append(icon_image and ImageWidget:new {
                            file = icon,
                            width = Screen:scaleBySize(f().size * 1.5),
                            height = Screen:scaleBySize(f().size * 1.5),
                            alpha = true, is_icon = true
                        } or widget_class:new(icon_opts))
                        if has_label then
                            append(TextWidget:new{ text = label, face = f(), bold = bold })
                        end
                    elseif effective_color and has_icon then
                        local ImageWidget = require("ui/widget/imagewidget")
                        append(icon_image and ImageWidget:new {
                            file = icon,
                            width = Screen:scaleBySize(f().size * 1.5),
                            height = Screen:scaleBySize(f().size * 1.5),
                            alpha = true, is_icon = true
                        } or ColorTextWidget:new {
                            text = icon, face = f(), fgcolor = effective_color, bold = bold,
                        })
                        if has_label then
                            append(TextWidget:new{ text = label, face = f(), bold = bold })
                        end
                    elseif has_icon then
                        local text = has_label and (icon .. label) or icon
                        append(TextWidget:new{ text = text, face = f(), bold = bold })
                    else
                        append(TextWidget:new{ text = label, face = f(), bold = bold })
                    end
                    item_regions[key] = { x = item_x, w = group_width - item_x }
                    item_values[key] = table.concat({
                        tostring(icon or ""), tostring(label or ""),
                        tostring(effective_color or ""), icon_image and "1" or "0",
                    }, "\0")
                    first = false
                end
            end
        end
        return #group > 0 and group or nil, item_regions, item_values
    end

    ctx.isUIMagnified, ctx.getBarFont, ctx.fitTextWidget = isUIMagnified, getBarFont, fitTextWidget
    ctx.h_padding, ctx.buildGroup = h_padding, _buildGroup
end
