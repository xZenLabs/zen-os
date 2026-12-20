-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Fails a spec file that leaves shared state changed when it ends. Busted puts _G's and
-- package.loaded's keys back after each file, but not the tables that outlive it (the standard
-- library, modules loaded before it, G_reader_settings), and a stub left in package.loaded still
-- reaches the file's own later tests. ZenSpec.stub/replace/fake undo themselves; anything else
-- needs its own teardown.
local SKIP_MODULES = { "^busted", "^luassert", "^say", "^pl%.", "^mediator", "^term", "^system", "^cliargs", "^luacov",
    "^_G$", "^package$", "^leak_guard$" }
local LIBRARIES = { "string", "table", "math", "os", "io", "coroutine", "debug", "bit", "jit" }

-- Set by loading a library or a ZenOS module, as on a device.
local ALLOWED = {
    ["_G.lfs"] = true, ["_G.lpeg"] = true, ["_G.json"] = true, ["_G.ltn12"] = true, ["_G.nnsvg"] = true,
    ["string.gsplit"] = true, ["table.new"] = true, -- lua-ljsqlite3, kept loaded on purpose (stats_db)
    ["_G.__ZEN_UI_LIBRARY_FONT_CFG"] = true, -- public: set when library_font loads
    ['package.loaded["common/icon_packs"]'] = true, -- public alias icon_packs sets for ZenPM
    ['package.loaded["nnsvg"]'] = true, -- registered by the C library itself
}
-- Patched by ZenOS at runtime by design, put back after every file: zen_logger wraps the levels,
-- on_require's whenLoaded hooks sit in preload until their module loads.
local RESET = { logger = true, ["package.preload"] = true }

local function copy(t)
    local c = {}
    for k, v in next, t do c[k] = v end
    return c
end

local function skipped(name)
    for _i, pattern in ipairs(SKIP_MODULES) do
        if name:find(pattern) then return true end
    end
end

local function watched()
    local settings = rawget(_G, "G_reader_settings")
    local tables = { ["package.preload"] = package.preload, ["package.loaders"] = package.loaders,
        package = package, ["G_reader_settings.data"] = type(settings) == "table" and settings.data or nil }
    for _i, name in ipairs(LIBRARIES) do tables[name] = rawget(_G, name) end
    for name, module in pairs(package.loaded) do
        if type(module) == "table" and not skipped(name) and tables[name] == nil then tables[name] = module end
    end
    return tables
end

local function diff(label, before, after, out)
    local function report(key, what)
        local path = label .. "." .. tostring(key)
        if not ALLOWED[path] then out[#out + 1] = path .. " " .. what end
    end
    for key, value in next, after do
        if before[key] ~= value then report(key, before[key] == nil and "added" or "changed") end
    end
    for key in next, before do
        if after[key] == nil then report(key, "removed") end
    end
end

-- Every module require loaded, to tell one the file loaded (however old) from a stub.
local required = {}

local Guard = {}

function Guard.snapshot()
    local tables, fields = watched(), {}
    for name, t in pairs(tables) do fields[name] = copy(t) end
    return { globals = copy(_G), loaded = copy(package.loaded), tables = tables, fields = fields }
end

function Guard.leaks(snapshot)
    local leaks = {}
    diff("_G", snapshot.globals, copy(_G), leaks)
    -- A module the file reloaded or dropped is no stub; busted puts the old one back.
    for name, module in pairs(package.loaded) do
        local path = ('package.loaded["%s"]'):format(name)
        local loaded = required[name] and required[name][module]
        -- A number or userdata is the marker a failed require leaves.
        local marker = type(module) == "number" or type(module) == "userdata"
        if module ~= snapshot.loaded[name] and not loaded and not marker and not ALLOWED[path] then
            leaks[#leaks + 1] = path .. (snapshot.loaded[name] == nil and " stubbed" or " changed")
        end
    end
    for name, t in pairs(snapshot.tables) do
        if not RESET[name] then diff(name, snapshot.fields[name], copy(t), leaks) end
    end
    table.sort(leaks)
    return leaks
end

function Guard.install(busted, restore_file_stubs)
    local original_require = require
    _G.require = function(name)
        local fresh = not package.loaded[name] -- else require hands back whatever is there, stubs too
        local module = original_require(name)
        if fresh and module ~= nil then
            required[name] = required[name] or setmetatable({}, { __mode = "k" })
            required[name][module] = true
        end
        return module
    end

    local snapshot
    busted.subscribe({ "file", "start" }, function()
        snapshot = Guard.snapshot()
        return nil, true
    end)
    busted.subscribe({ "file", "end" }, function()
        restore_file_stubs()
        for name in pairs(RESET) do
            local module, fields = snapshot.tables[name], snapshot.fields[name]
            if module then
                for key in pairs(copy(module)) do module[key] = fields[key] end
                for key, value in pairs(fields) do module[key] = value end
            end
        end
        local leaks = Guard.leaks(snapshot)
        -- Raised here, busted reports it as an error of the file and the run fails.
        if #leaks > 0 then error("left behind after the file, undo it in teardown or use ZenSpec.stub:\n  "
            .. table.concat(leaks, "\n  "), 0) end
        return nil, true
    end)
end

return Guard
