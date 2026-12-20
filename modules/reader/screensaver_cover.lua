-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

local function apply_screensaver_cover()
    -- When a book has no cover (or the user hasn't set a screensaver folder),
    -- KOReader falls back to "resources/koreader.png".  Replace that with the
    -- ZenOS logo so the device shows our branding instead.

    local _icons_dir = require("common/ui/icons/icon_utils").pluginDir()
    if not (_icons_dir and require("libs/libkoreader-lfs").attributes(_icons_dir .. "zen_cover.svg", "mode") == "file") then
        return
    end

    -- Patch when KOReader first shows a screensaver.
    require("common/core/on_require").whenLoaded("ui/screensaver", function()
        local icon_utils = require("common/ui/icons/icon_utils")
        local Screensaver = require("ui/screensaver")
        if Screensaver._zen_cover_patched then return end
        Screensaver._zen_cover_patched = true
        local orig_setup = Screensaver.setup

        function Screensaver:setup(event, event_message)
            orig_setup(self, event, event_message)
            if self.image_file == "resources/koreader.png" then
                -- Choose logo variant based on the background fill setting:
                -- black background → white logo; white/none → dark logo.
                local bg = G_reader_settings:readSetting("screensaver_img_background")
                if bg == "black" then
                    self.image_file = icon_utils.resolveLocalIcon(_icons_dir, "zen_cover_light")
                        or (_icons_dir .. "zen_cover_light.svg")
                else
                    self.image_file = icon_utils.resolveLocalIcon(_icons_dir, "zen_cover")
                        or (_icons_dir .. "zen_cover.svg")
                end
            end
        end
    end)
end

return { apply = apply_screensaver_cover }
