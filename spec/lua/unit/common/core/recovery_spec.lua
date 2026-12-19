-- The start-up notices, over the crash marker's state.
describe("recovery", function()
    local Recovery, CrashMarker, UIManager, started, guarded

    local function load(state)
        UIManager = { shown = {}, show = function(self, widget) self.shown[#self.shown + 1] = widget.text end }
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
        ZenSpec.replace("ui/widget/infomessage", { new = function(_self, props) return props end })
        ZenSpec.replace("config/preset_store", { rootDir = function() return "/settings/ZenOS" end })
        ZenSpec.replace("common/core/plugin_root", "/plugins/zenos.koplugin")
        ZenSpec.replace("common/core/crash_marker", CrashMarker)
        ZenSpec.replace("pluginloader", { disabled_plugins = state.disabled or {} })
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

    it("names the plugin or patch it turned off, by the plugin's own name", function()
        load({ turned = { likely = true, items = { { kind = "plugin", name = "x" } } },
            disabled = { { name = "x", fullname = "X Reader" } } })
        assert.same({ "KOReader crashed while starting several times in a row. The plugin X Reader was running "
            .. "when it crashed, so ZenOS turned it off.\nTurn it back on in Zen Settings > General > Advanced > "
            .. "Plugin management once it has been updated." }, UIManager.shown)
        assert.is_true(CrashMarker.shown)
        load({ turned = { likely = true, items = { { kind = "patch", name = "2-bad.lua" } } } })
        assert.matches("The user patch 2-bad.lua was running", UIManager.shown[1], 1, true)
    end)

    it("lists everything it turned off when nothing was named", function()
        load({ turned = { likely = false,
            items = { { kind = "patch", name = "2-y.lua" }, { kind = "plugin", name = "x" } } } })
        assert.equals(1, #UIManager.shown)
        assert.matches("even in safe mode", UIManager.shown[1], 1, true)
        assert.matches("2-y.lua\nx", UIManager.shown[1], 1, true)
    end)

    it("says nothing on a start that restarts before its first frame", function()
        load({ restarting = true, safe_mode = true, turned = { likely = true, items = { { kind = "plugin", name = "x" } } } })
        assert.same({}, UIManager.shown)
        assert.is_false(CrashMarker.shown)
    end)
end)
