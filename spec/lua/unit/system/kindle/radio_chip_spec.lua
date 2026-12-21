-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

describe("Kindle radio chip guard", function()
    local originals, Device, RadioChip, status, deferred, shown
    local module_names = { "device", "ui/uimanager", "ui/widget/confirmbox", "modules/system/kindle/radio_chip" }

    before_each(function()
        originals = {}
        for _i, name in ipairs(module_names) do originals[name] = package.loaded[name] end
        deferred, shown = {}, {}
        status = { bluetooth = false, wifi = false, wmt = "init" }
        Device = {
            isKindle = function() return true end,
            readyToSuspend = function() end,
            powerd = { lipc_handle = { set_int_property = function(_self, source, property, value)
                deferred[#deferred + 1] = { source, property, value }
            end } },
        }
        ZenSpec.replace("device", Device)
        ZenSpec.replace("ui/uimanager", { show = function(_self, widget) shown[#shown + 1] = widget end })
        ZenSpec.replace("ui/widget/confirmbox", { new = function(_self, args) return args end })
        ZenSpec.unload("modules/system/kindle/radio_chip")
        RadioChip = require("modules/system/kindle/radio_chip")
        RadioChip.isSupported = function() return true end
        RadioChip.status = function() return status end
        RadioChip.apply()
    end)

    after_each(function()
        for _i, name in ipairs(module_names) do package.loaded[name] = originals[name] end
    end)

    local function countdown(...)
        for _i, level in ipairs({ ... }) do Device:readyToSuspend(level) end
    end

    it("defers the suspend at the last step while the chip powers down, twice at most", function()
        countdown(10, 8, 7, 6, 2)
        assert.are.equal(0, #deferred)
        countdown(1)
        assert.are.same({ { "com.lab126.powerd", "deferSuspend", 12 } }, deferred)
        countdown(1, 1)
        assert.are.equal(2, #deferred)
        countdown(10, 1)
        assert.are.equal(3, #deferred)
    end)

    it("lets the Kindle sleep once the chip is down or a radio is on", function()
        status.wmt = "idle"
        countdown(1)
        status = { bluetooth = true, wifi = false, wmt = "activated" }
        countdown(1)
        status = nil
        countdown(1)
        assert.are.equal(0, #deferred)
    end)

    it("wraps readyToSuspend once", function()
        local wrapped = Device.readyToSuspend
        RadioChip.apply()
        assert.are.equal(wrapped, Device.readyToSuspend)
    end)

    it("offers a restart only when the chip answers with Bluetooth off", function()
        status = { bluetooth = true, wifi = false, wmt = "activated" }
        RadioChip.checkStuck()
        assert.are.equal(0, #shown)
        status = { bluetooth = false, wifi = false, wmt = "init" }
        RadioChip.checkStuck()
        assert.are.equal(1, #shown)
        assert.are.equal("function", type(shown[1].ok_callback))
    end)
end)
