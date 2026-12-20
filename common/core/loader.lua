-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Applies the features a manifest lists (modules/manifest.lua), in its order.
local Features = require("common/core/features")
local OnRequire = require("common/core/on_require")
local logger = require("common/core/zen_logger").new("common/core/loader")
local State = require("common/core/state")

---@class ZenFeature what a manifest row's file returns
---@field apply fun(plugin: ZenPlugin)

---@class ZenLoader
local M = {}
local booted = false
local failed = {} -- ids of the rows boot could not apply, since the last takeFailures
local READERUI = "apps/reader/readerui"

-- xpcall handler: the log then shows where a feature broke, not only what.
local function traceback(err) return debug.traceback(tostring(err), 2) end

-- Ids of the tracked features applied so far in this process.
local function applied()
    local set = State.runtime_patches
    if type(set) ~= "table" then
        set = {}
        State.runtime_patches = set
    end
    return set
end

local function wanted(plugin, row)
    local when = row.when
    if when == nil then return true end
    if when == "feature" then return Features.enabled(plugin, row.id) end
    if type(when) ~= "function" then return false end -- "on_demand"
    local ok, result = xpcall(when, traceback, plugin)
    if not ok then
        logger.warn("Feature condition failed", row.id, result)
        failed[#failed + 1] = row.id
    end
    return ok and result
end

-- True when the row's feature, or its setup step, ran without error.
local function apply(plugin, row)
    local ok, err
    if row.run then
        ok, err = xpcall(row.run, traceback, plugin)
    else
        local loaded, feature = xpcall(require, traceback, row.file)
        local fn = loaded and type(feature) == "table" and feature.apply
        if type(fn) ~= "function" then
            logger.warn("Feature failed to load", row.id, not loaded and feature or "no apply function")
            return false
        end
        ok, err = xpcall(fn, traceback, plugin)
    end
    if not ok then logger.warn("Feature failed to apply", row.id, err) end
    return ok
end

local function run(plugin, row)
    if row.track == "once" and applied()[row.id] then return end
    if not wanted(plugin, row) then return end
    if not apply(plugin, row) then
        failed[#failed + 1] = row.id
    elseif row.track then
        applied()[row.id] = true
    end
end

-- Released as the first book opens. Wraps the held patches add to showReader itself (the opening
-- banner) take that first call too, unless something else wrapped it meanwhile.
local function hold_reader(ReaderUI)
    OnRequire.hold(READERUI)
    local show = ReaderUI.showReader
    local function first_show(...)
        local outermost = ReaderUI.showReader == first_show
        if outermost then ReaderUI.showReader = show end
        OnRequire.release(READERUI)
        if outermost then return ReaderUI.showReader(...) end
        return show(...)
    end
    ReaderUI.showReader = first_show
end

-- Once per process: KOReader builds a plugin instance per FileManager and per ReaderUI, and a
-- feature patches classes, so the first instance is the one features keep.
-- safe_only: only the rows marked `safe`, after repeated crashes (ARCHITECTURE.md > Recovery).
---@param manifest ZenManifestRow[]
---@param plugin ZenPlugin
---@param safe_only? boolean
function M.boot(manifest, plugin, safe_only)
    local opening_book = plugin.ui ~= nil and plugin.ui.document ~= nil
    if booted then
        -- A book opened without showReader (Android "open with", a dropped file) still gets the held patches.
        if opening_book then OnRequire.release(READERUI) end
        return
    end
    booted = true
    -- Rakuyomi loads ReaderUI while plugins load: hold its patches for the first book, as without it.
    local ReaderUI = package.loaded[READERUI]
    if type(ReaderUI) == "table" and not opening_book then hold_reader(ReaderUI) end
    if safe_only then
        local rows = {}
        for _i, row in ipairs(manifest) do
            if row.safe then rows[#rows + 1] = row end
        end
        manifest = rows
    end
    local first = 1
    while manifest[first] do
        local from, last, trigger = first, first, manifest[first].after_require
        -- Neighbours waiting for the same module are one deferral, queued where the first one sits.
        while manifest[last + 1] and manifest[last + 1].after_require == trigger do last = last + 1 end
        local function run_rows()
            for index = from, last do run(plugin, manifest[index]) end
        end
        if trigger then OnRequire.whenLoaded(trigger, run_rows) else run_rows() end
        first = last + 1
    end
end

-- Ids of the rows that failed since the last call, at boot or in a deferred batch; nil when none.
---@return string[]?
function M.takeFailures()
    if not failed[1] then return nil end
    local ids = failed
    failed = {}
    return ids
end

-- A settings switch turned `id` on. False when the feature could not be applied on the spot,
-- which leaves a restart as the way to get it.
---@param manifest ZenManifestRow[]
---@param plugin ZenPlugin
---@param id string
---@return boolean
function M.ensure(manifest, plugin, id)
    if applied()[id] then return true end
    for _i, row in ipairs(manifest) do
        if row.id == id and row.toggle then
            local ok = apply(plugin, row)
            if ok then applied()[id] = true end
            return ok
        end
    end
    return true
end

return M
