describe("edge gestures", function()
    local saved_manager, saved_gestures, config, Gestures

    local function east(x) return { direction = "east", pos = { x = x, y = 400 } } end

    before_each(function()
        saved_manager = package.loaded["config/manager"] or false
        saved_gestures = package.loaded["common/core/gestures"] or false
        config = { gestures = { back_swipe = true } }
        ZenSpec.replace("config/manager", { get = function() return config end })
        ZenSpec.unload("common/core/gestures")
        Gestures = require("common/core/gestures")
    end)

    after_each(function()
        package.loaded["config/manager"] = saved_manager or nil
        package.loaded["common/core/gestures"] = saved_gestures or nil
    end)

    it("goes back on an east swipe from the left third", function()
        assert.is_true(Gestures.isBackSwipe(east(330), 1000))
        assert.is_false(Gestures.isBackSwipe(east(331), 1000))
        assert.is_false(Gestures.isBackSwipe({ direction = "west", pos = { x = 10, y = 400 } }, 1000))
        assert.is_false(Gestures.isBackSwipe({ direction = "east" }, 1000))
        assert.is_false(Gestures.isBackSwipe(nil, 1000))
    end)

    it("ignores the back swipe while it is turned off", function()
        config.gestures.back_swipe = false
        assert.is_false(Gestures.isBackSwipe(east(10), 1000))
        config.gestures.back_swipe = true
        assert.is_true(Gestures.isBackSwipe(east(10), 1000))
    end)
end)
