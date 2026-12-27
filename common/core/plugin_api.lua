-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- The public plugin API, `__ZENOS_API` (docs/plugin-api.md). Keeps what other plugins register, each entry
-- tied to the FileManager or ReaderUI of the plugin instance that made it; the surfaces draw it.

local lfs = require("libs/libkoreader-lfs")
local OptionalProvider = require("common/core/optional_provider")
local logger = require("common/core/zen_logger").new("plugin_api")

---@class ZenPluginApiModule
local M = {}

---@class ZenPluginItem
---@field id string stable id: "<kind>:<plugin name>.<local id>"
---@field kind string
---@field ui table? the FileManager or ReaderUI it lives and dies with
---@field spec table a copy of what the plugin passed
---@field failed table<string, boolean> functions left alone after an error, until refresh or a new registration
---@field defs table? what common/core/plugin_actions built from it
---@field icon string? its resolved icon, likewise

---@alias ZenPluginSurface "controls"|"launcher"|"navbar"|"reader_controls"|"page_browser"|"home_strip"

---@class ZenPluginAction
---@field id string
---@field label string
---@field icon? string an icon name ZenOS or KOReader knows, or the absolute path of an image
---@field surfaces ZenPluginSurface[] where users can place it
---@field callback fun(ctx: ZenPluginContext)
---@field hold_callback? fun(ctx: ZenPluginContext) Controls and Launcher only
---@field visible_func? fun(ctx: ZenPluginContext): boolean false hides it for now
---@field active_func? fun(ctx: ZenPluginContext): boolean true draws it switched on
---@field enabled_func? fun(ctx: ZenPluginContext): boolean false dims it

---@class ZenPluginPanel shown in place of a built-in panel; either `build` or `rows`
---@field id string
---@field label string
---@field icon? string
---@field surfaces ("reader_controls"|"page_browser")[]
---@field build? fun(ctx: ZenPluginContext): table a KOReader widget no larger than ctx.width x ctx.height
---@field rows? fun(ctx: ZenPluginContext): ZenPluginRow[] settings drawn by ZenOS

---@class ZenPluginRow
---@field type "toggle"|"button"|"choice"
---@field label string
---@field value? any whether a toggle is on; the chosen item's value
---@field items? (string|number|{ label: string, value: any })[] what a choice offers
---@field callback fun(value?: any) gets the new value

---@class ZenPluginHomeItem
---@field id string
---@field label string
---@field size? "xs"|"s"|"m"|"l"|"xl"|number|table defaults to "m"
---@field build fun(ctx: ZenPluginHomeContext): table? a KOReader widget sized to ctx

---@class ZenPluginStatusItem
---@field id string
---@field label string
---@field side? "left"|"center"|"right" defaults to "right"
---@field fetch fun(): string?, string?, any icon[, label][, color]

---@class ZenPluginContext
---@field surface string
---@field ui table? the FileManager or ReaderUI the plugin instance belongs to
---@field document table? the open book
---@field width integer?
---@field height integer?
---@field close fun() closes the menu or view the item is shown in
---@field refresh fun() redraws that surface

---@class ZenPluginHomeContext: ZenPluginContext
---@field is_first_row boolean
---@field module_cfg table

---@type table<string, ZenPluginItem[]> one entry per live plugin instance, newest last
local items = {}
local closed_uis = setmetatable({}, { __mode = "k" })
local pending = {} -- refresh functions due on the next tick, and whether forced
local flush_scheduled = false

local function active_ui()
    local ReaderUI = package.loaded["apps/reader/readerui"]
    local FileManager = package.loaded["apps/filemanager/filemanager"]
    return ReaderUI and ReaderUI.instance or FileManager and FileManager.instance or nil
end

local function flush()
    local due = pending
    pending, flush_scheduled = {}, false
    for refresh, force in pairs(due) do
        local ok, err = pcall(refresh, force)
        if not ok then logger.warn("Refresh failed:", err) end
    end
end

-- Runs each refresh function once on the next tick, however often it is asked for.
---@param refresh fun(force?: boolean)
---@param force? boolean
function M.queueRefresh(refresh, force)
    pending[refresh] = force or pending[refresh] or false
    if flush_scheduled then return end
    flush_scheduled = true
    require("ui/uimanager"):nextTick(flush)
end

-- The registration for the open library or book; none while only another UI's instance has one.
---@param id any
---@return ZenPluginItem?
function M.get(id)
    local list = items[id]
    if not list then return nil end
    local ui = active_ui()
    for i = #list, 1, -1 do
        local item = list[i]
        if not ui or not item.ui or item.ui == ui then return item end
    end
end

