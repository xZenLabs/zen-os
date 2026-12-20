-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

describe("settings menu organization", function()
    it("groups interface and device settings with and without Bluetooth", function()
        local originals = {}
        local function replace(name, value)
            originals[name] = { value = package.loaded[name] }
            ZenSpec.replace(name, value)
        end
        local function items(labels)
            local result = {}
            for _i, label in ipairs(labels) do result[#result + 1] = { text = label } end
            return result
        end
        local function labels(item_table)
            local result = {}
            for _i, item in ipairs(item_table) do result[#result + 1] = item.text end
            return result
        end
        local has_bluetooth, double_tap_item, zenpm_label
        replace("gettext", function(text) return text end)
        local shown_dialog, reset_calls, menu_updates, has_current_capacity, missing_stats, is_charging
        replace("ui/uimanager", { show = function(_, dialog) shown_dialog = dialog end })
        replace("ui/widget/confirmbox", { new = function(_, dialog) return dialog end })
        replace("common/core/shutdown", {})
        replace("modules/settings/apply", {})
        replace("modules/interface/app_launcher/native_menu", {
            settingsItems = function() return items({ "Settings", "Tools" }) end,
        })
        replace("modules/settings/zen_updater", {
            init_banner = function() end,
            build_update_available_action = function() end,
        })
        replace("common/device/battery_stats", {
            snapshot = function()
                if missing_stats == "none" then return nil end
                if missing_stats == "partial" then return { samples = 0 } end
                local overall = 0.5
                return { level = 80, charging = is_charging, overall = overall, awake = 1, asleep = 0.1,
                    awake_time = 7200, asleep_time = 14400,
                    current_mah = has_current_capacity and 600 or nil,
                    full_mah = 1200, design_mah = 1600, health = 75, remaining = 125100,
                    charge_rate = 20, charge_gain = 40, time_to_full = 3600, full_charge_time = 7200, since_full_charge = 14400,
                    since_charge = 3600, samples = reset_calls > 0 and 1 or 24 }
            end,
            reset = function() reset_calls = reset_calls + 1 end,
        })
        replace("datetime", { secondsToClockDuration = function(format, seconds, without_seconds, with_days)
            assert.are.equal("letters", format)
            assert.is_true(without_seconds)
            assert.is_true(with_days)
            return ({
                [7200] = "2h\u{2009}0m",
                [14400] = "4h\u{2009}0m",
                [125100] = "1d\u{2009}10h\u{2009}45m",
                [3600] = "1h\u{2009}0m",
            })[seconds]
        end })
        local interface_icon = require("common/ui/icons/inline_icon_map").settings_global
        assert.are.equal("\u{EC73}", interface_icon)
        assert.are.equal("\u{E77F}", require("common/ui/icons/inline_icon_map").battery)
        replace("common/ui/icons/inline_icon_map", {
            settings = "gear", settings_global = interface_icon, battery = "battery_icon",
        })
        replace("common/ui/icon_menu_item", {
            installMenuPatch = function() end,
            decorate = function(item, glyph)
                item.icon_glyph = glyph
                return item
            end,
        })
        replace("device", {})
        replace("ui/language", { getLangMenuTable = function() return { text = "Language" } end })
        replace("ui/elements/common_settings_menu_table", { time = { text = "Time and date" } })
        replace("ui/network/manager", {})
        replace("ui/event", {})
        replace("modules/interface/bluetooth/bluetooth", {
            isAvailable = function() return has_bluetooth end,
        })
        replace("modules/settings/utils", false)
        for _i, section in ipairs({
            "home_settings", "navbar_settings",
            "app_launcher_settings",
        }) do
            replace("modules/settings/sections/" .. section, { build = function() return {} end })
        end
        replace("modules/settings/sections/menu_settings", {
            build = function()
                return { sub_item_table = items({ "Blur menu background" }) }
            end,
        })
        local font_item, wallpaper_item, status_bar_item
        local library_builds = 0
        replace("modules/settings/sections/library_settings", {
            build = function()
                library_builds = library_builds + 1
                double_tap_item = { text = "Double tap" }
                return { { text = "Original control" }, { text = "Books", sub_item_table = { double_tap_item } } }
            end,
        })
        replace("modules/settings/sections/interface_settings", {
            build = function()
                font_item = {
                    text = "Font", text_func = function() return "Font: Hyperreadable, 24" end,
                    sub_item_table = items({ "Font size", "Font", "Reset font" }),
                }
                wallpaper_item = { text = "Wallpaper" }
                status_bar_item = { text = "Status bar", sub_item_table = items({ "Left items", "Right items" }) }
                local interface = items({ "Controls", "Launcher", "Navbar" })
                interface[2]._zen_settings_root = "launcher"
                interface[4], interface[5] = status_bar_item, font_item
                table.insert(interface, wallpaper_item)
                table.insert(interface, { text = "Custom icons" })
                table.insert(interface, { text = "Blur menu background" })
                return { text = "Interface", sub_item_table = interface,
                    _zen_settings_root = "interface", icon_glyph = interface_icon }
            end,
        })
        for _i, section in ipairs({ "reader_settings", "updates_settings" }) do
            replace("modules/settings/sections/" .. section, {
                build = function() return items({ "Original control" }) end,
            })
        end
        replace("modules/settings/sections/extras_settings", {
            build = function()
                return items({ zenpm_label, "Zen OPDS", "Zen Search", "Zen Keyboard", "Stats", "Rakuyomi", "Lockdown mode" })
            end,
        })
        for _i, part in ipairs({ "schedules", "sleep" }) do
            replace("modules/settings/sections/general_settings/" .. part, function()
                return { text = part:sub(1, 1):upper() .. part:sub(2) }
            end)
        end
        replace("modules/settings/sections/advanced_settings", {
            build = function()
                return items({ "Original control" })
            end,
        })
        replace("modules/settings/sections/about_settings", {
            build = function()
                return items({ "Version", "Device", "Setup Guide", "Report a Bug" })
            end,
        })

        local original_builder = package.loaded["modules/settings/settings"]
        ZenSpec.unload("modules/settings/settings")
        local builder = require("modules/settings/settings")
        for _i, available in ipairs({ false, true }) do
            reset_calls, menu_updates, has_current_capacity, missing_stats = 0, 0, true, nil
            is_charging = false
            has_bluetooth = available
            zenpm_label = available and "Open ZenPM" or "Install ZenPM"
            library_builds = 0
            local root = builder.build({ config = { features = {} } }).sub_item_table
            assert.are.equal(0, library_builds) -- sections build on entry
            assert.is_true(root[2]._zen_settings_section)
            assert.are.equal(root[2].sub_item_table_func(), root[2].sub_item_table_func())
            assert.are.equal(1, library_builds)
            assert.are.equal(root, root.refresh_func()) -- back at the root: the next entry builds afresh
            root[2].sub_item_table_func()
            assert.are.equal(2, library_builds)
            assert.are.same({ "Home", "Library", "Reader", "Interface", "General", "Extras", "KOReader", "About" }, labels(root))
            -- The README's Zen Settings section lists the sections in menu order.
            local names = labels(root)
            local readme_file = assert(io.open(ZenSpec.root .. "/README.md"))
            local readme = readme_file:read("*a")
            readme_file:close()
            assert.truthy(readme:find(table.concat(names, ", ", 1, #names - 1) .. ", and " .. names[#names], 1, true))
            assert.is_function(root[7].sub_item_table_func)
            assert.are.same({ "Settings", "Tools", "Quit KOReader" }, labels(root[7].sub_item_table_func()))
            assert.is_true(root[7].sub_item_table_func()[3].keep_menu_open)
            assert.are.equal("koreader.png", root[7].icon_file:match("([^/]+)$"))
            assert.is_nil(root[7].icon_glyph)
            local interface = root[4].sub_item_table_func()
            assert.are.equal("interface", root[4]._zen_settings_root)
            assert.are.equal(interface_icon, root[4].icon_glyph)
            assert.are.same({ "Controls", "Launcher", "Navbar", "Status bar", "Font", "Wallpaper", "Custom icons", "Blur menu background" }, labels(interface))
            assert.are.equal("launcher", interface[2]._zen_settings_root)
            assert.are.equal(status_bar_item, interface[4])
            assert.are.same({ "Left items", "Right items" }, labels(interface[4].sub_item_table))
            assert.are.equal(font_item, interface[5])
            assert.are.equal(wallpaper_item, interface[6])
            assert.are.equal("Font: Hyperreadable, 24", interface[5].text_func())
            assert.are.same({ "Font size", "Font", "Reset font" }, labels(interface[5].sub_item_table))
            assert.are.equal("gear", root[5].icon_glyph)
            local general = root[5].sub_item_table_func()
            local expected = { "Wi-Fi", "Schedules", "Sleep", "Battery", "Language", "Time and date", "Advanced", "Updates" }
            if available then table.insert(expected, 2, "Bluetooth") end
            assert.are.same(expected, labels(general))
            local battery_item = general[available and 5 or 4]
            assert.are.equal("battery_icon", battery_item.icon_glyph)
            assert.is_function(battery_item.callback)
            assert.is_nil(battery_item.sub_item_table_func)
            -- the list now lives in the battery page's ⋮ menu
            local build_battery = require("modules/settings/battery_stats_menu").buildItems
            local battery = build_battery()
            assert.are.same({ "Health", "Usage", "Charging", "Estimated battery life", "Settings" }, labels(battery))
            assert.are.equal("75%", battery[1].mandatory)
            assert.are.equal("0.50%/h", battery[2].mandatory)
            assert.is_nil(battery[3].mandatory)
            assert.are.equal("1d 10h 45m", battery[4].mandatory)
            local health = battery[1].sub_item_table
            local usage = battery[2].sub_item_table
            local charging = battery[3].sub_item_table
            local settings = battery[5].sub_item_table
            assert.are.equal("Battery health: 75%", health[1].text)
            assert.are.equal("Current charge: 80%", health[2].text)
            assert.are.equal("Current capacity: 600 mAh", health[3].text)
            has_current_capacity = false
            assert.are.equal("Current capacity: -",
                build_battery()[1].sub_item_table[3].text)
            has_current_capacity = true
            assert.are.equal("Full capacity: 1200 mAh", health[4].text)
            assert.are.equal("Design capacity: 1600 mAh", health[5].text)
            assert.are.same({ "Previous charge, per hour: 20.00%/h", "Previous charge, total: 40%",
                "Total time to full charge: 2h 0m", "Time since last charge: 1h 0m",
                "Time since last full charge: 4h 0m" }, labels(charging))
            is_charging = true
            local active_charging = build_battery()[3]
            assert.are.equal("1h 0m", active_charging.mandatory)
            assert.are.same({ "Estimated time to complete charge: 1h 0m", "Previous charge, per hour: 20.00%/h",
                "Previous charge, total: 40%",
                "Total time to full charge: 2h 0m", "Time since last charge: Charging",
                "Time since last full charge: 4h 0m" }, labels(active_charging.sub_item_table))
            is_charging = false
            assert.are.equal("Used per hour: 0.50%/h", usage[1].text)
            assert.are.equal("While asleep: 0.10%/h", usage[3].text)
            assert.are.equal("Screen on time: 2h 0m", usage[4].text)
            assert.are.equal("Screen off time: 4h 0m", usage[5].text)
            assert.are.equal("Tracked samples: 24", settings[1].text)
            assert.are.equal("Reset battery log", settings[2].text)
            local battery_menu = { item_table = settings,
                updateItems = function() menu_updates = menu_updates + 1 end }
            settings[2].callback(battery_menu)
            assert.are.equal("Reset battery log?\n\nCharging history and overall usage will be kept.", shown_dialog.text)
            shown_dialog.ok_callback()
            assert.are.equal(menu_updates, reset_calls)
            assert.are.equal("Tracked samples: 1", battery_menu.item_table[1].text)
            assert.are.equal("0.50%/h", battery[2].mandatory)
            assert.are.equal("Previous charge, per hour: 20.00%/h", battery[3].sub_item_table[1].text)
            missing_stats = "partial"
            local missing_rows = build_battery()
            assert.are.equal("-", missing_rows[1].mandatory)
            assert.are.equal("-", missing_rows[2].mandatory)
            assert.are.equal("Battery health: -", missing_rows[1].sub_item_table[1].text)
            assert.are.equal("Current charge: -", missing_rows[1].sub_item_table[2].text)
            assert.is_nil(missing_rows[3].mandatory)
            assert.are.same({ "Previous charge, per hour: -", "Previous charge, total: -",
                "Total time to full charge: -", "Time since last charge: -",
                "Time since last full charge: -" }, labels(missing_rows[3].sub_item_table))
            assert.are.equal("Used per hour: -", missing_rows[2].sub_item_table[1].text)
            missing_stats = "none"
            assert.are.same({ "-" }, labels(build_battery()))
            assert.are.equal("Wi-Fi", general[1].text)
            if available then assert.are.equal("Bluetooth", general[2].text) end
            assert.are.same({ "Original control" }, labels(general[#general - 1].sub_item_table))
            assert.are.same({ "Original control" }, labels(general[#general].sub_item_table))
            assert.are.same({ "Original control", "Books" }, labels(root[2].sub_item_table_func()))
            assert.are.equal(double_tap_item, root[2].sub_item_table_func()[2].sub_item_table[1])
            assert.are.same({ "Version", "Device", "Setup Guide", "Report a Bug" }, labels(root[8].sub_item_table_func()))
            assert.are.same({ zenpm_label, "Zen OPDS", "Zen Search", "Zen Keyboard", "Stats", "Rakuyomi", "Lockdown mode" }, labels(root[6].sub_item_table_func()))
        end
        package.loaded["modules/settings/settings"] = original_builder
        for name, original in pairs(originals) do package.loaded[name] = original.value end
    end)
end)
