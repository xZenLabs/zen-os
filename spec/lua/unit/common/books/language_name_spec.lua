-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

describe("language names", function()

    before_each(function()
        ZenSpec.replace("ui/language", {
            getLanguageName = function(_, code)
                return code == "en" and "English" or code
            end,
        })
        ZenSpec.replace("ui/data/isolanguage", {
            getLocalizedLanguage = function(_, code)
                return code == "fra" and "French" or code
            end,
        })
        ZenSpec.unload("common/books/language_name")
    end)

    after_each(function()
        ZenSpec.unload("common/books/language_name")
    end)

    it("writes out two- and three-letter language codes", function()
        local LanguageName = require("common/books/language_name")

        assert.are.equal("English", LanguageName.get("en"))
        assert.are.equal("English", LanguageName.get("en-US"))
        assert.are.equal("French", LanguageName.get("fra"))
        assert.are.equal("Unknown", LanguageName.get("Unknown"))
    end)
end)
