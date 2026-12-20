-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

local root = assert(os.getenv("ZEN_UI_ROOT"), "ZEN_UI_ROOT must point to the ZenOS checkout")

package.path = table.concat({
    root .. "/?.lua",
    root .. "/?/init.lua",
    root .. "/spec/lua/support/?.lua",
    package.path,
}, ";")

-- KOReader's setupkoenv adds ffi.loadlib before anything runs; without it here the first spec that
-- loads it would hand it to every later one.
require("ffi/loadlib")

-- As main.lua does at boot, on every fresh load.
package.preload["common/core/optional_provider"] = function()
    local OptionalProvider = dofile(root .. "/common/core/optional_provider.lua")
    OptionalProvider.register(dofile(root .. "/modules/providers.lua"))
    return OptionalProvider
end

-- Every stub is undone in reverse: one made while a test runs after that test (after the spec's own
-- after_each), any other when its file ends. A value changed again since is left to whoever changed it.
local undo = { test = {}, file = {} }
local scope = "file"

local function set(target, key, value)
    local list = undo[scope]
    list[#list + 1] = { target = target, key = key, old = rawget(target, key), new = value }
    rawset(target, key, value)
end

local function restore(list)
    for i = #list, 1, -1 do
        local entry = list[i]
        if rawget(entry.target, entry.key) == entry.new then rawset(entry.target, entry.key, entry.old) end
        list[i] = nil
    end
end

local FAKES = {
    ["ui/uimanager"] = "fakes/uimanager",
    device = "fakes/device",
    gettext = "fakes/gettext",
    logger = "fakes/logger",
    ["common/core/zen_logger"] = "fakes/logger",
}

local function memory_settings(initial)
    local data = initial or {}
    return {
        data = data,
        readSetting = function(_, key) return data[key] end,
        saveSetting = function(_, key, value) data[key] = value end,
        delSetting = function(_, key) data[key] = nil end,
        isTrue = function(_, key) return data[key] == true end,
        reset = function(_, values) data = values or {} end,
    }
end

_G.ZenSpec = {
    root = root,
    memorySettings = memory_settings,
    -- The one place specs depend on a feature module's return shape, { apply = function(plugin) }.
    -- Without a plugin, the spec's own (ZEN_SPEC_PLUGIN, a spec-only global) is the one applied.
    applyFeature = function(name, plugin, ...)
        if plugin == nil then plugin = rawget(_G, "ZEN_SPEC_PLUGIN") end
        return require(name).apply(plugin, ...)
    end,
    -- At runtime plugin.config is ConfigManager.get(): this config/manager answers with the spec
    -- plugin's config while there is one, else with its own `get`.
    pluginConfig = function(manager)
        local loaded = package.loaded["config/manager"]
        manager = manager or setmetatable({}, { __index = type(loaded) == "table" and loaded or nil })
        local get = manager.get
        manager.get = function(...)
            local plugin = rawget(_G, "ZEN_SPEC_PLUGIN")
            if plugin and plugin.config then return plugin.config end
            if get then return get(...) end
        end
        set(package.loaded, "config/manager", manager)
        return manager
    end,
    -- A boot function for one stretch of the real manifest, first id to last, on a loader of its
    -- own: the run-once guard then belongs to the spec, and a second call proves it.
    featureBoot = function(first_id, last_id)
        local rows, inside = {}, false
        for _i, row in ipairs(require("modules/manifest")) do
            inside = inside or row.id == first_id
            if inside then rows[#rows + 1] = row end
            if row.id == last_id then break end
        end
        assert(#rows > 0 and rows[#rows].id == last_id, "no manifest rows from " .. first_id .. " to " .. last_id)
        local shared = package.loaded["common/core/loader"]
        package.loaded["common/core/loader"] = nil
        local Loader = require("common/core/loader")
        package.loaded["common/core/loader"] = shared
        return function(plugin) return Loader.boot(rows, plugin) end, rows
    end,
    -- Not undone: it asks for a fresh load, and an after_each that unloads is cleaning up.
    unload = function(name)
        package.loaded[name] = nil
        _G[name] = nil
    end,
    -- ZenSpec.stub{ [module name] = module, ... } installs modules; ZenSpec.stub(table or module name,
    -- { field = value }) sets fields. Both are undone like every stub (see `set`).
    stub = function(target, fields)
        if fields == nil then
            for name, module in pairs(target) do ZenSpec.replace(name, module) end
            return target
        end
        if type(target) == "string" then target = require(target) end
        for key, value in pairs(fields) do set(target, key, value) end
        return target
    end,
    -- The shared fake for a module (spec/lua/support/fakes/), installed; `fields` override its defaults.
    fake = function(name, fields)
        local module = require(assert(FAKES[name], "no fake for " .. tostring(name)))(fields)
        ZenSpec.replace(name, module)
        return module
    end,
    replace = function(name, module)
        -- Partial icon-map stubs fall back to the real glyphs.
        if name == "common/ui/icons/inline_icon_map" and type(module) == "table" and not getmetatable(module) then
            setmetatable(module, { __index = dofile(root .. "/common/ui/icons/inline_icon_map.lua") })
        end
        -- Partial stubs keep the real pure helpers.
        local keep = name == "common/ui/icons/icon_utils" and { "pluginDir", "stockDir", "PICKER_EXCLUDED" }
            or name == "common/core/utils" and { "trim", "clamp" }
            or name == "common/core/paths" and { "folderKey" }
        if keep and type(module) == "table" then
            local real = dofile(root .. "/" .. name .. ".lua")
            -- folderKey calls the stub's own normPath.
            if name == "common/core/paths" then real.normPath = rawget(module, "normPath") or real.normPath end
            for _i, key in ipairs(keep) do
                if rawget(module, key) == nil then rawset(module, key, real[key]) end
            end
        end
        set(package.loaded, name, module)
    end,
    -- Real Wi-Fi probe without caching, for specs that flip NetworkMgr state without events.
    uncachedWifiState = function()
        package.loaded["common/device/wifi_state"] = nil
        local WifiState = require("common/device/wifi_state")
        return {
            get = function()
                WifiState.invalidate()
                return WifiState.get()
            end,
            invalidate = function() end,
        }
    end,
    -- Mirrors cover_render_cache:releaseOnFree for RenderCache mocks.
    releaseOnFree = function(cache, widget, path, bb)
        if not widget or not path then return end
        local original_free = widget.free
        widget.free = function(w, ...)
            local result = original_free(w, ...)
            if path then
                cache:releaseShared(path, bb)
                path = nil
            end
            return result
        end
    end,
}

-- Specs assert authored sizes; scale_spec covers the reference conversion.
require("common/ui/scale").REFERENCE = 1

_G.G_reader_settings = memory_settings()

return function(busted)
    local api = busted.executors
    api.before_each(function() scope = "test" end)
    api.after_each(function()
        restore(undo.test)
        scope = "file"
    end)
    require("leak_guard").install(busted, function() restore(undo.file) end)
    return true
end
