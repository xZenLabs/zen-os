local _ = require("gettext")
local M = {}
local active

function M.configured(cfg)
    return type(cfg) == "table" and type(cfg.salt) == "string" and #cfg.salt == 32
        and type(cfg.digest) == "string" and #cfg.digest == 64 and cfg.digest:match("^%x+$") ~= nil
end

local function digest(salt, digits)
    return require("ffi/sha2").sha256(salt .. digits)
end

-- The same modal handles enrollment, verification and wake. Only wake has no cancel.
local function prompt(cfg, setup, wake, done)
    local Device = require("device")
    if not Device:isTouchDevice() then return end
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
    local white = require("ffi/blitbuffer").COLOR_WHITE
    local screen = Device.screen
    local pad = Container:new{ modal = true, covers_fullscreen = true, wake = wake, zen_id = "pin_pad" }
    local digits, first = "", nil
    local title = setup and _("Set a 4-digit PIN") or _("Enter PIN")
    local header, dots, area, step, left, top

    local function close()
        digits, first, active = "", nil, nil
        UIManager:close(pad, "full")
    end
    function pad:cancel()
        if not wake then close() end
    end
    local function update(message)
        header:setText(message or title)
        dots:setText(("● "):rep(#digits) .. ("○ "):rep(4 - #digits))
        UIManager:setDirty(pad, "ui", area)
    end
    local function enter(key)
        if key == "cancel" then return pad:cancel() end
        if key == "erase" then digits = digits:sub(1, -2) else digits = digits .. key end
        if #digits < 4 then return update() end
        if setup then
            if not first then
                first, digits, title = digits, "", _("Confirm PIN")
                return update()
            elseif first ~= digits then
                first, digits, title = nil, "", _("Set a 4-digit PIN")
                return update(_("PINs differ. Start again."))
            end
            cfg.salt = require("random").uuid()
            cfg.digest = digest(cfg.salt, digits)
        elseif digest(cfg.salt, digits) ~= cfg.digest then
            digits = ""
            return update(_("Incorrect PIN"))
        end
        close()
        if done then done() end
    end

    local function layout()
        pad:clear()
        local w, h = screen:getWidth(), screen:getHeight()
        pad.dimen = Geom:new{ x = 0, y = 0, w = w, h = h }
        local scale = math.max(50, math.min(150, tonumber(cfg.scale) or 100))
        step = math.floor(math.min(w / 3.4, h / 5.6) * scale / 150)
        local pos = math.floor(tonumber(cfg.position) or 5)
        if pos < 1 or pos > 9 then pos = 5 end
        local margin = math.floor(step / 6)
        left = margin + math.floor((w - 3 * step - 2 * margin) * ((pos - 1) % 3) / 2)
        top = margin + math.floor((h - 5 * step - 2 * margin) * math.floor((pos - 1) / 3) / 2)
        area = Geom:new{ x = 0, y = top, w = w, h = step }
        local size = math.max(12, math.floor(step * 0.32 / screen:scaleBySize(100) * 100))
        local function label(id)
            return TextWidget:new{ zen_id = id, face = Font:getFace("cfont", size), text = "", max_width = w - 2 * margin }
        end
        header, dots = label("pin_title"), label("pin_dots")
        pad[1], pad[2] = header, dots
        local gap = math.floor(step / 12)
        for i, key in ipairs({ "1", "2", "3", "4", "5", "6", "7", "8", "9", "cancel", "0", "erase" }) do
            if key ~= "cancel" or not wake then
                local button = Button:new{
                    zen_id = "pin_" .. key, slot = i - 1, show_parent = pad,
                    text = key == "cancel" and _("Cancel") or key == "erase" and "⌫" or key,
                    text_font_size = key == "cancel" and math.floor(size * 0.62) or size,
                    width = step - gap, height = step - gap - 2, bordersize = 1, radius = gap, padding = 0,
                    callback = function() enter(key) end,
                }
                pad[#pad + 1] = button
            end
        end
        update()
    end
    function pad:paintTo(bb, x, y)
        bb:paintRect(x, y, self.dimen.w, self.dimen.h, white)
        for i, child in ipairs(self) do
            local size = child:getSize()
            local cx, cy
            if child.slot then
                cx = left + (child.slot % 3 + 0.5) * step
                cy = top + (math.floor(child.slot / 3) + 1.5) * step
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
        elseif name == "onKeyPress" or name == "onKeyRepeat" or name == "onKeyRelease" or name == "onBack" then
            return true
        elseif name == "onSetDimensions" then
            layout()
            UIManager:setDirty(self, "full")
        elseif name == "onSuspend" then
            if wake then digits = "" update() else close() end
        else
            return Container.handleEvent(self, event)
        end
    end
    layout()
    active = pad
    UIManager:show(pad, "full")
end

function M.verify(cfg, done)
    if M.configured(cfg) then prompt(cfg, false, false, done) else done() end
end

function M.setup(cfg, done)
    prompt(cfg, true, false, done)
end

function M.resume(cfg)
    if M.configured(cfg) then prompt(cfg, false, true) end
end

return M
