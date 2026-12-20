-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

local logger = require("common/core/zen_logger").new("modules/library/home")
local Blitbuffer = require("ffi/blitbuffer")
local MemoryPolicy = require("common/data/memory_policy")
local BookSources = require("common/books/book_sources")
local PresetStore = require("config/preset_store")
local Registry = require("modules/library/home/components/registry")
local SharedState = require("common/core/shared_state")
local State = require("common/core/state")
local utils = require("common/core/utils")
local UIManager = require("ui/uimanager")
local now = require("common/core/zen_logger").now
local RAKUYOMI_PROVIDER = "modules/library/integrations/rakuyomi"

local M = {}

-- When a library background image is configured, home module frames must be
-- transparent (nil fill) instead of opaque COLOR_WHITE, or they paint over the
-- background painted behind the page. Returns the fill color to use.
local Background = require("common/ui/background")
local function home_frame_bg()
    return Background.tile_bg(Blitbuffer.COLOR_WHITE)
end

-- Shared with the parts: each builder reads what it needs and adds what it defines.
local ctx = {
    home_menu = nil,
    home_inject_navbar = nil,
    zen_shared = nil,
    zen_plugin = nil,
    home_book_cache = {},
    home_book_cache_order = {},
    home_book_cache_bytes = 0,
    home_book_cache_byte_budget = MemoryPolicy.homeByteBudget(),
    home_dataset_cache = nil,
    home_strip_page_state = nil,
    home_stats_cache = {},
    home_goal_stats_cache = {},
}

local function copy_home_strip_pages(state)
    local copy = {}
    for key, offset in pairs(type(state) == "table" and state or {}) do
        offset = tonumber(offset)
        if type(key) == "string" and offset then copy[key] = offset end
    end
    return copy
end

local function copy_home_strip_state(state)
    local source = type(state) == "table" and state.source or nil
    if type(source) ~= "table" or type(source.kind) ~= "string"
            or source.kind == "" then
        return nil
    end
    local copy = { source = { kind = source.kind } }
    if source.value ~= nil then copy.source.value = source.value end
    if type(source.paths) == "table" then
        copy.source.paths = utils.deepcopy(source.paths)
    end
    local drill = source.drill
    if type(drill) == "table" and type(drill.label) == "string" then
        copy.source.drill = { label = drill.label }
        if type(drill.path) == "string" then copy.source.drill.path = drill.path end
        if drill.series == true then copy.source.drill.series = true end
        if type(drill.parent) == "table" then
            copy.source.drill.parent = { label = drill.parent.label }
        end
        if type(drill.files) == "table" then
            copy.source.drill.files = utils.deepcopy(drill.files)
        end
    end
    if type(state.active_id) == "string" then
        copy.active_id = state.active_id
    end
    return copy
end

local function save_home_strip_state(dcfg, state)
    if type(dcfg) ~= "table" then return false end
    local remembered = copy_home_strip_state(state)
    if not remembered then return false end
    if remembered.source.drill then
        remembered.source.drill.files = nil
    end
    dcfg.strip_memory = remembered
    return PresetStore.saveSettings("home", require("modules/library/home/pages").root(dcfg))
end

local function home_is_on_top(menu)
    if menu == nil then return false end
    local stack = UIManager._window_stack
    if type(stack) ~= "table" then return false end
    for index = #stack, 1, -1 do
        local widget = stack[index] and stack[index].widget
        if widget and not widget.toast then
            return rawequal(widget, menu)
        end
    end
    return false
end

local function mark_home_rebuild_needed(refresh_stats, reload_config)
    local menu = ctx.home_menu
    if not menu or menu._zen_home_closing then return end
    menu._zen_home_needs_rebuild = true
    if refresh_stats == true then menu._zen_home_refresh_stats = true end
    if reload_config == true then menu._zen_home_reload_config = true end
end

