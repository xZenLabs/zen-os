-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- What ZenOS tells the user when start-up goes wrong (ARCHITECTURE.md > Recovery). The crash count and
-- what it turns off are in common/core/crash_marker.
local _ = require("gettext")
local T = require("ffi/util").template
local CrashMarker = require("common/core/crash_marker")

---@class ZenRecovery
local M = {}
M.safe_mode = false

-- A ConfirmBox with only an OK button. It is modal, so it stays above the file browser or reader
-- shown after it.
local function notice(text)
    require("ui/uimanager"):show(require("ui/widget/confirmbox"):new{
        text = text,
        icon = "notice-warning",
        no_ok_button = true,
        cancel_text = _("OK"),
    })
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

-- The file name, as the user sees it in the plugins or patches folder.
local function label(item)
    return item.kind == "plugin" and item.name .. ".koplugin" or item.name
end

-- The first instance's init: after i18n, and not on a start that restarts.
function M.notify()
    if CrashMarker.restarting then return end
    if M.safe_mode then
        notice(_("ZenOS is in safe mode.\n\nOnly basic features are enabled.\n\nTurn off what you last changed in Zen Settings and restart to exit safe mode."))
    end
    local turned = CrashMarker.turnedOff()
    if not turned then return end
    CrashMarker.shown = true
    local items = turned.items
    if #items == 0 then return end
    -- One culprit by name; several under a heading per kind.
    local list = { _("Culprit:") .. "\n" .. label(items[1]) }
    if #items > 1 then
        list = {}
        for _i, kind in ipairs({ { "patch", _("Patches:") }, { "plugin", _("Plugins:") } }) do
            local group = { kind[2] }
            for _j, item in ipairs(items) do
                if item.kind == kind[1] then group[#group + 1] = label(item) end
            end
            if #group > 1 then list[#list + 1] = table.concat(group, "\n") end
        end
    end
    notice(T(_("KOReader crashed multiple times.\n\n%1\n\nDisabled until manually re-enabled."),
        table.concat(list, "\n\n")))
end

return M
