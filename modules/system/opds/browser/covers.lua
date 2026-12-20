-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Covers in the list: a decoded cache for the visible pages and one background fetch at a time.
return function(ctx)
    local ffi             = require("ffi")
    local FFIUtil         = require("ffi/util")
    local NetworkMgr      = require("ui/network/manager")
    local UIManager       = require("ui/uimanager")
    local OPDSParser      = require("opdsparser")
    local CoverCache      = require("modules/system/opds/cover_cache")
    local OPDSBrowser, logger = ctx.OPDSBrowser, ctx.logger

    -- Decoded covers stay limited to the visible and next pages; source bytes persist on disk.
    local _cover_cache = {}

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

    ctx.cover_cache = _cover_cache
    ctx.cover_credentials = cover_credentials
    ctx.prune_cover_cache = prune_cover_cache
    ctx.cached_cover = cached_cover
    ctx.parse_feed_body = parse_feed_body
    ctx.warm_next_page = warm_next_page
    ctx.fetch_bytes = fetch_bytes
    ctx.collect_process = collect_process
    ctx.start_cover_queue = start_cover_queue
end
