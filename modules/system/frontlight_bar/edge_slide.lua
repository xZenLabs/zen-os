-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Edge swipes bound to a brightness or warmth action change the light while the finger moves.
-- KOReader measures the whole swipe after the lift, and drops one slower than its swipe interval.
local Device    = require("device")
local Event     = require("ui/event")
local UIManager = require("ui/uimanager")
local utils     = require("common/core/utils")
local Screen    = Device.screen

local FULL_RANGE = 0.7 -- share of the screen a finger crosses from one end of the range to the other
local GIVE_UP = 5 -- seconds without news of the finger, e.g. its lift went to another widget

local EDGES = {
    one_finger_swipe_left_edge_up = "north",
    one_finger_swipe_left_edge_down = "south",
    one_finger_swipe_right_edge_up = "north",
    one_finger_swipe_right_edge_down = "south",
    one_finger_swipe_top_edge_right = "east",
    one_finger_swipe_top_edge_left = "west",
    one_finger_swipe_bottom_edge_right = "east",
    one_finger_swipe_bottom_edge_left = "west",
}
local TOWARDS = { north = 1, east = 1, south = -1, west = -1 }
local ACTIONS = {
    increase_frontlight = { mode = "brightness", capability = "hasFrontlight", sign = 1 },
    decrease_frontlight = { mode = "brightness", capability = "hasFrontlight", sign = -1 },
    increase_frontlight_warmth = { mode = "warmth", capability = "hasNaturalLight", sign = 1 },
    decrease_frontlight_warmth = { mode = "warmth", capability = "hasNaturalLight", sign = -1 },
}
local LIFTS = { pan_release = true, swipe = true, multiswipe = true }

local M = {}

local function instance(name)
    local class = package.loaded[name]
    return class and class.instance
end

-- The reader or file manager whose gestures apply to the top window, and that window.
local function gesture_owner()
    if UIManager._input_gestures_disabled then return end
    local stack = UIManager._window_stack
    for i = #stack, 1, -1 do
        local top = stack[i].widget
        if not top.toast then
            local fm = instance("apps/filemanager/filemanager")
            if top == instance("apps/reader/readerui") or top == fm then return top, top end
            -- Library pages hand their gestures to the file manager.
            if top._zen_gesture_manager_dispatch_enabled and not top._zen_home_editing then return fm, top end
            return
        end
    end
end

-- The light action a list holds, if it is the only one and set to follow the gesture (0), not a fixed amount.
local function light_action(list)
    local action
    for key, value in pairs(list or {}) do
        if key ~= "settings" then
            if action or not ACTIONS[key] or value ~= 0 then return end
            action = ACTIONS[key]
        end
    end
    return action and Device[action.capability](Device) and action or nil
end

-- The light action this pan would run as a swipe.
local function bound_action(ges)
    local ui, top = gesture_owner()
    if not (ui and top and ui.gestures and ui._ordered_touch_zones) then return end
    local lists = ui.gestures.gestures
    local pos, navbar_h = ges.start_pos, top._zen_navbar_height
    if navbar_h and pos.y >= Screen:getHeight() - navbar_h then return end
    local swipe = { ges = "swipe", pos = pos, direction = ges.direction, distance = ges.distance, time = ges.time }
    for _i, zone in ipairs(ui._ordered_touch_zones) do
        local def = zone.def
        local edge = EDGES[def.id]
        if edge and edge == ges.direction and lists[def.id] and zone.gs_range:match(swipe) then
            return light_action(lists[def.id]), ui
        elseif not edge and top == ui and def.ges == "swipe" and def.screen_zone.ratio_h < 1
                and zone.gs_range:match(swipe) then
            return -- a strip ahead of the edge, such as the bottom swipe, gets this one
        end
    end
end

---@param modes table<string, table> range, get and set (or commit) per light
---@param overlay { start: fun(mode: string), follow: fun(), finish: fun(mode: string) }
function M.install(modes, overlay)
    local slide
    local fresh, skipped = true, false -- about the current touch: no pan seen yet; left to others

    local function finish()
        UIManager:unschedule(finish)
        local done = slide
        slide = nil
        if done.value ~= done.first then Device:getPowerDevice():stateChanged() end -- steps were silent
        overlay.finish(done.mode)
    end

    local function along(pos) return slide.vertical and -pos.y or pos.x end

    local function move(pos)
        local at = along(pos)
        local raw = slide.from + slide.sign * (at - slide.anchor) / slide.step
        local value = math.max(slide.min, math.min(slide.max, raw))
        if value ~= raw then slide.from, slide.anchor = value, at end -- turning back at an end takes effect at once
        value = math.floor(value + 0.5)
        if value == slide.value then return end
        slide.value = value
        local powerd, mode = Device:getPowerDevice(), modes[slide.mode]
        utils.withoutFrontlightBroadcast(powerd, function() (mode.commit or mode.set)(powerd, value) end)
        -- Off keeps the level the slide began at for the next toggle, as one swipe to off does.
        if slide.mode == "brightness" and value == 0 and slide.first > 0 then powerd.fl_intensity = slide.first end
        overlay.follow()
    end

    local function begin(ges, action, ui, first_pan)
        local powerd, mode = Device:getPowerDevice(), modes[action.mode]
        local min, max = mode.range(powerd)
        if max <= min then return end
        local towards = TOWARDS[ges.direction]
        local vertical = ges.direction == "north" or ges.direction == "south"
        local value = mode.get(powerd)
        slide = {
            mode = action.mode, sign = action.sign * towards, vertical = vertical,
            min = min, max = max, first = value, value = value, from = value,
            step = (vertical and Screen:getHeight() or Screen:getWidth()) * FULL_RANGE / (max - min),
        }
        -- Leave out the travel it took to count as a pan, but not what a flick covered beyond it.
        slide.anchor = along(ges.pos)
        if first_pan then
            local start = along(ges.start_pos)
            slide.anchor = start + towards * math.min(math.abs(slide.anchor - start), Screen:scaleByDPI(35))
        end
        ui:handleEvent(Event:new("HandledAsSwipe")) -- cancel any pan scroll made
        overlay.start(action.mode)
        return true
    end

    -- True when the gesture belongs to a slide.
    local function handle(ges)
        local kind = ges.ges
        if slide and (kind == "pan" or LIFTS[kind]) then
            move(ges.end_pos or ges.pos)
            UIManager:unschedule(finish)
            if kind == "pan" then UIManager:scheduleIn(GIVE_UP, finish) else finish() end
            return true
        end
        if slide then finish() end -- a second finger
        if kind ~= "pan" then
            fresh, skipped = true, false
            return
        end
        local first_pan = fresh
        fresh = false
        -- A diagonal start may still straighten out.
        if skipped or ges.mousewheel_direction or not (ges.start_pos and TOWARDS[ges.direction]) then return end
        local action, ui = bound_action(ges)
        if not (action and begin(ges, action, ui, first_pan)) then
            skipped = true
            return
        end
        return handle(ges)
    end

    local send_event = UIManager.sendEvent
    UIManager.sendEvent = function(self, event)
        if event.handler == "onGesture" and handle(event.args[1]) then return end
        return send_event(self, event)
    end
end

return M
