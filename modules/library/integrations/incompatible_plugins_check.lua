-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Detects incompatible plugins and user patches: MANUAL_BLOCK (user informed, init halts), AUTO_DISABLE
-- (disabled, restart prompted), USER_CHOICE (Kindle HID Passthrough or ZenOS Bluetooth, asked once),
-- NOTICE (ScreenLockPin: told once, left enabled).

-- Returns the plugin directory for an already-loaded sentinel module.
local function get_dir_from_loaded(sentinel)
    local mod = package.loaded[sentinel]
    if not mod then return nil end
    local src
    if type(mod) == "table" then
        for _k, v in pairs(mod) do
            if type(v) == "function" then
                local info = debug.getinfo(v, "S")
                src = info and info.source
                break
            end
        end
    elseif type(mod) == "function" then
        local info = debug.getinfo(mod, "S")
        src = info and info.source
    end
    if src and src:sub(1, 1) == "@" then
        local dir = src:sub(2):match("^(.*)/[^/]+%.lua$")
        return dir and (dir .. "/")
    end
end

-- e.g. "/path/to/appearance.koplugin/lib/" -> "appearance"
local function get_folder_key(dir)
    if not dir then return nil end
    return dir:match("^.*/([^/]+)%.koplugin/")
end

-- Lists each directory once; returns a set of entry names (empty if unreadable).
local function list_dir(lfs, dir)
    local names = {}
    pcall(function()
        for entry in lfs.dir(dir) do names[entry] = true end
    end)
    return names
end

-- Runs before ConfigManager loads, so read the persisted config directly
-- (shared with the brand-migration parse; avoids loading gettext-capturing modules).
local function zen_config()
    local ok, config = pcall(function()
        local BrandMigration = require("common/core/brand_migration")
        return BrandMigration.readConfigData(require("datastorage"):getSettingsDir()
            .. "/" .. BrandMigration.SETTINGS_DIR .. "/config.lua")
    end)
    return ok and config or nil
end

local function any_zen_frontlight_automation_enabled()
    local config = zen_config()
    local features = config and config.features
    if type(features) ~= "table" then return false end
    local brightness = config.brightness_schedule
    local warmth = config.warmth_schedule
    return features.brightness_schedule == true
        or features.warmth_schedule     == true
        or features.night_mode_schedule == true
        or type(brightness) == "table" and brightness.use_mode_values == true
        or type(warmth) == "table" and warmth.use_mode_values == true
end

-- Project: Title loads this unique module before checking its requirements,
-- including when it self-disables because CoverBrowser is enabled.
local function is_pt_detected()
    return package.loaded["ptutil"] ~= nil
end

-- Plugins that ZenOS will auto-disable (writes plugins_disabled, requires restart).
local AUTO_DISABLE = {
    {
        sentinel = "sui_core",
        label = "Simple UI",
        fallback_key = "simpleui",
        folder_key = "simpleui",
    },
    {
        sentinel = "modules/vos",
        label = "Visual Overhaul Suite (VOS)",
        fallback_key = "vos",
        folder_key = "vos",
    },
    {
        sentinel = "quickmenu",
        label = "QuickMenu",
        fallback_key = "quickmenu",
        folder_key = "quickmenu",
    },
    {
        sentinel = "lib/setting",
        label = "Appearance",
        fallback_key = "appearance",
        folder_key = "appearance",
        expected_folder_key = "appearance",
    },
    {
        sentinel = "burrow_util",
        label = "Burrow",
        fallback_key = "burrow",
        folder_key = "burrow",
    },
    {
        sentinel = "qui_utils",
        label = "QuickUI",
        fallback_key = "quickui",
        folder_key = "quickui",
    },
    {
        sentinel = "readermenuredesign_installer",
        label = "Reader Menu Redesign",
        fallback_key = "zzz-readermenuredesign",
        folder_key = "zzz-readermenuredesign",
    },
    {
        sentinel = "custom_shortcut_manager",
        label = "Shortcuts Toolbar",
        fallback_key = "shortcutstoolbar",
        folder_key = "shortcutstoolbar",
    },
    {
        sentinel = "neo_i18n",
        label = "Neo QuickSettings",
        fallback_key = "neo_quicksetting",
        folder_key = "neo_quicksetting",
        expected_folder_key = "neo_quicksetting",
    },
    {
        sentinel = "ui/menu_shell",
        label = "Modern Menu",
        fallback_key = "modern_menu",
        folder_key = "modern_menu",
        expected_folder_key = "modern_menu",
    },
    {
        sentinel = "aleph_prefs",
        label = "Aleph",
        fallback_key = "aleph",
        folder_key = "aleph",
    },
}

