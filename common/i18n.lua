-- common/i18n.lua — ZenOS
-- Injects the plugin's .po translations into KOReader's GetText tables for
-- already-loaded code, then installs a composable outer wrapper for ZenOS
-- modules. This keeps another plugin's catalog from taking priority over
-- ZenOS while preserving that plugin's own previously captured wrapper.
--
-- USAGE: call i18n.install() early in main.lua (before menus are built).
-- The installation is process-wide; uninstall() is only for explicit teardown.

local logger = require("common/zen_logger").new("i18n")

local _dir = (debug.getinfo(1, "S").source:match("^@(.+/)") or "./")
local _translations = {}
local _contexts = {}
local _plurals = {}
local _plural_index

-- ---------------------------------------------------------------------------
-- Plural-Forms: turns the header's C expression into a Lua function.
-- ---------------------------------------------------------------------------
-- In C a comparison is 0 or 1, and 0 is false; Lua needs both spelled out.
local function toNumber(value)
    if type(value) == "boolean" then return value and 1 or 0 end
    return value
end

local function pluralExprToLua(expr)
    expr = expr:match("^%s*(.-)%s*$")
    if expr == "" then return "?" end -- missing operand: fails to compile
    if expr:match("^%b()$") then return pluralExprToLua(expr:sub(2, -2)) end
    -- Mask parentheses so only top-level operators are split here.
    local flat = expr:gsub("%b()", function(group) return ("_"):rep(#group) end)
    local function number(first, last)
        return "toNumber(" .. pluralExprToLua(expr:sub(first, last)) .. ")"
    end
    local question = flat:find("?", 1, true)
    if question then
        local depth, colon = 1, question
        while depth > 0 do
            colon = flat:find("[?:]", colon + 1)
            if not colon then return "?" end
            depth = depth + (flat:sub(colon, colon) == "?" and 1 or -1)
        end
        -- Every result is a number, and numbers are truthy in Lua.
        return "(" .. number(1, question - 1) .. " ~= 0 and " .. number(question + 1, colon - 1)
            .. " or " .. number(colon + 1) .. ")"
    end
    for _i, operator in ipairs({ { "||", " ~= 0 or " }, { "&&", " ~= 0 and " } }) do
        local at = flat:find(operator[1], 1, true)
        if at then return "(" .. number(1, at - 1) .. operator[2] .. number(at + 2) .. " ~= 0)" end
    end
    return (expr:gsub("!=", "~="):gsub("%b()", function(group)
        return "toNumber(" .. pluralExprToLua(group) .. ")"
    end))
end

local function defaultPluralIndex(n) return n == 1 and 0 or 1 end

local function compilePluralIndex(expr)
    -- Operators and n only: a catalog must not be able to run code.
    if not expr or expr:find("[^n%d%s%%()<>=!&|?:]") then return defaultPluralIndex end
    local chunk = loadstring("local n, toNumber = ...; return " .. pluralExprToLua(expr))
    if not chunk then return defaultPluralIndex end
    return function(n)
        local ok, index = pcall(chunk, n, toNumber)
        if not ok then return defaultPluralIndex(n) end
        return toNumber(index)
    end
end

-- ---------------------------------------------------------------------------
-- Minimal .po parser — handles msgctxt, msgid, msgid_plural, msgstr, msgstr[n]
-- and multiline continuations
-- ---------------------------------------------------------------------------
local function parsePO(path)
    local f = io.open(path, "r")
    if not f then return nil end

    local translations = {}  -- [msgid] = msgstr
    local contexts     = {}  -- [msgctxt][msgid] = msgstr
    local plurals      = {}  -- [msgid][form index] = msgstr
    local plural_expr        -- from the header's Plural-Forms

    local ctx, id, str, forms, form
    local in_id, in_str, in_ctx = false, false, false

    local function unescape(s)
        return s:gsub("\\n", "\n")
                :gsub("\\t", "\t")
                :gsub('\\"', '"')
                :gsub("\\\\", "\\")
    end

    local function flush()
        if id == "" and str and not ctx then
            plural_expr = str:match("Plural%-Forms:[^\n]-plural%s*=([^;\n]+)")
        end
        if forms then
            -- ponytail: no msgctxt for plurals; key by context when a string needs it.
            for index, text in pairs(forms) do
                if text == "" then forms[index] = nil end
            end
            if id and id ~= "" and not ctx and next(forms) then plurals[id] = forms end
        elseif id and id ~= "" and str and str ~= "" then
            if ctx and ctx ~= "" then
                if not contexts[ctx] then contexts[ctx] = {} end
                contexts[ctx][id] = str
            else
                translations[id] = str
            end
        end
        ctx, id, str, forms, form = nil, nil, nil, nil, nil
        in_id, in_str, in_ctx = false, false, false
    end

    for line in f:lines() do
        line = line:match("^%s*(.-)%s*$")
        if line == "" or line:match("^#") then
            if line == "" then flush() end
        elseif line:match("^msgctxt%s+\"") then
            flush()
            ctx   = unescape(line:match('^msgctxt%s+"(.*)"') or "")
            in_ctx = true; in_id = false; in_str = false
        elseif line:match("^msgid%s+\"") then
            -- don't flush here if we just saw msgctxt; they belong together
            if not in_ctx then flush() end
            in_ctx = false
            id    = unescape(line:match('^msgid%s+"(.*)"') or "")
            in_id = true; in_str = false
        elseif line:match("^msgid_plural%s") then
            in_id = false; forms = {}
        elseif line:match("^msgstr%[%d+%]%s+\"") then
            local index, text = line:match('^msgstr%[(%d+)%]%s+"(.*)"')
            form = tonumber(index)
            forms = forms or {}
            forms[form] = unescape(text or "")
            in_id = false; in_ctx = false
        elseif line:match("^msgstr%s+\"") then
            str    = unescape(line:match('^msgstr%s+"(.*)"') or "")
            in_str = true; in_id = false; in_ctx = false
        elseif line:match('^"') then
            local cont = unescape(line:match('^"(.*)"') or "")
            if in_ctx and ctx  then ctx = ctx .. cont end
            if in_id  and id   then id  = id  .. cont end
            if in_str and str  then str = str .. cont end
            if form then forms[form] = forms[form] .. cont end
        end
    end
    flush()
    f:close()

    local count = 0
    for _msgid in pairs(translations) do count = count + 1 end
    for _msgctxt in pairs(contexts) do count = count + 1 end
    for _msgid in pairs(plurals) do count = count + 1 end

    return translations, contexts, count, plurals, plural_expr
end

-- ---------------------------------------------------------------------------
-- Parsed-catalog cache: a Lua table file keyed by the .po's path/size/mtime.
-- ---------------------------------------------------------------------------
local CACHE_VERSION = 2

local function poStamp(path)
    local ok, lfs = pcall(require, "libs/libkoreader-lfs")
    local attr = ok and lfs and lfs.attributes(path)
    if type(attr) ~= "table" or attr.mode ~= "file" then return nil end
    return CACHE_VERSION .. ":" .. path .. ":" .. attr.size .. ":" .. attr.modification
end

local function cachePath(name)
    local ok, DataStorage = pcall(require, "datastorage")
    if not ok or not DataStorage then return nil end
    return DataStorage:getDataDir() .. "/cache/zen-i18n-" .. name .. ".lua"
end

local function readCache(path, stamp)
    local fn = loadfile(path)
    if not fn then return nil end
    setfenv(fn, {})
    local ok, data = pcall(fn)
    if ok and type(data) == "table" and data.stamp == stamp
            and type(data.t) == "table" and type(data.c) == "table"
            and type(data.p) == "table" then
        return data.t, data.c, data.n, data.p, data.e
    end
end

local function serializeMap(out, map)
    for k, v in pairs(map) do
        out[#out + 1] = string.format("[%q]=%q,\n", k, v)
    end
end

local function writeCache(path, stamp, translations, contexts, count, plurals, plural_expr)
    local out = { string.format("return{stamp=%q,n=%d,t={\n", stamp, count) }
    serializeMap(out, translations)
    out[#out + 1] = "},c={\n"
    for ctx, msgs in pairs(contexts) do
        out[#out + 1] = string.format("[%q]={\n", ctx)
        serializeMap(out, msgs)
        out[#out + 1] = "},\n"
    end
    out[#out + 1] = "},p={\n"
    for msgid, forms in pairs(plurals) do
        out[#out + 1] = string.format("[%q]={", msgid)
        for index, text in pairs(forms) do
            out[#out + 1] = string.format("[%d]=%q,", index, text)
        end
        out[#out + 1] = "},\n"
    end
    out[#out + 1] = "}"
    if plural_expr then out[#out + 1] = string.format(",e=%q", plural_expr) end
    out[#out + 1] = "}\n"
    local tmp = path .. ".tmp"
    local f = io.open(tmp, "w")
    if not f then return end
    local ok = f:write(table.concat(out))
    f:close()
    if not ok or not os.rename(tmp, path) then os.remove(tmp) end
end

local function loadCatalog(path, name)
    local stamp = poStamp(path)
    if not stamp then return nil end
    local cache = cachePath(name)
    if cache then
        local t, c, n, p, e = readCache(cache, stamp)
        if t then return t, c, n, p, e end
    end
    local t, c, n, p, e = parsePO(path)
    if t and cache then pcall(writeCache, cache, stamp, t, c, n, p, e) end
    return t, c, n, p, e
end

-- ---------------------------------------------------------------------------
-- Language detection — mirrors KOReader's own priority order
-- ---------------------------------------------------------------------------
local function detectLang()
    local lang = G_reader_settings and G_reader_settings:readSetting("language")
    if type(lang) == "string" and lang ~= "" then return lang end
    local lc = os.getenv("LANG") or os.getenv("LC_ALL") or os.getenv("LC_MESSAGES") or ""
    lang = lc:match("^([a-zA-Z_]+)")
    return lang or "en"
end

-- ---------------------------------------------------------------------------
-- Load .po translations for a given language string
-- ---------------------------------------------------------------------------
local function usesEnglishSource(lang)
    return lang == "C" or lang == "POSIX"
        or lang == "en" or lang:match("^en_") ~= nil
end

local function loadTranslationsForLang(lang)
    if not lang or usesEnglishSource(lang) then return nil, nil end

    local function try(name)
        local path = _dir .. "../locales/" .. name .. ".po"
        local t, c, n, p, e = loadCatalog(path, name)
        if t and n and n > 0 then
            logger.info("loaded " .. path .. " — " .. n .. " entries")
            return t, c, p, e
        end
        logger.warn("no translations in " .. path)
        return nil, nil
    end

    local t, c, p, e = try(lang)
    if t then return t, c, p, e end

    -- fallback: language prefix only (e.g. "pt" for "pt_BR")
    local prefix = lang:match("^([a-zA-Z]+)")
    if prefix and prefix ~= lang then
        logger.warn("falling back from " .. lang .. " to " .. prefix)
        return try(prefix)
    end
    logger.warn("no .po file found for lang=" .. lang)
    return nil, nil
end

-- ---------------------------------------------------------------------------
-- Inject ZenOS translations into the live GetText tables.
-- Called at startup and again after every changeLang().
-- ---------------------------------------------------------------------------
local _parsed_lang, _parsed_t, _parsed_c, _parsed_p, _parsed_index
local _injected = {}
local function applyZenTranslations(GetText, lang)
    -- Parse each .po once per language; refresh() only re-injects.
    if _parsed_lang ~= lang then
        local plural_expr
        _parsed_t, _parsed_c, _parsed_p, plural_expr = loadTranslationsForLang(lang)
        _parsed_index = compilePluralIndex(plural_expr)
        _parsed_lang = lang
    end
    local translations, contexts = _parsed_t, _parsed_c
    _translations = translations or {}
    _contexts = contexts or {}
    -- Plurals stay in our wrapper: KOReader's tables are indexed by the plural
    -- rule of its own catalog, which may differ from ours.
    _plurals = _parsed_p or {}
    _plural_index = _parsed_index
    if not translations then
        if not lang or not usesEnglishSource(lang) then
            logger.warn("skipping injection — no translations for lang=" .. (lang or "nil"))
        end
        return
    end
    -- Skip re-injection while the live tables are the ones already filled.
    local sample_id, sample_str = next(translations)
    if _injected[1] == translations and _injected[2] == GetText.translation
            and _injected[3] == GetText.context
            and (sample_id == nil or GetText.translation[sample_id] == sample_str) then
        return
    end
    _injected = { translations, GetText.translation, GetText.context }
    for msgid, msgstr in pairs(translations) do
        GetText.translation[msgid] = msgstr
    end
    for msgctxt, msgs in pairs(contexts or {}) do
        if not GetText.context[msgctxt] then
            GetText.context[msgctxt] = {}
        end
        for msgid, msgstr in pairs(msgs) do
            GetText.context[msgctxt][msgid] = msgstr
        end
    end
end

local function findGetTextState(GetText)
    local current = GetText
    local seen = {}
    while type(current) == "table" and not seen[current] do
        seen[current] = true
        if type(rawget(current, "translation")) == "table"
                and type(rawget(current, "context")) == "table" then
            return current
        end
        local mt = getmetatable(current)
        current = mt and type(mt.__index) == "table" and mt.__index or nil
    end

    if type(GetText) == "table" and type(GetText.translation) == "table"
            and type(GetText.context) == "table" then
        return GetText
    end
end

-- ---------------------------------------------------------------------------
-- install / uninstall
-- ---------------------------------------------------------------------------
local _installed       = false
local _gettext_state   = nil
local _change_methods  = nil
local _orig_changeLang = nil
local _patched_changeLang
local _gettext_wrapper = nil
local _wrapped_gettext  = nil

local function installWrapper(GetText)
    local wrapper = setmetatable({
        pgettext = function(msgctxt, msgid)
            local translated = _contexts[msgctxt] and _contexts[msgctxt][msgid]
            if translated then return translated end
            if type(GetText.pgettext) == "function" then
                return GetText.pgettext(msgctxt, msgid)
            end
            return GetText(msgid)
        end,
        ngettext = function(msgid, msgid_plural, n)
            local forms = _plurals[msgid]
            local translated = forms and forms[_plural_index(n)]
            if translated then return translated end
            if type(GetText.ngettext) == "function" then
                return GetText.ngettext(msgid, msgid_plural, n)
            end
            return n == 1 and msgid or msgid_plural
        end,
    }, {
        __call = function(_self, msgid)
            return _translations[msgid] or GetText(msgid)
        end,
        __index = GetText,
        __newindex = GetText,
    })
    _wrapped_gettext = GetText
    _gettext_wrapper = wrapper
    package.loaded["gettext"] = wrapper
end

local function install()
    if _installed then
        if not _gettext_state then return false end
        applyZenTranslations(_gettext_state, detectLang())
        return true
    end

    local GetText = package.loaded["gettext"]
    if not GetText then
        local ok, gt = pcall(require, "gettext")
        if not ok or not gt then
            logger.warn("cannot load gettext — translations disabled")
            return
        end
        GetText = gt
    end
    local gettext_state = findGetTextState(GetText)
    if not gettext_state then
        logger.warn("cannot find backing gettext tables — translations disabled")
        return false
    end
    _gettext_state = gettext_state

    -- Inject translations for the current language
    applyZenTranslations(gettext_state, detectLang())

    -- Keep ZenOS's catalog outermost for modules loaded after this point.
    -- Other plugins that already captured their own wrapper retain it.
    installWrapper(GetText)

    -- Patch changeLang so we re-inject after every language switch.
    -- GetText_mt.__index is the method table; we replace changeLang in-place.
    local mt = getmetatable(gettext_state)
    if mt and type(mt.__index) == "table"
            and type(mt.__index.changeLang) == "function" then
        local methods = mt.__index
        local orig_changeLang = methods.changeLang
        _change_methods = methods
        _orig_changeLang = orig_changeLang
        _patched_changeLang = function(new_lang)
            local result = orig_changeLang(new_lang)
            if result == false then
                logger.warn("changeLang failed for lang=" .. (new_lang or "nil"))
            end
            applyZenTranslations(gettext_state, new_lang)
            return result
        end
        methods.changeLang = _patched_changeLang
    else
        logger.warn("cannot patch changeLang — unexpected gettext metatable shape")
    end

    _installed = true
    logger.info("installed for lang=" .. (detectLang() or "?"))
    return true
end

local function refresh()
    if not _installed then
        install()
        return _installed
    end
    if not _gettext_state then return false end
    applyZenTranslations(_gettext_state, detectLang())
    return true
end

local function uninstall()
    if not _installed then return end
    if package.loaded["gettext"] == _gettext_wrapper then
        package.loaded["gettext"] = _wrapped_gettext
    end
    if _gettext_state and _change_methods and _orig_changeLang then
        if _change_methods.changeLang == _patched_changeLang then
            _change_methods.changeLang = _orig_changeLang
            -- Reload clean KOReader translations without ZenOS overlay
            _orig_changeLang(_gettext_state.current_lang)
        else
            logger.warn("uninstall — changeLang ownership changed")
        end
    else
        logger.warn("uninstall — missing saved state, may be partially installed")
    end
    _patched_changeLang = nil
    _orig_changeLang = nil
    _change_methods  = nil
    _gettext_state   = nil
    _gettext_wrapper = nil
    _wrapped_gettext  = nil
    _translations    = {}
    _contexts        = {}
    _plurals         = {}
    _injected        = {}
    _installed       = false
    logger.info("uninstalled")
end

return {
    install   = install,
    refresh   = refresh,
    uninstall = uninstall,
    getLang   = detectLang,
    compilePluralIndex = compilePluralIndex,
}
