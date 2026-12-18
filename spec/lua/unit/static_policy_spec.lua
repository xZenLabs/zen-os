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
    },
}

local EXPECTED = {
    "config/changelog.lua:4: [changelog] entry starts with a capital letter",
    "config/changelog.lua:5: [changelog] entry has no trailing full stop",
    "config/changelog.lua:6: [changelog] write a fix as `Fix: …`",
    "config/changelog.lua:8: [changelog] fixes go last: move this entry above the `Fix: …` lines",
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
    "modules/shell.lua:1: [shell-out] os.execute spawns a process: allow it with the reason it needs a shell",
    "modules/shell.lua:2: [shell-out] io.popen spawns a process: allow it with the reason it needs a shell",
    "spec/lua/planted_spec.lua:2: [gettext-shadow] `_` is gettext: never a loop variable (use `_i`, `_k`, …)",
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

    it("fires every rule on planted files, and an allow line with a reason silences it", function()
        local saved_path = package.path
        package.path = ZenSpec.root .. "/.luarocks/share/lua/5.1/?.lua;" .. package.path
        local lint = dofile(ZenSpec.root .. "/tools/lint/conventions.lua")
        package.path = saved_path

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
end)
