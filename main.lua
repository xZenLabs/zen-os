-- Run the on-disk identity bridge before loading any normal Zen modules. The
-- legacy package returns an inert plugin for this boot, then restarts as ZenOS.
local BrandMigration = require("common/brand_migration")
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

local ZenLogger = require("common/zen_logger")
local logger = ZenLogger.new("main")

-- This must happen before loading ZenOS modules: Simple UI installs a
-- conflicting common/i18n module during its own startup.
local _incompatible_plugins_restart_required = false
do
    logger.info("Checking incompatible plugins before startup")
    local ok_compat, incompatible_check = pcall(require,
        "modules/filebrowser/patches/incompatible_plugins_check")
    if not ok_compat then
        logger.warn("Incompatible-plugin check failed:", incompatible_check)
    elseif type(incompatible_check) == "function" then
        _incompatible_plugins_restart_required = incompatible_check()
    end
end

-- Install i18n before Zen modules capture gettext-backed labels.
local i18n
if _incompatible_plugins_restart_required then
    -- KOReader may still call onCloseWidget on this inert plugin instance.
    i18n = { install = function() end, refresh = function() end }
else
    i18n = require("common/i18n")
    i18n.install()
    require("common/status_bar_registry").install()
end

local WidgetContainer = require("ui/widget/container/widgetcontainer")
local _ = require("gettext")

local ConfigManager = require("config/manager")
local BatteryStats = require("common/battery_stats")
-- Up front: deletePluginSettings runs after KOReader has deleted the plugin's files.
local KindleHid = require("modules/menu/bluetooth_adapters/kindle_hid")
local _startup_config = ConfigManager.load()
local registry = require("modules/registry")
local zen_updater   = require("modules/settings/zen_updater")
local paths         = require("common/paths")
local library_navigation = require("common/library_navigation")
local MarkdownText  = require("common/ui/markdown_text")

-- Absolute path to this plugin's root directory (shared module resolves relative paths).
local _plugin_root = require("common/plugin_root")

-- Preserve ZenOS's existing cache registration and navbar icon sync behavior.
require("common/inject_icons")
if _plugin_root then
    local utils = require("common/utils")
    -- Fixed Zen controls use private aliases that icon packs cannot name.
    local zen_icon = _plugin_root .. "/icons/zen_ui.svg"
    utils.overrideIcons({
        ["notice-info"]      = zen_icon,
        ["notice-question"]  = zen_icon,
        ["_zen_settings_tab"] = zen_icon,
        ["_zen_quickstart"]   = zen_icon,
    }, false)
    -- Copy bundled fonts into KOReader's fonts dir so they load natively on startup.
    do
        local ok_fl, FontList = pcall(require, "fontlist")
        if ok_fl and FontList then
            local LibraryFontPath = require("common/library_font_path")
            FontList:getFontList()  -- ensure fontlist + fontinfo initialized
            local added = LibraryFontPath.installBundled(FontList)
            if next(added) then
                -- First install (or copy fallback): register into fontnames/CRE now.
                local names = FontList.fontnames
                local cre = package.loaded["libs/libkoreader-cre"]
                for path in pairs(added) do
                    -- Last-file startup initializes CRE before plugins load.
                    if cre then pcall(cre.registerFont, path) end
                    for _j, v in ipairs(FontList.fontinfo[path]) do
                        local nlist = names[v.name] or {}
                        names[v.name] = nlist
                        table.insert(nlist, v)
                    end
                end
                table.sort(FontList.fontlist)
                if cre then pcall(cre.regularizeRegisteredFontsWeights, false) end
            end
            local ok_font, Font = pcall(require, "ui/font")
            if ok_font and Font then
                LibraryFontPath.registerFontAliases(Font, FontList)
            end
        end
    end
end

-- Custom packs are an additional first-priority layer over the existing loader.
require("common/icon_packs").initialize(_startup_config)
require("common/ui/glyph_icons").install()
require("modules/filebrowser/patches/home/components/registry").install()
local zen_update_icon = _plugin_root and require("common/utils").resolveIcon(
    _plugin_root .. "/icons/", "zen_ui_update")

-- Holds the single plugin instance so the FileManagerMenu patch can reach it.
local _zen_plugin_ref = nil
local _process_init_done = false
local _wrapped_checked = false
local _plugin_version
-- Weak-keyed table of FileManagerMenu/ReaderMenu instances that have been patched,
-- so the on_update_found callback can rebuild their tab_item_table dynamically.
local _zen_menu_instances = setmetatable({}, { __mode = "k" })

local function refresh_home_date_dependent(plugin, force)
    local ok_shared, SharedState = pcall(require, "common/shared_state")
    local home = ok_shared and SharedState.get(plugin, "home") or nil
    if home and type(home.refreshDateDependentActive) == "function" then
        home.refreshDateDependentActive(force)
    end
end

local function build_update_changelog_scroll_text(items)
    return MarkdownText.format_list(_("What's New"), items)
end

