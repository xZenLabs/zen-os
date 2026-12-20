-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- When the PIN is asked: at startup, after sleep or on demand, with exceptions for the next time.
local _ = require("gettext")
local time = require("ui/time")
local Pin = require("modules/system/lockdown_mode/pin")

local M = {}
local WARN_AFTER = 8 -- wrong PINs since the last unlock

local locked = false -- stays set while asleep, when the keypad makes way for the sleep screen
local slept_at

local function notify(text)
    local Notification = require("ui/widget/notification")
    Notification:notify(text, Notification.SOURCE_ALWAYS_SHOW)
end

---@param cfg ZenConfig.Pin
---@return boolean
function M.isEnabled(cfg)
    return cfg.enabled == true and Pin.configured(cfg)
end

-- Whether `when` ("on_boot" or "on_wake") asks for the PIN; next_lock turns one time around.
local function asks(cfg, when)
    if not Pin.configured(cfg) then return false end
    if cfg.next_lock == "ask" then return true end
    return M.isEnabled(cfg) and cfg[when] ~= false, cfg.next_lock == "skip"
end

-- Whether the device asks after the next sleep.
---@param cfg ZenConfig.Pin
---@return boolean
function M.asksNext(cfg)
    local ask, skip = asks(cfg, "on_wake")
    return ask and not skip
end

---@return boolean
function M.isLocked() return locked end

---@param plugin ZenPlugin
---@return boolean
function M.lock(plugin)
    local cfg = plugin.config.pin
    if not Pin.configured(cfg) or not Pin.supported() then return false end
    locked = true
    Pin.lock(cfg, {
        failed = function(waiting)
            cfg.failed = (cfg.failed or 0) + 1
            if waiting then plugin:saveConfig() end
        end,
        done = function()
            locked = false
            local failed = cfg.failed or 0
            if failed == 0 then return end
            cfg.failed = nil
            plugin:saveConfig()
            if failed < WARN_AFTER then return end
            require("ui/uimanager"):show(require("ui/widget/infomessage"):new{
                icon = "notice-warning",
                text = require("ffi/util").template(_("Wrong PINs entered since the last unlock: %1"), failed),
            })
        end,
    })
    return true
end

function M.unlock()
    if locked then Pin.unlock() end
    locked = false
end

-- Asks if it is due; returns true when it did. Uses up the exception for this time.
local function ask_if_due(plugin, when)
    local cfg = plugin.config.pin
    local ask, skip = asks(cfg, when)
    if not ask then return false end
    if cfg.next_lock then
        cfg.next_lock = nil
        plugin:saveConfig()
    end
    return not skip and M.lock(plugin)
end

---@param plugin ZenPlugin
function M.startup(plugin)
    if M.isEnabled(plugin.config.pin) then M.publish(plugin) end
    ask_if_due(plugin, "on_boot")
end

---@param plugin ZenPlugin
function M.suspend(plugin)
    local cfg = plugin.config.pin
    slept_at = not locked and time.boottime_or_realtime_coarse() or nil
    if locked or M.asksNext(cfg) then Pin.suspend(cfg) end
end

---@param plugin ZenPlugin
function M.resume(plugin)
    if locked then M.lock(plugin) return end
    local cfg = plugin.config.pin
    local grace = tonumber(cfg.grace) or 0
    local short = grace > 0 and cfg.next_lock ~= "ask" and slept_at
        and time.to_s(time.boottime_or_realtime_coarse() - slept_at) <= grace
    if short or not ask_if_due(plugin, "on_wake") then Pin.release() end
end

---@param plugin ZenPlugin
---@param on boolean
function M.setEnabled(plugin, on)
    local cfg = plugin.config.pin
    cfg.enabled, cfg.next_lock = on, nil
    if on then M.publish(plugin) else M.unlock() end
    plugin:saveConfig()
end

