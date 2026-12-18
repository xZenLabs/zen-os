local Sandbox = require("runtime_sandbox")

-- Runtime files the harness cannot require, one reason each.
local NOT_LOADABLE = {
    ["main"] = "boots the plugin when required (fonts into KOReader's fonts dir); main_lifecycle_spec loads it over fakes",
    ["modules/menu/bluetooth_adapters/kindle_ace_cli"] = "script for the Kindle's own luajit: binds libc and ACE symbols at load",
}

-- Module-shaped literals that name no file of ours.
local NOT_OURS = {
    ["modules/ui/feed_view"] = "QuickRSS plugin module",
    ["modules/ui/article_item"] = "QuickRSS plugin module",
    ["modules/vos"] = "Visual Overhaul Suite sentinel in the incompatible-plugins list",
    ["common/quickstart_screen"] = "stale cache eviction in quickstart_screen.lua: the module is common/quickstart/quickstart_screen",
    ["common/quickstart_pages"] = "stale cache eviction in quickstart_screen.lua: the module is common/quickstart/quickstart_pages",
}

local function runtime_files()
    local files = {}
    for line in io.lines(ZenSpec.root .. "/spec/runtime-modules.txt") do
        files[#files + 1] = line:match("^(.-)|")
    end
    return files
end

local function read(path)
    local file = assert(io.open(ZenSpec.root .. "/" .. path, "r"))
    local text = file:read("*a")
    file:close()
    return text
end

describe("runtime tree", function()
    it("loads every module", function()
        local sandbox = Sandbox.enter()
        local failures, listed = {}, {}
        for _i, path in ipairs(runtime_files()) do
            local name = path:gsub("%.lua$", "")
            listed[name] = true
            if not NOT_LOADABLE[name] then
                local ok, err = pcall(require, name)
                if not ok then failures[#failures + 1] = name .. ": " .. tostring(err):match("^[^\n]*") end
            end
        end
        sandbox.leave()
        assert.same({}, failures)
        for name in pairs(NOT_LOADABLE) do
            assert.is_true(listed[name], "exception names no runtime module: " .. name)
        end
    end)

    -- Any quoted common/, config/ or modules/ path: require calls, package.loaded keys,
    -- registry rows, the folder prefixes names are concatenated onto, and file paths
    -- under the plugin root.
    it("names only files that exist in module path literals", function()
        local lfs = require("lfs")
        local missing, foreign = {}, {}
        local function check(path, line, literal)
            local target = ZenSpec.root .. "/" .. literal:gsub("^/", "")
            local found
            if literal:sub(-1) == "/" then
                found = lfs.attributes(target, "mode") == "directory"
            else
                found = lfs.attributes(literal:match("%.%a+$") and target or target .. ".lua", "mode") == "file"
            end
            if NOT_OURS[literal] then
                foreign[literal] = true
            elseif not found then
                missing[#missing + 1] = path .. ":" .. line .. ": " .. literal
            end
        end
        for _i, path in ipairs(runtime_files()) do
            local line = 0
            for code in (read(path):gsub("%-%-%[%[.-%]%]", "") .. "\n"):gmatch("(.-)\n") do
                line = line + 1
                code = code:gsub("%-%-.*$", "")
                for _quote, literal in code:gmatch("([\"'])([%w_./-]+)%1") do
                    local top = literal:match("^/?(%a+)/")
                    if top == "common" or top == "config" or top == "modules" then
                        check(path, line, literal)
                    end
                end
            end
        end
        assert.same({}, missing)
        for literal in pairs(NOT_OURS) do
            assert.is_true(foreign[literal], "exception no longer appears in the runtime tree: " .. literal)
        end
    end)
end)
