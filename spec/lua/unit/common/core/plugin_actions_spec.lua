-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

describe("plugin actions", function()
    local Api, Actions, UIManager, warnings, library, zen
    local ALL = { "controls", "launcher", "navbar", "reader_controls", "page_browser", "home_strip" }
    local ID = "action:lamp.toggle"

    local function flush()
        local ticks = UIManager.ticks or {}
        UIManager.ticks = nil
        for _i, tick in ipairs(ticks) do tick.callback() end
    end

    local function register(fields)
        local spec = { id = "toggle", label = "Lamp", surfaces = ALL, callback = function() end }
        for key, value in pairs(fields or {}) do spec[key] = value end
        return zen.registerAction(spec)
    end

    before_each(function()
        ZenSpec.fake("gettext")
        UIManager = ZenSpec.fake("ui/uimanager")
        warnings = ZenSpec.fake("common/core/zen_logger").logged.warn
        library = {}
        ZenSpec.replace("apps/filemanager/filemanager", { instance = library })
        ZenSpec.replace("apps/reader/readerui", {})
        ZenSpec.replace("ui/widget/infomessage", { new = function(_self, options) return options end })
        ZenSpec.unload("common/core/plugin_api")
        ZenSpec.unload("common/core/plugin_actions")
        Api = require("common/core/plugin_api")
        Actions = require("common/core/plugin_actions")
        zen = Api.forPlugin({ name = "lamp", ui = library })
    end)

    after_each(function()
        ZenSpec.unload("common/core/plugin_actions")
        ZenSpec.unload("common/core/plugin_api")
    end)

    it("refuses bad surfaces, icons and functions", function()
        for expected, fields in pairs({
            ["surfaces must be a list"] = { surfaces = {} },
            ["unknown surface: sidebar"] = { surfaces = { "controls", "sidebar" } },
            ["callback must be a function"] = { callback = "toggle" },
            ["active_func must be a function"] = { active_func = true },
            ["hold_callback must be a function"] = { hold_callback = 1 },
            ["icon must be an icon name or a file path"] = { icon = "" },
            ["icon file not found"] = { icon = "/nowhere/lamp.svg" },
        }) do
            assert.same({ false, expected }, { register(fields) })
        end
        assert.is_nil(Api.get(ID))
        assert.is_true(register({ icon = ZenSpec.root .. "/main.lua" }))
    end)

    it("offers a button only where its plugin does, by label", function()
        register({ surfaces = { "controls", "navbar" } })
        zen.registerAction{ id = "dim", label = "Dim", surfaces = { "controls" }, callback = function() end }
        assert.same({ "Dim", "Lamp" }, { Actions.list("controls")[1].text, Actions.list("controls")[2].text })
        assert.equals(ID, Actions.list("navbar")[1].id)
        assert.same({}, Actions.list("launcher"))
        assert.is_nil(Actions.def(ID, "launcher"))
        assert.is_nil(Actions.def(ID))
        assert.equals("lightning", Actions.def(ID, "navbar").icon)
    end)

    it("offers a hidden button to settings, and holds in Controls and the Launcher only", function()
        register({ visible_func = function() return false end, hold_callback = function() end })
        assert.equals(1, #Actions.list("controls"))
        assert.is_false(Actions.def(ID, "controls").visible_func())
        for _i, surface in ipairs(ALL) do
            assert.equals(surface == "controls" or surface == "launcher",
                Actions.def(ID, surface).hold_callback ~= nil)
        end
    end)

    it("hands callbacks the surface, the UI and a way to close the menu", function()
        local seen, closed
        register({ callback = function(ctx) seen = ctx end })
        ZenSpec.replace("common/ui/settings_transition", { close = function() end })
        Actions.def(ID, "launcher").callback({ item_width = 500, closeMenu = function() closed = true end })
        assert.same({ "launcher", library, 500 }, { seen.surface, seen.ui, seen.width })
        seen.close()
        assert.is_true(closed)
        Actions.def(ID, "navbar").callback()
        assert.has_no.errors(seen.close)
    end)

    it("reports a failing callback and draws a failing state function as off", function()
        register({ callback = function() error("no lamp") end, active_func = function() error("no state") end,
            visible_func = function() error("no state") end, enabled_func = function() error("no state") end })
        local def = Actions.def(ID, "controls")
        def.callback()
        assert.equals("This action is not available.", UIManager.shown[1].text)
        assert.matches("no lamp", warnings[1][4], 1, true)
        assert.equals(ID, warnings[1][2])
        assert.is_false(def.active_func())
        assert.is_false(def.visible_func())
        assert.is_true(def.disabled_func())
        def.active_func()
        assert.equals(4, #warnings)
    end)

    it("follows the plugin's label and icon until the user sets others", function()
        register({ icon = "history" })
        local entry = {}
        Actions.apply(entry, Actions.list("launcher")[1])
        assert.same({ quick_setting_id = ID, label = "Lamp", label_auto = true }, entry)
        assert.same({ "Lamp", "history" }, { Actions.display(entry) })
        register({ label = "Light", icon = "plus" })
        assert.same({ "Light", "plus" }, { Actions.display(entry) })
        entry.label, entry.label_auto, entry.icon = "Mine", false, "font"
        assert.same({ "Mine", "font" }, { Actions.display(entry) })
        zen.unregisterAction("toggle")
        assert.is_nil(Actions.def(ID, "launcher"))
        assert.same({ "Mine", "font" }, { Actions.display(entry) })
    end)

    it("redraws a surface once, and only when a button on it changed", function()
        local on, redraws = false, 0
        register({ active_func = function() return on end })
        flush()
        Actions.drawn("navbar", { ID }, function() redraws = redraws + 1 end)
        zen.refresh("toggle")
        flush()
        assert.equals(0, redraws)
        on = true
        zen.refresh("toggle")
        zen.refresh("toggle")
        flush()
        assert.equals(1, redraws)
        zen.unregisterAction("toggle")
        flush()
        assert.equals(2, redraws)
    end)
end)
