-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- UIManager without a screen: each call is recorded on the fake (shown, closed, dirty, scheduled,
-- ticks, events). A spec's own fields win, and the table it passes stays the one installed.
local function push(self, list, value)
    local items = rawget(self, list)
    if not items then
        items = {}
        rawset(self, list, items)
    end
    items[#items + 1] = value
end

local UIManager = {}

function UIManager:show(widget) push(self, "shown", widget) end
function UIManager:close(widget) push(self, "closed", widget) end
function UIManager:setDirty(widget, mode, region) push(self, "dirty", { widget = widget, mode = mode, region = region }) end
function UIManager:scheduleIn(delay, callback, ...) push(self, "scheduled", { delay = delay, callback = callback, ... }) end
function UIManager:schedule(time, callback, ...) push(self, "scheduled", { time = time, callback = callback, ... }) end
function UIManager:nextTick(callback, ...) push(self, "ticks", { callback = callback, ... }) end
function UIManager:tickAfterNext(callback, ...) push(self, "ticks", { callback = callback, ... }) end
function UIManager:unschedule(callback) push(self, "unscheduled", callback) end
function UIManager:broadcastEvent(event) push(self, "events", event) end
function UIManager:sendEvent(event) push(self, "events", event) end
function UIManager:forceRePaint() end
function UIManager:preventStandby() end
function UIManager:allowStandby() end

local meta = { __index = UIManager }

return function(fields)
    return setmetatable(fields or {}, meta)
end
