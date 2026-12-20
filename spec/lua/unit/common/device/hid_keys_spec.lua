-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

describe("HID button mappings", function()
    local names = { "device", "ui/uimanager", "config/manager", "dispatcher", "common/core/zen_logger",
        "common/device/hid_keys", "common/device/hid_pads", "apps/reader/readerui", "ffi/util", "libs/libkoreader-lfs",
        "modules/interface/app_launcher/entry_action", "modules/interface/bluetooth/adapters/kindle_hid",
        "modules/interface/bluetooth/bluetooth", "common/core/utils", "common/ui/icons/icon_utils", "common/ui/badges", "ui/event" }
    local originals, Keys, hook, config, ticks, executed, saved, activity, bluetooth

    local function press(code, value)
        local ev = { type = 1, code = code, value = value or 1 }
        hook(nil, ev)
        return ev.code
    end
    local function run_ticks()
        local pending = ticks
        ticks = {}
        for _i, fn in ipairs(pending) do fn() end
    end

    before_each(function()
        originals = {}
        for _i, name in ipairs(names) do originals[name] = package.loaded[name] or false end
        config, ticks, executed, saved, activity = { hid_keys = {} }, {}, {}, 0, {}
        ZenSpec.fake("device", { input = {
            event_map = { [193] = "LPgFwd" },
            registerEventAdjustHook = function(_self, fn) hook = fn end,
            open = function() end, close = function() end,
        } })
        ZenSpec.replace("libs/libkoreader-lfs", { attributes = function() return nil end })
        ZenSpec.fake("ui/uimanager", {
            nextTick = function(_self, fn) ticks[#ticks + 1] = fn end,
            event_hook = { execute = function(_self, name) activity[#activity + 1] = name end },
        })
        ZenSpec.replace("config/manager", {
            get = function() return config end,
            save = function() saved = saved + 1 end,
        })
        ZenSpec.replace("dispatcher", {
            execute = function(_self, actions) executed[#executed + 1] = actions end,
            _itemsCount = function(_self, actions) return next(actions) and 1 or 0 end,
            menuTextFunc = function(_self, actions)
                return actions.zen_ui_show_book_switcher and "ZenOS: Book switcher" or "Next page"
            end,
        })
        ZenSpec.fake("common/core/zen_logger")
        bluetooth = { reads = 0 } -- on: the radio; cached: what the facade last read
        ZenSpec.replace("modules/interface/bluetooth/bluetooth", {
            getCachedState = function() return bluetooth.cached end,
            getState = function()
                bluetooth.reads, bluetooth.cached = bluetooth.reads + 1, bluetooth.on
                return bluetooth.on
            end,
        })
        package.loaded["apps/reader/readerui"] = nil
        ZenSpec.unload("common/device/hid_keys")
        Keys = require("common/device/hid_keys")
        Keys.init()
    end)

    after_each(function()
        for name, module in pairs(originals) do package.loaded[name] = module or nil end
    end)

    it("captures one press, swallows its release, and ignores synthetic, battery and touch codes", function()
        local captured = {}
        Keys.capture(function(code) captured[#captured + 1] = code end)
        assert.are.equal(10040, press(10040))
        assert.are.equal(236, press(236)) -- the device's own KEY_BATTERY
        assert.are.equal(330, press(330))
        assert.are.equal(0, press(304))
        assert.are.equal(0, press(304, 0))
        assert.are.equal(305, press(305))
        run_ticks()
        assert.are.same({ 304 }, captured)
    end)

    it("reads a d-pad's hat axes as direction buttons", function()
        local function hat(code, value, ms)
            local ev = { type = 3, code = code, value = value, time = ms and { sec = 7, usec = ms * 1000 } }
            hook(nil, ev)
            return { ev.type, ev.code, ev.value }
        end
        assert.are.same({ 3, 0, 512 }, hat(0, 512)) -- a touch position is not ours
        assert.are.same({ 1, 546, 1 }, hat(16, -1)) -- left, and its release once the axis is back at rest
        assert.are.same({ 1, 546, 0 }, hat(16, 0))
        assert.are.same({ 1, 0, 0 }, hat(16, 0))
        assert.are.same({ 1, 547, 1 }, hat(16, 1))
        assert.are.same({ 1, 544, 1 }, hat(17, -1)) -- up while right is held
        assert.are.same({ 1, 547, 0 }, hat(16, 0))
        assert.are.same({ 1, 544, 0 }, hat(17, 0))

        -- A Switch Pro flickers a held direction to rest and back: one press, until it stays at rest.
        assert.are.same({ 1, 547, 1 }, hat(16, 1, 0))
        assert.are.same({ 1, 547, 0 }, hat(16, 0, 15))
        assert.are.same({ 1, 0, 1 }, hat(16, 1, 30))
        assert.are.same({ 1, 0, 0 }, hat(16, 0, 45))
        assert.are.same({ 1, 0, 1 }, hat(16, 1, 120))
        assert.are.same({ 1, 0, 0 }, hat(16, 0, 135))
        assert.are.same({ 1, 546, 1 }, hat(16, -1, 150)) -- another direction is a press of its own
        assert.are.same({ 1, 546, 0 }, hat(16, 0, 165))
        assert.are.same({ 1, 546, 1 }, hat(16, -1, 300)) -- as is the same one after a real pause
        assert.are.same({ 1, 546, 0 }, hat(16, 0, 315))

        local captured
        Keys.capture(function(code) captured = code end)
        assert.are.same({ 1, 0, 1 }, hat(17, 1))
        assert.are.same({ 1, 0, 0 }, hat(17, 0)) -- the captured press's release is swallowed
        run_ticks()
        assert.are.equal(545, captured)

        Keys.assign("AA:BB:CC:DD:EE:FF", Keys.add("AA:BB:CC:DD:EE:FF", 545), "library", "keys", "LPgFwd")
        Keys.save()
        Keys._connect("/dev/input/event2", "AA:BB:CC:DD:EE:FF")
        assert.are.same({ 1, 193, 1 }, hat(17, 1))
        assert.are.same({ 1, 193, 0 }, hat(17, 0))
    end)

    it("takes a flickering pad's presses from before the last one was drawn for the same hold", function()
        local function right(value, ms)
            local ev = { type = 3, code = 16, value = value, time = { sec = 7, usec = ms * 1000 } }
            hook(nil, ev)
            return ev.code
        end
        assert.are.same({ 547, 547, 547 }, { right(1, 0), right(0, 20), right(1, 200) }) -- any other pad queues presses
        right(0, 220)

        Keys._connect("/dev/input/event2", "AA:BB:CC:DD:EE:FF", nil, "switch_raw")
        Keys._now = function() return 8.6 end -- when the redraw ended
        assert.are.same({ 547, 547 }, { right(1, 1000), right(0, 1020) })
        assert.are.same({ 0, 0 }, { right(1, 1200), right(0, 1220) }) -- nothing drawn yet
        run_ticks()
        run_ticks()
        assert.are.same({ 0, 0 }, { right(1, 1400), right(0, 1420) }) -- queued behind the redraw
        assert.are.same({ 547, 547 }, { right(1, 1700), right(0, 1720) }) -- pressed with the page on screen
        Keys.onRemove("/dev/input/event2")
        run_ticks()
        run_ticks()
        assert.are.same({ 547, 547, 547 }, { right(1, 2000), right(0, 2020), right(1, 2200) })
    end)

    it("runs a mapping only on its screen and labels it", function()
        local binding = Keys.add("AA:BB:CC:DD:EE:FF", 304)
        assert.are.same({}, config.hid_keys) -- nothing is stored until the button does something
        Keys.assign("AA:BB:CC:DD:EE:FF", binding, "reader", "actions", { page_jmp = 1 })
        Keys.assign("AA:BB:CC:DD:EE:FF", binding, "library", "keys", "LPgFwd")
        assert.are.equal(binding, Keys.add("AA:BB:CC:DD:EE:FF", 304))
        assert.are.equal(1, #config.hid_keys["AA:BB:CC:DD:EE:FF"])
        Keys.save()
        assert.are.equal(1, saved)
        assert.are.equal("Next page", Keys.label(binding, "reader"))
        assert.are.equal("Page forward", Keys.label(binding, "library"))
        -- Common actions carry their own label; anything else falls back to the dispatcher's.
        assert.are.equal("Previous page", Keys.label({ reader = { page_jmp = -1 } }, "reader"))
        assert.are.equal("ZenOS: Book switcher",
            Keys.label({ reader = { zen_ui_show_book_switcher = true } }, "reader"))
        assert.is_truthy(Keys.preset("reader", { zen_ui_show_book_switcher = true }))
        assert.are.equal("Next page", Keys.label({ reader = { page_jmp = 5 } }, "reader"))
        assert.is_nil(Keys.preset("reader", { page_jmp = 5 }))
        assert.is_nil(Keys.preset("library", { page_jmp = 1 }))
        assert.is_nil(Keys.label({ code = 1 }, "reader"))

        -- Not connected: nothing is intercepted.
        assert.are.equal(304, press(304))
        Keys._connect("/dev/input/event2", "FF:EE:DD:CC:BB:AA") -- Fluoride's reversed uniq
        assert.are.equal(193, press(304)) -- library: rewritten to the native key's code
        ZenSpec.replace("apps/reader/readerui", { instance = {} })
        assert.are.equal(0, press(304))
        assert.are.equal(0, press(304, 0))
        run_ticks()
        assert.are.same({ binding.reader }, executed)
        assert.are.same({ "InputEvent" }, activity) -- what auto-suspend counts as the user being there

        Keys.remove("AA:BB:CC:DD:EE:FF", binding)
        Keys.save()
        assert.is_nil(config.hid_keys["AA:BB:CC:DD:EE:FF"])
        assert.are.equal(304, press(304))

        Keys.assign("AA:BB:CC:DD:EE:FF", Keys.add("AA:BB:CC:DD:EE:FF", 304), "reader", "keys", "LPgFwd")
        Keys.assign("AA:BB:CC:DD:EE:FF", Keys.add("AA:BB:CC:DD:EE:FF", 305), "reader", "actions", { page_jmp = 1 })
        Keys.save()
        assert.are.equal(193, press(304))
        Keys.clear("AA:BB:CC:DD:EE:FF") -- a forgotten device's mappings, all at once
        Keys.save()
        assert.is_nil(config.hid_keys["AA:BB:CC:DD:EE:FF"])
        assert.are.equal(304, press(304))
    end)

    it("teaches KOReader a native key the device itself lacks", function()
        local map = require("device").input.event_map
        map[768] = "Eraser" -- taken: the next free code is used
        for index, name in ipairs({ "Back", "Menu", "LPgFwd" }) do
            Keys.assign("AA:BB:CC:DD:EE:FF", Keys.add("AA:BB:CC:DD:EE:FF", 303 + index), "library", "keys", name)
        end
        Keys.save()
        Keys._connect("/dev/input/event2", "AA:BB:CC:DD:EE:FF")
        assert.are.same({ 769, 769, 770, 193 }, { press(304), press(304, 0), press(305), press(306) })
        assert.are.same({ "Back", "Menu" }, { map[769], map[770] })
    end)

    it("keeps one assignment per screen and launches entries", function()
        local launched = {}
        ZenSpec.replace("modules/interface/app_launcher/entry_action", function(entry) launched[#launched + 1] = entry end)
        local address = "AA:BB:CC:DD:EE:FF"
        local binding = Keys.add(address, 304)
        local tag = { type = "tag", tag = "Sci-fi", label = "Sci-fi" }
        Keys.assign(address, binding, "library", "keys", "LPgFwd")
        Keys.assign(address, binding, "reader", "actions", { page_jmp = 1 })
        assert.are.same({ "Page forward", "keys" }, { Keys.label(binding, "library") })
        assert.are.same({ "Next page", "common" }, { Keys.label(binding, "reader") })
        assert.are.same({ "Next page", "actions" }, { Keys.label({ reader = { page_jmp = 5 } }, "reader") })

        Keys.assign(address, binding, "library", "entries", tag)
        assert.is_nil(binding.keys) -- the key it replaced is gone, the other screen untouched
        assert.are.same({ page_jmp = 1 }, binding.reader)
        assert.are.same({ "Sci-fi", "tag" }, { Keys.label(binding, "library") })

        Keys.save()
        Keys._connect("/dev/input/event2", address)
        assert.are.equal(0, press(304))
        assert.are.equal(0, press(304, 0))
        run_ticks()
        assert.are.same({ tag }, launched)
        assert.are.same({}, executed)

        Keys.assign(address, binding, "library", "actions", { zen_ui_show_home = true })
        assert.is_nil(binding.entries)
        -- The dispatcher's "Nothing" leaves an empty table: a button that does nothing is dropped.
        Keys.assign(address, binding, "library", "actions", {})
        assert.is_nil(Keys.label(binding, "library"))
        assert.are.same({ binding }, config.hid_keys[address])
        Keys.assign(address, binding, "reader", "actions", {})
        assert.is_nil(config.hid_keys[address])
        Keys.save()
        assert.are.equal(304, press(304))
    end)

    it("closes on a second press what the first press opened", function()
        local UIManager, reader, opens, closed = require("ui/uimanager"), { name = "reader" }, nil, {}
        local function window_names()
            local list = {}
            for _i, window in ipairs(UIManager._window_stack) do list[#list + 1] = window.widget.name end
            return list
        end
        UIManager._window_stack = { { widget = reader } }
        UIManager.close = function(_self, widget)
            for index, window in ipairs(UIManager._window_stack) do
                if window.widget == widget then table.remove(UIManager._window_stack, index) break end
            end
        end
        ZenSpec.replace("ui/event", { new = function(_self, name) return name end })
        ZenSpec.replace("common/core/utils", { closeWidgetsAbove = function(anchor)
            local stack = UIManager._window_stack
            while stack[#stack].widget ~= anchor do UIManager:close(stack[#stack].widget) end
        end })
        require("dispatcher").execute = function(_self, actions)
            executed[#executed + 1] = actions
            if opens then table.insert(UIManager._window_stack, { widget = opens }) end
        end
        local function widget(fields) -- closes itself on Back, unless it has no such handler
            fields.handleEvent = function(self, event)
                closed[#closed + 1] = event
                if fields.deaf then return false end
                UIManager:close(self)
                return true
            end
            return fields
        end
        local function tap()
            press(304)
            run_ticks()
            return window_names()
        end
        ZenSpec.replace("apps/reader/readerui", { instance = reader })
        Keys.assign("AA:BB:CC:DD:EE:FF", Keys.add("AA:BB:CC:DD:EE:FF", 304), "reader", "actions",
            { zen_ui_show_toc = true })
        Keys.save()
        Keys._connect("/dev/input/event2", "AA:BB:CC:DD:EE:FF")

        opens = widget({ name = "toc" })
        assert.are.same({ "reader", "toc" }, tap())
        assert.are.same({ "reader" }, tap()) -- its own Close, and the action is not run again
        assert.are.same({ 1, 1 }, { #executed, #closed })
        assert.are.same({ "reader", "toc" }, tap())
        UIManager:close(opens) -- closed by hand: the next press opens it afresh
        assert.are.same({ "reader", "toc" }, tap())

        table.insert(UIManager._window_stack, { widget = { name = "dialog" } })
        opens.deaf = true -- no Close handler: closed outright, with what was opened over it
        assert.are.same({ "reader" }, tap())
        assert.are.equal(3, #executed)

        -- What comes and goes by itself, a navbar tab, and an action that opens nothing are run every time.
        for _i, fields in ipairs({ { toast = true }, { timeout = 2 }, { _zen_navbar_tab_id = "stats" }, false }) do
            opens = fields and widget(fields)
            UIManager._window_stack = { { widget = reader } }
            local before = #executed
            tap()
            tap()
            assert.are.equal(before + 2, #executed)
            assert.are.equal(reader, UIManager._window_stack[1].widget)
        end

        -- KOReader's Back never reaches what is open over the reader: here it closes the uppermost,
        -- whichever button opened it. With nothing open it is KOReader's own.
        Keys.assign("AA:BB:CC:DD:EE:FF", Keys.add("AA:BB:CC:DD:EE:FF", 305), "reader", "actions", { back = true })
        Keys.save()
        local function back()
            press(305)
            run_ticks()
            return window_names()
        end
        UIManager._window_stack = { { widget = reader } }
        opens = widget({ name = "toc" })
        tap()
        opens = nil
        table.insert(UIManager._window_stack, { widget = widget({ name = "dialog" }) })
        table.insert(UIManager._window_stack, { widget = { name = "notice", timeout = 2 } })
        local before = #executed
        assert.are.same({ "reader", "toc" }, back())
        assert.are.same({ "reader" }, back())
        assert.are.equal(before, #executed)
        assert.are.same({ "reader" }, back())
        assert.are.same({ back = true }, executed[before + 1])
        local menu = { name = "menu", handleEvent = function() return true end } -- up one level, still open
        table.insert(UIManager._window_stack, { widget = menu })
        assert.are.same({ "reader", "menu" }, back())
        UIManager:close(menu)
        assert.are.equal(before + 1, #executed)
        table.insert(UIManager._window_stack, { widget = widget({ name = "stats", _zen_navbar_tab_id = "stats" }) })
        assert.are.same({ "reader", "stats" }, back()) -- a navbar tab is not closed
        assert.are.equal(before + 2, #executed)

        -- Left under another book's reader, it is not that book's to close.
        opens = widget({ name = "toc" })
        UIManager._window_stack = { { widget = reader } }
        tap()
        local other = { name = "other" }
        package.loaded["apps/reader/readerui"].instance = other
        table.insert(UIManager._window_stack, { widget = other })
        opens = nil
        assert.are.same({ "reader", "toc", "other" }, tap())
    end)

    it("retries opening a hotplugged node until udev has created it, then gives up", function()
        local input, opens, scheduled, missing = require("device").input, 0, {}, 2
        require("ui/uimanager").scheduleIn = function(_self, delay, fn) scheduled[#scheduled + 1] = { delay, fn } end
        ZenSpec.replace("ffi/util", { realpath = function(path)
            return path:find("event2", 1, true) and "/sys/devices/virtual/misc/uhid/0005:045E:0B13.0007/input/input8/event2"
                or "/sys/devices/platform/touch/input/input1/event1"
        end })
        input.open = function()
            opens = opens + 1
            if opens <= missing then error("No such file or directory") end
        end
        local function drain()
            while #scheduled > 0 do
                local entry = table.remove(scheduled, 1)
                assert.are.equal(0.5, entry[1])
                entry[2]()
            end
        end

        Keys.onInsert("/dev/input/event1") -- not a uhid device
        assert.are.equal(0, opens)
        Keys.onInsert("/dev/input/event2")
        assert.are.equal(1, opens)
        drain()
        assert.are.equal(3, opens)

        opens, missing = 0, 99
        Keys.onInsert("/dev/input/event2")
        drain()
        assert.are.equal(5, opens)

        ZenSpec.replace("libs/libkoreader-lfs", {
            attributes = function() return "directory" end,
            dir = function()
                local listed
                return function()
                    if not listed then listed = true; return "event2" end
                end
            end,
        })
        Keys.rescan()
        assert.are.equal(5, opens) -- given up on: left alone until another device takes the node
    end)

    it("opens Bluetooth HID nodes from uhid and the kernel's HID, not USB ones", function()
        local input, opens = require("device").input, {}
        input.open = function(_self, path) opens[#opens + 1] = path end
        ZenSpec.replace("ffi/util", { realpath = function(path)
            local node = path:match("event%d+$")
            return ({
                event2 = "/sys/devices/virtual/misc/uhid/0005:045E:0B13.0007/input/input8/event2",
                event3 = "/sys/devices/platform/soc/serial0/hci0/hci0:11/0005:046D:B342.0003/input/input9/event3",
                event4 = "/sys/devices/platform/soc/usb1/1-1/1-1:1.0/0003:1532:021A.001C/input/input31/event4",
            })[node] or "/sys/devices/platform/touch/input/input1/" .. node
        end })
        for _i, node in ipairs({ "event1", "event2", "event3", "event4" }) do Keys.onInsert("/dev/input/" .. node) end
        assert.are.same({ "/dev/input/event2", "/dev/input/event3" }, opens)
    end)

    it("limits a node to its keys, and skips one whose axes cannot be masked", function()
        local input, masked, closed, caps = require("device").input, {}, {}, "30027" -- a gamepad's sticks
        input.opened_devices = {}
        input.open = function(_self, path) input.opened_devices[path] = 13 end
        input.close = function(_self, path)
            closed[#closed + 1] = path
            input.opened_devices[path] = nil
        end
        ZenSpec.replace("ffi/util", { realpath = function(path)
            return "/sys/devices/virtual/misc/uhid/0005:057E:2009.0007/input/input8/" .. path:match("event%d+$")
        end })
        local real_open = io.open
        local open_stub = stub(io, "open", function(path, ...)
            local value = path:find("/capabilities/abs$") and caps
                or path:find("/device/uniq$") and "aa:bb:cc:dd:ee:ff"
            if value then return { read = function() return value end, close = function() end } end
            return real_open(path, ...)
        end)
        finally(function() open_stub:revert() end)
        assert.is_false(Keys._keysOnly(-1)) -- the real call: a refused ioctl is no mask

        Keys._keysOnly = function(fd)
            masked[#masked + 1] = fd
            return true
        end
        Keys.onInsert("/dev/input/event2")
        assert.are.same({ 13 }, masked)
        assert.is_true(Keys.connected("AA:BB:CC:DD:EE:FF"))

        Keys._keysOnly = function() return false end -- a kernel without event masks
        Keys.onInsert("/dev/input/event2")
        assert.are.same({ "/dev/input/event2", "/dev/input/event2" }, closed) -- the stale fd, then the new one
        assert.is_false(Keys.connected("AA:BB:CC:DD:EE:FF"))

        caps = "3001c" -- no X/Y axis: nothing KOReader would take for a touch
        Keys.onInsert("/dev/input/event2")
        assert.is_true(Keys.connected("AA:BB:CC:DD:EE:FF"))
    end)

    it("names the buttons of a known gamepad, and keeps the names with its mappings", function()
        local input, modalias = require("device").input
        local address, node = "AA:BB:CC:DD:EE:FF", "/dev/input/event2"
        local product = "054C:09CC" -- DualShock 4
        input.opened_devices = {}
        input.open = function(_self, path) input.opened_devices[path] = 13 end
        Keys._keysOnly = function() return true end
        ZenSpec.replace("ffi/util", {
            realpath = function() return "/sys/devices/virtual/misc/uhid/0005:" .. product .. ".0007/input/input8/event2" end,
            template = function(text, value) return (text:gsub("%%1", tostring(value))) end,
        })
        local real_open = io.open
        local open_stub = stub(io, "open", function(path, ...)
            local value = path:find("/device/modalias$") and modalias or path:find("/device/uniq$") and address
            if value then return { read = function() return value end, close = function() end } end
            return real_open(path, ...)
        end)
        finally(function() open_stub:revert() end)
        local function key_names(...)
            Keys.onInsert(node)
            local found = {}
            for _i, code in ipairs({ ... }) do found[#found + 1] = Keys.name(Keys.add(address, code)) end
            return found
        end

        -- hid-generic counts the pad's fourteen buttons up from 304: square comes first.
        modalias = "input:b0005v054Cp09CCe8100-e0,1,3,4,k130,131,132,133,134,135,136,137,138,139,13A,13B,13C,13D,ra0,1,2,5,10,11,mlsfw"
        assert.are.same({ "Square", "Cross", "L1", "Touchpad", "D-pad up", "Button 318" }, key_names(304, 305, 308, 317, 544, 318))
        modalias = "input:b0005v054Cp09CCe8100-e0,1,3,k110,145,14A,ra0,1,2F,35,36,39,mlsfw" -- its touchpad node
        assert.are.same({ "Button 272" }, key_names(272))
        -- A driver that knows the pad reports the kernel's own codes.
        modalias = "input:b0005v054Cp09CCe8100-e0,1,3,4,15,k130,131,133,134,136,137,138,139,13A,13B,13C,13D,13E,ra0,1,2,3,4,5,10,11,mlsfw"
        assert.are.same({ "Cross", "Circle", "Square", "L1", "R3" }, key_names(304, 305, 308, 310, 318))

        -- A mapping remembers its layout once the pad is gone; a d-pad needs none.
        local binding = Keys.add(address, 304)
        Keys.assign(address, binding, "reader", "actions", { page_jmp = 1 })
        assert.are.equal("playstation", config.hid_keys[address][1].layout)
        Keys.onRemove(node)
        assert.are.equal("Cross", Keys.name(Keys.add(address, 304)))
        assert.are.equal("Button 305", Keys.name(Keys.add(address, 305)))
        assert.are.equal("D-pad left", Keys.name({ code = 546 }))

        product = "045E:0B13" -- Xbox Series
        modalias = "input:b0005v045Ep0B13e0517-e0,1,3,4,k9E,130,131,132,133,134,135,136,137,138,139,13A,13B,13C,13D,13E,ra0,1,2,5,9,A,10,11,mlsfw"
        assert.are.same({ "A", "X", "Y", "RB", "Menu", "Button 158" }, key_names(304, 307, 308, 311, 315, 158))
        modalias = "input:b0005v045Ep02E0e0903-e0,1,3,4,k130,131,132,133,134,135,136,137,138,139,ra0,1,2,5,10,11,mlsfw"
        assert.are.same({ "Button 306" }, key_names(306)) -- older firmware: another order, left unnamed

        product = "057E:2009" -- Switch Pro
        config.hid_keys[address] = { { code = 305, reader = { page_jmp = 1 } } } -- mapped before the pad had names
        modalias = "input:b0005v057Ep2009e0001-e0,1,3,4,k130,131,132,133,134,135,136,137,138,139,13A,13B,13C,13D,13E,13F,ra0,1,3,4,10,11,mlsfw"
        assert.are.same({ "B", "A", "Y", "X", "ZR", "Plus", "Capture", "Button 318" },
            key_names(304, 305, 306, 307, 311, 313, 317, 318))
        assert.are.equal("switch_raw", config.hid_keys[address][1].layout)
        product = "2DC8:6100" -- a pad nobody has described
        assert.are.same({ "Button 288", "D-pad down" }, key_names(288, 545))
    end)

    it("reads a touch remote's swipes and taps as buttons, through a second handle on its node", function()
        local device, address, node = require("device"), "AA:BB:CC:DD:EE:FF", "/dev/input/event2"
        local input, real_open_pad = device.input, Keys._openPad
        input.opened_devices = {}
        input.open = function(_self, path) input.opened_devices[path] = 13 end
        Keys._keysOnly = function() return true end
        ZenSpec.replace("libs/libkoreader-lfs", {
            attributes = function() return "directory" end,
            dir = function()
                local list, index = { "event1", "event2" }, 0
                return function()
                    index = index + 1
                    return list[index]
                end
            end,
        })
        ZenSpec.replace("ffi/util", {
            realpath = function(path)
                return path:find("event2", 1, true) and "/sys/devices/virtual/misc/uhid/0005:0E05:0A00.0007/input/input8/event2"
                    or "/sys/devices/platform/touch/input/input1/event1"
            end,
            template = function(text, value) return (text:gsub("%%1", tostring(value))) end,
        })
        local real_open = io.open
        local open_stub = stub(io, "open", function(path, ...)
            -- The remote: a volume key, a finger and its contact, X and Y. The screen has BTN_TOUCH too.
            local value = path:find("event2/device/modalias$") and "input:b0005v0E05p0A00e0001-e0,1,3,4,k73,145,14A,ra0,1,mlsfw"
                or path:find("event2/device/capabilities/abs$") and "3"
                or path:find("event2/device/uniq$") and address
                or path:find("event1/device/capabilities/key$")
                    and (require("ffi").abi("64bit") and "400 0 0 0 0 0" or "400 0 0 0 0 0 0 0 0 0 0")
            if value then return { read = function() return value end, close = function() end } end
            return real_open(path, ...)
        end)
        finally(function() open_stub:revert() end)
        assert.is_nil(real_open_pad("/dev/input/none", -1)) -- the real call: no node, no handle

        local stream, opened, closed = {}, {}, 0
        Keys._openPad = function(path, fd)
            opened[#opened + 1] = { path, fd }
            return {
                x = 500, y = 350, w = 1000, h = 1000, made = {},
                read = function(pad)
                    local pending = stream
                    stream = {}
                    for _i, ev in ipairs(pending) do Keys._feed(pad, ev[1], ev[2], ev[3]) end
                end,
                close = function() closed = closed + 1 end,
            }
        end
        Keys.rescan()
        assert.are.same({ { node, 13 } }, opened)

        -- The remote's own stream: a touch, each report's new position, the lift zeroing it.
        local function touch(...)
            stream[#stream + 1] = { 1, 330, 1 }
            for _i, at in ipairs({ ... }) do
                if at[1] then stream[#stream + 1] = { 3, 0, at[1] } end
                if at[2] then stream[#stream + 1] = { 3, 1, at[2] } end
                stream[#stream + 1] = { 0, 0, 0 }
            end
            for _i, ev in ipairs({ { 1, 330, 0 }, { 3, 0, 0 }, { 3, 1, 0 }, { 0, 0, 0 } }) do stream[#stream + 1] = ev end
        end
        -- What KOReader's handle lets through: the contact, led by its scan code.
        local function contact(value, code)
            hook(nil, { type = 4, code = 4, value = 0xD0042 })
            local ev = { type = 1, code = code or 330, value = value }
            hook(nil, ev)
            hook(nil, { type = 0, code = 0, value = 0 })
            return ev.code, ev.value
        end
        local function button(...)
            touch(...)
            assert.are.equal(0, (contact(1)))
            assert.are.equal(0, (contact(1, 325))) -- its finger is no stylus of the screen's
            return contact(0)
        end
        local UP, DOWN, LEFT, RIGHT, TAP = 896, 897, 898, 899, 900

        assert.are.same({ DOWN, 1 }, { button({ 500, 350 }, { nil, 500 }, { nil, 700 }) }) -- a press, once lifted
        assert.are.equal(UP, (button({ 500, 700 }, { nil, 300 })))
        assert.are.equal(LEFT, (button({ 800, 500 }, { 600, 520 }, { 300, 540 })))
        assert.are.equal(RIGHT, (button({ 300, 500 }, { 700 })))
        assert.are.equal(TAP, (button({ 500, 400 })))
        assert.are.equal(TAP, (button({ 520, 430 }, { 540 }))) -- a finger's wobble is no swipe
        -- A lift that keeps the position: the next touch starts there without an event to say so.
        stream = { { 1, 330, 1 }, { 3, 0, 800 }, { 3, 1, 500 }, { 0, 0, 0 }, { 3, 0, 300 }, { 0, 0, 0 }, { 1, 330, 0 }, { 0, 0, 0 } }
        assert.are.same({ 0, LEFT }, { (contact(1)), (contact(0)) })
        stream = { { 1, 330, 1 }, { 0, 0, 0 }, { 3, 0, 700 }, { 0, 0, 0 }, { 1, 330, 0 }, { 0, 0, 0 } }
        assert.are.same({ 0, RIGHT }, { (contact(1)), (contact(0)) })
        local labels = {}
        for _i, code in ipairs({ UP, DOWN, LEFT, RIGHT, TAP }) do labels[#labels + 1] = Keys.name(Keys.add(address, code)) end
        assert.are.same({ "Swipe up", "Swipe down", "Swipe left", "Swipe right", "Tap" }, labels)

        -- Two swipes made while KOReader was busy: each lift takes its own.
        touch({ 500, 300 }, { nil, 700 })
        touch({ 500, 700 }, { nil, 300 })
        assert.are.same({ 0, DOWN, 0, UP }, { (contact(1)), (contact(0)), (contact(1)), (contact(0)) })
        -- The kernel dropped a touch we were too slow to read: no button, and the next one reads right.
        stream = { { 1, 330, 1 }, { 3, 1, 600 }, { 0, 0, 0 }, { 0, 3, 0 }, { 3, 1, 900 }, { 0, 0, 0 }, { 1, 330, 0 }, { 0, 0, 0 } }
        assert.are.same({ 0, 0 }, { (contact(1)), (contact(0)) })
        assert.are.equal(RIGHT, (button({ 200, 500 }, { 800 })))

        assert.are.equal(330, press(330)) -- no scan code: the screen's own contact
        assert.are.equal(115, (contact(1, 115))) -- the remote's volume key is a key like any other

        local captured
        Keys.capture(function(code) captured = code end)
        assert.are.equal(0, (button({ 500, 300 }, { nil, 700 })))
        run_ticks()
        assert.are.equal(DOWN, captured)
        Keys.assign(address, Keys.add(address, DOWN), "reader", "actions", { page_jmp = 1 })
        Keys.assign(address, Keys.add(address, UP), "reader", "keys", "LPgFwd")
        Keys.save()
        ZenSpec.replace("apps/reader/readerui", { instance = {} })
        assert.are.equal(0, (button({ 500, 300 }, { nil, 700 }))) -- the captured swipe again: no release to wait for
        run_ticks()
        assert.are.same({ { page_jmp = 1 } }, executed)
        assert.are.same({ 193, 1 }, { button({ 500, 700 }, { nil, 300 }) })

        Keys.onRemove(node)
        assert.are.equal(1, closed)
        assert.are.equal(330, (contact(0))) -- no touch remote left: nothing of ours
    end)

    it("has the Kindle log why when a press never came and no remote's node is open", function()
        local device, scheduled, asked, timed_out = require("device"), {}, 0, 0
        require("ui/uimanager").scheduleIn = function(_self, _delay, fn) scheduled[#scheduled + 1] = fn end
        ZenSpec.replace("modules/interface/bluetooth/adapters/kindle", { onNoPress = function() asked = asked + 1 end })
        finally(function() package.loaded["modules/interface/bluetooth/adapters/kindle"] = nil end)
        local function wait()
            Keys.capture(function(code) timed_out = timed_out + (code == nil and 1 or 0) end)
            table.remove(scheduled)()
        end
        wait()
        assert.are.same({ 0, 1 }, { asked, timed_out }) -- not a Kindle
        device.isKindle = function() return true end
        wait()
        assert.are.same({ 1, 2 }, { asked, timed_out })
        Keys._connect("/dev/input/event2", "AA:BB:CC:DD:EE:FF")
        wait()
        assert.are.same({ 1, 3 }, { asked, timed_out }) -- a node is open: the button was just not pressed
    end)

    it("applies every mapping where input arrives without a device", function()
        local input, opens = require("device").input, 0
        input.input = { is_ffi = true }
        input.open = function() opens = opens + 1 end
        Keys.assign("AA:BB:CC:DD:EE:FF", Keys.add("AA:BB:CC:DD:EE:FF", 304), "reader", "actions", { page_jmp = 1 })
        Keys.save()
        Keys.rescan()
        Keys.onInsert("/dev/input/event2")
        assert.are.equal(0, opens)
        ZenSpec.replace("apps/reader/readerui", { instance = {} })
        assert.are.equal(0, press(304))
        assert.is_false(Keys.connected("AA:BB:CC:DD:EE:FF"))
    end)

    it("opens and reads nothing with Kindle HID Passthrough installed, which maps buttons itself", function()
        local device, opens = require("device"), 0
        device.isKindle = function() return true end
        device.input._zen_hid_keys_hook, device.input.open = nil, function() opens = opens + 1 end
        ZenSpec.replace("modules/interface/bluetooth/adapters/kindle_hid", {
            passthroughInstalled = function() return true end,
        })
        ZenSpec.replace("ffi/util", { realpath = function()
            return "/sys/devices/virtual/misc/uhid/0005:045E:0B13.0007/input/input8/event2"
        end })
        ZenSpec.unload("common/device/hid_keys")
        Keys, hook = require("common/device/hid_keys"), nil
        Keys.init()
        Keys.onInsert("/dev/input/event2")
        assert.is_false(Keys.supported())
        assert.is_nil(hook)
        assert.are.equal(0, opens)
    end)

    it("acts once on a key Android repeats as presses, and leaves the repeats of other keys alone", function()
        local device = require("device")
        device.isAndroid = function() return true end
        device.input.input, device.input._zen_hid_keys_hook = { is_ffi = true }, nil
        ZenSpec.unload("common/device/hid_keys")
        Keys = require("common/device/hid_keys")
        Keys.init()
        local captured = {}
        Keys.capture(function(code) captured[#captured + 1] = code end)
        assert.are.same({ 0, 0, 0 }, { press(24), press(24), press(24, 0) }) -- held past the capture
        run_ticks()
        assert.are.same({ 24 }, captured)
        Keys.assign("android", Keys.add("android", 24), "library", "actions", { page_jmp = 1 })
        Keys.save()
        assert.are.same({ 0, 0, 0, 0 }, { press(24), press(24), press(24, 0), press(24) })
        run_ticks()
        assert.are.equal(2, #executed)
        assert.are.same({ 25, 25 }, { press(25), press(25) })
    end)

    it("names Android's keys, which are not the kernel's codes", function()
        local device = require("device")
        device.isAndroid = function() return true end
        ZenSpec.unload("common/device/hid_keys")
        Keys = require("common/device/hid_keys")
        local found = {}
        for _i, code in ipairs({ 24, 93, 23, 96, 107, 29, 54, 7, 16, 131, 142, 73, 304, 545 }) do
            found[#found + 1] = Keys.name(Keys.add("android", code))
        end
        assert.are.same({ "Volume up", "Page down", "OK", "A", "R3", "A", "Z", "0", "9", "F1", "F12", "\\",
            "Button 304", "Button 545" }, found)
    end)

    it("tells a remote's button from the device's own key of the same code by its scan code", function()
        local device = require("device")
        ZenSpec.replace("libs/libkoreader-lfs", {
            attributes = function() return "directory" end,
            dir = function()
                local list, index = { "input0", "event0", "event1" }, 0
                return function()
                    index = index + 1
                    return list[index]
                end
            end,
        })
        ZenSpec.replace("ffi/util", { realpath = function(path)
            return "/sys/devices/platform/keys/input/" .. path:match("[^/]+$")
        end })
        local real_open, reads = io.open, 0
        local open_stub = stub(io, "open", function(path, ...)
            local node = path:match("/(event%d)/device/capabilities/key$")
            if not node then return real_open(path, ...) end
            reads = reads + 1
            -- KEY_H (35) and KEY_POWER (116), then a touchscreen's BTN_TOUCH (330), as sysfs prints
            -- them: in words of the reader's long. A modalias would list neither of the first two.
            local wide = require("ffi").abi("64bit")
            local keys = node == "event0" and (wide and "10000000000000 800000000" or "100000 0 8 0")
                or (wide and "400 0 0 0 0 0" or "400 0 0 0 0 0 0 0 0 0 0")
            return { read = function() return keys end, close = function() end }
        end)
        finally(function() open_stub:revert() end)
        Keys.rescan()
        Keys.rescan()
        assert.are.equal(2, reads) -- each of the device's nodes is read once
        local map = device.input.event_map
        map[35], map[36], map[116] = "SleepCover", "J", "Power"

        local function remote(code, value) -- hid-input leads each press and release with a scan code
            hook(nil, { type = 4, code = 4, value = 0x70000 + code })
            local sent = press(code, value)
            hook(nil, { type = 0, code = 0, value = 0 })
            return sent
        end

        assert.are.equal(36, press(36)) -- no remote linked: only the device can have sent it
        Keys._connect("/dev/input/event3", "AA:BB:CC:DD:EE:FF", "sysfs")
        assert.are.equal(0, press(36)) -- none of the device's nodes has it: the remote's
        assert.are.same({ 0, 0 }, { remote(35), remote(35, 0) }) -- KEY_H is Kobo's sleep cover
        assert.are.same({ 0, 0 }, { remote(116), remote(116, 0) })
        assert.are.same({ 35, 35, 116 }, { press(35), press(35, 0), press(116) }) -- the cover and power key themselves
        assert.are.equal(304, press(304)) -- nothing the device would act on

        local binding = Keys.add("AA:BB:CC:DD:EE:FF", 35)
        Keys.assign("AA:BB:CC:DD:EE:FF", binding, "reader", "actions", { page_jmp = -1 })
        Keys.save()
        assert.are.equal(0, remote(35)) -- mapped in the reader only: nothing in the library either
        run_ticks()
        assert.are.same({}, executed)
        ZenSpec.replace("apps/reader/readerui", { instance = {} })
        assert.are.same({ 0, 0, 0 }, { remote(35), press(35, 2), remote(35, 0) }) -- a repeat has no scan code
        assert.are.same({ 35, 35 }, { press(35), press(35, 0) }) -- the cover closes: not the remote's page turn
        run_ticks()
        assert.are.equal(1, #executed)

        device.hasKeyboard = function() return true end -- a keyboard's keys are text
        assert.are.equal(36, press(36))
    end)

    it("rescans for reconnected and vanished remotes", function()
        local input, opens, nodes, scheduled = require("device").input, 0, { event2 = "a" }, {}
        input.open = function() opens = opens + 1 end
        require("ui/uimanager").scheduleIn = function(_self, delay, fn) scheduled[#scheduled + 1] = { delay, fn } end
        ZenSpec.replace("libs/libkoreader-lfs", {
            attributes = function() return "directory" end,
            dir = function()
                local list = {}
                for node in pairs(nodes) do list[#list + 1] = node end
                local index = 0
                return function()
                    index = index + 1
                    return list[index]
                end
            end,
        })
        ZenSpec.replace("ffi/util", { realpath = function(path)
            local node = path:match("event%d+$")
            return nodes[node] and "/sys/devices/virtual/misc/uhid/0005:045E:0B13." .. nodes[node] .. "/input/" .. node
        end })
        local real_open = io.open
        local open_stub = stub(io, "open", function(path, ...)
            if path:find("/device/uniq$") then return { read = function() return "aa:bb:cc:dd:ee:ff" end, close = function() end } end
            return real_open(path, ...)
        end)
        finally(function() open_stub:revert() end)
        Keys.assign("AA:BB:CC:DD:EE:FF", Keys.add("AA:BB:CC:DD:EE:FF", 304), "library", "actions", { page_jmp = 1 })

        Keys.rescanSoon()
        local delays = {}
        while #scheduled > 0 do
            local entry = table.remove(scheduled, 1)
            delays[#delays + 1] = entry[1]
            entry[2]()
        end
        assert.are.same({ 2, 3, 7 }, delays)
        assert.are.equal(1, opens) -- an unchanged node is left alone
        assert.is_true(Keys.connected("AA:BB:CC:DD:EE:FF"))
        assert.are.equal(0, press(304))

        nodes.event2 = "b" -- same node name, new device
        Keys.rescan()
        assert.are.equal(2, opens)
        nodes.event2 = nil
        Keys.rescan()
        assert.is_false(Keys.connected("AA:BB:CC:DD:EE:FF"))
        assert.are.equal(304, press(304))

        -- No hotplug tells of a remote that links by itself: with Bluetooth on, a mapped one is watched for.
        local function tick()
            table.remove(scheduled, 1)[2]()
            return scheduled[1] and scheduled[1][1]
        end
        bluetooth = { reads = 0, on = true }
        Keys.rescanSoon()
        assert.are.same({ 3, 7, 3, 6 }, { tick(), tick(), tick(), tick() }) -- the watch slows down while nothing changes
        assert.are.equal(1, bluetooth.reads) -- an unknown state is read once, as the watch begins
        nodes.event2 = "c"
        assert.are.equal(3, tick())
        assert.are.equal(0, press(304))
        require("ui/uimanager").unschedule = function() scheduled = {} end
        Keys.stopRescan() -- going to sleep
        assert.are.equal(0, #scheduled)
        Keys.rescanSoon()
        bluetooth.cached = false
        assert.are.same({ 3, 7 }, { tick(), tick() })
        assert.is_nil(tick()) -- Bluetooth off: nothing left to wait for
        bluetooth.cached = true
        Keys.clear("AA:BB:CC:DD:EE:FF")
        Keys.rescanSoon()
        assert.are.same({ 3, 7 }, { tick(), tick() })
        assert.is_nil(tick()) -- nor with no button mapped
    end)

    it("backs the remote watch off to a cap and looks again soon when someone is at the device", function()
        local now, queue, scans = 0, {}, 0
        local UIManager = require("ui/uimanager")
        UIManager.scheduleIn = function(_self, delay, fn) queue[#queue + 1] = { at = now + delay, fn = fn } end
        UIManager.unschedule = function(_self, fn)
            for index = #queue, 1, -1 do
                if queue[index].fn == fn then table.remove(queue, index) end
            end
        end
        -- Fake clock: runs the next due look, returns the gap until the one after it.
        local function look()
            table.sort(queue, function(a, b) return a.at < b.at end)
            local task = table.remove(queue, 1)
            now = task.at
            task.fn()
            return queue[1] and queue[1].at - now
        end
        local nodes = {}
        ZenSpec.replace("libs/libkoreader-lfs", {
            attributes = function() return "directory" end,
            dir = function()
                scans = scans + 1
                return next, nodes, nil
            end,
        })
        ZenSpec.replace("ffi/util", { realpath = function() return nil end })
        Keys.assign("AA:BB:CC:DD:EE:FF", Keys.add("AA:BB:CC:DD:EE:FF", 304), "library", "actions", { page_jmp = 1 })
        bluetooth = { reads = 0, on = true, cached = true }

        Keys.rescanSoon()
        local gaps = {}
        for index = 1, 9 do gaps[index] = look() end
        assert.are.same({ 3, 7, 3, 6, 12, 24, 30, 30, 30 }, gaps)

        -- A key or a touch: the next look is now, then the watch speeds back up.
        now = now + 5
        press(0x74)
        assert.are.equal(now, queue[1].at)
        assert.are.equal(3, look())
        local pending = queue[1].at
        press(0x74) -- already fast: nothing moves
        assert.are.equal(pending, queue[1].at)
        assert.are.same({ 6, 12 }, { look(), look() })

        -- The Bluetooth menu's look: the next one comes WATCH later.
        local before = scans
        Keys.rescan()
        assert.are.equal(before + 1, scans)
        assert.are.equal(now + 3, queue[1].at)

        -- Bluetooth turning on, or a wake-up: rescanSoon starts over.
        assert.are.same({ 6, 12 }, { look(), look() })
        Keys.rescanSoon()
        assert.are.same({ 3, 7, 3, 6 }, { look(), look(), look(), look() })
        Keys.stopRescan() -- going to sleep
        assert.are.equal(0, #queue)
    end)
end)
