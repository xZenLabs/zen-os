-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

local Pager = require("common/ui/zen_pager")
local Widget = require("ui/widget/widget")

-- The page dots of a paged panel: `page` of `pages`, centered in `dimen`.
---@class ZenPageDots: ZenWidget
local ZenPageDots = Widget:extend{}

---@param bb ZenBlitbuffer
---@param x number
---@param y number
function ZenPageDots:paintTo(bb, x, y)
    Pager.paint(bb, x, y, self.dimen.w, self.dimen.h, self.page, self.pages, "dots", nil, self.dot_size)
end

return ZenPageDots
