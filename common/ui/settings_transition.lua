local OptionalProvider = require("common/core/optional_provider")
local State = require("common/core/state")
local M = {}

function M.close()
    if not State.settings_page then return false end
    OptionalProvider.get("settings_page").closeActive()
    return true
end

return M
