-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- The crash-loop count and what it turns off, from the guard patch or from ZenOS's main.lua.
describe("crash marker", function()
    local lfs = require("libs/libkoreader-lfs")
    local real_dofile = dofile
    local CrashMarker, UIManager, PluginLoader, userpatch, ThirdParty, settings
    local dir, patches, marker, quits

    local function write(path, text)
        local file = assert(io.open(path, "w"))
        file:write(text)
        file:close()
    end

    local function read(path)
        local file = io.open(path or marker, "r")
        if not file then return nil end
        local text = file:read("*a")
        file:close()
        return text
    end

    -- A process: the module and its once-per-process state are new.
    local function process()
        UIManager = {
            tickAfterNext = function(self, action) self.tick = action end,
            quit = function(_self, code)
                quits[#quits + 1] = code or 0
                return code
            end,
            _checkTasks = function(_self, fail)
                if fail then fail() end
                return nil, 42
            end,
            _repaint = function(self) self.painted = true end,
            run = function() return 0 end,
        }
        PluginLoader = {
            createPluginInstance = function(_self, plugin, init)
                if init then init() end
                return true, plugin.name
            end,
        }
        userpatch = { late = "2", applied = {} }
        function userpatch.applyPatches(priority)
            userpatch.applied[#userpatch.applied + 1] = priority
            if priority == "2" and userpatch.late_patches then userpatch.late_patches() end
        end
        ZenSpec.replace("ui/uimanager", UIManager)
        ZenSpec.replace("pluginloader", PluginLoader)
        ZenSpec.replace("userpatch", userpatch)
        ZenSpec.unload("common/core/crash_marker")
        CrashMarker = require("common/core/crash_marker")
    end

    -- A start with the guard patch in place: it runs first, then KOReader applies the late patches.
    local function guarded_start(late_patches)
        process()
        userpatch.late_patches = late_patches
        CrashMarker.guard("/plugins/zenos.koplugin", dir)
        userpatch.applyPatches("2")
        CrashMarker.start(dir)
    end

    -- A start without the guard (patches off, or its first start): ZenOS counts from main.lua.
    local function plain_start()
        process()
        CrashMarker.start(dir)
    end

    before_each(function()
        quits = {}
        dir = os.tmpname()
        os.remove(dir)
        assert(lfs.mkdir(dir))
        patches = dir .. "/patches"
        assert(lfs.mkdir(patches))
        marker = dir .. "/unfinished_boots"
        settings = ZenSpec.memorySettings({})
        ZenSpec.stub(_G, { G_reader_settings = settings })
        -- Third-party code is anything under /third/ or in the patches folder.
        ThirdParty = {
            GUARD = "zenos-crash-guard.lua",
            patchDir = function() return patches end,
            off = {},
            enabled_items = {},
            owner = function(source)
                local plugin = source and source:match("/third/([^/.]+)")
                if plugin then return { kind = "plugin", name = plugin } end
                local patch = source and source:match("/patches/([^/]+)$")
                return patch and { kind = "patch", name = patch } or nil
            end,
            onStack = function() return { kind = "patch", name = "2-bad.lua" } end,
            enabled = function(kind)
                local items = {}
                for _i, item in ipairs(ThirdParty.enabled_items) do
                    if item.kind == kind then items[#items + 1] = item end
                end
                return items
            end,
            turnOff = function(items)
                local done = {}
                for _i, item in ipairs(items) do
                    if not ThirdParty.off[item.name] then
                        ThirdParty.off[item.name] = true
                        done[#done + 1] = item
                    end
                end
                return done
            end,
        }
        ZenSpec.replace("common/core/third_party", ThirdParty)
    end)

    after_each(function()
        rawset(_G, "dofile", real_dofile)
        os.execute("rm -rf '" .. dir .. "'")
        ZenSpec.unload("common/core/crash_marker")
    end)

    it("counts a start from the guard, once, until the tick after its first frame", function()
        guarded_start()
        assert.equals("1\n", read())
        assert.same({ "2" }, userpatch.applied)
        assert.is_false(CrashMarker.safe_mode)
        UIManager:tick()
        assert.is_nil(read())
        plain_start()
        assert.equals("1\n", read())
    end)

    it("does not count a clean exit or restart before that tick", function()
        guarded_start(function() UIManager:quit(85) end)
        assert.is_nil(read())
        assert.same({ 85 }, quits)
    end)

    it("starts in safe mode after three unfinished starts, from a count written from outside too", function()
        for count = 1, 3 do
            guarded_start()
            assert.is_false(CrashMarker.safe_mode, count)
            assert.equals(count .. "\n", read())
        end
        guarded_start()
        assert.is_true(CrashMarker.safe_mode)
        assert.same({}, ThirdParty.off)
        UIManager:tick()
        write(marker, "3")
        plain_start()
        assert.is_true(CrashMarker.safe_mode)
        write(marker, "not a number\n")
        plain_start()
        assert.is_false(CrashMarker.safe_mode)
        assert.equals("1\n", read())
    end)

    it("names a patch or plugin file while it loads, only on the start that would make the loop", function()
        local seen
        local function load_patch()
            seen = nil
            rawset(_G, "seen_marker", function() seen = read() end)
            write(patches .. "/2-x.lua", "seen_marker()")
            dofile(patches .. "/2-x.lua")
        end
        guarded_start()
        load_patch()
        assert.equals("1\n", seen)
        write(marker, "2\n")
        process()
        CrashMarker.guard("/plugins/zenos.koplugin", dir)
        load_patch()
        assert.equals("3\npatch 2-x.lua\n", seen)
        assert.equals("3\n", read())
        rawset(_G, "seen_marker", nil)
    end)

    it("names a plugin's init and a Lua error out of the loop's tasks or paint", function()
        write(marker, "2\n")
        guarded_start()
        PluginLoader:createPluginInstance({ name = "x", path = "/third/x.koplugin" }, function()
            assert.equals("3\nplugin x\n", read())
        end)
        assert.equals("3\n", read())
        PluginLoader:createPluginInstance({ name = "coverbrowser", path = "/stock/coverbrowser.koplugin" }, function()
            assert.equals("3\n", read())
        end)
        assert.same({ nil, 42 }, { UIManager:_checkTasks() })
        local ok, err = pcall(UIManager._checkTasks, UIManager, function() error("boom") end)
        assert.is_false(ok)
        assert.matches("boom", err, 1, true)
        assert.matches("stack traceback", err, 1, true)
        assert.equals("3\npatch 2-bad.lua\n", read())
    end)

    it("turns off a named patch before it loads, with no safe mode and no restart", function()
        write(marker, "3\npatch 2-bad.lua\n")
        guarded_start()
        assert.same({ ["2-bad.lua"] = true }, ThirdParty.off)
        assert.is_false(CrashMarker.safe_mode)
        assert.is_false(CrashMarker.restarting)
        assert.equals(0, UIManager:run())
        assert.same({ likely = true, items = { { kind = "patch", name = "2-bad.lua" } } }, CrashMarker.turnedOff())
    end)

    it("turns off a named plugin once settings are up, before late patches find any plugin", function()
        write(marker, "3\nplugin x\n")
        local before_late_patches
        guarded_start(function() before_late_patches = ThirdParty.off.x end)
        assert.is_true(before_late_patches)
        assert.is_false(CrashMarker.restarting)
        assert.same({ likely = true, items = { { kind = "plugin", name = "x" } } }, CrashMarker.turnedOff())
    end)

    it("restarts without the named code when ZenOS started the count after it ran", function()
        write(marker, "3\nplugin x\n")
        plain_start()
        assert.is_true(CrashMarker.restarting)
        assert.same({ nil, "turned off after a crash loop" },
            { PluginLoader:createPluginInstance({ name = "x", path = "/third/x.koplugin" }) })
        assert.equals(85, UIManager:run())
        UIManager:_checkTasks(function() error("its tasks never run") end)
        UIManager:_repaint()
        assert.is_nil(UIManager.painted)
        assert.same({ 85, 85 }, quits)
        assert.is_nil(read())
    end)

    it("leaves code already turned off alone, without safe mode", function()
        ThirdParty.off["2-bad.lua"] = true
        write(marker, "4\npatch 2-bad.lua\n")
        guarded_start()
        assert.is_false(CrashMarker.safe_mode)
        assert.is_nil(CrashMarker.turnedOff())
    end)

    it("stays in safe mode when the safe start crashes too and nothing is left to turn off", function()
        write(marker, "4\n")
        guarded_start()
        assert.is_true(CrashMarker.safe_mode)
        assert.is_nil(CrashMarker.turnedOff())
    end)

    it("turns off all third-party code when the safe start crashes too, in place of safe mode", function()
        ThirdParty.enabled_items = { { kind = "plugin", name = "x" }, { kind = "patch", name = "2-y.lua" } }
        write(marker, "4\n")
        guarded_start()
        assert.is_false(CrashMarker.safe_mode)
        assert.is_false(CrashMarker.restarting)
        assert.same({ x = true, ["2-y.lua"] = true }, ThirdParty.off)
        assert.same({ likely = false, items = { { kind = "patch", name = "2-y.lua" }, { kind = "plugin", name = "x" } } },
            CrashMarker.turnedOff())
        CrashMarker.shown = true
        UIManager:tick()
        assert.is_nil(CrashMarker.turnedOff())
    end)

    it("stops counting and removes the guard when ZenOS is turned off", function()
        CrashMarker = require("common/core/crash_marker")
        CrashMarker.installGuard("/plugins/zenos.koplugin", dir)
        settings.data.plugins_disabled = { zenos = true }
        guarded_start()
        assert.is_nil(read())
        assert.is_nil(lfs.attributes(patches .. "/1-!zenos-crash-guard.lua"))
        assert.is_nil(lfs.attributes(patches .. "/0-!zenos-crash-guard.lua"))
    end)

    it("writes the guard patches once, first in their priorities, and a guard without ZenOS removes itself", function()
        process()
        CrashMarker.installGuard("/nowhere/zenos.koplugin", dir)
        local guard = patches .. "/1-!zenos-crash-guard.lua"
        local text = read(guard)
        assert.matches('"/nowhere/zenos.koplugin"', text, 1, true)
        assert.equals(text, read(patches .. "/0-!zenos-crash-guard.lua"))
        local sort = require("sort")
        local names = { "1-a.lua", "1--b.lua", "1-0-c.lua", "10-d.lua", "1-!zenos-crash-guard.lua" }
        table.sort(names, sort.natsort_cmp())
        assert.equals("1-!zenos-crash-guard.lua", names[1])
        dofile(guard)
        assert.is_nil(lfs.attributes(guard))
    end)
end)
