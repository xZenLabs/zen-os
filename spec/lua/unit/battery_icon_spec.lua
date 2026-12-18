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

    it("draws a horizontal body filled to the level and widens for the bolt", function()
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

        assert.is_true(BatteryIcon:new{ face = face, level = 50, charging = true }:getSize().w > size.w)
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
