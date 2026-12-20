-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Reader, page browser, overlay and book switcher commands.
local H = require("zen_test_commands/helpers")
local UIManager = require("ui/uimanager")
local customize_reader_footer = H.customize_reader_footer
local ensure_reader_chapter_time = H.ensure_reader_chapter_time
local ensure_reader_status_fonts, goto_reader_page = H.ensure_reader_status_fonts, H.goto_reader_page
local reader_state, unknown = H.reader_state, H.unknown

return {
    reader_state = function(params)
        return { ok = true, reader = reader_state() }
    end,
    customize_reader_footer = function(params)
        local ok, err = customize_reader_footer()
        return { ok = ok == true, error = err }
    end,
    ensure_reader_status_fonts = function(params)
        local ok, err = ensure_reader_status_fonts(params.preset)
        return { ok = ok == true, error = err }
    end,
    ensure_reader_chapter_time = function(params)
        local ok, err = ensure_reader_chapter_time()
        return { ok = ok == true, error = err }
    end,
    goto_reader_page = function(params)
        local ok, err = goto_reader_page(params.page)
        return { ok = ok == true, error = err }
    end,
    clear_reader_bookmarks = function(params)
        local ok, err = require("reader_tools").clear_page_bookmarks()
        return { ok = ok == true, error = err }
    end,
    highlight_tools = function(params)
        return require("highlight_tools").command(params)
    end,
    highlight_color_keys = function()
        local keys = {}
        for _i, color in ipairs(require("apps/reader/modules/readerhighlight").highlight_colors) do
            keys[#keys + 1] = color[2]
        end
        return { ok = true, keys = keys }
    end,
    page_browser_state = function(params)
        local state = require("reader_tools").page_browser_state()
        return state and { ok = true, page_browser = state }
            or { ok = false, error = "page browser unavailable" }
    end,
    reader_fragment_page = function(params)
        local ui = require("apps/reader/readerui").instance
        if not (ui and ui.rolling and ui.document) then return { ok = false, error = "no reflowable book" } end
        local ok, page = pcall(ui.document.getPageFromXPointer, ui.document,
            ("/body/DocFragment[%d]/body"):format(tonumber(params.index) or 1))
        return { ok = ok and type(page) == "number", page = ok and page or nil }
    end,
    reference_action = function(params)
        return require("reader_tools").reference_action(params)
    end,
    annotation_viewer_action = function(params)
        local ok, err = require("reader_tools").annotation_viewer_action(params)
        return { ok = ok == true, error = err }
    end,
    annotation_viewer_state = function(params)
        return require("reader_tools").annotation_viewer_state()
    end,
    reader_marks = function(params)
        return require("reader_tools").reader_marks()
    end,
    page_browser_key = function(params)
        if type(params.key) ~= "string" then return unknown() end
        local handled, err = require("reader_tools").page_browser_key(params.key)
        return { ok = handled == true, handled = handled == true, error = err }
    end,
    hardware_overlay_state = function(params)
        local state = require("reader_tools").hardware_overlay_state()
        return state and { ok = true, overlay = state }
            or { ok = false, error = "hardware overlay unavailable" }
    end,
    hardware_overlay_key = function(params)
        if type(params.key) ~= "string" then return unknown() end
        local handled, err = require("reader_tools").hardware_overlay_key(params.key)
        return { ok = handled == true, handled = handled == true, error = err }
    end,
    reader_overlay_state = function(params)
        return { ok = true, overlays = require("reader_tools").overlay_state() }
    end,
    reader_controls = function(params)
        return require("reader_tools").reader_controls(params)
    end,
    reader_launcher_state = function(params)
        return { ok = true, launcher = require("reader_tools").launcher_state() }
    end,
    activate_reader_control = function(params)
        if type(params.name) ~= "string" then return unknown() end
        local activated, err = require("reader_tools").activate(params.name)
        return { ok = activated == true, activated = activated == true, error = err }
    end,
    set_open_confirmation = function(params)
        G_reader_settings:saveSetting("file_ask_to_open", params.enabled == true)
        return { ok = true }
    end,
    activate_book_switcher = function(params)
        local FileManager = require("apps/filemanager/filemanager")
        local menu = FileManager.instance and FileManager.instance.menu
        local touch_menu = menu and menu.menu_container and menu.menu_container[1]
        local refs = touch_menu and touch_menu._zen_panel_refs
        local index = math.max(1, math.floor(tonumber(params.index) or 1))
        local button = refs and refs.buttons and refs.buttons[index]
        if not button or type(button.callback) ~= "function" then
            return { ok = false, error = "book switcher button unavailable" }
        end
        button.callback()
        return { ok = true }
    end,
    activate_launcher_entry = function(params)
        local FileManager = require("apps/filemanager/filemanager")
        local menu = FileManager.instance and FileManager.instance.menu
        local touch_menu = menu and menu.menu_container and menu.menu_container[1]
        local refs = touch_menu and touch_menu._zen_panel_refs
        local index = math.max(1, math.floor(tonumber(params.index) or 1))
        local button = refs and refs.buttons and refs.buttons[index]
        if not button or type(button.callback) ~= "function" then
            return { ok = false, error = "launcher entry unavailable" }
        end
        button.callback()
        return { ok = true }
    end,
    book_switcher_state = function(params, driver)
        local FileManager = require("apps/filemanager/filemanager")
        local menu = FileManager.instance and FileManager.instance.menu
        local touch_menu = menu and menu.menu_container and menu.menu_container[1]
        local refs = touch_menu and touch_menu._zen_panel_refs
        local covers = {}
        for _i, button in ipairs(refs and refs.buttons or {}) do
            local cell = button.widget
            local cover = cell and cell._zen_book_switcher_cover
            local cell_dimen = cell and cell.dimen
            local cover_dimen = cover and cover.dimen
            if cell_dimen and cover_dimen then
                covers[#covers + 1] = {
                    cell = {
                        x = cell_dimen.x,
                        y = cell_dimen.y,
                        w = cell_dimen.w,
                        h = cell_dimen.h,
                    },
                    cover = {
                        x = cover_dimen.x,
                        y = cover_dimen.y,
                        w = cover_dimen.w,
                        h = cover_dimen.h,
                    },
                }
            end
        end
        local opening_banner_count = 0
        local confirmation_open = false
        -- lint: allow gettext-import resolved per call: the driver can load before ZenOS wraps gettext
        local prompt = require("gettext")("Open this file?")
        for _i, window in ipairs(UIManager._window_stack or {}) do
            local widget = window.widget
            if widget and widget._zen_opening_banner == true then
                opening_banner_count = opening_banner_count + 1
            end
            if widget and type(widget.text) == "string"
                    and widget.text:sub(1, #prompt) == prompt then
                confirmation_open = true
            end
        end
        return {
            ok = true,
            launcher_open = refs ~= nil and touch_menu.item_table
                and touch_menu.item_table.id == "app_launcher" or false,
            confirmation_open = confirmation_open,
            opening_banner_count = opening_banner_count,
            page = refs and refs.page or nil,
            page_num = refs and refs.page_num or nil,
            divider_bottom = touch_menu and touch_menu.bar and touch_menu.bar.dimen
                and touch_menu.bar.dimen.y + touch_menu.bar.dimen.h or nil,
            menu_height = touch_menu and touch_menu.dimen and touch_menu.dimen.h or nil,
            screen_height = require("device").screen:getHeight(),
            covers = covers,
        }
    end,
    reader_menu_home = function(params)
        local ReaderUI = require("apps/reader/readerui")
        local reader = ReaderUI.instance
        local menu = reader and reader.menu
        if not reader or not reader.document or not menu then
            return { ok = false, error = "reader unavailable" }
        end
        if type(menu.setUpdateItemTable) == "function" then
            menu:setUpdateItemTable()
        end
        local home_item = menu._zen_home_tab_item
        if not home_item or type(home_item.callback) ~= "function" then
            return { ok = false, error = "Zen library Home menu item unavailable" }
        end
        home_item.callback()
        return { ok = true }
    end,
}