-- Upgraded covers only affect the cover rows; resume rebuilds those in place.
local function mark_home_cover_rows_stale()
    local menu = ctx.home_menu
    if menu and not menu._zen_home_closing then menu._zen_home_cover_rows_stale = true end
end

local home_close_hook_installed = false
local function install_home_close_hook()
    if home_close_hook_installed or type(UIManager.close) ~= "function" then return end
    home_close_hook_installed = true
    local orig_close = UIManager.close
    UIManager.close = function(self, widget, ...)
        local result = orig_close(self, widget, ...)
        local menu = ctx.home_menu
        if menu and menu._zen_home_needs_repaint
                and not menu._zen_home_closing
                and menu._zen_home_suspended ~= true
                and home_is_on_top(menu) then
            local resumed = type(menu._zen_home_resume) == "function"
                and menu:_zen_home_resume()
            if not resumed then
                menu._zen_home_needs_repaint = nil
                self:setDirty(menu, "ui")
            end
        end
        return result
    end
end

local function request_home_repaint(menu, refresh)
    if not menu or menu._zen_home_closing then return false end
    if not rawequal(menu, ctx.home_menu) or menu._zen_home_suspended == true
            or not home_is_on_top(menu) then
        menu._zen_home_needs_repaint = true
        install_home_close_hook()
        return false
    end
    menu._zen_home_needs_repaint = nil
    UIManager:setDirty(menu, refresh)
    return true
end

local HOME_CLOCK_MINUTE_FORMAT = "%Y-%j %H:%M"

local function refresh_home_clock_widgets(menu, suppress_repaint, item_keys)
    if not menu or menu._zen_home_closing then return end
    local refreshes_time = type(item_keys) ~= "table"
    for _i, key in ipairs(refreshes_time and {} or item_keys) do
        if key == "time" then refreshes_time = true; break end
    end
    if refreshes_time then menu._zen_home_clock_minute = os.date(HOME_CLOCK_MINUTE_FORMAT) end
    local can_repaint = suppress_repaint ~= true
        and rawequal(menu, ctx.home_menu)
        and menu._zen_home_suspended ~= true
        and home_is_on_top(menu)
    local needs_full_repaint = false

    for _i, entry in ipairs(menu._zen_home_clock_refreshers or {}) do
        local refresh = type(entry) == "table" and entry.refresh or entry
        local widget = type(entry) == "table" and entry.widget or nil
        local refresh_keys = type(entry) == "table" and entry.keys or nil
        local dimen = widget and widget.dimen
        local region
        if dimen and dimen.x ~= nil and dimen.y ~= nil and dimen.w and dimen.h then
            region = require("ui/geometry"):new{
                x = dimen.x, y = dimen.y, w = dimen.w, h = dimen.h,
            }
        end

        local matches = type(item_keys) ~= "table" or type(refresh_keys) ~= "table"
        if not matches then
            local wanted = {}
            for _j, key in ipairs(item_keys) do wanted[key] = true end
            for _j, key in ipairs(refresh_keys) do
                if wanted[key] then matches = true; break end
            end
        end

        if matches and type(refresh) == "function" then
            local ok, did_refresh, relative_regions = pcall(refresh, item_keys)
            if not ok then
                logger.warn("embedded clock refresh failed:", tostring(did_refresh))
            elseif did_refresh and suppress_repaint ~= true then
                if can_repaint and region and menu._zen_home_editing then
                    UIManager:setDirty(menu, "ui", region) -- through the page, so edit outlines stay on top
                elseif can_repaint and region and type(UIManager.widgetRepaint) == "function" then
                    local regions = { region }
                    if type(relative_regions) == "table" and #relative_regions > 0 then
                        regions = {}
                        local Geom = require("ui/geometry")
                        for _j, relative in ipairs(relative_regions) do
                            if type(relative) == "table" and relative.x ~= nil
                                    and relative.y ~= nil and relative.w and relative.h then
                                regions[#regions + 1] = Geom:new{
                                    x = region.x + relative.x,
                                    y = region.y + relative.y,
                                    w = relative.w,
                                    h = relative.h,
                                }
                            end
                        end
                        if #regions == 0 then regions[1] = region end
                    end
                    local Screen = require("device").screen
                    local bb = Screen.bb
                    if bb then
                        local bg_path = type(Background.library_path) == "function"
                            and Background.library_path(ctx.zen_plugin) or ""
                        for _j, dirty_region in ipairs(regions) do
                            if bg_path == "" or not Background.paintScreenRegion(bb,
                                    dirty_region.x, dirty_region.y,
                                    dirty_region.x, dirty_region.y,
                                    dirty_region.w, dirty_region.h, bg_path) then
                                bb:paintRect(dirty_region.x, dirty_region.y,
                                    dirty_region.w, dirty_region.h, Blitbuffer.COLOR_WHITE)
                            end
                            local card = type(entry) == "table" and entry.item and entry.item.card
                            if card then card:paintFillIn(bb, dirty_region) end
                        end
                    end
                    UIManager:widgetRepaint(widget, region.x, region.y)
                    for _j, dirty_region in ipairs(regions) do
                        UIManager:setDirty(nil, "ui", dirty_region, menu.dithered)
                    end
                else
                    needs_full_repaint = true
                end
            end
        end
    end

    if needs_full_repaint then request_home_repaint(menu, "ui") end
