-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

local State = require("common/core/state")
local SCHEDULE_STATES = {
    "night_schedule",
    "brightness_schedule",
    "warmth_schedule",
}

-- Lets each schedule act just before the device suspends.
local function apply_schedule_before_suspend()
    local Device = require("device")
    if type(Device._beforeSuspend) == "function" then
        local orig_beforeSuspend = Device._beforeSuspend
        Device._beforeSuspend = function(self, ...)
            for _i, name in ipairs(SCHEDULE_STATES) do
                local state = State[name]
                if type(state) == "table" and type(state._on_suspend) == "function" then
                    pcall(state._on_suspend)
                end
            end
            return orig_beforeSuspend(self, ...)
        end
    end
end

return { apply = apply_schedule_before_suspend }
