-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

local defaults = require("config/defaults").browser_list_item_layout
---@class ZenLibraryListFields
local M = {}

---@param config? ZenConfig.BrowserListItemLayout
---@return string[]
function M.order(config)
    local order, seen = {}, {}
    local function append(items)
        for _i, id in ipairs(items) do
            if defaults.show[id] ~= nil and not seen[id] then
                seen[id] = true
                order[#order + 1] = id
            end
        end
    end
    append(config and config.order or {})
    append(defaults.order)
    return order
end

---@param config? ZenConfig.BrowserListItemLayout
---@param id string
---@return boolean
function M.enabled(config, id)
    local value = config and config.show and config.show[id]
    if value == nil then return defaults.show[id] == true end
    return value == true
end

return M
