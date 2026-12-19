-- What ZenOS tells the user when start-up goes wrong (ARCHITECTURE.md > Recovery).
local _ = require("gettext")
local T = require("ffi/util").template
local ThirdParty = require("common/core/third_party")

---@class ZenRecovery
local M = {}
-- Three: one crash can be a fluke and a second a retry of the same book; a third start that
-- never reached its first frame is a loop, and each costs the user a full restart.
M.SAFE_AFTER = 3
M.MARKER = "unfinished_boots" -- in ZenOS's settings folder
M.TURNED_OFF = "crash_turned_off" -- what the loop turned off, kept until a start shows it
M.safe_mode = false

local marker -- its path while this start is unfinished
local this_count -- the number this start wrote to it
local restarting -- this start turned something off and restarts before its first frame
local shown -- this start showed the turned-off notice

-- InfoMessage is modal, so it stays above the file browser or reader shown after it.
local function notice(text)
    require("ui/uimanager"):show(require("ui/widget/infomessage"):new{ text = text })
end

local function path(name)
    return require("config/preset_store").rootDir() .. "/" .. name
end

local function read_lines(file_path)
    local lines, file = {}, io.open(file_path, "r")
    if not file then return lines end
    for line in file:lines() do lines[#lines + 1] = line end
    file:close()
    return lines
end

local function write(file_path, text)
    local file = io.open(file_path, "w")
    if not file then return false end
    file:write(text)
    file:close()
    return true
end

-- Line 2 of the marker: the third-party code running when this start crashed.
local function suspect(item)
    if marker then write(marker, this_count .. "\n" .. (item and item.kind .. " " .. item.name .. "\n" or "")) end
end

---@param ids string[]
function M.featuresFailed(ids)
    notice(T(_("These ZenOS features failed to start: %1\nThe log has the details."), table.concat(ids, ", ")))
end

---@param recovered {kept: string, restored?: boolean}
function M.configRecovered(recovered)
    notice(T(recovered.restored
        and _("ZenOS settings could not be read, so their last backup is in use. The damaged file was kept as %1")
        or _("ZenOS settings could not be read and were reset. The old file was kept as %1"), recovered.kept))
end

local function finish_boot()
    if not marker then return end
    os.remove(marker)
    marker = nil
    if shown then os.remove(path(M.TURNED_OFF)) end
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

-- Names the third-party code a start is in when it dies: each plugin's init, and a Lua error out of
-- the UI loop's tasks or paint. Only on the start that would make the loop. The loop looks both up on
-- every pass, so they also catch a start in a book, which loads plugins inside a running pass.
local function watch(PluginLoader, UIManager)
    local create = PluginLoader.createPluginInstance
    PluginLoader.createPluginInstance = function(self, plugin, ...)
        local item = marker and ThirdParty.owner(plugin.path and plugin.path .. "/main.lua")
        if not item then return create(self, plugin, ...) end
        suspect(item)
        local ok, re = create(self, plugin, ...)
        suspect(nil)
        return ok, re
    end
    for _i, key in ipairs({ "_checkTasks", "_repaint" }) do
        local step = UIManager[key]
        UIManager[key] = function(...)
            if not marker then return step(...) end
            return rethrow(xpcall(step, blame, ...))
        end
    end
end

-- Turns items off for good. Their patches and plugin files have already run in this process, so
-- their plugins do not start and KOReader restarts without running tasks or painting, which a patch
-- may hook: in place of the UI loop, or on its next pass for a start in a book, which is inside one.
local function turn_off(items, likely, PluginLoader, UIManager)
    local done = ThirdParty.turnOff(items)
    if #done == 0 then return false end
    local lines = { likely and "likely" or "any" }
    local skip = {}
    for _i, item in ipairs(done) do
        lines[#lines + 1] = item.kind .. " " .. item.name
        if item.kind == "plugin" then skip[item.name] = true end
    end
    write(path(M.TURNED_OFF), table.concat(lines, "\n") .. "\n")
    local create = PluginLoader.createPluginInstance
    PluginLoader.createPluginInstance = function(self, plugin, ...)
        if skip[plugin.name] then return nil, "turned off after a crash loop" end
        return create(self, plugin, ...)
    end
    UIManager.run = function(self) return self:quit(85) end
    UIManager._checkTasks = function(self) self:quit(85) end -- no window left: the pass ends the loop
    UIManager._repaint = function() end
    restarting = true
    return true
end

-- Once per process, at plugin load: before any plugin starts. The marker counts starts that ended
-- before their first frame; it is cleared on the tick after that frame, or by a clean exit or restart
-- before it. From the third crash in a row, third-party code named on line 2 is turned off; without
-- one, ZenOS starts in safe mode, and if that start crashes too, all third-party code is turned off.
function M.startBoot()
    local file_path = path(M.MARKER)
    local lines = read_lines(file_path)
    local count = tonumber(lines[1]) or 0
    local kind, name = (lines[2] or ""):match("^(%a+) (.+)$")
    this_count = count + 1
    if write(file_path, this_count .. "\n") then marker = file_path end
    local UIManager = require("ui/uimanager")
    local PluginLoader = require("pluginloader")
    local quit = UIManager.quit
    UIManager.quit = function(...)
        finish_boot()
        return quit(...)
    end
    UIManager:tickAfterNext(finish_boot)
    if count >= M.SAFE_AFTER - 1 then watch(PluginLoader, UIManager) end
    if count < M.SAFE_AFTER then return end
    if kind == "plugin" or kind == "patch" then
        -- Already off when its own start crashed before the restart: nothing left to do.
        turn_off({ { kind = kind, name = name } }, true, PluginLoader, UIManager)
        return
    end
    M.safe_mode = true
    if count > M.SAFE_AFTER then turn_off(ThirdParty.enabled(), false, PluginLoader, UIManager) end
end

local function label(item)
    if item.kind == "plugin" then
        for _i, plugin in ipairs(require("pluginloader").disabled_plugins or {}) do
            if plugin.name == item.name and plugin.fullname then return plugin.fullname end
        end
    end
    return item.name
end

-- The first instance's init: after i18n, and not on a start that restarts.
function M.notify()
    if restarting then return end
    if M.safe_mode then
        notice(_("ZenOS started in safe mode because KOReader crashed while starting several times in a row. Only basic features are on. Turn off what you changed last in Zen Settings, then restart KOReader to leave safe mode."))
    end
    local lines = read_lines(path(M.TURNED_OFF))
    if #lines < 2 then return end
    shown = true
    local items = {}
    for i = 2, #lines do
        local kind, name = lines[i]:match("^(%a+) (.+)$")
        if kind then items[#items + 1] = { kind = kind, name = name } end
    end
    if lines[1] == "likely" and items[1] then
        notice(T(items[1].kind == "plugin"
            and _("KOReader crashed while starting several times in a row. The plugin %1 was running when it crashed, so ZenOS turned it off.\nTurn it back on in Zen Settings > General > Advanced > Plugin management once it has been updated.")
            or _("KOReader crashed while starting several times in a row. The user patch %1 was running when it crashed, so ZenOS turned it off.\nTurn it back on in Zen Settings > General > Advanced > Patch management once it has been fixed."),
            label(items[1])))
        return
    end
    local names = {}
    for _i, item in ipairs(items) do names[#names + 1] = label(item) end
    notice(T(_("KOReader kept crashing while starting, even in safe mode, so ZenOS turned off these plugins and patches. One of them is the likely cause:\n%1\nTurn them back on one at a time in Zen Settings > General > Advanced."),
        table.concat(names, "\n")))
end

return M
