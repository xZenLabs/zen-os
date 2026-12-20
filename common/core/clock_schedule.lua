-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

---@class ZenClockSchedule
local M = {}

-- 61 - sec matches KOReader's footer timer so minute ticks share one wakeup.
---@param time_table? table|string
---@return number
function M.nextMinuteDelay(time_table)
    local second = type(time_table) == "table" and tonumber(time_table.sec) or 0
    second = second or 0
    local delay = 61 - second
    if delay < 1 or delay > 61 then return 61 end
    return delay
end

return M