end

ctx.HOME_CLOCK_MINUTE_FORMAT, ctx.M, ctx.RAKUYOMI_PROVIDER = HOME_CLOCK_MINUTE_FORMAT, M, RAKUYOMI_PROVIDER
ctx.copy_home_strip_pages, ctx.copy_home_strip_state = copy_home_strip_pages, copy_home_strip_state
ctx.home_frame_bg, ctx.home_is_on_top, ctx.logger = home_frame_bg, home_is_on_top, logger
ctx.mark_home_cover_rows_stale = mark_home_cover_rows_stale
ctx.refresh_home_clock_widgets, ctx.request_home_repaint = refresh_home_clock_widgets, request_home_repaint
ctx.save_home_strip_state = save_home_strip_state
require("modules/library/home/cache")(ctx)
local clear_home_dataset_derived = ctx.clear_home_dataset_derived
local invalidate_home_dataset_path = ctx.invalidate_home_dataset_path
local invalidate_home_library_dataset = ctx.invalidate_home_library_dataset
local invalidate_home_book_cache = ctx.invalidate_home_book_cache
local remove_home_book_cache_entry = ctx.remove_home_book_cache_entry
local trim_home_book_cache, clear_home_book_cache = ctx.trim_home_book_cache, ctx.clear_home_book_cache

require("modules/library/home/cover_upgrade")(ctx)

local function refresh_shared_state()
    if ctx.zen_plugin then
        ctx.zen_shared = SharedState.restore(ctx.zen_plugin) or ctx.zen_shared
    end
    return ctx.zen_shared
end

ctx.refresh_shared_state = refresh_shared_state
require("modules/library/home/config")(ctx)
local load_zen_config, ensure_home_cfg = ctx.load_zen_config, ctx.ensure_home_cfg
local resolve_rows = ctx.resolve_rows

require("modules/library/home/data_provider")(ctx)

require("modules/library/home/focus")(ctx)

require("modules/library/home/content")(ctx)

require("modules/library/home/view")(ctx)
local rows_have_date_dependent = ctx.rows_have_date_dependent
local home_shell_is_compatible = ctx.home_shell_is_compatible

function M.getActivePage()
    return ctx.home_menu and (ctx.home_menu.page or 1)
end

