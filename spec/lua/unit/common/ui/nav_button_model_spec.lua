-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

local State = require("common/core/state")
describe("navigation button model", function()
    local original_open_tab
    local calls
    local kindle_available

    before_each(function()
        original_open_tab = State.navbar_open_tab
        calls = {}
        kindle_available = false
        ZenSpec.fake("gettext")
        ZenSpec.replace("common/ui/library_destination", {
            folderLabel = function(path) return path:match("([^/]+)$") or path end,
        })
        ZenSpec.replace("common/core/dispatch", {
            onShowZenUIFolder = function(plugin, folder)
                calls[#calls + 1] = { kind = "folder", plugin = plugin, value = folder }
                return true
            end,
            onShowZenUITag = function(plugin, tag)
                calls[#calls + 1] = { kind = "tag", plugin = plugin, value = tag }
                return true
            end,
        })
        ZenSpec.replace("modules/library/integrations/kindle_library", {
            isAvailable = function() return kindle_available end,
        })
        ZenSpec.unload("common/ui/nav_button_model")
    end)

    after_each(function()
        State.navbar_open_tab = original_open_tab
    end)

    it("executes independent folder and tag destinations", function()
        local Model = require("common/ui/nav_button_model")
        local fiction = { type = "folder", folder = "/library/Fiction" }
        local nonfiction = { type = "folder_shortcut", folder = "/library/Nonfiction" }
        local science = { type = "tag", tag = "Science" }
        local plugin = { marker = "zen" }

        assert.is_true(Model.execute(fiction, plugin))
        assert.is_true(Model.execute(nonfiction, plugin))
        assert.is_true(Model.execute(science, plugin))

        assert.are.same({
            { kind = "folder", plugin = plugin, value = "/library/Fiction" },
            { kind = "folder", plugin = plugin, value = "/library/Nonfiction" },
            { kind = "tag", plugin = plugin, value = "Science" },
        }, calls)
        assert.are.equal("Fiction", Model.label(nil, fiction))
        assert.are.equal("Nonfiction", Model.label(nil, nonfiction))
        assert.are.equal("Science", Model.label(nil, science))
    end)

    it("shows a plugin's button only while its plugin offers it, and runs it as the strip's", function()
        local visible, activated = true, nil
        ZenSpec.stub(require("common/core/plugin_actions"), {
            def = function(id, surface)
                return id == "action:lamp.toggle" and surface == "home_strip"
                    and { visible_func = function() return visible end } or nil
            end,
        })
        ZenSpec.stub(State, { quick_settings = { activate = function(...) activated = { ... } end } })
        local Model = require("common/ui/nav_button_model")
        local entry = { type = "quick_setting", quick_setting_id = "action:lamp.toggle", label = "Lamp" }
        assert.is_true(Model.isAvailable(entry))
        assert.is_false(Model.isAvailable({ type = "quick_setting", quick_setting_id = "action:gone.x" }))
        visible = false
        assert.is_false(Model.isAvailable(entry))
        Model.execute(entry, {})
        assert.same({ "action:lamp.toggle", "home_strip" }, { activated[1], activated[3] })
    end)

    it("exposes non-duplicate filter statuses with their status names", function()
        local Model = require("common/ui/nav_button_model")
        assert.same({
            { key = "new", label = "Unread" },
            { key = "reading", label = "Reading" },
            { key = "abandoned", label = "On hold" },
            { key = "complete", label = "Finished" },
        }, Model.statuses())
        assert.are.equal("To Be Read", Model.statusLabel("tbr"))

        local finished = { type = "status", status = "complete" }
        assert.is_true(Model.isSource(finished))
        assert.same({ kind = "status", value = "complete" },
            Model.sourceDescriptor(finished))
        assert.are.equal("Finished", Model.label(nil, finished))
    end)

    it("exposes Continue as a strip source and preserves its navbar action", function()
        local Model = require("common/ui/nav_button_model")
        local entry = Model.find(nil, "continue")
        assert.is_true(Model.isSource(entry))
        assert.same({ kind = "continue" }, Model.sourceDescriptor(entry))
        local opened
        State.navbar_open_tab = function(id) opened = id; return true end
        assert.is_true(Model.execute(entry))
        assert.are.equal("continue", opened)
    end)

    it("keeps local navigation available when Kindle availability fails", function()
        require("modules/library/integrations/kindle_library").isAvailable = function()
            error("kindle plugin did not load")
        end
        local Model = require("common/ui/nav_button_model")
        assert.is_false(Model.isAvailable("kindle"))
        assert.is_true(Model.isAvailable("home"))
        assert.is_true(Model.isAvailable("books"))
    end)

    it("exposes Kindle as a strip source and navbar action only when available", function()
        local Model = require("common/ui/nav_button_model")
        local kindle = Model.find(nil, "kindle")
        assert.is_table(kindle)
        assert.are.equal("Kindle Library", kindle.label)
        assert.is_true(Model.isSource(kindle))
        assert.same({ kind = "kindle" }, Model.sourceDescriptor(kindle))
        assert.is_false(Model.isAvailable(kindle))

        kindle_available = true
        local opened
        State.navbar_open_tab = function(id) opened = id; return true end
        assert.is_true(Model.isAvailable(kindle))
        assert.is_true(Model.execute(kindle))
        assert.are.equal("kindle", opened)
    end)
end)
