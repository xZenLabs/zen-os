describe("battery icon", function()
    local Blitbuffer = require("ffi/blitbuffer")
    local BatteryIcon, saved_device
    local capacity, charging, charged

    before_each(function()
        saved_device = package.loaded["device"]
        capacity, charging, charged = 73, false, false
        ZenSpec.replace("device", {
            screen = { night_mode = false, scaleBySize = function(_, v) return v end },
            hasBattery = function() return true end,
            getPowerDevice = function()
                return {
                    getCapacity = function() return capacity end,
                    isCharging = function() return charging end,
                    isCharged = function() return charged end,
                }
            end,
        })
        ZenSpec.unload("common/ui/battery_icon")
        BatteryIcon = require("common/ui/battery_icon")
    end)

    after_each(function()
        package.loaded["device"] = saved_device
        ZenSpec.unload("common/ui/battery_icon")
    end)

    it("steps the state key every 10% and marks a plugged-in battery", function()
        assert.are.equal("70", BatteryIcon.stateKey())
        capacity = 75
        assert.are.equal("80", BatteryIcon.stateKey())
        capacity = 2
        assert.are.equal("10", BatteryIcon.stateKey())
        capacity = 0
        assert.are.equal("0", BatteryIcon.stateKey())
        capacity, charging = 100, true
        assert.are.equal("100+", BatteryIcon.stateKey())
        charging, charged = false, true
        assert.are.equal("100+", BatteryIcon.stateKey())
    end)

    it("has no state without a battery", function()
        package.loaded["device"].hasBattery = function() return false end
        assert.is_nil(BatteryIcon.stateKey())
    end)

    it("draws a horizontal body filled to the level", function()
        local face = { size = 20 }
        local icon = BatteryIcon:new{ face = face, level = 50 }
        local size = icon:getSize()
        assert.is_true(size.w > size.h * 2)

        local bb = Blitbuffer.new(size.w, size.h, Blitbuffer.TYPE_BB8)
        bb:fill(Blitbuffer.COLOR_WHITE)
        icon:paintTo(bb, 0, 0)
        local function black(x, y) return bb:getPixel(x, y):getColor8().a == 0 end
        local mid = math.floor(size.h / 2)
        local inset_x = icon._pad + 2 * icon._border
        local inner_w = icon._body_w - 4 * icon._border
        assert.is_true(black(inset_x, mid))
        assert.is_true(black(inset_x + math.floor(inner_w / 2) - 1, mid))
        assert.is_false(black(inset_x + math.floor(inner_w / 2) + 1, mid))
        assert.is_true(black(icon._pad + icon._body_w - 1, mid)) -- right wall
        bb:free()
    end)

    it("draws the charging bolt inside the body, cut out of the fill", function()
        local face = { size = 20 }
        local plain = BatteryIcon:new{ face = face, level = 100 }:getSize()
        for _i, level in ipairs({ 0, 100 }) do
            local icon = BatteryIcon:new{ face = face, level = level, charging = true }
            assert.are.equal(plain.w, icon:getSize().w)
            local bb = Blitbuffer.new(plain.w, plain.h, Blitbuffer.TYPE_BB8)
            bb:fill(Blitbuffer.COLOR_WHITE)
            icon:paintTo(bb, 0, 0)
            local function black(x, y) return bb:getPixel(x, y):getColor8().a == 0 end
            -- Middle row: the bolt is one black run, and at full charge white gaps part it from the fill.
            local mid = math.floor(plain.h / 2)
            local x0 = icon._pad + 2 * icon._border
            local x1 = icon._pad + icon._body_w - 2 * icon._border - 1
            local runs, prev = 0, false
            for x = x0, x1 do
                local cur = black(x, mid)
                if cur and not prev then runs = runs + 1 end
                prev = cur
            end
            assert.are.equal(level == 0 and 1 or 3, runs)
            bb:free()
        end
    end)

    it("fills past the bolt only through a full-height column, never a dash", function()
        for _i, size in ipairs({ 13, 16, 20, 26, 30 }) do
            for level = 0, 100, 10 do
                local icon = BatteryIcon:new{ face = { size = size }, level = level, charging = true }
                local sz = icon:getSize()
                local bb = Blitbuffer.new(sz.w, sz.h, Blitbuffer.TYPE_BB8)
                bb:fill(Blitbuffer.COLOR_WHITE)
                icon:paintTo(bb, 0, 0)
                local function black(x, y) return bb:getPixel(x, y):getColor8().a == 0 end
                local inset = 2 * icon._border
                local bolt_right = 0
                for row = 0, icon._bolt_h - 1 do bolt_right = math.max(bolt_right, icon._bolt[row][2]) end
                bolt_right = icon._pad + math.floor((icon._body_w - icon._bolt_w) / 2 + 0.5) + bolt_right
                local any, full = false, false
                for x = bolt_right, icon._pad + icon._body_w - inset - 1 do
                    local rows = 0
                    for y = inset, sz.h - inset - 1 do
                        if black(x, y) then rows = rows + 1 end
                    end
                    any = any or rows > 0
                    full = full or rows == sz.h - 2 * inset
                end
                assert(full or not any, ("partial fill past the bolt at size %d level %d"):format(size, level))
                bb:free()
            end
        end
    end)

    it("hides instead of truncating when a slot caps it below its width", function()
        local icon = BatteryIcon:new{ face = { size = 20 }, level = 50 }
        local w = icon:getSize().w
        icon:setMaxWidth(w)
        assert.are.equal(w, icon:getSize().w)
        icon:setMaxWidth(w - 1)
        assert.are.equal(0, icon:getSize().w)
    end)
end)