-- Opens Home in edit mode, switching to it (and to `page`) first.
---@param page integer?
function M.edit(page)
    local menu = ctx.home_menu
    if not (menu and home_is_on_top(menu)) and type(State.navbar_open_tab) == "function" then
        State.navbar_open_tab("home")
    end
    -- Home may take a few ticks to be built and on top.
    local tries = 0
    local function start()
        local home = ctx.home_menu
        if home and home._zen_home_start_edit and home_is_on_top(home) and home._zen_home_suspended ~= true then
            if page and ctx.home_page ~= page then
                ctx.home_page = page
                home:_zen_home_page_changed()
            end
            return home:_zen_home_start_edit()
        end
        tries = tries + 1
        if tries < 15 then UIManager:scheduleIn(0.2, start) end
    end
    UIManager:nextTick(start)
end

-- The Home page shown, from 1; the first after a restart.
function M.shownPage()
    return ctx.home_page or 1
end

-- The page Home shows and how many it has; 1, 1 while Home is closed.
---@return integer page
---@return integer count
function M.pages()
    local menu = ctx.home_menu
    if not (menu and menu._zen_home_pages) then return 1, 1 end
    return menu:_zen_home_pages()
end

-- Home's button pressed while Home shows: a paged strip goes back to its first page, else the next
-- Home page shows. False when Home isn't showing, so the caller opens it.
---@return boolean
function M.advance()
    local menu = ctx.home_menu
    if not (menu and M.isActiveOnTop() and menu._zen_home_show_page) then return false end
    -- Strip offsets outlive a page switch, so only a strip that shows is reset.
    if menu._zen_home_has_strip == true and M.resetStripPages() then return true end
    local page, count = M.pages()
    if count > 1 then menu:_zen_home_show_page(page + 1) end
    return true
end

function M.getActiveWidgets()
    return ctx.home_menu and { ctx.home_menu } or {}
end

function M.suspendActive()
    local menu = ctx.home_menu
    if not menu or menu._zen_home_closing then return false end
    menu._zen_home_focus_index = nil
    menu._zen_home_focus_id = nil
    menu._zen_home_focus_key = nil
    menu._zen_home_focus_suspended = nil
    if menu._zen_home_editing then -- leaving Home ends edit mode, and gives back the navbar
        menu._zen_home_editing = nil
        menu._zen_home_needs_rebuild = true
        if menu._zen_rebuild_navbar_in_place then menu._zen_rebuild_navbar_in_place() end
    end
    if menu._zen_home_suspended ~= true then
        menu._zen_home_suspended = true
        menu._zen_home_suspended_at = now()
    end
    if UIManager._dirty then UIManager._dirty[menu] = nil end
    return true
end

function M.resumeActive(refresh_type)
    local menu = ctx.home_menu
    if not menu or menu._zen_home_closing
            or type(menu._zen_home_resume) ~= "function" then
        return false, "missing"
    end
    if not home_is_on_top(menu) then return false, "not_top" end
    if menu._zen_navbar_refresh_pending == true then
        menu._zen_navbar_refresh_pending = nil
        if type(menu._zen_reinject_navbar) == "function"
                and menu:_zen_reinject_navbar() == "reopened" then
            return true, "rebuilt"
        end
    end
    return menu:_zen_home_resume(refresh_type)
end

function M.invalidateNavbar()
    local menu = ctx.home_menu
    if not menu or menu._zen_home_closing
            or type(menu._zen_reinject_navbar) ~= "function" then
        return false
    end
    menu._zen_navbar_refresh_pending = true
    return true
end

function M.setCoverCacheBudget(bytes)
    bytes = tonumber(bytes)
    if not bytes or bytes < 0 then return false end
    ctx.home_book_cache_byte_budget = math.floor(bytes)
    if ctx.home_book_cache_byte_budget == 0 then
        for _i, key in ipairs(ctx.home_book_cache_order) do
            remove_home_book_cache_entry(key)
        end
        ctx.home_book_cache_order = {}
    else
        trim_home_book_cache()
    end
    return true
end