local AUTO_DISABLE_PATCHES = {
    "2---stretched-covers.lua",
    "2--disable-all-CB-widgets.lua",
    "2--disable-all-PT-widgets.lua",
    "2--rounded-covers.lua",
    "2--stretched-rounded-covers.lua",
    "2-navbar-vos.lua",
    "2-new-collections-star.lua",
    "2-new-progress-bar-colored.lua",
    "2-new-progress-bar.lua",
    "2-pages-badge.lua",
    "2-percent-badge.lua",
    "2-rounded-folder-covers.lua",
    "2-series-indicator.lua",
    "20-faded-finished-books.lua",
    "2-quick-settings.lua",
    "2-automatic-book-series.lua",
    "2-ui-font.lua",
    "2-custom-navbar.lua",
    "2-customize-highlight-colors.lua",
    "2-browser-double-tap.lua",
    "2-browser-hide-underline.lua",
    "2-browser-up-folder.lua",
    "2-coverimage-eink-optimize.lua",
    "2-disable-top-menu-zones.lua",
    "2-filemanager-titlebar.lua",
    "2-menu-size.lua",
    "2-new-status-icons.lua",
    "2-non-blocking-wifi.lua",
    "2-screensaver-chapter.lua",
    "2-screensaver-cover.lua",
    "2-series-badge-numbered.lua",
    "2-statusbar-better-compact.lua",
    "2-statusbar-cycle-presets.lua",
}

-- Set once the user picks Kindle HID Passthrough over Bluetooth in ZenOS.
local KEEP_PASSTHROUGH = "zen_keep_kindle_hid_passthrough"

-- Zen Bluetooth runs the passthrough's uninstaller and restarts the Kindle; a failed removal asks again.
local function offer_bluetooth_choice()
    local UIManager = require("ui/uimanager")
    local _ = require("gettext")
    UIManager:show(require("ui/widget/confirmbox"):new{
        text = _("Kindle HID Passthrough is installed and conflicts with Bluetooth in ZenOS. Which one should handle your Bluetooth devices?")
            .. "\n\n" .. _("Zen Bluetooth uninstalls Kindle HID Passthrough and restarts the Kindle. Remotes and controllers will need pairing again."),
        dismissable = false,
        ok_text = _("Zen Bluetooth"),
        cancel_text = _("HID Passthrough"),
        ok_callback = function()
            require("modules/interface/bluetooth/adapters/kindle").removeConflict(offer_bluetooth_choice)
        end,
        cancel_callback = function()
            G_reader_settings:saveSetting(KEEP_PASSTHROUGH, true)
            G_reader_settings:flush()
            UIManager:broadcastEvent(require("ui/event"):new("Restart"))
        end,
    })
end

-- Set once the user knows ScreenLockPin and the ZenOS PIN are separate locks.
local PIN_NOTICE = "zen_screenlockpin_notice"

local function notice_screenlockpin(enabled)
    if not enabled then
        if G_reader_settings:isTrue(PIN_NOTICE) then G_reader_settings:delSetting(PIN_NOTICE) end
        return
    end
    if G_reader_settings:isTrue(PIN_NOTICE) then return end
    G_reader_settings:saveSetting(PIN_NOTICE, true)
    local UIManager = require("ui/uimanager")
    UIManager:scheduleIn(0.5, function()
        local _ = require("gettext")
        UIManager:show(require("ui/widget/infomessage"):new{
            text = _("ScreenLockPin is enabled, and ZenOS now has its own PIN lock. With both on, you enter two PINs.")
                .. "\n\n" .. _("To switch, disable ScreenLockPin and set a PIN in Zen Settings > General > Screen lock PIN."),
        })
    end)
end

