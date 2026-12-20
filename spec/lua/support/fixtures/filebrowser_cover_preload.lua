-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Shared setup for the filebrowser cover preloading specs; each part file calls it inside its describe.
return function()
    setfenv(1, getfenv(2)) -- the calling spec's busted globals: before_each, assert, spy
    local ctx = {}
    ctx.State = require("common/core/state")

    ctx.bitmap = function(path)
        return {
            path = path,
            free = function() end,
        }
    end

    ctx.render_key = function(path, width, height)
        return table.concat({ path, width, height }, "\31")
    end

    ctx.metric_value = function(measurement, name)
        for index = 3, #measurement - 1 do
            if measurement[index] == name then return measurement[index + 1] end
        end
    end

    ctx.measurement_named = function(name)
        for index = 1, #ctx.measurements do
            if ctx.measurements[index][1] == name then return ctx.measurements[index] end
        end
    end

    ctx.last_measurement_named = function(name)
        for index = #ctx.measurements, 1, -1 do
            if ctx.measurements[index][1] == name then return ctx.measurements[index] end
        end
    end

    ctx.settle_page_turn = function(menu)
        local update = assert(menu._zen_cover_page_update_fn)
        require("ui/uimanager"):unschedule(update)
        update()
    end

    before_each(function()
        ctx.scheduled = {}
        ctx.scheduled_delays = {}
        ctx.warmed = {}
        ctx.measurements = {}
        ctx.extracting = false
        ctx.update_items = function() end
        ctx.dirty = {}
        ctx.extraction_launches = {}
        ctx.generated = {}
        ctx.decoded = {}
        ctx.book_infos = {}
        ctx.render_entries = {}
        ctx.render_hits = 0
        ctx.render_misses = 0
        ctx.render_puts = 0
        ctx.render_calls = {}
        ctx.render_scalings = 0
        ctx.next_page = function() return true end
        ctx.previous_page = function() return true end
        ctx.goto_page = function(menu, page)
            menu.page = page
            return true
        end
        ctx.mosaic_item = {
            update = function() end,
            paintTo = function() end,
        }
        ctx.memory_pressure = "normal"
        ctx.folder_cover_mode = "normal"
        ctx.folder_preview_entries = {}
        ctx.folder_preview_limits = {}
        ctx.folder_explicit_covers = {}
        ctx.folder_cover_file_checks = {}
        ctx.gallery_warms = {}
        ctx.gallery_cached = {}
        ctx.preload_order = {}
        ctx.status_warmed = {}
        ctx.decode_drops = {}
        ctx.render_drops = {}
        ctx.db_closes = 0
        ctx.device = { screen_saver_mode = false }
        ctx.State.suppress_filemanager_covers = nil
        ctx.State.hidden_home_bootstrap = nil

        ZenSpec.replace("covermenu", {
            updateItems = function(menu, ...)
                return ctx.update_items(menu, ...)
            end,
            onCloseWidget = function() end,
            onGotoPage = function(menu, page, ...) return ctx.goto_page(menu, page, ...) end,
        })
        ZenSpec.replace("device", ctx.device)
        ZenSpec.replace("ui/widget/filechooser", {
            updateItems = function(menu, ...)
                return ctx.update_items(menu, ...)
            end,
            onNextPage = function(menu, ...) return ctx.next_page(menu, ...) end,
            onPrevPage = function(menu, ...) return ctx.previous_page(menu, ...) end,
            onGotoPage = function(menu, page, ...) return ctx.goto_page(menu, page, ...) end,
            onCloseWidget = function() end,
        })
        ZenSpec.replace("ui/widget/menu", {
            onNextPage = function(menu, ...) return ctx.next_page(menu, ...) end,
            onPrevPage = function(menu, ...) return ctx.previous_page(menu, ...) end,
            onGotoPage = function(menu, page, ...) return ctx.goto_page(menu, page, ...) end,
        })
        ZenSpec.replace("mosaicmenu", {
            _zen_mosaic_item_class = ctx.mosaic_item,
        })
        ZenSpec.fake("ui/uimanager", {
            _window_stack = {},
            nextTick = function(_self, fn)
                fn()
            end,
            tickAfterNext = function(_self, fn)
                ctx.scheduled[#ctx.scheduled + 1] = fn
                ctx.scheduled_delays[#ctx.scheduled_delays + 1] = 0
            end,
            scheduleIn = function(_self, delay, fn)
                ctx.scheduled[#ctx.scheduled + 1] = fn
                ctx.scheduled_delays[#ctx.scheduled_delays + 1] = delay
            end,
            unschedule = function(_self, fn)
                for index = #ctx.scheduled, 1, -1 do
                    if ctx.scheduled[index] == fn then
                        table.remove(ctx.scheduled, index)
                        table.remove(ctx.scheduled_delays, index)
                    end
                end
            end,
            setDirty = function(_self, widget, mode, region, dither)
                if type(mode) == "function" then
                    mode, region, dither = mode()
                end
                ctx.dirty[#ctx.dirty + 1] = {
                    widget = widget, mode = mode, region = region, dither = dither,
                }
            end,
        })
        local geometry = {}
        geometry.__index = geometry
        function geometry:combine(other)
            local x = math.min(self.x, other.x)
            local y = math.min(self.y, other.y)
            local right = math.max(self.x + self.w, other.x + other.w)
            local bottom = math.max(self.y + self.h, other.y + other.h)
            return setmetatable({ x = x, y = y, w = right - x, h = bottom - y }, geometry)
        end
        ZenSpec.replace("ui/geometry", {
            new = function(_self, values) return setmetatable(values, geometry) end,
        })
        ZenSpec.replace("common/ui/background", {
            library_active = function() return false end,
        })
        ZenSpec.replace("bookinfomanager", {
            subprocesses_collect_interval = 10,
            getSetting = function() return false end,
            isExtractingInBackground = function() return ctx.extracting end,
            extractInBackground = function(_self, files)
                ctx.extraction_launches[#ctx.extraction_launches + 1] = files
                ctx.extracting = true
                return true
            end,
            terminateBackgroundJobs = function() end,
            closeDbConnection = function() ctx.db_closes = ctx.db_closes + 1 end,
            getBookInfo = function(_self, path)
                ctx.warmed[#ctx.warmed + 1] = path
                ctx.preload_order[#ctx.preload_order + 1] = "cover:" .. path
                local configured = ctx.book_infos[path]
                if configured == false then return nil end
                if configured and configured.has_cover == false then
                    return {
                        has_cover = false,
                        title = configured.title,
                        authors = configured.authors,
                    }
                end
                return {
                    has_cover = true,
                    cover_bb = ctx.bitmap(path),
                    cover_w = configured and configured.cover_w,
                    cover_h = configured and configured.cover_h,
                }
            end,
        })
        ZenSpec.replace("common/books/book_status", {
            getFileStatusData = function(path)
                ctx.status_warmed[#ctx.status_warmed + 1] = path
                ctx.preload_order[#ctx.preload_order + 1] = "status:" .. path
                return {}
            end,
        })
        ZenSpec.replace("common/data/cover_decode_cache", {
            has = function(_self, path) return ctx.decoded[path] == true end,
            getFreshMetadata = function(_self, path) return ctx.book_infos[path] end,
            drop = function(_self, path) ctx.decode_drops[#ctx.decode_drops + 1] = path end,
            stats = function()
                return {
                    bytes = 0,
                    hits = 0,
                    misses = 0,
                    full_reads = 0,
                    decode_reads = 0,
                    decode_read_ms = 0,
                    validation_ms = 0,
                }
            end,
        })
        ZenSpec.replace("common/data/cover_render_cache", {
            drop = function(_self, path) ctx.render_drops[#ctx.render_drops + 1] = path end,
            hasExact = function(_self, path, width, height)
                return ctx.render_entries[ctx.render_key(path, width, height)] == true
            end,
            hasReusable = function(_self, path, width, height)
                return ctx.render_entries[ctx.render_key(path, width, height)] == true
            end,
            get = function(_self, path, width, height)
                if ctx.render_entries[ctx.render_key(path, width, height)] then
                    ctx.render_hits = ctx.render_hits + 1
                    return ctx.bitmap(path)
                end
                ctx.render_misses = ctx.render_misses + 1
            end,
            getShared = function(_self, path, width, height)
                if ctx.render_entries[ctx.render_key(path, width, height)] then
                    ctx.render_hits = ctx.render_hits + 1
                    return ctx.bitmap(path)
                end
                ctx.render_misses = ctx.render_misses + 1
            end,
            put = function(_self, path, width, height, bb)
                ctx.render_entries[ctx.render_key(path, width, height)] = true
                ctx.render_puts = ctx.render_puts + 1
                return bb
            end,
            putShared = function(_self, path, width, height, bb)
                ctx.render_entries[ctx.render_key(path, width, height)] = true
                ctx.render_puts = ctx.render_puts + 1
                return bb, true
            end,
            releaseShared = function() return true end,
            render = function(self, path, source, width, height)
                ctx.render_calls[#ctx.render_calls + 1] = {
                    path = path, width = width, height = height,
                }
                local cached = self:get(path, width, height)
                if source then source:free() end
                if cached then return cached end
                ctx.render_scalings = ctx.render_scalings + 1
                local final = ctx.bitmap(path)
                self:put(path, width, height, final)
                return final
            end,
            renderShared = function(self, path, source, width, height)
                ctx.render_calls[#ctx.render_calls + 1] = {
                    path = path, width = width, height = height,
                }
                local cached = self:getShared(path, width, height)
                if source then source:free() end
                if cached then return cached, true end
                ctx.render_scalings = ctx.render_scalings + 1
                local final = ctx.bitmap(path)
                return self:putShared(path, width, height, final)
            end,
            stats = function()
                return {
                    bytes = 0,
                    hits = ctx.render_hits,
                    misses = ctx.render_misses,
                    puts = ctx.render_puts,
                }
            end,
        })
        ZenSpec.replace("common/data/memory_policy", {
            applyCoverBudgets = function()
                return { pressure = ctx.memory_pressure }
            end,
            canPreload = function(profile)
                return profile.pressure == "normal"
            end,
        })
        ZenSpec.replace("config/manager", {
            get = function()
                return { features = { browser_cover_mosaic_uniform = true } }
            end,
        })
        ZenSpec.replace("common/books/folder_cover_files", {
            has = function(path, mode)
                ctx.folder_cover_file_checks[#ctx.folder_cover_file_checks + 1] = {
                    path = path,
                    mode = mode,
                }
                return ctx.folder_explicit_covers[path] == true
            end,
        })
        ZenSpec.replace("common/books/cover_utils", {
            getMode = function()
                if ctx.folder_cover_mode == "normal" then return "normal", 1, false end
                return ctx.folder_cover_mode, 4, true
            end,
            calcDims = function(width, height)
                local aspect = 2 / 3
                if height * aspect <= width then
                    return math.floor(height * aspect), height
                end
                return width, math.floor(width / aspect)
            end,
            getFolderPreviewBounds = function(mode, width, height, cover_count, slot)
                local aspect = 2 / 3
                local function calc(max_w, max_h)
                    if max_h * aspect <= max_w then
                        return math.floor(max_h * aspect), max_h
                    end
                    return max_w, math.floor(max_w / aspect)
                end
                local portrait_w, portrait_h = calc(width, height)
                if mode == "gallery" and cover_count > 1 then
                    local left_w = math.floor((portrait_w - 1) / 2)
                    local top_h = math.floor((portrait_h - 1) / 2)
                    local cell_w = (slot == 2 or slot == 4)
                        and portrait_w - 1 - left_w or left_w
                    local cell_h = slot > 2 and portrait_h - 1 - top_h or top_h
                    return math.max(1, cell_w), math.max(1, cell_h)
                end
                if mode == "stack" and cover_count > 1 then
                    local book_w = math.max(1, math.floor(portrait_w * 0.72))
                    local book_h = math.max(1, math.floor(book_w * portrait_h / portrait_w))
                    return book_w, book_h
                end
                return portrait_w, portrait_h
            end,
            fitDims = function(max_w, max_h, source_w, source_h)
                local scale = math.min(max_w / source_w, max_h / source_h)
                return math.floor(source_w * scale + 0.5),
                    math.floor(source_h * scale + 0.5)
            end,
            genCover = function(path, width, height)
                local aspect = 2 / 3
                local cached_width, cached_height
                if height * aspect <= width then
                    cached_width, cached_height = math.floor(height * aspect), height
                else
                    cached_width, cached_height = width, math.floor(width / aspect)
                end
                ctx.generated[#ctx.generated + 1] = {
                    path = path, width = width, height = height,
                    cached_width = cached_width, cached_height = cached_height,
                }
                local RenderCache = require("common/data/cover_render_cache")
                local key = "generated:" .. path
                local cached = RenderCache:get(key, cached_width, cached_height)
                if cached then return cached end
                local final = ctx.bitmap(path)
                RenderCache:put(key, cached_width, cached_height, final)
                return final
            end,
            genCoverShared = function(path, width, height)
                local aspect = 2 / 3
                local cached_width, cached_height
                if height * aspect <= width then
                    cached_width, cached_height = math.floor(height * aspect), height
                else
                    cached_width, cached_height = width, math.floor(width / aspect)
                end
                ctx.generated[#ctx.generated + 1] = {
                    path = path, width = width, height = height,
                    cached_width = cached_width, cached_height = cached_height,
                }
                local RenderCache = require("common/data/cover_render_cache")
                local key = "generated:" .. path
                local cached = RenderCache:getShared(key, cached_width, cached_height)
                if cached then
                    return cached, cached_width, cached_height, true, key
                end
                local final = ctx.bitmap(path)
                local stored, owned = RenderCache:putShared(
                    key, cached_width, cached_height, final)
                return stored, cached_width, cached_height, owned, key
            end,
            hasCachedGeneratedCover = function(path, width, height)
                local cached_width, cached_height
                if height * (2 / 3) <= width then
                    cached_width, cached_height = math.floor(height * (2 / 3)), height
                else
                    cached_width, cached_height = width, math.floor(width / (2 / 3))
                end
                return ctx.render_entries[ctx.render_key(
                    "generated:" .. path, cached_width, cached_height)] == true
            end,
        })
        ZenSpec.replace("modules/library/cover_art/folder_cover", {
            isSupported = function(entry, menu)
                return entry and (entry._zen_files or entry.series_items
                    or entry.is_directory == true or entry.mode == "directory"
                    or (entry.attr and entry.attr.mode == "directory")
                    or (menu and menu._zen_coll_list and entry.name)) and true or false
            end,
            previewEntries = function(menu, entry, limit)
                ctx.folder_preview_limits[#ctx.folder_preview_limits + 1] = limit
                local values = ctx.folder_preview_entries[entry.path]
                    or entry._zen_files or entry.series_items
                local is_collection = menu and menu._zen_coll_list and entry.name
                if not values and is_collection
                        and type(menu._zen_get_collection_files) == "function" then
                    values = menu._zen_get_collection_files(entry.name)
                end
                local entries = {}
                for index = 1, math.min(limit, #(values or {})) do
                    local value = values[index]
                    entries[index] = type(value) == "table" and value
                        or { is_file = true, path = value }
                end
                local physical = not (entry._zen_files or entry.series_items or is_collection)
                    and (entry.is_directory == true or entry.mode == "directory"
                        or (entry.attr and entry.attr.mode == "directory"))
                return entries, physical, #(values or {}), false, 0, true
            end,
            isGalleryCached = function(_menu, entry)
                return ctx.gallery_cached[entry.path] == true
            end,
            warmGallery = function(menu, entry, menu_text, width, height, options)
                ctx.preload_order[#ctx.preload_order + 1] = "gallery:" .. tostring(entry.path)
                ctx.gallery_warms[#ctx.gallery_warms + 1] = {
                    menu = menu,
                    entry = entry,
                    menu_text = menu_text,
                    width = width,
                    height = height,
                    options = options,
                }
                return true, false
            end,
        })
        local tick = 0
        ZenSpec.replace("common/core/zen_logger", {
            now = function()
                tick = tick + 0.001
                return tick
            end,
            new = function()
                return {
                    measure = function(...)
                        ctx.measurements[#ctx.measurements + 1] = { ... }
                    end,
                    warn = function() end,
                }
            end,
        })
        ZenSpec.replace("dbg", { is_on = true })
        ZenSpec.unload("modules/library/covers/cover_preload")
    end)

    after_each(function()
        ctx.State.suppress_filemanager_covers = nil
        ctx.State.hidden_home_bootstrap = nil
    end)
    return ctx
end