function M.getCoverCacheStats()
    return {
        bytes = ctx.home_book_cache_bytes,
        byte_budget = ctx.home_book_cache_byte_budget,
        count = #ctx.home_book_cache_order,
    }
end

function M.invalidateBookCache(path, history_changed)
    invalidate_home_book_cache(path)
    invalidate_home_dataset_path(path, history_changed == true)
    mark_home_rebuild_needed()
    pcall(function()
        require("common/books/tbr_index").refreshPath(path)
    end)
end

function M.invalidateLibraryCache()
    invalidate_home_library_dataset()
end

-- A book source reported a change or books were deleted: those paths' cached details go now (none: any book).
-- Home refreshes on the next tick, once for any number of reports, rebuilding only what changed; history is reread.
local sources_refresh_scheduled = false
function M.sourcesChanged(paths)
    local any_path = false
    for _i, path in ipairs(type(paths) == "table" and paths or {}) do
        if type(path) == "string" and path ~= "" then
            any_path = true
            M.invalidateBookCache(path, true)
        end
    end
    if not any_path then
        clear_home_book_cache()
        local dataset = ctx.home_dataset_cache
        if dataset then
            dataset.generation = dataset.generation + 1
            dataset.history = nil
            -- Any book's status may have changed (e.g. statusChanged()).
            dataset.effective_status = {}
            dataset.status_data = {}
            clear_home_dataset_derived(dataset)
        end
        mark_home_rebuild_needed()
    end
    if not ctx.home_menu or ctx.home_menu._zen_home_closing then return end
    -- A drilled-into group's books are looked up again on the next build.
    local runtime = ctx.home_menu._zen_home_strip_runtime
    local source = type(runtime) == "table" and runtime.source
    local drill = type(source) == "table" and source.drill
    if type(drill) == "table" then drill.files = nil end
    if not M.isActiveOnTop() then
        -- Resumed (and rebuilt as needed) when shown again.
        request_home_repaint(ctx.home_menu, "ui")
        return
    end
    if sources_refresh_scheduled then return end
    sources_refresh_scheduled = true
    UIManager:nextTick(function()
        sources_refresh_scheduled = false
        if not M.isActiveOnTop() then
            if ctx.home_menu then request_home_repaint(ctx.home_menu, "ui") end
            return
        end
        if not M.resumeActive() then M.rebuildActive() end
    end)
end

function M.invalidateTBRCache()
    local dataset = ctx.home_dataset_cache
    if dataset then
        dataset.generation = dataset.generation + 1
        dataset.tbr_revision = nil
        dataset.tbr = nil
        dataset.ordered_paths = {}
        dataset.strip_paths = {}
    end
    M.rebuildActive()
end

function M.rebuildActive()
    if ctx.home_menu and ctx.home_menu._home_rebuild then
        if ctx.home_menu._zen_home_suspended == true
                or not home_is_on_top(ctx.home_menu) then
            mark_home_rebuild_needed(true, true)
            request_home_repaint(ctx.home_menu, "ui")
            return true
        end
        local cfg = load_zen_config()
        local dcfg = type(cfg) == "table" and ensure_home_cfg() or nil
        if dcfg and not home_shell_is_compatible(ctx.home_menu, dcfg) then
            local old_menu = ctx.home_menu ---@type table checked above
            ctx.home_menu = nil
            ctx.home_edit_carry = old_menu._zen_home_editing -- the new view stays in edit mode
            old_menu._zen_home_closing = true
            UIManager:close(old_menu)
            M.showHomeView(ctx.home_inject_navbar)
            return true
        end
        ctx.home_menu:_home_rebuild(true, true)
        return true
    end
    return false
end

function M.showTagInStrip(tag)
    if type(tag) ~= "string" or tag == "" or not ctx.home_menu
            or ctx.home_menu._zen_home_has_strip ~= true then return false end
    local state = { source = { kind = "tag", value = tag } }
    ctx.home_menu._zen_home_strip_runtime = state
    ctx.home_strip_page_state = nil
    save_home_strip_state(require("modules/library/home/pages").view(ensure_home_cfg(), ctx.home_page), state)
    return M.rebuildActive()
