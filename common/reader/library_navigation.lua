-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

local Features = require("common/core/features")
local paths = require("common/core/paths")
local State = require("common/core/state")

---@class ZenLibraryNavigation
local M = {}

local function closeConfigMenuForTransition(ui)
    local was_tearing_down = ui.tearing_down
    ui.tearing_down = true
    local ok, err = pcall(
        ui.handleEvent, ui, require("ui/event"):new("CloseConfigMenu"))
    ui.tearing_down = was_tearing_down
    if not ok then error(err) end
end

local function closeReaderOverlays(ui)
    local was_tearing_down = ui.tearing_down
    ui.tearing_down = true
    local ok, err = pcall(
        require("common/core/utils").closeWidgetsAbove, ui.dialog or ui)
    ui.tearing_down = was_tearing_down
    if not ok then error(err) end
end

local function hideRestoredItemUnderline(plugin)
    local features = plugin and plugin.config and plugin.config.features
    if type(features) ~= "table" or features.browser_hide_underline ~= true then return end
    local ok_fm, FileManager = pcall(require, "apps/filemanager/filemanager")
    if not ok_fm or not FileManager then return end
    local chooser = FileManager.instance and FileManager.instance.file_chooser
    local selected = chooser and chooser.selected
    local row = selected and chooser.layout and chooser.layout[selected.y]
    local item = row and row[selected.x]
    if item and type(item.onUnfocus) == "function" then item:onUnfocus() end
end

---@param plugin? ZenPlugin
---@return boolean
function M.restoreEnabled(plugin)
    return Features.enabled(plugin, "restore_library_view")
end

---@return string
function M.defaultTabIcon()
    local get_icon = State.navbar_default_tab_icon
    local icon = type(get_icon) == "function" and get_icon()
    return (type(icon) == "string" and icon ~= "") and icon or "library"
end

-- Library buttons in the reader: the saved spot when restoring, unless that is Home.
---@param plugin? ZenPlugin
---@return table
function M.libraryOptions(plugin)
    local state = State.library_state
    if M.restoreEnabled(plugin) and not (state and state.tab == "home") then return {} end
    return { target_tab = "books" }
end

local function openHomeDir()
    local fm = require("apps/filemanager/filemanager").instance
    local home_dir = paths.getHomeDir()
    if not (fm and fm.file_chooser and home_dir) then return false end
    fm.file_chooser.path_items[home_dir] = nil
    fm.file_chooser:changeToPath(home_dir)
    return true
end

local tab_views = {
    home = { "home", "showHomeView" },
    authors = { "group_view", "showAuthorsView" },
    series = { "group_view", "showSeriesView" },
    tags = { "group_view", "showTagsView" },
    to_be_read = { "group_view", "showTBRView" },
}

-- Opens a tab through the navbar, or its view directly when the navbar is off.
---@param plugin? ZenPlugin
---@param tab_id string
---@return boolean
function M.openTab(plugin, tab_id)
    local open = State.navbar_open_tab
    if type(open) == "function" and open(tab_id) ~= false then return true end
    if tab_id == "books" then return openHomeDir() end
    local view = tab_views[tab_id]
    local owner = view and require("common/core/shared_state").get(plugin, view[1])
    if not (owner and type(owner[view[2]]) == "function") then return false end
    owner[view[2]]()
    return true
end

---@param ui? table
---@param plugin? ZenPlugin
---@param close_menu fun()
function M.openDefault(ui, plugin, close_menu)
    local was_tearing_down = ui and ui.tearing_down
    if ui and ui.document then ui.tearing_down = true end
    require("ui/uimanager"):scheduleIn(0, function()
        close_menu()
        if ui and ui.document then ui.tearing_down = was_tearing_down end
        if not ui then return end
        if ui.document then
            M.showFromReader(ui, plugin, {
                force_default = not M.restoreEnabled(plugin)
                    or not paths.isInHomeDir(ui.document.file),
            })
        else
            local is_default_active = State.navbar_is_default_tab_active
            if type(is_default_active) == "function" and is_default_active() then
                local resolve = State.navbar_resolve_default_tab
                if type(resolve) ~= "function" or resolve() ~= "books" then return end
            end
            local fm = require("apps/filemanager/filemanager").instance
            if fm then require("common/core/utils").closeWidgetsAbove(fm) end
            local open_default = State.navbar_open_default_tab
            if type(open_default) == "function" then
                open_default()
            else
                openHomeDir()
            end
        end
    end)
