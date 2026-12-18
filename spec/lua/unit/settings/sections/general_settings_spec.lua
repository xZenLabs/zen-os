describe("General settings", function()
    local wifi_on, bluetooth_available, bluetooth_on, bluetooth_cached
    local toggle_wifi, open_wifi, open_bluetooth, bluetooth_toggles, events, shown
    local open_battery, original_device, original_color_style, color_supported, vivid, saves

    before_each(function()
        original_device = package.loaded["device"] or false
        original_color_style = package.loaded["common/device/color_style"] or false
        ZenSpec.replace("device", {})
        color_supported, vivid, saves = false, true, 0
        ZenSpec.replace("common/device/color_style", {
            isSupported = function() return color_supported end,
            isVivid = function() return vivid end,
            setVivid = function(_config, on)
                vivid = on
                return true
            end,
        })
        wifi_on, bluetooth_available, bluetooth_on, bluetooth_cached = false, false, false, nil
        toggle_wifi, open_wifi, open_bluetooth, bluetooth_toggles, events = nil, nil, nil, 0, 0
        shown, open_battery = nil, nil
        ZenSpec.replace("gettext", function(text) return text end)
        ZenSpec.replace("ui/network/manager", { isWifiOn = function() return wifi_on end })
        ZenSpec.replace("modules/interface/network/switcher", {
            toggleWifi = function(...) toggle_wifi = { ... } end,
            open = function(...) open_wifi = { ... } end,
        })
        ZenSpec.replace("modules/interface/bluetooth/bluetooth", {
            isAvailable = function() return bluetooth_available end,
            getCachedState = function() return bluetooth_cached end,
            isEnabled = function() return bluetooth_on end,
            toggle = function(callback)
                bluetooth_toggles = bluetooth_toggles + 1
                bluetooth_on = not bluetooth_on
                bluetooth_cached = bluetooth_on
                callback(true)
            end,
        })
        ZenSpec.replace("modules/interface/bluetooth/switcher", {
            open = function(...) open_bluetooth = { ... } end,
        })
        ZenSpec.replace("ui/event", { new = function(_self, name) return name end })
        ZenSpec.replace("ui/uimanager", {
            broadcastEvent = function(_self, event) events = events + 1 end,
            show = function(_self, widget) shown = widget end,
        })
        ZenSpec.replace("ui/widget/infomessage", { new = function(_self, spec) return spec end })
        ZenSpec.replace("modules/settings/sections/advanced_settings", {
            build = function() return {{ text = "Advanced option" }} end,
        })
        ZenSpec.replace("modules/settings/sections/updates_settings", {
            build = function() return {{ text = "Update option" }} end,
        })
        ZenSpec.replace("modules/settings/battery_stats_menu", {
            open = function(...) open_battery = { ... } end,
        })
        ZenSpec.replace("common/ui/icons/inline_icon_map", setmetatable({}, {
            __index = function(_self, key) return key end,
        }))
        ZenSpec.replace("common/ui/icon_menu_item", {
            decorate = function(item, icon) item.icon_glyph = icon; return item end,
        })
        ZenSpec.unload("modules/settings/sections/general_settings")
    end)

    after_each(function()
        package.loaded["device"] = original_device or nil
        package.loaded["common/device/color_style"] = original_color_style or nil
        ZenSpec.unload("modules/settings/sections/general_settings")
    end)

    it("builds General in menu order and takes schedules and sleep from Extras", function()
        local extras = {
            { text = "Zen Search" }, { text = "Schedules" }, { text = "Sleep" },
        }
        local items = require("modules/settings/sections/general_settings").build({ plugin = {} }, extras)
        local labels = {}
        for _i, item in ipairs(items) do labels[#labels + 1] = item.text end
        assert.are.same({ "Wi-Fi", "Schedules", "Sleep", "Battery", "Advanced", "Updates" }, labels)
        assert.are.same({ "Zen Search" }, { extras[1].text })
        assert.are.equal(1, #extras)
        assert.are.equal("wifi_on", items[1].icon_glyph)
        assert.are.equal("Advanced option", items[5].sub_item_table[1].text)
        assert.are.equal("Update option", items[6].sub_item_table[1].text)
    end)

    it("offers Vivid colors under Color only where the screen supports it", function()
        local plugin = { saveConfig = function() saves = saves + 1 end }
        local build = require("modules/settings/sections/general_settings").build
        for _i, item in ipairs(build({ plugin = plugin, config = {} }, {})) do
            assert.are_not.equal("Color", item.text)
        end
        color_supported = true
        local color = build({ plugin = plugin, config = {} }, {})[2]
        assert.are.equal("Color", color.text)
        local toggle = color.sub_item_table[1]
        assert.are.equal("Vivid colors", toggle.text)
        assert.is_true(toggle.checked_func())
        toggle.callback()
        assert.is_false(toggle.checked_func())
        assert.are.equal(1, saves)
        -- A switch the screen refused is not saved.
        package.loaded["common/device/color_style"].setVivid = function() return false end
        toggle.callback()
        assert.is_false(toggle.checked_func())
        assert.are.equal(1, saves)
    end)

    it("opens the battery page from the Battery row", function()
        local plugin = {}
        local items = require("modules/settings/sections/general_settings").build({ plugin = plugin }, {})
        local battery = items[2]
        assert.are.equal("Battery", battery.text)
        assert.is_true(battery._zen_settings_submenu)
        assert.is_true(battery.keep_menu_open)
        assert.is_nil(battery.sub_item_table_func)
        battery.callback()
        assert.are.equal(plugin, open_battery[1])
    end)

    it("opens Wi-Fi management and refreshes after a power change", function()
        local plugin = {}
        local items = require("modules/settings/sections/general_settings").build({ plugin = plugin }, {})
        local wifi = items[1]
        local menu = { updateItems = function() end }
        local updates, status_refreshes = 0, 0
        menu.updateItems = function() updates = updates + 1 end
        menu._zen_status_refresh = function() status_refreshes = status_refreshes + 1 end
        assert.is_false(wifi.checked_func())
        assert.is_true(wifi._zen_settings_submenu)
        wifi.checkmark_callback(menu)
        assert.is_function(toggle_wifi[1].updateItems)
        assert.is_true(toggle_wifi[3])
        assert.are.equal(plugin, toggle_wifi[4])
        toggle_wifi[1]:updateItems()
        assert.are.same({ 1, 1 }, { updates, status_refreshes })
        wifi_on = true
        assert.is_true(wifi.checked_func())
        wifi.callback()
        assert.are.equal(plugin, open_wifi[3])
        assert.is_true(open_wifi[2])
    end)

    it("keeps the Settings context when Kindle reconnect needs network selection", function()
        local original_adapter = package.loaded["modules/interface/network/adapters/kindle"]
        local original_network_setting = package.loaded["ui/widget/networksetting"]
        local switcher_stub = package.loaded["modules/interface/network/switcher"]
        ZenSpec.replace("device", {})
        ZenSpec.replace("modules/interface/network/adapters/kindle", {
            isSupported = function() return true end,
        })
        local NetworkSetting = {}
        ZenSpec.replace("ui/widget/networksetting", NetworkSetting)
        local UIManager = require("ui/uimanager")
        UIManager.topdown_widgets_iter = function()
            local widget = shown
            return function()
                local current = widget
                widget = nil
                return current
            end
        end
        UIManager.nextTick = function(_self, callback) callback() end
        UIManager.close = function() shown = nil end
        package.loaded["ui/network/manager"].toggleWifiOn = function()
            wifi_on = true
            UIManager:show(setmetatable({}, NetworkSetting))
        end
        ZenSpec.unload("modules/interface/network/switcher")
        local switcher = require("modules/interface/network/switcher")
        local opened
        switcher.open = function(callback, subpage, plugin)
            opened = { callback, subpage, plugin }
            return true
        end
        local plugin = {}
        local wifi = require("modules/settings/sections/general_settings").build({ plugin = plugin }, {})[1]
        wifi.checkmark_callback({ updateItems = function() end })
        assert.is_function(opened[1])
        assert.is_true(opened[2])
        assert.are.equal(plugin, opened[3])
        ZenSpec.replace("modules/interface/network/switcher", switcher_stub)
        package.loaded["modules/interface/network/adapters/kindle"] = original_adapter
        package.loaded["ui/widget/networksetting"] = original_network_setting
    end)

    it("shows Bluetooth only when available and keeps its power control", function()
        bluetooth_available = true
        local plugin = {}
        local items = require("modules/settings/sections/general_settings").build({ plugin = plugin }, {})
        local bluetooth = items[2]
        assert.are.equal("Bluetooth", bluetooth.text)
        assert.are.equal("bluetooth_on", bluetooth.icon_glyph)
        assert.is_false(bluetooth.checked_func())
        local updates = 0
        bluetooth.checkmark_callback({ updateItems = function() updates = updates + 1 end })
        assert.is_true(bluetooth.checked_func())
        assert.are.same({ 1, 1, 1 }, { bluetooth_toggles, updates, events })
        bluetooth.checkmark_callback({ updateItems = function() updates = updates + 1 end })
        bluetooth_on = true
        assert.is_false(bluetooth.checked_func())
        assert.are.same({ 2, 2, 2 }, { bluetooth_toggles, updates, events })
        package.loaded["modules/interface/bluetooth/bluetooth"].toggle = function(callback)
            callback(false, "Bluetooth power did not change.")
        end
        bluetooth.checkmark_callback({ updateItems = function() updates = updates + 1 end })
        assert.are.equal("Bluetooth power did not change.", shown.text)
        assert.are.same({ 2, 3, 2 }, { bluetooth_toggles, updates, events })
        bluetooth.callback()
        assert.is_true(open_bluetooth[2])
        assert.are.equal(plugin, open_bluetooth[3])
    end)

    it("offers button mapping on Android, which has no Bluetooth page", function()
        local originals = { "common/device/hid_keys", "modules/interface/bluetooth/keys" }
        for _i, name in ipairs(originals) do originals[name] = package.loaded[name] or false end
        local mapped
        package.loaded["device"].isAndroid = function() return true end
        ZenSpec.replace("common/device/hid_keys", { supported = function() return true end })
        ZenSpec.replace("modules/interface/bluetooth/keys", { show = function(...) mapped = { ... } end })
        local plugin = {}
        local row = require("modules/settings/sections/general_settings").build({ plugin = plugin }, {})[2]
        assert.are.equal("Map buttons", row.text)
        row.callback()
        assert.are.same({ address = "android", name = "Map buttons", prompt = "Press a button…" }, mapped[1])
        assert.are.equal(plugin, mapped[2])
        for _i, name in ipairs(originals) do package.loaded[name] = originals[name] or nil end
    end)
end)
