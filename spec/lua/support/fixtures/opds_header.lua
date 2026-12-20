-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Shared setup for the OPDS header specs; each part file calls it inside its describe.
return function()
    setfenv(1, getfenv(2)) -- the calling spec's busted globals: before_each, assert, spy
    local fx = {}
    fx.originals = {}
    fx.COVERS = "modules/system/opds/browser/covers"
    fx.replaced = {
        "opdsbrowser", "ui/bidi", "ffi/blitbuffer",
        "ui/widget/container/centercontainer", "ui/font",
        "ui/widget/container/framecontainer", "ui/geometry", "ui/gesturerange",
        "ui/widget/horizontalgroup", "ui/widget/horizontalspan", "ui/widget/imagewidget",
        "ui/widget/container/inputcontainer", "ui/widget/linewidget", "ui/widget/menu",
        "ui/size", "ui/widget/textboxwidget", "ui/widget/textwidget",
        "ui/widget/container/topcontainer", "ui/uimanager", "ui/widget/verticalgroup",
        "ui/widget/verticalspan", "common/ui/zen_icon_button",
        "common/ui/zen_modal_close", "common/core/zen_logger", "device", "opdsparser",
        "common/books/cover_utils", "common/core/utils", "common/ui/icons/icon_utils", "common/ui/badges", "common/core/plugin_root", "common/books/tbr_index",
        "libs/libkoreader-lfs", "ui/renderimage", "ui/trapper", "ffi", "ffi/util",
        "ui/network/manager", "ui/widget/infomessage", "gettext",
        "modules/system/opds/cover_cache", "json",
        "socket.http", "ltn12", "socketutil",
        "common/reader/themes", "apps/reader/readerui",
        "ui/widget/buttondialog", "ui/widget/confirmbox", "ui/widget/container/leftcontainer",
        "ui/widget/notification", "opdspse", "ui/widget/textviewer", "socket.url", "util",
        "ui/widget/iconwidget", "common/ui/glyph_icons",
        "common/ui/fonts/library_font", fx.COVERS,
    }

    fx.stock_update_catalog = nil -- a test's own stock OPDSBrowser.updateCatalog, else the default stub

    fx.patch = nil -- the browser patch's shared table, as its parts see it

    fx.widget_class = function()
        local class = {}
        function class:extend(values)
            values = values or {}
            values.extend = self.extend
            values.new = function(cls, spec)
                spec = spec or {}
                return setmetatable(spec, { __index = cls })
            end
            return setmetatable(values, { __index = self })
        end
        function class:new(values) return values or {} end
        function class:paintTo() end
        return class
    end

    fx.generated_button = function(side, callback, icon)
        return {
            side = side,
            icon = icon,
            width = 24,
            height = 24,
            padding = 4,
            callback = callback,
            free = function(self) self.freed = true end,
        }
    end

    fx.new_title_bar = function()
        local title_bar = {
            width = 320,
            title_h_padding = 4,
            button_padding = 4,
            left_icon = "menu",
            right_icon = "close",
        }
        function title_bar:clear()
            for i = #self, 1, -1 do self[i] = nil end
        end
        function title_bar:init()
            self.left_button = fx.generated_button("left", self.left_icon_tap_callback, self.left_icon)
            self.right_button = fx.generated_button("right", self.right_icon_tap_callback, self.right_icon)
            self[1] = self.left_button
            self[2] = self.right_button
        end
        title_bar:init()
        return title_bar
    end

    before_each(function()
        for _i, name in ipairs(fx.replaced) do fx.originals[name] = package.loaded[name] end
        fx.native_ffi, fx.native_util = require("ffi"), require("ffi/util")
        fx.closed, fx.menu_opened, fx.returned, fx.saved, fx.searched = 0, 0, 0, 0, 0
        fx.scheduled, fx.subprocess_runs, fx.trapper_wraps = {}, 0, 0
        fx.unscheduled = {}
        fx.process_done, fx.spawn_failed, fx.pipe_size, fx.pipe_bytes = true, false, 11, "image-bytes"
        fx.pipe_reads, fx.fd_closes, fx.terminated, fx.standby = 0, 0, 0, 0
        fx.catalog_requests, fx.next_pages, fx.connection_requests, fx.connection_callback, fx.network_notices = {}, 0, 0, nil, {}
        fx.network_toasts = {}
        fx.NetworkMgr = {
            connected = true,
            isConnected = function(self) return self.connected end,
            isWifiOn = function(self) return self.wifi_on or false end,
            runWhenConnected = function(self, callback)
                fx.connection_requests = fx.connection_requests + 1
                if self.connected then return callback() end
                fx.connection_callback = callback
            end,
        }
        fx.existing_files = {}
        fx.inventory_paths = {}
        fx.cover_bytes, fx.cleared_scope = {}, nil
        local CoverCache = {
            scope = function(creds)
                return creds and (creds.url or "") .. (creds.username or "") .. (creds.password or "") or ""
            end,
            key = function(url, creds)
                return (creds and creds.username or "") .. url
            end,
            get = function(key) return fx.cover_bytes[key] end,
            put = function(key, bytes) fx.cover_bytes[key] = bytes end,
            remove = function(key) fx.cover_bytes[key] = nil end,
            clear = function(creds) fx.cleared_scope = creds end,
        }
        ZenSpec.replace("modules/system/opds/cover_cache", CoverCache)
        ZenSpec.replace("json", { decode = function(feed)
            if feed == "{}" then return { metadata = { title = "JSON catalog" } } end
            error("Invalid JSON")
        end })

        fx.Browser = {
            _recalculateDimen = function() end,
            getPageNumber = function() return 1 end,
            mergeTitleBarIntoLayout = function() end,
            updatePageInfo = function() end,
            parseFeed = function() end,
            genItemTableFromCatalog = function(self) return self.catalog_items or {} end,
            genItemTableFromCatalog2 = function(self, catalog)
                self.catalog_title = catalog.metadata.title
                self.search_url = "/next-search"
                self.facet_groups = { next_page = {} }
                return self.catalog_items or {}
            end,
            editCatalogFromInput = function() end,
        }
        fx.Browser.getFileName = function(self, item)
            local identity = (item.author and item.author .. " - " or "") .. item.title
            return self.root_catalog_raw_names and nil or identity, identity
        end
        fx.Browser.getFiletype = function(item) return item.filetype end
        fx.Browser.getLocalDownloadPath = function(_, filename, filetype)
            return "/downloads/" .. filename .. "." .. filetype
        end
        fx.Browser.init = function(self)
            self.paths = self.paths or {}
            self.title_bar = fx.new_title_bar()
            self.layout = { { self.title_bar.left_button }, { self.title_bar.right_button }, { self.item } }
            self.selected = { x = 1, y = 3 }
        end
        fx.stock_update_catalog = nil
        fx.Browser.updateCatalog = function(self, url, paths_updated)
            if fx.stock_update_catalog then return fx.stock_update_catalog(self, url, paths_updated) end
            fx.catalog_requests[#fx.catalog_requests + 1] = { url = url, paths_updated = paths_updated }
            self.layout = { { self.item } }
            self.selected = { x = 1, y = 1 }
            self:mergeTitleBarIntoLayout()
        end
        fx.Browser.onMenuSelect = function(self, item)
            self.stock_selected = item
            if not (item.acquisitions and item.acquisitions[1]) and item.idx ~= 1 then
                fx.NetworkMgr:runWhenConnected(function() self:updateCatalog(item.url) end)
            end
            return true
        end
        fx.Browser.onNextPage = function() fx.next_pages = fx.next_pages + 1; return true end

        local Base = fx.widget_class()
        local Menu = {
            onCloseWidget = function() end,
            updatePageInfo = function() end,
            onNextPage = function() fx.next_pages = fx.next_pages + 1; return true end,
        }
        ZenSpec.replace("opdsbrowser", fx.Browser)
        ZenSpec.replace("ui/bidi", { mirroredUILayout = function() return false end })
        ZenSpec.replace("ffi/blitbuffer", {
            COLOR_BLACK = 0, COLOR_DARK_GRAY = 1, COLOR_GRAY = 2,
            COLOR_LIGHT_GRAY = 3, COLOR_WHITE = 4,
        })
        for _i, name in ipairs({
            "ui/widget/container/centercontainer", "ui/widget/container/framecontainer",
            "ui/widget/horizontalgroup", "ui/widget/horizontalspan", "ui/widget/imagewidget",
            "ui/widget/linewidget", "ui/widget/textboxwidget", "ui/widget/textwidget",
            "ui/widget/container/topcontainer", "ui/widget/verticalgroup", "ui/widget/verticalspan",
            "ui/widget/iconwidget",
        }) do
            ZenSpec.replace(name, Base)
        end
        local Text = fx.widget_class()
        function Text:new(values)
            values.getSize = function() return { w = 10, h = 10 } end
            values.free = function() end
            return values
        end
        ZenSpec.replace("ui/widget/textboxwidget", Text)
        ZenSpec.replace("ui/widget/textwidget", Text)
        ZenSpec.unload("common/ui/glyph_icons")
        ZenSpec.replace("ui/font", { getFace = function() return {} end })
        ZenSpec.replace("ui/geometry", Base)
        ZenSpec.replace("ui/gesturerange", Base)
        ZenSpec.replace("ui/widget/container/inputcontainer", Base)
        ZenSpec.replace("ui/widget/menu", Menu)
        ZenSpec.replace("ui/size", {
            padding = { tiny = 1, small = 4, default = 4, button = 4 },
            margin = { default = 4 }, border = { window = 1 }, line = { medium = 1 },
        })
        ZenSpec.fake("ui/uimanager", {
            close = function() fx.closed = fx.closed + 1 end,
            nextTick = function(_, callback) callback() end,
            scheduleIn = function(_, delay, callback)
                fx.scheduled[#fx.scheduled + 1] = { delay = delay, callback = callback }
            end,
            unschedule = function(_, callback) fx.unscheduled[callback] = true end,
            show = function(_, widget)
                if widget.toast then
                    assert.are.equal("Connecting to Wi-Fi…", widget.text)
                    fx.network_toasts[#fx.network_toasts + 1] = widget
                    return
                end
                assert.are.equal("No internet connection.\nConnect to a Wi-Fi network and try again.", widget.text)
                fx.network_notices[#fx.network_notices + 1] = widget
            end,
            preventStandby = function() fx.standby = fx.standby + 1 end,
            allowStandby = function() fx.standby = fx.standby - 1 end,
        })
        ZenSpec.replace("ui/network/manager", fx.NetworkMgr)
        ZenSpec.replace("common/reader/themes", { isActiveInReader = function() return false end })
        ZenSpec.replace("ui/widget/infomessage", Base)
        ZenSpec.fake("gettext")
        ZenSpec.replace("ffi", {
            C = { close = function() fx.fd_closes = fx.fd_closes + 1 end },
        })
        ZenSpec.replace("ffi/util", {
            runInSubProcess = function(_, with_pipe)
                assert.is_true(with_pipe)
                fx.subprocess_runs = fx.subprocess_runs + 1
                if fx.spawn_failed then return false, "fork failed" end
                return fx.subprocess_runs, 10
            end,
            isSubProcessDone = function() return fx.process_done end,
            getNonBlockingReadSize = function() return fx.pipe_size end,
            readAllFromFD = function()
                assert.is_true(fx.process_done or fx.pipe_size > 0)
                fx.pipe_reads = fx.pipe_reads + 1
                fx.fd_closes = fx.fd_closes + 1
                return fx.pipe_bytes
            end,
            terminateSubProcess = function() fx.terminated = fx.terminated + 1 end,
        })
        ZenSpec.replace("ui/trapper", {
            isWrapped = function() return false end,
            wrap = function(_, callback)
                fx.trapper_wraps = fx.trapper_wraps + 1
                callback()
            end,
            dismissableRunInSubprocess = function()
                fx.subprocess_runs = fx.subprocess_runs + 1
                return true, "image-bytes"
            end,
        })
        ZenSpec.replace("ui/renderimage", {
            renderImageData = function()
                return { free = function(self) self.freed = true end }
            end,
        })
        ZenSpec.replace("common/ui/zen_icon_button", {
            new = function(_, spec)
                spec.image = { dimen = {} }
                spec.handleEvent = function(self, event)
                    self.focused = event and event.name == "Focus" or false
                    return true
                end
                return spec
            end,
        })
        ZenSpec.replace("common/ui/zen_modal_close", { installDialog = function() end })
        ZenSpec.fake("common/core/zen_logger")
        ZenSpec.fake("device", {
            hasKeys = function() return true end,
        })
        ZenSpec.replace("opdsparser", { parse = function(_, feed) return { body = feed } end })
        ZenSpec.replace("common/books/cover_utils", {
            BORDER_SIZE = 1,
            getRatio = function() return 2 / 3 end,
            calcDims = function(w, h) return math.floor(math.min(w, h * 2 / 3)), h end,
            genCover = function(key, w, h, no_fallback, metadata)
                return { key = key, w = w, h = h, no_fallback = no_fallback, metadata = metadata }
            end,
        })
        ZenSpec.replace("common/ui/icons/icon_utils", setmetatable({
            resolveLocalIcon = function(dir, name) return dir .. name .. ".svg" end,
        }, { __index = dofile(ZenSpec.root .. "/common/ui/icons/icon_utils.lua") }))
        ZenSpec.replace("common/core/plugin_root", "/zen-ui")
        ZenSpec.replace("common/ui/fonts/library_font", {
            scaleValue = function(value) return value * 2 end,
            getScale = function() return 2 end,
            getFontName = function() return "library" end,
        })
        ZenSpec.replace("common/books/tbr_index", {
            getInventoryPaths = function() return fx.inventory_paths end,
        })
        ZenSpec.replace("libs/libkoreader-lfs", {
            attributes = function(path) return fx.existing_files[path] end,
        })
        ZenSpec.unload("modules/system/opds")
        ZenSpec.unload("modules/system/opds/browser")
        ZenSpec.stub(_G, { G_reader_settings = ZenSpec.memorySettings() })
        ZenSpec.stub(_G, { ZEN_SPEC_PLUGIN = {
            config = { opds = {} },
            saveConfig = function() fx.saved = fx.saved + 1 end,
        } })
        ZenSpec.unload(fx.COVERS)
        local build_covers = require(fx.COVERS)
        ZenSpec.replace(fx.COVERS, function(ctx)
            fx.patch = ctx
            return build_covers(ctx)
        end)
        require("modules/system/opds/browser")(_G.ZEN_SPEC_PLUGIN) -- a part of the opds feature: a plain function
    end)

    after_each(function()
        ZenSpec.unload("modules/system/opds")
        ZenSpec.unload("modules/system/opds/browser")
        _G.ZEN_SPEC_PLUGIN = nil
        for _i, name in ipairs(fx.replaced) do package.loaded[name] = fx.originals[name] end
    end)
    return fx
end
