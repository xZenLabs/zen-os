-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Cover-fit background image (scaled to fill, overflow cropped, centered) for the library and the Zen pages.
-- ImageWidget's scale_factor 0 is "contain", so the cover scale is computed here and ImageWidget center-crops.

local getFullRefreshMode = require("common/ui/refresh")
local Device = require("device")
local Blitbuffer = require("ffi/blitbuffer")
local logger = require("common/core/zen_logger").new("background")
local _ = require("gettext")
local Screen = Device.screen

local ok_iw, ImageWidget = pcall(require, "ui/widget/imagewidget")
if not ok_iw then ImageWidget = nil end

local ok_lfs, lfs = pcall(require, "libs/libkoreader-lfs")
if not ok_lfs then lfs = nil end

---@class ZenBackground
local M = {}

-- One composited full-screen buffer; a key change (night mode, opacity, path) frees the old one.
local _screen_buffer -- { key = string, bb = Blitbuffer }
local _path_memo -- resolved library_path for the current config; see M.invalidateLibraryPath
local _missing_recovery_handler
local _missing_recovery_pending = false
local _missing_recovery_running = false
local _missing_notice_pending = false
local _missing_work_scheduled = false

local function run_missing_background_work()
    _missing_work_scheduled = false
    if _missing_recovery_pending and type(_missing_recovery_handler) == "function" then
        _missing_recovery_running = true
        local ok, recovered = pcall(_missing_recovery_handler)
        _missing_recovery_running = false
        if ok and recovered ~= false then
            _missing_recovery_pending = false
        elseif not ok then
            logger.warn("missing library background recovery failed:", tostring(recovered))
        end
    end
    if not _missing_notice_pending then return end
    _missing_notice_pending = false
    local ok_ui, UIManager = pcall(require, "ui/uimanager")
    local ok_notification, Notification = pcall(require, "ui/widget/notification")
    if ok_ui and ok_notification and type(UIManager.show) == "function"
            and type(Notification.new) == "function" then
        local notice = Notification:new{
            text = _("Library background was disabled because the image file was not found."),
        }
        local orig_on_close_widget = notice.onCloseWidget
        function notice:onCloseWidget(...)
            local result
            if orig_on_close_widget then
                result = orig_on_close_widget(self, ...)
            end
            -- Home may finish rebuilding while this toast is on top.
            local function repaint_rebuilt_surface()
                if type(UIManager.setDirty) == "function" then
                    UIManager:setDirty("all", getFullRefreshMode())
                end
            end
            if type(UIManager.nextTick) == "function" then
                UIManager:nextTick(repaint_rebuilt_surface)
            else
                repaint_rebuilt_surface()
            end
            return result
        end
        UIManager:show(notice)
    end
end

local function schedule_missing_background_work()
    if _missing_work_scheduled or _missing_recovery_running
            or not (_missing_recovery_pending or _missing_notice_pending) then
        return
    end
    if not _missing_notice_pending and type(_missing_recovery_handler) ~= "function" then
        return
    end
    local ok_ui, UIManager = pcall(require, "ui/uimanager")
    if ok_ui and type(UIManager.nextTick) == "function" then
        _missing_work_scheduled = true
        UIManager:nextTick(run_missing_background_work)
    else
        run_missing_background_work()
    end
end

local function file_exists(path)
    if type(path) ~= "string" or path == "" then return false end
    if not lfs then return true end  -- can't check; assume present
    return lfs.attributes(path, "mode") == "file"
end

local function disable_missing_library_background(plugin, cfg, bg, path)
    bg.enabled = false
    if plugin and plugin.config == cfg and type(plugin.saveConfig) == "function" then
        pcall(plugin.saveConfig, plugin)
    else
        pcall(require("config/manager").save, cfg)
    end
    M.clearCache()
    logger.warn("disabled missing library background", path)
    _missing_recovery_pending = true
    _missing_notice_pending = true
    schedule_missing_background_work()
end

---@param handler (fun(): boolean?)?
function M.setMissingLibraryBackgroundHandler(handler)
    _missing_recovery_handler = type(handler) == "function" and handler or nil
    schedule_missing_background_work()
end

---@param path any
---@return boolean
local function is_supported_image_path(path)
    if type(path) ~= "string" then return false end
    local lower = path:lower()
    return lower:sub(-4) == ".jpg" or lower:sub(-5) == ".jpeg"
        or lower:sub(-4) == ".png"
end

M.isSupportedImagePath = is_supported_image_path

-- Native (unscaled) image dimensions, or nil on failure.
local function native_size(path)
    if not ImageWidget then return nil end
    local probe = ImageWidget:new{ file = path, scale_factor = 1, file_do_cache = false }
    local ok = pcall(function() probe:getSize() end)
    local w = ok and probe._img_w or nil
    local h = ok and probe._img_h or nil
    pcall(function() probe:free() end)
    if w and h and w > 0 and h > 0 then return w, h end
    return nil
