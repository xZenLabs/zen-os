-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Run the on-disk identity bridge before loading any normal Zen modules. The
-- legacy package returns an inert plugin for this boot, then restarts as ZenOS.
local BrandMigration = require("common/core/brand_migration")
local _brand_startup = BrandMigration.detectStartup(debug.getinfo(1, "S").source)
if _brand_startup.inert then
    local WidgetContainer = require("ui/widget/container/widgetcontainer")
    local BrandMigrationPlugin = WidgetContainer:extend{
        name = _brand_startup.plugin_dir == BrandMigration.PLUGIN_DIR
            and BrandMigration.PLUGIN_ID or BrandMigration.LEGACY_PLUGIN_ID,
        is_doc_only = false,
    }

    function BrandMigrationPlugin:init()
        _brand_startup = BrandMigration.performPending(_brand_startup)
        BrandMigration.notify(_brand_startup)
    end

    function BrandMigrationPlugin:deletePluginSettings()
        pcall(BrandMigration.deletePluginSettings)
        return true
    end

    return BrandMigrationPlugin
end

require("common/core/module_searcher").install()
local ZenLogger = require("common/core/zen_logger")
local logger = ZenLogger.new("main")

-- This must happen before loading ZenOS modules: Simple UI installs a
-- conflicting common/core/i18n module during its own startup.
local _incompatible_plugins_restart_required = false
do
    logger.info("Checking incompatible plugins before startup")
    -- lint: allow pcall-require a broken check must not keep ZenOS from starting
    local ok_compat, incompatible_check = pcall(require,
        "modules/library/integrations/incompatible_plugins_check")
    if not ok_compat then
        logger.warn("Incompatible-plugin check failed:", incompatible_check)
    elseif type(incompatible_check) == "table" then
        _incompatible_plugins_restart_required = incompatible_check.apply()
    end
end

-- Install i18n before Zen modules capture gettext-backed labels.
local i18n
if _incompatible_plugins_restart_required then
    -- KOReader may still call onCloseWidget on this inert plugin instance.
    i18n = { install = function() end, refresh = function() end }
else
    i18n = require("common/core/i18n")
    i18n.install()
    require("common/ui/status_bar_registry").install()
    require("common/core/plugin_api").install()
    -- At plugin load, before any plugin starts, so a crash in another one counts too.
    require("common/core/recovery").startBoot()
end

local WidgetContainer = require("ui/widget/container/widgetcontainer")
-- The modules/ code common/ calls, by name: common/ never requires modules/.
require("common/core/optional_provider").register(require("modules/providers"))

local ConfigManager = require("config/manager")
-- Features hand config their own steps before it loads: config/ never requires modules/.
for _i, owner in ipairs({ "modules/library/home/config_steps", "modules/interface/app_launcher/store",
        "modules/interface/app_launcher/plugin_scan", "modules/reader/page_browser/tabs" }) do
    ConfigManager.register(require(owner).config_steps)
end
local _startup_config = ConfigManager.load()
-- After config loads: the start order and event handlers, with every module they bind up front.
local Lifecycle = require("modules/lifecycle")

-- Absolute path to this plugin's root directory (shared module resolves relative paths).
local _plugin_root = require("common/core/plugin_root")
local Boot = require("common/core/boot")
local zen_update_icon = Boot.install(_startup_config, _plugin_root)
require("modules/library/home/components/registry").install()
Boot.guardTimers()

-- One per FileManager and per ReaderUI; features get the first (common/core/loader).
---@class ZenPlugin
---@field name string
---@field path string set by KOReader's PluginLoader, which also copies in _meta.lua's fields
---@field version string
---@field config ZenConfig
---@field ui table the FileManager or ReaderUI this instance belongs to
---@field document table? the open book, in a ReaderUI's instance
---@field _zen_shared table? per-instance shared values (common/core/shared_state)
---@field _zen_shared_registry table?
---@field _zenos_brand_inert boolean? set while the brand check keeps this instance inert
---@field saveConfig fun(self: ZenPlugin) from modules/lifecycle, like the start and event handlers
---@field onDispatcherRegisterActions fun(self: ZenPlugin) from common/core/dispatch
---@field onToggleZenMode fun(self: ZenPlugin): boolean
---@field onToggleLockdownMode fun(self: ZenPlugin): boolean
---@field onToggleIncognitoMode fun(self: ZenPlugin): boolean
---@field onToggleReaderTopStatusBar fun(self: ZenPlugin): boolean
---@field onToggleReaderThemes fun(self: ZenPlugin): boolean
---@field onToggleReaderBottomStatusBar fun(self: ZenPlugin): boolean
---@field onToggleReaderStatusBars fun(self: ZenPlugin): boolean
---@field onShowZenUIHome fun(self: ZenPlugin): boolean
---@field onShowZenUILibrary fun(self: ZenPlugin): boolean
---@field onShowZenUIAuthors fun(self: ZenPlugin): boolean
---@field onShowZenUISeries fun(self: ZenPlugin): boolean
---@field onShowZenUITags fun(self: ZenPlugin): boolean
---@field onShowZenUITag fun(self: ZenPlugin, tag?: string): boolean
---@field onShowZenUIStats fun(self: ZenPlugin): boolean
---@field onShowZenUIBatteryStats fun(self: ZenPlugin): table
---@field onShowZenUIFolder fun(self: ZenPlugin, folder?: string): boolean
---@field onZenUIKOSyncSync fun(self: ZenPlugin): boolean
---@field onShowZenUIToc fun(self: ZenPlugin): boolean
---@field onShowZenUIAnnotationViewer fun(self: ZenPlugin): boolean
---@field onShowZenUIPageBrowser fun(self: ZenPlugin): boolean
---@field onShowZenUIAnnotations fun(self: ZenPlugin): boolean
---@field onShowZenUIBookmarks fun(self: ZenPlugin): boolean
---@field onShowZenUIHighlights fun(self: ZenPlugin): boolean
---@field onShowZenUIBookSwitcher fun(self: ZenPlugin): boolean
---@field onShowZenUIPinnedPages fun(self: ZenPlugin): boolean
---@field onZenUILockScreen fun(self: ZenPlugin): boolean
---@field onZenUIUnlockScreen fun(self: ZenPlugin): boolean
---@field onZenUIEnablePinLock fun(self: ZenPlugin): boolean
---@field onZenUIDisablePinLock fun(self: ZenPlugin): boolean
---@field onZenUITogglePinLock fun(self: ZenPlugin): boolean
---@field onZenUIToggleNextLock fun(self: ZenPlugin): boolean
local ZenUI = WidgetContainer:extend{
    name = "zenos",
    is_doc_only = false,
}

require("common/core/dispatch").install(ZenUI)

Lifecycle.install(ZenUI, {
    brand_startup = _brand_startup,
    restart_required = _incompatible_plugins_restart_required,
    i18n = i18n,
    update_icon = zen_update_icon,
})

return ZenUI
