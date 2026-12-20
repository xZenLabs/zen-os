-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

---@class ZenReaderStatusBar
local M = {}

-- (name, size) -> face or false; Font doesn't cache failed loads, which would retry and log every paint.
local faces, face_count = {}, 0

---@param cfg? ZenConfig.ReaderTopStatusBar
---@return table?
function M.getHeaderFace(cfg)
    local Font = require("ui/font")
    local footer_settings = G_reader_settings:readSetting("footer")
    local face_cfg = type(cfg) == "table" and cfg.font_face or "default"
    local font_name = face_cfg == "default"
        and ((footer_settings and footer_settings.text_font_face) or "NotoSans-Regular.ttf")
        or face_cfg
    local font_size = type(cfg) == "table" and cfg.font_size or 14
    local key = font_name .. "\0" .. font_size
    local face = faces[key]
    if face == nil then
        if face_count >= 16 then faces, face_count = {}, 0 end
        face = Font:getFace(require("common/ui/fonts/library_font_path").localize(font_name), font_size) or false
        faces[key], face_count = face, face_count + 1
    end
    return face or Font:getFace("cfont", font_size)
end

-- Header band height; pin icons may be taller than the text line.
---@param cfg? ZenConfig.ReaderTopStatusBar
---@param has_pin? boolean
---@return number
function M.getHeaderHeight(cfg, has_pin)
    local Size = require("ui/size")
    local text = require("ui/widget/textwidget"):new{ text = "", face = M.getHeaderFace(cfg), padding = 0 }
    local height = text:getSize().h
    text:free()
    if has_pin then
        height = math.max(height, require("device").screen:scaleBySize((type(cfg) == "table" and cfg.font_size or 14) + 2))
    end
    height = height + Size.padding.small
    if type(cfg) == "table" and cfg.show_bottom_border == true then height = height + Size.line.medium end
    return height
end

---@return table
function M.getFooterForSettings()
    local ReaderUI = require("apps/reader/readerui")
    local reader = ReaderUI.instance
    if reader and reader.view and reader.view.footer then return reader.view.footer end

    local ReaderFooter = require("apps/reader/modules/readerfooter")
    local util = require("util")
    local settings = util.tableDeepCopy(ReaderFooter.default_settings)
    for key, value in pairs(G_reader_settings:readSetting("footer") or {}) do
        settings[key] = value
    end
    local function save(self) G_reader_settings:saveSetting("footer", self.settings) end
    local function noop() end
    -- Reuse the native menus without document layout, painting, or refresh timers.
    local footer = setmetatable({
        settings = settings,
        ui = {
            document = { info = { has_pages = true } },
            bookinfo = require("apps/filemanager/filemanagerbookinfo"),
        },
        view = {},
        footer_text = { height = 0 },
        progress_bar = { updateStyle = noop },
        percent_finished = 0,
        mode = G_reader_settings:readSetting("reader_footer_mode") or 1,
        custom_text = G_reader_settings:readSetting("reader_footer_custom_text") or "KOReader",
        custom_text_repetitions = tonumber(G_reader_settings:readSetting("reader_footer_custom_text_repetitions")) or 1,
        refreshFooter = save,
        onUpdateFooter = save,
        updateFooterFont = noop,
        updateFooterTextGenerator = function() return true end,
        rescheduleFooterAutoRefreshIfNeeded = save,
        setTocMarkers = noop,
        getHeight = function() return 0 end,
        applyFooterMode = function(self, mode)
            self.mode = mode or self.mode
            self.view.footer_visible = self.mode ~= self.mode_list.off
        end,
        onToggleChapterProgressBar = function(self)
            self.settings.chapter_progress_bar = not self.settings.chapter_progress_bar
            save(self)
        end,
    }, { __index = ReaderFooter })
    footer:set_mode_index()
    local Device = require("device")
    local capabilities = {
        battery = "hasBattery", frontlight = "hasFrontlight",
        frontlight_warmth = "hasNaturalLight", wifi_status = "hasFastWifiStatusQuery",
    }
    for i = #footer.mode_index, 1, -1 do
        local capability = capabilities[footer.mode_index[i]]
        if capability and not Device[capability](Device) then
            table.remove(footer.mode_index, i)
        end
    end
    footer.mode_nb = #footer.mode_index + 1
    footer.mode_list = {}
    for i = 0, #footer.mode_index do footer.mode_list[footer.mode_index[i]] = i end
    footer:set_has_no_mode()
    footer.reclaim_height = settings.reclaim_height
    footer:applyFooterMode()
    footer.preset_obj = {
        presets = G_reader_settings:readSetting("footer_presets") or {},
        dispatcher_name = "load_footer_preset",
        buildPreset = function() return footer:buildPreset() end,
        loadPreset = function(preset) footer:loadPreset(preset) end,
    }
    save(footer)
    return footer
