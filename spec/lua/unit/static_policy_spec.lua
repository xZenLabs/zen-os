-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Proves each convention-lint rule fires. The real tree is linted by ./luacheck.sh.
local lfs = require("lfs")

local PLANTED = {
    ["_meta.lua"] = { 'return { version = "2.0.0" }' },
    ["modules/bad.lua"] = {
        'local _ = require("gettext")',
        'local tr = require("gettext")',
        'local logger = require("logger")',
        "local function run(_, list)",
        "    for _, item in ipairs(list) do print(item) end",
        "    logger.warn(_(list.name))",
        '    os.execute("sync")',
        '    return io.popen("date"), tr',
        "end",
        "\treturn run ",
        "-- lint: allow no-print",
    },
    ["modules/allowed.lua"] = {
        'local _ = require("gettext")',
        'local tr = require("gettext") -- lint: allow gettext-import planted',
        "-- lint: allow logger planted",
        'local logger = require("logger")',
        "local function run(_, list) -- lint: allow gettext-shadow planted",
        "    -- lint: allow gettext-shadow planted",
        "    for _, item in ipairs(list) do",
        "        print(item) -- lint: allow no-print planted",
        "    end",
        "    logger.warn(_(list.name)) -- lint: allow gettext-literal planted",
        '    os.execute("sync") -- lint: allow shell-out planted',
        "    -- lint: allow shell-out planted",
        '    return io.popen("date"), tr',
        "end",
        "return run",
    },
    ["modules/shell.lua"] = { 'os.execute("sync")', 'return io.popen("date")' },
    ["modules/globals.lua"] = {
        'local zen = rawget(_G, "__ZEN_UI_THING")',
        'rawset(_G, "__zen_ui_lower", zen)',
        '_G.__ZEN_UI_THING = _G["__ZEN_UI_OTHER"]',
        "__ZEN_UI_BARE = true",
        'local names = { "__ZEN_UI_NAMED", "__zen_field_name" }',
        "_G.__ZENOS_REGISTER_HOME_ITEM = zen",
        'return rawget(_G, "__ZEN_UI_KEPT"), names -- lint: allow globals planted',
    },
    ["common/core/state.lua"] = { 'return { legacy = rawget(_G, "__ZEN_UI_LEGACY") }' },
    ["common/layered.lua"] = {
        'local Page = require("modules/settings/page")',
        'local Reader = require("apps/reader/modules/readerui")',
        'local Home = "modules/library/home" -- lint: allow layering planted',
        "return Page, Reader, Home",
    },
    ["config/layered.lua"] = { 'return { file = "modules/settings/page" }' },
    ["modules/paths.lua"] = {
        'local Fix = require("modules/library/patches/fix")',
        'local Old = require("patches/old")',
        'local user_patches = require("datastorage"):getDataDir() .. "/patches/"',
        'local ok, State = pcall(require, "common/core/state")',
        'local ok_feed, Feed = pcall(require, "modules/ui/feed_view")',
        'local ok_lfs, lfs = pcall(require, "libs/libkoreader-lfs")',
        'local ok_kept, Kept = pcall(require, "common/core/state") -- lint: allow pcall-require planted',
        "return Fix, Old, user_patches, ok, State, ok_feed, Feed, ok_lfs, lfs, ok_kept, Kept",
    },
    ["modules/brand.lua"] = {
        'local _ = require("gettext")',
        "local C_ = _.pgettext",
        'local open = _("Open Zen UI Settings")',
        'local tab = C_("Menu", "ZenUI tab")',
        'local plain = _("Zen Settings") .. "Zen UI"',
        'local ids = { action = "zen_ui_library", event = "ZenUIReady", tab = _("zen_ui") }',
        'local kept = _("Migrated from Zen UI") -- lint: allow old-brand names the old product',
        "return open, tab, plain, ids, kept",
    },
    ["modules/vendor/skipped.lua"] = { "\tprint(1) " },
    ["config/changelog.lua"] = {
        "return {",
        '    ["1.0.0"] = { "shipped history is left alone." },',
        '    ["2.0.0"] = {',
        '        "lowercase start",',
        '        "Ends with a full stop.",',
        '        "Fixed the thing",',
        '        "Fix: a real fix",',
        '        "Add a late " .. "feature",',
        "    },",
        "}",
    },
    ["spec/lua/planted_spec.lua"] = {
        "local function stub(_, value) return value end",
        "for _, value in ipairs({}) do print(stub(nil, value)) end",
        "_G.__ZEN_UI_SPEC_ONLY = true",
    },
}

