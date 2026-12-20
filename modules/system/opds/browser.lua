-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- OPDS browser: title-bar navigation, covers in the list, a context-style download dialog and a background
-- download queue with cover badge progress.

local function apply_opds(plugin)
    local _plugin = plugin
    local ok_opds, OPDSBrowser = pcall(require, "opdsbrowser")
    if not ok_opds or not OPDSBrowser then return end
    if OPDSBrowser._zen_opds_patched then return end
    OPDSBrowser._zen_opds_patched = true

    local Blitbuffer      = require("ffi/blitbuffer")
    local Geom            = require("ui/geometry")
    local HGroup          = require("ui/widget/horizontalgroup")
    local HSpan           = require("ui/widget/horizontalspan")
    local LineWidget      = require("ui/widget/linewidget")
    local Menu            = require("ui/widget/menu")
    local Size            = require("ui/size")
    local UIManager       = require("ui/uimanager")
    local getFullRefreshMode = require("common/ui/refresh")
    local VSpan           = require("ui/widget/verticalspan")
    local logger          = require("common/core/zen_logger").new("opds")
    local Device          = require("device")
    local CoverUtils      = require("common/books/cover_utils")
    local CoverCache      = require("modules/system/opds/cover_cache")
    local icon_utils = require("common/ui/icons/icon_utils")
    local Screen          = Device.screen

    local _icons_dir = icon_utils.pluginDir()
    local header_icon_paths = {
        back = icon_utils.resolveLocalIcon(_icons_dir, "tab_left"),
        search = icon_utils.resolveLocalIcon(_icons_dir, "quick_search"),
        menu = icon_utils.resolveLocalIcon(_icons_dir, "more_vertical"),
        close = icon_utils.resolveLocalIcon(_icons_dir, "close"),
        refresh = icon_utils.resolveLocalIcon(_icons_dir, "quick_sync"),
    }

    local ctx = {
        OPDSBrowser = OPDSBrowser, logger = logger, plugin = _plugin, header_icon_paths = header_icon_paths,
    }
    require("modules/system/opds/browser/covers")(ctx)
    local cover_credentials, prune_cover_cache = ctx.cover_credentials, ctx.prune_cover_cache
    local cached_cover, warm_next_page = ctx.cached_cover, ctx.warm_next_page
    local start_cover_queue, _cover_cache = ctx.start_cover_queue, ctx.cover_cache
    local _cover_scope

    -- Custom list item: cover on left, title/author/mandatory on right.
    local PAD   = Size.padding.small
    local PAD_V = 6

    local function set_focus_visual(widget, focused)
        if not widget or not widget[1] then return end
        local frame = widget[1]
        frame.invert = focused and true or false
        if frame.dimen then
            UIManager:setDirty(nil, "ui", frame.dimen)
        elseif widget.dimen then
            UIManager:setDirty(nil, "ui", widget.dimen)
        end
    end

    local function snapshot_focus(menu)
        if menu and menu.selected then
            return { x = menu.selected.x, y = menu.selected.y }
        end
    end

    local function restore_focus(menu, old_selected)
        if not menu then return end
        if old_selected then
            local row = menu.layout and menu.layout[old_selected.y]
            if row and row[old_selected.x] then
                menu:moveFocusTo(old_selected.x, old_selected.y, 0)
                return
            end
        end
        menu:moveFocusTo(1, 1, 0)
    end

    local _corner_radius = Screen:scaleBySize(8)

    local function get_opds_config()
        local plug = _plugin
        return plug and type(plug.config) == "table"
            and type(plug.config.opds) == "table" and plug.config.opds or nil
    end

    local function get_opds_display_mode()
        local cfg = get_opds_config()
        local mode = cfg and cfg.display_mode
        if mode == "list" or mode == "classic" then return mode end
        return "mosaic"
    end

    local function get_opds_default_url()
        local cfg = get_opds_config()
        local url = cfg and cfg.default_url
        return type(url) == "string" and url ~= "" and url or nil
    end

    local function get_opds_cover_pref()
        local cfg = get_opds_config()
        local large_covers = cfg and cfg.large_covers
        return large_covers
    end

    local function set_opds_default_url(url)
        local plug = _plugin
        if not (plug and type(plug.config) == "table") then return end
        if type(plug.config.opds) ~= "table" then plug.config.opds = {} end
        plug.config.opds.default_url = type(url) == "string" and url or ""
        if type(plug.saveConfig) == "function" then plug:saveConfig() end
    end

    ctx.PAD, ctx.PAD_V, ctx.corner_radius, ctx.set_focus_visual = PAD, PAD_V, _corner_radius, set_focus_visual
    ctx.get_opds_config, ctx.get_opds_cover_pref = get_opds_config, get_opds_cover_pref
    ctx.get_opds_default_url, ctx.set_opds_default_url = get_opds_default_url, set_opds_default_url
    require("modules/system/opds/browser/downloads")(ctx)
    require("modules/system/opds/browser/items")(ctx)
    local OPDSItem, OPDSMosaicItem, COVER_BORDER = ctx.OPDSItem, ctx.OPDSMosaicItem, ctx.COVER_BORDER
    local _strip_h, _strip_show_title, _strip_show_author = ctx.strip_h, ctx.strip_show_title, ctx.strip_show_author

    local ROOT_PERPAGE = 8

    local orig_getPageNumber = OPDSBrowser.getPageNumber
    function OPDSBrowser:getPageNumber(item_number)
        if get_opds_display_mode() ~= "classic" and #(self.paths or {}) == 0 then
            if #self.item_table == 0 or item_number == 0 then
                return 1
            end
            return math.ceil(math.min(item_number, #self.item_table) / ROOT_PERPAGE)
        end
        return orig_getPageNumber(self, item_number)
    end

    local function status_row_builder()
        local plug = _plugin
        local config = plug and plug.config
        if not (config and config.features and config.features.status_bar == true
                and require("common/ui/status_bar_registry").hasItems(config.status_bar)) then return end
        local build = require("common/core/shared_state").get(plug, "buildStatusRow")
        if type(build) ~= "function" then return end
        return function(width)
            return build(width, {
                row_height = 18,
                show_bottom_border = config.status_bar.show_bottom_border == true,
            })
        end
    end

    -- Paints the status row above the title bar; height overrides keep Menu layout in sync.
    local function attach_status_row(browser)
        local title_bar = browser.title_bar
        if browser.no_title or not title_bar or title_bar._zen_opds_status then return end
        local build = status_row_builder()
        if not build then return end
        local status = { build = build, row = build(title_bar.width or Screen:getWidth()) }
        local inset = Screen:scaleBySize(6)
        local offset = inset + status.row:getSize().h
        title_bar._zen_opds_status = status
        local get_height, get_size, paint = title_bar.getHeight, title_bar.getSize, title_bar.paintTo
        function title_bar:getHeight() return get_height(self) + offset end
        function title_bar:getSize()
            local size = get_size(self)
            return Geom:new{ w = size.w, h = size.h + offset }
        end
        function title_bar:paintTo(bb, x, y)
            status.x, status.y = x, y + inset
            status.row:paintTo(bb, x, status.y)
            return paint(self, bb, x, y + offset)
        end
    end

    function OPDSBrowser:_zen_status_refresh()
        local status = self.title_bar and self.title_bar._zen_opds_status
        if self._zen_opds_closed or not (status and status.y) then return end
        local stack = UIManager._window_stack
        local top = stack and stack[#stack]
        if not top or (top.widget ~= self and top.widget ~= self.show_parent) then return end
        local current = status.build(self.title_bar.width or Screen:getWidth())
        local size = status.row:getSize()
        if current:getSize().h ~= size.h then
            current:free()
            return
        end
        status.row:free()
        status.row = current
        -- Repaint only the row; a full Menu repaint would redraw every cover.
        Screen.bb:paintRect(status.x, status.y, size.w, size.h, Blitbuffer.COLOR_WHITE)
        current:paintTo(Screen.bb, status.x, status.y)
        UIManager:setDirty(nil, "ui", Geom:new{ x = status.x, y = status.y, w = size.w, h = size.h })
    end

    for _i, name in ipairs({ "onResume", "onNetworkConnected", "onNetworkDisconnected",
            "onNetworkStateChanged", "onCharging", "onNotCharging" }) do
        local original = OPDSBrowser[name]
        OPDSBrowser[name] = function(self, ...)
            local result = original and original(self, ...)
            self:_zen_status_refresh()
            return result
        end
    end

    -- First call runs in Menu:init before any layout uses the title bar height.
    local orig_recalculateDimen = OPDSBrowser._recalculateDimen
    function OPDSBrowser:_recalculateDimen(...)
        attach_status_row(self)
        return orig_recalculateDimen(self, ...)
    end

    -- Mosaic or list matched to the library mode; the root catalog is always a list with placeholder covers.
    function OPDSBrowser:updateItems(select_number, no_recalculate_dimen)
        local _cover_ratio = CoverUtils.getRatio()
        local display_mode = get_opds_display_mode()
        if display_mode == "classic" then
            if self._zen_halt then self._zen_halt(); self._zen_halt = nil end
            local result = Menu.updateItems(self, select_number, no_recalculate_dimen)
            prune_cover_cache(nil, self.item_table)
            return result
        end
        -- Root screen: always list, 10 per page, grey placeholder covers.
        if #(self.paths or {}) == 0 then
            if self._zen_halt then self._zen_halt(); self._zen_halt = nil end
            local old_dimen = self.dimen and self.dimen:copy()
            local old_selected = snapshot_focus(self)
            self.layout = {}
            self.item_group:clear()
            prune_cover_cache(nil, self.item_table)
            self.page_info:resetLayout()
            self.return_button:resetLayout()
            self.content_group:resetLayout()

            local avail_h = self.inner_dimen.h
            if not self.no_title and self.title_bar then
                avail_h = avail_h - self.title_bar:getHeight()
            end
            if self.page_return_arrow and self.page_info_text then
                avail_h = avail_h
                    - math.max(self.page_return_arrow:getSize().h,
                               self.page_info_text:getSize().h)
                    - Size.padding.button
            end
            local list_perpage = ROOT_PERPAGE
            self.perpage    = list_perpage
            self.page_num   = math.max(1, math.ceil(#self.item_table / self.perpage))
            if self.page > self.page_num then self.page = self.page_num end
            local visible_items = math.min(self.perpage,
                math.max(0, #self.item_table - (self.page - 1) * self.perpage))
            local separators_h = math.max(0, visible_items - 1)
            self.item_height = math.max(1, math.floor((avail_h - separators_h) / list_perpage))
            local cover_h = math.max(1, self.item_height - PAD_V * 2)
            local cover_w = math.floor(cover_h * _cover_ratio)
            self.item_width = self.inner_dimen.w
            self.item_dimen = Geom:new{ x = 0, y = 0, w = self.item_width, h = self.item_height }

            local idx_s = (self.page - 1) * self.perpage + 1
            local idx_e = math.min(self.page * self.perpage, #self.item_table)
            for idx = idx_s, idx_e do
                local entry = self.item_table[idx]
                if not entry then break end
                entry.idx = idx
                local w = OPDSItem:new{
                    entry = entry, cover_w = cover_w, cover_h = cover_h,
                    item_w = self.item_width, item_h = self.item_height,
                    show_parent = self.show_parent, menu = self,
                    is_root = true,
                }
                table.insert(self.item_group, w)
                table.insert(self.layout, { w })
                if idx < idx_e then
                    table.insert(self.item_group, LineWidget:new{
                        dimen = Geom:new{ w = self.item_width, h = 1 },
                        background = Blitbuffer.COLOR_LIGHT_GRAY,
                    })
                end
            end

            self:updatePageInfo(select_number)
            self:mergeTitleBarIntoLayout()
            restore_focus(self, old_selected)
            UIManager:setDirty(self.show_parent, function()
                local rd = old_dimen and old_dimen:combine(self.dimen) or self.dimen
                return "ui", rd
            end)
            return
        end

        -- Deeper catalog pages: cover-aware mosaic/list rendering.
        if self._zen_halt then self._zen_halt(); self._zen_halt = nil end
        local creds = cover_credentials(self)
        local scope = CoverCache.scope(creds)

        local mosaic_mode = display_mode == "mosaic"
        local ok_bim, BIM = pcall(require, "bookinfomanager")
        local portrait_mode = Screen:getWidth() < Screen:getHeight()
        local nb_cols_setting, nb_rows_setting, perpage_setting
        if ok_bim then
            if portrait_mode then
                nb_cols_setting = BIM:getSetting("nb_cols_portrait") or 3
                nb_rows_setting = BIM:getSetting("nb_rows_portrait") or 3
            else
                nb_cols_setting = BIM:getSetting("nb_cols_landscape") or 4
                nb_rows_setting = BIM:getSetting("nb_rows_landscape") or 2
            end
            perpage_setting = BIM:getSetting("files_per_page")
        else
            nb_cols_setting = portrait_mode and 3 or 4
            nb_rows_setting = portrait_mode and 3 or 2
        end
        logger.dbg("OPDS updateItems: display_mode=", display_mode, "mosaic=", mosaic_mode)

        local old_dimen = self.dimen and self.dimen:copy()
        local old_selected = snapshot_focus(self)
        self.layout = {}
        self.item_group:clear()
        if _cover_scope ~= scope or self._zen_reload_covers then
            prune_cover_cache(nil, self.item_table)
            _cover_scope = scope
            self._zen_reload_covers = nil
        end
        for _i, entry in ipairs(self.item_table) do entry.cover_bb = nil end
        self.page_info:resetLayout()
        self.return_button:resetLayout()
        self.content_group:resetLayout()

        local avail_h = self.inner_dimen.h
        if not self.no_title and self.title_bar then
            avail_h = avail_h - self.title_bar:getHeight()
        end
        if self.page_return_arrow and self.page_info_text then
            avail_h = avail_h
                - math.max(self.page_return_arrow:getSize().h,
                           self.page_info_text:getSize().h)
                - Size.padding.button
        end
        local pending_covers = {}
        local active_cover_urls = {}

        if mosaic_mode then
            -- Grid: match MosaicMenu spacing (item_margin around and between all cells).
            local item_margin = Screen:scaleBySize(10)
            local num_cols = nb_cols_setting
            local num_rows = nb_rows_setting
            local cell_w = math.floor((self.inner_dimen.w - (1 + num_cols) * item_margin) / num_cols)
            -- Clamp rows so the cover area is at least ~40px after strip.
            local min_cell_h = 40 + _strip_h + PAD_V * 2 + item_margin
            local num_rows_max = math.max(1, math.floor((avail_h - item_margin) / min_cell_h))
            if num_rows > num_rows_max then num_rows = num_rows_max end
            local cell_h = math.floor((avail_h - (1 + num_rows) * item_margin) / num_rows)
            local cover_area_h = cell_h - _strip_h
            local inner_w, inner_h = CoverUtils.calcDims(
                math.max(1, cell_w - 2 * COVER_BORDER),
                math.max(1, cover_area_h - 2 * COVER_BORDER))
            local cover_w = inner_w + 2 * COVER_BORDER
            local cover_h = inner_h + 2 * COVER_BORDER
            self._zen_cover_size = { w = cover_w, h = cover_h }
            self.item_height = cell_h
            self.perpage     = num_cols * num_rows
            self.page_num    = math.max(1, math.ceil(#self.item_table / self.perpage))
            if self.page > self.page_num then self.page = self.page_num end
            self.item_width  = self.inner_dimen.w
            self.item_dimen  = Geom:new{ x = 0, y = 0, w = cell_w, h = cell_h }
            logger.dbg("OPDS mosaic: cols=", num_cols, "rows=", num_rows,
                "cell=", cell_w, "x", cell_h, "cover=", cover_w, "x", cover_h,
                "strip_h=", _strip_h)

            local idx_s = (self.page - 1) * self.perpage + 1
            local idx_e = math.min(self.page * self.perpage, #self.item_table)
            local idx   = idx_s
            while idx <= idx_e do
                local row_widgets = {}
                local row_group   = HGroup:new{ align = "top" }
                table.insert(self.item_group, VSpan:new{ width = item_margin })
                table.insert(row_group, HSpan:new{ width = item_margin })
                for col = 1, num_cols do
                    local entry = self.item_table[idx]
                    if entry then
                        entry.idx = idx
                        if entry.cover_url then
                            active_cover_urls[entry.cover_url] = true
                            entry.cover_bb = cached_cover(entry, cover_w, cover_h, creds)
                        end
                        local w = OPDSMosaicItem:new{
                            entry = entry, cover_w = cover_w, cover_h = cover_h,
                            cell_w = cell_w, cell_h = cell_h,
                            show_parent = self.show_parent, menu = self,
                            strip_h = _strip_h,
                            show_title = _strip_show_title,
                            show_author = _strip_show_author and not entry._zen_opds_folder,
                        }
                        table.insert(row_group, w)
                        table.insert(row_widgets, w)
                        local cv = _cover_cache[entry.cover_url]
                        if entry.cover_url and not entry.cover_bb
                                and not (cv and (cv.bb or cv.failed)) then
                            table.insert(pending_covers, {
                                entry = entry, widget = w,
                                cover_w = cover_w, cover_h = cover_h,
                            })
                        end
                    else
                        table.insert(row_group, HSpan:new{ width = cell_w })
                    end
                    table.insert(row_group, HSpan:new{ width = item_margin })
                    idx = idx + 1
                end
                table.insert(self.item_group, row_group)
                table.insert(self.layout, row_widgets)
            end
            table.insert(self.item_group, VSpan:new{ width = item_margin })
        else
            -- Single-column list: cover left, title/author/mandatory right.
            local cover_h, list_perpage
            if perpage_setting and perpage_setting > 0 then
                list_perpage = perpage_setting
            else
                -- estimate cover_h first, then derive perpage
                local est_cover_h = math.max(56, math.min(180, math.floor(avail_h / 6) - PAD_V * 2))
                list_perpage = math.max(1, math.floor(avail_h / (est_cover_h + PAD_V * 2)))
            end
            self.perpage     = list_perpage
            self.page_num    = math.max(1, math.ceil(#self.item_table / self.perpage))
            if self.page > self.page_num then self.page = self.page_num end
            local visible_items = math.min(self.perpage,
                math.max(0, #self.item_table - (self.page - 1) * self.perpage))
            local separators_h = math.max(0, visible_items - 1)
            self.item_height = math.max(1, math.floor((avail_h - separators_h) / list_perpage))
            local inner_w, inner_h = CoverUtils.calcDims(
                math.max(1, self.item_height - PAD_V * 2 - 2 * COVER_BORDER),
                math.max(1, self.item_height - PAD_V * 2 - 2 * COVER_BORDER))
            local cover_w = inner_w + 2 * COVER_BORDER
            cover_h = inner_h + 2 * COVER_BORDER
            self._zen_cover_size = { w = cover_w, h = cover_h }
            self.item_width  = self.inner_dimen.w
            self.item_dimen  = Geom:new{ x = 0, y = 0, w = self.item_width, h = self.item_height }
            logger.dbg("OPDS list: perpage=", self.perpage,
                "cover_w=", cover_w, "cover_h=", cover_h)

            local idx_s = (self.page - 1) * self.perpage + 1
            local idx_e = math.min(self.page * self.perpage, #self.item_table)
            for idx = idx_s, idx_e do
                local entry = self.item_table[idx]
                if not entry then break end
                entry.idx = idx
                if entry.cover_url then
                    active_cover_urls[entry.cover_url] = true
                    entry.cover_bb = cached_cover(entry, cover_w, cover_h, creds)
                end
                local w = OPDSItem:new{
                    entry = entry, cover_w = cover_w, cover_h = cover_h,
                    item_w = self.item_width, item_h = self.item_height,
                    show_parent = self.show_parent, menu = self,
                }
                table.insert(self.item_group, w)
                table.insert(self.layout, { w })
                if idx < idx_e then
                    table.insert(self.item_group, LineWidget:new{
                        dimen = Geom:new{ w = self.item_width, h = 1 },
                        background = Blitbuffer.COLOR_LIGHT_GRAY,
                    })
                end
                local cv = _cover_cache[entry.cover_url]
                if entry.cover_url and not entry.cover_bb
                        and not (cv and (cv.bb or cv.failed)) then
                    logger.dbg("OPDS list: queuing cover for", entry.title or "?")
                    table.insert(pending_covers, {
                        entry = entry, widget = w,
                        cover_w = cover_w, cover_h = cover_h,
                    })
                end
            end
        end

        self:updatePageInfo(select_number)
        warm_next_page(self, pending_covers, active_cover_urls)
        prune_cover_cache(active_cover_urls, self.item_table)
        self:mergeTitleBarIntoLayout()
        restore_focus(self, old_selected)
        UIManager:setDirty(self.show_parent, function()
            local rd = old_dimen and old_dimen:combine(self.dimen) or self.dimen
            return "ui", rd
        end)
        if #pending_covers > 0 then
            self._zen_halt = start_cover_queue(pending_covers, creds)
        end
    end

    -- Cancel in-flight cover loads when the widget closes.
    local orig_onCloseWidget = Menu.onCloseWidget
    function OPDSBrowser:onCloseWidget()
        self._zen_opds_closed = true
        if self._zen_status_clock_bound then
            require("common/core/clock_timer").unbind(self)
            self._zen_status_clock_bound = nil
        end
        self._zen_prefetched_feed = nil
        self._zen_network_action = nil
        if self._zen_network_cancel then self._zen_network_cancel(); self._zen_network_cancel = nil end
        for _i, key in ipairs({ "_zen_default_retry", "_zen_input_unlock" }) do
            if self[key] then
                UIManager:unschedule(self[key])
                self[key] = nil
            end
        end
        if ctx.download_browser == self then ctx.download_browser = nil end
        if self._zen_halt then self._zen_halt(); self._zen_halt = nil end
        -- Owned by _cover_cache; free them here since image_disposable=false means widgets didn't.
        prune_cover_cache(nil, self.item_table)
        orig_onCloseWidget(self)
        UIManager:nextTick(function()
            local ReaderThemes = require("common/reader/themes")
            if ReaderThemes.isActiveInReader(_plugin) then
                ReaderThemes.refreshFull("all")
            else
                UIManager:setDirty("all", getFullRefreshMode())
            end
        end)
    end


    -- Each installs its methods in the order the patch always had.
    require("modules/system/opds/browser/header")(ctx)
    require("modules/system/opds/browser/catalog")(ctx)
    require("modules/system/opds/browser/menus")(ctx)
    require("modules/system/opds/browser/download_dialog")(ctx)
end

return apply_opds
