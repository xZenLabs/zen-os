-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Gives ButtonDialog rows the library font face and scaled size.
---@param button_rows table[][]
---@param nominal_size? number
---@return table[][]
return function(button_rows, nominal_size)
    if type(button_rows) ~= "table" then return button_rows end
    local library_font = require("common/ui/fonts/library_font")
    local size = library_font.scaleValue(nominal_size or 20)
    for _i, row in ipairs(button_rows) do
        if type(row) == "table" then
            for _j, btn in ipairs(row) do
                if type(btn) == "table" and type(btn.text) == "string" then
                    local face = btn.font_face or btn.text_font_face or library_font.getFontName()
                    local fsize = btn.font_size or btn.text_font_size or size
                    btn.font_face = face
                    btn.font_size = fsize
                    -- Legacy aliases for non-ButtonTable paths.
                    btn.text_font_face = face
                    btn.text_font_size = fsize
                end
            end
        end
    end
    return button_rows
end
