-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

---@param plugin ZenPlugin
local function apply_disable_modal_drag(plugin)
    -- Prevents every MovableContainer from being dragged.
    local MovableContainer = require("ui/widget/container/movablecontainer")
    local developer = plugin and plugin.config and plugin.config.developer
    if type(developer) == "table" and developer.allow_modal_drag == true then return end

    if MovableContainer._zen_no_drag_patched then return end
    MovableContainer._zen_no_drag_patched = true

    -- 1. Force unmovable on every new instance so init() skips ges_events.
    local orig_init = MovableContainer.init
    MovableContainer.init = function(self, ...)
        self.unmovable = true
        return orig_init(self, ...)
    end

    -- 2. No-op all movement methods so direct calls from widgets like
    --    TextViewer also have no effect.
    local noop = function() end
    MovableContainer.onMovableTouch       = noop
    MovableContainer.onMovableSwipe       = noop
    MovableContainer.onMovableHold        = noop
    MovableContainer.onMovableHoldPan     = noop
    MovableContainer.onMovableHoldRelease = noop
    MovableContainer.onMovablePan         = noop
    MovableContainer.onMovablePanRelease  = noop
end

return { apply = apply_disable_modal_drag }
