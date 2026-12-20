-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Reader controls part: tap targets, page dots and slider rows.
return function(ctx)
    local UIManager = require("ui/uimanager")
    local Widget = require("ui/widget/widget")
    local Pager = require("common/ui/zen_pager")
    local InputContainer = require("ui/widget/container/inputcontainer")

    local GestureRange = require("ui/gesturerange")
    -- Tap handling for passive widgets (theme swatches) that sit beside their control.
    -- Named event: a plain "Tap" would also answer parents' propagated Tap events anywhere on screen.
    local TapTarget = InputContainer:extend{}
    function TapTarget:init()
        self.dimen = self[1]:getSize()
        self.ges_events.TapSwatch = { GestureRange:new{ ges = "tap", range = self.dimen } }
    end
    function TapTarget:onTapSwatch() self.callback(); return true end

    local Dots = Widget:extend{}
    function Dots:paintTo(bb, x, y)
        Pager.paint(bb, x, y, self.dimen.w, self.dimen.h, self.page, self.pages, "dots", nil, self.dot_size)
    end

    local WidgetContainer = require("ui/widget/container/widgetcontainer")
    local SliderWidget = WidgetContainer:extend{}
    function SliderWidget:getSize() return self.slider:getSize() end
    function SliderWidget:paintTo(bb, x, y) self.slider:paintTo(bb, x, y) end
    local SliderRow = InputContainer:extend{}
    function SliderRow:propagateEvent(event)
        if event.handler == "onFocus" or event.handler == "onUnfocus" then return false end
        return InputContainer.propagateEvent(self, event)
    end
    function SliderRow:onFocus() self._focused = true; self[1].invert = true; UIManager:setDirty(nil, "ui", self.dimen); return true end
    function SliderRow:onUnfocus() self._focused = false; self[1].invert = false; UIManager:setDirty(nil, "ui", self.dimen); return true end
    function SliderRow:onKeyPress(key)
        if not self._focused then return false end
        local delta = key:match({ "Left" }) and -1 or key:match({ "Right" }) and 1
        if delta then
            self.step(delta)
            return true
        end
        return false
    end

    ctx.TapTarget, ctx.Dots, ctx.SliderWidget, ctx.SliderRow = TapTarget, Dots, SliderWidget, SliderRow
end
