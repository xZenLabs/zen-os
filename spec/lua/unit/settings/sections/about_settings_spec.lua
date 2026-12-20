-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

describe("About settings", function()
    local quickstart_spec
    local scheduled
    local finished
    local tour_starts
    local disk_usage, ram_usage, cpu_info, stats_reads
    local shown_qr

    before_each(function()
        quickstart_spec = nil
        scheduled = {}
        finished = {}
        tour_starts = 0
        shown_qr = {}
        stats_reads = 0
        disk_usage = { total = 32000000000, used = 8000000000, available = 24000000000 }
        ram_usage = { total = 500000000, used = 300000000, available = 200000000 }
        cpu_info = { model = "i.MX 6", cores = 2,
            current_min_khz = 396000, current_max_khz = 792000, max_khz = 1000000 }
        ZenSpec.replace("util", {
            getFriendlySize = function(bytes)
                if not bytes then return nil end
                if bytes >= 1000000000 then return string.format("%.1f GB", bytes / 1000000000) end
                return string.format("%.1f MB", bytes / 1000000)
            end,
        })

        ZenSpec.fake("gettext")
        ZenSpec.replace("ffi/util", {
            template = function(text, value)
                return (text:gsub("%%1", tostring(value)))
            end,
        })
        ZenSpec.fake("ui/uimanager", {
            show = function(_self, widget) quickstart_spec = widget end,
            nextTick = function(_self, callback) callback() end,
            scheduleIn = function(_self, delay, callback)
                scheduled[#scheduled + 1] = { delay = delay, callback = callback }
            end,
        })
        ZenSpec.replace("modules/settings/utils", {
            get_plugin_version = function() return "1.0.0" end,
            get_koreader_version = function() return "2026.08" end,
            get_device_model_name = function() return "Test device" end,
            get_device_firmware_display = function() return "Test firmware" end,
            get_device_ip_address = function() return nil end,
            get_device_disk_usage = function() stats_reads = stats_reads + 1; return disk_usage end,
            get_device_ram_usage = function() stats_reads = stats_reads + 1; return ram_usage end,
            get_device_cpu_info = function() stats_reads = stats_reads + 1; return cpu_info end,
        })
        ZenSpec.replace("modules/settings/zen_bugreporter", {
            show_dialog = function() end,
        })
        ZenSpec.replace("ui/language", {
            getLangMenuTable = function() return { text = "Language", sub_item_table = { { text = "English" } } } end,
        })
        ZenSpec.replace("ui/elements/common_settings_menu_table", { time = { text = "Time and date" } })
        ZenSpec.replace("common/ui/icons/inline_icon_map", setmetatable({}, {
            __index = function(_self, key) return key end,
        }))
        ZenSpec.replace("common/ui/icon_menu_item", {
            decorate = function(item, icon) item.icon_glyph = icon; return item end,
        })
        ZenSpec.replace("modules/onboarding/screen", {
            new = function(_self, spec) return spec end,
        })
        ZenSpec.replace("modules/onboarding/pages", {
            build_install_pages = function() return { { title = "Setup" } } end,
            finish = function(plugin) finished[#finished + 1] = plugin end,
        })
        ZenSpec.replace("modules/onboarding/tours/menu_tour", {
            start = function() tour_starts = tour_starts + 1 end,
        })
        ZenSpec.replace("modules/settings/zen_support", {
            ZENLABS_URL = "https://zen-labs.org",
            DONATE_URL = "https://ko-fi.com/xzenlabs",
            show = function(url, note) shown_qr[#shown_qr + 1] = { url = url, note = note } end,
        })
        ZenSpec.replace("apps/filemanager/filemanager", {})
        ZenSpec.unload("modules/settings/sections/about_settings")
    end)

    after_each(function()
        ZenSpec.unload("modules/settings/sections/about_settings")
    end)

    it("starts the menu coach after a manually launched Setup Guide closes", function()
        local plugin = {}
        local items = require("modules/settings/sections/about_settings").build({
            config = { _meta = {} },
            plugin = plugin,
        })

        items[5].callback()
        assert.is_table(quickstart_spec)
        quickstart_spec.on_close()

        assert.are.same({ plugin }, finished)
        assert.are.equal(1, #scheduled)
        assert.are.equal(0.35, scheduled[1].delay)

        scheduled[1].callback()
        assert.are.equal(1, tour_starts)
    end)

    it("keeps device details, language and time settings with About", function()
        local items = require("modules/settings/sections/about_settings").build({
            config = {},
            plugin = {},
        })

        local device_items = items[3].sub_item_table
        assert.are.equal(9, #device_items)
        assert.are.equal("Language", device_items[8].text)
        assert.are.same({ { text = "English" } }, device_items[8].sub_item_table)
        assert.are.equal("language", device_items[8].icon_glyph)
        assert.are.equal("Time and date", device_items[9].text)
        assert.are.equal("tbr", device_items[9].icon_glyph)
        assert.are.same({
            "ZenOS: 1.0.0", "Created by Anthony @ ZenLabs", "Device", "Credits", "Setup Guide", "Report a Bug",
            "Support ZenOS",
        }, {
            items[1].text_func(), items[2].text, items[3].text, items[4].text, items[5].text, items[6].text,
            items[7].text,
        })
        assert.truthy(items[4].sub_item_table[1].text:find("zenos-heatmap", 1, true))
    end)

    it("credits ZenLabs and offers a donation QR code without leaving the menu", function()
        local items = require("modules/settings/sections/about_settings").build({
            config = {}, plugin = {},
        })
        local credit, support = items[2], items[7]
        assert.are.equal("settings_zenlabs", credit.icon_glyph)
        assert.are.equal("settings_donate", support.icon_glyph)
        assert.is_true(credit.keep_menu_open)
        assert.is_true(support.keep_menu_open)
        assert.truthy(support.help_text:find("donate", 1, true))

        credit.callback()
        support.callback()
        assert.are.same({ url = "https://zen-labs.org" }, shown_qr[1])
        assert.are.equal("https://ko-fi.com/xzenlabs", shown_qr[2].url)
        assert.truthy(shown_qr[2].note:find("never expected", 1, true))
    end)

    it("reads stats on demand and refreshes root totals and submenu details", function()
        local device_items = require("modules/settings/sections/about_settings").build({
            config = {}, plugin = {},
        })[3].sub_item_table
        assert.are.equal(0, stats_reads)
        assert.are.same({ "Storage", "RAM", "CPU" }, {
            device_items[5].text, device_items[6].text, device_items[7].text,
        })
        assert.are.same({ "settings_storage", "settings_ram", "settings_cpu" }, {
            device_items[5].icon_glyph, device_items[6].icon_glyph, device_items[7].icon_glyph,
        })
        assert.are.same({ "32.0 GB", "500.0 MB", "1.00 GHz" }, {
            device_items[5].mandatory_func(), device_items[6].mandatory_func(), device_items[7].mandatory_func(),
        })
        local disk = device_items[5].sub_item_table_func()
        assert.are.same({ "Remaining: 24.0 GB", "Used: 8.0 GB", "Total: 32.0 GB" }, {
            disk[1].text, disk[2].text, disk[3].text,
        })
        local ram = device_items[6].sub_item_table_func()
        assert.are.same({ "Available: 200.0 MB", "Used: 300.0 MB", "Total: 500.0 MB" }, {
            ram[1].text, ram[2].text, ram[3].text,
        })
        local cpu = device_items[7].sub_item_table_func()
        assert.are.same({ "CPU: i.MX 6", "Cores: 2", "Current clock: 0.40–0.79 GHz", "Maximum clock: 1.00 GHz" }, {
            cpu[1].text, cpu[2].text, cpu[3].text, cpu[4].text,
        })
        assert.are.equal(6, stats_reads)
        assert.is_true(disk[1].keep_menu_open)
        disk_usage.available = 16000000000
        assert.are.equal("Remaining: 16.0 GB", device_items[5].sub_item_table_func()[1].text)
        cpu_info.current_max_khz = cpu_info.current_min_khz
        assert.are.equal("Current clock: 0.40 GHz", device_items[7].sub_item_table_func()[3].text)
        disk_usage.total = 64000000000
        ram_usage.total = 1000000000
        cpu_info.max_khz = 1200000
        assert.are.same({ "64.0 GB", "1.0 GB", "1.20 GHz" }, {
            device_items[5].mandatory_func(), device_items[6].mandatory_func(), device_items[7].mandatory_func(),
        })
    end)

    it("reuses translated labels when displaying detail values", function()
        ZenSpec.replace("gettext", function(text)
            return ({ Available = "Disponible", Total = "Totale", CPU = "Procesador",
                Device = "Dispositivo", ["IP address"] = "Dirección IP" })[text] or text
        end)
        local device_items = require("modules/settings/sections/about_settings").build({
            config = {}, plugin = {},
        })[3].sub_item_table
        local ram = device_items[6].sub_item_table_func()
        assert.are.equal("Disponible: 200.0 MB", ram[1].text)
        assert.are.equal("Totale: 500.0 MB", ram[3].text)
        assert.are.equal("Procesador", device_items[7].text)
        assert.are.equal("Procesador: i.MX 6", device_items[7].sub_item_table_func()[1].text)
        assert.are.equal("Dispositivo: Test device", device_items[2].text_func())
        assert.are.equal("Dirección IP: —", device_items[4].text_func())
    end)

    it("shows unavailable system stats without closing the page", function()
        disk_usage, ram_usage, cpu_info = nil, nil, {}
        local device_items = require("modules/settings/sections/about_settings").build({
            config = {}, plugin = {},
        })[3].sub_item_table
        assert.are.same({ "—", "—", "—" }, {
            device_items[5].mandatory_func(), device_items[6].mandatory_func(), device_items[7].mandatory_func(),
        })
        assert.are.equal("Remaining: —", device_items[5].sub_item_table_func()[1].text)
        assert.are.equal("Used: —", device_items[6].sub_item_table_func()[2].text)
        local cpu = device_items[7].sub_item_table_func()
        assert.are.same({ "CPU: —", "Cores: —", "Current clock: —", "Maximum clock: —" }, {
            cpu[1].text, cpu[2].text, cpu[3].text, cpu[4].text,
        })
        assert.is_true(cpu[3].keep_menu_open)
    end)
end)
