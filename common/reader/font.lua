-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

local Font = require("ui/font")

---@class ZenReaderFont
local M = {}

local function get_font_size(ui, fallback_size)
    local document = ui and ui.document
    local reader_config = document and document.configurable
        or (ui and ui.configurable)
    local size = tonumber(reader_config and reader_config.font_size)

    -- PDF/DJVU reflow stores a zoom ratio here (normally 0.1–3.0), not a
    -- display font size. Prefer its active reader size, then convert the ratio
    -- or use the caller's UI-size fallback.
    if size and size < 5 then
        local kopt_size = size
        size = tonumber(document and document.reflowable_font_size)
        if not size or size < 5 then
            local convert = document and document.convertKoptToReflowableFontSize
            if type(convert) == "function" then
                size = tonumber(convert(document, kopt_size))
            end
        end
    end
    if not size or size < 5 then return fallback_size end
    return size
end

--- Font file and collection index behind a CRE family name.
---@param reader_font? string
---@param size? number
---@return table
function M.resolve(reader_font, size)
    local reader_font_file, reader_font_index

    if reader_font then
        local ok_cre, CreDocument = pcall(require, "document/credocument")
        if ok_cre and CreDocument then
            local ok_engine, cre = pcall(CreDocument.engineInit, CreDocument)
            if ok_engine and cre and cre.getFontFaceFilenameAndFaceIndex then
                reader_font_file, reader_font_index =
                    cre.getFontFaceFilenameAndFaceIndex(reader_font)
                if not reader_font_file then
                    reader_font_file, reader_font_index =
                        cre.getFontFaceFilenameAndFaceIndex(reader_font, nil, true)
                end
            end
        end
    end

    return {
        source = reader_font_file or reader_font or "cfont",
        index = reader_font_index,
        name = reader_font,
        size = size,
    }
end

---@param ui? table
---@param fallback_size? number
---@return table
function M.getInfo(ui, fallback_size)
    local settings_reader_font
    if ui and ui.doc_settings and type(ui.doc_settings.readSetting) == "function" then
        settings_reader_font = ui.doc_settings:readSetting("font_face")
    end
    local reader_font = ui and ui.font and ui.font.font_face
        or settings_reader_font
        or (ui and ui.document and ui.document.default_font)
    return M.resolve(reader_font, get_font_size(ui, fallback_size))
end

---@param info table
---@param size? number
---@return table?
function M.getFace(info, size)
    local font_size = size or info.size
    local ok, face = pcall(Font.getFace, Font, info.source, font_size, info.index)
    if ok and face then return face end
    if info.source == info.name or not info.name then return nil end
    ok, face = pcall(Font.getFace, Font, info.name, font_size)
    return ok and face or nil
end

---@param info table
---@param callback function
---@param menu_faces? table<string, boolean>
---@return any
function M.withMenuFaces(info, callback, menu_faces)
    menu_faces = menu_faces or { smallinfofont = true, infont = true }
    local get_face = Font.getFace
    Font.getFace = function(font, face_name, size, index)
        if face_name and menu_faces[face_name] then
            local face = get_face(font, info.source, size, info.index)
            if face then return face end
        end
        return get_face(font, face_name, size, index)
    end

    local ok, result = pcall(callback)
    Font.getFace = get_face
    if not ok then error(result, 0) end
    return result
end

return M
