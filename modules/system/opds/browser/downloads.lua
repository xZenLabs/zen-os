-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- What is downloaded already, and the background download queue.
return function(ctx)
    local _ = require("gettext")
    local FFIUtil         = require("ffi/util")
    local UIManager       = require("ui/uimanager")
    local lfs             = require("libs/libkoreader-lfs")
    local OPDSBrowser, _plugin, collect_process = ctx.OPDSBrowser, ctx.plugin, ctx.collect_process
    local get_opds_config, logger = ctx.get_opds_config, ctx.logger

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
        local plug = _plugin
        if plug and type(plug.saveConfig) == "function" then plug:saveConfig() end
    end

    local function library_filenames(browser)
        if browser._zen_opds_library_filenames then
            return browser._zen_opds_library_filenames
        end
        local filenames = {}
        browser._zen_opds_library_filenames = filenames
        for _i, path in ipairs(require("common/books/tbr_index").getInventoryPaths()) do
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
    local _dl_running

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
        local browser = ctx.download_browser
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

    ctx.dl_pending = _dl_pending
    ctx.tag_downloaded_items = tag_downloaded_items
    ctx.downloaded_file = downloaded_file
    ctx.queue_download = queue_download
end