end

-- Validate that a path can be used as a background image. Returns (true) on
-- success, or (false, reason_code) on failure. "Can be used" means: it's a
-- JPG/JPEG/PNG, the file exists, and the decoder can read its size. The caller
-- maps reason_code to a translated message.
---@param path string?
---@return boolean
---@return string?
function M.validateImage(path)
    if type(path) ~= "string" or path == "" then
        return false, "none"
    end
    if not is_supported_image_path(path) then
        return false, "unsupported"
    end
    if not file_exists(path) then
        return false, "missing"
    end
    if not ImageWidget then
        return false, "no_decoder"
    end
    local w, h = native_size(path)
    if not w or not h then
        return false, "decode_failed"
    end
    return true
end

-- Build a cover-fit ImageWidget for the given rect; the caller frees it.
local function new_widget(path, w, h)
    if not ImageWidget or w <= 0 or h <= 0 or not file_exists(path) then
        return nil
    end
    local img_w, img_h = native_size(path)
    if not img_w then return nil end

    -- Cover: scale so the image fully covers the rect (max of the two ratios).
    local scale = math.max(w / img_w, h / img_h)
    local iw = ImageWidget:new{
        file = path,
        width = w,
        height = h,
        scale_factor = scale,
        center_x_ratio = 0.5,
        center_y_ratio = 0.5,
        file_do_cache = false,
        alpha = true,
        original_in_nightmode = false,
    }
    return iw
end

-- Paint the background image filling (x, y, w, h). No-op if path empty/missing.
-- true_colors shows it as drawn in dark mode, whatever the wallpaper setting.
---@param bb ZenBlitbuffer?
---@param x number
---@param y number
---@param w number
---@param h number
---@param path string?
---@param true_colors? boolean
---@return boolean
function M.paint(bb, x, y, w, h, path, true_colors)
    if not bb or type(path) ~= "string" or path == "" then return false end
    local painted = false
    local iw
    local ok, err = pcall(function()
        iw = new_widget(path, w, h)
        if not iw then return end
        iw:paintTo(bb, x, y)
        if Screen.night_mode and (true_colors or not M.library_invert_with_dark_mode()) then
            bb:invertRect(x, y, w, h)
        end
        painted = true
    end)
    if iw then pcall(iw.free, iw) end
    if not ok then
        logger.warn("paint failed for", tostring(path), tostring(err))
    end
    return ok and painted
end

local function get_screen_buffer(path, w, h, bb_type)
    if not ImageWidget or w <= 0 or h <= 0 then
        return nil
    end
    local night_key = Screen.night_mode and "night" or "day"
    local opacity = M.library_opacity()
    local preinvert = Screen.night_mode and not M.library_invert_with_dark_mode()
    local key = string.format("%s|%d|%d|%s|%s|%d|%s", path, w, h,
        tostring(bb_type), night_key, opacity, tostring(preinvert))
    if _screen_buffer and _screen_buffer.key == key then return _screen_buffer.bb end
    if _screen_buffer then
        pcall(_screen_buffer.bb.free, _screen_buffer.bb)
        _screen_buffer = nil
    end
    if not file_exists(path) then return nil end

    local out, iw
    local ok = pcall(function()
        out = Blitbuffer.new(w, h, bb_type or Screen.bb:getType())
        out:fill(Blitbuffer.COLOR_WHITE)
        iw = new_widget(path, w, h)
        if not iw then error("no background widget") end
        iw:paintTo(out, 0, 0)
        if preinvert then
            out:invertRect(0, 0, w, h)
        end
        if opacity < 100 then
            local fade = 1 - opacity / 100
            if preinvert then
                out:darkenRect(0, 0, w, h, fade)
            else
                out:lightenRect(0, 0, w, h, fade)
            end
        end
    end)
    -- The scaled decode is only needed to composite; keep just the screen buffer.
    if iw then pcall(iw.free, iw) end
    if not ok or not out then
        if out then pcall(function() out:free() end) end
        return nil
    end
    _screen_buffer = { key = key, bb = out }
    return out
end

---@param bb ZenBlitbuffer?
---@param dst_x number
---@param dst_y number
---@param src_x number
---@param src_y number
---@param w number
---@param h number
---@param path string?
---@return boolean
function M.paintScreenRegion(bb, dst_x, dst_y, src_x, src_y, w, h, path)
    if not bb or type(path) ~= "string" or path == "" then return false end
    local sw, sh = Screen:getWidth(), Screen:getHeight()
    local src = get_screen_buffer(path, sw, sh, bb:getType())
    if not src then return false end

    local sx = math.max(0, src_x)
    local sy = math.max(0, src_y)
    local dx = dst_x + (sx - src_x)
    local dy = dst_y + (sy - src_y)
    local copy_w = math.min(w - (sx - src_x), sw - sx)
    local copy_h = math.min(h - (sy - src_y), sh - sy)
    if copy_w <= 0 or copy_h <= 0 then return false end
    bb:blitFrom(src, dx, dy, sx, sy, copy_w, copy_h)
    return true
