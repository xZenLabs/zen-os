-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Rakuyomi part: the reader patches, next chapter at the end of a chapter and resume.
return function(M, ctx)
    local State = require("common/core/state")
    local get_zen_config, manga_source_tabs = ctx.get_zen_config, ctx.manga_source_tabs
    local close_top_chapter_listing = ctx.close_top_chapter_listing
    local open_on_manga_exit_enabled = ctx.open_on_manga_exit_enabled
    local return_to_chapter_list_on_exit_enabled = ctx.return_to_chapter_list_on_exit_enabled
    local P = {}

    function P.onEndOfBook(ui, path)
        local ok, shared = pcall(require, "RakuyomiShared")
        if not ok or type(shared) ~= "table" or type(shared.getOrigin) ~= "function" then
            return false
        end
        local origin = shared:getOrigin(path)
        if not origin then return false end
        if ui._zen_rakuyomi_next_pending then return true end
        ui._zen_rakuyomi_next_pending = true
        if G_reader_settings:isTrue("end_document_auto_mark") then ui.status:markBook(true) end
        ui.doc_settings:flush()
        local manager = require("ui/uimanager")
        manager:nextTick(function()
            ui._zen_rakuyomi_next_pending = nil
            if not ui.document or ui.document.file ~= path then return end
            require("ui/trapper"):wrap(function()
                local Backend = require("Backend")
                local ErrorDialog = require("ErrorDialog")
                Backend.getBackend()
                if not Backend.getInitialized() then
                    ErrorDialog:show(Backend.getLogs())
                    return
                end
                local manga = {
                    id = origin.manga_id.manga_id,
                    source = { id = origin.manga_id.source_id, name = "", version = 0, languages = {} },
                    title = "", in_library = false, viewer = "DefaultViewer", state_viewer = false,
                }
                local MangaReader = package.loaded["MangaReader"]
                local active_chapter = MangaReader and MangaReader.is_showing and MangaReader.chapter
                local state = State.library_state
                manga_source_tabs[manga] = active_chapter and active_chapter._zen_rakuyomi_source_tab
                    or state and state.tab or "books"
                local settings = Backend.getSettings()
                if settings.type == "ERROR" then
                    ErrorDialog:show(settings.message)
                    return
                end
                local listing = require("ChapterListing"):new{
                    manga = manga, chapter_sorting_mode = settings.body.chapter_sorting_mode,
                    preload_count = settings.body.preload_chapters, covers_fullscreen = true,
                }
                listing.on_return_callback = function()
                    require("LibraryView"):fetchAndShow(nil, nil, {
                        hideTopClose = true, focus_manga_id = manga.id, focus_manga_source_id = manga.source.id,
                    })
                end
                local current
                for _i, chapter in ipairs(listing.chapters) do
                    if chapter.id == origin.chapter_id then current = chapter; break end
                end
                if current then
                    local marked = Backend.markChapterAsRead(current.source_id, current.manga_id, current.id)
                    if marked.type == "ERROR" then
                        ErrorDialog:show(marked.message)
                        return
                    end
                    current.read = true
                end
                local next_chapter = current and require("chapters/findNextChapter")(listing.chapters, current)
                if next_chapter then
                    listing:openChapterOnReader(next_chapter)
                else
                    manager:show(listing)
                end
            end)
        end)
        return true
    end

    -- Capture the opening source before KOReader broadcasts ShowingReader.
    function P.installShowReaderCapture()
        local ReaderUI = require("apps/reader/readerui")
        if ReaderUI._zen_rakuyomi_showReader_patched then
            return
        end
        ReaderUI._zen_rakuyomi_showReader_patched = true
        local orig_reader_showReader = ReaderUI.showReader
        function ReaderUI:showReader(file, ...)
            if type(file) == "string" then
                local is_chapter = M.isChapterFile(file) == true
                local open_on_exit = open_on_manga_exit_enabled()
                local return_to_chapter_list = return_to_chapter_list_on_exit_enabled()
                if is_chapter then
                    local MangaReader = package.loaded["MangaReader"]
                    local chapter = MangaReader and MangaReader.is_showing and MangaReader.chapter
                    local source_tab = chapter and chapter._zen_rakuyomi_source_tab
                    if source_tab and (source_tab ~= "manga" or open_on_exit) then
                        State.library_source_tab = source_tab
                    end
                    State.force_source_tab_restore = source_tab == "manga" and open_on_exit or nil
                    State.rakuyomi_return_file = source_tab == "manga" and open_on_exit
                        and return_to_chapter_list and file or nil
                    if not open_on_exit or not return_to_chapter_list then
                        close_top_chapter_listing()
                    end
                end
            end
            return orig_reader_showReader(self, file, ...)
        end

        local orig_onClose = ReaderUI.onClose
        function ReaderUI:onClose(...)
            local file = self.document and self.document.file
            if M.isChapterFile(file) and not return_to_chapter_list_on_exit_enabled()
                    and type(ctx.UIManager.avoidFlashOnNextRepaint) == "function" then
                ctx.UIManager:avoidFlashOnNextRepaint()
            end
            return orig_onClose(self, ...)
        end
    end

    function P.installReaderReturnPatch()
        local ok, MangaReader = pcall(require, "MangaReader")
        if not ok or type(MangaReader) ~= "table"
                or type(MangaReader.onReturn) ~= "function"
                or MangaReader._zen_rakuyomi_return_patched then
            return
        end
        MangaReader._zen_rakuyomi_return_patched = true
        local orig_onReturn = MangaReader.onReturn
        function MangaReader:onReturn(...)
            local ReaderUI = require("apps/reader/readerui")
            local reader = ReaderUI.instance
            local file = reader and reader.document and reader.document.file
            if self.is_showing and M.isChapterFile(file) and not open_on_manga_exit_enabled() then
                local Navigation = require("common/reader/library_navigation")
                return Navigation.showFromReader(reader, ctx.zen_plugin, {
                    force_default = not Navigation.restoreEnabled(ctx.zen_plugin),
                    after_close = function() self:clean() end,
                })
            end
            if self.is_showing and M.isChapterFile(file)
                    and not self._zen_rakuyomi_return_pending then
                local orig_callback = self.on_return_callback
                self._zen_rakuyomi_return_pending = true
                self.on_return_callback = function(...)
                    self._zen_rakuyomi_return_pending = nil
                    if not return_to_chapter_list_on_exit_enabled() then
                        return M.openLibraryView({ hideTopClose = true, forceLibraryView = true })
                    end
                    if State.rakuyomi_chapter_list_restored then
                        State.rakuyomi_chapter_list_restored = nil
                        return
                    end
                    if not M.openChapterListingFromFile(file, true) and orig_callback then
                        return orig_callback(...)
                    end
                end
            end
            return orig_onReturn(self, ...)
        end
    end

    function P.installResumePatch()
        if M._resume_patched then return end
        local ok, original = pcall(require, "utils/findLastRead")
        if not ok or type(original) ~= "function" then return end
        local ok_error, ErrorDialog = pcall(require, "ErrorDialog")
        if ok_error and type(ErrorDialog.show) == "function" then
            local show = ErrorDialog.show
            function ErrorDialog:show(...)
                local cancel_banner = State.cancel_opening_banner
                if type(cancel_banner) == "function" then cancel_banner() end
                return show(self, ...)
            end
        end
        local function findLastRead(chapters)
            local newest
            for _i, chapter in ipairs(chapters) do
                if chapter.last_read and (not newest or chapter.last_read > newest.last_read) then
                    newest = chapter
                end
            end
            return newest or original(chapters)
        end
        local function patch_resume(fn)
            if type(fn) ~= "function" then return end
            for index = 1, 64 do
                local name, value = debug.getupvalue(fn, index)
                if not name then break end
                if name == "findLastRead" and value == original then
                    debug.setupvalue(fn, index, findLastRead)
                    break
                end
            end
        end
        local ok_listing, ChapterListing = pcall(require, "ChapterListing")
        local ok_library, LibraryView = pcall(require, "LibraryView")
        if ok_listing and type(ChapterListing) == "table" then
            patch_resume(ChapterListing.readContinue)
            local open = ChapterListing.openChapterOnReader
            if type(open) == "function" then
                function ChapterListing:openChapterOnReader(chapter, job, on_opened)
                    -- A tap in a visible chapter list starts a Rakuyomi session.
                    for _i, window in ipairs(require("ui/uimanager")._window_stack or {}) do
                        if window.widget == self then manga_source_tabs[self.manga] = nil; break end
                    end
                    chapter._zen_rakuyomi_source_tab = manga_source_tabs[self.manga] or "manga"
                    return open(self, chapter, job, function(...)
                        local function record_recent()
                            chapter.last_read = os.time() -- Native opening saves this only in the backend.
                            local ReaderUI = package.loaded["apps/reader/readerui"]
                            local reader = ReaderUI and ReaderUI.instance
                            local file = reader and reader.document and reader.document.file or chapter.file
                            local recent = ctx.part("recent")
                            if recent.remember_recent_series(self.manga, chapter, file, chapter.last_read) then
                                require("config/manager").save(get_zen_config())
                                local home = require("common/core/shared_state").get(
                                    ctx.zen_plugin, "home")
                                if home then home.invalidateBookCache(file, true) end
                            end
                        end
                        local MangaReader = package.loaded["MangaReader"]
                        if MangaReader and MangaReader.is_switching_document then
                            require("ui/uimanager"):nextTick(record_recent)
                        else
                            record_recent()
                        end
                        if on_opened then return on_opened(...) end
                    end)
                end
            end
        end
        if ok_library and type(LibraryView) == "table" then
            patch_resume(LibraryView._handleContinueReading)
        end
        package.loaded["utils/findLastRead"] = findLastRead
        M._resume_patched = true
    end

    local function get_series_manga(source_id, manga_id)
        local response = require("Backend").getMangasInLibrary()
        if response.type == "ERROR" then return nil end
        for _i, manga in ipairs(response.body) do
            if manga.id == manga_id and manga.source.id == source_id then return manga end
        end
    end

    function P.installReadingDirectionPatch()
        local ok, MangaReader = pcall(require, "MangaReader")
        if not ok or type(MangaReader.show) ~= "function" or type(MangaReader.applyViewMode) ~= "function"
                or type(MangaReader.initializeFromReaderUI) ~= "function" or M._direction_patched then return end
        local Backend = require("Backend")
        local viewers = {}
        for id, name in pairs(Backend.MangaViewerName) do viewers[name] = id end
        local show = MangaReader.show
        function MangaReader:show(options)
            if options.viewer == "DefaultViewer" and not options.state_viewer then
                local chapter = options.chapter
                local manga = get_series_manga(chapter.source_id, chapter.manga_id)
                if manga then options.viewer, options.state_viewer = manga.viewer, manga.state_viewer end
            end
            return show(self, options)
        end

        local apply_view = MangaReader.applyViewMode
        function MangaReader:applyViewMode(ui)
            local result = apply_view(self, ui)
            if self.viewer == 0 then -- Default follows the global order, not a chapter's stale sidecar.
                ui.view:onToggleReadingOrder(G_reader_settings:isTrue("inverse_reading_order")
                    and not G_reader_settings:isTrue("rakuyomi_never_rtl"))
            end
            return result
        end

        local initialize = MangaReader.initializeFromReaderUI
        function MangaReader:initializeFromReaderUI(ui)
            local result = initialize(self, ui)
            local file = ui.document and ui.document.file
            if not self.is_showing and M.getMetadataProvider(file) then
                local origin = require("RakuyomiShared"):getOrigin(file)
                if origin then
                    ui:registerPostInitCallback(function()
                        require("ui/trapper"):wrap(function()
                            Backend.getBackend()
                            if not Backend.getInitialized() then return end
                            local manga = get_series_manga(origin.manga_id.source_id, origin.manga_id.manga_id)
                            local global_viewer = G_reader_settings:readSetting("rakuyomi_global_viewer")
                            local viewer = viewers[global_viewer] or viewers[manga and manga.viewer] or 0
                            if not ui.document or ui.document.file ~= file then return end
                            if viewers[global_viewer] or manga and manga.state_viewer
                                    or G_reader_settings:readSetting("rakuyomi_auto_viewer_mode") ~= false then
                                MangaReader.applyViewMode({ viewer = viewer }, ui)
                            end
                        end)
                    end)
                end
            end
            return result
        end
        M._direction_patched = true
    end

    function P.installLoadingDialogPatch()
        local ok, LoadingDialog = pcall(require, "LoadingDialog")
        if not ok or type(LoadingDialog) ~= "table" or M._loading_dialog_patched then return end
        local ConfirmBox = require("ui/widget/confirmbox")
        local LoadingConfirmBox = ConfirmBox:extend{ dismissable = false }
        -- Scope the default to Rakuyomi, including dialogs rebuilt by progress updates.
        for _i, method in ipairs({ "showAndRun", "showAndRunWithProgress", "simple" }) do
            local fn = LoadingDialog[method]
            if type(fn) == "function" then
                for index = 1, 64 do
                    local name, value = debug.getupvalue(fn, index)
                    if not name then break end
                    if name == "ConfirmBox" and value == ConfirmBox then
                        debug.setupvalue(fn, index, LoadingConfirmBox)
                        break
                    end
                end
            end
        end
        M._loading_dialog_patched = true
    end

    function P.installChapterOpenPatch()
        local ok, ChapterListing = pcall(require, "ChapterListing")
        if not ok or type(ChapterListing.openChapterOnReader) ~= "function" or M._chapter_open_patched then return end
        local MangaReader = require("MangaReader")
        local ReaderUI = require("apps/reader/readerui")
        local end_of_book = MangaReader.onEndOfBook
        if type(end_of_book) == "function" then
            function MangaReader:onEndOfBook(...)
                local ui = ReaderUI.instance
                if self.is_showing and M.isTmpfsChapterFile(ui and ui.document and ui.document.file)
                        and M.onEndOfBook(ui) then return true end
                return end_of_book(self, ...)
            end
        end
        local open = ChapterListing.openChapterOnReader
        function ChapterListing:openChapterOnReader(chapter, job, on_opened)
            local reader = ReaderUI.instance
            local file = reader and reader.document and reader.document.file
            if not M.isTmpfsChapterFile(file) then return open(self, chapter, job, on_opened) end
            local origin = require("RakuyomiShared"):getOrigin(file)
            local current = origin and {
                id = origin.chapter_id, source_id = origin.manga_id.source_id, manga_id = origin.manga_id.manga_id,
            } or MangaReader.is_showing and MangaReader.chapter
            if not current or current.id == chapter.id and current.source_id == chapter.source_id
                    and current.manga_id == chapter.manga_id then return open(self, chapter, job, on_opened) end
            if reader._zen_rakuyomi_open_pending then return end
            reader._zen_rakuyomi_open_pending = true
            local manager = require("ui/uimanager")
            manager:nextTick(function()
                if ReaderUI.instance ~= reader or not reader.document or reader.document.file ~= file then
                    reader._zen_rakuyomi_open_pending = nil
                    return
                end
                M._chapter_handoff_pending = true
                local notice = require("LoadingDialog"):simple(require("gettext+")("Loading next chapter..."))
                manager:forceRePaint()
                MangaReader:closeReaderUi(function()
                    M._chapter_handoff_pending = nil
                    reader._zen_rakuyomi_open_pending = nil
                    -- closeReaderUi cleans the singleton after its callback; open on the following tick.
                    manager:nextTick(function()
                        require("ui/trapper"):wrap(function()
                            local revoked = require("Backend").revokeChapter(current.source_id, current.manga_id, current.id, true)
                            if revoked.type == "ERROR" then
                                manager:close(notice)
                                require("ErrorDialog"):show(revoked.message)
                                return
                            end
                            for _i, item in ipairs(self.chapters) do
                                if item.id == current.id and item.source_id == current.source_id
                                        and item.manga_id == current.manga_id then
                                    item.file, item.downloaded, item.on_tmpfs = nil, false, false
                                    self.preload_jobs[item.id] = nil
                                end
                            end
                            self:updateItems()
                            manager:close(notice)
                            open(self, chapter, job, on_opened)
                        end)
                    end)
                end)
            end)
        end
        M._chapter_open_patched = true
    end

    return P
end
