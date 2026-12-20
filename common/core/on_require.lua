-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Defers class patches until KOReader first requires the patched module, so boot does not load it early.
local logger = require("common/core/zen_logger").new("on_require")

---@class ZenOnRequire
local M = {}
local pending = {}

-- Resolve through every searcher after preload, so custom KOReader loaders still apply.
local function load_module(name)
    local searchers = package.loaders
    local errors = {}
    for i = 2, #searchers do
        local loader, extra = searchers[i](name)
        if type(loader) == "function" then return loader(name, extra) end
        if type(loader) == "string" then errors[#errors + 1] = loader end
    end
    error(("module '%s' not found:%s"):format(name, table.concat(errors)), 2)
end

local held = {}

local function run_queue(name, queue)
    for _i, callback in ipairs(queue) do
        local ok, err = pcall(callback)
        if not ok then logger.warn("Deferred patch failed", name, err) end
    end
end

---@param name string
---@param fn fun(): any
---@return any
function M.whenLoaded(name, fn)
    if held[name] then
        local queue = held[name]
        queue[#queue + 1] = fn
        return
    end
    if package.loaded[name] then return fn() end
    local queue = pending[name]
    if not queue then
        queue = {}
        pending[name] = queue
        package.preload[name] = function()
            package.preload[name] = nil
            local module = load_module(name)
            package.loaded[name] = module
            pending[name] = nil
            run_queue(name, queue)
            return module
        end
    end
    queue[#queue + 1] = fn
end

-- Queue patches for a module another plugin already loaded, as if it were not, until release.
---@param name string
function M.hold(name)
    held[name] = held[name] or {}
end

---@param name string
function M.release(name)
    local queue = held[name]
    if not queue then return end
    held[name] = nil
    run_queue(name, queue)
end

return M
