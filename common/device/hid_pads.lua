-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Button names for known Bluetooth gamepads and Android's keys. A mapping keeps its pad's layout, so it
-- reads the same with the pad switched off. Names printed on a pad or a keyboard stay as printed.
local _ = require("gettext")

---@class ZenHidPads
local M = {}
-- A touch remote's buttons are the swipes and the tap it draws: up, down, left, right, tap, from this
-- code on. Past KEY_MAX and the codes hid_keys spares for keys: no kernel sends them.
M.SWIPE = 0x380
local DPAD = {
    [544] = _("D-pad up"), [545] = _("D-pad down"), [546] = _("D-pad left"), [547] = _("D-pad right"),
    [M.SWIPE] = _("Swipe up"), [M.SWIPE + 1] = _("Swipe down"), [M.SWIPE + 2] = _("Swipe left"),
    [M.SWIPE + 3] = _("Swipe right"), [M.SWIPE + 4] = _("Tap"),
}
-- The kernel's gamepad codes, BTN_SOUTH to BTN_THUMBR: what a driver that knows the pad reports.
local GAMEPAD = { 304, 305, 307, 308, 310, 311, 312, 313, 314, 315, 316, 317, 318 }
local PLAYSTATION = { ["05C4"] = true, ["09CC"] = true, ["0CE6"] = true, ["0DF2"] = true } -- DualShock 4, DualSense

-- codes: a list, or the first of a run. hid-generic numbers the buttons up in the pad's own order.
local function layout(codes, names, map)
    map = map or setmetatable({}, { __index = DPAD })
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
    -- Android's own key codes. It names a pad's face buttons by place, Xbox style, whatever they show.
    android = layout(96, { "A", "B", "C", "X", "Y", "Z", "L1", "R1", "L2", "R2", "L3", "R3", "Start", "Select", "Mode" }, {
        [4] = _("Back"), [19] = _("Up"), [20] = _("Down"), [21] = _("Left"), [22] = _("Right"), [23] = _("OK"),
        [24] = _("Volume up"), [25] = _("Volume down"), [27] = _("Camera"), [82] = _("Menu"), [84] = _("Search"),
        [92] = _("Page up"), [93] = _("Page down"), [62] = _("Space"), [61] = "Tab", [66] = "Enter",
        [67] = "Backspace", [111] = "Esc", [112] = "Delete", [122] = "Home", [123] = "End", [124] = "Insert",
        [57] = "Alt", [58] = "Alt", [59] = "Shift", [60] = "Shift", [113] = "Ctrl", [114] = "Ctrl",
        [17] = "*", [18] = "#", [55] = ",", [56] = ".", [68] = "`", [69] = "-", [70] = "=", [71] = "[",
        [72] = "]", [73] = "\\", [74] = ";", [75] = "'", [76] = "/", [77] = "@", [81] = "+",
    }),
}
for index = 0, 25 do LAYOUTS.android[29 + index] = string.char(65 + index) end -- letters
for index = 0, 9 do LAYOUTS.android[7 + index] = tostring(index) end
for index = 1, 12 do LAYOUTS.android[130 + index] = "F" .. index end
-- Layouts whose d-pad drops to rest and back, again and again, while a direction is held.
M.FLICKERS = { switch_raw = true }

-- The layout of the pad behind a sysfs HID device, nil for an unknown one. has_key(code): the node's keys.
---@param sysfs string
---@param has_key fun(code: integer): boolean
---@return string?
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

-- A d-pad direction or a swipe reads the same on every pad; nil for a button without a name.
---@param code integer
---@param pad? string
---@return string?
function M.name(code, pad)
    return (LAYOUTS[pad] or DPAD)[code]
end

return M
