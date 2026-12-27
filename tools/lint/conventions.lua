-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- ZenOS convention lint: the rules LuaCheck cannot express. Run through ./luacheck.sh.
-- Plain Lua 5.1 on LuaCheck's parser, so it runs under CI's Lua and LuaJIT alike.
local decoder = require("luacheck.decoder")
local parser = require("luacheck.parser")

local M = {}

local SHIPPED, DRIVER, TOOLING = "shipped", "driver", "tooling"
local RUNTIME = { [SHIPPED] = true, [DRIVER] = true } -- runs inside KOReader
local ALL = { [SHIPPED] = true, [DRIVER] = true, [TOOLING] = true }

local function scope_of(path)
    if path:find("/vendor/", 1, true) or path:find("^spec/%.") or path:find("^dist/") then return nil end
    if path:find("^spec/python/zen_ui_test_driver%.koplugin/") then return DRIVER end
    if path:find("^spec/") or path:find("^tools/") then return TOOLING end
    return SHIPPED
end

local function is_id(node, name)
    return type(node) == "table" and node.tag == "Id" and node[1] == name
end

local function is_field(node, object, field)
    return node.tag == "Index" and is_id(node[1], object)
        and node[2].tag == "String" and node[2][1] == field
end

-- `require("name")` or `pcall(require, "name")`.
local function requires(node, name)
    local arg = is_id(node[1], "require") and node[2]
        or is_id(node[1], "pcall") and is_id(node[2], "require") and node[3]
    return arg and arg.tag == "String" and arg[1] == name
end

local function is_gettext_import(node)
    return node.tag == "Local" and #node[1] == 1 and is_id(node[1][1], "_")
        and node[2] and #node[2] == 1 and node[2][1].tag == "Call"
        and is_id(node[2][1][1], "require") and requires(node[2][1], "gettext")
end

local function version_parts(version)
    local major, minor, patch = tostring(version):match("^(%d+)%.(%d+)%.?(%d*)")
    return tonumber(major) or 0, tonumber(minor) or 0, tonumber(patch) or 0
end

local function version_at_least(version, floor)
    local a1, a2, a3 = version_parts(version)
    local b1, b2, b3 = version_parts(floor)
    if a1 ~= b1 then return a1 > b1 end
    if a2 ~= b2 then return a2 > b2 end
    return a3 >= b3
end

-- First and last string of an entry, which may be built with `..`.
local function entry_ends(node)
    local first, last = node, node
    while first.tag == "Op" and first[1] == "concat" do first = first[2] end
    while last.tag == "Op" and last[1] == "concat" do last = last[3] end
    return first.tag == "String" and first[1] or nil, last.tag == "String" and last[1] or nil
end

