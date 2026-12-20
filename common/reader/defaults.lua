-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

local plugin_root = require("common/core/plugin_root") or ""
local ReaderStatusBar = require("common/reader/status_bar")
local FontLanguage = require("common/ui/fonts/font_language")
local LibraryFontPath = require("common/ui/fonts/library_font_path")

---@class ZenReaderDefaults
local M = { DEFAULT_VERTICAL_MARGIN = 15 }

local READER_FONT = "Readerly R"
local STATUS_FONT = "fonts/hyperreadable/Hyperreadable-SemiBold.ttf"
local CRE_DEFAULTS = {
    copt_h_page_margins = {30, 30},
    copt_sync_t_b_page_margins = 1,
    copt_t_page_margin = M.DEFAULT_VERTICAL_MARGIN,
    copt_b_page_margin = M.DEFAULT_VERTICAL_MARGIN,
    copt_word_spacing = {100, 90},
    copt_word_expansion = 5,
    copt_line_spacing = 110,
    copt_font_gamma = 25,
    copt_font_base_weight = -0.5,
    copt_font_size = 23,
    copt_font_hinting = 2,
    copt_font_kerning = 3,
    copt_embedded_css = 0,
    copt_embedded_fonts = 0,
    copt_nightmode_images = 1,
    copt_status_line = 1,
}
local KOPT_DEFAULTS = {
    kopt_contrast = 2.5,
    kopt_nightmode_document = 1,
    kopt_page_margin = 0.1,
    kopt_page_scroll = 0,
    kopt_saturation = 2,
    kopt_trim_page = 1,
    kopt_zoom_mode_genus = 4,
    kopt_zoom_mode_type = 1,
}

---@param name? string
---@return boolean
function M.isZenPreset(name)
    if type(name) ~= "string" then return false end
    for _i, preset in ipairs(require("common/reader/footer_presets")) do
        if preset.name == name then return true end
    end
    return false
end

local function copy_value(value)
    if type(value) ~= "table" then return value end
    local copy = {}
    for key, item in pairs(value) do
        copy[key] = copy_value(item)
    end
    return copy
end

local function scale_by_size(value)
    local ok_device, Device = pcall(require, "device")
    local Screen = ok_device and Device and Device.screen
    return Screen and type(Screen.scaleBySize) == "function"
        and Screen:scaleBySize(value) or value
end

local function ensure_reader_font_registered()
    if plugin_root == "" then return end
    local ok_cre, CreDocument = pcall(require, "document/credocument")
    if not ok_cre or type(CreDocument.engineInit) ~= "function" then return end
    local ok_engine, cre = pcall(CreDocument.engineInit, CreDocument)
    if not ok_engine or type(cre) ~= "table" then return end

    if type(cre.getFontFaces) == "function" then
        local ok_faces, faces = pcall(cre.getFontFaces)
        if ok_faces and type(faces) == "table" then
            for _i, face in ipairs(faces) do
                if face == READER_FONT then return end
            end
        end
    end
    if type(cre.registerFont) ~= "function" then return end

    for _i, filename in ipairs({
        "Readerly_R-Regular.ttf",
        "Readerly_R-Bold.ttf",
        "Readerly_R-Italic.ttf",
        "Readerly_R-BoldItalic.ttf",
    }) do
        pcall(cre.registerFont, LibraryFontPath.resolve("fonts/readerly/" .. filename))
    end
    if type(cre.regularizeRegisteredFontsWeights) == "function" then
        pcall(cre.regularizeRegisteredFontsWeights, false)
    end
end

local function save_footer_preset(preset)
    local PresetStore = require("config/preset_store")
    if type(PresetStore.saveSettings) == "function" then
        PresetStore.saveSettings("reader", {
            footer = copy_value(preset.footer),
            reader_footer_mode = preset.reader_footer_mode,
            reader_footer_custom_text = preset.reader_footer_custom_text,
            reader_footer_custom_text_repetitions = preset.reader_footer_custom_text_repetitions,
            chapter_time_format = preset.chapter_time_format,
        })
    end
    if type(PresetStore.setActivePreset) == "function" then
        PresetStore.setActivePreset("reader", preset.name)
    end
end

-- The font follows what the setup guide saved after the preset.
local function cre_values(preserve_status_bars)
    local values = {}
    for key, value in pairs(CRE_DEFAULTS) do
        if not preserve_status_bars or key ~= "copt_status_line" then
            values[key] = copy_value(value)
        end
    end
    values.copt_font_size = G_reader_settings:readSetting("copt_font_size") or CRE_DEFAULTS.copt_font_size
    return values, G_reader_settings:readSetting("cre_font") or READER_FONT
