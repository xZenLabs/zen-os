-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Reader controls part: measuring, building and laying out the setting and slider rows.
return function(ctx)
    local Settings = require("common/reader/config_options")
    local _ = require("gettext")
    local Device = require("device")
    local Screen = Device.screen
    local UIManager = require("ui/uimanager")
    local Font = require("ui/font")
    local FrameContainer = require("ui/widget/container/framecontainer")
    local LeftContainer = require("ui/widget/container/leftcontainer")
    local util = require("util")
    local HorizontalGroup = require("ui/widget/horizontalgroup")
    local HorizontalSpan = require("ui/widget/horizontalspan")
    local RightContainer = require("ui/widget/container/rightcontainer")
    local VerticalGroup = require("ui/widget/verticalgroup")
    local TextWidget = require("ui/widget/textwidget")
    local TextBoxWidget = require("ui/widget/textboxwidget")
    local Geom = require("ui/geometry")
    local Blitbuffer = require("ffi/blitbuffer")
    local InputContainer = require("ui/widget/container/inputcontainer")
    local ZenSlider = require("common/ui/zen_slider")
    local Accent = require("common/ui/accent")
    local ZenTabBar = require("common/ui/zen_tab_bar")
    local StepButton = require("common/ui/slider_step_button")
    local icon_utils = require("common/ui/icons/icon_utils")
    local plugin, SliderWidget, SliderRow, stock_icons = ctx.plugin, ctx.SliderWidget, ctx.SliderRow, ctx.stock_icons
    local Dots = ctx.Dots

    -- Labels and slider values measured across rows, and the column widths they leave.
    local function measure_rows(p, descriptors)
        local ui, state, embedded, w, pad = p.ui, p.state, p.embedded, p.w, p.pad
        local side, gap = embedded and Screen:scaleBySize(40) or StepButton.width, Screen:scaleBySize(4)
        local more_width, label_width, value_width = 0, 0, 0
        for _i, row in ipairs(descriptors) do
            if row.title or row.slider or row.presets or row.toggle ~= nil or state.section == "profiles" then
                row.label = TextWidget:new{ text = row.title or row.text .. (row.slider and not embedded and ": " or ""),
                    face = Font:getFace("x_smallinfofont") }
                local number_width = 0
                if row.slider then
                    local spec = row.slider
                    local text = Settings.valueText(ui, spec.option, ui.document.configurable[row.name], spec.side)
                    row.number = TextWidget:new{ text = text, face = row.label.face }
                    number_width = row.number:getSize().w
                    local function measure(sample)
                        row.number:setText(sample)
                        number_width = math.max(number_width, row.number:getSize().w)
                    end
                    for _j, index in ipairs({ spec.value_min, spec.value_max, math.max(spec.value_min, spec.value_max - 1) }) do
                        measure(Settings.valueText(ui, spec.option, spec.decode(index), spec.side))
                    end
                    for _j, value in ipairs(spec.option.values or {}) do
                        local position = spec.position(value)
                        if position >= spec.value_min and position <= spec.value_max then
                            measure(Settings.valueText(ui, spec.option, value, spec.side))
                        end
                    end
                    row.number:setText(text)
                    row.number_box = LeftContainer:new{ dimen = Geom:new{ w = number_width,
                        h = math.max(row.label:getSize().h, row.number:getSize().h) },
                        allow_mirroring = false, RightContainer:new{
                            dimen = Geom:new{ w = number_width, h = row.number:getSize().h },
                            allow_mirroring = false, row.number } }
                    value_width = math.max(value_width, number_width)
                end
                label_width = math.max(label_width, row.label:getSize().w + (embedded and 0 or number_width))
                if row.more then more_width = Screen:scaleBySize(40) end
                if not (row.slider or row.presets or row.toggle ~= nil) then
                    row.label:free()
                    row.label = nil
                end
            end
        end
        local value_space = embedded and value_width + gap or 0
        local available = w - pad * 3 - side * 2 - gap * 2 - more_width - value_space
        label_width = math.min(label_width, math.max(0, available - Screen:scaleBySize(90)))
        -- Long (translated) labels wrap instead of squeezing every control in the section.
        if embedded then label_width = math.min(label_width, math.floor((w - pad * 2) / 3)) end
        local slider_width = available - label_width
        local controls_width = slider_width + side * 2 + gap * 2
        p.side, p.gap, p.more_width, p.label_width, p.value_width = side, gap, more_width, label_width, value_width
        p.value_space, p.slider_width, p.controls_width = value_space, slider_width, controls_width
    end

    -- Builders for a labelled setting row and a tab-selection row.
    local function row_builders(p)
        local embedded, w, pad, side, gap, more_width = p.embedded, p.w, p.pad, p.side, p.gap, p.more_width
        local label_width, value_width, value_space = p.label_width, p.value_width, p.value_space
        local controls_width, track, icon_button = p.controls_width, p.track, p.icon_button
        local step_insets = {}
        for i, text in ipairs({ "−", "＋" }) do
            local step = StepButton:new{ text = text, width = side }
            local inset = (step:getSize().w - step.label_widget:getSize().w) / 2
            step_insets[i] = i == 1 and math.floor(inset) or math.ceil(inset)
            step:free()
        end
        local function setting_row(row, controls, layout, fill)
            local label = row.label
            if embedded then
                local line_h = label:getSize().h
                if label:getSize().w > label_width then
                    local text, face = label.text, label.face
                    label:free()
                    label = TextBoxWidget:new{ text = text, face = face, width = label_width }
                    row.label = label
                end
                local row_height = math.max(Screen:scaleBySize(40), controls:getSize().h, label:getSize().h)
                local title = LeftContainer:new{ dimen = Geom:new{ w = label_width, h = row_height }, label }
                local line = HorizontalGroup:new{ align = "center", title,
                    HorizontalSpan:new{ width = pad }, controls }
                -- fill: controls already span the value/more columns.
                if value_space > 0 and not fill then
                    line[#line + 1] = HorizontalSpan:new{ width = gap }
                    if row.number_box then
                        row.number_box.dimen.w = value_width
                        row.number_box[1].dimen.w = value_width
                        line[#line + 1] = row.number_box
                    else
                        line[#line + 1] = HorizontalSpan:new{ width = value_width }
                    end
                end
                if more_width > 0 and (row.more or not fill) then
                    line[#line + 1] = row.more and icon_button("more_vertical", row.more, layout,
                        line_h) or HorizontalSpan:new{ width = more_width }
                    if row.more then layout[#layout]._reader_setting = row.name .. "_more" end
                end
                return FrameContainer:new{ bordersize = 0, padding = 0,
                    padding_left = pad, padding_right = pad, line }, title
            end
            local number_width = row.number_box and row.number_box:getSize().w or 0
            local inline = label:getSize().w + number_width <= label_width
            label:setMaxWidth((inline and label_width or w - pad * 2) - number_width)
            local label_group = row.number_box and HorizontalGroup:new{ label, row.number_box } or label
            local title = RightContainer:new{ dimen = Geom:new{ w = inline and label_width or w - pad * 2,
                h = math.max(label_group:getSize().h, controls:getSize().h) }, label_group }
            local line
            if inline then
                line = HorizontalGroup:new{ align = "center", title, HorizontalSpan:new{ width = pad }, controls }
            else
                line = VerticalGroup:new{ align = "left", title,
                    RightContainer:new{ dimen = Geom:new{ w = w - pad * 2, h = controls:getSize().h }, controls } }
            end
            -- Equal row heights (a text preset row: 32 cells + 2 border + 8 padding) keep every
            -- three-row settings page, and so every tab, the same height.
            local pad_v = inline and math.max(0, Screen:scaleBySize(52) - line:getSize().h) / 2
                or row.slider and 0 or pad
            return FrameContainer:new{ bordersize = 0, padding = 0, padding_left = pad, padding_right = pad,
                padding_top = math.floor(pad_v), padding_bottom = math.ceil(pad_v), line }, title
        end
        local function tab_row(row, items, selected, layout, icons)
            local fill = embedded and value_space + (row.more and 0 or more_width) or 0
            local selection = ZenTabBar:new{ items = items, selected = selected,
                width = controls_width - step_insets[1] - step_insets[2] + fill,
                icon_size = Screen:scaleBySize(32), font_size = 16, padding_h = Screen:scaleBySize(4),
                cell_height = Screen:scaleBySize(embedded and 36 or (icons and 44 or 32)), focusable = true }
            for i, cell in ipairs(selection.cells) do
                cell._reader_setting = (row.name or row.text) .. "_" .. i
                track(cell, cell.callback, row.hold, layout)
            end
            local controls = HorizontalGroup:new{ HorizontalSpan:new{ width = step_insets[1] }, selection,
                HorizontalSpan:new{ width = step_insets[2] } }
            if row.more and not embedded then
                controls[#controls + 1] = icon_button("more_vertical", row.more, layout, row.label:getSize().h)
                layout[#layout]._reader_setting = row.name .. "_more"
            elseif more_width > 0 and not embedded then
                controls[#controls + 1] = HorizontalSpan:new{ width = more_width }
            end
            return setting_row(row, controls, layout, embedded)
        end
        p.setting_row, p.tab_row = setting_row, tab_row
    end

    -- Slider row with step buttons; previews while dragging, applies on release.
    local function slider_row(p, row, layout)
        local tm, ui, embedded, refs, side, gap = p.tm, p.ui, p.embedded, p.refs, p.side, p.gap
        local more_width, slider_width, track, icon_button = p.more_width, p.slider_width, p.track, p.icon_button
        local setting_row = p.setting_row
        local widget
        local spec = row.slider
        local label = row.label
        local slider = ZenSlider:new{ width = slider_width, value = spec.value,
            value_min = spec.value_min, value_max = spec.value_max, default_value = spec.default_value,
            fractional_value = true }
        local last, pending, dragging = slider:getValue(), false, false
        local function commit(preview)
            if slider:getValue() == last then return end
            last = slider:getValue()
            if preview and slider._dragging then
                local value = spec.decode(last)
                Settings.preview(ui, row.name, value)
                row.changed(row.name, value)
            else
                row.apply(row.name, spec.decode(last), preview)
            end
        end
        local function preview()
            pending = false
            commit(true)
        end
        local function cancel()
            UIManager:unschedule(preview)
            pending = false
        end
        local function advance_step(delta)
            local current = ui.document.configurable[row.name]
            local value = spec.advance(current, delta)
            if type(value) == "table" and util.tableEquals(value, current) or value == current then return end
            row.apply(row.name, value)
        end
        slider.on_drag_start = function() dragging = true end
        slider.on_change = function(value)
            row.number:setText(Settings.valueText(ui, spec.option, spec.decode(value), spec.side))
            if slider._dragging then
                dragging = true
                slider.hide_knob = false
                if widget and widget.dimen then
                    slider:paintTo(Screen.bb, slider.dimen.x, slider.dimen.y)
                    local cell = row.number_box.dimen
                    Screen.bb:paintRect(cell.x, cell.y, cell.w, cell.h, Blitbuffer.COLOR_WHITE)
                    row.number_box:paintTo(Screen.bb, cell.x, cell.y)
                    if widget._focused then
                        Screen.bb:invertRect(slider.dimen.x, slider.dimen.y, slider.dimen.w, slider.dimen.h)
                        Screen.bb:invertRect(cell.x, cell.y, cell.w, cell.h)
                    end
                    local colored = Accent.isEnabled(plugin.config)
                    ZenSlider.refreshDrag(slider:dirtyDimen():combine(cell), colored)
                end
                if not pending then
                    pending = true
                    -- CRE previews re-layout the book; throttle them harder than paged docs.
                    UIManager:scheduleIn(ui.rolling and 0.5 or 0.15, preview)
                end
            else
                UIManager:setDirty(tm, "ui", widget and widget.dimen or slider.dimen)
                commit(dragging)
            end
        end
        slider.on_drag_end = function()
            cancel()
            commit(true)
            dragging = false
            UIManager:nextTick(function() if tm._zen_panel_refs == refs then tm:updateItems(1) end end)
        end
        local track_row = HorizontalGroup:new{}
        for _step, delta in ipairs({ -1, 1 }) do
            local step = StepButton:new{ text = delta < 0 and "−" or "＋", width = side, height = slider:getSize().h,
                padding_v = embedded and 0 or nil,
                show_parent = tm,
                callback = function() advance_step(delta) end }
            step._reader_setting = row.id .. (delta < 0 and "_decrease" or "_increase")
            track(step, step.callback, nil, layout)
            track_row[#track_row + 1] = step
            if delta < 0 then
                track_row[#track_row + 1] = HorizontalSpan:new{ width = gap }
                track_row[#track_row + 1] = SliderWidget:new{ slider = slider }
                track_row[#track_row + 1] = HorizontalSpan:new{ width = gap }
            end
        end
        if row.more and not embedded then
            track_row[#track_row + 1] = icon_button("more_vertical", row.more, layout, label:getSize().h)
            layout[#layout]._reader_setting = row.id .. "_more"
        elseif more_width > 0 and not embedded then
            track_row[#track_row + 1] = HorizontalSpan:new{ width = more_width }
        end
        local wrapper, label_box = setting_row(row, track_row, layout)
        widget = SliderRow:new{ slider = slider, step = advance_step, _reader_setting = row.id,
            label = row.label, label_box = label_box, number = row.number, number_box = row.number_box, wrapper }
        track(widget, nil, row.hold, layout)
        refs.sliders[#refs.sliders + 1] = { slider = slider, cancel = cancel }
        return widget
    end

    -- The widget for one content row.
    local function row_widget(p, row, layout)
        local ui, state, w, pad, refs, label_width = p.ui, p.state, p.w, p.pad, p.refs, p.label_width
        local tab_row, icon_button, button = p.tab_row, p.icon_button, p.button
        local widget
        if row.slider then
            widget = slider_row(p, row, layout)
        elseif row.presets then
            local items, selected = {}, nil
            for i, value in ipairs(row.presets.values) do
                local current = ui.document.configurable[row.name]
                if type(value) == "table" and util.tableEquals(value, current) or value == current then selected = i end
                local icon = row.presets.item_icons and row.presets.item_icons[i]
                items[i] = { text = (row.presets.toggle or row.presets.labels or {})[i]
                        or Settings.valueText(ui, row.presets, value),
                    icon = icon and (icon_utils.resolveIcon(stock_icons, icon) or icon_utils.resolveLocalIcon(stock_icons, icon)),
                    callback = function() row.apply(row.name, value) end }
            end
            widget = tab_row(row, items, row.selected or selected, layout, row.presets.item_icons ~= nil)
        elseif row.toggle ~= nil then
            local items = {}
            for i, text in ipairs({ _("Off"), _("On") }) do
                local on = i == 2
                items[i] = { text = text, callback = function() if on ~= row.toggle then row.callback() end end }
            end
            widget = tab_row(row, items, row.toggle and 2 or 1, layout)
        elseif row.pager then
            local pager = row.pager
            local previous = icon_button("chevron.left", pager.previous, layout)
            local next_button = icon_button("chevron.right", pager.next, layout)
            widget = HorizontalGroup:new{
                previous,
                Dots:new{ dimen = Geom:new{ w = w - previous:getSize().w - next_button:getSize().w,
                    h = Screen:scaleBySize(40) }, page = pager.page, pages = pager.pages },
                next_button,
            }
        elseif row.heading then
            widget = FrameContainer:new{ bordersize = 0, padding = 0, padding_left = pad, padding_right = pad,
                padding_top = pad / 2, padding_bottom = pad / 2,
                TextWidget:new{ text = row.heading, face = Font:getFace("x_smallinfofont"), bold = true } }
            refs.headings[row.heading] = widget
        elseif row.pair then
            widget = HorizontalGroup:new{}
            for _j, item in ipairs(row.pair) do widget[#widget + 1] = button(item, math.floor(w / 2), layout) end
            if row.chooser then
                widget = InputContainer:new{ widget }
                refs.swipe_zones[#refs.swipe_zones + 1] = { widget = widget,
                    move = function(delta)
                        local move = state[row.chooser .. "_move"]
                        if move then move(delta) end
                    end }
            end
        else widget = button(row, state.section == "profiles" and label_width + pad * 2 or w, layout, label_width) end
        return widget
    end

    ctx.measure_rows, ctx.row_builders, ctx.row_widget = measure_rows, row_builders, row_widget
end
