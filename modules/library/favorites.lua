local function apply_favorites()
    local FileManagerCollection = require("apps/filemanager/filemanagercollection")
    local Menu = require("ui/widget/menu")
    local SharedState = require("common/core/shared_state")
    local _ = require("gettext")

    local zen_plugin = rawget(_G, "__ZEN_UI_PLUGIN")
    if not zen_plugin or type(zen_plugin.config) ~= "table" then
        return
    end

    local function is_enabled()
        local features = zen_plugin.config and zen_plugin.config.features
        return type(features) == "table" and features.favorites == true
    end

    local function get_shared(key)
        return SharedState.get(zen_plugin, key)
    end

    -- Returns true when status_bar is enabled AND hide_browser_bar is true
    -- (matching what status_bar.lua does when creating the filebrowser titlebar).
    -- In that mode the filebrowser has a minimal-height TitleBar, and we must
    -- give favorites the exact same height so covers line up.
    local function should_match_statusbar_height()
        local features = zen_plugin.config and zen_plugin.config.features
        if type(features) ~= "table" or features.status_bar ~= true then
            return false
        end
        local sb_cfg = type(zen_plugin.config.status_bar) == "table"
            and zen_plugin.config.status_bar or {}
        -- Default for hide_browser_bar is true (matches status_bar config_default)
        local hide = sb_cfg.hide_browser_bar
        return hide == true or hide == nil
    end

    -- Hook Menu:init() so the favorites BookList TitleBar is created with the
    -- same minimal height as the filebrowser TitleBar (status_bar + hide_browser_bar
    -- case).  This makes others_height equal in both views so the first cover
    -- row appears at the same Y position — covers "line up" when switching tabs.
    --
    -- favorites is applied after navbar in FEATURES, so our wrapper
    -- is the outermost hook.  We temporarily patch TitleBar.new exactly the
    -- same way status_bar.lua does for FileManager.setupLayout.
    local orig_menu_init = Menu.init
    function Menu:init()
        if self.name == "collections" and is_enabled() and should_match_statusbar_height() then
            local TitleBar   = require("ui/widget/titlebar")
            local orig_tb_new = TitleBar.new
            TitleBar.new = function(cls, t)
                if type(t) == "table" then
                    t.subtitle                = nil
                    t.subtitle_fullwidth      = nil
                    t.left_icon               = nil
                    t.left_icon_tap_callback  = nil
                    t.left_icon_hold_callback = nil
                    t.right_icon              = nil
                    t.right_icon_tap_callback  = nil
                    t.right_icon_hold_callback = nil
                    t.close_callback          = nil   -- prevents TitleBar:init re-adding right "close" icon
                    t.title_tap_callback      = nil
                    t.title_hold_callback     = nil
                    t.bottom_v_padding        = 0
                    t.title                   = " "  -- same placeholder used by status_bar
                end
                return orig_tb_new(cls, t)
            end
            orig_menu_init(self)
            TitleBar.new = orig_tb_new
        else
            orig_menu_init(self)
        end
    end

    local function clean_nav(menu, show_back)
        if not menu then return end

        -- === Fix partial-row left-alignment ===
        -- CoverBrowser sets _do_center_partial_rows = true on the FIRST call to
        -- updateItemTable (inside its _coverbrowser_overridden setup block), which
        -- runs before this function.  Setting the flag false here and rebuilding
        -- items ensures the first *painted* frame is left-aligned.  Subsequent
        -- renders are handled by the updateItemTable hook below.
        menu._do_center_partial_rows = false
        -- Clear onReturn before updateItems so updatePageInfo won't show the
        -- page_return_arrow (stale coll_list ref on FileManagerCollection can
        -- leave onReturn set even in the navbar-favorites case).
        if not show_back then
            menu.onReturn = nil
        end
        local UIManager = require("ui/uimanager")
        menu:updateItems(1, true)

        -- === Permanently suppress the back-arrow button ===
        -- Must come AFTER updateItems() — updatePageInfo() (called by updateItems)
        -- runs page_return_arrow:showHide(onReturn ~= nil) which would re-show the
        -- arrow on every scroll if we only called hide().
        -- Fix: override show/showHide on the instance so it can never be made
        -- visible again, and zero its dimen so taps pass through it.
        local arrow = menu.page_return_arrow
        if arrow then
            local Geom = require("ui/geometry")
            arrow:hide()
            arrow.show     = function() end  -- neutered: show() is a permanent no-op
            arrow.showHide = function() end  -- neutered: showHide() is a permanent no-op
            arrow.dimen    = Geom:new{ w = 0, h = 0 }
        end

        local tb = menu.title_bar
        if not tb then return end

        -- === Title-bar content ===
        local createStatusRow = get_shared("createStatusRow")
        local createStatusRowCustomBack = get_shared("createStatusRowCustomBack")

        if tb.title_group and #tb.title_group >= 2
                and (createStatusRow or createStatusRowCustomBack) then
            local status_row
            if show_back and createStatusRowCustomBack then
                local back_callback = menu.onReturn and function() menu.onReturn() end
                                   or function() end
                status_row = createStatusRowCustomBack(back_callback, _("Favorites"))
            elseif createStatusRow then
                local FileManager = require("apps/filemanager/filemanager")
                status_row = createStatusRow(nil, FileManager.instance, _("Favorites"))
            end

            if status_row then
                tb.title_group[2] = status_row
                tb.title_group:resetLayout()
            end

            -- Remove icon buttons from the TitleBar OverlapGroup so they no
            -- longer paint or intercept touches (they may be nil when the
            -- titlebar was created with the minimal wrapper above).
            local function remove_from_overlap(group, widget)
                if not widget then return end
                for i = #group, 1, -1 do
                    if rawequal(group[i], widget) then
                        table.remove(group, i)
                        return
                    end
                end
            end
            remove_from_overlap(tb, tb.left_button)
            remove_from_overlap(tb, tb.right_button)
            tb.has_left_icon  = false
            tb.has_right_icon = false

            -- Periodic refresh callback so autoRefresh preserves the back button.
            -- Uses repaintTitleBar which clears the region first (prevents overlap
            -- artifacts) and avoids marking the dithered menu dirty (prevents freeze).
            local repaintTitleBar = get_shared("repaintTitleBar")
            if show_back and createStatusRowCustomBack then
                local back_cb = menu.onReturn and function() menu.onReturn() end
                            or function() end
                menu._zen_status_refresh = function()
                    if tb.title_group and #tb.title_group >= 2 then
                        tb.title_group[2] = createStatusRowCustomBack(back_cb, _("Favorites"))
                        tb.title_group:resetLayout()
                        if repaintTitleBar then repaintTitleBar(tb) end
                    end
                end
            else
                menu._zen_status_refresh = function()
                    if tb.title_group and #tb.title_group >= 2 then
                        local FileManager = require("apps/filemanager/filemanager")
                        tb.title_group[2] = createStatusRow(nil, FileManager.instance, _("Favorites"))
                        tb.title_group:resetLayout()
                        if repaintTitleBar then repaintTitleBar(tb) end
                    end
                end
            end

            UIManager:setDirty(menu, "ui", tb.dimen)
            -- Clock refresh is handled centrally by status_bar.lua's autoRefresh.
        end
    end

    -- Prevent centering on *subsequent* updateItemTable calls (refreshes, page
    -- turns).  On the first call CoverBrowser's setup block always runs after
    -- this wrapper and re-sets the flag to true; clean_nav() corrects that via
    -- a manual updateItems() call after the initial build.
    local orig_updateItemTable = FileManagerCollection.updateItemTable
    function FileManagerCollection:updateItemTable(...)
        if is_enabled() and self.booklist_menu then
            self.booklist_menu._do_center_partial_rows = false
        end
        return orig_updateItemTable(self, ...)
    end

    local orig_onShowColl = FileManagerCollection.onShowColl
    function FileManagerCollection:onShowColl(collection_name)
        orig_onShowColl(self, collection_name)
        if not is_enabled() then return end
        -- Only apply favorites customisations when actually viewing the favorites
        -- collection.  Named collections are handled exclusively by collections.lua.
        -- Calling clean_nav here for named collections would interfere with
        -- collections.lua's own clean_nav (which runs after us in the wrapper chain)
        -- and cause the title/swipe overrides to be applied twice with wrong content.
        local ok, ReadCollection = pcall(require, "readcollection")
        local resolved_name = collection_name or (ok and ReadCollection.default_collection_name)
        local is_favorites_coll = not ok
            or resolved_name == nil
            or (ok and resolved_name == ReadCollection.default_collection_name)
        if not is_favorites_coll then return end
        -- collection_name is nil when accessed from navbar, explicit when from collections list
        local from_coll_list = collection_name ~= nil
        clean_nav(self.booklist_menu, from_coll_list)
    end

    -- Replace the default hold dialog with the zen context menu.
    -- onMenuHold is called with `self` = booklist_menu, `self._manager` = FileManagerCollection.
    local orig_onMenuHold = FileManagerCollection.onMenuHold
    function FileManagerCollection:onMenuHold(item)
        if not is_enabled() then
            return orig_onMenuHold(self, item)
        end
        -- Preserve select-mode behavior.
        if self._manager and self._manager.selected_files then
            return orig_onMenuHold(self, item)
        end
        local fm = require("apps/filemanager/filemanager").instance
        if fm and fm.file_chooser and fm.file_chooser.showFileDialog then
            local ok_rc, ReadCollection = pcall(require, "readcollection")
            local fav_name = ok_rc and ReadCollection.default_collection_name or nil
            local menu_ref = self  -- booklist_menu; self._manager = FileManagerCollection
            local fmc_ref  = self._manager
            fm.file_chooser:showFileDialog({
                path    = item.file,
                is_file = true,
                is_go_up = false,
                text    = item.text,
                _zen_collection_name    = fav_name,
                _zen_collection_refresh = function()
                    local UIManager = require("ui/uimanager")
                    if menu_ref then pcall(UIManager.close, UIManager, menu_ref) end
                    if fmc_ref  then pcall(fmc_ref.onShowColl, fmc_ref, nil) end
                end,
            })
            return true
        end
        return orig_onMenuHold(self, item)
    end

end

return apply_favorites
