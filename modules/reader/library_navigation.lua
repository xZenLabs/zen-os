---@param plugin ZenPlugin
local function apply_library_navigation(plugin)
    local ReaderUI = require("apps/reader/readerui")
    if ReaderUI._zen_library_navigation_patched then return end

    local original_onHome = ReaderUI.onHome

    function ReaderUI:onHome(...)
        if self.document then
            return require("common/reader/library_navigation").showFromReader(self, plugin)
        end
        return original_onHome(self, ...)
    end

    ReaderUI._zen_library_navigation_patched = true
end

return { apply = apply_library_navigation }
