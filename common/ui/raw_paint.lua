-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Android's C blitter ignores the night invert flag (the frame is inverted at flip), while Lua
-- setPixel paths such as RGB32 rounded corners honor it and end up double-inverted.
---@class ZenRawPaint
local M = {}

---@param bb ZenBlitbuffer
---@return boolean
function M.needed(bb)
    return bb.canUseCbb and bb:getInverse() == 1 and bb:canUseCbb() or false
end

-- Runs fn with the flag cleared so both paths store raw pixels.
---@param bb ZenBlitbuffer
---@param fn function
---@param ... any
---@return any ... fn's results, only when the flag was already clear
function M.run(bb, fn, ...)
    if not M.needed(bb) then return fn(...) end
    bb:setInverse(0)
    local ok, err = pcall(fn, ...)
    bb:setInverse(1)
    if not ok then error(err, 0) end
end

return M
