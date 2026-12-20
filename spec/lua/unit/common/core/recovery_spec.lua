-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- The start-up notices, over the crash marker's state.
describe("recovery", function()
    local Recovery, CrashMarker, UIManager, started, guarded

    local function load(state)
        UIManager = { shown = {}, widgets = {},
            show = function(self, widget)
                self.shown[#self.shown + 1] = widget.text
                self.widgets[#self.widgets + 1] = widget
            end }
        started, guarded = nil, nil
        CrashMarker = {
            safe_mode = state.safe_mode == true,
            restarting = state.restarting == true,
            shown = false,
            start = function(dir) started = dir end,
            installGuard = function(root, dir) guarded = { root, dir } end,
            turnedOff = function() return state.turned end,
        }
        ZenSpec.replace("ui/uimanager", UIManager)
        ZenSpec.replace("ui/widget/confirmbox", { new = function(_self, props) return props end })
        ZenSpec.replace("config/preset_store", { rootDir = function() return "/settings/ZenOS" end })
        ZenSpec.replace("common/core/plugin_root", "/plugins/zenos.koplugin")
        ZenSpec.replace("common/core/crash_marker", CrashMarker)
        ZenSpec.unload("common/core/recovery")
        Recovery = require("common/core/recovery")
        Recovery.startBoot()
        Recovery.notify()
    end

    after_each(function() ZenSpec.unload("common/core/recovery") end)

    it("starts the count in ZenOS's settings folder and keeps the guard patch there", function()
        load({})
        assert.equals("/settings/ZenOS", started)
        assert.same({ "/plugins/zenos.koplugin", "/settings/ZenOS" }, guarded)
        assert.is_false(Recovery.safe_mode)
        assert.same({}, UIManager.shown)
        assert.is_false(CrashMarker.shown)
    end)

    it("explains safe mode", function()
        load({ safe_mode = true })
        assert.is_true(Recovery.safe_mode)
        assert.equals(1, #UIManager.shown)
        assert.matches("safe mode", UIManager.shown[1], 1, true)
    end)

    it("names the plugin or patch it turned off, by its file name, with only an OK button", function()
        load({ turned = { likely = true, items = { { kind = "plugin", name = "x" } } } })
        assert.same({ "KOReader crashed multiple times.\n\nCulprit:\nx.koplugin\n\n"
            .. "Disabled until manually re-enabled." }, UIManager.shown)
        assert.is_true(UIManager.widgets[1].no_ok_button)
        assert.equals("OK", UIManager.widgets[1].cancel_text)
        assert.is_true(CrashMarker.shown)
        load({ turned = { likely = true, items = { { kind = "patch", name = "2-bad.lua" } } } })
        assert.matches("Culprit:\n2-bad.lua\n", UIManager.shown[1], 1, true)
    end)

    it("lists several under a heading per kind", function()
        load({ turned = { likely = false, items = { { kind = "plugin", name = "x" },
            { kind = "patch", name = "2-y.lua" }, { kind = "plugin", name = "z" } } } })
        assert.same({ "KOReader crashed multiple times.\n\nPatches:\n2-y.lua\n\nPlugins:\nx.koplugin\nz.koplugin\n\n"
            .. "Disabled until manually re-enabled." }, UIManager.shown)
        load({ turned = { likely = false, items = { { kind = "plugin", name = "x" }, { kind = "plugin", name = "z" } } } })
        assert.matches("times.\n\nPlugins:\nx.koplugin\nz.koplugin\n\nDisabled", UIManager.shown[1], 1, true)
    end)

    it("says nothing on a start that restarts before its first frame", function()
        load({ restarting = true, safe_mode = true, turned = { likely = true, items = { { kind = "plugin", name = "x" } } } })
        assert.same({}, UIManager.shown)
        assert.is_false(CrashMarker.shown)
    end)
end)