local function apply_incompatible_plugins_check()
    local logger = require("common/core/zen_logger").new("incompatible_plugins_check")

    -- Manual-block check: inform user and halt init without touching anything.
    if is_pt_detected() then
        logger.warn("Incompatible plugins or patches detected")
        local UIManager = require("ui/uimanager")
        UIManager:scheduleIn(0.5, function()
            local _ = require("gettext")
            local InfoMessage = require("ui/widget/infomessage")
            UIManager:show(InfoMessage:new{
                text = _("Project: Title is not compatible with ZenOS.")
                    .. "\n\n" .. _("Please delete the Project: Title plugin from your plugins folder and restart KOReader."),
                show_icon = false,
            })
        end)
        return true
    end
    if not G_reader_settings then
        logger.warn("Incompatible plugin check could not run")
        return false
    end

    local disabled_list = G_reader_settings:readSetting("plugins_disabled")
    if type(disabled_list) ~= "table" then disabled_list = {} end

    local needs_restart = false
    local incompatibility_detected = false
    local disabled_labels = {}
    local lfs = require("libs/libkoreader-lfs")
    local installed_folders = require("common/core/third_party").installedPlugins()

    for _i, entry in ipairs(AUTO_DISABLE) do
        local sentinel_loaded = package.loaded[entry.sentinel] ~= nil
        local folder_installed = entry.folder_key and installed_folders[entry.folder_key] ~= nil
        local folder_enabled = folder_installed and disabled_list[entry.folder_key] == nil
        if sentinel_loaded or folder_enabled then
            local dir = get_dir_from_loaded(entry.sentinel)
            local folder_key = folder_enabled and entry.folder_key or get_folder_key(dir)
            if entry.expected_folder_key and folder_key ~= entry.expected_folder_key then
                logger.dbg("Compatibility state", entry.label,
                    "| loaded=false | source=" .. tostring(dir))
            else
                incompatibility_detected = true
                folder_key = folder_key or entry.folder_key or entry.fallback_key
                local already_disabled = disabled_list[folder_key] ~= nil
                logger.dbg("Compatibility state", entry.label,
                    "| loaded=" .. tostring(sentinel_loaded),
                    "| installed=" .. tostring(folder_installed),
                    "| folder_key=" .. tostring(folder_key),
                    "| already_disabled=" .. tostring(already_disabled))
                if already_disabled then
                    -- In disabled_list but still loaded: bad state, force restart.
                    logger.dbg(entry.label, "is disabled but still loaded; forcing restart")
                    disabled_labels[#disabled_labels + 1] = entry.label
                    needs_restart = true
                else
                    logger.dbg("Disabling", entry.label, "| key=" .. folder_key)
                    disabled_list[folder_key] = true
                    disabled_labels[#disabled_labels + 1] = entry.label
                    needs_restart = true
                end
            end
        end
    end

    local ok_userpatch, userpatch = pcall(require, "userpatch")
    local execution_status = ok_userpatch and userpatch and userpatch.execution_status
    if type(execution_status) == "table" then
        local patches_enabled = type(userpatch.arePatchesDisabled) ~= "function"
            or not userpatch.arePatchesDisabled()
        local patch_dir = require("datastorage"):getDataDir() .. "/patches"
        local patch_files = patches_enabled and list_dir(lfs, patch_dir) or {}
        for _i, filename in ipairs(AUTO_DISABLE_PATCHES) do
            local source = patch_dir .. "/" .. filename
            local installed_and_enabled = patch_files[filename]
                and lfs.attributes(source, "mode") == "file"
            if execution_status[filename] ~= nil or installed_and_enabled then
                incompatibility_detected = true
                if os.rename(source, source .. ".disabled") then
                    logger.dbg("Disabling incompatible user patch", filename)
                    disabled_labels[#disabled_labels + 1] = filename
                    needs_restart = true
                else
                    logger.dbg("Unable to disable incompatible user patch", filename)
                end
            end
        end
    end

    -- Disable autowarmth when Zen controls a schedule or mode value (they conflict).
    if package.loaded["suntime"] ~= nil and disabled_list["autowarmth"] == nil
            and any_zen_frontlight_automation_enabled() then
        incompatibility_detected = true
        local dir = get_dir_from_loaded("suntime")
        local folder_key = get_folder_key(dir) or "autowarmth"
        logger.dbg("Disabling autowarmth | key=" .. folder_key)
        disabled_list[folder_key] = true
        disabled_labels[#disabled_labels + 1] = "Auto warmth and night mode"
        needs_restart = true
    end

    -- Kindle HID Passthrough holds the radio whether or not its daemon or KOReader plugin is
    -- enabled, and is not ours to disable: any trace of it counts until the user has chosen.
    local keep_passthrough = G_reader_settings:isTrue(KEEP_PASSTHROUGH)
    local choose_bluetooth = false
    if require("modules/interface/bluetooth/adapters/kindle_hid").passthrough() then
        incompatibility_detected = true
        choose_bluetooth = not keep_passthrough
        logger.dbg("Compatibility state", "Kindle HID Passthrough", "| kept=" .. tostring(keep_passthrough))
    elseif keep_passthrough then
        G_reader_settings:delSetting(KEEP_PASSTHROUGH) -- gone: a later install asks again
    end

    if incompatibility_detected then
        logger.warn("Incompatible plugins or patches detected")
    else
        logger.info("No incompatible plugins or patches detected")
    end

    if not needs_restart then
        -- Asked only once nothing else waits on a restart; init halts until the choice restarts.
        if choose_bluetooth then
            require("ui/uimanager"):scheduleIn(0.5, function()
                pcall(function() require("common/core/i18n").install() end) -- main.lua skips it on a halt
                offer_bluetooth_choice()
            end)
        end
        if not choose_bluetooth then
            notice_screenlockpin(installed_folders.screenlockpin ~= nil and disabled_list.screenlockpin == nil)
        end
        return choose_bluetooth
    end

    G_reader_settings:saveSetting("plugins_disabled", disabled_list)
    G_reader_settings:flush()

    local UIManager = require("ui/uimanager")
    UIManager:scheduleIn(0.5, function()
        local _ = require("gettext")
        local ConfirmBox = require("ui/widget/confirmbox")
        local Event = require("ui/event")
        UIManager:show(ConfirmBox:new{
            text         = _("Incompatible plugins and patches have been disabled:") .. "\n" .. table.concat(disabled_labels, "\n"),
            dismissable  = false,
            no_ok_button = true,
            cancel_text  = _("Restart now"),
            cancel_callback = function()
                UIManager:broadcastEvent(Event:new("Restart"))
            end,
        })
    end)
    return true
end

return { apply = apply_incompatible_plugins_check }
