-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

local State = require("common/core/state")
local DRIVER = ZenSpec.root .. "/spec/python/zen_ui_test_driver.koplugin/"

-- KOReader finds the driver's modules in its plugin folder; here they load in env, so they see the fakes.
local function load_driver(modules, env)
    local loaded = {}
    env = setmetatable(env or {}, { __index = _G })
    env.require = function(name)
        if modules[name] then return modules[name] end
        if loaded[name] == nil then
            local chunk = loadfile(DRIVER .. name .. ".lua")
            if not chunk then return require(name) end
            loaded[name] = setfenv(chunk, env)()
        end
        return loaded[name]
    end
    return setfenv(assert(loadfile(DRIVER .. "main.lua")), env)(), env.require
end

describe("emulator test driver startup", function()
    it("acknowledges shutdown before closing widgets and quitting", function()
        local calls, reply_tick, quit_tick = {}, nil, nil
        local modules = {
            ["ui/widget/container/widgetcontainer"] = {
                extend = function(_self, spec) return spec end,
            },
            ["ui/event"] = { new = function(_self, name) return name end },
            ffi = {
                cdef = function() end,
                new = function() return {} end,
                string = function() return "" end,
                C = {
                    poll = function() return 1 end,
                    accept = function() return 7 end,
                    read = function() return 1 end,
                },
            },
            rapidjson = { decode = function() return { type = "shutdown" } end },
            ["ui/uimanager"] = {
                tickAfterNext = function(_self, callback) reply_tick = callback end,
                scheduleIn = function() end,
                broadcastEvent = function(_self, event) calls[#calls + 1] = event end,
                nextTick = function(_self, callback) quit_tick = callback end,
                quit = function() calls[#calls + 1] = "quit" end,
            },
        }
        local driver = load_driver(modules)
        driver.server_fd = 3
        driver.reply = function(_self, client, payload)
            assert.are.equal(7, client)
            assert.is_true(payload.ok)
            calls[#calls + 1] = "reply"
        end

        driver:pollServer()
        assert.same({}, calls)
        reply_tick()
        assert.same({ "reply", "Close" }, calls)
        quit_tick()
        assert.same({ "reply", "Close", "quit" }, calls)
    end)

    it("reports the file manager status origin from its titlebar layout", function()
        local title_bar = {
            dimen = { y = 20 },
            title_group = {
                { getSize = function() return { h = 6 } end },
                { dimen = { y = 0 } },
            },
        }
        local FileManager = { instance = { title_bar = title_bar } }
        local modules = {
            ["ui/widget/container/widgetcontainer"] = {
                extend = function(_self, spec) return spec end,
            },
            ["ui/event"] = {},
            rapidjson = {},
            ["ui/uimanager"] = {},
            ["apps/filemanager/filemanager"] = FileManager,
        }
        local _driver, driver_require = load_driver(modules)
        local status_y = driver_require("zen_test_commands/helpers").filemanager_status_y
        assert.is_function(status_y)
        assert.are.equal(26, status_y())

        title_bar.title_group[2] = { dimen = { y = 100 } }
        assert.are.equal(26, status_y())
        title_bar.dimen.y = 0
        assert.are.equal(6, status_y())
        FileManager.instance = nil
        assert.are.equal(0, status_y())
    end)

    it("waits for the startup repaint before accepting commands", function()
        local scheduled, started
        local modules = {
            ["ui/widget/container/widgetcontainer"] = {
                extend = function(_self, spec) return spec end,
            },
            ["ui/event"] = {},
            rapidjson = {},
            ["ui/uimanager"] = {
                tickAfterNext = function(_self, callback) scheduled = callback end,
            },
        }
        local driver = load_driver(modules, {
            os = {
                getenv = function(name)
                    if name == "ZEN_UI_TESTING" then return "1" end
                    if name == "ZEN_UI_TEST_SOCKET" then return "/tmp/zen-test.sock" end
                end,
            },
        })
        driver.startServer = function() started = true end

        driver:init()
        assert.is_nil(started)
        assert.is_function(scheduled)
        scheduled()
        assert.is_true(started)
    end)

    it("applies and reports exclusive accent navbar styles and label visibility", function()
        local plugin = { config = { navbar = {} } }
        local reinjected = 0
        local modules = {
            ["ui/widget/container/widgetcontainer"] = {
                extend = function(_self, spec) return spec end,
            },
            ["ui/event"] = {},
            rapidjson = {},
            ["ui/uimanager"] = { setDirty = function() end },
            pluginloader = { getPluginInstance = function() return plugin end },
        }
        State.reinject_fm_navbar = function() reinjected = reinjected + 1 end
        finally(function() State.reinject_fm_navbar = nil end)
        local driver = load_driver(modules, {
            os = { getenv = function() end },
        })
        for _i, entry in ipairs({
            { "underline_above", false, true, true, false, false },
            { "underline_below", true, true, false, false, false },
            { "filled", true, false, false, true, false },
            { "outlined", false, false, false, false, true },
        }) do
            local response = driver:handleCommand{
                type = "showcase_navbar", params = { mode = "navbar_" .. entry[1] },
            }
            assert.is_true(response.ok, response.error)
            assert.same({
                tab_order = { "books", "authors", "tags", "history", "favorites", "series", "home" },
                show_icons = true, show_labels = entry[2],
                active_tab_use_accent = true, active_tab_underline = entry[3],
                underline_above = entry[4], active_tab_filled = entry[5],
                active_tab_outlined = entry[6], filled_background_opacity = 100,
            }, response.navbar)
        end
        assert.are.equal(4, reinjected)
        assert.same({ tab_order = { "home" }, show_icons = true, show_labels = false },
            driver:handleCommand{ type = "showcase_navbar", params = { mode = "default" } }.navbar)
    end)
end)
