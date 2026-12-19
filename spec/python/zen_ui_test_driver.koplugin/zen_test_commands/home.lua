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
    activate_home_target = function(params)
        if type(params.key) ~= "string" then return unknown() end
        local activated, err = activate_home_target(params.key, params.action)
        return { ok = activated == true, activated = activated == true, error = err }
    end,
    -- A tap or swipe at a screen point, routed like a finger's.
    send_gesture = function(params)
        local Event = require("ui/event")
        local Geom = require("ui/geometry")
        if type(params.ges) ~= "string" or not tonumber(params.x) or not tonumber(params.y) then return unknown() end
        UIManager:sendEvent(Event:new("Gesture", {
            ges = params.ges, direction = params.direction, distance = tonumber(params.distance) or 200,
            pos = Geom:new{ x = tonumber(params.x), y = tonumber(params.y), w = 0, h = 0 },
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
