-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

---@meta
-- KOReader's widgets carry no annotations: a `---@class` on a subclass of one would drop all it inherits, so
-- subclasses name this open-ended stand-in as their parent.

---@class ZenWidget
---@field [string] any
local Widget = {}

---@generic T
---@param self T
---@param o? table
---@return T
function Widget.extend(self, o) end

---@generic T
---@param self T
---@param o? table
---@return T
function Widget.new(self, o) end
