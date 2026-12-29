describe("ZenOS plural forms", function()
    local saved = {}
    local modules = { "gettext", "common/zen_logger", "common/i18n", "common/count_text" }
    local saved_settings
    local count_text, I18n

    local function use(language)
        if I18n then I18n.uninstall() end
        local GetText = setmetatable({ context = {}, translation = {}, current_lang = language }, {
            __index = { changeLang = function() return true end },
            __call = function(self, msgid) return self.translation[msgid] or msgid end,
        })
        package.loaded["gettext"] = GetText
        _G.G_reader_settings = ZenSpec.memorySettings({ language = language })
        ZenSpec.unload("common/i18n")
        I18n = require("common/i18n")
        I18n.install()
    end

    -- Runs fn without a parsed cache, optionally with an edited catalog; returns how often it was opened.
    local function readingCatalog(language, edit, fn)
        local cache = require("datastorage"):getDataDir() .. "/cache/zen-i18n-" .. language .. ".lua"
        os.remove(cache)
        local opened, open = 0, io.open
        rawset(io, "open", function(path, ...)
            local file, err = open(path, ...)
            if type(path) ~= "string" or not path:match("%.po$") then return file, err end
            opened = opened + 1
            if not edit then return file, err end
            local edited = assert(io.tmpfile())
            edited:write(edit(file:read("*a")))
            file:close()
            edited:seek("set")
            return edited
        end)
        local ok, failure = pcall(fn)
        rawset(io, "open", open)
        if edit then os.remove(cache) end
        assert(ok, failure)
        return opened
    end

    before_each(function()
        for _i, name in ipairs(modules) do saved[name] = package.loaded[name] end
        saved_settings = _G.G_reader_settings
        package.loaded["common/zen_logger"] = {
            new = function() return { info = function() end, warn = function() end } end,
        }
        ZenSpec.unload("common/count_text")
        count_text = require("common/count_text")
    end)

    after_each(function()
        if I18n then I18n.uninstall() end
        I18n = nil
        for _i, name in ipairs(modules) do package.loaded[name] = saved[name] end
        _G.G_reader_settings = saved_settings
    end)

    local counts = { 0, 1, 2, 5, 11, 21, 22, 25, 101, 112 }
    -- The word that belongs to each count above.
    local books = {
        en = { "books", "book", "books", "books", "books", "books", "books", "books", "books", "books" },
        uk = { "книг", "книга", "книги", "книг", "книг", "книга", "книги", "книг", "книга", "книг" },
        ru = { "книг", "книга", "книги", "книг", "книг", "книга", "книги", "книг", "книга", "книг" },
        pl = { "książek", "książka", "książki", "książek", "książek", "książek", "książki", "książek", "książek", "książek" },
        cs = { "knih", "kniha", "knihy", "knih", "knih", "knih", "knih", "knih", "knih", "knih" },
        ro = { "cărți", "carte", "cărți", "cărți", "cărți", "de cărți", "de cărți", "de cărți", "cărți", "cărți" },
        fr = { "livre", "livre", "livres", "livres", "livres", "livres", "livres", "livres", "livres", "livres" },
        pt_BR = { "livro", "livro", "livros", "livros", "livros", "livros", "livros", "livros", "livros", "livros" },
        pt_PT = { "livros", "livro", "livros", "livros", "livros", "livros", "livros", "livros", "livros", "livros" },
        es = { "libros", "libro", "libros", "libros", "libros", "libros", "libros", "libros", "libros", "libros" },
        ca = { "llibres", "llibre", "llibres", "llibres", "llibres", "llibres", "llibres", "llibres", "llibres", "llibres" },
        it = { "libri", "libro", "libri", "libri", "libri", "libri", "libri", "libri", "libri", "libri" },
        de = { "Bücher", "Buch", "Bücher", "Bücher", "Bücher", "Bücher", "Bücher", "Bücher", "Bücher", "Bücher" },
        nl = { "boeken", "boek", "boeken", "boeken", "boeken", "boeken", "boeken", "boeken", "boeken", "boeken" },
        el = { "βιβλία", "βιβλίο", "βιβλία", "βιβλία", "βιβλία", "βιβλία", "βιβλία", "βιβλία", "βιβλία", "βιβλία" },
        bg = { "книги", "книга", "книги", "книги", "книги", "книги", "книги", "книги", "книги", "книги" },
        hu = { "könyv", "könyv", "könyv", "könyv", "könyv", "könyv", "könyv", "könyv", "könyv", "könyv" },
    }
    for language, words in pairs(books) do
        it("counts books in " .. language, function()
            use(language)
            for i, n in ipairs(counts) do
                assert.are.equal(n .. " " .. words[i], count_text("1 book", "%1 books", n))
            end
        end)
    end

    it("declines every Ukrainian counter", function()
        use("uk")
        local forms = {
            { "1 author", "%1 authors", "автор", "автори", "авторів" },
            { "1 language", "%1 languages", "мова", "мови", "мов" },
            { "1 tag", "%1 tags", "тег", "теги", "тегів" },
            { "1 series", "%1 series", "серія", "серії", "серій" },
            { "1 Book", "%1 Books", "книга", "книги", "книг" },
            { "1 Folder", "%1 Folders", "тека", "теки", "тек" },
            { "1 file", "%1 files", "файл", "файли", "файлів" },
            { "1 page", "%1 pages", "сторінка", "сторінки", "сторінок" },
            { "1 day", "%1 days", "день", "дні", "днів" },
            { "1 day ago", "%1 days ago", "день тому", "дні тому", "днів тому" },
            { "1 month", "%1 months", "місяць", "місяці", "місяців" },
            { "1 Annotation", "%1 Annotations", "анотація", "анотації", "анотацій" },
            { "1 book read", "%1 books read", "книгу", "книги", "книг", "Прочитано " },
            { "1 book this year", "%1 books this year", "книга цього року", "книги цього року", "книг цього року" },
        }
        for _i, form in ipairs(forms) do
            assert.are.equal((form[6] or "") .. "21 " .. form[3], count_text(form[1], form[2], 21))
            assert.are.equal((form[6] or "") .. "2 " .. form[4], count_text(form[1], form[2], 2))
            assert.are.equal((form[6] or "") .. "12 " .. form[5], count_text(form[1], form[2], 12))
        end
    end)

    it("shows the real number and a translation in every catalog", function()
        local pairs_to_check = {
            { "1 book", "%1 books" }, { "1 author", "%1 authors" }, { "1 language", "%1 languages" },
            { "1 tag", "%1 tags" }, { "1 series", "%1 series" }, { "1 Book", "%1 Books" }, { "1 Folder", "%1 Folders" },
            { "1 file", "%1 files" }, { "1 page", "%1 pages" }, { "1 day", "%1 days" }, { "1 day ago", "%1 days ago" },
            { "1 month", "%1 months" }, { "1 Annotation", "%1 Annotations" }, { "1 book read", "%1 books read" },
            { "1 page turned", "%1 pages turned" }, { "1 highlight or note", "%1 highlights and notes" },
            { "1 book this year", "%1 books this year" },
        }
        for _i, language in ipairs({ "bg", "ca", "cs", "de", "el", "es", "fr", "hu", "id", "it", "ja", "nl",
                "pl", "pt_BR", "pt_PT", "ro", "ru", "uk", "vi", "zh_CN", "zh_HK", "zh_MO", "zh_TW" }) do
            use(language)
            for _j, pair in ipairs(pairs_to_check) do
                local sentinel = package.loaded["gettext"].ngettext(pair[1], "missing", 5)
                assert.are_not.equal("missing", sentinel, language .. " " .. pair[1])
                for n = 0, 130 do
                    local text = count_text(pair[1], pair[2], n)
                    assert.are.equal(tostring(n), text:match("%d+"), language .. " " .. text)
                end
            end
        end
    end)

    it("keeps plural forms when the catalog comes from the parsed cache", function()
        local opened = readingCatalog("uk", nil, function()
            use("uk")
            use("uk")
        end)
        assert.are.equal(1, opened)
        assert.are.equal("3 книги", count_text("1 book", "%1 books", 3))
    end)

    it("accepts spaces around = in the Plural-Forms header", function()
        readingCatalog("uk", function(text)
            local spaced, changed = text:gsub("nplurals=3; plural=", "nplurals = 3; plural = ", 1)
            assert.are.equal(1, changed)
            return spaced
        end, function() use("uk") end)
        assert.are.equal("5 книг", count_text("1 book", "%1 books", 5))
    end)

    it("falls back to English for an unknown counter", function()
        use("uk")
        assert.are.equal("1 whale", count_text("1 whale", "%1 whales", 1))
        assert.are.equal("5 whales", count_text("1 whale", "%1 whales", 5))
    end)

    it("works when gettext has no plural support", function()
        package.loaded["gettext"] = function(text) return text end
        assert.are.equal("1 book", count_text("1 book", "%1 books", 1))
        assert.are.equal("2 books", count_text("1 book", "%1 books", 2))
    end)

    it("reads the nested Plural-Forms of languages without a catalog yet", function()
        local compile = require("common/i18n").compilePluralIndex
        local arabic = compile("(n==0 ? 0 : n==1 ? 1 : n==2 ? 2 : n%100>=3 && n%100<=10 ? 3 : n%100>=11 ? 4 : 5)")
        for n, form in pairs({ [0] = 0, [1] = 1, [2] = 2, [5] = 3, [11] = 4, [100] = 5, [103] = 3 }) do
            assert.are.equal(form, arabic(n))
        end
        local nested = compile("(n == 1) ? 0 : ((n == 0 || n != 1 && n % 100 >= 1 && n % 100 <= 19) ? 1 : 2)")
        assert.are.equal(0, nested(1))
        assert.are.equal(1, nested(0))
        assert.are.equal(1, nested(119))
        assert.are.equal(2, nested(20))
        local nested_first = compile("n<2 ? n==1 ? 0 : 1 : 2")
        assert.are.equal(1, nested_first(0))
        assert.are.equal(0, nested_first(1))
        assert.are.equal(2, nested_first(5))
    end)

    it("treats zero as false like C does", function()
        local compile = require("common/i18n").compilePluralIndex
        local remainder = compile("(n%10 ? 0 : 1)")
        assert.are.equal(1, remainder(10))
        assert.are.equal(0, remainder(11))
        local both = compile("n%10 && n>5")
        assert.are.equal(0, both(10))
        assert.are.equal(1, both(11))
        local logical_branch = compile("n<2 ? n && n%2 : 2")
        assert.are.equal(0, logical_branch(0))
        assert.are.equal(1, logical_branch(1))
        assert.are.equal(2, logical_branch(2))
        assert.are.equal(0, compile("(n>1 && n<5) == 1 ? 0 : 1")(3))
    end)

    it("ignores a Plural-Forms expression that is not arithmetic", function()
        for _i, expr in ipairs({ "os.exit(1)", "n &&", "|| n", "n>1 ? 0", "n ? : 1", "() == 0", "" }) do
            local index = require("common/i18n").compilePluralIndex(expr)
            assert.are.equal(1, index(0), expr)
            assert.are.equal(0, index(1), expr)
            assert.are.equal(1, index(2), expr)
        end
    end)
end)
