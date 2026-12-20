-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

describe("Color style", function()
    local lfs = require("libs/libkoreader-lfs")
    local module_names = { "device", "ui/uimanager", "common/device/color_style" }
    local originals, dir, Device, dirty, exits

    local function path(name) return dir .. "/" .. name end

    local function write(name, text)
        local file = assert(io.open(path(name), "w"))
        file:write(text)
        file:close()
    end

    local function read(name)
        local file = io.open(path(name), "r")
        if not file then return nil end
        local line = file:read("*l")
        file:close()
        return line
    end

    -- A fresh module, as after a KOReader start, pointed at the fake kernel files.
    local function start()
        ZenSpec.unload("common/device/color_style")
        local ColorStyle = require("common/device/color_style")
        ColorStyle.stash = path("stash")
        ColorStyle.kindle.param = path("param")
        ColorStyle.kindle.vivid = path("vivid")
        ColorStyle.kobo.param = path("param")
        return ColorStyle
    end

    local function kindle_device()
        Device = {
            isKindle = function() return true end,
            exit = function() exits = exits + 1 end,
        }
        ZenSpec.replace("device", Device)
    end

    before_each(function()
        originals = {}
        for _i, name in ipairs(module_names) do originals[name] = package.loaded[name] or false end
        dir = os.tmpname()
        os.remove(dir)
        assert(lfs.mkdir(dir))
        for _i, name in ipairs({ "factory", "vivid" }) do write(name, "table") end
        write("param", path("factory") .. "\n")
        dirty, exits = {}, 0
        ZenSpec.fake("ui/uimanager", {
            setDirty = function(_self, ...) dirty[#dirty + 1] = { n = select("#", ...), ... } end,
        })
        kindle_device()
    end)

    after_each(function()
        for _i, name in ipairs({ "factory", "vivid", "param", "stash" }) do os.remove(path(name)) end
        os.remove(dir)
        for _i, name in ipairs(module_names) do package.loaded[name] = originals[name] or nil end
    end)

    it("loads the Kindle Vivid table at startup and hands the original back on exit", function()
        local ColorStyle = start()
        local config = { kindle = { vivid_colors = true } }
        assert.is_true(ColorStyle.isSupported())
        ColorStyle.init(config)
        assert.are.equal(path("vivid"), read("param"))
        assert.is_true(ColorStyle.isVivid(config))
        Device:exit()
        assert.are.equal(path("factory"), read("param"))
        assert.is_nil(read("stash"))
        assert.are.equal(1, exits)
    end)

    it("wraps Device.exit once however often it starts", function()
        local ColorStyle = start()
        local config = { kindle = { vivid_colors = true } }
        ColorStyle.init(config)
        local wrapped = Device.exit
        ColorStyle.init(config)
        assert.are.equal(wrapped, Device.exit)
        Device:exit()
        assert.are.equal(path("factory"), read("param"))
        assert.are.equal(1, exits)
    end)

    it("still restores the original after a crash left Vivid loaded", function()
        start().init({ kindle = { vivid_colors = true } })
        kindle_device() -- crashed: exit never ran
        start().init({ kindle = { vivid_colors = true } })
        assert.are.equal(path("vivid"), read("param"))
        Device:exit()
        assert.are.equal(path("factory"), read("param"))
    end)

    it("returns to the original at startup when the setting is off after a crash", function()
        start().init({ kindle = { vivid_colors = true } })
        kindle_device()
        start().init({ kindle = { vivid_colors = false } })
        assert.are.equal(path("factory"), read("param"))
    end)

    it("switches the Kindle table live, repaints and records the choice", function()
        local ColorStyle = start()
        local config = { kindle = { vivid_colors = true } }
        ColorStyle.init(config)
        assert.is_true(ColorStyle.setVivid(config, false))
        assert.are.equal(path("factory"), read("param"))
        assert.is_false(config.kindle.vivid_colors)
        assert.is_false(ColorStyle.isVivid(config))
        assert.is_true(ColorStyle.setVivid(config, true))
        assert.are.equal(path("vivid"), read("param"))
        assert.is_true(config.kindle.vivid_colors)
        assert.are.same({ { n = 2, "all", "full" }, { n = 2, "all", "full" } }, dirty)
    end)

    it("leaves the device's own choice alone while off", function()
        write("param", path("vivid") .. "\n")
        local ColorStyle = start()
        local config = { kindle = { vivid_colors = false } }
        ColorStyle.init(config)
        assert.are.equal(path("vivid"), read("param"))
        assert.is_nil(read("stash"))
        assert.is_true(ColorStyle.setVivid(config, true))
        assert.is_true(ColorStyle.setVivid(config, false))
        assert.are.equal(path("vivid"), read("param"))
        assert.is_nil(read("stash"))
    end)

    it("keeps the setting when the table cannot be loaded", function()
        local ColorStyle = start()
        local config = { kindle = { vivid_colors = false } }
        ColorStyle.init(config)
        os.remove(path("vivid"))
        assert.is_false(ColorStyle.setVivid(config, true))
        assert.are.equal(path("factory"), read("param"))
        assert.is_false(config.kindle.vivid_colors)
        assert.are.same({}, dirty)
    end)

    it("is unsupported on a Kindle without the color tables and on other devices", function()
        os.remove(path("vivid"))
        local ColorStyle = start()
        local exit = Device.exit
        assert.is_false(ColorStyle.isSupported())
        ColorStyle.init({ kindle = { vivid_colors = true } })
        assert.is_false(ColorStyle.setVivid({ kindle = {} }, true))
        assert.is_false(ColorStyle.isVivid({ kindle = {} }))
        assert.are.equal(path("factory"), read("param"))
        assert.are.equal(exit, Device.exit)

        write("vivid", "table")
        ZenSpec.replace("device", {})
        assert.is_false(start().isSupported())
    end)

    describe("on Kobo", function()
        local function kobo_device(color)
            Device = {
                isKobo = function() return true end,
                hasColorScreen = function() return color end,
                exit = function() exits = exits + 1 end,
            }
            ZenSpec.replace("device", Device)
            write("param", "EINK_NORMAL\n")
        end

        it("stays off by default and never touches the driver's CFA mode", function()
            kobo_device(true)
            local ColorStyle = start()
            assert.is_true(ColorStyle.isSupported())
            assert.is_false(ColorStyle.isVivid({}))
            ColorStyle.init({})
            Device:exit()
            assert.are.equal("EINK_NORMAL", read("param"))
            assert.is_nil(read("stash"))
            assert.are.equal(1, exits)
        end)

        it("makes G2 the driver's default mode while on and restores the mode it found", function()
            kobo_device(true)
            write("param", "EINK_AIE_S4\n")
            local ColorStyle = start()
            local config = {}
            ColorStyle.init(config)
            assert.is_true(ColorStyle.setVivid(config, true))
            assert.are.equal("EINK_G2", read("param"))
            assert.is_true(config.kobo.vivid_colors)
            assert.is_true(ColorStyle.isVivid(config))
            assert.are.same({ { n = 2, "all", "full" } }, dirty)
            Device:exit()
            assert.are.equal("EINK_AIE_S4", read("param"))

            ColorStyle = start()
            ColorStyle.init(config)
            assert.are.equal("EINK_G2", read("param"))
            assert.is_true(ColorStyle.setVivid(config, false))
            assert.are.equal("EINK_AIE_S4", read("param"))
            assert.is_false(config.kobo.vivid_colors)
        end)

        it("is unsupported on a grayscale Kobo and where the driver has no CFA mode", function()
            kobo_device(false)
            assert.is_false(start().isSupported())
            kobo_device(true)
            os.remove(path("param"))
            assert.is_false(start().isSupported())
        end)
    end)
end)
