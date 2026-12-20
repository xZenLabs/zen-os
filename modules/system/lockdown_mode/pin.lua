-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

local _ = require("gettext")
local M = {}
local active

local KEYS = { "1", "2", "3", "4", "5", "6", "7", "8", "9", "cancel", "0", "erase" }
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

-- The custom keypad background; nil shows the sleep screen's image.
local function custom_image(cfg)
    local path = cfg.image
    if cfg.custom_image and type(path) == "string" and path ~= "" and require("libs/libkoreader-lfs").attributes(path, "mode") == "file" then
        return path
    end
end

-- The image KOReader would sleep with now, for startup: painted as Screensaver:show() does.
local IMAGE_MODES = { cover = true, document_cover = true, random_image = true }
local function paint_sleep_image(bb, w, h)
    if not IMAGE_MODES[G_reader_settings:readSetting("screensaver_type")] then return false end
    local Screensaver = require("ui/screensaver")
    if Screensaver.screensaver_widget or require("device").screen_saver_mode then return false end
    Screensaver:setup()
    local image, file = Screensaver.image, Screensaver.image_file
    if image or file then
        if Screensaver.screensaver_background == "black" then bb:fill(require("ffi/blitbuffer").COLOR_BLACK) end
        local widget = require("ui/widget/imagewidget"):new{
            image = image, image_disposable = image ~= nil,
            file = not image and file or nil, file_do_cache = false, alpha = true,
            width = w, height = h,
            scale_factor = G_reader_settings:isFalse("screensaver_stretch_images") and 0 or nil,
            stretch_limit_percentage = G_reader_settings:readSetting("screensaver_stretch_limit_percentage"),
        }
        widget:paintTo(bb, 0, 0)
        widget:free()
    end
    Screensaver:cleanup()
    return image ~= nil or file ~= nil
end

-- A full-screen buffer behind the keypad, or false for a plain page.
local function render_backdrop(picture, w, h, bb_type)
    local Blitbuffer = require("ffi/blitbuffer")
    local bb = Blitbuffer.new(w, h, bb_type)
    bb:fill(Blitbuffer.COLOR_WHITE)
    local ok, painted
    if picture then ok, painted = true, require("common/ui/background").paint(bb, 0, 0, w, h, picture, true)
    else ok, painted = pcall(paint_sleep_image, bb, w, h) end
    if ok and painted then return bb end
    if not ok then require("common/core/zen_logger").new("pin").warn("sleep image failed:", painted) end
    bb:free()
    return false
end