-- For Settings, Controls and actions: sets a PIN first when there is none, and asks for it before turning off.
-- Without after (an action) a notification says what changed; Settings and Controls show it themselves.
---@param plugin ZenPlugin
---@param on? boolean
---@param after? fun()
function M.toggle(plugin, on, after)
    local cfg = plugin.config.pin
    if on == nil then on = not M.isEnabled(cfg) end
    local function apply()
        M.setEnabled(plugin, on)
        if after then after() else notify(on and _("Screen lock PIN on") or _("Screen lock PIN off")) end
    end
    if on and not Pin.configured(cfg) then Pin.setup(cfg, apply)
    elseif on then apply()
    else Pin.verify(cfg, apply) end
end

-- Turns the next lock around, once: asks when it would not, or the other way.
---@param plugin ZenPlugin
---@param after? fun()
function M.toggleNext(plugin, after)
    local cfg = plugin.config.pin
    local function apply()
        if cfg.next_lock then cfg.next_lock = nil
        else cfg.next_lock = M.asksNext(cfg) and "skip" or "ask" end
        plugin:saveConfig()
        if after then return after() end
        notify(M.asksNext(cfg) and _("The next lock asks for the PIN") or _("The next lock does not ask for a PIN"))
    end
    if Pin.configured(cfg) then apply() else Pin.setup(cfg, apply) end
end

---@param plugin ZenPlugin
function M.lockNow(plugin)
    if not M.lock(plugin) then notify(_("Set a PIN in Zen Settings > General > Screen lock PIN")) end
end

local function restart_unlocked(plugin)
    plugin.config.pin.next_lock = "skip"
    plugin:saveConfig()
    require("common/core/restart").request()
end

-- KOReader's exit menu.
---@param plugin ZenPlugin
---@param menu_items table<string, ZenSettingsItem>
function M.addToMainMenu(plugin, menu_items)
    local cfg = plugin.config.pin
    if not M.isEnabled(cfg) then return end
    menu_items.zen_lock = { sorting_hint = "exit_menu", text = _("Lock"), callback = function() M.lockNow(plugin) end }
    if cfg.on_boot ~= false and require("device"):canRestart() then
        menu_items.zen_restart_unlocked = { sorting_hint = "exit_menu",
            text = _("Restart KOReader (skip lock screen)"), callback = function() restart_unlocked(plugin) end }
    end
end

-- Keyboard shortcuts, and the API other plugins use with ScreenLockPin. An installed ScreenLockPin keeps its own.
local published
---@param plugin ZenPlugin
function M.publish(plugin)
    if published then return end
    published = true
    local handlers = require("ui/uimanager").event_handlers or {}
    local default = handlers.__default__ ---@type fun(event: any)
    handlers.__default__ = function(event)
        if type(event) == "table" and event.handler == "onKeyPress" and M.isEnabled(plugin.config.pin) then
            local key = event.args[1]
            if key and (key:match({ "Ctrl", "Alt", "L" }) or key:match({ "Alt", "Shift", "L" })) then return M.lock(plugin) end
        end
        return default(event)
    end
    local Share = require("pluginshare")
    if Share.screen_lock_pin then return end
    local function cfg() return plugin.config.pin end
    Share.screen_lock_pin = {
        isEnabled = function() return M.isEnabled(cfg()) end,
        isLocked = M.isLocked,
        willLockOnBoot = function() return M.isEnabled(cfg()) and cfg().on_boot ~= false end,
        willLockOnWakeup = function() return M.isEnabled(cfg()) and cfg().on_wake ~= false end,
        enable = function() if Pin.configured(cfg()) then M.setEnabled(plugin, true) end end,
        disable = function() M.setEnabled(plugin, false) end,
        disableNext = function()
            cfg().next_lock = cfg().next_lock ~= "skip" and "skip" or nil
            plugin:saveConfig()
            return cfg().next_lock == "skip"
        end,
        toggleEnabled = function(self) if self.isEnabled() then self:disable() else self:enable() end end,
        lock = function() M.lock(plugin) end,
        unlock = function() M.unlock() end,
    }
end

return M
