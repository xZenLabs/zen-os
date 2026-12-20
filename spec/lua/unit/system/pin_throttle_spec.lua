-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

describe("PIN throttle", function()
    local Throttle, now

    before_each(function()
        now = 1000
        ZenSpec.replace("ui/time", {
            boottime_or_realtime_coarse = function() return now end,
            to_s = function(value) return value end,
        })
        ZenSpec.unload("modules/system/lockdown_mode/pin_throttle")
        Throttle = require("modules/system/lockdown_mode/pin_throttle")
    end)

    after_each(function() ZenSpec.unload("modules/system/lockdown_mode/pin_throttle") end)

    local function fail(times)
        for _i = 1, times do Throttle.fail() end
        return Throttle.left()
    end

    it("waits longer after every fourth wrong PIN, up to a minute", function()
        assert.are.equal(0, fail(3))
        assert.are.equal(10, fail(1))
        now = now + 4
        assert.are.equal(6, Throttle.left())
        for _i, seconds in ipairs({ 30, 60, 60 }) do
            now = now + 60
            assert.are.equal(0, fail(3))
            assert.are.equal(seconds, fail(1))
        end
    end)

    it("starts over after the right PIN or five quiet minutes", function()
        fail(4)
        Throttle.reset()
        assert.are.equal(0, Throttle.left())
        assert.are.equal(10, fail(4))
        now = now + 300
        assert.are.equal(10, fail(4))
    end)
end)
