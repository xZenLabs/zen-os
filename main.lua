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
local BatteryStats = require("common/device/battery_stats")
-- Up front: deletePluginSettings runs after KOReader has deleted the plugin's files.
local KindleHid = require("modules/interface/bluetooth/adapters/kindle_hid")
local _startup_config = ConfigManager.load()
local Loader = require("common/core/loader")
local manifest = require("modules/manifest")
local Recovery = require("common/core/recovery")
local zen_updater   = require("modules/settings/zen_updater")
local FirstRun = require("modules/onboarding/first_run")
local OnboardingFlow = require("modules/onboarding/flow")
local MenuTabs = require("modules/interface/menu_tabs")

-- Absolute path to this plugin's root directory (shared module resolves relative paths).
local _plugin_root = require("common/core/plugin_root")
local Boot = require("common/core/boot")
local zen_update_icon = Boot.install(_startup_config, _plugin_root)
require("modules/library/home/components/registry").install()
Boot.guardTimers()

local _process_init_done = false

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
local ZenUI = WidgetContainer:extend{
    name = "zenos",
    is_doc_only = false,
}

require("common/core/dispatch").install(ZenUI)

function ZenUI:saveConfig()
    ConfigManager.save(self.config)
end

function ZenUI:_initModules()
    local started_at = os.clock()
    Loader.boot(manifest, self, Recovery.safe_mode)
    logger.perf("Features applied", (os.clock() - started_at) * 1000)
end

-- Launcher entries for sibling apps: logged, never fatal.
local function ensure_launcher_entry(method, failed, added)
    local ok, added_or_error = pcall(function()
        return require("modules/interface/app_launcher/model")[method]()
    end)
    if not ok then
        logger.warn(failed, added_or_error)
    elseif added_or_error then
        logger.info(added)
    end
end

-- Once per process: launcher entries and the Kindle launcher script.
local function process_upkeep(config)
    local icon_utils = require("common/ui/icons/icon_utils")
    icon_utils.copyDefaultCustomTabIcon(icon_utils.pluginDir(), config and config.navbar)
    ensure_launcher_entry("ensure_zenpm_launcher_entry", "ZenPM launcher integration failed:", "Added ZenPM to the launcher")
    ensure_launcher_entry("ensure_zenfm_launcher_entry", "ZenFM launcher integration failed:", "Added ZenFM to the launcher")
    require("ui/uimanager"):nextTick(function()
        if _plugin_root and require("device"):isKindle() then
            local ok, installed, err = pcall(function()
                return require("common/device/kindle_launcher").install(
                    _plugin_root, "/mnt/us/documents/ZenReader.sh")
            end)
            if not ok or not installed then
                logger.warn("Kindle launcher install failed:", err or installed)
            end
        end
        ensure_launcher_entry("ensure_zenpm_plugin_entries", "ZenPM plugin launcher integration failed:",
            "Added newly installed ZenPM plugins to the launcher")
    end)
end

