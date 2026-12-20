-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

local State = require("common/core/state")
describe("standalone page gestures", function()
    local original_guard
    local original_modules
    local UIManager
    local FileManager

    local module_names = {
        "apps/filemanager/filemanager",
        "common/core/clock_timer",
        "common/ui/background",
        "common/ui/widget_resources",
        "modules/library/pages/standalone_page",
        "ui/geometry",
        "ui/uimanager",
        "ui/widget/menu",
        "ui/widget/titlebar",
    }

    before_each(function()
        original_guard = State.broadcast_guard_patched
        original_modules = {}
        for _i, name in ipairs(module_names) do
            original_modules[name] = package.loaded[name]
        end

        State.broadcast_guard_patched = nil
        UIManager = {
            broadcastEvent = function() end,
        }
        FileManager = {}
        ZenSpec.replace("apps/filemanager/filemanager", FileManager)
        ZenSpec.replace("common/core/clock_timer", { bind = function() end })
        ZenSpec.replace("common/ui/background", {})
        ZenSpec.replace("common/ui/widget_resources", {
            free = function(widget) if widget and widget.free then widget:free() end end,
            replaceChild = function(group, index, child) group[index] = child end,
        })
        ZenSpec.replace("ui/geometry", {})
        ZenSpec.replace("ui/uimanager", UIManager)
        ZenSpec.replace("ui/widget/menu", {})
        ZenSpec.replace("ui/widget/titlebar", {})
    end)

    after_each(function()
        State.broadcast_guard_patched = original_guard
        for _i, name in ipairs(module_names) do
            package.loaded[name] = original_modules[name]
        end
    end)

    local function zone(id, ges_name, calls)
        return {
            def = { id = id },
            gs_range = {
                match = function(_self, ges)
                    return ges.ges == ges_name
                end,
            },
            handler = function()
                calls[#calls + 1] = id
                return true
            end,
        }
    end

    it("keeps fullscreen pages out of Bluetooth popup dismissal while allowing Back", function()
        local Menu = {
            onTapCloseAllMenus = function() error("popup tap-close handler called") end,
            onClose = function(self)
                self.close_callback()
                return true
            end,
        }
        function Menu:new(opts)
            return setmetatable(opts, { __index = self })
        end
        ZenSpec.replace("ui/widget/menu", Menu)
        local StandalonePage = require("modules/library/pages/standalone_page")

        for _i, name in ipairs({ "home", "authors", "authors_detail", "stats", "to_be_read" }) do
            local menu = StandalonePage.create_menu{ name = name }
            -- kobo.koplugin checks these fields before dispatching a remote action.
            assert.is_falsy(menu.dismissable or menu.onTapClose
                or menu.onTapCloseAllMenus or menu.onTapCloseMenu)
            local closed = false
            menu.close_callback = function() closed = true end
            assert.is_true(menu:onClose())
            assert.is_true(closed)
        end
    end)

    it("shows a supplied label in a standalone status row", function()
        local received_label
        local title_group = { {}, {} }
        title_group.resetLayout = function() end
        FileManager.instance = {}
        local menu = { title_bar = { title_group = title_group } }
        local StandalonePage = require("modules/library/pages/standalone_page")

        StandalonePage.apply_status_row(menu, {
            label = "Kindle Library",
            createStatusRow = function(_path, _file_manager, label)
                received_label = label
                return { label = label }
            end,
        })

        assert.are.equal("Kindle Library", received_label)
        assert.are.equal("Kindle Library", title_group[2].label)
    end)

    it("repaints only changed standalone status items on minute ticks", function()
        local bound, repaints, freed, value = nil, {}, 0, "old"
        package.loaded["common/core/clock_timer"].bind = function(_menu, callback)
            bound = callback
        end
        package.loaded["ui/geometry"].new = function(_self, region) return region end
        local title_group = { {}, {} }
        title_group.resetLayout = function() end
        local menu = { title_bar = { title_group = title_group } }
        local function build_row()
            return {
                value = value,
                dimen = { x = 10, y = 20, w = 100, h = 10 },
                getSize = function() return { w = 100, h = 10 } end,
                free = function() freed = freed + 1 end,
            }
        end
        require("modules/library/pages/standalone_page").apply_status_row(menu, {
            createStatusRow = build_row,
            statusRowRefreshRegions = function(previous, current)
                return previous.value == current.value and {}
                    or { { x = 25, y = 0, w = 10, h = 10 } }
            end,
            repaintTitleBar = function(_tb, regions) repaints[#repaints + 1] = regions end,
        })
        UIManager._window_stack = { { widget = menu } }
        value = "new"
        bound(menu)
        assert.are.same({ { { x = 35, y = 20, w = 10, h = 10 } } }, repaints)
        assert.are.equal("new", title_group[2].value)
        bound(menu)
        assert.are.equal(1, #repaints)
        assert.are.equal(1, freed)
    end)

    it("gives every Gesture Manager family priority over page handlers", function()
        local StandalonePage = require("modules/library/pages/standalone_page")
        local page_calls = 0
        local gesture_calls = {}
        local menu = {
            handleEvent = function()
                page_calls = page_calls + 1
                return true
            end,
        }
        FileManager.instance = {
            _ordered_touch_zones = {},
        }
        StandalonePage.enable_gesture_manager_dispatch(menu)

        local cases = {
            { "tap_top_left_corner", "tap" },
            { "hold_top_right_corner", "hold" },
            { "double_tap_bottom_left_corner", "double_tap" },
            { "one_finger_swipe_left_edge_down", "swipe" },
            { "short_diagonal_swipe", "swipe" },
            { "two_finger_tap_top_left_corner", "two_finger_tap" },
            { "two_finger_swipe_south", "two_finger_swipe" },
            { "spread_gesture", "spread" },
            { "pinch_gesture", "pinch" },
            { "rotate_cw", "rotate" },
            { "multiswipe", "multiswipe" },
        }
        for _i, case in ipairs(cases) do
            FileManager.instance._ordered_touch_zones = {
                zone(case[1], case[2], gesture_calls),
            }
            assert.is_true(menu:handleEvent({
                handler = "onGesture",
                args = { { ges = case[2], direction = "south" } },
            }))
        end

        assert.are.equal(0, page_calls)
        assert.are.same({
            "tap_top_left_corner",
            "hold_top_right_corner",
            "double_tap_bottom_left_corner",
            "one_finger_swipe_left_edge_down",
            "short_diagonal_swipe",
            "two_finger_tap_top_left_corner",
            "two_finger_swipe_south",
            "spread_gesture",
            "pinch_gesture",
            "rotate_cw",
            "multiswipe",
        }, gesture_calls)
    end)

    it("gives the standalone navbar priority inside its screen band", function()
        local StandalonePage = require("modules/library/pages/standalone_page")
        local page_calls = 0
        local gesture_calls = {}
        local menu = {
            dimen = { h = 1000 },
            _zen_navbar_height = 100,
            handleEvent = function()
                page_calls = page_calls + 1
                return true
            end,
        }
        FileManager.instance = {
            _ordered_touch_zones = {
                zone("tap_bottom_right_corner", "tap", gesture_calls),
            },
        }
        StandalonePage.enable_gesture_manager_dispatch(menu)

        assert.is_true(menu:handleEvent({
            handler = "onGesture",
            args = { { ges = "tap", pos = { y = 950 } } },
        }))
        assert.are.equal(1, page_calls)
        assert.are.same({}, gesture_calls)

        assert.is_true(menu:handleEvent({
            handler = "onGesture",
            args = { { ges = "tap", pos = { y = 800 } } },
        }))
        assert.are.equal(1, page_calls)
        assert.are.same({ "tap_bottom_right_corner" }, gesture_calls)
    end)

    it("gives standalone pagination priority over Gesture Manager taps", function()
        local StandalonePage = require("modules/library/pages/standalone_page")
        local page_calls = 0
        local gesture_calls = {}
        local page_zone = zone("zen_pn_left_tap", "tap", {})
        local menu = {
            _zen_page_number_zones = { page_zone.def },
            _zones = { zen_pn_left_tap = page_zone },
            handleEvent = function()
                page_calls = page_calls + 1
                return true
            end,
        }
        FileManager.instance = {
            _ordered_touch_zones = {
                zone("tap_bottom_left_corner", "tap", gesture_calls),
            },
        }
        StandalonePage.enable_gesture_manager_dispatch(menu)

        assert.is_true(menu:handleEvent({
            handler = "onGesture",
            args = { { ges = "tap" } },
        }))
        assert.are.equal(1, page_calls)
        assert.are.same({}, gesture_calls)
    end)

    it("keeps Home page swipes local without suppressing diagonals", function()
        local StandalonePage = require("modules/library/pages/standalone_page")
        local swipes = {}
        local menu = {
            _zen_block_fm_horizontal_swipe = true,
            handleEvent = function(self, event)
                return self:onSwipe(nil, event.args[1])
            end,
            onSwipe = function(_self, _arg, ges)
                swipes[#swipes + 1] = ges.direction
                return true
            end,
        }
        FileManager.instance = { _ordered_touch_zones = {} }
        StandalonePage.enable_filemanager_dispatch(menu)

        assert.is_true(menu:handleEvent({
            handler = "onGesture",
            args = { { ges = "swipe", direction = "west" } },
        }))
        assert.are.same({}, swipes)

        assert.is_true(menu:handleEvent({
            handler = "onGesture",
            args = { { ges = "swipe", direction = "southeast" } },
        }))
        assert.are.same({ "southeast" }, swipes)
    end)

    it("forwards unhandled dispatcher actions to the File Manager", function()
        local StandalonePage = require("modules/library/pages/standalone_page")
        local calls = 0
        local menu = { handleEvent = function() return false end }
        FileManager.instance = {
            handleEvent = function(_self, event)
                if event.handler == "onToggleZenMode" then
                    calls = calls + 1
                    return true
                end
            end,
        }
        StandalonePage.enable_filemanager_dispatch(menu)

        assert.is_true(menu:handleEvent({ handler = "onToggleZenMode" }))
        assert.are.equal(1, calls)
    end)

    it("honors the touch-input filter for forwarded gestures", function()
        local StandalonePage = require("modules/library/pages/standalone_page")
        local gesture_calls = {}
        local menu = { handleEvent = function() return false end }
        FileManager.instance = {
            _ordered_touch_zones = {
                zone("short_diagonal_swipe", "swipe", gesture_calls),
            },
            isGestureAlwaysActive = function(self)
                return self.allow_gesture == true
            end,
        }
        StandalonePage.enable_gesture_manager_dispatch(menu)
        UIManager._input_gestures_disabled = true
        local event = {
            handler = "onGesture",
            args = { { ges = "swipe", direction = "southeast" } },
        }

        assert.is_false(menu:handleEvent(event))
        assert.are.same({}, gesture_calls)

        FileManager.instance.allow_gesture = true
        assert.is_true(menu:handleEvent(event))
        assert.are.same({ "short_diagonal_swipe" }, gesture_calls)
    end)
end)
