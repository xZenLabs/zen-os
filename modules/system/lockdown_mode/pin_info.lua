-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- What the lock screen shows besides the keypad: light, battery and time, and the owner's message.
local M = {}
local NOTE_LINES = 5

local function filled(text)
    return type(text) == "string" and text:match("%S") and text or nil
end

-- Light, battery and time as the status bars show them, KOReader's 12-hour setting included.
-- key changes exactly when the drawn row does.
---@return string key
---@return string? light
---@return string? battery
---@return string time
local function status_parts()
    local _ = require("gettext")
    local Device = require("device")
    local powerd = Device:getPowerDevice()
    local light, battery
    if Device:hasFrontlight() then
        light = "☼ " .. (powerd:isFrontlightOn() and powerd:frontlightIntensity() or _("Off"))
    end
    local battery_key = require("common/ui/battery_icon").stateKey()
    if battery_key then battery = powerd:getCapacity() .. "%" end
    local clock = require("datetime").secondsToHour(os.time(), G_reader_settings:isTrue("twelve_hour_clock"))
    return table.concat({ light or "", battery_key or "", battery or "", clock }, "|"), light, battery, clock
end

---@return string
function M.statusKey()
    return (status_parts())
end

---@param face? table
---@return table
function M.status(face)
    local TextWidget = require("ui/widget/textwidget")
    local key, light, battery, clock = status_parts()
    local row = require("ui/widget/horizontalgroup"):new{ zen_id = "pin_status", text = key }
    local gap = require("ui/widget/horizontalspan"):new{ width = face and face.size or 16 }
    if light then
        row[#row + 1] = TextWidget:new{ text = light, face = face }
        row[#row + 1] = gap
    end
    if battery then
        row[#row + 1] = require("common/ui/battery_icon"):new{ face = face, label_after = true }
        row[#row + 1] = TextWidget:new{ text = battery, face = face }
        row[#row + 1] = gap
    end
    row[#row + 1] = TextWidget:new{ text = clock, face = face }
    function row:paintTo(bb, x, y)
        local area = self:getSize()
        self.dimen = require("ui/geometry"):new{ x = x, y = y, w = area.w, h = area.h }
        require("ui/widget/horizontalgroup").paintTo(self, bb, x, y)
    end
    return row
end

-- Where the message shows: "below", "above" or "button"; nil when off or empty.
---@param cfg ZenConfig.Pin
---@return string?
function M.placement(cfg)
    return cfg.message == true and filled(cfg.message_text) and cfg.message_mode or nil
end

-- The message next to the keypad, at most five lines; nil when there is none to show there.
---@param cfg ZenConfig.Pin
---@param width number
---@param face? table
---@return table?
function M.preview(cfg, width, face)
    local place = M.placement(cfg)
    if place ~= "below" and place ~= "above" then return end
    local text = filled(cfg.message_preview) or filled(cfg.message_text)
    if not text then return end
    local TextBox = require("ui/widget/textboxwidget")
    local function box(height)
        return TextBox:new{ text = text, face = face, width = width, alignment = cfg.message_align,
            height = height, height_overflow_show_ellipsis = true, zen_id = "pin_note" }
    end
    local note = box()
    if note:getAllLineCount() <= NOTE_LINES then return note end
    local height = NOTE_LINES * note:getLineHeight()
    note:free()
    return box(height)
end

-- The full message over the keypad; any key or a tap closes it, swipes scroll.
---@param cfg ZenConfig.Pin
---@param box table
---@param face? table
---@return table
function M.show(cfg, box, face)
    local UIManager = require("ui/uimanager")
    local Frame = require("ui/widget/container/framecontainer")
    local ScrollText = require("ui/widget/scrolltextwidget")
    local padding = math.floor(box.w / 20)
    local border = require("device").screen:scaleBySize(2)
    local inner = 2 * (padding + border)
    local view = require("ui/widget/container/widgetcontainer"):new{ modal = true, zen_id = "pin_note_view", dimen = box:copy() }
    local scroll = ScrollText:new{ dialog = view, text = cfg.message_text, face = face,
        width = box.w - inner, height = box.h - inner }
    view[1] = Frame:new{ background = require("ffi/blitbuffer").COLOR_WHITE, padding = padding, bordersize = border,
        radius = math.floor(padding / 2), width = box.w, height = box.h, scroll }
    function view:paintTo(bb, x, y)
        self[1]:paintTo(bb, x + box.x, y + box.y)
    end
    function view:close()
        UIManager:close(self, "ui", box)
    end
    -- Takes every gesture and key, so none reaches what is locked.
    function view:handleEvent(event)
        local name = event.handler
        if name == "onGesture" then
            local ges = event.args[1]
            if ges.ges == "swipe" then scroll:onScrollText(nil, ges)
            elseif ges.ges == "tap" then self:close() end
            return true
        elseif name == "onKeyPress" then
            local group = require("device").input.group
            local key = event.args[1]
            if key.key == "Down" or key:match({ group.PgFwd }) then scroll:scrollText(1)
            elseif key.key == "Up" or key:match({ group.PgBack }) then scroll:scrollText(-1)
            else self:close() end
            return true
        elseif name == "onKeyRepeat" or name == "onKeyRelease" or name == "onTextInput" then
            return true
        end
        return require("ui/widget/container/widgetcontainer").handleEvent(self, event)
    end
    UIManager:show(view, "ui", box)
    return view
end

return M
