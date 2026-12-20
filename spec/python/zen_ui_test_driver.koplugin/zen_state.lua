-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- A field of ZenOS's common/core/state. Releases before 5.0.0, which the updater round trip and the
-- legacy upgrade still drive, kept it in a `__ZEN_UI_<KEY>` global instead.
return function(key)
    local State = package.loaded["common/core/state"]
    local value = State and State[key]
    if value == nil then
        value = rawget(_G, "__ZEN_UI_" .. key:upper()) -- lint: allow globals releases before 5.0.0
    end
    return value
end
