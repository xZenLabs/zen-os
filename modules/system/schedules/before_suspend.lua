local SCHEDULE_STATES = {
    "__ZEN_UI_NIGHT_SCHEDULE",
    "__ZEN_UI_BRIGHTNESS_SCHEDULE",
    "__ZEN_UI_WARMTH_SCHEDULE",
}

-- Lets each schedule act just before the device suspends.
local function apply_schedule_before_suspend()
    local Device = require("device")
    if type(Device._beforeSuspend) == "function" then
        local orig_beforeSuspend = Device._beforeSuspend
        Device._beforeSuspend = function(self, ...)
            for _i, name in ipairs(SCHEDULE_STATES) do
                local state = rawget(_G, name)
                if type(state) == "table" and type(state._on_suspend) == "function" then
                    pcall(state._on_suspend)
                end
            end
            return orig_beforeSuspend(self, ...)
        end
    end
end

return { apply = apply_schedule_before_suspend }
