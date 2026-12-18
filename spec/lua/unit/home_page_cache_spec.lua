local group_paths_by_series = require("common/db_bookinfo").groupPathsBySeries

describe("home data and book caches", function()
    local doc_open_count
    local original_db_connection
    local history_reload_count
    local status_lookup_count
    local stable_contexts
    local favorite_lookup_count
    local history_items
    local book_info_reads
    local stats_query_count
    local top_menu_count
    local resolved_status

    before_each(function()
        _G.__ZEN_UI_LAST_READ_FILE = nil
        doc_open_count = 0
        history_reload_count = 0
        status_lookup_count = 0
        stable_contexts = {}
        favorite_lookup_count = 0
        book_info_reads = 0
        stats_query_count = 0
        top_menu_count = 0
        resolved_status = "reading"
        history_items = { { file = "/library/alpha.epub" } }

        ZenSpec.replace("config/manager", { get = function() return {} end })
        ZenSpec.replace("ffi/blitbuffer", { COLOR_WHITE = "white", COLOR_BLACK = "black" })
        ZenSpec.replace("device", {
            screen = {
                getWidth = function() return 600 end,
                getHeight = function() return 900 end,
            },
        })
        ZenSpec.replace("apps/filemanager/filemanager", {
            instance = {
                menu = {
                    onShowMenu = function()
                        top_menu_count = top_menu_count + 1
                        return true
                    end,
                },
            },
        })
        ZenSpec.replace("ui/uimanager", {
            nextTick = function(_self, callback) callback() end,
            scheduleIn = function() end,
        })
        ZenSpec.replace("modules/filebrowser/patches/home/home_quotes", {})
        ZenSpec.replace("modules/filebrowser/patches/home/home_presets", {
            featuredSourceKey = function(source)
                local kind = type(source) == "table" and source.kind or source
                if kind == "custom" then return "custom_featured" end
                if kind == "to_be_read" then return "to_be_read" end
                return "recently_read"
            end,
        })
        ZenSpec.replace("common/reading_goals", {})
        -- Keep the stats-change signature off the real datastorage.
        original_db_connection = package.loaded["common/db_connection"]
        ZenSpec.replace("common/db_connection", {
            getStatsDbPath = function() return "/data/statistics.sqlite3" end,
        })
        ZenSpec.replace("common/db_stats", {
            queryHomeStats = function(_fields, exclude_cbz_cbr)
                stats_query_count = stats_query_count + 1
                return { today_pages = exclude_cbz_cbr and 7 or 12 }
            end,
        })
        ZenSpec.replace("config/preset_store", {})
        ZenSpec.replace("modules/filebrowser/patches/home/components/registry", {
            get = function(id) return { id = id } end,
            list = function() return {} end,
            setRefreshCallback = function() end,
        })
        ZenSpec.replace("modules/filebrowser/patches/standalone_page", {})
        ZenSpec.replace("common/shared_state", {
            register = function() return {} end,
            registerLoader = function() end,
        })
        ZenSpec.replace("common/title_sort", {
            key = function(value) return tostring(value) end,
            comparator = function()
                return function(first, second) return tostring(first) < tostring(second) end
            end,
        })
        ZenSpec.replace("common/widget_resources", {})
        ZenSpec.replace("common/ui/background", { tile_bg = function(color) return color end })
        ZenSpec.replace("common/cover_decode_cache", {
            getFreshMetadata = function() end,
        })
        ZenSpec.replace("common/cover_render_cache", {
            hasExact = function() return false end,
            renderShared = function(_self, _path, source) return source, true end,
            releaseShared = function() return true end,
            releaseOnFree = ZenSpec.releaseOnFree,
        })

        local doc = {
            readSetting = function(_, key)
                if key == "percent_finished" then return 0.25 end
                if key == "summary" then return { status = "reading" } end
                if key == "stats" then return { pages = 400 } end
            end,
        }
        ZenSpec.replace("docsettings", {
            findSidecarFile = function(_, path) return path .. ".sdr/metadata.lua" end,
            hasSidecarFile = function() return true end,
            open = function()
                doc_open_count = doc_open_count + 1
                return doc
            end,
        })
        ZenSpec.replace("libs/libkoreader-lfs", {
            attributes = function(_path, key)
                if key == "mode" then return "file" end
                if key == "modification" then return 1 end
                return { mode = "file", modification = 1 }
            end,
        })
        ZenSpec.replace("bookinfomanager", {
            getBookInfo = function()
                book_info_reads = book_info_reads + 1
                return {
                    title = "Alpha", authors = "Author", pages = 400,
                    cover_fetched = true, ignore_cover = true,
                }
            end,
        })
        ZenSpec.replace("modules/filebrowser/patches/rakuyomi", {
            getMetadata = function() end,
        })
        ZenSpec.replace("modules/filebrowser/patches/kindle_virtual_library", {
            isBookPath = function() return false end,
            getBookPaths = function() return {} end,
        })
        ZenSpec.replace("readhistory", {
            hist = history_items,
            reload = function() history_reload_count = history_reload_count + 1 end,
        })
        ZenSpec.replace("readcollection", {
            isFileInCollections = function()
                favorite_lookup_count = favorite_lookup_count + 1
                return true
            end,
        })
        ZenSpec.replace("common/paths", {
            getHomeDir = function() return "/library" end,
            normPath = function(path) return path end,
            isInHomeDir = function(path)
                return path == "/library" or path:sub(1, 9) == "/library/"
            end,
        })
        ZenSpec.replace("common/book_status", {
            isImageFile = function() return false end,
            includeNewInTBREnabled = function() return false end,
            getEffectiveStatus = function(status, percent_finished)
                if status then return status end
                return percent_finished and "reading" or "new"
            end,
            getComputedStatus = function() return "reading" end,
            getDisplayStatus = function(_path, status) return status end,
            getFileStatusData = function(path)
                status_lookup_count = status_lookup_count + 1
                local doc_settings = require("docsettings"):open(path)
                return {
                    status = resolved_status,
                    percent_finished = 0.25,
                    effective_status = resolved_status,
                    doc_settings = doc_settings,
                }
            end,
            getEffectiveStatusFromFile = function()
                status_lookup_count = status_lookup_count + 1
                return "reading"
            end,
        })
        ZenSpec.replace("common/tbr_index", {
            refreshPath = function() end,
        })
        ZenSpec.replace("common/utils", {
            getStablePageCount = function(_path, fallback, context)
                stable_contexts[#stable_contexts + 1] = context
                return fallback
            end,
        })
        ZenSpec.unload("common/memory_policy")
        ZenSpec.unload("modules/filebrowser/patches/home_page")
    end)

    after_each(function()
        _G.__ZEN_UI_LAST_READ_FILE = nil
        _G.__ZEN_UI_RAKUYOMI = nil
        package.loaded["common/db_connection"] = original_db_connection
    end)

    local function get_home_module(apply)
        for i = 1, 20 do
            local name, value = debug.getupvalue(apply, i)
            if not name then break end
            if name == "register_home_api" then
                for j = 1, 20 do
                    local child_name, child_value = debug.getupvalue(value, j)
                    if not child_name then break end
                    if child_name == "M" then return child_value end
                end
            end
        end
        error("home module upvalue not found")
    end

    local function get_build_data_provider(Home)
        for i = 1, 80 do
            local name, value = debug.getupvalue(Home.showHomeView, i)
            if not name then break end
            if name == "build_data_provider" then return value end
        end
        error("build_data_provider upvalue not found")
    end

    local function get_compute_row_heights(Home)
        local build_home_content
        for i = 1, 80 do
            local name, value = debug.getupvalue(Home.showHomeView, i)
            if not name then break end
            if name == "build_home_content" then build_home_content = value; break end
        end
        for i = 1, 80 do
            local name, value = debug.getupvalue(build_home_content, i)
            if not name then break end
            if name == "compute_row_heights" then return value, build_home_content end
        end
        error("compute_row_heights upvalue not found")
    end

    local function get_request_home_repaint(Home)
        for i = 1, 80 do
            local name, value = debug.getupvalue(Home.showHomeView, i)
            if not name then break end
            if name == "request_home_repaint" then return value end
        end
        error("request_home_repaint upvalue not found")
    end

    local function get_refresh_home_clock_widgets(Home)
        for i = 1, 80 do
            local name, value = debug.getupvalue(Home.showHomeView, i)
            if not name then break end
            if name == "refresh_home_clock_widgets" then return value end
        end
        error("refresh_home_clock_widgets upvalue not found")
    end

    local function get_install_home_key_handlers(Home)
        for i = 1, 80 do
            local name, value = debug.getupvalue(Home.showHomeView, i)
            if not name then break end
            if name == "install_home_key_handlers" then return value end
        end
        error("install_home_key_handlers upvalue not found")
    end

    local function set_home_menu(Home, menu)
        for i = 1, 40 do
            local name = debug.getupvalue(Home.isActiveOnTop, i)
            if not name then break end
            if name == "_home_menu" then
                debug.setupvalue(Home.isActiveOnTop, i, menu)
                return
            end
        end
        error("home menu upvalue not found")
    end

    it("refreshes date-dependent Home once per day but allows explicit refreshes", function()
        local Home = get_home_module(require("modules/filebrowser/patches/home_page"))
        for index = 1, 30 do
            local name = debug.getupvalue(Home.refreshDateDependentActive, index)
            if name == "load_zen_config" then
                debug.setupvalue(Home.refreshDateDependentActive, index, function() return {} end)
            elseif name == "ensure_home_cfg" then
                debug.setupvalue(Home.refreshDateDependentActive, index, function() return {} end)
            elseif name == "resolve_rows" then
                debug.setupvalue(Home.refreshDateDependentActive, index,
                    function() return { { id = "quotes" } } end)
            end
        end
        local rebuilds = 0
        local menu = {
            _zen_home_built_day = os.date("%Y-%j"),
            _home_rebuild = function(self)
                rebuilds = rebuilds + 1
                self._zen_home_built_day = os.date("%Y-%j")
            end,
        }
        set_home_menu(Home, menu)
        require("ui/uimanager")._window_stack = { { widget = menu } }

        assert.is_false(Home.refreshDateDependentActive())
        menu._zen_home_built_day = "1900-001"
        assert.is_true(Home.refreshDateDependentActive())
        assert.is_false(Home.refreshDateDependentActive())
        assert.is_true(Home.refreshDateDependentActive(true))
        assert.are.equal(2, rebuilds)
    end)

    it("keeps shifted goal rows inside the focus border", function()
        local Home = get_home_module(require("modules/filebrowser/patches/home_page"))
        local build_home_content = select(2, get_compute_row_heights(Home))
        local wrap_home_focus_target
        for i = 1, 80 do
            local name, value = debug.getupvalue(build_home_content, i)
            if name == "wrap_home_focus_target" then wrap_home_focus_target = value; break end
        end
        assert.is_function(wrap_home_focus_target)
        ZenSpec.replace("ui/widget/container/framecontainer", {
            new = function(_self, frame)
                function frame:getSize() return { w = self.width, h = self.height } end
                function frame:paintTo() end
                return frame
            end,
        })

        for goal_count = 1, 4 do
            for _i, shift in ipairs({ -24, 0, 24 }) do
                local bounds = { top = 8, bottom = goal_count * 40 - 8, shift = shift }
                local target = { width = 600, height = 160, content_bounds = bounds }
                local menu = {}
                local frame = wrap_home_focus_target(menu, target, {})
                menu._zen_home_focus_id = target.id
                local rects = {}
                frame:paintTo({ paintRect = function(_bb, x, y, w, h)
                    rects[#rects + 1] = { x = x, y = y, w = w, h = h }
                end }, 10, 100)

                assert.is_true(rects[1].y <= 100 + bounds.top + shift - 2)
                assert.is_true(rects[2].y >= 100 + bounds.bottom + shift)
                assert.are.equal(600, rects[1].w)
                if shift == 0 then
                    assert.are.equal(100, rects[1].y)
                    assert.are.equal(259, rects[2].y)
                end
            end
        end
    end)

    it("does not erase shifted book content when painting the goals row", function()
        ZenSpec.unload("common/ui/background")
        ZenSpec.replace("ui/widget/imagewidget", {})
        ZenSpec.replace("libs/libkoreader-lfs", {})
        ZenSpec.replace("apps/filemanager/filemanagerutil", {})
        local screen = require("device").screen
        function screen:scaleBySize(value) return value end
        local function widget_class(kind)
            return { new = function(_self, widget)
                function widget:getSize()
                    if self.dimen then return self.dimen end
                    if kind == "span" then return { w = 0, h = self.width } end
                    local w, h = 0, 0
                    for _i, child in ipairs(self) do
                        local size = child:getSize()
                        w = math.max(w, size.w)
                        h = kind == "vertical" and h + size.h or math.max(h, size.h)
                    end
                    return { w = self.width or w, h = self.height or h }
                end
                function widget:paintTo(bb, x, y)
                    local size = self:getSize()
                    if self.background then bb:paintRect(x, y, size.w, size.h, self.background) end
                    for _i, child in ipairs(self) do
                        if child.paintTo then child:paintTo(bb, x, y) end
                        if kind == "vertical" then y = y + child:getSize().h end
                    end
                end
                return widget
            end }
        end
        ZenSpec.replace("ui/widget/container/framecontainer", widget_class("frame"))
        ZenSpec.replace("ui/widget/horizontalgroup", widget_class("horizontal"))
        ZenSpec.replace("ui/widget/horizontalspan", widget_class("span"))
        ZenSpec.replace("ui/widget/verticalgroup", widget_class("vertical"))
        ZenSpec.replace("ui/widget/verticalspan", widget_class("span"))
        ZenSpec.replace("ui/font", { getFace = function() return {} end })
        ZenSpec.replace("modules/filebrowser/patches/home/components/registry", {
            layoutUnits = function() return { 4, 6 } end,
            gridHeights = function() return { 400, 484 } end,
            equalSpacingShifts = function() return { 60, 0 } end,
            setRefreshCallback = function() end,
        })
        ZenSpec.unload("modules/filebrowser/patches/home_page")
        local Home = get_home_module(require("modules/filebrowser/patches/home_page"))
        local build_home_content = select(2, get_compute_row_heights(Home))
        local rows = {}
        for i, id in ipairs({ "featured", "reading_goals" }) do
            rows[i] = { id = id, build = function(ctx)
                local shift = 0
                local top = id == "featured" and 350 or 200
                ctx.setContentBounds{
                    top = top, bottom = top + 40,
                    set_shift = function(value) shift = value end,
                }
                return require("ui/widget/container/framecontainer"):new{
                    width = ctx.width, height = ctx.height, background = "white",
                    {
                        getSize = function() return { w = ctx.width, h = ctx.height } end,
                        paintTo = function(_self, bb, x, y)
                            bb:paintRect(x, y + top + shift, ctx.width, 40, "black")
                        end,
                    },
                }
            end }
        end
        local content = build_home_content({ height = 900, dimen = { h = 900 } }, {},
            { show_status_bar = false, modules = {} }, rows, {})
        local pixel
        content:paintTo({ paintRect = function(_bb, _x, y, _w, h, color)
            if y <= 424 and y + h > 424 then pixel = color end
        end }, 0, 0)

        assert.are.equal("black", pixel)
    end)

    it("opens the file context menu when holding a recent Rakuyomi manga from Home", function()
        local file, held, loaded = "/data/rakuyomi/tmpfs/chapter.cbz", {}, {}
        local fm = require("apps/filemanager/filemanager").instance
        fm.file_chooser = { showFileDialog = function(_self, item) held[#held + 1] = item end }
        require("modules/filebrowser/patches/rakuyomi").loadRecentDetails = function(path)
            loaded[#loaded + 1] = path
            return path == file
        end
        local Widget = { new = function(_self, values) return values end }
        for _i, name in ipairs({ "ui/widget/horizontalgroup", "ui/widget/horizontalspan",
                "ui/widget/verticalgroup", "ui/widget/verticalspan", "ui/widget/container/framecontainer",
                "ui/widget/container/inputcontainer", "ui/gesturerange" }) do
            ZenSpec.replace(name, Widget)
        end
        ZenSpec.replace("ui/font", { getFace = function() return {} end })
        ZenSpec.replace("apps/filemanager/filemanagerutil", {})
        require("device").screen.scaleBySize = function(_self, value) return value end
        require("common/ui/background").clearWhiteBackgrounds = function() end
        require("modules/filebrowser/patches/home/components/registry").gridHeights = function() return { 900 } end
        local Home = get_home_module(require("modules/filebrowser/patches/home_page"))
        local build_home_content = select(2, get_compute_row_heights(Home))
        local rows = {{ id = "featured", build = function(ctx)
            assert.is_true(ctx.showBookMenu(file, "recently_read"))
            assert.is_true(ctx.showBookMenu("/library/alpha.epub", "recently_read"))
            return { paintTo = function() end }
        end }}
        build_home_content({ height = 900, dimen = { h = 900 } },
            { rakuyomi = { recent_series = {{ file = file }} } },
            { show_status_bar = false, modules = {} }, rows, {})
        assert.same({ file, "/library/alpha.epub" }, loaded)
        assert.equals(file, held[1].path)
        assert.is_true(held[1]._zen_rakuyomi_book)
        assert.is_true(held[1]._zen_hide_edit)
        assert.is_false(held[1]._zen_is_history)
        assert.is_true(held[2]._zen_is_history)
        assert.is_false(held[2]._zen_hide_edit)
    end)

    it("passes history context to a book source's menu when holding a recent book on Home", function()
        local file, passed = "/mnt/us/documents/kindle-book.azw3", {}
        local BookSources = require("common/book_sources")
        local orig_show = BookSources.showContextMenu
        finally(function() BookSources.showContextMenu = orig_show end)
        BookSources.showContextMenu = function(_menu, item)
            passed[#passed + 1] = item
            return item.path == file
        end
        local fm = require("apps/filemanager/filemanager").instance
        fm.file_chooser = { showFileDialog = function() error("source should handle its book") end }
        local Widget = { new = function(_self, values) return values end }
        for _i, name in ipairs({ "ui/widget/horizontalgroup", "ui/widget/horizontalspan",
                "ui/widget/verticalgroup", "ui/widget/verticalspan", "ui/widget/container/framecontainer",
                "ui/widget/container/inputcontainer", "ui/gesturerange" }) do
            ZenSpec.replace(name, Widget)
        end
        ZenSpec.replace("ui/font", { getFace = function() return {} end })
        ZenSpec.replace("apps/filemanager/filemanagerutil", {})
        require("device").screen.scaleBySize = function(_self, value) return value end
        require("common/ui/background").clearWhiteBackgrounds = function() end
        require("modules/filebrowser/patches/home/components/registry").gridHeights = function() return { 900 } end
        local Home = get_home_module(require("modules/filebrowser/patches/home_page"))
        local build_home_content = select(2, get_compute_row_heights(Home))
        local rows = {{ id = "featured", build = function(ctx)
            assert.is_true(ctx.showBookMenu(file, "recently_read"))
            assert.is_true(ctx.showBookMenu(file, "kindle"))
            return { paintTo = function() end }
        end }}
        build_home_content({ height = 900, dimen = { h = 900 } }, {},
            { show_status_bar = false, modules = {} }, rows, {})
        assert.equals(2, #passed)
        assert.is_true(passed[1]._zen_is_history)
        assert.equals(file, passed[1]._zen_history_path)
        assert.is_false(passed[2]._zen_is_history)
        assert.is_nil(passed[2]._zen_history_path)
    end)

    it("keeps preset row heights on their original grids", function()
        ZenSpec.replace("modules/filebrowser/patches/home/components/registry", {
            layoutUnits = function(rows)
                return #rows == 2 and { 4, 6 } or { 3.5, 1, 4, 1.5 }
            end,
            gridHeights = function(units)
                if #units == 2 then
                    assert.are.same({ 4, 6 }, units)
                    return { 394, 596 }
                end
                assert.are.same({ 3.5, 1, 4, 1.5 }, units)
                return { 344, 91, 394, 141 }
            end,
            get = function(id) return { id = id } end,
            list = function() return {} end,
            setRefreshCallback = function() end,
        })
        ZenSpec.unload("modules/filebrowser/patches/home_page")
        local Home = get_home_module(require("modules/filebrowser/patches/home_page"))
        local compute_row_heights = get_compute_row_heights(Home)
        local rows = {
            { id = "featured", preferredHeight = function() return 600 end },
            { id = "strip", preferredHeight = function() return 600 end },
        }
        local bookshelf = compute_row_heights(rows, 1000, 10, 10, 600, {}, {}, {})
        local default = compute_row_heights({
            { id = "featured" },
            { id = "stats_triplet" },
            { id = "strip" },
            { id = "quotes" },
        }, 1000, 10, 10, 600, {}, {}, {})

        assert.are.same({ 394, 596 }, { bookshelf[1].h, bookshelf[2].h })
        assert.are.same({ 344, 91, 394, 141 },
            { default[1].h, default[2].h, default[3].h, default[4].h })
    end)

    it("repaints only the requested regions of a Home clock widget", function()
        local repaints = {}
        local dirty = {}
        local cleared = {}
        local UIManager = {
            _window_stack = {},
            nextTick = function(_self, callback) callback() end,
            scheduleIn = function() end,
            widgetRepaint = function(_self, widget, x, y)
                repaints[#repaints + 1] = { widget = widget, x = x, y = y }
            end,
            setDirty = function(_self, widget, mode, region, dither)
                dirty[#dirty + 1] = {
                    widget = widget, mode = mode, region = region, dither = dither,
                }
            end,
        }
        ZenSpec.replace("ui/uimanager", UIManager)
        ZenSpec.replace("ui/geometry", {
            new = function(_self, values) return values end,
        })
        ZenSpec.replace("device", {
            screen = {
                getWidth = function() return 600 end,
                getHeight = function() return 900 end,
                bb = {
                    paintRect = function(_self, x, y, w, h, color)
                        cleared[#cleared + 1] = { x, y, w, h, color }
                    end,
                },
            },
        })
        ZenSpec.replace("common/ui/background", {
            tile_bg = function(color) return color end,
            library_path = function() return "" end,
        })
        ZenSpec.unload("modules/filebrowser/patches/home_page")

        local Home = get_home_module(require("modules/filebrowser/patches/home_page"))
        local refresh_home_clock_widgets = get_refresh_home_clock_widgets(Home)
        local widget = { dimen = { x = 10, y = 20, w = 30, h = 40 } }
        local home = {
            dithered = true,
            _zen_home_clock_refreshers = {{
                refresh = function()
                    return true, {
                        { x = 1, y = 2, w = 3, h = 4 },
                        { x = 20, y = 5, w = 6, h = 7 },
                    }
                end,
                widget = widget,
            }},
        }
        set_home_menu(Home, home)
        UIManager._window_stack = {{ widget = home }}

        refresh_home_clock_widgets(home)

        assert.are.same({{ widget = widget, x = 10, y = 20 }}, repaints)
        assert.are.same({
            { 11, 22, 3, 4, "white" },
            { 30, 25, 6, 7, "white" },
        }, cleared)
        assert.are.equal(2, #dirty)
        assert.are.same({ x = 11, y = 22, w = 3, h = 4 }, dirty[1].region)
        assert.are.same({ x = 30, y = 25, w = 6, h = 7 }, dirty[2].region)
        for _i, entry in ipairs(dirty) do
            assert.is_nil(entry.widget)
            assert.are.equal("ui", entry.mode)
            assert.is_true(entry.dither)
        end
    end)

    it("focuses every strip control and activates it with OK or Enter", function()
        local Home = get_home_module(require("modules/filebrowser/patches/home_page"))
        local install_home_key_handlers = get_install_home_key_handlers(Home)
        local activated = {}
        local contexted = {}
        local targets = {}
        for index, name in ipairs({ "recent", "to_be_read", "books", "search" }) do
            targets[index] = {
                id = index,
                index = index,
                key = "strip-control:" .. name,
                row_order = 10,
                col = index,
                activate = function()
                    activated[#activated + 1] = name
                    return true
                end,
                context = function()
                    contexted[#contexted + 1] = name
                    return true
                end,
            }
        end
        local pending
        local UIManager = require("ui/uimanager")
        UIManager.setDirty = function() end
        UIManager.scheduleIn = function(_self, _delay, callback)
            pending = callback
        end
        UIManager.unschedule = function(_self, callback)
            if pending == callback then pending = nil end
        end
        local menu = { _zen_home_focus_targets = targets }
        install_home_key_handlers(menu)

        assert.are.same({ "Menu" }, menu.key_events.ZenHomeContext[1])
        assert.is_true(menu:onZenHomeContext())
        assert.are.equal(1, top_menu_count)
        assert.are.same({ "Enter" }, menu.key_events.ZenNavbarConfirm[3])
        assert.is_true(menu:onZenNavbarFocusRight())
        assert.are.equal("strip-control:recent", menu._zen_home_focus_key)
        assert.is_true(menu:onZenNavbarConfirm())

        local function key(name)
            return {
                match = function(_self, sequence) return sequence[1] == name end,
            }
        end
        assert.is_true(menu:onKeyRelease(key("Press")))
        assert.is_true(menu:onKeyPress(key("Right")))
        assert.are.equal("strip-control:to_be_read", menu._zen_home_focus_key)
        assert.is_true(menu:onKeyPress(key("Enter")))
        assert.is_true(menu:onKeyRelease(key("Enter")))

        assert.is_true(menu:onFocusMove({ 1, 0 }))
        assert.are.equal("strip-control:books", menu._zen_home_focus_key)
        assert.is_true(menu:onZenNavbarConfirm())
        assert.is_function(pending)
        pending()
        assert.are.same({ "books" }, contexted)
        assert.is_true(menu:onKeyRelease(key("Enter")))
        assert.is_true(menu:onKeyPress("Right"))
        assert.are.equal("strip-control:search", menu._zen_home_focus_key)
        assert.is_true(menu:onKeyPress("Press"))
        assert.is_true(menu:onKeyRelease("Press"))
        assert.are.same({ "recent", "to_be_read", "search" }, activated)
    end)

    it("routes physical page turns to the active book strip", function()
        local Home = get_home_module(require("modules/filebrowser/patches/home_page"))
        local install_home_key_handlers = get_install_home_key_handlers(Home)
        local fallback = {}
        local menu = {
            onNextPage = function()
                fallback[#fallback + 1] = "next"
                return "next fallback"
            end,
            onPrevPage = function()
                fallback[#fallback + 1] = "previous"
                return "previous fallback"
            end,
        }
        install_home_key_handlers(menu)

        assert.are.equal("next fallback", menu:onNextPage())
        assert.are.equal("previous fallback", menu:onPrevPage())
        assert.are.same({ "next", "previous" }, fallback)

        local shifted = {}
        menu._zen_home_strip_page_handler = function(direction)
            shifted[#shifted + 1] = direction
            return false
        end
        assert.is_true(menu:onNextPage())
        assert.is_true(menu:onPrevPage())
        assert.are.same({ "next", "previous" }, shifted)
        assert.are.same({ "next", "previous" }, fallback)
    end)

    it("reports quote selection and layout work separately", function()
        ZenSpec.replace("modules/filebrowser/patches/home/home_quotes", {
            selectQuote = function()
                return { text = "Measured quote" }, {
                    annotation_ms = 12.3,
                    annotation_books = 23,
                    annotation_cache_hits = 0,
                    annotation_cache_misses = 1,
                    sidecar_cache_hits = 4,
                    sidecar_cache_misses = 2,
                    state_writes = 1,
                }
            end,
        })
        ZenSpec.unload("modules/filebrowser/patches/home_page")
        local Home = get_home_module(require("modules/filebrowser/patches/home_page"))
        local provider = get_build_data_provider(Home)({}, { quotes = {} })
        provider:resetPerformanceStats()

        assert.are.equal("Measured quote", provider:getCurrentQuote().text)
        provider:recordQuoteLayout(45.6, false, 9)
        local perf = provider:getPerformanceStats()

        assert.is_number(perf.quote_select_ms)
        assert.are.equal(12.3, perf.quote_annotation_ms)
        assert.are.equal(23, perf.quote_annotation_books)
        assert.are.equal(0, perf.quote_annotation_cache_hits)
        assert.are.equal(1, perf.quote_annotation_cache_misses)
        assert.are.equal(4, perf.quote_sidecar_cache_hits)
        assert.are.equal(2, perf.quote_sidecar_cache_misses)
        assert.are.equal(1, perf.quote_state_writes)
        assert.are.equal(45.6, perf.quote_layout_ms)
        assert.are.equal(0, perf.quote_layout_cache_hits)
        assert.are.equal(1, perf.quote_layout_cache_misses)
        assert.are.equal(9, perf.quote_layout_probes)
    end)

    it("refreshes only the quotes row when stepping quotes", function()
        ZenSpec.replace("modules/filebrowser/patches/home/home_quotes", {
            stepQuote = function(_cfg, delta) return { text = "Quote " .. delta } end,
        })
        ZenSpec.unload("modules/filebrowser/patches/home_page")
        local Home = get_home_module(require("modules/filebrowser/patches/home_page"))
        local rebuilds, refreshes = 0, 0
        set_home_menu(Home, { _home_rebuild = function() rebuilds = rebuilds + 1 end })
        local provider = get_build_data_provider(Home)({}, { quotes = {} })

        provider:nextQuote(function() refreshes = refreshes + 1 end)
        assert.are.equal("Quote 1", provider:getCurrentQuote().text)
        assert.are.same({ 1, 0 }, { refreshes, rebuilds })

        provider:prevQuote()
        assert.are.equal("Quote -1", provider:getCurrentQuote().text)
        assert.are.same({ 1, 1 }, { refreshes, rebuilds })
    end)

    it("reuses history/status data across providers and opens one sidecar per book miss", function()
        local Home = get_home_module(require("modules/filebrowser/patches/home_page"))
        local build_data_provider = get_build_data_provider(Home)
        local cfg = { browser_cover_badges = {} }
        local dcfg = {
            rows = {
                order = { "strip_recent" },
                enabled = { strip_recent = true },
                max_rows = 1,
            },
            modules = { strip_recent = {} },
        }

        local first = build_data_provider(cfg, dcfg)
        local second = build_data_provider(cfg, dcfg)
        assert.are.equal(1, #first:getBooksForStrip("recently_read", 4, "default", "strip_recent"))
        assert.are.equal(1, #second:getBooksForStrip("recently_read", 4, "default", "strip_recent"))

        assert.are.equal(1, history_reload_count)
        assert.are.equal(1, status_lookup_count)
        assert.are.equal(1, doc_open_count)
        assert.are.equal(1, #stable_contexts)
        assert.is_true(stable_contexts[1].sidecar_checked)
        assert.is_nil(stable_contexts[1].doc_settings)
        assert.is_true(stable_contexts[1].book_info_checked)
        assert.is_table(stable_contexts[1].book_info)
        assert.are.equal(0, favorite_lookup_count)

        table.remove(history_items, 1)
        Home.invalidateBookCache("/library/alpha.epub", true)
        local after_removal = build_data_provider(cfg, dcfg)
        assert.are.equal(0,
            #after_removal:getBooksForStrip("recently_read", 4, "default", "strip_recent"))
        assert.are.equal(2, history_reload_count)
    end)

    it("normalizes Android history paths before validating the file", function()
        history_items[1].file = "/sdcard/alpha.epub"
        ZenSpec.replace("libs/libkoreader-lfs", {
            attributes = function(path, key)
                if path ~= "/storage/emulated/0/alpha.epub" then return nil end
                if key == "mode" then return "file" end
                if key == "modification" then return 1 end
                return { mode = "file", modification = 1 }
            end,
        })
        ZenSpec.replace("common/paths", {
            getHomeDir = function() return "/storage/emulated/0" end,
            normPath = function(path)
                return path:gsub("^/sdcard/", "/storage/emulated/0/")
            end,
            isInHomeDir = function(path)
                return path:sub(1, 20) == "/storage/emulated/0/"
            end,
        })

        local Home = get_home_module(require("modules/filebrowser/patches/home_page"))
        local provider = get_build_data_provider(Home)({ browser_cover_badges = {} }, {
            rows = {
                order = { "featured" },
                enabled = { featured = true },
                max_rows = 1,
            },
            modules = { featured = { default_source = { kind = "recent" } } },
        })

        assert.are.equal("/storage/emulated/0/alpha.epub",
            provider:getFeaturedBook("recently_read", "default").path)
    end)

    it("includes Kindle history outside the configured library in Home widgets", function()
        local kindle_path = "/kindle-cache/book.epub"
        history_items[1].file = kindle_path
        ZenSpec.replace("modules/filebrowser/patches/kindle_virtual_library", {
            isBookPath = function(path) return path == kindle_path end,
        })
        ZenSpec.replace("libs/libkoreader-lfs", {
            attributes = function(path)
                if path ~= kindle_path then return { mode = "file", modification = 1 } end
            end,
        })

        local Home = get_home_module(require("modules/filebrowser/patches/home_page"))
        local provider = get_build_data_provider(Home)({ browser_cover_badges = {} }, {
            rows = { order = { "strip" }, enabled = { strip = true } },
            modules = { strip = {} },
        })

        assert.are.equal(kindle_path,
            provider:getFeaturedBook("recently_read", "default").path)
        assert.are.equal(kindle_path,
            provider:getBooksForStrip("recently_read", 4, "default", "strip")[1].path)
    end)

    it("includes history books a book source owns outside the library, with a file", function()
        -- e.g. a converted Kindle book, read from its cache path
        local cache_path = "/kindle-cache/book.epub"
        history_items[1].file = cache_path
        local real_sources = package.loaded["common/book_sources"]
        finally(function()
            package.loaded["common/book_sources"] = real_sources
            package.loaded["modules/filebrowser/patches/home_page"] = nil -- holds the stub
        end)
        ZenSpec.replace("common/book_sources", {
            owns = function(path) return path == cache_path end,
            mergeHistory = function(hist) return hist end,
        })
        ZenSpec.replace("libs/libkoreader-lfs", {
            attributes = function(_path, key)
                if key == "mode" then return "file" end
                if key == "modification" then return 1 end
                return { mode = "file", modification = 1 }
            end,
        })

        local Home = get_home_module(require("modules/filebrowser/patches/home_page"))
        local provider = get_build_data_provider(Home)({ browser_cover_badges = {} }, {
            rows = { order = { "strip" }, enabled = { strip = true } },
            modules = { strip = {} },
        })

        assert.are.equal(cache_path,
            provider:getFeaturedBook("recently_read", "default").path)
        assert.are.equal(cache_path,
            provider:getBooksForStrip("recently_read", 4, "default", "strip")[1].path)
    end)

    it("includes history books a book source owns in Home widgets, without a file", function()
        local cloud_path = "/storage/emulated/0/cloud-1.epub"
        history_items[1].file = cloud_path
        local real_sources = package.loaded["common/book_sources"]
        finally(function()
            package.loaded["common/book_sources"] = real_sources
            package.loaded["modules/filebrowser/patches/home_page"] = nil -- holds the stub
        end)
        ZenSpec.replace("common/book_sources", {
            owns = function(path) return path == cloud_path end,
            mergeHistory = function(hist) return hist end,
        })
        ZenSpec.replace("libs/libkoreader-lfs", {
            attributes = function(path)
                if path ~= cloud_path then return { mode = "file", modification = 1 } end
            end,
        })

        local Home = get_home_module(require("modules/filebrowser/patches/home_page"))
        local provider = get_build_data_provider(Home)({ browser_cover_badges = {} }, {
            rows = { order = { "strip" }, enabled = { strip = true } },
            modules = { strip = {} },
        })

        assert.are.equal(cloud_path,
            provider:getFeaturedBook("recently_read", "default").path)
        assert.are.equal(cloud_path,
            provider:getBooksForStrip("recently_read", 4, "default", "strip")[1].path)
    end)

    it("keeps a book source's progress without a sidecar, and unknown apart from 0%", function()
        local known
        require("common/book_status").getFileStatusData = function() return known end
        local Home = get_home_module(require("modules/filebrowser/patches/home_page"))
        local build_data_provider = get_build_data_provider(Home)
        local path = "/library/alpha.epub"
        local function get_percent(percent_finished)
            known = { status = "complete", percent_finished = percent_finished }
            Home.invalidateBookCache(path, true)
            local provider = build_data_provider({ browser_cover_badges = {} }, {
                rows = { order = {}, enabled = {} }, modules = {},
            })
            return provider:getBook(path).percent
        end

        assert.are.equal(0.4, get_percent(0.4))
        assert.are.equal(0, get_percent(0))
        assert.is_nil(get_percent(nil))
    end)

    it("shows books a book source says were read elsewhere in Home's history", function()
        local cloud_path = "/storage/emulated/0/cloud-2.epub"
        history_items[1] = { file = "/library/alpha.epub", time = 100 }
        local real_sources = package.loaded["common/book_sources"]
        finally(function()
            package.loaded["common/book_sources"] = real_sources
            package.loaded["modules/filebrowser/patches/home_page"] = nil -- holds the stub
        end)
        ZenSpec.replace("common/book_sources", {
            owns = function(path) return path == cloud_path end,
            mergeHistory = function(hist)
                local merged = { { file = cloud_path, time = 200 } }
                for _i, entry in ipairs(hist) do merged[#merged + 1] = entry end
                return merged
            end,
        })
        ZenSpec.replace("libs/libkoreader-lfs", {
            attributes = function(path, field)
                if path == cloud_path then return nil end
                if field == "mode" then return "file" end
                return { mode = "file", modification = 1 }
            end,
        })

        local Home = get_home_module(require("modules/filebrowser/patches/home_page"))
        local provider = get_build_data_provider(Home)({ browser_cover_badges = {} }, {
            rows = { order = { "strip" }, enabled = { strip = true } },
            modules = { strip = {} },
        })
        local strip = provider:getBooksForStrip("recently_read", 4, "default", "strip")

        assert.are.equal(cloud_path, strip[1].path)
        assert.are.equal("/library/alpha.epub", strip[2].path)
    end)

    it("drops a book from Home's history once its book source no longer has it", function()
        local cloud_path = "/storage/emulated/0/cloud-2.epub"
        local owned = true
        history_items[1] = { file = "/library/alpha.epub", time = 100 }
        local real_sources = package.loaded["common/book_sources"]
        finally(function()
            package.loaded["common/book_sources"] = real_sources
            package.loaded["modules/filebrowser/patches/home_page"] = nil -- holds the stub
        end)
        ZenSpec.replace("common/book_sources", {
            owns = function(path) return owned and path == cloud_path end,
            mergeHistory = function(hist)
                local merged = owned and { { file = cloud_path, time = 200 } } or {}
                for _i, entry in ipairs(hist) do merged[#merged + 1] = entry end
                return merged
            end,
        })
        ZenSpec.replace("libs/libkoreader-lfs", {
            attributes = function(path, field)
                if path == cloud_path then return nil end
                if field == "mode" then return "file" end
                return { mode = "file", modification = 1 }
            end,
        })
        local Home = get_home_module(require("modules/filebrowser/patches/home_page"))
        local provider = get_build_data_provider(Home)({ browser_cover_badges = {} }, {
            rows = { order = { "strip" }, enabled = { strip = true } },
            modules = { strip = {} },
        })
        assert.are.equal(cloud_path,
            provider:getBooksForStrip("recently_read", 4, "default", "strip")[1].path)

        owned = false
        Home.sourcesChanged({ cloud_path })

        assert.are.equal("/library/alpha.epub",
            provider:getBooksForStrip("recently_read", 4, "default", "strip")[1].path)
    end)

    it("drops a deleted book from Home's history when the history only dims it", function()
        local deleted = {}
        history_items[1] = { file = "/library/alpha.epub", time = 300 }
        history_items[2] = { file = "/library/beta.epub", time = 200 }
        history_items[3] = { file = "/library/gamma.epub", time = 100 }
        local ReadHistory = require("readhistory")
        -- KOReader's default: dim the entry, leave history.lua alone.
        ReadHistory.fileDeleted = function(self, path_or_index)
            for _i, entry in ipairs(self.hist) do
                if entry.file == path_or_index then entry.dim = true end
            end
            if self.hist[path_or_index] then self.hist[path_or_index].dim = true end
        end
        ZenSpec.replace("libs/libkoreader-lfs", {
            attributes = function(path, field)
                if deleted[path] then return nil end
                if field == "mode" then return "file" end
                return { mode = "file", modification = 1 }
            end,
        })
        local Home = get_home_module(require("modules/filebrowser/patches/home_page"))
        local provider = get_build_data_provider(Home)({ browser_cover_badges = {} }, {
            rows = { order = { "strip" }, enabled = { strip = true } },
            modules = { strip = {} },
        })
        local function first_recent()
            return provider:getBooksForStrip("recently_read", 4, "default", "strip")[1].path
        end
        assert.are.equal("/library/alpha.epub", first_recent())

        deleted["/library/alpha.epub"] = true
        ReadHistory:fileDeleted("/library/alpha.epub")
        assert.are.equal("/library/beta.epub", first_recent())

        -- Folder and multi-select deletes pass the history index.
        deleted["/library/beta.epub"] = true
        ReadHistory:fileDeleted(2)
        assert.are.equal("/library/gamma.epub", first_recent())
    end)

    it("drops a Home book whose file is gone instead of opening or holding it", function()
        local gone, refreshed = "/library/gone.epub", {}
        ZenSpec.replace("libs/libkoreader-lfs", {
            attributes = function(path, field)
                if path == gone then return nil end
                if field == "mode" then return "file" end
                return { mode = "file", modification = 1 }
            end,
        })
        local fm = require("apps/filemanager/filemanager").instance
        fm.file_chooser = { showFileDialog = function() error("missing book has no menu") end }
        local Widget = { new = function(_self, values) return values end }
        for _i, name in ipairs({ "ui/widget/horizontalgroup", "ui/widget/horizontalspan",
                "ui/widget/verticalgroup", "ui/widget/verticalspan", "ui/widget/container/framecontainer",
                "ui/widget/container/inputcontainer", "ui/gesturerange" }) do
            ZenSpec.replace(name, Widget)
        end
        ZenSpec.replace("ui/font", { getFace = function() return {} end })
        ZenSpec.replace("apps/filemanager/filemanagerutil", {
            openFile = function() error("missing book is not opened") end,
        })
        require("device").screen.scaleBySize = function(_self, value) return value end
        require("common/ui/background").clearWhiteBackgrounds = function() end
        require("modules/filebrowser/patches/home/components/registry").gridHeights = function() return { 900 } end
        local Home = get_home_module(require("modules/filebrowser/patches/home_page"))
        Home.sourcesChanged = function(paths) refreshed[#refreshed + 1] = paths[1] end
        local build_home_content = select(2, get_compute_row_heights(Home))
        local rows = {{ id = "featured", build = function(ctx)
            assert.is_true(ctx.showBookMenu(gone))
            ctx.openBook(gone)
            return { paintTo = function() end }
        end }}
        build_home_content({ height = 900, dimen = { h = 900 } }, {},
            { show_status_bar = false, modules = {} }, rows, {})
        assert.same({ gone, gone }, refreshed)
    end)

    it("keeps local Home books when optional provider calls fail", function()
        history_items[1] = { file = "/kindle/book.kfx", time = 200 }
        history_items[2] = { file = "/library/alpha.epub", time = 100 }
        local function failed() error("provider did not load") end
        ZenSpec.replace("modules/filebrowser/patches/rakuyomi", {
            getRecentSeries = failed, isTmpfsChapterFile = failed, getMetadata = failed,
        })
        ZenSpec.replace("modules/filebrowser/patches/kindle_virtual_library", {
            isBookPath = failed, getBookPaths = failed,
        })
        local Home = get_home_module(require("modules/filebrowser/patches/home_page"))
        local provider = Home.newDataProvider({ browser_cover_badges = {} }, {
            rows = { order = { "strip" }, enabled = { strip = true } }, modules = {},
        })

        assert.same({ "/library/alpha.epub" }, provider:getContinuePaths())
        assert.equals("Alpha", provider:getFeaturedBook("recently_read", "default").title)
        assert.equals("/library/alpha.epub",
            provider:getBooksForStrip("recently_read", 4, "default", "strip")[1].path)
        assert.same({}, provider:getStripItemsForPage({ kind = "kindle" }, 4, "default", "strip"))
    end)

    it("skips a failed manga card when choosing the featured Home book", function()
        local integration = require("modules/filebrowser/patches/rakuyomi")
        local temporary = "/data/rakuyomi/tmpfs/chapter.cbz"
        integration.getRecentSeries = function() return {{ file = temporary, time = 200 }} end
        integration.getRecentBook = function() error("manga provider did not load") end
        integration.isTmpfsChapterFile = function(path) return path == temporary end
        history_items[1].time = 100
        local Home = get_home_module(require("modules/filebrowser/patches/home_page"))
        local provider = Home.newDataProvider({ browser_cover_badges = {} }, { modules = {} })

        assert.equals("/library/alpha.epub", provider:getFeaturedBook("recently_read", "default").path)
        assert.equals("/library/alpha.epub",
            provider:getBooksForStrip("recently_read", 4, "default", "strip")[1].path)
    end)

    it("keeps a Home book when a provider's metadata hook fails", function()
        require("bookinfomanager").getBookInfo = function() error("broken provider metadata hook") end
        local Home = get_home_module(require("modules/filebrowser/patches/home_page"))
        local provider = Home.newDataProvider({ browser_cover_badges = {} }, { modules = {} })

        assert.equals("/library/alpha.epub", provider:getFeaturedBook("recently_read", "default").path)
    end)

    it("excludes Rakuyomi chapters from recent Home books when enabled", function()
        history_items[1].file = "/library/chapter.cbz"
        history_items[2] = { file = "/library/alpha.epub" }
        _G.__ZEN_UI_RAKUYOMI = {
            isChapterFile = function(path) return path == "/library/chapter.cbz" end,
        }

        local Home = get_home_module(require("modules/filebrowser/patches/home_page"))
        local build_data_provider = get_build_data_provider(Home)
        local dcfg = {
            rows = { order = { "strip" }, enabled = { strip = true } },
            modules = { featured = { default_source = { kind = "recent" } }, strip = {} },
        }
        local excluded = build_data_provider({
            browser_cover_badges = {}, rakuyomi = { exclude_from_home = true },
        }, dcfg)
        assert.are.equal("/library/alpha.epub",
            excluded:getFeaturedBook("recently_read", "default").path)
        assert.are.equal("/library/alpha.epub",
            excluded:getBooksForStrip("recently_read", 4, "default", "strip")[1].path)

        local included = build_data_provider({ browser_cover_badges = {} }, dcfg)
        assert.are.equal("/library/chapter.cbz",
            included:getFeaturedBook("recently_read", "default").path)
    end)

    it("always excludes tmpfs chapters from Home history, including paths inside the library", function()
        history_items[1].file = "/library/rakuyomi/tmpfs/current.cbz"
        history_items[2] = { file = "/data/rakuyomi/tmpfs/next.cbz" }
        history_items[3] = { file = "/library/chapter.cbz" }
        history_items[4] = { file = "/library/alpha.epub" }
        require("modules/filebrowser/patches/rakuyomi").isTmpfsChapterFile = function(path)
            return path:find("/rakuyomi/tmpfs/", 1, true) ~= nil
        end
        _G.__ZEN_UI_RAKUYOMI = { isChapterFile = function(path) return path:sub(-4) == ".cbz" end }
        local Home = get_home_module(require("modules/filebrowser/patches/home_page"))
        local build_data_provider = get_build_data_provider(Home)
        local dcfg = { rows = { order = { "strip" }, enabled = { strip = true } }, modules = { strip = {} } }
        for _i, exclude in ipairs({ false, true }) do
            local provider = build_data_provider({ browser_cover_badges = {},
                rakuyomi = { exclude_from_home = exclude } }, dcfg)
            local expected = exclude and { "/library/alpha.epub" }
                or { "/library/chapter.cbz", "/library/alpha.epub" }
            assert.same(expected, provider:getContinuePaths())
            assert.equals(expected[1], provider:getFeaturedBook("recently_read", "default").path)
            local books = provider:getBooksForStrip("recently_read", 4, "default", "strip")
            assert.equals(#expected, #books)
            for index, path in ipairs(expected) do assert.equals(path, books[index].path) end
        end
    end)

    it("mixes two Rakuyomi series and two EPUBs by last-read date without duplicate chapter cards", function()
        local file = "/data/rakuyomi/tmpfs/current.cbz"
        local other = "/data/rakuyomi/tmpfs/other.cbz"
        history_items[1] = { file = "/library/alpha.epub", time = 300 }
        history_items[2] = { file = other, time = 200 }
        history_items[3] = { file = "/library/beta.epub", time = 100 }
        history_items[4] = { file = "/library/chapter.cbz", time = 50 }
        history_items[5] = { file = "/data/rakuyomi/older-series.cbz", time = 10 }
        local integration = require("modules/filebrowser/patches/rakuyomi")
        integration.isChapterFile = function(path) return path:sub(-4) == ".cbz" end
        integration.isTmpfsChapterFile = function(path) return path == file or path == other end
        integration.getRecentSeries = function()
            return { { file = file, time = 400 }, { file = other, time = 200 } }
        end
        integration.getRecentBook = function(recent)
            return { path = recent.file, title = recent.file == file and "Series" or "Other series",
                chapter_label = "Ch. 12", status = "reading" }
        end
        _G.__ZEN_UI_RAKUYOMI = integration
        local attributes = require("libs/libkoreader-lfs").attributes
        require("libs/libkoreader-lfs").attributes = function(path, key)
            if path ~= file and path ~= other then return attributes(path, key) end
        end
        local Home = get_home_module(require("modules/filebrowser/patches/home_page"))
        local build_data_provider = get_build_data_provider(Home)
        local dcfg = { rows = { enabled = { strip = true } }, modules = { strip = {} } }
        local provider = build_data_provider({ browser_cover_badges = {} }, dcfg)
        local expected = { file, "/library/alpha.epub", other, "/library/beta.epub" }
        assert.same(expected, provider:getContinuePaths())
        local books = provider:getBooksForStrip("recently_read", 4, "default", "strip")
        assert.equals(4, #books)
        for index, path in ipairs(expected) do assert.equals(path, books[index].path) end
        assert.equals("Series", books[1].title)
        assert.equals("Ch. 12", books[1].chapter_label)
        assert.equals("Other series", books[3].title)
        assert.equals(file, provider:getFeaturedBook("recently_read", "default").path)
        Home.invalidateBookCache(other, true)
        table.remove(history_items, 2)
        assert.same(expected, provider:getContinuePaths())
        local excluded = build_data_provider({ browser_cover_badges = {},
            rakuyomi = { exclude_from_home = true } }, dcfg)
        assert.same({ "/library/alpha.epub", "/library/beta.epub" }, excluded:getContinuePaths())
    end)

    it("marks retained Home stale and reloads chapter details when its book cache is invalidated", function()
        local recent = { file = "/data/rakuyomi/tmpfs/current.cbz", time = 200, chapter_label = "Ch. 12" }
        local integration = require("modules/filebrowser/patches/rakuyomi")
        integration.getRecentSeries = function() return { recent } end
        integration.getRecentBook = function(series)
            return { path = series.file, title = "Series", chapter_label = series.chapter_label, status = "reading" }
        end
        local Home = get_home_module(require("modules/filebrowser/patches/home_page"))
        local menu = { _zen_home_suspended = true }
        set_home_menu(Home, menu)
        local provider = get_build_data_provider(Home)({ browser_cover_badges = {} }, { modules = {} })
        assert.equals("Ch. 12", provider:getFeaturedBook("recently_read", "default").chapter_label)
        recent = { file = "/data/rakuyomi/tmpfs/next.cbz", time = 300, chapter_label = "Ch. 13" }
        Home.invalidateBookCache(recent.file, true)
        assert.is_true(menu._zen_home_needs_rebuild)
        local book = provider:getFeaturedBook("recently_read", "default")
        assert.equals(recent.file, book.path)
        assert.equals("Ch. 13", book.chapter_label)
    end)

    it("rejects tmpfs books from custom Home sources before cache or metadata lookup", function()
        local temporary = "/library/rakuyomi/tmpfs/current.cbz"
        local is_tmpfs = false
        require("modules/filebrowser/patches/rakuyomi").isTmpfsChapterFile = function(path)
            return is_tmpfs and path == temporary
        end
        local Home = get_home_module(require("modules/filebrowser/patches/home_page"))
        local provider = get_build_data_provider(Home)({ browser_cover_badges = {} }, {
            rows = { order = { "strip" }, enabled = { strip = true } },
            modules = { featured = { path = temporary }, strip = {
                sources = { custom = { paths = { temporary, "/library/chapter.cbz" } } },
            } },
        })
        assert.is_table(provider:getBook(temporary, true))
        local reads = book_info_reads
        is_tmpfs = true
        assert.is_nil(provider:getBook(temporary, true))
        assert.is_nil(provider:getFeaturedBook("custom_featured", "default"))
        assert.equals(reads, book_info_reads)
        for _i, books in ipairs({ provider:getBooksForStrip("custom_strip", 4, "default", "strip"),
                (provider:getStripItemsForPage({ kind = "custom", paths = { temporary, "/library/chapter.cbz" } },
                    4, "default", "strip", 0)) }) do
            assert.equals(1, #books)
            assert.equals("/library/chapter.cbz", books[1].path)
        end
    end)

    it("reuses matching Home stats across provider rebuilds", function()
        local Home = get_home_module(require("modules/filebrowser/patches/home_page"))
        local build_data_provider = get_build_data_provider(Home)
        local dcfg = {
            middle_stats_triplet = { "today_pages", "today_duration", "streak" },
            modules = {},
        }
        local rows = { { id = "stats_triplet" } }
        local first = build_data_provider({ browser_cover_badges = {} }, dcfg)
        local second = build_data_provider({ browser_cover_badges = {} }, dcfg)

        assert.are.equal(12, first:prepareStats(rows).today_pages)
        assert.are.equal(12, second:prepareStats(rows).today_pages)
        assert.are.equal(1, stats_query_count)

        second:prepareStats(rows, true)
        assert.are.equal(2, stats_query_count)
    end)

    it("keeps comic-free goal totals separate from other Home stats", function()
        local Home = get_home_module(require("modules/filebrowser/patches/home_page"))
        local provider = get_build_data_provider(Home)({ browser_cover_badges = {} }, {
            goals = { exclude_cbz_cbr = true, periods = { "daily" } },
            modules = {},
        })
        local rows = { { id = "stats_triplet" }, { id = "reading_goals" } }

        assert.are.equal(12, provider:prepareStats(rows).today_pages)
        assert.are.equal(7, provider.goal_stats.today_pages)
        assert.are.equal(2, stats_query_count)
    end)

    it("keeps strip cache entries metadata-only and clears them for Reader", function()
        local full_cover_reads = 0
        local function cover()
            local bb = { stride = 6, h = 1, freed = false }
            function bb:getHeight() return self.h end
            function bb:copy() return cover() end
            function bb:free() self.freed = true end
            return bb
        end
        require("bookinfomanager").getBookInfo = function(_self, _path, get_cover)
            book_info_reads = book_info_reads + 1
            if get_cover then full_cover_reads = full_cover_reads + 1 end
            return {
                title = "Book",
                authors = "Author",
                cover_fetched = true,
                has_cover = true,
                cover_sizetag = "300x400",
                cover_w = 300,
                cover_h = 400,
                cover_bb = cover(),
            }
        end
        history_items[2] = { file = "/library/beta.epub" }

        local Home = get_home_module(require("modules/filebrowser/patches/home_page"))
        Home.setCoverCacheBudget(10)
        local provider = get_build_data_provider(Home)({ browser_cover_badges = {} }, {
            rows = {
                order = { "strip_recent" },
                enabled = { strip_recent = true },
                max_rows = 1,
            },
            modules = { strip_recent = {} },
        })

        provider:getBooksForStrip("recently_read", 2, "default", "strip_recent")
        local stats = Home.getCoverCacheStats()
        assert.are.equal(0, stats.bytes)
        assert.are.equal(2, stats.count)
        assert.are.equal(2, book_info_reads)
        assert.are.equal(0, full_cover_reads)

        provider:getBooksForStrip("recently_read", 2, "default", "strip_recent")
        assert.are.equal(2, book_info_reads)
        assert.are.equal(0, full_cover_reads)

        Home.setCoverCacheBudget(0)
        stats = Home.getCoverCacheStats()
        assert.are.equal(0, stats.bytes)
        assert.are.equal(0, stats.count)
    end)

    it("hydrates real covers when drilling into books already cached with their bitmaps", function()
        local function cover()
            return { stride = 6, h = 1, copy = cover,
                getHeight = function() return 1 end, free = function() end }
        end
        require("bookinfomanager").getBookInfo = function(_self, path, get_cover)
            book_info_reads = book_info_reads + 1
            local has_cover = path == "/library/alpha.epub"
            return {
                title = "Book", cover_fetched = true, has_cover = has_cover,
                cover_sizetag = "300x450", cover_w = 300, cover_h = 450,
                cover_bb = has_cover and get_cover and cover() or nil,
            }
        end
        local Home = get_home_module(require("modules/filebrowser/patches/home_page"))
        local provider = Home.newDataProvider({ browser_cover_badges = {} }, {
            rows = { enabled = { strip = true } }, modules = {},
        })
        assert.is_table(provider:getBook("/library/alpha.epub").cover_bb)
        assert.is_nil(provider:getBook("/library/no-cover.epub").cover_bb)
        local books = provider:getStripItemsForPage({ kind = "series", drill = {
            label = "Series", files = { "/library/alpha.epub", "/library/no-cover.epub" },
        } }, 4, "default", "strip", 0)

        assert.is_true(books[1].has_real_cover)
        assert.is_nil(books[1].cover_bb)
        assert.is_true(books[1].is_cover_pending)
        assert.is_false(books[2].has_real_cover)
        assert.is_nil(books[2].is_cover_pending)
        assert.equals(2, book_info_reads)
        local full_book = provider:getBook("/library/alpha.epub")
        assert.is_table(full_book.cover_bb)
        assert.is_nil(full_book.is_cover_pending)
    end)

    it("warms a strip cover only from scheduled cover work", function()
        local full_cover_reads = 0
        local rendered
        local released
        require("bookinfomanager").getBookInfo = function(_self, _path, get_cover)
            book_info_reads = book_info_reads + 1
            local info = {
                title = "Alpha",
                authors = "Author",
                cover_fetched = true,
                has_cover = true,
                cover_w = 300,
                cover_h = 450,
            }
            if get_cover then
                full_cover_reads = full_cover_reads + 1
                info.cover_bb = { free = function() end }
            end
            return info
        end
        local RenderCache = require("common/cover_render_cache")
        RenderCache.renderShared = function(_self, path, source, width, height)
            rendered = { path = path, source = source, width = width, height = height }
            return source, true
        end
        RenderCache.releaseShared = function(_self, path, bb)
            released = { path = path, bb = bb }
            return true
        end

        local Home = get_home_module(require("modules/filebrowser/patches/home_page"))
        local provider = get_build_data_provider(Home)({ browser_cover_badges = {} }, {
            rows = {
                order = { "strip_recent" },
                enabled = { strip_recent = true },
                max_rows = 1,
            },
            modules = { strip_recent = {} },
        })

        local book = provider:getBooksForStrip(
            "recently_read", 4, "default", "strip_recent")[1]
        assert.is_true(book.has_real_cover)
        assert.is_true(book.is_cover_pending)
        assert.is_nil(book.cover_bb)
        assert.are.equal(0, full_cover_reads)

        assert.are.equal("warmed", provider:warmStripCover(book, 100, 150))
        assert.are.equal(1, full_cover_reads)
        assert.are.same({
            path = "/library/alpha.epub",
            source = rendered.source,
            width = 100,
            height = 150,
        }, rendered)
        assert.are.same({ path = "/library/alpha.epub", bb = rendered.source }, released)
    end)

    for _i, fetched in ipairs({ false, true }) do
        it("hydrates a " .. (fetched and "cached" or "new") .. " landscape cover after one size upgrade", function()
            local scheduled, extracted, rendered = {}, {}, {}
            local busy = true
            local cover_w, cover_h = 100, 150
            local cover_fetched = fetched
            local screen = require("device").screen
            screen.getWidth = function() return 900 end
            screen.getHeight = function() return 600 end
            local UIManager = require("ui/uimanager")
            UIManager.scheduleIn = function(_self, delay, callback)
                scheduled[#scheduled + 1] = { delay = delay, callback = callback }
            end
            local function fitted_size(specs)
                local scale = math.min(specs.max_cover_w / 600, specs.max_cover_h / 900)
                return math.floor(600 * scale + 0.5), math.floor(900 * scale + 0.5)
            end
            local BookInfoManager = require("bookinfomanager")
            BookInfoManager.getBookInfo = function(_self, _path, get_cover)
                return {
                    title = "Alpha", cover_fetched = cover_fetched, has_cover = true,
                    cover_w = cover_w, cover_h = cover_h, cover_sizetag = "600x900",
                    cover_bb = get_cover and { free = function() end } or nil,
                }
            end
            BookInfoManager.isCachedCoverInvalid = function(info, specs)
                local width, height = fitted_size(specs)
                return width > info.cover_w or height > info.cover_h
            end
            BookInfoManager.isExtractingInBackground = function() return busy end
            BookInfoManager.extractInBackground = function(_self, files)
                extracted[#extracted + 1] = files
                cover_w, cover_h = fitted_size(files[1].cover_specs)
                cover_fetched = true
                return true
            end
            require("common/cover_render_cache").renderShared = function(_self, _path, source, width, height)
                rendered[#rendered + 1] = { width, height }
                return source, true
            end
            local Home = get_home_module(require("modules/filebrowser/patches/home_page"))
            local notified = {}
            local menu = {
                _zen_home_notify_strip_cover = function(_self, path)
                    notified[#notified + 1] = path
                end,
            }
            set_home_menu(Home, menu)
            UIManager._window_stack = { { widget = menu } }
            local provider = get_build_data_provider(Home)({ browser_cover_badges = {} }, {
                rows = { enabled = { strip = true } }, modules = {},
            })
            local book = provider:getBooksForStrip("recently_read", 4, "default", "strip")[1]

            assert.are.equal("pending", provider:warmStripCover(book, 200, 360))
            assert.are.equal(1, #scheduled)
            table.remove(scheduled, 1).callback()
            assert.are.equal(0, #extracted)
            assert.are.equal(1, #scheduled)

            -- A second consumer needs more width while extraction is deferred.
            assert.are.equal("pending", provider:warmStripCover(book, 240, 320))
            busy = false
            table.remove(scheduled, 1).callback()
            table.remove(scheduled, 1).callback()

            assert.are.same({ "/library/alpha.epub" }, notified)
            assert.are.equal("warmed", provider:warmStripCover(book, 204, 307))
            assert.are.equal("warmed", provider:warmStripCover(book, 200, 360))
            assert.are.equal("warmed", provider:warmStripCover(book, 240, 320))
            assert.are.same({ { 204, 307 }, { 200, 360 }, { 240, 320 } }, rendered)
            assert.are.equal(1, #extracted)
            assert.are.equal(0, #scheduled)
        end)
    end

    it("notifies strip listeners without rebuilding Home for each extracted cover", function()
        local scheduled = {}
        local extraction_started = false
        local screen = require("device").screen
        screen.getWidth = function() return 900 end
        screen.getHeight = function() return 600 end
        local UIManager = require("ui/uimanager")
        UIManager.scheduleIn = function(_self, delay, callback)
            scheduled[#scheduled + 1] = { delay = delay, callback = callback }
        end
        require("bookinfomanager").getBookInfo = function()
            return {
                title = "Alpha",
                cover_fetched = extraction_started,
                has_cover = extraction_started,
                cover_w = 300,
                cover_h = 450,
            }
        end
        require("bookinfomanager").isExtractingInBackground = function()
            return extraction_started
        end
        require("bookinfomanager").extractInBackground = function(_self, files)
            assert.are.equal("/library/alpha.epub", files[1].filepath)
            assert.are.same({ max_cover_w = 200, max_cover_h = 300 }, files[1].cover_specs)
            extraction_started = true
            return true
        end

        local Home = get_home_module(require("modules/filebrowser/patches/home_page"))
        local notified = {}
        local rebuilds = 0
        local menu = {
            _zen_home_notify_strip_cover = function(_self, path)
                notified[#notified + 1] = path
            end,
            _home_rebuild = function() rebuilds = rebuilds + 1 end,
        }
        set_home_menu(Home, menu)
        UIManager._window_stack = { { widget = menu } }
        local provider = get_build_data_provider(Home)({ browser_cover_badges = {} }, {
            rows = {
                order = { "strip_recent" },
                enabled = { strip_recent = true },
                max_rows = 1,
            },
            modules = { strip_recent = {} },
        })

        provider:getBooksForStrip("recently_read", 4, "default", "strip_recent")
        assert.are.equal(0.3, scheduled[1].delay)
        table.remove(scheduled, 1).callback()
        assert.are.equal(1, scheduled[1].delay)
        table.remove(scheduled, 1).callback()

        assert.are.same({ "/library/alpha.epub" }, notified)
        assert.are.equal(0, rebuilds)
    end)

    it("extracts unindexed end-of-book covers and settles books without covers", function()
        local scheduled, notified, extracted = {}, {}, 0
        local fetched = false
        local indexed = false
        local UIManager = require("ui/uimanager")
        UIManager.scheduleIn = function(_self, delay, callback)
            scheduled[#scheduled + 1] = { delay = delay, callback = callback }
        end
        local BookInfoManager = require("bookinfomanager")
        BookInfoManager.getBookInfo = function()
            if not indexed then return end
            return { title = "Alpha", cover_fetched = fetched, has_cover = false }
        end
        BookInfoManager.isExtractingInBackground = function() return false end
        BookInfoManager.extractInBackground = function(_self, files)
            assert.equals("/library/alpha.epub", files[1].filepath)
            extracted = extracted + 1
            indexed = true
            fetched = true
            return true
        end
        local Home = get_home_module(require("modules/filebrowser/patches/home_page"))
        local home_menu = { _home_rebuild = function() error("rebuilt hidden Home") end }
        set_home_menu(Home, home_menu)
        local page = { name = "zen_end_book", _zen_home_notify_strip_cover = function(_self, path)
            notified[#notified + 1] = path
        end }
        UIManager._window_stack = { { widget = home_menu }, { widget = page } }
        local provider = Home.newDataProvider({ browser_cover_badges = {} }, {
            rows = { enabled = { strip = true } }, modules = {},
        })
        local book = provider:getBooksForStrip("recently_read", 4, "default", "strip")[1]
        assert.is_true(book.is_cover_pending)
        assert.equals("pending", provider:warmStripCover(book, 200, 300))
        table.remove(scheduled, 1).callback()
        assert.equals(1, extracted)
        UIManager._window_stack = { { widget = page }, { widget = {} } }
        table.remove(scheduled, 1).callback()
        assert.same({ "/library/alpha.epub" }, notified)
        assert.equals("ready", provider:warmStripCover(book, 200, 300))
        local settled = provider:getBooksForStrip("recently_read", 4, "default", "strip")[1]
        assert.is_nil(settled.is_cover_pending)
        assert.is_false(settled.has_real_cover)
        assert.equals(0, #scheduled)
        page.closed = true
        fetched = false
        assert.equals("pending", provider:warmStripCover(book, 200, 300))
        table.remove(scheduled, 1).callback()
        assert.equals(1, extracted)
        assert.equals(0, #scheduled)
    end)

    it("contains provider errors during deferred Home cover loading", function()
        local scheduled = {}
        local UIManager = require("ui/uimanager")
        UIManager.scheduleIn = function(_self, _delay, callback) scheduled[#scheduled + 1] = callback end
        local BookInfoManager = require("bookinfomanager")
        BookInfoManager.getBookInfo = function() return { title = "Alpha" } end
        BookInfoManager.isExtractingInBackground = function() return false end
        BookInfoManager.extractInBackground = function() return true end
        local Home = get_home_module(require("modules/filebrowser/patches/home_page"))
        local menu = {}
        set_home_menu(Home, menu)
        UIManager._window_stack = {{ widget = menu }}
        local provider = Home.newDataProvider({ browser_cover_badges = {} }, { modules = {} })

        provider:getFeaturedBook("recently_read", "default")
        table.remove(scheduled, 1)()
        assert.equals(1, #scheduled)
        BookInfoManager.getBookInfo = function() error("provider metadata hook failed") end
        BookInfoManager.isExtractingInBackground = function() error("provider extraction hook failed") end
        table.remove(scheduled, 1)()
        assert.equals(0, #scheduled)
        assert.is_false(provider:isStripCoverWorkBusy())

        Home.invalidateBookCache("/library/alpha.epub")
        BookInfoManager.extractInBackground = function() error("provider did not initialize") end
        provider:getFeaturedBook("recently_read", "default")
        table.remove(scheduled, 1)()
        assert.equals(0, #scheduled)
    end)

    it("coalesces featured cover extraction into one batch-completion rebuild", function()
        local scheduled = {}
        local extraction_started = false
        local UIManager = require("ui/uimanager")
        UIManager.scheduleIn = function(_self, delay, callback)
            scheduled[#scheduled + 1] = { delay = delay, callback = callback }
        end
        require("bookinfomanager").getBookInfo = function()
            return {
                title = "Alpha",
                cover_fetched = extraction_started,
                has_cover = extraction_started,
                cover_w = 300,
                cover_h = 450,
            }
        end
        require("bookinfomanager").isExtractingInBackground = function()
            return extraction_started
        end
        require("bookinfomanager").extractInBackground = function()
            extraction_started = true
            return true
        end

        local Home = get_home_module(require("modules/filebrowser/patches/home_page"))
        local notifications = 0
        local rebuilds = 0
        local menu = {
            _zen_home_notify_strip_cover = function()
                notifications = notifications + 1
            end,
            _home_rebuild = function() rebuilds = rebuilds + 1 end,
        }
        set_home_menu(Home, menu)
        UIManager._window_stack = { { widget = menu } }
        local provider = get_build_data_provider(Home)({ browser_cover_badges = {} }, {
            rows = {
                order = { "featured" },
                enabled = { featured = true },
                max_rows = 1,
            },
            modules = { featured = { default_source = { kind = "recent" } } },
        })

        provider:getFeaturedBook("recently_read", "default")
        table.remove(scheduled, 1).callback()
        table.remove(scheduled, 1).callback()

        assert.are.equal(0, notifications)
        assert.are.equal(1, rebuilds)
    end)

    it("loads a tag strip from the tag index without consulting reading history", function()
        local requested_tag
        ZenSpec.replace("common/db_bookinfo", {
            getTagBooks = function(tag)
                requested_tag = tag
                return { "/library/alpha.epub" }
            end,
        })
        local Home = get_home_module(require("modules/filebrowser/patches/home_page"))
        local build_data_provider = get_build_data_provider(Home)
        local provider = build_data_provider({ browser_cover_badges = {} }, {
            rows = {
                order = { "strip_tag" },
                enabled = { strip_tag = true },
                max_rows = 1,
            },
            modules = { strip_tag = { tag = "Science" } },
        })

        local books = provider:getBooksForStrip("tag", 4, "default", "strip_tag")

        assert.are.equal("Science", requested_tag)
        assert.are.equal("/library/alpha.epub", books[1].path)
        assert.are.equal(0, history_reload_count)
        assert.are.equal(0, doc_open_count)
    end)

    it("loads a custom strip as metadata-only without opening sidecars", function()
        local Home = get_home_module(require("modules/filebrowser/patches/home_page"))
        local provider = get_build_data_provider(Home)({ browser_cover_badges = {} }, {
            rows = {
                order = { "strip_custom" },
                enabled = { strip_custom = true },
                max_rows = 1,
            },
            modules = {
                strip_custom = { paths = { "/library/alpha.epub" } },
            },
        })

        local books = provider:getBooksForStrip(
            "custom_strip", 4, "default", "strip_custom")

        assert.are.equal("/library/alpha.epub", books[1].path)
        assert.are.equal(0, doc_open_count)
    end)

    it("caps recent strip candidates at 40 without a library fallback walk", function()
        for i = #history_items, 1, -1 do
            table.remove(history_items, i)
        end
        for i = 1, 45 do
            history_items[#history_items + 1] = {
                file = string.format("/library/book-%02d.epub", i),
            }
        end
        ZenSpec.replace("common/book_walker", {
            walk = function()
                error("Recent strips must not walk the library")
            end,
        })
        ZenSpec.unload("modules/filebrowser/patches/home_page")
        local Home = get_home_module(require("modules/filebrowser/patches/home_page"))
        local build_data_provider = get_build_data_provider(Home)
        local provider = build_data_provider({ browser_cover_badges = {} }, {
            rows = {
                order = { "strip_recent" },
                enabled = { strip_recent = true },
                max_rows = 1,
            },
            modules = { strip_recent = {} },
        })

        local books = provider:getBooksForStripPage(
            "recently_read", 4, "default", "strip_recent", 10)

        assert.are.equal("/library/book-01.epub", books[1].path)
        -- The unfiltered recent source accepts every status: only visible books are looked up.
        assert.are.equal(4, status_lookup_count)
    end)

    it("requests only visible TBR rows from the persistent index", function()
        local indexed = {
            "/library/tbr-1.epub", "/library/tbr-2.epub", "/library/tbr-3.epub",
            "/library/tbr-4.epub", "/library/tbr-5.epub", "/library/tbr-6.epub",
        }
        local page_calls = {}
        local all_calls = 0
        ZenSpec.replace("common/tbr_index", {
            refreshPath = function() end,
            getRevision = function() return 1 end,
            getCount = function() return #indexed end,
            getPage = function(offset, limit)
                page_calls[#page_calls + 1] = { offset = offset, limit = limit }
                local out = {}
                for index = offset + 1, math.min(#indexed, offset + limit) do
                    out[#out + 1] = indexed[index]
                end
                return out, #indexed
            end,
            getAll = function()
                all_calls = all_calls + 1
                return indexed
            end,
            isAuditRunning = function() return false end,
            scheduleAudit = function() return true end,
            cancelAudit = function() end,
        })
        ZenSpec.replace("common/db_bookinfo", {
            getTBRIndexCandidates = function() return {} end,
        })
        ZenSpec.replace("ui/uimanager", {
            nextTick = function(_self, fn) fn() end,
            scheduleIn = function() end,
        })
        ZenSpec.unload("modules/filebrowser/patches/home_page")

        local Home = get_home_module(require("modules/filebrowser/patches/home_page"))
        local build_data_provider = get_build_data_provider(Home)
        local provider = build_data_provider({
            browser_cover_badges = {},
            group_view = {
                detail_collate = { to_be_read = { to_be_read = "title" } },
                detail_reverse = { to_be_read = { to_be_read = false } },
            },
        }, {
            rows = {
                order = { "strip_tbr" },
                enabled = { strip_tbr = true },
                max_rows = 1,
            },
            modules = { strip_tbr = {} },
        })

        local featured = provider:getFeaturedBook("to_be_read", "default")
        local first = provider:getBooksForStripPage(
            "to_be_read", 4, "default", "strip_tbr", 0)
        local adjacent = provider:getBooksForStripPage(
            "to_be_read", 4, "default", "strip_tbr", 1)

        assert.are.equal("/library/tbr-1.epub", featured.path)
        assert.are.equal("/library/tbr-1.epub", first[1].path)
        assert.are.equal("/library/tbr-2.epub", first[2].path)
        assert.are.equal("/library/tbr-4.epub", first[4].path)
        assert.are.equal("/library/tbr-5.epub", adjacent[1].path)
        assert.are.equal("/library/tbr-6.epub", adjacent[2].path)
        assert.are.equal(2, #adjacent)
        assert.are.same({
            { offset = 0, limit = 1 },
            { offset = 0, limit = 4 },
            { offset = 4, limit = 4 },
        }, page_calls)
        assert.are.equal(0, all_calls)
        assert.are.equal(1, doc_open_count)
    end)

    it("caps TBR strip pages to the first 40 indexed books", function()
        local indexed = {}
        for i = 1, 45 do
            indexed[#indexed + 1] = string.format("/library/tbr-%02d.epub", i)
        end
        ZenSpec.replace("common/tbr_index", {
            refreshPath = function() end,
            getCount = function() return #indexed end,
            getPage = function(offset, limit)
                local out = {}
                for i = offset + 1, math.min(#indexed, offset + limit) do
                    out[#out + 1] = indexed[i]
                end
                return out
            end,
            isAuditRunning = function() return false end,
            scheduleAudit = function() return true end,
            cancelAudit = function() end,
        })
        ZenSpec.replace("common/db_bookinfo", {
            getTBRIndexCandidates = function() return {} end,
        })
        ZenSpec.replace("ui/uimanager", {
            nextTick = function(_, fn) fn() end,
            scheduleIn = function() end,
        })
        ZenSpec.unload("modules/filebrowser/patches/home_page")

        local Home = get_home_module(require("modules/filebrowser/patches/home_page"))
        local build_data_provider = get_build_data_provider(Home)
        local provider = build_data_provider({
            browser_cover_badges = {},
            group_view = {
                detail_collate = { to_be_read = { to_be_read = "title" } },
                detail_reverse = { to_be_read = { to_be_read = false } },
            },
        }, {
            rows = {
                order = { "strip_tbr" },
                enabled = { strip_tbr = true },
                max_rows = 1,
            },
            modules = { strip_tbr = {} },
        })

        local books = provider:getBooksForStripPage(
            "to_be_read", 2, "default", "strip_tbr", 20)

        assert.are.equal("/library/tbr-01.epub", books[1].path)
    end)

    it("resolves favorite state only for strips that display badges", function()
        local Home = get_home_module(require("modules/filebrowser/patches/home_page"))
        local build_data_provider = get_build_data_provider(Home)
        local cfg = { browser_cover_badges = { show_favorite_badge = true } }
        local dcfg = {
            rows = {
                order = { "strip_recent" },
                enabled = { strip_recent = true },
                max_rows = 1,
            },
            modules = { strip_recent = { show_badges = true } },
        }

        local provider = build_data_provider(cfg, dcfg)
        local books = provider:getBooksForStrip("recently_read", 4, "default", "strip_recent")
        assert.is_true(books[1].is_fav)
        assert.are.equal(1, favorite_lookup_count)
    end)

    it("suspends retained Home without rebuilding it in the background", function()
        local Home = get_home_module(require("modules/filebrowser/patches/home_page"))
        local UIManager = require("ui/uimanager")
        local rebuilds = 0
        local resumes = 0
        local menu = {
            _zen_home_focus_index = 2,
            _zen_home_focus_id = "stats_triplet",
            _zen_home_focus_key = "widget:stats_triplet",
            _zen_home_focus_suspended = true,
            _home_rebuild = function() rebuilds = rebuilds + 1 end,
            _zen_home_resume = function(self)
                resumes = resumes + 1
                self._zen_home_suspended = nil
                return true, "reused"
            end,
        }
        set_home_menu(Home, menu)
        UIManager._window_stack = { { widget = menu } }
        UIManager._dirty = { [menu] = "ui" }

        assert.is_true(Home.suspendActive())
        assert.is_true(menu._zen_home_suspended)
        assert.is_nil(menu._zen_home_focus_index)
        assert.is_nil(menu._zen_home_focus_id)
        assert.is_nil(menu._zen_home_focus_key)
        assert.is_nil(menu._zen_home_focus_suspended)
        assert.is_nil(UIManager._dirty[menu])
        assert.is_true(Home.rebuildActive())
        assert.are.equal(0, rebuilds)
        assert.is_true(menu._zen_home_needs_rebuild)
        assert.is_true(menu._zen_home_refresh_stats)
        assert.is_true(menu._zen_home_reload_config)

        assert.are.same({ true, "reused" }, { Home.resumeActive() })
        assert.are.equal(1, resumes)
    end)

    it("refreshes Home once on the next tick when book sources report changes", function()
        local Home = get_home_module(require("modules/filebrowser/patches/home_page"))
        local UIManager = require("ui/uimanager")
        local ticks, resumes = {}, 0
        local orig_next_tick = UIManager.nextTick
        finally(function() UIManager.nextTick = orig_next_tick end)
        UIManager.nextTick = function(_self, callback) ticks[#ticks + 1] = callback end
        local menu = {
            _home_rebuild = function() error("refreshes through resume") end,
            _zen_home_resume = function(self)
                resumes = resumes + 1
                self._zen_home_needs_rebuild = nil
                return true, "rebuilt"
            end,
        }
        set_home_menu(Home, menu)
        UIManager._window_stack = { { widget = menu } }

        Home.sourcesChanged({ "/cloud/a.epub" })
        Home.sourcesChanged()
        assert.is_true(menu._zen_home_needs_rebuild)
        assert.are.equal(0, resumes)
        assert.are.equal(1, #ticks)
        ticks[1]()
        assert.are.equal(1, resumes)
        -- Scheduled again after the refresh.
        Home.sourcesChanged()
        assert.are.equal(2, #ticks)
    end)

    it("leaves Home's refresh for when it's shown again after book sources change", function()
        local Home = get_home_module(require("modules/filebrowser/patches/home_page"))
        local UIManager = require("ui/uimanager")
        local menu = {
            _home_rebuild = function() error("Home is hidden") end,
            _zen_home_resume = function() error("Home is hidden") end,
        }
        local dialog = {}
        set_home_menu(Home, menu)
        UIManager._window_stack = { { widget = menu }, { widget = dialog } }

        Home.sourcesChanged({ "/cloud/a.epub" })
        assert.is_true(menu._zen_home_needs_rebuild)
        -- Resumed when the dialog closes.
        assert.is_true(menu._zen_home_needs_repaint)
    end)

    it("rebuilds Home when book sources change without naming books", function()
        local Home = get_home_module(require("modules/filebrowser/patches/home_page"))
        local UIManager = require("ui/uimanager")
        local menu = {
            _home_rebuild = function() error("Home is hidden") end,
            _zen_home_resume = function() error("Home is hidden") end,
        }
        set_home_menu(Home, menu)
        UIManager._window_stack = { { widget = menu }, { widget = {} } }

        require("common/book_sources").changed()
        assert.is_true(menu._zen_home_needs_rebuild)
    end)

    it("registers with the book sources, which tell whether Home is on top", function()
        local Home = get_home_module(require("modules/filebrowser/patches/home_page"))
        local UIManager = require("ui/uimanager")
        local BookSources = require("common/book_sources")
        local menu = {}
        set_home_menu(Home, menu)
        UIManager._window_stack = { { widget = menu } }
        assert.is_true(BookSources.isHomeOnTop())
        UIManager._window_stack = { { widget = menu }, { widget = {} } }
        assert.is_false(BookSources.isHomeOnTop())

        -- Told of changes.
        local reports = {}
        local real = Home.sourcesChanged
        finally(function() Home.sourcesChanged = real end)
        Home.sourcesChanged = function(paths) reports[#reports + 1] = { paths = paths } end
        BookSources.changed({ "/cloud/a.epub" })
        BookSources.statusChanged()
        BookSources.historyChanged()
        assert.are.same({ { paths = { "/cloud/a.epub" } }, {}, {} }, reports)
    end)

    it("declines tag-strip navigation when Home has no book strip", function()
        local Home = get_home_module(require("modules/filebrowser/patches/home_page"))
        set_home_menu(Home, { _zen_home_has_strip = false })

        assert.is_false(Home.showTagInStrip("Science"))
    end)

    it("refreshes a stale retained navbar before resuming Home", function()
        local Home = get_home_module(require("modules/filebrowser/patches/home_page"))
        local UIManager = require("ui/uimanager")
        local order = {}
        local menu = {
            _zen_reinject_navbar = function()
                order[#order + 1] = "navbar"
            end,
            _zen_home_resume = function()
                order[#order + 1] = "resume"
                return true, "reused"
            end,
        }
        set_home_menu(Home, menu)
        UIManager._window_stack = { { widget = menu } }

        assert.is_true(Home.invalidateNavbar())
        assert.is_true(menu._zen_navbar_refresh_pending)
        assert.are.same({ true, "reused" }, { Home.resumeActive() })
        assert.are.same({ "navbar", "resume" }, order)
        assert.is_nil(menu._zen_navbar_refresh_pending)
    end)

    it("rebuilds an invalidated TBR strip after its settings overlay closes", function()
        local dirtied = {}
        local UIManager = {
            _window_stack = {},
            nextTick = function(_self, callback) callback() end,
            scheduleIn = function() end,
            setDirty = function(_self, widget, refresh)
                dirtied[#dirtied + 1] = { widget = widget, refresh = refresh }
            end,
            close = function(self, widget)
                for index = #self._window_stack, 1, -1 do
                    if self._window_stack[index].widget == widget then
                        table.remove(self._window_stack, index)
                        break
                    end
                end
            end,
        }
        ZenSpec.replace("ui/uimanager", UIManager)
        ZenSpec.unload("modules/filebrowser/patches/home_page")

        local Home = get_home_module(require("modules/filebrowser/patches/home_page"))
        local rebuilds = 0
        local resumes = 0
        local home = {
            _home_rebuild = function(self)
                rebuilds = rebuilds + 1
                self._zen_home_needs_rebuild = nil
                self._zen_home_reload_config = nil
            end,
            _zen_home_resume = function(self)
                resumes = resumes + 1
                self._zen_home_needs_repaint = nil
                self:_home_rebuild()
                UIManager:setDirty(self, "ui")
                return true, "rebuilt"
            end,
        }
        local settings = {}
        set_home_menu(Home, home)
        UIManager._window_stack = {
            { widget = home },
            { widget = settings },
        }

        Home.invalidateTBRCache()
        assert.are.equal(0, rebuilds)
        assert.is_true(home._zen_home_needs_rebuild)
        assert.is_true(home._zen_home_reload_config)
        assert.is_true(home._zen_home_needs_repaint)

        UIManager:close(settings)
        assert.are.equal(1, resumes)
        assert.are.equal(1, rebuilds)
        assert.are.same({ { widget = home, refresh = "ui" } }, dirtied)
    end)

    it("repaints Home after the last generic startup overlay closes", function()
        local closed = {}
        local dirtied = {}
        local UIManager = {
            _window_stack = {},
            nextTick = function(_self, callback) callback() end,
            scheduleIn = function() end,
            setDirty = function(_self, widget, refresh, region)
                dirtied[#dirtied + 1] = {
                    widget = widget,
                    refresh = refresh,
                    region = region,
                }
            end,
            close = function(self, widget, refresh, region)
                closed[#closed + 1] = {
                    widget = widget,
                    refresh = refresh,
                    region = region,
                }
                for index = #self._window_stack, 1, -1 do
                    if self._window_stack[index].widget == widget then
                        table.remove(self._window_stack, index)
                        break
                    end
                end
                return "closed"
            end,
        }
        ZenSpec.replace("ui/uimanager", UIManager)
        ZenSpec.unload("modules/filebrowser/patches/home_page")

        local Home = get_home_module(require("modules/filebrowser/patches/home_page"))
        local request_home_repaint = get_request_home_repaint(Home)
        local resumes = 0
        local home = {
            _zen_home_resume = function(self)
                resumes = resumes + 1
                self._zen_home_needs_repaint = nil
                UIManager:setDirty(self, "ui")
                return true, "rebuilt"
            end,
        }
        local first_overlay = { invisible = true }
        local last_overlay = {}
        local passive_helper = { toast = true, invisible = true }
        local notification = { toast = true }
        local close_region = {}
        set_home_menu(Home, home)
        UIManager._window_stack = {
            { widget = home },
            { widget = first_overlay },
            { widget = last_overlay },
            { widget = passive_helper },
            { widget = notification },
        }

        assert.is_false(request_home_repaint(home, "partial"))
        assert.is_true(home._zen_home_needs_repaint)
        assert.are.equal("closed",
            UIManager:close(last_overlay, "flashui", close_region))
        assert.are.same({}, dirtied)

        assert.are.equal("closed",
            UIManager:close(first_overlay, "flashui", close_region))
        assert.are.same({
            { widget = last_overlay, refresh = "flashui", region = close_region },
            { widget = first_overlay, refresh = "flashui", region = close_region },
        }, closed)
        assert.are.same({
            { widget = home, refresh = "ui" },
        }, dirtied)
        assert.are.equal(1, resumes)
        assert.is_true(Home.isActiveOnTop())
        assert.are.equal(passive_helper, UIManager._window_stack[2].widget)
        assert.are.equal(notification, UIManager._window_stack[3].widget)
        assert.is_nil(home._zen_home_needs_repaint)
    end)

    it("does not reveal suspended or replaced Home views", function()
        local dirtied = {}
        local UIManager = {
            _window_stack = {},
            nextTick = function(_self, callback) callback() end,
            scheduleIn = function() end,
            setDirty = function(_self, widget, refresh)
                dirtied[#dirtied + 1] = { widget = widget, refresh = refresh }
            end,
            close = function(self, widget)
                for index = #self._window_stack, 1, -1 do
                    if self._window_stack[index].widget == widget then
                        table.remove(self._window_stack, index)
                        break
                    end
                end
            end,
        }
        ZenSpec.replace("ui/uimanager", UIManager)
        ZenSpec.unload("modules/filebrowser/patches/home_page")

        local Home = get_home_module(require("modules/filebrowser/patches/home_page"))
        local request_home_repaint = get_request_home_repaint(Home)
        local suspended_home = { _zen_home_suspended = true }
        local blocker = {}
        set_home_menu(Home, suspended_home)
        UIManager._window_stack = {
            { widget = suspended_home },
            { widget = blocker },
        }

        assert.is_false(request_home_repaint(suspended_home, "ui"))
        UIManager:close(blocker)
        assert.are.same({}, dirtied)
        assert.is_true(suspended_home._zen_home_needs_repaint)

        local replacement = {}
        local replacement_blocker = {}
        set_home_menu(Home, replacement)
        UIManager._window_stack = {
            { widget = suspended_home },
            { widget = replacement_blocker },
        }
        UIManager:close(replacement_blocker)
        assert.are.same({}, dirtied)
    end)

    it("requires retained Home to be raised before resuming it", function()
        local Home = get_home_module(require("modules/filebrowser/patches/home_page"))
        local UIManager = require("ui/uimanager")
        local menu = {
            _home_rebuild = function() end,
            _zen_home_resume = function() return true, "reused" end,
        }
        set_home_menu(Home, menu)
        UIManager._window_stack = { { widget = {} } }

        assert.are.same({ false, "not_top" }, { Home.resumeActive() })
        UIManager._window_stack[#UIManager._window_stack + 1] = { widget = menu }
        assert.are.same({ true, "reused" }, { Home.resumeActive() })
    end)

    it("parks a built Home across a reading session and discards it only when forced", function()
        local Home = get_home_module(require("modules/filebrowser/patches/home_page"))
        local UIManager = require("ui/uimanager")
        local closed = {}
        UIManager.close = function(_self, widget) closed[#closed + 1] = widget end
        local fm = {}
        local menu = { _zen_home_rebuild_rows = function() return true end }
        set_home_menu(Home, menu)
        UIManager._window_stack = { { widget = fm }, { widget = menu } }

        assert.is_true(Home.park())
        assert.are.same({ { widget = fm } }, UIManager._window_stack)
        assert.is_true(menu._zen_home_parked)
        assert.is_true(menu._zen_home_suspended)
        assert.is_true(menu._zen_navbar_refresh_pending)
        assert.is_false(Home.park())

        Home.closeAll() -- FileManager teardown while the reader opens
        assert.are.same({}, closed)
        assert.is_true(Home.hasActive())

        Home.discardParked() -- critical memory pressure (shutdown passes closeAll(true))
        assert.are.same({ menu }, closed)
        assert.is_false(Home.hasActive())
    end)

    it("does not park a Home that was never built", function()
        local Home = get_home_module(require("modules/filebrowser/patches/home_page"))
        local menu = {}
        set_home_menu(Home, menu)
        require("ui/uimanager")._window_stack = { { widget = menu } }
        assert.is_false(Home.park())
        assert.is_nil(menu._zen_home_parked)
    end)

    it("defers queued Home cover work after Home is hidden", function()
        local scheduled = {}
        local extraction_calls = 0
        local UIManager = require("ui/uimanager")
        UIManager.scheduleIn = function(_self, delay, callback)
            scheduled[#scheduled + 1] = { delay = delay, callback = callback }
        end
        require("bookinfomanager").getBookInfo = function()
            return {
                title = "Alpha",
                cover_fetched = false,
                has_cover = false,
            }
        end
        require("bookinfomanager").isExtractingInBackground = function() return false end
        require("bookinfomanager").extractInBackground = function()
            extraction_calls = extraction_calls + 1
            return true
        end

        local Home = get_home_module(require("modules/filebrowser/patches/home_page"))
        local menu = { _home_rebuild = function() end }
        set_home_menu(Home, menu)
        UIManager._window_stack = { { widget = menu } }
        local provider = get_build_data_provider(Home)({ browser_cover_badges = {} }, {
            rows = {
                order = { "featured" },
                enabled = { featured = true },
                max_rows = 1,
            },
            modules = { featured = { default_source = { kind = "recent" } } },
        })

        provider:getFeaturedBook("recently_read", "default")
        assert.are.equal(0.3, scheduled[1].delay)
        UIManager._window_stack = { { widget = {} } }
        table.remove(scheduled, 1).callback()

        assert.are.equal(0, extraction_calls)
        assert.is_true(menu._zen_home_cover_rows_stale)
    end)

    it("loads Favorites as a first-class strip source", function()
        ZenSpec.replace("readcollection", {
            default_collection_name = "favorites",
            coll = {
                favorites = {
                    archived = { file = "/archive/old.epub", order = 0 },
                    a = { file = "/library/alpha.epub", order = 2 },
                    b = { file = "/library/beta.epub", order = 1 },
                },
            },
            coll_settings = {},
        })
        local Home = get_home_module(require("modules/filebrowser/patches/home_page"))
        local provider = get_build_data_provider(Home)({ browser_cover_badges = {} }, {
            rows = { order = { "strip" }, enabled = { strip = true } },
            modules = { strip = {} },
        })

        local books, adjacent = provider:getStripItemsForPage(
            { kind = "favorites" }, 1, "default", "strip", 0)
        assert.are.equal("/library/beta.epub", books[1].path)
        assert.is_true(adjacent)
    end)

    it("loads Kindle books as a cached first-class strip source", function()
        local list_calls = 0
        ZenSpec.replace("modules/filebrowser/patches/kindle_virtual_library", {
            getBookPaths = function()
                list_calls = list_calls + 1
                return {
                    "/mnt/us/documents/alpha.kfx",
                    "/mnt/us/documents/beta.kfx",
                }
            end,
        })
        local Home = get_home_module(require("modules/filebrowser/patches/home_page"))
        local provider = get_build_data_provider(Home)({ browser_cover_badges = {} }, {
            rows = { order = { "strip" }, enabled = { strip = true } },
            modules = { strip = {} },
        })

        local books, adjacent = provider:getStripItemsForPage(
            { kind = "kindle" }, 1, "default", "strip", 0)
        assert.are.equal("/mnt/us/documents/alpha.kfx", books[1].path)
        assert.is_true(adjacent)

        assert.is_true(provider:shiftStripItems(
            { kind = "kindle" }, 1, "default", "next", "strip"))
        books = provider:getStripItemsForPage(
            { kind = "kindle" }, 1, "default", "strip", 0)
        assert.are.equal("/mnt/us/documents/beta.kfx", books[1].path)
        assert.are.equal(1, list_calls)
    end)

    it("paginates Continue in recent-read order while excluding finished and unstarted books", function()
        local statuses = { "reading", "complete", "new", "reading", "abandoned", "reading" }
        history_items = {}
        for index, status in ipairs(statuses) do
            local path = "/library/" .. index .. ".epub"
            history_items[index] = { file = path }
            statuses[path] = status
        end
        require("readhistory").hist = history_items
        require("common/book_status").getFileStatusData = function(path)
            return { effective_status = statuses[path], percent_finished = 0.25 }
        end
        local Home = get_home_module(require("modules/filebrowser/patches/home_page"))
        local provider = get_build_data_provider(Home)({ browser_cover_badges = {} }, {
            rows = { order = { "strip" }, enabled = { strip = true } }, modules = { strip = {} },
        })
        assert.same({ "/library/1.epub", "/library/4.epub", "/library/6.epub" }, provider:getContinuePaths())
        local source = { kind = "continue" }
        local books, adjacent = provider:getStripItemsForPage(source, 2, "reverse", "strip", 0)
        assert.are.equal("/library/1.epub", books[1].path)
        assert.are.equal("/library/4.epub", books[2].path)
        assert.is_true(adjacent)
        assert.same({ total = 3, total_pages = 2, current_page = 1 },
            provider:getStripPageInfo(source, 2, "reverse", "strip"))
        assert.is_true(provider:shiftStripItems(source, 2, "reverse", "next", "strip"))
        books = provider:getStripItemsForPage(source, 2, "reverse", "strip", 0)
        assert.are.equal(1, #books)
        assert.are.equal("/library/6.epub", books[1].path)
        assert.are.equal(2, provider:getStripPageInfo(source, 2, "reverse", "strip").current_page)
        assert.are.equal(1, history_reload_count)
    end)

    it("loads a named status as a first-class strip source", function()
        local requested
        ZenSpec.replace("common/tbr_index", {
            getByStatuses = function(statuses)
                requested = statuses
                return { "/library/alpha.epub" }
            end,
        })
        local Home = get_home_module(require("modules/filebrowser/patches/home_page"))
        local provider = get_build_data_provider(Home)({ browser_cover_badges = {} }, {
            rows = { order = { "strip" }, enabled = { strip = true } },
            modules = { strip = {} },
        })

        local books = provider:getStripItemsForPage(
            { kind = "status", value = "complete" }, 4, "default", "strip", 0)
        assert.same({ complete = true }, requested)
        assert.are.equal("/library/alpha.epub", books[1].path)
    end)

    it("includes subfolders in folder strip sources", function()
        ZenSpec.replace("libs/libkoreader-lfs", {
            attributes = function(path, key)
                local mode = path:match("%.epub$") and "file" or "directory"
                if key == "mode" then return mode end
                return { mode = mode, modification = 1 }
            end,
        })
        ZenSpec.replace("document/documentregistry", {
            hasProvider = function() return true end,
        })
        ZenSpec.replace("apps/filemanager/filemanager", {
            instance = {
                file_chooser = {
                    genItemTableFromPath = function(_self, path)
                        if path == "/library/Subfolder" then
                            return {{
                                path = path .. "/nested.epub",
                                attr = { mode = "file" },
                            }}
                        end
                        return {
                            { text = "..", is_go_up = true,
                                attr = { mode = "directory" } },
                            { text = "Subfolder/", path = path .. "/Subfolder",
                                attr = { mode = "directory" } },
                            { path = path .. "/alpha.epub", attr = { mode = "file" } },
                        }
                    end,
                },
            },
        })
        local Home = get_home_module(require("modules/filebrowser/patches/home_page"))
        local provider = get_build_data_provider(Home)({ browser_cover_badges = {} }, {
            rows = { order = { "strip" }, enabled = { strip = true } },
            modules = { strip = {} },
        })
        local source = { kind = "folder", value = "/library" }

        local items = provider:getStripItemsForPage(
            source, 4, "default", "strip", 0)
        assert.are.equal(2, #items)
        assert.is_true(items[1].is_folder)
        assert.are.equal("Subfolder", items[1].group_label)
        assert.are.equal("/library/alpha.epub", items[2].path)
        assert.are.same({ total = 2, total_pages = 2, current_page = 1 },
            provider:getStripPageInfo(source, 1, "default", "strip", 0))

        source.drill = { label = "Subfolder", path = "/library/Subfolder" }
        items = provider:getStripItemsForPage(source, 4, "default", "strip", 0)
        assert.are.equal("/library/Subfolder/nested.epub", items[1].path)
        assert.are.same({ total = 1, total_pages = 1, current_page = 1 },
            provider:getStripPageInfo(source, 1, "default", "strip", 0))
    end)

    it("refreshes cached book statuses when the file-update setting changes", function()
        local cfg = { group_view = { file_updates_as_new = true }, browser_cover_badges = { dim_finished_books = true } }
        local Home = get_home_module(require("modules/filebrowser/patches/home_page"))
        local build = get_build_data_provider(Home)
        local dcfg = {
            rows = { order = { "strip" }, enabled = { strip = true } },
            modules = { strip = {} },
        }
        local source = { kind = "custom", paths = { "/library/alpha.epub" } }
        resolved_status = "new"
        local books = build(cfg, dcfg):getStripItemsForPage(source, 4, "default", "strip", 0)
        assert.are.equal("new", books[1].status)

        cfg.group_view.file_updates_as_new = false
        resolved_status = "complete"
        books = build(cfg, dcfg):getStripItemsForPage(source, 4, "default", "strip", 0)
        assert.are.equal("complete", books[1].status)
        assert.are.equal(2, doc_open_count)

        cfg.group_view.file_updates_as_new = true
        resolved_status = "new"
        books = build(cfg, dcfg):getStripItemsForPage(source, 4, "default", "strip", 0)
        assert.are.equal("new", books[1].status)
    end)

    it("prefers authoritative status for dimming over cached metadata", function()
        resolved_status = "complete"
        ZenSpec.replace("ui/widget/booklist", {
            hasBookInfoCache = function() return true end,
            getBookInfo = function()
                return { status = "reading", percent_finished = 0.25 }
            end,
        })
        local Home = get_home_module(require("modules/filebrowser/patches/home_page"))
        local provider = get_build_data_provider(Home)({
            browser_cover_badges = { dim_finished_books = true },
        }, {
            rows = { order = { "strip" }, enabled = { strip = true } },
            modules = { strip = {} },
        })

        local books = provider:getStripItemsForPage({
            kind = "custom", paths = { "/library/alpha.epub" },
        }, 4, "default", "strip", 0)

        assert.are.equal("complete", books[1].status)
        assert.are.equal(1, doc_open_count)
    end)

    it("keeps the final strip page partial before wrapping", function()
        local favorites = {}
        for i = 1, 6 do
            favorites[tostring(i)] = {
                file = "/library/book-" .. tostring(i) .. ".epub",
                order = i,
            }
        end
        ZenSpec.replace("readcollection", {
            default_collection_name = "favorites",
            coll = { favorites = favorites },
            coll_settings = {},
        })
        local Home = get_home_module(require("modules/filebrowser/patches/home_page"))
        local provider = get_build_data_provider(Home)({ browser_cover_badges = {} }, {
            rows = { order = { "strip" }, enabled = { strip = true } },
            modules = { strip = {} },
        })
        local source = { kind = "favorites" }

        assert.is_true(provider:shiftStripItems(source, 4, "default", "next", "strip"))
        local partial = provider:getStripItemsForPage(source, 4, "default", "strip", 0)
        assert.are.same({ "/library/book-5.epub", "/library/book-6.epub" }, {
            partial[1].path,
            partial[2].path,
        })
        assert.are.equal(2, #partial)

        assert.is_true(provider:shiftStripItems(source, 4, "default", "next", "strip"))
        local restarted = provider:getStripItemsForPage(source, 4, "default", "strip", 0)
        assert.are.same({
            "/library/book-1.epub",
            "/library/book-2.epub",
            "/library/book-3.epub",
            "/library/book-4.epub",
        }, {
            restarted[1].path,
            restarted[2].path,
            restarted[3].path,
            restarted[4].path,
        })
    end)

    it("keeps the final recent strip page partial before wrapping", function()
        for i = #history_items, 1, -1 do
            table.remove(history_items, i)
        end
        for i = 1, 6 do
            history_items[#history_items + 1] = {
                file = "/library/recent-" .. tostring(i) .. ".epub",
            }
        end
        local Home = get_home_module(require("modules/filebrowser/patches/home_page"))
        local provider = get_build_data_provider(Home)({ browser_cover_badges = {} }, {
            rows = { order = { "strip_recent" }, enabled = { strip_recent = true } },
            modules = { strip_recent = {} },
        })

        assert.is_true(provider:shiftStrip(
            "recently_read", 4, "default", "next", "strip_recent"))
        local partial = provider:getBooksForStripPage(
            "recently_read", 4, "default", "strip_recent", 0)
        assert.are.same({ "/library/recent-5.epub", "/library/recent-6.epub" }, {
            partial[1].path,
            partial[2].path,
        })
        assert.are.equal(2, #partial)

        assert.is_true(provider:shiftStrip(
            "recently_read", 4, "default", "next", "strip_recent"))
        local restarted = provider:getBooksForStripPage(
            "recently_read", 4, "default", "strip_recent", 0)
        assert.are.same({
            "/library/recent-1.epub",
            "/library/recent-2.epub",
            "/library/recent-3.epub",
            "/library/recent-4.epub",
        }, {
            restarted[1].path,
            restarted[2].path,
            restarted[3].path,
            restarted[4].path,
        })
    end)

    it("restores the active strip page across provider rebuilds", function()
        ZenSpec.replace("readcollection", {
            default_collection_name = "favorites",
            coll = {
                favorites = {
                    a = { file = "/library/alpha.epub", order = 2 },
                    b = { file = "/library/beta.epub", order = 1 },
                },
            },
            coll_settings = {},
        })
        local Home = get_home_module(require("modules/filebrowser/patches/home_page"))
        local build_data_provider = get_build_data_provider(Home)
        local dcfg = {
            rows = { order = { "strip" }, enabled = { strip = true } },
            modules = { strip = {} },
        }
        local first = build_data_provider({ browser_cover_badges = {} }, dcfg)

        assert.is_true(first:shiftStripItems(
            { kind = "favorites" }, 1, "default", "next", "strip"))
        local restored = build_data_provider(
            { browser_cover_badges = {} }, dcfg, first:getStripPageState())
        local books = restored:getStripItemsForPage(
            { kind = "favorites" }, 1, "default", "strip", 0)

        assert.are.equal("/library/alpha.epub", books[1].path)
    end)

    it("restores a collection drill from its remembered label", function()
        ZenSpec.replace("readcollection", {
            coll = {
                Adventure = {
                    archived = { file = "/archive/old.epub", order = 0 },
                    a = { file = "/library/alpha.epub", order = 1 },
                    b = { file = "/library/beta.epub", order = 2 },
                },
            },
            coll_settings = {},
        })
        local Home = get_home_module(require("modules/filebrowser/patches/home_page"))
        local provider = get_build_data_provider(Home)({ browser_cover_badges = {} }, {
            rows = { order = { "strip" }, enabled = { strip = true } },
            modules = { strip = {} },
        })

        local books = provider:getStripItemsForPage({
            kind = "collections",
            drill = { label = "Adventure" },
        }, 4, "default", "strip", 0)

        assert.are.equal(2, #books)
        assert.are.equal("/library/alpha.epub", books[1].path)
    end)

    it("reports a remembered group that no longer exists", function()
        local groups = {
            { author = "Brandon Sanderson", files = { "/library/alpha.epub" } },
            { author = "Robert Jordan", files = { "/library/alpha.epub" } },
        }
        ZenSpec.replace("common/db_bookinfo", {
            getGroupedByAuthor = function() return groups end,
        })
        local Home = get_home_module(require("modules/filebrowser/patches/home_page"))
        local provider = get_build_data_provider(Home)({ browser_cover_badges = {} }, {
            rows = { order = { "strip" }, enabled = { strip = true } },
            modules = { strip = {} },
        })
        local function missing(drill)
            return provider:isStripGroupMissing({ kind = "authors", drill = drill })
        end

        assert.is_true(missing({ label = "Robert Jordan\nBrandon Sanderson" }))
        assert.is_false(missing({ label = "Robert Jordan" }))
        assert.is_false(missing({ label = "Just opened", files = {} }))
        assert.is_false(missing(nil))

        -- Nothing indexed (yet) says nothing about the group.
        groups = {}
        provider = get_build_data_provider(Home)({ browser_cover_badges = {} }, {
            rows = { order = { "strip" }, enabled = { strip = true } },
            modules = { strip = {} },
        })
        assert.is_false(missing({ label = "Robert Jordan" }))
    end)

    it("sorts Authors strip stacks like the Authors page", function()
        ZenSpec.replace("common/db_bookinfo", {
            getGroupedByAuthor = function()
                return {
                    { author = "Aaron Zulu", files = { "/library/alpha.epub" } },
                    { author = "Zoe Alpha", files = { "/library/beta.epub" } },
                }
            end,
        })
        local Home = get_home_module(require("modules/filebrowser/patches/home_page"))
        local cfg = {
            browser_cover_badges = {},
            group_view = {
                authors_collate = "authors_last",
                group_reverse = { authors = false },
            },
        }
        local provider = get_build_data_provider(Home)(cfg, {
            rows = { order = { "strip" }, enabled = { strip = true } },
            modules = { strip = {} },
        })

        local groups = provider:getStripItemsForPage(
            { kind = "authors" }, 4, "default", "strip", 0)

        assert.are.same({ "Zoe Alpha", "Aaron Zulu" }, {
            groups[1].group_label,
            groups[2].group_label,
        })

        cfg.group_view.group_reverse.authors = true
        groups = provider:getStripItemsForPage(
            { kind = "authors" }, 4, "default", "strip", 0)
        assert.are.same({ "Aaron Zulu", "Zoe Alpha" }, {
            groups[1].group_label,
            groups[2].group_label,
        })
    end)

    it("returns tag stacks and drills into their books", function()
        ZenSpec.replace("common/db_bookinfo", {
            getGroupedByTags = function()
                return {{
                    tag = "Science",
                    files = { "/library/alpha.epub", "/library/beta.epub" },
                }}
            end,
        })
        local Home = get_home_module(require("modules/filebrowser/patches/home_page"))
        local provider = get_build_data_provider(Home)({ browser_cover_badges = {} }, {
            rows = { order = { "strip" }, enabled = { strip = true } },
            modules = { strip = {} },
        })

        local groups = provider:getStripItemsForPage(
            { kind = "tags" }, 4, "default", "strip", 0)
        assert.is_true(groups[1].is_group)
        assert.are.equal("Science", groups[1].group_label)
        assert.are.equal(2, groups[1].group_count)

        local books = provider:getStripItemsForPage({
            kind = "tags",
            drill = { label = "Science" },
        }, 4, "default", "strip", 0)
        assert.are.equal(2, #books)
        assert.is_nil(books[1].is_group)
    end)

    it("groups series in Home tag books and restores a series drill", function()
        local tagged = { "/library/alpha.epub", "/library/beta.epub", "/library/solo.epub" }
        ZenSpec.replace("common/db_bookinfo", {
            getGroupedByTags = function()
                return { { tag = "Science", files = tagged } }
            end,
            getTagBooks = function() return tagged end,
            getLightMetadata = function()
                return {
                    [tagged[1]] = { series = "Saga", series_index = 2 },
                    [tagged[2]] = { series = "Saga", series_index = 1 },
                }
            end,
            groupPathsBySeries = group_paths_by_series,
        })
        local Home = get_home_module(require("modules/filebrowser/patches/home_page"))
        local provider = get_build_data_provider(Home)({
            features = { automatic_series_grouping = true },
            browser_cover_badges = {},
        }, {
            rows = { order = { "strip" }, enabled = { strip = true } },
            modules = { strip = {} },
        })

        local tag = { kind = "tags", drill = { label = "Science" } }
        local books = provider:getStripItemsForPage(tag, 4, "default", "strip", 0)
        assert.are.equal(2, #books)
        assert.are.equal("Saga", books[1].group_label)
        assert.are.same({ tagged[2], tagged[1] }, books[1].group_files)
        local series = provider:getStripItemsForPage({
            kind = "tags",
            drill = { label = "Saga", series = true, parent = { label = "Science" } },
        }, 4, "default", "strip", 0)
        assert.are.same({ tagged[2], tagged[1] }, {
            series[1].path, series[2].path,
        })
        local direct = provider:getStripItemsForPage(
            { kind = "tag", value = "Science" }, 4, "default", "strip", 0)
        assert.are.equal("Saga", direct[1].group_label)
    end)

    it("returns language stacks and drills into their books", function()
        ZenSpec.replace("common/db_bookinfo", {
            getGroupedByLanguage = function()
                return {{
                    language = "en",
                    files = { "/library/alpha.epub", "/library/beta.epub" },
                }}
            end,
        })
        local Home = get_home_module(require("modules/filebrowser/patches/home_page"))
        local provider = get_build_data_provider(Home)({ browser_cover_badges = {} }, {
            rows = { order = { "strip" }, enabled = { strip = true } },
            modules = { strip = {} },
        })

        local groups = provider:getStripItemsForPage(
            { kind = "languages" }, 4, "default", "strip", 0)
        assert.is_true(groups[1].is_group)
        assert.are.equal("English", groups[1].group_label)
        assert.are.equal(2, groups[1].group_count)

        local books = provider:getStripItemsForPage({
            kind = "languages",
            drill = { label = "English" },
        }, 4, "default", "strip", 0)
        assert.are.equal(2, #books)
        assert.is_nil(books[1].is_group)
    end)

end)
