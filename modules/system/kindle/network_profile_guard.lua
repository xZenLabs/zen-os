-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

local State = require("common/core/state")
local function apply_kindle_network_profile_guard()
    if State.kindle_network_profile_guard then return end

    local Device = require("device")
    if not (Device.isKindle and Device:isKindle()) then return end

    local ok_nm, NetworkMgr = pcall(require, "ui/network/manager")
    if not ok_nm or not NetworkMgr or type(NetworkMgr.getNetworkList) ~= "function" then return end

    State.kindle_network_profile_guard = true
    local logger = require("common/core/zen_logger").new("modules/system/kindle/network_profile_guard")
    local _ = require("gettext")
    local orig_getNetworkList = NetworkMgr.getNetworkList

    -- Upstream reads wifid replies unchecked and throws while wifid is not ready (e.g. after resume).
    -- Any throw is a failed scan: callers already handle nil, err.
    NetworkMgr.getNetworkList = function(self, ...)
        local ok, list, err = pcall(orig_getNetworkList, self, ...)
        if ok then return list, err end
        logger.warn("suppressed Kindle Wi-Fi scan crash", tostring(list))
        return nil, _("Could not scan Wi-Fi networks. Please try again after waking the device.")
    end
end

return { apply = apply_kindle_network_profile_guard }
