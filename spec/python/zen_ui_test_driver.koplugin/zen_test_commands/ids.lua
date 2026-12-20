-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Commands over widget ids: a module's `zen_id`, or a dialog button's `id`.
local H = require("zen_test_commands/helpers")
local UIManager = require("ui/uimanager")

local function describe(widget)
    local text = widget.text
    if type(text) ~= "string" and type(widget.text_func) == "function" then text = widget.text_func() end
    return {
        bounds = H.id_bounds(widget),
        text = type(text) == "string" and text or nil,
        enabled = widget.enabled ~= false,
        font_size = type(widget.face) == "table" and widget.face.orig_size or nil,
        bold = widget.bold == true or nil,
    }
end

return {
    -- Every id on screen with where it is and what it shows: `ids[id] = { bounds, text, enabled, ... }`.
    ui_ids = function(params)
        local ids = {}
        for id, widget in pairs(H.screen_ids()) do ids[id] = describe(widget) end
        return { ok = true, ids = ids }
    end,
    -- A tap (or `ges`) on the middle of the widget with this id, routed like a finger's.
    tap_id = function(params)
        local widget = type(params.id) == "string" and H.screen_ids()[params.id]
        local bounds = widget and H.id_bounds(widget)
        if not bounds then return { ok = false, error = "id not on screen: " .. tostring(params.id) } end
        UIManager:sendEvent(require("ui/event"):new("Gesture", {
            ges = params.ges or "tap",
            pos = require("ui/geometry"):new{
                x = bounds.x + math.floor(bounds.w / 2), y = bounds.y + math.floor(bounds.h / 2), w = 0, h = 0 },
        }))
        return { ok = true, bounds = bounds }
    end,
}