-- The same modal handles enrollment, verification and wake/startup. Only wake has no cancel.
local function prompt(cfg, length, wake, done, image)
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
    local screen = Device.screen
    local picture = wake and custom_image(cfg) or nil
    local covers = picture ~= nil or not image -- else the sleep screen still shows around the keypad
    local backdrop -- rendered on first paint and kept: every digit repaints the pad
    local pad = Container:new{ modal = true, covers_fullscreen = covers, wake = wake, dithered = wake, zen_id = "pin_pad" }
    local digits, first = "", nil
    local setup = length ~= nil
    length = length or (cfg.length == 6 and 6 or 4)
    local initial_title = setup and (length == 6 and _("Set a 6-digit PIN") or _("Set a 4-digit PIN")) or _("Enter PIN")
    local title = initial_title
    local header, dots, area, step, left, top
    local buttons = {}
    local focus = not Device:isTouchDevice() and 4 or nil -- slot; touch screens show it on the first arrow key

    local function free_backdrop()
        if backdrop then backdrop:free() end
        backdrop = nil
    end
    local function close()
        digits, first, active = "", nil, nil
        free_backdrop()
        UIManager:close(pad, "full")
    end
    function pad:cancel()
        if not wake then close() end
    end
    local function update(message)
        header:setText(message or title)
        dots:setText(("● "):rep(#digits) .. ("○ "):rep(length - #digits))
        UIManager:setDirty(pad, "ui", area)
    end
    local function enter(key)
        if key == "cancel" then return pad:cancel() end
        if key == "erase" then digits = digits:sub(1, -2) else digits = digits .. key end
        if #digits < length then return update() end
        if setup then
            if not first then
                first, digits, title = digits, "", _("Confirm PIN")
                return update()
            elseif first ~= digits then
                first, digits, title = nil, "", initial_title
                return update(_("PINs differ. Start again."))
            end
            local salt = require("random").uuid()
            cfg.salt, cfg.digest, cfg.length = salt, digest(salt, digits), length
        elseif digest(cfg.salt, digits) ~= cfg.digest then
            digits = ""
            return update(_("Incorrect PIN"))
        end
        close()
        if done then done() end
    end

    local function cell(slot)
        return Geom:new{ x = left + slot % 3 * step, y = top + (math.floor(slot / 3) + 1) * step, w = step, h = step }
    end
    local function move(dx, dy)
        local slot = focus or 4
        if focus then
            repeat
                slot = (math.floor(slot / 3) + dy) % 4 * 3 + (slot % 3 + dx) % 3
            until buttons[slot]
            buttons[focus]:onUnfocus()
        end
        buttons[slot]:onFocus()
        UIManager:setDirty(pad, "fast", cell(focus or slot):combine(cell(slot)))
        focus = slot
    end
    local function press(key)
        if MOVES[key] then move(unpack(MOVES[key]))
        elseif key == "Press" then if focus then enter(KEYS[focus + 1]) end
        elseif KEY_ACTIONS[key] then enter(KEY_ACTIONS[key])
        elseif key:match("^%d$") then enter(key) end
    end

    local function layout()
        pad:clear()
        free_backdrop()
        local w, h = screen:getWidth(), screen:getHeight()
        pad.dimen = Geom:new{ x = 0, y = 0, w = w, h = h }
        local scale = math.max(50, math.min(150, tonumber(cfg.scale) or 100))
        step = math.floor(math.min(w / 3.4, h / 5.6) * scale / 150)
        local pos = math.floor(tonumber(cfg.position) or 5)
        if pos < 1 or pos > 9 then pos = 5 end
        local margin = math.floor(step / 6)
        left = margin + math.floor((w - 3 * step - 2 * margin) * ((pos - 1) % 3) / 2)
        top = margin + math.floor((h - 5 * step - 2 * margin) * math.floor((pos - 1) / 3) / 2)
        area = Geom:new{ x = wake and left or 0, y = top, w = wake and 3 * step or w, h = step }
        local size = math.max(12, math.floor(step * 0.32 / screen:scaleBySize(100) * 100))
        local function label(id)
            return TextWidget:new{ zen_id = id, face = Font:getFace("cfont", size), text = "", max_width = area.w - 2 * margin }
        end
        header, dots = label("pin_title"), label("pin_dots")
        pad[1], pad[2] = header, dots
        local gap = math.floor(step / 12)
        for i, key in ipairs(KEYS) do
            if key ~= "cancel" or not wake then
                local button = Button:new{
                    zen_id = "pin_" .. key, slot = i - 1, show_parent = pad,
                    text = key == "cancel" and _("Cancel") or key == "erase" and "⌫" or key,
                    text_font_size = key == "cancel" and math.floor(size * 0.62) or size,
                    width = step - gap, height = step - gap - 2, bordersize = 1, radius = gap, padding = 0,
                    callback = function() enter(key) end,
                }
                pad[#pad + 1] = button
                buttons[i - 1] = button
            end
        end
        if focus then buttons[focus]:onFocus() end
        update()
    end
    function pad:paintTo(bb, x, y)
        if wake and covers then
            local w, h = self.dimen.w, self.dimen.h
            if backdrop == nil then backdrop = render_backdrop(picture, w, h, bb:getType()) end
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
        for i, child in ipairs(self) do
            local size = child:getSize()
            local cx, cy
            if child.slot then
                local center = cell(child.slot):center()
                cx, cy = center.x, center.y
            else
                cx = math.max(size.w / 2, math.min(self.dimen.w - size.w / 2, left + step * 1.5))
                cy = top + (i - 0.5) * step / 2
            end
            child:paintTo(bb, x + math.floor(cx - size.w / 2), y + math.floor(cy - size.h / 2))
        end
    end
    function pad:handleEvent(event)
        local name = event.handler
        if name == "onGesture" then
            self:propagateEvent(event)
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
end

function M.verify(cfg, done)
    if M.configured(cfg) then prompt(cfg, nil, false, done) else done() end
end

function M.setup(cfg, done)
    local UIManager = require("ui/uimanager")
    local dialog
    local function choice(length, text)
        return { id = "pin_length_" .. length, text = text, callback = function()
            UIManager:close(dialog)
            prompt(cfg, length, false, done)
        end }
    end
    dialog = require("ui/widget/buttondialog"):new{
        title = _("PIN length"),
        buttons = {{ choice(4, _("4 digits")), choice(6, _("6 digits")) }},
        onSuspend = function(self) self:onClose() end,
    }
    UIManager:show(dialog)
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
    prompt(cfg, nil, true, function()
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
