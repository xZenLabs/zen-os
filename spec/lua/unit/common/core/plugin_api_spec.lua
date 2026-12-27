-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

describe("plugin API", function()
    local Api, HomeItems, StatusItems, UIManager, warnings, library, book, home_rebuilds

    local function flush()
        local ticks = UIManager.ticks or {}
        UIManager.ticks = nil
        for _i, tick in ipairs(ticks) do tick.callback() end
        return #ticks
    end

    local function plugin(ui, name) return { name = name or "weather", ui = ui } end

    before_each(function()
        UIManager = ZenSpec.fake("ui/uimanager")
        warnings = ZenSpec.fake("common/core/zen_logger").logged.warn
        library, book = { is_library = true }, { document = { file = "/books/a.epub" } }
        ZenSpec.replace("apps/filemanager/filemanager", { instance = library })
        ZenSpec.replace("apps/reader/readerui", {})
        ZenSpec.stub(require("common/core/state"), { status_items = {} })
        ZenSpec.unload("common/core/plugin_api")
        Api = require("common/core/plugin_api")
        ZenSpec.unload("modules/library/home/components/registry")
        for line in io.lines(ZenSpec.root .. "/modules/library/home/components/registry.lua") do
            local widget = line:match('^    require%("(modules/library/home/widgets/([%w_]+))"%)')
            if widget then ZenSpec.replace(widget, { id = widget, build = function() end }) end
        end
        HomeItems = require("modules/library/home/components/registry")
        StatusItems = require("common/ui/status_bar_registry")
        home_rebuilds = 0
        HomeItems.setRefreshCallback(function() home_rebuilds = home_rebuilds + 1 end)
    end)

    after_each(function()
        ZenSpec.unload("modules/library/home/components/registry")
        ZenSpec.unload("common/core/plugin_api")
        _G.__ZENOS_API = nil
    end)

    local function open(ui)
        package.loaded["apps/filemanager/filemanager"].instance = ui == library and library or nil
        package.loaded["apps/reader/readerui"].instance = ui == book and book or nil
    end

    it("is one versioned global", function()
        Api.install()
        local api = rawget(_G, "__ZENOS_API")
        assert.equals(1, api.version)
        assert.is_table(api.forPlugin(plugin(library)))
        for _i, bad in ipairs({ false, {}, { name = "" }, "weather" }) do
            local zen, reason = api.forPlugin(bad)
            assert.is_nil(zen)
            assert.is_string(reason)
        end
    end)

    it("refuses incomplete items with a reason, and logs the plugin", function()
        local zen = Api.forPlugin(plugin(library))
        local build = function() end
        for expected, spec in pairs({
            ["expected a table"] = "today",
            ["id must be letters, digits, _ or -"] = { id = "a.b", label = "A", build = build },
            ["label must be a string"] = { id = "today", build = build },
            ["build must be a function"] = { id = "today", label = "Today" },
            ["size must be a size name, a number or a table"] = { id = "today", label = "T", build = build, size = true },
        }) do
            local ok, reason = zen.registerHomeItem(spec)
            assert.is_false(ok)
            assert.equals(expected, reason)
        end
        assert.same({ false, "fetch must be a function" }, { zen.registerStatusItem{ id = "t", label = "T" } })
        assert.same({ false, "side must be left, center or right" },
            { zen.registerStatusItem{ id = "t", label = "T", fetch = build, side = "top" } })
        assert.equals(7, #warnings)
        assert.equals("weather", warnings[1][2])
    end)

    it("builds a Home widget from a public context", function()
        local seen
        local zen = Api.forPlugin(plugin(library))
        assert.is_true(zen.registerHomeItem{ id = "today", label = "Weather", build = function(ctx)
            seen = ctx
            return "widget"
        end })
        local comp = HomeItems.get("home:weather.today")
        assert.equals("Weather", comp.label)
        assert.equals("m", comp.size)
        local cfg = {}
        assert.equals("widget", comp.build({ width = 300, height = 90, is_first_row = true, module_cfg = cfg, menu = {} }))
        assert.same({ 300, 90, true, "home", library }, { seen.width, seen.height, seen.is_first_row, seen.surface, seen.ui })
        assert.equals(cfg, seen.module_cfg)
        assert.is_nil(seen.menu)
        home_rebuilds = 0
        seen.refresh()
        seen.refresh()
        assert.equals(1, flush())
        assert.equals(1, home_rebuilds)
    end)

    it("keeps two plugins with the same local id apart", function()
        for _i, name in ipairs({ "weather", "news" }) do
            Api.forPlugin(plugin(library, name)).registerStatusItem{ id = "now", label = name,
                fetch = function() return "I", name end }
        end
        assert.same({ "I", "weather" }, { StatusItems.get("status:weather.now").fetch() })
        assert.same({ "I", "news" }, { StatusItems.get("status:news.now").fetch() })
    end)

    it("replaces an item registered again under its id", function()
        local zen = Api.forPlugin(plugin(library))
        for _i, side in ipairs({ "left", "center" }) do
            zen.registerStatusItem{ id = "now", label = side, side = side, fetch = function() return side end }
        end
        local item = StatusItems.get("status:weather.now")
        assert.same({ "center", "center", "center" }, { item.label, item.side, (item.fetch()) })
        assert.is_true(zen.unregisterStatusItem("now"))
        assert.is_nil(StatusItems.get("status:weather.now"))
        assert.is_false(zen.unregisterStatusItem("now"))
    end)

    it("contains a failing plugin and stops asking until it refreshes", function()
        local calls, broken = 0, true
        local zen = Api.forPlugin(plugin(library))
        zen.registerStatusItem{ id = "now", label = "Now", fetch = function()
            calls = calls + 1
            if broken then error("no network") end
            return "I"
        end }
        local item = StatusItems.get("status:weather.now")
        assert.is_nil(item.fetch())
        assert.is_nil(item.fetch())
        assert.equals(1, calls)
        assert.equals(1, #warnings)
        assert.equals("status:weather.now", warnings[1][2])
        assert.matches("no network", warnings[1][4], 1, true)
        broken = false
        zen.refresh("now")
        assert.equals("I", item.fetch())

        zen.registerHomeItem{ id = "today", label = "Today", build = function() error("bad widget") end }
        assert.is_nil(HomeItems.get("home:weather.today").build({ width = 1, height = 1 }))
        assert.equals("home:weather.today", warnings[2][2])
    end)

    it("coalesces refreshes and keeps going when one fails", function()
        local runs = 0
        local good, bad = function() runs = runs + 1 end, function() error("gone") end
        for _i = 1, 3 do Api.queueRefresh(good); Api.queueRefresh(bad) end
        assert.equals(1, flush())
        assert.equals(1, runs)
        Api.queueRefresh(good)
        flush()
        assert.equals(2, runs)
    end)

    it("follows the open library or book, and drops the one that closed", function()
        local in_library = Api.forPlugin(plugin(library))
        in_library.registerStatusItem{ id = "now", label = "Now", fetch = function() return "library" end }
        local fetch = StatusItems.get("status:weather.now").fetch
        Api.releaseUI(library)
        open(book)
        assert.is_nil(fetch())
        assert.is_table(StatusItems.get("status:weather.now"))
        assert.same({ false, "the plugin's library or book has closed" },
            { in_library.registerStatusItem{ id = "now", label = "Now", fetch = function() end } })

        Api.forPlugin(plugin(book)).registerStatusItem{ id = "now", label = "Now", fetch = function() return "book" end }
        assert.equals("book", StatusItems.get("status:weather.now").fetch())
        assert.equals(book.document, Api.context(Api.get("status:weather.now"), "status").document)
    end)

    it("does not hand a book's item to the library while both are alive", function()
        Api.forPlugin(plugin(library)).registerStatusItem{ id = "now", label = "Now", fetch = function() return "library" end }
        Api.forPlugin(plugin(book)).registerStatusItem{ id = "now", label = "Now", fetch = function() return "book" end }
        assert.equals("library", StatusItems.get("status:weather.now").fetch())
        open(book)
        assert.equals("book", StatusItems.get("status:weather.now").fetch())
    end)
end)