local EXPECTED = {
    "common/layered.lua:1: [layering] common/ and config/ never reach into modules/: move the shared code down,"
        .. " or call it by a name registered with common/core/optional_provider",
    "config/changelog.lua:4: [changelog] entry starts with a capital letter",
    "config/changelog.lua:5: [changelog] entry has no trailing full stop",
    "config/changelog.lua:6: [changelog] write a fix as `Fix: …`",
    "config/changelog.lua:8: [changelog] fixes go last: move this entry above the `Fix: …` lines",
    "config/layered.lua:1: [layering] common/ and config/ never reach into modules/: move the shared code down,"
        .. " or call it by a name registered with common/core/optional_provider",
    'modules/bad.lua:2: [gettext-import] bind gettext only as `local _ = require("gettext")`',
    'modules/bad.lua:3: [logger] log through require("common/core/zen_logger").new(…), not KOReader\'s logger',
    "modules/bad.lua:4: [gettext-shadow] `_` is gettext: never a parameter (use `_i`, `_k`, …)",
    "modules/bad.lua:5: [gettext-shadow] `_` is gettext: never a loop variable (use `_i`, `_k`, …)",
    "modules/bad.lua:5: [no-print] no print() in runtime code: use the logger",
    "modules/bad.lua:6: [gettext-literal] `_()` takes one plain string literal, or extraction misses it",
    "modules/bad.lua:7: [shell-out] os.execute spawns a process: allow it with the reason it needs a shell",
    "modules/bad.lua:8: [shell-out] io.popen spawns a process: allow it with the reason it needs a shell",
    "modules/bad.lua:10: [whitespace] tab character: indent with 4 spaces",
    "modules/bad.lua:10: [whitespace] trailing whitespace",
    "modules/bad.lua:11: [allow] allowing no-print needs a reason",
    'modules/brand.lua:3: [old-brand] "Zen UI" is the old name: user-facing text says ZenOS or Zen Settings',
    'modules/brand.lua:4: [old-brand] "Zen UI" is the old name: user-facing text says ZenOS or Zen Settings',
    "modules/globals.lua:1: [globals] `__ZEN_UI_THING` as a global: ZenOS state is a field of common/core/state",
    "modules/globals.lua:2: [globals] `__zen_ui_lower` as a global: ZenOS state is a field of common/core/state",
    "modules/globals.lua:3: [globals] `__ZEN_UI_THING` as a global: ZenOS state is a field of common/core/state",
    "modules/globals.lua:3: [globals] `__ZEN_UI_OTHER` as a global: ZenOS state is a field of common/core/state",
    "modules/globals.lua:4: [globals] `__ZEN_UI_BARE` as a global: ZenOS state is a field of common/core/state",
    "modules/globals.lua:5: [globals] `__ZEN_UI_NAMED` as a global: ZenOS state is a field of common/core/state",
    "modules/paths.lua:1: [patches-path] no patches/ folder any more: name the module where it lives now",
    "modules/paths.lua:2: [patches-path] no patches/ folder any more: name the module where it lives now",
    "modules/paths.lua:4: [pcall-require] require ZenOS's own common/core/state plainly: pcall stays only where"
        .. " ARCHITECTURE.md rule 7 keeps it, with an allow line",
    "modules/shell.lua:1: [shell-out] os.execute spawns a process: allow it with the reason it needs a shell",
    "modules/shell.lua:2: [shell-out] io.popen spawns a process: allow it with the reason it needs a shell",
    "spec/lua/planted_spec.lua:2: [gettext-shadow] `_` is gettext: never a loop variable (use `_i`, `_k`, …)",
}

-- One of each thing the layout rule accepts, and one of each it refuses.
local LAYOUT_PLANTED = {
    ["modules/manifest.lua"] = {
        "return {",
        '    { id = "known", file = "modules/library/known" },',
        '    { id = "member", file = "modules/library/browser/member" },',
        '    { id = "ghost", file = "modules/library/ghost" },',
        '    { id = "part", file = "modules/library/known/part" },',
        '    { id = "helper", file = "modules/library/metadata/helper" },',
        '    { id = "tabs", file = "modules/interface/menu_tabs" },',
        "}",
    },
    ["modules/library/known.lua"] = { "return {}" },
    ["modules/library/known/part.lua"] = { "return {}" },
    ["modules/library/unlisted.lua"] = { "return {}" },
    ["modules/library/loose/thing.lua"] = { "return {}" },
    ["modules/library/browser/member.lua"] = { "return {}" },
    ["modules/library/browser/member/part.lua"] = { "return {}" },
    ["modules/library/browser/unlisted.lua"] = { "return {}" },
    ["modules/library/browser/orphan/part.lua"] = { "return {}" },
    ["modules/library/metadata/helper.lua"] = { "return {}" },
    ["modules/interface/menu_tabs.lua"] = { "return {}" },
    ["modules/settings/anything.lua"] = { "return {}" },
    ["modules/settings/sections/one.lua"] = { "return {}" },
    ["modules/settings/extra/one.lua"] = { "return {}" },
    ["modules/elsewhere/one.lua"] = { "return {}" },
}

