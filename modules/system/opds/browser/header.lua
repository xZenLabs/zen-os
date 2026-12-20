-- SPDX-License-Identifier: AGPL-3.0-only AND GPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- The title bar: back, refresh, search or menu, and close, in one focusable row.
return function(ctx)
    local UIManager       = require("ui/uimanager")
    local ZenIconButton   = require("common/ui/zen_icon_button")
    local Device          = require("device")
    local State = require("common/core/state")
    local OPDSBrowser, header_icon_paths = ctx.OPDSBrowser, ctx.header_icon_paths

    local function activate_right_button(browser)
        local in_catalog = #browser.paths > 0
        if in_catalog and browser.search_url then
            browser:searchCatalog(browser.search_url)
        elseif browser.facet_groups then
            browser:showFacetMenu()
        else
            browser:showOPDSMenu()
        end
    end

    local function remove_widget(group, widget)
        if not widget then return end
        for i = #group, 1, -1 do
            if rawequal(group[i], widget) then
                table.remove(group, i)
                return
            end
        end
    end

    local function remove_header_from_focus(browser, buttons)
        if not (browser.layout and buttons) then return end
        local targets = {}
        for _i, button in ipairs(buttons) do
            if button then targets[button] = true end
        end
        for y = #browser.layout, 1, -1 do
            local row = browser.layout[y]
            for x = #row, 1, -1 do
                if targets[row[x]] then table.remove(row, x) end
            end
            if #row == 0 then
                table.remove(browser.layout, y)
                if browser.selected and y < browser.selected.y then
                    browser.selected.y = browser.selected.y - 1
                end
            end
        end
    end

    local function merge_header_into_focus(browser)
        local buttons = browser._zen_opds_header_buttons
        if not (browser.layout and buttons and #buttons > 0) then return end
        table.insert(browser.layout, 1, buttons)
        if browser.selected then browser.selected.y = browser.selected.y + 1 end
    end

    local function make_header_button(browser, file, callback, focus_id, values)
        values = values or {}
        local button = ZenIconButton:new{
            file = file,
            width = values.width,
            height = values.height,
            padding = values.padding,
            padding_bottom = 0,
            overlap_align = values.overlap_align,
            overlap_offset = values.overlap_offset,
            allow_flash = true,
            show_parent = browser.show_parent or browser,
            callback = callback,
        }
        button._zen_opds_focus_id = focus_id
        return button
    end

    local install_header_buttons
    local orig_mergeTitleBarIntoLayout = OPDSBrowser.mergeTitleBarIntoLayout
    function OPDSBrowser:mergeTitleBarIntoLayout()
        if not self._zen_opds_header_buttons then
            return orig_mergeTitleBarIntoLayout(self)
        end
        if self.title_bar and self.title_bar.left_button ~= self._zen_opds_header_buttons[1] then
            return install_header_buttons(self)
        end
        merge_header_into_focus(self)
    end

    install_header_buttons = function(browser)
        local title_bar = browser.title_bar
        if not title_bar then return end

        local old_buttons = browser._zen_opds_header_buttons or {}
        old_buttons[#old_buttons + 1] = title_bar.left_button
        old_buttons[#old_buttons + 1] = title_bar.right_button
        remove_header_from_focus(browser, old_buttons)

        local old_left = title_bar.left_button
        local old_right = title_bar.right_button
        local icon_size = (old_right and old_right.width) or (old_left and old_left.width)
        local padding = title_bar.button_padding or (old_right and old_right.padding) or 0
        if not icon_size then return end
        local slot_width = icon_size + 2 * padding

        if not title_bar._zen_opds_title_h_padding then
            title_bar._zen_opds_title_h_padding = title_bar.title_h_padding
        end
        local in_catalog = #browser.paths > 0
        title_bar.title_h_padding = title_bar._zen_opds_title_h_padding + slot_width * (in_catalog and 2 or 1)
        -- TitleBar expects stock names; the visible ZenIconButtons use absolute files.
        title_bar.left_icon = "chevron.left"
        title_bar.left_icon_tap_callback = function() return browser:onLeftButtonTap() end
        title_bar.left_icon_allow_flash = true
        title_bar.right_icon = "close"
        title_bar.right_icon_tap_callback = function() return browser:onCloseAllMenus() end
        title_bar.right_icon_allow_flash = true
        title_bar:clear()
        title_bar:init()

        local generated_left = title_bar.left_button
        local generated_right = title_bar.right_button
        remove_widget(title_bar, generated_left)
        remove_widget(title_bar, generated_right)

        local back_button = make_header_button(
            browser, header_icon_paths.back,
            function() return browser:onLeftButtonTap() end,
            "back", { width = icon_size, height = icon_size, padding = padding, overlap_align = "left" }
        )
        local action_is_search = in_catalog and browser.search_url ~= nil
        local refresh_button = in_catalog and make_header_button(
            browser, header_icon_paths.refresh,
            function() return browser:refreshCatalog() end,
            "refresh", {
                width = icon_size, height = icon_size, padding = padding,
                overlap_offset = { title_bar.width - 3 * slot_width, 0 },
            }
        ) or nil
        local action_button = make_header_button(
            browser, action_is_search and header_icon_paths.search or header_icon_paths.menu,
            function() return activate_right_button(browser) end,
            action_is_search and "search" or "menu", {
                width = icon_size,
                height = icon_size,
                padding = padding,
                overlap_offset = { title_bar.width - 2 * slot_width, 0 },
            }
        )
        local close_button = make_header_button(
            browser, header_icon_paths.close,
            function() return browser:onCloseAllMenus() end,
            "close", { width = icon_size, height = icon_size, padding = padding, overlap_align = "right" }
        )

        if generated_left and type(generated_left.free) == "function" then generated_left:free() end
        if generated_right and type(generated_right.free) == "function" then generated_right:free() end
        title_bar.left_button = back_button
        title_bar.right_button = close_button
        title_bar._zen_opds_action_button = action_button
        -- Header control fields read by menu_top_swipe's tap guard.
        title_bar.back_button, title_bar.search_button = back_button, refresh_button or nil
        title_bar.action_button, title_bar.close_button = action_button, close_button
        table.insert(title_bar, back_button)
        if refresh_button then table.insert(title_bar, refresh_button) end
        table.insert(title_bar, action_button)
        table.insert(title_bar, close_button)
        browser._zen_opds_header_buttons = { back_button, action_button, close_button }
        if refresh_button then table.insert(browser._zen_opds_header_buttons, 2, refresh_button) end
        merge_header_into_focus(browser)
    end

    local function fix_buttons(browser)
        browser._zen_opds_browser = true
        browser.onLeftButtonTap = function()
            if #browser.paths > 0 then
                browser:onReturn()
            elseif browser.close_callback then
                -- Stock close_callback may reference opds_browser (nil in some versions).
                local ok = pcall(browser.close_callback)
                if not ok then UIManager:close(browser) end
            else
                UIManager:close(browser)
            end
        end
        install_header_buttons(browser)

        if Device:hasKeys() then
            browser.key_events = browser.key_events or {}
            -- Stock Menu binds the physical Menu key to LeftButtonTap.  ZenOS
            -- keeps navigation on Back and routes Menu to the header action.
            browser.key_events.LeftButtonTap = {
                { "Menu" },
                event = "ZenOPDSMenu",
            }
            browser.key_events.ZenOPDSMenu = {
                { "Menu" },
                event = "ZenOPDSMenu",
            }
            -- Physical Home button: close the OPDS browser entirely (regardless
            -- of catalog depth) and return to the default navbar tab underneath.
            browser.key_events.Home = { { "Home" } }
        end
    end

    function OPDSBrowser:onZenOPDSMenu()
        activate_right_button(self)
        return true
    end

    function OPDSBrowser:onHome()
        if self.close_callback then
            local ok = pcall(self.close_callback)
            if not ok then UIManager:close(self) end
        else
            UIManager:close(self)
        end
        local open_default = State.navbar_open_default_tab
        if type(open_default) == "function" then
            open_default()
        end
        return true
    end

    ctx.fix_buttons = fix_buttons
end
