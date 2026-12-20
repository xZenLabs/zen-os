-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Once-per-process start-up that main.lua runs as it loads: icons, bundled fonts, the timer guard.
local logger = require("common/core/zen_logger").new("common/core/boot")

---@class ZenBoot
local M = {}

-- Copy bundled fonts into KOReader's fonts dir so they load natively on startup.
local function install_fonts()
    local ok_fl, FontList = pcall(require, "fontlist")
    if not (ok_fl and FontList) then return end
    local LibraryFontPath = require("common/ui/fonts/library_font_path")
    FontList:getFontList()  -- ensure fontlist + fontinfo initialized
    local added = LibraryFontPath.installBundled(FontList)
    if next(added) then
        -- First install (or copy fallback): register into fontnames/CRE now.
        local names = FontList.fontnames
        local cre = package.loaded["libs/libkoreader-cre"]
        for path in pairs(added) do
            -- Last-file startup initializes CRE before plugins load.
            if cre then pcall(cre.registerFont, path) end
            for _j, v in ipairs(FontList.fontinfo[path]) do
                local nlist = names[v.name] or {}
                names[v.name] = nlist
                table.insert(nlist, v)
            end
        end
        table.sort(FontList.fontlist)
        if cre then pcall(cre.regularizeRegisteredFontsWeights, false) end
    end
    local ok_font, Font = pcall(require, "ui/font")
    if ok_font and Font then
        LibraryFontPath.registerFontAliases(Font, FontList)
    end
end

-- Icons and fonts, before any feature draws. Returns the Zen Settings tab's update icon.
---@param config ZenConfig
---@param plugin_root? string
---@return string?
function M.install(config, plugin_root)
    -- Preserve ZenOS's existing cache registration and navbar icon sync behavior.
    require("common/ui/icons/inject_icons")
    local icon_utils = require("common/ui/icons/icon_utils")
    if plugin_root then
        -- Fixed Zen controls use private aliases that icon packs cannot name.
        local zen_icon = plugin_root .. "/icons/zen_ui.svg"
        icon_utils.overrideIcons({
            ["notice-info"]      = zen_icon,
            ["notice-question"]  = zen_icon,
            ["_zen_settings_tab"] = zen_icon,
            ["_zen_quickstart"]   = zen_icon,
        }, false)
        install_fonts()
    end
    -- Custom packs are an additional first-priority layer over the existing loader.
    require("common/ui/icons/icon_packs").initialize(config)
    require("common/ui/glyph_icons").install()
    return icon_utils.resolveIcon(icon_utils.pluginDir(), "zen_ui_update")
end

-- Defensive nil-action guard: prevent UIManager:scheduleIn/nextTick(nil) crashes.
-- Logs a traceback so the real culprit can be identified; catches bugs in ZenOS *and* in
-- KOReader sync plugins (which share the same UIManager).
function M.guardTimers()
    if rawget(_G, "__zen_ui_uimgr_guard") then return end
    _G.__zen_ui_uimgr_guard = true
    local ok_um, UIManager = pcall(require, "ui/uimanager")
    if not (ok_um and UIManager) then return end
    local function guard(name, orig, action_arg)
        return function(self, ...)
            if select(action_arg, ...) == nil then
                logger.warn("UIManager:" .. name .. "(nil) suppressed\n" ..
                    (debug and debug.traceback and debug.traceback("", 2) or ""))
                return
            end
            return orig(self, ...)
        end
    end
    UIManager.scheduleIn = guard("scheduleIn", UIManager.scheduleIn, 2)
    UIManager.nextTick = guard("nextTick", UIManager.nextTick, 1)
end

return M
