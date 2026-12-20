-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

local State = require("common/core/state")
local NIGHT_SCHEDULE_STATES = { "night_schedule" }
local FRONTLIGHT_SCHEDULE_STATES = {
    "brightness_schedule",
    "warmth_schedule",
}

-- Hook the global Resume broadcast so schedules are independent of the
-- active widget. This also covers Android, which broadcasts Resume without
-- going through Device:_afterResume.
local function apply_schedule_resume_reapply()
    local Device = require("device")
    local UIManager = require("ui/uimanager")
    local WifiState = require("common/device/wifi_state")

    local function reschedule_states(states)
        for _i, name in ipairs(states) do
            local state = State[name]
            if type(state) == "table" then
                local fn = state.force_reschedule or state.reschedule
                -- Avoid redundant synchronous LIPC writes while Kindle powerd is waking.
                if name ~= "night_schedule" and Device.isKindle and Device:isKindle() then
                    fn = state.reschedule
                end
                if type(fn) == "function" then pcall(fn) end
            end
        end
    end

    local function reschedule_schedules()
        reschedule_states(NIGHT_SCHEDULE_STATES)
    end

    local function reapply_frontlight_schedules()
        reschedule_states(FRONTLIGHT_SCHEDULE_STATES)
    end

    local function schedule_resume_reapply()
        UIManager:unschedule(reschedule_schedules)
        UIManager:unschedule(reapply_frontlight_schedules)
        UIManager:scheduleIn(0.1, reschedule_schedules)
        -- Frontlight waits: some ignore writes immediately after resume.
        UIManager:scheduleIn(1.5, reapply_frontlight_schedules)
    end

    if type(UIManager.broadcastEvent) == "function" then
        local orig_broadcastEvent = UIManager.broadcastEvent
        UIManager.broadcastEvent = function(self, event, ...)
            local handler = event and event.handler
            -- Status bars read cached Wi-Fi state; any network change or wake re-probes it.
            if handler == "onResume" or (type(handler) == "string" and handler:find("^onNetwork")) then
                WifiState.invalidate()
            end
            if handler == "onResume" then
                schedule_resume_reapply()
            elseif event and event.handler == "onSuspend" then
                UIManager:unschedule(reschedule_schedules)
                UIManager:unschedule(reapply_frontlight_schedules)
            end
            return orig_broadcastEvent(self, event, ...)
        end
    end
end

return { apply = apply_schedule_resume_reapply }
