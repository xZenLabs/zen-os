-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Built-in sleep screen presets shipped with ZenOS.
-- icons_dir is resolved at runtime so paths work on any device.

---@param icons_dir string ending with /
---@return table[]
local function get(icons_dir)
    local icon_utils = require("common/ui/icons/icon_utils")
    local zen_cover_svg = icon_utils.resolveLocalIcon(icons_dir, "zen_cover")
        or (icons_dir .. "zen_cover.svg")
    local zen_cover_light_svg = icon_utils.resolveLocalIcon(icons_dir, "zen_cover_light")
        or (icons_dir .. "zen_cover_light.svg")
    return {
        {
            name = "Book cover - Black Fill",
            builtin = true,
            screensaver_type = "cover",
            screensaver_img_background = "black",
            screensaver_show_message = false,
            screensaver_stretch_images = false,
            screensaver_stretch_limit_percentage = 8,
        },
        {
            name = "Zen - White",
            builtin = true,
            screensaver_type = "document_cover",
            screensaver_document_cover = zen_cover_svg,
            screensaver_img_background = "white",
            screensaver_show_message = false,
            screensaver_stretch_images = false,
            screensaver_stretch_limit_percentage = 8,
        },
        {
            name = "Zen - Transparent",
            builtin = true,
            screensaver_type = "document_cover",
            screensaver_document_cover = zen_cover_svg,
            screensaver_img_background = "none",
            screensaver_show_message = false,
            screensaver_stretch_images = false,
            screensaver_stretch_limit_percentage = 8,
        },
        {
        name = "Zen - Black",
            builtin = true,
            screensaver_type = "document_cover",
            screensaver_document_cover = zen_cover_light_svg,
            screensaver_img_background = "black",
            screensaver_show_message = false,
            screensaver_stretch_images = false,
            screensaver_stretch_limit_percentage = 8,
        },
    }
end

---@class ZenScreensaverPresets
return { get = get }
