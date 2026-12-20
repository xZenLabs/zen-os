-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

---@meta
-- KOReader builds blitbuffers and colours as FFI metatypes, which the checker cannot follow: the real file
-- is ignored (.luarc.json) and this stands in. Open-ended on purpose: a partial method list flags the rest.

---@class ZenBlitbuffer
---@field [string] any
local Blitbuffer = {}

---@param width integer
---@param height integer
---@param buffertype? integer
---@param dataptr? any
---@param stride? integer
---@param rotation? integer
---@return ZenBlitbuffer
function Blitbuffer.new(width, height, buffertype, dataptr, stride, rotation) end

return Blitbuffer
