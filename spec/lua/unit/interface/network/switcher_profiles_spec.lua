-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Wi-Fi switcher: passwords and saved Kindle profiles for new networks.
describe("network switcher", function()
    local ctx = require("fixtures/network_switcher")()

    it("prompts, saves, switches, and verifies an unsaved network", function()
        local Switcher = require("modules/interface/network/switcher")
        assert.is_true(Switcher.open(function(network, ip)
            ctx.connected_network = network
            ctx.connected_ip = ip
        end))

        assert.are.equal("menu", ctx.network_menu.kind)
        assert.are.equal("network_switcher", ctx.network_menu.name)
        assert.are.equal(8, ctx.network_menu.items_per_page)
        assert.are.equal(27, ctx.network_menu.items_font_size)
        assert.is_false(ctx.network_menu.custom_title_bar.back_visible)
        assert.is_true(ctx.network_menu.custom_title_bar.close_visible)
        assert.is_false(ctx.network_menu.custom_title_bar.search_visible)
        assert.is_true(ctx.network_menu.custom_title_bar.title_full_width)
        assert.is_true(ctx.network_menu.custom_title_bar.root_icon.skip_paint)
        assert.is_nil(ctx.network_menu.custom_title_bar.status_factory)
        assert.are.equal(ctx.network_menu, ctx.network_menu.custom_title_bar.show_parent)
        assert.is_true(ctx.network_menu.custom_title_bar.was_cleared)
        assert.is_true(ctx.network_menu.custom_title_bar.was_initialized)
        assert.are.equal("Searching for networks…", ctx.network_menu.item_table[1].text)
        assert.is_true(ctx.network_menu.item_table[1]._zen_settings_row)
        assert.are.equal("Searching for networks…",
            ctx.network_menu.item_table[1]._zen_display_text)
        assert.is_nil(ctx.NetworkMgr.disconnected)
        assert.is_function(ctx.scan_task)

        ctx.finish_scan()

        assert.are.equal("Guest", ctx.network_menu.item_table[2].text)
        assert.are.equal(0, ctx.kindle_disconnects)
        assert.are.equal(1, ctx.kindle_scans)
        assert.are.equal(0, ctx.power_cycle_sleeps)
        assert.is_true(ctx.NetworkMgr.wifi_on)
        assert.is_nil(ctx.NetworkMgr.disconnected)
        assert.is_nil(ctx.NetworkMgr.released)
        assert.are.equal("Connected · 80%",
            ctx.network_menu.item_table[1]._zen_settings_breadcrumb)
        assert.are.equal("wifi-on", ctx.network_menu.item_table[1].icon_glyph)
        assert.is_nil(ctx.network_menu.item_table[2].icon_glyph)
        assert.is_true(ctx.network_menu.item_table[2]._zen_value_black)
        ctx.network_menu.item_table[2].callback()
        assert.are.equal("password", ctx.password_dialog.kind)
        assert.is_true(ctx.password_dialog.keyboard_shown)
        assert.is_nil(ctx.NetworkMgr.authenticated)

        ctx.password_dialog.buttons[1][2].callback()

        assert.is_nil(ctx.NetworkMgr.saved)
        assert.are.same({
            essid = "Guest",
            psk = "guest-password",
            secured = "yes",
            store_nw_user_pref = 0,
        }, ctx.created_profile)
        assert.are.equal(0, ctx.kindle_disconnects)
        assert.are.equal(1, ctx.kindle_connects)
        assert.are.equal(0, ctx.kindle_deletes)
        assert.are.equal("Guest", ctx.NetworkMgr.authenticated.ssid)
        assert.is_true(ctx.NetworkMgr.obtained)
        assert.are.equal("Guest", ctx.NetworkMgr.lease_ssid)
        assert.is_true(ctx.NetworkMgr.queried)
        assert.are.same({
            "NetworkConnecting",
            "NetworkConnected",
        }, ctx.events)
        assert.are.equal("Guest", ctx.connected_network.ssid)
        assert.are.equal("10.0.0.20", ctx.connected_ip)
        assert.are.equal(0, ctx.verification_sleeps)
        assert.are.equal(2, #ctx.network_menu.item_table)
        assert.are.equal("Home", ctx.network_menu.item_table[1].text)
        assert.are.equal("Guest", ctx.network_menu.item_table[2].text)
        assert.are.equal("Saved · 80%",
            ctx.network_menu.item_table[1]._zen_settings_breadcrumb)
        assert.is_nil(ctx.network_menu.item_table[1].icon_glyph)
        assert.are.equal("Connected · 60%",
            ctx.network_menu.item_table[2]._zen_settings_breadcrumb)
        assert.are.equal("wifi-on", ctx.network_menu.item_table[2].icon_glyph)
        assert.is_true(ctx.network_menu.item_table[2]._zen_value_black)
        assert.is_true(ctx.network_menu.item_table[2]._zen_settings_row)
        assert.are.equal("/icons/zen/selected/app_menu.svg",
            ctx.network_menu.item_table[2]._zen_caret_icon)
        assert.are.equal(2, ctx.network_menu.selected_index)

        ctx.network_menu.dimen = { x = 20, y = 20 }
        ctx.network_menu.border_size = 0
        ctx.network_menu.item_dimen = { w = 560, h = 80 }
        ctx.network_menu.title_bar = { getSize = function() return { h = 100 } end }
        ctx.network_menu.item_group = {
            { entry = ctx.network_menu.item_table[1] },
            { entry = ctx.network_menu.item_table[2] },
        }
        ctx.network_menu:onMenuSelect(ctx.network_menu.item_table[2], { x = 0.9, y = 0.5 })
        assert.are.equal("actions", ctx.button_dialog.kind)
        assert.are.equal("Guest", ctx.button_dialog.title)
        assert.are.equal(0.5, ctx.button_dialog.width_factor)
        assert.is_nil(ctx.button_dialog.buttons[1][1].height)
        assert.are.same({ x = 152, y = 229, w = 22, h = 22 }, ctx.button_dialog.anchor())
        assert.is_truthy(ctx.button_dialog.buttons[1][1].text:find("Info", 1, true))
        ctx.button_dialog.buttons[1][1].callback()
        assert.is_truthy(ctx.shown[#ctx.shown].text:find("IP address: 10.0.0.20", 1, true))

        ctx.network_menu:onMenuSelect(ctx.network_menu.item_table[2], { x = 0.9, y = 0.5 })
        assert.is_truthy(ctx.button_dialog.buttons[3][1].text:find("Disconnect", 1, true))
        ctx.button_dialog.buttons[3][1].callback()
        assert.is_false(ctx.NetworkMgr.wifi_on)
        assert.is_true(ctx.NetworkMgr.released)
        assert.are.equal(2, #ctx.network_menu.item_table)
        assert.are.equal("Saved · 60%",
            ctx.network_menu.item_table[2]._zen_settings_breadcrumb)
        assert.is_nil(ctx.network_menu.item_table[2].icon_glyph)
        assert.are.same({
            "NetworkConnecting",
            "NetworkConnected",
            "NetworkDisconnecting",
            "NetworkDisconnected",
        }, ctx.events)
    end)

    it("creates a Kindle profile for a first-time connection when the scan reports SAE", function()
        ctx.native_profiles = {}
        ctx.NetworkMgr.current_ssid = nil
        ctx.kindle_guest_security = "SAE"
        local Switcher = require("modules/interface/network/switcher")
        assert.is_true(Switcher.open())
        ctx.finish_scan()

        ctx.network_menu.item_table[2].callback()
        assert.are.equal("password", ctx.password_dialog.kind)
        ctx.password_dialog.buttons[1][2].callback()

        assert.are.same({
            essid = "Guest",
            psk = "guest-password",
            secured = "yes",
            store_nw_user_pref = 0,
        }, ctx.created_profile)
        assert.are.equal(0, ctx.kindle_deletes)
        assert.are.equal(1, ctx.kindle_connects)
        assert.are.equal("Guest", ctx.NetworkMgr.current_ssid)
        assert.are.equal("Guest", ctx.NetworkMgr.lease_ssid)
        assert.is_true(ctx.NetworkMgr.obtained)
    end)

    it("shows the Kindle profile creation error when joining a new network", function()
        ctx.kindle_guest_security = "SAE"
        local Switcher = require("modules/interface/network/switcher")
        assert.is_true(Switcher.open())
        ctx.finish_scan()
        ctx.network_menu.item_table[2].callback()
        local lipc = package.loaded["libopenlipclua"]
        local open = lipc.open_no_name
        lipc.open_no_name = function()
            local handle = open()
            local access = handle.access_hash_property
            handle.access_hash_property = function(self, service, property, input)
                if property == "createProfile" then error("Kindle rejected the profile", 0) end
                return access(self, service, property, input)
            end
            return handle
        end
        ctx.password_dialog.buttons[1][2].callback()
        assert.are.equal("Kindle rejected the profile", ctx.password_dialog.description)
        assert.is_nil(ctx.native_profiles.Guest)
        assert.are.equal(0, ctx.kindle_connects)
        assert.are.equal(0, ctx.kindle_deletes)
    end)

    it("explains a target mismatch and prompts to replace the saved password", function()
        ctx.NetworkMgr.guest_password = "old-password"
        ctx.native_profiles.Guest = { essid = "Guest", netid = 22, psk = "old-password" }
        ctx.fail_first_auth = true

        local Switcher = require("modules/interface/network/switcher")
        assert.is_true(Switcher.open())
        ctx.finish_scan()
        ctx.network_menu.item_table[2].callback()

        assert.are.equal(1, ctx.authentication_attempts)
        assert.are.equal(0, ctx.kindle_deletes)
        assert.is_nil(ctx.created_profile)
        assert.are.equal("Guest", ctx.password_dialog.title)
        assert.are.equal("old-password", ctx.password_dialog.input)
        assert.are.equal(
            "Connected to Home instead of Guest. The password may be incorrect.",
            ctx.password_dialog.description
        )

        assert.are.equal("Forget", ctx.password_dialog.buttons[1][2].text)
        ctx.password_dialog.buttons[1][3].callback()

        assert.are.equal(2, ctx.authentication_attempts)
        assert.are.equal(0, ctx.kindle_disconnects)
        assert.are.equal(2, ctx.kindle_connects)
        assert.are.equal(1, ctx.kindle_deletes)
        assert.are.equal(22, ctx.deleted_profile_id)
        assert.are.equal("guest-password", ctx.created_profile.psk)
        assert.is_nil(ctx.created_profile.smethod)
        assert.are.equal("Guest", ctx.NetworkMgr.lease_ssid)
        assert.is_true(ctx.NetworkMgr.queried)
        assert.are.equal(60, ctx.verification_sleeps)
        assert.is_true(#ctx.logs > 0)
    end)

    it("forgets a saved Kindle profile and rejoins when the scan reports SAE", function()
        ctx.kindle_guest_security = "SAE"
        ctx.NetworkMgr.guest_password = string.rep("ab", 32)
        ctx.native_profiles.Guest = {
            essid = "Guest",
            netid = 22,
            psk = string.rep("ab", 32),
        }

        local Switcher = require("modules/interface/network/switcher")
        assert.is_true(Switcher.open())
        ctx.finish_scan()

        ctx.network_menu:onMenuHold(ctx.network_menu.item_table[2])
        assert.are.equal("actions", ctx.button_dialog.kind)
        assert.is_truthy(ctx.button_dialog.buttons[3][1].text:find("Forget", 1, true))
        ctx.button_dialog.buttons[3][1].callback()
        assert.are.equal("confirm", ctx.confirm_box.kind)
        assert.are.equal("Forget Wi-Fi network Guest?", ctx.confirm_box.text)
        ctx.confirm_box.ok_callback()

        assert.are.equal(0, ctx.kindle_disconnects)
        assert.are.equal(1, ctx.kindle_deletes)
        assert.are.equal(22, ctx.deleted_profile_id)
        assert.is_nil(ctx.native_profiles.Guest)
        assert.are.equal("Guest", ctx.NetworkMgr.deleted.ssid)
        assert.is_nil(ctx.NetworkMgr.deleted.password)
        assert.are.equal("Guest", ctx.network_menu.item_table[2].text)
        assert.are.equal("60%", ctx.network_menu.item_table[2]._zen_settings_breadcrumb)

        ctx.network_menu.item_table[2].callback()
        assert.are.equal("password", ctx.password_dialog.kind)
        ctx.password_dialog.buttons[1][2].callback()
        assert.are.same({
            essid = "Guest",
            psk = "guest-password",
            secured = "yes",
            store_nw_user_pref = 0,
        }, ctx.created_profile)
        assert.are.equal(1, ctx.kindle_deletes)
        assert.are.equal(1, ctx.kindle_connects)
        assert.are.equal("Guest", ctx.NetworkMgr.current_ssid)
    end)
end)
