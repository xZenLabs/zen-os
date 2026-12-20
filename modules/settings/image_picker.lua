-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Picks a full-screen background image (Wallpaper, PIN keypad) and says why one cannot be used.
local _ = require("gettext")

---@class ZenImagePicker
local M = {}

local function error_text(code)
    if code == "missing" then
        return _("Background image file not found.")
    elseif code == "no_decoder" then
        return _("Image support is unavailable on this device.")
    elseif code == "unsupported" or code == "decode_failed" then
        return _("Background image could not be loaded. It may be corrupt or unsupported.")
    end
    return _("No background image selected.")
end

-- True for a usable image; otherwise shows the reason.
---@param path string?
---@return boolean
function M.check(path)
    local ok, reason = require("common/ui/background").validateImage(path)
    if not ok then
        require("ui/uimanager"):show(require("ui/widget/infomessage"):new{ text = error_text(reason) })
    end
    return ok
end

-- Opens in the current image's folder, or home_dir without one.
---@param path string
---@param home_dir string
---@param on_pick fun(path: string)
function M.show(path, home_dir, on_pick)
    local dir = path ~= "" and require("util").splitFilePathName(path) or ""
    require("ui/uimanager"):show(require("modules/settings/utils").newImagePathChooser{
        select_file = true,
        select_directory = false,
        show_files = true,
        path = dir ~= "" and dir or home_dir,
        goHome = function(chooser)
            chooser:changeToPath(home_dir)
            return true
        end,
        onConfirm = function(file_path)
            if M.check(file_path) then on_pick(file_path) end
        end,
    })
end

---@param path string
---@return string
function M.name(path)
    local name = select(2, require("util").splitFilePathName(path))
    return _("Image: ") .. (name ~= "" and name or path)
end

return M
