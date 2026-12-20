-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

local _ = require("gettext")
local M = {}
local active

local MIN_DIGITS, MAX_DIGITS = 4, 6
local DONE = 13 -- slot of the button below the keys
local KEYS = { "1", "2", "3", "4", "5", "6", "7", "8", "9", "cancel", "0", "erase", [DONE + 1] = "done" }
local MOVES = { Up = { 0, -1 }, Down = { 0, 1 }, Left = { -1, 0 }, Right = { 1, 0 } }
local KEY_ACTIONS = { Back = "cancel", Backspace = "erase", Del = "erase" }

function M.supported()
    local Device = require("device")
    return Device:isTouchDevice() or Device:hasDPad()
end

function M.configured(cfg)
    return type(cfg) == "table" and type(cfg.salt) == "string" and #cfg.salt == 32
        and type(cfg.digest) == "string" and #cfg.digest == 64 and cfg.digest:match("^%x+$") ~= nil
end

local function digest(salt, digits)
    return require("ffi/sha2").sha256(salt .. digits)
end

-- The same modal handles enrollment, verification and wake/startup. Only wake has no cancel.
local function prompt(cfg, setup, wake, done, image)
    if not M.supported() then return end
    local Device = require("device")
    if active then
        if not wake or active.wake then return end
        active:cancel()
    end
    local UIManager = require("ui/uimanager")
    local Container = require("ui/widget/container/widgetcontainer")
    local Button = require("ui/widget/button")
    local TextWidget = require("ui/widget/textwidget")
    local Font = require("ui/font")
    local Geom = require("ui/geometry")
    local Blitbuffer = require("ffi/blitbuffer")
    local Backdrop = require("modules/system/lockdown_mode/pin_backdrop")
    local Throttle = require("modules/system/lockdown_mode/pin_throttle")
    local screen = Device.screen
    local picture = wake and Backdrop.customImage(cfg) or nil
    local covers = picture ~= nil or not image -- else the sleep screen still shows around the keypad
    local backdrop -- rendered on first paint and kept for later repaints
    local pad = Container:new{ modal = true, covers_fullscreen = covers, wake = wake, dithered = wake,
        allow_concurrent_taps = true, zen_id = "pin_pad" }
    local digits, first = "", nil
    local saved_length = math.max(MIN_DIGITS, math.min(MAX_DIGITS, tonumber(cfg.length) or MIN_DIGITS))
    local initial_title = setup and _("Set a 4-6 digit PIN") or _("Enter PIN")
    local title = initial_title
    local labels, buttons, releases = {}, {}, {} -- labels: title, dots; the others by slot
    local step, left, top, painted
    local rows = setup and 5.75 or 5 -- two label rows of half a step, the keys, Done
    local focus = not Device:isTouchDevice() and 4 or nil -- slot; touch screens show it on the first arrow key

    local function cell(slot)
        if slot == DONE then
            return Geom:new{ x = left, y = top + 5 * step, w = 3 * step, h = math.floor(0.75 * step) }
        end
        return Geom:new{ x = left + slot % 3 * step, y = top + (math.floor(slot / 3) + 1) * step, w = step, h = step }
    end
    local function label_row(i)
        return Geom:new{ x = wake and left or 0, y = top + math.floor((i - 1) * step / 2),
            w = wake and 3 * step or pad.dimen.w, h = math.floor(step / 2) }
    end
    -- White first: the keypad is always on white, and labels change width.
    local function paint_in(bb, x, y, widget, box)
        local size = widget:getSize()
        bb:paintRect(x + box.x, y + box.y, box.w, box.h, Blitbuffer.COLOR_WHITE)
        local center = left + step * 1.5
        local cx = widget.slot and box.x + box.w / 2
            or math.max(size.w / 2, math.min(pad.dimen.w - size.w / 2, center))
        widget:paintTo(bb, x + math.floor(cx - size.w / 2), y + math.floor(box.y + (box.h - size.h) / 2))
    end
    -- Repaints one part alone, without waiting for the screen, so fast typing is not held up.
    local function refresh(widget, box, mode)
        if not painted then return end
        if UIManager:getTopmostVisibleWidget() == pad then
            paint_in(screen.bb, 0, 0, widget, box)
            UIManager:setDirty(nil, mode, box)
        else
            UIManager:setDirty(pad, mode, box)
        end
    end
    local function highlight(slot, on)
        local button = buttons[slot]
        if slot == DONE then
            button.outlined = on -- black already
        else -- not frame.invert, which fills the rounded corners
            button.frame.background = on and Blitbuffer.COLOR_BLACK or Blitbuffer.COLOR_WHITE
            button.label_widget.fgcolor = on and Blitbuffer.COLOR_WHITE or Blitbuffer.COLOR_BLACK
        end
        refresh(button, cell(slot), "fast")
    end

    local function update(message)
        local filled = setup and (first and #first or MAX_DIGITS) or saved_length
        for i, text in ipairs({ message or title, ("● "):rep(#digits) .. ("○ "):rep(filled - #digits) }) do
            if labels[i].text ~= text then
                labels[i]:setText(text)
                refresh(labels[i], label_row(i), i == 1 and "ui" or "fast")
            end
        end
        local button = buttons[DONE]
        local ready = #digits >= MIN_DIGITS
        if button and button.enabled ~= ready then
            button.enabled = ready
            refresh(button, cell(DONE), "ui")
        end
    end
    local function countdown()
        local seconds = Throttle.left()
        if seconds == 0 then return update() end
        update(require("ffi/util").template(_("Try again in %1 s"), seconds))
        UIManager:scheduleIn(1, countdown)
    end

    local function layout()
        pad:clear()
        buttons, painted = {}, false
        if backdrop then backdrop:free() end
        backdrop = nil
        local w, h = screen:getWidth(), screen:getHeight()
        pad.dimen = Geom:new{ x = 0, y = 0, w = w, h = h }
        local scale = math.max(50, math.min(150, tonumber(cfg.scale) or 100))
        step = math.floor(math.min(w / 3.4, h / (rows + 0.6)) * scale / 150)
        local pos = math.floor(tonumber(cfg.position) or 5)
        if pos < 1 or pos > 9 then pos = 5 end
        local margin = math.floor(step / 6)
        left = margin + math.floor((w - 3 * step - 2 * margin) * ((pos - 1) % 3) / 2)
        top = margin + math.floor((h - rows * step - 2 * margin) * math.floor((pos - 1) / 3) / 2)
        local size = math.max(12, math.floor(step * 0.32 / screen:scaleBySize(100) * 100))
        for i, id in ipairs({ "pin_title", "pin_dots" }) do
            labels[i] = TextWidget:new{ zen_id = id, face = Font:getFace("cfont", size), text = "",
                max_width = label_row(i).w - 2 * margin }
            pad[i] = labels[i]
        end
        local gap = math.floor(step / 12)
        for slot = 0, 11 do
            local key = KEYS[slot + 1]
            if key ~= "cancel" or not wake then
                buttons[slot] = Button:new{
                    zen_id = "pin_" .. key, slot = slot, show_parent = pad,
                    text = key == "cancel" and _("Cancel") or key == "erase" and "⌫" or key,
                    text_font_size = key == "cancel" and math.floor(size * 0.62) or size,
                    width = step - gap, height = step - gap - 2, bordersize = 1, radius = gap, padding = 0,
                    callback = function() end, -- the pad takes the taps
                }
                pad[#pad + 1] = buttons[slot]
            end
        end
        if setup and not first then
            buttons[DONE] = require("common/ui/zen_action_button"):new{
                zen_id = "pin_done", slot = DONE, text = _("Done"), enabled = false,
                width = 3 * step - gap, height = math.floor(0.75 * step) - 2 * gap,
                font_size = math.floor(size * 0.8), radius = gap,
            }
            pad[#pad + 1] = buttons[DONE]
        end
        if focus and not buttons[focus] then focus = 4 end
        if focus then highlight(focus, true) end
        update()
    end

    local function close()
        digits, first, active = "", nil, nil
        UIManager:unschedule(countdown)
        if backdrop then backdrop:free() end
        backdrop = nil
        UIManager:close(pad, "full")
    end
    function pad:cancel()
        if not wake then close() end
    end
    -- Between entering the new PIN and confirming it.
    local function stage(new_first, new_title, message)
        first, digits, title = new_first, "", new_title
        layout()
        update(message)
        UIManager:setDirty(pad, "ui")
    end
    local function submit()
        if setup then
            if not first then return stage(digits, _("Confirm PIN")) end
            if first ~= digits then return stage(nil, initial_title, _("PINs differ. Start again.")) end
            local salt = require("random").uuid()
            cfg.salt, cfg.digest, cfg.length = salt, digest(salt, digits), #digits
        elseif digest(cfg.salt, digits) ~= cfg.digest then
            digits = ""
            Throttle.fail()
            if Throttle.left() > 0 then return countdown() end
            return update(_("Incorrect PIN"))
        else
            Throttle.reset()
        end
        close()
        if done then done() end
    end
    local function enter(key)
        if key == "cancel" then return pad:cancel() end
        if not setup and Throttle.left() > 0 then return end
        if key == "done" then
            if buttons[DONE].enabled then submit() end
            return
        end
        if key == "erase" then digits = digits:sub(1, -2) else digits = digits .. key end
        update()
        if #digits == (setup and (first and #first or MAX_DIGITS) or saved_length) then submit() end
    end

    local function usable(slot)
        return buttons[slot] and buttons[slot].enabled ~= false
    end
    local function move(dx, dy)
        local slot, key_rows = focus or 4, usable(DONE) and 5 or 4
        if focus then
            repeat
                slot = (math.floor(slot / 3) + dy) % key_rows * 3 + (slot % 3 + dx) % 3
                if slot > 11 then slot = DONE end
            until usable(slot)
            highlight(focus, false)
        end
        focus = slot
        highlight(slot, true)
    end
    local function press(key)
        if MOVES[key] then move(unpack(MOVES[key]))
        elseif key == "Press" then if focus then enter(KEYS[focus + 1]) end
        elseif KEY_ACTIONS[key] then enter(KEY_ACTIONS[key])
        elseif key:match("^%d$") then enter(key) end
    end
    local function slot_at(pos)
        for slot in pairs(buttons) do
            if pos and usable(slot) and pos:intersectWith(cell(slot)) then return slot end
        end
    end
    local function tap(slot)
        if not slot then return end
        Device:performHapticFeedback("KEYBOARD_TAP")
        if not G_reader_settings:isFalse("flash_ui") then
            local button = buttons[slot]
            if releases[slot] then UIManager:unschedule(releases[slot]) end
            releases[slot] = function()
                if active == pad and buttons[slot] == button then highlight(slot, focus == slot) end
            end
            highlight(slot, true)
            UIManager:scheduleIn(0.15, releases[slot])
        end
        enter(KEYS[slot + 1])
    end
    -- Quick typing also arrives as holds, and as swipes from one key to the next.
    local function gesture(ges)
        if ges.ges ~= "tap" and ges.ges ~= "hold" and ges.ges ~= "swipe" then return end
        local from, to = slot_at(ges.pos), ges.ges == "swipe" and slot_at(ges.end_pos)
        tap(from)
        if to and to ~= from and active == pad then tap(to) end
    end

    function pad:paintTo(bb, x, y)
        if wake and covers then
            local w, h = self.dimen.w, self.dimen.h
            if backdrop == nil then backdrop = Backdrop.render(picture, w, h, bb:getType()) end
            if backdrop then bb:blitFrom(backdrop, x, y, 0, 0, w, h) end
        end
        if backdrop or image and UIManager:isWidgetShown(image) then
            local inset = math.floor(step / 10)
            local px, py = x + left - inset, y + top - inset
            local w, h = step * 3 + inset * 2, step * 5 + inset * 2
            bb:paintRoundedRect(px, py, w, h, Blitbuffer.COLOR_WHITE, inset)
            bb:paintBorder(px, py, w, h, screen:scaleBySize(2), Blitbuffer.COLOR_BLACK, inset)
        else
            bb:paintRect(x, y, self.dimen.w, self.dimen.h, Blitbuffer.COLOR_WHITE)
        end
        for i, label in ipairs(labels) do paint_in(bb, x, y, label, label_row(i)) end
        for slot, button in pairs(buttons) do paint_in(bb, x, y, button, cell(slot)) end
        painted = true
    end
    function pad:handleEvent(event)
        local name = event.handler
        if name == "onGesture" then
            gesture(event.args[1])
            return true
        elseif name == "onKeyPress" then
            press(event.args[1].key)
            return true
        elseif name == "onKeyRepeat" or name == "onKeyRelease" or name == "onTextInput" or name == "onBack" then
            return true
        elseif name == "onSetDimensions" then
            layout()
            UIManager:setDirty(self, "full")
        elseif name == "onSuspend" then
            -- Make way for the sleep screen; resume asks again.
            local saver = package.loaded["ui/screensaver"]
            if wake and not (saver and saver.screensaver_widget) then digits = "" update() else close() end
        else
            return Container.handleEvent(self, event)
        end
    end
    layout()
    active = pad
    UIManager:show(pad, "full")
    if not setup and Throttle.left() > 0 then countdown() end
end

function M.verify(cfg, done)
    if M.configured(cfg) then prompt(cfg, false, false, done) else done() end
end

function M.setup(cfg, done)
    prompt(cfg, true, false, done)
end

local function sleep_image()
    local saver = package.loaded["ui/screensaver"]
    local shown = saver and (saver.screensaver_type == "cover" or saver.screensaver_type == "random_image")
    return shown and saver.screensaver_widget or nil, saver
end

-- KOReader calls Screensaver:close() before Resume. Defer just this image's dismissal.
local deferred_close
function M.suspend(cfg)
    if deferred_close or not M.configured(cfg) or not M.supported() then return end
    local image, saver = sleep_image()
    if not image then return end
    deferred_close = saver.close
    function saver:close(...)
        self.close, deferred_close = deferred_close, nil
        if self.screensaver_widget ~= image then return self:close(...) end
    end
end

-- Also the prompt at KOReader startup, where there is no sleep image.
function M.resume(cfg)
    if not M.configured(cfg) then return end
    local UIManager = require("ui/uimanager")
    local image, saver = sleep_image()
    -- KOReader paints its gesture hint straight onto the screen: clear it now, repeat it after the PIN.
    if image and saver.screensaver_lock_widget then UIManager:setDirty(image) end
    prompt(cfg, false, true, function()
        local lock = saver and saver.screensaver_lock_widget
        if lock then
            UIManager:forceRePaint()
            lock:showWaitForGestureMessage()
        elseif image and saver.screensaver_widget == image then
            image:onClose()
        end
    end, image)
end

return M
