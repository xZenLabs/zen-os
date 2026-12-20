-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Home page commands.
local H = require("zen_test_commands/helpers")
local UIManager = require("ui/uimanager")
local state_field = require("zen_state")
local activate_home_target, home_state, unknown = H.activate_home_target, H.home_state, H.unknown

return {
    home_state = function(params)
        return { ok = true, home = home_state() }
    end,
    -- Forget recorded text boxes and repaint, so the next home_state holds only what is on screen.
    repaint_texts = function(params)
        H.reset_text_rects()
        UIManager:setDirty("all", "full")
        return { ok = true }
    end,
    -- Opens Home as the dispatcher's Home action does, with or without the navbar.
    show_home = function(params)
        UIManager:broadcastEvent(require("ui/event"):new("ShowZenUIHome"))
        return { ok = true }
    end,
    activate_home_target = function(params)
        if type(params.key) ~= "string" then return unknown() end
        local activated, err = activate_home_target(params.key, params.action)
        return { ok = activated == true, activated = activated == true, error = err }
    end,
    -- A gesture at a screen point, routed like a finger's; a pan or swipe may give start_x/y and end_x/y.
    send_gesture = function(params)
        local Event = require("ui/event")
        local Geom = require("ui/geometry")
        if type(params.ges) ~= "string" or not tonumber(params.x) or not tonumber(params.y) then return unknown() end
        local function point(x, y)
            return tonumber(x) and tonumber(y) and Geom:new{ x = tonumber(x), y = tonumber(y), w = 0, h = 0 } or nil
        end
        UIManager:sendEvent(Event:new("Gesture", {
            ges = params.ges, direction = params.direction, distance = tonumber(params.distance) or 200,
            pos = point(params.x, params.y),
            start_pos = point(params.start_x, params.start_y),
            end_pos = point(params.end_x, params.end_y),
        }))
        local fm = require("apps/filemanager/filemanager").instance
        return { ok = true, menu_open = fm and fm.menu and fm.menu.menu_container ~= nil or false }
    end,
    race_home_to_books = function(params)
        local open_tab = state_field("navbar_open_tab")
        if type(open_tab) ~= "function" or open_tab("home") ~= true then
            return { ok = false, error = "Home tab unavailable" }
        end
        UIManager:scheduleIn(0.05, function() open_tab("books") end)
        return { ok = true }
    end,
}
