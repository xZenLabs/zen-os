-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

local Features = require("common/core/features")
local UIManager = require("ui/uimanager")
local getFullRefreshMode = require("common/ui/refresh")
local cre_inverts_colors = (require("version"):getNormalizedCurrentVersion() or 0) >= 202607000000

---@class ZenReaderThemes
local M = {}

M.BUILTIN_THEMES = {
    dark_warm_gray = {
        text = "#dcdccc",
        background = "#1f1f1f",
    },
    dark_graphite = {
        text = "#d0d0d0",
        background = "#252525",
    },
    light_sepia = {
        text = "#000000",
        background = "#f3ead2",
    },
    light_tan = {
        text = "#473b2d",
        background = "#e8dcc5",
    },
    sepia = {
        text = "#000000",
        background = "#f5e6c8",
    },
    darker_sepia = {
        text = "#2e2014",
        background = "#e6cea9",
    },
    old_book = {
        text = "#2e1800",
        background = "#edd9b0",
    },
    sage = {
        text = "#1a2e1a",
        background = "#eaf0e8",
    },
    fern = {
        text = "#0f2a14",
        background = "#dff0e0",
    },
    arctic = {
        text = "#0d1b2a",
        background = "#e8f0f8",
    },
    midnight = {
        text = "#e2e8f0",
        background = "#121c33",
    },
    nord = {
        text = "#d8dee9",
        background = "#2e3440",
    },
    amber_night = {
        text = "#fad08a",
        background = "#14100a",
    },
    sepia_night = {
        text = "#c8a070",
        background = "#1a0e00",
    },
    dark_moss = {
        text = "#90c090",
        background = "#0a1a0a",
    },
    dark_sky = {
        text = "#7aaad4",
        background = "#0a1428",
    },
    velvet = {
        text = "#f9d592",
        background = "#532653",
    },
}

-- Ordered builtin themes with display names; built lazily so gettext is installed.
---@return { key: string, text: string }[]
function M.builtinList()
    local _ = require("gettext")
    return {
        { key = "default", text = _("Default") },
        { key = "dark_warm_gray", text = _("Dark warm gray") },
        { key = "dark_graphite", text = _("Dark graphite") },
        { key = "light_sepia", text = _("Light sepia") },
        { key = "light_tan", text = _("Light tan") },
        { key = "sepia", text = _("Sepia") },
        { key = "darker_sepia", text = _("Darker Sepia") },
        { key = "old_book", text = _("Old Book") },
        { key = "sage", text = _("Sage") },
        { key = "fern", text = _("Fern") },
        { key = "arctic", text = _("Arctic") },
        { key = "midnight", text = _("Midnight") },
        { key = "nord", text = _("Nord") },
        { key = "amber_night", text = _("Amber Night") },
        { key = "sepia_night", text = _("Sepia Night") },
        { key = "dark_moss", text = _("Dark Moss") },
        { key = "dark_sky", text = _("Dark Sky") },
        { key = "velvet", text = _("Velvet") },
    }
end

local CSS_START = "/* zen_ui_reader_themes:start */"
local CSS_END = "/* zen_ui_reader_themes:end */"
local function is_enabled(plugin)
    return Features.enabled(plugin, "reader_themes")
end

local function is_dark_mode()
    if not (G_reader_settings and type(G_reader_settings.isTrue) == "function") then
        return false
    end
    return G_reader_settings:isTrue("night_mode") == true
end

local function normalize_color(value)
    if type(value) ~= "string" then return nil end
    value = value:lower()
    if value:match("^#%x%x%x$") then
        local r, g, b = value:sub(2, 2), value:sub(3, 3), value:sub(4, 4)
        return "#" .. r .. r .. g .. g .. b .. b
    end
    return value:match("^#%x%x%x%x%x%x$") and value or nil
end

