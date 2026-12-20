-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

local State = require("common/core/state")
describe("Kindle network profile guard", function()
    local originals, NetworkMgr, warnings, scan
    local module_names = {
        "device", "ui/network/manager", "gettext", "common/core/zen_logger",
        "modules/system/kindle/network_profile_guard",
    }

    local function apply(is_kindle)
        ZenSpec.fake("device", { isKindle = function() return is_kindle end })
        package.loaded["modules/system/kindle/network_profile_guard"] = nil
        ZenSpec.applyFeature("modules/system/kindle/network_profile_guard")
    end

    before_each(function()
        originals = {}
        for _i, name in ipairs(module_names) do originals[name] = package.loaded[name] end
        State.kindle_network_profile_guard = nil
        warnings = {}
        NetworkMgr = { getNetworkList = function(...) return scan(...) end }
        ZenSpec.replace("ui/network/manager", NetworkMgr)
        ZenSpec.replace("gettext", function(text) return "translated: " .. text end)
        ZenSpec.replace("common/core/zen_logger", { new = function()
            return { warn = function(...) warnings[#warnings + 1] = { ... } end }
        end })
    end)

    after_each(function()
        for _i, name in ipairs(module_names) do package.loaded[name] = originals[name] end
        State.kindle_network_profile_guard = nil
    end)

    it("passes a successful scan through untouched", function()
        local networks = { { ssid = "Home" } }
        scan = function(self, flag)
            assert.are.equal(NetworkMgr, self)
            assert.are.equal("flag", flag)
            return networks, "note"
        end
        apply(true)

        assert.are.same({ networks, "note" }, { NetworkMgr:getNetworkList("flag") })
        assert.are.equal(0, #warnings)
    end)

    it("passes an upstream scan failure through untouched", function()
        scan = function() return nil, "Scanning for Wi-Fi networks timed out" end
        apply(true)

        assert.are.same({ nil, "Scanning for Wi-Fi networks timed out" }, { NetworkMgr:getNetworkList() })
        assert.are.equal(0, #warnings)
    end)

    it("turns any scan throw into a failed scan", function()
        local message = "translated: Could not scan Wi-Fi networks. Please try again after waking the device."
        local throws = {
            -- kindleGetSavedNetworks() returned nil: wifid not ready after resume.
            "frontend/device/kindle/device.lua:490: bad argument #1 to 'ipairs' (table expected, got nil)",
            "frontend/device/kindle/device.lua:505: attempt to index local 'current_profile' (a nil value)",
            "frontend/device/kindle/device.lua:89: attempt to index a nil value",
            "lipc error without a source position",
            { code = 7 },
        }
        apply(true)

        for index, thrown in ipairs(throws) do
            scan = function() error(thrown, 0) end
            local list, err = NetworkMgr:getNetworkList()
            assert.is_nil(list)
            assert.are.equal(message, err)
            assert.are.equal(index, #warnings)
            assert.are.equal(tostring(thrown), warnings[index][2])
        end
    end)

    it("installs once", function()
        apply(true)
        local guarded = NetworkMgr.getNetworkList
        apply(true)

        assert.are.equal(guarded, NetworkMgr.getNetworkList)
    end)

    it("leaves other devices alone", function()
        local original = NetworkMgr.getNetworkList
        apply(false)

        assert.are.equal(original, NetworkMgr.getNetworkList)
        assert.is_nil(State.kindle_network_profile_guard)
    end)
end)
