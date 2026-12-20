-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

local logger = require("common/core/zen_logger").new("optional_provider")
---@class ZenOptionalProvider
local M = {}
local paths = {} -- name -> module path

-- common/ never requires modules/: it reaches the modules/ code it calls by a name main.lua registers.
---@param map table<string, string>
function M.register(map)
    for name, path in pairs(map) do paths[name] = path end
end

-- The module registered under name; an unknown name is an error.
---@param name string
---@return table
function M.get(name)
    local path = paths[name]
    if not path then error("no provider registered as " .. tostring(name), 2) end
    return require(path)
end

local function invoke(source, method, ...)
    local provider = type(source) == "string" and require(paths[source] or source) or source
    if type(provider) == "table" and type(provider[method]) == "function" then
        return provider[method](...)
    end
end

-- source: a registered name, a module path or a module; failures are logged, never raised.
---@param source string|table
---@param method string
---@param ... any
---@return any
function M.call(source, method, ...)
    local ok, result = pcall(invoke, source, method, ...)
    if ok then return result end
    logger.warn("Optional provider call failed", tostring(source), method, result)
end

return M