local function color_to_hsv(value)
    local color = normalize_color(value)
    if not color then return end
    local r = tonumber(color:sub(2, 3), 16) / 255
    local g = tonumber(color:sub(4, 5), 16) / 255
    local b = tonumber(color:sub(6, 7), 16) / 255
    local max = math.max(r, g, b)
    local min = math.min(r, g, b)
    local delta = max - min
    local hue = 0
    if delta > 0 then
        if max == r then
            hue = 60 * (((g - b) / delta) % 6)
        elseif max == g then
            hue = 60 * (((b - r) / delta) + 2)
        else
            hue = 60 * (((r - g) / delta) + 4)
        end
    end
    return hue, max == 0 and 0 or delta / max, max
end

local function valid_color(value)
    return normalize_color(value) ~= nil
end

local function display_color(value, document)
    local color = normalize_color(value)
    if not color or not is_dark_mode() then return color end
    -- Recent CRe already pre-inverts non-gray CSS colors in color rendering.
    if cre_inverts_colors and document and document.render_color and document._nightmode_images
            and (color:sub(2, 3) ~= color:sub(4, 5) or color:sub(2, 3) ~= color:sub(6, 7)) then
        return color
    end
    return string.format("#%06x", 0xffffff - tonumber(color:sub(2), 16))
end

local function blitbuffer_color(value)
    local color = display_color(value)
    if not color then return nil end
    local r = tonumber(color:sub(2, 3), 16)
    local g = tonumber(color:sub(4, 5), 16)
    local b = tonumber(color:sub(6, 7), 16)
    return require("ffi/blitbuffer").ColorRGB32(r, g, b, 0xFF)
end

local function preview_blitbuffer_color(value)
    local color = normalize_color(value)
    if not color then return nil end
    local r = tonumber(color:sub(2, 3), 16)
    local g = tonumber(color:sub(4, 5), 16)
    local b = tonumber(color:sub(6, 7), 16)
    return require("ffi/blitbuffer").ColorRGB32(r, g, b, 0xFF)
end

local function theme_for(plugin, dark_mode)
    if not is_enabled(plugin) then return nil end
    local config = plugin and plugin.config
    local themes = config and config.reader_themes
    if dark_mode == nil then dark_mode = is_dark_mode() end
    local fallback = dark_mode and "dark_warm_gray" or "default"
    local key = type(themes) == "table" and themes[dark_mode and "dark_mode" or "light_mode"]
    key = key or fallback
    if M.BUILTIN_THEMES[key] then return M.BUILTIN_THEMES[key] end
    local custom = type(themes) == "table" and themes.custom
    local theme = type(custom) == "table" and custom[key]
    if not (type(theme) == "table" and valid_color(theme.text) and valid_color(theme.background)) then
        return nil
    end
    return theme
end

local function without_zen_css(css)
    if type(css) ~= "string" then return "" end
    local start = css:find(CSS_START, 1, true)
    return start and css:sub(1, start - 1) or css
end

---@param plugin? ZenPlugin
---@param css? string
---@param document? table
---@return string
function M.appendCss(plugin, css, document)
    local base = without_zen_css(css)
    if not is_enabled(plugin) then return base end

    local theme = theme_for(plugin)
    if not theme then return base end
    local background = display_color(theme.background, document)
    local text = display_color(theme.text, document)
    return base .. "\n" .. CSS_START .. "\n"
        .. "html, body { background-color: " .. background .. " !important; }\n"
        .. "body, body * { color: " .. text .. " !important; }\n"
        .. CSS_END
end

---@param reader table
---@param plugin? ZenPlugin
---@return boolean
function M.applyBackground(reader, plugin)
    local document = reader and reader.document
    if not (document and type(document.setBackgroundColor) == "function") then return false end

    local theme = theme_for(plugin)
    if theme then
        document:setBackgroundColor(tonumber(display_color(theme.background):sub(2), 16))
    elseif G_reader_settings and type(G_reader_settings.has) == "function"
        and G_reader_settings:has("cre_background_color") then
        document:setBackgroundColor(G_reader_settings:readSetting("cre_background_color"))
    else
        document:setBackgroundColor(nil)
    end
    return true