-- What the open library's or book's plugins offer for a surface, by label.
---@param kind string
---@param surface string
---@return ZenPluginItem[]
function M.list(kind, surface)
    local list = {}
    for id in pairs(items) do
        local item = M.get(id)
        if item and item.kind == kind and item.spec.surfaces[surface] then list[#list + 1] = item end
    end
    table.sort(list, function(a, b)
        if a.spec.label ~= b.spec.label then return a.spec.label < b.spec.label end
        return a.id < b.id
    end)
    return list
end

-- Runs code of the item's plugin; an error is logged with its id and goes no further.
---@param item ZenPluginItem
---@param what string named in the log
---@param run function
---@param ... any
---@return boolean ok
---@return any a, any b, any c what the function returned
function M.protect(item, what, run, ...)
    local ok, a, b, c = xpcall(run, debug.traceback, ...)
    if ok then return true, a, b, c end
    logger.warn("Plugin item failed:", item.id, what, a)
    return false
end

-- M.protect for one of the functions the item was registered with.
---@param item ZenPluginItem
---@param field string
---@param ... any
---@return boolean ok
---@return any a, any b, any c
function M.call(item, field, ...)
    return M.protect(item, field, item.spec[field], ...)
end

-- M.call for what a surface asks on every redraw: not asked again after an error.
---@param item ZenPluginItem
---@param field string
---@param ... any
---@return boolean ok
---@return any a, any b, any c
function M.query(item, field, ...)
    if item.failed[field] then return false end
    local ok, a, b, c = M.call(item, field, ...)
    if not ok then item.failed[field] = true end
    return ok, a, b, c
end

local function noop() end

---@param item ZenPluginItem
---@param surface string
---@param host? { width?: integer, height?: integer, close?: fun(), refresh?: fun(force?: boolean), force?: boolean }
---@return ZenPluginContext
function M.context(item, surface, host)
    host = host or {}
    local refresh = host.refresh
    return {
        surface = surface,
        ui = item.ui,
        document = item.ui and item.ui.document,
        width = host.width,
        height = host.height,
        close = host.close or noop,
        refresh = refresh and function() M.queueRefresh(refresh, host.force) end or noop,
    }
end

local function home_items() return OptionalProvider.get("home_items") end
local function status_items() return require("common/ui/status_bar_registry") end
local function refresh_home() home_items().refresh() end
local function refresh_status() status_items().refresh() end

-- Forced where the item is the open panel, whose content the surface can't compare.
local function refresh_surfaces(id, spec)
    local Actions = require("common/core/plugin_actions")
    for surface in pairs(spec.surfaces) do
        M.queueRefresh(Actions.refresher(surface), Actions.showsPanel(surface, id))
    end
end

local ACTION_SURFACES = { controls = true, launcher = true, navbar = true, reader_controls = true,
    page_browser = true, home_strip = true }
local PANEL_SURFACES = { reader_controls = true, page_browser = true }
local ACTION_FUNCTIONS = { "hold_callback", "visible_func", "active_func", "enabled_func" }

-- Why the icon or surfaces of a button are refused; the surface list becomes a set.
local function check_placement(spec, known)
    if type(spec.surfaces) ~= "table" or #spec.surfaces == 0 then return "surfaces must be a list" end
    local surfaces = {}
    for _i, surface in ipairs(spec.surfaces) do
        if not known[surface] then return "unknown surface: " .. tostring(surface) end
        surfaces[surface] = true
    end
    spec.surfaces = surfaces
    if spec.icon == nil then return end
    if type(spec.icon) ~= "string" or spec.icon == "" then return "icon must be an icon name or a file path" end
    if spec.icon:sub(1, 1) == "/" and lfs.attributes(spec.icon, "mode") ~= "file" then return "icon file not found" end
end

local SIDES = { left = true, center = true, right = true }
local SIZE_TYPES = { ["nil"] = true, string = true, number = true, table = true }

-- check: why a spec is refused. publish: offers the item to its surfaces, by id, so what is shown follows the
-- open UI. withdraw: takes it back. refresh: redraws it.
local KINDS = {
    action = {
        method = "Action",
        check = function(spec)
            if type(spec.callback) ~= "function" then return "callback must be a function" end
            for _i, field in ipairs(ACTION_FUNCTIONS) do
                if spec[field] ~= nil and type(spec[field]) ~= "function" then return field .. " must be a function" end
            end
            return check_placement(spec, ACTION_SURFACES)
        end,
        publish = refresh_surfaces, withdraw = refresh_surfaces, refresh = refresh_surfaces,
    },
    panel = {
        method = "Panel",
        check = function(spec)
            if (spec.build == nil) == (spec.rows == nil) then return "a panel needs either build or rows" end
            local field = spec.build ~= nil and "build" or "rows"
            if type(spec[field]) ~= "function" then return field .. " must be a function" end
            return check_placement(spec, PANEL_SURFACES)
        end,
        publish = refresh_surfaces, withdraw = refresh_surfaces, refresh = refresh_surfaces,
    },
    home = {
        method = "HomeItem",
        check = function(spec)
            if type(spec.build) ~= "function" then return "build must be a function" end
            if not SIZE_TYPES[type(spec.size)] then return "size must be a size name, a number or a table" end
        end,
        publish = function(id, spec)
            home_items().register(id, function(row)
                local item = M.get(id)
                if not item then return nil end
                local ctx = M.context(item, "home", { width = row.width, height = row.height, refresh = refresh_home })
                ---@cast ctx ZenPluginHomeContext
                ctx.is_first_row, ctx.module_cfg = row.is_first_row, row.module_cfg
                local _ok, widget = M.call(item, "build", ctx)
                return widget
            end, { label = spec.label, size = spec.size or "m" })
        end,
        withdraw = function(id, _spec) home_items().unregister(id) end,
        refresh = function(_id, _spec) M.queueRefresh(refresh_home) end,
    },
    status = {
        method = "StatusItem",
        check = function(spec)
            if type(spec.fetch) ~= "function" then return "fetch must be a function" end
            if spec.side ~= nil and not SIDES[spec.side] then return "side must be left, center or right" end
        end,
        publish = function(id, spec)
            status_items().register(id, function()
                local item = M.get(id)
                if not item then return nil end
                local _ok, icon, label, color = M.query(item, "fetch")
                return icon, label, color
            end, { label = spec.label, side = spec.side })
        end,
        withdraw = function(id, _spec) status_items().unregister(id) end,
        refresh = function(_id, _spec) M.queueRefresh(refresh_status) end,
    },
}

local function full_id(kind, plugin_name, id)
    return kind .. ":" .. plugin_name .. "." .. id
end

-- No dot in a local id: "a.b" + "c" and "a" + "b.c" would be the same item.
local function check(kind, spec)
    if type(spec) ~= "table" then return "expected a table" end
    if type(spec.id) ~= "string" or not spec.id:match("^[%w_%-]+$") then
        return "id must be letters, digits, _ or -"
    end
    if type(spec.label) ~= "string" or spec.label == "" then return "label must be a string" end
    return KINDS[kind].check(spec)
end

local function drop(id, ui)
    local list = items[id]
    if not list then return nil end
    for i = #list, 1, -1 do
        if list[i].ui == ui then
            local item = table.remove(list, i)
            if #list == 0 then items[id] = nil end
            return item
        end
    end
end

local function register(kind, plugin, spec)
    local copy = {}
    for key, value in pairs(type(spec) == "table" and spec or {}) do copy[key] = value end
    local reason = check(kind, type(spec) == "table" and copy or spec)
    if not reason and plugin.ui and closed_uis[plugin.ui] then reason = "the plugin's library or book has closed" end
    if reason then
        logger.warn("Registration refused:", plugin.name, KINDS[kind].method, reason)
        return false, reason
    end
    local id = full_id(kind, plugin.name, spec.id)
    drop(id, plugin.ui)
    items[id] = items[id] or {}
    table.insert(items[id], { id = id, kind = kind, ui = plugin.ui, spec = copy, failed = {} })
    KINDS[kind].publish(id, copy)
    return true
end

local function unregister(kind, plugin, id)
    if type(id) ~= "string" then return false end
    id = full_id(kind, plugin.name, id)
    local item = drop(id, plugin.ui)
    if not item then return false end
    if not items[id] then KINDS[kind].withdraw(id, item.spec) end
    return true
end

---@class ZenPluginApi
---@field registerAction fun(item: ZenPluginAction): boolean, string? false and the reason when refused
---@field unregisterAction fun(id: string): boolean whether it was registered
---@field registerPanel fun(item: ZenPluginPanel): boolean, string?
---@field unregisterPanel fun(id: string): boolean
---@field registerHomeItem fun(item: ZenPluginHomeItem): boolean, string?
---@field registerStatusItem fun(item: ZenPluginStatusItem): boolean, string?
---@field unregisterHomeItem fun(id: string): boolean
---@field unregisterStatusItem fun(id: string): boolean
---@field refresh fun(id: string) redraws where the item shows, after its data changed

-- One plugin instance's API; its ids carry the plugin's name.
---@param plugin table
---@return ZenPluginApi?
---@return string? reason
function M.forPlugin(plugin)
    if type(plugin) ~= "table" or type(plugin.name) ~= "string" or plugin.name == "" then
        return nil, "forPlugin expects the plugin instance"
    end
    local api = {}
    for kind, def in pairs(KINDS) do
        api["register" .. def.method] = function(spec) return register(kind, plugin, spec) end
        api["unregister" .. def.method] = function(id) return unregister(kind, plugin, id) end
    end
    function api.refresh(id)
        if type(id) ~= "string" then return end
        for kind, def in pairs(KINDS) do
            local item_id = full_id(kind, plugin.name, id)
            local item
            for _i, entry in ipairs(items[item_id] or {}) do
                item = entry
                item.failed = {}
            end
            if item then def.refresh(item_id, item.spec) end
        end
    end
    ---@cast api ZenPluginApi
    return api
end

-- Lets go of every plugin instance of a closing FileManager or ReaderUI; what users placed stays saved.
---@param ui table?
function M.releaseUI(ui)
    if not ui then return end
    closed_uis[ui] = true
    for id in pairs(items) do drop(id, ui) end
end

function M.install()
    rawset(_G, "__ZENOS_API", { version = 1, forPlugin = M.forPlugin })
end

return M