end

function M.resetStripPages()
    if not (M.isActiveOnTop() and ctx.home_menu and ctx.home_menu._zen_home_reset_strip_pages) then
        return false
    end
    return ctx.home_menu:_zen_home_reset_strip_pages()
end

function M.refreshDateDependentActive(force)
    if not (M.isActiveOnTop() and ctx.home_menu and ctx.home_menu._home_rebuild) then
        return false
    end
    if not force and ctx.home_menu._zen_home_built_day == os.date("%Y-%j") then
        return false
    end
    local cfg = load_zen_config()
    local dcfg = type(cfg) == "table" and ensure_home_cfg() or nil
    if not dcfg or not rows_have_date_dependent(resolve_rows(dcfg)) then
        return false
    end
    ctx.home_menu:_home_rebuild(true)
    return true
end

-- Keep the built Home off the window stack while a book is open (memory permitting);
-- showHomeView reshows it and only refreshes what the reading session changed.
function M.park()
    local menu = ctx.home_menu
    if not menu or menu._zen_home_closing or menu._zen_home_parked
            or type(menu._zen_home_rebuild_rows) ~= "function"
            or not MemoryPolicy.canPrewarmGroups() then
        return false
    end
    local stack = UIManager._window_stack or {}
    for i = #stack, 1, -1 do
        if stack[i].widget == menu then table.remove(stack, i) end
    end
    M.suspendActive()
    require("common/core/clock_timer").unbind(menu) -- no minute wakeups while reading
    menu._zen_home_parked = true
    menu._zen_navbar_refresh_pending = true -- the next FileManager owns a new navbar
    return true
end

function M.discardParked()
    if ctx.home_menu and ctx.home_menu._zen_home_parked then M.closeAll(true) end
end

function M.hasActive()
    return ctx.home_menu ~= nil
end

function M.isActiveOnTop()
    if not ctx.home_menu then return false end
    return home_is_on_top(ctx.home_menu)
end

-- A parked Home survives FileManager teardown; `force` (shutdown) discards it too.
function M.closeAll(force)
    local menu = ctx.home_menu
    if not menu or (menu._zen_home_parked and not force) then return end
    ctx.home_menu = nil
    if not menu._zen_home_closing then
        menu._zen_home_closing = true
        UIManager:close(menu)
    end
end

Registry.setRefreshCallback(M.rebuildActive)
if type(BookSources.setHome) == "function" then BookSources.setHome(M) end
if type(BookSources.onChanged) == "function" then
    BookSources.onChanged(function(paths) M.sourcesChanged(paths) end)
end
MemoryPolicy.registerHomeCache(M)

-- File, folder and selection deletes all reach fileDeleted for history books. With autoremove
-- off it only dims the entry and history.lua is untouched, so Home's cache signature misses it.
local ReadHistory = require("readhistory")
local orig_file_deleted = ReadHistory.fileDeleted
if type(orig_file_deleted) == "function" then
    ReadHistory.fileDeleted = function(self, path_or_index, ...)
        local entry = type(path_or_index) == "number" and self.hist[path_or_index]
        local path = entry and entry.file or path_or_index
        local result = orig_file_deleted(self, path_or_index, ...)
        if type(path) == "string" then M.sourcesChanged({ path }) end
        return result
    end
end

local function register_home_api(zen_plugin)
    if not zen_plugin or type(zen_plugin.config) ~= "table" then return end
    ctx.zen_shared = SharedState.register(zen_plugin, { home = M })
    ctx.zen_plugin = zen_plugin
    State.home_advance = M.advance
end

SharedState.registerLoader("home", register_home_api)

---@param plugin ZenPlugin
return { apply = function(plugin)
    register_home_api(plugin)
end }
