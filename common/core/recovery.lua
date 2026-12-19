-- What ZenOS tells the user when start-up goes wrong (ARCHITECTURE.md > Recovery). The crash count and
-- what it turns off are in common/core/crash_marker.
local _ = require("gettext")
local T = require("ffi/util").template
local CrashMarker = require("common/core/crash_marker")

---@class ZenRecovery
local M = {}
M.safe_mode = false

-- InfoMessage is modal, so it stays above the file browser or reader shown after it.
local function notice(text)
    require("ui/uimanager"):show(require("ui/widget/infomessage"):new{ text = text })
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

-- Once per process, while main.lua loads: before any plugin starts. Finishes what the guard patch
-- started, or counts the start itself without one, and keeps the guard in the patches folder.
function M.startBoot()
    local dir = require("config/preset_store").rootDir()
    CrashMarker.start(dir)
    M.safe_mode = CrashMarker.safe_mode
    local root = require("common/core/plugin_root")
    if root then CrashMarker.installGuard(root, dir) end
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
    if CrashMarker.restarting then return end
    if M.safe_mode then
        notice(_("ZenOS started in safe mode because KOReader crashed while starting several times in a row. Only basic features are on. Turn off what you changed last in Zen Settings, then restart KOReader to leave safe mode."))
    end
    local turned = CrashMarker.turnedOff()
    if not turned then return end
    CrashMarker.shown = true
    local first = turned.items[1]
    if turned.likely and first then
        notice(T(first.kind == "plugin"
            and _("KOReader crashed while starting several times in a row. The plugin %1 was running when it crashed, so ZenOS turned it off.\nTurn it back on in Zen Settings > General > Advanced > Plugin management once it has been updated.")
            or _("KOReader crashed while starting several times in a row. The user patch %1 was running when it crashed, so ZenOS turned it off.\nTurn it back on in Zen Settings > General > Advanced > Patch management once it has been fixed."),
            label(first)))
        return
    end
    local names = {}
    for _i, item in ipairs(turned.items) do names[#names + 1] = label(item) end
    notice(T(_("KOReader kept crashing while starting, even in safe mode, so ZenOS turned off these plugins and patches. One of them is the likely cause:\n%1\nTurn them back on one at a time in Zen Settings > General > Advanced."),
        table.concat(names, "\n")))
end

return M
