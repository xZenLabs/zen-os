-- Reconcile night mode after a crash. On HW-invert devices (e.g. Kindle) the
-- framebuffer EPDC inversion flag persists at the OS level across restarts,
-- but G_reader_settings.night_mode is only flushed on a clean exit. A crash
-- leaves the real HW flag and the saved setting out of sync, so the screen
-- can be dark while the toggle reads unchecked (or vice versa) with no way to
-- recover. Treat the saved setting as the source of truth and re-write the HW
-- flag to match.
local function apply_night_mode_reconcile()
    local Device = require("device")
    if Device.canHWInvert and Device:canHWInvert() then
        local Screen = Device.screen
        if type(Screen.getHWNightmode) == "function"
            and type(Screen.setHWNightmode) == "function" then
            local want = G_reader_settings:isTrue("night_mode")
            local ok_hw, hw = pcall(Screen.getHWNightmode, Screen)
            if ok_hw and hw ~= want then
                Screen.night_mode = want
                pcall(Screen.setHWNightmode, Screen, want)
                require("ui/uimanager"):setDirty("all", require("common/ui/refresh")())
            end
        end
    end
end

return { apply = apply_night_mode_reconcile }