local LAYOUT_EXPECTED = {
    "modules/elsewhere/one.lua:1: [layout] modules/elsewhere/ is not an area (ARCHITECTURE.md > Layout)",
    "modules/library/browser/orphan/part.lua:1: [layout] modules/library/browser/orphan/ holds a member's parts,"
        .. " and there is no orphan.lua beside it",
    "modules/library/browser/unlisted.lua:1: [layout] group member without a row in modules/manifest.lua",
    "modules/library/loose/thing.lua:1: [layout] modules/library/loose/ has no loose.lua beside it to be the"
        .. " parts of, and is no group or library in ARCHITECTURE.md",
    "modules/library/unlisted.lua:1: [layout] feature without a row in modules/manifest.lua",
    "modules/manifest.lua:1: [layout] ARCHITECTURE.md lists modules/reader/extras/ as a group,"
        .. " tools/lint/conventions.lua does not",
    "modules/manifest.lua:1: [layout] ARCHITECTURE.md does not list the group modules/system/wifi/",
    "modules/manifest.lua:4: [layout] no file at modules/library/ghost.lua",
    "modules/manifest.lua:5: [layout] modules/library/known/part is not a feature:"
        .. " rows name a file at an area root or in a group",
    "modules/manifest.lua:6: [layout] modules/library/metadata/helper is not a feature:"
        .. " rows name a file at an area root or in a group",
    "modules/manifest.lua:7: [layout] modules/interface/menu_tabs is a support file in ARCHITECTURE.md, not a feature",
    "modules/settings/extra/one.lua:1: [layout] modules/settings/extra/ has no extra.lua beside it to be the"
        .. " parts of, and is no group or library in ARCHITECTURE.md",
}

