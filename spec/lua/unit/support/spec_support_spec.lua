-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

local Guard = require("leak_guard")

describe("spec support", function()
    describe("leak guard", function()
        local function leaks_after(change, undo)
            local snapshot = Guard.snapshot()
            change()
            local leaks = Guard.leaks(snapshot)
            undo()
            return leaks
        end

        it("reports globals, stubs left in package.loaded and library fields", function()
            assert.same({ "_G.spec_leak_probe added" }, leaks_after(
                function() rawset(_G, "spec_leak_probe", true) end,
                function() rawset(_G, "spec_leak_probe", nil) end))
            assert.same({ 'package.loaded["spec/leak_probe"] stubbed' }, leaks_after(
                function() package.loaded["spec/leak_probe"] = {} end,
                function() package.loaded["spec/leak_probe"] = nil end))
            assert.same({ "string.spec_leak_probe added" }, leaks_after(
                function() rawset(string, "spec_leak_probe", true) end,
                function() rawset(string, "spec_leak_probe", nil) end))
            local data = G_reader_settings.data
            assert.same({ "G_reader_settings.data.spec_leak_probe added" }, leaks_after(
                function() data.spec_leak_probe = true end,
                function() data.spec_leak_probe = nil end))
        end)

        it("leaves modules the file loaded and library side effects alone", function()
            assert.same({}, leaks_after(
                function() require("fakes/widget") end,
                function() package.loaded["fakes/widget"] = nil end))
            local lfs = rawget(_G, "lfs")
            assert.same({}, leaks_after(
                function() rawset(_G, "lfs", {}) end,
                function() rawset(_G, "lfs", lfs) end))
        end)
    end)

    describe("stubs", function()
        ZenSpec.stub(string, { spec_file_probe = true })

        it("installs fields, modules and fakes", function()
            ZenSpec.stub(string, { spec_test_probe = true })
            ZenSpec.stub({ ["spec/stub_probe"] = { name = "probe" } })
            ZenSpec.replace("spec/replace_probe", {})
            local Device = ZenSpec.fake("device")
            assert.is_true(rawget(string, "spec_test_probe"))
            assert.equals("probe", require("spec/stub_probe").name)
            assert.equals(Device, require("device"))
        end)

        it("undoes what a test stubbed, keeps what the file stubbed", function()
            assert.is_nil(rawget(string, "spec_test_probe"))
            assert.is_nil(package.loaded["spec/stub_probe"])
            assert.is_nil(package.loaded["spec/replace_probe"])
            assert.is_true(rawget(string, "spec_file_probe"))
        end)

        local original, changed = { "file" }, { "changed" }
        ZenSpec.replace("spec/keep_probe", original)

        it("leaves a value changed after the stub to whoever changed it", function()
            ZenSpec.replace("spec/keep_probe", {})
            package.loaded["spec/keep_probe"] = changed
        end)

        it("so the change outlives the test", function()
            assert.equals(changed, package.loaded["spec/keep_probe"])
            package.loaded["spec/keep_probe"] = original
        end)
    end)

    describe("fakes", function()
        it("record UIManager calls and keep the spec's own", function()
            local shown
            local UIManager = ZenSpec.fake("ui/uimanager", { show = function(_self, widget) shown = widget end })
            UIManager:show("dialog")
            UIManager:close("dialog")
            UIManager:scheduleIn(2, print)
            UIManager:setDirty("dialog", "ui")
            assert.equals("dialog", shown)
            assert.same({ "dialog" }, UIManager.closed)
            assert.same({ delay = 2, callback = print }, UIManager.scheduled[1])
            assert.same({ widget = "dialog", mode = "ui" }, UIManager.dirty[1])
        end)

        it("give a 600x800 device that answers no, behind the spec's own fields", function()
            local screen = { getHeight = function() return 900 end }
            local Device = ZenSpec.fake("device", { screen = screen, isKindle = function() return true end })
            assert.equals(screen, Device.screen)
            assert.same({ w = 600, h = 900 }, Device.screen:getSize())
            assert.equals(7, Device.screen:scaleBySize(7))
            assert.is_true(Device:isKindle())
            assert.is_false(Device:hasColorScreen())
            assert.is_nil(Device.powerd)
        end)

        it("keep what a logger was given and pass strings through gettext", function()
            local logger = ZenSpec.fake("common/core/zen_logger").new("feature")
            logger.warn("careful", 1)
            assert.same({ { "careful", 1 } }, logger.logged.warn)
            local gettext = ZenSpec.fake("gettext")
            assert.equals("Text", gettext("Text"))
            assert.equals("books", gettext.ngettext("book", "books", 2))
        end)

        it("build widgets that keep their options", function()
            local Widget = require("fakes/widget")({ kind = "text" })
            local widget = Widget:new({ width = 10, height = 4 })
            assert.equals("text", widget.kind)
            assert.same({ w = 10, h = 4 }, widget:getSize())
        end)
    end)
end)