end

local function apply_to_active_reader(preset, use_bundled_fonts, reader, preserve_status_bars)
    if not reader then
        local ok_reader, ReaderUI = pcall(require, "apps/reader/readerui")
        reader = ok_reader and ReaderUI and ReaderUI.instance
    end
    if not reader then return false end

    local footer = reader.view and reader.view.footer
    if not preserve_status_bars and footer and type(footer.loadPreset) == "function" then
        footer:loadPreset(copy_value(preset))
        local bottom_padding = preset.footer.container_bottom_padding
        if type(footer.settings) == "table" then
            footer.settings.container_bottom_padding = bottom_padding
        end
        footer.bottom_padding = scale_by_size(bottom_padding)
        if type(footer.footer_content) == "table" then
            footer.footer_content.padding_bottom = footer.bottom_padding
        end
        if type(footer.resetLayout) == "function" then footer:resetLayout(true) end
        if type(footer.refreshFooter) == "function" then footer:refreshFooter(true, true) end
    end

    local document = reader.document
    local configurable = document and document.configurable
    if not configurable then return false end
    if reader.paging then
        for key, value in pairs(KOPT_DEFAULTS) do
            configurable[key:sub(6)] = value
        end
        local Event = require("ui/event")
        reader:handleEvent(Event:new("GammaUpdate", KOPT_DEFAULTS.kopt_contrast, true))
        reader:handleEvent(Event:new("SaturationUpdate", KOPT_DEFAULTS.kopt_saturation, true))
        reader:handleEvent(Event:new("SetScrollMode", false))
        reader:handleEvent(Event:new("SetZoomMode", "pagewidth"))
        reader:handleEvent(Event:new("ReZoom"))
        if type(reader.saveSettings) == "function" then reader:saveSettings() end
        return true
    end
    if not reader.rolling then return false end
    -- Book CSS shapes the DOM: changed live, KOReader offers a reload. Left to seedDeferred instead.
    if configurable.embedded_css ~= nil and configurable.embedded_css ~= CRE_DEFAULTS.copt_embedded_css then
        return false
    end

    local values, font_face = cre_values(preserve_status_bars)
    for key, value in pairs(values) do
        configurable[key:sub(6)] = value
    end
    if use_bundled_fonts and reader.font then reader.font.font_face = font_face end

    if use_bundled_fonts and type(document.setFontFace) == "function" then
        document:setFontFace(font_face)
    end
    if type(document.setFontSize) == "function" then
        document:setFontSize(scale_by_size(configurable.font_size))
    end
    if type(document.setFontBaseWeight) == "function" then
        document:setFontBaseWeight(CRE_DEFAULTS.copt_font_base_weight)
    end
    if type(document.setFontHinting) == "function" then
        document:setFontHinting(CRE_DEFAULTS.copt_font_hinting)
    end
    if type(document.setFontKerning) == "function" then
        document:setFontKerning(CRE_DEFAULTS.copt_font_kerning)
    end
    if type(document.setWordSpacing) == "function" then
        document:setWordSpacing(copy_value(CRE_DEFAULTS.copt_word_spacing))
    end
    if type(document.setWordExpansion) == "function" then
        document:setWordExpansion(CRE_DEFAULTS.copt_word_expansion)
    end
    if type(document.setInterlineSpacePercent) == "function" then
        document:setInterlineSpacePercent(CRE_DEFAULTS.copt_line_spacing)
    end
    if type(document.setGammaIndex) == "function" then
        document:setGammaIndex(CRE_DEFAULTS.copt_font_gamma)
    end
    if type(document.setEmbeddedStyleSheet) == "function" then
        document:setEmbeddedStyleSheet(CRE_DEFAULTS.copt_embedded_css)
    end
    if type(document.setEmbeddedFonts) == "function" then
        document:setEmbeddedFonts(CRE_DEFAULTS.copt_embedded_fonts)
    end
    if type(document.setNightmodeImages) == "function" then
        document:setNightmodeImages(true)
    end

    local typeset = reader.typeset
    if typeset and type(typeset.onSetPageMargins) == "function" then
        typeset.unscaled_margins = {
            configurable.h_page_margins[1], configurable.t_page_margin,
            configurable.h_page_margins[2], configurable.b_page_margin,
        }
        typeset.sync_t_b_page_margins = true
        typeset:onSetPageMargins(typeset.unscaled_margins)
    end
    if type(reader.saveSettings) == "function" then reader:saveSettings() end
    return true
end

