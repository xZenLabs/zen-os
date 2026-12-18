local root = assert(os.getenv("ZEN_UI_ROOT"), "ZEN_UI_ROOT must point to the ZenOS checkout")

package.path = table.concat({
    root .. "/?.lua",
    root .. "/?/init.lua",
    root .. "/spec/lua/support/?.lua",
    package.path,
}, ";")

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

local function finish_apply(prev_plugin, ok, ...)
    _G.__ZEN_UI_PLUGIN = prev_plugin
    if not ok then error((...), 0) end
    return ...
end

_G.ZenSpec = {
    root = root,
    memorySettings = memory_settings,
    -- The one place specs depend on a feature module's return shape (function, or table with apply).
    -- A given plugin is the active one for the call, like in the area loaders; errors propagate.
    applyFeature = function(name, plugin, ...)
        local feature = require(name)
        local apply = type(feature) == "table" and feature.apply or feature
        if plugin == nil then return apply(nil, ...) end
        local prev_plugin = rawget(_G, "__ZEN_UI_PLUGIN")
        _G.__ZEN_UI_PLUGIN = plugin
        return finish_apply(prev_plugin, pcall(apply, plugin, ...))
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
    unload = function(name)
        package.loaded[name] = nil
        _G[name] = nil
    end,
    replace = function(name, module)
        -- Partial icon-map stubs fall back to the real glyphs.
        if name == "common/ui/icons/inline_icon_map" and type(module) == "table" and not getmetatable(module) then
            setmetatable(module, { __index = dofile(root .. "/common/ui/icons/inline_icon_map.lua") })
        end
        package.loaded[name] = module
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
