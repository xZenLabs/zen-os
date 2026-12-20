-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

describe("edge slide", function()
    local Geom = require("ui/geometry")
    local HEIGHT, WIDTH = 1000, 600
    local uimanager, powerd, reader, passed, overlay, calls

    local function zone(id, x, w, y, h)
        return {
            def = { id = id, ges = "swipe", screen_zone = { ratio_h = h / HEIGHT } },
            gs_range = { match = function(_self, ges)
                local pos = ges.pos
                return ges.ges == "swipe" and pos.x >= x and pos.x < x + w and pos.y >= y and pos.y < y + h
            end },
        }
    end

    local function send(ges, x, y, direction, from_y, from_x)
        local pos = Geom:new{ x = x, y = y, w = 0, h = 0 }
        local start = from_y and Geom:new{ x = from_x or x, y = from_y, w = 0, h = 0 }
        local lifted = ges == "swipe" or ges == "multiswipe"
        uimanager:sendEvent({ handler = "onGesture", args = { {
            ges = ges, direction = direction, pos = lifted and start or pos, start_pos = not lifted and start or nil,
            end_pos = lifted and pos or nil,
        } } })
    end

    before_each(function()
        ZenSpec.unload("modules/system/frontlight_bar/edge_slide")
        passed, calls = {}, {}
        powerd = {
            fl_max = 24, fl_intensity = 10, fl_warmth = 4, broadcasts = 0, on = true,
            stateChanged = function(self) self.broadcasts = self.broadcasts + 1 end,
        }
        uimanager = ZenSpec.fake("ui/uimanager", { sendEvent = function(_self, event) passed[#passed + 1] = event.args[1].ges end })
        ZenSpec.fake("device", {
            screen = {
                getWidth = function() return WIDTH end, getHeight = function() return HEIGHT end,
                scaleByDPI = function(_self, px) return px end,
            },
            getPowerDevice = function() return powerd end,
            hasFrontlight = function() return true end,
            hasNaturalLight = function() return true end,
        })
        reader = {
            handleEvent = function() end,
            gestures = { gestures = {
                one_finger_swipe_left_edge_up = { increase_frontlight = 0 },
                one_finger_swipe_left_edge_down = { decrease_frontlight = 0 },
                one_finger_swipe_right_edge_up = { increase_frontlight_warmth = 0 },
            } },
            _ordered_touch_zones = {
                zone("swipe_link", 0, WIDTH, 0, HEIGHT),
                zone("one_finger_swipe_left_edge_up", 0, 75, 0, HEIGHT),
                zone("one_finger_swipe_left_edge_down", 0, 75, 0, HEIGHT),
                zone("one_finger_swipe_right_edge_up", 525, 75, 0, HEIGHT),
            },
        }
        ZenSpec.replace("apps/reader/readerui", { instance = reader })
        ZenSpec.replace("apps/filemanager/filemanager", {})
        uimanager._window_stack = { { widget = reader }, { widget = { toast = true } } }
        overlay = {
            start = function(mode) calls[#calls + 1] = "start " .. mode end,
            follow = function() calls[#calls + 1] = "follow" end,
            finish = function(mode) calls[#calls + 1] = "finish " .. mode end,
        }
        require("modules/system/frontlight_bar/edge_slide").install({
            brightness = {
                range = function() return 0, powerd.fl_max end,
                get = function() return powerd.on and powerd.fl_intensity or 0 end,
                set = function(self, value)
                    powerd.on = value > 0
                    if powerd.on then powerd.fl_intensity = value end
                    self:stateChanged()
                end,
            },
            warmth = {
                range = function() return 0, 10 end,
                get = function() return powerd.fl_warmth end,
                set = function(_self, value) powerd.fl_warmth = value end,
            },
        }, overlay)
    end)

    it("changes the light while the finger moves and broadcasts once", function()
        send("touch", 20, 800)
        send("pan", 20, 765, "north", 800)
        assert.are.equal(10, powerd.fl_intensity)
        send("pan", 20, 619, "north", 800) -- 146 px past the threshold, 700 px for 24 steps
        assert.are.equal(15, powerd.fl_intensity)
        send("pan", 300, 677, "northeast", 800) -- off the strip, turning back
        assert.are.equal(13, powerd.fl_intensity)
        assert.are.equal(0, powerd.broadcasts)
        send("pan_release", 300, 677)
        assert.are.equal(1, powerd.broadcasts)
        assert.same({ "touch" }, passed)
        assert.same({ "start brightness", "follow", "follow", "finish brightness" }, calls)
    end)

    it("counts a flick's whole distance", function()
        send("touch", 560, 800)
        send("pan", 560, 625, "north", 800) -- first seen 175 px in
        assert.are.equal(6, powerd.fl_warmth)
        send("swipe", 560, 485, "north", 800)
        assert.are.equal(8, powerd.fl_warmth)
        assert.same({ "touch" }, passed)
    end)

    it("turns back at once at either end, and keeps the level for the next toggle", function()
        send("touch", 20, 100)
        send("pan", 20, 135, "south", 100)
        send("pan", 20, 900, "south", 100)
        assert.is_false(powerd.on)
        assert.are.equal(10, powerd.fl_intensity)
        send("pan", 20, 840, "south", 100)
        assert.is_true(powerd.on)
        assert.are.equal(2, powerd.fl_intensity)
    end)

    it("leaves a touch alone once it heads sideways, but waits out a diagonal start", function()
        send("touch", 20, 800)
        send("pan", 70, 800, "east", 800, 20)
        send("pan", 70, 500, "north", 800, 20)
        send("swipe", 70, 500, "north", 800, 20)
        assert.same({ "touch", "pan", "pan", "swipe" }, passed)
        assert.are.equal(10, powerd.fl_intensity)

        send("touch", 20, 800)
        send("pan", 45, 770, "northeast", 800, 20)
        send("pan", 45, 700, "north", 800, 20)
        assert.are.equal(10, powerd.fl_intensity) -- measured from here
        send("pan", 45, 554, "north", 800, 20)
        assert.are.equal(15, powerd.fl_intensity)
    end)

    it("ends at a second finger", function()
        send("touch", 20, 800)
        send("pan", 20, 600, "north", 800)
        send("two_finger_pan", 20, 500, "north", 800)
        assert.are.equal("finish brightness", calls[#calls])
        assert.are.equal(1, powerd.broadcasts)
        assert.same({ "touch", "two_finger_pan" }, passed)
    end)

    local function untouched(why)
        send("touch", 20, 900)
        send("pan", 20, 600, "north", 900)
        send("swipe", 20, 500, "north", 900)
        assert.same({ "touch", "pan", "swipe" }, passed, why)
        assert.same({}, calls, why)
        passed = {}
    end

    it("only follows edges bound to one light action that scales with the swipe", function()
        local gestures = reader.gestures.gestures
        for why, list in pairs({
            ["fixed amount"] = { increase_frontlight = 3 },
            ["two actions"] = { increase_frontlight = 0, increase_frontlight_warmth = 0 },
            ["other action"] = { toc = true },
        }) do
            gestures.one_finger_swipe_left_edge_up = list
            untouched(why)
        end
        gestures.one_finger_swipe_left_edge_up = nil
        untouched("unbound")
    end)

    it("stays out of other windows, disabled input and strips ahead of the edge", function()
        table.insert(uimanager._window_stack, 2, { widget = {} })
        untouched("dialog")
        table.remove(uimanager._window_stack, 2)
        uimanager._input_gestures_disabled = true
        untouched("input disabled")
        uimanager._input_gestures_disabled = nil
        table.insert(reader._ordered_touch_zones, 1, zone("zen_page_browser_reader", 0, WIDTH, 860, 140))
        untouched("bottom swipe")
    end)

    it("works on library pages that share the file manager's gestures, above the navbar", function()
        package.loaded["apps/reader/readerui"].instance = nil
        package.loaded["apps/filemanager/filemanager"].instance = reader
        local page = { _zen_gesture_manager_dispatch_enabled = true, _zen_navbar_height = 120 }
        uimanager._window_stack[1] = { widget = page }
        untouched("navbar")
        page._zen_navbar_height = 50
        page._zen_home_editing = {}
        untouched("Home edit mode")
        page._zen_home_editing = nil
        send("touch", 20, 900)
        send("pan", 20, 600, "north", 900)
        assert.are.equal(19, powerd.fl_intensity)
    end)
end)
