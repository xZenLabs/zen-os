-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- File browser and KOReader history commands.
local H = require("zen_test_commands/helpers")
local state_field = require("zen_state")
local file_chooser_cover_state, file_chooser_items = H.file_chooser_cover_state, H.file_chooser_items
local open_book, open_file_context = H.open_book, H.open_file_context
local set_library_display_mode, tap_file_chooser_item = H.set_library_display_mode, H.tap_file_chooser_item
local unknown = H.unknown

return {
    set_library_display_mode = function(params)
        if type(params.mode) ~= "string" then return unknown() end
        local ok, err = set_library_display_mode(params.mode)
        return { ok = ok == true, error = err }
    end,
    open_file_context = function(params)
        if type(params.path) ~= "string" then return unknown() end
        local ok, err = open_file_context(params.path)
        return { ok = ok == true, error = err }
    end,
    file_chooser_items = function(params)
        local state = file_chooser_items()
        return state and { ok = true, file_chooser = state }
            or { ok = false, error = "file chooser unavailable" }
    end,
    tap_file_chooser_item = function(params)
        if type(params.path) ~= "string" then return unknown() end
        local ok, err = tap_file_chooser_item(params.path)
        return { ok = ok == true, error = err }
    end,
    file_chooser_cover_state = function(params)
        local state = file_chooser_cover_state()
        return state and { ok = true, covers = state }
            or { ok = false, error = "file chooser unavailable" }
    end,
    open_book = function(params)
        if type(params.path) ~= "string" then return unknown() end
        local ok, err = open_book(params.path)
        return { ok = ok, error = err }
    end,
    open_koreader_history = function(params)
        local FileManager = require("apps/filemanager/filemanager")
        local fm = FileManager.instance
        local history = fm and fm.history
        local menu_items = {}
        if history and type(history.addToMainMenu) == "function" then
            history:addToMainMenu(menu_items)
        end
        local item = menu_items.history
        if not (item and type(item.callback) == "function") then
            return { ok = false, error = "history menu item unavailable" }
        end
        item.callback()
        return { ok = true }
    end,
    history_state = function(params)
        local FileManager = require("apps/filemanager/filemanager")
        local fm = FileManager.instance
        return {
            ok = true,
            open = fm and fm.history and fm.history.booklist_menu ~= nil,
            settings_open = state_field("settings_page") ~= nil,
        }
    end,
    close_history = function(params)
        local FileManager = require("apps/filemanager/filemanager")
        local history = FileManager.instance and FileManager.instance.history
        local menu = history and history.booklist_menu
        if not menu then return { ok = false, error = "history unavailable" } end
        menu:onCloseAllMenus()
        return { ok = true }
    end,
    file_chooser_next_page = function(params)
        local FileManager = require("apps/filemanager/filemanager")
        local chooser = FileManager.instance and FileManager.instance.file_chooser
        if not chooser or type(chooser.onNextPage) ~= "function" then
            return { ok = false, error = "file chooser unavailable" }
        end
        chooser:onNextPage()
        return { ok = true, page = chooser.page }
    end,
}
