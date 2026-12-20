-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Preserve the full waveform unless KOReader's UI flash avoidance is enabled.
---@return "ui"|"full"
return function()
    return G_reader_settings:isTrue("avoid_flashing_ui") and "ui" or "full"
end