end

---@param value any
---@return boolean
local function is_white(value)
    if not value then return false end
    local ok, same = pcall(function()
        return value == Blitbuffer.COLOR_WHITE
    end)
    return ok and same == true
end

M.isWhite = is_white

-- Above 0 while a colored Home box paints its contents: white text boxes then draw only their text.
M.fill_depth = 0

---@param widget table?
---@param max_depth? number
function M.clearWhiteBackgrounds(widget, max_depth)
    max_depth = max_depth or 12

    local function walk(w, depth)
        if type(w) ~= "table" or depth > max_depth then return end
        if is_white(w.background) and not w._zen_keep_background then
            w.background = nil
        end
        for i = 1, #w do
            walk(w[i], depth + 1)
        end
    end

    walk(widget, 0)
end

-- True when a library background image is configured. Home/standalone widget
-- tiles use this to switch their opaque fill to nil (transparent) so the
-- background painted behind the page shows through.
local function library_config(plugin)
    local cfg = plugin and plugin.config
    if type(cfg) ~= "table" then
        local ok, loaded = pcall(function()
            local ConfigManager = require("config/manager")
            return ConfigManager.get() or ConfigManager.load()
        end)
        cfg = ok and loaded or nil
    end
    return cfg, plugin
end

---@param plugin? ZenPlugin
---@return number
function M.library_opacity(plugin)
    local cfg = library_config(plugin)
    local bg = type(cfg) == "table" and cfg.library_background
    local opacity = type(bg) == "table" and tonumber(bg.opacity) or 100
    return math.max(0, math.min(100, math.floor(opacity + 0.5)))
end

---@param plugin? ZenPlugin
---@return boolean
function M.library_invert_with_dark_mode(plugin)
    local cfg = library_config(plugin)
    local bg = type(cfg) == "table" and cfg.library_background
    return type(bg) ~= "table" or bg.invert_with_dark_mode ~= false
end

-- Called app-wide from paint hooks, so the extension check and file stat are
-- memoized per config; the file is re-checked after M.invalidateLibraryPath().
---@param plugin? ZenPlugin
---@return string
function M.library_path(plugin)
    schedule_missing_background_work()
    local cfg, resolved_plugin = library_config(plugin)
    local bg = type(cfg) == "table" and cfg.library_background
    if type(bg) ~= "table" then return "" end
    local path = type(bg.path) == "string" and bg.path or ""
    local memo = _path_memo
    if memo and memo.bg == bg and memo.path == path and memo.enabled == bg.enabled then
        return memo.result
    end
    local result = ""
    if bg.enabled == true and is_supported_image_path(path) then
        if not file_exists(path) then
            disable_missing_library_background(resolved_plugin, cfg, bg, path)
            return ""
        end
        result = path
    end
    _path_memo = { bg = bg, path = path, enabled = bg.enabled, result = result }
    return result
end

-- Re-check the configured file on the next lookup (FileManager show, resume).
function M.invalidateLibraryPath()
    _path_memo = nil
end

---@return boolean
function M.library_active()
    return M.library_path() ~= ""
end

-- Fill color for a home/standalone tile: nil (transparent) when a background
-- image is active, otherwise the supplied opaque default (COLOR_WHITE).
---@param default ZenBlitbuffer
---@return ZenBlitbuffer?
function M.tile_bg(default)
    local active = M.library_active()
    if active then return nil end
    return default
end

---@param menu table?
---@param max_depth? number
function M.applyToMenu(menu, max_depth)
    if not menu or menu._zen_bg_applied then return end
    menu._zen_bg_applied = true
    max_depth = max_depth or 14

    local orig_paintTo = menu.paintTo
    function menu:paintTo(bb, x, y)
        local path = M.library_path()
        if path ~= "" then
            -- Menu:updateItems may rebuild self[1] with opaque white fills.
            M.clearWhiteBackgrounds(self[1], max_depth)
            if self.dimen then
                M.paintScreenRegion(bb, 0, 0, 0, 0,
                    self.dimen.w, self.dimen.h, path)
            else
                M.paintScreenRegion(bb, 0, 0, 0, 0,
                    Screen:getWidth(), Screen:getHeight(), path)
            end
        end
        if orig_paintTo then
            return orig_paintTo(self, bb, x, y)
        end
    end
end

-- Drop all cached widgets (call when the configured path changes).
function M.clearCache()
    _path_memo = nil
    if _screen_buffer then
        pcall(_screen_buffer.bb.free, _screen_buffer.bb)
        _screen_buffer = nil
    end
end

return M
