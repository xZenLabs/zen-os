-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Metadata editor part: provider cover downloads, previews and applying a chosen edition.
return function(ctx)
    local ffiUtil = require("ffi/util")
    local lfs = require("libs/libkoreader-lfs")
    local UIManager = require("ui/uimanager")
    local _ = require("gettext")
    local trim = require("common/core/utils").trim
    local logger, providers_by_id, edition_summary = ctx.logger, ctx.providers_by_id, ctx.edition_summary
    local run_metadata_request, show_metadata_error = ctx.run_metadata_request, ctx.show_metadata_error

    local cover_download_serial = 0

    local function usable_cover(path)
        local RenderImage = require("ui/renderimage")
        local ok_cover, cover = pcall(RenderImage.renderImageFile,
            RenderImage, path, false, 32, 48)
        if cover and type(cover.free) == "function" then pcall(cover.free, cover) end
        return ok_cover and cover ~= nil
    end

    local function normalized_downloaded_cover(path)
        local file = io.open(path, "rb")
        if not file then return nil end
        local header = file:read(12) or ""
        file:close()
        local suffix
        if header:sub(1, 2) == "\255\216" then
            suffix = "jpg"
        elseif header:sub(1, 4) == "\137PNG" then
            suffix = "png"
        elseif header:sub(1, 4) == "GIF8" then
            suffix = "gif"
        elseif header:sub(1, 4) == "RIFF" and header:sub(9, 12) == "WEBP" then
            suffix = "webp"
        end
        if not suffix then return nil end
        local normalized = path:gsub("%.[^./]+$", "") .. "." .. suffix
        if normalized ~= path then
            os.remove(normalized)
            if not os.rename(path, normalized) then return nil end
        end
        if usable_cover(normalized) then return normalized end
        os.remove(normalized)
        return nil
    end

    local function next_cover_destination()
        local cache_dir = require("datastorage"):getDataDir() .. "/cache"
        lfs.mkdir(cache_dir)
        cover_download_serial = cover_download_serial + 1
        return ffiUtil.joinPath(cache_dir,
            "zen-metadata-cover-" .. cover_download_serial .. ".img")
    end

    local function stage_provider_cover(editor, edition, path)
        local original = path
        edition._cover_path = nil
        path = normalized_downloaded_cover(original)
        if not path then
            os.remove(original)
            editor:showError(_("The cover image could not be saved."))
            return
        end
        editor:setPendingCover(path, true, edition._provider or "hardcover")
        if type(editor._refreshCoverPicker) == "function" then
            editor._refreshCoverPicker()
        end
        logger.dbg("Metadata cover staged provider=", tostring(edition._provider),
            " edition_id=", tostring(edition.id))
    end

    local function download_provider_cover(editor, edition, show_missing_error)
        if trim(edition.image_url) == "" then
            if show_missing_error then show_metadata_error({ kind = "no_match" }) end
            return
        end
        local provider = providers_by_id[edition._provider]
        if not provider then
            show_metadata_error({ kind = "malformed" })
            return
        end
        if edition._cover_path then
            if trim(edition.preview_image_url) == ""
                    or edition.preview_image_url == edition.image_url then
                stage_provider_cover(editor, edition, edition._cover_path)
                return
            end
            os.remove(edition._cover_path)
            edition._cover_path = nil
        end
        local destination = next_cover_destination()
        run_metadata_request(_("Downloading cover…"), function()
            return require(provider.module).downloadCover(edition.image_url, destination)
        end, function(path)
            stage_provider_cover(editor, edition, path)
        end)
    end

    local function apply_provider_selection(editor, work, edition, cover_only, only_key)
        if cover_only then
            download_provider_cover(editor, edition, true)
            return
        end
        local provider = providers_by_id[work._provider]
        if not provider then
            show_metadata_error({ kind = "malformed" })
            return
        end
        local Client = require(provider.module)
        local metadata, err = Client.draft(work, edition)
        if not metadata then
            show_metadata_error(err)
            return
        end
        local retained = editor:applyHardcover(metadata, edition_summary(edition),
            provider.id, provider.label, only_key)
        logger.dbg("Metadata staged provider=", provider.id, " work_id=", tostring(work.id),
            " edition_id=", tostring(edition.id), " retained=", tostring(retained))
        if not only_key and trim(edition.image_url) ~= ""
                and editor:getPendingCoverSource() ~= "manual" then
            UIManager:nextTick(function()
                download_provider_cover(editor, edition, false)
            end)
        end
    end

    local function cover_editions(editions)
        local result = {}
        for _i, edition in ipairs(editions) do
            if trim(edition.image_url) ~= "" then result[#result + 1] = edition end
        end
        return result
    end

    local function cleanup_cover_previews(entries, keep)
        for _i, entry in ipairs(entries) do
            local path = entry._cover_path
            if path and path ~= keep then os.remove(path) end
            if path ~= keep then entry._cover_path = nil end
        end
    end

    local function prepare_cover_previews(entries, callback, trap_widget)
        local downloads = {}
        for index, entry in ipairs(entries) do
            local provider = providers_by_id[entry._provider]
            local url = trim(entry.preview_image_url) ~= ""
                and entry.preview_image_url or entry.image_url
            if provider and trim(url) ~= "" then
                downloads[#downloads + 1] = {
                    index = index,
                    url = url,
                    destination = next_cover_destination(),
                    module = provider.module,
                }
            end
        end
        if #downloads == 0 then
            callback(entries)
            return
        end
        local function fetch_previews()
            local completed = {}
            for _i, download in ipairs(downloads) do
                local path = require(download.module)
                    .downloadCover(download.url, download.destination)
                if path then
                    completed[#completed + 1] = {
                        index = download.index,
                        path = path,
                    }
                end
            end
            return completed
        end
        local function finish(completed)
            for _i, download in ipairs(completed) do
                local entry = entries[download.index]
                local path = normalized_downloaded_cover(download.path)
                if entry and path then
                    entry._cover_path = path
                else
                    os.remove(download.path)
                end
            end
            callback(entries)
        end
        if trap_widget then
            local completed, result = require("ui/trapper")
                :dismissableRunInSubprocess(fetch_previews, trap_widget)
            trap_widget.dismiss_callback = nil
            if completed and result then
                finish(result)
            else
                for _i, download in ipairs(downloads) do
                    os.remove(download.destination)
                end
            end
            return
        end
        run_metadata_request(_("Searching metadata…"), fetch_previews, finish)
    end

    ctx.usable_cover, ctx.cover_editions = usable_cover, cover_editions
    ctx.apply_provider_selection = apply_provider_selection
    ctx.cleanup_cover_previews, ctx.prepare_cover_previews = cleanup_cover_previews, prepare_cover_previews
end
