-- The crash-loop guard and the start-up notices.
describe("recovery", function()
    local lfs = require("libs/libkoreader-lfs")
    local Recovery, UIManager, PluginLoader, ThirdParty, dir, marker, turned_off, quits, disabled

    local function write(text)
        local file = assert(io.open(marker, "w"))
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

    -- A process start: the module and its once-per-process state are new.
    local function start()
        UIManager = {
            shown = {},
            show = function(self, widget) self.shown[#self.shown + 1] = widget.text end,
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
            disabled_plugins = disabled,
            createPluginInstance = function(_self, plugin, init)
                if init then init() end
                return true, plugin.name
            end,
        }
        ZenSpec.replace("ui/uimanager", UIManager)
        ZenSpec.replace("pluginloader", PluginLoader)
        ZenSpec.unload("common/core/recovery")
        Recovery = require("common/core/recovery")
        Recovery.startBoot()
        Recovery.notify()
    end

    before_each(function()
        quits, disabled = {}, {}
        dir = os.tmpname()
        os.remove(dir)
        assert(lfs.mkdir(dir))
        marker = dir .. "/unfinished_boots"
        turned_off = dir .. "/crash_turned_off"
        -- Third-party code is anything under /third/; turning off records what it was given.
        ThirdParty = {
            off = {},
            enabled_items = {},
            owner = function(source)
                local name = source and source:match("/third/([^/.]+)")
                return name and { kind = "plugin", name = name } or nil
            end,
            onStack = function() return { kind = "patch", name = "2-bad.lua" } end,
            enabled = function() return ThirdParty.enabled_items end,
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
        ZenSpec.replace("ui/widget/infomessage", { new = function(_self, props) return props end })
        ZenSpec.replace("config/preset_store", { rootDir = function() return dir end })
    end)

    after_each(function()
        os.remove(marker)
        os.remove(turned_off)
        os.remove(dir)
        ZenSpec.unload("common/core/recovery")
    end)

    it("counts a start until the tick after its first frame, then removes the marker", function()
        start()
        assert.equals("1\n", read())
        assert.is_false(Recovery.safe_mode)
        UIManager:tick()
        assert.is_nil(read())
        UIManager:quit(0)
        assert.same({ 0 }, quits)
        assert.same({}, UIManager.shown)
    end)

    it("does not count a clean exit or restart before that tick", function()
        start()
        UIManager:quit(85)
        assert.is_nil(read())
        assert.same({ 85 }, quits)
        start()
        assert.equals("1\n", read())
    end)

    it("starts in safe mode after three unfinished starts, with one notice, and leaves it after a finished one", function()
        for count = 1, 3 do
            start()
            assert.is_false(Recovery.safe_mode, count)
            assert.equals(count .. "\n", read())
        end
        start()
        assert.is_true(Recovery.safe_mode)
        assert.equals(1, #UIManager.shown)
        assert.matches("safe mode", UIManager.shown[1], 1, true)
        assert.same({}, ThirdParty.off)
        UIManager:tick()
        start()
        assert.is_false(Recovery.safe_mode)
        assert.same({}, UIManager.shown)
    end)

    it("takes a count written from outside, and reads garbage as none", function()
        write("3")
        start()
        assert.is_true(Recovery.safe_mode)
        assert.equals("4\n", read())
        write("not a number\n")
        start()
        assert.is_false(Recovery.safe_mode)
        assert.equals("1\n", read())
    end)

    it("names third-party code only on the start that would make the loop", function()
        start()
        PluginLoader:createPluginInstance({ name = "x", path = "/third/x.koplugin" }, function()
            assert.equals("1\n", read())
        end)
        write("2\n")
        start()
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

    it("turns off the code named on the third crash, restarts before the first frame, then says so once", function()
        write("3\nplugin x\n")
        start()
        assert.is_false(Recovery.safe_mode)
        assert.same({ x = true }, ThirdParty.off)
        assert.same({}, UIManager.shown)
        assert.same({ nil, "turned off after a crash loop" },
            { PluginLoader:createPluginInstance({ name = "x", path = "/third/x.koplugin" }) })
        assert.equals(85, UIManager:run())
        UIManager:_checkTasks(function() error("its tasks never run") end)
        UIManager:_repaint()
        assert.is_nil(UIManager.painted)
        assert.same({ 85, 85 }, quits)
        assert.is_nil(read())
        disabled = { { name = "x", fullname = "X Reader" } }
        start()
        assert.equals(1, #UIManager.shown)
        assert.matches("The plugin X Reader was running", UIManager.shown[1], 1, true)
        assert.is_false(Recovery.safe_mode)
        assert.truthy(read(turned_off))
        UIManager:tick()
        assert.is_nil(read(turned_off))
        start()
        assert.same({}, UIManager.shown)
    end)

    it("leaves code already turned off alone, without safe mode", function()
        ThirdParty.off["2-bad.lua"] = true
        write("4\npatch 2-bad.lua\n")
        start()
        assert.is_false(Recovery.safe_mode)
        assert.same({ nil, 42 }, { UIManager:_checkTasks() })
    end)

    it("turns off all third-party code when the safe start crashes too, and lists it", function()
        ThirdParty.enabled_items = { { kind = "plugin", name = "x" }, { kind = "patch", name = "2-y.lua" } }
        write("4\n")
        start()
        assert.is_true(Recovery.safe_mode)
        assert.same({ x = true, ["2-y.lua"] = true }, ThirdParty.off)
        assert.same({}, UIManager.shown)
        UIManager:_checkTasks()
        assert.same({ 85 }, quits)
        start()
        assert.is_false(Recovery.safe_mode)
        assert.equals(1, #UIManager.shown)
        assert.matches("even in safe mode", UIManager.shown[1], 1, true)
        assert.matches("x\n2-y.lua", UIManager.shown[1], 1, true)
    end)

    it("stays in safe mode when there is nothing left to turn off", function()
        write("5\n")
        start()
        assert.is_true(Recovery.safe_mode)
        assert.same({ nil, 42 }, { UIManager:_checkTasks() })
        assert.equals(1, #UIManager.shown)
    end)
end)
