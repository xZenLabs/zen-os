-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- The real KOReader frontend over a fake device and a private data dir, so ZenOS
-- modules load as shipped. leave() puts the module tables, _G and the disk back.
require("ffi/loadlib")

local Sandbox = {}

local function no() return false end
local answers_no = { __index = function() return no end }

local function fake_device()
    local screen = setmetatable({
        getWidth = function() return 600 end,
        getHeight = function() return 800 end,
        getSize = function() return { w = 600, h = 800 } end,
        getDPI = function() return 160 end,
        scaleBySize = function(_self, size) return size end,
        scaleByDPI = function(_self, size) return size end,
        getRotationMode = function() return 0 end,
        getScreenMode = function() return "portrait" end,
    }, answers_no)
    return setmetatable({
        model = "spec",
        screen = screen,
        input = setmetatable({ group = {} }, answers_no),
    }, answers_no)
end

-- KOReader's module caches KO_HOME, which the whole suite shares: bind a second copy to dir.
local function private_datastorage(dir)
    local chunk = assert(loadfile(assert(package.searchpath("datastorage", package.path))))
    local private_os = setmetatable({
        getenv = function(name)
            if name == "KO_HOME" then return dir end
            return os.getenv(name)
        end,
    }, { __index = os })
    setfenv(chunk, setmetatable({ os = private_os }, { __index = _G }))
    return chunk()
end

local function remove_tree(lfs, path)
    if lfs.symlinkattributes(path, "mode") == "directory" then
        for entry in lfs.dir(path) do
            if entry ~= "." and entry ~= ".." then remove_tree(lfs, path .. "/" .. entry) end
        end
        lfs.rmdir(path)
    else
        os.remove(path)
    end
end

local function restore(live, saved)
    for key in pairs(live) do
        if saved[key] == nil then rawset(live, key, nil) end
    end
    for key, value in pairs(saved) do rawset(live, key, value) end
end

function Sandbox.enter()
    local loaded, preload, loaders, globals = {}, {}, {}, {}
    for name, module in pairs(package.loaded) do loaded[name] = module end
    for name, loader in pairs(package.preload) do preload[name] = loader end
    for i, searcher in ipairs(package.loaders) do loaders[i] = searcher end
    for key, value in next, _G do globals[key] = value end
    -- ZenOS state that used to live in _G goes back too.
    local state, fields = package.loaded["common/core/state"], {}
    for key, value in pairs(state or {}) do fields[key] = value end

    local lfs = require("libs/libkoreader-lfs")
    local dir = os.tmpname()
    os.remove(dir)
    assert(lfs.mkdir(dir))
    package.loaded.datastorage = private_datastorage(dir)
    _G.G_defaults = require("luadefaults"):open()
    _G.G_reader_settings = require("luasettings"):open(dir .. "/settings.reader.lua")
    local device = fake_device()
    package.loaded.device = device
    -- Fonts and documents ask CanvasContext, not Device.
    package.loaded["document/canvascontext"] = nil
    require("document/canvascontext"):init(device)

    return {
        dir = dir,
        device = device,
        leave = function()
            restore(package.loaded, loaded)
            restore(package.preload, preload)
            restore(package.loaders, loaders)
            restore(_G, globals)
            if state then restore(state, fields) end
            remove_tree(lfs, dir)
        end,
    }
end

return Sandbox
