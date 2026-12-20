-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Setup guide font page: live preview above reader-controls style size and family rows.
-- Each row's three-dot menu resets it to `default` (Zen's); the size one also sets an exact value.
--   size    = { value, default, min, max, step, limit (largest exact value, default max) }
--   family  = { value, default, choose = function(anchor, value, set) } (optional)
--   preview = function(size, family, width, height) -> widget
--   on_apply(size, family): runs when the page is left with a changed value
local Blitbuffer = require("ffi/blitbuffer")
local Accent = require("common/ui/accent")
local Font = require("ui/font")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local InputContainer = require("ui/widget/container/inputcontainer")
local LeftContainer = require("ui/widget/container/leftcontainer")
local RightContainer = require("ui/widget/container/rightcontainer")
local StepButton = require("common/ui/slider_step_button")
local TextWidget = require("ui/widget/textwidget")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")
local ZenActionButton = require("common/ui/zen_action_button")
local ZenIconButton = require("common/ui/zen_icon_button")
local ZenSlider = require("common/ui/zen_slider")
local icon_utils = require("common/ui/icons/icon_utils")
local Screen = require("device").screen
local _ = require("gettext")

local icons_dir = require("common/ui/icons/icon_utils").pluginDir()

local FontPage = InputContainer:extend{}

-- actions: { text, callback, enabled }
local function show_menu(title, anchor, actions)
    local dialog
    local buttons = {}
    for i, action in ipairs(actions) do
        buttons[i] = {{ text = action[1], enabled = action[3], callback = function()
            UIManager:close(dialog)
            action[2]()
        end }}
    end
    dialog = require("common/ui/zen_anchored_menu").new{
        title = title, buttons = buttons, anchor = anchor, anchor_right = true,
    }
    UIManager:show(dialog)
end

