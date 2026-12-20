-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Font:getFace applies Screen:scaleBySize itself: never hand it device pixels.
---@class ZenScale
local M = {}

-- scaleBySize factor of the 1264 px panels the layouts were tuned on; specs use 1.
M.REFERENCE = 1264 / 600

---@return number
function M.factor()
    return require("device").screen:scaleBySize(1000) / 1000
end

--- getFace size for a size tuned as scaleBySize(n) on the reference screen.
---@param n number
---@return integer
function M.font(n)
    return math.max(1, math.ceil(n * M.REFERENCE))
end

--- getFace size rendering at `px` device pixels; floored so getFace's ceil lands on px.
---@param px number
---@return number
function M.fontFromPx(px)
    return math.floor(px / M.factor() * 100) / 100
end

--- getFace size for a pixel-derived size tuned unconverted on the reference screen.
---@param px number
---@return integer
function M.fontFromTunedPx(px)
    return math.max(1, math.floor(px * M.REFERENCE / M.factor() + 0.5))
end

--- Device pixels for a pixel count tuned on the reference screen.
---@param n number
---@return integer
function M.px(n)
    return math.max(1, math.floor(n * M.factor() / M.REFERENCE + 0.5))
end

--- How much larger a Home widget's type may get in a tall tile: 1 up to about two steps high, then up to `most`.
---@param height number? device pixels
---@param most number?
---@return number
function M.growth(height, most)
    local steps = (tonumber(height) or 0) / require("device").screen:scaleBySize(140)
    return math.max(1, math.min(most or 1.8, steps))
end

return M
