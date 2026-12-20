-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

describe("module_searcher", function()
    local Searcher = require("common/core/module_searcher")
    local loaders = package.loaders

    local function uninstall()
        for index = #loaders, 1, -1 do
            if loaders[index] == Searcher.search then table.remove(loaders, index) end
        end
    end

    after_each(uninstall)

    it("loads a ZenOS module from the plugin folder, under the name package.path would give it", function()
        local chunk = Searcher.search("common/core/paths")
        assert.is_function(chunk)
        local source = debug.getinfo(chunk, "S").source
        assert.equals("@", source:sub(1, 1))
        assert.truthy(source:find("/common/core/paths.lua", 1, true))
    end)

    it("leaves other names, and ZenOS names it lacks, to the other searchers", function()
        assert.is_nil(Searcher.search("ui/widget/textwidget"))
        assert.is_nil(Searcher.search("socket"))
        assert.truthy(Searcher.search("modules/no_such_module"):find("no file", 1, true))
    end)

    it("installs once, ahead of the package.path searcher", function()
        Searcher.install()
        Searcher.install()
        assert.equals(Searcher.search, loaders[2])
        local count = 0
        for _i, searcher in ipairs(loaders) do
            if searcher == Searcher.search then count = count + 1 end
        end
        assert.equals(1, count)
    end)

    it("finds ZenOS modules once the plugin folder is gone from package.path", function()
        Searcher.install()
        local saved_path, saved = package.path, package.loaded["common/core/date_format"]
        package.path = "frontend/?.lua;common/?.lua;./?.lua" -- KOReader's own folders only
        package.loaded["common/core/date_format"] = nil
        local ok, module = pcall(require, "common/core/date_format")
        package.path = saved_path
        package.loaded["common/core/date_format"] = saved
        assert.is_true(ok, tostring(module))
        assert.is_table(module)
    end)
end)
