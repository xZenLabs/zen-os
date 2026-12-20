-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Makes wrong PINs wait: every 4th one locks the keypad, for longer each time. Kept until KOReader quits.
local time = require("ui/time")

local M = {}
local ATTEMPTS = 4
local LOCK_SECONDS = { 10, 30, 60 }
local FORGET_AFTER = 300

local failed, locks, locked_at = 0, 0, nil

-- Counts time asleep too.
local function since_lock()
    return math.max(0, time.to_s(time.boottime_or_realtime_coarse() - locked_at))
end

-- Whole seconds until the next try; 0 when there is nothing to wait for.
function M.left()
    if not locked_at then return 0 end
    return math.max(0, math.ceil(LOCK_SECONDS[math.min(locks, #LOCK_SECONDS)] - since_lock()))
end

function M.reset()
    failed, locks, locked_at = 0, 0, nil
end

function M.fail()
    if locked_at and since_lock() >= FORGET_AFTER then M.reset() end
    failed = failed + 1
    if failed >= ATTEMPTS then
        failed, locks, locked_at = 0, locks + 1, time.boottime_or_realtime_coarse()
    end
end

return M
