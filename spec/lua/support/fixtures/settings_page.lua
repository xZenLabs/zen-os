-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Shared setup for the Zen settings page specs; each part file calls it inside its describe.
return function()
    setfenv(1, getfenv(2)) -- the calling spec's busted globals: before_each, assert, spy
    local ctx = {}
    ctx.State = require("common/core/state")

    ctx.dependency_names = {
        "gettext",
        "ui/bidi",
        "ui/widget/menu",
        "ui/widget/container/framecontainer",
        "ui/font",
        "ui/widget/textwidget",
        "common/ui/color_text_widget",
        "ui/widget/infomessage",
        "ui/uimanager",
        "ffi/utf8proc",
        "util",
        "device",
        "ui/size",
        "ffi/blitbuffer",
        "ui/widget/inputdialog",
        "common/core/i18n",
        "common/ui/icon_menu_item",
        "common/ui/truncated_text_message",
        "modules/system/menu_top_swipe",
        "modules/settings/settings",
        "modules/settings/apply",
        "common/ui/zen_settings_titlebar",
        "apps/filemanager/filemanager",
        "apps/reader/readerui",
        "common/reader/themes",
        "common/core/dispatch",
        "modules/interface/bluetooth/bluetooth",
        "modules/settings/sections/reader_settings",
        "modules/settings/utils",
        "common/ui/zen_arrange_list",
    }

    ctx.Menu = {}

    function ctx.Menu:extend(prototype)
        prototype = prototype or {}
        setmetatable(prototype, { __index = self })
        prototype.__index = prototype
        return prototype
    end

    function ctx.Menu:new(instance)
        instance = instance or {}
        setmetatable(instance, { __index = self })
        instance:init()
        return instance
    end

    function ctx.Menu:init()
        self.item_table_stack = {}
        self.perpage = 10
        self.page = self.item_table.current and self:getPageNumber(self.item_table.current) or 1
        self.title_bar = self.custom_title_bar
        self:updateItems(1)
    end

    function ctx.Menu:updateItems(select_number)
        self.last_select_number = select_number
        self.updated_item_tables = self.updated_item_tables or {}
        self.updated_item_tables[#self.updated_item_tables + 1] = self.item_table
    end

    function ctx.Menu:onTap()
        self.top_menu_taps = (self.top_menu_taps or 0) + 1
        return true
    end

    function ctx.Menu:onSwipe()
        self.top_menu_swipes = (self.top_menu_swipes or 0) + 1
        return true
    end

    function ctx.Menu:getPageNumber()
        return 1
    end

    function ctx.Menu.onCloseWidget() end

    before_each(function()
        ctx.saved_modules = {}
        ctx.shown_widgets, ctx.broadcasts = {}, {}
        ctx.deferred_apply_flushes = 0
        ctx.translation_refreshes = 0
        ctx.saved_reader_settings = G_reader_settings
        for _i, name in ipairs(ctx.dependency_names) do
            ctx.saved_modules[name] = package.loaded[name] or false
        end
        ZenSpec.fake("gettext")
        ZenSpec.replace("ui/bidi", { mirroredUILayout = function() return false end })
        ZenSpec.replace("ui/widget/menu", ctx.Menu)
        ZenSpec.replace("ui/widget/container/framecontainer", {
            new = function(_self, spec) return spec end,
        })
        ZenSpec.replace("ui/font", { getFace = function() end })
        ZenSpec.replace("ui/widget/textwidget", {
            new = function(_self, spec) return spec end,
        })
        ZenSpec.replace("common/ui/color_text_widget", {})
        ZenSpec.replace("ui/widget/infomessage", {
            new = function(_self, opts)
                opts.movable = {}
                return opts
            end,
        })
        ZenSpec.fake("ui/uimanager", {
            broadcastEvent = function(_self, event) ctx.broadcasts[#ctx.broadcasts + 1] = event.handler end,
            nextTick = function(_self, callback) callback() end,
            show = function(_self, widget) ctx.shown_widgets[#ctx.shown_widgets + 1] = widget end,
        })
        ZenSpec.replace("ffi/utf8proc", {
            lowercase = function(text) return text:lower() end,
        })
        ZenSpec.replace("util", { fixUtf8 = function(text) return text end })
        ZenSpec.fake("device")
        ZenSpec.replace("ui/size", {
            line = { thin = 1 },
            padding = { small = 4 },
        })
        ZenSpec.replace("ffi/blitbuffer", { COLOR_LIGHT_GRAY = 1 })
        ZenSpec.replace("ui/widget/inputdialog", { init = function() end })
        ZenSpec.replace("common/core/i18n", {
            refresh = function()
                ctx.translation_refreshes = ctx.translation_refreshes + 1
            end,
        })
        ZenSpec.replace("common/ui/icon_menu_item", {
            getSettingsFontSize = function() return 18 end,
            getSettingsRowHeight = function() return 64 end,
            installMenuPatch = function() end,
        })
        ZenSpec.replace("modules/settings/settings", {
            build = function() return { sub_item_table = {} } end,
        })
        ZenSpec.replace("modules/settings/apply", {
            flush_deferred_on_settings_close = function()
                ctx.deferred_apply_flushes = ctx.deferred_apply_flushes + 1
            end,
        })
        ZenSpec.replace("apps/filemanager/filemanager", {
            instance = {
                menu = {
                    onShowMenu = function(self)
                        self.opened = (self.opened or 0) + 1
                    end,
                },
            },
        })
        ZenSpec.replace("common/ui/zen_settings_titlebar", {
            new = function(_self, opts)
                opts.setState = function(self, title, back_visible, search_visible)
                    self.title = title
                    self.back_visible = back_visible
                    self.search_visible = search_visible
                end
                opts.setQuery = function(self, query) self.query = query end
                opts.setAction = function(self, action) self.action = action end
                opts.collapseSearch = function(self)
                    self.search_collapsed = true
                end
                return opts
            end,
        })
        ZenSpec.unload("common/ui/truncated_text_message")
        ZenSpec.unload("common/reader/themes")
        ZenSpec.unload("modules/settings/page")
        ctx.PageModule = require("modules/settings/page")
        ctx.Page = ctx.PageModule.Page
    end)

    after_each(function()
        _G.G_reader_settings = ctx.saved_reader_settings
        ctx.State.settings_page = nil
        ZenSpec.unload("modules/settings/page")
        for _i, name in ipairs(ctx.dependency_names) do
            package.loaded[name] = ctx.saved_modules[name] or nil
        end
    end)

    ctx.make_page = function(items)
        items._zen_title = "Settings"
        return ctx.Page:new{
            title = "Settings",
            item_table = items,
            _root_items = items,
        }
    end
    return ctx
end
