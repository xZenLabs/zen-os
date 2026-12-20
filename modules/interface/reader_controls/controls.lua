-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Reader controls part: row controls: tracked buttons, icons, icon buttons and setting buttons.
return function(ctx)
    local Device = require("device")
    local Screen = Device.screen
    local Button = require("ui/widget/button")
    local CheckButton = require("ui/widget/checkbutton")
    local Font = require("ui/font")
    local FrameContainer = require("ui/widget/container/framecontainer")
    local LeftContainer = require("ui/widget/container/leftcontainer")
    local HorizontalGroup = require("ui/widget/horizontalgroup")
    local RightContainer = require("ui/widget/container/rightcontainer")
    local TextWidget = require("ui/widget/textwidget")
    local Geom = require("ui/geometry")
    local ZenIconButton = require("common/ui/zen_icon_button")
    local ZenActionButton = require("common/ui/zen_action_button")
    local ThemePreview = require("common/ui/theme_preview")
    local icon_utils = require("common/ui/icons/icon_utils")
    local icons_dir, thin_icons, stock_icons, plugin = ctx.icons_dir, ctx.thin_icons, ctx.stock_icons, ctx.plugin
    local TapTarget = ctx.TapTarget

    -- Row controls: tracked buttons, icons, icon buttons and setting buttons.
    local function panel_controls(p)
        local tm, state, embedded, pad, refs = p.tm, p.state, p.embedded, p.pad, p.refs
        local function track(widget, callback, hold, layout)
            refs.buttons[#refs.buttons + 1] = { widget = widget, callback = callback, hold_callback = hold }
            layout[#layout + 1] = widget
            return widget
        end
        local function control_icon(icon_name)
            local path = icon_utils.resolveIcon(icons_dir, icon_name)
                or icon_utils.resolveLocalIcon(icons_dir, icon_name)
                or icon_utils.resolveLocalIcon(icons_dir, "lightning")
            -- Thin-stroke variant unless an icon pack/custom icon overrides the bundled one.
            if path and path == icon_utils.resolveLocalIcon(icons_dir, icon_name) then
                path = icon_utils.resolveLocalIcon(thin_icons, icon_name) or path
            end
            return path
        end
        local function icon_button(name, callback, layout, icon_size, button_size)
            local down = name == "chevron.down"
            local directory = name == "more_vertical" and icons_dir or stock_icons
            local icon_name = down and "chevron.up" or name
            icon_size = icon_size or Screen:scaleBySize(28)
            local widget
            local activate = function() callback(widget) end
            widget = ZenIconButton:new{
                file = icon_utils.resolveIcon(directory, icon_name) or icon_utils.resolveLocalIcon(directory, icon_name),
                icon_rotation_angle = down and 180 or nil,
                width = icon_size, height = icon_size,
                padding = ((button_size or Screen:scaleBySize(40)) - icon_size) / 2, callback = activate,
            }
            return track(widget, activate, nil, layout)
        end
        local function button(item, width, layout, label_width)
            local widget, button_widget, swatch
            local callback = function() if item.callback then item.callback(tm, button_widget) end end
            local font_pad = pad
            width = width - font_pad * 2
            local setting_title = item.title and TextWidget:new{
                text = item.title, face = Font:getFace("x_smallinfofont") }
            local title_width = setting_title and (label_width or setting_title:getSize().w) or 0
            if setting_title then setting_title:setMaxWidth(title_width) end
            local more = item.more and icon_button("more_vertical", item.more, {},
                setting_title and setting_title:getSize().h)
            if more then
                more._reader_setting = item.name .. "_more"
                width = width - more:getSize().w
            end
            if item.name == "font_face" then
                local label = TextWidget:new{ text = item.text, face = Font:getFace("cfont", 18), bold = true }
                local button_width = math.min(width - (setting_title and title_width + pad or 0),
                    label:getSize().w + pad * 4)
                label:free()
                widget = ZenActionButton:new{ text = item.text, width = button_width, height = Screen:scaleBySize(40),
                    font_size = 18, callback = callback, outlined = true, radius = Screen:scaleBySize(4) }
            elseif item.radio then
                swatch = item.theme_key and ThemePreview.new{ plugin = plugin, key = item.theme_key,
                    width = math.min(Screen:scaleBySize(96), math.floor(width * 0.45)),
                    height = Screen:scaleBySize(30), face = Font:getFace("cfont", 14),
                    radius = Screen:scaleBySize(4) } -- matches ZenTabBar
                if swatch then swatch = TapTarget:new{ swatch, callback = callback } end
                widget = CheckButton:new{ text = item.text, radio = true,
                    width = width - (swatch and swatch:getSize().w + pad or 0),
                    checked = item.checked, face = item.face or Font:getFace("x_smallinfofont"),
                    single_line = item.theme_choice, padding = 0, margin = 0,
                    callback = callback, parent = tm, show_parent = tm }
            else
                widget = Button:new{ text = (item.checked and "✓ " or "") .. item.text,
                    max_width = width - (setting_title and title_width + pad or 0),
                    height = Screen:scaleBySize(40),
                    text_font_face = state.section == "profiles" and "x_smallinfofont" or "cfont",
                    text_font_size = state.section == "profiles" and Font.sizemap.x_smallinfofont or 18,
                    align = "left",
                    text_font_bold = item.checked == true, bordersize = 0, padding = 0,
                    callback = callback, hold_callback = item.hold }
            end
            button_widget = widget
            if item.face and widget.label_widget then
                widget.label_widget:free()
                widget.label_widget.face = item.face
            end
            widget._reader_setting = item.name
            widget._reader_theme_choice = item.theme_choice == true
            track(widget, callback, item.hold, layout)
            if more then layout[#layout + 1] = more end
            if item.theme_choice then
                local swatch_w = swatch and swatch:getSize().w or 0
                widget = HorizontalGroup:new{ align = "center",
                    LeftContainer:new{ dimen = Geom:new{ w = width - swatch_w, h = Screen:scaleBySize(40) }, widget },
                    swatch }
            else
                local title = setting_title and (embedded and LeftContainer or RightContainer):new{
                    dimen = Geom:new{ w = title_width, h = widget:getSize().h }, setting_title }
                local right = RightContainer:new{ dimen = Geom:new{
                    w = width - title_width, h = widget:getSize().h }, widget }
                widget = title and HorizontalGroup:new{ align = "center", title, right } or right
            end
            if more then widget = HorizontalGroup:new{ align = "center", widget, more } end
            local pad_v = item.name == "font_face" and pad / 4 or 0
            return FrameContainer:new{ bordersize = 0, padding = 0, padding_left = pad, padding_right = pad,
                padding_top = pad_v, padding_bottom = pad_v, widget }
        end
        p.track, p.control_icon, p.icon_button, p.button = track, control_icon, icon_button, button
    end

    ctx.panel_controls = panel_controls
end
