-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- What shows behind the PIN keypad.
local M = {}

-- The custom keypad background; nil shows the sleep screen's image.
function M.customImage(cfg)
    local path = cfg.image
    if cfg.custom_image and type(path) == "string" and path ~= "" and require("libs/libkoreader-lfs").attributes(path, "mode") == "file" then
        return path
    end
end

-- The image KOReader would sleep with now, for startup: painted as Screensaver:show() does.
local IMAGE_MODES = { cover = true, document_cover = true, random_image = true }
local function paint_sleep_image(bb, w, h)
    if not IMAGE_MODES[G_reader_settings:readSetting("screensaver_type")] then return false end
    local Screensaver = require("ui/screensaver")
    if Screensaver.screensaver_widget or require("device").screen_saver_mode then return false end
    Screensaver:setup()
    local image, file = Screensaver.image, Screensaver.image_file
    if image or file then
        if Screensaver.screensaver_background == "black" then bb:fill(require("ffi/blitbuffer").COLOR_BLACK) end
        local widget = require("ui/widget/imagewidget"):new{
            image = image, image_disposable = image ~= nil,
            file = not image and file or nil, file_do_cache = false, alpha = true,
            width = w, height = h,
            scale_factor = G_reader_settings:isFalse("screensaver_stretch_images") and 0 or nil,
            stretch_limit_percentage = G_reader_settings:readSetting("screensaver_stretch_limit_percentage"),
        }
        widget:paintTo(bb, 0, 0)
        widget:free()
    end
    Screensaver:cleanup()
    return image ~= nil or file ~= nil
end

-- A full-screen buffer behind the keypad, or false for a plain page.
function M.render(picture, w, h, bb_type)
    local Blitbuffer = require("ffi/blitbuffer")
    local bb = Blitbuffer.new(w, h, bb_type)
    bb:fill(Blitbuffer.COLOR_WHITE)
    local ok, painted
    if picture then ok, painted = true, require("common/ui/background").paint(bb, 0, 0, w, h, picture, true)
    else ok, painted = pcall(paint_sleep_image, bb, w, h) end
    if ok and painted then return bb end
    if not ok then require("common/core/zen_logger").new("pin").warn("sleep image failed:", painted) end
    bb:free()
    return false
end

return M