---@param settings table
---@param config ZenConfig
---@return boolean
function M.apply(settings, config)
    local use_bundled_fonts = FontLanguage.supportsBundledFonts()
    -- A preset, not a default the user set: saved book settings keep precedence.
    require("common/reader/default_sync").quietly(function()
        if use_bundled_fonts then
            ensure_reader_font_registered()
            settings:saveSetting("cre_font", READER_FONT)
        end
        for key, value in pairs(CRE_DEFAULTS) do
            settings:saveSetting(key, copy_value(value))
        end
        for key, value in pairs(KOPT_DEFAULTS) do
            settings:saveSetting(key, value)
        end
    end)
    ReaderStatusBar.disableKoreaderAltStatusBar(settings)

    local preset = copy_value(require("common/reader/footer_presets")[1])
    preset.footer.text_font_bold = true
    if use_bundled_fonts then
        preset.footer.text_font_face = LibraryFontPath.resolve(STATUS_FONT)
    else
        local existing_footer = settings:readSetting("footer")
        if type(existing_footer) == "table" then
            if type(existing_footer.text_font_face) == "string" then
                preset.footer.text_font_face = existing_footer.text_font_face
            end
            if type(existing_footer.text_font_bold) == "boolean" then
                preset.footer.text_font_bold = existing_footer.text_font_bold
            end
        end
    end
    local ok_device, Device = pcall(require, "device")
    local is_color = ok_device and Device and type(Device.hasColorScreen) == "function"
        and Device:hasColorScreen()
    preset.footer.container_bottom_padding = is_color and 6 or 1
    settings:saveSetting("footer", copy_value(preset.footer))
    settings:saveSetting("reader_footer_mode", preset.reader_footer_mode)
    settings:saveSetting("reader_footer_custom_text", preset.reader_footer_custom_text)
    settings:saveSetting("reader_footer_custom_text_repetitions",
        preset.reader_footer_custom_text_repetitions)

    if type(config.reader_top_status_bar) ~= "table" then
        config.reader_top_status_bar = {}
    end
    if use_bundled_fonts then
        config.reader_top_status_bar.font_face = LibraryFontPath.resolve(STATUS_FONT)
    end
    config.reader_top_status_bar.bold = preset.footer.text_font_bold -- match the bottom bar
    config.reader_top_status_bar.left_order = {}
    config.reader_top_status_bar.center_order = { "time" }
    config.reader_top_status_bar.right_order = { "pin" }
    if type(config.reader_footer) ~= "table" then
        config.reader_footer = {}
    end
    config.reader_footer.chapter_time_format = preset.chapter_time_format
    if type(config.features) ~= "table" then
        config.features = {}
    end
    config.features.reader_top_status_bar = true

    save_footer_preset(preset)
    return apply_to_active_reader(preset, use_bundled_fonts)
end

--- Zen's reading font (nil where the bundled fonts don't cover the language) and size.
---@return string?
---@return number
function M.font()
    local use_bundled_fonts = FontLanguage.supportsBundledFonts()
    if use_bundled_fonts then ensure_reader_font_registered() end
    return use_bundled_fonts and READER_FONT or nil, CRE_DEFAULTS.copt_font_size
end

-- Deferred defaults for a reflowable book, written to its sidecar before ReaderUI reads it, so the
-- book never renders with the styles they replace (KOReader would then offer a full reload).
---@param doc_settings table
function M.seedDeferred(doc_settings)
    local values, font_face = cre_values(true)
    -- Book CSS shapes the DOM: a cache built under the old setting would load stale.
    local cache = values.copt_embedded_css ~= doc_settings:readSetting("copt_embedded_css")
        and doc_settings:readSetting("cache_file_path")
    if cache then os.remove(cache) end
    for key, value in pairs(values) do
        doc_settings:saveSetting(key, value)
    end
    if FontLanguage.supportsBundledFonts() then
        ensure_reader_font_registered()
        doc_settings:saveSetting("font_face", font_face)
    end
end

-- Reopens the open book without the opening message, so deferred defaults seed it before it renders.
function M.reopenActiveReader()
    local ok, ReaderUI = pcall(require, "apps/reader/readerui")
    local reader = ok and ReaderUI and ReaderUI.instance
    if reader and reader.document and not reader.tearing_down then
        reader:reloadDocument(nil, true)
    end
end

---@param reader table
---@return boolean
function M.applyDeferredToReader(reader)
    local use_bundled_fonts = FontLanguage.supportsBundledFonts()
    if use_bundled_fonts then ensure_reader_font_registered() end
    return apply_to_active_reader(nil, use_bundled_fonts, reader, true)
end

return M
