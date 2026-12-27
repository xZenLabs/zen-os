-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

local State = require("common/core/state")
---@class ZenStatusBarRegistry
local M = {}

---@param config? ZenConfig.StatusBar
---@return boolean
function M.hasItems(config)
    config = config or {}
    return #(config.left_order or {}) > 0 or #(config.center_order or {}) > 0
        or #(config.right_order or {}) > 0
end

local function get_registry()
    local registry = State.status_items
    if type(registry) ~= "table" then
        registry = {}
        State.status_items = registry
    end
    return registry
end

-- Rebuilds the library's status bar and the one on the topmost view that has its own.
function M.refresh()
    local FileManager = package.loaded["apps/filemanager/filemanager"]
    local file_manager = FileManager and FileManager.instance
    if file_manager and type(file_manager._updateStatusBar) == "function" then
        pcall(file_manager._updateStatusBar, file_manager)
    end
    local UIManager = package.loaded["ui/uimanager"]
    local stack = UIManager and UIManager._window_stack or {}
    for i = #stack, 1, -1 do
        local widget = stack[i].widget
        if widget == file_manager then return end
        local refresh = widget and (widget._zen_status_refresh or widget._zen_home_refresh_clock_widgets)
        if type(refresh) == "function" then
            pcall(refresh, widget)
            return
        end
    end
end

---@param key string
---@return {fetch: function, label: string, side: "left"|"center"|"right"}?
function M.get(key)
    return get_registry()[key]
end

---@class ZenStatusItemOptions
---@field side? "left"|"center"|"right" defaults to "right"
---@field label? string defaults to the key

-- __ZENOS_REGISTER_STATUS_ITEM. fetch returns icon[, label][, color]; a nil icon still shows a non-empty label.
---@param key string
---@param fetch fun(): string?, string?, any
---@param opts? ZenStatusItemOptions
---@return boolean
function M.register(key, fetch, opts)
    if type(key) ~= "string" or key == "" or type(fetch) ~= "function" then
        return false
    end
    opts = type(opts) == "table" and opts or {}
    local side = opts.side
    if side ~= "left" and side ~= "center" and side ~= "right" then
        side = "right"
    end
    get_registry()[key] = {
        fetch = fetch,
        label = type(opts.label) == "string" and opts.label or key,
        side = side,
    }
    M.refresh()
    return true
end

---@param key string
function M.unregister(key)
    get_registry()[key] = nil
    M.refresh()
end

function M.install()
    rawset(_G, "__ZENOS_REGISTER_STATUS_ITEM", M.register)
    rawset(_G, "__ZENOS_UNREGISTER_STATUS_ITEM", M.unregister)
    rawset(_G, "__ZEN_UI_REGISTER_STATUS_ITEM", M.register)
    rawset(_G, "__ZEN_UI_UNREGISTER_STATUS_ITEM", M.unregister)
end

return M
