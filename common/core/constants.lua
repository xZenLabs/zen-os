-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Labels are plain English; callers apply _() for translation.
---@class ZenConstants
local M = {}

-- Status bar separators (key = config value, label = display name); each bar maps keys to its own characters.
M.SEPARATOR_PRESETS = {
    { key = "dot",         label = "Middle dot"         },
    { key = "bar",         label = "Vertical bar"       },
    { key = "dash",        label = "Dash"               },
    { key = "bullet",      label = "Bullet"             },
    { key = "space",       label = "Space only"         },
    { key = "small-space", label = "Space only (small)" },
    { key = "none",        label = "No separator"       },
    { key = "custom",      label = "Custom"             },
}

M.FILEMANAGER_MINUTE_STATUS_ITEMS = { "time", "date", "battery", "disk", "ram" }

return M
