-- The Zen Settings and Library tabs in KOReader's top menu, placed around Controls and the Launcher.
-- Patches each menu class once per process so the tabs survive menu rebuilds.
local Features = require("common/core/features")
local library_navigation = require("common/reader/library_navigation")
local paths = require("common/core/paths")
local Recovery = require("common/core/recovery")
local zen_updater = require("modules/settings/zen_updater")

local M = {}

local plugin_ref -- the latest instance: KOReader builds one per FileManager and per ReaderUI
local update_icon
-- Weak-keyed table of FileManagerMenu/ReaderMenu instances that have been patched,
-- so the on_update_found callback can rebuild their tab_item_table dynamically.
local menu_instances = setmetatable({}, { __mode = "k" })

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
    return require("common/core/utils").controlReplacesMenuTab(
        plugin_ref and plugin_ref.config, id)
end

local function zen_panel_hidden()
    if Recovery.safe_mode then return false end -- Zen Settings is the way out of safe mode
    local _cfg = plugin_ref and plugin_ref.config
    local _lc = _cfg and _cfg.lockdown
    local _ft = _cfg and _cfg.features
    -- With Controls off its Lockdown button is gone; keep Zen Settings as the way back.
    local hidden_by_lockdown = type(_lc) == "table" and _lc.disable_settings_panel == true
        and type(_ft) == "table" and _ft.lockdown_mode == true and _ft.quick_settings == true
    return hidden_by_lockdown or control_replaces_tab("zen_settings")
end

local function flip_lh_rh_icons()
    local _cfg = plugin_ref and plugin_ref.config
    local _qs = _cfg and _cfg.quick_settings
    if type(_qs) == "table" and _qs.flip_lh_rh_icon ~= nil then
        return _qs.flip_lh_rh_icon == true
    end
    local _menu = _cfg and _cfg.menu
    return type(_menu) == "table" and _menu.flip_lh_rh_icons == true
end

local function library_home_icon()
    return library_navigation.defaultTabIcon(plugin_ref)
end

local function app_launcher_enabled()
    return Features.enabled(plugin_ref, "app_launcher")
        and not control_replaces_tab("launcher")
end

local function make_zen_settings_tab(m_self)
    local tab = {
        id = "zen_ui",
        icon = zen_updater.has_update() and update_icon or "_zen_settings_tab",
        remember = false,
    }
    tab.callback = function()
        require("ui/uimanager"):scheduleIn(0, function()
            local UIManager = require("ui/uimanager")
            if m_self.menu_container then
                UIManager:close(m_self.menu_container)
                m_self.menu_container = nil
            end
            if plugin_ref then
                require("modules/settings/page").show(plugin_ref)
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
    local qs = rawget(_G, "__ZEN_UI_QUICK_SETTINGS")
    if qs and qs.syncTab then qs.syncTab(m_self) end
    local panel_hidden = zen_panel_hidden()
    m_self._zen_home_tab_item.icon = library_home_icon()
    if not panel_hidden then
        if not m_self._zen_tab_item then
            m_self._zen_tab_item = make_zen_settings_tab(m_self)
        end
        m_self._zen_tab_item.icon = zen_updater.has_update()
            and update_icon or "_zen_settings_tab"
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

local function inject_zen_tab(menu_class)
    if not menu_class or menu_class.__zen_ui_tab_patched then return end
    menu_class.__zen_ui_tab_patched = true
    local orig_sut = menu_class.setUpdateItemTable
    menu_class.setUpdateItemTable = function(m_self)
        orig_sut(m_self)
        if type(m_self.tab_item_table) ~= "table" or not plugin_ref then return end
        -- Remove KOReader's default filebrowser tab; our library tab replaces it.
        for i = #m_self.tab_item_table, 1, -1 do
            if m_self.tab_item_table[i].id == "filemanager" then
                table.remove(m_self.tab_item_table, i)
                break
            end
        end
        menu_instances[m_self] = true
        local _panel_hidden = zen_panel_hidden()
        if not _panel_hidden then
            m_self._zen_tab_item = make_zen_settings_tab(m_self)
        end
        local home_tab = { id = "zen_library_home", icon = library_home_icon(), remember = false }
        home_tab.callback = function()
            library_navigation.openDefault(m_self.ui, plugin_ref, function()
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

-- Refresh any open settings page and all known zen-tab icons when an update
-- is found. Keep icon updates in place because KOReader's MenuSorter
-- mutates self.menu_items during sorting (it nils out KOMenu:menu_buttons
-- and every consumed leaf), so a second pass crashes in menusorter.lua at
-- `ipairs(menu_table["KOMenu:menu_buttons"])`. The onShowMenu patch above
-- also refreshes the icon, so this is just for the case where a menu
-- instance already exists when the background check finishes.
local function on_update_found()
    local icon = zen_updater.has_update() and update_icon or "_zen_settings_tab"
    for m_instance in pairs(menu_instances) do
        if m_instance._zen_tab_item then
            m_instance._zen_tab_item.icon = icon
        end
    end
    local settings_page = rawget(_G, "__ZEN_UI_SETTINGS_PAGE")
    if settings_page and type(settings_page.updateItems) == "function" then
        settings_page:updateItems()
    end
end

-- Settings whose availability depends on external KOReader state (such as
-- the configured archive folder) can ask us to rebuild the cached Zen tab.
-- Closures only use process-wide state, so one copy serves every instance.
local function install_refresh()
    local archive_was_available = paths.getArchiveDir() ~= nil
    _G.__ZEN_UI_REFRESH_SETTINGS = function(force)
        local archive_available = paths.getArchiveDir() ~= nil
        if not force and archive_available == archive_was_available then return end
        if archive_available and not archive_was_available then
            plugin_ref.config.navbar.show_tabs.archive = false
            plugin_ref:saveConfig()
        end
        archive_was_available = archive_available
        for m_instance in pairs(menu_instances) do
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
end

-- Each instance, as soon as it starts: the tabs act for the newest one.
function M.attach(plugin)
    plugin_ref = plugin
end

-- Each instance, after its features: the class patches themselves apply once.
function M.install(zen_update_icon, first_instance)
    update_icon = zen_update_icon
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

    local ok_fm, FileManagerMenu = pcall(require, "apps/filemanager/filemanagermenu")
    if ok_fm then inject_zen_tab(FileManagerMenu) end

    local ok_rm, ReaderMenu = pcall(require, "apps/reader/modules/readermenu")
    if ok_rm then inject_zen_tab(ReaderMenu) end

    zen_updater._on_update_found = on_update_found
    if first_instance then install_refresh() end
end

return M
