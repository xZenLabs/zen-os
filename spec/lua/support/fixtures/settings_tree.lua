-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- The real Zen Settings tree from settings.build, with the device and outward actions stubbed.
-- Call it inside a test: every stub is undone after it. `opts` turns on hardware and features
-- (bt, color, light, android, rakuyomi, zenpm, features = { name = true }); `opts.rich` turns on all.
-- Each call unloads ZenOS modules first, so stub them after it.
local RICH = {
    bt = true, color = true, light = true, rakuyomi = true, zenpm = true,
    features = { quick_settings = true, custom_icons_enabled = true, lockdown_mode = true, zen_mode = true,
        night_mode_schedule = true, brightness_schedule = true, warmth_schedule = true },
}

-- Any field is a no-op; `fields` win.
local function inert(fields)
    return setmetatable(fields or {}, { __index = function() return function() end end })
end

-- Unknown capability questions answer false, like an old KOReader without the method.
local function permissive(t)
    local known = getmetatable(t).__index
    setmetatable(t, { __index = function(self, key)
        local value
        if type(known) == "function" then value = known(self, key) elseif known then value = known[key] end
        if value == nil and type(key) == "string" then return function() return false end end
        return value
    end })
    return t
end

-- ZenOS modules keep the device and capabilities they loaded with, and these KOReader ones read the
-- device at load: each build loads them afresh. Scale keeps the helper's REFERENCE.
local KOREADER_DEVICE_AT_LOAD = { "ui/elements/common_settings_menu_table", "apps/reader/modules/readerfooter" }
local function unload()
    for name in pairs(package.loaded) do
        if (name:find("^modules/") or name:find("^common/")) and name ~= "common/ui/scale" then ZenSpec.unload(name) end
    end
    for _i, name in ipairs(KOREADER_DEVICE_AT_LOAD) do ZenSpec.unload(name) end
end

return function(opts)
    opts = opts or {}
    if opts.rich then opts = RICH end
    unload()
    local reader_settings = require("luasettings"):open(ZenSpec.root .. "/spec/.no-such-settings.lua")
    reader_settings.flush = function() end
    reader_settings:saveSetting("screensaver_message_vertical_position", 50) -- older KOReader seeds it at startup
    ZenSpec.stub(_G, { G_reader_settings = reader_settings, G_defaults = require("luadefaults"):open() })
    local powerd = inert({ fl_max = 100, fl_warmth_min = 0, fl_warmth_max = 100 })
    local device = permissive(require("fakes/device")({
        screen = {
            device = {},
            isColorEnabled = function() return opts.color == true end,
            isColorScreen = function() return opts.color == true end,
        },
        powerd = powerd,
        model = "spec",
        firmware_rev = 30, -- Android API level, compared at load by KOReader's settings table
        getPowerDevice = function() return powerd end,
        hasColorScreen = function() return opts.color == true end,
        hasFrontlight = function() return opts.light == true end,
        hasNaturalLight = function() return opts.light == true end,
        isAndroid = function() return opts.android == true end,
        isTouchDevice = function() return true end,
    }))
    permissive(device.screen)
    ZenSpec.replace("device", device)
    ZenSpec.replace("document/canvascontext", require("fakes/device")({
        getWidth = function() return 600 end, getHeight = function() return 800 end }))
    ZenSpec.fake("ui/uimanager")
    -- KOReader replaces strcoll on its first call, which would outlive the spec; the font list sorts with it.
    ZenSpec.stub("ffi/util", { strcoll = function(a, b) return a < b end })
    for _i, name in ipairs({ "modules/settings/apply", "modules/settings/zen_updater", "ui/network/manager" }) do
        ZenSpec.replace(name, inert())
    end
    ZenSpec.replace("modules/interface/bluetooth/bluetooth", inert({
        isAvailable = function() return opts.bt == true end,
        getCachedState = function() return nil end,
        isEnabled = function() return false end,
    }))
    if opts.android then
        ZenSpec.replace("android", inert({ settings = inert(), timeout = inert() }))
        -- Its load reads Android's ffi constants.
        ZenSpec.replace("ui/elements/timeout_android", { getTimeoutMenuTable = function() return { text = "Timeout" } end })
    end
    ZenSpec.replace("common/device/hid_keys", inert({ supported = function() return opts.android == true end }))
    ZenSpec.replace("common/device/color_style", inert({
        isSupported = function() return opts.color == true end,
        isVivid = function() return false end,
    }))
    ZenSpec.replace("apps/reader/readerui", {})
    ZenSpec.replace("apps/filemanager/filemanager", {})
    ZenSpec.stub("pluginloader", {
        loaded_plugins = {},
        genPluginManagerSubItem = function() return { { text = "Plugin" } } end,
        getPluginInstance = function(_self, name) return opts.zenpm and name == "zenpm" and {} or nil end,
    })
    ZenSpec.stub("modules/library/integrations/rakuyomi", {
        is_available = function() return opts.rakuyomi == true end,
    })
    ZenSpec.stub("modules/settings/utils", {
        get_koreader_version = function() return "v-spec" end,
        get_device_model_name = function() return "spec" end,
        get_device_firmware_display = function() return "fw" end,
        get_device_ip_address = function() return "10.0.0.1" end,
        get_device_disk_usage = function() return { total = 100, used = 40, available = 60 } end,
        get_device_ram_usage = function() return { total = 10, used = 4, available = 6 } end,
        get_device_cpu_info = function() return { name = "cpu", cores = 4, max_khz = 1000000 } end,
        get_last_dir = function() return "/last" end,
        get_current_dir = function() return "/current" end,
    })
    local util = require("util")
    local config = util.tableDeepCopy(require("config/defaults"))
    for key, value in pairs(opts.features or {}) do config.features[key] = value end
    local plugin = setmetatable({ config = config, _meta = { version = "9.9.9" } }, { __index = function(_t, key)
        if type(key) == "string" and not key:find("^_") then return function() end end
    end })
    return {
        root = require("modules/settings/settings").build(plugin).sub_item_table,
        config = config,
        plugin = plugin,
    }
end