end

---@param plugin? ZenPlugin
---@return ZenBlitbuffer?
function M.getTextColor(plugin)
    local theme = theme_for(plugin)
    return theme and blitbuffer_color(theme.text) or nil
end

---@param plugin? ZenPlugin
---@return ZenBlitbuffer?
function M.getBackgroundColor(plugin)
    local theme = theme_for(plugin)
    return theme and blitbuffer_color(theme.background) or nil
end

---@param plugin? ZenPlugin
---@param key string
---@param theme_override? table
---@return ZenBlitbuffer?
---@return ZenBlitbuffer?
function M.getPreviewColors(plugin, key, theme_override)
    local theme = theme_override
    if not theme and key == "default" then
        -- Default reader styling is document-dependent; show a neutral black-on-white sample.
        theme = { text = "#000000", background = "#ffffff" }
    elseif not theme then
        theme = M.BUILTIN_THEMES[key]
        if not theme then
            local themes = plugin and plugin.config and plugin.config.reader_themes
            local custom = type(themes) == "table" and themes.custom
            theme = type(custom) == "table" and custom[key]
        end
    end
    if not (type(theme) == "table" and valid_color(theme.text) and valid_color(theme.background)) then
        return nil, nil
    end
    return preview_blitbuffer_color(theme.text), preview_blitbuffer_color(theme.background)
end

---@param reader table
---@param plugin? ZenPlugin
---@return boolean
function M.applyFont(reader, plugin)
    local document = reader and reader.document
    if not (document and type(document.setFontFace) == "function") then return false end
    local theme = theme_for(plugin)
    local face = theme and theme.font_face
    if type(face) ~= "string" or face == "default" then return false end
    if reader.font and type(reader.handleEvent) == "function" then
        reader:handleEvent(require("ui/event"):new("SetFont", face))
    else
        document:setFontFace(face)
    end
    return true
end

---@param plugin? ZenPlugin
---@return table
function M.capture(plugin)
    local util = require("util")
    local source = { config = { features = { reader_themes = true },
        reader_themes = plugin and plugin.config and plugin.config.reader_themes } }
    return {
        enabled = is_enabled(plugin),
        light_mode = util.tableDeepCopy(theme_for(source, false) or {}),
        dark_mode = util.tableDeepCopy(theme_for(source, true) or {}),
    }
end

---@param plugin ZenPlugin
function M.saveConfig(plugin)
    local PresetStore = require("config/preset_store")
    local store = PresetStore.loadStore("reader")
    store.reader_themes = plugin.config.reader_themes
    PresetStore.saveStore("reader", store)
    plugin:saveConfig()
end

---@param plugin ZenPlugin
---@param snapshot table
---@return boolean
function M.restore(plugin, snapshot)
    local util = require("util")
    local themes = plugin.config.reader_themes
    themes.custom = themes.custom or {}
    plugin.config.features.reader_themes = snapshot.enabled == true
    for _i, mode in ipairs({ "light_mode", "dark_mode" }) do
        local theme = snapshot[mode]
        if type(theme) == "table" then
            local selected = "default"
            if valid_color(theme.text) and valid_color(theme.background) then
                selected = nil
                for _j, choices in ipairs({ M.BUILTIN_THEMES, themes.custom }) do
                    for key, candidate in pairs(choices) do
                        if util.tableEquals(theme, candidate) then selected = key; break end
                    end
                    if selected then break end
                end
                if not selected then
                    local number = 1
                    while themes.custom["custom_" .. number] do number = number + 1 end
                    selected = "custom_" .. number
                    themes.custom[selected] = util.tableDeepCopy(theme)
                end
            end
            themes[mode] = selected
        end
    end
    M.saveConfig(plugin)
    return M.applyCurrent(plugin)
end

