-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- On HW-invert devices (e.g. Kindle) the EPDC inversion flag survives restarts, but night_mode is saved only on a
-- clean exit. After a crash the saved setting wins and the HW flag is rewritten to match.
local function apply_night_mode_reconcile()
    local Device = require("device")
    if Device.canHWInvert and Device:canHWInvert() then
        local Screen = Device.screen
        if type(Screen.getHWNightmode) == "function"
            and type(Screen.setHWNightmode) == "function" then
            local want = G_reader_settings:isTrue("night_mode")
            local ok_hw, hw = pcall(Screen.getHWNightmode, Screen)
            if ok_hw and hw ~= want then
                Screen.night_mode = want
                pcall(Screen.setHWNightmode, Screen, want)
                require("ui/uimanager"):setDirty("all", require("common/ui/refresh")())
            end
        end
    end
end

return { apply = apply_night_mode_reconcile }
