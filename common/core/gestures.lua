-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- User-configurable edge gestures, read live so settings apply without a restart.
---@class ZenGestures
local M = {}

local function settings()
    local manager = package.loaded["config/manager"]
    local cfg = manager and manager.get and manager.get()
    return type(cfg) == "table" and type(cfg.gestures) == "table" and cfg.gestures
        or require("config/defaults").gestures
end

-- Tab id a top-edge swipe down opens, by the physical half it starts on; nil unless split is on.
---@param ges? table
---@return string?
function M.topSwipeTab(ges)
    if not (ges and ges.direction == "south" and ges.pos) then return end
    local cfg = settings()
    if cfg.top_swipe_split ~= true then return end
    return ges.pos.x < require("device").screen:getWidth() / 2 and cfg.top_swipe_left or cfg.top_swipe_right
end

---@param ges? table
---@param width number
---@return boolean
function M.isBackSwipe(ges, width)
    return ges ~= nil and ges.direction == "east" and ges.pos ~= nil
        and ges.pos.x <= width * 0.33 and settings().back_swipe ~= false
end

return M
