-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Finding and toggling the other plugins some buttons drive.
return function(ctx)
    local Event = require("ui/event")
    local UIManager = require("ui/uimanager")
    local zen_plugin = ctx.plugin
    local filebrowserplus_slots = { "FilebrowserPlus", "filebrowserplus" }

    local function hasPlugin(name)
        local meta = zen_plugin.config and zen_plugin.config._meta
        local installed = type(meta) == "table" and meta.installed_plugins
        return type(installed) ~= "table" or installed[name:lower()] == true
    end

    local function hasAnyPlugin(slots)
        for _i, slot in ipairs(slots) do
            if hasPlugin(slot) then return true end
        end
        return false
    end

    local filebrowser_plugins = {
        {
            slots = { "filebrowser" },
            key = "filebrowser",
            pid_path = "/tmp/filebrowser_koreader.pid",
            toggle = "onToggleFilebrowser",
        },
        {
            slots = filebrowserplus_slots,
            key = "filebrowserplus",
            pid_path = "/tmp/filebrowserplus_koreader.pid",
            toggle = "onToggleFilebrowserPlusServer",
            event = "ToggleFilebrowserPlusServer",
        },
    }

    local function getActiveUI()
        local ok_f, FileManager = pcall(require, "apps/filemanager/filemanager")
        local ok_r, ReaderUI = pcall(require, "apps/reader/readerui")
        return (ok_f and FileManager.instance) or (ok_r and ReaderUI.instance)
    end

    local function hasLoadedPluginSlot(slots)
        local ui = getActiveUI()
        if not ui then return false end
        for _i, slot in ipairs(slots) do
            if ui[slot] ~= nil then return true end
        end
        return false
    end

    local function isCallable(value)
        if type(value) == "function" then return true end
        local mt = type(value) == "table" and getmetatable(value) or nil
        return type(mt) == "table" and type(mt.__call) == "function"
    end

    local function getLoadedPlugin(candidate)
        local ok_loader, loader = pcall(require, "pluginloader")
        if not ok_loader or not loader then return nil end
        local loaded = loader.loaded_plugins
        if type(loaded) == "table" then
            local plugin = loaded[candidate.key]
            for _i, slot in ipairs(candidate.slots) do
                plugin = plugin or loaded[slot]
            end
            if type(plugin) == "table" then return plugin end
        end
        if type(loader.getPluginInstance) == "function" then
            local ok_plugin, plugin = pcall(loader.getPluginInstance, loader, candidate.key)
            if ok_plugin and type(plugin) == "table" then return plugin end
        end
        return nil
    end

    local function getCandidatePlugin(candidate)
        local ui = getActiveUI()
        if ui then
            for _i, slot in ipairs(candidate.slots) do
                if ui[slot] then return ui[slot] end
            end
        end
        return getLoadedPlugin(candidate)
    end

    -- Target: https://github.com/victoria-riley-barnett/koreader-tailscale
    local tailscale_plugin = {
        slots = { "tailscale" },
        key = "tailscale",
        toggle = "onToggleTailscale",
    }

    local function getTailscalePlugin()
        local plugin = getCandidatePlugin(tailscale_plugin)
        if plugin and isCallable(plugin[tailscale_plugin.toggle]) then
            return plugin
        end
    end

    local function isTailscaleRunning(plugin)
        if not (plugin and isCallable(plugin.isRunning)) then return false end
        local ok, running = pcall(plugin.isRunning, plugin)
        return ok and running == true
    end

    -- Plugin 1.3+ autostarts the daemon even when the node is off; its toggle acts on the backend state.
    local function isTailscaleConnected(plugin)
        if not isTailscaleRunning(plugin) then return false end
        if not isCallable(plugin.getCachedBackendState) then return true end
        local ok, state = pcall(plugin.getCachedBackendState, plugin)
        return ok and state == "Running"
    end

    local zenfm_plugin = {
        slots = { "zenfm" },
        key = "zenfm",
    }

    local function getZenFMPlugin()
        local plugin = getCandidatePlugin(zenfm_plugin)
        if plugin and plugin.daemon and isCallable(plugin.daemon.status) then
            return plugin
        end
    end

    local function isZenFMRunning()
        local plugin = getZenFMPlugin()
        if not plugin then return false end
        local ok_running, running = pcall(plugin.daemon.status, plugin.daemon)
        return ok_running and running == true
    end

    local function getFilebrowserPlugin(prefer_running)
        local prefer_plus = hasLoadedPluginSlot(filebrowserplus_slots)
        local fallback
        local plus_fallback
        for _i, candidate in ipairs(filebrowser_plugins) do
            local plugin = getCandidatePlugin(candidate)
            if plugin then
                if prefer_running and type(plugin.isRunning) == "function" and plugin:isRunning() then
                    return plugin, candidate
                end
                if isCallable(plugin[candidate.toggle]) then
                    if candidate.key == "filebrowserplus" then
                        plus_fallback = plus_fallback or { plugin, candidate }
                    elseif fallback == nil then
                        fallback = { plugin, candidate }
                    end
                end
            end
        end
        if prefer_plus and plus_fallback then
            return plus_fallback[1], plus_fallback[2]
        end
        if fallback then
            return fallback[1], fallback[2]
        end
        if plus_fallback then
            return plus_fallback[1], plus_fallback[2]
        end
        return nil
    end

    local function toggleFilebrowserPlugin(plugin, candidate)
        if plugin and candidate and isCallable(plugin[candidate.toggle]) then
            plugin[candidate.toggle](plugin)
            return true
        end
        if candidate and candidate.event then
            UIManager:broadcastEvent(Event:new(candidate.event))
            return true
        end
        return false
    end

    ctx.hasPlugin, ctx.hasAnyPlugin, ctx.isCallable = hasPlugin, hasAnyPlugin, isCallable
    ctx.getActiveUI, ctx.getCandidatePlugin = getActiveUI, getCandidatePlugin
    ctx.filebrowser_plugins, ctx.getFilebrowserPlugin, ctx.toggleFilebrowserPlugin =
        filebrowser_plugins, getFilebrowserPlugin, toggleFilebrowserPlugin
    ctx.getTailscalePlugin, ctx.isTailscaleRunning, ctx.isTailscaleConnected =
        getTailscalePlugin, isTailscaleRunning, isTailscaleConnected
    ctx.zenfm_plugin, ctx.isZenFMRunning = zenfm_plugin, isZenFMRunning
end
