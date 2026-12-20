-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- ZenLabs credit and donation links; show() is the shared scannable QR card.
local Blitbuffer = require("ffi/blitbuffer")
local CenterContainer = require("ui/widget/container/centercontainer")
local Device = require("device")
local Font = require("ui/font")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local InputContainer = require("ui/widget/container/inputcontainer")
local QRWidget = require("ui/widget/qrwidget")
local Size = require("ui/size")
local TextBoxWidget = require("ui/widget/textboxwidget")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")

local Screen = Device.screen

local M = {
    ZENLABS_URL = "https://zen-labs.org",
    DONATE_URL = "https://ko-fi.com/xzenlabs",
}

-- Stable KOReader's QRMessage has no caption, so the address and note are drawn here.
local QRCard = InputContainer:extend{
    url = nil,
    note = nil,
}

function QRCard:init()
    local screen_w, screen_h = Screen:getWidth(), Screen:getHeight()
    if Device:hasKeys() then
        self.key_events.AnyKeyPressed = { { Device.input.group.Any } }
    end
    if Device:isTouchDevice() then
        self.ges_events.TapClose = {
            GestureRange:new{ ges = "tap", range = Geom:new{ x = 0, y = 0, w = screen_w, h = screen_h } },
        }
    end
    local size = math.floor(math.min(screen_w, screen_h) * 0.6)
    local group = VerticalGroup:new{
        align = "center",
        QRWidget:new{ text = self.url, width = size, height = size },
        VerticalSpan:new{ width = Size.span.vertical_large * 2 },
        TextBoxWidget:new{
            text = self.url,
            face = Font:getFace("infofont"),
            width = size,
            alignment = "center",
        },
    }
    if self.note then
        group[#group + 1] = VerticalSpan:new{ width = Size.span.vertical_large }
        group[#group + 1] = TextBoxWidget:new{
            text = self.note,
            face = Font:getFace("x_smallinfofont"),
            width = size,
            alignment = "center",
        }
    end
    self[1] = CenterContainer:new{
        dimen = Screen:getSize(),
        FrameContainer:new{
            background = Blitbuffer.COLOR_WHITE,
            radius = Size.radius.window,
            bordersize = Size.border.window,
            padding = Size.padding.fullscreen * 3, -- quiet zone for phone scanners
            group,
        },
    }
end

function QRCard:onShow()
    UIManager:setDirty(self, function() return "ui", self[1][1].dimen end)
    return true
end

function QRCard:onCloseWidget()
    UIManager:setDirty(nil, function() return "ui", self[1][1].dimen end)
end

function QRCard:onTapClose()
    UIManager:close(self)
    return true
end
QRCard.onAnyKeyPressed = QRCard.onTapClose

function M.show(url, note)
    local card = QRCard:new{ url = url, note = note }
    UIManager:show(card)
    return card
end

return M
