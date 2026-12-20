-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

describe("glyph fallback for faces that fail to render", function()
    local saved_font, saved_render
    local RenderText, faces

    before_each(function()
        saved_font, saved_render = package.loaded["ui/font"], package.loaded["ui/rendertext"]
        faces = { ["Noto.ttf22"] = { hash = "Noto.ttf22", orig_size = 22 } }
        ZenSpec.replace("ui/font", {
            fallbacks = { "Noto.ttf" },
            getFace = function(_self, name, size) return faces[name .. size] end,
        })
        RenderText = { getGlyph = function(_self, face, charcode, bold)
            if face.broken then error("freetype error") end
            return { face = face.hash, charcode = charcode, bold = bold }
        end }
        ZenSpec.replace("ui/rendertext", RenderText)
        ZenSpec.applyFeature("modules/system/style/glyph_fallback")
    end)

    after_each(function()
        package.loaded["ui/font"], package.loaded["ui/rendertext"] = saved_font, saved_render
    end)

    it("leaves working faces alone", function()
        local glyph = RenderText:getGlyph({ hash = "Fine.ttf22", orig_size = 22 }, 0x2026, true)
        assert.are.same({ face = "Fine.ttf22", charcode = 0x2026, bold = true }, glyph)
    end)

    it("renders from the first fallback font at the same size", function()
        local glyph = RenderText:getGlyph({ hash = "Symbols.ttf22", orig_size = 22, broken = true }, 0x2026, false)
        assert.are.same({ face = "Noto.ttf22", charcode = 0x2026, bold = false }, glyph)
    end)

    it("still raises when the fallback is missing or is the failing face", function()
        assert.has_error(function()
            RenderText:getGlyph({ hash = "Symbols.ttf30", orig_size = 30, broken = true }, 0x2026)
        end, "freetype error")
        faces["Noto.ttf22"].broken = true
        assert.has_error(function() RenderText:getGlyph(faces["Noto.ttf22"], 0x2026) end, "freetype error")
    end)
end)
