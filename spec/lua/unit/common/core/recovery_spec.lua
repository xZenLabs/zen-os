-- The crash-loop guard and the start-up notices.
describe("recovery", function()
    local lfs = require("libs/libkoreader-lfs")
    local MODULES = { "ui/uimanager", "ui/widget/infomessage", "config/preset_store", "common/core/recovery" }
    local Recovery, UIManager, saved, dir, marker, quits

    local function write(text)
        local file = assert(io.open(marker, "w"))
        file:write(text)
        file:close()
    end

    local function read()
        local file = io.open(marker, "r")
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
            quit = function(_self, code) quits[#quits + 1] = code or 0 end,
        }
        ZenSpec.replace("ui/uimanager", UIManager)
        ZenSpec.unload("common/core/recovery")
        Recovery = require("common/core/recovery")
        Recovery.startBoot()
    end

    before_each(function()
        saved, quits = {}, {}
        for _i, name in ipairs(MODULES) do saved[name] = package.loaded[name] end
        dir = os.tmpname()
        os.remove(dir)
        assert(lfs.mkdir(dir))
        marker = dir .. "/unfinished_boots"
        ZenSpec.replace("ui/widget/infomessage", { new = function(_self, props) return props end })
        ZenSpec.replace("config/preset_store", { rootDir = function() return dir end })
    end)

    after_each(function()
        os.remove(marker)
        os.remove(dir)
        for _i, name in ipairs(MODULES) do package.loaded[name] = saved[name] end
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
        UIManager:tick()
        start()
        assert.is_false(Recovery.safe_mode)
        assert.same({}, UIManager.shown)
    end)

    it("takes a count written from outside, and reads garbage as none", function()
        write("7")
        start()
        assert.is_true(Recovery.safe_mode)
        assert.equals("8\n", read())
        write("not a number\n")
        start()
        assert.is_false(Recovery.safe_mode)
        assert.equals("1\n", read())
    end)
end)
