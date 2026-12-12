describe("Color style", function()
    local lfs = require("libs/libkoreader-lfs")
    local module_names = { "device", "ui/uimanager", "common/color_style", "ffi" }
    local originals, original_settings, dir, Device, dirty, exits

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

    -- A fresh module, as after a KOReader start, pointed at the fake table files.
    local function start()
        ZenSpec.unload("common/color_style")
        local ColorStyle = require("common/color_style")
        ColorStyle.clut_param = path("param")
        ColorStyle.clut_standard = path("standard")
        ColorStyle.clut_vivid = path("vivid")
        ColorStyle.clut_stash = path("stash")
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
        original_settings = rawget(_G, "G_reader_settings")
        dir = os.tmpname()
        os.remove(dir)
        assert(lfs.mkdir(dir))
        for _i, name in ipairs({ "factory", "standard", "vivid" }) do write(name, "table") end
        write("param", path("factory") .. "\n")
        dirty, exits = {}, 0
        ZenSpec.replace("ui/uimanager", {
            setDirty = function(_self, ...) dirty[#dirty + 1] = { n = select("#", ...), ... } end,
        })
        kindle_device()
    end)

    after_each(function()
        for _i, name in ipairs({ "factory", "standard", "vivid", "param", "stash" }) do os.remove(path(name)) end
        os.remove(dir)
        _G.G_reader_settings = original_settings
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
        assert.are.same({ { n = 4, "all", "full" }, { n = 4, "all", "full" } }, dirty)
    end)

    it("shows standard while off even when the stock setting was already Vivid", function()
        write("param", path("vivid") .. "\n")
        local ColorStyle = start()
        ColorStyle.init({ kindle = { vivid_colors = false } })
        assert.are.equal(path("standard"), read("param"))
        Device:exit()
        assert.are.equal(path("vivid"), read("param"))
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
        local screen

        local function kobo_device(kaleido)
            screen = { CFA_PROCESSING_FLAG = 0 }
            ZenSpec.replace("device", {
                isKobo = function() return true end,
                hasKaleidoWfm = function() return kaleido end,
                screen = screen,
            })
            _G.G_reader_settings = ZenSpec.memorySettings()
            -- The Kobo header cannot be declared next to the Kindle one other specs load.
            ZenSpec.replace("ffi", { C = { HWTCON_FLAG_CFA_EINK_G2 = 0x600 } })
        end

        it("moves KOReader's CFA flag and its setting together, with a dithered repaint", function()
            kobo_device(true)
            local ColorStyle = start()
            assert.is_true(ColorStyle.isSupported())
            assert.is_true(ColorStyle.isVivid({}))
            assert.is_true(ColorStyle.setVivid({}, false))
            assert.are.equal(0, screen.CFA_PROCESSING_FLAG)
            assert.is_true(G_reader_settings:isTrue("no_cfa_post_processing"))
            assert.is_false(ColorStyle.isVivid({}))
            assert.is_true(ColorStyle.setVivid({}, true))
            assert.are.equal(0x600, screen.CFA_PROCESSING_FLAG)
            assert.is_nil(G_reader_settings:readSetting("no_cfa_post_processing"))
            assert.are.same({ n = 4, "all", "full", nil, true }, dirty[2])
        end)

        it("is unsupported without Kaleido waveforms", function()
            kobo_device(false)
            assert.is_false(start().isSupported())
        end)

        it("is unsupported when KOReader does not declare the G2 flag", function()
            kobo_device(true)
            ZenSpec.replace("ffi", { C = setmetatable({}, {
                __index = function() error("missing declaration") end,
            }) })
            assert.is_false(start().isSupported())
        end)
    end)
end)
