describe("breadcrumb pins on progress bar", function()
    local saved, BreadcrumbPins, mirrored

    local names = {
        "modules/reader/breadcrumb_pins",
        "ui/bidi",
        "ffi/blitbuffer",
        "ui/event",
        "device",
    }

    local function make_ui(rolling, xp_map)
        local store = {}
        local events = {}
        return {
            rolling = rolling == true,
            events = events,
            doc_settings = {
                readSetting = function(_self, k) return store[k] end,
                saveSetting = function(_self, k, v) store[k] = v end,
            },
            document = {
                getPageFromXPointer = function(_self, xp)
                    return xp_map and xp_map[xp] or nil
                end,
            },
            handleEvent = function(_self, ev)
                events[#events + 1] = ev
            end,
        }
    end

    before_each(function()
        saved = {}
        for _i, name in ipairs(names) do saved[name] = package.loaded[name] end
        mirrored = false
        ZenSpec.replace("ui/bidi", { mirroredUILayout = function() return mirrored end })
        ZenSpec.replace("ffi/blitbuffer", {
            COLOR_DARK_GRAY = "dark_gray",
            COLOR_BLACK = "black",
        })
        ZenSpec.replace("ui/event", {
            new = function(_self, name, ...)
                return { name = name, args = { ... } }
            end,
        })
        ZenSpec.replace("device", {
            screen = { scaleBySize = function(_self, v) return v end },
        })
        BreadcrumbPins = require("modules/reader/breadcrumb_pins")
    end)

    after_each(function()
        for _i, name in ipairs(names) do package.loaded[name] = saved[name] end
    end)

    it("ignores sequential +-1 page turns", function()
        local ui = make_ui(false)
        assert.is_false(BreadcrumbPins.recordJump(ui, 10, 11))
        assert.is_false(BreadcrumbPins.recordJump(ui, 11, 10))
        assert.are.same({}, BreadcrumbPins.getPins(ui, 100))
    end)

    it("keeps only the 2 most recent jump pins (previous and one before that)", function()
        local ui = make_ui(false)
        assert.is_true(BreadcrumbPins.recordJump(ui, 5, 40))
        assert.is_true(BreadcrumbPins.recordJump(ui, 40, 80))
        assert.is_true(BreadcrumbPins.recordJump(ui, 80, 10))
        assert.is_true(BreadcrumbPins.recordJump(ui, 10, 95))

        local pins = BreadcrumbPins.getPins(ui, 101)
        assert.are.equal(2, #pins)
        assert.is_true(pins[1].is_origin)
        assert.are.equal(10, pins[1].page)
        assert.is_false(pins[2].is_origin)
        assert.are.equal(80, pins[2].page)
    end)

    it("keeps 2 distinct history pins when excluding the current page", function()
        local ui = make_ui(false)
        BreadcrumbPins.recordJump(ui, 40, 80)
        BreadcrumbPins.recordJump(ui, 80, 10)
        BreadcrumbPins.recordJump(ui, 10, 95)

        local pins = BreadcrumbPins.getPins(ui, 101, { exclude_page = 10 })
        assert.are.equal(2, #pins)
        assert.are.equal(80, pins[1].page)
        assert.is_true(pins[1].is_origin)
        assert.are.equal(40, pins[2].page)
        assert.is_false(pins[2].is_origin)
    end)

    it("deduplicates repeated jumps and promotes latest to front", function()
        local ui = make_ui(false)
        BreadcrumbPins.recordJump(ui, 10, 50)
        BreadcrumbPins.recordJump(ui, 50, 10)
        BreadcrumbPins.recordJump(ui, 10, 75)

        local pins = BreadcrumbPins.getPins(ui, 100)
        assert.are.equal(2, #pins)
        assert.are.equal(10, pins[1].page)
        assert.is_true(pins[1].is_origin)
        assert.are.equal(50, pins[2].page)
    end)

    it("resolves EPUB xpointers after reflow", function()
        local ui = make_ui(true, { ["/body/p[12]"] = 42 })
        BreadcrumbPins.recordJump(ui, 20, 80, "/body/p[12]")
        local pins = BreadcrumbPins.getPins(ui, 100)
        assert.are.equal(1, #pins)
        assert.are.equal(42, pins[1].page)
        assert.are.equal("/body/p[12]", pins[1].xpointer)
        assert.is_true(BreadcrumbPins.gotoPin(ui, pins[1]))
        assert.are.equal("GotoXPointer", ui.events[1].name)
        assert.are.equal("/body/p[12]", ui.events[1].args[1])
    end)

    it("finds tapped pin respecting RTL mirroring and clears pins", function()
        local ui = make_ui(false)
        BreadcrumbPins.recordJump(ui, 1, 50)
        local pins = BreadcrumbPins.getPins(ui, 101)
        local bar = {
            dimen = { x = 10, y = 700, w = 200, h = 10 },
            margin_h = 0,
            bordersize = 0,
            getSize = function() return { w = 200, h = 10 } end,
        }
        assert.is_not_nil(BreadcrumbPins.findTappedPin(bar, { pos = { x = 12, y = 705 } }, pins))
        assert.is_nil(BreadcrumbPins.findTappedPin(bar, { pos = { x = 208, y = 705 } }, pins))
        mirrored = true
        assert.is_not_nil(BreadcrumbPins.findTappedPin(bar, { pos = { x = 208, y = 705 } }, pins))
        assert.is_true(BreadcrumbPins.clear(ui))
        assert.are.same({}, BreadcrumbPins.getPins(ui, 101))
    end)

    it("checks enabled flag from reader_footer config", function()
        assert.is_false(BreadcrumbPins.isEnabled({ config = { reader_footer = { breadcrumb_pins = false } } }))
        assert.is_true(BreadcrumbPins.isEnabled({ config = { reader_footer = { breadcrumb_pins = true } } }))
        assert.is_false(BreadcrumbPins.isEnabled(nil))
    end)

    it("saves departure location to link stack before jumping to a pin", function()
        local ui = make_ui(false)
        local stack_calls = 0
        ui.link = {
            addCurrentLocationToStack = function()
                stack_calls = stack_calls + 1
            end,
        }
        assert.is_true(BreadcrumbPins.gotoPin(ui, { page = 42 }))
        assert.are.equal(1, stack_calls)
        assert.are.equal("GotoPage", ui.events[1].name)
        assert.are.equal(42, ui.events[1].args[1])
    end)

    it("filters pins and maps pct onto current flow when hidden flows are active", function()
        local ui = make_ui(false)
        ui.document.getPageFlow = function(_self, p) return p <= 10 and 0 or 1 end
        ui.document.getPageNumberInFlow = function(_self, p) return p <= 10 and p or (p - 10) end
        ui.document.getTotalPagesInFlow = function(_self, f) return f == 0 and 10 or 20 end
        BreadcrumbPins.recordJump(ui, 5, 25)
        BreadcrumbPins.recordJump(ui, 25, 8)
        local pins = BreadcrumbPins.getPins(ui, 30, { use_flow = true, current_flow = 0 })
        assert.are.equal(1, #pins)
        assert.are.equal(5, pins[1].page)
        assert.is_true(math.abs(pins[1].pct - (4 / 9)) < 1e-6)
    end)
end)
