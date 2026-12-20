-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Website showcase fixtures and their state.
local H = require("zen_test_commands/helpers")
local configure_showcase, configure_showcase_navbar = H.configure_showcase, H.configure_showcase_navbar
local metadata_showcase_state, reset_showcase_ui = H.metadata_showcase_state, H.reset_showcase_ui
local set_showcase_library_order = H.set_showcase_library_order
local show_bluetooth_switcher_fixture = H.show_bluetooth_switcher_fixture
local show_lockdown_control, show_metadata_cover_fixture = H.show_lockdown_control, H.show_metadata_cover_fixture
local show_metadata_editor_fixture = H.show_metadata_editor_fixture
local show_metadata_picker_fixture = H.show_metadata_picker_fixture
local show_minimal_controls = H.show_minimal_controls
local show_network_switcher_fixture, showcase_bounds = H.show_network_switcher_fixture, H.showcase_bounds
local showcase_home, showcase_navbar_state = H.showcase_home, H.showcase_navbar_state
local switcher_fixture_state, unknown = H.switcher_fixture_state, H.unknown

return {
    configure_showcase = function(params)
        local ok, err = configure_showcase(params)
        return { ok = ok == true, error = err }
    end,
    reset_showcase_ui = function(params)
        return { ok = reset_showcase_ui(params.session) == true }
    end,
    showcase_navbar = function(params)
        if type(params.mode) ~= "string" then return unknown() end
        local ok, err = configure_showcase_navbar(params.mode)
        return { ok = ok == true, error = err, navbar = showcase_navbar_state(params.mode) }
    end,
    showcase_home = function(params)
        local ok, err = showcase_home(params.preset, params.simple)
        return { ok = ok == true, error = err }
    end,
    showcase_library_order = function(params)
        local ok, err = set_showcase_library_order(params.paths)
        return { ok = ok == true, error = err }
    end,
    showcase_lockdown_control = function(params)
        local ok, err = show_lockdown_control()
        return { ok = ok == true, error = err }
    end,
    showcase_minimal_controls = function(params)
        local ok, err = show_minimal_controls()
        return { ok = ok == true, error = err }
    end,
    showcase_split_light_sliders = function(params)
        local ok, err = H.show_split_light_sliders()
        return { ok = ok == true, error = err }
    end,
    showcase_stock_menu = function(params)
        local ok, err = H.show_stock_menu()
        return { ok = ok == true, error = err }
    end,
    showcase_full_koreader_menu = function(params)
        local ok, err = H.show_full_koreader_menu()
        return { ok = ok == true, error = err }
    end,
    show_metadata_editor_fixture = function(params)
        local ok, err = show_metadata_editor_fixture(params)
        return { ok = ok == true, error = err, metadata = metadata_showcase_state() }
    end,
    show_metadata_cover_fixture = function(params)
        local ok, err = show_metadata_cover_fixture()
        return { ok = ok == true, error = err }
    end,
    show_metadata_picker_fixture = function(params)
        local ok, err = show_metadata_picker_fixture()
        local Screen = require("device").screen
        return {
            ok = ok == true,
            error = err,
            picker = H.showcase_picker(),
            width = Screen:getWidth(),
            height = Screen:getHeight(),
        }
    end,
    show_network_switcher_fixture = function(params)
        local ok, err = show_network_switcher_fixture(params.names)
        return { ok = ok == true, error = err }
    end,
    network_switcher_fixture_state = function(params)
        return { ok = true, network_switcher = switcher_fixture_state("network_switcher") }
    end,
    show_bluetooth_switcher_fixture = function(params)
        local ok, err = show_bluetooth_switcher_fixture(params.names)
        return { ok = ok == true, error = err }
    end,
    bluetooth_switcher_fixture_state = function(params)
        return { ok = true, bluetooth_switcher = switcher_fixture_state("bluetooth_switcher") }
    end,
    showcase_bounds = function(params)
        if type(params.target) ~= "string" then return unknown() end
        local bounds, err = showcase_bounds(params.target, params.label)
        return { ok = bounds ~= nil, bounds = bounds, error = err }
    end,
    showcase_picker_state = function(params)
        return { ok = true, picker = H.showcase_picker() }
    end,
}
