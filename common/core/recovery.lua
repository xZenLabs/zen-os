-- What ZenOS tells the user when start-up goes wrong (ARCHITECTURE.md > Recovery).
local _ = require("gettext")
local T = require("ffi/util").template

---@class ZenRecovery
local M = {}
-- Three: one crash can be a fluke and a second a retry of the same book; a third start that
-- never reached its first frame is a loop, and each costs the user a full restart.
M.SAFE_AFTER = 3
M.MARKER = "unfinished_boots" -- in ZenOS's settings folder
M.safe_mode = false

local marker -- its path while this start is unfinished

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

local function finish_boot()
    if not marker then return end
    os.remove(marker)
    marker = nil
end

-- Once per process, at init. The marker counts starts that ended before their first frame; it is
-- cleared on the tick after that frame, or by a clean exit or restart before it.
function M.startBoot()
    local path = require("config/preset_store").rootDir() .. "/" .. M.MARKER
    local file = io.open(path, "r")
    local count = file and tonumber(file:read("*l")) or 0
    if file then file:close() end
    file = io.open(path, "w")
    if file then
        file:write(count + 1, "\n")
        file:close()
        marker = path
    end
    local UIManager = require("ui/uimanager")
    local quit = UIManager.quit
    UIManager.quit = function(...)
        finish_boot()
        return quit(...)
    end
    UIManager:tickAfterNext(finish_boot)
    M.safe_mode = count >= M.SAFE_AFTER
    if M.safe_mode then
        notice(_("ZenOS started in safe mode because KOReader crashed while starting several times in a row. Only basic features are on. Turn off what you changed last in Zen Settings, then restart KOReader to leave safe mode."))
    end
end

return M
