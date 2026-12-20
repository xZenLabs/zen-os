-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Stock getGlyph renders in the face before checking coverage: symbol fonts whose hinted
-- missing glyph fails assert there (e.g. "…" for a truncated name in the font chooser).
return { apply = function()
    local Font = require("ui/font")
    local RenderText = require("ui/rendertext")
    local getGlyph = RenderText.getGlyph

    function RenderText:getGlyph(face, charcode, bold)
        local ok, glyph = pcall(getGlyph, self, face, charcode, bold)
        if ok then return glyph end
        local fallback = Font:getFace(Font.fallbacks[1], face.orig_size)
        if not fallback or fallback.hash == face.hash then error(glyph, 0) end
        return getGlyph(self, fallback, charcode, bold)
    end
end }