describe("convention lint", function()
    local root, made

    local function plant(path, lines)
        local dir = root
        for part in path:gmatch("([^/]+)/") do
            dir = dir .. "/" .. part
            if lfs.mkdir(dir) then made[#made + 1] = dir end
        end
        local file = assert(io.open(root .. "/" .. path, "w"))
        file:write(table.concat(lines, "\n"), "\n")
        file:close()
        made[#made + 1] = root .. "/" .. path
    end

    before_each(function()
        root, made = os.tmpname(), {}
        os.remove(root)
        assert(lfs.mkdir(root))
    end)

    after_each(function()
        for i = #made, 1, -1 do
            if not os.remove(made[i]) then lfs.rmdir(made[i]) end
        end
        lfs.rmdir(root)
    end)

    local function load_lint()
        local saved_path = package.path
        package.path = ZenSpec.root .. "/.luarocks/share/lua/5.1/?.lua;" .. package.path
        local lint = dofile(ZenSpec.root .. "/tools/lint/conventions.lua")
        package.path = saved_path
        return lint
    end

    it("fires every rule on planted files, and an allow line with a reason silences it", function()
        local lint = load_lint()
        lint.annotated = {} -- the planted common/core/state.lua is no module to annotate

        local paths = {}
        for path, lines in pairs(PLANTED) do
            plant(path, lines)
            paths[#paths + 1] = path
        end
        local lines, ok = lint.verdict(lint.check(root, paths))
        assert.same(EXPECTED, lines)
        assert.is_false(ok)

        -- A stored total hides exactly that many, fails when the count rises, and must follow it down.
        local shell = lint.check(root, { "modules/shell.lua" })
        assert.same({ {}, true }, { lint.verdict(shell, { ["shell-out"] = 2 }) })
        lines, ok = lint.verdict(shell, { ["shell-out"] = 1 })
        assert.equals("[shell-out] 2 violations, stored total is 1: fix the new ones", lines[3])
        assert.is_false(ok)
        assert.same({ { "[shell-out] 2 violations, stored total is 3: lower the stored total to 2" }, false },
            { lint.verdict(shell, { ["shell-out"] = 3 }) })
    end)

    it("holds exported functions and module tables in switched-on folders to annotations", function()
        local lint = load_lint()
        lint.annotated = { "common/" }
        local planted = {
            ["common/typed.lua"] = {
                "---@class ZenTyped",
                "local M = {}",
                "---@param a string",
                "---@return string",
                "function M.done(a) return a end",
                "function M.bare(a, ...) return a end",
                "---@param b number",
                "function M:method(b, c) end",
                "function M.none() end",
                "local function helper(x) return x end",
                "if helper then function M.nested(d) end end",
                "local Inner = {}", -- file-local: not an export
                "function Inner.free(e) return e end",
                "local function quiet(t) t.x = 1 end",
                "---@param t table",
                "function M.relay(t) return quiet(t) end", -- tail calls of void functions return nothing
                "---@param f number",
                "function M:poke(f) return self:method(f, f) end",
                "---@param g table",
                "function M.outside(g) return g:run() end",
                "---@param h table",
                "function M.valued(h) return helper(h) end",
                "---@return nil",
                "local function tagged(k) return k:go() end",
                "---@param k table",
                "function M.through(k) return tagged(k) end",
                "return M",
            },
            ["common/untyped.lua"] = { "local M = {}", "return M" },
            ["common/literal.lua"] = { "return { a = 1 }" },
            ["common/returns_function.lua"] = { "local function make(a) return a end", "return make" },
            ["config/off.lua"] = { "local M = {}", "function M.x(a) return a end", "return M" },
        }
        local paths = {}
        for path, lines in pairs(planted) do
            plant(path, lines)
            paths[#paths + 1] = path
        end
        local lines, ok = lint.verdict(lint.check(root, paths))
        assert.same({
            "common/literal.lua:1: [annotation-export] module table without `---@class Zen<Name>`",
            "common/typed.lua:6: [annotation-export] M.bare has no `---@param a`",
            "common/typed.lua:6: [annotation-export] M.bare has no `---@param ...`",
            "common/typed.lua:6: [annotation-export] M.bare returns a value and has no `---@return`",
            "common/typed.lua:8: [annotation-export] M:method has no `---@param c`",
            "common/typed.lua:11: [annotation-export] M.nested has no `---@param d`",
            "common/typed.lua:20: [annotation-export] M.outside returns a value and has no `---@return`",
            "common/typed.lua:22: [annotation-export] M.valued returns a value and has no `---@return`",
            "common/untyped.lua:1: [annotation-export] module table without `---@class Zen<Name>`",
        }, lines)
        assert.is_false(ok)
    end)

    it("holds annotations to ---@tag, and a diagnostic disable to a reason", function()
        local lint = load_lint()
        plant("modules/styled.lua", {
            "--- @param a string",
            "-- @return string",
            "--@class ZenStyled",
            "---@tparam string a",
            "---@param a string",
            "-- @2x icons stay prose",
            "---@diagnostic disable-next-line: need-check-nil",
            "---@diagnostic disable-next-line: need-check-nil, undefined-field",
            "---@diagnostic disable-next-line: need-check-nil -- set by init()",
            "---@diagnostic disable",
            "---@diagnostic enable",
            "return function(a) return a end",
        })
        plant("spec/lua/styled_spec.lua", { "--- @type string", "return 1" })
        local lines, ok = lint.verdict(lint.check(root, { "modules/styled.lua", "spec/lua/styled_spec.lua" }))
        local style = "write `---@%s`: three dashes, no space"
        local reason = "`---@diagnostic disable` needs a reason after the codes, on the same line"
        assert.same({
            "modules/styled.lua:1: [annotation-style] " .. style:format("param"),
            "modules/styled.lua:2: [annotation-style] " .. style:format("return"),
            "modules/styled.lua:3: [annotation-style] " .. style:format("class"),
            "modules/styled.lua:4: [annotation-style] LDoc @tparam: write `---@param name type` or `---@return type`",
            "modules/styled.lua:7: [annotation-style] " .. reason,
            "modules/styled.lua:8: [annotation-style] " .. reason,
            "modules/styled.lua:10: [annotation-style] " .. reason,
            "spec/lua/styled_spec.lua:1: [annotation-style] " .. style:format("type"),
        }, lines)
        assert.is_false(ok)
    end)

    it("fires the layout rule on a planted modules tree", function()
        local lint = load_lint()
        -- The lint's own list as the architecture table, less one group and plus one unknown.
        local map = { "| Folder | Kind | Holds |", "|---|---|---|", "| `modules/reader/extras/` | group | |" }
        for area, folders in pairs(lint.layout) do
            for folder, kind in pairs(folders) do
                if area .. "/" .. folder ~= "system/wifi" then
                    map[#map + 1] = ("| `modules/%s/%s/` | %s | |"):format(area, folder, kind)
                end
            end
        end
        for area, names in pairs(lint.support) do
            for name in pairs(names) do map[#map + 1] = ("| `modules/%s/%s.lua` | support | |"):format(area, name) end
        end
        plant("ARCHITECTURE.md", map)

        local paths = {}
        for path, lines in pairs(LAYOUT_PLANTED) do
            plant(path, lines)
            paths[#paths + 1] = path
        end
        local lines, ok = lint.verdict(lint.check(root, paths))
        assert.same(LAYOUT_EXPECTED, lines)
        assert.is_false(ok)
    end)
end)