-- Defensive nil-action guard: prevent UIManager:scheduleIn/nextTick(nil) crashes.
-- Installed once per process; logs a traceback so the real culprit can be identified.
-- Catches bugs in ZenOS *and* in KOReader sync plugins (which share the same UIManager).
if not rawget(_G, "__zen_ui_uimgr_guard") then
    _G.__zen_ui_uimgr_guard = true
    local ok_um, UIManager = pcall(require, "ui/uimanager")
    if ok_um and UIManager then
        local _orig_scheduleIn = UIManager.scheduleIn
        UIManager.scheduleIn = function(self, seconds, action, ...)
            if action == nil then
                logger.warn("UIManager:scheduleIn(nil) suppressed\n" ..
                    (debug and debug.traceback and debug.traceback("", 2) or ""))
                return
            end
            return _orig_scheduleIn(self, seconds, action, ...)
        end
        local _orig_nextTick = UIManager.nextTick
        UIManager.nextTick = function(self, action, ...)
            if action == nil then
                logger.warn("UIManager:nextTick(nil) suppressed\n" ..
                    (debug and debug.traceback and debug.traceback("", 2) or ""))
                return
            end
            return _orig_nextTick(self, action, ...)
        end
    end
end

local ZenUI = WidgetContainer:extend{
    name = "zenos",
    is_doc_only = false,
}

require("common/dispatch_action").install(ZenUI)

function ZenUI:saveConfig()
    ConfigManager.save(self.config)
end

local function is_enabled(config, path)
    if not path then
        return true
    end
    local node = config
    for _i, key in ipairs(path) do
        node = node and node[key]
    end
    return node == true
end

