-- ZenOS OPDS browser enhancements:
--   - Back chevron on left title button (closes at root, navigates back in catalog)
--   - Hamburger menu on right title button
--   - Footer return arrow hidden (navigation via title buttons)
--   - Cover art in browse list (downloaded async, no coverbrowser dependency)
--   - Left-aligned single-column download dialog (context_menu style)
--   - Background download queue with cover badge progress
--   - Default download folder falls back to Device.home_dir

local State = require("common/core/state")
local function apply_opds()
    local ok_opds, OPDSBrowser = pcall(require, "opdsbrowser")
    if not ok_opds or not OPDSBrowser then return end
    if OPDSBrowser._zen_opds_patched then return end
    OPDSBrowser._zen_opds_patched = true

    local _ = require("gettext")
    local BD              = require("ui/bidi")
    local Blitbuffer      = require("ffi/blitbuffer")
    local CenterContainer = require("ui/widget/container/centercontainer")
    local Font            = require("ui/font")
    local FrameContainer  = require("ui/widget/container/framecontainer")
    local ffi             = require("ffi")
    local FFIUtil         = require("ffi/util")
    local Geom            = require("ui/geometry")
    local GestureRange    = require("ui/gesturerange")
    local HGroup          = require("ui/widget/horizontalgroup")
    local HSpan           = require("ui/widget/horizontalspan")
    local ImageWidget     = require("ui/widget/imagewidget")
    local InputContainer  = require("ui/widget/container/inputcontainer")
    local LineWidget      = require("ui/widget/linewidget")
    local Menu            = require("ui/widget/menu")
    local NetworkMgr      = require("ui/network/manager")
    local Size            = require("ui/size")
    local TextBoxWidget   = require("ui/widget/textboxwidget")
    local TextWidget      = require("ui/widget/textwidget")
    local TopContainer    = require("ui/widget/container/topcontainer")
    local UIManager       = require("ui/uimanager")
    local getFullRefreshMode = require("common/ui/refresh")
    local VGroup          = require("ui/widget/verticalgroup")
    local VSpan           = require("ui/widget/verticalspan")
    local ZenIconButton   = require("common/ui/zen_icon_button")
    local ZenModalClose   = require("common/ui/zen_modal_close")
    local logger          = require("common/core/zen_logger").new("opds")
    local Device          = require("device")
    local OPDSParser      = require("opdsparser")
    local CoverUtils      = require("common/books/cover_utils")
    local CoverCache      = require("modules/system/opds/cover_cache")
    local WifiWait        = require("common/device/wifi_wait")
    local icons           = require("common/ui/icons/inline_icon_map")
    local apply_button_font = require("common/ui/library_button_font")
    local library_font    = require("common/ui/fonts/library_font")
    local lfs             = require("libs/libkoreader-lfs")
    local utils           = require("common/core/utils")
    local Screen          = Device.screen

    local _icons_dir
    do
        local root = require("common/core/plugin_root")
        if root then _icons_dir = root .. "/icons/" end
    end
    local header_icon_paths = {
        back = utils.resolveLocalIcon(_icons_dir, "tab_left"),
        search = utils.resolveLocalIcon(_icons_dir, "quick_search"),
        menu = utils.resolveLocalIcon(_icons_dir, "more_vertical"),
        close = utils.resolveLocalIcon(_icons_dir, "close"),
        refresh = utils.resolveLocalIcon(_icons_dir, "quick_sync"),
    }

    -- Decoded covers stay limited to the visible and next pages; source bytes persist on disk.
    local _cover_cache = {}
    local _cover_scope

    local function cover_credentials(browser)
        local root = browser.paths and browser.paths[1]
        return {
            url = root and root.url,
            username = browser.root_catalog_username,
            password = browser.root_catalog_password,
        }
    end

    local function prune_cover_cache(keep, entries)
        for _i, entry in ipairs(entries or {}) do
            local cached = entry.cover_url and _cover_cache[entry.cover_url]
            if cached and cached.bb == entry.cover_bb and not (keep and keep[entry.cover_url]) then
                entry.cover_bb = nil
            end
        end
        for url, cached in pairs(_cover_cache) do
            if not (keep and keep[url]) then
                if cached.bb then cached.bb:free() end
                _cover_cache[url] = nil
            end
        end
    end

    local function decode_cover(entry, bytes, cover_w, cover_h, key)
        local ok, bb = pcall(function()
            return require("ui/renderimage"):renderImageData(bytes, #bytes, false, cover_w, cover_h)
        end)
        if not ok or not bb then return end
        _cover_cache[entry.cover_url] = { bb = bb, width = cover_w, height = cover_h, key = key }
        return bb
    end

    local function cached_cover(entry, cover_w, cover_h, creds)
        local cached = _cover_cache[entry.cover_url]
        local key = CoverCache.key(entry.cover_url, creds)
        if cached and cached.bb and cached.key == key
                and cached.width == cover_w and cached.height == cover_h then
            return cached.bb
        end
        if cached and cached.bb then
            cached.bb:free()
            _cover_cache[entry.cover_url] = nil
        end
        local bytes = CoverCache.get(key)
        if not bytes then return end
        local bb = decode_cover(entry, bytes, cover_w, cover_h, key)
        if not bb then CoverCache.remove(key) end
        return bb
    end

    local function parse_feed_body(feed)
        if feed:match("^%s*{") then
            local ok, catalog = pcall(require("json").decode, feed)
            if ok and type(catalog) == "table" then
                catalog.is_opds2 = true
                return catalog
            end
        else
            return OPDSParser:parse(feed)
        end
    end

    local function warm_next_page(browser, queue, keep)
        local first = browser.page * browser.perpage + 1
        local last = first + browser.perpage - 1
        local size = browser._zen_cover_size
        local function add_cover(entry, target_queue)
            if not entry.cover_url then return end
            keep[entry.cover_url] = true
            target_queue[#target_queue + 1] = {
                entry = entry, cover_w = size.w, cover_h = size.h,
            }
        end
        for index = first, math.min(last, #browser.item_table) do
            add_cover(browser.item_table[index], queue)
        end
        local next_url = browser.item_table.hrefs and browser.item_table.hrefs.next
        if last <= #browser.item_table or not next_url then return end
        local function add_feed_covers(bytes, target_queue)
            local catalog = parse_feed_body(bytes)
            if not catalog then return end
            -- Mapping a prefetched feed must not change the visible title, search, or facets.
            local scratch = setmetatable({}, { __index = OPDSBrowser })
            for key, value in pairs(browser) do scratch[key] = value end
            scratch.sync = true -- Skip OpenSearch descriptor requests while warming covers.
            scratch._zen_prefetched_feed = nil
            local items
            if catalog.is_opds2 then
                items = scratch:genItemTableFromCatalog2(catalog, next_url)
            else
                items = scratch:genItemTableFromCatalog(catalog, next_url)
            end
            browser._zen_prefetched_feed = { url = next_url, body = bytes }
            for index = 1, math.min(last - math.max(first - 1, #browser.item_table), #items) do
                add_cover(items[index], target_queue)
            end
        end
        local prefetched = browser._zen_prefetched_feed
        if prefetched and prefetched.url == next_url then
            add_feed_covers(prefetched.body, queue)
        elseif NetworkMgr:isConnected() then
            queue[#queue + 1] = { url = next_url, on_bytes = add_feed_covers }
        end
    end

    -- HTTP fetch body; callers run it in a subprocess.
    local function fetch_bytes(cover_url, creds, is_feed)
        local ok_h, http        = pcall(require, "socket.http")
        local ok_l, ltn12       = pcall(require, "ltn12")
        local ok_su, socketutil = pcall(require, "socketutil")
        if not ok_h or not ok_l then
            logger.warn("OPDS covers: missing socket.http or ltn12")
            return nil
        end
        logger.dbg("OPDS cover fetch start:", cover_url)
        local chunks = {}
        local headers = { ["Accept-Encoding"] = "identity" }
        if is_feed then
            headers.Accept = "application/opds+json, application/atom+xml"
            headers["Cache-Control"] = "no-cache"
            headers.Pragma = "no-cache"
        end
        local url = require("socket.url")
        local origin = creds and creds.url and url.parse(creds.url)
        local default_ports = { http = "80", https = "443" }
        local code
        if ok_su then socketutil:set_timeout(5, 10) end
        for _i = 1, 6 do
            local target = url.parse(cover_url)
            local send_credentials = origin and target and origin.scheme == target.scheme
                and origin.host and target.host and origin.host:lower() == target.host:lower()
                and (origin.port or default_ports[origin.scheme]) == (target.port or default_ports[target.scheme])
            chunks = {}
            local response_headers
            code, response_headers = select(2, http.request{
                url = cover_url, redirect = false,
                sink = ok_su and socketutil.table_sink(chunks) or ltn12.sink.table(chunks),
                user = send_credentials and creds.username or nil,
                password = send_credentials and creds.password or nil,
                headers = headers,
            })
            if not ((code == 301 or code == 302 or code == 303 or code == 307 or code == 308)
                    and response_headers and response_headers.location) then break end
            local redirect_url = url.absolute(cover_url, response_headers.location)
            if target and target.scheme == "https" and url.parse(redirect_url).scheme == "http" then break end
            cover_url = redirect_url
        end
        if ok_su then socketutil:reset_timeout() end
        local body = code == 200 and table.concat(chunks) or nil
        logger.dbg("OPDS cover fetch done:", cover_url, "code=", code, "bytes=", body and #body or 0)
        return body
    end

    local function collect_process(child_pid)
        if not FFIUtil.isSubProcessDone(child_pid) then
            UIManager:scheduleIn(1, function() collect_process(child_pid) end)
        end
    end

    -- Sequential async cover loader. Returns a cancel function.
    local function start_cover_queue(queue, creds)
        if #queue == 0 then return function() end end
        logger.dbg("OPDS cover queue started, items=", #queue)
        local stopped = false
        local idx     = 1
        local next_cover, poll_cover, pid, read_fd
        local function finish_process()
            if read_fd then ffi.C.close(read_fd); read_fd = nil end
            if pid then
                collect_process(pid)
                pid = nil
                UIManager:allowStandby()
            end
        end
        next_cover = function()
            if stopped or idx > #queue then return end
            local item = queue[idx]; idx = idx + 1
            local u = item.url or item.entry.cover_url
            local key = not item.url and CoverCache.key(u, creds)
            local bb = not item.url and cached_cover(item.entry, item.cover_w, item.cover_h, creds)
            local cached = not item.url and _cover_cache[u]
            if cached and (bb or cached.failed) then
                logger.dbg("OPDS cover cache hit:", u, "has_bb=", cached.bb ~= nil)
                if bb then item.entry.cover_bb = bb end
                -- A failure cached by an earlier item still replaces this item's grey box.
                if item.widget then item.widget:update() end
                if not stopped then UIManager:nextTick(next_cover) end
                return
            end
            if not NetworkMgr:isConnected() then return end
            if not item.url then _cover_cache[u] = { loading = true } end
            UIManager:preventStandby()
            pid, read_fd = FFIUtil.runInSubProcess(function(_pid, write_fd)
                FFIUtil.writeToFD(write_fd, fetch_bytes(u, creds, item.url ~= nil) or "", true)
            end, true)
            if not pid then
                read_fd = nil
                UIManager:allowStandby()
                if not item.url then
                    _cover_cache[u] = { failed = true }
                    if item.widget then item.widget:update() end
                end
                logger.warn("OPDS cover subprocess failed:", u)
                UIManager:nextTick(next_cover)
                return
            end
            poll_cover = function()
                if stopped then return end
                local done = FFIUtil.isSubProcessDone(pid)
                local available = FFIUtil.getNonBlockingReadSize(read_fd)
                if not done and not (available and available > 0) then
                    UIManager:scheduleIn(0.25, poll_cover)
                    return
                end
                -- The child writes only after HTTP completes; never wait on the network here.
                local bytes = FFIUtil.readAllFromFD(read_fd)
                read_fd = nil
                finish_process()
                if item.url then
                    if bytes and #bytes > 0 then
                        local ok, err = pcall(item.on_bytes, bytes, queue)
                        if not ok then logger.warn("OPDS prefetch failed:", err) end
                    end
                elseif bytes and #bytes > 0 then
                    local cover = decode_cover(item.entry, bytes, item.cover_w, item.cover_h, key)
                    if cover then
                        CoverCache.put(key, bytes)
                        item.entry.cover_bb = cover
                        if item.widget then item.widget:update() end
                    else
                        _cover_cache[u] = { failed = true }
                        if item.widget then item.widget:update() end
                    end
                else
                    logger.warn("OPDS cover fetch returned nil for:", u)
                    _cover_cache[u] = { failed = true }
                    if item.widget then item.widget:update() end
                end
                if not stopped and idx <= #queue then
                    UIManager:nextTick(next_cover)
                end
            end
            UIManager:scheduleIn(0.25, poll_cover)
        end
        UIManager:scheduleIn(0.5, next_cover)
        return function()
            stopped = true
            UIManager:unschedule(next_cover)
            if poll_cover then UIManager:unschedule(poll_cover) end
            if pid then FFIUtil.terminateSubProcess(pid) end
            finish_process()
            -- Clear stale 'loading' markers so interrupted items are re-queued on page revisit
            for u, v in pairs(_cover_cache) do
                if v.loading then _cover_cache[u] = nil end
            end
        end
    end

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
    local _plugin = rawget(_G, "__ZEN_UI_PLUGIN")

    local function get_opds_config()
        local plug = _plugin or rawget(_G, "__ZEN_UI_PLUGIN")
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
        local plug = _plugin or rawget(_G, "__ZEN_UI_PLUGIN")
        if not (plug and type(plug.config) == "table") then return end
        if type(plug.config.opds) ~= "table" then plug.config.opds = {} end
        plug.config.opds.default_url = type(url) == "string" and url or ""
        if type(plug.saveConfig) == "function" then plug:saveConfig() end
    end

    local function downloaded_names(create)
        local cfg = get_opds_config()
        if not cfg then return end
        if type(cfg.downloaded) ~= "table" then
            if not create then return end
            cfg.downloaded = {}
        end
        return cfg.downloaded
    end

    -- Stores the local path when known so "Read now" works with server filenames.
    local function remember_downloaded(identity, path)
        if type(identity) ~= "string" or identity == "" then return false end
        local names = downloaded_names(true)
        if not names or names[identity] == (path or true)
                or (not path and names[identity]) then return false end
        names[identity] = path or true
        return true
    end

    local function save_downloaded_names()
        local plug = _plugin or rawget(_G, "__ZEN_UI_PLUGIN")
        if plug and type(plug.saveConfig) == "function" then plug:saveConfig() end
    end

    local function library_filenames(browser)
        if browser._zen_opds_library_filenames then
            return browser._zen_opds_library_filenames
        end
        local filenames = {}
        browser._zen_opds_library_filenames = filenames
        local ok_index, index = pcall(require, "common/books/tbr_index")
        if not ok_index or type(index.getInventoryPaths) ~= "function" then return filenames end
        for _i, path in ipairs(index.getInventoryPaths()) do
            local name = type(path) == "string" and path:match("([^/]+)$")
            if name then filenames[name] = path end
        end
        return filenames
    end

    local function is_file(path)
        local attr = type(path) == "string" and lfs.attributes(path)
        return attr and attr.mode == "file" and (attr.size or 0) > 0
    end

    -- Raw server filenames (filename == nil) may require a network request to resolve.
    local function local_copy(browser, item, filename)
        if not filename then return end
        for _i, acquisition in ipairs(item.acquisitions or {}) do
            if not acquisition.count and acquisition.type ~= "borrow"
                    and type(acquisition.href) == "string" then
                local filetype = OPDSBrowser.getFiletype(acquisition)
                if filetype then
                    local path = browser:getLocalDownloadPath(
                        filename, filetype, acquisition.href)
                    if is_file(path) then return path end
                    local basename = path:match("([^/]+)$")
                    local found = basename and library_filenames(browser)[basename]
                    if found then return found end
                end
            end
        end
    end

    local function downloaded_state(browser, item)
        if not (item.acquisitions and #item.acquisitions > 0) then return false end
        local filename, identity = browser:getFileName(item)
        identity = identity or filename
        local names = downloaded_names()
        if identity and names and names[identity] then return true, identity end
        if local_copy(browser, item, filename) then return true, identity, true end
        return false, identity
    end

    local function downloaded_file(browser, item)
        local filename, identity = browser:getFileName(item)
        local names = downloaded_names()
        local stored = names and names[identity or filename]
        if is_file(stored) then return stored end
        return local_copy(browser, item, filename)
    end

    -- Background downloads: one subprocess at a time, keyed by download identity.
    -- The queue outlives the browser so closing OPDS never cancels a download.
    local _dl_queue, _dl_pending = {}, {}
    local _dl_running, _dl_browser

    local function tag_downloaded_items(browser, item_table)
        local changed = false
        for _i, item in ipairs(item_table or {}) do
            local downloaded, identity, discovered = downloaded_state(browser, item)
            item._zen_opds_downloaded = downloaded
            item._zen_opds_identity = identity
            item._zen_opds_downloading = identity and _dl_pending[identity] or nil
            if discovered and remember_downloaded(identity) then changed = true end
        end
        if changed then save_downloaded_names() end
        return item_table
    end

    local function refresh_download_state(identity, downloaded)
        local browser = _dl_browser
        if not browser or browser._zen_opds_closed then return end
        for _i, entry in ipairs(browser.item_table or {}) do
            if entry._zen_opds_identity == identity then
                entry._zen_opds_downloading = _dl_pending[identity] or nil
                if downloaded then entry._zen_opds_downloaded = true end
            end
        end
        for _i, row in ipairs(browser.layout or {}) do
            for _j, widget in ipairs(row) do
                local entry = type(widget) == "table" and widget.entry
                if type(entry) == "table" and entry._zen_opds_identity == identity
                        and widget.update then
                    widget:update()
                end
            end
        end
    end

    local run_next_download
    local function finish_download(job, result)
        _dl_running = nil
        _dl_pending[job.identity] = nil
        UIManager:allowStandby()
        local ok = result == "ok"
        if ok and remember_downloaded(job.identity, job.path) then
            save_downloaded_names()
        end
        refresh_download_state(job.identity, ok)
        if not ok then
            local text = result and result:match("^err:(.+)$")
            UIManager:show(require("ui/widget/infomessage"):new{
                text = text or (_("Download failed: ") .. (job.title or "")),
            })
        end
        UIManager:nextTick(run_next_download)
    end

    run_next_download = function()
        if _dl_running then return end
        local job = table.remove(_dl_queue, 1)
        if not job then return end
        _dl_running = job
        UIManager:preventStandby()
        local pid, read_fd = FFIUtil.runInSubProcess(function(_pid, write_fd)
            -- Child only: capture stock error popups as the result text.
            local err
            UIManager.show = function(_self, widget) err = widget and widget.text end
            local done = job.browser:downloadFile(job.path, job.url, job.username, job.password)
            FFIUtil.writeToFD(write_fd, done and "ok" or ("err:" .. (err or "")), true)
        end, true)
        if not pid then
            logger.warn("OPDS download subprocess failed:", job.url)
            return finish_download(job)
        end
        local poll
        poll = function()
            local done = FFIUtil.isSubProcessDone(pid)
            local available = FFIUtil.getNonBlockingReadSize(read_fd)
            if not done and not (available and available > 0) then
                UIManager:scheduleIn(0.5, poll)
                return
            end
            local result = FFIUtil.readAllFromFD(read_fd)
            collect_process(pid)
            finish_download(job, result)
        end
        UIManager:scheduleIn(0.5, poll)
    end

    local function queue_download(job)
        if _dl_pending[job.identity] then return end
        _dl_pending[job.identity] = true
        _dl_queue[#_dl_queue + 1] = job
        refresh_download_state(job.identity)
        run_next_download()
    end

    -- Mosaic title strip: read at apply time; mirrors mosaic_title_strip.lua logic.
    local STRIP_TITLE_FONT  = library_font.scaleValue(16)
    local STRIP_AUTHOR_FONT = library_font.scaleValue(13)
    local _strip_show_title, _strip_show_author, _strip_h
    do
        _strip_h = 0
        local p = _plugin or rawget(_G, "__ZEN_UI_PLUGIN")
        local sc = p and type(p.config) == "table"
            and type(p.config.mosaic_title_strip) == "table"
            and p.config.mosaic_title_strip or nil
        _strip_show_title  = sc and sc.show_title  == true or false
        _strip_show_author = sc and sc.show_author == true or false
        if _strip_show_title or _strip_show_author then
            local _PAD        = Screen:scaleBySize(3)
            local _GAP        = Screen:scaleBySize(2)
            local function measure_h(fsz, bold)
                local tw = TextWidget:new{ text = "Ag", face = Font:getFace("cfont", fsz),
                    bold = bold, padding = 0 }
                local h = tw:getSize().h; tw:free(); return h
            end
            _strip_h = _PAD
            if _strip_show_title  then _strip_h = _strip_h + measure_h(STRIP_TITLE_FONT, true) end
            if _strip_show_title and _strip_show_author then _strip_h = _strip_h + _GAP end
            if _strip_show_author then _strip_h = _strip_h + measure_h(STRIP_AUTHOR_FONT, false) end
            _strip_h = _strip_h + _PAD
        end
    end

    local function rounded_corners_enabled()
        local plug = _plugin or rawget(_G, "__ZEN_UI_PLUGIN")
        return plug
            and type(plug.config) == "table"
            and type(plug.config.features) == "table"
            and plug.config.features.browser_cover_rounded_corners == true
    end

    local function paintCornerMasks(bb, tx, ty, tw, th, r)
        local color = Blitbuffer.COLOR_WHITE
        for j = 0, r - 1 do
            local inner = math.sqrt(r * r - (r - j) * (r - j))
            local cut   = math.ceil(r - inner)
            if cut > 0 then
                bb:paintRect(tx,            ty + j,          cut, 1, color)
                bb:paintRect(tx + tw - cut, ty + j,          cut, 1, color)
                bb:paintRect(tx,            ty + th - 1 - j, cut, 1, color)
                bb:paintRect(tx + tw - cut, ty + th - 1 - j, cut, 1, color)
            end
        end
    end

    local function paintCornerBorderArcs(bb, tx, ty, tw, th, r, bsz, color)
        local r_inner = r - bsz
        for j = 0, r - 1 do
            for c = 0, r - 1 do
                local dx   = r - c - 0.5
                local dy   = r - j - 0.5
                local dist = math.sqrt(dx * dx + dy * dy)
                if dist >= r_inner and dist <= r then
                    bb:paintRect(tx + c,          ty + j,           1, 1, color)
                    bb:paintRect(tx + tw - 1 - c, ty + j,           1, 1, color)
                    bb:paintRect(tx + c,          ty + th - 1 - j,  1, 1, color)
                    bb:paintRect(tx + tw - 1 - c, ty + th - 1 - j,  1, 1, color)
                end
            end
        end
        -- straight edges connecting the corner arcs
        for i = 0, bsz - 1 do
            bb:paintRect(tx + r, ty + i, tw - 2 * r, 1, color)
            bb:paintRect(tx + r, ty + th - 1 - i, tw - 2 * r, 1, color)
            bb:paintRect(tx + i, ty + r, 1, th - 2 * r, color)
            bb:paintRect(tx + tw - 1 - i, ty + r, 1, th - 2 * r, color)
        end
    end

    -- Proportional font size matching browser_list_item_layout's _fontSize formula.
    local function opds_fontSize(nominal, max_size, dimen_h)
        local sf = Screen:scaleBySize(1000000) * (1/1000000)
        local scale = library_font.getScale(18)
        local fs = math.floor(nominal * dimen_h * (1/64) / sf * scale)
        if max_size then
            local max_scaled = math.max(1, math.floor(max_size * scale + 0.5))
            if fs >= max_scaled then return max_scaled end
        end
        return fs
    end

    local COVER_BORDER = CoverUtils.BORDER_SIZE

    local function cover_border_color(entry)
        if entry._zen_opds_downloaded then
            return Blitbuffer.COLOR_GRAY_6 or Blitbuffer.COLOR_GRAY
        end
        return Blitbuffer.COLOR_BLACK
    end

    local function dim_downloaded_cover(bb, entry, x, y, width, height)
        if not entry._zen_opds_downloaded then return end
        local inner_w = width - 2 * COVER_BORDER
        local inner_h = height - 2 * COVER_BORDER
        if inner_w > 0 and inner_h > 0 then
            bb:lightenRect(x + COVER_BORDER, y + COVER_BORDER,
                inner_w, inner_h, 0.4)
        end
    end

    local function paint_download_badge(bb, entry, x, y, width)
        local downloading = entry._zen_opds_downloading
        if not (downloading or entry._zen_opds_downloaded) then return end
        local plug = _plugin or rawget(_G, "__ZEN_UI_PLUGIN")
        local config = plug and plug.config
        local size = math.floor(math.max(Screen:scaleBySize(20), math.floor(width * 0.14))
            * utils.getBadgeScale(config))
        local radius = math.floor(size / 2)
        local inset = utils.getBadgeInset(radius)
        local cx, cy = x + width - radius - inset, y + radius + inset
        local foreground = utils.getBadgeTextColor(config)
        utils.paintBadgeCircle(bb, cx, cy, radius + 2, foreground)
        utils.paintBadgeCircle(bb, cx, cy, radius, utils.getBadgeColor(config))
        local square = math.floor(radius * 1.2)
        local paint_glyph = downloading and utils.paintBadgeDownload or utils.paintBadgeCheck
        paint_glyph(bb, cx - math.floor(square / 2), cy - math.floor(square / 2),
            square, square, foreground)
    end

    local function build_cover_widget(entry, cover_w, cover_h)
        if entry._zen_opds_folder then
            local inner_w = math.max(1, cover_w - 2 * COVER_BORDER)
            local inner_h = math.max(1, cover_h - 2 * COVER_BORDER)
            return CoverUtils.drawNoImage(
                entry.title or entry.text or "", inner_w, inner_h, COVER_BORDER)
        elseif entry.cover_bb then
            local inner_w = math.max(1, cover_w - 2 * COVER_BORDER)
            local inner_h = math.max(1, cover_h - 2 * COVER_BORDER)
            return FrameContainer:new{
                width = cover_w,
                height = cover_h,
                padding = 0,
                bordersize = COVER_BORDER,
                color = cover_border_color(entry),
                background = Blitbuffer.COLOR_LIGHT_GRAY,
                CenterContainer:new{
                    dimen = Geom:new{ w = inner_w, h = inner_h },
                    ImageWidget:new{
                        image = entry.cover_bb,
                        image_disposable = false,
                        width = inner_w,
                        height = inner_h,
                    },
                },
            }
        end

        local inner_w = math.max(1, cover_w - 2 * COVER_BORDER)
        local inner_h = math.max(1, cover_h - 2 * COVER_BORDER)
        local cached = entry.cover_url and _cover_cache[entry.cover_url]
        if not entry.cover_url or (cached and cached.failed) then
            -- No cover in the feed, or it failed to load: show a generated title/author cover.
            local title = entry.title or entry.text or ""
            local author = entry.author or ""
            local placeholder = CoverUtils.genCover(
                "zen-opds-placeholder:" .. title .. "\31" .. author,
                inner_w, inner_h, true, { title = title, authors = author })
            if placeholder then
                return FrameContainer:new{
                    width = cover_w,
                    height = cover_h,
                    padding = 0,
                    bordersize = COVER_BORDER,
                    color = cover_border_color(entry),
                    background = Blitbuffer.COLOR_WHITE,
                    CenterContainer:new{
                        dimen = Geom:new{ w = inner_w, h = inner_h },
                        ImageWidget:new{
                            image = placeholder,
                            image_disposable = true,
                            width = inner_w,
                            height = inner_h,
                            original_in_nightmode = true,
                        },
                    },
                }
            end
        end
        return FrameContainer:new{
            width = cover_w,
            height = cover_h,
            padding = 0,
            bordersize = COVER_BORDER,
            color = cover_border_color(entry),
            background = Blitbuffer.COLOR_LIGHT_GRAY,
            CenterContainer:new{
                dimen = Geom:new{ w = inner_w, h = inner_h },
                LineWidget:new{
                    dimen = Geom:new{ w = inner_w, h = inner_h },
                    background = Blitbuffer.COLOR_LIGHT_GRAY,
                },
            },
        }
    end

    local OPDSItem = InputContainer:extend{
        entry = nil, cover_w = nil, cover_h = nil,
        item_w = nil, item_h = nil,
        show_parent = nil, menu = nil,
    }

    function OPDSItem:init()
        self.dimen = Geom:new{ w = self.item_w, h = self.item_h }
        self.ges_events = {
            TapSelect  = { GestureRange:new{ ges = "tap",  range = self.dimen } },
            HoldSelect = { GestureRange:new{ ges = "hold", range = self.dimen } },
        }
        local entry  = self.entry
        local text_w = self.item_w - self.cover_w - PAD * 3
        local text_h = self.item_h - PAD_V * 2
        local cover_inner = build_cover_widget(entry, self.cover_w, self.cover_h)
        self._zen_cover_widget = cover_inner
        local text_group = VGroup:new{ align = "left" }
        local title = entry.title or entry.text or ""
        local fs_title = opds_fontSize(18, 21, self.item_h)
        local fs_meta  = opds_fontSize(14, 18, self.item_h)
        local wtitle = TextBoxWidget:new{
            text = title, face = Font:getFace("cfont", fs_title),
            width = text_w, bold = true, alignment = "left",
            height = text_h, height_adjust = true, height_overflow_show_ellipsis = true,
        }
        table.insert(text_group, wtitle)
        -- Large library fonts: the title wins, metadata that no longer fits is dropped.
        local free_h = text_h - wtitle:getSize().h
        local function add_meta(widget)
            local h = Size.padding.tiny + widget:getSize().h
            if h > free_h then widget:free(); return end
            free_h = free_h - h
            table.insert(text_group, VSpan:new{ width = Size.padding.tiny })
            table.insert(text_group, widget)
        end
        if entry.author and entry.author ~= "" then
            add_meta(TextBoxWidget:new{
                text = entry.author, face = Font:getFace("cfont", fs_meta),
                width = text_w, alignment = "left",
            })
        end
        if entry.mandatory and tostring(entry.mandatory) ~= "" then
            add_meta(TextWidget:new{
                text = tostring(entry.mandatory), face = Font:getFace("cfont", library_font.scaleValue(12)),
                max_width = text_w, fgcolor = Blitbuffer.COLOR_DARK_GRAY,
            })
        end
        self[1] = FrameContainer:new{
            width = self.item_w, height = self.item_h,
            bordersize = 0, padding = 0,
            background = Blitbuffer.COLOR_WHITE,
            focusable = false,
            VGroup:new{
                align = "left",
                VSpan:new{ width = PAD_V },
                HGroup:new{
                    align = "top",
                    HSpan:new{ width = PAD },
                    CenterContainer:new{
                        dimen = Geom:new{ w = self.cover_w, h = self.cover_h },
                        cover_inner,
                    },
                    HSpan:new{ width = PAD },
                    TopContainer:new{
                        dimen = Geom:new{ w = text_w, h = text_h },
                        text_group,
                    },
                    HSpan:new{ width = PAD },
                },
                VSpan:new{ width = PAD_V },
            },
        }
    end

    -- InputContainer.paintTo (inherited from WidgetContainer) never stores x,y back;
    -- record them here so update() can use the real screen position.
    function OPDSItem:paintTo(bb, x, y)
        self._screen_x = x
        self._screen_y = y
        self._zen_cover_widget.color = cover_border_color(self.entry)
        InputContainer.paintTo(self, bb, x, y)
        local cover_dimen = self._zen_cover_widget.dimen
        local cover_x = cover_dimen and cover_dimen.x or x + PAD
        local cover_y = cover_dimen and cover_dimen.y or y + PAD_V
        dim_downloaded_cover(bb, self.entry, cover_x, cover_y,
            self.cover_w, self.cover_h)
        if rounded_corners_enabled() then
            paintCornerMasks(bb, cover_x, cover_y, self.cover_w, self.cover_h, _corner_radius)
            paintCornerBorderArcs(bb, cover_x, cover_y, self.cover_w, self.cover_h,
                _corner_radius, COVER_BORDER, cover_border_color(self.entry))
        end
        paint_download_badge(bb, self.entry, cover_x, cover_y, self.cover_w)
    end

    function OPDSItem:update()
        local x = self._screen_x or 0
        local y = self._screen_y or 0
        self:init()
        local dimen = Geom:new{ x = x, y = y, w = self.item_w, h = self.item_h }
        UIManager:setDirty(self.show_parent, function() return "ui", dimen end)
    end

    function OPDSItem:onFocus()
        set_focus_visual(self, true)
        return true
    end

    function OPDSItem:onUnfocus()
        set_focus_visual(self, false)
        return true
    end

    function OPDSItem:onTapSelect()
        if not self[1].dimen then return end
        self.menu:onMenuSelect(self.entry); return true
    end

    function OPDSItem:onHoldSelect()
        if not self[1].dimen then return end
        if self.is_root then
            self.menu:onMenuHold(self.entry)
        else
            self.menu:onMenuSelect(self.entry)
        end
        return true
    end

    -- Mosaic grid cell: portrait cover centered, optional title/author strip below.
    local OPDSMosaicItem = InputContainer:extend{
        entry = nil, cover_w = nil, cover_h = nil,
        cell_w = nil, cell_h = nil,
        show_parent = nil, menu = nil,
        strip_h = 0, show_title = false, show_author = false,
    }

    function OPDSMosaicItem:init()
        self.dimen = Geom:new{ w = self.cell_w, h = self.cell_h }
        self.ges_events = {
            TapSelect  = { GestureRange:new{ ges = "tap",  range = self.dimen } },
            HoldSelect = { GestureRange:new{ ges = "hold", range = self.dimen } },
        }
        local entry = self.entry
        local cover_area_h = self.cell_h - self.strip_h
        local cover_inner = build_cover_widget(entry, self.cover_w, self.cover_h)
        self._zen_cover_widget = cover_inner
        local inner
        if self.strip_h > 0 then
            local PAD_H       = Screen:scaleBySize(6)
            local text_w      = self.cell_w - 2 * PAD_H
            local strip_group = VGroup:new{ align = "center" }
            if self.show_title then
                table.insert(strip_group, TextWidget:new{
                    text = BD.auto(entry.title or entry.text or ""),
                    face = Font:getFace("cfont", STRIP_TITLE_FONT),
                    bold = true, padding = 0,
                    max_width = text_w, truncate_with_ellipsis = true,
                })
            end
            if self.show_author and entry.author and entry.author ~= "" then
                table.insert(strip_group, TextWidget:new{
                    text = BD.auto(entry.author),
                    face = Font:getFace("cfont", STRIP_AUTHOR_FONT),
                    bold = false, padding = 0,
                    max_width = text_w, truncate_with_ellipsis = true,
                })
            end
            inner = VGroup:new{ align = "center" }
            table.insert(inner, CenterContainer:new{
                dimen = Geom:new{ w = self.cell_w, h = cover_area_h },
                cover_inner,
            })
            table.insert(inner, CenterContainer:new{
                dimen = Geom:new{ w = self.cell_w, h = self.strip_h },
                strip_group,
            })
        else
            inner = CenterContainer:new{
                dimen = Geom:new{ w = self.cell_w, h = self.cell_h },
                cover_inner,
            }
        end
        self[1] = FrameContainer:new{
            width = self.cell_w, height = self.cell_h,
            bordersize = 0, padding = 0,
            background = Blitbuffer.COLOR_WHITE,
            focusable = false,
            inner,
        }
    end

    function OPDSMosaicItem:onFocus()
        set_focus_visual(self, true)
        return true
    end

    function OPDSMosaicItem:onUnfocus()
        set_focus_visual(self, false)
        return true
    end

    function OPDSMosaicItem:paintTo(bb, x, y)
        self._screen_x = x
        self._screen_y = y
        self._zen_cover_widget.color = cover_border_color(self.entry)
        InputContainer.paintTo(self, bb, x, y)
        local cover_area_h = self.cell_h - self.strip_h
        local cx = x + math.floor((self.cell_w - self.cover_w) / 2)
        local cy = y + math.floor((cover_area_h - self.cover_h) / 2)
        dim_downloaded_cover(bb, self.entry, cx, cy, self.cover_w, self.cover_h)
        if rounded_corners_enabled() then
            -- cover is centered in the cover area (above the strip)
            paintCornerMasks(bb, cx, cy, self.cover_w, self.cover_h, _corner_radius)
            paintCornerBorderArcs(bb, cx, cy, self.cover_w, self.cover_h,
                _corner_radius, COVER_BORDER, cover_border_color(self.entry))
        end
        paint_download_badge(bb, self.entry, cx, cy, self.cover_w)
    end

    function OPDSMosaicItem:update()
        local x = self._screen_x or 0
        local y = self._screen_y or 0
        self:init()
        local dimen = Geom:new{ x = x, y = y, w = self.cell_w, h = self.cell_h }
        UIManager:setDirty(self.show_parent, function() return "ui", dimen end)
    end

    function OPDSMosaicItem:onTapSelect()
        if not self[1].dimen then return end
        self.menu:onMenuSelect(self.entry); return true
    end

    function OPDSMosaicItem:onHoldSelect()
        if not self[1].dimen then return end
        self.menu:onMenuSelect(self.entry); return true
    end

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

    -- Cover-aware updateItems; supports mosaic grid and list layouts matched to library mode.
    -- The root catalog list (paths empty) always uses a fixed list with placeholder covers.
    -- ── Status bar ───────────────────────────────────────────────────────────

    local function status_row_builder()
        local plug = _plugin or rawget(_G, "__ZEN_UI_PLUGIN")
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
        if _dl_browser == self then _dl_browser = nil end
        if self._zen_halt then self._zen_halt(); self._zen_halt = nil end
        -- Owned by _cover_cache; free them here since image_disposable=false means widgets didn't.
        prune_cover_cache(nil, self.item_table)
        orig_onCloseWidget(self)
        UIManager:nextTick(function()
            local ReaderThemes = require("common/reader/themes")
            if ReaderThemes.isActiveInReader(rawget(_G, "__ZEN_UI_PLUGIN")) then
                ReaderThemes.refreshFull("all")
            else
                UIManager:setDirty("all", getFullRefreshMode())
            end
        end)
    end

    -- ── Navigation buttons ───────────────────────────────────────────────────

    local function activate_right_button(browser)
        local in_catalog = #browser.paths > 0
        if in_catalog and browser.search_url then
            browser:searchCatalog(browser.search_url)
        elseif browser.facet_groups then
            browser:showFacetMenu()
        else
            browser:showOPDSMenu()
        end
    end

    local function remove_widget(group, widget)
        if not widget then return end
        for i = #group, 1, -1 do
            if rawequal(group[i], widget) then
                table.remove(group, i)
                return
            end
        end
    end

    local function remove_header_from_focus(browser, buttons)
        if not (browser.layout and buttons) then return end
        local targets = {}
        for _i, button in ipairs(buttons) do
            if button then targets[button] = true end
        end
        for y = #browser.layout, 1, -1 do
            local row = browser.layout[y]
            for x = #row, 1, -1 do
                if targets[row[x]] then table.remove(row, x) end
            end
            if #row == 0 then
                table.remove(browser.layout, y)
                if browser.selected and y < browser.selected.y then
                    browser.selected.y = browser.selected.y - 1
                end
            end
        end
    end

    local function merge_header_into_focus(browser)
        local buttons = browser._zen_opds_header_buttons
        if not (browser.layout and buttons and #buttons > 0) then return end
        table.insert(browser.layout, 1, buttons)
        if browser.selected then browser.selected.y = browser.selected.y + 1 end
    end

    local function make_header_button(browser, file, callback, focus_id, values)
        values = values or {}
        local button = ZenIconButton:new{
            file = file,
            width = values.width,
            height = values.height,
            padding = values.padding,
            padding_bottom = 0,
            overlap_align = values.overlap_align,
            overlap_offset = values.overlap_offset,
            allow_flash = true,
            show_parent = browser.show_parent or browser,
            callback = callback,
        }
        button._zen_opds_focus_id = focus_id
        return button
    end

    local install_header_buttons
    local orig_mergeTitleBarIntoLayout = OPDSBrowser.mergeTitleBarIntoLayout
    function OPDSBrowser:mergeTitleBarIntoLayout()
        if not self._zen_opds_header_buttons then
            return orig_mergeTitleBarIntoLayout(self)
        end
        if self.title_bar and self.title_bar.left_button ~= self._zen_opds_header_buttons[1] then
            return install_header_buttons(self)
        end
        merge_header_into_focus(self)
    end

    install_header_buttons = function(browser)
        local title_bar = browser.title_bar
        if not title_bar then return end

        local old_buttons = browser._zen_opds_header_buttons or {}
        old_buttons[#old_buttons + 1] = title_bar.left_button
        old_buttons[#old_buttons + 1] = title_bar.right_button
        remove_header_from_focus(browser, old_buttons)

        local old_left = title_bar.left_button
        local old_right = title_bar.right_button
        local icon_size = (old_right and old_right.width) or (old_left and old_left.width)
        local padding = title_bar.button_padding or (old_right and old_right.padding) or 0
        if not icon_size then return end
        local slot_width = icon_size + 2 * padding

        if not title_bar._zen_opds_title_h_padding then
            title_bar._zen_opds_title_h_padding = title_bar.title_h_padding
        end
        local in_catalog = #browser.paths > 0
        title_bar.title_h_padding = title_bar._zen_opds_title_h_padding + slot_width * (in_catalog and 2 or 1)
        -- TitleBar expects stock names; the visible ZenIconButtons use absolute files.
        title_bar.left_icon = "chevron.left"
        title_bar.left_icon_tap_callback = function() return browser:onLeftButtonTap() end
        title_bar.left_icon_allow_flash = true
        title_bar.right_icon = "close"
        title_bar.right_icon_tap_callback = function() return browser:onCloseAllMenus() end
        title_bar.right_icon_allow_flash = true
        title_bar:clear()
        title_bar:init()

        local generated_left = title_bar.left_button
        local generated_right = title_bar.right_button
        remove_widget(title_bar, generated_left)
        remove_widget(title_bar, generated_right)

        local back_button = make_header_button(
            browser, header_icon_paths.back,
            function() return browser:onLeftButtonTap() end,
            "back", { width = icon_size, height = icon_size, padding = padding, overlap_align = "left" }
        )
        local action_is_search = in_catalog and browser.search_url ~= nil
        local refresh_button = in_catalog and make_header_button(
            browser, header_icon_paths.refresh,
            function() return browser:refreshCatalog() end,
            "refresh", {
                width = icon_size, height = icon_size, padding = padding,
                overlap_offset = { title_bar.width - 3 * slot_width, 0 },
            }
        ) or nil
        local action_button = make_header_button(
            browser, action_is_search and header_icon_paths.search or header_icon_paths.menu,
            function() return activate_right_button(browser) end,
            action_is_search and "search" or "menu", {
                width = icon_size,
                height = icon_size,
                padding = padding,
                overlap_offset = { title_bar.width - 2 * slot_width, 0 },
            }
        )
        local close_button = make_header_button(
            browser, header_icon_paths.close,
            function() return browser:onCloseAllMenus() end,
            "close", { width = icon_size, height = icon_size, padding = padding, overlap_align = "right" }
        )

        if generated_left and type(generated_left.free) == "function" then generated_left:free() end
        if generated_right and type(generated_right.free) == "function" then generated_right:free() end
        title_bar.left_button = back_button
        title_bar.right_button = close_button
        title_bar._zen_opds_action_button = action_button
        -- Header control fields read by menu_top_swipe's tap guard.
        title_bar.back_button, title_bar.search_button = back_button, refresh_button or nil
        title_bar.action_button, title_bar.close_button = action_button, close_button
        table.insert(title_bar, back_button)
        if refresh_button then table.insert(title_bar, refresh_button) end
        table.insert(title_bar, action_button)
        table.insert(title_bar, close_button)
        browser._zen_opds_header_buttons = { back_button, action_button, close_button }
        if refresh_button then table.insert(browser._zen_opds_header_buttons, 2, refresh_button) end
        merge_header_into_focus(browser)
    end

    local function fix_buttons(browser)
        browser._zen_opds_browser = true
        browser.onLeftButtonTap = function()
            if #browser.paths > 0 then
                browser:onReturn()
            elseif browser.close_callback then
                -- Stock close_callback may reference opds_browser (nil in some versions).
                local ok = pcall(browser.close_callback)
                if not ok then UIManager:close(browser) end
            else
                UIManager:close(browser)
            end
        end
        install_header_buttons(browser)

        if Device:hasKeys() then
            browser.key_events = browser.key_events or {}
            -- Stock Menu binds the physical Menu key to LeftButtonTap.  ZenOS
            -- keeps navigation on Back and routes Menu to the header action.
            browser.key_events.LeftButtonTap = {
                { "Menu" },
                event = "ZenOPDSMenu",
            }
            browser.key_events.ZenOPDSMenu = {
                { "Menu" },
                event = "ZenOPDSMenu",
            }
            -- Physical Home button: close the OPDS browser entirely (regardless
            -- of catalog depth) and return to the default navbar tab underneath.
            browser.key_events.Home = { { "Home" } }
        end
    end

    function OPDSBrowser:onZenOPDSMenu()
        activate_right_button(self)
        return true
    end

    function OPDSBrowser:onHome()
        if self.close_callback then
            local ok = pcall(self.close_callback)
            if not ok then UIManager:close(self) end
        else
            UIManager:close(self)
        end
        local open_default = State.navbar_open_default_tab
        if type(open_default) == "function" then
            open_default()
        end
        return true
    end

    local load_default_catalog
    local orig_init = OPDSBrowser.init
    function OPDSBrowser:init()
        self._zen_opds_closed = nil
        self._zen_prefetched_feed = nil
        _dl_browser = self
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

    -- Anchor menus to the action button immediately left of Close.
    function OPDSBrowser:showOPDSMenu()
        local ButtonDialog = require("ui/widget/buttondialog")
        local dialog
        dialog = ButtonDialog:new{
            buttons = apply_button_font({
                {{ text = _("Add catalog"), align = "left",
                    callback = function()
                        UIManager:close(dialog); self:addEditCatalog()
                    end }},
                {},
                {{ text = _("Sync all catalogs"), align = "left",
                    callback = function()
                        UIManager:close(dialog)
                        self:runWhenConnected(function()
                            self.sync_force = false; self:checkSyncDownload()
                        end)
                    end }},
                {{ text = _("Force sync all catalogs"), align = "left",
                    callback = function()
                        UIManager:close(dialog)
                        self:runWhenConnected(function()
                            self.sync_force = true; self:checkSyncDownload()
                        end)
                    end }},
                {{ text = _("Set max number of files to sync"), align = "left",
                    callback = function() self:setMaxSyncDownload() end }},
                {{ text = _("Set sync folder"), align = "left",
                    callback = function() self:setSyncDir() end }},
                {{ text = _("Set file types to sync"), align = "left",
                    callback = function() self:setSyncFiletypes() end }},
            }),
            shrink_unneeded_width = true,
            anchor = function()
                return self.title_bar._zen_opds_action_button.image.dimen
            end,
        }
        UIManager:show(dialog)
    end

    function OPDSBrowser:showFacetMenu()
        local ButtonDialog = require("ui/widget/buttondialog")
        local ffiUtil      = require("ffi/util")
        local url_mod      = require("socket.url")
        local T            = ffiUtil.template
        local buttons      = {}
        local dialog
        local catalog_url  = self.paths[#self.paths].url

        table.insert(buttons, {{
            text = icons.add .. " " .. _("Add catalog"), align = "left",
            callback = function()
                UIManager:close(dialog); self:addSubCatalog(catalog_url)
            end,
        }})
        table.insert(buttons, {})

        if self.search_url then
            table.insert(buttons, {{
                text = icons.search .. " " .. _("Search"), align = "left",
                callback = function()
                    UIManager:close(dialog); self:searchCatalog(self.search_url)
                end,
            }})
            table.insert(buttons, {})
        end

        if self.facet_groups then
            for group_name, facets in ffiUtil.orderedPairs(self.facet_groups) do
                table.insert(buttons, {
                    { text = icons.filter .. " " .. group_name, enabled = false, align = "left" }
                })
                for __, link in ipairs(facets) do
                    local facet_text = link.title
                    if link["thr:count"] then
                        facet_text = T(_("%1 (%2)"), facet_text, link["thr:count"])
                    end
                    if link["opds:activeFacet"] == "true" then
                        facet_text = icons.check .. " " .. facet_text
                    end
                    table.insert(buttons, {{
                        text = facet_text, align = "left",
                        callback = function()
                            UIManager:close(dialog)
                            self:updateCatalog(url_mod.absolute(catalog_url, link.href))
                        end,
                    }})
                end
                table.insert(buttons, {})
            end
        end

        dialog = ButtonDialog:new{
            buttons = apply_button_font(buttons),
            shrink_unneeded_width = true,
            anchor = function()
                return self.title_bar._zen_opds_action_button.image.dimen
            end,
        }
        UIManager:show(dialog)
    end

    -- Hold on a root-list catalog entry: vertical single-column menu.
    -- Keep the default URL in sync when a server's URL is changed via Edit.
    local orig_editCatalogFromInput = OPDSBrowser.editCatalogFromInput
    function OPDSBrowser:editCatalogFromInput(fields, item, no_refresh)
        local old_url = item and item.url
        orig_editCatalogFromInput(self, fields, item, no_refresh)
        if old_url then
            local saved_default = get_opds_default_url()
            if saved_default == old_url then
                local new_url = fields[2]:match("^%a+://") and fields[2] or "http://" .. fields[2]
                set_opds_default_url(new_url)
            end
        end
    end

    function OPDSBrowser:onMenuHold(item)
        if #self.paths > 0 or item.idx == 1 then return true end
        local ButtonDialog   = require("ui/widget/buttondialog")
        local ConfirmBox     = require("ui/widget/confirmbox")
        local LeftContainer  = require("ui/widget/container/leftcontainer")
        local default_url    = get_opds_default_url()
        local is_default     = default_url == item.url

        -- Build the same cover+title header as showDownloads.
        local border      = CoverUtils.BORDER_SIZE
        local gap         = Screen:scaleBySize(8)
        local dlg_w       = math.floor(math.min(Screen:getWidth(), Screen:getHeight()) * 0.9)
        local avail_w     = dlg_w - 2 * (Size.border.window + Size.padding.button)
                                  - 2 * (Size.padding.default + Size.margin.default)
        local cover_h     = Screen:scaleBySize(120)
        local cover_w     = math.floor(cover_h * 2 / 3)
        local text_w      = math.max(avail_w - cover_w - 2 * border - gap, Screen:scaleBySize(60))
        local framed_h    = cover_h
        local CoverPlaceholder = InputContainer:extend{}
        function CoverPlaceholder:init()
            self.dimen = Geom:new{ w = cover_w, h = cover_h }
            self[1] = FrameContainer:new{
                bordersize = 0, padding = 0,
                LineWidget:new{
                    dimen = Geom:new{ w = cover_w, h = cover_h },
                    background = Blitbuffer.COLOR_LIGHT_GRAY,
                },
            }
        end
        function CoverPlaceholder:paintTo(bb, x, y)
            InputContainer.paintTo(self, bb, x, y)
            if not rounded_corners_enabled() then return end
            paintCornerMasks(bb, x, y, cover_w, cover_h, _corner_radius)
            paintCornerBorderArcs(bb, x, y, cover_w, cover_h,
                _corner_radius, border, Blitbuffer.COLOR_BLACK)
        end
        local framed_cover = CoverPlaceholder:new{}
        local vstack = VGroup:new{ align = "left" }
        table.insert(vstack, TextWidget:new{
            text = item.text or "", face = Font:getFace("cfont", 20),
            bold = true, max_width = text_w,
        })
        if item.mandatory and tostring(item.mandatory) ~= "" then
            table.insert(vstack, VSpan:new{ width = Screen:scaleBySize(3) })
            table.insert(vstack, TextWidget:new{
                text = tostring(item.mandatory), face = Font:getFace("cfont", 14),
                fgcolor = Blitbuffer.COLOR_DARK_GRAY, max_width = text_w,
            })
        end
        local header = LeftContainer:new{
            dimen = Geom:new{ w = avail_w, h = framed_h },
            HGroup:new{
                align = "center",
                framed_cover,
                HSpan:new{ width = gap },
                vstack,
            },
        }

        local dialog
        dialog = ButtonDialog:new{
            _added_widgets = { header },
            buttons = apply_button_font({
                {{ text = icons.sync .. "  " .. _("Sync"), align = "left",
                    callback = function()
                        UIManager:close(dialog)
                        self:runWhenConnected(function()
                            self.sync_force = false
                            self:checkSyncDownload(item.idx)
                        end)
                    end }},
                {{ text = icons.sync .. "  " .. _("Force sync"), align = "left",
                    callback = function()
                        UIManager:close(dialog)
                        self:runWhenConnected(function()
                            self.sync_force = true
                            self:checkSyncDownload(item.idx)
                        end)
                    end }},
                {},
                {{ text = is_default
                            and (icons.fav_remove .. "  " .. _("Remove default"))
                            or  (icons.fav_add .. "  " .. _("Set as default")),
                    align = "left",
                    callback = function()
                        UIManager:close(dialog)
                        if is_default then
                            set_opds_default_url()
                        else
                            set_opds_default_url(item.url)
                        end
                    end }},
                {},
                {{ text = icons.edit .. "  " .. _("Edit"), align = "left",
                    callback = function()
                        UIManager:close(dialog)
                        self:addEditCatalog(item)
                    end }},
                {},
                {{ text = icons.delete .. "  " .. _("Delete"), align = "left",
                    callback = function()
                        UIManager:show(ConfirmBox:new{
                            text     = _("Delete OPDS catalog?"),
                            ok_text  = _("Delete"),
                            ok_callback = function()
                                UIManager:close(dialog)
                                self:deleteCatalog(item)
                            end,
                        })
                    end }},
            }),
        }
        UIManager:show(dialog)
        return true
    end

    -- Custom search dialog matching library search.lua style.
    function OPDSBrowser:searchCatalog(item_url)
        local InputDialog  = require("ui/widget/inputdialog")
        local util         = require("util")
        local catalog_name = self.catalog_title or self.root_catalog_title or ""
        local browser      = self
        local dialog
        local function _doSearch()
            local search_str = util.urlEncode(dialog:getInputText())
            if search_str == "" then return end
            UIManager:close(dialog)
            browser.catalog_title = _("Search results")
            local search_url = item_url:gsub("%%s", function() return search_str end)
            browser:updateCatalog(search_url)
        end
        local orig_onTap = InputDialog.onTap
        dialog = InputDialog:new{
            title                       = _("Search") .. (catalog_name ~= "" and " " .. catalog_name or ""),
            input_hint                  = _("Alexandre Dumas"),
            buttons = {{
                {
                    text             = icons.search .. " " .. _("Search"),
                    is_enter_default = true,
                    callback         = _doSearch,
                },
            }},
        }
        ZenModalClose.installDialog(dialog, function() UIManager:close(dialog) end)
        -- Close keyboard + dialog on outside tap (mirrors library search).
        function dialog:onTap(arg, ges)
            if self.deny_keyboard_hiding then return end
            if self:isKeyboardVisible() then
                local kb = self._input_widget and self._input_widget.keyboard
                if kb and kb.dimen and ges.pos:notIntersectWith(kb.dimen)
                        and ges.pos:notIntersectWith(self.dialog_frame.dimen) then
                    self:onCloseKeyboard()
                    UIManager:close(self)
                    return true
                end
                return orig_onTap(self, arg, ges)
            else
                if ges.pos:notIntersectWith(self.dialog_frame.dimen) then
                    UIManager:close(self)
                    return true
                end
            end
        end
        UIManager:show(dialog)
        dialog:onShowKeyboard()
    end

    function OPDSBrowser:getCurrentDownloadDir()
        if self.sync then return self.settings.sync_dir end
        return G_reader_settings:readSetting("download_dir")
            or G_reader_settings:readSetting("lastdir")
            or require("device").home_dir
            or "/"
    end

    -- Left-aligned context-style download dialog with cover/title/author header.
    function OPDSBrowser:showDownloads(item)
        local acquisitions = item.acquisitions
        local filename, download_identity = self:getFileName(item)

        local ButtonDialog   = require("ui/widget/buttondialog")
        local ConfirmBox     = require("ui/widget/confirmbox")
        local LeftContainer  = require("ui/widget/container/leftcontainer")
        local Notification   = require("ui/widget/notification")
        local OPDSPSE        = require("opdspse")
        local TextViewer     = require("ui/widget/textviewer")
        local url_mod        = require("socket.url")
        local util           = require("util")

        local current_dir = self:getCurrentDownloadDir()

        -- Header geometry: exact inner-content width formula matching context_menu.lua.
        local border  = CoverUtils.BORDER_SIZE
        local gap     = Screen:scaleBySize(8)
        local dlg_w   = math.floor(math.min(Screen:getWidth(), Screen:getHeight()) * 0.9)
        local avail_w = dlg_w - 2 * (Size.border.window + Size.padding.button)
                               - 2 * (Size.padding.default + Size.margin.default)
        local cover_h        = Screen:scaleBySize(120)
        local cover_w        = math.floor(cover_h * 2 / 3)
        local framed_cover_w = cover_w + 2 * border
        local text_w         = math.max(avail_w - framed_cover_w - gap, Screen:scaleBySize(60))
        local framed_h       = cover_h + 2 * border

        local cover_inner
        if item.cover_bb then
            cover_inner = ImageWidget:new{
                image = item.cover_bb, width = cover_w, height = cover_h,
                image_disposable = false,
            }
        else
            cover_inner = LineWidget:new{
                dimen = Geom:new{ w = cover_w, h = cover_h },
                background = Blitbuffer.COLOR_LIGHT_GRAY,
            }
        end
        local framed_cover = FrameContainer:new{
            bordersize = border, padding = 0,
            cover_inner,
        }
        function framed_cover:paintTo(bb, x, y)
            FrameContainer.paintTo(self, bb, x, y)
            if not rounded_corners_enabled() then return end
            local w, h = self.dimen.w, self.dimen.h
            paintCornerMasks(bb, x, y, w, h, _corner_radius)
            paintCornerBorderArcs(bb, x, y, w, h,
                _corner_radius, border, Blitbuffer.COLOR_BLACK)
        end

        -- Text stack: sizes/spacing match context_menu.lua (cfont 20/17/14).
        local vstack = VGroup:new{ align = "left" }
        table.insert(vstack, TextWidget:new{
            text = item.title or item.text or "", face = Font:getFace("cfont", 20),
            bold = true, max_width = text_w,
        })
        local author = item.author
        if type(author) == "table" then
            author = (author.name or (author[1] and author[1].name)) or nil
        end
        if author and author ~= "" then
            table.insert(vstack, VSpan:new{ width = Screen:scaleBySize(2) })
            table.insert(vstack, TextWidget:new{
                text = author, face = Font:getFace("cfont", 17),
                max_width = text_w,
            })
        end
        local mandatory = item.mandatory and tostring(item.mandatory) or nil
        if mandatory and mandatory ~= "" then
            table.insert(vstack, VSpan:new{ width = Screen:scaleBySize(3) })
            table.insert(vstack, TextWidget:new{
                text = mandatory, face = Font:getFace("cfont", 14),
                fgcolor = Blitbuffer.COLOR_DARK_GRAY, max_width = text_w,
            })
        end

        local header = LeftContainer:new{
            dimen = Geom:new{ w = avail_w, h = framed_h },
            HGroup:new{
                align = "center",
                framed_cover,
                HSpan:new{ width = gap },
                vstack,
            },
        }

        local buttons = {}
        local identity = download_identity or filename
        local pending = identity and _dl_pending[identity]
        local local_file = not pending and item._zen_opds_downloaded and downloaded_file(self, item)
        if local_file then
            table.insert(buttons, {{ text = icons.reading .. "  " .. _("Read now"), align = "left", bold = true,
                callback = function()
                    UIManager:close(self.download_dialog)
                    local mgr = self._manager
                    if mgr then mgr.last_downloaded_file = nil end
                    if not (self.close_callback and pcall(self.close_callback)) then
                        UIManager:close(self)
                    end
                    local ui = mgr and mgr.ui
                    if ui then
                        if ui.document then
                            ui:switchDocument(local_file)
                        else
                            ui:openFile(local_file)
                        end
                    end
                end,
            }})
        end

        local function enqueue(path, href)
            queue_download{
                browser = self, identity = identity or path, path = path, url = href,
                username = self.root_catalog_username, password = self.root_catalog_password,
                title = item.title or item.text,
            }
        end

        for _i, acq in ipairs(acquisitions) do
            if acq.count then
                local a = acq
                table.insert(buttons, {{ text = icons.page_browser .. "  " .. _("Page stream"), align = "left", bold = true,
                    callback = function()
                        UIManager:close(self.download_dialog)
                        OPDSPSE:streamPages(a.href, a.count, false,
                            self.root_catalog_username, self.root_catalog_password)
                    end,
                }})
                table.insert(buttons, {{ text = icons.skip_forward .. "  " .. _("Stream from page"), align = "left", bold = true,
                    callback = function()
                        UIManager:close(self.download_dialog)
                        OPDSPSE:streamPages(a.href, a.count, true,
                            self.root_catalog_username, self.root_catalog_password)
                    end,
                }})
                if acq.last_read then
                    table.insert(buttons, {{ text = icons.history .. "  " .. _("Resume from page") .. " " .. acq.last_read, align = "left", bold = true,
                        callback = function()
                            UIManager:close(self.download_dialog)
                            OPDSPSE:streamPages(a.href, a.count, false,
                                self.root_catalog_username, self.root_catalog_password, a.last_read)
                        end,
                    }})
                end
            elseif acq.type ~= "borrow" then
                local filetype = OPDSBrowser.getFiletype(acq)
                if filetype then
                    local a  = acq
                    local fn = filename
                    table.insert(buttons, {{ text = icons.download .. "  " .. _( "Download") .. " " .. url_mod.unescape(a.title or string.upper(filetype)), align = "left", bold = true,
                        enabled = not pending,
                        callback = function()
                            UIManager:close(self.download_dialog)
                            self:runWhenConnected(function()
                                local p = self:getLocalDownloadPath(fn, filetype, a.href)
                                if not lfs.attributes(p) then return enqueue(p, a.href) end
                                UIManager:show(ConfirmBox:new{
                                    text = FFIUtil.template(_("The file %1 already exists. Do you want to overwrite it?"),
                                        BD.filepath(p)),
                                    ok_text = _("Overwrite"),
                                    ok_callback = function() enqueue(p, a.href) end,
                                })
                            end)
                        end,
                        hold_callback = function()
                            UIManager:close(self.download_dialog)
                            local p = self:getLocalDownloadPath(fn, filetype, a.href)
                            table.insert(self.downloads, {
                                file     = p, url = a.href,
                                info     = type(item.content) == "string"
                                           and util.htmlToPlainTextIfHtml(item.content) or "",
                                catalog  = self.root_catalog_title,
                                username = self.root_catalog_username,
                                password = self.root_catalog_password,
                            })
                            self._manager.updated = true
                            Notification:notify(_("Book added to download list"),
                                Notification.SOURCE_OTHER)
                        end,
                    }})
                end
            end
        end

        if type(item.content) == "string" then
            local content_ref = item.content
            local title_ref   = item.title or item.text
            table.insert(buttons, {{ text = icons.details .. "  " .. _("Description"), align = "left", bold = true,
                callback = function()
                    UIManager:show(TextViewer:new{
                        title = title_ref, title_multilines = true,
                        text  = util.htmlToPlainTextIfHtml(content_ref),
                        text_type = "book_info",
                    })
                end,
            }})
        end

        local item_ref = item
        table.insert(buttons, {{ text = icons.folder_open .. "  " .. _("Change folder"), align = "left", bold = true,
            callback = function()
                UIManager:close(self.download_dialog)
                require("ui/downloadmgr"):new{
                    onConfirm = function(path)
                        G_reader_settings:saveSetting("download_dir", path)
                        self:showDownloads(item_ref)
                    end,
                }:chooseDir(current_dir)
            end,
        }})

        self.download_dialog = ButtonDialog:new{
            _added_widgets = { header },
            buttons        = apply_button_font(buttons),
        }
        UIManager:show(self.download_dialog)
    end
end

return apply_opds
