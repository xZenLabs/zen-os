-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Keep each cache local to one sort so language and metadata changes take effect.
---@param key_func fun(value: string): string
---@return fun(value: any): string
return function(key_func)
    local keys = {}
    return function(value)
        value = tostring(value or "")
        local key = keys[value]
        if key == nil then
            key = key_func(value)
            keys[value] = key
        end
        return key
    end
end
