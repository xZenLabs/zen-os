-- Home page commands.
local H = require("zen_test_commands/helpers")
local UIManager = require("ui/uimanager")
local state_field = require("zen_state")
local activate_home_target, home_state, unknown = H.activate_home_target, H.home_state, H.unknown

return {
    home_state = function(params)
        return { ok = true, home = home_state() }
    end,
    activate_home_target = function(params)
        if type(params.key) ~= "string" then return unknown() end
        local activated, err = activate_home_target(params.key, params.action)
        return { ok = activated == true, activated = activated == true, error = err }
    end,
    race_home_to_books = function(params)
        local open_tab = state_field("navbar_open_tab")
        if type(open_tab) ~= "function" or open_tab("home") ~= true then
            return { ok = false, error = "Home tab unavailable" }
        end
        UIManager:scheduleIn(0.05, function() open_tab("books") end)
        return { ok = true }
    end,
}
