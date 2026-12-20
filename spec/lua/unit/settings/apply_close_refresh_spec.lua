-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

local State = require("common/core/state")
describe("settings apply close refresh", function()
    local saved_modules, saved_settings, saved_fields
    local dependencies = {
        "gettext", "ui/uimanager", "ui/widget/confirmbox", "common/core/restart",
        "common/core/shared_state", "ui/widget/touchmenu", "apps/filemanager/filemanager",
        "modules/settings/apply",
    }
    local fields = { "settings_page", "reinject_navbars", "reinject_fm_navbar", "runtime_patches" }
    local events, ticks

    before_each(function()
        saved_modules, saved_settings, saved_fields = {}, G_reader_settings, {}
        for _i, name in ipairs(dependencies) do saved_modules[name] = package.loaded[name] end
        for _i, name in ipairs(fields) do saved_fields[name] = State[name] end
        events, ticks = {}, {}
        _G.G_reader_settings = ZenSpec.memorySettings({})
        ZenSpec.fake("gettext")
        ZenSpec.fake("ui/uimanager", {
            setDirty = function(_self, widget, mode)
                events[#events + 1] = "dirty:" .. tostring(widget and widget.id or widget) .. ":" .. mode
            end,
            forceRePaint = function() events[#events + 1] = "repaint" end,
            nextTick = function(_self, callback) ticks[#ticks + 1] = callback end,
            scheduleIn = function(_self, _delay, callback) ticks[#ticks + 1] = callback end,
        })
        ZenSpec.replace("ui/widget/confirmbox", { new = function(_self, values) return values end })
        ZenSpec.replace("common/core/restart", {})
        ZenSpec.replace("common/core/shared_state", { get = function() end })
        ZenSpec.replace("ui/widget/touchmenu", {})
        ZenSpec.replace("apps/filemanager/filemanager", {
            instance = { id = "fm", reinit = function() events[#events + 1] = "reinit" end },
        })
        State.reinject_navbars = function(skip_fm)
            events[#events + 1] = "navbars:" .. tostring(skip_fm)
        end
        State.reinject_fm_navbar = function() events[#events + 1] = "fm_navbar" end
        ZenSpec.unload("modules/settings/apply")
    end)

    after_each(function()
        for _i, name in ipairs(dependencies) do package.loaded[name] = saved_modules[name] end
        _G.G_reader_settings = saved_settings
        for _i, name in ipairs(fields) do State[name] = saved_fields[name] end
    end)

    it("issues one full refresh when a reinit and navbar refresh flush together", function()
        local apply = require("modules/settings/apply")
        State.settings_page = {}
        apply.reinit_filemanager()
        apply.refresh_navbar_on_menu_close()
        assert.is_true(apply.pending_full_refresh())
        State.settings_page = nil
        apply.flush_deferred_on_settings_close()
        while #ticks > 0 do table.remove(ticks, 1)() end
        assert.are.same({ "reinit", "dirty:fm:full", "navbars:true" }, events)
        assert.is_false(apply.pending_full_refresh())
    end)

    it("keeps the FM navbar reinjection when no reinit is pending", function()
        local apply = require("modules/settings/apply")
        State.settings_page = {}
        apply.refresh_navbar_on_menu_close()
        assert.is_false(apply.pending_full_refresh())
        State.settings_page = nil
        apply.flush_deferred_on_settings_close()
        while #ticks > 0 do table.remove(ticks, 1)() end
        assert.are.same({ "navbars:nil" }, events)
    end)
end)
