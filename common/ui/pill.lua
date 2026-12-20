-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

---@class ZenPill
local M = {}

---@param w number
---@param h number
---@return integer
function M.radius(w, h)
    return math.floor(math.min(w, h) / 2)
end

---@param bb ZenBlitbuffer
---@param x number
---@param y number
---@param w number
---@param h number
---@param color ZenBlitbuffer
function M.paint(bb, x, y, w, h, color)
    if w <= 0 or h <= 0 then return end
    bb:paintRoundedRect(x, y, w, h, color, M.radius(w, h))
end

return M
