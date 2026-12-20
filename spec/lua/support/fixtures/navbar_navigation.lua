-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Shared setup for the file browser navbar navigation specs; each part file calls it inside its describe.
return function()
    setfenv(1, getfenv(2)) -- the calling spec's busted globals: before_each, assert, spy
    local ctx = {}
    ctx.State = require("common/core/state")

    ctx.class = function(methods)
        methods = methods or {}
        methods.extend = methods.extend or function(self, child)
            child = child or {}
            child.extend = self.extend
            return setmetatable(child, { __index = self })
        end
        methods.new = methods.new or function(self, values)
            values = values or {}
            values.dimen = values.dimen or { w = values.width or 20, h = values.height or 20 }
            values.dimen.x, values.dimen.y = values.dimen.x or 0, values.dimen.y or 0
            values.getSize = values.getSize or function(widget) return widget.dimen end
            values.free = values.free or function() end
            values.paintTo = values.paintTo or self.paintTo
            ctx.built_widgets[#ctx.built_widgets + 1] = { widget = values, class = self }
            return values
        end
        return methods
    end

    ctx.measurement_detail = function(measurement, key)
        for index = 1, #(measurement and measurement.details or {}) - 1 do
            if measurement.details[index] == key then
                return measurement.details[index + 1]
            end
        end
    end

    before_each(function()
        ctx.original_rakuyomi = ctx.State.rakuyomi
        ZenSpec.replace("common/ui/button_feedback", {
            flashButton = function() error("navbar buttons must not flash") end,
        })
        ctx.calls = {}
        ctx.library_font_sizes = {}
        ctx.home_widget = {}
        ctx.allow_group_prewarm = true
        ctx.base_observation = nil
        ctx.measurements = {}
        ctx.dir_entries = {}
        ctx.dir_mtimes = {}
        ctx.dir_scan_calls = 0
        ctx.home_show_callback = nil
        ctx.home_refresh_type = nil
        ctx.setup_observation = nil
        ctx.initial_reinject_callback = nil
        ctx.native_available = true
        ctx.native_launches = {}
        ctx.dispatcher_executions = {}
        ctx.real_paths = {}
        ctx.page_refreshes = 0
        ctx.device_has_keys = false
        ctx.screen_rotation_mode = 0
        ctx.screen_is_color = false
        ctx.built_widgets = {}
        ctx.device_input = {
            disable_double_tap = true,
            tap_interval_override = nil,
        }
        ctx.original_color_text_widget = package.loaded["common/ui/color_text_widget"]
        ZenSpec.unload("common/ui/color_text_widget")
        ctx.shared = {
            home = {
                showHomeView = function(inject, refresh_type)
                    ctx.calls[#ctx.calls + 1] = "home"
                    ctx.home_refresh_type = refresh_type
                    if ctx.home_show_callback then ctx.home_show_callback(inject) end
                end,
                closeAll = function() ctx.calls[#ctx.calls + 1] = "close_home" end,
                getActiveWidgets = function() return { ctx.home_widget } end,
                isActiveOnTop = function() return true end,
            },
            group_view = {
                showAuthorsView = function() ctx.calls[#ctx.calls + 1] = "authors" end,
                showSeriesView = function() ctx.calls[#ctx.calls + 1] = "series" end,
                showTagsView = function() ctx.calls[#ctx.calls + 1] = "tags" end,
                showTagDetail = function(tag, _inject, tab_id)
                    ctx.calls[#ctx.calls + 1] = "tag:" .. tag .. ":" .. tab_id
                end,
                showStatusView = function(status, label, _inject, tab_id)
                    ctx.calls[#ctx.calls + 1] = table.concat({
                        "status", status, label, tab_id,
                    }, ":")
                end,
                showTBRView = function() ctx.calls[#ctx.calls + 1] = "to_be_read" end,
                closeAll = function() ctx.calls[#ctx.calls + 1] = "close_groups" end,
            },
        }
        ctx.FileManager = ctx.class({
            onClose = function() ctx.calls[#ctx.calls + 1] = "close_filemanager" end,
            setupLayout = function(self)
                ctx.setup_observation = {
                    hidden = ctx.State.hidden_home_bootstrap,
                    deferred = ctx.State.defer_filemanager_listing,
                    invisible = self.invisible,
                }
                if self._test_setup_file_chooser then
                    self.file_chooser = self._test_setup_file_chooser
                end
            end,
            showFiles = function(self, path, focused)
                ctx.base_observation = {
                    hidden = ctx.State.hidden_home_bootstrap,
                    deferred = ctx.State.defer_filemanager_listing,
                    target_folder = ctx.State.open_target_folder,
                }
                ctx.FileManager.instance = self._test_next_instance or self
                self._test_next_instance = nil
                ctx.calls[#ctx.calls + 1] = "base:" .. tostring(path) .. ":" .. tostring(focused)
            end,
            onShowingReader = function() end,
            onSetRotationMode = function(_, mode)
                ctx.screen_rotation_mode = mode
            end,
        })
        ctx.FileManager.instance = nil
        ZenSpec.replace("apps/filemanager/filemanager", ctx.FileManager)
        ZenSpec.replace("ui/widget/filechooser", ctx.class({
            init = function() end,
            onPathChanged = function() end,
            onMenuSelect = function() end,
            onClose = function() end,
        }))
        ZenSpec.replace("apps/filemanager/filemanagerhistory", ctx.class({ onShowHist = function() end }))
        ZenSpec.replace("apps/filemanager/filemanagerfilesearcher", ctx.class({ onShowSearchResults = function() end }))
        ZenSpec.replace("apps/filemanager/filemanagercollection", ctx.class({
            onShowColl = function() end,
            onShowCollList = function() end,
        }))
        ZenSpec.replace("apps/filemanager/filemanagerutil", {})
        ZenSpec.replace("ui/widget/menu", ctx.class({ init = function() end, updateItems = function() end }))
        for _i, name in ipairs({
            "ui/widget/container/framecontainer", "ui/widget/container/inputcontainer",
            "ui/widget/horizontalgroup", "ui/widget/horizontalspan", "ui/widget/iconwidget",
            "ui/widget/linewidget", "ui/widget/textwidget", "ui/widget/verticalgroup",
            "ui/widget/verticalspan", "ui/widget/widget", "ui/widget/infomessage",
            "ui/gesturerange",
        }) do
            ZenSpec.replace(name, ctx.class())
        end
        ZenSpec.replace("ffi/blitbuffer", {
            COLOR_BLACK = "black", COLOR_DARK_GRAY = "dark", COLOR_WHITE = "white",
            TYPE_BB8 = 1,
            ColorRGB32 = function(r, g, b, a) return { r, g, b, a } end,
            new = function(w, h)
                return {
                    getWidth = function() return w end,
                    getHeight = function() return h end,
                    fill = function() end,
                    blitFrom = function() end,
                    invertRect = function(self) self.inverted = true end,
                    free = function() end,
                }
            end,
        })
        ZenSpec.fake("device", {
            input = ctx.device_input,
            screen = {
                getWidth = function() return 800 end,
                getHeight = function() return 600 end,
                getRotationMode = function() return ctx.screen_rotation_mode end,
                isColorScreen = function() return ctx.screen_is_color end,
            },
            hasKeys = function() return ctx.device_has_keys end,
        })
        ZenSpec.replace("ui/geometry", {
            new = function(_, values)
                function values:contains() return true end
                return values
            end,
        })
        ZenSpec.replace("ui/event", { new = function(_, name) return { name = name } end })
        ZenSpec.replace("ui/rendertext", { getGlyphByIndex = function() return nil end })
        ZenSpec.replace("ffi/util", {
            realpath = function(path) return ctx.real_paths[path] or path end,
        })
        ZenSpec.replace("dispatcher", {
            getDisplayList = function(settings)
                return settings.kindle_library and { { key = "kindle_library" } } or {}
            end,
            execute = function(_self, action)
                ctx.dispatcher_executions[#ctx.dispatcher_executions + 1] = action
            end,
        })
        ctx.UIManager = {
            _window_stack = {},
            -- A page switch is one full-screen "partial" refresh (flash cadence is KOReader's).
            setDirty = function(_self, widget, mode)
                if widget == nil and mode == "partial" then ctx.page_refreshes = ctx.page_refreshes + 1 end
            end,
            forceRePaint = function() ctx.page_refreshes = ctx.page_refreshes + 1 end,
            nextTick = function(_, callback)
                ctx.initial_reinject_callback = ctx.initial_reinject_callback or callback
                callback()
            end,
            scheduleIn = function() end,
            unschedule = function() end,
            show = function() end,
            close = function() end,
            closeWidgetsAbove = function() end,
            broadcastEvent = function() end,
        }
        ZenSpec.replace("ui/uimanager", ctx.UIManager)
        ZenSpec.replace("common/core/utils", {
            deepcopy = function(value)
                if type(value) ~= "table" then return value end
                local result = {}
                for key, child in pairs(value) do result[key] = child end
                return result
            end,
            closeWidgetsAbove = function() end,
        })
        ZenSpec.replace("common/ui/icons/icon_utils", {
            resolveLocalIcon = function(_, icon) return icon end,
            resolveIcon = function(_dir, icon) return "/icons/" .. icon .. ".svg" end,
        })
        ZenSpec.replace("common/core/paths", {
            getHomeDir = function() return "/library" end,
            getArchiveDir = function() return "/archive" end,
            isArchiveRoot = function(path) return path:gsub("/+$", "") == "/archive" end,
            isInHomeDir = function(path) return path:sub(1, 8) == "/library" end,
        })
        ZenSpec.replace("common/core/plugin_root", "/plugin")
        ZenSpec.replace("common/core/shared_state", {
            get = function(_, key) return ctx.shared[key] end,
        })
        ZenSpec.replace("common/data/memory_policy", {
            canPrewarmGroups = function() return ctx.allow_group_prewarm end,
        })
        ZenSpec.replace("modules/library/pages/standalone_page", {
            enable_gesture_manager_dispatch = function() end,
            enable_filemanager_dispatch = function() end,
        })
        ZenSpec.replace("common/ui/background", {
            library_active = function() return false end,
        })
        ZenSpec.replace("modules/interface/app_launcher/plugin_scan", { quickRSS = function() end })
        ZenSpec.replace("modules/interface/app_launcher/native_menu", {
            exists = function(id, scope)
                return ctx.native_available and id == "network" and scope == "filemanager"
            end,
            resolve = function(id, scope)
                if not ctx.native_available or id ~= "network" or scope ~= "filemanager" then
                    return nil
                end
                return function()
                    ctx.native_launches[#ctx.native_launches + 1] = id .. ":" .. scope
                end
            end,
        })
        ZenSpec.replace("common/ui/fonts/library_font", {
            getFace = function(size)
                ctx.library_font_sizes[#ctx.library_font_sizes + 1] = size
                return { size = size }
            end,
            getFontName = function() return "font" end,
            scaleValue = function() error("navbar used library font size") end,
        })
        ZenSpec.replace("libs/libkoreader-lfs", {
            attributes = function(path, field)
                if field == "mode" and (path == "/library" or path == "/archive"
                        or ctx.dir_mtimes[path]) then
                    return "directory"
                end
                if field == "modification" then return ctx.dir_mtimes[path] end
            end,
            dir = function(path)
                ctx.dir_scan_calls = ctx.dir_scan_calls + 1
                local entries = ctx.dir_entries[path] or {}
                local index = 0
                return function()
                    index = index + 1
                    return entries[index]
                end
            end,
        })
        ZenSpec.fake("gettext")
        ZenSpec.replace("common/core/zen_logger", {
            new = function()
                return {
                    dbg = function() end,
                    perf = function() end,
                    warn = function() end,
                    measure = function(message, elapsed, ...)
                        ctx.measurements[#ctx.measurements + 1] = {
                            message = message,
                            elapsed = elapsed,
                            details = { ... },
                        }
                    end,
                }
            end,
        })
        ZenSpec.stub(_G, { G_reader_settings = ZenSpec.memorySettings() })
        ZenSpec.pluginConfig()
        ZenSpec.stub(_G, { ZEN_SPEC_PLUGIN = {
            config = {
                features = { navbar = true, restore_library_view = false },
                navbar = {
                    active_tab_use_accent = false,
                    show_tabs = {
                        books = true, archive = true, folder = true, home = true,
                        authors = true, series = true,
                        tags = true, to_be_read = true, history = true,
                        favorites = true, collections = true, search = true,
                        page_left = true, page_right = true, menu = true,
                    },
                    tab_order = {
                        "home", "books", "archive", "authors", "series", "tags", "to_be_read",
                        "history", "favorites", "collections", "search",
                        "page_left", "page_right", "menu",
                    },
                    default_tab = "home",
                    folder_path = "/library/Fiction/",
                    show_icons = false,
                    show_labels = true,
                    label_size = 17,
                },
            },
        } })
        ZenSpec.unload("modules/interface/navbar")
        ZenSpec.applyFeature("modules/interface/navbar")
    end)

    after_each(function()
        ctx.State.rakuyomi = ctx.original_rakuyomi
        for _i, name in ipairs({
            "navbar_open_default_tab", "navbar_open_tab",
            "navbar_open_folder", "navbar_open_tag",
            "navbar_resolve_default_tab", "navbar_is_default_tab_active",
            "navbar_default_tab_icon",
            "active_tab_id", "active_tab_label",
            "reinject_fm_navbar", "reinject_navbars",
            "library_state", "open_home_after_filemanager",
            "open_target_tab", "force_default_library_tab",
            "open_target_folder", "open_target_tag",
            "keep_book_location",
            "hidden_home_bootstrap", "defer_filemanager_listing",
            "archive_listing_dirty",
            "rakuyomi_chapter_list_restored",
        }) do
            ctx.State[name] = nil
        end
        _G.ZEN_SPEC_PLUGIN = nil
        package.loaded["common/ui/color_text_widget"] = ctx.original_color_text_widget
    end)

    ctx.make_instance = function()
        local instance = {
            file_chooser = {
                path = "/library/subfolder",
                path_items = {},
                item_table = {},
                changeToPath = function(_, path) ctx.calls[#ctx.calls + 1] = "books:" .. path end,
                updateItems = function() ctx.calls[#ctx.calls + 1] = "covers" end,
                onPrevPage = function() ctx.calls[#ctx.calls + 1] = "previous" end,
                onNextPage = function() ctx.calls[#ctx.calls + 1] = "next" end,
                showFileDialog = function() ctx.calls[#ctx.calls + 1] = "menu" end,
            },
            history = { onShowHist = function() ctx.calls[#ctx.calls + 1] = "history" end },
            collections = {
                onShowColl = function() ctx.calls[#ctx.calls + 1] = "favorites" end,
                onShowCollList = function() ctx.calls[#ctx.calls + 1] = "collections" end,
            },
            filesearcher = { onShowFileSearch = function() ctx.calls[#ctx.calls + 1] = "search" end },
        }
        ctx.FileManager.instance = instance
        return instance
    end

    ctx.stack_widgets = function()
        local widgets = {}
        for _i, window in ipairs(ctx.UIManager._window_stack) do
            widgets[#widgets + 1] = window.widget
        end
        return widgets
    end
    return ctx
end
