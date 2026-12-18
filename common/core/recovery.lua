-- What ZenOS tells the user when start-up goes wrong (ARCHITECTURE.md > Recovery).
local _ = require("gettext")
local T = require("ffi/util").template

local M = {}

-- InfoMessage is modal, so it stays above the file browser or reader shown after it.
local function notice(text)
    require("ui/uimanager"):show(require("ui/widget/infomessage"):new{ text = text })
end

function M.featuresFailed(ids)
    notice(T(_("These ZenOS features failed to start: %1\nThe log has the details."), table.concat(ids, ", ")))
end

function M.configRecovered(recovered)
    notice(T(recovered.restored
        and _("ZenOS settings could not be read, so their last backup is in use. The damaged file was kept as %1")
        or _("ZenOS settings could not be read and were reset. The old file was kept as %1"), recovered.kept))
end

return M
