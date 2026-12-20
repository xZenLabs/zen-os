-- SPDX-License-Identifier: AGPL-3.0-only
-- Copyright (C) 2026 ZenOS contributors <https://github.com/xZenLabs/zen-os>

-- Key focus: the focus layout over header, pages, panel and footer, and its key bindings.
return function(ctx)
    local Event = require("ui/event")
    local PageBrowserWidget = ctx.PageBrowserWidget
    local supports_page_browser_focus = ctx.supports_page_browser_focus
    local is_full_page = ctx.is_full_page

    function PageBrowserWidget:_zenOpenFocusedPage()
        local page = self:_zenFocusedDocumentPage()
        self:onClose(true)
        self.ui.link:addCurrentLocationToStack()
        self.ui:handleEvent(Event:new("GotoPage", page))
    end

    local function current_focus_id(pbw)
        local selected = pbw.selected
        local row = selected and pbw.layout and pbw.layout[selected.y]
        local widget = row and row[selected.x]
        return widget and widget._zen_focus_id
    end

    local function unfocus_current(pbw)
        local selected = pbw.selected
        local row = selected and pbw.layout and pbw.layout[selected.y]
        local widget = row and row[selected.x]
        if widget and type(widget.handleEvent) == "function" then
            widget:handleEvent(Event:new("Unfocus"))
        end
    end

    local function tag_focus_widget(widget, id)
        if not widget then return end
        widget._zen_focus_id = id
        return widget
    end

    local function rebuild_focus_layout(pbw, desired_id)
        if not pbw._zen_focus_enabled then return end
        desired_id = desired_id or current_focus_id(pbw)
        if pbw._zen_layout_mode == "carousel"
            and type(desired_id) == "string"
            and desired_id:match("^page:%d+$") then
            desired_id = "page:" .. ((pbw.focus_page_shift or 1) + 1)
        end
        unfocus_current(pbw)

        local layout = {}
        local header_row = {}
        for i, button in ipairs(pbw._zen_header_buttons or {}) do
            tag_focus_widget(button, "header:" .. i)
            table.insert(header_row, button)
        end
        if #header_row > 0 then table.insert(layout, header_row) end
        if is_full_page(pbw) and pbw._zen_full_page_preview then
            table.insert(layout, { tag_focus_widget(pbw._zen_full_page_preview, "preview") })
        end

        local page_rows = {}
        local nb_cols = pbw.nb_cols or 1
        for idx = 1, ((not pbw._zen_active_tab or pbw._zen_active_tab == "browser"
                or pbw._zen_active_tab == "aa") and not is_full_page(pbw) and pbw.nb_grid_items or 0) do
            local page_frame = pbw.grid and pbw.grid[idx]
            local nav_frame = pbw.grid and pbw.grid[(pbw.nb_grid_items or 0) + idx]
            if page_frame and page_frame.page_idx and nav_frame then
                local row_index = math.floor((idx - 1) / nb_cols) + 1
                local row = page_rows[row_index]
                if not row then
                    row = {}
                    page_rows[row_index] = row
                end
                tag_focus_widget(nav_frame, "page:" .. idx)
                table.insert(row, nav_frame)
            end
        end
        for row_index = 1, #page_rows do
            if page_rows[row_index] and #page_rows[row_index] > 0 then
                table.insert(layout, page_rows[row_index])
            end
        end

        if pbw._zen_page_actions then
            table.insert(layout, pbw._zen_page_actions.buttons)
        end
        local content = pbw._zen_content_panel or (pbw._zen_active_tab == "aa" and pbw._zen_row_panel)
        for y, row in ipairs(content and content.layout or {}) do
            local focus_row = {}
            for x, widget in ipairs(row) do
                tag_focus_widget(widget, "content:" .. y .. ":" .. x)
                table.insert(focus_row, widget)
            end
            if #focus_row > 0 then table.insert(layout, focus_row) end
        end
        if not pbw._zen_active_tab or pbw._zen_active_tab == "browser" then
            local footer_row = {}
            for _i, item in ipairs({
                { pbw._zen_layout_button, "footer:layout" },
                { pbw._zen_btn_skip_left, "footer:previous" },
                { pbw._zen_btn_skip_right, "footer:next" },
                { pbw._zen_search_button, "footer:search" },
            }) do
                if item[1] then
                    tag_focus_widget(item[1], item[2])
                    table.insert(footer_row, item[1])
                end
            end
            if #footer_row > 0 then table.insert(layout, footer_row) end
        end
        if #layout == 0 then return end

        pbw.layout = layout
        pbw._zen_focus_layout_ready = true
        desired_id = desired_id or "header:1"
        local target_x, target_y
        for y, row in ipairs(layout) do
            for x, widget in ipairs(row) do
                if widget._zen_focus_id == desired_id then
                    target_x, target_y = x, y
                    break
                end
            end
            if target_x then break end
        end
        if not target_x then
            target_y = 1
            target_x = 1
        end
        pbw.selected = { x = target_x, y = target_y }
        local target = layout[target_y][target_x]
        if target and type(target.handleEvent) == "function" then
            target:handleEvent(Event:new("Focus"))
        end
    end

    PageBrowserWidget._zenRebuildFocusLayout = rebuild_focus_layout

    local _orig_registerKeyEvents = PageBrowserWidget.registerKeyEvents
    PageBrowserWidget.registerKeyEvents = function(self)
        if _orig_registerKeyEvents then _orig_registerKeyEvents(self) end
        if supports_page_browser_focus() then
            self.key_events = self.key_events or {}
            self.key_events.ScrollRowUp = nil
            self.key_events.ScrollRowDown = nil
            self.key_events.FocusUp = nil
            self.key_events.FocusRight = nil
            self.key_events.FocusDown = nil
            self.key_events.FocusLeft = nil
            self.key_events.Press = nil
            self.key_events.ZenPageBrowserUp = {
                { "Up" },
                event = "FocusMove",
                args = { 0, -1 },
            }
            self.key_events.ZenPageBrowserRight = {
                { "Right" },
                event = "FocusMove",
                args = { 1, 0 },
            }
            self.key_events.ZenPageBrowserDown = {
                { "Down" },
                event = "FocusMove",
                args = { 0, 1 },
            }
            self.key_events.ZenPageBrowserLeft = {
                { "Left" },
                event = "FocusMove",
                args = { -1, 0 },
            }
            self.key_events.ZenPageBrowserPress = {
                { "Press" },
                event = "Press",
            }
            self.key_events.ZenPageBrowserConfirm = {
                { "Return" },
                { "Enter" },
                event = "Press",
            }
        end
    end
    PageBrowserWidget.onPhysicalKeyboardConnected = PageBrowserWidget.registerKeyEvents

    ctx.current_focus_id, ctx.unfocus_current, ctx.rebuild_focus_layout =
        current_focus_id, unfocus_current, rebuild_focus_layout
end
