-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Shared setup for the page browser entry specs; each part file calls it inside its describe.
return function()
    setfenv(1, getfenv(2)) -- the calling spec's busted globals: before_each, assert, spy
    local ctx = {}

    ctx.expect = function(condition, message)
        if not condition then error(message or "expectation failed", 2) end
    end

    ctx.logger_stub = function()
        return {
            dbg = function() end,
            warn = function() end,
            err = function() end,
            perf = function() end,
        }
    end

    ctx.install_widget_dependencies = function(PageBrowserWidget)
        local empty_modules = {
            "ui/font", "ui/geometry", "ui/widget/iconbutton", "ui/widget/iconwidget",
            "ui/widget/horizontalgroup", "ui/widget/verticalgroup", "ui/widget/verticalspan",
            "ui/widget/textwidget", "ui/widget/container/framecontainer",
            "ui/widget/container/centercontainer", "ui/widget/overlapgroup", "ffi/blitbuffer",
            "ui/size", "ui/gesturerange", "common/ui/zen_slider", "common/ui/zen_icon_button",
        }
        for _i, name in ipairs(empty_modules) do ZenSpec.replace(name, {}) end
        ZenSpec.replace("common/ui/zen_tab_bar", { new = function(_self, spec)
            spec.cells = {}
            for i, item in ipairs(spec.items) do spec.cells[i] = { callback = item.callback } end
            spec.getSize = function() return { w = 256, h = 44 } end
            spec.free = function() end
            return spec
        end })
        ZenSpec.replace("ui/bidi", { mirroredUILayout = function() return false end })
        ZenSpec.replace("ui/widget/pagebrowserwidget", PageBrowserWidget)
        ZenSpec.fake("device")
    end

    ctx.install_android_thumbnail_dependencies = function()
        ctx.install_widget_dependencies({})
        ZenSpec.replace("apps/reader/modules/readermenu", {})
        ZenSpec.replace("apps/reader/modules/readerconfig", {})
        require("device").isAndroid = function() return true end
        local ReaderThumbnail = {
            checkTileGeneration = function() error("unexpected subprocess check") end,
        }
        ZenSpec.replace("apps/reader/modules/readerthumbnail", ReaderThumbnail)
        local function buffer(width, height)
            return {
                w = width, h = height, stride = width,
                getWidth = function() return width end,
                getHeight = function() return height end,
                free = function(self) self.freed = true end,
                viewport = function(_self, _x, _y, w, h) return buffer(w, h) end,
                copy = function() return buffer(width, height) end,
            }
        end
        ZenSpec.replace("ffi/blitbuffer", { new = buffer })
        ZenSpec.replace("ui/geometry", { new = function(_, spec) return spec or { x = 0, y = 0 } end })
        ZenSpec.replace("ui/renderimage", {
            scaleBlitBuffer = function(_, bb, width, height)
                if bb.w == width and bb.h == height then return bb end
                bb:free()
                return buffer(width, height)
            end,
        })
        ZenSpec.replace("document/tilecacheitem", { new = function(_, spec) return spec end })
        ZenSpec.replace("logger", ctx.logger_stub())
        ZenSpec.applyFeature("modules/reader/page_browser")
        return ReaderThumbnail, buffer
    end

    before_each(function()
        ctx.shown, ctx.events, ctx.zones = nil, {}, nil
        ctx.reader_store = { settings = {}, presets = {} }
        _G.ZEN_SPEC_PLUGIN = nil
        G_reader_settings = ZenSpec.memorySettings()
        ZenSpec.fake("device")
        ZenSpec.replace("common/core/plugin_root", "/tmp/zen-ui")
        ZenSpec.replace("common/ui/icons/icon_utils", {
            resolveIcon = function() return nil end,
            resolveLocalIcon = function() return nil end,
        })
        ZenSpec.replace("common/core/zen_logger", { new = ctx.logger_stub })
        ZenSpec.replace("common/ui/zen_title_style", { ICON_SIZE = 28 })
        ZenSpec.replace("config/preset_store", {
            getSettings = function() return ctx.reader_store.settings end,
            loadStore = function() return ctx.reader_store end,
            saveStore = function(_, store)
                ctx.reader_store = store
                return true
            end,
        })
        ZenSpec.replace("modules/reader/toc/widget", { set_plugin = function() end })
        ZenSpec.replace("ui/event", {
            new = function(_, name, ...)
                return { name = name, args = { ... } }
            end,
        })
        ZenSpec.fake("ui/uimanager", {
            show = function(_, widget) ctx.shown = widget end,
            nextTick = function(_self, callback) callback() end,
        })
        ZenSpec.fake("gettext")
        ZenSpec.replace("apps/reader/modules/readersearch", {})
        ZenSpec.replace("ui/widget/inputdialog", { onTap = function() end })
        ZenSpec.replace("apps/reader/readerui", {})
        ZenSpec.replace("apps/reader/modules/readerthumbnail", { onShowPageBrowser = function() return false end })
        ZenSpec.unload("common/ui/fonts/library_font")
        ZenSpec.unload("common/reader/font")
    end)

    after_each(function()
        _G.ZEN_SPEC_PLUGIN = nil
        package.loaded["db"] = nil
        ZenSpec.unload("common/books/cover_utils")
        ZenSpec.unload("ui/widget/booklist")
        ZenSpec.unload("modules/reader/book_details/book_info_widget")
        ZenSpec.unload("modules/reader/book_details/book_details")
        ZenSpec.unload("modules/reader/page_browser")
        ZenSpec.unload("modules/reader/widgets/page_browser_preview")
        ZenSpec.unload("common/ui/fonts/library_font")
        ZenSpec.unload("common/reader/font")
        ZenSpec.unload("common/ui/zen_title_style")
        ZenSpec.unload("common/ui/zen_dialog")
    end)
    return ctx
end
