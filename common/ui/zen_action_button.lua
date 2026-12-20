-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local InputContainer = require("ui/widget/container/inputcontainer")
local UIManager = require("ui/uimanager")
local ZenButton = require("common/ui/zen_button")

-- A filled (or `outlined`) button; `icon` sits larger left of `text`, `enabled = false` grays it out.
---@class ZenActionButton: ZenWidget
local ZenActionButton = InputContainer:extend{}

function ZenActionButton:init()
    self.dimen = Geom:new{ w = self.width, h = self.height }
    self.ges_events = { TapSelect = { GestureRange:new{ ges = "tap", range = self.dimen } } }
end

---@param bb ZenBlitbuffer
---@param x number
---@param y number
function ZenActionButton:paintTo(bb, x, y)
    self.dimen.x, self.dimen.y = x, y
    if self.outlined then
        ZenButton.paintOutlined(bb, x, y, self.width, self.height, self.text, self.font_size, self.radius, nil, self.width)
    else
        ZenButton.paintFilled(bb, x, y, self.width, self.height, self.text, self.font_size, self.radius, self.width,
            self.corner_bg, { icon = self.icon, dimmed = self.enabled == false })
    end
    if self.invert then bb:invertRect(x, y, self.width, self.height) end
end

---@return boolean
function ZenActionButton:onTapSelect()
    if self.callback and self.enabled ~= false then self.callback() end
    return true
end

---@return boolean
function ZenActionButton:onFocus()
    self.invert = true
    UIManager:setDirty(nil, "fast", self.dimen)
    return true
end

---@return boolean
function ZenActionButton:onUnfocus()
    self.invert = false
    UIManager:setDirty(nil, "fast", self.dimen)
    return true
end

return ZenActionButton
