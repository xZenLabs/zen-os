-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

describe("ZenPM installer asset selection", function()
    local Installer

    before_each(function()
        ZenSpec.fake("common/core/zen_logger")
        ZenSpec.replace("common/core/plugin_root", "/plugins/zenos.koplugin")
        ZenSpec.replace("ffi/archiver", {})
        ZenSpec.replace("pluginloader", { getPluginInstance = function() return nil end })
        ZenSpec.replace("device", {})
        ZenSpec.unload("modules/settings/zenpm_installer")
        ZenSpec.unload("common/core/package_install") -- binds the stub logger when it loads
        Installer = require("modules/settings/zenpm_installer")
    end)

    after_each(function()
        ZenSpec.unload("modules/settings/zenpm_installer")
        ZenSpec.unload("common/core/package_install") -- binds the stub logger when it loads
    end)

    local function begin_download()
        local prompt
        local screen
        local scheduled

        ZenSpec.replace("ui/network/manager", { isWifiOn = function() return true end })
        ZenSpec.replace("ui/widget/confirmbox", {
            new = function(_self, values)
                prompt = values
                return values
            end,
        })
        ZenSpec.replace("common/ui/zen_screen", {
            new = function(_self, values)
                screen = values
                function screen:update(changes)
                    for key, value in pairs(changes) do self[key] = value end
                end
                function screen:onClose() self.closed = true end
                return screen
            end,
        })
        ZenSpec.fake("ui/uimanager", {
            nextTick = function(_self, callback) callback() end,
            scheduleIn = function(_self, delay, callback)
                scheduled = { delay = delay, callback = callback }
            end,
        })
        ZenSpec.replace("ui/trapper", {
            wrap = function(_self, task)
                local co = coroutine.create(task)
                assert(coroutine.resume(co))
            end,
            dismissableRunInSubprocess = function()
                return coroutine.yield()
            end,
        })

        Installer.prompt_install({})
        prompt.ok_callback()
        return screen, scheduled
    end

    it("selects the 32-bit e-reader asset for reMarkable 2", function()
        assert.are.equal("ZenPM-koreader-ereader-%s.zip", Installer.select_assets("Linux", "arm"))
        assert.are.equal("ZenPM-koreader-ereader-%s.zip", Installer.select_assets("Linux", "arm32"))
        assert.are.equal("ZenPM-koreader-ereader-%s.zip", Installer.select_assets("Linux", "armv7l"))
    end)

    it("selects the ARM64 Linux asset for newer reMarkable models", function()
        assert.are.equal("ZenPM-koreader-linux-%s.zip", Installer.select_assets("Linux", "arm64"))
        assert.are.equal("ZenPM-koreader-linux-%s.zip", Installer.select_assets("Linux", "aarch64"))
    end)

    it("does not select an asset for unsupported architectures", function()
        assert.is_nil(Installer.select_assets("Linux", "x64"))
        assert.is_nil(Installer.select_assets("OSX", "arm64"))
        assert.is_nil(Installer.select_assets(nil, nil))
    end)

    it("matches release assets with the filename portion before the version", function()
        assert.are.equal("ZenPM-koreader-linux-", Installer.asset_prefix("ZenPM-koreader-linux-%s.zip"))
    end)

    it("keeps the install action when ZenPM is absent on a supported device", function()
        Installer.detect_assets = function() return "ZenPM-koreader-ereader-%s.zip" end
        local plugin = {}
        local prompted_plugin
        Installer.prompt_install = function(owner) prompted_plugin = owner end

        local item = Installer.build_item(plugin)
        assert.are.equal("Install ZenPM", item.text)
        assert.is_true(item.keep_menu_open)
        item.callback()
        assert.are.equal(plugin, prompted_plugin)
    end)

    it("closes Settings before opening installed ZenPM even without an installer asset", function()
        Installer.detect_assets = function() return nil end
        package.loaded["device"].isAndroid = function() return true end
        package.loaded["pluginloader"].getPluginInstance = function(_self, name)
            assert.are.equal("zenpm", name)
            return {}
        end
        local calls, next_tick = {}, nil
        ZenSpec.replace("common/ui/settings_transition", {
            close = function() calls[#calls + 1] = "close" end,
        })
        ZenSpec.replace("ui/event", { new = function(_self, name) return { name = name } end })
        ZenSpec.fake("ui/uimanager", {
            nextTick = function(_self, callback) next_tick = callback end,
            broadcastEvent = function(_self, event) calls[#calls + 1] = event.name end,
        })

        local item = Installer.build_item({})
        assert.are.equal("Open ZenPM", item.text)
        item.callback()
        assert.are.same({ "close" }, calls)
        assert.is_function(next_tick)
        next_tick()
        assert.are.same({ "close", "OpenZenPM" }, calls)
    end)

    it("omits the install action on unsupported devices and Android without ZenPM", function()
        Installer.detect_assets = function() return nil end
        assert.is_nil(Installer.build_item({}))

        Installer.detect_assets = function() return "ZenPM-koreader-linux-%s.zip" end
        package.loaded["device"].isAndroid = function() return true end
        assert.is_nil(Installer.build_item({}))
    end)

    it("accepts the official Linux release asset URL", function()
        local name = "ZenPM-koreader-linux-1.0.0-beta120.zip"
        assert.is_true(Installer.is_valid_asset_url(
            "https://github.com/xZenLabs/zen-pm/releases/download/v1.0.0-beta120/" .. name,
            name
        ))
    end)

    it("enables Wi-Fi before opening the install prompt", function()
        local checked_wifi = false
        local queued_callback
        ZenSpec.replace("ui/network/manager", {
            isWifiOn = function()
                checked_wifi = true
                return false
            end,
            runWhenOnline = function(_, callback)
                queued_callback = callback
            end,
        })

        Installer.prompt_install({})

        assert.is_true(checked_wifi)
        assert.is_function(queued_callback)
    end)

    it("allows cancelling a pending download", function()
        local screen = begin_download()

        assert.are.equal("Cancel", screen.button)
        screen._on_button_action()

        assert.is_true(screen.closed)
        assert.is_nil(screen._on_button_action)
    end)

    it("times out a pending download after one minute", function()
        local screen, scheduled = begin_download()

        assert.are.equal(60, scheduled.delay)
        scheduled.callback()

        assert.are.equal("Timeout", screen.subtitle)
        assert.are.equal("OK", screen.button)
        assert.is_true(screen.dismissable)
    end)
end)
