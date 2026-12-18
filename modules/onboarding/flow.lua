-- What a start shows first: the quickstart on a fresh install, the changelog after an update,
-- else a pending menu tour or Reading Wrapped.
local _ = require("gettext")
local logger = require("common/core/zen_logger").new("modules/onboarding/flow")
local MarkdownText = require("common/ui/markdown_text")
local paths = require("common/core/paths")
local plugin_root = require("common/core/plugin_root")
local Recovery = require("common/core/recovery")
local zen_updater = require("modules/settings/zen_updater")

local M = {}

local _wrapped_checked = false
local _plugin_version

local function get_plugin_version()
    if _plugin_version then return _plugin_version end
    if plugin_root then
        local ok, meta = pcall(dofile, plugin_root .. "/_meta.lua")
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

local function schedule_menu_tour(plugin, delay)
    require("ui/uimanager"):scheduleIn(delay, function()
        local ok, tour = pcall(require, "modules/onboarding/tours/menu_tour")
        if ok then
            tour.start(plugin)
        else
            logger.warn("failed to load quickstart menu tour:", tour)
        end
    end)
end

-- Returns true when config changed: the caller saves it before any screen is up.
function M.run(plugin)
    local config = plugin.config
    local changed = false
    local current_ver = get_plugin_version()
    local shown_ver   = config._meta.quickstart_shown_for_version

    -- Normalize sentinel set by manager.lua for existing installs that
    -- predated the quickstart feature. Persisting current_ver prevents
    -- false-positive install and update screens on subsequent boots.
    if shown_ver == "pre-quickstart" then
        shown_ver = current_ver
        config._meta.quickstart_shown_for_version = current_ver
        changed = true
    end

    local updater_cfg = (type(config.updater) == "table") and config.updater or nil

    -- One-shot flag written by zen_updater before restart; takes priority
    -- over version comparison (handles pre-quickstart installs too).
    local just_updated_ver = updater_cfg and updater_cfg.just_updated_version or ""
    local from_updater = type(just_updated_ver) == "string" and just_updated_ver ~= ""
    if from_updater then
        config.updater.just_updated_version = ""
        changed = true
    end

    local pages_to_show
    local changelog_to_show
    local skipped_changelog_text -- set when the update spans several changelog versions
    local function show_wrapped()
        _wrapped_checked = true
        local ok, Wrapped = pcall(require, "common/books/reading_wrapped")
        if not ok then
            logger.warn("failed to load reading_wrapped:", Wrapped)
            return
        end
        local ok_show, err = pcall(Wrapped.maybeAutoShow, plugin)
        if not ok_show then logger.warn("reading wrapped failed:", err) end
    end
    local is_update = from_updater
        or (type(shown_ver) == "string" and shown_ver ~= current_ver)

    local update_channel = (type(config.updater) == "table"
        and config.updater.update_channel) or "stable"
    logger.info("current_ver=", current_ver,
        "shown_ver=", tostring(shown_ver),
        "just_updated_ver=", tostring(just_updated_ver),
        "from_updater=", from_updater,
        "is_update=", is_update,
        "channel=", update_channel)
    if shown_ver == false then
        local ok_pages, pages_mod = pcall(require, "modules/onboarding/pages")
        if ok_pages then
            pages_to_show = pages_mod.build_install_pages({
                plugin = plugin,
                config = config,
            })
        end
    elseif is_update then
        local ok_pages, pages_mod = pcall(require, "modules/onboarding/pages")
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
        -- Saved before showing so a force-quit doesn't replay the screen.
        config._meta.quickstart_shown_for_version = current_ver
        changed = true

        require("ui/uimanager"):scheduleIn(0.5, function()
            local ok_qs, QuickstartScreen = pcall(require, "modules/onboarding/screen")
            if not ok_qs then return end
            require("ui/uimanager"):show(QuickstartScreen:new{
                pages    = pages_to_show,
                on_close = function()
                    -- First install defaults: no CoverBrowser description hint, no auto-shown reader bottom menu.
                    local ok_bim, BookInfoManager = pcall(require, "bookinfomanager")
                    if ok_bim then
                        pcall(BookInfoManager.saveSetting, BookInfoManager,
                            "no_hint_description", true)
                    end
                    G_reader_settings:makeFalse("show_bottom_menu")
                    require("modules/onboarding/pages").finish(plugin)
                    require("ui/uimanager"):scheduleIn(0, function()
                        -- Open the home folder chosen during setup.
                        local ok_fm3, FM3 = pcall(require, "apps/filemanager/filemanager")
                        local fm3 = ok_fm3 and FM3 and FM3.instance
                        if fm3 and fm3.file_chooser then
                            local new_home = paths.getHomeDir()
                            if new_home and new_home ~= "" and new_home ~= fm3.file_chooser.path then
                                fm3.file_chooser:changeToPath(new_home)
                            end
                        end
                        schedule_menu_tour(plugin, 0.35)
                    end)
                end,
            })
        end)
    elseif is_update then
        -- Clear a stale banner left by a manual/external install.
        zen_updater.clear_update_state(config, true)

        -- Post-update: show the changelog, then any quickstart pages.
        config._meta.quickstart_shown_for_version = current_ver
        changed = true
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
                    or MarkdownText.format_list(_("What's New"), changelog_to_show),
                on_close    = function()
                    logger.info("closed, pages_to_show=", pages_to_show and #pages_to_show or 0)
                    if pages_to_show and #pages_to_show > 0 then
                        local ok_qs, QuickstartScreen = pcall(require, "modules/onboarding/screen")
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
            and config._meta.quickstart_menu_tour_pending == true then
        schedule_menu_tour(plugin, 0.8)
    elseif shown_ver ~= false and not is_update and not _wrapped_checked and not Recovery.safe_mode then
        -- Reading Wrapped checks its own _meta gate; once per process.
        require("ui/uimanager"):scheduleIn(0.5, show_wrapped)
    end
    return changed
end

return M
