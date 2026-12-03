-- Button names for known Bluetooth gamepads. A mapping keeps its pad's layout, so it reads the same
-- with the pad switched off. Names printed on a pad stay as printed.
local _ = require("gettext")

local M = {}
local DPAD = { [544] = _("D-pad up"), [545] = _("D-pad down"), [546] = _("D-pad left"), [547] = _("D-pad right") }
-- The kernel's gamepad codes, BTN_SOUTH to BTN_THUMBR: what a driver that knows the pad reports.
local GAMEPAD = { 304, 305, 307, 308, 310, 311, 312, 313, 314, 315, 316, 317, 318 }
local PLAYSTATION = { ["05C4"] = true, ["09CC"] = true, ["0CE6"] = true, ["0DF2"] = true } -- DualShock 4, DualSense

-- codes: a list, or the first of a run. hid-generic numbers the buttons up in the pad's own order.
local function layout(codes, names)
    local map = setmetatable({}, { __index = DPAD })
    for index, name in ipairs(names) do
        map[type(codes) == "table" and codes[index] or codes + index - 1] = name
    end
    return map
end
local LAYOUTS = {
    playstation = layout(GAMEPAD, { _("Cross"), _("Circle"), _("Triangle"), _("Square"),
        "L1", "R1", "L2", "R2", "Share", "Options", "PS", "L3", "R3" }),
    playstation_raw = layout(304, { _("Square"), _("Cross"), _("Circle"), _("Triangle"),
        "L1", "R1", "L2", "R2", "Share", "Options", "L3", "R3", "PS", _("Touchpad") }),
    xbox = layout(GAMEPAD, { "A", "B", "X", "Y", "LB", "RB", "LT", "RT", "View", "Menu", "Xbox", "LS", "RS" }),
    switch_raw = layout(304, { "B", "A", "Y", "X", "L", "R", "ZL", "ZR", _("Minus"), _("Plus"),
        _("Left stick"), _("Right stick"), "Home", "Capture" }),
}
-- Layouts whose d-pad drops to rest and back, again and again, while a direction is held.
M.FLICKERS = { switch_raw = true }

-- The layout of the pad behind a sysfs HID device, nil for an unknown one. has_key(code): the node's keys.
function M.layout(sysfs, has_key)
    local vendor, product = sysfs:match("/0005:(%x+):(%x+)%.%x+/")
    if vendor == "054C" and PLAYSTATION[product] and has_key(304) then
        return has_key(306) and "playstation_raw" or "playstation" -- BTN_C: only a plain count reaches it
    elseif vendor == "045E" and has_key(318) then -- Xbox; older firmware counts ten buttons up instead
        return "xbox"
    elseif vendor == "057E" and product == "2009" and has_key(306) then -- Switch Pro, counted up as above
        return "switch_raw"
    end
end

-- A d-pad direction reads the same on every pad; nil for a button without a name.
function M.name(code, pad)
    return (LAYOUTS[pad] or DPAD)[code]
end

return M
