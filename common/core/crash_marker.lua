-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- The crash-loop guard's count and actions (ARCHITECTURE.md > Recovery). Needs nothing of ZenOS's but
-- third_party, so the guard patch ZenOS writes can start it before any other patch runs; without
-- the guard, ZenOS starts it while its main.lua loads.
local ThirdParty = require("common/core/third_party")

---@class ZenCrashMarker
local M = {}
-- Three: one crash can be a fluke and a second a retry of the same book; a third start that
-- never reached its first frame is a loop, and each costs the user a full restart.
M.SAFE_AFTER = 3
M.MARKER = "unfinished_boots" -- in ZenOS's settings folder
M.TURNED_OFF = "crash_turned_off" -- what the loop turned off, kept until a start shows it
M.safe_mode = false
M.restarting = false -- this start turned off code that already ran, and restarts before its first frame
M.shown = false -- this start showed the turned-off notice

local dir, marker, count, this_count, evidence, plugin_id
local early_done, late_done, after_done
local late_start -- started from ZenOS's main.lua: patches and some plugins have already run
local turned = { likely = false, items = {} }

local function read_lines(path)
    local lines, file = {}, io.open(path, "r")
    if not file then return lines end
    for line in file:lines() do lines[#lines + 1] = line end
    file:close()
    return lines
end

local function write(path, text)
    local file = io.open(path, "w")
    if not file then return false end
    file:write(text)
    file:close()
    return true
end

-- Line 2 of the marker: the third-party code running when this start crashed.
local function suspect(item)
    if marker then write(marker, this_count .. "\n" .. (item and item.kind .. " " .. item.name .. "\n" or "")) end
end

local function finish()
    if not marker then return end
    os.remove(marker)
    marker = nil
    if M.shown then os.remove(dir .. "/" .. M.TURNED_OFF) end
end

-- The guard patch, one per start-up priority that can crash a start: early_once (after a KOReader
-- update) and early. "!" sorts it ahead of every other patch of its priority.
M.GUARD_FILES = { "0-!" .. ThirdParty.GUARD, "1-!" .. ThirdParty.GUARD }
local GUARD = [[
-- Written by ZenOS: counts start-up crashes before any other patch runs, and turns off a patch or
-- plugin that keeps crashing KOReader. ZenOS rewrites it; it removes itself once ZenOS is gone.
local root, dir = %q, %q
local ok, err = pcall(function()
    local file = io.open(root .. "/common/core/crash_marker.lua", "r")
    if not file then
        os.remove((debug.getinfo(1, "S").source or ""):sub(2))
        return
    end
    file:close()
    package.loaded["common/core/third_party"] = package.loaded["common/core/third_party"]
        or dofile(root .. "/common/core/third_party.lua")
    package.loaded["common/core/crash_marker"] = package.loaded["common/core/crash_marker"]
        or dofile(root .. "/common/core/crash_marker.lua")
    package.loaded["common/core/crash_marker"].guard(root, dir)
end)
if not ok then require("logger").warn("ZenOS crash guard:", err) end
]]

-- Keeps the guard current; writes only when it changed.
---@param root string ZenOS's folder
---@param settings_dir string
function M.installGuard(root, settings_dir)
    local text = GUARD:format(root, settings_dir)
    local patches = ThirdParty.patchDir()
    require("libs/libkoreader-lfs").mkdir(patches)
    for _i, name in ipairs(M.GUARD_FILES) do
        local path = patches .. "/" .. name
        local file = io.open(path, "r")
        local old = file and file:read("*a")
        if file then file:close() end
        if old ~= text then write(path, text) end
    end
end

local function remove_guard()
    for _i, name in ipairs(M.GUARD_FILES) do os.remove(ThirdParty.patchDir() .. "/" .. name) end
end

-- Their patches and plugin files have already run in this process when ZenOS started the count, so
-- their plugins do not start and KOReader restarts without running tasks or painting, which a patch
-- may hook: in place of the UI loop, or on its next pass for a start in a book, which is inside one.
local function restart_without(done)
    local skip = {}
    for _i, item in ipairs(done) do
        if item.kind == "plugin" then skip[item.name] = true end
    end
    local PluginLoader = require("pluginloader")
    local create = PluginLoader.createPluginInstance
    PluginLoader.createPluginInstance = function(self, plugin, ...)
        if skip[plugin.name] then return nil, "turned off after a crash loop" end
        return create(self, plugin, ...)
    end
    local UIManager = require("ui/uimanager")
    UIManager.run = function(self) return self:quit(85) end
    UIManager._checkTasks = function(self) self:quit(85) end -- no window left: the pass ends the loop
    UIManager._repaint = function() end
    M.restarting = true
end

-- Turns items off for good, before they load when the guard started the count.
local function turn_off(items, likely)
    local done = ThirdParty.turnOff(items)
    if #done == 0 then return end
    M.safe_mode = false -- the cause is what this turns off, not ZenOS's features
    turned.likely = likely
    local lines = { likely and "likely" or "any" }
    for _i, item in ipairs(done) do turned.items[#turned.items + 1] = item end
    for _i, item in ipairs(turned.items) do lines[#lines + 1] = item.kind .. " " .. item.name end
    write(dir .. "/" .. M.TURNED_OFF, table.concat(lines, "\n") .. "\n")
    if late_start then restart_without(done) end
end

-- A Lua error thrown before the first frame names the innermost third-party frame on its stack.
local function blame(err)
    local item = ThirdParty.onStack(2)
    if item then suspect(item) end -- a rethrow from an outer guard names no one
    return debug.traceback(err, 2)
end

local function rethrow(ok, ...)
    if not ok then error((...), 0) end
    return ...
end

local function watching()
    return marker and count >= M.SAFE_AFTER - 1
end

-- Before any patch: count the start, and turn off a patch the last crash named.
local function early(settings_dir)
    if early_done then return end
    early_done = true
    dir = settings_dir
    local path = dir .. "/" .. M.MARKER
    local lines = read_lines(path)
    count = tonumber(lines[1]) or 0
    local kind, name = (lines[2] or ""):match("^(%a+) (.+)$")
    evidence = (kind == "plugin" or kind == "patch") and { kind = kind, name = name } or nil
    this_count = count + 1
    if write(path, this_count .. "\n") then marker = path end
    -- On the start that would make the loop, each patch and plugin file names itself while it loads.
    if watching() then
        local load = dofile
        rawset(_G, "dofile", function(file, ...)
            local item = marker and ThirdParty.owner(file)
            if not item then return load(file, ...) end
            suspect(item)
            local result = table.pack(load(file, ...))
            suspect(nil)
            return unpack(result, 1, result.n)
        end)
    end
    if count < M.SAFE_AFTER then return end
    if evidence then
        if evidence.kind == "patch" then turn_off({ evidence }, true) end
        return -- already off when its own start crashed before the restart: nothing left to do
    end
    -- Without a name, ZenOS starts in safe mode; when that start crashes too, the cause is outside
    -- ZenOS's features.
    M.safe_mode = true
    if count > M.SAFE_AFTER then turn_off(ThirdParty.enabled("patch"), false) end
end

-- Settings and UIManager are up, no plugin found yet: plugins, and clearing the count.
local function late()
    if late_done then return end
    late_done = true
    local disabled = G_reader_settings:readSetting("plugins_disabled")
    if plugin_id and (type(disabled) == "table" and disabled[plugin_id]
            or G_reader_settings:isTrue("plugins_disable_external")) then
        remove_guard() -- ZenOS is off: it stops counting and leaves the patches folder
        finish()
        return
    end
    local UIManager = require("ui/uimanager")
    local quit = UIManager.quit
    UIManager.quit = function(...)
        finish()
        return quit(...)
    end
    UIManager:tickAfterNext(finish)
    if count < M.SAFE_AFTER then return end
    if evidence then
        if evidence.kind == "plugin" then turn_off({ evidence }, true) end
    elseif count > M.SAFE_AFTER then
        turn_off(ThirdParty.enabled("plugin"), false)
    end
end

-- After late patches, so their hooks run inside these: each plugin's init, and the UI loop's
-- tasks and paint, which it looks up on every pass, so a start in a book is covered too.
local function after()
    if after_done or not watching() then return end
    after_done = true
    local PluginLoader = require("pluginloader")
    local create = PluginLoader.createPluginInstance
    PluginLoader.createPluginInstance = function(self, plugin, ...)
        local item = watching() and ThirdParty.owner(plugin.path and plugin.path .. "/main.lua")
        if not item then return create(self, plugin, ...) end
        suspect(item)
        local ok, re = create(self, plugin, ...)
        suspect(nil)
        return ok, re
    end
    local UIManager = require("ui/uimanager") ---@type table<string, fun(...): ...>
    for _i, key in ipairs({ "_checkTasks", "_repaint" }) do
        local step = UIManager[key]
        UIManager[key] = function(...)
            if not marker then return step(...) end
            return rethrow(xpcall(step, blame, ...))
        end
    end
end

---From the guard patch, before any other patch runs.
---@param root string ZenOS's folder
---@param settings_dir string
function M.guard(root, settings_dir)
    plugin_id = root:match("([^/]+)%.koplugin/?$")
    early(settings_dir)
    local userpatch = require("userpatch")
    local apply = userpatch.applyPatches
    userpatch.applyPatches = function(priority, ...)
        if priority ~= userpatch.late then return apply(priority, ...) end
        late()
        apply(priority, ...)
        after()
    end
end

---From ZenOS's main.lua: everything the guard has not done, as code that has already run.
---@param settings_dir string
function M.start(settings_dir)
    late_start = not early_done
    early(settings_dir)
    late()
    after()
end

---What a crash loop turned off, until a start that shows it reaches its first frame.
---@return {likely: boolean, items: ZenThirdPartyItem[]}?
function M.turnedOff()
    if not dir then return nil end
    local lines = read_lines(dir .. "/" .. M.TURNED_OFF)
    if #lines < 2 then return nil end
    local items = {}
    for i = 2, #lines do
        local kind, name = lines[i]:match("^(%a+) (.+)$")
        if kind then items[#items + 1] = { kind = kind, name = name } end
    end
    return { likely = lines[1] == "likely", items = items }
end

return M