end

---@param plugin? ZenPlugin
---@return boolean
function M.returnToRakuyomiReader(plugin)
    local rakuyomi = plugin and plugin.config and plugin.config.rakuyomi
    if not rakuyomi or rakuyomi.open_on_manga_exit ~= true then return false end
    local ok, MangaReader = pcall(require, "MangaReader")
    if not ok or type(MangaReader) ~= "table"
            or MangaReader.is_showing ~= true
            or not MangaReader.chapter
            or type(MangaReader.onReturn) ~= "function" then
        return false
    end
    local returned, err = pcall(MangaReader.onReturn, MangaReader)
    if not returned then
        require("common/core/zen_logger").new("library_navigation").warn("Rakuyomi return failed", err)
    end
    return returned
end

---@param ui? table
---@param plugin? ZenPlugin
---@param opts? table
---@return boolean
function M.showFromReader(ui, plugin, opts)
    if not ui or not ui.document then return false end

    opts = type(opts) == "table" and opts or {}
    local file = ui.document.file
    local open_home = opts.open_home == true
    local force_default = opts.force_default == true
    local target_tab = opts.target_tab
    local target_folder = opts.target_folder
    local target_tag = opts.target_tag
    local restore = M.restoreEnabled(plugin)
    local outside_home = file and not paths.isInHomeDir(file)
    local default_requested = false
    State.last_read_file = file

    closeConfigMenuForTransition(ui)
    closeReaderOverlays(ui)
    if not opts.after_close and M.returnToRakuyomiReader(plugin) then
        return true
    end

    local can_show_file_manager = type(ui.showFileManager) == "function"
    if can_show_file_manager then
        if open_home then
            State.open_home_after_filemanager = true
        elseif target_tab then
            State.open_target_tab = target_tab
        elseif target_folder then
            State.open_target_folder = target_folder
        elseif target_tag then
            State.open_target_tag = target_tag
        elseif force_default then
            State.force_default_library_tab = true
            default_requested = true
        elseif not restore and not outside_home then
            State.force_default_library_tab = true
            default_requested = true
        elseif outside_home and not restore then
            State.keep_book_location = true
        end
    end

    ui:onClose()
    -- onClose flushed doc_settings; prime status caches so Home skips re-parsing the sidecar.
    if file and ui.doc_settings then
        pcall(function()
            if require("common/books/book_status").prime(file, ui.doc_settings) then
                require("common/books/tbr_index").refreshPath(file, ui.doc_settings)
            end
        end)
    end
    if opts.after_close then opts.after_close() end
    if can_show_file_manager then
        ui:showFileManager(file)
        hideRestoredItemUnderline(plugin)
        -- KOReader bypasses FileManager.showFiles when an instance survived teardown.
        if default_requested and State.force_default_library_tab == true then
            local open_default = State.navbar_open_default_tab
            if type(open_default) == "function" then
                State.force_default_library_tab = nil
                State.library_state = nil
                open_default()
            end
        end
        local pending_tab = State.open_home_after_filemanager and "home" or State.open_target_tab
        if pending_tab then
            State.library_state = nil
            if M.openTab(plugin, pending_tab) then
                State.open_home_after_filemanager = nil
                State.open_target_tab = nil
            end
        end
        if target_folder and State.open_target_folder ~= nil then
            local ok_fm, FileManager = pcall(require, "apps/filemanager/filemanager")
            local fm = ok_fm and FileManager and FileManager.instance
            if fm and fm.file_chooser then
                State.open_target_folder = nil
                local open_folder = State.navbar_open_folder
                if type(open_folder) == "function" then
                    open_folder(target_folder)
                else
                    local direct_archive = paths.isArchiveRoot(target_folder)
                    fm.file_chooser._zen_direct_archive_root = direct_archive
                        and paths.getArchiveDir() or nil
                    fm.file_chooser._zen_opening_archive_root = direct_archive or nil
                    fm.file_chooser:changeToPath(target_folder)
                end
            end
        end
        if target_tag and State.open_target_tag ~= nil then
            local GroupView = require("common/core/shared_state").get(plugin, "group_view")
            if GroupView and type(GroupView.showTagDetail) == "function" then
                State.open_target_tag = nil
                GroupView.showTagDetail(target_tag)
            end
        end
    end
    return true
end

return M
