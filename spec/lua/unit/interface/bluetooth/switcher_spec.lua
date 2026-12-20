-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

describe("Bluetooth switcher", function()
    local originals, menu, shown, scheduled, events, adapter, state, changed, conflict, decline
    local paired = "11:22:33:44:55:66"
    local available = "AA:BB:CC:DD:EE:FF"

    before_each(function()
        originals = {}
        for _i, name in ipairs({
            "device", "modules/interface/bluetooth/bluetooth", "modules/interface/bluetooth/adapters/kindle",
            "modules/interface/bluetooth/adapters/kobo", "modules/interface/bluetooth/adapters/pocketbook",
            "ui/uimanager", "ui/event", "ui/widget/menu", "ui/widget/buttondialog",
            "ui/widget/confirmbox", "ui/widget/infomessage", "common/ui/icon_menu_item",
            "ui/size",
            "common/ui/zen_settings_titlebar", "common/ui/icons/inline_icon_map", "common/core/utils", "common/ui/icons/icon_utils", "common/ui/badges",
            "common/core/plugin_root", "ffi/util", "gettext", "modules/interface/bluetooth/switcher",
            "common/device/hid_keys", "modules/interface/bluetooth/keys", "modules/settings/page",
            "common/core/zen_logger",
        }) do originals[name] = package.loaded[name] or false end
        shown, scheduled, events, changed = {}, {}, {}, 0
        menu, conflict, decline = nil, false, nil
        state = true
        adapter = { scanned = 0, closed = false }
        local devices = {
            { address = available, name = "Headphones", paired = false, connected = false, rssi = -45 },
            { address = paired, name = "Page turner", paired = true, connected = false, rssi = -80 },
            { address = "00:11:22:33:44:55", name = "Speaker", paired = true,
                connected = true, rssi = -90 },
        }
        adapter.getDeviceList = function() return devices end
        adapter.scan = function(done) adapter.scanned = adapter.scanned + 1; adapter.scan_done = done end
        adapter.close = function() adapter.closed = true end
        for _i, action in ipairs({ "pair", "connect", "disconnect", "forget" }) do
            adapter[action] = function(device, done)
                adapter.last_action = action
                if action == "pair" then device.paired = true end
                if action == "connect" then device.connected = true end
                if action == "disconnect" then device.connected = false end
                if action == "forget" then device.paired = false end
                done(true)
            end
        end
        ZenSpec.fake("device", { isKindle = function() return true end })
        ZenSpec.replace("modules/interface/bluetooth/bluetooth", {
            isEnabled = function() return state end,
            getCachedState = function() return state end,
            setEnabled = function(enabled, done)
                if not enabled then require("modules/interface/bluetooth/switcher").cancelScan() end
                state = enabled
                done(true)
                return true
            end,
        })
        ZenSpec.replace("modules/interface/bluetooth/adapters/kindle", {
            isSupported = function() return true end, new = function() return adapter end,
            conflict = function() return conflict end,
            resolveConflict = function(proceed) decline = proceed end,
        })
        ZenSpec.replace("modules/interface/bluetooth/adapters/kobo", { isSupported = function() return false end })
        ZenSpec.replace("modules/interface/bluetooth/adapters/pocketbook", { isSupported = function() return false end })
        ZenSpec.fake("ui/uimanager", {
            show = function(_self, widget) shown[#shown + 1] = widget end,
            tickAfterNext = function(_self, callback) callback() end,
            broadcastEvent = function(_self, event) events[#events + 1] = event end,
            scheduleIn = function(_self, delay, callback)
                scheduled[#scheduled + 1] = { delay = delay, callback = callback }
            end,
        })
        ZenSpec.replace("ui/event", { new = function(_self, name) return { name = name } end })
        ZenSpec.replace("ui/widget/menu", { new = function(_self, spec)
            menu = spec
            spec.switchItemTable = function(self, _title, rows) self.item_table = rows end
            spec.onMenuChoice = function(_menu, row) row.callback() end
            spec.onClose = function(self) self.close_callback(); return true end
            return spec
        end })
        ZenSpec.replace("ui/widget/buttondialog", { new = function(_self, spec) return spec end })
        ZenSpec.replace("ui/widget/confirmbox", { new = function(_self, spec) return spec end })
        ZenSpec.replace("ui/widget/infomessage", { new = function(_self, spec) return spec end })
        ZenSpec.replace("ui/size", { padding = { large = 12, default = 8 } })
        ZenSpec.replace("common/ui/icon_menu_item", {
            installMenuPatch = function() end, getSettingsFontSize = function() return 18 end,
            SETTINGS_CARET_SIZE = 16,
        })
        ZenSpec.replace("common/ui/zen_settings_titlebar", { new = function(_self, spec)
            spec.root_icon = {}
            spec.clearStatusRefresh = function() end
            spec.clear = function() end
            spec.init = function() end
            return spec
        end })
        ZenSpec.replace("common/ui/icons/inline_icon_map", {
            details = "i", wifi_off = "x", connect = "+", delete = "d", bluetooth_on = "b",
        })
        ZenSpec.replace("common/ui/icons/icon_utils", { resolveIcon = function(_path, name)
            return "/icons/zen/selected/" .. name .. ".svg"
        end, resolveLocalIcon = function(_path, name)
            return name .. ".svg"
        end,
        })
        ZenSpec.replace("common/core/plugin_root", "/tmp/zen-ui")
        ZenSpec.replace("ffi/util", { template = function(text, value)
            return text:gsub("%%1", tostring(value))
        end })
        ZenSpec.fake("gettext")
        ZenSpec.unload("modules/interface/bluetooth/switcher")
    end)

    after_each(function()
        for name, module in pairs(originals) do package.loaded[name] = module or nil end
    end)

    it("offers a conflicting Bluetooth stack's removal before the page, which opens if declined", function()
        conflict = true
        assert.is_true(require("modules/interface/bluetooth/switcher").open(nil, true, {}))
        assert.is_nil(menu)
        assert.are.equal(0, adapter.scanned)
        decline()
        assert.are.equal("bluetooth_switcher", menu.name)
        assert.are.equal(1, adapter.scanned)
    end)

    it("sorts devices, pairs and connects, and cleans up discovery", function()
        local Switcher = require("modules/interface/bluetooth/switcher")
        assert.is_true(Switcher.open(function() changed = changed + 1 end, true, {}))
        assert.are.equal("bluetooth_switcher", menu.name)
        assert.is_true(menu.custom_title_bar.back_visible)
        assert.is_false(menu.custom_title_bar.close_visible)
        assert.are.equal(8, menu.items_per_page)
        assert.are.equal(1, adapter.scanned)
        assert.are.same({ "Speaker", "Page turner", "Headphones" },
            { menu.item_table[1].text, menu.item_table[2].text, menu.item_table[3].text })
        assert.are.equal("Connected · -90 dBm", menu.item_table[1]._zen_settings_breadcrumb)
        assert.are.equal("/icons/zen/selected/app_menu.svg", menu.item_table[1]._zen_caret_icon)

        menu.item_table[3].callback()
        assert.are.equal("connect", adapter.last_action)
        assert.are.equal(2, changed)
        assert.are.equal("BluetoothStateChanged", events[1].name)

        menu:onMenuHold(menu.item_table[1])
        local actions = shown[#shown]
        assert.is_truthy(actions.buttons[2][1].text:find("Disconnect", 1, true))
        actions.buttons[2][1].callback()
        assert.are.equal("disconnect", adapter.last_action)

        menu:onClose()
        assert.is_true(adapter.closed)
        adapter.scan_done(true)
        assert.are.equal(3, changed)
    end)

    it("leaves out unpaired devices that never announced a name, and logs what is known of them", function()
        local lines = {}
        ZenSpec.replace("common/core/zen_logger", { new = function()
            return { info = function(...)
                local parts = { ... }
                for index, part in ipairs(parts) do parts[index] = tostring(part) end
                lines[#lines + 1] = table.concat(parts, " ")
            end }
        end })
        local stranger, remote, bonded = "C0:00:00:00:00:01", "C0:00:00:00:00:02", "C0:00:00:00:00:03"
        adapter.getDeviceList = function()
            return {
                { address = stranger, name = stranger, le = true, rssi = -70,
                    props = { RSSI = -70, AddressType = "random" } },
                { address = remote, name = remote, hid = true }, -- an input device is worth pairing unnamed
                { address = bonded, name = bonded, paired = true },
                { address = available, name = "Headphones" },
            }
        end
        require("modules/interface/bluetooth/switcher").open()
        assert.are.same({}, lines) -- only a finished scan is logged
        adapter.scan_done(true)
        local listed = {}
        for _i, row in ipairs(menu.item_table) do listed[#listed + 1] = row.text end
        assert.are.same({ bonded, remote, "Headphones" }, listed)
        assert.are.equal("Available · HID", menu.item_table[2]._zen_settings_breadcrumb) -- no transport claimed
        assert.are.same({
            "scan result listed= 3 unnamed hidden= 1",
            "unnamed device address= " .. stranger .. " type= BTLE rssi= -70 properties= AddressType=random RSSI=-70",
        }, lines)
    end)

    it("taps disconnected devices and holds for their actions", function()
        require("modules/interface/bluetooth/switcher").open()
        assert.is_true(menu.custom_title_bar.close_visible)
        local paired_row = menu.item_table[2]
        assert.is_false(paired_row._zen_has_submenu)
        menu:onMenuSelect(paired_row, { x = 0.95 })
        assert.is_true(paired_row.device.connected)
        assert.are.equal("connect", adapter.last_action)
        assert.are.equal(1, #shown)

        local available_row = menu.item_table[3]
        assert.is_false(available_row._zen_has_submenu)
        menu:onMenuHold(available_row)
        local actions = shown[#shown]
        assert.are.equal("Headphones", actions.title)
        assert.is_truthy(actions.buttons[2][1].text:find("Pair", 1, true))

        local shown_count = #shown
        menu:onMenuSelect(available_row, { x = 0.95 })
        assert.are.equal(shown_count, #shown)
        assert.is_true(available_row.device.paired)
        assert.is_true(available_row.device.connected)
    end)

    it("shows pair and connect progress beneath the device name", function()
        local pending_pair, pending_connect
        adapter.pair = function(_device, done) pending_pair = done end
        adapter.connect = function(_device, done) pending_connect = done end
        require("modules/interface/bluetooth/switcher").open()
        local device = menu.item_table[3].device
        menu.item_table[3].callback()
        assert.are.equal("Headphones", menu.item_table[3].text)
        assert.are.equal("Connecting…", menu.item_table[3]._zen_settings_breadcrumb)
        assert.are.equal("Page turner", menu.item_table[2].text)
        assert.are.equal("Paired · -80 dBm", menu.item_table[2]._zen_settings_breadcrumb)

        device.paired = true
        pending_pair(true)
        assert.is_function(pending_connect)
        for _i, row in ipairs(menu.item_table) do
            if row.device == device then
                assert.are.equal("Headphones", row.text)
                assert.are.equal("Connecting…", row._zen_settings_breadcrumb)
            end
        end
        device.connected = true
        pending_connect(true)
        assert.are.equal("Headphones", menu.item_table[1].text)
        assert.are.equal("Connected · -45 dBm", menu.item_table[1]._zen_settings_breadcrumb)

        adapter.disconnect = function() end
        menu:onMenuHold(menu.item_table[1])
        shown[#shown].buttons[2][1].callback()
        assert.are.equal("Updating…", menu.item_table[1]._zen_settings_breadcrumb)
    end)

    it("shows the passkey a device wants typed until its pairing ends", function()
        local pending, closed_widgets = nil, {}
        package.loaded["ui/uimanager"].close = function(_self, widget) closed_widgets[#closed_widgets + 1] = widget end
        adapter.pair = function(_device, done) pending = done end
        require("modules/interface/bluetooth/switcher").open()
        menu.item_table[3].callback()
        adapter.onPasskey("123456")
        local notice = shown[#shown]
        assert.are.equal("Type 123456 on the device, then press Enter.", notice.text)
        adapter.onPasskey("654321") -- a second attempt's code replaces the first
        assert.are.same({ notice }, closed_widgets)
        pending(false, "Bluetooth connect failed.")
        assert.are.equal(shown[#shown], closed_widgets[2])
    end)

    it("keeps the name of a device whose stack stops giving it once paired", function()
        require("modules/interface/bluetooth/switcher").open()
        adapter.scan_done(true)
        local row = menu.item_table[3]
        assert.are.equal("Headphones", row.text)
        local list = adapter.getDeviceList
        adapter.getDeviceList = function(...)
            local devices = list(...)
            for _i, device in ipairs(devices) do
                if device.address == row.device.address then device.name = device.address end
            end
            return devices
        end
        menu:onMenuSelect(row, { x = 0.95 }) -- pairs, connects, and reads the list again
        assert.are.equal("Headphones", menu.item_table[1].text)
        assert.are.equal("Headphones", menu.item_table[1].device.name) -- what button mapping is titled with
    end)

    it("shows a failed connection beneath its device without replacing the list", function()
        local connect_done
        adapter.connect = function(_device, done) connect_done = done end
        require("modules/interface/bluetooth/switcher").open()
        adapter.scan_done(true)

        menu:onMenuSelect(menu.item_table[2], { x = 0.95 })
        assert.are.equal("Connecting…", menu.item_table[2]._zen_settings_breadcrumb)
        connect_done(false, "Bluetooth device did not change state.")
        assert.are.same({ "Speaker", "Page turner", "Headphones" },
            { menu.item_table[1].text, menu.item_table[2].text, menu.item_table[3].text })
        assert.are.equal("Could not connect", menu.item_table[2]._zen_settings_breadcrumb)
        assert.is_true(menu.item_table[2].device.paired)

        menu:onMenuSelect(menu.item_table[2], { x = 0.95 })
        assert.are.equal("Connecting…", menu.item_table[2]._zen_settings_breadcrumb)
        connect_done(false, "Bluetooth device did not change state.")
        menu.custom_title_bar.action.callback()
        assert.are.equal("Paired · -80 dBm", menu.item_table[2]._zen_settings_breadcrumb)
    end)

    it("powers on before scanning and confirms forget", function()
        state = false
        local mappings, saves = {}, 0
        ZenSpec.replace("common/device/hid_keys", {
            supported = function() return false end,
            list = function(address) return mappings[address] or {} end,
            clear = function(address) mappings[address] = nil end,
            save = function() saves = saves + 1 end,
        })
        require("modules/interface/bluetooth/switcher").open()
        assert.is_true(state)
        assert.are.equal(1, adapter.scanned)
        local function forget(name)
            for _i, row in ipairs(menu.item_table) do
                if row.text == name then menu:onMenuHold(row) end
            end
            local actions = shown[#shown]
            actions.buttons[#actions.buttons][1].callback()
            local confirm = shown[#shown]
            assert.are.equal("Forget Bluetooth device " .. name .. "?", confirm.text)
            adapter.last_action = nil
            confirm.ok_callback()
            assert.are.equal("forget", adapter.last_action)
            return confirm ~= shown[#shown] and shown[#shown] or nil
        end
        assert.is_nil(forget("Page turner")) -- no mappings: nothing more to ask

        local speaker = "00:11:22:33:44:55"
        mappings[speaker] = { {} }
        local ask = forget("Speaker")
        assert.are.equal("Forget the saved button mappings for Speaker as well?", ask.text)
        assert.is_truthy(mappings[speaker]) -- kept unless confirmed
        ask.ok_callback()
        assert.is_nil(mappings[speaker])
        assert.are.equal(1, saves)

        mappings[speaker] = { {} }
        adapter.forget = function(_device, done) done(false) end
        menu.item_table[1].device.paired = true
        local shown_count = #shown
        menu:onMenuHold(menu.item_table[1])
        shown[#shown].buttons[#shown[#shown].buttons][1].callback()
        shown[#shown].ok_callback()
        assert.are.equal(shown_count + 2, #shown) -- failed forget: mappings are not brought up
    end)

    it("asks before the one-time HID setup when pairing and reports a failed one", function()
        local needed, setup_ok = true, false
        adapter.hidSetupNeeded = function() return needed end
        adapter.setupHid = function() return setup_ok end
        require("modules/interface/bluetooth/switcher").open()
        local row = menu.item_table[3]
        row.device.hid = true

        menu:onMenuSelect(row, { x = 0.95 })
        local confirm = shown[#shown]
        assert.are.equal("Apply", confirm.ok_text)
        assert.is_nil(adapter.last_action) -- declined: no setup, no pairing
        confirm.ok_callback()
        assert.are.equal("Could not set up remotes and controllers. The changes were undone.",
            shown[#shown].text)
        assert.is_nil(adapter.last_action)

        setup_ok = true
        local rebooting, reboots = false, 0
        adapter.hidRebootNeeded = function() return rebooting end
        adapter.reboot = function() reboots = reboots + 1 end
        menu:onMenuHold(row)
        shown[#shown].buttons[2][1].callback() -- Pair from the actions dialog
        shown[#shown].ok_callback()
        local restart = shown[#shown]
        assert.are.equal("A full device reboot is required.", restart.text)
        assert.is_false(restart.dismissable)
        assert.is_true(restart.no_ok_button) -- the restart is the only way out
        assert.are.equal("Restart Kindle", restart.cancel_text)
        assert.is_nil(adapter.last_action) -- pairing waits for the full restart

        needed, rebooting = false, true -- KOReader alone restarted: asked again
        menu:onMenuSelect(row, { x = 0.95 })
        assert.are_not.equal(restart, shown[#shown])
        assert.are.equal("Restart Kindle", shown[#shown].cancel_text)
        assert.is_nil(adapter.last_action)
        shown[#shown].cancel_callback()
        assert.are.equal(1, reboots)

        rebooting = false
        menu:onMenuSelect(row, { x = 0.95 })
        assert.is_true(row.device.paired)
    end)

    it("pairs HID devices without asking once set up and still guards button mapping", function()
        local mapped, needed = 0, false
        ZenSpec.replace("common/device/hid_keys", {
            supported = function() return true end,
            list = function() return {} end,
        })
        ZenSpec.replace("modules/interface/bluetooth/keys", { show = function() mapped = mapped + 1 end })
        adapter.hidSetupNeeded = function() return needed end
        adapter.hidRebootNeeded = function() return false end
        adapter.setupHid = function() return true end
        require("modules/interface/bluetooth/switcher").open()
        local available_row = menu.item_table[3]
        available_row.device.hid = true
        local shown_count = #shown
        menu:onMenuSelect(available_row, { x = 0.95 })
        assert.is_true(available_row.device.paired)
        assert.are.equal(shown_count + 1, #shown) -- no setup question, only the mapping offer
        assert.is_truthy(shown[#shown].text:find("Assign actions", 1, true))

        local function map()
            local row
            for _i, candidate in ipairs(menu.item_table) do
                if candidate.text == "Page turner" then row = candidate end
            end
            row.device.hid = true
            menu:onMenuHold(row)
            local actions = shown[#shown]
            assert.is_truthy(actions.buttons[3][1].text:find("Map buttons", 1, true))
            actions.buttons[3][1].callback()
        end
        map()
        assert.are.equal(1, mapped)
        needed = true -- paired before the setup existed
        map()
        assert.are.equal(1, mapped)
        shown[#shown].ok_callback()
        assert.are.equal("Restart Kindle", shown[#shown].cancel_text)
        assert.are.equal(1, mapped) -- mapping waits for the full restart
    end)

    it("offers button mapping when a BTLE or HID device without mappings connects", function()
        local mapped, supported, bindings = {}, true, {}
        ZenSpec.replace("common/device/hid_keys", {
            supported = function() return supported end,
            list = function(address) return bindings[address] or {} end,
        })
        ZenSpec.replace("modules/interface/bluetooth/keys", { show = function(device, _plugin, capture)
            mapped[#mapped + 1] = { device.name, capture }
        end })
        require("modules/interface/bluetooth/switcher").open()
        local remote, headphones = menu.item_table[2], menu.item_table[3]
        local function connect(row)
            row.device.connected = false
            local shown_count = #shown
            row.callback()
            assert.are.equal("connect", adapter.last_action)
            return #shown > shown_count and shown[#shown] or nil
        end

        assert.is_nil(connect(remote)) -- neither BTLE nor HID
        remote.device.le = true
        local offer = connect(remote)
        assert.are.equal("Assign actions to the buttons on Page turner?", offer.text)
        assert.are.same({}, mapped) -- declined unless confirmed
        offer.ok_callback()
        assert.are.same({ { "Page turner", true } }, mapped) -- straight to the button press

        headphones.device.hid = true
        headphones.callback() -- pair, then connect
        assert.are.equal("Assign actions to the buttons on Headphones?", shown[#shown].text)

        remote.device.le, remote.device.hid = nil, true
        assert.is_truthy(connect(remote))
        bindings[remote.device.address] = { { code = 115 } }
        assert.is_nil(connect(remote)) -- already mapped: reconnecting asks nothing
        bindings[remote.device.address] = nil
        supported = false
        assert.is_nil(connect(remote))
        supported = true
        remote.device.connected = false
        adapter.connect = function(_device, done) done(false) end
        local shown_count = #shown
        remote.callback()
        assert.are.equal(shown_count, #shown) -- failed connection
    end)

    it("shows power and scan failures without starting background work", function()
        state = false
        package.loaded["modules/interface/bluetooth/bluetooth"].setEnabled = function(_enabled, done)
            done(false, "Power denied")
            return false
        end
        require("modules/interface/bluetooth/switcher").open()
        assert.are.equal("Power denied", menu.item_table[1].text)
        assert.are.equal(0, adapter.scanned)

        state = true
        require("modules/interface/bluetooth/switcher").open()
        adapter.scan_done(false, "Radio busy")
        assert.are.equal("Speaker", menu.item_table[1].text)
        assert.are.equal("Radio busy", menu.item_table[4].text)

        adapter.scanned = 0
        adapter.getDeviceList = function() return nil, "Unsupported firmware" end
        require("modules/interface/bluetooth/switcher").open()
        assert.are.equal("Unsupported firmware", menu.item_table[1].text)
        assert.are.equal(0, adapter.scanned)
    end)

    it("keeps an empty Kindle list in the searching state until scanning finishes", function()
        adapter.getDeviceList = function() return {} end
        require("modules/interface/bluetooth/switcher").open()
        assert.are.equal(1, adapter.scanned)
        assert.are.equal("Searching for devices…", menu.item_table[1].text)
        adapter.scan_done(true)
        assert.are.equal("No Bluetooth devices found.", menu.item_table[1].text)
    end)

    it("rescans from the title bar without overlapping discovery", function()
        require("modules/interface/bluetooth/switcher").open()
        local refresh = menu.custom_title_bar.action
        assert.are.equal("quick_sync.svg", refresh.file)
        refresh.callback()
        assert.are.equal(1, adapter.scanned)
        adapter.scan_done(false, "Radio busy")
        assert.are.equal("Radio busy", menu.item_table[4].text)
        refresh.callback()
        assert.are.equal(2, adapter.scanned)
        assert.are.equal("Searching for devices…", menu.item_table[4].text)
        refresh.callback()
        assert.are.equal(2, adapter.scanned)
        adapter.scan_done(true)
        assert.are.equal("Speaker", menu.item_table[1].text)
    end)

    it("toggles Bluetooth from the title bar, cancels discovery, and scans again", function()
        require("modules/interface/bluetooth/switcher").open(function() changed = changed + 1 end, true)
        local old_scan = adapter.scan_done
        adapter.cancelScan = function() adapter.cancelled = true end
        local toggle = menu.custom_title_bar.toggle
        assert.is_true(toggle.value_func())

        toggle.callback()
        assert.is_false(toggle.value_func())
        assert.is_true(adapter.cancelled)
        assert.are.equal("Off", menu.item_table[1].text)
        assert.is_false(menu.item_table[1].select_enabled)
        assert.are.equal(1, changed)
        assert.are.equal("BluetoothStateChanged", events[1].name)
        old_scan(true)
        assert.are.equal("Off", menu.item_table[1].text)

        toggle.callback()
        assert.is_true(toggle.value_func())
        assert.are.equal(2, adapter.scanned)
        adapter.scan_done(true)
        assert.are.equal("Speaker", menu.item_table[1].text)
        assert.are.equal(2, changed)
        assert.are.equal(1, #shown)
    end)

    it("keeps the Bluetooth toggle on and shows a failed power-off request", function()
        require("modules/interface/bluetooth/switcher").open()
        package.loaded["modules/interface/bluetooth/bluetooth"].setEnabled = function(_enabled, done)
            done(false, "Power denied")
        end
        menu.custom_title_bar.toggle.callback()
        assert.is_true(menu.custom_title_bar.toggle.value_func())
        assert.are.equal("Power denied", menu.item_table[1].text)
        assert.are.same({}, events)
    end)

    it("shows devices discovered by the Kindle scan", function()
        local discovered = false
        local reads = 0
        adapter.id = "kindle"
        adapter.getDeviceList = function()
            reads = reads + 1
            if not discovered then return nil, "Kindle list unavailable" end
            return {{ address = available, name = "Headphones" }}
        end
        require("modules/interface/bluetooth/switcher").open()
        assert.are.equal(1, adapter.scanned)
        assert.are.equal(1, reads) -- known devices; a failed read stays quiet
        assert.are.equal("Searching for devices…", menu.item_table[1].text)
        discovered = true
        adapter.scan_done(true)
        assert.are.equal(2, reads)
        assert.are.equal("Headphones", menu.item_table[1].text)
    end)

    it("lists paired Kindle devices before the scan finishes and keeps them usable", function()
        local mapped, known_reads = 0, 0
        ZenSpec.replace("common/device/hid_keys", {
            supported = function() return true end,
            list = function() return {} end,
        })
        ZenSpec.replace("modules/interface/bluetooth/keys", { show = function() mapped = mapped + 1 end })
        adapter.id = "kindle"
        adapter.getDeviceList = function(known_only)
            if not known_only then
                return {
                    { address = paired, name = "Page turner", paired = true, connected = true, hid = true },
                    { address = available, name = "Headphones" },
                }
            end
            known_reads = known_reads + 1
            return {{ address = paired, name = "Page turner", paired = true, connected = true, hid = true }}
        end
        require("modules/interface/bluetooth/switcher").open()
        assert.are.equal(1, known_reads)
        assert.are.same({ "Page turner", "Searching for devices…" },
            { menu.item_table[1].text, menu.item_table[2].text })
        assert.is_false(menu.item_table[2].select_enabled)

        menu.item_table[1].callback()
        shown[#shown].buttons[3][1].callback() -- Map buttons, mid-scan
        assert.are.equal(1, mapped)

        adapter.scan_done(true)
        assert.are.same({ "Page turner", "Headphones" }, { menu.item_table[1].text, menu.item_table[2].text })
        assert.is_nil(menu.item_table[3])
    end)

    it("returns to the settings root on Back hold and closes with it", function()
        local roots, page_open = 0, true
        ZenSpec.replace("modules/settings/page", { backToRoot = function()
            roots = roots + 1
            return page_open
        end })
        require("modules/interface/bluetooth/switcher").open(nil, true, {})
        assert.is_true(menu.custom_title_bar.back_hold_callback())
        assert.are.equal(1, roots)
        assert.is_false(adapter.closed) -- the settings page closes it through the event
        menu:onCloseZenSettingsSubpages()
        assert.is_true(adapter.closed)

        require("modules/interface/bluetooth/switcher").open(nil, true, {})
        adapter.closed, page_open = false, false
        menu.custom_title_bar.back_hold_callback()
        assert.is_true(adapter.closed)

        require("modules/interface/bluetooth/switcher").open()
        assert.is_nil(menu.onCloseZenSettingsSubpages)
    end)

    it("shows a concise Kindle error if the post-scan list cannot be read", function()
        adapter.id = "kindle"
        adapter.getDeviceList = function() return nil, "Firmware property failure" end
        require("modules/interface/bluetooth/switcher").open()
        adapter.scan_done(true)
        assert.are.equal("Could not read Bluetooth devices.", menu.item_table[1].text)
    end)

    it("cancels discovery without closing the settings switcher", function()
        local Switcher = require("modules/interface/bluetooth/switcher")
        adapter.cancelScan = function()
            adapter.cancelled = true
            adapter.scan_done(false, "Cancelled.")
        end
        Switcher.open(nil, true)
        assert.is_true(Switcher.cancelScan())
        assert.is_true(adapter.cancelled)
        assert.is_false(adapter.closed)
        assert.is_false(Switcher.cancelScan())
        menu.custom_title_bar.action.callback()
        assert.are.equal(2, adapter.scanned)
        adapter.scan_done(true)
        assert.is_false(adapter.closed)
        assert.is_false(Switcher.cancelScan())
        menu:onClose()
        assert.is_true(adapter.closed)
    end)

    it("keeps known devices visible when live scanning is unavailable", function()
        adapter.scan = function(done)
            done(false, "Kindle live scanning is unavailable.")
        end
        require("modules/interface/bluetooth/switcher").open()
        assert.are.equal("Speaker", menu.item_table[1].text)
        assert.are.equal("Kindle live scanning is unavailable.", menu.item_table[4].text)
        assert.is_false(menu.item_table[4].select_enabled)
    end)

end)
