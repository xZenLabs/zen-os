-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

local _ = require("gettext")
local M = {}
local active

local MIN_DIGITS, MAX_DIGITS = 4, 12
local DONE = 13 -- slot of the button below the keys
local KEYS = { "1", "2", "3", "4", "5", "6", "7", "8", "9", "cancel", "0", "erase", [DONE + 1] = "done" }
local LOCK_KEYS = setmetatable({ [10] = "note" }, { __index = KEYS }) -- the lock screen has no Cancel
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

-- The same modal sets, checks and asks for the PIN. mode: "setup", "verify" or "lock", which has no Cancel.
-- opts: done(), and for "lock" failed(waiting) after each wrong PIN and image, the sleep screen still showing.
local function prompt(cfg, mode, opts)
    if not M.supported() then return end
    local setup, lock, image = mode == "setup", mode == "lock", opts.image
    local Device = require("device")
    if active then
        if not lock or active.lock then return end
        active:cancel()
    end
    local UIManager = require("ui/uimanager")
    local ClockTimer = require("common/core/clock_timer")
    local Container = require("ui/widget/container/widgetcontainer")
    local Button = require("ui/widget/button")
    local TextWidget = require("ui/widget/textwidget")
    local Font = require("ui/font")
    local Geom = require("ui/geometry")
    local Blitbuffer = require("ffi/blitbuffer")
    local Backdrop = require("modules/system/lockdown_mode/pin_backdrop")
    local Info = require("modules/system/lockdown_mode/pin_info")
    local Throttle = require("modules/system/lockdown_mode/pin_throttle")
    local icons = require("common/ui/icons/inline_icon_map")
    local screen = Device.screen
    local picture = lock and Backdrop.customImage(cfg) or nil
    local covers = picture ~= nil or not image -- else the sleep screen still shows around the keypad
    local backdrop -- rendered on first paint and kept for later repaints
    local pad = Container:new{ modal = true, covers_fullscreen = covers, lock = lock, dithered = lock,
        allow_concurrent_taps = true, zen_id = "pin_pad" }
    local digits, first = "", nil
    local saved_length = math.max(MIN_DIGITS, math.min(MAX_DIGITS, tonumber(cfg.length) or MIN_DIGITS))
    local initial_title = setup and _("Set a 4-12 digit PIN") or _("Enter PIN")
    local title = initial_title
    local keys = lock and LOCK_KEYS or KEYS
    local labels, buttons, releases = {}, {}, {} -- labels: title, dots, status; the others by slot
    local step, left, top, size, painted
    local note, note_box, note_view, place -- the message: preview widget, its box, the full view, where it shows
    -- Two label rows of half a step and the keys, then Done or the status.
    local rows = setup and 5.75 or lock and 5.5 or 5
    local focus = not Device:isTouchDevice() and 4 or nil -- slot; touch screens show it on the first arrow key

    local function cell(slot)
        if slot == DONE then
            return Geom:new{ x = left, y = top + 5 * step, w = 3 * step, h = math.floor(0.75 * step) }
        end
        return Geom:new{ x = left + slot % 3 * step, y = top + (math.floor(slot / 3) + 1) * step, w = step, h = step }
    end
    local function label_row(i)
        return Geom:new{ x = lock and left or 0, y = top + (i == 3 and 5 * step or math.floor((i - 1) * step / 2)),
            w = lock and 3 * step or pad.dimen.w, h = math.floor(step / 2) }
    end
    local function panel()
        local inset = math.floor(step / 10)
        return Geom:new{ x = left - inset, y = top - inset, w = step * 3 + inset * 2, h = math.floor(step * rows) + inset * 2 }
    end
    -- White first: the keypad is always on white, and labels change width.
    local function paint_in(bb, x, y, widget, box)
        local area = widget:getSize()
        bb:paintRect(x + box.x, y + box.y, box.w, box.h, Blitbuffer.COLOR_WHITE)
        local center = left + step * 1.5
        local cx = widget.slot and box.x + box.w / 2
            or math.max(area.w / 2, math.min(pad.dimen.w - area.w / 2, center))
        widget:paintTo(bb, x + math.floor(cx - area.w / 2), y + math.floor(box.y + (box.h - area.h) / 2))
    end
    -- Repaints one part alone, without waiting for the screen, so fast typing is not held up.
    local function refresh(widget, box, refresh_mode)
        if not painted then return end
        if UIManager:getTopmostVisibleWidget() == pad then
            paint_in(screen.bb, 0, 0, widget, box)
            UIManager:setDirty(nil, refresh_mode, box)
        else
            UIManager:setDirty(pad, refresh_mode, box)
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

    local function set_label(i, text, refresh_mode)
        if not labels[i] or labels[i].text == text then return end
        labels[i]:setText(text)
        refresh(labels[i], label_row(i), refresh_mode)
    end
    local function status()
        local row = labels[3]
        if not row or row.text == Info.statusKey() then return end
        labels[3] = Info.status(row.face)
        labels[3].face = row.face
        for i, child in ipairs(pad) do if child == row then pad[i] = labels[3] end end
        row:free()
        refresh(labels[3], label_row(3), "ui")
    end
    local function update(message)
        local count = setup and (first and #first or math.max(MIN_DIGITS, #digits)) or saved_length
        local dots_size = math.floor(size * math.min(1, 7 / count)) -- long PINs get smaller dots
        if labels[2].face.orig_size ~= dots_size then
            labels[2]:free()
            labels[2].face = Font:getFace("cfont", dots_size)
        end
        set_label(1, message or title, "ui")
        set_label(2, ("● "):rep(#digits) .. ("○ "):rep(count - #digits), "fast")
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
        local function percent(key, default)
            return math.max(0, math.min(100, tonumber(cfg[key]) or default)) / 100
        end
        place = lock and Info.placement(cfg)
        local space = (place == "below" or place == "above") and 2 or 0
        step = math.floor(math.min(w / 3.4, h / (rows + space + 0.6)) * (0.4 + 0.6 * percent("size", 40)))
        size = math.max(12, math.floor(step * 0.32 / screen:scaleBySize(100) * 100))
        local margin = math.floor(step / 6)
        left, top = margin, margin
        local frame = panel()
        if note then note:free() end
        note = lock and Info.preview(cfg, frame.w - 2 * margin, Font:getFace("cfont", math.max(10, math.floor(size * 0.55))))
        local note_h = note and note:getSize().h + 2 * margin or 0
        local extra = note and note_h + margin or 0
        left = left + math.floor(math.max(0, w - 3 * step - 2 * margin) * percent("pos_x", 50))
        top = top + math.floor(math.max(0, h - rows * step - 2 * margin - extra) * (1 - percent("pos_y", 50)))
        if place == "above" then top = top + extra end
        frame = panel()
        note_box = note and Geom:new{ x = frame.x, w = frame.w, h = note_h,
            y = place == "above" and frame.y - extra or frame.y + frame.h + margin }
        for i, id in ipairs({ "pin_title", "pin_dots" }) do
            labels[i] = TextWidget:new{ zen_id = id, face = Font:getFace("cfont", size), text = "",
                max_width = label_row(i).w - 2 * margin }
            pad[i] = labels[i]
        end
        if lock then
            local face = Font:getFace("cfont", math.floor(size * 0.55))
            labels[3] = Info.status(face)
            labels[3].face = face
            pad[3] = labels[3]
        end
        if note then pad[#pad + 1] = note end
        local gap = math.floor(step / 12)
        for slot = 0, 11 do
            local key = keys[slot + 1]
            if key ~= "note" or place == "button" then
                buttons[slot] = Button:new{
                    zen_id = "pin_" .. key, slot = slot, show_parent = pad,
                    text = key == "cancel" and _("Cancel") or key == "erase" and icons.backspace
                        or key == "note" and icons.details or key,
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
        ClockTimer.unbind(pad)
        if note_view then note_view:close() end
        if backdrop then backdrop:free() end
        backdrop = nil
        UIManager:close(pad, "full")
    end
    local function finish()
        close()
        if opts.done then opts.done() end
    end
    function pad:cancel()
        if not lock then close() end
    end
    function pad:unlock()
        if lock then finish() end
    end
    local function show_note()
        if note_view then return end
        note_view = Info.show(cfg, panel(), Font:getFace("cfont", math.max(12, math.floor(size * 0.6))))
        function note_view:onCloseWidget() note_view = nil end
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
            local waiting = Throttle.left() > 0
            if opts.failed then opts.failed(waiting) end
            if waiting then return countdown() end
            return update(_("Incorrect PIN"))
        else
            Throttle.reset()
        end
        finish()
    end
    local function enter(key)
        if key == "cancel" then return pad:cancel() end
        if key == "note" then return show_note() end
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
        elseif key == "Press" then if focus then enter(keys[focus + 1]) end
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
        if cfg.flash_buttons ~= false and not G_reader_settings:isFalse("flash_ui") then
            local button = buttons[slot]
            if releases[slot] then UIManager:unschedule(releases[slot]) end
            releases[slot] = function()
                if active == pad and buttons[slot] == button then highlight(slot, focus == slot) end
            end
            highlight(slot, true)
            UIManager:scheduleIn(0.15, releases[slot])
        end
        enter(keys[slot + 1])
    end
    -- Beside the keypad, the upper half of the screen is brighter and the lower half dimmer.
    local function light(ges)
        local allowed, held = cfg.brightness, ges.ges == "hold"
        if not Device:hasFrontlight() or allowed ~= "on" and not (allowed == "hold" and held) then return end
        local powerd = Device:getPowerDevice()
        local up = ges.pos.y < pad.dimen.h / 2
        local level
        if held and allowed ~= "hold" then
            level = up and powerd.fl_max or powerd.fl_min
        else
            local change = math.max(1, math.floor(powerd.fl_max / 5 + 0.5))
            level = powerd:frontlightIntensity() + (up and change or -change)
        end
        powerd:setIntensity(math.max(powerd.fl_min, math.min(powerd.fl_max, level)))
    end
    -- KOReader's own gestures and keys for it; nothing else behind the lock gets to see input.
    local function screenshot(event)
        if not (lock and cfg.screenshots) then return end
        local ui = require("apps/reader/readerui").instance or require("apps/filemanager/filemanager").instance
        return ui and ui.screenshot and ui.screenshot:handleEvent(event)
    end
    -- Quick typing also arrives as holds, and as swipes from one key to the next.
    local function gesture(ges)
        if ges.ges ~= "tap" and ges.ges ~= "hold" and ges.ges ~= "swipe" then return end
        if lock and ges.ges ~= "swipe" and ges.pos and not ges.pos:intersectWith(panel()) then
            if note_box and ges.pos:intersectWith(note_box) then show_note() else light(ges) end
            return
        end
        local from, to = slot_at(ges.pos), ges.ges == "swipe" and slot_at(ges.end_pos)
        tap(from)
        if to and to ~= from and active == pad then tap(to) end
    end

    function pad:paintTo(bb, x, y)
        if lock and covers then
            local w, h = self.dimen.w, self.dimen.h
            if backdrop == nil then backdrop = Backdrop.render(picture, w, h, bb:getType()) end
            if backdrop then bb:blitFrom(backdrop, x, y, 0, 0, w, h) end
        end
        if backdrop or image and UIManager:isWidgetShown(image) then
            local radius = math.floor(step / 10)
            for _i, box in ipairs({ panel(), note_box }) do
                bb:paintRoundedRect(x + box.x, y + box.y, box.w, box.h, Blitbuffer.COLOR_WHITE, radius)
                bb:paintBorder(x + box.x, y + box.y, box.w, box.h, screen:scaleBySize(2), Blitbuffer.COLOR_BLACK, radius)
            end
        else
            bb:paintRect(x, y, self.dimen.w, self.dimen.h, Blitbuffer.COLOR_WHITE)
        end
        for i, label in ipairs(labels) do paint_in(bb, x, y, label, label_row(i)) end
        for slot, button in pairs(buttons) do paint_in(bb, x, y, button, cell(slot)) end
        if note then
            local area = note:getSize()
            note:paintTo(bb, x + note_box.x + math.floor((note_box.w - area.w) / 2),
                y + note_box.y + math.floor((note_box.h - area.h) / 2))
        end
        painted = true
    end
    function pad:handleEvent(event)
        local name = event.handler
        if name == "onGesture" then
            if not screenshot(event) then gesture(event.args[1]) end
            return true
        elseif name == "onKeyPress" then
            if not screenshot(event) then press(event.args[1].key) end
            return true
        elseif name == "onKeyRepeat" or name == "onKeyRelease" or name == "onTextInput" or name == "onBack" then
            return true
        elseif name == "onSetDimensions" then
            layout()
            UIManager:setDirty(self, "full")
        elseif name == "onSuspend" then
            -- Make way for the sleep screen; resume asks again.
            local saver = package.loaded["ui/screensaver"]
            if note_view then note_view:close() end
            if lock and not (saver and saver.screensaver_widget) then digits = "" update() else close() end
        elseif name == "onResume" or name == "onFrontlightStateChanged" or name == "onCharging" or name == "onNotCharging" then
            status()
        else
            return Container.handleEvent(self, event)
        end
    end
    layout()
    active = pad
    UIManager:show(pad, "full")
    if lock then ClockTimer.bind(pad, status) end
    if not setup and Throttle.left() > 0 then countdown() end
end

function M.verify(cfg, done)
    if M.configured(cfg) then prompt(cfg, "verify", { done = done }) else done() end
end

function M.setup(cfg, done)
    prompt(cfg, "setup", { done = done })
end

-- Closes the lock screen as the right PIN does.
function M.unlock()
    if active then active:unlock() end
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

-- Wakes without asking: the sleep screen closes as KOReader would have closed it.
function M.release()
    local image, saver = sleep_image()
    if deferred_close then
        saver.close, deferred_close = deferred_close, nil
    elseif image then
        saver:close()
    end
end

-- Asks for the PIN, over the sleep screen's image when the device wakes from one.
---@param cfg ZenConfig.Pin
---@param opts {done?: fun(), failed?: fun(waiting: boolean)}
function M.lock(cfg, opts)
    local UIManager = require("ui/uimanager")
    local image, saver = sleep_image()
    -- KOReader paints its gesture hint straight onto the screen: clear it now, repeat it after the PIN.
    if image and saver.screensaver_lock_widget then UIManager:setDirty(image) end
    prompt(cfg, "lock", { image = image, failed = opts.failed, done = function()
        local gesture_lock = saver and saver.screensaver_lock_widget
        if gesture_lock then
            UIManager:forceRePaint()
            gesture_lock:showWaitForGestureMessage()
        elseif image and saver.screensaver_widget == image then
            image:onClose()
        end
        if opts.done then opts.done() end
    end })
end

return M
