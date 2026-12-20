-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- The library rows of the manifest through the loader, with the two optional providers broken.
describe("library features at boot", function()
    local PROVIDERS = { "modules/library/integrations/rakuyomi", "modules/library/integrations/kindle_library" }
    local INERT = {
        "common/books/book_sources", "common/books/comic_info", "modules/interface/app_launcher/plugin_scan",
    }
    local saved, preloads, real_plugin

    before_each(function()
        saved, preloads, real_plugin = {}, {}, rawget(_G, "__ZEN_UI_PLUGIN")
        for _i, name in ipairs(PROVIDERS) do
            saved[name], preloads[name] = package.loaded[name], package.preload[name]
        end
        for _i, name in ipairs(INERT) do
            saved[name] = package.loaded[name]
            ZenSpec.replace(name, { installed = function() end }) -- a failed plugin scan
        end
        _G.__ZEN_UI_PLUGIN = nil
    end)

    after_each(function()
        for _i, name in ipairs(PROVIDERS) do
            package.loaded[name], package.preload[name] = saved[name], preloads[name]
        end
        for _i, name in ipairs(INERT) do package.loaded[name] = saved[name] end
        _G.__ZEN_UI_PLUGIN = real_plugin
    end)

    local function verify_startup()
        local applied, real = {}, {}
        local boot, rows = ZenSpec.featureBoot("book_sources_metadata", "cover_preload")
        for _i, row in ipairs(rows) do
            if row.file and row.file ~= PROVIDERS[1] and row.file ~= PROVIDERS[2] then
                real[#real + 1] = { row.file, package.loaded[row.file] }
                ZenSpec.replace(row.file, { apply = function() applied[row.id] = true end })
            end
        end
        boot({ config = { features = { navbar = true } } })
        for _i, feature in ipairs(real) do package.loaded[feature[1]] = feature[2] end
        assert.is_true(applied.home_page)
        assert.is_true(applied.navbar)
        assert.is_true(applied.cover_preload)
        assert.is_nil(applied.rakuyomi)
        assert.is_nil(_G.__ZEN_UI_PLUGIN)
    end

    it("loads Home and navigation when the provider modules cannot load", function()
        for _i, name in ipairs(PROVIDERS) do
            package.loaded[name] = nil
            package.preload[name] = function() error("provider failed to load") end
        end
        verify_startup()
    end)

    it("loads Home and navigation when provider setup and the availability check fail", function()
        local function failed() error("provider did not initialize") end
        for _i, name in ipairs(PROVIDERS) do
            ZenSpec.replace(name, { apply = failed, installMetadataIntegration = failed, is_available = failed })
        end
        verify_startup()
    end)
end)
