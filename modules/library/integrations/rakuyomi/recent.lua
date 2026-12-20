-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Rakuyomi part: recently read series, their Home books and resuming them.
return function(M, ctx)
    local get_zen_config, find_recent_series = ctx.get_zen_config, ctx.find_recent_series
    local live_plugin, loaded_plugin = ctx.live_plugin, ctx.loaded_plugin
    local manga_source_tabs = ctx.manga_source_tabs
    local P = {}

    local function recent_series(config)
        if not config then return {} end
        config.rakuyomi = config.rakuyomi or {}
        if not config.rakuyomi.recent_series then
            local previous = config.rakuyomi.last_read_series
            config.rakuyomi.recent_series = previous and { previous } or {}
            config.rakuyomi.last_read_series = nil
        end
        return config.rakuyomi.recent_series
    end

    local RECENT_SERIES_MAX = 50

    local function remember_recent_series(manga, chapter, file, timestamp)
        if type(manga) ~= "table" or type(manga.source) ~= "table"
                or type(manga.source.id) ~= "string" or type(manga.id) ~= "string"
                or type(file) ~= "string" then return end
        local config = get_zen_config()
        if not config then return end
        local series = recent_series(config)
        local previous_metadata
        for index, previous in ipairs(series) do
            if previous.manga.id == manga.id and previous.manga.source.id == manga.source.id then
                if not manga.title or manga.title == "" then manga = previous.manga end
                previous_metadata = previous.metadata
                table.remove(series, index)
                break
            end
        end
        local recent = {
            manga = manga,
            chapter = {
                id = chapter.id, title = chapter.title,
                chapter_num = chapter.chapter_num, volume_num = chapter.volume_num,
            },
            file = file,
            time = timestamp,
            cover_path = M.getSeriesCoverPath(file),
            metadata = previous_metadata,
        }
        table.insert(series, 1, recent)
        -- Bounded: the whole list is rewritten with every config save.
        for index = #series, RECENT_SERIES_MAX + 1, -1 do series[index] = nil end
        return recent
    end

    function P.getRecentSeries(history)
        local config = get_zen_config()
        local series = recent_series(config)
        local by_source, by_file = {}, {}
        for _i, recent in ipairs(series) do
            local source = recent.manga.source.id
            by_source[source] = by_source[source] or {}
            by_source[source][recent.manga.id] = recent
            by_file[recent.file] = recent
        end
        local changed = false
        local ok_shared, Shared = pcall(require, "RakuyomiShared")
        for _i, entry in ipairs(history or {}) do
            local file = entry.file
            local existing = by_file[file]
            if existing then
                local timestamp = math.max(existing.time, entry.time or 0)
                if timestamp ~= existing.time then changed = true; existing.time = timestamp end
            elseif type(file) == "string" and file:lower():sub(-4) == ".cbz" and M.isChapterFile(file) then
                local origin = ok_shared and type(Shared) == "table"
                    and type(Shared.getOrigin) == "function" and Shared:getOrigin(file)
                local source = origin and origin.manga_id.source_id
                local previous = source and by_source[source] and by_source[source][origin.manga_id.manga_id]
                local metadata = origin and (not previous or (entry.time or 0) > previous.time)
                    and M.getMetadata(file)
                if metadata then
                    local recent = remember_recent_series(previous and previous.manga or {
                        id = origin.manga_id.manga_id,
                        source = { id = origin.manga_id.source_id },
                        title = metadata.series or metadata.title,
                        viewer = "DefaultViewer", state_viewer = false,
                    }, {
                        id = origin.chapter_id, title = metadata.title,
                        chapter_num = metadata.series_index,
                    }, file, entry.time or 0)
                    if recent then
                        by_source[source] = by_source[source] or {}
                        by_source[source][recent.manga.id] = recent
                        by_file[recent.file] = recent
                        changed = true
                    end
                end
            end
        end
        table.sort(series, function(first, second)
            if first.time ~= second.time then return first.time > second.time end
            return first.file < second.file
        end)
        if changed then require("config/manager").save(config) end
        return series
    end

    function P.getRecentBook(recent, metadata_only)
        local chapter_label = require("utils/getChapterDisplayName")(recent.chapter)
        local metadata = recent.metadata or M.getMetadata(recent.file) or {}
        local book = {
            path = recent.file, title = recent.manga.title,
            authors = metadata.authors or "", chapter_label = chapter_label,
            keywords = metadata.keywords,
            description = metadata.description,
            language = metadata.language,
            series = recent.manga.title,
            series_index = recent.chapter.chapter_num,
            status = "reading", percent = 0,
        }
        local DocSettings = require("docsettings")
        if DocSettings:hasSidecarFile(recent.file) then
            local doc = DocSettings:open(recent.file)
            book.percent_finished = doc:readSetting("percent_finished")
            book.percent = book.percent_finished or 0
            local stats = doc:readSetting("stats")
            book.pages = stats and stats.pages
            book.current_page = book.pages and math.floor(book.pages * book.percent + 0.5)
        end
        local cover_path = M.getSeriesCoverPath(recent.file)
        book.has_real_cover = cover_path ~= nil
        book.is_cover_pending = metadata_only and book.has_real_cover or nil
        if cover_path and not metadata_only then
            local cover = require("common/books/cover_utils").loadExplicitCover(cover_path)
            if cover then
                book.cover_bb, book.cover_w, book.cover_h = cover.data, cover.w, cover.h
            else
                book.has_real_cover = false
            end
        end
        return book
    end

    function P.loadRecentDetails(file)
        local recent = find_recent_series(file)
        if not recent then return false end
        local metadata = {}
        for key, value in pairs(recent.metadata or M.getMetadata(file) or {}) do metadata[key] = value end
        local ok_backend, Backend = pcall(require, "Backend")
        if ok_backend and type(Backend.cachedMangaDetails) == "function" then
            Backend.getBackend()
            if Backend.getInitialized() then
                local ok, response = pcall(Backend.cachedMangaDetails, nil, recent.manga.source.id, recent.manga.id)
                local details = ok and type(response) == "table" and response.type == "SUCCESS"
                    and type(response.body) == "table" and response.body[1]
                if type(details) == "table" then
                    if type(details.author) == "string" and details.author:find("%S") then
                        metadata.authors = details.author
                    end
                    if type(details.tags) == "table" and #details.tags > 0 then
                        metadata.keywords = table.concat(details.tags, "; ")
                    end
                    if type(details.description) == "string" and details.description:find("%S") then
                        metadata.description = details.description
                    end
                end
            end
        end
        recent.metadata = next(metadata) and metadata or nil
        require("config/manager").save(get_zen_config())
        return true
    end

    function P.resumeRecentSeries(file)
        local config = get_zen_config()
        local recent
        for _i, entry in ipairs(recent_series(config)) do
            if entry.file == file then recent = entry; break end
        end
        if not recent or not M.is_available() then return false end
        M.installResumePatch()
        local Backend = require("Backend")
        Backend.getBackend()
        if not Backend.getInitialized() then
            (live_plugin() or loaded_plugin()):showErrorDialog()
            return true
        end
        local manga = {}
        for key, value in pairs(recent.manga) do manga[key] = value end
        manga_source_tabs[manga] = "home"
        local LibraryView = require("LibraryView")
        -- Home has no library widget to close after the chapter opens.
        local library = setmetatable({ hide_top_close = true, onClose = function() end }, { __index = LibraryView })
        if not G_reader_settings:isTrue("file_ask_to_open") then
            require("ui/trapper"):wrap(function()
                local settings = Backend.getSettings()
                if settings.type == "ERROR" then
                    require("ErrorDialog"):show(settings.message)
                    return
                end
                local listing = require("ChapterListing"):new{
                    manga = manga, chapter_sorting_mode = settings.body.chapter_sorting_mode,
                    preload_count = settings.body.preload_chapters, covers_fullscreen = true,
                }
                listing.on_return_callback = function()
                    library:fetchAndShow(nil, nil, { hideTopClose = true })
                end
                local chapter = require("utils/findLastRead")(listing.chapters)
                if chapter then
                    listing:openChapterOnReader(chapter)
                else
                    require("ErrorDialog"):show(require("gettext+")("No chapters found for this manga."))
                end
            end)
            return true
        end
        library:_handleContinueReading(manga)
        return true
    end

    P.remember_recent_series = remember_recent_series
    return P
end
