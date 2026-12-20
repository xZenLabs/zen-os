-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Shared setup for the home strip widget specs; each part file calls it inside its describe.
return function()
    setfenv(1, getfenv(2)) -- the calling spec's busted globals: before_each, assert, spy
    local fx = {}
    fx.State = require("common/core/state")

    fx.widget_class = function(kind)
        return {
            new = function(_, values)
                values = values or {}
                values.kind = kind
                local width = values.width
                local height = values.height
                if not width or not height then
                    local total_w, max_h = 0, 0
                    for _i, child in ipairs(values) do
                        local size = child.getSize and child:getSize() or child.dimen or {}
                        total_w = total_w + (size.w or 0)
                        max_h = math.max(max_h, size.h or 0)
                    end
                    width = width or (values.text and #values.text * 6) or total_w
                    height = height or max_h
                end
                values.dimen = values.dimen or { x = 0, y = 0, w = width or 1, h = height or 12 }
                values.getSize = values.getSize or function(self) return self.dimen end
                values.paintTo = values.paintTo or function() end
                values.free = values.free or function(self)
                    self.free_calls = (self.free_calls or 0) + 1
                end
                fx.created[#fx.created + 1] = values
                return values
            end,
        }
    end

    before_each(function()
        ZenSpec.pluginConfig()
        fx.feedback_regions = {}
        ZenSpec.replace("common/ui/button_feedback", { flashButton = function(region)
            fx.feedback_regions[#fx.feedback_regions + 1] = region
        end })
        fx.created, fx.cover_books, fx.empty_sources, fx.folder_calls = {}, {}, {}, {}
        fx.folder_calls.builds = {}
        fx.folder_needs_hydration = false
        fx.library_font_sizes, fx.scheduled = {}, {}
        fx.scheduled_delays = {}
        fx.screen_width, fx.screen_height = 800, 600
        fx.cover_frame_border = 0
        fx.touch_device = false
        fx.State.navbar_open_tab = nil
        rawset(_G, "ZEN_SPEC_PLUGIN", nil)
        fx.State.set_opening_banner_cover = nil
        ZenSpec.replace("common/ui/background", { tile_bg = function(color) return color end })
        ZenSpec.replace("ffi/blitbuffer", {
            COLOR_BLACK = "black", COLOR_WHITE = "white", COLOR_LIGHT_GRAY = "lightgray",
            COLOR_GRAY_6 = "gray6", COLOR_DARK_GRAY = "darkgray",
        })
        ZenSpec.replace("modules/library/cover_art/corner_banner", { paint = function() end })
        ZenSpec.replace("ui/geometry", {
            new = function(_, values)
                values.x, values.y = values.x or 0, values.y or 0
                function values:contains(pos)
                    return pos.x >= (self.x or 0) and pos.x < (self.x or 0) + self.w
                        and pos.y >= (self.y or 0) and pos.y < (self.y or 0) + self.h
                end
                return values
            end,
        })
        for _i, name in ipairs({
            "ui/widget/horizontalgroup", "ui/widget/horizontalspan",
            "ui/widget/container/framecontainer", "ui/widget/container/centercontainer",
            "ui/widget/container/leftcontainer", "ui/widget/container/topcontainer",
            "ui/widget/overlapgroup",
            "ui/widget/textwidget", "ui/widget/textboxwidget",
            "ui/widget/linewidget",
            "ui/widget/container/inputcontainer", "ui/widget/verticalgroup",
            "ui/widget/verticalspan", "ui/widget/iconwidget",
        }) do
            ZenSpec.replace(name, fx.widget_class(name))
        end
        ZenSpec.replace("ui/gesturerange", fx.widget_class("gesture"))
        ZenSpec.fake("device", {
            screen = {
                getWidth = function() return fx.screen_width end,
                getHeight = function() return fx.screen_height end,
            },
            isTouchDevice = function() return fx.touch_device end,
        })
        ZenSpec.replace("ui/font", { getFace = function(_, name, size) return { name = name, size = size } end })
        ZenSpec.replace("common/core/utils", setmetatable({
            deepcopy = function(value)
                if type(value) ~= "table" then return value end
                local out = {}
                for key, item in pairs(value) do out[key] = item end
                return out
            end,
            formatPageCount = function(pages) return tostring(pages) end,
        }, { __index = dofile(ZenSpec.root .. "/common/core/utils.lua") }))
        ZenSpec.replace("common/ui/badges", setmetatable({
            getBadgeColor = function() return "badge" end,
            getBadgeTextColor = function() return "text" end,
            isBadgeDark = function() return false end,
            getBadgeInset = function() return 1 end,
        }, { __index = dofile(ZenSpec.root .. "/common/ui/badges.lua") }))
        local function library_face(size)
            fx.library_font_sizes[#fx.library_font_sizes + 1] = size
            return { name = "LibraryFont", size = size }
        end
        ZenSpec.replace("common/ui/fonts/library_font", {
            getFace = library_face,
            getStyleFace = function(face, size)
                if face == "default" then return library_face(size) end
                return require("ui/font"):getFace(face, size)
            end,
            scaleValue = function() error("home strip used library font size") end,
        })
        ZenSpec.replace("modules/library/cover_art/cover_common", {
            BORDER_SIZE = 2,
            make_cover_widget = function(book, _max_w, max_h, options)
                fx.cover_books[#fx.cover_books + 1] = book
                local cover = fx.widget_class("cover"):new{
                    width = 80 + fx.cover_frame_border * 2,
                    height = max_h,
                    bordersize = options and options.border or 0,
                }
                if options and options.decorate then options.decorate(cover) end
                return cover, 80, max_h, book.is_cover_pending == true
            end,
            set_dimmed_border = function(frame, dimmed)
                frame._zen_cover_border_color = dimmed and "gray6" or nil
            end,
            make_empty_placeholder_cover = function(_max_w, max_h)
                fx.empty_sources[#fx.empty_sources + 1] = true
                local cover = fx.widget_class("cover"):new{ width = 80, height = max_h }
                return cover, 80, max_h
            end,
            get_empty_message = function(source)
                if source == "recently_read" then return "Start reading a book to fill this space." end
                return "No books found"
            end,
        })
        ZenSpec.replace("common/books/cover_utils", {
            getRatio = function() return 2 / 3 end,
            calcDims = function(_width, height)
                return 80, height
            end,
            getFolderPreviewBounds = function(_mode, width, height)
                return width, height
            end,
        })
        ZenSpec.replace("modules/library/cover_art/folder_cover", {
            build = function(menu, entry, title, width, height, options)
                local build = {
                    menu = menu,
                    entry = entry,
                    title = title,
                    width = width,
                    height = height,
                    options = options,
                }
                fx.folder_calls.build = build
                fx.folder_calls.builds[#fx.folder_calls.builds + 1] = build
                local pending = fx.folder_needs_hydration and options.cached_only == true
                if options.cached_only == false then fx.folder_needs_hydration = false end
                local paths = entry._zen_files or {}
                local entries = {}
                for _i, path in ipairs(paths) do
                    entries[#entries + 1] = { is_file = true, path = path }
                end
                return {
                    frame = fx.widget_class("folder-cover"):new{
                        width = width + 4,
                        height = height + 4,
                    },
                    title = title,
                    count = #paths,
                    cover_count = pending and 0 or 1,
                    entries = entries,
                    mode = "normal",
                    needs_hydration = pending,
                }
            end,
            overlayName = function(cover, options)
                fx.folder_calls.overlay = { cover = cover, options = options }
                return fx.widget_class("folder-overlay"):new{
                    width = options.width,
                    height = options.height,
                    cover,
                }
            end,
            decorateWidget = function(widget, frame, count, config)
                fx.folder_calls.decorate = {
                    widget = widget,
                    frame = frame,
                    count = count,
                    config = config,
                }
                return widget
            end,
        })
        ZenSpec.replace("common/data/memory_policy", {
            getProfile = function() return { pressure = "normal" } end,
            canPreload = function() return true end,
        })
        ZenSpec.fake("gettext")
        ZenSpec.fake("ui/uimanager", {
            scheduleIn = function(_, delay, callback)
                fx.scheduled[#fx.scheduled + 1] = callback
                fx.scheduled_delays[#fx.scheduled_delays + 1] = delay
            end,
            unschedule = function(_, callback)
                for i = #fx.scheduled, 1, -1 do
                    if fx.scheduled[i] == callback then
                        table.remove(fx.scheduled, i)
                        table.remove(fx.scheduled_delays, i)
                    end
                end
            end,
        })
        ZenSpec.unload("common/ui/widget_resources")
        ZenSpec.unload("modules/library/home/widgets/strip_controls")
        ZenSpec.unload("modules/library/home/widgets/strip_common")
        ZenSpec.unload("modules/library/home/widgets/strip_common/paint")
        ZenSpec.unload("modules/library/home/widgets/strip")
    end)


    fx.has_text = function(expected)
        for _i, widget in ipairs(fx.created) do
            if widget.text == expected then return true end
        end
        return false
    end

    fx.run_scheduled = function()
        local callback = table.remove(fx.scheduled, 1)
        table.remove(fx.scheduled_delays, 1)
        if callback then callback() end
    end
    return fx
end