local function index_nodes(node, by_tag)
    if node.tag then
        local list = by_tag[node.tag]
        if not list then
            list = {}
            by_tag[node.tag] = list
        end
        list[#list + 1] = node
    end
    for i = 1, #node do
        if type(node[i]) == "table" then index_nodes(node[i], by_tag) end
    end
end

local FIX_WORDS = { fix = true, fixed = true, fixes = true, bugfix = true }

-- What an area of modules/ may hold besides features and their parts. ARCHITECTURE.md lists the
-- same folders and support files in its table: the `layout` rule keeps the two in step.
local MANIFEST, MAP = "modules/manifest.lua", "ARCHITECTURE.md"
local LAYOUT = {
    library = {
        browser = "group", covers = "group", integrations = "group",
        cover_art = "library", metadata = "library", pages = "library", sorting = "library",
    },
    reader = {
        footer = "group", highlights = "group",
        annotations = "library", book_details = "library", selection = "library", toc = "library",
        widgets = "library",
    },
    interface = { bluetooth = "library", network = "library", touch_menu = "library" },
    system = { kindle = "group", schedules = "group", style = "group", wifi = "group" },
    settings = { sections = "library" },
    onboarding = { tours = "library" },
}
-- Area-root files that are no feature: code main.lua runs itself, outside the manifest.
local SUPPORT = { interface = { menu_tabs = true } }
local MANIFEST_DRIVEN = { library = true, reader = true, interface = true, system = true }
M.layout, M.support = LAYOUT, SUPPORT

local function read_file(path)
    local handle = io.open(path, "rb")
    if not handle then return nil end
    local text = handle:read("*a")
    handle:close()
    return text
end

local function exists(path)
    local handle = io.open(path, "rb")
    if handle then handle:close() end
    return handle ~= nil
end

local OWN_ROOTS = { common = true, config = true, modules = true } -- the plugin's Lua module roots

-- Every `file = "…"` of a manifest's rows, with its line. Read through the parser: the manifest's
-- own requires cannot run here.
local function manifest_files(ast)
    local by_tag, files = {}, {}
    index_nodes(ast, by_tag)
    for _i, pair in ipairs(by_tag.Pair or {}) do
        local key, value = pair[1], pair[2]
        if key.tag == "String" and key[1] == "file" and value.tag == "String" then
            files[#files + 1] = { path = value[1], line = value.line }
        end
    end
    return files
end

local manifest_rows = {} -- root -> set of the files its manifest lists
local function has_row(root, module)
    local rows = manifest_rows[root]
    if not rows then
        rows = {}
        manifest_rows[root] = rows
        local source = read_file(root .. "/" .. MANIFEST)
        local ok, ast = pcall(parser.parse, decoder.decode(source or ""))
        for _i, file in ipairs(ok and manifest_files(ast) or {}) do rows[file.path] = true end
    end
    return rows[module] == true
end

-- A manifest row names a feature: an area-root file or a group member, never a part, a library or a support file.
local function check_manifest(file, report)
    for _i, row in ipairs(manifest_files(file.ast)) do
        local area, folder = row.path:match("^modules/([%w_]+)/([%w_]+)/[%w_]+$")
        local name
        if not area then area, name = row.path:match("^modules/([%w_]+)/([%w_]+)$") end
        if name and (SUPPORT[area] or {})[name] then
            report(row.line, row.path .. " is a support file in " .. MAP .. ", not a feature")
        elseif not (area and MANIFEST_DRIVEN[area]) or (folder and LAYOUT[area][folder] ~= "group") then
            report(row.line, row.path .. " is not a feature: rows name a file at an area root or in a group")
        elseif not exists(file.root .. "/" .. row.path .. ".lua") then
            report(row.line, "no file at " .. row.path .. ".lua")
        end
    end

    local map, listed = read_file(file.root .. "/" .. MAP), {}
    if not map then return report(1, MAP .. " is missing: it lists the groups and libraries") end
    for area, folder, kind in map:gmatch("\n| `modules/([%w_]+)/([%w_]+)/` | (%a+) |") do
        listed[area .. "/" .. folder .. "/"] = kind
        if (LAYOUT[area] or {})[folder] ~= kind then
            report(1, ("%s lists modules/%s/%s/ as a %s, tools/lint/conventions.lua does not"):format(
                MAP, area, folder, kind))
        end
    end
    for area, name, kind in map:gmatch("\n| `modules/([%w_]+)/([%w_]+)%.lua` | (%a+) |") do
        listed[area .. "/" .. name .. ".lua"] = kind
        if kind ~= "support" or not (SUPPORT[area] or {})[name] then
            report(1, ("%s lists modules/%s/%s.lua as a %s, tools/lint/conventions.lua does not"):format(
                MAP, area, name, kind))
        end
    end
    local missing = {}
    local function expect(path, kind)
        if not listed[path] then
            missing[#missing + 1] = ("%s does not list the %s modules/%s"):format(MAP, kind, path)
        end
    end
    for area, folders in pairs(LAYOUT) do
        for folder, kind in pairs(folders) do expect(area .. "/" .. folder .. "/", kind) end
    end
    for area, names in pairs(SUPPORT) do
        for name in pairs(names) do expect(area .. "/" .. name .. ".lua", "support") end
    end
    table.sort(missing)
    for _i, message in ipairs(missing) do report(1, message) end
end

local function check_layout(file, report)
    if file.path == MANIFEST then return check_manifest(file, report) end
    local area, rest = file.path:match("^modules/([^/]+)/(.+)%.lua$")
    if not area then return end
    local folders = LAYOUT[area]
    if not folders then return report(1, "modules/" .. area .. "/ is not an area (" .. MAP .. " > Layout)") end
    local folder, inner = rest:match("^([^/]+)/(.+)$")
    local module = file.path:sub(1, -5)
    if not folder then
        if MANIFEST_DRIVEN[area] and not (SUPPORT[area] or {})[rest] and not has_row(file.root, module) then
            report(1, "feature without a row in " .. MANIFEST)
        end
    elseif folders[folder] == "group" then
        local member = inner:match("^([^/]+)/")
        if not member then
            if not has_row(file.root, module) then report(1, "group member without a row in " .. MANIFEST) end
        elseif not exists(("%s/modules/%s/%s/%s.lua"):format(file.root, area, folder, member)) then
            report(1, ("modules/%s/%s/%s/ holds a member's parts, and there is no %s.lua beside it"):format(
                area, folder, member, member))
        end
    elseif not folders[folder] and not exists(("%s/modules/%s/%s.lua"):format(file.root, area, folder)) then
        report(1, ("modules/%s/%s/ has no %s.lua beside it to be the parts of, and is no group or library in %s")
            :format(area, folder, folder, MAP))
    end
end

-- The `__ZEN*` globals that stay real (ARCHITECTURE.md > State): read from outside ZenOS, or shared
-- with older copies of it in the same process. Everything else ZenOS shares is a common/core/state field.
M.public_globals = {
    __ZENOS_API = true,
    __ZENOS_REGISTER_HOME_ITEM = true, __ZENOS_UNREGISTER_HOME_ITEM = true,
    __ZEN_UI_REGISTER_HOME_ITEM = true, __ZEN_UI_UNREGISTER_HOME_ITEM = true,
    __ZENOS_REGISTER_STATUS_ITEM = true, __ZENOS_UNREGISTER_STATUS_ITEM = true,
    __ZEN_UI_REGISTER_STATUS_ITEM = true, __ZEN_UI_UNREGISTER_STATUS_ITEM = true,
    __ZENOS_BUILD_STATUS_ROW = true, __ZEN_UI_LIBRARY_FONT_CFG = true,
    __ZENOS_PLUGIN_ROOT_GUARD = true, __ZENOS_BRAND_MIGRATION_NOTICE = true, __zen_ui_uimgr_guard = true,
}

-- `__ZEN…` anywhere; on `_G` (field, rawget, rawset) also `__zen…`, as field names elsewhere use that.
local function private_global(name, any_case)
    if type(name) ~= "string" or M.public_globals[name] then return false end
    return name:find("^__ZEN") ~= nil or any_case and name:find("^__[Zz][Ee][Nn]") ~= nil
end

-- Every way to name one: `_G.x`, `_G["x"]`, rawget/rawset, a bare global, a name kept in a string.
local function check_globals(file, report)
    if file.path == "common/core/state.lua" then return end
    local seen = {}
    local function flag(node, any_case)
        if node and not seen[node] and private_global(node[1], any_case) then
            seen[node] = true
            report(node.line, ("`%s` as a global: ZenOS state is a field of common/core/state"):format(node[1]))
        end
    end
    file.each("Index", function(node)
        if is_id(node[1], "_G") and node[2].tag == "String" then flag(node[2], true) end
    end)
    file.each("Call", function(node)
        if (is_id(node[1], "rawget") or is_id(node[1], "rawset")) and is_id(node[2], "_G")
                and node[3] and node[3].tag == "String" then
            flag(node[3], true)
        end
    end)
    file.each("String", flag)
    file.each("Id", flag)
end

-- Folders held to annotation-export (CONTRIBUTING.md > Type annotations).
M.annotated = { "common/", "config/" }

-- The comment-only lines right above `line`, nearest first. LuaCheck reads `---@x` as the comment `-@x`.
local function doc_block(file, line)
    if not file.docs then
        file.docs = {}
        for _i, comment in ipairs(file.comments) do
            if not file.code_lines[comment.line] then file.docs[comment.line] = comment.contents end
        end
    end
    local block = {}
    for number = line - 1, 1, -1 do
        if not file.docs[number] then break end
        block[#block + 1] = file.docs[number]
    end
    return block
end

local function has_tag(block, pattern)
    for _i, text in ipairs(block) do
        if text:find(pattern) then return true end
    end
    return false
end

-- `void(expr)` excuses a `return f()` whose callee returns nothing.
local function returns_value(block, void)
    for i = 1, #block do
        local node = block[i]
        if type(node) == "table" and node.tag ~= "Function" then
            if node.tag == "Return" then
                if #node > 1 or #node == 1 and not void(node[1]) then return true end
            elseif returns_value(node, void) then
                return true
            end
        end
    end
    return false
end

-- `function M.name()` / `function M:name()` outside any function body: what a module exports.
local function each_export(block, fn)
    for i = 1, #block do
        local node = block[i]
        if type(node) == "table" and node.tag ~= "Function" then
            local value = node.tag == "Set" and node[2][1]
            if value and value.tag == "Function" and node[1][1].tag == "Index" and node.offset == value.offset then
                fn(node[1][1], value)
            elseif not node.tag or node.tag == "Do" or node.tag == "If" or node.tag:find("^For")
                    or node.tag == "While" or node.tag == "Repeat" then
                each_export(node, fn)
            end
        end
    end
end

local function function_name(target, method)
    if target.tag == "Index" then
        local sep = method and target == method and ":" or "."
        return function_name(target[1], method) .. sep .. tostring(target[2][1])
    end
    return tostring(target[1])
end

-- What the module returns, when it is a table: the line its `---@class` belongs above, and the
-- local's name when it is one (its functions are the exports).
local function module_table(ast)
    local last = ast[#ast]
    if not (last and last.tag == "Return" and #last == 1) then return nil end
    local value = last[1]
    if value.tag == "Table" then return last.line end
    if value.tag ~= "Id" then return nil end
    local line
    for _i, node in ipairs(ast) do
        if node.tag == "Local" then
            for j, id in ipairs(node[1]) do
                local init = node[2] and node[2][j]
                if id[1] == value[1] then line = init and init.tag ~= "Function" and node.line or nil end
            end
        elseif node.tag == "Localrec" and node[1][1][1] == value[1] then
            line = nil
        end
    end
    return line, line and value[1]
end

-- The functions a tail call can name, by dotted name: top-level `local function f`, `function T.f`,
-- `function T:f`. Nested ones are left out, so a same-named inner function cannot pass for one.
local function file_functions(file)
    local found = {}
    for _i, node in ipairs(file.ast) do
        local fn = node[2] and node[2][1]
        if fn and fn.tag == "Function" then
            local target = node[1][1]
            if node.tag == "Localrec" then
                found[target[1]] = { fn = fn }
            elseif node.tag == "Set" and target.tag == "Index" and node.offset == fn.offset then
                found[function_name(target)] = { fn = fn, owner = function_name(target[1]) }
            end
        end
    end
    return found
end

-- `a.b.c` as a string; nil for anything else.
local function dotted(node)
    if node.tag == "Id" then return node[1] end
    if node.tag == "Index" and node[2].tag == "String" then
        local base = dotted(node[1])
        return base and base .. "." .. node[2][1]
    end
    return nil
end

-- `void(expr, owner)`: expr is a call of a function in this file that returns nothing, by its
-- `---@return nil` or, unannotated, by its body. owner names `self` inside a method.
local function void_calls(file)
    local functions, memo = nil, {}
    local function void(expr, owner)
        local key
        if expr.tag == "Call" then
            key = dotted(expr[1])
        elseif expr.tag == "Invoke" then
            local base = is_id(expr[1], "self") and owner or dotted(expr[1])
            key = base and base .. "." .. expr[2][1]
        end
        functions = functions or file_functions(file)
        local entry = key and functions[key]
        if not entry then return false end
        if memo[entry] == nil then
            memo[entry] = false -- a cycle proves nothing
            local block = doc_block(file, entry.fn.line)
            if has_tag(block, "^%-@return%s+nil%s*$") then
                memo[entry] = true
            elseif not has_tag(block, "^%-@return") then
                memo[entry] = not returns_value(entry.fn[2], function(call) return void(call, entry.owner) end)
            end
        end
        return memo[entry]
    end
    return void
end

local function root_name(target)
    while target.tag == "Index" do target = target[1] end
    return target.tag == "Id" and target[1]
end

local function check_exports(file, report)
    local on = false
    for _i, prefix in ipairs(M.annotated) do on = on or file.path:sub(1, #prefix) == prefix end
    if not on then return end
    local table_line, exported = module_table(file.ast)
    if table_line and not has_tag(doc_block(file, table_line), "^%-@class%s+Zen")
            and not has_tag(doc_block(file, table_line), "^%-@type%s+Zen") then
        report(table_line, "module table without `---@class Zen<Name>`")
    end
    if not exported then return end
    local void = void_calls(file)
    each_export(file.ast, function(target, fn)
        if root_name(target) ~= exported then return end
        local block, documented = doc_block(file, fn.line), {}
        for _i, text in ipairs(block) do
            local name = text:match("^%-@param%s+([%w_%.]+)")
            if name then documented[name] = true end
        end
        local params = fn[1]
        local name = function_name(target, params[1] and params[1].implicit and target)
        for _i, param in ipairs(params) do
            local param_name = param.tag == "Dots" and "..." or param[1]
            if not param.implicit and not documented[param_name] then
                report(fn.line, ("%s has no `---@param %s`"):format(name, param_name))
            end
        end
        local owner = function_name(target[1])
        if not has_tag(block, "^%-@return") and returns_value(fn[2], function(call) return void(call, owner) end) then
            report(fn.line, name .. " returns a value and has no `---@return`")
        end
    end)
end

-- LuaLS tags: a comment that starts with one is an annotation, however many dashes and spaces precede it.
local DOC_TAGS = {}
for tag in ([[alias as async cast class deprecated diagnostic enum field generic meta module nodiscard operator
        overload package param private protected return see type vararg]]):gmatch("%a+") do
    DOC_TAGS[tag] = true
end

local function check_annotation_style(file, report)
    for _i, comment in ipairs(file.comments) do
        local dashes, space, tag = comment.contents:match("^(%-*)(%s*)@(%a+)")
        if tag == "tparam" or tag == "treturn" then
            report(comment.line, "LDoc @" .. tag .. ": write `---@param name type` or `---@return type`")
        elseif DOC_TAGS[tag] and (dashes ~= "-" or space ~= "") then
            report(comment.line, "write `---@" .. tag .. "`: three dashes, no space")
        elseif tag == "diagnostic" then
            local rest = comment.contents:match("^%-@diagnostic%s+disable[%w%-]*%s*:?%s*(.*)$")
            if rest then
                rest = rest:gsub("^[%w%-]+", "")
                local more
                repeat rest, more = rest:gsub("^%s*,%s*[%w%-]+", "") until more == 0
                if not rest:find("%w") then
                    report(comment.line, "`---@diagnostic disable` needs a reason after the codes, on the same line")
                end
            end
        end
    end
end

-- A rule is { name, scopes, check(file, report) }: later phases append theirs here.
-- file: path, scope, root, ast, lines, text(from, to), each(tag, fn). report(line, message).
M.rules = {
    {
        name = "gettext-shadow",
        scopes = ALL,
        check = function(file, report)
            local function bound(node, kind)
                if is_id(node, "_") then
                    report(node.line, "`_` is gettext: never " .. kind .. " (use `_i`, `_k`, …)")
                end
            end
            local function each_bound(list, kind)
                for i = 1, #list do bound(list[i], kind) end
            end
            file.each("Forin", function(node) each_bound(node[1], "a loop variable") end)
            file.each("Fornum", function(node) bound(node[1], "a loop variable") end)
            if file.scope == TOOLING then return end -- specs stub with `_` parameters: loops only there
            file.each("Function", function(node) each_bound(node[1], "a parameter") end)
            file.each("Localrec", function(node) each_bound(node[1], "a local") end)
            file.each("Set", function(node) each_bound(node[1], "an assignment target") end)
            file.each("Local", function(node)
                if not is_gettext_import(node) then each_bound(node[1], "a local") end
            end)
        end,
    },
    {
        name = "gettext-import",
        scopes = RUNTIME,
        check = function(file, report)
            local imports = {}
            file.each("Local", function(node)
                if is_gettext_import(node) then
                    imports[node[2][1]] = true
                    return
                end
                for _i, value in ipairs(node[2] or {}) do
                    if is_id(value, "_") then
                        report(value.line, "no gettext alias: call `_()` itself")
                    end
                end
            end)
            file.each("Call", function(node)
                if requires(node, "gettext") and not imports[node] then
                    report(node.line, 'bind gettext only as `local _ = require("gettext")`')
                end
            end)
        end,
    },
    {
        name = "gettext-literal",
        scopes = RUNTIME,
        check = function(file, report)
            file.each("Call", function(node)
                if not is_id(node[1], "_") then return end
                local arg, seen = node[2], false
                -- Only what string extraction sees: `_("…")`, `_('…')`, `_([[…]])`.
                if #node == 2 and arg.tag == "String" then
                    local open = file.text(arg.offset, arg.offset + 1)
                    seen = file.text(node[1].end_offset + 1, arg.offset - 1):find("^%(%s*$") ~= nil
                        and (open == "[[" or open:find("^[\"']") ~= nil)
                end
                if not seen then
                    report(node.line, "`_()` takes one plain string literal, or extraction misses it")
                end
            end)
        end,
    },
    {
        name = "no-print",
        scopes = RUNTIME,
        check = function(file, report)
            file.each("Call", function(node)
                if is_id(node[1], "print") then report(node.line, "no print() in runtime code: use the logger") end
            end)
        end,
    },
    {
        name = "changelog",
        scopes = RUNTIME,
        check = function(file, report)
            if file.path ~= "config/changelog.lua" then return end
            local meta = io.open(file.root .. "/_meta.lua", "r")
            local current = meta and meta:read("*a"):match("version%s*=%s*[\"']([^\"']+)[\"']")
            if meta then meta:close() end
            if not current then return report(1, "cannot read the current version from _meta.lua") end
            local versions = file.ast[#file.ast]
            versions = versions and versions.tag == "Return" and versions[1]
            if not versions or versions.tag ~= "Table" then return report(1, "expected `return { [version] = { … } }`") end
            for _i, pair in ipairs(versions) do
                local key, entries = pair[1], pair[2]
                if pair.tag == "Pair" and key.tag == "String" and entries.tag == "Table"
                        and version_at_least(key[1], current) then
                    local fixes_started
                    for _j, entry in ipairs(entries) do
                        local first, last = entry_ends(entry)
                        local is_fix = first ~= nil and first:find("^Fix: %S") ~= nil
                        if first and first:find("^%l") then
                            report(entry.line, "entry starts with a capital letter")
                        end
                        if last and last:find("%.$") then
                            report(entry.line, "entry has no trailing full stop")
                        end
                        if first and not is_fix and FIX_WORDS[(first:match("^%a+") or ""):lower()] then
                            report(entry.line, "write a fix as `Fix: …`")
                        elseif fixes_started and not is_fix then
                            report(entry.line, "fixes go last: move this entry above the `Fix: …` lines")
                        end
                        fixes_started = fixes_started or is_fix
                    end
                end
            end
        end,
    },
    {
        name = "whitespace",
        scopes = RUNTIME,
        check = function(file, report)
            for number, line in ipairs(file.lines) do
                if line:find("\t", 1, true) then report(number, "tab character: indent with 4 spaces") end
                if line:find("%s$") then report(number, "trailing whitespace") end
            end
        end,
    },
    {
        name = "logger",
        scopes = RUNTIME,
        check = function(file, report)
            file.each("Call", function(node)
                if requires(node, "logger") then
                    report(node.line, 'log through require("common/core/zen_logger").new(…), not KOReader\'s logger')
                end
            end)
        end,
    },
    {
        name = "shell-out",
        scopes = RUNTIME,
        check = function(file, report)
            file.each("Index", function(node)
                local name = is_field(node, "os", "execute") and "os.execute"
                    or is_field(node, "io", "popen") and "io.popen"
                if name then
                    report(node.line, name .. " spawns a process: allow it with the reason it needs a shell")
                end
            end)
        end,
    },
    {
        name = "layering",
        scopes = { [SHIPPED] = true },
        check = function(file, report)
            if not (file.path:find("^common/") or file.path:find("^config/")) then return end
            file.each("String", function(node)
                if node[1]:find("^modules/") then
                    report(node.line, "common/ and config/ never reach into modules/: move the shared code down,"
                        .. " or call it by a name registered with common/core/optional_provider")
                end
            end)
        end,
    },
    {
        name = "patches-path",
        scopes = RUNTIME,
        check = function(file, report)
            file.each("String", function(node)
                local path = node[1]
                if path:find("^patches/") or OWN_ROOTS[path:match("^([%w_]+)/") or ""]
                        and path:find("/patches/", 1, true) then
                    report(node.line, "no patches/ folder any more: name the module where it lives now")
                end
            end)
        end,
    },
    {
        name = "pcall-require",
        scopes = { [SHIPPED] = true },
        check = function(file, report)
            file.each("Call", function(node)
                local name = is_id(node[1], "pcall") and is_id(node[2], "require") and node[3]
                name = name and name.tag == "String" and name[1]
                -- Own modules only: one missing on purpose (another plugin's) has no file here.
                if name and OWN_ROOTS[name:match("^([%w_]+)/") or ""] and exists(file.root .. "/" .. name .. ".lua") then
                    report(node.line, "require ZenOS's own " .. name .. " plainly: pcall stays only where"
                        .. " ARCHITECTURE.md rule 7 keeps it, with an allow line")
                end
            end)
        end,
    },
    {
        name = "old-brand",
        scopes = { [SHIPPED] = true },
        check = function(file, report)
            -- Translated text only: ids such as zen_ui_* and ZenUIReady are public surface and stay.
            file.each("Call", function(node)
                if not (is_id(node[1], "_") or is_id(node[1], "C_") or is_id(node[1], "N_")) then return end
                for i = 2, #node do
                    if node[i].tag == "String" and node[i][1]:find("Zen%s?UI") then
                        return report(node[i].line, '"Zen UI" is the old name: user-facing text says ZenOS'
                            .. " or Zen Settings")
                    end
                end
            end)
        end,
    },
    { name = "layout", scopes = { [SHIPPED] = true }, check = check_layout },
    { name = "globals", scopes = RUNTIME, check = check_globals },
    { name = "annotation-export", scopes = { [SHIPPED] = true }, check = check_exports },
    { name = "annotation-style", scopes = ALL, check = check_annotation_style },
}

local function split_lines(source)
    local lines = {}
    for line in (source .. "\n"):gmatch("(.-)\r?\n") do lines[#lines + 1] = line end
    if lines[#lines] == "" then lines[#lines] = nil end
    return lines
end

-- `-- lint: allow <rule> <reason>` covers its own line, or the next code line when it stands alone.
local function read_allows(comments, code_lines, last_line, rule_names, add)
    local allows = {}
    for _i, comment in ipairs(comments) do
        local directive = comment.contents:match("^%s*lint:%s*(.-)%s*$")
        if directive then
            local rule, reason = directive:match("^allow%s+(%S+)%s*(.*)$")
            local line = comment.line
            if not rule then
                add(line, "allow", "expected `-- lint: allow <rule> <reason>`")
            elseif not rule_names[rule] then
                add(line, "allow", "unknown rule '" .. rule .. "'")
            elseif reason == "" then
                add(line, "allow", "allowing " .. rule .. " needs a reason")
            else
                local target = line
                if not code_lines[target] then
                    repeat target = target + 1 until code_lines[target] or target > last_line
                end
                allows[target] = allows[target] or {}
                allows[target][rule] = { line = line }
            end
        end
    end
    return allows
end

local function check_file(root, path, scope, out)
    local function add(line, rule, message)
        out[#out + 1] = { path = path, line = line or 1, rule = rule, message = message }
    end
    local handle, open_err = io.open(root .. "/" .. path, "rb")
    if not handle then return add(1, "syntax", "cannot read: " .. tostring(open_err)) end
    local source = handle:read("*a")
    handle:close()

    local chars = decoder.decode(source)
    local ok, ast, comments, code_lines = pcall(parser.parse, chars)
    if not ok then
        local err = ast
        return add(type(err) == "table" and err.line or 1, "syntax", type(err) == "table" and err.msg or tostring(err))
    end

    local by_tag = {}
    index_nodes(ast, by_tag)
    local lines = split_lines(source)
    local file = {
        path = path, scope = scope, root = root, ast = ast, lines = lines, comments = comments, code_lines = code_lines,
        text = function(from, to) return from > to and "" or chars:get_substring(from, to) end,
        each = function(tag, fn)
            for _i, node in ipairs(by_tag[tag] or {}) do fn(node) end
        end,
    }

    local rule_names = {}
    for _i, rule in ipairs(M.rules) do rule_names[rule.name] = true end
    local allows = read_allows(comments, code_lines, #lines, rule_names, add)
    for _i, rule in ipairs(M.rules) do
        if rule.scopes[scope] then
            rule.check(file, function(line, message)
                local allow = allows[line] and allows[line][rule.name]
                if allow then
                    allow.used = true
                else
                    add(line, rule.name, message)
                end
            end)
        end
    end
    for _line, by_rule in pairs(allows) do
        for rule, allow in pairs(by_rule) do
            if not allow.used then add(allow.line, "allow", "nothing to allow: no " .. rule .. " violation here") end
        end
    end
end

-- Violations for root-relative paths, in path, line, rule order.
function M.check(root, paths)
    local out = {}
    for _i, path in ipairs(paths) do
        local scope = scope_of(path)
        if scope then check_file(root, path, scope, out) end
    end
    for i, violation in ipairs(out) do violation.order = i end
    table.sort(out, function(a, b)
        if a.path ~= b.path then return a.path < b.path end
        if a.line ~= b.line then return a.line < b.line end
        if a.rule ~= b.rule then return a.rule < b.rule end
        return a.order < b.order
    end)
    return out
end

function M.format(violation)
    return ("%s:%d: [%s] %s"):format(violation.path, violation.line, violation.rule, violation.message)
end

-- Stored totals, `<rule> <count>` per line: rules that cannot reach 0 yet. No paths, so file moves leave it alone.
function M.read_totals(path)
    local totals = {}
    local handle = io.open(path, "r")
    if not handle then return totals end
    for line in handle:lines() do
        local rule, count = line:match("^([%w%-]+)%s+(%d+)%s*$")
        if rule then totals[rule] = tonumber(count) end
    end
    handle:close()
    return totals
end

-- Output lines and whether the lint passes. A total may only go down, and must follow the count down.
function M.verdict(violations, totals)
    totals = totals or {}
    local counts, lines, ok = {}, {}, true
    for _i, violation in ipairs(violations) do
        counts[violation.rule] = (counts[violation.rule] or 0) + 1
    end
    for _i, violation in ipairs(violations) do
        if counts[violation.rule] > (totals[violation.rule] or 0) then
            lines[#lines + 1] = M.format(violation)
            ok = false
        end
    end
    local stored = {}
    for rule in pairs(totals) do stored[#stored + 1] = rule end
    table.sort(stored)
    for _i, rule in ipairs(stored) do
        local count, total = counts[rule] or 0, totals[rule]
        if count > total then
            lines[#lines + 1] = ("[%s] %d violations, stored total is %d: fix the new ones"):format(rule, count, total)
        elseif count < total then
            lines[#lines + 1] = ("[%s] %d violations, stored total is %d: lower the stored total to %d")
                :format(rule, count, total, count)
            ok = false
        end
    end
    return lines, ok
end

-- CLI: lua conventions.lua [root] [totals file] < root-relative paths, one per line.
local function main(root, totals_path)
    root = root or "."
    local paths = {}
    for path in io.lines() do
        if path ~= "" then paths[#paths + 1] = path end
    end
    local lines, ok = M.verdict(M.check(root, paths), M.read_totals(totals_path or root .. "/tools/lint/totals.txt"))
    for _i, line in ipairs(lines) do io.stdout:write(line, "\n") end
    if not ok then
        io.stdout:write("Convention lint failed. Rules: CONTRIBUTING.md > Conventions\n")
        os.exit(1)
    end
    io.stdout:write(("Convention lint: %d files OK\n"):format(#paths))
end

if arg and arg[0] and arg[0]:find("conventions%.lua$") then main(arg[1], arg[2]) end

return M
