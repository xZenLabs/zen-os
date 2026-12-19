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
}
-- Patched by ZenOS at runtime by design (zen_logger wraps the levels): put back after every file.
local RESET = { logger = true }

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

local function leaks_since(snapshot, required)
    local leaks = {}
    diff("_G", snapshot.globals, copy(_G), leaks)
    for name, module in pairs(package.loaded) do
        local before = snapshot.loaded[name]
        if before == nil and required[name] ~= module then
            leaks[#leaks + 1] = ('package.loaded["%s"] stubbed'):format(name)
        elseif before ~= nil and before ~= module then
            leaks[#leaks + 1] = ('package.loaded["%s"] changed'):format(name)
        end
    end
    for name in pairs(snapshot.loaded) do
        if package.loaded[name] == nil then leaks[#leaks + 1] = ('package.loaded["%s"] removed'):format(name) end
    end
    for name, t in pairs(snapshot.tables) do
        if not RESET[name] then diff(name, snapshot.fields[name], copy(t), leaks) end
    end
    table.sort(leaks)
    return leaks
end

return function(busted, restore_file_stubs)
    -- What require put in package.loaded, to tell a module the file loaded from a stub it left.
    local required = setmetatable({}, { __mode = "v" })
    local original_require = require
    _G.require = function(name)
        local module = original_require(name)
        required[name] = module
        return module
    end

    local snapshot
    busted.subscribe({ "file", "start" }, function()
        local tables, fields = watched(), {}
        for name, t in pairs(tables) do fields[name] = copy(t) end
        snapshot = { globals = copy(_G), loaded = copy(package.loaded), tables = tables, fields = fields }
        return nil, true
    end)
    busted.subscribe({ "file", "end" }, function(file)
        restore_file_stubs()
        for name in pairs(RESET) do
            local module, fields = snapshot.tables[name], snapshot.fields[name]
            if module then
                for key in pairs(copy(module)) do module[key] = fields[key] end
                for key, value in pairs(fields) do module[key] = value end
            end
        end
        local leaks = leaks_since(snapshot, required)
        if #leaks > 0 then
            io.stderr:write("LEAK ", file.name, "\n  ", table.concat(leaks, "\n  "), "\n")
        end
        return nil, true
    end)
end
