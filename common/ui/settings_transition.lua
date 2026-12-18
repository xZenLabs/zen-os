local State = require("common/core/state")
local M = {}

function M.close()
    if not State.settings_page then return false end
    local ok, settings_page = pcall(require, "modules/settings/page")
    if not (ok and type(settings_page.closeActive) == "function") then return false end
    settings_page.closeActive()
    return true
end

return M
