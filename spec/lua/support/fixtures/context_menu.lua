-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Shared setup for the folder cover context-menu integration specs; each part file calls it inside its describe.
return function()
    setfenv(1, getfenv(2)) -- the calling spec's busted globals: before_each, assert, spy
    local ctx = {}
    ctx.missing = {}

    ctx.replace = function(name, value)
        if ctx.saved_modules[name] == nil then
            ctx.saved_modules[name] = package.loaded[name] == nil
                and ctx.missing or package.loaded[name]
        end
        ZenSpec.replace(name, value)
    end

    ctx.callable_gettext = function()
        return setmetatable({
            pgettext = function(_context, text) return text end,
        }, {
            __call = function(_self, text) return text end,
        })
    end

    ctx.widget_class = function()
        local Widget = {}
        function Widget:new(values)
            values = values or {}
            values.dimen = values.dimen or { w = 10, h = 10 }
            values.paintTo = values.paintTo or function() end
            values.free = values.free or function() end
            values.getSize = values.getSize or function(widget) return widget.dimen end
            return values
        end
        function Widget:extend(values)
            return setmetatable(values or {}, { __index = self })
        end
        return Widget
    end

    ctx.install_stubs = function(deps)
        local Widget = ctx.widget_class()
        local screen = {
            scaleBySize = function(_self, value) return value end,
            getWidth = function() return 600 end,
            getHeight = function() return 800 end,
            isColorScreen = function() return ctx.color_screen end,
        }
        local bidi = {
            auto = function(value) return value end,
            directory = function(value) return value end,
            filename = function(value) return value end,
            filepath = function(value) return value end,
            ltr = function(value) return value end,
            mirroredUILayout = function() return false end,
        }

        ctx.replace("ui/bidi", deps.bidi or bidi)
        ctx.replace("ui/widget/buttondialog", deps.ButtonDialog or Widget)
        ctx.replace("device", deps.Device or {
            screen = screen,
            isTouchDevice = function() return false end,
        })
        ctx.replace("ui/widget/filechooser", deps.FileChooser)
        ctx.replace("apps/filemanager/filemanager", deps.FileManager)
        ctx.replace("ui/widget/pathchooser", deps.PathChooser or Widget)
        ctx.replace("ui/uimanager", deps.UIManager or {})
        ctx.replace("gettext", ctx.callable_gettext())
        ctx.replace("common/books/archive_actions", deps.ArchiveActions or {
            contextRow = function() end,
        })
        ctx.replace("common/books/book_status", deps.BookStatus or {})
        ctx.replace("config/manager", deps.ConfigManager or {})
        ctx.replace("common/books/folder_cover_files", deps.Files)
        ctx.replace("modules/library/context_menu/folder_cover_picker", deps.FolderCoverPicker or {
            show = function() end,
        })
        local paths = deps.paths or {}
        paths.isInThemedDir = paths.isInThemedDir or paths.isInHomeDir
        ctx.replace("common/core/paths", paths)
        ctx.replace("common/core/shared_state", deps.SharedState or {})
        ctx.replace("common/ui/icons/inline_icon_map", {
            arrow_right = ">",
            settings_covers = "covers-icon",
            settings = "settings-icon",
            check = "check-icon",
            filename = "filename-icon",
            details = "details-icon",
            edit = "edit-icon",
            more = "more-icon",
            read_status = "status-icon",
            refresh = "refresh-icon",
            incognito = "\u{ECF8}",
            action = "\u{EDD3}",
            send = "\u{EB89}",
        })
        ctx.replace("common/books/cover_utils", deps.Cover or {})
        ctx.replace("common/core/zen_logger", deps.zen_logger or {
            new = function()
                return { dbg = function() end, warn = function() end }
            end,
        })
        ctx.replace("ffi/util", deps.ffiUtil or {
            realpath = function(path) return path end,
        })
        ctx.replace("libs/libkoreader-lfs", deps.lfs or {
            dir = function() return function() end end,
            attributes = function() end,
        })
        ctx.replace("document/documentregistry", deps.DocumentRegistry or {})
        ctx.replace("readcollection", deps.ReadCollection or {
            coll = {},
            default_collection_name = "Favorites",
        })
        if deps.BookInfoManager then ctx.replace("bookinfomanager", deps.BookInfoManager) end
        ctx.replace("modules/library/cover_art/folder_cover", deps.FolderCover or { clear = function() end })
        ctx.replace("common/ui/icons/icon_packs", { resolve = function(name, dir)
            return require("common/ui/icons/icon_utils").resolveLocalIcon(dir, name)
        end })
        if deps.BookDetails then
            ctx.replace("modules/reader/book_details/book_details", deps.BookDetails)
        end
        if deps.MetadataService then
            ctx.replace("modules/library/metadata/service", deps.MetadataService)
        end
        ctx.replace("ui/size", {
            border = { window = 1 },
            padding = { button = 1, default = 1 },
            margin = { default = 1 },
        })
        ctx.replace("ui/widget/verticalgroup", Widget)
        ctx.replace("ui/widget/verticalspan", Widget)
        ctx.replace("ui/widget/container/leftcontainer", Widget)
        ctx.replace("ui/widget/container/centercontainer", Widget)
        ctx.replace("ui/widget/container/framecontainer", Widget)
        ctx.replace("ui/widget/horizontalgroup", Widget)
        ctx.replace("ui/widget/horizontalspan", Widget)
        ctx.replace("ui/widget/imagewidget", Widget)
        ctx.replace("ui/widget/iconwidget", Widget)
        ctx.replace("common/ui/glyph_icons", nil)
        ctx.replace("ui/widget/container/inputcontainer", Widget)
        ctx.replace("ui/gesturerange", Widget)
        ctx.replace("ui/widget/textwidget", Widget)
        ctx.replace("ui/geometry", Widget)
        ctx.replace("ffi/blitbuffer", {
            COLOR_WHITE = 0,
            COLOR_BLACK = 1,
            COLOR_LIGHT_GRAY = 2,
            COLOR_GRAY_3 = 3,
        })
        ctx.replace("common/ui/fonts/library_font", {
            scaleValue = function(value) return value end,
            getFontName = function() return "font" end,
            getFace = function() return {} end,
            getScaledFace = function() return {} end,
        })
    end

    ctx.apply_patch = function()
        local patch_name = "modules/library/context_menu"
        ctx.replace(patch_name, nil)
        ZenSpec.applyFeature(patch_name)
    end

    ctx.find_button = function(dialog, label)
        for _i, row in ipairs(dialog and dialog.buttons or {}) do
            for _j, button in ipairs(row) do
                if type(button.text) == "string"
                        and button.text:find(label, 1, true) then
                    return button
                end
            end
        end
    end

    ctx.has_widget_text = function(widget, text)
        if type(widget) ~= "table" then return false end
        if widget.text == text then return true end
        for _i, child in ipairs(widget) do
            if ctx.has_widget_text(child, text) then return true end
        end
        return false
    end

    before_each(function()
        ctx.saved_modules = {}
        ctx.color_screen = true
        ctx.original_plugin = rawget(_G, "ZEN_SPEC_PLUGIN")
        _G.ZEN_SPEC_PLUGIN = nil
    end)

    after_each(function()
        for name, value in pairs(ctx.saved_modules) do
            if value == ctx.missing then
                package.loaded[name] = nil
            else
                package.loaded[name] = value
            end
        end
        _G.ZEN_SPEC_PLUGIN = ctx.original_plugin
    end)
    return ctx
end
