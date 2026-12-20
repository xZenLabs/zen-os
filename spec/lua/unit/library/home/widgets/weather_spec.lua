-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

describe("home weather widget", function()
    local created, store, connected, color_screen, pack_icon, Widget

    local SCREEN_W = 600
    local UNIT_H = 80 -- one Home unit on the 600x800 fake screen

    -- Fakes that measure like KOReader's: text by font size, groups by their children.
    local function widget_class(kind, size_of)
        return {
            new = function(_, values)
                values = values or {}
                values.kind = kind
                values.getSize = function(self)
                    local w, h = size_of(self)
                    return { w = math.floor(w), h = math.floor(h) }
                end
                values.free = function(self) self.freed = true end
                created[#created + 1] = values
                return values
            end,
        }
    end

    local function text_size(self)
        return #self.text * self.face.size * 0.55, self.face.size * 1.4
    end

    local function box_size(self)
        local per_line = math.max(1, math.floor(self.width / (self.face.size * 0.55)))
        local h = math.ceil(#self.text / per_line) * self.face.size * 1.4
        return self.width, self.height and math.min(self.height, h) or h
    end

    local function group_size(horizontal)
        return function(self)
            local w, h = 0, 0
            for _i, child in ipairs(self) do
                local size = child:getSize()
                if horizontal then
                    w, h = w + size.w, math.max(h, size.h)
                else
                    w, h = math.max(w, size.w), h + size.h
                end
            end
            return w, h
        end
    end

    -- Dates at the location: UTC plus its offset, or the device's own when it has none.
    local function seed(age, offset)
        local function date(days)
            local at = os.time() + days * 86400
            return offset and os.date("!%Y-%m-%d", at + offset) or os.date("%Y-%m-%d", at)
        end
        store.data["52.52,13.41"] = {
            temp = 5.3, code = 3, is_day = true, fetched = os.time() - age, offset = offset,
            days = {
                { date = date(-1), code = 0, max = 1, min = 0 },
                { date = date(0), code = 3, max = 7.7, min = 3.1 },
                { date = date(1), code = 61, max = 6.3, min = 3.8 },
                { date = date(2), code = 45, max = 4.8, min = 2.7 },
                { date = date(3), code = 71, max = -1.4, min = -4.5 },
            },
        }
    end

    local function texts()
        local result = {}
        for _i, widget in ipairs(created) do
            if type(widget.text) == "string" and not widget.freed then result[widget.text] = true end
        end
        return result
    end

    local function build(cfg, width_sixths, units, extra)
        local ctx = {
            width = math.floor(SCREEN_W * width_sixths / 6), height = UNIT_H * units,
            module_cfg = cfg, component_id = "weather",
        }
        for key, value in pairs(extra or {}) do ctx[key] = value end
        Widget.defaults(cfg)
        local root = Widget.build(ctx)
        local content = root[1][1]
        local size = content:getSize()
        assert.are.equal(ctx.width, root.width)
        assert.are.equal(ctx.height, root.height)
        assert.is_true(size.w <= ctx.width and size.h <= ctx.height,
            string.format("%dx%d content in a %dx%d cell", size.w, size.h, ctx.width, ctx.height))
        return root, texts()
    end

    local function berlin(extra)
        local cfg = { lat = 52.5244, lon = 13.4105, name = "Berlin" }
        for key, value in pairs(extra or {}) do cfg[key] = value end
        return cfg
    end

    local function forbidden(name)
        return function() error(name .. " must never be called") end
    end

    before_each(function()
        created = {}
        connected, color_screen, pack_icon = false, false, nil
        ZenSpec.fake("gettext")
        ZenSpec.fake("ui/uimanager")
        ZenSpec.fake("device", { screen = {
            getWidth = function() return SCREEN_W end,
            isColorEnabled = function() return color_screen end,
        } })
        ZenSpec.replace("common/ui/background", { tile_bg = function(color) return color end })
        ZenSpec.replace("common/ui/scale", { font = function(n) return n end, growth = function() return 1 end })
        ZenSpec.replace("common/ui/fonts/library_font", {
            getStyleFace = function(_face, size) return { size = size } end,
        })
        ZenSpec.replace("common/ui/icons/icon_utils", {
            pluginDir = function() return "icons/" end,
            resolveIcon = function(dir, name) return name == pack_icon and "pack/" .. name .. ".svg" or dir .. name .. ".svg" end,
            resolveLocalIcon = function(dir, name) return dir .. name .. ".svg" end,
        })
        ZenSpec.replace("common/ui/icons/icon_packs", { isPackIcon = function(path) return path:match("^pack/") ~= nil end })
        ZenSpec.replace("datetime", {
            weekDays = { "Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat" },
            shortDayOfWeekTranslation = {
                Sun = "Sun", Mon = "Mon", Tue = "Tue", Wed = "Wed", Thu = "Thu", Fri = "Fri", Sat = "Sat",
            },
        })
        ZenSpec.replace("ui/geometry", { new = function(_, values) return values end })
        local function fixed(self) return self.width or (self.dimen and self.dimen.w) or 0,
            self.height or (self.dimen and self.dimen.h) or 0 end
        ZenSpec.replace("ui/widget/textwidget", widget_class("text", text_size))
        ZenSpec.replace("ui/widget/textboxwidget", widget_class("textbox", box_size))
        ZenSpec.replace("ui/widget/iconwidget", widget_class("icon", fixed))
        ZenSpec.replace("ui/widget/horizontalspan", widget_class("hspan", function(self) return self.width, 0 end))
        ZenSpec.replace("ui/widget/verticalspan", widget_class("vspan", function(self) return 0, self.width end))
        ZenSpec.replace("ui/widget/horizontalgroup", widget_class("hgroup", group_size(true)))
        ZenSpec.replace("ui/widget/verticalgroup", widget_class("vgroup", group_size(false)))
        ZenSpec.replace("ui/widget/container/centercontainer", widget_class("center", fixed))
        ZenSpec.replace("ui/widget/container/framecontainer", widget_class("frame", fixed))
        ZenSpec.replace("ui/network/manager", {
            isConnected = function() return connected end,
            turnOnWifi = forbidden("turnOnWifi"),
            runWhenOnline = forbidden("runWhenOnline"),
            promptWifiOn = forbidden("promptWifiOn"),
        })
        store = { data = {} }
        function store:readSetting(key) return self.data[key] end
        function store:saveSetting(key, value) self.data[key] = value end
        function store:delSetting(key) self.data[key] = nil end
        function store:flush() end
        ZenSpec.replace("luasettings", { open = function() return store end })
        ZenSpec.replace("config/preset_store", { rootDir = function() return "/nonexistent" end })
        ZenSpec.unload("common/data/weather")
        ZenSpec.unload("modules/library/home/widgets/weather")
        Widget = require("modules/library/home/widgets/weather")
    end)

    it("declares its contract", function()
        assert.are.equal("weather", Widget.id)
        assert.are.same({ units = 2 }, Widget.size)
        assert.are.equal(1, Widget.min_units)
        assert.are.same({ 2, 3, 4, 6 }, Widget.widths)
        assert.is_true(Widget.multiple)
        assert.is_true(Widget.date_dependent)
        local cfg = { unit = "kelvin", show_forecast = "yes", lat = "52.5", lon = 13.4, name = 7 }
        Widget.defaults(cfg)
        assert.are.same({ unit = "c", show_forecast = true, lat = 52.5, lon = 13.4 }, cfg)
        cfg = { lat = 120, lon = 0, name = "Nowhere", unit = "f", show_forecast = false }
        Widget.defaults(cfg)
        assert.are.same({ unit = "f", show_forecast = false }, cfg)
    end)

    it("asks for a location when none is set", function()
        local _root, shown = build({}, 3, 1)
        assert.is_true(shown["Set a location in widget settings"])
    end)

    it("waits for Wi-Fi without data and never turns it on", function()
        local _root, shown = build(berlin(), 2, 1)
        assert.is_true(shown["No weather yet: connects when Wi-Fi is on"])
    end)

    it("shows fresh weather with today's high and low and the next three days", function()
        seed(600)
        local _root, shown = build(berlin(), 6, 2)
        assert.is_true(shown["5°"])
        assert.is_true(shown["Cloudy"])
        assert.is_true(shown["H 8° · L 3°"])
        assert.is_true(shown["Berlin"])
        assert.is_true(shown["6°/4°"])
        assert.is_true(shown["-1°/-4°"])
        local days = 0
        for _i, name in ipairs({ "Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat" }) do
            if shown[name] then days = days + 1 end
        end
        assert.are.equal(3, days)
        local icons = {}
        for _i, widget in ipairs(created) do
            if widget.kind == "icon" and not widget.freed then icons[widget.file] = true end
        end
        assert.is_true(icons["icons/weather_cloud.svg"])
        assert.is_true(icons["icons/weather_rain.svg"])
        assert.is_true(icons["icons/weather_snow.svg"])
    end)

    it("colors its icons on a color screen, keeping custom ones", function()
        color_screen, pack_icon = true, "weather_rain"
        seed(600)
        build(berlin(), 6, 2)
        local icons = {}
        for _i, widget in ipairs(created) do
            if widget.kind == "icon" and not widget.freed then icons[widget.file] = widget end
        end
        assert.is_function(icons["icons/color/weather_cloud.svg"].paintTo)
        assert.is_table(icons["icons/color/weather_snow.svg"])
        assert.is_nil(icons["pack/weather_rain.svg"].paintTo)
    end)

    it("shows the age of stale weather and converts to Fahrenheit", function()
        seed(5 * 3600 + 60)
        local _root, shown = build(berlin({ unit = "f" }), 4, 2)
        assert.is_true(shown["42°"])
        assert.is_true(shown["H 46° · L 38°"])
        assert.is_true(shown["Berlin · 5 h ago"])
    end)

    it("takes today from the location's timezone", function()
        for _i, offset in ipairs({ 14 * 3600, -11 * 3600 }) do
            created = {}
            seed(60, offset)
            local _root, shown = build(berlin(), 6, 2)
            assert.is_true(shown["H 8° · L 3°"])
            assert.is_true(shown["6°/4°"])
        end
    end)

    it("hides the forecast when turned off", function()
        seed(60)
        local _root, shown = build(berlin({ show_forecast = false }), 6, 3)
        assert.is_nil(shown["6°/4°"])
        assert.is_true(shown["Cloudy"])
    end)

    it("fits every width and height", function()
        seed(5 * 3600)
        for _i, sixths in ipairs({ 2, 3, 4, 6 }) do
            for units = 1, 4 do
                created = {}
                local _root, shown = build(berlin(), sixths, units)
                assert.is_true(shown["5°"])
                -- A third of the page tells the weather once it is two steps tall.
                if sixths > 2 or units > 1 then assert.is_true(shown["Cloudy"]) end
            end
        end
        created = {}
        local _root, shown = build(berlin(), 6, 1)
        assert.is_true(shown["6°/4°"], "a wide one-unit cell keeps the forecast in a row")
        for _i, sixths in ipairs({ 2, 3, 6 }) do
            build({}, sixths, 1)
            build(berlin({ lat = 10, lon = 10 }), sixths, 1)
        end
    end)

    it("fetches when online and rebuilds itself when the result lands", function()
        connected = true
        local forked = 0
        local ffiutil = setmetatable({
            runInSubProcess = function() forked = forked + 1 return 4242, 9 end,
        }, { __index = require("ffi/util") })
        ZenSpec.replace("ffi/util", ffiutil)
        require("common/core/optional_provider").register{ metadata_http = "modules/library/metadata/http" }
        ZenSpec.replace("modules/library/metadata/http", {})
        local rebuilt = 0
        build(berlin(), 3, 1, { rebuildItem = function() rebuilt = rebuilt + 1 end })
        build(berlin(), 3, 1, { rebuildItem = function() rebuilt = rebuilt + 1 end })
        assert.are.equal(1, forked)
        local unwatched = 0
        ZenSpec.stub(require("common/data/weather"), { unwatch = function() unwatched = unwatched + 1 end })
        local root = build(berlin(), 3, 1, { rebuildItem = function() end })
        root:free()
        assert.are.equal(1, unwatched)
    end)

    it("saves a picked place or typed coordinates", function()
        connected = true
        local shown, saves, input = {}, {}, ""
        ZenSpec.fake("ui/uimanager", { show = function(_self, widget) shown[#shown + 1] = widget end })
        ZenSpec.replace("ui/widget/infomessage", { new = function(_, values) return values end })
        ZenSpec.replace("ui/widget/buttondialog", { new = function(_, values) return values end })
        ZenSpec.replace("common/ui/zen_dialog", function(opts)
            return { opts = opts, getInputText = function() return input end, onShowKeyboard = function() end }
        end)
        ZenSpec.stub(require("common/data/weather"), { search = function(query, on_done)
            assert.are.equal("Par", query)
            on_done({ { name = "Paris", label = "Paris, Île-de-France, France", lat = 48.85341, lon = 2.3488 } })
            return true
        end })
        local cfg = {}
        Widget.defaults(cfg)
        local items = Widget.settings({ id = "weather", cfg = cfg, save = function(rebuild) saves[#saves + 1] = rebuild end })

        items[1].sub_item_table[1].callback()
        input = "Par"
        shown[1].opts.button_callback()
        local picker
        for _i, widget in ipairs(shown) do picker = widget.buttons and widget or picker end
        assert.are.equal("Paris, Île-de-France, France", picker.buttons[1][1].text)
        picker.buttons[1][1].callback()
        assert.are.same({ 48.85341, 2.3488, "Paris" }, { cfg.lat, cfg.lon, cfg.name })
        assert.are.equal("Location: Paris", items[1].text_func())

        items[1].sub_item_table[2].callback()
        local dialog = shown[#shown]
        input = "100, 0"
        dialog.opts.button_callback()
        assert.are.equal(48.85341, cfg.lat) -- out of range: kept
        input = " -33.8688 151.2093 "
        dialog.opts.button_callback()
        assert.are.same({ -33.8688, 151.2093, "-33.87, 151.21" }, { cfg.lat, cfg.lon, cfg.name })
        assert.are.same({ true, true }, saves)
        assert.is_true(items[4].enabled_func())
    end)

    it("asks for Wi-Fi instead of searching offline", function()
        local shown = {}
        ZenSpec.fake("ui/uimanager", { show = function(_self, widget) shown[#shown + 1] = widget end })
        ZenSpec.replace("ui/widget/infomessage", { new = function(_, values) return values end })
        local cfg = {}
        Widget.defaults(cfg)
        local items = Widget.settings({ id = "weather", cfg = cfg, save = function() end })
        assert.are.equal("Location: not set", items[1].text_func())
        items[1].sub_item_table[1].callback()
        assert.are.equal("Connect to Wi-Fi to search", shown[1].text)
        assert.is_false(items[4].enabled_func())
        assert.are.equal("Units: °C", items[2].text_func())
    end)
end)
