local State = require("common/core/state")
describe("navigation button model", function()
    local original_plugin
    local original_open_tab
    local calls
    local kindle_available

    before_each(function()
        original_plugin = rawget(_G, "__ZEN_UI_PLUGIN")
        original_open_tab = State.navbar_open_tab
        _G.__ZEN_UI_PLUGIN = { marker = "zen" }
        calls = {}
        kindle_available = false
        ZenSpec.replace("gettext", function(text) return text end)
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
        _G.__ZEN_UI_PLUGIN = original_plugin
        State.navbar_open_tab = original_open_tab
    end)

    it("executes independent folder and tag destinations", function()
        local Model = require("common/ui/nav_button_model")
        local fiction = { type = "folder", folder = "/library/Fiction" }
        local nonfiction = { type = "folder_shortcut", folder = "/library/Nonfiction" }
        local science = { type = "tag", tag = "Science" }

        assert.is_true(Model.execute(fiction))
        assert.is_true(Model.execute(nonfiction))
        assert.is_true(Model.execute(science))

        assert.are.same({
            { kind = "folder", plugin = _G.__ZEN_UI_PLUGIN, value = "/library/Fiction" },
            { kind = "folder", plugin = _G.__ZEN_UI_PLUGIN, value = "/library/Nonfiction" },
            { kind = "tag", plugin = _G.__ZEN_UI_PLUGIN, value = "Science" },
        }, calls)
        assert.are.equal("Fiction", Model.label(nil, fiction))
        assert.are.equal("Nonfiction", Model.label(nil, nonfiction))
        assert.are.equal("Science", Model.label(nil, science))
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
