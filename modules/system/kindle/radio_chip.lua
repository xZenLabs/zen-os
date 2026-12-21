-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Kindles with a MediaTek radio share one chip between Wi-Fi and Bluetooth, run by wmt_service.
-- It powers the chip down 20 s of awake time after the last radio goes off, and btfd switches
-- Bluetooth off about 20 s before each suspend. When that timer runs out at the freeze, the wake
-- can leave the chip on while wmt_service thinks it is off; the next radio request then waits
-- forever and only a restart brings Wi-Fi and Bluetooth back.
local lfs = require("libs/libkoreader-lfs")
local logger = require("common/core/zen_logger").new("modules/system/kindle/radio_chip")

local M = {}
local CLI = "/usr/bin/wmt_cli"
local DEFER = 12 -- s: powerd suspends about 9 s after its last readyToSuspend, the timer may have 20 s left
local MAX_DEFERS = 2 -- a chip stuck powering down must not keep the Kindle awake
local defers = 0

---@return {bluetooth: boolean, wifi: boolean, wmt: string}|nil
function M.status()
    local out = io.popen(CLI .. " status -d 2>/dev/null") -- lint: allow shell-out wmt_service answers only through wmt_cli
    if not out then return nil end
    local text = out:read("*a")
    out:close()
    local wmt = text:match("WMT: (%a+)")
    if not wmt then return nil end
    return { bluetooth = text:match("Bluetooth: (%a+)") == "on", wifi = text:match("Wi%-Fi: (%a+)") == "on", wmt = wmt }
end

-- Both radios off and the chip still up: its power-down timer is running.
local function powering_down(status)
    return status ~= nil and not status.bluetooth and not status.wifi and status.wmt == "init"
end

-- At powerd's last readyToSuspend, let the timer run out before the freeze.
local function before_suspend(powerd, delay)
    if tonumber(delay) ~= 1 then
        defers = 0 -- a new countdown; after a defer powerd repeats only the last step
        return
    end
    if defers >= MAX_DEFERS or not powerd.lipc_handle or not powering_down(M.status()) then return end
    defers = defers + 1
    local ok, err = pcall(powerd.lipc_handle.set_int_property, powerd.lipc_handle, "com.lab126.powerd", "deferSuspend", DEFER)
    logger.info("radio chip still powering down: suspend deferred", DEFER, "s", ok and "" or tostring(err))
end

-- Bluetooth did not come back after the wake: a chip that answers with it off is stuck.
function M.checkStuck()
    local status = M.status()
    if not status or status.bluetooth then return end
    logger.warn("radio chip stuck after the wake:", "wmt=", status.wmt, "wifi=", tostring(status.wifi))
    local UIManager = require("ui/uimanager")
    local _ = require("gettext")
    UIManager:show(require("ui/widget/confirmbox"):new{
        text = _("The Kindle's wireless chip did not wake up, so Wi-Fi and Bluetooth stay off. Restart the Kindle to bring them back?"),
        ok_text = _("Restart Kindle"),
        cancel_text = _("Not now"),
        ok_callback = function() require("modules/interface/bluetooth/adapters/kindle_hid").reboot() end,
    })
end

function M.isSupported() return lfs.attributes(CLI, "mode") == "file" end

function M.apply()
    local Device = require("device")
    if not (Device.isKindle and Device:isKindle()) or Device._zen_radio_chip or not M.isSupported() then return end
    local orig_readyToSuspend = Device.readyToSuspend
    Device.readyToSuspend = function(self, delay, ...)
        orig_readyToSuspend(self, delay, ...)
        pcall(before_suspend, self.powerd, delay)
    end
    Device._zen_radio_chip = true
end

return M