---@param footer? table
---@param plugin? ZenPlugin
---@return boolean
function M.applyFooterColors(footer, plugin)
    if not footer then return false end
    local Blitbuffer = require("ffi/blitbuffer")
    local text_color = M.getTextColor(plugin)
    if footer.footer_content then
        if text_color then
            footer.footer_content.background = false
        else
            footer.footer_content.background = Blitbuffer.COLOR_WHITE
        end
    end
    if footer.footer_text then
        footer.footer_text.fgcolor = text_color or Blitbuffer.COLOR_BLACK
    end
    if footer._zen_left_text then
        footer._zen_left_text.fgcolor = text_color or Blitbuffer.COLOR_BLACK
    end
    return true
end

---@param plugin? ZenPlugin
---@return boolean
function M.applyCurrent(plugin)
    local ok, ReaderUI = pcall(require, "apps/reader/readerui")
    local reader = ok and ReaderUI and ReaderUI.instance
    if not reader then return false end
    if not (reader.typeset and reader.document) then return false end
    if type(reader.document.setStyleSheet) ~= "function" then return false end

    local typeset = reader.typeset
    local styletweak = reader.styletweak
    if type(typeset.css) == "string" and styletweak
        and type(styletweak.getCssText) == "function" then
        reader.document:setStyleSheet(typeset.css, M.appendCss(plugin, styletweak:getCssText(), reader.document))
    elseif type(typeset.onApplyStyleSheet) == "function" then
        reader.typeset:onApplyStyleSheet()
    end
    if type(reader.document.resetCallCache) == "function" then
        reader.document:resetCallCache()
    end
    if type(reader.document.resetBufferCache) == "function" then
        reader.document:resetBufferCache()
    end
    M.applyFont(reader, plugin)
    if type(reader.handleEvent) == "function" then
        local Event = require("ui/event")
        reader:handleEvent(Event:new("UpdatePos"))
    end
    M.applyBackground(reader, plugin)
    local footer = reader.view and reader.view.footer
    if M.applyFooterColors(footer, plugin) and type(footer.refreshFooter) == "function" then
        footer:refreshFooter(true, true)
    end
    UIManager:setDirty(reader, getFullRefreshMode())
    return true
end

---@param widget? table|string
function M.refreshFull(widget)
    local Screen = require("device").screen
    local refresh_mode = getFullRefreshMode()
    UIManager:setDirty(widget, refresh_mode)
    if refresh_mode == "full" and is_dark_mode() and Screen.waveform_full then
        -- Night waveforms can leave UI ghosting on a themed background.
        local flashnight = Screen.waveform_flashnight
        Screen.waveform_flashnight = Screen.waveform_full
        local ok, err = pcall(UIManager.forceRePaint, UIManager)
        Screen.waveform_flashnight = flashnight
        if not ok then error(err, 0) end
    else
        UIManager:forceRePaint()
    end
end

---@param plugin? ZenPlugin
---@return boolean
function M.isEnabled(plugin)
    return is_enabled(plugin)
end

---@param value any
---@return string?
function M.normalizeColor(value)
    return normalize_color(value)
end

---@param value any
---@return number?
---@return number?
---@return number?
function M.colorToHsv(value)
    return color_to_hsv(value)
end

---@param plugin? ZenPlugin
---@return boolean
function M.isActive(plugin)
    return theme_for(plugin) ~= nil
end

---@param plugin? ZenPlugin
---@param dark_mode? boolean
---@return boolean
function M.isActiveInReader(plugin, dark_mode)
    local ok, ReaderUI = pcall(require, "apps/reader/readerui")
    local reader = ok and ReaderUI and ReaderUI.instance
    local active
    if dark_mode == nil then
        active = M.isActive(plugin)
    else
        active = M.isActiveForMode(plugin, dark_mode)
    end
    return reader and reader.document and active or false
end

---@param plugin? ZenPlugin
---@param dark_mode? boolean
---@return boolean
function M.isActiveForMode(plugin, dark_mode)
    return theme_for(plugin, dark_mode) ~= nil
end

---@return boolean
function M.isDarkMode()
    return is_dark_mode()
end

return M
