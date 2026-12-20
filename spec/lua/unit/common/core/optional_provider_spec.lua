-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

describe("optional provider calls", function()
    local OptionalProvider, warnings

    before_each(function()
        warnings = {}
        local chunk = assert(loadfile(ZenSpec.root .. "/common/core/optional_provider.lua"))
        setfenv(chunk, setmetatable({ require = function(name)
            if name == "common/core/zen_logger" then
                return { new = function() return { warn = function(...)
                    warnings[#warnings + 1] = { ... }
                end } end }
            end
            if name == "loaded-provider" then return { isAvailable = function() return false end } end
            error("provider failed to load: " .. name)
        end }, { __index = _G }))
        OptionalProvider = chunk()
    end)

    it("preserves false results and arguments including nil", function()
        assert.is_false(OptionalProvider.call("loaded-provider", "isAvailable"))
        local provider = { getBook = function(self, path, cover, count)
            assert.equals("book.epub", path)
            assert.is_nil(cover)
            assert.equals(4, count)
            return self
        end }
        assert.equals(provider, OptionalProvider.call(provider, "getBook", provider, "book.epub", nil, 4))
        assert.equals(0, #warnings)
    end)

    it("logs load and callback errors without propagating them", function()
        assert.is_nil(OptionalProvider.call("missing-provider", "getBooks"))
        assert.is_nil(OptionalProvider.call({ getBooks = function() error("not initialized") end }, "getBooks"))
        assert.equals(2, #warnings)
        assert.matches("missing-provider", warnings[1][4], 1, true)
        assert.matches("not initialized", warnings[2][4], 1, true)
    end)

    it("ignores unavailable methods and incomplete providers", function()
        for _i, provider in ipairs({ false, true, {}, { getBooks = true } }) do
            assert.is_nil(OptionalProvider.call(provider, "getBooks"))
        end
        assert.equals(0, #warnings)
    end)

    it("resolves registered names and refuses unknown ones", function()
        OptionalProvider.register({ kindle = "loaded-provider" })
        assert.is_false(OptionalProvider.get("kindle").isAvailable())
        assert.is_false(OptionalProvider.call("kindle", "isAvailable"))
        assert.has_error(function() OptionalProvider.get("missing") end, "no provider registered as missing")
    end)

    it("registers every name common/ and config/ use, each naming a module on disk", function()
        local map = dofile(ZenSpec.root .. "/modules/providers.lua")
        for name, path in pairs(map) do
            assert.is_truthy(io.open(ZenSpec.root .. "/" .. path .. ".lua"), name .. " -> " .. path)
        end
        local root = ZenSpec.root
        local pipe = assert(io.popen('find "' .. root .. '/common" "' .. root .. '/config" -name "*.lua" -type f'))
        local used = 0
        for path in pipe:lines() do
            local source = assert(io.open(path)):read("*a")
                :gsub('require%("common/core/optional_provider"%)', "OptionalProvider")
            -- Calls, and lookups passed to pcall: OptionalProvider.get, "name".
            for _i, pattern in ipairs({ 'OptionalProvider%.%a+%(%s*"([^"]+)"', 'OptionalProvider%.get%s*,%s*"([^"]+)"' }) do
                for name in source:gmatch(pattern) do
                    used = used + 1
                    assert.is_truthy(map[name], path:sub(#root + 2) .. " uses unregistered provider " .. name)
                end
            end
        end
        pipe:close()
        assert.is_true(used > 0)
    end)
end)