function FontPage:init()
    local size, family, pad = self.size, self.family, self.pad
    size.default = size.default or size.value
    -- Current and default values outside the usual range stay reachable.
    size.min, size.max = math.min(size.min, size.value, size.default), math.max(size.max, size.value, size.default)
    self._initial_size, self._initial_family = size.value, family and family.value
    self._width = self.dimen.w - pad * 2
    self.ges_events = {}
    for name, gesture in pairs({ Tap = "tap", Pan = "pan", PanRelease = "pan_release", Swipe = "swipe" }) do
        self.ges_events[name .. "FontPage"] = { GestureRange:new{ ges = gesture, range = self.dimen } }
    end
    self._preview_tick = function()
        self._pending = false
        self:_showPreview()
    end

    local face = Font:getFace("x_smallinfofont")
    local row_h, gap, side = Screen:scaleBySize(40), Screen:scaleBySize(4), Screen:scaleBySize(40)
    local labels = { TextWidget:new{ text = _("Font size"), face = face } }
    if family then labels[2] = TextWidget:new{ text = _("Font family"), face = face } end
    local label_w = 0
    for _i, label in ipairs(labels) do label_w = math.max(label_w, label:getSize().w) end
    label_w = math.min(label_w, math.floor(self._width / 3))
    self._control_w = self._width - label_w - pad - row_h
    local more_icon = icon_utils.resolveIcon(icons_dir, "more_vertical") or icon_utils.resolveLocalIcon(icons_dir, "more_vertical")
    local icon_size = labels[1]:getSize().h
    local function row(label, controls, actions)
        local title, more = label.text, nil
        label:setMaxWidth(label_w)
        more = ZenIconButton:new{ file = more_icon, width = icon_size, height = icon_size,
            padding = (row_h - icon_size) / 2, show_parent = self.show_parent,
            callback = function() show_menu(title, more.dimen, actions) end }
        return HorizontalGroup:new{ align = "center",
            LeftContainer:new{ dimen = Geom:new{ w = label_w, h = row_h }, label },
            HorizontalSpan:new{ width = pad },
            RightContainer:new{ dimen = Geom:new{ w = self._control_w, h = row_h }, controls },
            more }, more
    end

    self.number = TextWidget:new{ text = tostring(size.max), face = face }
    local number_w, number_h = self.number:getSize().w, self.number:getSize().h
    self.number:setText(tostring(size.max - size.step)) -- widest value when steps are fractional
    number_w = math.max(number_w, self.number:getSize().w)
    self.number:setText(tostring(size.value))
    -- Outer box keeps the cell's own position for drag repaints.
    self.number_box = LeftContainer:new{ dimen = Geom:new{ w = number_w, h = number_h }, allow_mirroring = false,
        RightContainer:new{ dimen = Geom:new{ w = number_w, h = number_h }, allow_mirroring = false,
            self.number } }
    self.slider = ZenSlider:new{
        width = self._control_w - side * 2 - gap * 3 - number_w,
        value = self:_index(size.value), value_min = 0, value_max = self:_index(size.max),
        default_value = self:_index(size.default),
        on_change = function(index) self:_setSize(size.min + index * size.step) end,
        on_drag_end = function()
            UIManager:unschedule(self._preview_tick)
            self._pending = false
            self:_showPreview()
        end,
    }
    local track = HorizontalGroup:new{ align = "center" }
    for _i, delta in ipairs({ -1, 1 }) do
        track[#track + 1] = StepButton:new{ text = delta < 0 and "−" or "＋", width = side,
            height = self.slider:getSize().h, padding_v = 0, show_parent = self.show_parent,
            callback = function() self:step(delta) end }
        if delta < 0 then
            track[#track + 1] = HorizontalSpan:new{ width = gap }
            track[#track + 1] = self.slider
            track[#track + 1] = HorizontalSpan:new{ width = gap }
        end
    end
    track[#track + 1] = HorizontalSpan:new{ width = gap }
    track[#track + 1] = self.number_box

    local controls = VerticalGroup:new{ align = "left" }
    if family then
        family.default = family.default or family.value
        local button
        button = ZenActionButton:new{ text = family.value, width = self:_familyWidth(), height = row_h,
            font_size = 18, outlined = true, radius = Screen:scaleBySize(4),
            callback = function()
                family.choose(button.dimen, family.value, function(value) self:setFamily(value) end)
            end }
        self.family_button = button
        controls[1], self.family_more = row(labels[2], button, {
            { _("Reset"), function() self:setFamily(family.default) end },
        })
    end
    controls[#controls + 1], self.size_more = row(labels[1], track, {
        { _("Set value"), function()
            UIManager:show(require("ui/widget/spinwidget"):new{
                title_text = _("Font size"), value = size.value, default_value = size.default,
                value_min = size.min, value_max = math.max(size.limit or size.max, size.max),
                value_step = size.step, precision = size.step < 1 and "%.1f" or nil,
                callback = function(spin) self:setSize(spin.value) end,
            })
        end },
        { _("Reset"), function() self:setSize(size.default) end },
    })
    self._preview_h = self.dimen.h - controls:getSize().h - pad
    self[1] = VerticalGroup:new{ align = "left",
        self:_previewBox(), VerticalSpan:new{ width = pad },
        FrameContainer:new{ bordersize = 0, padding = 0, padding_left = pad, controls } }
end

function FontPage:_index(value)
    return math.floor((value - self.size.min) / self.size.step + 0.5)
end

function FontPage:_familyWidth()
    local probe = TextWidget:new{ text = self.family.value, face = Font:getFace("cfont", 18), bold = true }
    local width = math.min(self._control_w, probe:getSize().w + self.pad * 4)
    probe:free()
    return width
end

function FontPage:_previewBox()
    local border, pad = Screen:scaleBySize(1), self.pad
    local inner_w, inner_h = self._width - (border + pad) * 2, self._preview_h - (border + pad) * 2
    return FrameContainer:new{ bordersize = 0, padding = 0, padding_left = pad,
        FrameContainer:new{ bordersize = border, color = Blitbuffer.COLOR_GRAY,
            radius = Screen:scaleBySize(4), padding = pad,
            LeftContainer:new{ dimen = Geom:new{ w = inner_w, h = inner_h },
                self.preview(self.size.value, self.family and self.family.value, inner_w, inner_h) } } }
end

function FontPage:_showPreview()
    self[1][1]:free()
    self[1][1] = self:_previewBox()
    UIManager:setDirty(self.show_parent, "ui", self.dimen)
end

function FontPage:_setSize(value)
    self.size.value = value
    self.number:setText(tostring(value))
    local slider = self.slider
    if not slider._dragging then return self:_showPreview() end
    -- Knob and value follow the finger; the preview catches up on a timer.
    local cell = self.number_box.dimen
    slider.hide_knob = false
    slider:paintTo(Screen.bb, slider.dimen.x, slider.dimen.y)
    Screen.bb:paintRect(cell.x, cell.y, cell.w, cell.h, Blitbuffer.COLOR_WHITE)
    self.number_box:paintTo(Screen.bb, cell.x, cell.y)
    ZenSlider.refreshDrag(slider:dirtyDimen():combine(cell), Accent.isEnabled())
    if not self._pending then
        self._pending = true
        UIManager:scheduleIn(0.15, self._preview_tick)
    end
end

function FontPage:setSize(value)
    local size, slider = self.size, self.slider
    if value > size.max then -- exact values may lie past the slider's range
        size.max, slider.value_max = value, self:_index(value)
    end
    slider:setValue(self:_index(value))
    self:_setSize(value)
end

function FontPage:setFamily(value)
    local button = self.family_button
    self.family.value, button.text = value, value
    button.width = self:_familyWidth()
    button.dimen.w = button.width
    self:_showPreview()
end

--- One slider step; also the Left/Right keys of the setup guide.
function FontPage:step(delta)
    local slider = self.slider
    local index = slider:getValue()
    slider:setValue(index + delta)
    if slider:getValue() ~= index then self:_setSize(self.size.min + slider:getValue() * self.size.step) end
end

function FontPage:paintTo(bb, x, y)
    self.dimen.x, self.dimen.y = x, y
    self[1]:paintTo(bb, x, y)
end

function FontPage:onTapFontPage(_arg, ges) return self.slider:handleTap(ges) end
function FontPage:onPanFontPage(_arg, ges) return self.slider:handlePan(ges) end
function FontPage:onPanReleaseFontPage(_arg, ges)
    return self.slider:handlePanRelease(ges, self.show_parent, self.dimen)
end
function FontPage:onSwipeFontPage(_arg, ges)
    return self.slider:handleSwipe(ges, self.show_parent, self.dimen)
end

function FontPage:onApply()
    local size, family = self.size.value, self.family and self.family.value
    if size == self._initial_size and family == self._initial_family then return true end
    self._initial_size, self._initial_family = size, family
    self.on_apply(size, family)
    return true
end

function FontPage:onCloseWidget()
    UIManager:unschedule(self._preview_tick)
end

function FontPage:free()
    self:onCloseWidget()
    InputContainer.free(self)
end

return FontPage
