-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Feature flags live in plugin.config.features. Most features are on only when their flag is
-- true; a few (keyboard, OPDS, series grouping) are on unless it is false.
---@class ZenFeatures
local M = {}

local function flags(plugin)
    local features = plugin and plugin.config and plugin.config.features
    return type(features) == "table" and features or nil
end

---@param plugin? ZenPlugin
---@param key string
---@return boolean
function M.enabled(plugin, key)
    local features = flags(plugin)
    return features ~= nil and features[key] == true
end

-- Also true when there are no flags at all.
---@param plugin? ZenPlugin
---@param key string
---@return boolean
function M.not_disabled(plugin, key)
    local features = flags(plugin)
    return features == nil or features[key] ~= false
end

return M