function ZenUI:init()
    local brand_state = BrandMigration.checkRootConflict(_brand_startup)
    if brand_state.inert then
        self._zenos_brand_inert = true
        BrandMigration.notify(brand_state)
        return
    end
    BrandMigration.installLegacyRuntimeAliases(self)
    local started_at = os.clock()
    if _incompatible_plugins_restart_required then
        logger.warn("ZenOS initialization skipped; restart required after disabling incompatible plugins")
        return
    end
    i18n.refresh()
    -- KOReader builds a ZenUI per FileManager/ReaderUI; process-wide work runs for the first.
    local first_instance = not _process_init_done
    -- After the inert and incompatible-plugin returns: their restarts never count as crashes.
    if first_instance then Recovery.startBoot() end
    -- Migrations already ran at module load; instances share the live config.
    self.config = ConfigManager.get() or ConfigManager.load()
    if first_instance then
        require("modules/reader/annotations/book_note").install()
    end
    -- Per instance: a later one retries what failed, or restarts what deletePluginSettings stopped.
    local sync_ok, sync_err = pcall(function() require("common/reader/default_sync").install() end)
    if not sync_ok then logger.warn("Reader default sync init failed", sync_err) end
    BatteryStats.start()
    local hid_ok, hid_err = pcall(function() require("common/device/hid_keys").init() end)
    if not hid_ok then logger.warn("HID keys init failed", hid_err) end
    _G.__ZEN_UI_LIBRARY_FONT_CFG = self.config and self.config.library_font or nil
    MenuTabs.attach(self)
    if first_instance then
        _process_init_done = true
        local recovered = ConfigManager.takeRecovery()
        if recovered then Recovery.configRecovered(recovered) end
        process_upkeep(self.config)
    end
    self:onDispatcherRegisterActions()
    -- Initialize updater state; release metadata stays live-only.
    if first_instance then zen_updater.init_banner() end

    -- Clamp persisted list items-per-page before any browser reads it,
    -- so covers stay legible regardless of where it was set (ZenOS,
    -- KOReader's coverbrowser, or a legacy save).
    pcall(function() require("common/books/cover_utils").getFilesPerPage() end)

    -- Saved before features apply, so a start that fails there does not replay the backups.
    if FirstRun.apply(self) then self:saveConfig() end

    self:_initModules()
    -- Boot failures show with the first instance; a deferred batch with the reader it loaded for.
    local failed = Loader.takeFailures()
    if failed then Recovery.featuresFailed(failed) end
    -- Last-file startup caches document methods before class patches load.
    if self.ui.rolling and self.document and self.document.setupCallCache then
        self.document:setupCallCache()
    end
    -- TBR is a normal KOReader collection; create it for standard pickers.
    pcall(function()
        local tbr_index = require("common/books/tbr_index")
        tbr_index.ensureCollection()
        if not self.config._meta.tbr_collection_migrated then
            tbr_index.scheduleAudit(nil, function()
                if tbr_index.isAuditComplete() then
                    tbr_index.getAll({ include_new = false })
                    tbr_index.refreshViews(self)
                end
            end)
        end
    end)
    logger.perf("Core initialization completed", (os.clock() - started_at) * 1000)

    -- One write for the start-up screens' flags, before any screen is up.
    if OnboardingFlow.run(self) then self:saveConfig() end

    MenuTabs.install(zen_update_icon, first_instance)
    if self.ui and self.ui.menu and self.ui.menu.registerToMainMenu then
        self.ui.menu:registerToMainMenu(self)
    end
    -- Startup update check; resume and NetworkConnected re-arm it later.
    if first_instance then zen_updater.schedule_wakeup_check() end

    -- Signal that ZenOS is loaded while retaining the legacy integration event.
    local ok_um, UIManager = pcall(require, "ui/uimanager")
    local ok_ev, Event = pcall(require, "ui/event")
    if ok_um and ok_ev then
        UIManager:broadcastEvent(Event:new("ZenUIReady"))
        UIManager:broadcastEvent(Event:new("ZenOSReady"))
    end
end

-- addToMainMenu is a no-op: modules/interface/menu_tabs adds the tabs to FileManagerMenu and ReaderMenu.
function ZenUI:addToMainMenu(menu_items) -- luacheck: ignore
end

-- Unpause the shared minute heartbeat once the wake display settles.
local function resume_clock_timer()
    require("common/core/clock_timer").resume()
end

-- "flush" writes pending library snapshots; "cancel" drops them for good.
local function item_table_cache_persist(action)
    local FileChooser = package.loaded["ui/widget/filechooser"]
    local fn = FileChooser and FileChooser["_zen_" .. action .. "_item_table_cache_persist"]
    if type(fn) == "function" then fn(FileChooser) end
end

local function invalidate_annotation_quotes(plugin)
    local ok_quotes, HomeQuotes = pcall(require, "modules/library/home/quotes") -- lint: allow pcall-require rule 7
    if ok_quotes and HomeQuotes and HomeQuotes.invalidateAnnotations then
        -- Reader events concern the open document; FM has none, so invalidate all.
        local document = plugin.ui and plugin.ui.document
        HomeQuotes.invalidateAnnotations(document and document.file or nil)
    end
    local ok_shared, SharedState = pcall(require, "common/core/shared_state") -- lint: allow pcall-require rule 7
    local home = ok_shared and SharedState.get(plugin, "home") or nil
    if home and type(home.refreshDateDependentActive) == "function" then
        home.refreshDateDependentActive(true)
    end
end

local function close_zen_standalone_views(shared)
    if type(shared) ~= "table" then return end
    for _i, key in ipairs({ "group_view", "home" }) do
        local view = shared[key]
        if view and type(view.closeAll) == "function" then
            local ok, err = pcall(view.closeAll)
            if not ok then
                logger.warn("failed to close standalone view", key, err)
            end
        end
    end
end

-- The battery curve marks charging, Bluetooth and Wi-Fi periods. ZenOS broadcasts
-- BluetoothStateChanged, kobo.koplugin RefreshAdditionalContent; NetworkStateChanged is
-- ZenOS's non-blocking Wi-Fi switching on or off without a connection.
local function charging_changed() BatteryStats.chargingChanged() end
local function bluetooth_changed() BatteryStats.bluetoothChanged() end
local function wifi_changed() BatteryStats.wifiChanged() end

-- KOReader events. Old code can meet a new tree after an update swap: the ZenOS requires
-- that may fail there stay in pcall (ARCHITECTURE.md, rule 7).
local HANDLERS = {
    -- On resume: schedule a background update check (if due + Wi-Fi on).
    onResume = function(self)
        BatteryStats.resume()
        zen_updater.schedule_wakeup_check()
        local ok_incognito, Incognito = pcall(require, "modules/system/incognito_mode") -- lint: allow pcall-require rule 7
        if ok_incognito and type(Incognito.onResume) == "function" then
            Incognito.onResume(self)
        end
        local UIManager = require("ui/uimanager")
        UIManager:unschedule(resume_clock_timer)
        UIManager:scheduleIn(2, resume_clock_timer)
        require("modules/interface/bluetooth/bluetooth").onResume()
        require("common/device/hid_keys").rescanSoon()
    end,
    -- On suspend: cancel the pending timer so checks don't run while asleep.
    onSuspend = function()
        BatteryStats.suspend()
        zen_updater.cancel_wakeup_check()
        item_table_cache_persist("flush")
        require("ui/uimanager"):unschedule(resume_clock_timer)
        require("common/core/clock_timer").pause()
        require("modules/interface/bluetooth/bluetooth").onSuspend()
        require("common/device/hid_keys").stopRescan()
        local ok_incognito, Incognito = pcall(require, "modules/system/incognito_mode") -- lint: allow pcall-require rule 7
        if ok_incognito and type(Incognito.onSuspend) == "function" then
            Incognito.onSuspend()
        end
    end,
    -- Input hotplug (uevent): open a HID remote's node and apply its button mappings.
    onEvdevInputInsert = function(_self, path) require("common/device/hid_keys").onInsert(path) end,
    onEvdevInputRemove = function(_self, path) require("common/device/hid_keys").onRemove(path) end,
    onAnnotationsModified = invalidate_annotation_quotes,
    onCloseDocument = invalidate_annotation_quotes,
    onBookMetadataChanged = function(self)
        pcall(function() require("common/books/tbr_index").invalidateStatusCache() end)
        local home = self._zen_shared and self._zen_shared.home
        if home and type(home.invalidateTBRCache) == "function" then
            home.invalidateTBRCache()
        end
    end,
    -- Custom metadata changed (KOReader's Book information, a sync plugin, or
    -- ZenOS's own editor): a book source's book shows it over the source's.
    onInvalidateMetadataCache = function(_self, file)
        if type(file) ~= "string" then return end
        pcall(function() require("common/books/book_sources").customMetadataChanged(file) end)
    end,
    onCharging = charging_changed,
    onNotCharging = charging_changed,
    onBluetoothStateChanged = function()
        bluetooth_changed()
        -- Not every remote node comes with a hotplug event.
        require("common/device/hid_keys").rescanSoon()
    end,
    onRefreshAdditionalContent = bluetooth_changed,
    onNetworkConnected = function()
        wifi_changed()
        -- Wi-Fi came up after a skipped check; the updater ignores repeats while one is pending.
        zen_updater.on_network_connected()
    end,
    onNetworkDisconnecting = function()
        require("modules/interface/bluetooth/bluetooth").onNetworkDisconnecting()
    end,
    onNetworkDisconnected = function()
        wifi_changed()
        require("modules/interface/bluetooth/bluetooth").onNetworkDisconnected()
    end,
    onNetworkStateChanged = wifi_changed,
    onCloseWidget = function(self)
        BatteryStats.flush()
        item_table_cache_persist("flush")
        close_zen_standalone_views(self._zen_shared)
        local cache = package.loaded["common/data/docprops_cache"]
        if cache then cache.close() end
    end,
}

-- None acts while the brand check keeps this instance inert.
for name, handler in pairs(HANDLERS) do
    ZenUI[name] = function(self, ...)
        if not self._zenos_brand_inert then handler(self, ...) end
    end
end

-- KOReader PluginLoader calls this only when the user explicitly chooses
-- the "delete plugin settings" action during disable/uninstall. Runs while inert too.
function ZenUI:deletePluginSettings()
    zen_updater.cancel_wakeup_check()
    BatteryStats.stop()
    zen_updater._on_update_found = nil
    item_table_cache_persist("cancel")

    if G_reader_settings:readSetting("end_document_action") == "zen_end_book" then
        G_reader_settings:saveSetting("end_document_action", "book_status")
    end
    local docprops_cache = package.loaded["common/data/docprops_cache"]
    if docprops_cache then pcall(docprops_cache.close) end

    -- Kindle: the Bluetooth HID setup's system file changes go too; nothing else could undo them later.
    local hid_ok, hid_undone = pcall(KindleHid.teardown)
    if not (hid_ok and hid_undone) then logger.warn("Kindle HID teardown failed:", tostring(hid_undone)) end

    pcall(BrandMigration.deletePluginSettings)

    logger.info("deletePluginSettings completed")
    return true
end

return ZenUI