function ZenUI:_initModules()
    for _i, def in ipairs(registry) do
        if is_enabled(self.config, def.setting) then
            local started_at = os.clock()
            local ok, module = pcall(require, def.file)
            if ok and module and module.init then
                local init_ok, loaded_ok = pcall(module.init, logger, self)
                if not init_ok or not loaded_ok then
                    logger.warn("Module failed to load", def.id, loaded_ok)
                end
            else
                logger.warn("Module require failed", def.id)
            end
            logger.perf("Module initialization completed",
                (os.clock() - started_at) * 1000, "module=", def.id)
        end
    end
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
    -- Migrations already ran at module load; instances share the live config.
    self.config = ConfigManager.get() or ConfigManager.load()
    require("modules/reader/book_note").install()
    local sync_ok, sync_err = pcall(function() require("common/reader_default_sync").install() end)
    if not sync_ok then logger.warn("Reader default sync init failed", sync_err) end
    BatteryStats.start()
    local hid_ok, hid_err = pcall(function() require("common/hid_keys").init() end)
    if not hid_ok then logger.warn("HID keys init failed", hid_err) end
    _G.__ZEN_UI_LIBRARY_FONT_CFG = self.config and self.config.library_font or nil
    _zen_plugin_ref = self
    -- KOReader builds a ZenUI per FileManager/ReaderUI; launcher upkeep runs once per process.
    local first_instance = not _process_init_done
    if first_instance then
        _process_init_done = true
        if _plugin_root then
            require("common/utils").copyDefaultCustomTabIcon(
                _plugin_root .. "/icons/", self.config and self.config.navbar)
        end
        for _i, integration in ipairs({
            { name = "ZenPM", method = "ensure_zenpm_launcher_entry" },
            { name = "ZenFM", method = "ensure_zenfm_launcher_entry" },
        }) do
            local ok, added_or_error = pcall(function()
                return require("modules/menu/app_launcher/model")[integration.method]()
            end)
            if not ok then
                logger.warn(integration.name .. " launcher integration failed:", added_or_error)
            elseif added_or_error then
                logger.info("Added " .. integration.name .. " to the launcher")
            end
        end
        require("ui/uimanager"):nextTick(function()
            if _plugin_root and require("device"):isKindle() then
                local ok, installed, err = pcall(function()
                    return require("common/kindle_launcher").install(
                        _plugin_root, "/mnt/us/documents/ZenReader.sh")
                end)
                if not ok or not installed then
                    logger.warn("Kindle launcher install failed:", err or installed)
                end
            end
            local ok, added_or_error = pcall(function()
                return require("modules/menu/app_launcher/model").ensure_zenpm_plugin_entries()
            end)
            if not ok then
                logger.warn("ZenPM plugin launcher integration failed:", added_or_error)
            elseif added_or_error then
                logger.info("Added newly installed ZenPM plugins to the launcher")
            end
        end)
    end
    self:onDispatcherRegisterActions()
    -- Initialize updater state; release metadata stays live-only.
    zen_updater.init_banner()

    -- Clamp persisted list items-per-page before any browser reads it,
    -- so covers stay legible regardless of where it was set (ZenOS,
    -- KOReader's coverbrowser, or a legacy save).
    pcall(function() require("common/cover_utils").getFilesPerPage() end)

    -- First-run: backup user's original screensaver settings as a preset.
    if not self.config._meta.screensaver_backup_created then
        local PresetStore = require("config/preset_store")
        local backup = {
            name = "backup",
            screensaver_type = G_reader_settings:readSetting("screensaver_type"),
            screensaver_message = G_reader_settings:readSetting("screensaver_message"),
            screensaver_show_message = G_reader_settings:isTrue("screensaver_show_message"),
            screensaver_img_background = G_reader_settings:readSetting("screensaver_img_background"),
            screensaver_document_cover = G_reader_settings:readSetting("screensaver_document_cover"),
            screensaver_stretch_images = G_reader_settings:isTrue("screensaver_stretch_images"),
            screensaver_stretch_limit_percentage = G_reader_settings:readSetting("screensaver_stretch_limit_percentage"),
        }
        PresetStore.save("screensaver", backup.name, backup)
        PresetStore.saveSettings("screensaver", backup)
        PresetStore.setActivePreset("screensaver", backup.name)
        self.config._meta.screensaver_backup_created = true
        self:saveConfig()
    end

    -- First-run: backup user's original footer settings as a preset.
    if not self.config._meta.footer_backup_created then
        local footer_settings = G_reader_settings:readSetting("footer")
        if footer_settings then
            local PresetStore = require("config/preset_store")
            local util = require("util")
            if type(self.config.reader_footer) ~= "table" then
                self.config.reader_footer = {}
            end
            local backup = {
                name = "Backup of Original",
                builtin = true,
                footer = util.tableDeepCopy(footer_settings),
                reader_footer_mode = G_reader_settings:readSetting("reader_footer_mode") or 1,
                reader_footer_custom_text = G_reader_settings:readSetting("reader_footer_custom_text") or "KOReader",
                reader_footer_custom_text_repetitions = G_reader_settings:readSetting("reader_footer_custom_text_repetitions") or 1,
            }
            PresetStore.save("reader", backup.name, backup)
            PresetStore.saveSettings("reader", backup)
            PresetStore.setActivePreset("reader", backup.name)
            self.config._meta.footer_backup_created = true
            self:saveConfig()
        end
    end

    -- First-run: default sort to recently read, mix files and folders.
    -- Always override: KOReader ships "title" as its own default, so guarding
    -- on readSetting() would silently skip this on a fresh install.
    if not self.config._meta.sort_defaults_applied then
        G_reader_settings:saveSetting("collate", "access")
        G_reader_settings:saveSetting("collate_mixed", true)
        self.config._meta.sort_defaults_applied = true
        self:saveConfig()
    end

    -- First-run: default portrait list mode to 5 items per page;
    -- fresh installs also get a 3×2 portrait mosaic.
    if not self.config._meta.files_per_page_defaulted then
        local ok_bim, BookInfoManager = pcall(require, "bookinfomanager")
        if ok_bim then
            local defaults = { files_per_page = 5 }
            if self.config._meta.quickstart_shown_for_version == false then
                defaults.nb_cols_portrait, defaults.nb_rows_portrait = 3, 2
            end
            local ok_fc, FileChooser = pcall(require, "ui/widget/filechooser")
            for key, value in pairs(defaults) do
                BookInfoManager:saveSetting(key, value)
                if ok_fc then FileChooser[key] = value end
            end
        end
        self.config._meta.files_per_page_defaulted = true
        self:saveConfig()
    end

    self:_initModules()
    -- Last-file startup caches document methods before class patches load.
    if self.ui.rolling and self.document and self.document.setupCallCache then
        self.document:setupCallCache()
    end
    -- TBR is a normal KOReader collection; create it for standard pickers.
    pcall(function()
        local tbr_index = require("common/tbr_index")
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

    local function schedule_quickstart_menu_tour(delay)
        require("ui/uimanager"):scheduleIn(delay, function()
            local ok, tour = pcall(require, "common/quickstart/menu_tour")
            if ok then
                tour.start(self)
            else
                logger.warn("failed to load quickstart menu tour:", tour)
            end
        end)
    end

    -- -----------------------------------------------------------------------
    -- Quickstart / onboarding screen
    -- -----------------------------------------------------------------------
    do
        local function get_plugin_version()
            if _plugin_version then return _plugin_version end
            if _plugin_root then
                local ok, meta = pcall(dofile, _plugin_root .. "/_meta.lua")
                if ok and type(meta) == "table" and type(meta.version) == "string" then
                    _plugin_version = meta.version
                    return _plugin_version
                end
            end
            local ok, meta = pcall(require, "_meta")
            _plugin_version = (ok and type(meta) == "table" and type(meta.version) == "string")
                and meta.version or "0.0.0"
            return _plugin_version
        end

        local current_ver = get_plugin_version()
        local shown_ver   = self.config._meta.quickstart_shown_for_version

        -- Normalize sentinel set by manager.lua for existing installs that
        -- predated the quickstart feature. Persisting current_ver prevents
        -- false-positive install and update screens on subsequent boots.
        if shown_ver == "pre-quickstart" then
            shown_ver = current_ver
            self.config._meta.quickstart_shown_for_version = current_ver
            self:saveConfig()
        end

        local updater_cfg = (type(self.config.updater) == "table") and self.config.updater or nil

        -- One-shot flag written by zen_updater before restart; takes priority
        -- over version comparison (handles pre-quickstart installs too).
        local just_updated_ver = updater_cfg and updater_cfg.just_updated_version or ""
        local from_updater = type(just_updated_ver) == "string" and just_updated_ver ~= ""
        if from_updater then
            self.config.updater.just_updated_version = ""
            self:saveConfig()
        end

        local pages_to_show
        local changelog_to_show
        local skipped_changelog_text -- set when the update spans several changelog versions
        local function show_wrapped()
            _wrapped_checked = true
            local ok, Wrapped = pcall(require, "common/reading_wrapped")
            if not ok then
                logger.warn("failed to load reading_wrapped:", Wrapped)
                return
            end
            local ok_show, err = pcall(Wrapped.maybeAutoShow, self)
            if not ok_show then logger.warn("reading wrapped failed:", err) end
        end
        local is_update = from_updater
            or (type(shown_ver) == "string" and shown_ver ~= current_ver)

        local update_channel = (type(self.config.updater) == "table"
            and self.config.updater.update_channel) or "stable"
        logger.info("current_ver=", current_ver,
            "shown_ver=", tostring(shown_ver),
            "just_updated_ver=", tostring(just_updated_ver),
            "from_updater=", from_updater,
            "is_update=", is_update,
            "channel=", update_channel)
        if shown_ver == false then
            local ok_pages, pages_mod = pcall(require, "common/quickstart/quickstart_pages")
            if ok_pages then
                pages_to_show = pages_mod.build_install_pages({
                    plugin = self,
                    config = self.config,
                })
            end
        elseif is_update then
            local ok_pages, pages_mod = pcall(require, "common/quickstart/quickstart_pages")
            if ok_pages then
                -- Strip beta suffix (e.g. "1.0.4-beta2" -> "1.0.4") for changelog lookup.
                local stable_ver = current_ver:match("^([%d%.]+)")
                pages_to_show = pages_mod.build_update_pages(current_ver)
                changelog_to_show = pages_mod.CHANGELOGS and (
                    pages_mod.CHANGELOGS[current_ver] or pages_mod.CHANGELOGS[stable_ver])
            end
            if type(shown_ver) == "string" then
                skipped_changelog_text = zen_updater.build_skipped_changelog_text(shown_ver, current_ver)
            end
        end

        if shown_ver == false and pages_to_show and #pages_to_show > 0 then
            -- Persist before showing so a force-quit doesn't replay the screen.
            self.config._meta.quickstart_shown_for_version = current_ver
            self:saveConfig()

            require("ui/uimanager"):scheduleIn(0.5, function()
                local ok_qs, QuickstartScreen = pcall(require, "common/quickstart/quickstart_screen")
                if not ok_qs then return end
                require("ui/uimanager"):show(QuickstartScreen:new{
                    pages    = pages_to_show,
                    on_close = function()
                        self.config._meta.quickstart_completed = true
                        self.config._meta.quickstart_menu_tour_pending = true
                        self.config._meta.quickstart_reader_tour_pending = true
                        self:saveConfig()
                        -- scheduleIn(0) lets UIManager finish the close-frame before
                        -- we force a full repaint and navbar reinject.
                        require("ui/uimanager"):scheduleIn(0, function()
                            if shown_ver == false then -- first install defaults
                                -- Disable CoverBrowser description hint (on by default).
                                local ok_bim, BookInfoManager = pcall(require, "bookinfomanager")
                                if ok_bim then
                                    pcall(BookInfoManager.saveSetting, BookInfoManager,
                                        "no_hint_description", true)
                                end
                                -- Disable auto-show bottom menu in reader.
                                G_reader_settings:makeFalse("show_bottom_menu")
                                -- Refresh file manager status bar with the chosen clock format.
                                local ok_fm2, FileManager2 = pcall(require, "apps/filemanager/filemanager")
                                local fm2 = ok_fm2 and FileManager2 and FileManager2.instance
                                if fm2 and type(fm2._updateStatusBar) == "function" then
                                    fm2:_updateStatusBar()
                                end
                            end
                            local reinject = _G.__ZEN_UI_REINJECT_FM_NAVBAR
                            if type(reinject) == "function" then
                                reinject()
                            else
                                -- fallback when navbar feature is disabled
                                local ok, FileManager = pcall(require, "apps/filemanager/filemanager")
                                local fm = ok and FileManager and FileManager.instance
                                if fm and type(fm.onHome) == "function" then fm:onHome() end
                            end
                            -- Navigate to new home_dir if it was set during quickstart
                            -- (reinject only repaints; it doesn't change the FM path).
                            local ok_fm3, FM3 = pcall(require, "apps/filemanager/filemanager")
                            local fm3 = ok_fm3 and FM3 and FM3.instance
                            if fm3 and fm3.file_chooser then
                                local new_home = paths.getHomeDir()
                                if new_home and new_home ~= "" and new_home ~= fm3.file_chooser.path then
                                    fm3.file_chooser:changeToPath(new_home)
                                end
                            end
                            schedule_quickstart_menu_tour(0.35)
                        end)
                    end,
                })
            end)
        elseif is_update then
            -- Clear a stale banner left by a manual/external install.
            zen_updater.clear_update_state(self.config)

            -- Post-update: show the changelog, then any quickstart pages.
            self.config._meta.quickstart_shown_for_version = current_ver
            self:saveConfig()
            logger.info("scheduling for version", current_ver, "pages_to_show=", pages_to_show and #pages_to_show or 0)
            require("ui/uimanager"):scheduleIn(0.5, function()
                logger.info("timer fired, requiring zen_screen")
                local ok_zs, ZenScreen = pcall(require, "common/ui/zen_screen")
                if not ok_zs then
                    logger.warn("failed to load zen_screen:", ZenScreen)
                    return
                end
                logger.info("showing ZenScreen")
                local T = require("ffi/util").template
                local UIManager = require("ui/uimanager")
                UIManager:forceRePaint()
                UIManager:show(ZenScreen:new{
                    title       = _("ZenOS"),
                    title_icon  = true,
                    subtitle    = T(_("Updated to %1"), "v" .. current_ver),
                    changelog   = (not skipped_changelog_text
                        and type(changelog_to_show) == "table" and #changelog_to_show > 0)
                        and changelog_to_show or nil,
                    scroll_text = skipped_changelog_text
                        or build_update_changelog_scroll_text(changelog_to_show),
                    on_close    = function()
                        logger.info("closed, pages_to_show=", pages_to_show and #pages_to_show or 0)
                        if pages_to_show and #pages_to_show > 0 then
                            local ok_qs, QuickstartScreen = pcall(require, "common/quickstart/quickstart_screen")
                            if not ok_qs then
                                logger.warn("failed to load quickstart_screen:", QuickstartScreen)
                                return
                            end
                            logger.info("showing QuickstartScreen")
                            require("ui/uimanager"):show(QuickstartScreen:new{
                                pages = pages_to_show,
                                on_close = show_wrapped,
                            })
                        else
                            show_wrapped()
                        end
                    end,
                })
            end)
        end

        if shown_ver ~= false and not is_update
                and self.config._meta.quickstart_menu_tour_pending == true then
            schedule_quickstart_menu_tour(0.8)
        elseif shown_ver ~= false and not is_update and not _wrapped_checked then
            -- Reading Wrapped checks its own _meta gate; once per process.
            require("ui/uimanager"):scheduleIn(0.5, show_wrapped)
        end
    end

    -- Inject ZenOS and Library tabs around Quick Settings.
    -- Patches setUpdateItemTable once per class so it persists across menu rebuilds.
    local function find_quicksettings_pos(tab_table)
        for i, tab in ipairs(tab_table) do
            for _i, field in ipairs({ "id", "name", "icon" }) do
                local v = tab[field]
                if type(v) == "string" then
                    local norm = v:lower():gsub("[%s_%-]+", "")
                    if norm == "quicksettings" then
                        return i
                    end
                end
            end
        end
        return nil
    end

    local function take_quicksettings_tab(tab_table)
        local qs_pos = find_quicksettings_pos(tab_table)
        if not qs_pos then return nil, nil end
        return qs_pos, table.remove(tab_table, qs_pos)
    end

    local function take_tab_by_id(tab_table, id)
        for i, tab in ipairs(tab_table) do
            if tab.id == id then
                return i, table.remove(tab_table, i)
            end
        end
        return nil, nil
    end

    local function control_replaces_tab(id)
        return require("common/utils").controlReplacesMenuTab(
            _zen_plugin_ref and _zen_plugin_ref.config, id)
    end

    local function zen_panel_hidden()
        local _cfg = _zen_plugin_ref and _zen_plugin_ref.config
        local _lc = _cfg and _cfg.lockdown
        local _ft = _cfg and _cfg.features
        local hidden_by_lockdown = type(_lc) == "table" and _lc.disable_settings_panel == true
            and type(_ft) == "table" and _ft.lockdown_mode == true
        return hidden_by_lockdown or control_replaces_tab("zen_settings")
    end

    local function flip_lh_rh_icons()
        local _cfg = _zen_plugin_ref and _zen_plugin_ref.config
        local _qs = _cfg and _cfg.quick_settings
        if type(_qs) == "table" and _qs.flip_lh_rh_icon ~= nil then
            return _qs.flip_lh_rh_icon == true
        end
        local _menu = _cfg and _cfg.menu
        return type(_menu) == "table" and _menu.flip_lh_rh_icons == true
    end

    local function library_home_icon()
        return library_navigation.defaultTabIcon(_zen_plugin_ref)
    end

    local function app_launcher_enabled()
        local _cfg = _zen_plugin_ref and _zen_plugin_ref.config
        local _ft = _cfg and _cfg.features
        return type(_ft) == "table" and _ft.app_launcher == true
            and not control_replaces_tab("launcher")
    end

    local function make_zen_settings_tab(m_self)
        local tab = {
            id = "zen_ui",
            icon = zen_updater.has_update() and zen_update_icon or "_zen_settings_tab",
            remember = false,
        }
        tab.callback = function()
            require("ui/uimanager"):scheduleIn(0, function()
                local UIManager = require("ui/uimanager")
                if m_self.menu_container then
                    UIManager:close(m_self.menu_container)
                    m_self.menu_container = nil
                end
                if _zen_plugin_ref then
                    require("modules/settings/zen_settings_page").show(_zen_plugin_ref)
                end
            end)
        end
        return tab
    end

    local function remove_zen_menu_tabs(m_self)
        for i = #m_self.tab_item_table, 1, -1 do
            local tab = m_self.tab_item_table[i]
            if tab == m_self._zen_tab_item or tab == m_self._zen_home_tab_item then
                table.remove(m_self.tab_item_table, i)
            end
        end
    end

    local function insert_zen_menu_tabs(m_self, panel_hidden)
        local home_hidden = control_replaces_tab("library_home")
        local qs_pos, qs_tab = take_quicksettings_tab(m_self.tab_item_table)
        local app_tab = select(2, take_tab_by_id(m_self.tab_item_table, "app_launcher"))
        if not app_launcher_enabled() then
            app_tab = nil
        end
        if qs_pos and not m_self._zen_qs_insert_pos then
            m_self._zen_qs_insert_pos = qs_pos
        end
        local insert_pos = m_self._zen_qs_insert_pos or qs_pos or 1
        insert_pos = math.min(insert_pos, #m_self.tab_item_table + 1)
        if flip_lh_rh_icons() then
            local next_pos = insert_pos
            if not home_hidden then
                table.insert(m_self.tab_item_table, next_pos, m_self._zen_home_tab_item)
                next_pos = next_pos + 1
            end
            if not panel_hidden then
                table.insert(m_self.tab_item_table, next_pos, m_self._zen_tab_item)
            end
            if app_tab then
                table.insert(m_self.tab_item_table, app_tab)
            end
            if qs_tab then
                -- Last tab is pushed to far-right by TouchMenuBar's stretch spacer.
                table.insert(m_self.tab_item_table, qs_tab)
            end
        else
            if qs_tab then
                table.insert(m_self.tab_item_table, insert_pos, qs_tab)
            end
            local next_pos = qs_tab and (insert_pos + 1) or insert_pos
            if app_tab then
                table.insert(m_self.tab_item_table, next_pos, app_tab)
            end
            -- Keep Settings beside Library at the far right.
            if not panel_hidden then
                table.insert(m_self.tab_item_table, m_self._zen_tab_item)
            end
            -- Last tab is pushed to far-right by TouchMenuBar's stretch spacer.
            if not home_hidden then
                table.insert(m_self.tab_item_table, m_self._zen_home_tab_item)
            end
        end
    end

    local function refresh_zen_menu_tabs(m_self)
        if type(m_self.tab_item_table) ~= "table" or not m_self._zen_home_tab_item then return end
        local panel_hidden = zen_panel_hidden()
        m_self._zen_home_tab_item.icon = library_home_icon()
        if not panel_hidden then
            if not m_self._zen_tab_item then
                m_self._zen_tab_item = make_zen_settings_tab(m_self)
            end
            m_self._zen_tab_item.icon = zen_updater.has_update()
                and zen_update_icon or "_zen_settings_tab"
        end
        remove_zen_menu_tabs(m_self)
        insert_zen_menu_tabs(m_self, panel_hidden)
    end

    local function keep_tab_pair_right(touch_menu)
        local tabs = touch_menu.tab_item_table
        local bar = touch_menu.bar
        local group = bar and bar.bar_icon_group
        local icons = bar and bar.icon_widgets
        local count = type(tabs) == "table" and #tabs or 0
        if count < 2 or type(group) ~= "table" or type(icons) ~= "table" then
            return
        end
        local left_id = tabs[count - 1].id
        local right_id = tabs[count].id
        if not (left_id == "zen_ui" and right_id == "zen_library_home")
                and not (left_id == "app_launcher" and right_id == "quicksettings") then return end

        local left_pos
        local right_pos
        for i, widget in ipairs(group) do
            if widget == icons[count - 1] then
                left_pos = i
            elseif widget == icons[count] then
                right_pos = i
            end
        end
        if not left_pos or right_pos ~= left_pos + 4 then return end

        local stretch = table.remove(group, left_pos + 2)
        local stretch_sep = table.remove(group, left_pos + 2)
        table.insert(group, left_pos, stretch)
        table.insert(group, left_pos + 1, stretch_sep)
        if type(group.resetLayout) == "function" then group:resetLayout() end

        local BD = require("ui/bidi")
        local function sync_tab_borders(tab_index)
            local icon = icons[tab_index]
            local icon_pos
            local start_seg = 0
            for i, widget in ipairs(group) do
                if widget == icon then
                    icon_pos = i
                    break
                end
                start_seg = start_seg + widget:getSize().w
            end
            if not icon_pos then return end

            local end_seg = start_seg + icon:getSize().w
            if BD.mirroredUILayout() then
                start_seg, end_seg = bar.width - end_seg, bar.width - start_seg
            end
            bar.bar_sep.empty_segments = { { s = start_seg, e = end_seg } }

            local before = group[icon_pos - 1]
            local after = group[icon_pos + 1]
            for _i, sep in ipairs(bar.icon_seps) do
                sep.style = (sep == before or sep == after) and "solid" or "none"
            end
        end

        bar._zen_sync_tab_borders = sync_tab_borders
        if touch_menu.cur_tab then sync_tab_borders(touch_menu.cur_tab) end
    end

    local TouchMenu = require("ui/widget/touchmenu")
    if not TouchMenu.__zen_right_tabs_patched then
        TouchMenu.__zen_right_tabs_patched = true
        local orig_touch_menu_init = TouchMenu.init
        TouchMenu.init = function(t_self, ...)
            orig_touch_menu_init(t_self, ...)
            keep_tab_pair_right(t_self)
        end
        local orig_switch_tab = TouchMenu.switchMenuTab
        TouchMenu.switchMenuTab = function(t_self, tab_num, ...)
            local result = orig_switch_tab(t_self, tab_num, ...)
            local sync_borders = t_self.bar and t_self.bar._zen_sync_tab_borders
            if sync_borders then sync_borders(tab_num) end
            return result
        end
    end

    local function inject_zen_tab(menu_class)
        if not menu_class or menu_class.__zen_ui_tab_patched then return end
        menu_class.__zen_ui_tab_patched = true
        local orig_sut = menu_class.setUpdateItemTable
        menu_class.setUpdateItemTable = function(m_self)
            orig_sut(m_self)
            if type(m_self.tab_item_table) ~= "table" or not _zen_plugin_ref then return end
            -- Remove KOReader's default filebrowser tab; our library tab replaces it.
            for i = #m_self.tab_item_table, 1, -1 do
                if m_self.tab_item_table[i].id == "filemanager" then
                    table.remove(m_self.tab_item_table, i)
                    break
                end
            end
            _zen_menu_instances[m_self] = true
            local _panel_hidden = zen_panel_hidden()
            if not _panel_hidden then
                m_self._zen_tab_item = make_zen_settings_tab(m_self)
            end
            local home_tab = { id = "zen_library_home", icon = library_home_icon(), remember = false }
            home_tab.callback = function()
                library_navigation.openDefault(m_self.ui, _zen_plugin_ref, function()
                    local UIManager = require("ui/uimanager")
                    if m_self.menu_container then
                        UIManager:close(m_self.menu_container)
                        m_self.menu_container = nil
                    end
                end)
            end
            m_self._zen_home_tab_item = home_tab
            refresh_zen_menu_tabs(m_self)
        end
        -- Refresh the zen tab icon on every menu open so it reflects the
        -- current update state without needing a full tab_item_table rebuild.
        local orig_show = menu_class.onShowMenu
        if type(orig_show) == "function" then
            menu_class.onShowMenu = function(m_self, ...)
                local refresh_settings = rawget(_G, "__ZEN_UI_REFRESH_SETTINGS")
                if type(refresh_settings) == "function" then
                    refresh_settings()
                end
                refresh_zen_menu_tabs(m_self)
                return orig_show(m_self, ...)
            end
        end
    end

    local ok_fm, FileManagerMenu = pcall(require, "apps/filemanager/filemanagermenu")
    if ok_fm then inject_zen_tab(FileManagerMenu) end

    local ok_rm, ReaderMenu = pcall(require, "apps/reader/modules/readermenu")
    if ok_rm then inject_zen_tab(ReaderMenu) end

    if self.ui and self.ui.menu and self.ui.menu.registerToMainMenu then
        self.ui.menu:registerToMainMenu(self)
    end

    -- Refresh any open settings page and all known zen-tab icons when an update
    -- is found. Keep icon updates in place because KOReader's MenuSorter
    -- mutates self.menu_items during sorting (it nils out KOMenu:menu_buttons
    -- and every consumed leaf), so a second pass crashes in menusorter.lua at
    -- `ipairs(menu_table["KOMenu:menu_buttons"])`. The onShowMenu patch above
    -- also refreshes the icon, so this is just for the case where a menu
    -- instance already exists when the background check finishes.
    local update_icon = function()
        local icon = zen_updater.has_update() and zen_update_icon or "_zen_settings_tab"
        for m_instance in pairs(_zen_menu_instances) do
            if m_instance._zen_tab_item then
                m_instance._zen_tab_item.icon = icon
            end
        end
        local settings_page = rawget(_G, "__ZEN_UI_SETTINGS_PAGE")
        if settings_page and type(settings_page.updateItems) == "function" then
            settings_page:updateItems()
        end
    end
    zen_updater._on_update_found = update_icon

    if first_instance then
        -- Settings whose availability depends on external KOReader state (such as
        -- the configured archive folder) can ask us to rebuild the cached Zen tab.
        -- Closures only use process-wide state, so one copy serves every instance.
        local archive_was_available = paths.getArchiveDir() ~= nil
        _G.__ZEN_UI_REFRESH_SETTINGS = function(force)
            local archive_available = paths.getArchiveDir() ~= nil
            if not force and archive_available == archive_was_available then return end
            if archive_available and not archive_was_available then
                _zen_plugin_ref.config.navbar.show_tabs.archive = false
                _zen_plugin_ref:saveConfig()
            end
            archive_was_available = archive_available
            for m_instance in pairs(_zen_menu_instances) do
                refresh_zen_menu_tabs(m_instance)
            end
            local settings_page = rawget(_G, "__ZEN_UI_SETTINGS_PAGE")
            if settings_page and type(settings_page.updateItems) == "function" then
                settings_page:updateItems()
            end
            local reinject = rawget(_G, "__ZEN_UI_REINJECT_NAVBARS")
                or rawget(_G, "__ZEN_UI_REINJECT_FM_NAVBAR")
            if type(reinject) == "function" then reinject() end
        end

        -- Startup update check; resume and NetworkConnected re-arm it later.
        zen_updater.schedule_wakeup_check()
    end

    -- Signal that ZenOS is loaded while retaining the legacy integration event.
    do
        local ok_um, UIManager = pcall(require, "ui/uimanager")
        local ok_ev, Event = pcall(require, "ui/event")
        if ok_um and ok_ev then
            UIManager:broadcastEvent(Event:new("ZenUIReady"))
            UIManager:broadcastEvent(Event:new("ZenOSReady"))
        end
    end
end

-- addToMainMenu is a no-op; tab injection is done via the FileManagerMenu patch.
function ZenUI:addToMainMenu(menu_items) -- luacheck: ignore
end

-- Unpause the shared minute heartbeat once the wake display settles.
local function resume_clock_timer()
    require("common/clock_timer").resume()
end

-- On resume: schedule a background update check (if due + Wi-Fi on).
function ZenUI:onResume()
    if self._zenos_brand_inert then return end
    BatteryStats.resume()
    zen_updater.schedule_wakeup_check()
    local ok_incognito, Incognito = pcall(require, "modules/global/patches/incognito_mode")
    if ok_incognito and type(Incognito.onResume) == "function" then
        Incognito.onResume(self)
    end
    local UIManager = require("ui/uimanager")
    UIManager:unschedule(resume_clock_timer)
    UIManager:scheduleIn(2, resume_clock_timer)
    require("modules/menu/bluetooth/bluetooth").onResume()
    require("common/hid_keys").rescanSoon()
end

-- Input hotplug (uevent): open a HID remote's node and apply its button mappings.
function ZenUI:onEvdevInputInsert(path)
    if self._zenos_brand_inert then return end
    require("common/hid_keys").onInsert(path)
end

function ZenUI:onEvdevInputRemove(path)
    if self._zenos_brand_inert then return end
    require("common/hid_keys").onRemove(path)
end

local function invalidate_annotation_quotes(plugin)
    local ok_quotes, HomeQuotes = pcall(
        require, "modules/filebrowser/patches/home/home_quotes"
    )
    if ok_quotes and HomeQuotes and HomeQuotes.invalidateAnnotations then
        -- Reader events concern the open document; FM has none, so invalidate all.
        local document = plugin.ui and plugin.ui.document
        HomeQuotes.invalidateAnnotations(document and document.file or nil)
    end
    refresh_home_date_dependent(plugin, true)
end

function ZenUI:onAnnotationsModified()
    if self._zenos_brand_inert then return end
    invalidate_annotation_quotes(self)
end

function ZenUI:onBookMetadataChanged()
    if self._zenos_brand_inert then return end
    pcall(function() require("common/tbr_index").invalidateStatusCache() end)
    local home = self._zen_shared and self._zen_shared.home
    if home and type(home.invalidateTBRCache) == "function" then
        home.invalidateTBRCache()
    end
end

-- Custom metadata changed (KOReader's Book information, a sync plugin, or
-- ZenOS's own editor): a book source's book shows it over the source's.
function ZenUI:onInvalidateMetadataCache(file)
    if self._zenos_brand_inert or type(file) ~= "string" then return end
    pcall(function() require("common/book_sources").customMetadataChanged(file) end)
end

function ZenUI:onCloseDocument()
    if self._zenos_brand_inert then return end
    invalidate_annotation_quotes(self)
end

-- On suspend: cancel the pending timer so checks don't run while asleep.
-- action: "flush" writes pending library snapshots; "cancel" drops them for good.
local function item_table_cache_persist(action)
    local FileChooser = package.loaded["ui/widget/filechooser"]
    local fn = FileChooser and FileChooser["_zen_" .. action .. "_item_table_cache_persist"]
    if type(fn) == "function" then fn(FileChooser) end
end

function ZenUI:onSuspend()
    if self._zenos_brand_inert then return end
    BatteryStats.suspend()
    zen_updater.cancel_wakeup_check()
    item_table_cache_persist("flush")
    local UIManager = require("ui/uimanager")
    UIManager:unschedule(resume_clock_timer)
    require("common/clock_timer").pause()
    require("modules/menu/bluetooth/bluetooth").onSuspend()
    require("common/hid_keys").stopRescan()
    local ok_incognito, Incognito = pcall(require, "modules/global/patches/incognito_mode")
    if ok_incognito and type(Incognito.onSuspend) == "function" then
        Incognito.onSuspend()
    end
end

function ZenUI:onCharging()
    if self._zenos_brand_inert then return end
    BatteryStats.chargingChanged()
end

function ZenUI:onNotCharging()
    if self._zenos_brand_inert then return end
    BatteryStats.chargingChanged()
end

-- The battery curve marks Bluetooth periods. ZenOS broadcasts
-- BluetoothStateChanged; kobo.koplugin broadcasts RefreshAdditionalContent.
function ZenUI:onBluetoothStateChanged()
    if self._zenos_brand_inert then return end
    BatteryStats.bluetoothChanged()
    -- Not every remote node comes with a hotplug event.
    require("common/hid_keys").rescanSoon()
end

function ZenUI:onRefreshAdditionalContent()
    if self._zenos_brand_inert then return end
    BatteryStats.bluetoothChanged()
end

-- ... and Wi-Fi periods
function ZenUI:onNetworkConnected()
    if self._zenos_brand_inert then return end
    BatteryStats.wifiChanged()
    -- Wi-Fi came up after a skipped check; the updater ignores repeats while one is pending.
    zen_updater.on_network_connected()
end

function ZenUI:onNetworkDisconnected()
    if self._zenos_brand_inert then return end
    BatteryStats.wifiChanged()
end

-- ZenOS's non-blocking Wi-Fi reports switching on / off without a connection
function ZenUI:onNetworkStateChanged()
    if self._zenos_brand_inert then return end
    BatteryStats.wifiChanged()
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

function ZenUI:onCloseWidget()
    if self._zenos_brand_inert then return end
    BatteryStats.flush()
    item_table_cache_persist("flush")
    close_zen_standalone_views(self._zen_shared)
    local cache = package.loaded["common/docprops_cache"]
    if cache then cache.close() end
end

-- KOReader PluginLoader calls this only when the user explicitly chooses
-- the "delete plugin settings" action during disable/uninstall.
function ZenUI:deletePluginSettings()
    zen_updater.cancel_wakeup_check()
    BatteryStats.stop()
    zen_updater._on_update_found = nil
    item_table_cache_persist("cancel")

    if G_reader_settings:readSetting("end_document_action") == "zen_end_book" then
        G_reader_settings:saveSetting("end_document_action", "book_status")
    end
    local docprops_cache = package.loaded["common/docprops_cache"]
    if docprops_cache then pcall(docprops_cache.close) end

    -- Kindle: the Bluetooth HID setup's system file changes go too; nothing else could undo them later.
    local hid_ok, hid_undone = pcall(KindleHid.teardown)
    if not (hid_ok and hid_undone) then logger.warn("Kindle HID teardown failed:", tostring(hid_undone)) end

    pcall(BrandMigration.deletePluginSettings)

    logger.info("deletePluginSettings completed")
    return true
end

return ZenUI