end

local TOP_TAP_HIDDEN = "zen_top_bar_tap_hidden"

-- Which bar(s) a status bar tap hides: "bottom", "top" or "both"; false when lock_tap is on.
---@param plugin? ZenPlugin
---@param footer? table
---@return "bottom"|"top"|"both"|false
function M.getTapHide(plugin, footer)
    if footer and footer.settings and footer.settings.lock_tap then return false end
    local fcfg = plugin and plugin.config and plugin.config.reader_footer
    return type(fcfg) == "table" and fcfg.tap_hide or "both"
end

---@param plugin? ZenPlugin
---@param footer? table
---@return boolean
function M.isTopBarTapHidden(plugin, footer)
    return M.getTapHide(plugin, footer) == "top" and G_reader_settings:isTrue(TOP_TAP_HIDDEN)
end

function M.resetTopBarTapHidden()
    G_reader_settings:delSetting(TOP_TAP_HIDDEN)
end

---@param view table
---@param cfg? ZenConfig.ReaderTopStatusBar
function M.toggleTopBar(view, cfg)
    G_reader_settings:flipNilOrFalse(TOP_TAP_HIDDEN)
    local dimen = view._zen_header_dimen
    if not dimen then -- Hidden since open: refresh the header band, not the whole screen.
        dimen = require("ui/geometry"):new{
            x = 0, y = 0, w = require("device").screen:getWidth(),
            h = M.getHeaderHeight(cfg, true),
        }
    end
    require("ui/uimanager"):setDirty(view.dialog, "ui", dimen)
end

-- Off <-> on regardless of all_at_once (stock tap cycles items when it's off).
---@param footer table
---@return boolean?
function M.toggleFooter(footer)
    local off = footer.mode_list.off
    if footer.mode == off then
        if not footer._zen_tap_mode then return footer:onToggleFooterMode() end
        footer.mode = footer._zen_tap_mode
    else
        footer._zen_tap_mode = footer.mode
        footer.mode = off
    end
    footer:applyFooterMode()
    G_reader_settings:saveSetting("reader_footer_mode", footer.mode)
    footer:onUpdateFooter(true)
    footer:rescheduleFooterAutoRefreshIfNeeded()
    return true
end

---@param plugin? ZenPlugin
---@return boolean
function M.isMarginAlignmentEnabled(plugin)
    local features = plugin and plugin.config and plugin.config.features
    return features and features.reader_status_bar_margins == true or false
end

---@generic N: number?
---@param document? table
---@param fallback N
---@param plugin? ZenPlugin
---@return number|N
---@return number|N
function M.getHorizontalMargins(document, fallback, plugin)
    if not M.isMarginAlignmentEnabled(plugin) then return fallback, fallback end
    if document and type(document.getPageMargins) == "function" then
        local margins = document:getPageMargins()
        return margins.left, margins.right
    end
    local margins = document and document.configurable and document.configurable.h_page_margins
    if not margins then return fallback, fallback end
    local Screen = require("device").screen
    return Screen:scaleBySize(margins[1]), Screen:scaleBySize(margins[2])
end

---@param settings? table
---@param reader? table
---@return boolean
function M.disableKoreaderAltStatusBar(settings, reader)
    settings = settings or rawget(_G, "G_reader_settings")
    if settings and type(settings.saveSetting) == "function" then
        -- Forced off, not a default the user set.
        require("common/reader/default_sync").quietly(settings.saveSetting, settings, "copt_status_line", 1)
        settings:saveSetting("alt_status_bar", false)
    end

    if reader == nil then
        local ok_reader, ReaderUI = pcall(require, "apps/reader/readerui")
        reader = ok_reader and ReaderUI and ReaderUI.instance
    end
    local configurable = reader and reader.document and reader.document.configurable
    if not (reader and reader.rolling and configurable) then return false end

    configurable.status_line = 1
    if type(reader.handleEvent) == "function" then
        local Event = require("ui/event")
        reader:handleEvent(Event:new("SetStatusLine", 1))
    elseif type(reader.rolling.onSetStatusLine) == "function" then
        reader.rolling:onSetStatusLine(1)
    end
    return true
end

return M
