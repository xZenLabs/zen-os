-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Highlight color slot model. `settings` is config.highlight_lookup.
local _ = require("gettext")
local T = require("ffi/util").template

local M = {}

function M.builtin()
    return {
        { key = "red", text = _("Red"), hex = "#ff3300" },
        { key = "orange", text = _("Orange"), hex = "#ff8800" },
        { key = "yellow", text = _("Yellow"), hex = "#ffff33" },
        { key = "green", text = _("Green"), hex = "#00aa66" },
        { key = "olive", text = _("Olive"), hex = "#88ff77" },
        { key = "cyan", text = _("Cyan"), hex = "#00ffee" },
        { key = "blue", text = _("Blue"), hex = "#0066ff" },
        { key = "purple", text = _("Purple"), hex = "#ee00ff" },
        { key = "gray", text = _("Gray"), hex = "#cccccc" },
    }
end

local function builtin_entry(key)
    for _i, color in ipairs(M.builtin()) do
        if color.key == key then return color end
    end
end

function M.customNumber(key)
    return tonumber(type(key) == "string" and key:match("^custom(%d+)$"))
end

-- Visible slots in order; nil color_slots means the stock nine.
function M.keys(settings, fallback)
    if type(settings.color_slots) == "table" then return settings.color_slots end
    if fallback then return fallback end
    local keys = {}
    for _i, color in ipairs(M.builtin()) do keys[#keys + 1] = color.key end
    return keys
end

function M.defaultName(key)
    local color = builtin_entry(key)
    if color then return color.text end
    return T(_("Custom %1"), M.customNumber(key) or key)
end

function M.defaultHex(key)
    local color = builtin_entry(key)
    return color and color.hex
end

-- Keys are never reused: they live in every book's sidecar.
function M.add(settings, hex)
    local n = (tonumber(settings.color_counter) or 0) + 1
    local key = "custom" .. n
    local slots = {}
    for _i, slot in ipairs(M.keys(settings)) do slots[#slots + 1] = slot end
    slots[#slots + 1] = key
    if type(settings.color_codes) ~= "table" then settings.color_codes = {} end
    settings.color_counter = n
    settings.color_codes[key] = hex
    settings.color_slots = slots
    return key
end

-- Hides the slot only; name and hex stay so existing highlights keep their color.
function M.remove(settings, key)
    local slots, kept = M.keys(settings), {}
    if #slots <= 1 then return false end
    for _i, slot in ipairs(slots) do
        if slot ~= key then kept[#kept + 1] = slot end
    end
    if #kept == #slots then return false end
    settings.color_slots = kept
    return true
end

return M
