-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

describe("metadata editor Hardcover controller", function()
    local BookInfo
    local shown
    local shown_widgets
    local picker
    local cancelled
    local search_result
    local editions_result
    local search_error
    local search_query
    local previous_plugin
    local previous_utils
    local hardcover_token
    local google_key
    local google_search_result
    local open_library_search_result
    local open_library_editions_result
    local google_search_hook
    local open_library_search_hook
    local google_search_calls
    local open_library_search_calls
    local cover_download_calls
    local cover_download_urls
    local preview_refreshes
    local trapper_wrap_calls
    local scheduled_callbacks
    local wifi_connected
    local wifi_waiting

    local function run_scheduled()
        while #scheduled_callbacks > 0 do
            table.remove(scheduled_callbacks, 1)()
        end
    end

    before_each(function()
        shown = nil
        shown_widgets = {}
        picker = nil
        cancelled = false
        search_error = nil
        search_query = nil
        hardcover_token = "catalog-token"
        google_key = "google-key"
        google_search_result = {}
        open_library_search_result = {}
        open_library_editions_result = {}
        google_search_hook = nil
        open_library_search_hook = nil
        google_search_calls = 0
        open_library_search_calls = 0
        cover_download_calls = 0
        cover_download_urls = {}
        preview_refreshes = 0
        trapper_wrap_calls = 0
        scheduled_callbacks = {}
        wifi_connected = true
        wifi_waiting = {}
        search_result = {{
            id = 7,
            title = "Remote title",
            authors = { "Remote author" },
            exact_edition = {
                id = 9,
                edition_format = "Paperback",
                release_year = 2024,
                publisher = "Orbit",
            },
        }}
        editions_result = {}
        previous_plugin = rawget(_G, "ZEN_SPEC_PLUGIN")
        previous_utils = package.loaded["common/core/utils"]
        _G.ZEN_SPEC_PLUGIN = {
            config = { metadata = {
                hardcover_enabled = true,
                google_books_enabled = false,
                open_library_enabled = false,
                hardcover_auto_match = false,
            } },
        }

        BookInfo = {}
        ZenSpec.fake("gettext")
        ZenSpec.replace("apps/filemanager/filemanagerbookinfo", BookInfo)
        ZenSpec.replace("modules/library/metadata_editor/screen", {
            show = function(options)
                shown = options
                return options
            end,
        })
        ZenSpec.replace("modules/library/metadata/service", {
            load = function()
                return { title = "Local title", authors = { "Local author" }, isbn = "123" }
            end,
            isEpub = function() return false end,
            editsEmbedded = function() return false end,
        })
        ZenSpec.replace("config/hardcover_token", {
            get = function() return hardcover_token end,
        })
        ZenSpec.replace("config/google_books_key", {
            get = function() return google_key end,
        })
        ZenSpec.replace("bookinfomanager", { getBookInfo = function() return {} end })
        ZenSpec.replace("ui/network/manager", {
            isConnected = function() return wifi_connected end,
            runWhenConnected = function(_self, callback) wifi_waiting[#wifi_waiting + 1] = callback end,
        })
        ZenSpec.replace("ui/widget/infomessage", {
            new = function(_self, options) return options end,
        })
        ZenSpec.replace("ui/widget/confirmbox", {
            new = function(_self, options) return options end,
        })
        ZenSpec.fake("ui/uimanager", {
            show = function(_self, widget) shown_widgets[#shown_widgets + 1] = widget end,
            close = function(_self, widget) widget.closed = true end,
            nextTick = function(_self, callback) callback() end,
            scheduleIn = function(_self, _delay, callback)
                scheduled_callbacks[#scheduled_callbacks + 1] = callback
            end,
        })
        local trapper_wrapped = false
        ZenSpec.replace("ui/trapper", {
            wrap = function(_self, callback)
                trapper_wrap_calls = trapper_wrap_calls + 1
                local was_wrapped = trapper_wrapped
                trapper_wrapped = true
                callback()
                trapper_wrapped = was_wrapped
            end,
            isWrapped = function() return trapper_wrapped end,
            dismissableRunInSubprocess = function(_self, task, trap_widget)
                if cancelled then return false end
                local dismissed = false
                if trap_widget then
                    trap_widget.dismiss_callback = function() dismissed = true end
                end
                local result, err = task()
                if dismissed then return false end
                return true, result, err
            end,
        })
        ZenSpec.replace("common/ui/zen_modal_close", {
            installDialog = function() end,
        })
        ZenSpec.replace("common/ui/zen_menu_picker", function(options)
            options.addItems = function(self, batch, title)
                if self.closed then return false end
                if #batch == 0 and title == nil then
                    preview_refreshes = preview_refreshes + 1
                end
                for _i, item in ipairs(batch) do self.items[#self.items + 1] = item end
                if title ~= nil then self.title = title end
                return true
            end
            options.onCancelOrClose = function(self)
                self.closed = true
                if self.on_close then self.on_close() end
            end
            picker = options
            return options
        end)
        ZenSpec.replace("common/books/language_name", {
            get = function(code) return code == "en" and "English" or code end,
        })
        ZenSpec.replace("common/ui/icons/icon_utils", {
            resolveLocalIcon = function(directory, name)
                return directory .. name .. ".svg"
            end,
        })
        ZenSpec.replace("document/documentregistry", {
            openDocument = function()
                return {
                    getCoverPageImage = function()
                        return { free = function() end }
                    end,
                    close = function() end,
                }
            end,
        })
        ZenSpec.replace("ui/renderimage", {
            renderImageFile = function()
                return { free = function() end }
            end,
        })
        local function download_cover(url, destination)
            cover_download_calls = cover_download_calls + 1
            cover_download_urls[#cover_download_urls + 1] = url
            local file = assert(io.open(destination, "wb"))
            assert(file:write("\255\216fixture"))
            file:close()
            return destination
        end
        ZenSpec.replace("modules/library/metadata/hardcover", {
            search = function(_token, query)
                search_query = query
                if search_error then return nil, search_error end
                return search_result
            end,
            editions = function() return editions_result end,
            draft = function(work, edition)
                return {
                    title = work.title,
                    authors = work.authors,
                    publisher = edition.publisher,
                }
            end,
            downloadCover = download_cover,
        })
        ZenSpec.replace("modules/library/metadata/google_books", {
            search = function()
                google_search_calls = google_search_calls + 1
                if google_search_hook then google_search_hook() end
                return google_search_result
            end,
            editions = function(_key, work) return { work.exact_edition or work._edition } end,
            draft = function(work, edition)
                return { title = work.title, publisher = edition.publisher }
            end,
            downloadCover = download_cover,
        })
        ZenSpec.replace("modules/library/metadata/open_library", {
            search = function()
                open_library_search_calls = open_library_search_calls + 1
                if open_library_search_hook then open_library_search_hook() end
                return open_library_search_result
            end,
            editions = function() return open_library_editions_result end,
            draft = function(work, edition)
                return { title = work.title, publisher = edition.publisher }
            end,
            downloadCover = download_cover,
        })
        ZenSpec.unload("modules/library/metadata_editor")
        ZenSpec.applyFeature("modules/library/metadata_editor")
        BookInfo:showFromBookDetails("/books/test.pdf")
    end)

    after_each(function()
        _G.ZEN_SPEC_PLUGIN = previous_plugin
        package.loaded["common/core/utils"] = previous_utils
        ZenSpec.unload("modules/library/metadata_editor")
    end)

    it("shows editions before applying an exact ISBN match", function()
        _G.ZEN_SPEC_PLUGIN.config.metadata.hardcover_auto_match = true
        editions_result = {
            {
                id = 9,
                edition_format = "Paperback",
                release_year = 2024,
                publisher = "Orbit",
            },
            { id = 10, edition_format = "Hardcover", publisher = "Ace" },
        }
        local applied
        local editor = {
            applyHardcover = function(_self, metadata, summary)
                applied = { metadata = metadata, summary = summary }
                return 1
            end,
        }

        shown.on_hardcover(shown.metadata, editor)

        assert.are.equal("Choose an edition", picker.title)
        assert.are.equal(2, #picker.items)
        assert.is_nil(applied)
        picker.on_select(picker.items[2])
        assert.are.equal("Remote title", applied.metadata.title)
        assert.are.equal("Ace", applied.metadata.publisher)
        assert.are.equal("Hardcover · Ace", applied.summary)
        assert.are.equal(1, #shown_widgets)
        assert.are.equal("Searching metadata…", shown_widgets[1].text)
        assert.is_true(shown_widgets[1].closed)
        assert.are.equal(1, trapper_wrap_calls)
    end)

    it("prompts for Wi-Fi and searches once connected", function()
        wifi_connected = false
        local editor = { applyHardcover = function() end }

        shown.on_hardcover(shown.metadata, editor)

        assert.are.equal(1, #wifi_waiting)
        assert.is_nil(search_query)
        wifi_connected = true
        wifi_waiting[1]()
        assert.are.equal("Local title", search_query.title)
    end)

    it("always shows the results list in manual mode", function()
        search_result = {{
            id = 7,
            title = "Remote title",
            authors = { "Remote author" },
        }}
        editions_result = {{
            id = 9,
            edition_format = "Paperback",
            release_year = 2024,
        }}
        local editor = {
            applyHardcover = function() error("must wait for a selection") end,
        }

        shown.on_hardcover(shown.metadata, editor)

        assert.are.equal("Metadata results", picker.title)
        assert.are.equal(1, #picker.items)
        assert.are.equal("Remote title", picker.items[1].text)
        assert.are.equal("Remote author", picker.items[1].detail_lines[1])
        assert.are.equal("Hardcover · Paperback, 2024", picker.items[1].detail_lines[2])
        assert.are.equal("Local title", search_query.title)
        assert.is_nil(search_query.author)
        assert.are.equal("123", search_query.isbn)
        assert.is_nil(search_query.include_title_results)
        assert.is_true(picker.black_text)
        assert.matches("icons/quick_search.svg$",
            picker.title_action_icon)
        assert.is_true(picker.title_action_keep_open)
        assert.is_function(picker.title_action_callback)
    end)

    it("preserves every returned edition in the manual results list", function()
        search_result = {{ id = 1, title = "Remote title" }}
        editions_result = {}
        for item_index = 1, 10 do
            editions_result[item_index] = {
                id = item_index,
                edition_format = "Edition " .. tostring(item_index),
            }
        end

        shown.on_hardcover(shown.metadata, {})

        assert.are.equal(10, #picker.items)
        assert.are.equal("Remote title", picker.items[10].text)
        assert.are.equal("Hardcover · Edition 10", picker.items[10].detail_lines[2])
    end)

    it("merges provider editions into one progressive results list", function()
        _G.ZEN_SPEC_PLUGIN.config.metadata.open_library_enabled = true
        search_result = {{
            id = 1,
            title = "Hardcover result",
            authors = { "A" },
            image_url = "https://assets.hardcover.app/book/1/cover.jpg",
        }}
        open_library_search_result = {{
            id = "/works/OL1W",
            title = "Open Library result",
            authors = { "C" },
            image_url = "https://covers.openlibrary.org/cover.jpg",
        }}
        editions_result = {}
        open_library_editions_result = {}
        for index = 1, 30 do
            editions_result[index] = {
                id = index,
                edition_format = "Hardcover " .. index,
                image_url = "https://assets.hardcover.app/edition/" .. index .. "/cover.jpg",
            }
            open_library_editions_result[index] = {
                id = "/books/OL" .. index .. "M",
                edition_format = "Paperback " .. index,
                image_url = "https://covers.openlibrary.org/b/id/" .. index .. "-L.jpg",
                preview_image_url = "https://covers.openlibrary.org/b/id/" .. index .. "-M.jpg",
            }
        end
        local applied, pending_cover
        local editor = {
            applyHardcover = function(_self, metadata, _summary, source, source_label)
                applied = { metadata = metadata, source = source, label = source_label }
                return 0
            end,
            getPendingCoverSource = function() end,
            setPendingCover = function(_self, path) pending_cover = path end,
        }
        open_library_search_hook = function()
            assert.are.equal(30, #picker.items)
            assert.are.equal("Metadata results · 1 / 2 still loading", picker.title)
            assert.are.equal(0, cover_download_calls)
            run_scheduled()
            assert.are.equal(30, cover_download_calls)
            assert.are.equal(6, preview_refreshes)
            assert.is_truthy(picker.items[1].image_file:match("%.jpg$"))
        end

        shown.on_hardcover(shown.metadata, editor)

        assert.are.equal("Metadata results", picker.title)
        assert.are.equal(5, picker.rows_per_page)
        assert.are.equal(60, #picker.items)
        assert.are.equal(30, cover_download_calls)
        assert.is_nil(picker.items[31].image_file)
        run_scheduled()
        assert.are.equal(60, cover_download_calls)
        assert.are.equal(12, preview_refreshes)
        assert.is_truthy(picker.items[1].image_file:match("%.jpg$"))
        assert.is_truthy(picker.items[31].image_file:match("%.jpg$"))
        assert.matches("-M%.jpg$", cover_download_urls[60])
        assert.are.equal("Hardcover result", picker.items[1].text)
        assert.are.equal("A", picker.items[1].detail_lines[1])
        assert.are.equal("Hardcover · Hardcover 1", picker.items[1].detail_lines[2])
        assert.are.equal("Open Library result", picker.items[31].text)
        assert.are.equal("C", picker.items[31].detail_lines[1])
        assert.are.equal("Open Library · Paperback 1", picker.items[31].detail_lines[2])
        picker.on_close(picker.items[31])
        picker.on_select(picker.items[31])
        assert.are.equal(61, cover_download_calls)
        assert.matches("-L%.jpg$", cover_download_urls[61])
        assert.are.equal("Open Library result", applied.metadata.title)
        assert.are.equal("open_library", applied.source)
        assert.are.equal("Open Library", applied.label)
        assert.are.equal(0, google_search_calls)
        assert.are.equal(1, open_library_search_calls)
        assert.are.equal(4, trapper_wrap_calls)
        os.remove(pending_cover)
    end)

    it("stops progressive loading when the results picker closes", function()
        _G.ZEN_SPEC_PLUGIN.config.metadata.google_books_enabled = true
        _G.ZEN_SPEC_PLUGIN.config.metadata.open_library_enabled = true
        search_result = {{ id = 1, title = "Hardcover result" }}
        editions_result = {{ id = 11, edition_format = "Hardcover" }}
        google_search_result = {{ id = "google-1", title = "Google result" }}
        google_search_hook = function() picker:onCancelOrClose() end

        shown.on_hardcover(shown.metadata, {})

        assert.are.equal(1, #picker.items)
        assert.are.equal(1, google_search_calls)
        assert.are.equal(0, open_library_search_calls)
    end)

    it("auto-picks the first exact match without querying later providers", function()
        _G.ZEN_SPEC_PLUGIN.config.metadata.google_books_enabled = true
        _G.ZEN_SPEC_PLUGIN.config.metadata.open_library_enabled = true
        _G.ZEN_SPEC_PLUGIN.config.metadata.hardcover_auto_match = true
        search_result = {{ id = 1, title = "Hardcover result" }}
        google_search_result = {{
            id = "google-1",
            title = "Google exact result",
            exact_edition = { id = "google-1", publisher = "Google publisher" },
        }}
        local applied
        local editor = {
            applyHardcover = function(_self, metadata, _summary, source)
                applied = { metadata = metadata, source = source }
                return 0
            end,
            getPendingCoverSource = function() end,
        }

        shown.on_hardcover(shown.metadata, editor)

        assert.is_nil(picker)
        assert.are.equal("Google exact result", applied.metadata.title)
        assert.are.equal("google_books", applied.source)
        assert.are.equal(1, google_search_calls)
        assert.are.equal(0, open_library_search_calls)
    end)

    it("skips a keyed provider without a key but keeps credential-free results", function()
        _G.ZEN_SPEC_PLUGIN.config.metadata.hardcover_enabled = false
        _G.ZEN_SPEC_PLUGIN.config.metadata.google_books_enabled = true
        _G.ZEN_SPEC_PLUGIN.config.metadata.open_library_enabled = true
        google_key = ""
        open_library_search_result = {{
            id = "/works/OL1W",
            title = "Open Library result",
            authors = { "Author" },
        }}
        open_library_editions_result = {{
            id = "/books/OL1M",
            edition_format = "Paperback",
        }}

        shown.on_hardcover(shown.metadata, {})

        assert.are.equal(1, #picker.items)
        assert.are.equal("Open Library result", picker.items[1].text)
        assert.are.equal("Author", picker.items[1].detail_lines[1])
        assert.are.equal("Open Library · Paperback", picker.items[1].detail_lines[2])
        assert.are.equal(0, google_search_calls)
        assert.are.equal(1, open_library_search_calls)
    end)

    it("opens an editable search when changing an existing match", function()
        local dialog_options
        ZenSpec.replace("ui/widget/multiinputdialog", {
            new = function(_self, options)
                dialog_options = options
                options.onShowKeyboard = function() end
                return options
            end,
        })
        local editor = {
            edition_summary = "Paperback, 2024 · Orbit",
            applyHardcover = function() error("must not reapply the same match") end,
        }

        shown.on_hardcover(shown.metadata, editor)

        assert.are.equal("Search metadata", dialog_options.title)
        assert.are.equal("Local title", dialog_options.fields[1].text)
        assert.are.equal("Local author", dialog_options.fields[2].text)
        assert.is_nil(picker)
    end)

    it("does not replace a manually selected cover during metadata autofill", function()
        _G.ZEN_SPEC_PLUGIN.config.metadata.hardcover_auto_match = true
        search_result[1].exact_edition.image_url =
            "https://assets.hardcover.app/edition/9/cover.jpg"
        editions_result = { search_result[1].exact_edition }
        local editor = {
            applyHardcover = function() return 0 end,
            getPendingCoverSource = function() return "manual" end,
            setPendingCover = function() error("manual cover was replaced") end,
        }

        shown.on_hardcover(shown.metadata, editor)

        assert.is_nil(picker)
    end)

    it("does not stage a cover during a field-only metadata lookup", function()
        _G.ZEN_SPEC_PLUGIN.config.metadata.hardcover_auto_match = true
        search_result[1].exact_edition.image_url =
            "https://assets.hardcover.app/edition/9/cover.jpg"
        editions_result = { search_result[1].exact_edition }
        local applied_key
        local editor = {
            applyHardcover = function(_self, _metadata, _summary, _source, _label, only_key)
                applied_key = only_key
                return 0
            end,
        }

        shown.on_hardcover(shown.metadata, editor, "title")

        assert.are.equal("title", applied_key)
        assert.are.equal(0, cover_download_calls)
    end)

    it("opens an editable search when the draft title is blank", function()
        local dialog_options
        ZenSpec.replace("ui/widget/multiinputdialog", {
            new = function(_self, options)
                dialog_options = options
                options.onShowKeyboard = function() end
                return options
            end,
        })

        shown.on_hardcover({ title = "", authors = {}, isbn = "9780441013593" }, {})

        assert.are.equal("Search metadata", dialog_options.title)
        assert.are.equal("", dialog_options.fields[1].text)
        assert.is_nil(picker)
    end)

    it("offers metadata settings without making a request when the token is missing", function()
        hardcover_token = ""
        local editor = { applyHardcover = function() error("must not apply") end }

        shown.on_hardcover(shown.metadata, editor)

        assert.are.equal("Open settings", shown_widgets[1].ok_text)
        assert.is_nil(picker)
    end)

    it("keeps cancellation silent and maps authorization failures", function()
        cancelled = true
        shown.on_hardcover(shown.metadata, {})
        assert.are.equal(1, #shown_widgets)
        assert.are.equal("Searching metadata…", shown_widgets[1].text)
        assert.are.equal(1, trapper_wrap_calls)
        assert.is_true(shown_widgets[1].closed)

        cancelled = false
        search_error = { kind = "unauthorized" }
        shown.on_hardcover(shown.metadata, {})
        assert.are.equal("Open settings", shown_widgets[#shown_widgets].ok_text)
    end)

    it("reports a failed worker as a network error instead of no matches", function()
        ZenSpec.replace("ui/trapper", {
            wrap = function(_self, callback) callback() end,
            isWrapped = function() return false end,
            dismissableRunInSubprocess = function() return true end,
        })

        for _i, auto_match in ipairs({ false, true }) do
            _G.ZEN_SPEC_PLUGIN.config.metadata.hardcover_auto_match = auto_match
            shown.on_hardcover(shown.metadata, {})

            assert.is_nil(picker)
            assert.are.equal("Could not reach a metadata provider.",
                shown_widgets[#shown_widgets].text)
            assert.is_true(shown_widgets[#shown_widgets - 1].closed)
        end
    end)

    it("renders edition choices directly in manual results", function()
        search_result = {{
            id = 1,
            title = "First",
            authors = { "A" },
            series_name = "Saga",
            series_index = 2,
        }}
        editions_result = {
            {
                id = 10,
                edition_format = "Hardcover",
                release_year = 2022,
                publisher = "Orbit",
                language = "en",
                pages = 500,
                image_url = "https://assets.hardcover.app/edition/10/cover.jpg",
            },
            { id = 11, edition_format = "Paperback", release_year = 2023 },
        }

        shown.on_hardcover(shown.metadata, {})
        assert.are.equal(1, #shown_widgets)
        assert.are.equal("Searching metadata…", shown_widgets[1].text)
        assert.are.equal("Metadata results", picker.title)
        assert.are.equal(5, picker.rows_per_page)
        assert.are.equal(2, #picker.items)
        assert.is_nil(picker.items[1].image_file)
        assert.are.equal(0, cover_download_calls)
        run_scheduled()
        assert.is_truthy(picker.items[1].image_file:match("%.jpg$"))
        assert.are.equal(1, cover_download_calls)
        assert.are.equal(1, preview_refreshes)
        assert.are.equal("First", picker.items[1].text)
        assert.are.equal("A", picker.items[1].detail_lines[1])
        assert.are.equal("Hardcover · Hardcover, 2022", picker.items[1].detail_lines[2])
        assert.are.equal("English (en) · 500 pages · Orbit",
            picker.items[1].detail_lines[3])
        assert.are.equal(2, trapper_wrap_calls)
        local preview = picker.items[1].image_file
        picker.on_close()
        assert.is_nil(require("libs/libkoreader-lfs").attributes(preview, "mode"))
    end)

    it("loads cover previews after opening metadata results", function()
        search_result = {{ id = 1, title = "Remote title" }}
        editions_result = {}
        for index = 1, 7 do
            editions_result[index] = {
                id = index,
                edition_format = "Edition " .. index,
                image_url = "https://assets.hardcover.app/book/" .. index .. "/cover.jpg",
            }
        end
        shown.on_hardcover(shown.metadata, {})

        assert.are.equal(7, #picker.items)
        assert.are.equal(0, cover_download_calls)
        assert.is_nil(picker.items[1].image_file)
        run_scheduled()
        assert.are.equal(7, cover_download_calls)
        assert.are.equal(2, preview_refreshes)
        assert.is_truthy(picker.items[1].image_file:match("%.jpg$"))
        assert.is_truthy(picker.items[7].image_file:match("%.jpg$"))
        local preview = picker.items[1].image_file
        picker.on_close()
        assert.is_nil(require("libs/libkoreader-lfs").attributes(preview, "mode"))
    end)

    it("auto-picks the highest-ranked non-audio match", function()
        _G.ZEN_SPEC_PLUGIN.config.metadata = {
            hardcover_enabled = true,
            google_books_enabled = false,
            open_library_enabled = false,
            hardcover_auto_match = true,
        }
        search_result = {
            { id = 1, title = "Best work", authors = { "A" } },
            { id = 2, title = "Other work", authors = { "B" } },
        }
        editions_result = {
            { id = 10, edition_format = "Audio CD", is_audio = true, publisher = "Audio" },
            { id = 11, edition_format = "Hardcover", publisher = "Print" },
        }
        local applied
        local editor = {
            edition_summary = "Old match",
            applyHardcover = function(_self, metadata)
                applied = metadata
                return 0
            end,
            getPendingCoverSource = function() end,
        }

        shown.on_hardcover(shown.metadata, editor)

        assert.is_nil(picker)
        assert.are.equal("123", search_query.isbn)
        assert.is_nil(search_query.include_title_results)
        assert.are.equal("Best work", applied.title)
        assert.are.equal("Print", applied.publisher)
    end)

    it("auto-picks the searched book over a derivative title listed first", function()
        _G.ZEN_SPEC_PLUGIN.config.metadata.open_library_enabled = true
        _G.ZEN_SPEC_PLUGIN.config.metadata.hardcover_auto_match = true
        search_result = {
            {
                id = 1,
                title = "Summary and Analysis of Local title by Local author",
                authors = { "Guide Publishing" },
            },
        }
        open_library_search_result = {
            { id = "/works/OL1W", title = "Local title: A Novel", authors = { "Author, Local" } },
        }
        open_library_editions_result = {{ id = "/books/OL1M", publisher = "Print" }}
        local applied
        local editor = {
            applyHardcover = function(_self, metadata, _summary, source)
                applied = { metadata = metadata, source = source }
                return 0
            end,
            getPendingCoverSource = function() end,
        }

        shown.on_hardcover(shown.metadata, editor)

        assert.is_nil(picker)
        assert.are.equal("Local title: A Novel", applied.metadata.title)
        assert.are.equal("open_library", applied.source)
    end)

    it("expands the closest work in manual results", function()
        search_result = {
            { id = 1, title = "Workbook for Local title" },
            { id = 2, title = "Local title" },
        }
        editions_result = {{ id = 9, edition_format = "Paperback" }}

        shown.on_hardcover(shown.metadata, {})

        assert.are.equal(1, #picker.items)
        assert.are.equal("Local title", picker.items[1].text)
    end)

    it("stages a selected Hardcover edition cover", function()
        _G.ZEN_SPEC_PLUGIN.config.metadata.hardcover_auto_match = true
        editions_result = {{
            id = 10,
            edition_format = "Hardcover",
            image_url = "https://assets.hardcover.app/edition/10/cover.jpg",
        }}
        local pending
        local editor = {
            getDraft = function() return shown.metadata end,
            getPendingCover = function() end,
            setPendingCover = function(_self, path, temporary)
                pending = { path, temporary }
            end,
        }

        shown.on_cover(editor)
        assert.are.equal("Find metadata", picker.footer_buttons[2].text)
        picker.on_select(picker.footer_buttons[2])

        assert.is_truthy(pending[1]:match("%.jpg$"))
        assert.is_true(pending[2])
        assert.are.equal(1, cover_download_calls)
        os.remove(pending[1])
    end)

    it("shows exact ISBN editions and applies only the chosen cover", function()
        search_result[2] = { id = 8, title = "Unrelated book" }
        editions_result = {
            {
                id = 10,
                edition_format = "Hardcover",
                image_url = "https://assets.hardcover.app/edition/10/cover.jpg",
            },
            {
                id = 11,
                edition_format = "Paperback",
                image_url = "https://assets.hardcover.app/edition/11/cover.jpg",
            },
        }
        local pending
        local editor = {
            getDraft = function() return shown.metadata end,
            getPendingCover = function() end,
            applyHardcover = function() error("cover selection changed metadata") end,
            setPendingCover = function(_self, path) pending = path end,
        }

        shown.on_cover(editor)
        picker.on_select(picker.footer_buttons[2])

        assert.are.equal("Choose an edition", picker.title)
        assert.are.equal(2, #picker.items)
        local selected = picker.items[2]
        local discarded = picker.items[1].image_file
        assert.is_truthy(selected.image_file:match("%.jpg$"))
        assert.are.equal(2, cover_download_calls)
        picker.on_close(selected)
        picker.on_select(selected)
        assert.are.equal(selected.image_file, pending)
        assert.are.equal(2, cover_download_calls)
        assert.is_nil(require("libs/libkoreader-lfs").attributes(discarded, "mode"))
        os.remove(pending)
    end)

    it("requires an explicit choice before staging an audio cover", function()
        editions_result = {{
            id = 10,
            edition_format = "Audio CD",
            is_audio = true,
            image_url = "https://assets.hardcover.app/edition/10/cover.jpg",
        }}
        local pending
        local editor = {
            getDraft = function() return shown.metadata end,
            getPendingCover = function() end,
            setPendingCover = function(_self, path) pending = path end,
        }

        shown.on_cover(editor)
        picker.on_select(picker.footer_buttons[2])

        assert.is_nil(pending)
        assert.are.equal("Choose an edition", picker.title)
        assert.are.equal("Remote title", picker.items[1].text)
        assert.are.equal("Remote author", picker.items[1].detail_lines[1])
        assert.are.equal("Hardcover · Audio CD", picker.items[1].detail_lines[2])
        assert.are.equal(1, cover_download_calls)
        local selected = picker.items[1]
        picker.on_close(selected)
        picker.on_select(selected)
        assert.are.equal(selected.image_file, pending)
        assert.are.equal(1, cover_download_calls)
        os.remove(pending)
    end)
end)
