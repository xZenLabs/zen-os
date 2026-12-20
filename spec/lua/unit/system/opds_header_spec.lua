-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- OPDS browser: patch loading, title bar, and catalog fetches and network waits.
describe("OPDS header", function()
    local fx = require("fixtures/opds_header")()

    it("defers the patch body until the first browser init", function()
        local Deferred = { init = function(self) self.stock_init = true end }
        ZenSpec.replace("opdsbrowser", Deferred)
        ZenSpec.unload("modules/system/opds/browser")
        local loaded, given = 0, nil
        package.preload["modules/system/opds/browser"] = function()
            loaded = loaded + 1
            local Browser_ = require("opdsbrowser")
            return function(plugin)
                given = plugin
                local orig = Browser_.init
                Browser_.init = function(self) orig(self); self.zen = true end
            end
        end
        local ok, err = pcall(function()
            ZenSpec.applyFeature("modules/system/opds")
            assert.are.equal(0, loaded)
            local first, second = {}, {}
            Deferred.init(first)
            Deferred.init(second)
            assert.are.equal(1, loaded)
            assert.are.equal(_G.ZEN_SPEC_PLUGIN, given)
            assert.is_true(first.stock_init and first.zen)
            assert.is_true(second.stock_init and second.zen)
        end)
        package.preload["modules/system/opds/browser"] = nil
        assert(ok, err)
    end)

    it("keeps back, refresh, search, and close together in a focusable header row", function()
        local browser = setmetatable({
            paths = { { url = "/catalog" } },
            search_url = "/search",
            item = { name = "book" },
            servers = {},
            onReturn = function() fx.returned = fx.returned + 1 end,
            searchCatalog = function() fx.searched = fx.searched + 1 end,
            showOPDSMenu = function() fx.menu_opened = fx.menu_opened + 1 end,
            onCloseAllMenus = function() fx.closed = fx.closed + 1 end,
        }, { __index = fx.Browser })

        browser:init()
        local buttons = browser._zen_opds_header_buttons
        assert.are.equal(4, #buttons)
        assert.are.equal("back", buttons[1]._zen_opds_focus_id)
        assert.are.equal("refresh", buttons[2]._zen_opds_focus_id)
        assert.are.equal("search", buttons[3]._zen_opds_focus_id)
        assert.are.equal("close", buttons[4]._zen_opds_focus_id)
        assert.are.equal("/zen-ui/icons/tab_left.svg", buttons[1].file)
        assert.are.equal("/zen-ui/icons/quick_sync.svg", buttons[2].file)
        assert.are.equal("/zen-ui/icons/quick_search.svg", buttons[3].file)
        assert.are.equal("/zen-ui/icons/close.svg", buttons[4].file)
        for _i, button in ipairs(buttons) do assert.is_true(button.allow_flash) end
        assert.is_true(browser.title_bar.left_icon_allow_flash)
        assert.is_true(browser.title_bar.right_icon_allow_flash)
        assert.are.equal("chevron.left", browser.title_bar.left_icon)
        assert.are.equal("close", browser.title_bar.right_icon)
        assert.are.equal("left", buttons[1].overlap_align)
        assert.are.equal("right", buttons[4].overlap_align)
        assert.is_true(browser.layout[1] == buttons)
        assert.is_true(browser.layout[2][1] == browser.item)
        assert.are.same({ x = 1, y = 2 }, browser.selected)

        buttons[1].callback()
        buttons[3].callback()
        buttons[4].callback()
        assert.are.equal(1, fx.returned)
        assert.are.equal(1, fx.searched)
        assert.are.equal(1, fx.closed)

        browser:updateCatalog("/next")
        assert.are.equal(4, #browser.layout[1])
        assert.are.equal("back", browser.layout[1][1]._zen_opds_focus_id)
        assert.are.equal("refresh", browser.layout[1][2]._zen_opds_focus_id)
        assert.are.equal("search", browser.layout[1][3]._zen_opds_focus_id)
        assert.are.equal("close", browser.layout[1][4]._zen_opds_focus_id)
        assert.are.equal("chevron.left", browser.title_bar.left_icon)
        assert.are.equal("close", browser.title_bar.right_icon)
        assert.is_true(browser.layout[2][1] == browser.item)

        browser.search_url = nil
        browser:updateCatalog("/without-search")
        assert.are.equal("menu", browser.layout[1][3]._zen_opds_focus_id)
        browser.layout[1][3].callback()
        assert.are.equal(1, fx.menu_opened)

        -- appendCatalog changes the title, which rebuilds TitleBar without fix_buttons.
        browser.title_bar:clear()
        browser.title_bar:init()
        assert.are.equal("chevron.left", browser.title_bar.left_button.icon)
        assert.are.equal("close", browser.title_bar.right_button.icon)
        browser:mergeTitleBarIntoLayout()
        assert.are.equal(4, #browser._zen_opds_header_buttons)
        assert.are.equal("refresh", browser.layout[1][2]._zen_opds_focus_id)
        assert.are.equal("/zen-ui/icons/quick_sync.svg", browser.layout[1][2].file)
    end)

    it("adds the status row above the title bar and refreshes it in place", function()
        local rows = {}
        local plugin = _G.ZEN_SPEC_PLUGIN
        plugin.config.features = { status_bar = true }
        plugin.config.status_bar = { right_order = { "battery" } }
        require("common/core/shared_state").register(plugin, { buildStatusRow = function(width)
            local row = {}
            function row:getSize() return { w = width, h = 18 } end
            function row:paintTo(_bb, x, y) self.painted = { x = x, y = y } end
            function row:free() self.freed = true end
            rows[#rows + 1] = row
            return row
        end })
        local browser = setmetatable({ paths = {}, servers = {}, item = {} }, { __index = fx.Browser })
        browser:init()
        local title_bar = browser.title_bar
        title_bar.getHeight = function() return 40 end
        title_bar.getSize = function() return { w = 320, h = 40 } end
        title_bar.paintTo = function(_self, _bb, _x, y) title_bar.painted_y = y end

        browser:_recalculateDimen()
        browser:_recalculateDimen()
        assert.are.equal(1, #rows)
        assert.are.equal(64, title_bar:getHeight())
        assert.are.equal(64, title_bar:getSize().h)
        title_bar:paintTo(nil, 0, 10)
        assert.are.same({ x = 0, y = 16 }, rows[1].painted)
        assert.are.equal(34, title_bar.painted_y)

        require("device").screen.bb = { paintRect = function() end }
        require("ui/uimanager")._window_stack = { { widget = browser } }
        browser:_zen_status_refresh()
        assert.is_true(rows[1].freed)
        assert.are.same({ x = 0, y = 16 }, rows[2].painted)
    end)

    it("fetches fresh catalogs without conditional validators and supports OPDS 2", function()
        local requests = {}
        local browser = setmetatable({
            fetchFeed = function(_self, url, headers_only, headers)
                requests[#requests + 1] = { url = url, headers_only = headers_only, headers = headers }
                return url == "/json" and "{}" or "<feed>" .. #requests .. "</feed>"
            end,
        }, { __index = fx.Browser })
        assert.are.equal("<feed>1</feed>", browser:parseFeed("/catalog").body)
        assert.are.equal("<feed>2</feed>", browser:parseFeed("/catalog").body)
        local catalog = browser:parseFeed("/json")
        assert.is_true(catalog.is_opds2)
        assert.are.equal("JSON catalog", catalog.metadata.title)
        for _i, request in ipairs(requests) do
            assert.is_false(request.headers_only)
            assert.are.same({ ["Cache-Control"] = "no-cache", Pragma = "no-cache" }, request.headers)
        end
    end)

    it("rescans the current catalog, invalidates its covers, and preserves its path", function()
        local cleared_items, stopped = 0, 0
        local browser = setmetatable({
            paths = { { url = "https://server.test/opds" }, { url = "https://server.test/books" } },
            item_table = {},
            item_group = { clear = function() cleared_items = cleared_items + 1 end },
            root_catalog_username = "user", root_catalog_password = "secret",
            _zen_prefetched_feed = { url = "/next", body = "stale" },
            _zen_halt = function() stopped = stopped + 1 end,
        }, { __index = fx.Browser })
        browser:init()
        browser._zen_prefetched_feed = { url = "/next", body = "stale" }
        browser._zen_opds_library_filenames = { stale = true }
        browser._zen_opds_header_buttons[2].callback()
        assert.are.equal(1, stopped)
        assert.are.equal(0, cleared_items)
        assert.is_true(browser._zen_reload_covers)
        assert.are.same({ url = "https://server.test/opds", username = "user", password = "secret" }, fx.cleared_scope)
        assert.are.equal("https://server.test/books", fx.catalog_requests[1].url)
        assert.is_true(fx.catalog_requests[1].paths_updated)
        assert.are.equal(2, #browser.paths)
        assert.is_nil(browser._zen_prefetched_feed)
        assert.is_nil(browser._zen_opds_library_filenames)
    end)

    it("flashes the underlying screen when the browser closes", function()
        local refreshes = {}
        package.loaded["ui/uimanager"].setDirty = function(_self, widget, mode, region)
            refreshes[#refreshes + 1] = { widget, mode, region }
        end
        local browser = setmetatable({ item_table = {} }, { __index = fx.Browser })

        browser:onCloseWidget()

        assert.is_true(browser._zen_opds_closed)
        assert.are.same({ { "all", "full" } }, refreshes)
    end)

    it("clears the themed reader after OPDS is removed from the screen", function()
        local UIManager = require("ui/uimanager")
        local Screen = require("device").screen
        Screen.waveform_full, Screen.waveform_flashnight = 2, 8
        local reader = { document = {} }
        ZenSpec.replace("apps/reader/readerui", { instance = reader })
        ZenSpec.unload("common/reader/themes")
        local plugin = _G.ZEN_SPEC_PLUGIN
        plugin.config.features = { reader_themes = true }
        plugin.config.reader_themes = { dark_mode = "dark_graphite", light_mode = "light_tan" }
        local callback, flashes = nil, 0
        UIManager.nextTick = function(_self, action) callback = action end
        UIManager.forceRePaint = function()
            flashes = flashes + 1
            assert.are.equal(Screen.night_mode and 2 or 8, Screen.waveform_flashnight)
            assert.are.equal(reader, UIManager._window_stack[#UIManager._window_stack].widget)
        end

        for _i, dark_mode in ipairs({ false, true }) do
            Screen.night_mode = dark_mode
            G_reader_settings:saveSetting("night_mode", dark_mode)
            local browser = setmetatable({ item_table = {} }, { __index = fx.Browser })
            UIManager._window_stack = { { widget = reader }, { widget = browser } }
            local before_close = flashes
            browser:onCloseWidget()
            assert.are.equal(before_close, flashes)
            assert.is_function(callback)
            UIManager._window_stack = { { widget = reader } }
            callback()
            assert.are.equal(before_close + 1, flashes)
            assert.are.equal(8, Screen.waveform_flashnight)
            assert.are.equal(dark_mode, Screen.night_mode)
        end
    end)

    it("keeps credentials on their origin, including redirects, and fetches fresh feeds", function()
        local fetch_bytes = fx.patch.fetch_bytes
        local requests, redirects = {}, true
        local function sink(chunks)
            return function(bytes) if bytes then chunks[#chunks + 1] = bytes end; return 1 end
        end
        ZenSpec.replace("ltn12", { sink = { table = sink } })
        ZenSpec.replace("socketutil", {
            set_timeout = function(_self, block, total)
                assert.are.equal(5, block)
                assert.are.equal(10, total)
            end,
            reset_timeout = function() end,
            table_sink = sink,
        })
        ZenSpec.replace("socket.http", { request = function(request)
            requests[#requests + 1] = request
            assert.is_false(request.redirect)
            if redirects and #requests == 1 then
                return 1, 302, { location = "https://cdn.test/cover.jpg" }
            end
            request.sink("fresh bytes")
            return 1, 200, {}
        end })
        local creds = { url = "https://server.test:443/opds", username = "user", password = "secret" }
        assert.are.equal("fresh bytes", fetch_bytes("https://server.test/cover.jpg", creds))
        assert.are.equal("user", requests[1].user)
        assert.are.equal("secret", requests[1].password)
        assert.is_nil(requests[2].user)
        assert.is_nil(requests[2].password)
        redirects = false
        assert.are.equal("fresh bytes", fetch_bytes("https://server.test/next", creds, true))
        assert.are.equal("no-cache", requests[3].headers["Cache-Control"])
        assert.are.equal("no-cache", requests[3].headers.Pragma)
        assert.are.equal("application/opds+json, application/atom+xml", requests[3].headers.Accept)
        assert.are.equal("user", requests[3].user)
        assert.are.equal("fresh bytes", fetch_bytes("https://server.test:444/next", creds, true))
        assert.is_nil(requests[4].user)
    end)

    it("retries the default catalog quietly while the network cannot resolve hosts", function()
        _G.ZEN_SPEC_PLUGIN.config.opds.default_url = "/default"
        local UIManager = package.loaded["ui/uimanager"]
        local shown, online, loads = {}, false, 0
        UIManager.show = function(_self, widget) shown[#shown + 1] = widget end
        fx.NetworkMgr.isOnline = function() return online end
        fx.stock_update_catalog = function(self, url)
            loads = loads + 1
            if self.succeed then
                table.insert(self.paths, { url = url })
            else
                UIManager:show({ text = "Cannot get catalog" })
            end
        end
        local function retry()
            local last = fx.scheduled[#fx.scheduled]
            assert.are.equal(2, last.delay)
            last.callback()
        end

        local browser = setmetatable({}, { __index = fx.Browser })
        browser:init()
        retry()
        assert.are.same({}, shown)
        retry()
        assert.are.equal(3, loads)
        assert.are.equal("Cannot get catalog", shown[1].text)

        shown, loads = {}, 0
        browser = setmetatable({}, { __index = fx.Browser })
        browser:init()
        browser.succeed = true
        retry()
        assert.are.equal(2, loads)
        assert.are.equal(1, #browser.paths)
        assert.are.same({}, shown)

        shown, loads = {}, 0
        browser = setmetatable({}, { __index = fx.Browser })
        browser:init()
        local pending = fx.scheduled[#fx.scheduled].callback
        browser:onCloseWidget()
        assert.is_true(fx.unscheduled[pending])

        shown, loads, online = {}, 0, true
        browser = setmetatable({}, { __index = fx.Browser })
        browser:init()
        assert.are.equal(1, loads)
        assert.are.equal("Cannot get catalog", shown[1].text)
    end)

    it("ignores item taps for half a second after a catalog loads", function()
        local browser = setmetatable({ item_table = {} }, { __index = fx.Browser })
        browser:init()
        browser:updateCatalog("/catalog")
        local book = { acquisitions = {{ href = "/book" }} }
        assert.is_true(browser:onMenuSelect(book))
        assert.is_nil(browser.stock_selected)
        local unlock = fx.scheduled[#fx.scheduled]
        assert.are.equal(0.5, unlock.delay)
        browser:updateCatalog("/again")
        assert.is_true(fx.unscheduled[unlock.callback])
        fx.scheduled[#fx.scheduled].callback()
        browser:onMenuSelect(book)
        assert.are.equal(book, browser.stock_selected)
    end)

    it("waits for Wi-Fi startup before retrying the selected catalog", function()
        for _i, flag in ipairs({ "pending_connection", "pending_connectivity_check" }) do
            fx.NetworkMgr.connected = false
            fx.NetworkMgr[flag] = true
            local browser = setmetatable({}, { __index = fx.Browser })
            browser:init()
            local requested = #fx.catalog_requests
            local connections = fx.connection_requests
            browser:onMenuSelect({ idx = 2, url = "/catalog-" .. flag })
            local wait = fx.scheduled[#fx.scheduled].callback
            wait()
            assert.are.equal(requested, #fx.catalog_requests)
            assert.are.equal(connections, fx.connection_requests)
            assert.are.equal(0, #fx.network_notices)

            fx.NetworkMgr[flag] = false -- Address/gateway readiness can lag behind the startup flag.
            wait()
            assert.are.equal(requested, #fx.catalog_requests)
            fx.NetworkMgr.connected = true
            wait()
            wait()
            assert.are.equal(requested + 1, #fx.catalog_requests)
            assert.are.equal("/catalog-" .. flag, fx.catalog_requests[#fx.catalog_requests].url)
            assert.is_true(fx.network_toasts[#fx.network_toasts].toast)
        end
    end)

    it("waits for a powered-on radio to connect instead of prompting, then reports no connection", function()
        fx.NetworkMgr.connected, fx.NetworkMgr.wifi_on = false, true
        local browser = setmetatable({}, { __index = fx.Browser })
        browser:init()
        browser:updateCatalog("/resumed")
        assert.are.equal(0, fx.connection_requests)
        assert.are.equal(1, #fx.network_toasts)
        fx.scheduled[#fx.scheduled].callback()
        fx.NetworkMgr.connected = true
        fx.scheduled[#fx.scheduled].callback()
        assert.are.equal("/resumed", fx.catalog_requests[1].url)

        fx.NetworkMgr.connected = false
        browser:updateCatalog("/unreachable")
        for _i = 1, 20 do
            assert.are.equal(0, #fx.network_notices)
            fx.scheduled[#fx.scheduled].callback()
        end
        assert.are.equal(1, #fx.network_notices)
        assert.are.equal(1, #fx.catalog_requests)
        assert.are.equal(0, fx.connection_requests)
    end)

    it("waits for the default catalog and preserves its credentials", function()
        fx.NetworkMgr.connected, fx.NetworkMgr.pending_connection = false, true
        _G.ZEN_SPEC_PLUGIN.config.opds.default_url = "/default"
        local browser = setmetatable({ servers = {{
            url = "/default", title = "Server", username = "user", password = "secret",
        }} }, { __index = fx.Browser })
        browser:init()
        assert.are.equal(0, #fx.catalog_requests)
        assert.are.equal(0, fx.connection_requests)
        fx.NetworkMgr.connected = true
        fx.scheduled[1].callback()
        assert.are.equal("/default", fx.catalog_requests[1].url)
        assert.are.equal("user", browser.root_catalog_username)
        assert.are.equal("secret", browser.root_catalog_password)
    end)

    it("replaces an old queued catalog request and cancels it on close", function()
        fx.NetworkMgr.connected, fx.NetworkMgr.pending_connection = false, true
        local browser = setmetatable({ item_table = {} }, { __index = fx.Browser })
        browser:init()
        browser:updateCatalog("/first")
        local first = fx.scheduled[1].callback
        browser:updateCatalog("/second", true)
        local second = fx.scheduled[2].callback
        assert.is_true(fx.unscheduled[first])
        fx.NetworkMgr.connected = true
        first()
        second()
        assert.are.equal(1, #fx.catalog_requests)
        assert.are.equal("/second", fx.catalog_requests[1].url)
        assert.is_true(fx.catalog_requests[1].paths_updated)

        fx.NetworkMgr.connected = false
        browser:updateCatalog("/closed")
        local pending = fx.scheduled[#fx.scheduled].callback
        browser:onCloseWidget()
        fx.NetworkMgr.connected = true
        pending()
        assert.is_true(fx.unscheduled[pending])
        assert.are.equal(1, #fx.catalog_requests)
    end)

    it("uses native Wi-Fi setup while protecting its callback from later requests", function()
        fx.NetworkMgr.connected = false
        local browser = setmetatable({ item_table = {} }, { __index = fx.Browser })
        browser:init()
        browser:updateCatalog("/first")
        local original_callback = fx.connection_callback
        assert.are.equal(1, fx.connection_requests)
        assert.are.equal(0, #fx.scheduled)
        fx.NetworkMgr.pending_connection = true
        browser:updateCatalog("/second")
        fx.NetworkMgr.connected = true
        original_callback()
        assert.are.equal(0, #fx.catalog_requests)
        fx.scheduled[1].callback()
        assert.are.equal("/second", fx.catalog_requests[1].url)

        fx.NetworkMgr.connected, fx.NetworkMgr.pending_connection = false, false
        browser:updateCatalog("/closed")
        browser:onCloseWidget()
        fx.NetworkMgr.connected = true
        fx.connection_callback()
        assert.are.equal(1, #fx.catalog_requests)
    end)

    it("waits before fetching the next catalog page but keeps local pages available", function()
        fx.NetworkMgr.connected, fx.NetworkMgr.pending_connection = false, true
        local browser = setmetatable({ item_table = { hrefs = { next = "/next" } } }, { __index = fx.Browser })
        browser:init()
        browser:onNextPage()
        assert.are.equal(0, fx.next_pages)
        fx.NetworkMgr.connected = true
        fx.scheduled[1].callback()
        assert.are.equal(1, fx.next_pages)
        fx.NetworkMgr.connected = false
        browser.item_table.hrefs.next = nil
        browser:onNextPage()
        browser:onMenuSelect({ idx = 1 })
        local book = { acquisitions = {{ href = "/book" }} }
        browser:onMenuSelect(book)
        assert.are.equal(2, fx.next_pages)
        assert.are.equal(book, browser.stock_selected)
        assert.are.equal(0, fx.connection_requests)
    end)

    it("turns to an already loaded page without fetching another remote page", function()
        fx.NetworkMgr.connected, fx.NetworkMgr.pending_connection = false, true
        local browser = setmetatable({
            page = 1, page_num = 3, item_table = { hrefs = { next = "/next" } },
        }, { __index = fx.Browser })
        browser:init()
        browser:onNextPage()
        assert.are.equal(1, fx.next_pages)
        assert.are.equal(0, #fx.scheduled)
        assert.are.equal(0, fx.connection_requests)
        browser:onNextPage(true)
        assert.are.equal(1, fx.next_pages)
        assert.are.equal(1, #fx.scheduled)
        fx.NetworkMgr.connected = true
        fx.scheduled[1].callback()
        assert.are.equal(2, fx.next_pages)
    end)

    it("stops waiting after 45 seconds without restarting Wi-Fi or contacting the server", function()
        fx.NetworkMgr.connected, fx.NetworkMgr.pending_connection = false, true
        local browser = setmetatable({}, { __index = fx.Browser })
        browser:init()
        browser:updateCatalog("/timeout")
        for _i = 1, 90 do
            assert.are.equal(0.5, fx.scheduled[#fx.scheduled].delay)
            fx.scheduled[#fx.scheduled].callback()
        end
        assert.are.equal(0, #fx.catalog_requests)
        assert.are.equal(0, fx.connection_requests)
        assert.are.equal(1, #fx.network_notices)
        fx.scheduled[#fx.scheduled].callback()
        assert.are.equal(1, #fx.network_notices)
    end)
end)
