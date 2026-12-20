-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Shared setup for the home data and book caches specs; each part file calls it inside its describe.
return function()
    setfenv(1, getfenv(2)) -- the calling spec's busted globals: before_each, assert, spy
    local fx = {}
    fx.group_paths_by_series = require("common/data/db_bookinfo").groupPathsBySeries
    fx.State = require("common/core/state")


    before_each(function()
        -- Load the built-in book sources up front: their first registration fires changed(), and Home's
        -- listener would clear the dataset a test is reading if that happened mid-build.
        require("common/books/book_sources").revision()
        fx.State.last_read_file = nil
        fx.doc_open_count = 0
        fx.history_reload_count = 0
        fx.status_lookup_count = 0
        fx.stable_contexts = {}
        fx.favorite_lookup_count = 0
        fx.book_info_reads = 0
        fx.stats_query_count = 0
        fx.top_menu_count = 0
        fx.resolved_status = "reading"
        fx.history_items = { { file = "/library/alpha.epub" } }

        ZenSpec.replace("config/manager", { get = function() return {} end })
        ZenSpec.replace("ffi/blitbuffer", { COLOR_WHITE = "white", COLOR_BLACK = "black" })
        ZenSpec.fake("device", {
            screen = {
                getHeight = function() return 900 end,
            },
        })
        ZenSpec.replace("apps/filemanager/filemanager", {
            instance = {
                menu = {
                    onShowMenu = function()
                        fx.top_menu_count = fx.top_menu_count + 1
                        return true
                    end,
                },
            },
        })
        ZenSpec.fake("ui/uimanager", {
            nextTick = function(_self, callback) callback() end,
        })
        ZenSpec.replace("modules/library/home/quotes", {})
        ZenSpec.replace("modules/library/home/presets", {
            featuredSourceKey = function(source)
                local kind = type(source) == "table" and source.kind or source
                if kind == "custom" then return "custom_featured" end
                if kind == "to_be_read" then return "to_be_read" end
                return "recently_read"
            end,
        })
        ZenSpec.replace("common/books/reading_goals", {})
        -- Keep the stats-change signature off the real datastorage.
        ZenSpec.replace("common/data/db_connection", {
            getStatsDbPath = function() return "/data/statistics.sqlite3" end,
        })
        ZenSpec.replace("common/data/db_stats", {
            queryHomeStats = function(_fields, exclude_cbz_cbr)
                fx.stats_query_count = fx.stats_query_count + 1
                return { today_pages = exclude_cbz_cbr and 7 or 12 }
            end,
        })
        ZenSpec.replace("config/preset_store", {})
        ZenSpec.replace("modules/library/home/components/registry", {
            get = function(id) return { id = id } end,
            list = function() return {} end,
            baseSizeUnits = function() return 2 end,
            minUnits = function() return 1 end,
            itemWidth = function() return 6 end,
            isLandscape = function() return false end,
            resolveItem = function(id, comp)
                return setmetatable({ id = id, type = comp.id, _home_units = 2, _home_w = 6 }, { __index = comp })
            end,
            setRefreshCallback = function() end,
        })
        ZenSpec.replace("modules/library/pages/standalone_page", {})
        ZenSpec.replace("common/core/shared_state", {
            register = function() return {} end,
            registerLoader = function() end,
        })
        ZenSpec.replace("common/books/title_sort", {
            key = function(value) return tostring(value) end,
            comparator = function()
                return function(first, second) return tostring(first) < tostring(second) end
            end,
        })
        ZenSpec.replace("common/ui/widget_resources", {})
        ZenSpec.replace("common/ui/background", { tile_bg = function(color) return color end })
        ZenSpec.replace("common/data/cover_decode_cache", {
            getFreshMetadata = function() end,
        })
        ZenSpec.replace("common/data/cover_render_cache", {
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
                fx.doc_open_count = fx.doc_open_count + 1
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
                fx.book_info_reads = fx.book_info_reads + 1
                return {
                    title = "Alpha", authors = "Author", pages = 400,
                    cover_fetched = true, ignore_cover = true,
                }
            end,
        })
        ZenSpec.replace("modules/library/integrations/rakuyomi", {
            getMetadata = function() end,
        })
        ZenSpec.replace("modules/library/integrations/kindle_library", {
            isBookPath = function() return false end,
            getBookPaths = function() return {} end,
        })
        ZenSpec.replace("readhistory", {
            hist = fx.history_items,
            reload = function() fx.history_reload_count = fx.history_reload_count + 1 end,
        })
        ZenSpec.replace("readcollection", {
            isFileInCollections = function()
                fx.favorite_lookup_count = fx.favorite_lookup_count + 1
                return true
            end,
        })
        ZenSpec.replace("common/core/paths", {
            getHomeDir = function() return "/library" end,
            normPath = function(path) return path end,
            isInHomeDir = function(path)
                return path == "/library" or path:sub(1, 9) == "/library/"
            end,
        })
        ZenSpec.replace("common/books/book_status", {
            isImageFile = function() return false end,
            includeNewInTBREnabled = function() return false end,
            getEffectiveStatus = function(status, percent_finished)
                if status then return status end
                return percent_finished and "reading" or "new"
            end,
            getComputedStatus = function() return "reading" end,
            getDisplayStatus = function(_path, status) return status end,
            getFileStatusData = function(path)
                fx.status_lookup_count = fx.status_lookup_count + 1
                local doc_settings = require("docsettings"):open(path)
                return {
                    status = fx.resolved_status,
                    percent_finished = 0.25,
                    effective_status = fx.resolved_status,
                    doc_settings = doc_settings,
                }
            end,
            getEffectiveStatusFromFile = function()
                fx.status_lookup_count = fx.status_lookup_count + 1
                return "reading"
            end,
        })
        ZenSpec.replace("common/books/tbr_index", {
            refreshPath = function() end,
        })
        ZenSpec.replace("common/core/utils", {
            getStablePageCount = function(_path, fallback, context)
                fx.stable_contexts[#fx.stable_contexts + 1] = context
                return fallback
            end,
        })
        ZenSpec.unload("common/data/memory_policy")
        ZenSpec.unload("modules/library/home")
    end)

    after_each(function()
        fx.State.last_read_file = nil
        fx.State.rakuyomi = nil
    end)

    -- Home's API as it registers with the memory policy on require, plus the internals its parts share.
    fx.load_home = function()
        local MemoryPolicy = require("common/data/memory_policy")
        local CACHE = "modules/library/home/cache"
        local register, build_cache = MemoryPolicy.registerHomeCache, require(CACHE)
        local Home, ctx
        MemoryPolicy.registerHomeCache = function(api) Home = api; return register(api) end
        ZenSpec.replace(CACHE, function(shared) ctx = shared; return build_cache(shared) end)
        local ok, err = pcall(require, "modules/library/home")
        MemoryPolicy.registerHomeCache, package.loaded[CACHE] = register, build_cache
        assert(ok, err)
        return Home, {
            build_home_content = ctx.build_home_content,
            wrap_home_focus_target = ctx.wrap_home_focus_target,
            request_home_repaint = ctx.request_home_repaint,
            refresh_home_clock_widgets = ctx.refresh_home_clock_widgets,
            install_home_key_handlers = ctx.install_home_key_handlers,
            set_home_menu = function(menu) ctx.home_menu = menu end,
        }
    end
    return fx
end
