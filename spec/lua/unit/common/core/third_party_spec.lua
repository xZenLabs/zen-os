-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Other plugins and user patches, as the crash-loop guard sees them.
describe("third party", function()
    local lfs = require("libs/libkoreader-lfs")
    local ThirdParty, dir, settings, patches_disabled, flushed

    local function touch(path)
        local file = assert(io.open(path, "w"))
        file:close()
    end

    local function load(builtin)
        local BUILTIN_PLUGINS = builtin
        ZenSpec.replace("pluginloader", {
            _discover = builtin and function() return BUILTIN_PLUGINS end or function() end,
        })
        ZenSpec.unload("common/core/third_party")
        ThirdParty = require("common/core/third_party")
    end

    -- Only the names this spec made: KOReader's own plugins/ folder is scanned too.
    local function mine(items)
        local names = {}
        for _i, item in ipairs(items) do
            if item.name:match("^t%-") or item.name:match("%.lua$") then names[#names + 1] = item.kind .. " " .. item.name end
        end
        return names
    end

    before_each(function()
        dir = os.tmpname()
        os.remove(dir)
        assert(lfs.mkdir(dir))
        assert(lfs.mkdir(dir .. "/patches"))
        assert(lfs.mkdir(dir .. "/plugins"))
        for _i, name in ipairs({ "t-one", "t-two", "t-stock", "zenos", "zenpm" }) do
            assert(lfs.mkdir(dir .. "/plugins/" .. name .. ".koplugin"))
        end
        for _i, name in ipairs({ "1-early.lua", "2-late.lua", "8-exit.lua", "2-off.lua.disabled", "notes.txt",
                "1-!zenos-crash-guard.lua" }) do
            touch(dir .. "/patches/" .. name)
        end
        patches_disabled, flushed = false, 0
        settings = ZenSpec.memorySettings({ extra_plugin_paths = { dir .. "/plugins/" }, plugins_disabled = { ["t-two"] = true } })
        settings.nilOrFalse = function(self, key) return not self.data[key] end
        settings.flush = function() flushed = flushed + 1 end
        ZenSpec.stub(_G, { G_reader_settings = settings })
        ZenSpec.replace("datastorage", { getDataDir = function() return dir end })
        ZenSpec.replace("userpatch", { arePatchesDisabled = function() return patches_disabled end })
        load({ ["t-stock"] = true })
    end)

    after_each(function()
        os.execute("rm -rf '" .. dir .. "'")
        ZenSpec.unload("common/core/third_party")
    end)

    it("tells third-party code from ZenOS's and KOReader's own by its source path", function()
        assert.same({ kind = "plugin", name = "t-one" }, ThirdParty.owner("@" .. dir .. "/plugins/t-one.koplugin/main.lua"))
        assert.is_false(ThirdParty.owner("@plugins/zenos.koplugin/common/core/loader.lua"))
        assert.is_false(ThirdParty.owner("@plugins/zen_ui.koplugin/main.lua"))
        assert.is_nil(ThirdParty.owner("@plugins/t-stock.koplugin/main.lua"))
        assert.is_nil(ThirdParty.owner("@frontend/ui/uimanager.lua"))
        assert.is_nil(ThirdParty.owner("=[C]"))
        assert.same({ kind = "patch", name = "2-late.lua" }, ThirdParty.owner("@" .. dir .. "/patches/2-late.lua"))
        assert.same({ kind = "patch", name = "2-off.lua" }, ThirdParty.owner("@" .. dir .. "/patches/2-off.lua"))
        assert.is_nil(ThirdParty.owner("@" .. dir .. "/patches/2-gone.lua"))
        assert.is_false(ThirdParty.owner("@" .. dir .. "/patches/1-!zenos-crash-guard.lua"))
    end)

    it("falls back to KOReader 2026.03's stock list without PluginLoader's", function()
        load(nil)
        assert.is_nil(ThirdParty.owner("@plugins/coverbrowser.koplugin/main.lua"))
        assert.same({ kind = "plugin", name = "t-stock" }, ThirdParty.owner("@plugins/t-stock.koplugin/main.lua"))
    end)

    it("blames the innermost third-party frame, unless ZenOS's code is nearer the error", function()
        -- No tail calls: they drop the frame onStack looks for.
        local function at(source, inner)
            local result = assert(loadstring("local inner = ... local r = inner() return r", "@" .. source))(inner)
            return result
        end
        local found
        at(dir .. "/patches/2-late.lua", function()
            at("frontend/ui/widget/menu.lua", function() found = ThirdParty.onStack(1) end)
        end)
        assert.same({ kind = "patch", name = "2-late.lua" }, found)
        at(dir .. "/patches/2-late.lua", function()
            at("plugins/zenos.koplugin/common/ui/home.lua", function() found = ThirdParty.onStack(1) end)
        end)
        assert.is_nil(found)
    end)

    it("lists the plugins and start-up patches that are on, but not ZenPM", function()
        assert.same({ "patch 1-early.lua", "patch 2-late.lua", "plugin t-one" }, mine(ThirdParty.enabled()))
        for _i, item in ipairs(ThirdParty.enabled()) do assert.not_equals("zenpm", item.name) end
        assert.same({ kind = "plugin", name = "zenpm" }, ThirdParty.owner("@" .. dir .. "/plugins/zenpm.koplugin/main.lua"))
        assert.same({ "patch 1-early.lua", "patch 2-late.lua" }, mine(ThirdParty.enabled("patch")))
        assert.same({ "plugin t-one" }, mine(ThirdParty.enabled("plugin")))
        patches_disabled = true
        settings.data.plugins_disable_external = true
        assert.same({}, mine(ThirdParty.enabled()))
    end)

    it("turns plugins and patches off the way KOReader's menus do, only those that were on", function()
        local done = ThirdParty.turnOff({
            { kind = "plugin", name = "t-one" }, { kind = "plugin", name = "t-two" },
            { kind = "plugin", name = "zenos" }, { kind = "patch", name = "2-late.lua" },
            { kind = "patch", name = "2-gone.lua" }, { kind = "patch", name = "1-!zenos-crash-guard.lua" },
        })
        assert.same({ { kind = "plugin", name = "t-one" }, { kind = "patch", name = "2-late.lua" } }, done)
        assert.same({ ["t-one"] = true, ["t-two"] = true }, settings.data.plugins_disabled)
        assert.equals(1, flushed)
        assert.is_nil(lfs.attributes(dir .. "/patches/2-late.lua"))
        assert.equals("file", lfs.attributes(dir .. "/patches/2-late.lua.disabled", "mode"))
        ThirdParty.turnOff({ { kind = "patch", name = "1-early.lua" } })
        assert.equals(1, flushed)
    end)
end)
