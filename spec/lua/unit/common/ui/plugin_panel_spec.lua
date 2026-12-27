-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

describe("plugin panel", function()
    local Api, Actions, Panel, UIManager, warnings, library, zen, redraws
    local ID, SURFACES = "panel:lamp.settings", { "reader_controls", "page_browser" }

    local function flush()
        while UIManager.ticks do
            local ticks = UIManager.ticks
            UIManager.ticks = nil
            for _i, tick in ipairs(ticks) do tick.callback() end
        end
    end

    local function register(fields)
        local spec = { id = "settings", label = "Lamp", surfaces = SURFACES }
        for key, value in pairs(fields) do spec[key] = value end
        return zen.registerPanel(spec)
    end

    local function build(options)
        local opts = { surface = "reader_controls", width = 600, height = 400, state = {}, show_parent = {},
            close = function() end }
        for key, value in pairs(options or {}) do opts[key] = value end
        local panel = Panel.build(ID, opts)
        Actions.drawn(opts.surface, { ID }, function() redraws = redraws + 1 end, ID)
        return panel, opts
    end

    local function widget(fields)
        local built = { getSize = function() return { w = 100, h = 50 } end, paintTo = function() end,
            handleEvent = function() end, free = function(self) self.freed = (self.freed or 0) + 1 end }
        for key, value in pairs(fields or {}) do built[key] = value end
        return built
    end

    -- Containers pass painting, events and free on to their children; text is 8 px a letter.
    local function fake_widgets()
        local Fake = require("fakes/widget")
        local Container, Group, Text = Fake(), Fake(), Fake()
        function Container:paintTo(...) self[1]:paintTo(...) end
        function Container:handleEvent(event) return self[1]:handleEvent(event) end
        function Container:free() self[1]:free() end
        function Group:getSize()
            local height = 0
            for _i, child in ipairs(self) do height = height + child:getSize().h end
            return { w = 0, h = height }
        end
        function Group:resetLayout() end
        function Text:getSize() return { w = #self.text * 8, h = 20 } end
        ZenSpec.fake("device")
        for _i, name in ipairs({ "ui/widget/container/centercontainer", "ui/widget/container/leftcontainer",
            "ui/widget/container/rightcontainer", "ui/widget/horizontalgroup", "ui/widget/horizontalspan",
            "ui/widget/linewidget", "common/ui/zen_action_button", "common/ui/zen_icon_button", "common/ui/zen_page_dots" }) do
            ZenSpec.replace(name, Fake())
        end
        ZenSpec.stub({
            ["ui/widget/container/inputcontainer"] = Container, ["ui/widget/verticalgroup"] = Group,
            ["ui/widget/textwidget"] = Text, ["ui/geometry"] = Fake(), ["ui/gesturerange"] = Fake(),
            ["ui/font"] = { getFace = function() return {} end }, ["ffi/blitbuffer"] = {},
            ["common/ui/zen_tab_bar"] = { new = function(_self, bar) bar.cells = bar.items; return bar end },
        })
    end

    before_each(function()
        fake_widgets()
        UIManager = ZenSpec.fake("ui/uimanager")
        warnings = ZenSpec.fake("common/core/zen_logger").logged.warn
        library, redraws = {}, 0
        ZenSpec.replace("apps/filemanager/filemanager", { instance = library })
        ZenSpec.replace("apps/reader/readerui", {})
        ZenSpec.replace("ui/widget/infomessage", { new = function(_self, options) return options end })
        for _i, name in ipairs({ "common/core/plugin_api", "common/core/plugin_actions", "common/ui/plugin_panel" }) do
            ZenSpec.unload(name)
        end
        Api = require("common/core/plugin_api")
        Actions = require("common/core/plugin_actions")
        Panel = require("common/ui/plugin_panel")
        zen = Api.forPlugin({ name = "lamp", ui = library })
    end)

    after_each(function()
        for _i, name in ipairs({ "common/ui/plugin_panel", "common/core/plugin_actions", "common/core/plugin_api" }) do
            ZenSpec.unload(name)
        end
    end)

    it("takes exactly one of build and rows, on the two surfaces with panels", function()
        local fn = function() end
        for expected, fields in pairs({
            ["a panel needs either build or rows"] = {},
            ["rows must be a function"] = { rows = {} },
            ["build must be a function"] = { build = true },
            ["unknown surface: controls"] = { build = fn, surfaces = { "controls" } },
        }) do
            assert.same({ false, expected }, { register(fields) })
        end
        assert.same({ false, "a panel needs either build or rows" }, { register({ build = fn, rows = fn }) })
        assert.is_true(register({ build = fn }))
        assert.is_true(Actions.def(ID, "page_browser").panel)
        assert.is_nil(Actions.def(ID, "page_browser").callback)
        assert.equals(ID, Actions.list("reader_controls")[1].id)
        assert.same({}, Actions.list("controls"))
    end)

    it("hosts the plugin's widget: size, focus rows, and one free", function()
        local seen, handed_over
        local button = {}
        local inner = widget({ layout = { {}, { button } },
            disableFocusManagement = function(_self, parent) handed_over = parent end })
        register({ build = function(ctx) seen = ctx; return inner end })
        local panel, opts = build()
        assert.same({ 600, 400, "reader_controls", library }, { seen.width, seen.height, seen.surface, seen.ui })
        assert.same({ 600, 50 }, { panel:getSize().w, panel:getSize().h })
        assert.same({ { button } }, panel.layout)
        assert.equals(opts.show_parent, handed_over)
        panel:free()
        panel:onCloseWidget()
        assert.equals(1, inner.freed)
        assert.equals(400, build({ surface = "page_browser", fill = true }):getSize().h)
    end)

    it("gives up a panel that can't be built until it's opened again", function()
        local calls, result = 0, nil
        register({ build = function()
            calls = calls + 1
            if result == nil then error("no lamp") end
            return result
        end })
        assert.is_nil(build())
        assert.is_false(Panel.available(ID, "reader_controls"))
        assert.is_nil(build())
        assert.equals(1, calls)
        flush()
        assert.equals("This panel is not available.", UIManager.shown[1].text)
        assert.equals(ID, warnings[1][2])
        for _i, bad in ipairs({ "text", widget({ getSize = function() return { w = 700, h = 50 } end }) }) do
            result = bad
            Panel.retry(ID)
            assert.is_nil(build())
        end
        assert.matches("build must return a widget", warnings[2][4], 1, true)
        assert.matches("700x50, more than ctx.width x ctx.height, 600x400", warnings[3][4], 1, true)
        result = widget()
        Panel.retry(ID)
        assert.is_table(build())
    end)

    it("contains errors while painting and handling events", function()
        local broken = widget({ paintTo = function() error("bad paint") end,
            handleEvent = function() error("bad tap") end })
        register({ build = function() return broken end })
        local panel = build()
        flush()
        redraws = 0
        assert.is_nil(panel:handleEvent({ handler = "onSuspend", args = {} }))
        assert.is_true(panel:handleEvent({ handler = "onGesture", args = {} }))
        assert.equals("This action is not available.", UIManager.shown[1].text)
        panel:paintTo({}, 0, 0)
        panel:paintTo({}, 0, 0)
        assert.equals(3, #warnings)
        flush()
        assert.is_false(Panel.available(ID, "reader_controls"))
        assert.equals(1, redraws)
    end)

    it("draws rows natively, a page at a time, and passes the new value on", function()
        local got, night = {}, false
        local function note(name) return function(...) got[#got + 1] = { name, ... } end end
        register({ rows = function()
            return {
                { type = "toggle", label = "Night", value = night, callback = note("night") },
                { type = "choice", label = "Level", items = { 1, { label = "High", value = 9 } }, value = 9, callback = note("level") },
                { type = "button", label = "Reset", callback = note("reset") },
                { type = "choice", label = "Scene", value = "s1", callback = note("scene"),
                    items = { "s1", "a much longer scene name than fits", "another long scene name", "yet another one" } },
            }
        end })
        local panel, opts = build({ max_rows = 3 })
        flush()
        redraws = 0
        assert.equals(4, #panel.layout) -- three rows and the pager
        assert.same({ 2, 2, 1, 2 }, { #panel.layout[1], #panel.layout[2], #panel.layout[3], #panel.layout[4] })
        panel.layout[1][1].callback() -- already off
        panel.layout[1][2].callback()
        panel.layout[2][1].callback()
        panel.layout[2][2].callback() -- already chosen
        panel.layout[3][1].callback()
        assert.same({ { "night", true }, { "level", 1 }, { "reset" } }, got)
        flush()
        assert.equals(1, redraws)

        assert.is_true(panel:onPluginPanelSwipe(nil, { direction = "west" }))
        assert.equals(2, opts.state.page)
        assert.is_nil(panel:onPluginPanelSwipe(nil, { direction = "south" }))
        local last = build(opts)
        assert.equals(2, #last.layout)
        assert.equals(1, #last.layout[1])
        assert.equals("s1", last.layout[1][1].text)
        last:onNextPage()
        assert.equals(1, opts.state.page)
    end)

    it("refuses malformed rows and survives a failing row callback", function()
        local rows
        register({ rows = function() return rows end })
        local fn = function() end
        for i, case in ipairs({
            { "rows must return a list", "text" },
            { "row 1: unknown type: slider", { { type = "slider", label = "A", callback = fn } } },
            { "row 1: label must be a string", { { type = "button", callback = fn } } },
            { "row 1: callback must be a function", { { type = "button", label = "A" } } },
            { "row 2: items must be a list", { { type = "button", label = "A", callback = fn },
                { type = "choice", label = "B", callback = fn } } },
        }) do
            rows = case[2]
            Panel.retry(ID)
            assert.is_nil(build())
            assert.matches(case[1], warnings[i][4], 1, true)
        end
        flush()
        rows = { { type = "button", label = "A", callback = function() error("no lamp") end } }
        Panel.retry(ID)
        local panel = build()
        UIManager.shown = {}
        panel.layout[1][1].callback()
        assert.equals("This action is not available.", UIManager.shown[1].text)
        assert.is_true(Panel.available(ID, "reader_controls"))
    end)

    it("redraws an open panel when its plugin refreshes it, and not one that isn't open", function()
        register({ build = function() return widget() end })
        build()
        flush()
        redraws = 0
        zen.refresh("settings")
        flush()
        assert.equals(1, redraws)
        Actions.drawn("reader_controls", { ID }, function() redraws = redraws + 1 end, "font")
        zen.refresh("settings")
        flush()
        assert.equals(1, redraws)
    end)
end)
