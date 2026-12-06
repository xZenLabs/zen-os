describe("app launcher book switcher page", function()
    local originals

    local function replace(name, module)
        if originals[name] == nil then
            originals[name] = package.loaded[name] == nil and false or package.loaded[name]
        end
        package.loaded[name] = module
    end

    local function widget_class(kind, created)
        local class = {}
        class.__index = class

        function class:extend(values)
            values = values or {}
            values.__index = values
            return setmetatable(values, { __index = self })
        end

        function class:new(values)
            values = values or {}
            values.kind = kind
            values.dimen = values.dimen or {
                x = 0,
                y = 0,
                w = values.width or 1,
                h = values.height or 1,
            }
            values.getSize = values.getSize or function(widget)
                if widget.text then return { w = #widget.text * 6, h = 12 } end
                return widget.dimen
            end
            values.paintTo = values.paintTo or function() end
            values.free = values.free or function() end
            setmetatable(values, { __index = self })
            if created then created[#created + 1] = values end
            if values.init then values:init() end
            return values
        end

        return class
    end

    before_each(function()
        originals = {}
        ZenSpec.unload("modules/menu/app_launcher/book_switcher_page")
        ZenSpec.unload("modules/menu/app_launcher/store")
        rawset(_G, "__ZEN_UI_SET_OPENING_BANNER_COVER", nil)
        rawset(_G, "__ZEN_UI_CANCEL_OPENING_BANNER", nil)
    end)

    after_each(function()
        rawset(_G, "__ZEN_UI_SET_OPENING_BANNER_COVER", nil)
        rawset(_G, "__ZEN_UI_CANCEL_OPENING_BANNER", nil)
        ZenSpec.unload("modules/menu/app_launcher/book_switcher_page")
        ZenSpec.unload("modules/menu/app_launcher/store")
        for name, original in pairs(originals) do
            package.loaded[name] = original == false and nil or original
        end
    end)

    it("places the optional page from page order and honors reader-only visibility", function()
        local Page = require("modules/menu/app_launcher/book_switcher_page")
        local cfg = {
            show_book_switcher = true,
            page_order = { "buttons", "book_switcher", "book_details" },
        }

        assert.are.equal(3, Page.pagePosition(cfg, false, 2))
        cfg.page_order = { "book_switcher", "buttons", "book_details" }
        assert.are.equal(1, Page.pagePosition(cfg, false, 2))
        cfg.book_switcher_reader_only = true
        assert.is_nil(Page.pagePosition(cfg, true, 2))
        assert.are.equal(1, Page.pagePosition(cfg, false, 2))
        cfg.show_book_switcher = false
        assert.is_nil(Page.pagePosition(cfg, false, 2))
    end)

    it("drops the removed book details page from launcher plans a book details launcher page", function()
        local Plan = require("modules/menu/app_launcher/page_plan")
        local cfg = {
            show_book_switcher = true,
            show_book_details = true,
            page_order = { "book_details", "buttons", "book_switcher" },
        }
        local plan = Plan.build(2, cfg, false)
        assert.are.same({ "buttons", "buttons", "book_switcher" }, {
            plan[1].kind, plan[2].kind, plan[3].kind,
        })
        assert.is_nil(plan[4])
        assert.are.equal(1, plan[1].index)
        assert.are.equal(2, plan[2].index)
    end)

    it("shares reader panels, exclusions, removal, and deferred book opening", function()
        local Page = require("modules/menu/app_launcher/book_switcher_page")
        local cfg = { show_book_switcher = false, book_switcher_hidden = {} }
        local calls, options, queued = {}, nil, nil
        local ui = { document = { file = "/library/current.epub" } }
        local plugin = { config = {} }
        replace("modules/menu/app_launcher/model", {
            ensure = function() return cfg end,
            save = function(value) assert.are.equal(cfg, value); calls[#calls + 1] = "save" end,
        })
        replace("ui/uimanager", { nextTick = function(_self, callback) queued = callback end })
        replace("common/settings_transition", { close = function() calls[#calls + 1] = "settings" end })
        replace("apps/filemanager/filemanagerutil", { openFile = function(reader, path)
            assert.are.equal(ui, reader)
            assert.are.equal("/library/other.epub", path)
            calls[#calls + 1] = "open"
        end })
        local refs = { layout_rows = { { "book cell" } }, buttons = {} }
        Page.build = function(opts) options = opts; return {}, refs end
        local panel, built_refs = Page.buildReader{
            ui = ui, plugin = plugin, width = 600, height = 400,
            close = function() calls[#calls + 1] = "close" end,
            refresh = function() calls[#calls + 1] = "refresh" end,
        }
        assert.are.equal(refs, built_refs)
        assert.are.equal(refs.layout_rows, panel.layout)
        assert.are.equal(plugin.config, options.config)
        assert.are.equal(cfg, options.launcher_config)
        assert.are.equal(ui.document.file, options.exclude_path)
        assert.are.equal(600, options.width)
        assert.are.equal(400, options.height)
        assert.is_nil(options.fill)
        options.remove_book("/library/hidden.epub")
        assert.is_true(cfg.book_switcher_hidden["/library/hidden.epub"])
        assert.are.same({ "save", "refresh" }, calls)
        options.open_book("/library/other.epub", {}, function() calls[#calls + 1] = "release" end)
        assert.are.same({ "save", "refresh", "release", "close", "settings" }, calls)
        queued()
        assert.are.equal("open", calls[#calls])
        assert.is_false(cfg.show_book_switcher)
    end)

    it("maps the library cover renderer settings onto the page", function()
        local Page = require("modules/menu/app_launcher/book_switcher_page")
        assert.are.same({ uniform = true, show_title = true, show_author = false },
            Page.rendererOptions({
                features = { browser_cover_mosaic_uniform = true },
                mosaic_title_strip = { show_title = true, show_author = false },
            }))
        assert.are.same({ uniform = false, show_title = false, show_author = true },
            Page.rendererOptions({
                features = { browser_cover_mosaic_uniform = false },
                mosaic_title_strip = { show_author = true },
            }))
    end)

    it("defaults and normalizes the recent page settings", function()
        local settings_file = { data = {} }
        function settings_file:flush() self.flushed = true end
        replace("luasettings", {
            open = function(_, path)
                assert.are.equal("/settings/app_launcher.lua", path)
                return settings_file
            end,
        })
        replace("config/preset_store", { rootDir = function() return "/settings" end })

        local Store = require("modules/menu/app_launcher/store")
        local cfg = Store.load()
        assert.is_false(cfg.show_book_switcher)
        assert.is_false(cfg.book_switcher_reader_only)
        assert.are.equal(4, cfg.book_switcher_count)
        assert.is_true(cfg.book_switcher_hide_finished)
        assert.are.same({}, cfg.book_switcher_hidden)
        assert.is_nil(cfg.show_book_details)
        assert.is_nil(cfg.hide_reader_actions_in_library)
        assert.are.equal(0, cfg.columns)
        assert.are.same({ "book_switcher", "buttons" }, cfg.page_order)
        assert.is_nil(cfg.book_details_order)
        assert.is_nil(cfg.book_details_enabled)

        cfg.show_book_switcher = true
        cfg.book_switcher_first = true
        cfg.book_switcher_reader_only = true
        cfg.book_switcher_count = 20
        cfg.book_switcher_hide_finished = false
        cfg.book_switcher_hidden = { ["/books/hidden.epub"] = true }
        cfg.show_book_details = true
        cfg.book_details_first = true
        cfg.page_order = { "buttons", "unknown", "buttons" }
        Store.save(cfg)
        assert.is_true(settings_file.flushed)
        assert.is_true(settings_file.data.show_book_switcher)
        assert.is_true(settings_file.data.book_switcher_reader_only)
        assert.are.equal(8, settings_file.data.book_switcher_count)
        assert.is_false(settings_file.data.book_switcher_hide_finished)
        assert.is_true(settings_file.data.book_switcher_hidden["/books/hidden.epub"])
        assert.is_nil(settings_file.data.show_book_details)
        assert.is_nil(settings_file.data.book_switcher_first)
        assert.is_nil(settings_file.data.book_details_first)
        assert.are.same({ "buttons", "book_switcher" }, settings_file.data.page_order)
        for _i, value in ipairs({ -1, 0, 1, 3.8, 8, 9, "invalid" }) do
            cfg.book_switcher_count = value
            Store.save(cfg)
            assert.are.equal(({ 1, 1, 1, 3, 8, 8, 4 })[_i], cfg.book_switcher_count)
        end
        cfg.book_switcher_hide_finished = "invalid"
        cfg.book_switcher_hidden = false
        Store.save(cfg)
        assert.is_true(cfg.book_switcher_hide_finished)
        assert.are.same({}, cfg.book_switcher_hidden)
    end)

    it("migrates the removed first-page preference into page order", function()
        local settings_file = {
            data = {
                entries = {},
                show_book_switcher = true,
                book_switcher_first = true,
            },
        }
        function settings_file:flush() end
        replace("luasettings", { open = function() return settings_file end })
        replace("config/preset_store", { rootDir = function() return "/settings" end })

        local cfg = require("modules/menu/app_launcher/store").load()
        assert.are.same({ "book_switcher", "buttons" }, cfg.page_order)
        assert.is_nil(cfg.book_switcher_first)
        assert.are.equal(4, cfg.book_switcher_count)
        assert.is_true(cfg.book_switcher_hide_finished)
        assert.are.same({}, cfg.book_switcher_hidden)
    end)

    it("filters recent books before loading covers and fills up to eight slots", function()
        local reload_args
        local freed = 0
        local copied = 0
        local function cover()
            return {
                copy = function()
                    copied = copied + 1
                    return { copied = true }
                end,
                free = function() freed = freed + 1 end,
            }
        end
        replace("readhistory", {
            hist = {
                { file = "/downloads/outside.epub" },
                { file = "/books/cover.JPEG" },
                { file = "/books/finished.epub" },
                { file = "/books/hidden.epub" },
                { file = "/kindle/cache.epub" },
                { file = "/books/one.epub" },
                { file = "/books/missing.epub" },
                { file = "/books/one.epub" },
                { file = "/additional/two.cbz" },
                { file = "/books/three.pdf" },
                { file = "/books/four.epub" },
                { file = "/books/five.epub" },
                { file = "/books/six.epub" },
                { file = "/books/seven.epub" },
                { file = "/books/eight.epub" },
            },
            reload = function(_, value) reload_args = value end,
        })
        replace("libs/libkoreader-lfs", {
            attributes = function(path)
                if path == "/books/missing.epub" or path == "/kindle/cache.epub" then
                    return nil
                end
                return "file"
            end,
        })
        replace("common/paths", {
            isInHomeDir = function(path)
                return path:sub(1, 7) == "/books/"
                    or path:sub(1, 12) == "/additional/"
            end,
        })
        replace("common/book_status", {
            isImageFile = function(path) return path:lower():match("%.jpeg$") ~= nil end,
            getEffectiveStatusFromFile = function(path)
                return path == "/books/finished.epub" and "complete" or "reading"
            end,
        })
        replace("bookinfomanager", {
            getBookInfo = function(_, path, with_cover)
                assert.is_true(with_cover)
                return {
                    title = path:match("([^/]+)"),
                    authors = "Author",
                    cover_fetched = true,
                    has_cover = true,
                    cover_w = 400,
                    cover_h = 600,
                    cover_bb = cover(),
                }
            end,
        })
        replace("modules/filebrowser/patches/rakuyomi", {
            getMetadata = function(path)
                if path == "/additional/two.cbz" then return { title = "Chapter Two" } end
            end,
        })
        replace("modules/filebrowser/patches/kindle_virtual_library", {
            isBookPath = function(path) return path == "/kindle/cache.epub" end,
        })

        local Page = require("modules/menu/app_launcher/book_switcher_page")
        local cfg = { book_switcher_hidden = { ["/books/hidden.epub"] = true } }
        local books = Page.loadBooks(4, "/books/one.epub", cfg)

        assert.is_false(reload_args)
        assert.are.same({
            "/kindle/cache.epub", "/additional/two.cbz", "/books/three.pdf", "/books/four.epub",
        }, { books[1].path, books[2].path, books[3].path, books[4].path })
        assert.are.equal("Chapter Two", books[2].title)
        assert.are.same({ copied = true }, books[1].cover_bb)
        assert.are.equal(4, copied)
        assert.are.equal(4, freed)
        books = Page.loadBooks(8, "/books/one.epub", cfg)
        assert.are.equal(8, #books)
        assert.are.equal("/books/eight.epub", books[8].path)
        cfg.book_switcher_hidden["/kindle/cache.epub"] = true
        books = Page.loadBooks(4, "/books/one.epub", cfg)
        assert.are.equal("/additional/two.cbz", books[1].path)
        assert.are.equal("/books/five.epub", books[4].path)
        cfg.book_switcher_hide_finished = false
        books = Page.loadBooks(1, "/books/one.epub", cfg)
        assert.are.equal(1, #books)
        assert.are.equal("/books/finished.epub", books[1].path)
    end)

    it("includes history books a book source owns or read elsewhere, without a file", function()
        replace("readhistory", {
            hist = {
                { file = "/books/missing.epub" },
                { file = "/books/cloud-1.epub" },
                { file = "/books/one.epub" },
            },
        })
        replace("libs/libkoreader-lfs", {
            attributes = function(path)
                if path == "/books/one.epub" then return "file" end
            end,
        })
        replace("common/paths", {
            isInHomeDir = function(path) return path:sub(1, 7) == "/books/" end,
        })
        replace("common/book_status", {
            isImageFile = function() return false end,
            getEffectiveStatusFromFile = function() return "reading" end,
        })
        replace("bookinfomanager", { getBookInfo = function() return nil end })
        replace("modules/filebrowser/patches/rakuyomi", { getMetadata = function() end })
        local real_sources = package.loaded["common/book_sources"]
        finally(function()
            package.loaded["common/book_sources"] = real_sources
            package.loaded["modules/menu/app_launcher/book_switcher_page"] = nil -- holds the stub
        end)
        replace("common/book_sources", {
            owns = function(path)
                return path == "/books/cloud-1.epub" or path == "/books/cloud-2.epub"
            end,
            -- A book read elsewhere, from a book source's history.
            mergeHistory = function(hist)
                local merged = { { file = "/books/cloud-2.epub", time = 300 } }
                for _i, entry in ipairs(hist) do merged[#merged + 1] = entry end
                return merged
            end,
        })

        local Page = require("modules/menu/app_launcher/book_switcher_page")
        local books = Page.loadBooks(4, nil, {})

        assert.are.same({ "/books/cloud-2.epub", "/books/cloud-1.epub", "/books/one.epub" },
            { books[1].path, books[2] and books[2].path, books[3] and books[3].path })
        assert.are.equal(3, #books)
    end)

    it("fits one or two rows and handles book taps and removal holds", function()
        local created = {}
        local cover_options = {}
        local banner_cover
        local banner_released
        local opened
        local dialog
        local closed
        local removed
        local InputContainer = widget_class("input", created)
        local names = {
            "ui/widget/container/centercontainer",
            "ui/widget/horizontalgroup",
            "ui/widget/horizontalspan",
            "ui/widget/textboxwidget",
            "ui/widget/textwidget",
            "ui/widget/verticalgroup",
        }
        for _i, name in ipairs(names) do replace(name, widget_class(name, created)) end
        replace("ui/widget/container/inputcontainer", InputContainer)
        replace("ui/geometry", { new = function(_, values) return values end })
        replace("ui/gesturerange", widget_class("gesture"))
        replace("ffi/blitbuffer", {
            COLOR_BLACK = "black",
            COLOR_WHITE = "white",
            COLOR_LIGHT_GRAY = "lightgray",
        })
        replace("device", {
            screen = {
                getWidth = function() return 600 end,
                getHeight = function() return 800 end,
                scaleBySize = function(_, value) return value end,
            },
        })
        replace("ui/font", {
            getFace = function(_, name, size) return { name = name, size = size } end,
        })
        replace("ui/uimanager", {
            setDirty = function() end,
            show = function(_self, widget) dialog = widget end,
            close = function(_self, widget) closed = widget end,
        })
        replace("ui/widget/buttondialog", widget_class("dialog"))
        replace("modules/filebrowser/patches/library_font", {
            getFace = function(size) return { size = size } end,
            getFontName = function() return "library" end,
            scaleValue = function(value) return value end,
        })
        replace("modules/filebrowser/patches/home/widgets/cover_common", {
            BORDER_SIZE = 2,
            make_cover_widget = function(book, width, height, options)
                cover_options[#cover_options + 1] = {
                    book = book,
                    width = width,
                    height = height,
                    options = options,
                }
                return widget_class("cover"):new{ width = width, height = height }
            end,
        })
        replace("gettext", function(text) return text end)
        local badged, badged_config = {}, nil
        replace("common/source_badge", {
            get = function(path) if path == "/books/two.epub" then return { icon = "/cloud.svg" } end end,
            decorate = function(_frame, path, config)
                badged[#badged + 1] = path
                badged_config = config
            end,
        })
        rawset(_G, "__ZEN_UI_SET_OPENING_BANNER_COVER", function(cover)
            banner_cover = cover
            return true
        end)
        rawset(_G, "__ZEN_UI_CANCEL_OPENING_BANNER", function(suppress_next_open)
            banner_released = suppress_next_open
        end)

        local books = {
            { path = "/books/one.epub", title = "One", authors = "First" },
            { path = "/books/two.epub", title = "Two", authors = "Second" },
            { path = "/books/three.epub", title = "Three", authors = "Third" },
            { path = "/books/four.epub", title = "Four", authors = "Fourth" },
        }
        local Page = require("modules/menu/app_launcher/book_switcher_page")
        local options = {
            width = 600,
            height = 500,
            books = books,
            config = {
                features = { browser_cover_mosaic_uniform = false },
                mosaic_title_strip = { show_title = true, show_author = true },
            },
            open_book = function(path, cover, release_cover)
                release_cover()
                opened = {
                    path = path,
                    cover = cover,
                    banner = banner_cover,
                    released = banner_released,
                }
            end,
            remove_book = function(path) removed = path end,
        }
        local panel, refs = Page.build(options)

        assert.is_table(panel)
        assert.are.equal(16, panel[1].width)
        assert.are.equal(4, #refs.buttons)
        assert.are.equal(4, #refs.layout_rows[1])
        assert.is_false(cover_options[1].options.uniform)
        -- Every cover asks for a book source's badge when it paints, so a
        -- badge a source gives after the switcher was built still shows.
        cover_options[1].options.decorate({})
        cover_options[2].options.decorate({})
        assert.are.same({ "/books/one.epub", "/books/two.epub" }, badged)
        -- In the switcher's own config (its badge colours and size).
        assert.are.equal(options.config, badged_config)
        assert.are.equal(144, refs.buttons[1].widget.width)
        assert.are.equal(140, cover_options[1].width)
        assert.are.equal(196, cover_options[1].height)
        assert.are.equal(232, refs.buttons[1].widget.height)
        assert.is_true(cover_options[1].height <= refs.buttons[1].widget[1][1].dimen.h)
        refs.buttons[2].callback()
        assert.are.equal(books[2].path, opened.path)
        assert.are.equal(opened.cover, opened.banner)
        assert.is_true(opened.released)
        local selected = opened
        assert.is_true(refs.buttons[3].widget:onHoldSelect())
        assert.are.equal("hold", refs.buttons[3].widget.ges_events.HoldSelect[1].ges)
        assert.is_nil(dialog.title)
        assert.are.equal(1, #dialog.buttons)
        assert.are.equal(1, #dialog.buttons[1])
        assert.are.equal("\u{E855}  Remove", dialog.buttons[1][1].text)
        assert.are.equal("left", dialog.buttons[1][1].align)
        assert.are.equal(20, dialog.buttons[1][1].font_size)
        assert.are.equal("library", dialog.buttons[1][1].font_face)
        assert.is_nil(removed)
        dialog.buttons[1][1].callback()
        assert.are.equal(dialog, closed)
        assert.are.equal(books[3].path, removed)
        assert.are.equal(selected, opened)
        refs.buttons[2].hold_callback()
        assert.is_nil(dialog.title)

        for index = 5, 9 do
            books[index] = { path = "/books/" .. index .. ".epub", title = tostring(index) }
        end
        options.height = 350
        for count = 1, 8 do
            options.launcher_config = { book_switcher_count = count }
            panel, refs = Page.build(options)
            assert.are.equal(count, #refs.buttons)
            assert.are.equal(count > 4 and 2 or 1, #refs.layout_rows)
            assert.are.equal(math.min(count, 4), #refs.layout_rows[1])
            if count > 4 then assert.are.equal(count - 4, #refs.layout_rows[2]) end
            local total_h = 0
            for _i, widget in ipairs(panel) do
                total_h = total_h + widget:getSize().h
            end
            assert.is_true(total_h <= options.height)
        end
    end)
end)
