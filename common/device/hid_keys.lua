-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Button mappings for HID input devices (Bluetooth remotes, gamepads, keyboards).
-- config.hid_keys[address] = { { code, reader = <dispatcher actions>, library = ...,
--     keys = { reader = <key name> }, entries = { library = <launcher entry> }, layout = <gamepad> } }
local Device = require("device")
local UIManager = require("ui/uimanager")
local _ = require("gettext")
local Pads = require("common/device/hid_pads")
local OptionalProvider = require("common/core/optional_provider")
local logger = require("common/core/zen_logger").new("hid_keys")

---@class ZenHidKeys
local M = {
    SCREENS = { "reader", "library" },
    -- Native key names: only handled where the device itself has keys, whichever those are.
    KEYS = {
        { "LPgFwd", _("Page forward") }, { "LPgBack", _("Page back") },
        { "Up", _("Up") }, { "Down", _("Down") }, { "Left", _("Left") }, { "Right", _("Right") },
        { "Press", _("Press") }, { "Back", _("Back") }, { "Menu", _("Menu") },
    },
    -- One-tap choices offered ahead of the full action list: { dispatcher action, value, label }.
    -- No label: the dispatcher's own title, so Zen actions read "ZenOS: …" as everywhere else.
    COMMON = {
        reader = {
            { "page_jmp", 1, _("Next page") }, { "page_jmp", -1, _("Previous page") },
            { "next_chapter", true, _("Next chapter") }, { "prev_chapter", true, _("Previous chapter") },
            { "zen_ui_show_toc", true }, { "zen_ui_show_book_switcher", true },
            { "zen_ui_show_reader_controls", true }, { "zen_ui_show_page_browser", true },
            { "toggle_bookmark", true, _("Toggle bookmark") },
            { "zen_ui_show_home", true },
        },
        library = {
            { "open_previous_document", true, _("Open previous document") },
            { "zen_ui_show_home", true }, { "zen_ui_show_library", true }, { "zen_ui_show_stats", true },
        },
    },
}
for _k, presets in pairs(M.COMMON) do
    presets[#presets + 1] = { "toggle_frontlight", true, _("Toggle frontlight") }
    presets[#presets + 1] = { "night_mode", true, _("Toggle night mode") }
    presets[#presets + 1] = { "full_refresh", true, _("Full screen refresh") }
end
local EV_SYN, EV_KEY, EV_ABS, EV_MSC, MSC_SCAN = 0, 1, 3, 4, 4
local SYN_DROPPED, BTN_TOUCH = 3, 330
local EVIOCGABS = 0x80184540 -- _IOR('E', 0x40 + axis, struct input_absinfo)
local TAP = 0.05 -- of the pad's width or height: a touch that moved less is a tap
-- A d-pad is a hat: an axis at -1, 0 or 1. Each direction reads as the kernel's BTN_DPAD_* key.
local HAT = { [16] = { [-1] = 546, [1] = 547 }, [17] = { [-1] = 544, [1] = 545 } } -- ABS_HAT0X, ABS_HAT0Y
local HAT_FLICKER = 0.1 -- seconds; a Switch Pro's held direction drops to rest and back many times a second
local HAT_CLOCKS = 30 -- seconds; further apart, an event's stamp and our clock are not the same clock
-- axis -> { key = direction last held, down, quiet = a flicker, at = when it came to rest,
--     drawn = when KOReader had drawn what its last press did, false until then }
local hats = {}
local flickers = false -- a connected pad's d-pad does
local EVIOCSMASK = 0x40104593 -- _IOW('E', 0x93, struct input_mask), Linux 4.4
local RESCAN_GAPS = { 2, 3, 7 } -- seconds; a link after power-on can take the whole reconnect window
-- Seconds between looks for a mapped remote, which links by itself whenever it wakes. Kobo tells of no
-- link, so the gap doubles while nothing changes, and WATCH_MAX is the longest a woken remote waits.
local WATCH, WATCH_MAX = 3, 30
local watch_gap = WATCH -- the pending look's, once past RESCAN_GAPS
local paths, addresses = {}, {} -- open HID nodes, oldest first; path -> address candidates, sysfs device
local touch_pads = {} -- the position readers of connected touch remotes, see M._openPad
local own_nodes, own_keys = {}, {} -- the device's other input nodes, read once; the key codes they have
local scanned, remote_down = false, {} -- a scan code leads this report; the device's codes a remote holds down
local active = {} -- code -> binding; the newest connected device wins a clash
local shown = setmetatable({}, { __mode = "v" }) -- code -> what its last press opened; let go once closed
local key_codes = {}
local SPARE = 0x300 -- past KEY_MAX: no kernel sends it, so it can stand for a key the device lacks
local capture, capture_timer, swallow, rescan_timer
local android = Device.isAndroid and Device:isAndroid()
local held = {} -- Android: codes down
local key_mask -- struct input_mask per bitmap, all kept referenced for the ioctl
local WORD_BITS = require("ffi").abi("64bit") and 64 or 32 -- sysfs prints a bitmap in the reader's longs

local function config()
    local Manager = require("config/manager")
    return Manager.get() or Manager.load()
end

local function store()
    local cfg = config()
    cfg.hid_keys = cfg.hid_keys or {}
    return cfg.hid_keys
end

-- Kindle HID Passthrough maps its devices' buttons itself: with it installed, no node is opened or
-- read here. Checked once: it comes and goes with a restart.
local passthrough
local function managed_elsewhere()
    if passthrough == nil then
        passthrough = Device.isKindle and Device:isKindle()
            and OptionalProvider.get("kindle_hid").passthroughInstalled() or false
    end
    return passthrough
end

---@return boolean
function M.supported()
    return Device.input ~= nil and type(Device.input.registerEventAdjustHook) == "function"
        and not managed_elsewhere()
end

---@return "reader"|"library"
function M.screen()
    local ReaderUI = package.loaded["apps/reader/readerui"]
    return ReaderUI and ReaderUI.instance and "reader" or "library"
end

-- KOReader reads evdev nodes itself. Elsewhere (PocketBook's InkView, Android) keys arrive without a
-- device, and opening a node on PocketBook would restart the platform's input loop.
local function evdev()
    local input = Device.input
    return input ~= nil and type(input.open) == "function" and not (input.input and input.input.is_ffi)
        and not managed_elsewhere()
end

function M.refresh()
    active, flickers = {}, false
    local bindings, lists = store(), {}
    if evdev() then
        for _i, path in ipairs(paths) do
            local pad = addresses[path]
            local list = bindings[pad[1]] or bindings[pad[2]]
            lists[#lists + 1] = list
            flickers = flickers or Pads.FLICKERS[pad.layout] or false
            -- A mapping made before the pad was known takes its names too.
            for _j, binding in ipairs(pad.layout and list or {}) do binding.layout = pad.layout end
        end
    else -- no device to tell apart: every mapping applies, in a stable order
        local known = {}
        for address in pairs(bindings) do known[#known + 1] = address end
        table.sort(known)
        for _i, address in ipairs(known) do lists[#lists + 1] = bindings[address] end
    end
    for _i, list in ipairs(lists) do
        for _j, binding in ipairs(list) do active[binding.code] = binding end
    end
end

function M.save()
    require("config/manager").save(config())
    M.refresh()
    if not rescan_timer then M.rescanSoon() end -- a first mapping gives the watch a remote to wait for
end

---@param address string
---@return table[]
function M.list(address)
    return store()[address] or {}
end

-- Whether an open HID node belongs to this address: proof of HID where the stack hides the class.
-- Then its gamepad layout, when it is a known one.
---@param address string
---@return boolean
---@return string?
function M.connected(address)
    address = address:upper()
    local found, layout = false
    for _path, candidates in pairs(addresses) do
        if candidates[1] == address or candidates[2] == address then
            found, layout = true, layout or candidates.layout
        end
    end
    return found, layout
end

-- The device's binding for a code; a new one is stored with its first assignment.
---@param address string
---@param code integer
---@return table
function M.add(address, code)
    local _found, layout = M.connected(address)
    for _i, binding in ipairs(M.list(address)) do
        if binding.code == code then return binding end
    end
    return { code = code, layout = layout }
end

-- "Cross" on a known gamepad, "Volume up" on Android, "Button 304" on anything else.
---@param binding table
---@return string
function M.name(binding)
    return Pads.name(binding.code, android and "android" or binding.layout)
        or require("ffi/util").template(_("Button %1"), binding.code)
end

---@param address string
---@param binding table
function M.remove(address, binding)
    local bindings = store()
    for index, candidate in ipairs(bindings[address] or {}) do
        if candidate == binding then table.remove(bindings[address], index) break end
    end
    if bindings[address] and #bindings[address] == 0 then bindings[address] = nil end
end

-- Drops every mapping of a device.
---@param address string
function M.clear(address)
    store()[address] = nil
end

-- The common action a single-action assignment matches, nil for anything else.
---@param screen string
---@param actions? table
---@return table?
function M.preset(screen, actions)
    if type(actions) ~= "table" or require("dispatcher"):_itemsCount(actions) ~= 1 then return nil end
    for _i, preset in ipairs(M.COMMON[screen]) do
        if actions[preset[1]] == preset[2] then return preset end
    end
end

-- What a binding does on a screen, and its kind: "keys", "common", "actions" or the entry type.
-- nil when unassigned.
---@param binding table
---@param screen string
---@return string?
---@return string?
function M.label(binding, screen)
    local key = binding.keys and binding.keys[screen]
    if key then
        for _i, entry in ipairs(M.KEYS) do
            if entry[1] == key then return entry[2], "keys" end
        end
        return key, "keys"
    end
    local entry = binding.entries and binding.entries[screen]
    if entry then return entry.label, entry.type end
    local actions = binding[screen]
    local Dispatcher = require("dispatcher")
    if type(actions) ~= "table" or Dispatcher:_itemsCount(actions) == 0 then return nil end
    local preset = M.preset(screen, actions)
    return preset and preset[3] or Dispatcher:menuTextFunc(actions), preset and "common" or "actions"
end

local function key_code(name)
    if not key_codes[name] then
        local map, spare = Device.input.event_map, SPARE
        for code, mapped in pairs(map) do
            if mapped == name and type(code) == "number" then
                key_codes[name] = code
                break
            end
        end
        if not key_codes[name] then -- a Kobo has no Back: KOReader is taught the key under a spare code
            while map[spare] do spare = spare + 1 end
            map[spare], key_codes[name] = name, spare
        end
    end
    return key_codes[name]
end

-- A screen holds one assignment: dispatcher "actions", a native key ("keys") or a launcher
-- entry ("entries"). Only a binding that does something stays stored.
---@param address string
---@param binding table
---@param screen string
---@param field "actions"|"keys"|"entries"
---@param value? table|string
function M.assign(address, binding, screen, field, value)
    binding[screen] = field == "actions" and value or nil
    for _i, name in ipairs({ "keys", "entries" }) do
        local slots = binding[name]
        if name == field then
            binding[name] = slots or {}
            binding[name][screen] = value
        elseif slots then
            slots[screen] = nil
            if next(slots) == nil then binding[name] = nil end
        end
    end
    local used = false
    for _i, name in ipairs(M.SCREENS) do used = used or M.label(binding, name) ~= nil end
    local bindings = store()
    for _i, stored in ipairs(bindings[address] or {}) do
        if stored == binding then
            if not used then M.remove(address, binding) end
            return
        end
    end
    if used then
        bindings[address] = bindings[address] or {}
        table.insert(bindings[address], binding)
    end
end

-- Synthetic device events, the device's own battery reports (236) and touch/stylus tool buttons
-- are never remote buttons.
local function ignored(code)
    return code == 0 or code == 236 or code >= 10000 or (code >= 320 and code <= 335)
end

-- Wall time: the clock evdev stamps a node's events with, unless a driver says otherwise.
---@return number
function M._now()
    local time = require("ui/time")
    return time.to_s(time.realtime())
end

-- An unassigned button must not act as one of the device's own keys: Kobo reads KEY_H as its sleep cover.
-- A keyboard's keys are text, and stay.
local function drop_foreign(ev)
    if paths[1] and Device.input.event_map[ev.code] and not (Device.hasKeyboard and Device:hasKeyboard()) then
        ev.code = 0
    end
end

local function root(widget)
    local ReaderUI, FileManager = package.loaded["apps/reader/readerui"], package.loaded["apps/filemanager/filemanager"]
    return widget == (ReaderUI and ReaderUI.instance) or widget == (FileManager and FileManager.instance)
end

-- Whether a widget is up over the reader or the library.
local function up(widget)
    local stack = UIManager._window_stack or {}
    for index = #stack, 1, -1 do
        local found = stack[index].widget
        if found == widget then return true end
        if root(found) then return false end
    end
    return false
end

-- What is open over the reader or the library: the uppermost widget that stays until closed.
-- Not a navbar tab, which is a place to be.
local function overlay()
    local stack = UIManager._window_stack or {}
    local index = #stack
    while index > 0 and (stack[index].widget.toast or stack[index].widget.timeout) do index = index - 1 end
    local widget = index > 0 and stack[index].widget
    if widget and not (root(widget) or widget._zen_navbar_tab_id) then return widget end
end

-- Runs a press. A button's second press closes what its first opened, with anything opened over
-- it since. back: KOReader's Back action only reaches the reader or the library, so here it
-- closes what is open over them.
local function run(code, action, back)
    local widget = shown[code]
    shown[code] = nil
    widget = widget and up(widget) and widget or back and overlay()
    if widget then
        require("common/core/utils").closeWidgetsAbove(widget)
        local handled = widget:handleEvent(require("ui/event"):new("Close")) -- its own way out, as the Back key takes
        -- Still up: it has no such way, or Back took a menu up one level, which is all Back is for.
        if up(widget) and not (back and handled) then UIManager:close(widget) end
        return
    end
    local old = {}
    for _i, window in ipairs(UIManager._window_stack or {}) do old[window.widget] = true end
    action()
    widget = overlay()
    if widget and not old[widget] then shown[code] = widget end
end

-- A touch remote (a scroll ring, Ugreen's LP998) has no keys: each button draws a swipe or a tap on
-- a pretend touchscreen. One event of that stream; a touch that lifted is queued as the button it made.
---@param pad ZenHidTouchPad
---@param kind integer the event's type
---@param code integer
---@param value integer
function M._feed(pad, kind, code, value)
    if kind == EV_ABS then -- an axis that has not moved since the last touch sends nothing
        if code == 0 then pad.x = value elseif code == 1 then pad.y = value end
    elseif kind == EV_SYN then
        if code == SYN_DROPPED then
            pad.down = false -- the kernel dropped what we were too slow to read: this touch is lost
        elseif code == 0 and pad.down then -- a whole report is in; the lift's own may zero the position
            pad.x0, pad.y0 = pad.x0 or pad.x, pad.y0 or pad.y
            pad.x1, pad.y1 = pad.x, pad.y
        end
    elseif kind == EV_KEY and code == BTN_TOUCH and value < 2 then
        if value == 0 and pad.down and pad.x0 then
            local dx, dy = (pad.x1 - pad.x0) / pad.w, (pad.y1 - pad.y0) / pad.h
            local wide, tall = math.abs(dx), math.abs(dy)
            pad.made[#pad.made + 1] = Pads.SWIPE
                + (math.max(wide, tall) < TAP and 4 or wide > tall and (dx < 0 and 2 or 3) or (dy < 0 and 0 or 1))
            if #pad.made > 8 then table.remove(pad.made, 1) end -- lifts that never reached the hook
        end
        pad.down, pad.x0, pad.y0 = value == 1, nil, nil
    end
end

-- The button a touch remote's contact made: nil until it lifts, and for a touch that was lost.
-- KOReader may be several touches behind the remote, so each lift takes the oldest one still waiting.
local function touched(lifted)
    local made
    for _i, pad in ipairs(touch_pads) do
        pad:read()
        if lifted and not made then made = table.remove(pad.made, 1) end
    end
    return made
end

-- Code 0 maps to nothing in event_map, so a neutralised event is dropped.
local function hook(_input, ev)
    -- Input while no remote is open and the watch has slowed: someone is at the device, perhaps waking one.
    if watch_gap > WATCH and not paths[1] then M._hurry(0) end
    local directions = ev.type == EV_ABS and HAT[ev.code]
    if directions then -- back at rest, the axis releases the direction it held
        local hat, key = hats[ev.code] or {}, directions[ev.value]
        hats[ev.code] = hat
        local at = ev.time and ev.time.sec + ev.time.usec / 1e6 -- the kernel's clock: events queue up behind a redraw
        logger.dbg("hat", ev.code, ev.value, at and ("%.3f"):format(at % 1000)) -- KOReader's own event dump is filtered out
        if key then -- the same direction straight back from rest is the hold going on: dropped with its release
            local again = at ~= nil and key == hat.key and hat.at ~= nil
            -- So is one from before the last press was drawn: a flickering pad's rests outlast any fixed gap.
            local undrawn = flickers and (hat.drawn == false
                or hat.drawn and at and hat.drawn > at and hat.drawn - at < HAT_CLOCKS)
            hat.quiet = again and (at - hat.at < HAT_FLICKER or undrawn) or false
            hat.key, hat.down = key, true
            if flickers and not hat.quiet then
                hat.drawn = false
                UIManager:nextTick(function() -- a tick for the press to act, the next comes after its redraw
                    UIManager:nextTick(function() hat.drawn = M._now() end)
                end)
            end
        end
        ev.type, ev.code, ev.value = EV_KEY, hat.down and not hat.quiet and hat.key or 0, key and 1 or 0
        if not key then hat.down, hat.at = false, at end
    end
    if ev.type ~= EV_KEY then
        -- Events carry no source, a report comes whole: HID leads each press and release with a scan code.
        scanned = ev.type == EV_MSC and ev.code == MSC_SCAN or ev.type ~= EV_SYN and scanned
        return
    end
    -- A touch remote's contact, its tool included: KOReader would take them for the screen's or a stylus's.
    if touch_pads[1] and ev.code >= 320 and ev.code <= 335 and (scanned or not own_keys[ev.code]) then
        local made = ev.code == BTN_TOUCH and ev.value < 2 and touched(ev.value == 0)
        if not made then
            ev.code = 0
            return
        end
        ev.code, ev.value = made, 1 -- a press once lifted; nothing is left to release it
    end
    if ignored(ev.code) then return end
    local code, value = ev.code, ev.value
    if own_keys[code] then -- with no scan code it is the device's own key, whatever a remote maps that code to
        local remote = scanned or value == 2 and remote_down[code]
        remote_down[code] = remote and value ~= 0 or nil
        if not remote then return end
    end
    if android then -- a held key repeats as fresh presses there: ours act on the first only
        if value == 1 and held[code] then value = 2 end
        held[code] = value ~= 0 or nil
    end
    if swallow == code then
        -- A fresh press means the release was lost; stop swallowing.
        if value ~= 1 then
            if value == 0 then swallow = nil end
            ev.code = 0
            return
        end
        swallow = nil
    end
    if capture then
        if value ~= 1 then return end
        local done = capture
        M.stopCapture()
        swallow = code
        ev.code = 0
        UIManager:nextTick(function() done(code) end)
        return
    end
    local binding = active[code]
    if not binding then return drop_foreign(ev) end
    local screen = M.screen()
    local key = binding.keys and binding.keys[screen]
    if key then
        ev.code = key_code(key) -- press, repeat and release all follow
        return
    end
    local entry, actions = binding.entries and binding.entries[screen], binding[screen]
    if not entry and (type(actions) ~= "table" or next(actions) == nil) then return drop_foreign(ev) end
    ev.code = 0
    if value ~= 1 then return end
    UIManager:nextTick(function()
        UIManager.event_hook:execute("InputEvent") -- no key reaches KOReader: keep auto-suspend informed
        local ok, err = pcall(run, code, function()
            if entry then return OptionalProvider.get("entry_action")(entry) end
            require("dispatcher"):execute(actions)
        end, not entry and (actions.back or actions.fm_back))
        if not ok then logger.warn("action failed for button", code, tostring(err)) end
    end)
end

-- The next button press calls done(code) once; done(nil) on timeout.
---@param done fun(code: integer?)
---@param seconds? number
function M.capture(done, seconds)
    M.stopCapture()
    capture = done
    capture_timer = function()
        capture, capture_timer = nil, nil
        if not paths[1] and Device.isKindle and Device:isKindle() then
            OptionalProvider.get("bluetooth_kindle").onNoPress() -- no node to bring a press: logs why
        end
        done(nil)
    end
    UIManager:scheduleIn(seconds or 10, capture_timer)
end

function M.stopCapture()
    if capture_timer then UIManager:unschedule(capture_timer) end
    capture, capture_timer = nil, nil
end

local function forget(path)
    for index, open_path in ipairs(paths) do
        if open_path == path then table.remove(paths, index) break end
    end
    local pad = addresses[path] and addresses[path].pad
    for index, open_pad in ipairs(pad and touch_pads or {}) do
        if open_pad == pad then table.remove(touch_pads, index) break end
    end
    if pad then pad:close() end
    addresses[path] = nil
end

-- A node left closed: a rescan passes it by until another device takes its place.
local function leave(path, sysfs)
    forget(path)
    addresses[path] = { sysfs = sysfs }
    M.refresh()
end

-- Fluoride reports the address byte-reversed, BlueZ as is.
---@param path string
---@param uniq string
---@param sysfs string
---@param layout? string
function M._connect(path, uniq, sysfs, layout)
    forget(path)
    paths[#paths + 1] = path
    addresses[path] = {
        uniq, (uniq:gsub("(%x%x):(%x%x):(%x%x):(%x%x):(%x%x):(%x%x)", "%6:%5:%4:%3:%2:%1")),
        sysfs = sysfs, layout = layout,
    }
    M.refresh()
end

-- The sysfs device behind a Bluetooth HID node: uhid (Fluoride, BLE on BlueZ), or the kernel's
-- own HID under the adapter (classic on BlueZ), whose device id starts with bus 0005.
local function hid_device(path)
    local node = type(path) == "string" and path:match("/(event%d+)$")
    local sysfs = node and require("ffi/util").realpath("/sys/class/input/" .. node)
    if sysfs and (sysfs:find("/uhid/", 1, true) or sysfs:find("/0005:%x+:%x+%.%x+/")) then
        return sysfs, node
    end
end

local function attribute(node, name)
    local file = io.open("/sys/class/input/" .. node .. "/device/" .. name)
    local value = file and file:read("*l") or ""
    if file then file:close() end
    return value
end

-- Limits a node to its keys and d-pad. KOReader reads any X/Y axis as a touch position, so a gamepad's
-- sticks would break the touchscreen; masked, the kernel drops them before they wake us.
---@param fd integer
---@return boolean
function M._keysOnly(fd)
    local ffi = require("ffi")
    if not key_mask then
        pcall(ffi.cdef, "int ioctl(int, unsigned long, ...);")
        local function mask(type, ...) -- type 0: the event types themselves
            local codes = ffi.new("uint32_t[?]", select("#", ...), ...)
            return { ffi.new("struct { uint32_t type, codes_size; uint64_t codes_ptr; }[1]",
                { { type, ffi.sizeof(codes), ffi.cast("uintptr_t", codes) } }), codes }
        end
        key_mask = { mask(EV_ABS, 0x30000, 0), mask(0, 0x1B) } -- the two hat axes; EV_SYN, EV_KEY, EV_ABS, EV_MSC
    end
    for _i, entry in ipairs(key_mask) do
        if ffi.C.ioctl(fd, EVIOCSMASK, entry[1]) ~= 0 then return false end
    end
    return true
end

---@class ZenHidTouchPad
---@field x integer the last position
---@field y integer
---@field w integer the axes' ranges
---@field h integer
---@field made integer[] the buttons its lifted touches made, oldest first
---@field down? boolean touching
---@field x0? integer where the touch began, once its first report is in
---@field y0? integer
---@field x1? integer where its last report left it
---@field y1? integer
---@field read fun(self: ZenHidTouchPad) feeds what the node has sent since to M._feed
---@field close fun(self: ZenHidTouchPad)

-- A touch remote's positions, read through a second handle on its node: KOReader's own has them
-- masked out and only wakes us with the contact. It also holds the node for itself, which would
-- starve this handle, so that grab is let go: nothing else reads a remote's node.
---@param path string
---@param fd integer KOReader's handle
---@return ZenHidTouchPad?
function M._openPad(path, fd)
    local ffi = require("ffi")
    if not (pcall(require, "ffi/posix_h") and pcall(require, "ffi/linux_input_h")) then return nil end
    local C = ffi.C
    local own = C.open(path, C.O_NONBLOCK + C.O_CLOEXEC) -- read-only
    if own < 0 then return nil end
    local info, at, span = ffi.new("int32_t[6]"), {}, {} -- struct input_absinfo: value, minimum, maximum, …
    for axis = 0, 1 do
        if C.ioctl(own, EVIOCGABS + axis, info) ~= 0 then
            C.close(own)
            return nil
        end
        at[axis], span[axis] = info[0], math.max(info[2] - info[1], 1)
    end
    C.ioctl(fd, C.EVIOCGRAB, ffi.cast("int", 0))
    local events = ffi.new("struct input_event[32]")
    local pad = { x = at[0], y = at[1], w = span[0], h = span[1], made = {} }
    function pad:read()
        while true do
            local size = tonumber(C.read(own, events, ffi.sizeof(events)))
            if size <= 0 then return end -- nothing more yet, or the node is gone
            for index = 0, size / ffi.sizeof("struct input_event") - 1 do
                M._feed(self, events[index].type, events[index].code, events[index].value)
            end
        end
    end
    function pad:close() C.close(own) end
    return pad
end

-- KOReader only opens keyboards itself; a remote's node is opened here.
-- The uevent beats udev creating the node, so a failed open is retried briefly.
---@param path string
---@param attempt? integer
---@return nil
function M.onInsert(path, attempt)
    local input = Device.input
    local sysfs, node = hid_device(path)
    if not (sysfs and evdev()) then return end
    -- A device that went away leaves its dead fd mapped to the path, and open would be skipped.
    if (input.opened_devices or {})[path] then pcall(input.close, input, path) end
    local ok, err = pcall(input.open, input, path)
    if not ok then
        attempt = attempt or 1
        if attempt < 5 then
            UIManager:scheduleIn(0.5, function() M.onInsert(path, attempt + 1) end)
        else
            logger.warn("could not open", path, tostring(err))
            leave(path, sysfs)
        end
        return
    end
    local fd = (input.opened_devices or {})[path]
    local masked = fd ~= nil and M._keysOnly(fd)
    local axes = tonumber(attribute(node, "capabilities/abs"):match("%x$") or "0", 16) % 4 -- ABS_X, ABS_Y
    -- No mask on this kernel: a node with either axis stays closed.
    if fd and not masked and axes > 0 then
        pcall(input.close, input, path)
        logger.warn("skipped", path, "its axes cannot be masked on this kernel")
        return leave(path, sysfs)
    end
    -- The modalias lists the node's key codes: "…,k130,131,13A,ra0,1,…".
    local keys = "," .. (attribute(node, "modalias"):match("k([%u%d,]*)") or "")
    local layout = Pads.layout(sysfs, function(code) return keys:find((",%X,"):format(code), 1, true) ~= nil end)
    M._connect(path, attribute(node, "uniq"):upper(), sysfs, layout)
    -- BTN_TOUCH with both position axes: a touch remote.
    local pad = masked and axes == 3 and keys:find(",14A,", 1, true) and M._openPad(path, fd) or nil
    if pad then addresses[path].pad, touch_pads[#touch_pads + 1] = pad, pad end
    logger.info("opened", path, masked and "keys only" or "unmasked", "layout=", tostring(layout),
        "touch=", tostring(pad ~= nil))
    if Device.isKindle and Device:isKindle() then
        OptionalProvider.get("bluetooth_kindle").onHidLinked()
    end
end

---@param path string
function M.onRemove(path)
    if not addresses[path] then return end
    local input = Device.input
    if (input.opened_devices or {})[path] then pcall(input.close, input, path) end
    forget(path)
    M.refresh()
    if Device.isKindle and Device:isKindle() then
        OptionalProvider.get("bluetooth_kindle").onHidRemoved()
    end
end

-- Opens HID nodes that appeared and drops the ones that went; true when there were any. A reconnect
-- reuses the node name with a new sysfs device, so that is what tells a stale node from a live one.
local function scan()
    local lfs = require("libs/libkoreader-lfs")
    if not evdev() or lfs.attributes("/sys/class/input", "mode") ~= "directory" then return false end
    local present, changed = {}, false
    for node in lfs.dir("/sys/class/input") do
        local path = "/dev/input/" .. node
        local sysfs = hid_device(path)
        if sysfs then
            present[path] = true
            if not (addresses[path] and addresses[path].sysfs == sysfs) then
                changed = true
                M.onInsert(path)
            end
        elseif node:find("^event%d+$") and not own_nodes[node] then
            own_nodes[node] = true
            -- Its key bitmap: hex words of the reader's long, the highest first. The modalias would
            -- not do: it leaves out every key below KEY_MUTE, and Kobo's sleep cover is KEY_H.
            local bit, words = require("bit"), {}
            for word in attribute(node, "capabilities/key"):gmatch("%x+") do table.insert(words, 1, word) end
            for index, word in ipairs(words) do
                for place = 0, #word - 1 do
                    local digit = tonumber(word:sub(-place - 1, -place - 1), 16)
                    for flag = 0, 3 do
                        if bit.band(digit, bit.lshift(1, flag)) ~= 0 then
                            own_keys[(index - 1) * WORD_BITS + place * 4 + flag] = true
                        end
                    end
                end
            end
        end
    end
    for path in pairs(addresses) do
        if not present[path] then
            changed = true
            M.onRemove(path)
        end
    end
    return changed
end

-- Speeds a slowed watch back up: the next look in `delay` seconds, then from WATCH again.
---@param delay number
function M._hurry(delay)
    if not rescan_timer or watch_gap <= WATCH then return end
    watch_gap = delay
    UIManager:unschedule(rescan_timer)
    UIManager:scheduleIn(delay, rescan_timer)
end

-- The Bluetooth menu looks when it opens: someone is at it.
function M.rescan()
    scan()
    M._hurry(WATCH)
end

-- A mapped remote can still link: Bluetooth is on. settle: read a state nothing has cached yet.
local function awaited(settle)
    if next(store()) == nil then return false end
    local Bluetooth = OptionalProvider.get("bluetooth")
    local state = Bluetooth.getCachedState()
    if state == nil and settle then state = Bluetooth.getState() end
    return state == true
end

-- Kobo reports no hotplug for uhid nodes: look again once a link has had time to come up, then
-- keep watch for as long as a mapped remote can still link.
function M.rescanSoon()
    if not evdev() then return end
    M.stopRescan()
    local attempt = 1
    watch_gap = WATCH
    rescan_timer = function()
        local changed = scan()
        attempt = attempt + 1
        local gap = RESCAN_GAPS[attempt]
        local settle = attempt == #RESCAN_GAPS + 1
        if not gap and awaited(settle) then
            watch_gap = (changed or settle) and WATCH or math.max(WATCH, math.min(watch_gap * 2, WATCH_MAX))
            gap = watch_gap
        end
        if gap then
            UIManager:scheduleIn(gap, rescan_timer)
        else
            rescan_timer, watch_gap = nil, WATCH
        end
    end
    UIManager:scheduleIn(RESCAN_GAPS[1], rescan_timer)
end

-- Going to sleep: the wake-up starts it again.
function M.stopRescan()
    if rescan_timer then UIManager:unschedule(rescan_timer) end
    rescan_timer, watch_gap = nil, WATCH
end

function M.init()
    local input = Device.input
    if not M.supported() or input._zen_hid_keys_hook then return end
    input._zen_hid_keys_hook = true
    input:registerEventAdjustHook(hook)
    scan()
    M.refresh()
    M.rescanSoon() -- Bluetooth may be on already, the remote still asleep
end

return M
