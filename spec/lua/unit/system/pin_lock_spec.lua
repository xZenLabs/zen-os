-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

describe("PIN lock", function()
    local LOCK = "modules/system/lockdown_mode/pin_lock"
    local Lock, plugin, cfg, now, prompt, calls, shown, share, handlers, passed

    before_each(function()
        now, prompt, calls, shown, share, passed = 1000, nil, {}, {}, {}, 0
        handlers = { __default__ = function() passed = passed + 1 end }
        local function called(name) return function() calls[#calls + 1] = name end end
        ZenSpec.fake("gettext")
        ZenSpec.replace("ui/time", {
            boottime_or_realtime_coarse = function() return now end,
            to_s = function(value) return value end,
        })
        ZenSpec.replace("ui/uimanager", { event_handlers = handlers, show = function(_self, w) shown[#shown + 1] = w.text end })
        ZenSpec.replace("ui/widget/infomessage", { new = function(_self, o) return o end })
        ZenSpec.replace("ui/widget/notification", { notify = function() end })
        ZenSpec.replace("pluginshare", share)
        ZenSpec.replace("modules/system/lockdown_mode/pin", {
            configured = function(c) return c.salt ~= nil end,
            supported = function() return true end,
            setup = function(c, done) c.salt = "new" calls[#calls + 1] = "setup" done() end,
            verify = function(_c, done) calls[#calls + 1] = "verify" done() end,
            lock = function(_c, opts) prompt = opts calls[#calls + 1] = "lock" end,
            unlock = function() prompt.done() end,
            suspend = called("suspend"), release = called("release"),
        })
        ZenSpec.unload(LOCK)
        Lock = require(LOCK)
        cfg = { enabled = true, on_wake = true, on_boot = true, grace = 0, salt = "s" }
        plugin = { config = { pin = cfg }, saveConfig = function() end }
    end)

    after_each(function() ZenSpec.unload(LOCK) end)

    local function sleep(seconds)
        calls = {}
        Lock.suspend(plugin)
        now = now + seconds
        Lock.resume(plugin)
        return table.concat(calls, " ")
    end

    it("asks at startup and after sleep, each only when on", function()
        Lock.startup(plugin)
        assert.same({ "lock" }, calls)
        prompt.done()
        assert.are.equal("suspend lock", sleep(5))
        prompt.done()
        cfg.on_wake = false
        assert.are.equal("release", sleep(5))
        cfg.on_boot, calls = false, {}
        Lock.startup(plugin)
        cfg.on_boot, cfg.enabled = true, false
        Lock.startup(plugin)
        assert.same({}, calls)
    end)

    it("lets a short sleep pass, but not one that began locked", function()
        cfg.grace = 30
        assert.are.equal("suspend release", sleep(30))
        assert.are.equal("suspend lock", sleep(31))
        assert.are.equal("suspend lock", sleep(5))
    end)

    it("turns the next lock around once", function()
        Lock.toggleNext(plugin)
        assert.is_false(Lock.asksNext(cfg))
        assert.are.equal("release", sleep(5))
        assert.is_true(Lock.asksNext(cfg))
        assert.are.equal("suspend lock", sleep(5))
        prompt.done()

        cfg.enabled, cfg.grace = false, 30
        Lock.toggleNext(plugin)
        assert.is_true(Lock.asksNext(cfg))
        assert.are.equal("suspend lock", sleep(5))
        prompt.done()
        assert.is_nil(cfg.next_lock)
        assert.are.equal("release", sleep(5))
        -- A restart does not get around it.
        Lock.toggleNext(plugin)
        calls = {}
        Lock.startup(plugin)
        assert.same({ "lock" }, calls)
        -- Twice is back to normal.
        Lock.toggleNext(plugin)
        Lock.toggleNext(plugin)
        assert.is_nil(cfg.next_lock)
    end)

    it("sets a PIN before turning on and asks for it before turning off", function()
        cfg.salt, cfg.enabled = nil, false
        Lock.toggle(plugin)
        assert.is_true(Lock.isEnabled(cfg))
        Lock.toggle(plugin)
        assert.is_false(Lock.isEnabled(cfg))
        assert.same({ "setup", "verify" }, calls)
    end)

    it("warns about many wrong PINs after unlocking, once", function()
        Lock.lock(plugin)
        for _i = 1, 7 do prompt.failed(false) end
        prompt.done()
        assert.same({}, shown)
        Lock.lock(plugin)
        for _i = 1, 8 do prompt.failed(false) end
        prompt.done()
        assert.are.equal(1, #shown)
        assert.is_truthy(shown[1]:find("8", 1, true))
        assert.is_nil(cfg.failed)
    end)

    it("gives other plugins ScreenLockPin's API, unless that plugin is there", function()
        Lock.publish(plugin)
        local api = share.screen_lock_pin
        assert.is_true(api:isEnabled())
        api:lock("test")
        assert.is_true(api:isLocked())
        api:unlock("test")
        assert.is_false(api:isLocked())
        assert.is_true(api:disableNext("test"))
        assert.is_false(api:disableNext("test"))
        api:toggleEnabled("test")
        assert.is_false(api:isEnabled())

        share.screen_lock_pin = "theirs"
        ZenSpec.unload(LOCK)
        require(LOCK).publish(plugin)
        assert.are.equal("theirs", share.screen_lock_pin)
    end)

    it("locks on the keyboard shortcuts and passes other keys on", function()
        Lock.publish(plugin)
        local function press(...)
            local held = { ... }
            handlers.__default__({ handler = "onKeyPress", args = { { match = function(_self, keys)
                return table.concat(keys) == table.concat(held)
            end } } })
        end
        press("Ctrl", "L")
        assert.are.equal(1, passed)
        press("Ctrl", "Alt", "L")
        assert.are.equal(1, passed)
        assert.is_true(Lock.isLocked())
    end)
end)
