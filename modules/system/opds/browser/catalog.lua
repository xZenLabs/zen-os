-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Opening catalogs: the default one at start, Wi-Fi waits, quiet retries, refresh and paging.
return function(ctx)
    local _ = require("gettext")
    local Menu            = require("ui/widget/menu")
    local NetworkMgr      = require("ui/network/manager")
    local UIManager       = require("ui/uimanager")
    local CoverCache      = require("modules/system/opds/cover_cache")
    local WifiWait        = require("common/device/wifi_wait")
    local OPDSBrowser, cover_credentials, fix_buttons = ctx.OPDSBrowser, ctx.cover_credentials, ctx.fix_buttons
    local get_opds_cover_pref, get_opds_default_url = ctx.get_opds_cover_pref, ctx.get_opds_default_url
    local logger, parse_feed_body, tag_downloaded_items = ctx.logger, ctx.parse_feed_body, ctx.tag_downloaded_items

    local load_default_catalog
    local orig_init = OPDSBrowser.init
    function OPDSBrowser:init()
        self._zen_opds_closed = nil
        self._zen_prefetched_feed = nil
        ctx.download_browser = self
        -- Suppress the empty subtitle Menu.init inserts when title_bar_fm_style=true;
        -- it renders as a blank line adding ~20px of dead space below the title.
        -- false is non-nil (so Menu:init skips overriding it) but falsy (so TitleBar skips it).
        self.subtitle = false
        orig_init(self)
        fix_buttons(self)
        if self.title_bar and self.title_bar._zen_opds_status then
            self._zen_status_clock_bound = true
            require("common/core/clock_timer").bind(self, function(target) target:_zen_status_refresh() end)
        end
        -- Auto-navigate to default catalog (skip when returning to root via onReturn).
        if self._zen_default_navigated then return end
        local default_url = get_opds_default_url()
        if default_url then
            self._zen_default_navigated = true
            -- Pre-load credentials so fetchFeed can auth on the first request.
            for _i, server in ipairs(self.servers or {}) do
                if server.url == default_url then
                    self.root_catalog_title     = server.title
                    self.root_catalog_username  = server.username
                    self.root_catalog_password  = server.password
                    self.root_catalog_raw_names = server.raw_names
                    self.catalog_title          = server.title
                    break
                end
            end
            UIManager:nextTick(function()
                load_default_catalog(self, default_url, 0)
            end)
        end
    end

    -- Hide footer return arrow; back nav is via the left title button.
    local orig_updatePageInfo = Menu.updatePageInfo
    function OPDSBrowser:updatePageInfo(select_number)
        orig_updatePageInfo(self, select_number)
        if self.page_return_arrow then
            self.page_return_arrow:hide()
            -- Kill callbacks so the invisible hit area can't trigger back navigation.
            self.page_return_arrow.callback = nil
            self.page_return_arrow.hold_callback = nil
        end
    end

    -- Tag book items with cover_url for async cover loading.
    function OPDSBrowser:parseFeed(item_url)
        local prefetched = self._zen_prefetched_feed
        local feed
        if prefetched and prefetched.url == item_url then
            feed = prefetched.body
            self._zen_prefetched_feed = nil
        else
            feed = self:fetchFeed(item_url, false, {
                ["Cache-Control"] = "no-cache", Pragma = "no-cache",
            })
        end
        if feed then return parse_feed_body(feed) end
    end

    local function tag_catalog_covers(browser, item_table)
        local with_cover = 0
        for _i, item in ipairs(item_table) do
            if item.acquisitions and #item.acquisitions > 0 then
                local thumb
                -- if enabled and available, prefer the larger image if available and fallback to the thumbnail
                if get_opds_cover_pref() and item.image then
                    thumb = item.image or item.thumbnail
                else
                    thumb = item.thumbnail or item.image
                end
                if thumb then
                    item.cover_url = thumb
                    with_cover = with_cover + 1
                    logger.dbg("OPDS cover_url set:", item.title or "?", "->", thumb)
                end
            elseif item.url then
                item._zen_opds_folder = true
            end
        end
        logger.dbg("OPDS genItemTableFromCatalog: total=", #item_table, "with_cover=", with_cover)
        return tag_downloaded_items(browser, item_table)
    end

    local orig_genItemTableFromCatalog = OPDSBrowser.genItemTableFromCatalog
    function OPDSBrowser:genItemTableFromCatalog(catalog, item_url)
        return tag_catalog_covers(self, orig_genItemTableFromCatalog(self, catalog, item_url))
    end
    local orig_genItemTableFromCatalog2 = OPDSBrowser.genItemTableFromCatalog2
    if orig_genItemTableFromCatalog2 then
        function OPDSBrowser:genItemTableFromCatalog2(catalog, item_url)
            return tag_catalog_covers(self, orig_genItemTableFromCatalog2(self, catalog, item_url))
        end
    end

    -- Radio off: KOReader prompts. Radio on: wait for it to connect, then say so if it never does.
    function OPDSBrowser:runWhenConnected(callback)
        if self._zen_opds_closed then return end
        if self._zen_network_cancel then self._zen_network_cancel() end
        local InfoMessage = require("ui/widget/infomessage")
        local connected
        connected = function()
            if not self._zen_opds_closed and self._zen_network_action == connected then
                self._zen_network_action = nil
                return callback()
            end
        end
        self._zen_network_action = connected
        self._zen_network_cancel = WifiWait.run(connected, function()
            self._zen_network_action = nil
            UIManager:show(InfoMessage:new{ text = WifiWait.no_connection_text() })
        end, function()
            UIManager:show(InfoMessage:new{ text = _("Connecting to Wi-Fi…"), toast = true, timeout = 2 })
        end)
    end

    -- Ignore item taps briefly after a catalog loads; queued impatient taps land on new items.
    local function guard_input(browser)
        if browser._zen_input_unlock then UIManager:unschedule(browser._zen_input_unlock) end
        browser._zen_input_unlock = function() browser._zen_input_unlock = nil end
        UIManager:scheduleIn(0.5, browser._zen_input_unlock)
    end

    local orig_onMenuSelect = OPDSBrowser.onMenuSelect
    function OPDSBrowser:onMenuSelect(item)
        if self._zen_input_unlock then return true end
        if (item.acquisitions and item.acquisitions[1]) or (#self.paths == 0 and item.idx == 1) then
            return orig_onMenuSelect(self, item)
        end
        self:runWhenConnected(function() orig_onMenuSelect(self, item) end)
        return true
    end

    -- Re-apply buttons after stock updateCatalog resets them.
    local orig_updateCatalog = OPDSBrowser.updateCatalog
    local function update_catalog_now(browser, item_url, paths_updated)
        browser._zen_prefetched_feed = nil
        browser._zen_opds_library_filenames = nil
        if browser._zen_halt then browser._zen_halt(); browser._zen_halt = nil end
        orig_updateCatalog(browser, item_url, paths_updated)
        fix_buttons(browser)
        guard_input(browser)
    end

    function OPDSBrowser:updateCatalog(item_url, paths_updated)
        return self:runWhenConnected(function()
            update_catalog_now(self, item_url, paths_updated)
        end)
    end

    local DEFAULT_RETRIES, DEFAULT_RETRY_DELAY = 2, 2
    -- Wi-Fi can report connected before DNS/routes work; retry quietly before stock error popups.
    load_default_catalog = function(browser, url, attempt)
        browser:runWhenConnected(function()
            local depth = #browser.paths
            local notices = {}
            local show = UIManager.show
            UIManager.show = function(_self, ...)
                notices[#notices + 1] = { n = select("#", ...), ... }
            end
            local ok, err = pcall(update_catalog_now, browser, url)
            UIManager.show = show
            if not ok then error(err) end
            if #browser.paths == depth and attempt < DEFAULT_RETRIES
                    and type(NetworkMgr.isOnline) == "function" and not NetworkMgr:isOnline() then
                logger.dbg("OPDS default catalog offline, retry", attempt + 1)
                browser._zen_default_retry = function()
                    browser._zen_default_retry = nil
                    load_default_catalog(browser, url, attempt + 1)
                end
                UIManager:scheduleIn(DEFAULT_RETRY_DELAY, browser._zen_default_retry)
                return
            end
            for _i, args in ipairs(notices) do UIManager:show(unpack(args, 1, args.n)) end
        end)
    end

    function OPDSBrowser:refreshCatalog()
        local path = self.paths[#self.paths]
        if not path then return true end
        self:runWhenConnected(function()
            if self._zen_halt then self._zen_halt(); self._zen_halt = nil end
            -- Close the dialog before releasing any bitmap it may still display.
            if self.download_dialog then UIManager:close(self.download_dialog); self.download_dialog = nil end
            CoverCache.clear(cover_credentials(self))
            self._zen_reload_covers = true
            self:updateCatalog(path.url, true)
        end)
        return true
    end

    local orig_onNextPage = OPDSBrowser.onNextPage
    function OPDSBrowser:onNextPage(fill_only)
        if not fill_only and self.page and self.page_num and self.page < self.page_num then
            return Menu.onNextPage(self)
        end
        local hrefs = self.item_table.hrefs
        if not (hrefs and hrefs.next) then return orig_onNextPage(self, fill_only) end
        self:runWhenConnected(function() orig_onNextPage(self, fill_only) end)
        return true
    end

end
